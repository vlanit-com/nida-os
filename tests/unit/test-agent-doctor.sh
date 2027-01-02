#!/usr/bin/env bash
# unit: проверки doctor в тест-агенте — ожидание heal и DNS, вывод FAIL,
# ожидание параллельного прогона nida-doctor-scheduled.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
AGENT="$ROOT/rootfs/nida-test-agent.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

mkdir -p "$TMP"/{bin,etc/systemd/system,etc/crontabs,etc/runlevels/default,usr/local/sbin,var/lib/nida,run}
touch "$TMP/etc/systemd/system/nida-doctor-scheduled.timer" "$TMP/etc/runlevels/default/crond"
sed "s#/usr/local/sbin#$TMP/usr/local/sbin#" "$ROOT/rootfs/alpine/nida-crontab-root" > "$TMP/etc/crontabs/root"

# Вырезаем блок агента и переносим абсолютные пути в песочницу.
sed -n '/^# issue #87/,/^unset -f _check_doctor_scheduled/p' "$AGENT" \
    | grep -v '^check \|^unset -f' \
    | sed "s#\(/usr/local/sbin\|/var/lib/nida\|/etc/\)#$TMP\1#g" > "$TMP/sched.sh"
sed -n '/^check "pids-limit" lib/,/^# issue #87/p' "$AGENT" \
    | sed -e '1,/^fi$/d' -e '$d' \
    | sed "s#/run/nida-atc-password-heal.pid#$TMP/run/heal.pid#g" > "$TMP/doctor.sh"

# --- doctor-scheduled ---
cat > "$TMP/usr/local/sbin/nida-doctor-scheduled" <<EOF
#!/bin/sh
echo x >> "$TMP/calls"
if [ -n "\${WRITE_ON_CALL:-}" ] && [ "\$(wc -l < "$TMP/calls")" -eq "\$WRITE_ON_CALL" ]; then
    cp "$TMP/good.json" "$TMP/var/lib/nida/doctor-last.json"
fi
exit 0
EOF
chmod +x "$TMP/usr/local/sbin/nida-doctor-scheduled"
echo '{"checked_at":"now","status":"OK","exit_code":0,"checks":[]}' > "$TMP/good.json"

# run_sched <openrc 0/1> <через сколько секунд появится файл> <на каком вызове писать>
run_sched() (
    rm -f "$TMP/var/lib/nida/doctor-last.json"; : > "$TMP/calls"
    export WRITE_ON_CALL="$3"
    waited=0
    is_openrc() { [ "$OPENRC" = 1 ]; }
    OPENRC="$1"; APPEAR="$2"
    systemctl() { return 0; }
    sleep() {
        waited=$((waited + $1))
        if [ "$APPEAR" -gt 0 ] && [ "$waited" -ge "$APPEAR" ]; then
            cp "$TMP/good.json" "$TMP/var/lib/nida/doctor-last.json"
        fi
    }
    . "$TMP/sched.sh"
    _check_doctor_scheduled >/dev/null 2>&1; rc=$?
    echo "$rc $waited $(wc -l < "$TMP/calls")"
)

for o in 0 1; do
    read -r rc waited calls <<<"$(run_sched "$o" 115 0)"
    [ "$rc" = 0 ] && [ "$calls" = 1 ] \
        && ok "openrc=$o: агент дождался параллельного прогона (115 с)" \
        || bad "openrc=$o: прогон 115 с: rc=$rc waited=$waited calls=$calls"
    read -r rc waited calls <<<"$(run_sched "$o" 0 2)"
    [ "$rc" = 0 ] && [ "$calls" = 2 ] && [ "$waited" -ge 180 ] && [ "$waited" -le 300 ] \
        && ok "openrc=$o: после ожидания ${waited} с обёртка вызвана ещё раз" \
        || bad "openrc=$o: повтор: rc=$rc waited=$waited calls=$calls"
    read -r rc waited calls <<<"$(run_sched "$o" 0 0)"
    [ "$rc" != 0 ] && [ "$calls" = 2 ] \
        && ok "openrc=$o: без результата проверка падает после одного повтора" \
        || bad "openrc=$o: без результата: rc=$rc calls=$calls"
    read -r rc waited calls <<<"$(run_sched "$o" 0 1)"
    [ "$rc" = 0 ] && [ "$waited" = 0 ] && [ "$calls" = 1 ] \
        && ok "openrc=$o: готовый результат принимается сразу" \
        || bad "openrc=$o: готовый результат: rc=$rc waited=$waited calls=$calls"
