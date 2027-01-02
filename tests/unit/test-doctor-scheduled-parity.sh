#!/usr/bin/env bash
# unit: поведение nida-doctor-scheduled, снятое со старой реализации на Bash (#143).
# Эталон: tests/fixtures/doctor-scheduled/expected.txt.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FIX="$ROOT/tests/fixtures/doctor-scheduled/expected.txt"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
SCHED="$ROOT/rust/bin/nida-doctor-scheduled"

mkdir -p "$WORK/bin"
cat > "$WORK/bin/logger" <<EOF
#!/bin/sh
echo "logger \$*" >> "$WORK/log"
exit "\${LOGGER_RC:-0}"
EOF
cat > "$WORK/bin/doc" <<EOF
#!/bin/bash
[ "\$*" = --json ] || exit 99
echo "stderr doctor" >&2
[ -z "\${BODY:-}" ] || eval "\$BODY"
cat "$WORK/in"
exit "\${RC:-0}"
EOF
chmod +x "$WORK/bin/logger" "$WORK/bin/doc"

export TZ=Asia/Dubai
export NIDA_DOCTOR_BIN="$WORK/bin/doc" NIDA_DOCTOR_STATE_DIR="$WORK/s" NIDA_DOCTOR_TIMEOUT=30
LAST="$NIDA_DOCTOR_STATE_DIR/doctor-last.json"
run() { PATH="$WORK/bin:$PATH" "$SCHED"; }

# step <название> <вывод doctor> [код]
step() {
    local rc=0
    printf '%s' "$2" > "$WORK/in"
    : > "$WORK/log"
    echo "### $1"
    RC="${3:-0}" run 2>/dev/null || rc=$?
    echo "rc=$rc"
    cat "$WORK/log"
    sed -E 's/"checked_at": "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}\+04:00"/"checked_at": "<ts>"/' "$LAST"
    echo "mode=$(stat -c %a "$LAST") files=$(ls -A "$NIDA_DOCTOR_STATE_DIR" | tr '\n' ' ')"
}
c() { echo "{\"group\":\"g\",\"check\":\"$1\",\"status\":\"$2\",\"desc\":\"$3\",\"hint\":\"h\"}"; }
d() { echo "{\"host\":\"box\",\"result\":\"$1\",\"checks\":[$2]}"; }

record() {
    step "первый запуск, всё OK" "$(d OK "$(c a OK 'диск'),$(c b SKIP 'пропуск')")"
    step "новые WARN и FAIL" "$(d FAIL "$(c a WARN 'зеркало "vg0" \\\\ <10%>'),$(c b FAIL 'нет места')")" 1
    step "повтор без изменений" "$(d FAIL "$(c a WARN 'x'),$(c b FAIL 'y')")" 1
    step "WARN -> FAIL и FAIL -> WARN" "$(d FAIL "$(c a FAIL 'x'),$(c b WARN 'y')")" 1
    step "невалидный JSON" 'not-json{' 1
    step "повторный сбой" '' 2
    step "восстановление после сбоя" "$(d FAIL "$(c a FAIL 'x'),$(c b OK 'y')")" 1
    step "FAIL -> SKIP" "$(d OK "$(c a SKIP 'x')")"
    step "пустой вывод с кодом 0" ''
    step "сбой после пустого вывода" '[]' 3
    step "checks не массив" '{"checks":{}}' 1
    step "невалидный UTF-8" "$(printf '{"checks":[],"host":"\377"}')" 1
    step "result вычисляется: FAIL" "{\"checks\":[$(c a WARN x),$(c b FAIL y)]}" 1
    step "result вычисляется: WARN" "$(d bogus "$(c a WARN x)")"
    step "result вычисляется: OK" '{"checks":[]}'
    step "пустой вывод с кодом 0 после OK" ''
    step "многострочный desc и лишние поля" '{"result":"FAIL","checks":[1,"s",{"check":"m","status":"FAIL","desc":"a\n\nb\tc\u0001"},{"status":"WARN"},{"check":"z","status":"OK","i":-5,"n":null,"t":true,"x":{"w":{},"y":[]}}]}' 1
    echo 'broken' > "$LAST"
    step "битый прошлый отчёт" "$(d WARN "$(c a WARN x)")"
    echo '[1]' > "$LAST"
    step "прошлый отчёт не объект" "$(d WARN "$(c a WARN x)")"
    echo '{"checks":null,"error":null,"host":"old"}' > "$LAST"
    step "прошлые checks null" 'x' 1
    LOGGER_RC=1 step "logger падает" "$(d FAIL "$(c a FAIL x)")" 1
    NIDA_DOCTOR_BIN="$WORK/none" step "нет бинарника doctor" ''
    touch "$WORK/noexec"
    NIDA_DOCTOR_BIN="$WORK/noexec" step "doctor не исполняемый" ''
    NIDA_DOCTOR_BIN=doc NIDA_DOCTOR_TIMEOUT='' step "doctor из PATH, пустой таймаут" "$(d OK '')"
    NIDA_DOCTOR_TIMEOUT=abc step "неверный таймаут" "$(d OK '')"
    NIDA_DOCTOR_TIMEOUT=0.2 BODY='sleep 20' step "таймаут" ''
    NIDA_DOCTOR_TIMEOUT=0.2 BODY="echo '$(d OK '')'; sleep 20" step "таймаут после вывода JSON" ''
    NIDA_DOCTOR_TIMEOUT=1m step "таймаут с суффиксом" "$(d OK '')"
    NIDA_DOCTOR_TIMEOUT=0 step "таймаут 0 отключает предел" "$(d OK '')"
    BODY='kill -KILL $$' step "SIGKILL doctor" ''
    BODY='kill -TERM $$' step "SIGTERM doctor" ''
}

