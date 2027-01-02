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

have="$(grep -n 'command -v gpgv' "$ROOT/snapshots/nida-update" | head -1 | cut -d: -f1 || true)"
use="$(grep -n '^gpgv --keyring' "$ROOT/snapshots/nida-update" | head -1 | cut -d: -f1 || true)"
if [ -n "$have" ] && [ -n "$use" ] && [ "$have" -lt "$use" ]; then
    ok "nida-update: наличие gpgv проверено до подписи"
else
    bad "nida-update: отсутствие gpgv выглядит как неверная подпись"
fi

exit $fail
