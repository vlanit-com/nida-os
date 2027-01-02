# Развёртывание системы на целевой диск: LVM (linear или raid1-зеркало),
# subvolumes, golden image, fstab, загрузчик, импорт MikoPBX,
# firstboot-конфигурация.
# Все деструктивные операции — только после confirm_install() в основном скрипте.

SYS_MNT="/mnt/nida-target"
VG_NAME="vg0"
LV_ROOT="/dev/${VG_NAME}/root"
LV_DATA="/dev/${VG_NAME}/data"

# Создание хранилища: PV на каждом диске (p2), VG vg0, LV root/data.
# Один диск — linear, два диска — raid1-зеркало (по легу на диск).
# $1 — основной диск, $2 — (опционально) второй диск зеркала.
create_storage() {
    local disk_a="$1" disk_b="${2:-}"
    local sys_mib data_mib usable
    usable="$(usable_mib "$(disk_size_bytes "$disk_a")" ${disk_b:+"$(disk_size_bytes "$disk_b")"})"
    sys_mib="$(installer_root_mib "$usable")"

    log "PV: $(partition_device "$disk_a" 2)"
    pvcreate -y "$(partition_device "$disk_a" 2)" || die "$(nida_msg die.pvcreate)"
    if [ -n "$disk_b" ]; then
        log "PV (second disk): $(partition_device "$disk_b" 2)"
        pvcreate -y "$(partition_device "$disk_b" 2)" || die "$(nida_msg die.pvcreate_mirror)"
        vgcreate -y "$VG_NAME" \
            "$(partition_device "$disk_a" 2)" "$(partition_device "$disk_b" 2)" \
            || die "$(nida_msg die.vgcreate)"
        data_mib="$(lv_data_mib "$(disk_size_bytes "$disk_a")" "$(disk_size_bytes "$disk_b")")"
        [ "$data_mib" -gt 0 ] || die "$(nida_msg die.raid_small "mib=$sys_mib")"
        log "LV: root ${sys_mib}MiB, data ${data_mib}MiB (raid1, size of the smaller disk)"
        lvcreate -y --type raid1 -m 1 -n root -L "${sys_mib}M" "$VG_NAME" || die "$(nida_msg die.lv_root_raid)"
        lvcreate -y --type raid1 -m 1 -n data -L "${data_mib}M" "$VG_NAME" || die "$(nida_msg die.lv_data_raid)"
        # Initial sync идёт в фоне и догоняет после перезагрузки (bitmap).
        # НЕ ждать завершения: простаивающий массив во время записей
        # установки зависает на fstab/blkid (dm-raid1 idle × btrfs commit,
        # прогоны #12–#14; issue #43). Активный sync перекрывает
        # установку — прогоны #6/#7 стабильно проходили.
        log "RAID1: first sync runs in the background (it goes on after the restart)"
    else
        vgcreate -y "$VG_NAME" "$(partition_device "$disk_a" 2)" || die "$(nida_msg die.vgcreate)"
        log "LV: root ${sys_mib}MiB, data takes the rest (linear)"
        lvcreate -y -n root -L "${sys_mib}M" "$VG_NAME" || die "$(nida_msg die.lv_root)"
        lvcreate -y -n data -l 100%FREE "$VG_NAME" || die "$(nida_msg die.lv_data)"
    fi

    log "mkfs.vfat $(partition_device "$disk_a" 1) (EFI)"
    mkfs.vfat -F 32 -n NIDA_EFI "$(partition_device "$disk_a" 1)" || die "$(nida_msg die.mkfs_efi)"
    if [ -n "$disk_b" ]; then
        # метка ≤11 символов (ограничение mkfs.vfat; «NIDA_EFI_B» молча
        # роняла установщик через set -e — полевой дефект найден стендом)
        log "mkfs.vfat $(partition_device "$disk_b" 1) (EFI-B)"
        mkfs.vfat -F 32 -n NIDA-ESPB "$(partition_device "$disk_b" 1)" || die "$(nida_msg die.mkfs_efib)"
    fi
    log "mkfs.btrfs $LV_ROOT (System)"
    mkfs.btrfs -f -L nida-system "$LV_ROOT" || die "$(nida_msg die.mkfs_system)"
    log "mkfs.btrfs $LV_DATA (Data)"
    mkfs.btrfs -f -L nida-data "$LV_DATA" || die "$(nida_msg die.mkfs_data)"

    log "creating the subvolumes"
    mount "$LV_ROOT" /mnt
    btrfs subvolume create /mnt/@
    btrfs subvolume create /mnt/@var_log
    btrfs subvolume create /mnt/@snapshots
    umount /mnt

    mount "$LV_DATA" /mnt
    btrfs subvolume create /mnt/mikopbx-cf
    btrfs subvolume create /mnt/mikopbx-storage
    btrfs subvolume create /mnt/.snapshots
    umount /mnt
}

