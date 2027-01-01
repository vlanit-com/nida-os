#!/usr/bin/env bash
# unit: nida-clock до старта туннеля. Часы машины не меняются: date -s,
# hwclock, curl и timedatectl заменены заглушками. Нужны Linux и GNU date.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fail=0
ok()  { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

BIN="$WORK/bin"; mkdir -p "$BIN"; REAL="$(command -v date)"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$BIN/$1"; chmod +x "$BIN/$1"; }
stub timedatectl 'echo "$NTP"'
stub hwclock 'echo "hwclock $*" >> "$CALLS"'
stub date "case \"\$*\" in *-s*) echo \"set \$*\" >> \"\$CALLS\" ;; *) exec $REAL \"\$@\" ;; esac"
stub curl "echo \"\$*\" >> \"\$CURL\"; [ -n \"\$AHEAD\" ] || exit 7; printf 'HTTP/2 200\\r\\ndate: %s\\r\\n\\r\\n' \"\$(LC_ALL=C $REAL -u -d \"@\$((\$($REAL +%s) - AHEAD))\" '+%a, %d %b %Y %H:%M:%S GMT')\""
export PATH="$BIN:$PATH" CALLS="$WORK/calls" CURL="$WORK/curl" NIDA_CLOCK_WAIT=2 NIDA_CLOCK_NTP=1 NIDA_PORTAL_URL_FILE="$WORK/url"
echo "https://portal.example/" > "$WORK/url"
run() { : > "$CALLS"; : > "$CURL"; NTP="$1" AHEAD="$2" bash "$ROOT/rootfs/nida-clock" 2>&1; }

out="$(run yes 14400)"; rc=$?
{ [ "$rc" = 0 ] && [ ! -s "$CALLS" ] && [[ "$out" == *"сервер времени)"* ]]; } && ok "сервер времени ответил" || bad "ntp: $rc $out"
out="$(run no 3)"; rc=$?
{ [ "$rc" = 0 ] && [ ! -s "$CALLS" ] && [[ "$out" == *"(портал)"* ]]; } && ok "портал согласен с часами" || bad "портал: $rc $out"
out="$(run no 14400)"; rc=$?
{ [ "$rc" = 0 ] && grep -q '^set ' "$CALLS" && grep -q -- '--systohc --utc' "$CALLS"; } && ok "4 часа вперёд: время взято у портала" || bad "4 часа: $rc $out"
set_to="$(sed -n 's/^set .*@\([0-9]*\).*/\1/p' "$CALLS")"
diff=$(( $("$REAL" +%s) - 14400 - ${set_to:-0} ))
[ "${diff#-}" -le 5 ] && ok "часы ставятся на время портала" || bad "поставлено $set_to, расхождение $diff"
out="$(run no "")"; rc=$?
{ [ "$rc" = 0 ] && [ ! -s "$CALLS" ] && [[ "$out" == *"не ответили"* ]]; } && ok "никто не ответил: туннель стартует" || bad "тишина: $rc $out"
grep -q -- "--proto =https" "$CURL" && ok "время берётся только по HTTPS" || bad "curl без --proto =https"

conf="$ROOT/rootfs/wg-quick@wg-box.service.d/10-nida.conf"
grep -q '^ExecStartPre=-/usr/local/sbin/nida-clock$' "$conf" && ok "туннель зовёт nida-clock" || bad "10-nida.conf без nida-clock"
limit="$(sed -n 's/^TimeoutStartSec=//p' "$conf")"; wait="$(sed -n 's/^WAIT="${NIDA_CLOCK_WAIT:-\([0-9]*\)}".*/\1/p' "$ROOT/rootfs/nida-clock")"
[ "$((wait + 10))" -lt "$limit" ] && ok "ожидание ($wait с) меньше TimeoutStartSec ($limit с)" || bad "ожидание $wait, лимит $limit"
grep -q 'usr/local/sbin/nida-clock' "$ROOT/scripts/10-golden-rootfs.sh" && ok "nida-clock в образе" || bad "nida-clock нет в golden"
exit "$fail"
