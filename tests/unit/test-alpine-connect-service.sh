#!/usr/bin/env bash
# unit: Alpine connect не должен отдавать supervise-daemon процесс, который выходит 0.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OPENRC="$ROOT/rootfs/alpine/nida-onboard-connect.openrc"
WRAP="$ROOT/rootfs/alpine/nida-onboard-connect-run"

grep -q 'nida-onboard-connect-run' "$OPENRC"
grep -q -- '--stdout /dev/console' "$OPENRC"
grep -q -- '--stderr /dev/console' "$OPENRC"
grep -q 'nida-onboard-connect-run' "$ROOT/scripts/alpine/10-golden-rootfs.sh"

[ -x "$WRAP" ] || { echo "FAIL: нет $WRAP"; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FAKE="$TMP/nida-onboard"
cat >"$FAKE" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$FAKE"

# wrapper после успешного connect должен остаться живым
NIDA_ONBOARD_BIN="$FAKE" "$WRAP" &
pid=$!
sleep 0.4
if ! kill -0 "$pid" 2>/dev/null; then
    echo "FAIL: после успешного connect процесс службы завершился"
    exit 1
fi
kill "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true

echo "PASS test-alpine-connect-service"