deploy_golden() {
    local disk_a="$1"
    local efi
    efi="$(partition_device "$disk_a" 1)"

    mkdir -p "$SYS_MNT"
    mount -o subvol=@,compress=zstd,noatime "$LV_ROOT" "$SYS_MNT"
    mkdir -p "$SYS_MNT/boot/efi" "$SYS_MNT/var/log" "$SYS_MNT/.snapshots" \
             "$SYS_MNT/var/spool/mikopbx/cf" "$SYS_MNT/var/spool/mikopbx/storage"

    log "unpacking the golden image (tar.zst)"
    tar -C "$SYS_MNT" --zstd -xpf "$PAYLOAD/golden.tar.zst"

    local sys_uuid data_uuid efi_uuid
    sys_uuid="$(blkid -s UUID -o value "$LV_ROOT")"
    data_uuid="$(blkid -s UUID -o value "$LV_DATA")"
    efi_uuid="$(blkid -s UUID -o value "$efi")"
    [ -n "$sys_uuid" ] && [ -n "$data_uuid" ] || die "$(nida_msg die.uuid)"

    log "fstab (UUID)"
    # ESP-A без nofail: при умершем диске A systemd уходит в emergency
    # mode до агента (стенд mirror, фаза degraded). nofail + таймаут 10 с —
    # как в чек-листе degraded-boot старого стика.
    cat > "$SYS_MNT/etc/fstab" <<EOF
UUID=$efi_uuid /boot/efi vfat umask=0077,nofail,x-systemd.device-timeout=10s 0 2
UUID=$sys_uuid / btrfs subvol=@,compress=zstd,noatime 0 1
UUID=$sys_uuid /var/log btrfs subvol=@var_log,noatime 0 2
UUID=$sys_uuid /.snapshots btrfs subvol=@snapshots,noatime 0 2
UUID=$data_uuid /var/spool/mikopbx/cf btrfs subvol=mikopbx-cf,compress=zstd,noatime 0 2
UUID=$data_uuid /var/spool/mikopbx/storage btrfs subvol=mikopbx-storage,compress=zstd,noatime 0 2
EOF

    # EFI-раздел монтируется для grub-install
    log "mount ESP $efi"
    mount "$efi" "$SYS_MNT/boot/efi" || die "$(nida_msg die.mount_esp)"
    log "ESP mounted"
}

