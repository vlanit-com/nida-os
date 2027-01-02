#!/usr/bin/env bash
# Alpine-трек: live rootfs = golden + installer + live services.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build"
GOLDEN="$BUILD_DIR/rootfs/alpine-golden"
ROOTFS="$BUILD_DIR/rootfs/alpine-live"

log() { printf '[alpine-live] %s\n' "$*"; }

[ -d "$GOLDEN" ] || { echo "нет $GOLDEN — сначала 10-golden-rootfs"; exit 1; }
ALPINE_IMAGE="${NIDA_ALPINE_IMAGE:-alpine:3.25}"
STAGING="$BUILD_DIR/iso-staging"
mkdir -p "$STAGING/live" "$ROOTFS"

log "копия golden → live + installer (docker/root)"
docker run --rm \
    -v "$GOLDEN:/golden:ro" \
    -v "$ROOTFS:/live" \
    -v "$PROJECT_ROOT:/project:ro" \
    "$ALPINE_IMAGE" sh -c '
set -euo pipefail
apk add --no-cache tar >/dev/null
rm -rf /live/* /live/.[!.]* 2>/dev/null || true
tar -C /golden -cf - . | tar -C /live -xf -
rm -rf /live/opt/nida/installer
mkdir -p /live/opt/nida/installer /live/opt/nida/provisioning
tar -C /project/installer -cf - . | tar -C /live/opt/nida/installer -xf -
rm -rf /live/opt/nida/installer/tui-cursive/target
# glibc nida-tui (Debian) на musl Alpine не запускается — не кладём в live
rm -f /live/opt/nida/installer/bin/nida-tui
# nida-gui собирается только для Debian; Alpine live использует dialog
rm -f /live/opt/nida/installer/bin/nida-gui
# в /project/installer/bin может лежать glibc-сборка: берём musl из golden
mkdir -p /live/opt/nida/installer/bin
install -m 0755 /live/opt/nida/bin/nida-probe /live/opt/nida/installer/bin/nida-probe
/live/opt/nida/installer/bin/nida-probe version >/dev/null
install -m 0755 /project/rust/bin/nida-validate-musl /live/opt/nida/installer/bin/nida-validate
/live/opt/nida/installer/bin/nida-validate usable 0 >/dev/null
chmod 0755 /live/opt/nida/installer/nida-installer
chmod 0755 /live/opt/nida/installer/bin/* 2>/dev/null || true
chmod 0755 /live/opt/nida/installer/gui/*.sh 2>/dev/null || true
test -f /live/opt/nida/installer/nida-installer
test -f /live/opt/nida/installer/lib/lang.sh
test -f /live/opt/nida/installer/lib/hardware.sh
test -f /live/opt/nida/installer/i18n/en.json
test -f /live/opt/nida/installer/i18n/ru.json
grep -q tpm_confirm_line /live/opt/nida/installer/nida-installer
grep -q tpm_confirm_line /live/opt/nida/installer/lib/hardware.sh
grep -q '"cfm.tpm"' /live/opt/nida/installer/i18n/en.json
grep -q '"cfm.tpm"' /live/opt/nida/installer/i18n/ru.json
test -x /live/usr/bin/python3
test -x /live/usr/bin/dialog
if [ -d /project/provisioning ]; then
  tar -C /project/provisioning -cf - . | tar -C /live/opt/nida/provisioning -xf -
fi
install -D -m 0755 /project/live/nida-init /live/opt/nida/nida-init
mkdir -p /live/etc/local.d /live/etc/nida
ln -sf /etc/init.d/local /live/etc/runlevels/default/local 2>/dev/null || true
echo nida.ui=dialog >/live/etc/nida/live-ui.conf
rm -f /live/.dockerenv
# live ≠ installed: firstboot/АТС только после установки
rm -f /live/etc/runlevels/default/nida-firstboot \
      /live/etc/runlevels/default/nida-atc-secret \
      /live/etc/runlevels/default/mikopbx \
      /live/etc/runlevels/default/nida-atc-password-heal \
      /live/etc/runlevels/default/nida-onboard-connect \
      /live/etc/runlevels/default/nida-onboard-bootstrap \
      /live/etc/runlevels/default/nida-onboard-day2 \
      /live/etc/runlevels/default/fail2ban \
      /live/etc/runlevels/default/crond
# периодический doctor (issue #87) — только на установленной системе, не в live-установщике
rm -f /live/etc/crontabs/root
if [ -f /live/etc/inittab ] && ! grep -q ttyS0 /live/etc/inittab; then
  echo "ttyS0::respawn:/sbin/getty -L 115200 ttyS0 vt100" >>/live/etc/inittab
fi
# tty1 = installer (не getty) — как Debian TTYPath=/dev/tty1
sed -i "s|^tty1::|#tty1::|" /live/etc/inittab 2>/dev/null || true
# dialog + UTF-8 кириллица: Terminus из пакета terminus-font самого Alpine
# (детерминированно есть и в чистом CI без Debian golden), fallback UniCyr.
# Не Cyr_a*/CP866 → тофу. GRUB Alpine: fbcon=nodefer — иначе deferred fbcon
# → setfont rc=71. Локаль выбирает nida_lang_apply с fallback на C.UTF-8.
cat >/live/etc/local.d/nida-installer.start <<EOF
#!/bin/sh
if grep -qw nida.live /proc/cmdline 2>/dev/null || grep -qw boot=live /proc/cmdline 2>/dev/null; then
  export NIDA_UI="\${NIDA_UI:-dialog}"
  export TERM=linux
  export LANG=C.UTF-8
  export LC_ALL=C.UTF-8
  export NCURSES_NO_UTF8_ACS=1
  i=0
  while [ ! -c /dev/tty1 ] && [ "\$i" -lt 50 ]; do sleep 0.1; i=\$((i+1)); done
  # разбудить VT, затем UTF-8 шрифт (Cyr_a* = CP866 → тофу)
  printf "\\n" >/dev/tty1 2>/dev/null || true
  FONT=
  for f in /usr/share/consolefonts/ter-v16n.psf.gz \
           /usr/share/consolefonts/UniCyr_8x16.psf.gz \
           /usr/share/consolefonts/UniCyrExt_8x16.psf.gz; do
    [ -f "\$f" ] && FONT="\$f" && break
  done
  [ -n "\$FONT" ] && setfont -C /dev/tty1 "\$FONT" || true
  kbd_mode -u -C /dev/tty1 2>/dev/null || true
  exec >/dev/tty1 2>&1 </dev/tty1
  exec /opt/nida/installer/nida-installer
fi
EOF
chmod 0755 /live/etc/local.d/nida-installer.start
'

log "squashfs"
docker run --rm \
    -v "$ROOTFS:/rootfs:ro" \
    -v "$STAGING/live:/out" \
    "$ALPINE_IMAGE" sh -c '
apk add --no-cache squashfs-tools >/dev/null
rm -f /out/rootfs.squashfs
mksquashfs /rootfs /out/rootfs.squashfs -comp zstd -Xcompression-level 8
'
log "готово live rootfs + squashfs $(du -h "$STAGING/live/rootfs.squashfs" | cut -f1)"