record > "$WORK/out"
if diff -u "$FIX" "$WORK/out"; then ok "паритет со старой реализацией"; else bad "паритет"; fi

# Права каталога: новый — 0755 независимо от umask, существующий не меняется.
echo '{"checks":[]}' > "$WORK/in"
(umask 077; NIDA_DOCTOR_STATE_DIR="$WORK/p/q" run)
[ "$(stat -c %a "$WORK/p/q")" = 755 ] && [ "$(stat -c %a "$WORK/p/q/doctor-last.json")" = 644 ] \
    && ok "права 0755 и 0644 при umask 077" || bad "права при umask 077"
chmod 700 "$NIDA_DOCTOR_STATE_DIR"; run >/dev/null
[ "$(stat -c %a "$NIDA_DOCTOR_STATE_DIR")" = 700 ] && ok "права существующего каталога сохранены" || bad "права каталога изменены"

# PATH дополняется системными каталогами.
BODY="echo \"\$PATH\" > $WORK/path" run >/dev/null
[ "$(cat "$WORK/path")" = "$WORK/bin:$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" ] \
    && ok "PATH дополнен" || bad "PATH: $(cat "$WORK/path")"

# Таймаут завершает и дочерние процессы doctor.
alive() { local s; s="$(ps -o stat= -p "$1" 2>/dev/null)"; [ -n "$s" ] && [ "${s:0:1}" != Z ]; }
BODY="sleep 60 & echo \$! > $WORK/child; wait" NIDA_DOCTOR_TIMEOUT=0.5 run >/dev/null
sleep 0.2
child="$(cat "$WORK/child")"
if alive "$child"; then bad "дочерний процесс жив после таймаута"; kill "$child"
else ok "таймаут завершает дочерние процессы"; fi
grep -q '"exit_code": 124' "$LAST" && ok "таймаут: exit_code 124" || bad "таймаут: $(cat "$LAST")"

# Блокировка совместима с flock(1).
rm -f "$WORK/called"
exec 8>"$NIDA_DOCTOR_STATE_DIR/doctor-scheduled.lock"
flock -n 8
rc=0; BODY="touch $WORK/called" run || rc=$?
[ "$rc" = 0 ] && [ ! -e "$WORK/called" ] && ok "занятая блокировка: код 0 без запуска" || bad "блокировка: rc=$rc"
exec 8>&-
BODY="touch $WORK/called" run >/dev/null
[ -e "$WORK/called" ] && ok "после снятия блокировки doctor запускается" || bad "блокировка не снята"

# Ошибки каталога и блокировки.
rc=0; NIDA_DOCTOR_STATE_DIR="$LAST/x" run 2>/dev/null || rc=$?
[ "$rc" = 1 ] && ok "каталог не создан: код 1" || bad "каталог: rc=$rc"
mkdir -p "$WORK/l/doctor-scheduled.lock"
rc=0; NIDA_DOCTOR_STATE_DIR="$WORK/l" run 2>/dev/null || rc=$?
[ "$rc" = 1 ] && ok "блокировка не открыта: код 1" || bad "lock: rc=$rc"