done

# --- nida-doctor ---
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-doctor.sh"
# Настоящий отчёт nida-doctor в песочнице: hostname -> OK,
# apt-security-source -> FAIL или (BAD_RC=3) OK + WARN reboot-required.
mkdir -p "$TMP/droot/etc/apt" "$TMP/droot/run" "$TMP/dbin"
printf '#!/bin/sh\necho host\n' > "$TMP/dbin/hostname"
chmod +x "$TMP/dbin/hostname"
cat > "$TMP/bin/nida-doctor" <<EOF
#!/bin/bash
echo "\$(cat "$TMP/clock")" >> "$TMP/doctor.calls"
[ -n "\${CRASH:-}" ] && { echo "doctor crashed" >&2; exit 7; }
PATH="$TMP/dbin" NIDA_DOCTOR_ROOT="$TMP/droot" NIDA_DOCTOR_LANG=en \
    "$NIDA_DOCTOR_BIN" "\$@" > "$TMP/doctor.out"
# В песочнице падают и другие проверки: оставляем нужные строки.
grep -E ' (hostname|apt-security-source|reboot-required) ' "$TMP/doctor.out" > "$TMP/doctor.sel"
cat "$TMP/doctor.sel"
! grep -q FAIL "$TMP/doctor.sel"
EOF
chmod +x "$TMP/bin/nida-doctor"

# run_doctor <openrc> <heal работает до N с> <dns готов с N с> [npv]
run_doctor() (
    OPENRC="$1" HEAL_UNTIL="$2" DNS_FROM="$3"
    [ -n "${4:-}" ] && npv_vg0="$4"
    PATH="$TMP/bin:$PATH"
    AGENT_LOG="$TMP/agent.log"; : > "$AGENT_LOG"; : > "$TMP/doctor.calls"
    echo 0 > "$TMP/clock"
    : > "$TMP/droot/etc/apt/sources.list"; rm -f "$TMP/droot/run/reboot-required"
    [ "${BAD_RC:-1}" = 1 ] || echo trixie-security > "$TMP/droot/etc/apt/sources.list"
    [ "${BAD_RC:-1}" != 3 ] || touch "$TMP/droot/run/reboot-required"
    pass=0; fail=0
    clock() { cat "$TMP/clock"; }
    out() { echo "$*"; }
    is_openrc() { [ "$OPENRC" = 1 ]; }
    heal_busy() { [ "$(clock)" -lt "$HEAL_UNTIL" ]; }
    sync_pid() {
        if heal_busy; then echo $$ > "$TMP/run/heal.pid"; else echo 99999999 > "$TMP/run/heal.pid"; fi
    }
    sync_pid
    systemctl() {
        [ "$OPENRC" = 1 ] && return 127
        if heal_busy; then echo activating; else echo active; fi
    }
    check_atc-dns-configured() {
        [ -n "${DNS_RC:-}" ] && return "$DNS_RC"
        [ "$(clock)" -ge "$DNS_FROM" ]
    }
    sleep() { echo $(( $(clock) + $1 )) > "$TMP/clock"; sync_pid; }
    . "$TMP/doctor.sh"
    echo "pass=$pass fail=$fail"
)

res="$(run_doctor 0 0 0)"
grep -q '^FAIL nida-doctor' <<<"$res" && grep -q 'pass=0 fail=1' <<<"$res" \
    && ok "FAIL doctor остаётся FAIL агента" || bad "FAIL doctor: $res"
