#!/usr/bin/env bash
# Alpine-трек: Golden Image (apk + OpenRC + Podman).
# Хост: docker. Пишет build/rootfs/alpine-golden и build/payload/golden.tar.zst.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build"
ROOTFS="$BUILD_DIR/rootfs/alpine-golden"
PAYLOAD="$BUILD_DIR/payload"
ALPINE_IMAGE="${NIDA_ALPINE_IMAGE:-alpine:3.25}"
OUT_TAR="$PAYLOAD/golden.tar.zst"

mkdir -p "$ROOTFS" "$PAYLOAD"
# предыдущий прогон мог оставить root-owned дерево
docker run --rm -v "$ROOTFS:/rootfs" "$ALPINE_IMAGE" \
    sh -c 'rm -rf /rootfs/* /rootfs/.[!.]* 2>/dev/null || true' >/dev/null

log() { printf '[alpine-golden] %s\n' "$*"; }

command -v docker >/dev/null || { echo "ERROR: docker"; exit 1; }
docker info >/dev/null 2>&1 || { echo "ERROR: docker daemon"; exit 1; }

log "apk bootstrap via $ALPINE_IMAGE → $ROOTFS"

docker run --rm --privileged \
    -v "$ROOTFS:/rootfs" \
    -v "$PROJECT_ROOT:/project:ro" \
    "$ALPINE_IMAGE" sh -c '
set -euo pipefail
apk update -q
# Docker overlay: grub trigger runs update-grub, grub-probe cannot
# canonicalize overlay. apk 3.25 treats that trigger error as fatal;
# 3.21 printed the same probe error and still returned 0.
# Alpine grub trigger honours disable_trigger=1 in /etc/update-grub.conf.
# File is removed before packing golden so installed kernels still
# regenerate grub.cfg. Other apk failures stay fatal.
printf "%s\n" "disable_trigger=1" >/etc/update-grub.conf
apk add --no-cache \
    openrc busybox-openrc \
    linux-lts linux-firmware-none mkinitfs \
    grub grub-efi efibootmgr \
    lvm2 btrfs-progs e2fsprogs dosfstools sgdisk util-linux blkid \
    wireguard-tools nftables iptables tpm2-tools tpm2-tss-tcti-device libqrencode-tools \
    podman crun conmon fuse-overlayfs iptables ip6tables \
    openssh-server openssh-client sudo shadow \
    bash curl ca-certificates jq zstd gpgv \
    python3 py3-yaml \
    tzdata kbd musl-locales terminus-font \
    iproute2 iputils ethtool pciutils usbutils \
    smartmontools dmidecode \
    logrotate chrony \
    dialog \
    fail2ban fail2ban-openrc \
    eudev udev-init-scripts \
    openssl \
    tar \
    >/tmp/apk.log 2>&1 || { tail -100 /tmp/apk.log; exit 1; }
rm -f /etc/update-grub.conf
for p in openrc linux-lts grub grub-efi mkinitfs podman tar; do
    apk info -e "$p" >/dev/null || { echo "ERROR: package $p not installed"; tail -40 /tmp/apk.log; exit 1; }
done
test -x /usr/sbin/grub-probe
test -d /lib/modules

# populate rootfs tree from current container FS (minus docker mounts)
tar -C / \
    --exclude=./rootfs \
    --exclude=./project \
    --exclude=./proc \
    --exclude=./sys \
    --exclude=./dev \
    --exclude=./run \
    --exclude=./tmp \
    --exclude=./var/cache/apk \
    --exclude=./.dockerenv \
    -cf - . | tar -C /rootfs -xf -

# OpenRC runlevels defaults
for s in hwclock modules sysfs hostname bootmisc networking syslog chronyd \
         udev udev-trigger udev-settle sshd nftables chronyd; do
    if [ -f /rootfs/etc/init.d/$s ]; then
        ln -sf /etc/init.d/$s /rootfs/etc/runlevels/boot/$s 2>/dev/null || true
        ln -sf /etc/init.d/$s /rootfs/etc/runlevels/default/$s 2>/dev/null || true
    fi
done
# sshd/nftables/chrony → default
for s in sshd nftables chronyd; do
    [ -f /rootfs/etc/init.d/$s ] && ln -sf /etc/init.d/$s /rootfs/etc/runlevels/default/$s
done
'

