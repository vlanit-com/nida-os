#!/usr/bin/env bash
# unit: nida-atc-password-heal пишет в лог причину неудачного входа без секретов.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1: $(cat "$TMP/out")"; fail=1; }
has() { grep -qF -- "$1" "$TMP/out" && ok "$2" || bad "$2"; }
hasnt() { grep -qF -- "$1" "$TMP/out" && bad "$2" || ok "$2"; }

mkdir -p "$TMP/bin" "$TMP/etc/nida" "$TMP/var/lib/nida"
printf 'S3cret/Pass' > "$TMP/etc/nida/atc-admin-password"
sed -E "s#(/etc/|/var/l|/opt/nida/)#$TMP\1#g" "$ROOT/rootfs/nida-atc-password-heal.sh" > "$TMP/heal.sh"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$TMP/bin/$1"; chmod +x "$TMP/bin/$1"; }
stub systemctl 'exit 0'
stub logger 'exit 0'
stub sleep 'exit 0'
stub podman 'echo "All services are fully loaded welcome"'
# Ответы на вход берутся по одному из очереди, последний повторяется.
stub curl "case \"\$*\" in
*auth:login*)
    n=\$(cat '$TMP/n'); n=\$((n + 1)); echo \$n > '$TMP/n'
    f='$TMP/r'\$n; [ -f \"\$f\" ] || f='$TMP/rlast'
    cat \"\$f\"; exit \"\${CURL_RC:-0}\" ;;
*general-settings*) printf '{\"result\":true}\nHTTP:200' ;;
*) exit 1 ;;
esac"

run() { echo 0 > "$TMP/n"; PATH="$TMP/bin:$PATH" bash "$TMP/heal.sh" > "$TMP/out" 2>&1; }
TOKEN=0123456789abcdef0123456789abcdef
printf '{"result":false,"data":{"refreshToken":"hidden-data"},"messages":{"error":["Wrong password S3cret\\/Pass for %s"]}}\nHTTP:401' "$TOKEN" > "$TMP/r1"
printf '{"result":true}\nHTTP:200' > "$TMP/rlast"

run; rc=$?
[ "$rc" = 1 ] && ok "вход не прошёл: exit 1" || bad "rc=$rc"
has "HTTP 401" "код ответа в логе"
has "Wrong password" "текст ошибки в логе"
hasnt "S3cret" "пароль скрыт"
hasnt "$TOKEN" "токен в тексте скрыт"
hasnt "hidden-data" "поле data не пишется"
has "HTTP 200" "другой ответ в логе"
[ "$(grep -c 'HTTP 200' "$TMP/out")" = 1 ] && ok "одинаковые ошибки не повторяются" || bad "повтор одинаковых ошибок"

printf '<html>S3cret/Pass</html>\nHTTP:502' > "$TMP/r1"
run
has "HTTP 502" "код ответа без JSON"
hasnt "S3cret" "тело без JSON не пишется"

printf '\nHTTP:000' > "$TMP/r1"
printf '{"data":{"accessToken":"t"}}\nHTTP:200' > "$TMP/rlast"
run; rc=$?
[ "$rc" = 0 ] && ok "успех со второй попытки: exit 0" || bad "rc=$rc"
has "HTTP 000" "сетевая ошибка в логе"

printf '\nHTTP:000' > "$TMP/rlast"
CURL_RC=28 run
has "curl 28" "код ошибки curl в логе"
exit "$fail"