# Системная конфигурация целевой системы (без chroot там, где возможно)
configure_target_system() {
    local hostname="$1" admin_user="$2" admin_pass="$3" ssh_enabled="$4" tz="$5"
    local kernel_args="${6:-}"

    echo "$hostname" > "$SYS_MNT/etc/hostname"
    echo "$tz" > "$SYS_MNT/etc/timezone"
    write_target_lang
    cat > "$SYS_MNT/etc/hosts" <<EOF
127.0.0.1	localhost
127.0.1.1	$hostname
::1	localhost ip6-localhost ip6-loopback
EOF
    ln -sf "/usr/share/zoneinfo/$tz" "$SYS_MNT/etc/localtime"

    # GRUB defaults: uuid корня определяется через fstab/grub-probe
    # Alpine nlplug-findfs + mdev: /dev/mapper/vg0-root часто нет (есть /dev/vg0/root) —
    # форсируем UUID + rootfstype, иначе first boot падает в emergency shell.
    local alpine_grub_extra=""
    if is_alpine_root "$SYS_MNT"; then
        # virtio+dm явно: nlplug coldplug иногда не успевает до mount.
        # btrfs в modules OK — в initrd теперь есть /sbin/btrfs.
        # fbcon=nodefer: иначе setfont/consolefont не биндит VT, кириллица = тофу
        alpine_grub_extra="fbcon=nodefer modules=virtio_blk,virtio_pci,virtio_scsi,dm-mod,btrfs"
    fi
    cat > "$SYS_MNT/etc/default/grub" <<EOF
GRUB_DEFAULT=0
GRUB_TIMEOUT=5
GRUB_DISTRIBUTOR="Nida OS"
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash console=tty0 console=ttyS0,115200"
GRUB_CMDLINE_LINUX="$kernel_args $alpine_grub_extra"
GRUB_DISABLE_OS_PROBER=true
GRUB_DISABLE_LINUX_UUID=false
GRUB_COLOR_NORMAL="white/black"
GRUB_COLOR_HIGHLIGHT="black/yellow"
EOF

    # локальный администратор (chroot)
    local encrypted
    encrypted="$(openssl passwd -6 "$admin_pass" 2>/dev/null || openssl passwd -1 "$admin_pass")"
    log "chroot: creating the administrator"
    if is_alpine_root "$SYS_MNT"; then
        chroot "$SYS_MNT" /bin/sh -c "
            mkdir -p /dev /proc /sys /run
            adduser -D -s /bin/bash '$admin_user' || true
            id '$admin_user' >/dev/null 2>&1 || adduser -D -s /bin/ash '$admin_user'
            addgroup '$admin_user' wheel 2>/dev/null || true
            echo '$admin_user:$admin_pass' | chpasswd
        " || die "$(nida_msg die.admin_alpine)"
    else
        chroot "$SYS_MNT" /bin/sh -c "
            useradd -m -s /bin/bash '$admin_user' 2>/dev/null || true
            usermod -aG sudo '$admin_user'
            echo '$admin_user:$encrypted' | chpasswd -e
        " || die "$(nida_msg die.admin)"
    fi

    # SSH host keys — генерируем ПРИ УСТАНОВКЕ (уникальны на устройстве,
    # в Golden Image их нет): sshd стартует с первой загрузки без падений
    # (issue #17). Drop-in 00-keygen остаётся подстраховкой.
    log "chroot: ssh-keygen -A"
    chroot "$SYS_MNT" /usr/bin/ssh-keygen -A || die "$(nida_msg die.ssh_keys)"

    log "chroot: enable/disable ssh"
    if is_alpine_root "$SYS_MNT"; then
        if [ "$ssh_enabled" = "yes" ]; then
            chroot "$SYS_MNT" rc-update add sshd default 2>/dev/null || true
        else
            chroot "$SYS_MNT" rc-update del sshd default 2>/dev/null || true
        fi
    else
        if [ "$ssh_enabled" = "yes" ]; then
            chroot "$SYS_MNT" systemctl enable ssh.service || true
        else
            chroot "$SYS_MNT" systemctl disable ssh.service || true
        fi
    fi
    write_target_tpm_status
    log "chroot: configure_target_system done"
}

# Язык установки → цель. Нет INSTALL_LANG → English.
write_target_lang() {
    local lang loc
    lang="$(nida_lang_normalize "${INSTALL_LANG:-en}")"
    loc="$(nida_locale_for "$lang")"
    install -d -m 0755 "$SYS_MNT/etc/nida"
    printf '%s\n' "$lang" > "$SYS_MNT/etc/nida/lang"
    chmod 644 "$SYS_MNT/etc/nida/lang"
    cat > "$SYS_MNT/etc/nida/locale.env" <<EOF
LANG=$loc
LANGUAGE=${loc%%.*}
NIDA_ONBOARD_LANG=$lang
EOF
    chmod 644 "$SYS_MNT/etc/nida/locale.env"
    mkdir -p "$SYS_MNT/etc/default"
    cat > "$SYS_MNT/etc/default/locale" <<EOF
LANG=$loc
LANGUAGE=${loc%%.*}
EOF
    # Alpine login не читает /etc/default/locale (musl). profile.d
    # выставляет тот же LANG / NIDA_ONBOARD_LANG, что Debian PAM.
    if is_alpine_root "$SYS_MNT"; then
        install -d -m 0755 "$SYS_MNT/etc/profile.d"
        cat > "$SYS_MNT/etc/profile.d/nida-lang.sh" <<'EOF'
# Nida OS: язык установки для login-сессий (Alpine).
if [ -r /etc/nida/locale.env ]; then
    set -a
    # shellcheck disable=SC1091
    . /etc/nida/locale.env
    set +a
elif [ -r /etc/nida/lang ]; then
    case "$(tr -d '[:space:]' < /etc/nida/lang)" in
        ru|ru_*) export LANG=ru_RU.UTF-8 LANGUAGE=ru_RU NIDA_ONBOARD_LANG=ru ;;
        *) export LANG=en_US.UTF-8 LANGUAGE=en_US NIDA_ONBOARD_LANG=en ;;
    esac