log "overlays (docker/root)"
# shellcheck source=scripts/versions-common.sh
source "$PROJECT_ROOT/scripts/versions-common.sh"
nida_versions_load
DISTRO_VERSION="$NIDA_VERSION"
sed "s/@NIDA_VERSION@/$DISTRO_VERSION/" "$PROJECT_ROOT/rootfs/alpine/etc-motd" >"$BUILD_DIR/motd.alpine"
sed "s/@NIDA_VERSION@/$DISTRO_VERSION/" "$PROJECT_ROOT/rootfs/alpine/etc-motd" >"$BUILD_DIR/motd.alpine.en"
sed "s/@NIDA_VERSION@/$DISTRO_VERSION/" "$PROJECT_ROOT/rootfs/alpine/etc-motd.ru" >"$BUILD_DIR/motd.alpine.ru"

# overlay-скрипт файлом — без ломания sh -c '...' вложенными кавычками
cat >"$BUILD_DIR/alpine-overlay.sh" <<'EOS'
set -euo pipefail
P=/project
R=/rootfs
cp /project/rootfs/alpine/etc-os-release "$R/etc/os-release"
cp /project/rootfs/alpine/etc-os-release "$R/usr/lib/os-release"
sed -i "s/@NIDA_VERSION@/${DISTRO_VERSION}/g" "$R/etc/os-release" "$R/usr/lib/os-release"
# Установленная система: serial getty на ttyS0, как на live.
if [ -f "$R/etc/inittab" ]; then
  if grep -q '^#ttyS0::' "$R/etc/inittab"; then
    sed -i 's|^#ttyS0::|ttyS0::|' "$R/etc/inittab"
  elif ! grep -q 'ttyS0::' "$R/etc/inittab"; then
    echo "ttyS0::respawn:/sbin/getty -L 115200 ttyS0 vt100" >>"$R/etc/inittab"
  fi
fi
install -D -m 0644 "$P/rootfs/alpine/etc-issue" "$R/etc/issue"
install -D -m 0644 "$P/rootfs/alpine/etc-issue.net" "$R/etc/issue.net"
install -D -m 0644 /motd "$R/etc/motd"
install -D -m 0644 /motd.en "$R/etc/nida/motd.en"
install -D -m 0644 /motd.ru "$R/etc/nida/motd.ru"
install -D -m 0644 "$P/rootfs/etc-containers-registries.conf" "$R/etc/containers/registries.conf"
install -D -m 0644 "$P/rootfs/etc-nida-mikopbx-container.conf" "$R/etc/nida/mikopbx-container.conf"
install -D -m 0644 "$P/rootfs/etc-nftables.conf" "$R/etc/nftables.conf"
mkdir -p "$R/etc/ssh/sshd_config.d"
install -D -m 0644 "$P/rootfs/etc-ssh-01-nida.conf" "$R/etc/ssh/sshd_config.d/01-nida.conf"
grep -q sshd_config.d "$R/etc/ssh/sshd_config" 2>/dev/null || \
  echo "Include /etc/ssh/sshd_config.d/*.conf" >>"$R/etc/ssh/sshd_config"
install -D -m 0755 "$P/rootfs/alpine/mikopbx.openrc" "$R/etc/init.d/mikopbx"
install -D -m 0755 "$P/rootfs/alpine/nida-firstboot.openrc" "$R/etc/init.d/nida-firstboot"
install -D -m 0755 "$P/rootfs/alpine/nida-atc-secret.openrc" "$R/etc/init.d/nida-atc-secret"
install -D -m 0755 "$P/rootfs/alpine/nida-atc-password-heal.openrc" "$R/etc/init.d/nida-atc-password-heal"
install -D -m 0755 "$P/rootfs/alpine/nida-onboard-connect.openrc" "$R/etc/init.d/nida-onboard-connect"
install -D -m 0755 "$P/rootfs/alpine/nida-onboard-connect-run" "$R/opt/nida/nida-onboard-connect-run"
install -D -m 0755 "$P/rootfs/alpine/nida-onboard-bootstrap.openrc" "$R/etc/init.d/nida-onboard-bootstrap"
install -D -m 0755 "$P/rootfs/alpine/nida-onboard-day2.openrc" "$R/etc/init.d/nida-onboard-day2"
[ -x "$P/onboard/bin/nida-onboard-musl" ] || {
  echo "ОШИБКА: нет onboard/bin/nida-onboard-musl — сначала scripts/build-onboard-musl.sh" >&2
  exit 1
}
install -D -m 0755 "$P/onboard/bin/nida-onboard-musl" "$R/opt/nida/nida-onboard"
if [ -s "$P/config/portal-signing-keys.json" ]; then
  install -D -m 0644 "$P/config/portal-signing-keys.json" "$R/usr/share/nida/portal-signing-keys.json"
