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
  && grep -q 'tpm2-tss-tcti-device' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
  && ok "Alpine golden: tpm2-tools tpm2-tss-tcti-device" \
  || bad "Alpine golden без tpm2-tools или tpm2-tss-tcti-device"

grep -q 'installer/lib/hardware.sh' "$ROOT/scripts/10-golden-rootfs.sh" \
  && grep -q 'installer/lib/hardware.sh' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
  && ok "hardware.sh ставится в Debian и Alpine golden" \
  || bad "hardware.sh не копируется в golden"

grep -q 'opt/nida/bin/nida-probe' "$ROOT/scripts/10-golden-rootfs.sh" \
  && grep -q 'opt/nida/bin/nida-probe' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
  && ok "nida-probe ставится рядом с hardware.sh в golden" \
  || bad "nida-probe не копируется в golden"

grep -q 'installer/bin/nida-probe' "$ROOT/scripts/20-live-rootfs.sh" \
  && grep -q 'installer/bin/nida-probe' "$ROOT/scripts/alpine/20-live-rootfs.sh" \
  && grep -q 'build-probe.sh' "$ROOT/scripts/build.sh" \
  && grep -q 'build-probe.sh" musl' "$ROOT/scripts/alpine/build.sh" \
  && ok "nida-probe собирается и ставится в live" \
  || bad "сборка nida-probe не подключена"

grep -q 'check "nida-probe"' "$ROOT/rootfs/nida-test-agent.sh" \
  && ok "тест-агент проверяет nida-probe" || bad "нет проверки nida-probe в тест-агенте"

grep -q 'ttyS0::respawn:/sbin/getty' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
  && ok "Alpine golden включает serial getty ttyS0" \
  || bad "Alpine golden без serial getty ttyS0"

grep -q 'tpm_status_json' "$ROOT/rootfs/nida-firstboot.sh" \
  && grep -q 'tpm_status_json' "$ROOT/rootfs/alpine/nida-firstboot.sh" \
  && ok "firstboot переписывает tpm.json" \
  || bad "firstboot не обновляет tpm.json"

if grep -q 'tpm2-abrmd' "$ROOT/scripts/10-golden-rootfs.sh" \
    "$ROOT/scripts/20-live-rootfs.sh" \
    "$ROOT/scripts/alpine/10-golden-rootfs.sh"; then
    bad "tpm2-abrmd не должен быть обязательным пакетом"
else
    ok "tpm2-abrmd не в списках пакетов"
fi

exit $fail