else
    export LANG="${LANG:-en_US.UTF-8}"
    export NIDA_ONBOARD_LANG="${NIDA_ONBOARD_LANG:-en}"
fi
EOF
        chmod 644 "$SYS_MNT/etc/profile.d/nida-lang.sh"
    fi
    # MOTD на языке установки. Нет файла шаблона - оставляем golden English.
    if [ "$lang" = ru ] && [ -f "$SYS_MNT/etc/nida/motd.ru" ]; then
        cp "$SYS_MNT/etc/nida/motd.ru" "$SYS_MNT/etc/motd"
    elif [ -f "$SYS_MNT/etc/nida/motd.en" ]; then
        cp "$SYS_MNT/etc/nida/motd.en" "$SYS_MNT/etc/motd"
    fi
    log "lang: $lang ($loc)"
}

# Зонд live-среды пишется на цель: /etc/nida/tpm.json
write_target_tpm_status() {
    local dest="$SYS_MNT/etc/nida/tpm.json"
    install -d -m 0755 "$SYS_MNT/etc/nida"
    if ! command -v collect_tpm_info >/dev/null 2>&1; then
        # shellcheck disable=SC1091
        . "$INSTALLER_DIR/lib/hardware.sh"
    fi
    tpm_status_json > "$dest" || die "$(nida_msg die.tpm_write "path=$dest")"
    chmod 644 "$dest"
    log "TPM status: $(tr -d '\n' < "$dest")"
}