else
  echo "WARN: нет config/portal-signing-keys.json: day-2 не проверяет подпись, пока нет ключа" >&2
fi
install -d -m 0755 "$R/usr/local/sbin"
ln -sfn /opt/nida/nida-onboard "$R/usr/local/sbin/nida-onboard"
install -D -m 0755 "$P/rootfs/alpine/nida-test-agent.openrc" "$R/etc/init.d/nida-test-agent"
install -D -m 0755 "$P/rootfs/alpine/nida-ota-test.openrc" "$R/etc/init.d/nida-ota-test"
install -D -m 0755 "$P/rootfs/alpine/nida-backup-test.openrc" "$R/etc/init.d/nida-backup-test"
install -D -m 0755 "$P/rootfs/alpine/nida-firstboot.sh" "$R/opt/nida/nida-firstboot.sh"
install -D -m 0755 "$P/rootfs/alpine/nida-atc-secret.sh" "$R/opt/nida/nida-atc-secret.sh"
install -D -m 0755 "$P/rootfs/nida-atc-password-heal.sh" "$R/opt/nida/nida-atc-password-heal.sh"
install -D -m 0755 "$P/rootfs/nida-test-agent.sh" "$R/opt/nida/nida-test-agent.sh"
install -D -m 0755 "$P/rootfs/nida-ota-test.sh" "$R/opt/nida/nida-ota-test.sh"
install -D -m 0755 "$P/rootfs/nida-backup-test.sh" "$R/opt/nida/nida-backup-test.sh"
ln -sf /etc/init.d/nida-firstboot "$R/etc/runlevels/default/nida-firstboot"
ln -sf /etc/init.d/nida-atc-secret "$R/etc/runlevels/default/nida-atc-secret"
ln -sf /etc/init.d/mikopbx "$R/etc/runlevels/default/mikopbx"
ln -sf /etc/init.d/nida-atc-password-heal "$R/etc/runlevels/default/nida-atc-password-heal"
ln -sf /etc/init.d/nida-test-agent "$R/etc/runlevels/default/nida-test-agent"
ln -sf /etc/init.d/nida-ota-test "$R/etc/runlevels/default/nida-ota-test"
ln -sf /etc/init.d/nida-backup-test "$R/etc/runlevels/default/nida-backup-test"
ln -sf /etc/init.d/nida-onboard-connect "$R/etc/runlevels/default/nida-onboard-connect"
ln -sf /etc/init.d/nida-onboard-bootstrap "$R/etc/runlevels/default/nida-onboard-bootstrap"
ln -sf /etc/init.d/nida-onboard-day2 "$R/etc/runlevels/default/nida-onboard-day2"
[ -f "$R/etc/init.d/fail2ban" ] && ln -sf /etc/init.d/fail2ban "$R/etc/runlevels/default/fail2ban"
mkdir -p "$R/etc/conf.d" "$R/etc/fail2ban/jail.d" "$R/etc/sudoers.d" "$R/etc/runlevels/boot"
# кириллица на установленной консоли: live грузит UniCyr только в installer.start
printf '%s\n' 'consolefont="UniCyr_8x16.psf.gz"' >"$R/etc/conf.d/consolefont"
[ -f "$R/etc/init.d/consolefont" ] && ln -sf /etc/init.d/consolefont "$R/etc/runlevels/boot/consolefont"
install -D -m 0440 "$P/rootfs/alpine/etc-sudoers-wheel" "$R/etc/sudoers.d/wheel"
printf '%s\n' 'PODMAN_IGNORE_CGROUPSV1_WARNING=1' \
  "IMAGE_REF=$MIKOPBX_PIN" >"$R/etc/conf.d/mikopbx"
