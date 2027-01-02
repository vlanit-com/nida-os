#!/usr/bin/env bash
# unit: установка поверх прежней Nida OS (installer/lib/disk.sh, preflight).
# Диски и LVM заменены заглушками, root не нужен.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fail=0
ok()  { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

INSTALLER_DIR="$ROOT/installer"; PAYLOAD="$WORK"; ISO_MOUNT="$WORK"
export INSTALLER_DIR
for l in lang common hardware disk network deploy install-run; do
    # shellcheck disable=SC1090
    . "$ROOT/installer/lib/$l.sh"
done
LOG_FILE="$WORK/log"
nida_lang_apply en
CALLS="$WORK/calls"

# две прежние системы: sda+sdb зеркало, vg0; nvme0n1 с чужой группой
pvs() { printf '  /dev/sda2 vg0\n  /dev/sdb2 vg0\n  /dev/nvme0n1p2 ubuntu-vg\n  /dev/sdaa2 other\n'; }
[ "$(disk_vgs /dev/sda)" = vg0 ] && ok "группа диска sda" || bad "disk_vgs sda: $(disk_vgs /dev/sda)"
[ "$(disk_vgs /dev/nvme0n1)" = ubuntu-vg ] && ok "группа диска nvme0n1" || bad "disk_vgs nvme0n1"
[ -z "$(disk_vgs /dev/sdc)" ] && ok "чистый диск без групп" || bad "disk_vgs sdc"

# порядок: группа выключена, метки разделов стёрты, потом разметка
vgchange() { echo "vgchange $*" >> "$CALLS"; }
wipefs()   { echo "wipefs $*" >> "$CALLS"; }
sgdisk()   { echo "sgdisk $*" >> "$CALLS"; }
partprobe() { :; }
udevadm() { :; }
sleep() { :; }
lsblk() { printf '/dev/sda disk\n/dev/sda1 part\n/dev/sda2 part\n'; }
: > "$CALLS"
partition_disk /dev/sda >/dev/null
want=$'vgchange -an vg0\nwipefs -a /dev/sda1\nwipefs -a /dev/sda2\nwipefs -a /dev/sda\nsgdisk --zap-all /dev/sda'
[ "$(head -n 5 "$CALLS")" = "$want" ] && ok "прежний LVM снят до разметки" || bad "порядок: $(cat "$CALLS")"

# preflight: группа vg0 на невыбранном диске и забытая флешка
HW_BOOT_MODE=UEFI; ADMIN_PASS=12345678; TZ_NAME=UTC; NET_IFACE=lo; NET_MODE=dhcp;
list_candidate_disks() { printf "/dev/sda|0||\n/dev/sdb|0||\n"; }
disk_is_clean_target() { return 0; }
disk_size_bytes() { echo $((256 * 1024 ** 3)); }
dialog() { :; }
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
disk_has_nida /dev/nida-missing && bad "несуществующий диск с Nida" || ok "disk_has_nida: нет устройства"
( NIDA_PROBE_BIN="$WORK/none"; disk_has_nida /dev/sda; echo survived ) 2>/dev/null | grep survived >/dev/null \
  && bad "без nida-probe проверка диска пропущена" || ok "без nida-probe проверка диска останавливает установку"
HAS=""
disk_has_nida() { [[ " $HAS " == *" $1 "* ]]; }
# vg0_pvs требует блочное устройство: в тесте его нет
eval "$(declare -f vg0_pvs | sed 's/\[ -b "$pv" \]/true/')"
pre() { ( AUTOMODE="$1" AUTO_OVERWRITE="$2" TARGET_DISK="$3" MIRROR_DISK="$4"; install_validate_preflight ) 2>&1; }
if [ -f /usr/share/zoneinfo/UTC ]; then
    out="$(pre 1 no /dev/sda /dev/sdb)" && ok "автоустановка на чистые диски" || bad "чистые: $out"
    out="$(pre 1 no /dev/sda "")" && bad "vg0 на sdb пропущен" || { [[ "$out" == */dev/sdb2* ]] && ok "vg0 на другом диске: стоп до стирания" || bad "$out"; }
    HAS="/dev/sdb"
    out="$(pre 1 no /dev/sda /dev/sdb)" && bad "готовая система стёрта бы" || { [[ "$out" == *"overwrite: yes"* ]] && ok "готовая система: автоустановка отказала" || bad "$out"; }
    out="$(pre 1 yes /dev/sda /dev/sdb)" && ok "overwrite: yes" || bad "overwrite: $out"
    out="$(pre "" no /dev/sda /dev/sdb)" && ok "мастер: решает человек" || bad "мастер: $out"
else
    echo "SKIP preflight: нет /usr/share/zoneinfo"
fi

for key in hw.warn.nida die.disk_busy die.auto_installed die.vg0_elsewhere; do
    for lang in en ru; do
        grep -q "\"$key\"" "$ROOT/installer/i18n/$lang.json" || bad "нет $key в $lang"
    done
done
exit "$fail"