configure_target_mikopbx() {
    local pbx_name="$1" admin_login="$2" admin_pass="$3" tz="${4:-Asia/Dubai}"
    local dns_raw="${5:-${NET_DNS:-9.9.9.9}}" dns_csv
    install -d -m 0700 "$SYS_MNT/etc/nida"
    printf '%s' "$admin_pass" > "$SYS_MNT/etc/nida/atc-admin-password"
    chmod 600 "$SYS_MNT/etc/nida/atc-admin-password"

    # DNS мастера для контейнера и внутренних настроек АТС (issue #94):
    # строгие IPv4, любой невалидный токен -> безопасный дефолт 9.9.9.9.
    dns_csv="$(python3 - "$dns_raw" <<'PYEOF'
import sys
sys.path.insert(0, "/opt/nida/provisioning")
import nida_quadlet
print(",".join(nida_quadlet.normalize_dns(sys.argv[1])))
PYEOF
)" || dns_csv="9.9.9.9"
    case "$dns_csv" in ''|*[!0-9.,]*) dns_csv="9.9.9.9" ;; esac
    local container_conf="$SYS_MNT/etc/nida/mikopbx-container.conf"
    if [ -f "$container_conf" ]; then
        sed -i '/^DNS=/d' "$container_conf"
    else
        printf 'STOP_TIMEOUT=120\nPIDS_LIMIT=8192\n' > "$container_conf"
    fi
    printf 'DNS=%s\n' "$dns_csv" >> "$container_conf"
    chmod 644 "$container_conf"

    if is_alpine_root "$SYS_MNT"; then
        # Alpine: env-файл для OpenRC mikopbx (не Quadlet)
        local envf="$SYS_MNT/etc/nida/mikopbx.env"
        {
            printf 'PBX_NAME=%s\n' "$pbx_name"
            printf 'WEB_ADMIN_LOGIN=%s\n' "$admin_login"
            printf 'TZ=%s\n' "$tz"
            printf 'PBX_TIMEZONE=%s\n' "$tz"
            printf 'SSH_PORT=23\n'
            printf 'ID_WWW_USER=1011\n'
            printf 'ID_WWW_GROUP=1011\n'
        } >"$envf"
        chmod 600 "$envf"
        [ -x "$SYS_MNT/etc/init.d/mikopbx" ] || die "$(nida_msg die.mikopbx_openrc)"
        return 0
    fi

    local quadlet="$SYS_MNT/etc/containers/systemd/mikopbx.container"
    [ -f "$quadlet" ] || die "$(nida_msg die.quadlet)"
    # блок NIDA-ENV (идемпотентно, маркеры совместимы с nida-provision).
    # ВАЖНО: блок должен быть в секции [Container] — Quadlet передаёт
    # Environment= в контейнер (--env) только оттуда; из [Service] переменная
    # остаётся окружением systemd-юнита, контейнер её не видит (дефект 1.2.4:
    # пароль веб-админа «из мастера» не доходил до MikoPBX).
    if ! grep -q "# NIDA-ENV-BEGIN" "$quadlet"; then
        sed -i 's/^\[Container\]$/[Container]\n# NIDA-ENV-BEGIN\n# NIDA-ENV-END/' "$quadlet"
    fi
    # параметры контейнера из настройки устройства (issue #16):
    # /etc/nida/mikopbx-container.conf (STOP_TIMEOUT, PIDS_LIMIT)
    local stop_timeout=120 pids_limit=8192
    if [ -f "$SYS_MNT/etc/nida/mikopbx-container.conf" ]; then
        stop_timeout="$(sed -n 's/^STOP_TIMEOUT=//p' "$SYS_MNT/etc/nida/mikopbx-container.conf" | head -1)"
        pids_limit="$(sed -n 's/^PIDS_LIMIT=//p' "$SYS_MNT/etc/nida/mikopbx-container.conf" | head -1)"
    fi
    case "$stop_timeout" in ''|*[!0-9]*) stop_timeout=120 ;; esac
    case "$pids_limit"   in ''|*[!0-9]*) pids_limit=8192  ;; esac
    sed -i -E "s/^StopTimeout=.*/StopTimeout=$stop_timeout/" "$quadlet"
    sed -i -E "s/^PidsLimit=.*/PidsLimit=$pids_limit/" "$quadlet"
    python3 - "$quadlet" "$pbx_name" "$admin_login" "$admin_pass" "$tz" "$dns_csv" <<'PYEOF'
import sys
sys.path.insert(0, "/opt/nida/provisioning")  # live-среда: общий модуль
import nida_quadlet

path, name, login, passwd, tz, dns_csv = sys.argv[1:7]
# общая реализация блока NIDA-ENV с nida-provision (ponytail #25).
# Пароль НЕ пишем в quadlet — он уезжает в Podman secret (см. Secret= в
# шаблоне); firstboot создаёт секрет из /etc/nida/atc-admin-password.
nida_quadlet.write_env_block(path, [
    ("PBX_NAME", name),
    ("WEB_ADMIN_LOGIN", login),
    # часовой пояс АТС = пояс устройства (issue #18):
    # TZ — системный пояс контейнера; PBX_TIMEZONE — PbxSettings через
    # DockerCloud (каждый старт, 12-factor); /etc/localtime проброшен Volume=
    ("TZ", tz),
    ("PBX_TIMEZONE", tz),
])
# DNS= пишется вне маркеров NIDA-ENV — повторный write_env_block их не трёт.
nida_quadlet.write_dns(path, dns_csv.split(","))
PYEOF
    chmod 600 "$quadlet"
}

