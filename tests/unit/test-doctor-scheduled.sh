#!/usr/bin/env bash
# tests/unit/test-doctor-scheduled.sh — unit-тесты периодического nida-doctor (issue #87).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
WRAPPER="$ROOT/rust/bin/nida-doctor-scheduled"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail=0
ok()  { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

MOCKBIN="$WORK/bin"
mkdir -p "$MOCKBIN"
export LOGGER_OUT="$WORK/logger.log"
cat > "$MOCKBIN/logger" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$LOGGER_OUT"
EOF
chmod +x "$MOCKBIN/logger"

cat > "$WORK/fake-doctor" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" != "--json" ]; then
    echo "fake-doctor: ожидался --json" >&2
    exit 2
fi
if [ -n "${FAKE_COUNTER:-}" ]; then
    n="$(cat "$FAKE_COUNTER" 2>/dev/null || echo 0)"
    echo $((n + 1)) > "$FAKE_COUNTER"
fi
if [ -n "${FAKE_SLEEP:-}" ]; then
    sleep "$FAKE_SLEEP"
fi
if [ "${FAKE_INVALID:-0}" = "1" ]; then
    echo 'not-json{'
else
    cat "$FAKE_JSON"
fi
exit "${FAKE_RC:-0}"
EOF
chmod +x "$WORK/fake-doctor"

mk_case() {
    # mk_case <file> <overall> <mirror_status> <space_status>
    python3 - "$1" "$2" "$3" "$4" <<'PY'
import json, sys
path, overall, m, s = sys.argv[1:5]
doc = {
    "host": "nida-test",
    "result": overall,
    "checks": [
        {"group": "disks", "check": "lvm-mirror-health", "status": m,
         "desc": "LVM-зеркало" if m == "OK" else "LVM-зеркало деградировано: не хватает диска", "hint": "lvs"},
        {"group": "disks", "check": "disk-space", "status": s,
         "desc": "свободное место System и Data (>10%)", "hint": "df -h"},
    ],
}
with open(path, "w", encoding="utf-8") as f:
    json.dump(doc, f, ensure_ascii=False)
PY
}

export FAKE_JSON="$WORK/case.json" FAKE_RC=0 FAKE_COUNTER="" FAKE_SLEEP="" FAKE_INVALID=0
STATE="$WORK/state"

run_sched() {
    PATH="$MOCKBIN:$PATH" \
    NIDA_DOCTOR_BIN="$WORK/fake-doctor" \
    NIDA_DOCTOR_STATE_DIR="$STATE" \
    NIDA_DOCTOR_TIMEOUT=30 \
        "$WRAPPER"
}

check_json() {
    # check_json <expected_status> <expected_rc> <label>
    python3 - "$STATE/doctor-last.json" "$1" "$2" <<'PY'
import datetime, json, sys
path, st, rc = sys.argv[1], sys.argv[2], int(sys.argv[3])
d = json.load(open(path, encoding="utf-8"))
assert d["status"] == st, d
assert d["exit_code"] == rc, d
ts = datetime.datetime.fromisoformat(d["checked_at"])
assert ts.tzinfo is not None, d["checked_at"]
assert isinstance(d["checks"], list), d
PY
}

log_count() {
    [ -f "$LOGGER_OUT" ] && wc -l < "$LOGGER_OUT" || echo 0
}

# 1. OK -> WARN -> WARN (без дубля) -> FAIL -> FAIL (без дубля) -> OK (recoveries) -> OK
mk_case "$FAKE_JSON" OK OK OK
if run_sched && [ "$(log_count)" = 0 ] && check_json OK 0; then
    [ "$(stat -c %a "$STATE/doctor-last.json")" = "644" ] \
        && ok "первый OK: файл 0644, валидный JSON с checked_at/статусом, журнал пуст" \
        || bad "права doctor-last.json не 0644"
else
    bad "первый OK прогон"
fi

FIRST_TS="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["checked_at"])' "$STATE/doctor-last.json")"
sleep 1

mk_case "$FAKE_JSON" WARN WARN OK
if run_sched && [ "$(log_count)" = 1 ] && check_json WARN 0 \
   && grep -q 'WARN lvm-mirror-health:' "$LOGGER_OUT"; then
    ok "OK -> WARN: статус WARN в файле, 1 строка WARN в журнале"
else
    bad "переход OK -> WARN"
fi

NEW_TS="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["checked_at"])' "$STATE/doctor-last.json")"
[ "$NEW_TS" != "$FIRST_TS" ] && ok "checked_at обновляется между прогонами" || bad "checked_at не изменился"

run_sched
[ "$(log_count)" = 1 ] && ok "повторный WARN без смены статуса не дублируется" || bad "дубль WARN: $(log_count)"

mk_case "$FAKE_JSON" FAIL WARN FAIL
FAKE_RC=1
if run_sched && [ "$(log_count)" = 2 ] && check_json FAIL 1 \
   && tail -1 "$LOGGER_OUT" | grep -q 'FAIL disk-space:'; then
    ok "новый FAIL: файл status=FAIL exit_code=1 (сам скрипт rc=0), +1 строка FAIL"
else
    bad "переход в FAIL"
fi

run_sched
[ "$(log_count)" = 2 ] && ok "повторный FAIL не дублируется" || bad "дубль FAIL: $(log_count)"

mk_case "$FAKE_JSON" OK OK OK
FAKE_RC=0
run_sched
if [ "$(log_count)" = 4 ] && check_json OK 0 \
   && tail -2 "$LOGGER_OUT" | grep -q 'RECOVERED lvm-mirror-health (was WARN):' \
   && tail -2 "$LOGGER_OUT" | grep -q 'RECOVERED disk-space (was FAIL):'; then
    ok "возврат в OK: оба восстановления залогированы по одному разу"
else
    bad "восстановление FAIL/WARN -> OK: $(tail -3 "$LOGGER_OUT" 2>/dev/null)"
fi

run_sched
[ "$(log_count)" = 4 ] && ok "повторный OK не пишет лишнего в журнал" || bad "дубль recovery"

# 2. Сбой doctor (невалидный JSON, rc!=0) и восстановление
STATE="$WORK/state-broken"
FAKE_INVALID=1 FAKE_RC=1
mk_case "$FAKE_JSON" FAIL WARN FAIL
run_sched
python3 - "$STATE/doctor-last.json" <<'PY' \
    && ok "невалидный вывод doctor: атомарно записан JSON с error и status=FAIL" || bad "невалидный JSON от doctor"
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["status"] == "FAIL" and d["exit_code"] == 1 and d.get("error")
PY
grep -q 'FAIL doctor-json:' "$LOGGER_OUT" || bad "нет строки FAIL doctor-json в журнале"
run_sched
[ "$(grep -c 'FAIL doctor-json:' "$LOGGER_OUT")" = 1 ] || bad "дубль FAIL doctor-json"
FAKE_INVALID=0 FAKE_RC=0
mk_case "$FAKE_JSON" OK OK OK
run_sched
grep -q 'RECOVERED doctor-json:' "$LOGGER_OUT" && ok "восстановление после сбоя doctor залогировано" \
    || bad "нет RECOVERED doctor-json"

# 2b. Статусы реальных проверок переживают прогон с невалидным JSON / timeout
STATE="$WORK/state-carry"
export LOGGER_OUT="$WORK/logger-carry.log"
FAKE_INVALID=0 FAKE_RC=1
mk_case "$FAKE_JSON" FAIL FAIL OK
run_sched
FAKE_INVALID=1 FAKE_RC=124
run_sched
FAKE_INVALID=0 FAKE_RC=1
run_sched
n_real_fail=$(grep -c 'FAIL lvm-mirror-health:' "$LOGGER_OUT" || true)
n_json_fail=$(grep -c 'FAIL doctor-json:' "$LOGGER_OUT" || true)
n_json_rec=$(grep -c 'RECOVERED doctor-json:' "$LOGGER_OUT" || true)
if [ "$n_real_fail" = 1 ] && [ "$n_json_fail" = 1 ] && [ "$n_json_rec" = 1 ]; then
    ok "FAIL -> невалидный JSON (timeout) -> тот же FAIL: реальный FAIL и FAIL doctor-json по одному разу"
else
    bad "carry FAIL через сбой JSON: real_fail=$n_real_fail json_fail=$n_json_fail json_rec=$n_json_rec"
fi

# 2c. Проверка, восстановившаяся во время сбоя doctor, даёт ровно один RECOVERED
STATE="$WORK/state-carry-rec"
export LOGGER_OUT="$WORK/logger-carry-rec.log"
FAKE_INVALID=0 FAKE_RC=1
mk_case "$FAKE_JSON" FAIL FAIL OK
run_sched
FAKE_INVALID=1 FAKE_RC=1
run_sched
FAKE_INVALID=0 FAKE_RC=0
mk_case "$FAKE_JSON" OK OK OK
run_sched
n_real_fail=$(grep -c 'FAIL lvm-mirror-health:' "$LOGGER_OUT" || true)
n_real_rec=$(grep -c 'RECOVERED lvm-mirror-health' "$LOGGER_OUT" || true)
n_json_rec=$(grep -c 'RECOVERED doctor-json:' "$LOGGER_OUT" || true)
if [ "$n_real_fail" = 1 ] && [ "$n_real_rec" = 1 ] && [ "$n_json_rec" = 1 ]; then
    ok "FAIL -> невалидный JSON -> OK: один RECOVERED проверки и один RECOVERED doctor-json без повторного FAIL"
else
    bad "carry recovery через сбой JSON: real_fail=$n_real_fail real_rec=$n_real_rec json_rec=$n_json_rec"
fi
export LOGGER_OUT="$WORK/logger.log"
FAKE_INVALID=0 FAKE_RC=0

# 3. Не перекрываются параллельные прогоны (flock)
STATE="$WORK/state-lock"
export FAKE_COUNTER="$WORK/doctor-calls" FAKE_SLEEP=2
rm -f "$FAKE_COUNTER"
run_sched &
bg=$!
sleep 0.4
run_sched
wait "$bg"
if [ "$(cat "$FAKE_COUNTER" 2>/dev/null || echo 0)" = 1 ]; then
    ok "параллельный запуск заблокирован flock (doctor вызван один раз)"
else
    bad "перекрытие запусков: calls=$(cat "$FAKE_COUNTER" 2>/dev/null)"
fi
export FAKE_COUNTER="" FAKE_SLEEP=""
STATE="$WORK/state"

# 4. Конфигурация systemd / cron / golden / live / тест-агент
T="$ROOT/rootfs/nida-doctor-scheduled.timer"
S="$ROOT/rootfs/nida-doctor-scheduled.service"
grep -q '^OnUnitActiveSec=5min$' "$T" && grep -q '^Persistent=true$' "$T" \
    && grep -q '^Unit=nida-doctor-scheduled.service$' "$T" \
    && grep -q '^WantedBy=timers.target$' "$T" \
    && ok "таймер: OnUnitActiveSec=5min, Persistent=true, [Install] timers.target" \
    || bad "параметры .timer"
grep -q '^Type=oneshot$' "$S" && grep -q '^ExecStart=/usr/local/sbin/nida-doctor-scheduled$' "$S" \
    && ok "service: Type=oneshot с правильным ExecStart" || bad "параметры .service"

G="$ROOT/scripts/10-golden-rootfs.sh"
python3 - "$G" <<'PY' \
    && ok "Debian golden: ставит бинарник 0755 и юниты 0644, включает таймер" || bad "установка в Debian golden"
import sys
t = open(sys.argv[1], encoding="utf-8").read()
assert 'rust/bin/nida-doctor-scheduled" \\\n    "$ROOTFS/usr/local/sbin/nida-doctor-scheduled"' in t
assert 'install -D -m 0755 "$PROJECT_ROOT/rust/bin/nida-doctor-scheduled"' in t
assert 'rootfs/nida-doctor-scheduled.service"' in t and 'install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-doctor-scheduled.service"' in t
assert 'install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-doctor-scheduled.timer"' in t
assert 'nida-doctor-scheduled.timer; do' in t
assert 'util-linux' in t
PY

grep -q '^enable nida-doctor-scheduled.timer$' "$ROOT/rootfs/99-nida.preset" \
    && ok "99-nida.preset включает таймер" || bad "preset без таймера"
if grep -q 'nida-doctor-scheduled' "$ROOT/live/99-nida-live.preset" "$ROOT/scripts/20-live-rootfs.sh"; then
    bad "таймер попадает в live-установщик Debian"
else
    ok "Debian live без периодического doctor"
fi

grep -q '^*/5 \* \* \* \* /usr/local/sbin/nida-doctor-scheduled$' "$ROOT/rootfs/alpine/nida-crontab-root" \
    && grep -q 'nida-crontab-root' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
    && grep -q 'rootfs/alpine/nida-doctor-scheduled.sh' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
    && grep -q '/runlevels/default/crond' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
    && ok "Alpine: crontab */5 и crond в default runlevel" || bad "Alpine cron/golden"
grep -q 'rm -f /live/etc/crontabs/root' "$ROOT/scripts/alpine/20-live-rootfs.sh" \
    && grep -q '/live/etc/runlevels/default/crond' "$ROOT/scripts/alpine/20-live-rootfs.sh" \
    && ok "Alpine live очищает crontab и crond из golden" || bad "Alpine live содержит cron doctor"

AG="$ROOT/rootfs/nida-test-agent.sh"
[ "$(grep -c 'check "doctor-scheduled"' "$AG")" = "1" ] \
    && ok "тест-агент: одна проверка id doctor-scheduled" || bad "число id doctor-scheduled != 1"

for f in "$ROOT/rootfs/alpine/nida-doctor-scheduled.sh" "$AG" "$G" "$ROOT/scripts/alpine/10-golden-rootfs.sh" "$ROOT/scripts/alpine/20-live-rootfs.sh"; do
    bash -n "$f" || bad "bash -n $f"
done

# Sanity-проверки OpenRC runlevel симлинков должны работать снаружи chroot.
grep -q 'test -L "$R/etc/runlevels/default/crond"' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
    && ok "sanity crond symlink через test -L" || bad "sanity crond без test -L"
grep -q 'test -f "$R/etc/init.d/crond"' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
    && ok "sanity цели crond внутри rootfs" || bad "нет проверки цели crond"
! grep -q 'test -e "$R/etc/runlevels/' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
    && ok "нет test -e на абсолютные runlevel симлинки" || bad "test -e на runlevel ломает chroot"

exit $fail
