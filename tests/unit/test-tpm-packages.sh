#!/usr/bin/env bash
# unit: пакеты TPM в скриптах golden/live Debian и Alpine golden
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

grep -q 'tpm2-tools' "$ROOT/scripts/10-golden-rootfs.sh" \
  && grep -q 'tpm-udev' "$ROOT/scripts/10-golden-rootfs.sh" \
  && ok "Debian golden: tpm2-tools tpm-udev" \
  || bad "Debian golden без tpm2-tools/tpm-udev"

grep -q 'tpm2-tools' "$ROOT/scripts/20-live-rootfs.sh" \
  && grep -q 'tpm-udev' "$ROOT/scripts/20-live-rootfs.sh" \
  && ok "Debian live: tpm2-tools tpm-udev" \
  || bad "Debian live без tpm2-tools/tpm-udev"

grep -q 'tpm2-tools' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
  && ok "Alpine golden: tpm2-tools" \
  || bad "Alpine golden без tpm2-tools"

if grep -q 'tpm2-abrmd' "$ROOT/scripts/10-golden-rootfs.sh" \
    "$ROOT/scripts/20-live-rootfs.sh" \
    "$ROOT/scripts/alpine/10-golden-rootfs.sh"; then
    bad "tpm2-abrmd не должен быть обязательным пакетом"
else
    ok "tpm2-abrmd не в списках пакетов"
fi

exit $fail