printf '%s\n' 'PODMAN_IGNORE_CGROUPSV1_WARNING=1' >"$R/etc/conf.d/nida-atc-secret"
printf '%s\n' 'PODMAN_IGNORE_CGROUPSV1_WARNING=1' >"$R/etc/conf.d/nida-firstboot"
printf '%s\n' 'PODMAN_IGNORE_CGROUPSV1_WARNING=1' >"$R/etc/conf.d/nida-test-agent"
install -D -m 0644 "$P/rootfs/alpine/etc-fail2ban-nida-sshd.conf" \
  "$R/etc/fail2ban/jail.d/nida-sshd.conf"
install -D -m 0755 "$P/snapshots/nida-update" "$R/usr/local/sbin/nida-update"
install -D -m 0755 "$P/snapshots/nida-rollback" "$R/usr/local/sbin/nida-rollback"
install -D -m 0755 "$P/snapshots/nida-backup" "$R/usr/local/sbin/nida-backup"
[ -f "$P/snapshots/nida-snapshot" ] && \
  install -D -m 0755 "$P/snapshots/nida-snapshot" "$R/usr/local/sbin/nida-snapshot" || true
mkdir -p "$R/opt/nida/lib"
ln -sf /usr/local/sbin/nida-snapshot "$R/opt/nida/nida-snapshot" 2>/dev/null || true
ln -sf /usr/local/sbin/nida-update "$R/opt/nida/nida-update" 2>/dev/null || true
install -D -m 0755 "$P/rootfs/alpine/nida-doctor" "$R/usr/local/sbin/nida-doctor"
# периодический doctor (issue #87): busybox crond + /etc/crontabs/root раз в 5 минут
install -D -m 0755 "$P/rootfs/alpine/nida-doctor-scheduled.sh" "$R/usr/local/sbin/nida-doctor-scheduled"
[ -f "$R/etc/init.d/crond" ] || { echo "ОШИБКА: нет /etc/init.d/crond (busybox-openrc)"; exit 1; }
ln -sf /etc/init.d/crond "$R/etc/runlevels/default/crond"
install -D -m 0644 "$P/rootfs/alpine/nida-crontab-root" "$R/etc/crontabs/root"
install -D -m 0755 "$P/rootfs/nida-doctor-gui" "$R/usr/local/sbin/nida-doctor-gui"
install -D -m 0755 "$P/rootfs/nida-debug" "$R/usr/local/sbin/nida-debug"
install -D -m 0755 "$P/rootfs/nida-lock-atc-data.sh" "$R/opt/nida/nida-lock-atc-data.sh"
install -D -m 0644 "$P/rootfs/alpine/lib-checks.sh" "$R/opt/nida/lib/checks.sh"
install -D -m 0644 "$P/installer/lib/hardware.sh" "$R/opt/nida/lib/hardware.sh"
# hardware.sh вызывает ../bin/nida-probe
[ -x "$P/rust/bin/nida-probe-musl" ] || {
  echo "ОШИБКА: нет rust/bin/nida-probe-musl — сначала scripts/build-rust.sh musl" >&2
  exit 1
}
install -D -m 0755 "$P/rust/bin/nida-probe-musl" "$R/opt/nida/bin/nida-probe"
install -D -m 0644 "$P/rootfs/alpine/lib-checks-en.sh" "$R/opt/nida/lib/checks-en.sh"
# doctor GUI (#56) + OTA GUI (#58): ассеты как на Debian; runtime netsurf-fb — follow-up
install -d -m 0755 "$R/opt/nida/doctor/static" "$R/opt/nida/doctor/templates"
install -D -m 0755 "$P/doctor/gui/server.py" "$R/opt/nida/doctor/server.py"
install -D -m 0755 "$P/doctor/gui/launch-gui.sh" "$R/opt/nida/doctor/launch-gui.sh"
install -D -m 0644 "$P/doctor/gui/templates/layout.html" "$R/opt/nida/doctor/templates/layout.html"
install -D -m 0644 "$P/doctor/gui/static/style.css" "$R/opt/nida/doctor/static/style.css"
[ -f "$P/installer/branding/default/logo.png" ] && \
  install -D -m 0644 "$P/installer/branding/default/logo.png" "$R/opt/nida/doctor/static/logo.png" || true
install -d -m 0755 "$R/opt/nida/update/static"
install -D -m 0755 "$P/update/gui/server.py" "$R/opt/nida/update/server.py"
install -D -m 0755 "$P/update/gui/launch-gui.sh" "$R/opt/nida/update/launch-gui.sh"
install -D -m 0644 "$P/update/gui/static/style.css" "$R/opt/nida/update/static/style.css"
[ -f "$P/installer/branding/default/logo.png" ] && \
  install -D -m 0644 "$P/installer/branding/default/logo.png" "$R/opt/nida/update/static/logo.png" || true
