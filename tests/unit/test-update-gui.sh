#!/usr/bin/env bash
# unit: update GUI — нет пакета / confirm / no-fb launcher (issue #58)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GUI="$ROOT/update/gui"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"; kill $SRV_PID 2>/dev/null || true' EXIT

# fake nida-update (не применять)
cat >"$TMP/fake-update" <<'EOF'
#!/usr/bin/env bash
echo "fake-update $*"
exit 0
EOF
chmod +x "$TMP/fake-update"

export NIDA_UPDATE_BIN="$TMP/fake-update"
export NIDA_UPDATE_PORT=18767
export NIDA_UPDATE_STATIC="$GUI/static"
export NIDA_UPDATE_DONE="$TMP/update-gui-done"
export NIDA_UPDATE_STATE="$TMP/state"
export NIDA_UPDATE_PKG=""
# пустой список USB
export PATH="$TMP/bin:$PATH"
mkdir -p "$TMP/bin"
cat >"$TMP/bin/lsblk" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$TMP/bin/lsblk"

python3 "$GUI/server.py" &
SRV_PID=$!
for _ in $(seq 1 50); do
    if python3 -c "import socket;s=socket.socket();s.settimeout(0.2);s.connect(('127.0.0.1',$NIDA_UPDATE_PORT))" 2>/dev/null; then
        break
    fi
    sleep 0.05
done

page="$(curl -fsS "http://127.0.0.1:${NIDA_UPDATE_PORT}/")"
echo "$page" | grep -q 'Пакет не найден'

# confirm с фиктивным файлом
touch "$TMP/nida-update-test.tar"
page="$(curl -fsS "http://127.0.0.1:${NIDA_UPDATE_PORT}/confirm?pkg=$TMP/nida-update-test.tar")"
echo "$page" | grep -q 'YES — применить'

# launcher без fb / без netsurf
unset NIDA_FB_SURFACE || true
out="$(bash "$GUI/launch-gui.sh" 2>&1)" && rc=0 || rc=$?
[ "$rc" = "2" ] || { echo "FAIL launch no-fb rc=$rc"; echo "$out"; exit 1; }
echo "$out" | grep -qE 'нет /dev/fb0|netsurf-fb не найден'

echo "PASS test-update-gui"
