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
    echo '{"box_token": "BOXTOK999-leak"}'
    echo "{'token': 'SINGLETOK888-leak'}"
} >"$FAKE/var/log/journal.txt"

OUT="$TMP/bundle.tar.gz"
NIDA_DEBUG_ROOT="$FAKE" NIDA_DEBUG_OUT="$OUT" bash "$DBG" --out "$OUT" >/dev/null

[ -s "$OUT" ] || { echo "FAIL: нет архива"; exit 1; }

listing="$(tar -tzf "$OUT")"
printf '%s\n' "$listing" | grep -Eq 'atc-admin-password|\.sealed$|shadow|wg-box.conf' && {
    echo "FAIL: запрещённое имя в архиве"; echo "$listing"; exit 1
}

body="$(tar -xOzf "$OUT")"
for leak in "$SECRET_PW" "$WG_PRIV" "$TOKEN" "$SEALED" "BOXTOK999-leak" "SINGLETOK888-leak"; do
    case "$body" in
        *"$leak"*) echo "FAIL: секрет найден в архиве: $leak"; exit 1 ;;
    esac
done

# --out без значения — код 2, а не падение set -u с кодом 1
rc=0
NIDA_DEBUG_ROOT="$FAKE" bash "$DBG" --out >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || { echo "FAIL: --out без значения вернул $rc, ожидался 2"; exit 1; }

# Предсозданная символическая ссылка в /var/tmp не должна перезаписывать цель
VICTIM="$TMP/victim.txt"
printf 'keep-me\n' >"$VICTIM"
LINKOUT="$TMP/out-link.tar.gz"
ln -s "$VICTIM" "$LINKOUT"
NIDA_DEBUG_ROOT="$FAKE" NIDA_DEBUG_OUT="$LINKOUT" bash "$DBG" --out "$LINKOUT" >/dev/null || true
[ "$(cat "$VICTIM")" = "keep-me" ] || { echo "FAIL: nida-debug перезаписал цель симлинка"; exit 1; }
[ ! -L "$LINKOUT" ] || { echo "FAIL: --out остался симлинком"; exit 1; }
[ "$(stat -c %a "$LINKOUT" 2>/dev/null)" = "600" ] || { echo "FAIL: режим итогового архива не 600"; exit 1; }

# Пост-проверка PrivateKey должна находить ключ на стыке файлов в большом архиве (pipefail/SIGPIPE)
FAKE2="$TMP/root2"
mkdir -p "$FAKE2/etc/nida" "$FAKE2/var/log"
printf '%s' "$SECRET_PW" >"$FAKE2/etc/nida/atc-admin-password"
python3 - "$FAKE2" <<'PY'
import os, sys
root = sys.argv[1]
chunk = "x" * 1000 + "\n"
for rel in ("etc/os-release", "etc/hostname", "var/log/journal.txt"):
    with open(os.path.join(root, rel), "w") as f:
        f.write("=UnitLeakKey987654\n")
        for _ in range(1200):
            f.write(chunk)
        f.write("\nPrivateKey")
PY
OUT2="$TMP/bundle-leak.tar.gz"
rc=0
NIDA_DEBUG_ROOT="$FAKE2" NIDA_DEBUG_OUT="$OUT2" bash "$DBG" --out "$OUT2" >/dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || { echo "FAIL: пост-проверка пропустила PrivateKey в большом архиве"; exit 1; }
[ ! -e "$OUT2" ] || { echo "FAIL: архив с утечкой остался на диске"; exit 1; }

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
# Busybox mktemp требует X в конце шаблона: без суффикса .tar.gz после XXXXXX.
grep -q 'mktemp /tmp/nida-debug-XXXXXX)' "$ROOT/rootfs/nida-test-agent.sh" \
    || { echo "FAIL: mktemp шаблон должен заканчиваться на XXXXXX для busybox"; exit 1; }
! grep -q 'mktemp /tmp/nida-debug-[^ "]*XXXXXX\.' "$ROOT/rootfs/nida-test-agent.sh" \
    || { echo "FAIL: суффикс после XXXXXX ломает busybox mktemp"; exit 1; }


echo "PASS test-nida-debug"