install -D -m 0644 "$P/rootfs/etc-nida-release.pub" "$R/etc/nida/release.pub"
install -D -m 0644 "$P/rootfs/etc-nida-update.conf" "$R/etc/nida/update.conf"
install -d -m 0755 "$R/var/lib/nida"
install -d -m 0700 "$R/var/spool/mikopbx" "$R/var/spool/mikopbx/cf" "$R/var/spool/mikopbx/storage"
: >"$R/var/lib/nida/dockerenv"
: >"$R/etc/nida/mikopbx.env"
chmod 600 "$R/etc/nida/mikopbx.env"
rm -f "$R/.dockerenv"
mkdir -p "$R/dev" "$R/proc" "$R/sys" "$R/run" "$R/tmp" "$R/etc/network"
cat >"$R/etc/network/interfaces" <<EOF
auto lo
iface lo inet loopback

auto eth0
iface eth0 inet dhcp
EOF
# cgroup v2 unified — иначе crun: invalid file system type on /sys/fs/cgroup
if grep -q '^rc_cgroup_mode=' "$R/etc/rc.conf" 2>/dev/null; then
  sed -i 's/^#\?rc_cgroup_mode=.*/rc_cgroup_mode="unified"/' "$R/etc/rc.conf"
else
  printf '\nrc_cgroup_mode="unified"\n' >>"$R/etc/rc.conf"
fi
mkdir -p "$R/etc/runlevels/sysinit"
[ -f "$R/etc/init.d/cgroups" ] && ln -sf /etc/init.d/cgroups "$R/etc/runlevels/sysinit/cgroups"
mkdir -p "$R/etc/containers"
cat >"$R/etc/containers/containers.conf" <<'EOF'
[engine]
cgroup_manager = "cgroupfs"
events_logger = "file"
EOF
# sanity
test -f "$R/opt/nida/lib/checks.sh"
test -f "$R/opt/nida/lib/hardware.sh"
test -x "$R/opt/nida/bin/nida-probe"
grep -q '^ttyS0::' "$R/etc/inittab"
test -x "$R/usr/local/sbin/nida-doctor"
test -x "$R/usr/local/sbin/nida-doctor-scheduled"
test -f "$R/etc/crontabs/root" && grep -q nida-doctor-scheduled "$R/etc/crontabs/root"
test -L "$R/etc/runlevels/default/crond" && test -f "$R/etc/init.d/crond"
test -x "$R/usr/local/sbin/nida-debug"
test -x "$R/opt/nida/nida-lock-atc-data.sh"
test -x "$R/opt/nida/nida-onboard"
test "$(readlink "$R/usr/local/sbin/nida-onboard")" = /opt/nida/nida-onboard
test -x "$R/etc/init.d/nida-onboard-connect"
test -x "$R/opt/nida/nida-onboard-connect-run"
test -x "$R/etc/init.d/nida-onboard-bootstrap"
test -x "$R/etc/init.d/nida-onboard-day2"
test ! -e "$R/.dockerenv"
EOS
docker run --rm \
    -v "$ROOTFS:/rootfs" \
    -v "$PROJECT_ROOT:/project:ro" \
    -v "$BUILD_DIR/motd.alpine:/motd:ro" \
    -v "$BUILD_DIR/motd.alpine.en:/motd.en:ro" \
    -v "$BUILD_DIR/motd.alpine.ru:/motd.ru:ro" \
    -v "$BUILD_DIR/alpine-overlay.sh:/tmp/alpine-overlay.sh:ro" \
    -e DISTRO_VERSION="$DISTRO_VERSION" \
    -e MIKOPBX_PIN="$MIKOPBX_PIN" \
    "$ALPINE_IMAGE" sh /tmp/alpine-overlay.sh

# mkinitfs.conf через отдельный docker (root-owned tree; без printf '%s\n' в sh -c)
docker run --rm -v "$ROOTFS:/rootfs" "$ALPINE_IMAGE" sh -c 'mkdir -p /rootfs/etc/mkinitfs/features.d
cat > /rootfs/etc/mkinitfs/mkinitfs.conf <<EOF
features="base keymap ata scsi usb virtio lvm btrfs raid"
EOF'

