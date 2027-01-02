#!/usr/bin/env bash
# unit: nida-esp-sync, проверки disk-smart и reboot-required. Без root:
# mount и blkid заменены заглушками.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fail=0
ok()  { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

BIN="$WORK/bin"; A="$WORK/a"; B="$WORK/b"; mkdir -p "$BIN"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$BIN/$1"; chmod +x "$BIN/$1"; }
stub mountpoint 'exit "${ESP_MOUNTED:-0}"'
stub blkid '[ -z "$SECOND" ] || echo "$SECOND"'
stub mount '[ -d "$1" ] && rmdir "$2" && ln -s "$1" "$2"'
stub umount 'rm "$1" && mkdir "$1"'
export PATH="$BIN:$PATH"
fresh() { rm -rf "$A" "$B"; mkdir -p "$A/EFI/NIDA" "$A/EFI/BOOT" "$B/EFI/NIDA" "$B/EFI/BOOT"
    echo new > "$A/EFI/NIDA/grubx64.efi"; for f in "$A/EFI/BOOT/BOOTX64.EFI" "$B/EFI/NIDA/grubx64.efi" "$B/EFI/BOOT/BOOTX64.EFI"; do echo old > "$f"; done; }
sync_esp() { NIDA_ESP="$A" SECOND="$1" bash "$ROOT/rootfs/nida-esp-sync" 2>&1; }

fresh; out="$(sync_esp "$B")"; rc=$?
{ [ "$rc" = 0 ] && [ "$(cat "$A/EFI/BOOT/BOOTX64.EFI" "$B/EFI/NIDA/grubx64.efi" "$B/EFI/BOOT/BOOTX64.EFI")" = $'new\nnew\nnew' ]; } \
    && ok "новый загрузчик на обоих дисках" || bad "копия: $rc $out"
[ -z "$(sync_esp "$B")" ] && ok "второй прогон ничего не пишет" || bad "второй прогон пишет"
fresh; ESP_MOUNTED=1 sync_esp "$B" >/dev/null
[ "$(cat "$B/EFI/NIDA/grubx64.efi")" = old ] && ok "первого диска нет: второй не тронут" || bad "второй диск переписан без первого"
fresh; rm "$A/EFI/NIDA/grubx64.efi"; sync_esp "$B" >/dev/null
[ "$(cat "$B/EFI/NIDA/grubx64.efi")" = old ] && ok "загрузчика нет: второй не тронут" || bad "второй диск без источника"
fresh; out="$(sync_esp "$WORK/gone")"; rc=$?
{ [ "$rc" = 0 ] && [[ "$out" == *"не монтируется"* ]]; } && ok "второй диск не отвечает: код 0, строка в журнале" || bad "нет диска: $rc $out"
fresh; [ -n "$(sync_esp "")" ] && [ "$(cat "$A/EFI/BOOT/BOOTX64.EFI")" = new ] && ok "один диск: обновлён запасной загрузчик" || bad "один диск"

# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-doctor.sh"
doctor_adapter "$WORK" || exit 1
lsblk() { printf '/dev/nvme0n1 disk nvme\n/dev/nvme1n1 disk nvme\n/dev/sda disk usb\n'; }
smart() { local want="$1"; shift; local codes=("$@"); eval "smartctl() { case \"\$2\" in *nvme0n1) return ${codes[0]} ;; *nvme1n1) return ${codes[1]} ;; *) return 8 ;; esac; }"
    check_disk-smart; local rc=$?; [ "$rc" = "$want" ] && ok "disk-smart коды $* -> $want" || bad "disk-smart $*: $rc"; }
smart 0 0 0; smart 1 0 8; smart 1 1 8; smart 2 1 2; smart 0 1 0; smart 0 64 0
NIDA_REBOOT_FLAG="$WORK/none"; check_reboot-required; [ $? = 0 ] && ok "перезагрузка не ждёт" || bad "reboot-required без файла"
NIDA_REBOOT_FLAG="$WORK"; check_reboot-required; [ $? = 3 ] && ok "ждёт перезагрузка: WARN" || bad "reboot-required с файлом"
exit "$fail"
