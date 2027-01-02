#!/usr/bin/env bash
# scripts/10-golden-rootfs.sh — сборка Golden Image (устанавливаемой Debian 13).
# Выполняется внутри build-контейнера от root.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build"
ROOTFS="$BUILD_DIR/rootfs/golden"
PAYLOAD="$BUILD_DIR/payload"
mkdir -p "$ROOTFS" "$PAYLOAD"
rm -rf "${ROOTFS:?}"/*   # чистый старт шага

log() { printf '[golden] %s\n' "$*"; }

# --- пакеты целевой системы (без рекомендаций, минимальный набор) ---
GOLDEN_PACKAGES="
systemd-sysv dbus udev
linux-image-amd64 initramfs-tools busybox-static
grub-efi-amd64 grub-pc-bin grub-common
podman crun golang-github-containers-common systemd-resolved
btrfs-progs dosfstools e2fsprogs lvm2 gdisk efibootmgr
openssh-server sudo login
curl ca-certificates jq zstd gpgv
python3 python3-minimal python3-yaml
netsurf-fb netsurf-common
tzdata kbd
iproute2 iputils-ping ethtool pciutils usbutils smartmontools nvme-cli dmidecode
iptables nftables
wireguard-tools
tpm2-tools tpm-udev
qrencode
logrotate
unattended-upgrades fail2ban
plymouth plymouth-themes
systemd-timesyncd console-setup
util-linux coreutils
"

log "mmdebstrap: Debian 13 (trixie) minimal rootfs"
# три источника на bootstrap: пакеты сразу с кандидатами updates/security
mmdebstrap \
    --mode=root \
    --variant=apt \
    --architectures=amd64 \
    --aptopt='APT::Install-Recommends "false"' \
    --components="main contrib non-free-firmware" \
    --include="$GOLDEN_PACKAGES" \
    trixie "$ROOTFS" \
    "deb http://deb.debian.org/debian trixie main contrib non-free-firmware" \
    "deb http://deb.debian.org/debian-security trixie-security main contrib non-free-firmware" \
    "deb http://deb.debian.org/debian trixie-updates main contrib non-free-firmware"

# установленная система и unattended-upgrades: те же три источника
log "apt sources: trixie + updates + security"
cat > "$ROOTFS/etc/apt/sources.list.d/debian.list" <<'EOF'
deb http://deb.debian.org/debian trixie main contrib non-free-firmware
deb http://deb.debian.org/debian-security trixie-security main contrib non-free-firmware
deb http://deb.debian.org/debian trixie-updates main contrib non-free-firmware
EOF
rm -f "$ROOTFS/etc/apt/sources.list"

# mmdebstrap очищает resolv.conf — без него apt в chroot не резолвит
# (в rootfs это висячий symlink /run/systemd/resolve/... — cp не пишет через него)
rm -f "$ROOTFS/etc/resolv.conf"
cp -L /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
# гарантия последнего ядра: bootstrap может поставить не Candidate,
# если метапакет уже установлен — догоняем явно и проверяем Installed == Candidate
log "проверка последнего ядра"
chroot "$ROOTFS" sh -c '
    apt-get update -qq
    apt-get install -y -qq --only-upgrade linux-image-amd64
    # старое ядро (оставшееся после обновления метапакета) — вычищаем явно:
    # autoremove не всегда помечает его orphaned (зависит от того, как пакет
    # попал в систему), а два ядра раздувают образ и портят факты версий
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

# --- установка Nida-компонентов в rootfs ---
log "копирование Nida provisioning / quadlet / snapshots"
install -d -m 0755 "$ROOTFS/opt/nida"
cp -a "$PROJECT_ROOT/provisioning/." "$ROOTFS/opt/nida/provisioning/"
cp -a "$PROJECT_ROOT/snapshots/nida-snapshot" "$ROOTFS/opt/nida/"
# владение — строго root: cp -a сохраняет uid хостовой сборочной машины
# (в rootless-режиме — uid 1000), что ломает sudo и права в установленной
# системе (полевой дефект 1.2.4)
chown -R root:root "$ROOTFS/opt/nida"
install -D -m 0644 "$PROJECT_ROOT/quadlet/mikopbx.container" \
    "$ROOTFS/etc/containers/systemd/mikopbx.container"
# пароль веб-админа — в файле; читает только root (аудит cso #1)
chmod 600 "$ROOTFS/etc/containers/systemd/mikopbx.container"
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-containers-registries.conf" \
    "$ROOTFS/etc/containers/registries.conf"

# брендинг ОС
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-os-release" \
    "$ROOTFS/usr/lib/os-release"
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-os-release" \
    "$ROOTFS/etc/os-release"
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-issue" \
    "$ROOTFS/etc/issue"
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-issue.net" \
    "$ROOTFS/etc/issue.net"
# версия в макетах (motd) — из config/build.yaml; placeholder @NIDA_VERSION@,
# тот же источник, что имя ISO и меню GRUB (50-iso.sh): литерал версии в
# артефактах уже дважды давал релиз с чужой строкой (1.3.0, 1.3.1).
DISTRO_VERSION="$(sed -n 's/^  version: //p' "$PROJECT_ROOT/config/build.yaml" | head -1 | tr -d '"')"
[ -n "$DISTRO_VERSION" ] || { echo "[golden] ОШИБКА: version не найден в config/build.yaml" >&2; exit 1; }
sed "s/@NIDA_VERSION@/$DISTRO_VERSION/" "$PROJECT_ROOT/rootfs/etc-motd" > "$BUILD_DIR/motd.rendered"
install -D -m 0644 "$BUILD_DIR/motd.rendered" \
    "$ROOTFS/etc/motd"
sed "s/@NIDA_VERSION@/$DISTRO_VERSION/" "$PROJECT_ROOT/rootfs/etc-motd" > "$BUILD_DIR/motd.en"
sed "s/@NIDA_VERSION@/$DISTRO_VERSION/" "$PROJECT_ROOT/rootfs/etc-motd.ru" > "$BUILD_DIR/motd.ru"
install -D -m 0644 "$BUILD_DIR/motd.en" "$ROOTFS/etc/nida/motd.en"
install -D -m 0644 "$BUILD_DIR/motd.ru" "$ROOTFS/etc/nida/motd.ru"

# Параметры контейнера АТС (issue #16): установщик читает и пишет в quadlet
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-nida-mikopbx-container.conf" \
    "$ROOTFS/etc/nida/mikopbx-container.conf"

# Пин образа АТС для проверки mikopbx-image-pin (issue #115). Лежит в /etc,
# чтобы откат и бэкап переносили его вместе с quadlet.
MIKOPBX_PIN="$(sed -n 's/^  local_name: //p' "$PROJECT_ROOT/config/build.yaml" | head -1 | tr -d '"')"
[ -n "$MIKOPBX_PIN" ] || { echo "[golden] ОШИБКА: local_name не найден в config/build.yaml" >&2; exit 1; }
printf '%s\n' "$MIKOPBX_PIN" > "$ROOTFS/etc/nida/mikopbx-image-pin"

# OTA: команды обновления/отката, ключ релиза, конфиг канала
install -D -m 0755 "$PROJECT_ROOT/snapshots/nida-update" \
    "$ROOTFS/usr/local/sbin/nida-update"
install -D -m 0755 "$PROJECT_ROOT/snapshots/nida-rollback" \
    "$ROOTFS/usr/local/sbin/nida-rollback"
install -D -m 0755 "$PROJECT_ROOT/snapshots/nida-backup" \
    "$ROOTFS/usr/local/sbin/nida-backup"
# маркер Docker-среды для provisioning MikoPBX (issue #10): монтируется
# в контейнер как /.dockerenv:ro; без него DockerCloud не применяет env
install -d -m 0755 "$ROOTFS/var/lib/nida"
touch "$ROOTFS/var/lib/nida/dockerenv"

# диагностика (issue #9, #142): doctor на Rust + адаптер для тест-агента и GUI
[ -x "$PROJECT_ROOT/rust/bin/nida-doctor" ] || {
    echo "ОШИБКА: нет rust/bin/nida-doctor — сначала scripts/build-rust.sh" >&2
    exit 1
}
install -D -m 0755 "$PROJECT_ROOT/rust/bin/nida-doctor" \
    "$ROOTFS/usr/local/sbin/nida-doctor"
install -D -m 0755 "$PROJECT_ROOT/rootfs/nida-doctor-gui" \
    "$ROOTFS/usr/local/sbin/nida-doctor-gui"
install -D -m 0755 "$PROJECT_ROOT/rootfs/nida-debug" \
    "$ROOTFS/usr/local/sbin/nida-debug"
install -D -m 0755 "$PROJECT_ROOT/rootfs/nida-lock-atc-data.sh" \
    "$ROOTFS/opt/nida/nida-lock-atc-data.sh"
install -D -m 0644 "$PROJECT_ROOT/rootfs/lib-checks.sh" \
    "$ROOTFS/opt/nida/lib/checks.sh"
install -D -m 0644 "$PROJECT_ROOT/installer/lib/hardware.sh" \
    "$ROOTFS/opt/nida/lib/hardware.sh"
# hardware.sh вызывает ../bin/nida-probe
[ -x "$PROJECT_ROOT/installer/bin/nida-probe" ] || {
    echo "ОШИБКА: нет installer/bin/nida-probe — сначала scripts/build-rust.sh" >&2
    exit 1
}
install -D -m 0755 "$PROJECT_ROOT/installer/bin/nida-probe" \
    "$ROOTFS/opt/nida/bin/nida-probe"
# периодический doctor по таймеру (issue #87, #143): каждые 5 минут, только установленная система
[ -x "$PROJECT_ROOT/rust/bin/nida-doctor-scheduled" ] || {
    echo "ОШИБКА: нет rust/bin/nida-doctor-scheduled — сначала scripts/build-rust.sh" >&2
    exit 1
}
install -D -m 0755 "$PROJECT_ROOT/rust/bin/nida-doctor-scheduled" \
    "$ROOTFS/usr/local/sbin/nida-doctor-scheduled"
install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-doctor-scheduled.service" \
    "$ROOTFS/etc/systemd/system/nida-doctor-scheduled.service"
install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-doctor-scheduled.timer" \
    "$ROOTFS/etc/systemd/system/nida-doctor-scheduled.timer"
install -D -m 0644 "$PROJECT_ROOT/installer/lib/netsurf-fb.sh" \
    "$ROOTFS/opt/nida/lib/netsurf-fb.sh"
# doctor GUI (issue #56): HTTP + netsurf-fb
install -d -m 0755 "$ROOTFS/opt/nida/doctor/static" \
    "$ROOTFS/opt/nida/doctor/templates"
install -D -m 0755 "$PROJECT_ROOT/doctor/gui/server.py" \
    "$ROOTFS/opt/nida/doctor/server.py"
install -D -m 0755 "$PROJECT_ROOT/doctor/gui/launch-gui.sh" \
    "$ROOTFS/opt/nida/doctor/launch-gui.sh"
install -D -m 0644 "$PROJECT_ROOT/doctor/gui/templates/layout.html" \
    "$ROOTFS/opt/nida/doctor/templates/layout.html"
install -D -m 0644 "$PROJECT_ROOT/doctor/gui/static/style.css" \
    "$ROOTFS/opt/nida/doctor/static/style.css"
# OTA GUI (issue #58): HTTP + netsurf-fb, handoff из doctor
install -d -m 0755 "$ROOTFS/opt/nida/update/static"
install -D -m 0755 "$PROJECT_ROOT/update/gui/server.py" \
    "$ROOTFS/opt/nida/update/server.py"
install -D -m 0755 "$PROJECT_ROOT/update/gui/launch-gui.sh" \
    "$ROOTFS/opt/nida/update/launch-gui.sh"
install -D -m 0644 "$PROJECT_ROOT/update/gui/static/style.css" \
    "$ROOTFS/opt/nida/update/static/style.css"
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-nida-release.pub" \
    "$ROOTFS/etc/nida/release.pub"
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-nida-update.conf" \
    "$ROOTFS/etc/nida/update.conf"

# безопасность: автообновления, sshd, fail2ban
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-apt-20nida-auto-upgrades" \
    "$ROOTFS/etc/apt/apt.conf.d/20nida-auto-upgrades"
install -D -m 0755 "$PROJECT_ROOT/rootfs/nida-esp-sync" \
    "$ROOTFS/usr/local/sbin/nida-esp-sync"
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-apt-90nida-esp-sync" \
    "$ROOTFS/etc/apt/apt.conf.d/90nida-esp-sync"
# degraded-активация vg0 в initramfs (штатная автоактивация — только
# когда VG полна; при умершем диске зеркала без хука корень не найден)
install -D -m 0755 \
    "$PROJECT_ROOT/rootfs/etc-initramfs-tools-scripts-local-block-nida-lvm" \
    "$ROOTFS/etc/initramfs-tools/scripts/local-block/nida-lvm"
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-ssh-01-nida.conf" \
    "$ROOTFS/etc/ssh/sshd_config.d/01-nida.conf"
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-ssh-service-d-00-keygen.conf" \
    "$ROOTFS/etc/systemd/system/ssh.service.d/00-keygen.conf"
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-fail2ban-nida-sshd.conf" \
    "$ROOTFS/etc/fail2ban/jail.d/nida-sshd.conf"

# Plymouth: фирменная тема Nida (общий скрипт — та же логика в live rootfs)
"$PROJECT_ROOT/scripts/install-plymouth-theme.sh" "$ROOTFS"
# Brand kit: logos/fonts в /usr/share/nida и GUI static
bash "$PROJECT_ROOT/scripts/install-nida-branding.sh" "$ROOTFS" golden
# GPU KMS-модули в initramfs: без них ранний plymouth в initramfs сидит на
# текстовом фолбэке и графический splash не показывается (spec 1.3.2)
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-initramfs-tools-modules" \
    "$ROOTFS/etc/initramfs-tools/modules"
# #29/#30/#32 — после тем и пакетов
"$PROJECT_ROOT/scripts/slim-rootfs.sh" "$ROOTFS"

# кириллица на консоли (trixie: шрифты только в console-setup)
cat > "$ROOTFS/etc/vconsole.conf" <<'EOF'
FONT=CyrSlav-DejaVu30x16
EOF

# NTP: резервные серверы при отсутствии DHCP-опций
cat > "$ROOTFS/etc/systemd/timesyncd.conf" <<'EOF'
[Time]
FallbackNTP=0.deb.pool.ntp.org 1.deb.pool.ntp.org 2.deb.pool.ntp.org
EOF

# firewall default-deny (ADR-0003) и поведение кнопки питания
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-nftables.conf" \
    "$ROOTFS/etc/nftables.conf"
install -D -m 0644 "$PROJECT_ROOT/rootfs/etc-logind-01-nida.conf" \
    "$ROOTFS/etc/systemd/logind.conf.d/01-nida.conf"

# персистентные журналы (без /var/log/journal journald пишет в tmpfs)
mkdir -p "$ROOTFS/var/log/journal" "$ROOTFS/etc/systemd/journald.conf.d"
cat > "$ROOTFS/etc/systemd/journald.conf.d/01-nida.conf" <<'EOF'
[Journal]
Storage=persistent
SystemMaxUse=200M
EOF

# on-box клиент портала: бинарь в /opt/nida, службы ждут state.json
[ -x "$PROJECT_ROOT/onboard/bin/nida-onboard" ] || {
    echo "ОШИБКА: нет onboard/bin/nida-onboard — сначала scripts/build-onboard.sh" >&2
    exit 1
}
install -D -m 0755 "$PROJECT_ROOT/onboard/bin/nida-onboard" \
    "$ROOTFS/opt/nida/nida-onboard"
# команда в PATH гостя (как nida-doctor); юниты по-прежнему ExecStart в /opt/nida
install -d -m 0755 "$ROOTFS/usr/local/sbin"
ln -sfn /opt/nida/nida-onboard "$ROOTFS/usr/local/sbin/nida-onboard"
install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-onboard-connect.service" \
    "$ROOTFS/etc/systemd/system/nida-onboard-connect.service"
install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-onboard-bootstrap.service" \
    "$ROOTFS/etc/systemd/system/nida-onboard-bootstrap.service"
install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-onboard-day2.service" \
    "$ROOTFS/etc/systemd/system/nida-onboard-day2.service"
install -D -m 0644 "$PROJECT_ROOT/rootfs/wg-quick@wg-box.service.d/10-nida.conf" \
    "$ROOTFS/etc/systemd/system/wg-quick@wg-box.service.d/10-nida.conf"
# часы до старта туннеля (зовёт 10-nida.conf)
install -D -m 0755 "$PROJECT_ROOT/rootfs/nida-clock" \
    "$ROOTFS/usr/local/sbin/nida-clock"
install -d -m 0700 "$ROOTFS/etc/nida/onboard"
# публичный ключ подписи портала. Нет файла — привязка необязательна.
# Вернуть жёсткую проверку: файл /etc/nida/onboard/portal-key-required
if [ -s "$PROJECT_ROOT/config/portal-signing-keys.json" ]; then
    install -D -m 0644 "$PROJECT_ROOT/config/portal-signing-keys.json" \
        "$ROOTFS/usr/share/nida/portal-signing-keys.json"
else
    echo "WARN: нет config/portal-signing-keys.json: day-2 не проверяет подпись, пока нет ключа" >&2
fi

# first-boot служба
install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-firstboot.service" \
    "$ROOTFS/etc/systemd/system/nida-firstboot.service"
install -D -m 0755 "$PROJECT_ROOT/rootfs/nida-firstboot.sh" \
    "$ROOTFS/opt/nida/nida-firstboot.sh"
install -D -m 0644 "$PROJECT_ROOT/rootfs/99-nida.preset" \
    "$ROOTFS/etc/systemd/system-preset/99-nida.preset"
install -D -m 0755 "$PROJECT_ROOT/rootfs/nida-test-agent.sh" \
    "$ROOTFS/opt/nida/nida-test-agent.sh"
install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-test-agent.service" \
    "$ROOTFS/etc/systemd/system/nida-test-agent.service"
install -D -m 0755 "$PROJECT_ROOT/rootfs/nida-ota-test.sh" \
    "$ROOTFS/opt/nida/nida-ota-test.sh"
install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-ota-test.service" \
    "$ROOTFS/etc/systemd/system/nida-ota-test.service"
install -D -m 0755 "$PROJECT_ROOT/rootfs/nida-backup-test.sh" \
    "$ROOTFS/opt/nida/nida-backup-test.sh"
install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-backup-test.service" \
    "$ROOTFS/etc/systemd/system/nida-backup-test.service"
# preset-файл попадает в rootfs уже после установки пакетов — включаем службы явно
install -D -m 0755 "$PROJECT_ROOT/rootfs/nida-atc-password-heal.sh" \
    "$ROOTFS/opt/nida/nida-atc-password-heal.sh"
install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-atc-password-heal.service" \
    "$ROOTFS/etc/systemd/system/nida-atc-password-heal.service"
# secret пароля веб-админа — ранняя служба ДО mikopbx (issue #34)
install -D -m 0755 "$PROJECT_ROOT/rootfs/nida-atc-secret.sh" \
    "$ROOTFS/opt/nida/nida-atc-secret.sh"
install -D -m 0644 "$PROJECT_ROOT/rootfs/nida-atc-secret.service" \
    "$ROOTFS/etc/systemd/system/nida-atc-secret.service"
for unit in nida-firstboot.service nida-test-agent.service \
            nida-ota-test.service nida-backup-test.service \
            nida-atc-password-heal.service \
            nida-atc-secret.service \
            nida-onboard-connect.service \
            nida-onboard-bootstrap.service nida-onboard-day2.service \
            systemd-networkd.service systemd-resolved.service \
            systemd-timesyncd.service nftables.service \
            ssh.service fail2ban.service nida-doctor-scheduled.timer; do
    chroot "$ROOTFS" systemctl enable "$unit" 2>/dev/null || \
        echo "WARN: не удалось включить $unit"
done

# --- очистка уникальных идентификаторов (критично для Golden Image) ---
# resolv.conf был нужен только для сборочных apt-операций
rm -f "$ROOTFS/etc/resolv.conf"

log "очистка machine-id, SSH host keys, журналов"
rm -f "$ROOTFS/etc/machine-id" "$ROOTFS/var/lib/dbus/machine-id"
touch "$ROOTFS/etc/machine-id"  # systemd сгенерирует при первой загрузке
rm -f "$ROOTFS/etc/ssh/ssh_host_"*
rm -f "$ROOTFS/etc/hostname"
find "$ROOTFS/var/log" -type f -delete 2>/dev/null || true
: > "$ROOTFS/etc/fstab"   # установщик генерирует fstab цели
# чистый кэш apt внутри образа
rm -rf "$ROOTFS/var/cache/apt/"* "$ROOTFS/var/lib/apt/lists/"*

# --- факты версий для манифеста ---
DEBIAN_VERSION="$(cat "$ROOTFS/etc/debian_version")"
KERNEL_VERSION="$(basename "$(ls -d "$ROOTFS"/lib/modules/* | sort -V | tail -1)")"
PODMAN_VERSION="$(chroot "$ROOTFS" dpkg-query -W -f='${Version}' podman 2>/dev/null || echo unknown)"
cat > "$BUILD_DIR/facts.json" <<EOF
{
  "debian_version": "$DEBIAN_VERSION",
  "kernel_version": "$KERNEL_VERSION",
  "podman_version": "$PODMAN_VERSION"
}
EOF
log "факты: Debian $DEBIAN_VERSION, kernel $KERNEL_VERSION, podman $PODMAN_VERSION"

# --- упаковка ---
# guard владения: в Golden Image не должно быть файлов uid/gid >= 1000
# (системные пользователи пакетов — < 1000). Иначе установленная система
# получит файлы пользователя сборки — sudo/shadow в чужом владении, и
# установка фактически сломана (полевой дефект 1.2.4).
STRAY_OWNERS="$(find "$ROOTFS" -xdev \( -uid +999 -o -gid +999 \) -print -quit 2>/dev/null)"
[ -z "$STRAY_OWNERS" ] || {
    echo "ОШИБКА: файлы не в root-владении в Golden Image, первый: $STRAY_OWNERS" >&2
    find "$ROOTFS" -xdev \( -uid +999 -o -gid +999 \) -print | head -20 >&2
    exit 1
}
log "упаковка golden.tar.zst"
tar -C "$ROOTFS" --zstd -cpf "$PAYLOAD/golden.tar.zst" .
( cd "$PAYLOAD" && sha256sum golden.tar.zst > golden.tar.zst.sha256 )
log "готово: $PAYLOAD/golden.tar.zst ($(du -h "$PAYLOAD/golden.tar.zst" | cut -f1))"