# пересобрать initramfs-lts с LVM/btrfs/raid (пакетный alpine initrd без sbin/lvm)
log "mkinitfs golden (lvm+btrfs+raid)"
cat >"$BUILD_DIR/mkinitfs-golden.sh" <<'EOS'
set -e
mkdir -p /rootfs/proc /rootfs/sys /rootfs/dev /rootfs/tmp /rootfs/run /rootfs/boot
mount -t proc proc /rootfs/proc
mount -t sysfs sys /rootfs/sys
mount --rbind /dev /rootfs/dev
chroot /rootfs /bin/sh -ec '
K=$(ls /lib/modules | sort -V | tail -1)
rm -f /boot/initramfs-lts
mkinitfs -o /boot/initramfs-lts "$K"
zcat /boot/initramfs-lts | cpio -t 2>/dev/null | grep -q sbin/lvm
zcat /boot/initramfs-lts | cpio -t 2>/dev/null | grep -q sbin/btrfs
zcat /boot/initramfs-lts | cpio -t 2>/dev/null | grep -q dm-raid
ls -la /boot/initramfs-lts
'
EOS
docker run --rm --privileged \
    -v "$ROOTFS:/rootfs" \
    -v "$BUILD_DIR/mkinitfs-golden.sh:/tmp/mkinitfs-golden.sh:ro" \
    "$ALPINE_IMAGE" sh /tmp/mkinitfs-golden.sh

KVER="$(ls "$ROOTFS/lib/modules" | sort -V | tail -1)"
PODMAN_V="unknown"
ALPINE_REL="$(cat "$ROOTFS/etc/alpine-release" 2>/dev/null || echo unknown)"
python3 - <<PY
import json, pathlib
path = pathlib.Path("$BUILD_DIR/facts.json")
path.write_text(json.dumps({
    "debian_version": "alpine",
    "alpine_version": "$ALPINE_REL",
    "kernel_version": "$KVER",
    "podman_version": "$PODMAN_V",
    "track": "alpine",
}, indent=2) + "\n", encoding="utf-8")
PY

# Brand kit от root в docker (host user не пишет в root-owned rootfs)
docker run --rm \
    -v "$PROJECT_ROOT:/project:ro" \
    -v "$ROOTFS:/rootfs" \
    -v "$PROJECT_ROOT/scripts:/scripts:ro" \
    "$ALPINE_IMAGE" sh -c '
set -eu
# minirootfs tar is busybox and rejects GNU --owner=0/--group=0,
# which left branding kit dirs empty on 3.25. GNU tar from apk tar.
apk add --no-cache tar >/dev/null
tar --version | grep -q "GNU tar"
apk add --no-cache python3 py3-pip >/dev/null 2>&1 || true
pip install --break-system-packages cairosvg pillow >/dev/null 2>&1 || true
mkdir -p /rootfs/usr/share/nida/branding /rootfs/usr/share/nida/fonts \
         /rootfs/opt/nida/installer/branding
tar -C /project/branding/nida --owner=0 --group=0 -cf - . \
  | tar -C /rootfs/usr/share/nida/branding -xf -
tar -C /project/installer/branding --owner=0 --group=0 -cf - . \
  | tar -C /rootfs/opt/nida/installer/branding -xf -
cp -a /project/branding/nida/fonts/. /rootfs/usr/share/nida/fonts/ 2>/dev/null || true
chown -R root:root /rootfs/usr/share/nida /rootfs/opt/nida/installer/branding
test -f /rootfs/usr/share/nida/branding/nida.css
test -d /rootfs/opt/nida/installer/branding/default
test -d /rootfs/opt/nida/installer/branding/nida
'

log "pack $OUT_TAR"
rm -f "$OUT_TAR"
docker run --rm -v "$ROOTFS:/rootfs:ro" -v "$PAYLOAD:/out" "$ALPINE_IMAGE" sh -c '
apk add --no-cache tar zstd >/dev/null
tar -C /rootfs -cf - . | zstd -T0 -q -o /out/golden.tar.zst
'
( cd "$PAYLOAD" && sha256sum "golden.tar.zst" >"golden.tar.zst.sha256" )
# host user may not own rootfs; leave as-is under build/
log "готово: $(du -h "$OUT_TAR" | cut -f1) kernel=$KVER"
