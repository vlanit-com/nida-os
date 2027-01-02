#!/usr/bin/env bash
# scripts/20-live-rootfs.sh — Live-среда установщика (Debian 13 + Nida Installer).
# Выполняется внутри build-контейнера от root.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build"
ROOTFS="$BUILD_DIR/rootfs/live"
STAGING="$BUILD_DIR/iso-staging"
mkdir -p "$ROOTFS" "$STAGING/live"
rm -rf "${ROOTFS:?}"/* "$STAGING/live/rootfs.squashfs"

log() { printf '[live] %s\n' "$*"; }

LIVE_PACKAGES="
systemd-sysv dbus udev
linux-image-amd64 initramfs-tools busybox-static
dialog locales ncurses-term
netsurf-fb netsurf-common
fonts-dejavu-core
gdisk parted
console-setup
btrfs-progs dosfstools e2fsprogs lvm2
openssh-server sudo
curl ca-certificates jq zstd tar
python3 python3-yaml
kbd tzdata
iproute2 iputils-ping ethtool pciutils usbutils nvme-cli dmidecode smartmontools
iptables nftables
tpm2-tools tpm-udev
grub-common
plymouth plymouth-themes
"

log "mmdebstrap: live rootfs"
# три источника на bootstrap: пакеты сразу с кандидатами updates/security
mmdebstrap \
    --mode=root \
    --variant=apt \
    --architectures=amd64 \
    --aptopt='APT::Install-Recommends "false"' \
    --components="main contrib non-free-firmware" \
    --include="$LIVE_PACKAGES" \
    trixie "$ROOTFS" \
    "deb http://deb.debian.org/debian trixie main contrib non-free-firmware" \
    "deb http://deb.debian.org/debian-security trixie-security main contrib non-free-firmware" \
    "deb http://deb.debian.org/debian trixie-updates main contrib non-free-firmware"

# live и установленная система: те же три источника
cat > "$ROOTFS/etc/apt/sources.list.d/debian.list" <<'EOF'
deb http://deb.debian.org/debian trixie main contrib non-free-firmware
deb http://deb.debian.org/debian-security trixie-security main contrib non-free-firmware
deb http://deb.debian.org/debian trixie-updates main contrib non-free-firmware
EOF
rm -f "$ROOTFS/etc/apt/sources.list"

# mmdebstrap очищает resolv.conf — без него apt в chroot не резолвит
# (в rootfs это висячий symlink — cp не пишет через него)
rm -f "$ROOTFS/etc/resolv.conf"
cp -L /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
log "проверка последнего ядра (live)"
chroot "$ROOTFS" sh -c '
    apt-get update -qq
    apt-get install -y -qq --only-upgrade linux-image-amd64
    NEW_KVER=$(ls /lib/modules | sort -V | tail -1)
    for d in /lib/modules/*; do
        k=$(basename "$d")
        [ "$k" = "$NEW_KVER" ] && continue
        echo "purge old kernel: linux-image-$k"
        DEBIAN_FRONTEND=noninteractive apt-get -y -qq purge "linux-image-$k"
    done
    apt-get autoremove -y -qq
    INSTALLED=$(dpkg-query -W -f=\${Version} linux-image-amd64)
    CANDIDATE=$(apt-cache policy linux-image-amd64 | awk "/Candidate:/{print \$2}")
    echo "kernel installed=$INSTALLED candidate=$CANDIDATE"
    [ "$INSTALLED" = "$CANDIDATE" ] || { echo "ОШИБКА: ядро устарело"; exit 1; }
'

log "локали (en_US.UTF-8, ru_RU.UTF-8)"
chroot "$ROOTFS" sh -c '
    sed -i -e "s/^# *en_US.UTF-8/en_US.UTF-8/" -e "s/^# *ru_RU.UTF-8/ru_RU.UTF-8/" /etc/locale.gen
    locale-gen
'
cat > "$ROOTFS/etc/default/locale" <<'EOF'
LANG=en_US.UTF-8
LANGUAGE=en_US:en
EOF

# PNG схем/лого для HTML-UI (если есть cairosvg в build-контейнере)
if command -v python3 >/dev/null && [ -f "$PROJECT_ROOT/scripts/render-gui-assets.py" ]; then
    python3 "$PROJECT_ROOT/scripts/render-gui-assets.py" || true
fi

log "установка Nida Installer и provisioning"
install -d -m 0755 "$ROOTFS/opt/nida"
# клиент на live: оператор видит MAC до установки (enrol идёт после first boot)
if [ -x "$PROJECT_ROOT/onboard/bin/nida-onboard" ]; then
    install -D -m 0755 "$PROJECT_ROOT/onboard/bin/nida-onboard" \
        "$ROOTFS/opt/nida/nida-onboard"
    install -d -m 0755 "$ROOTFS/usr/local/sbin"
    ln -sfn /opt/nida/nida-onboard "$ROOTFS/usr/local/sbin/nida-onboard"
fi
[ -x "$PROJECT_ROOT/installer/bin/nida-probe" ] || {
    echo "ОШИБКА: нет installer/bin/nida-probe — сначала scripts/build-rust.sh" >&2
    exit 1
}
[ -x "$PROJECT_ROOT/installer/bin/nida-validate" ] || {
    echo "ОШИБКА: нет installer/bin/nida-validate — сначала scripts/build-rust.sh" >&2
    exit 1
}
[ -x "$PROJECT_ROOT/installer/bin/nida-gui" ] || {
    echo "ОШИБКА: нет installer/bin/nida-gui — сначала scripts/build-rust.sh" >&2
    exit 1
}
cp -a "$PROJECT_ROOT/installer/." "$ROOTFS/opt/nida/installer/"
# исходники Rust/target не нужны в live
rm -rf "$ROOTFS/opt/nida/installer/tui-cursive/target"
cp -a "$PROJECT_ROOT/provisioning/." "$ROOTFS/opt/nida/provisioning/"
# branding kit + GUI logos/fonts
bash "$PROJECT_ROOT/scripts/install-nida-branding.sh" "$ROOTFS" live
# владение — строго root (cp -a сохраняет uid сборочной машины; полевой дефект 1.2.4)
chown -R root:root "$ROOTFS/opt/nida" "$ROOTFS/usr/share/nida"
chmod 0755 "$ROOTFS/opt/nida/installer/nida-installer"
chmod 0755 "$ROOTFS/opt/nida/installer/bin/"* 2>/dev/null || true
chmod 0755 "$ROOTFS/opt/nida/installer/gui/"*.sh 2>/dev/null || true
install -D -m 0644 "$PROJECT_ROOT/installer/lib/netsurf-fb.sh" \
    "$ROOTFS/opt/nida/lib/netsurf-fb.sh"
install -D -m 0755 "$PROJECT_ROOT/live/nida-init" "$ROOTFS/opt/nida/nida-init"
install -D -m 0755 "$PROJECT_ROOT/live/initramfs-hook-nida-live" \
    "$ROOTFS/etc/initramfs-tools/hooks/nida-live"
install -D -m 0644 "$PROJECT_ROOT/live/nida-installer.service" \
    "$ROOTFS/etc/systemd/system/nida-installer.service"
install -D -m 0644 "$PROJECT_ROOT/live/99-nida-live.preset" \
    "$ROOTFS/etc/systemd/system-preset/99-nida-live.preset"
echo "nida-pbx-live" > "$ROOTFS/etc/hostname"
# кириллица в TUI мастера: консольный шрифт с Cyrillic
cat > "$ROOTFS/etc/vconsole.conf" <<'EOF'
FONT=CyrSlav-DejaVu30x16
EOF
# ssh в live-среде не нужен (ключи удалены, сервис падает)
chroot "$ROOTFS" systemctl mask ssh.service 2>/dev/null || true
# preset-файл попадает в rootfs уже после установки пакетов — включаем явно
chroot "$ROOTFS" systemctl enable nida-installer.service 2>/dev/null || true

# Plymouth: фирменная тема Nida — splash на загрузке live-установщика
# (тот же скрипт, что и в golden; installer.service ждёт plymouth-quit-wait)
"$PROJECT_ROOT/scripts/install-plymouth-theme.sh" "$ROOTFS"
# #29/#30/#32 — после тем и пакетов
"$PROJECT_ROOT/scripts/slim-rootfs.sh" "$ROOTFS"

# очистка
rm -f "$ROOTFS/etc/resolv.conf" "$ROOTFS/etc/machine-id" "$ROOTFS/var/lib/dbus/machine-id"
touch "$ROOTFS/etc/machine-id"
rm -f "$ROOTFS/etc/ssh/ssh_host_"*
find "$ROOTFS/var/log" -type f -delete 2>/dev/null || true
rm -rf "$ROOTFS/var/cache/apt/"* "$ROOTFS/var/lib/apt/lists/"*

# guard владения (аналогично 10-golden-rootfs.sh)
STRAY_OWNERS="$(find "$ROOTFS" -xdev \( -uid +999 -o -gid +999 \) -print -quit 2>/dev/null)"
[ -z "$STRAY_OWNERS" ] || {
    echo "ОШИБКА: файлы не в root-владении в Live rootfs, первый: $STRAY_OWNERS" >&2
    find "$ROOTFS" -xdev \( -uid +999 -o -gid +999 \) -print | head -20 >&2
    exit 1
}
log "squashfs -> live/rootfs.squashfs"
mksquashfs "$ROOTFS" "$STAGING/live/rootfs.squashfs" \
    -comp zstd -Xcompression-level 15 -noappend -quiet
log "готово: $(du -h "$STAGING/live/rootfs.squashfs" | cut -f1)"
