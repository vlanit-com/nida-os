#!/usr/bin/env bash
# unit: nida-rollback, nida-backup, nida-update без аргумента; неполный
# снапшот ничего не меняет; записи после снапшота остаются.
# Btrfs и root не нужны: команды системы заменены заглушками.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fail=0
ok()  { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

BIN="$WORK/bin"; CALLS="$WORK/calls"; mkdir -p "$BIN"; : > "$CALLS"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$BIN/$1"; chmod +x "$BIN/$1"; }
stub id 'echo 0'
stub mountpoint 'exit 0'
stub mount 'exit 0'
stub umount 'exit 0'
stub sync 'exit 0'
stub sleep 'exit 0'
stub reboot "echo reboot >> '$CALLS'"
stub systemctl "echo systemctl \"\$@\" >> '$CALLS'"
stub podman 'exit 0'
stub btrfs 'cp -a "$3" "$4"'
# диск usb с разделом, у раздела TRAN пуст
stub lsblk 'case "$*" in *NAME,TRAN*) echo "sda sata"; echo "sdb usb" ;; */dev/sdb*) echo; echo "$USB_AT" ;; esac'
export PATH="$BIN:$PATH"

SYS="$WORK/sys"; DATA="$WORK/data"; REC=usbdisk1/mikopbx/astspool/monitor
fresh() {
    rm -rf "$SYS" "$DATA"; : > "$CALLS"
    mkdir -p "$SYS/@" "$SYS/@var_log" "$SYS/@snapshots/post-install-@" "$DATA/mikopbx-cf" "$DATA/mikopbx-storage/$REC" "$DATA/.snapshots"
    echo old > "$SYS/@/v"; echo old > "$DATA/mikopbx-cf/v"; echo before > "$DATA/mikopbx-storage/$REC/1.wav"
    local t
    for t in 20261201-100000-pre-update 20261230-100000-pre-update; do
        cp -a "$SYS/@" "$SYS/@snapshots/$t-@"; cp -a "$SYS/@var_log" "$SYS/@snapshots/$t-@var_log"
        cp -a "$DATA/mikopbx-cf" "$DATA/.snapshots/$t-mikopbx-cf"; cp -a "$DATA/mikopbx-storage" "$DATA/.snapshots/$t-mikopbx-storage"
    done
    echo new > "$SYS/@/v"; echo new > "$DATA/mikopbx-cf/v"; echo after > "$DATA/mikopbx-storage/$REC/2.wav"
}
rb() { NIDA_ASSUME_YES=1 NIDA_ROLLBACK_SYS_MNT="$SYS" NIDA_ROLLBACK_DATA_MNT="$DATA" bash "$ROOT/snapshots/nida-rollback" "$@" </dev/null 2>&1; }

fresh
out="$(rb)"; rc=$?
{ [ "$rc" = 2 ] && [[ "$out" == *"nida-rollback 20261230-100000-pre-update"* ]] && [[ "$out" != *unbound* ]]; } \
    && ok "rollback без аргумента называет последний снапшот" || bad "rollback без аргумента: rc=$rc $out"
[[ "$out" != *post-install* ]] && ok "неполный снапшот не предлагается" || bad "в списке неполный снапшот"

out="$(rb post-install)"; rc=$?
{ [ "$rc" = 2 ] && [ "$(cat "$SYS/@/v")" = new ] && [ ! -s "$CALLS" ]; } \
    && ok "неполный снапшот: система и АТС не тронуты" || bad "post-install: rc=$rc $(cat "$CALLS")"

out="$(rb 20261230-100000-pre-update-@)"; rc=$?
{ [ "$rc" = 0 ] && [ "$(cat "$SYS/@/v")" = old ] && [ "$(cat "$DATA/mikopbx-cf/v")" = old ]; } \
    && ok "откат, имя с суффиксом -@ принято" || bad "откат: rc=$rc $out"
{ [ "$(cat "$DATA/mikopbx-storage/$REC/2.wav" 2>/dev/null)" = after ] && [ "$(cat "$DATA/mikopbx-storage/$REC/1.wav")" = before ]; } \
    && ok "запись после снапшота осталась" || bad "запись после снапшота потеряна"

fresh; echo newest > "$SYS/@snapshots/20261230-100000-pre-update-@/v"
out="$(rb pre-update)"; rc=$?
{ [ "$rc" = 0 ] && [ "$(cat "$SYS/@/v")" = newest ]; } \
    && ok "метка pre-update: последний снапшот с ней" || bad "метка: rc=$rc $out"
fresh; out="$(rb update)"; rc=$?
{ [ "$rc" = 2 ] && [ ! -s "$CALLS" ]; } && ok "чужая метка: АТС не тронута" || bad "чужая метка: rc=$rc $out"

# USB: точка монтирования раздела найдена, путь с пробелом цел
for tool in nida-backup nida-update; do
    eval "$(sed -n '/^usb_mounts()/,/^}/p' "$ROOT/snapshots/$tool")"
    got="$(USB_AT='/media/NIDA USB' usb_mounts)"
    [ "$got" = "/media/NIDA USB" ] && ok "$tool: раздел USB найден" || bad "$tool: usb_mounts дал «$got»"
    unset -f usb_mounts
done
grep -q 'MNT="${1:-}"' "$ROOT/snapshots/nida-backup" && ok "backup без аргумента" || bad "backup: \$1 без значения по умолчанию"
grep -q '#CAND_FILES\[@\]:-' "$ROOT/snapshots/nida-update" && bad "update: bad substitution" || ok "update без аргумента"
grep -q 'unattended-upgrades --dry-run' "$ROOT/snapshots/nida-update" && bad "update: только пробный прогон" || ok "update ставит обновления"

exit "$fail"
