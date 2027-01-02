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
# Настоящие nida-backup и nida-update в песочнице.
R="$WORK/root"
mkdir -p "$R/etc/nida" "$R/etc/containers/systemd" "$R/var/log" "$R/opt/nida" "$WORK/usb" "$WORK/pkg"
for tool in nida-backup nida-update; do
    sed -E "s#(/etc/|/var/l|/opt/nida/)#$R\1#g" "$ROOT/snapshots/$tool" > "$WORK/$tool"
done
tool() { local t="$1"; shift; NIDA_ASSUME_YES=1 setsid -w bash "$WORK/$t" "$@" </dev/null 2>&1; }

out="$(USB_AT="" tool nida-backup)"; rc=$?
{ [ "$rc" = 2 ] && [[ "$out" == *"USB-носитель не найден"* ]]; } && ok "backup без аргумента ищет USB" || bad "backup без аргумента: rc=$rc $out"

stub gpgv 'exit 0'
stub zstd 'cat "$2"'
stub podman 'case "$1" in load) cat;; logs) echo "All services are fully loaded welcome";; esac'
stub apt-get "echo apt-get \"\$@\" >> '$CALLS'"
stub unattended-upgrades "echo \"unattended-upgrades[\$*]\" >> '$CALLS'"
stub curl 'for a; do case "$a" in http*) url="$a";; esac; case "$prev" in -o) dst="$a";; esac; prev="$a"; done
    cp "'"$WORK"'/usb/${url##*/}" "$dst"'
printf '#!/bin/sh\nexit 0\n' > "$R/opt/nida/nida-snapshot"; chmod +x "$R/opt/nida/nida-snapshot"
cp "$ROOT/quadlet/mikopbx.container" "$R/etc/containers/systemd/"
echo 'VERSION_ID=9.9.9' > "$R/etc/os-release"
echo 'update_url=https://upd.example' > "$R/etc/nida/update.conf"
touch "$R/etc/nida/release.pub"
img=mikopbx-2099.1.1-amd64.tar.zst
echo payload > "$WORK/pkg/$img"
printf '{"mikopbx_image":"%s","mikopbx_image_sha256":"%s","target_min_version":"1.0"}\n' \
    "$img" "$(sha256sum "$WORK/pkg/$img" | cut -d' ' -f1)" > "$WORK/pkg/manifest.json"

out="$(USB_AT="$WORK/usb" tool nida-update)"; rc=$?
{ [ "$rc" = 2 ] && [[ "$out" == *"пакет не найден"* ]]; } && ok "update без аргумента на пустом USB" || bad "update на пустом USB: rc=$rc $out"

tar -cf "$WORK/usb/nida-update-test.tar" -C "$WORK/pkg" manifest.json "$img"
touch "$WORK/usb/nida-update-test.tar.asc"
: > "$CALLS"
out="$(USB_AT="$WORK/usb" tool nida-update)"; rc=$?
{ [ "$rc" = 0 ] && grep -q '^Image=localhost/nida/mikopbx:2099.1.1-amd64$' "$R/etc/containers/systemd/mikopbx.container" \
    && ! grep -q unattended "$CALLS"; } && ok "update без аргумента ставит пакет с USB" || bad "update с USB: rc=$rc $out"

echo '{"package":"nida-update-test.tar"}' > "$WORK/usb/latest.json"
: > "$CALLS"
out="$(tool nida-update --online)"; rc=$?
{ [ "$rc" = 0 ] && grep -qx 'unattended-upgrades\[\]' "$CALLS"; } && ok "update --online ставит обновления безопасности" || bad "update --online: rc=$rc $out $(cat "$CALLS")"

exit "$fail"