# Запись обрывается посередине: прежний отчёт цел, временных файлов и уведомлений нет.
d FAIL "$(c a FAIL old)" > "$WORK/in"; run >/dev/null
cp "$LAST" "$WORK/before"; : > "$WORK/log"
# Компактный вывод doctor укладывается в лимит, отчёт с отступами — нет.
d FAIL "$(c b FAIL new),$(printf '0,%.0s' $(seq 20000))0" > "$WORK/in"
rc=0; (trap '' XFSZ; ulimit -f 64; run) > "$WORK/stdout" 2>/dev/null || rc=$?
[ "$rc" = 1 ] && cmp -s "$LAST" "$WORK/before" && [ ! -s "$WORK/log" ] && [ ! -s "$WORK/stdout" ] \
    && [ "$(ls -A "$NIDA_DOCTOR_STATE_DIR" | wc -l)" = 2 ] \
    && ok "обрыв записи сохраняет прежний отчёт" || bad "обрыв записи: rc=$rc $(ls -A "$NIDA_DOCTOR_STATE_DIR")"
# Замена файла невозможна.
mkdir -p "$WORK/r/doctor-last.json"
rc=0; NIDA_DOCTOR_STATE_DIR="$WORK/r" run >/dev/null 2>&1 || rc=$?
[ "$rc" = 1 ] && [ "$(ls -A "$WORK/r" | wc -l)" = 2 ] && ok "ошибка замены: код 1 без мусора" || bad "замена: rc=$rc"

# SIGTERM обёртке: сигнал передаётся группе doctor, отчёт и журнал не меняются.
# stop_case <название> <кому: wrapper|both> <подготовка потомка>
stop_case() {
    local bg child doc rc=0
    rm -f "$WORK/child2" "$WORK/doc2"; : > "$WORK/log"
    BODY="echo \$\$ > $WORK/doc2; ($3 sleep 60) & echo \$! > $WORK/child2; wait" \
        PATH="$WORK/bin:$PATH" "$SCHED" > "$WORK/stdout" 2>/dev/null &
    bg=$!
    for _ in $(seq 50); do [ -s "$WORK/child2" ] && break; sleep 0.1; done
    child="$(cat "$WORK/child2")"; doc="$(cat "$WORK/doc2")"
    if [ "$2" = both ]; then
        # Как в cgroup: doctor уже завершился, когда обёртка проверяет его состояние.
        kill -STOP "$bg"; kill -TERM "$doc" "$bg"
        for _ in $(seq 50); do alive "$doc" || break; sleep 0.1; done
        kill -CONT "$bg"
    else
        kill -TERM "$bg"
    fi
    wait "$bg" 2>/dev/null || rc=$?
    sleep 0.2
    if alive "$child"; then bad "$1: потомок doctor жив"; kill -KILL "$child"
    elif [ "$rc" != 143 ] || ! cmp -s "$LAST" "$WORK/before" || [ -s "$WORK/log" ] || [ -s "$WORK/stdout" ]; then
        bad "$1: rc=$rc $(cat "$WORK/log")"; cp "$WORK/before" "$LAST"
    else ok "$1"; fi
}
d OK "$(c a OK x)" > "$WORK/in"
stop_case "SIGTERM обёртке прерывает прогон без записи" wrapper ""
stop_case "SIGTERM обёртке и doctor прерывает прогон без записи" both ""
stop_case "SIGTERM обёртке: потомок, игнорирующий сигнал, убит" wrapper "trap '' TERM;"
stop_case "SIGTERM обёртке и doctor: потомок, игнорирующий сигнал, убит" both "trap '' TERM;"

# Отличия от старой реализации.
# Doctor игнорирует SIGTERM: через 5 с SIGKILL.
BODY="trap '' TERM; while :; do sleep 0.1; done" NIDA_DOCTOR_TIMEOUT=0.2 timeout 20 env PATH="$WORK/bin:$PATH" "$SCHED" >/dev/null \
    && grep -q '"exit_code": 124' "$LAST" && ok "SIGKILL после игнорирования SIGTERM" || bad "нет SIGKILL"
echo '{"checks":5}' > "$LAST"
echo '{"checks":[]}' > "$WORK/in"
run >/dev/null && grep -q '"checks": \[\]' "$LAST" && ok "прошлые checks неверного типа игнорируются" || bad "checks: 5"

# Поставка и проверка тест-агента.
grep -q 'rust/bin/nida-doctor-scheduled' "$ROOT/scripts/build.sh" && grep -qx rust/bin/ "$ROOT/.gitignore" \
    && ok "сборка и .gitignore" || bad "сборка или .gitignore"
sed -n '/^    check "nida-doctor-scheduled-rust"/,/true.$/p' "$ROOT/rootfs/nida-test-agent.sh" \
    | sed "s#/usr/local/sbin/nida-doctor-scheduled#$SCHED#" > "$WORK/agent.sh"
( check() { shift; "$@"; }; . "$WORK/agent.sh" ) && ok "проверка тест-агента проходит" || bad "проверка тест-агента"
exit "$fail"
