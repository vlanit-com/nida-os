#!/usr/bin/env bash
# unit: nida-update проверяет подпись программой gpgv, она должна быть в обоих
# образах; без неё сообщение называет причину, а не «подпись НЕВЕРНА»
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

for s in scripts/10-golden-rootfs.sh scripts/alpine/10-golden-rootfs.sh; do
    if grep -vE '^[[:space:]]*#' "$ROOT/$s" | grep -qwE 'gpgv'; then
        ok "$s: gpgv в списке пакетов"
    else
        bad "$s: нет gpgv, nida-update отклонит любой пакет"
    fi
done

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
R="$TMP/root"
mkdir -p "$R/etc/nida" "$R/var/log" "$TMP/bin"
touch "$R/etc/nida/release.pub" "$TMP/pkg.tar" "$TMP/pkg.tar.asc"
sed -E "s#(/etc/|/var/l|/opt/nida/)#$R\1#g" "$ROOT/snapshots/nida-update" > "$TMP/nida-update"
# PATH только с нужными командами: gpgv хоста в него не попадает.
for c in bash date tee grep; do ln -s "$(command -v "$c")" "$TMP/bin/$c"; done
run() { PATH="$TMP/bin" bash "$TMP/nida-update" "$TMP/pkg.tar" </dev/null 2>&1; }

out="$(run)" && rc=0 || rc=$?
if [ "$rc" = 2 ] && [[ "$out" == *"нет программы gpgv"* ]] && [[ "$out" != *НЕВЕРНА* ]]; then
    ok "nida-update без gpgv называет причину"
else
    bad "nida-update без gpgv: rc=$rc $out"
fi

printf '#!/bin/sh\necho "$@" > "%s/gpgv.args"\nexit 1\n' "$TMP" > "$TMP/bin/gpgv"
chmod +x "$TMP/bin/gpgv"
out="$(run)" && rc=0 || rc=$?
if [ "$rc" = 2 ] && [[ "$out" == *"подпись пакета НЕВЕРНА"* ]] \
    && [ "$(cat "$TMP/gpgv.args" 2>/dev/null)" = "--keyring $R/etc/nida/release.pub $TMP/pkg.tar.asc $TMP/pkg.tar" ]; then
    ok "nida-update отклоняет пакет с неверной подписью"
else
    bad "nida-update с неверной подписью: rc=$rc $out"
fi

exit $fail