[ "$(wc -l < "$TMP/doctor.calls")" = 1 ] && ok "doctor запущен один раз" || bad "doctor запущен не один раз"
grep -q 'FAIL apt-security-source' "$TMP/agent.log" && ! grep -q 'hostname' "$TMP/agent.log" \
    && ! grep -q $'\033' "$TMP/agent.log" \
    && ok "в AGENT_LOG только FAIL-строки без цветов" || bad "AGENT_LOG: $(cat "$TMP/agent.log")"
grep -q 'apt-security-source' <<<"$res" && ok "id упавшей проверки виден в serial" || bad "serial: $res"

res="$(BAD_RC=3 run_doctor 0 0 0)"
grep -q '^PASS nida-doctor' <<<"$res" && grep -q 'pass=1 fail=0' <<<"$res" \
    && ok "WARN doctor даёт PASS" || bad "WARN doctor: $res"
res="$(run_doctor 0 0 0 1)"
grep -q '^WARN-CHECK FAIL nida-doctor' <<<"$res" && grep -q 'pass=0 fail=0' <<<"$res" \
    && ok "деградация зеркала даёт WARN-CHECK" || bad "degraded: $res"
res="$(CRASH=1 run_doctor 0 0 0)"
grep -q 'pass=0 fail=1' <<<"$res" && grep -q 'doctor crashed' "$TMP/agent.log" \
    && ok "падение doctor без отчёта видно в логе" || bad "crash: $res / $(cat "$TMP/agent.log")"

for o in 0 1; do
    BAD_RC=0 run_doctor "$o" 30 0 >/dev/null
    t="$(cat "$TMP/doctor.calls")"
    [ "$t" -ge 30 ] && [ "$t" -le 40 ] && ok "openrc=$o: doctor ждёт завершения heal" \
        || bad "openrc=$o: heal до 30 с, doctor в $t"
    BAD_RC=0 run_doctor "$o" 0 20 >/dev/null
    t="$(cat "$TMP/doctor.calls")"
    [ "$t" -ge 20 ] && [ "$t" -le 30 ] && ok "openrc=$o: doctor ждёт atc-dns-configured" \
        || bad "openrc=$o: dns с 20 с, doctor в $t"
    BAD_RC=0 run_doctor "$o" 600 0 >/dev/null
    t="$(cat "$TMP/doctor.calls")"
    [ "$t" -ge 600 ] && [ "$t" -le 610 ] && ok "openrc=$o: doctor ждёт долгого восстановления пароля" \
        || bad "openrc=$o: heal до 600 с, doctor в $t"
    BAD_RC=0 run_doctor "$o" 100000 100000 >/dev/null
    t="$(cat "$TMP/doctor.calls")"
    [ "$t" -ge 900 ] && [ "$t" -le 960 ] && ok "openrc=$o: ожидание heal ограничено (${t} с)" \
        || bad "openrc=$o: предел ожидания heal $t"
    BAD_RC=0 run_doctor "$o" 0 100000 >/dev/null
    t="$(cat "$TMP/doctor.calls")"
    [ "$t" -ge 60 ] && [ "$t" -le 180 ] && ok "openrc=$o: ожидание DNS ограничено (${t} с)" \
        || bad "openrc=$o: предел ожидания DNS $t"
    BAD_RC=0 DNS_RC=2 run_doctor "$o" 0 0 >/dev/null
    [ "$(cat "$TMP/doctor.calls")" = 0 ] && ok "openrc=$o: SKIP dns не задерживает doctor" \
        || bad "openrc=$o: лишнее ожидание при SKIP"
done

# Стенд показывает причину FAIL doctor в своём выводе.
eval "$(sed -n '/^report_failures()/,/^}/p' "$ROOT/scripts/test-qemu.sh")"
printf 'NIDA_TEST: DIAG nida-doctor: FAIL bad-one — bad\n[ 1.0] x: NIDA_TEST: DIAG nida-doctor: FAIL bad-one — bad\n' > "$TMP/serial"
res="$(fail() { echo "HOSTFAIL $*"; }; report_failures "$TMP/serial")"
[ "$(grep -c 'bad-one' <<<"$res")" = 1 ] && ok "стенд печатает причину FAIL doctor" || bad "report_failures: $res"

exit "$fail"