# chroot-операции: initramfs + загрузчик.
# $1 — (опционально) второй диск зеркала: ESP-B + UEFI-запись на него.
install_bootloader() {
    local disk_b="${1:-}"
    mount_chroot_fs

    if is_alpine_root "$SYS_MNT"; then
        log "mkinitfs (chroot alpine, lvm+btrfs+virtio)"
        mkdir -p "$SYS_MNT/etc/mkinitfs/features.d"
        # conf с хоста — без вложенных кавычек в chroot sh -c
        cat >"$SYS_MNT/etc/mkinitfs/mkinitfs.conf" <<'EOF'
features="base keymap ata scsi usb virtio lvm btrfs raid"
EOF
        if [ ! -s "$SYS_MNT/etc/mkinitfs/features.d/virtio.modules" ]; then
            cat >"$SYS_MNT/etc/mkinitfs/features.d/virtio.modules" <<'EOF'
kernel/drivers/virtio
kernel/drivers/block/virtio_blk.ko*
kernel/drivers/scsi/virtio_scsi.ko*
EOF
        fi
        chroot "$SYS_MNT" /bin/sh -c '
            set -e
            test -x /sbin/btrfs || { echo "/sbin/btrfs is missing (btrfs-progs)"; exit 1; }
            test -x /sbin/lvm || { echo "/sbin/lvm is missing (lvm2)"; exit 1; }
            K=$(ls /lib/modules | sort -V | tail -1)
            test -n "$K"
            cat /etc/mkinitfs/mkinitfs.conf
            rm -f /boot/initramfs-lts "/boot/initramfs-$K"
            mkinitfs -o /boot/initramfs-lts "$K"
            # verify critical userspace landed in image
            zcat /boot/initramfs-lts | cpio -t 2>/dev/null | grep -q "sbin/btrfs" \
              || { echo "sbin/btrfs is missing in the initramfs"; exit 1; }
            zcat /boot/initramfs-lts | cpio -t 2>/dev/null | grep -q "sbin/lvm" \
              || { echo "sbin/lvm is missing in the initramfs"; exit 1; }
            zcat /boot/initramfs-lts | cpio -t 2>/dev/null | grep -q "dm-raid" \
              || { echo "dm-raid is missing in the initramfs"; exit 1; }
            ls -la /boot/initramfs-lts
            ln -sf initramfs-lts "/boot/initramfs-$K" 2>/dev/null || true
            ln -sf vmlinuz-lts "/boot/vmlinuz-$K" 2>/dev/null || true
        ' || die "$(nida_msg die.mkinitfs)"
    else
        log "update-initramfs (chroot)"
        chroot "$SYS_MNT" /bin/sh -c \
            "export DEBIAN_FRONTEND=noninteractive; update-initramfs -u -k all" \
            || die "$(nida_msg die.initramfs)"
    fi

    log "grub-install (chroot, ESP-A)"
    chroot "$SYS_MNT" /bin/sh -c \
        "grub-install --target=x86_64-efi --efi-directory=/boot/efi \
            --bootloader-id=NIDA --recheck" \
        || die "$(nida_msg die.grub)"

    log "fallback BOOTX64 (chroot)"
    chroot "$SYS_MNT" /bin/sh -c \
        "mkdir -p /boot/efi/EFI/BOOT && \
         cp /boot/efi/EFI/NIDA/grubx64.efi /boot/efi/EFI/BOOT/BOOTX64.efi" \
        || die "$(nida_msg die.bootx64)"

    log "grub-mkconfig (chroot)"
    chroot "$SYS_MNT" /bin/sh -c \
        "grub-mkconfig -o /boot/grub/grub.cfg" \
        || die "$(nida_msg die.grub_mkconfig)"

    if is_alpine_root "$SYS_MNT"; then
        # Alpine initramfs = mdev: LVM даёт /dev/vg0/root, а не всегда
        # /dev/mapper/… или /dev/dm-N (findfs UUID → dm-N без узла → ENOENT).
        log "alpine grub: root=/dev/vg0/root"
        sed -i \
            -e 's|root=UUID=[^ ]*|root=/dev/vg0/root|g' \
            -e 's|root=/dev/mapper/vg0-root|root=/dev/vg0/root|g' \
            -e 's|root=/dev/dm-[0-9]*|root=/dev/vg0/root|g' \
            "$SYS_MNT/boot/grub/grub.cfg"
        # на всякий случай: явный LV в GRUB_CMDLINE на будущие mkconfig
        if ! grep -q 'root=/dev/vg0/root' "$SYS_MNT/etc/default/grub"; then
            sed -i 's|^GRUB_CMDLINE_LINUX="|GRUB_CMDLINE_LINUX="root=/dev/vg0/root |' \
                "$SYS_MNT/etc/default/grub"
        fi
    fi

    if [ -n "$disk_b" ]; then
        # ESP-B: байт-в-байт копия ESP-A — диск B самодостаточен
        # (firmware грузит его при пропаже диска A). NVRAM-запись — бонус,
        # firmware без неё найдёт fallback BOOTX64.EFI.
        local esp_b
        esp_b="$(partition_device "$disk_b" 1)"
        log "ESP-B: copying $esp_b"
        mkdir -p /mnt/nida-esp-b
        mount "$esp_b" /mnt/nida-esp-b || die "$(nida_msg die.mount "path=$esp_b")"
        cp -a "$SYS_MNT/boot/efi/." /mnt/nida-esp-b/
        chroot "$SYS_MNT" efibootmgr -c -d "$disk_b" -p 1 \
            -L "NIDA-B" -l '\EFI\NIDA\grubx64.efi' 2>/dev/null \
            || log "WARN: no UEFI entry was made for disk B (the fallback BOOTX64 is there)"
        umount /mnt/nida-esp-b
    fi
}

