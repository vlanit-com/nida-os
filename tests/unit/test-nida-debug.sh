#!/usr/bin/env bash
# unit: nida-debug не кладёт секреты в архив и ничего не загружает.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

DBG="$ROOT/rootfs/nida-debug"
[ -x "$DBG" ] || chmod +x "$DBG"

FAKE="$TMP/root"
mkdir -p "$FAKE/etc/nida/onboard" "$FAKE/etc/wireguard" "$FAKE/var/log" \
    "$FAKE/usr/local/sbin"

SECRET_PW='unit-test-atc-password-not-real'
WG_PRIV='unitTestWgPrivateKeyMaterial000000000000='
TOKEN='unit-test-box-token-value'
SEALED='sealed-blob-must-not-leak-0123456789'

printf '%s' "$SECRET_PW" >"$FAKE/etc/nida/atc-admin-password"
chmod 600 "$FAKE/etc/nida/atc-admin-password"
printf 'PrivateKey = %s\n' "$WG_PRIV" >"$FAKE/etc/wireguard/wg-box.conf"
printf '%s' "$TOKEN" >"$FAKE/etc/nida/onboard/box_token.sealed"
printf '%s' "$SEALED" >"$FAKE/etc/nida/onboard/wg_private.sealed"
printf 'root-hash-not-real\n' >"$FAKE/etc/shadow"
printf 'PRETTY_NAME="Nida OS unit"\n' >"$FAKE/etc/os-release"
printf 'nida-unit\n' >"$FAKE/etc/hostname"
# журнал нарочно содержит секреты — архив должен их вычистить
{
    echo "boot ok"
    echo "password=$SECRET_PW"
    echo "PrivateKey = $WG_PRIV"
    echo "token=$TOKEN"
    echo "Authorization: Bearer $TOKEN"
    echo "{\"token\": \"$TOKEN\"}"
    echo "WEB_ADMIN_PASSWORD=$SECRET_PW"
} >"$FAKE/var/log/journal.txt"

OUT="$TMP/bundle.tar.gz"
NIDA_DEBUG_ROOT="$FAKE" NIDA_DEBUG_OUT="$OUT" bash "$DBG" --out "$OUT" >/dev/null

[ -s "$OUT" ] || { echo "FAIL: нет архива"; exit 1; }

listing="$(tar -tzf "$OUT")"
printf '%s\n' "$listing" | grep -Eq 'atc-admin-password|\.sealed$|shadow|wg-box.conf' && {
    echo "FAIL: запрещённое имя в архиве"; echo "$listing"; exit 1
}

body="$(tar -xOzf "$OUT")"
for leak in "$SECRET_PW" "$WG_PRIV" "$TOKEN" "$SEALED"; do
    printf '%s' "$body" | grep -F -q -- "$leak" && {
        echo "FAIL: секрет найден в архиве"; exit 1
    }
done

# команда не должна содержать curl/wget
grep -Eq '(^|[^[:alnum:]])(curl|wget)[[:space:]]' "$DBG" && {
    echo "FAIL: nida-debug не должен ходить в сеть"; exit 1
}

# пароль АТС не должен попадать в argv: cmdline читает любой локальный пользователь
grep -Eq 'python3 -c .*"\$\{ATC_PW' "$DBG" && {
    echo "FAIL: пароль АТС передан python через argv"; exit 1
}
grep -Eq 'grep -F .*\$ATC_PW' "$DBG" && {
    echo "FAIL: пароль АТС передан grep через argv"; exit 1
}

grep -q 'nida-debug' "$ROOT/scripts/10-golden-rootfs.sh"
grep -q 'nida-debug' "$ROOT/scripts/alpine/10-golden-rootfs.sh"
grep -q 'nida-lock-atc-data.sh' "$ROOT/scripts/10-golden-rootfs.sh"
grep -q 'nida-lock-atc-data.sh' "$ROOT/scripts/alpine/10-golden-rootfs.sh"
grep -q 'nida-debug-no-secrets' "$ROOT/rootfs/nida-test-agent.sh"

echo "PASS test-nida-debug"
