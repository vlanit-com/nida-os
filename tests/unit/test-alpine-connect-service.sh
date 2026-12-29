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
slp_pid="$(pgrep -P "$pid" sleep 2>/dev/null | head -1 || true)"
kill "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true
proc_alive() {
    [ -n "$1" ] || return 1
    kill -0 "$1" 2>/dev/null || return 1
    # Zombie уже убит — только ждёт reaping от PID 1.
    ! ps -o stat= -p "$1" 2>/dev/null | grep -q '^Z'
}
for _ in $(seq 1 30); do
    proc_alive "$slp_pid" || break
    sleep 0.05
done
if proc_alive "$slp_pid"; then
    echo "FAIL: после остановки wrapper остался фоновый sleep $slp_pid"
    kill -9 "$slp_pid" 2>/dev/null || true
    exit 1
fi

# Службу остановили во время ожидания кода: дочерний connect не должен остаться сиротой.
cat >"$FAKE" <<EOF
#!/bin/sh
echo \$\$ >"$TMP/child.pid"
exec sleep 30
EOF
chmod +x "$FAKE"
child_pid=""
cleanup_children() {
    kill "$pid" "$child_pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    rm -rf "$TMP"
}
trap cleanup_children EXIT

NIDA_ONBOARD_BIN="$FAKE" "$WRAP" &
pid=$!
for _ in $(seq 1 20); do
    [ -s "$TMP/child.pid" ] && break
    sleep 0.05
done
child_pid="$(cat "$TMP/child.pid" 2>/dev/null || true)"
[ -n "$child_pid" ] || { echo "FAIL: дочерний connect не стартовал"; exit 1; }

kill -TERM "$pid"
wait "$pid" 2>/dev/null || true
for _ in $(seq 1 20); do
    kill -0 "$child_pid" 2>/dev/null || break
    sleep 0.05
done
if kill -0 "$child_pid" 2>/dev/null; then
    echo "FAIL: после SIGTERM службы nida-onboard connect остался сиротой (pid $child_pid)"
    exit 1
fi
trap - EXIT

# Ненулевой выход connect: wrapper возвращает его, чтобы supervise-daemon перезапустил службу.
cat >"$FAKE" <<'EOF'
#!/bin/sh
exit 7
EOF
chmod +x "$FAKE"
rc=0
NIDA_ONBOARD_BIN="$FAKE" "$WRAP" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 7 ] || { echo "FAIL: wrapper вернул $rc при выходе connect=7"; exit 1; }

echo "PASS test-alpine-connect-service"
