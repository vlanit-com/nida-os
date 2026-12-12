#!/usr/bin/env bash
# unit: doctor GUI — JSON→HTML + launcher без fb (issue #56)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GUI="$ROOT/doctor/gui"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"; kill $SRV_PID 2>/dev/null || true' EXIT

cat >"$TMP/fake-doctor.sh" <<'EOF'
#!/usr/bin/env bash
# чуть задержки — проверить progress page
sleep 0.3
cat <<'JSON'
{
  "host": "nida-test",
  "result": "FAIL",
  "checks": [
    {"group":"system","check":"hostname","status":"OK","desc":"hostname задан","hint":"hostnamectl ..."},
    {"group":"system","check":"timesyncd","status":"FAIL","desc":"синхронизация времени","hint":"systemctl enable --now systemd-timesyncd"},
    {"group":"disks","check":"lvm-mirror-health","status":"WARN","desc":"зеркало","hint":"lvs -a"},
    {"group":"network","check":"dns-resolve","status":"SKIP","desc":"DNS","hint":""}
  ]
}
JSON
EOF
chmod +x "$TMP/fake-doctor.sh"

export NIDA_DOCTOR_CMD="$TMP/fake-doctor.sh"
export NIDA_DOCTOR_PORT=18766
export NIDA_DOCTOR_STATIC="$GUI/static"
export NIDA_DOCTOR_DONE="$TMP/doctor-gui-done"

python3 "$GUI/server.py" &
SRV_PID=$!
for _ in $(seq 1 50); do
    if python3 -c "import socket;s=socket.socket();s.settimeout(0.2);s.connect(('127.0.0.1',$NIDA_DOCTOR_PORT))" 2>/dev/null; then
        break
    fi
    sleep 0.05
done

# progress или сразу сводка
first="$(curl -fsS "http://127.0.0.1:${NIDA_DOCTOR_PORT}/" || true)"
echo "$first" | grep -qE 'Итог: FAIL|Идёт проверка'

# дождаться готовой сводки
OVERVIEW=""
for _ in $(seq 1 40); do
    OVERVIEW="$(curl -fsS "http://127.0.0.1:${NIDA_DOCTOR_PORT}/")"
    echo "$OVERVIEW" | grep -q 'Итог: FAIL' && break
    sleep 0.1
done
echo "$OVERVIEW" | grep -q 'Итог: FAIL'
echo "$OVERVIEW" | grep -q 'system'
echo "$OVERVIEW" | grep -q 'WARN'
echo "$OVERVIEW" | grep -q 'Только FAIL/WARN'
echo "$OVERVIEW" | grep -q '/group/system'

FILT="$(curl -fsS "http://127.0.0.1:${NIDA_DOCTOR_PORT}/?fail=1")"
echo "$FILT" | grep -q 'timesyncd'
echo "$FILT" | grep -q 'lvm-mirror-health'
# hostname OK не в списке проблем (карточки)
echo "$FILT" | grep -q 'Проблемы'
! echo "$FILT" | grep -q 'hostname задан'

GROUP="$(curl -fsS "http://127.0.0.1:${NIDA_DOCTOR_PORT}/group/system")"
echo "$GROUP" | grep -q 'timesyncd'
echo "$GROUP" | grep -q 'FAIL'
echo "$GROUP" | grep -q 'systemctl enable --now systemd-timesyncd'
echo "$GROUP" | grep -q 'hostname'

# launcher без fb → exit 2
set +e
out="$(NIDA_FB_SURFACE= bash "$GUI/launch-gui.sh" 2>&1)"
rc=$?
set -e
[ "$rc" -eq 2 ]
echo "$out" | grep -q 'nida-doctor'

echo "PASS test-doctor-gui"
