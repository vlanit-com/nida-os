#!/usr/bin/env bash
# scripts/30-initramfs.sh — ядро + initramfs для Live-загрузки.
# Выполняется внутри build-контейнера от root.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build"
ROOTFS="$BUILD_DIR/rootfs/live"
STAGING="$BUILD_DIR/iso-staging"
mkdir -p "$STAGING/live"

log() { printf '[initramfs] %s\n' "$*"; }

KERNEL_VERSION="$(basename "$(ls -d "$ROOTFS"/lib/modules/* | head -1)")"
log "ядро: $KERNEL_VERSION"

# синхронизация актуальных live-файлов (hook, init, MODULES=list) в rootfs
install -D -m 0755 "$PROJECT_ROOT/live/nida-init" "$ROOTFS/opt/nida/nida-init"
install -D -m 0755 "$PROJECT_ROOT/live/initramfs-hook-nida-live" \
    "$ROOTFS/etc/initramfs-tools/hooks/nida-live"
install -D -m 0644 "$PROJECT_ROOT/live/initramfs-conf.d-nida-live.conf" \
    "$ROOTFS/etc/initramfs-tools/conf.d/nida-live.conf"
install -D -m 0644 "$PROJECT_ROOT/live/initramfs-modules-nida-live" \
    "$ROOTFS/etc/initramfs-tools/modules"
# полная синхронизация installer (GUI/Cursive/libs) — cp, не частичный список
[ -x "$PROJECT_ROOT/installer/bin/nida-gui" ] || {
    echo "ОШИБКА: нет installer/bin/nida-gui — сначала scripts/build-rust.sh" >&2
    exit 1
}
rm -rf "$ROOTFS/opt/nida/installer"
cp -a "$PROJECT_ROOT/installer/." "$ROOTFS/opt/nida/installer/"
rm -rf "$ROOTFS/opt/nida/installer/tui-cursive/target"
chown -R root:root "$ROOTFS/opt/nida/installer"
chmod 0755 "$ROOTFS/opt/nida/installer/nida-installer"
chmod 0755 "$ROOTFS/opt/nida/installer/bin/"* 2>/dev/null || true
chmod 0755 "$ROOTFS/opt/nida/installer/gui/"*.sh 2>/dev/null || true

log "сборка initramfs (chroot live rootfs)"
chroot "$ROOTFS" sh -c "
    export DEBIAN_FRONTEND=noninteractive
    mkinitramfs -o /boot/initrd-nida '$KERNEL_VERSION'
"

VMLINUZ="$ROOTFS/boot/vmlinuz-$KERNEL_VERSION"
INITRD="$ROOTFS/boot/initrd-nida"
[ -f "$VMLINUZ" ] || { echo "нет $VMLINUZ"; exit 1; }
[ -f "$INITRD" ] || { echo "нет $INITRD"; exit 1; }

cp "$VMLINUZ" "$STAGING/live/vmlinuz"
cp "$INITRD"  "$STAGING/live/initrd"
log "готово: live/vmlinuz ($(du -h "$STAGING/live/vmlinuz" | cut -f1)), live/initrd ($(du -h "$STAGING/live/initrd" | cut -f1))"
