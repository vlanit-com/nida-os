#!/usr/bin/env bash
# /usr/local/sbin/nida-doctor-scheduled — периодический запуск nida-doctor (issue #87).
# Запускается systemd-таймером (Debian) или cron (Alpine) раз в 5 минут.
# Пишет /var/lib/nida/doctor-last.json (атомарно, 0644) и в журнал (logger + stdout)
# шлёт только смену статуса проверки: новый FAIL/WARN и восстановление в OK.
# Код возврата самого скрипта: 0, если результат записан (FAIL диагностики — не сбой службы).
set -uo pipefail

# cron (busybox) запускает с урезанным PATH — подставляем полный, как в nida-test-agent.
export PATH="$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

DOCTOR_BIN="${NIDA_DOCTOR_BIN:-/usr/local/sbin/nida-doctor}"
STATE_DIR="${NIDA_DOCTOR_STATE_DIR:-/var/lib/nida}"
TIMEOUT_SEC="${NIDA_DOCTOR_TIMEOUT:-180}"

mkdir -p -m 0755 "$STATE_DIR" || exit 1

# Не допускаем параллельных прогонов (cron + ручной запуск / таймер).
exec 9>"$STATE_DIR/doctor-scheduled.lock" || exit 1
if command -v flock >/dev/null 2>&1; then
    flock -n 9 || exit 0
fi

RAW="$STATE_DIR/.doctor-raw.$$"
LOGS="$STATE_DIR/.doctor-logs.$$"
trap 'rm -f "$RAW" "$LOGS"' EXIT

rc=0
if command -v timeout >/dev/null 2>&1; then
    timeout "$TIMEOUT_SEC" "$DOCTOR_BIN" --json >"$RAW" 2>/dev/null || rc=$?
else
    "$DOCTOR_BIN" --json >"$RAW" 2>/dev/null || rc=$?
fi

python3 - "$STATE_DIR" "$RAW" "$rc" "$LOGS" <<'PY' || exit 1
import datetime
import json
import os
import sys
import tempfile

state_dir, raw_path, rc_s, logs_path = sys.argv[1:5]
rc = int(rc_s)
checked_at = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
last_path = os.path.join(state_dir, "doctor-last.json")

prev = {}
try:
    with open(last_path, encoding="utf-8") as f:
        loaded = json.load(f)
    if isinstance(loaded, dict):
        prev = loaded
except (OSError, ValueError):
    prev = {}

prev_statuses = {}
for c in prev.get("checks") or []:
    if isinstance(c, dict) and c.get("check"):
        prev_statuses[c["check"]] = c.get("status", "")

data = None
try:
    with open(raw_path, encoding="utf-8") as f:
        parsed = json.load(f)
    if isinstance(parsed, dict) and isinstance(parsed.get("checks"), list):
        data = parsed
except (OSError, ValueError):
    data = None

lines = []
if data is not None:
    checks = data["checks"]
    result = data.get("result")
    if result not in ("OK", "WARN", "FAIL"):
        statuses = [c.get("status") for c in checks if isinstance(c, dict)]
        result = "FAIL" if "FAIL" in statuses else "WARN" if "WARN" in statuses else "OK"
    doc = {
        "checked_at": checked_at,
        "host": data.get("host", ""),
        "status": result,
        "exit_code": rc,
        "checks": checks,
    }
    if "error" in prev:
        lines.append("RECOVERED doctor-json: nida-doctor --json снова вернул валидный JSON")
    for c in checks:
        if not isinstance(c, dict):
            continue
        name = c.get("check", "")
        cur = c.get("status", "")
        before = prev_statuses.get(name, "")
        desc = c.get("desc", "")
        if cur == "FAIL" and before != "FAIL":
            lines.append(f"FAIL {name}: {desc}")
        elif cur == "WARN" and before != "WARN":
            lines.append(f"WARN {name}: {desc}")
        elif before in ("FAIL", "WARN") and cur == "OK":
            lines.append(f"RECOVERED {name} (was {before}): {desc}")
else:
    status = "FAIL" if rc != 0 else "OK"
    prev_checks = prev.get("checks")
    doc = {
        "checked_at": checked_at,
        "host": prev.get("host", ""),
        "status": status,
        "exit_code": rc,
        "checks": list(prev_checks) if isinstance(prev_checks, list) else [],
        "error": "nida-doctor --json вернул невалидный JSON",
    }
    if status == "FAIL" and "error" not in prev:
        lines.append(f"FAIL doctor-json: nida-doctor --json завершился с кодом {rc}, JSON невалиден")

fd, tmp = tempfile.mkstemp(dir=state_dir, prefix=".doctor-last.", suffix=".tmp")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(doc, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.chmod(tmp, 0o644)
    os.replace(tmp, last_path)
except BaseException:
    try:
        os.unlink(tmp)
    except OSError:
        pass
    raise

with open(logs_path, "w", encoding="utf-8") as f:
    for line in lines:
        f.write(line + "\n")
PY

if [ -s "$LOGS" ]; then
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        if command -v logger >/dev/null 2>&1; then
            logger -t nida-doctor "$line" 2>/dev/null || true
        fi
        printf 'nida-doctor: %s\n' "$line"
    done < "$LOGS"
fi

exit 0