# chroot-окружение: bind /proc /sys /dev /run (podman, grub, mkinitfs, efibootmgr)
mount_chroot_fs() {
    mkdir -p "$SYS_MNT/proc" "$SYS_MNT/sys" "$SYS_MNT/dev" "$SYS_MNT/dev/pts" \
             "$SYS_MNT/run" "$SYS_MNT/tmp"
    for d in proc sys dev run; do
        mountpoint -q "$SYS_MNT/$d" 2>/dev/null && continue
        # rbind для sys — сохраняет efivarfs (нужен efibootmgr/grub-install)
        if [ "$d" = "proc" ]; then
            mount -t proc proc "$SYS_MNT/proc" || die "$(nida_msg die.mount_proc)"
        else
            mount --rbind "/$d" "$SYS_MNT/$d" || die "$(nida_msg die.mount_chroot "dir=$d")"
        fi
    done
    if ! mountpoint -q "$SYS_MNT/dev/pts" 2>/dev/null; then
        mount --rbind /dev/pts "$SYS_MNT/dev/pts" 2>/dev/null || \
            mount -t devpts devpts "$SYS_MNT/dev/pts" 2>/dev/null || true
    fi
    # mkinitfs требует /dev/null и рабочий /tmp
    [ -e "$SYS_MNT/dev/null" ] || die "$(nida_msg die.chroot_dev)"
}

# Импорт образа MikoPBX в rootful Podman целевой системы (офлайн)
import_mikopbx_image() {
    local tag target_image payload_name
    tag="$(manifest_mikopbx_tag)" || exit 1
    target_image="localhost/nida/mikopbx:$tag"
    payload_name="mikopbx-$tag.tar.zst"
    mkdir -p "$SYS_MNT/var/lib/nida/payload"
    log "copying the MikoPBX files to the new system"
    cp "$PAYLOAD/$payload_name" "$SYS_MNT/var/lib/nida/payload/"

    log "importing the MikoPBX image into Podman (chroot)"
    mount_chroot_fs
    chroot "$SYS_MNT" /bin/sh -c "
        if ! podman image exists '$target_image'; then
            zstd -dc /var/lib/nida/payload/$payload_name | podman load
            src_tag=\$(podman images --format '{{.Repository}}:{{.Tag}}' | grep mikopbx | head -1)
            [ -n \"\$src_tag\" ] && podman tag \"\$src_tag\" '$target_image'
        fi
        podman image exists '$target_image'
    " || die "$(nida_msg die.mikopbx_import)"
}

unmount_target() {
    umount -R "$SYS_MNT" 2>/dev/null || umount -l "$SYS_MNT" 2>/dev/null || true
}

# Диагностика после установки (работает и в autoinstall)
post_install_report() {
    local disk="$1"
    log "post-install report: partitions of $disk"
    lsblk -o NAME,SIZE,FSTYPE,LABEL,UUID "$disk" 2>/dev/null | while read -r line; do log "  $line"; done
    log "fstab of the new system:"
    sed 's/^/  /' "$SYS_MNT/etc/fstab" 2>/dev/null | while read -r line; do log "$line"; done
    log "post-install report: end"
}
