#!/usr/bin/env bash
# Alpine-трек: live vmlinuz + initrd (busybox + nida-init + modules).
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build"
ROOTFS="$BUILD_DIR/rootfs/alpine-live"
STAGING="$BUILD_DIR/iso-staging"
WORKDIR="$BUILD_DIR/alpine-initrd"
ALPINE_IMAGE="${NIDA_ALPINE_IMAGE:-alpine:3.21}"

mkdir -p "$STAGING/live" "$WORKDIR"
docker run --rm -v "$WORKDIR:/work" "$ALPINE_IMAGE" \
    sh -c 'rm -rf /work/* /work/.[!.]* 2>/dev/null || true' >/dev/null

log() { printf '[alpine-initramfs] %s\n' "$*"; }

KVER="$(ls "$ROOTFS/lib/modules" | sort -V | tail -1)"
[ -n "$KVER" ] || { echo "нет modules в $ROOTFS"; exit 1; }
log "ядро: $KVER"

VMLINUZ="$(ls "$ROOTFS"/boot/vmlinuz* 2>/dev/null | head -1 || true)"
if [ -z "$VMLINUZ" ]; then
    VMLINUZ="$(ls "$ROOTFS"/boot/vmlinuz-lts 2>/dev/null || true)"
fi
[ -n "$VMLINUZ" ] && [ -f "$VMLINUZ" ] || {
    # alpine linux-lts may put kernel as /boot/vmlinuz-lts
    VMLINUZ=$(find "$ROOTFS/boot" -type f \( -name 'vmlinuz*' -o -name 'vmlinux*' \) | head -1 || true)
}
[ -n "$VMLINUZ" ] || { echo "нет vmlinuz в $ROOTFS/boot"; ls -la "$ROOTFS/boot" || true; exit 1; }

log "сборка initrd (docker)"
docker run --rm --privileged \
    -v "$ROOTFS:/rootfs:ro" \
    -v "$WORKDIR:/work" \
    -v "$PROJECT_ROOT/live/nida-init:/nida-init:ro" \
    "$ALPINE_IMAGE" sh -c "
set -euo pipefail
apk add --no-cache busybox-static zstd cpio kmod >/dev/null
KVER='$KVER'
IDIR=/work/initrd
rm -rf \"\$IDIR\"
mkdir -p \"\$IDIR/bin\" \"\$IDIR/sbin\" \"\$IDIR/lib\" \"\$IDIR/lib/modules/\$KVER\" \
         \"\$IDIR/proc\" \"\$IDIR/sys\" \"\$IDIR/dev\" \"\$IDIR/run\" \"\$IDIR/newroot\" \"\$IDIR/mnt\"
cp /bin/busybox.static \"\$IDIR/bin/busybox\"
\"\$IDIR/bin/busybox\" --install -s \"\$IDIR/bin\"
# nida-init: force busybox applets (PATH often empty under kernel /init)
sed -e 's|^#!/bin/busybox sh|#!/bin/busybox sh|' \
    -e 's| sleep | /bin/busybox sleep |g' \
    -e 's|/bin/busybox /bin/busybox|/bin/busybox|g' \
    /nida-init > \"\$IDIR/nida-init\"
chmod 0755 \"\$IDIR/nida-init\"
printf '%s\n' \
  '#!/bin/busybox sh' \
  'export PATH=/bin:/sbin' \
  'KVER=$(/bin/busybox ls /lib/modules 2>/dev/null | /bin/busybox head -1)' \
  'for m in usbcore xhci-hcd xhci-pci usb-storage uas virtio_blk virtio_scsi virtio_pci virtio_net ahci sd_mod sr_mod cdrom isofs squashfs overlay loop; do' \
  '  /bin/busybox modprobe \$m 2>/dev/null || true' \
  'done' \
  'exec /bin/busybox sh /nida-init' \
  > \"\$IDIR/init\"
chmod 0755 \"\$IDIR/init\"

# kernel modules needed for live (virtio + storage + squashfs/overlay)
MODROOT=/rootfs/lib/modules/\$KVER
if [ -d \"\$MODROOT\" ]; then
  cd \"\$MODROOT\"
  # весь USB/virtio/scsi/fs стек для live (usbcore обязателен)
  for f in \$(find kernel/drivers/usb kernel/drivers/virtio kernel/drivers/block \
                  kernel/drivers/scsi kernel/drivers/ata kernel/drivers/nvme \
                  kernel/drivers/cdrom kernel/fs/squashfs kernel/fs/overlayfs \
                  kernel/fs/isofs kernel/lib -type f \\( -name '*.ko' -o -name '*.ko.gz' \\) 2>/dev/null); do
    mkdir -p \"\$IDIR/lib/modules/\$KVER/\$(dirname \"\$f\")\"
    cp -a \"\$f\" \"\$IDIR/lib/modules/\$KVER/\$f\" 2>/dev/null || true
  done
  for f in modules.dep modules.alias modules.builtin modules.order modules.symbols; do
    [ -f \"\$f\" ] && cp -a \"\$f\" \"\$IDIR/lib/modules/\$KVER/\$f\" || true
  done
  depmod -b \"\$IDIR\" \"\$KVER\" 2>/dev/null || true
fi

cd \"\$IDIR\"
find . | cpio -o -H newc 2>/dev/null | zstd -T0 -q -o /work/initrd.img
"

# staging/live может быть root-owned после squashfs
docker run --rm \
    -v "$STAGING/live:/out" \
    -v "$VMLINUZ:/vmlinuz:ro" \
    -v "$WORKDIR/initrd.img:/initrd:ro" \
    "$ALPINE_IMAGE" sh -c 'cp /vmlinuz /out/vmlinuz && cp /initrd /out/initrd && chmod 0644 /out/vmlinuz /out/initrd'
log "готово: $(du -h "$STAGING/live/vmlinuz" | cut -f1) / $(du -h "$STAGING/live/initrd" | cut -f1)"
