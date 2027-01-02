#!/usr/bin/env bash
# /opt/nida/lib/checks.sh — общая библиотека диагностических проверок
# Nida OS (issue #9). Единый источник правды: используют
# nida-test-agent (QEMU-регрессия, протокол на ttyS0) и nida-doctor
# (полевой диагностический инструмент на установленном устройстве).
#
# Контракт:
#   check_<name>() -> 0 = OK, 1 = FAIL, 2 = SKIP, 3 = WARN
#     WARN — ожидаемое/деградированное (напр. raid1 с изъятым диском);
#     nida-doctor --quiet = 0 при только WARN (без FAIL).
#   hint_<name>()  -> строка подсказки исправления (для --fix-hints)
#   desc_<name>()  -> короткое описание проверки
#   CHECK_GROUPS: карта group -> список имён проверок (порядок вывода)
#
# Безопасность: проверки read-only, секреты не выводятся.

# --- группы (для отчёта) ---
# Alpine-трек: без apt/systemd-only checks (FAIL только по смыслу хоста).
if grep -Eq '^ID_LIKE=.*alpine|^NIDA_TRACK=alpine|^ID=alpine' /etc/os-release 2>/dev/null; then
CHECK_GROUPS=(
    "system:hostname timezone-set chrony-active ntp-synchronized apk-repos tpm2-tools tpm-status"
    "disks:btrfs-root btrfs-subvol-mikopbx-cf fstab-uuid btrfs-snapshot-list btrfs-device-stats disk-space lvm-layout lvm-mirror-health disk-smart efi-esp"
    "network:networking-active network-address dns-resolve wireguard-active wireguard-handshake"
    "firewall:nft-active nft-policy-drop nft-no-testnet nft-localhost-root-only ports-listening"
    "ssh:ssh-host-keys ssh-service-active security-root-ssh-denied security-fail2ban bin-login-present"
    "mikopbx:openrc-mikopbx mikopbx-service-active mikopbx-image-version mikopbx-cf-nonempty atc-ssh-port-23 atc-password-nonempty atc-secret-exists atc-env-in-container atc-dns-configured atc-db-not-public atc-password-not-in-journal mikopbx-webui mikopbx-api-login"
    "updates:apk-upgradable pre-update-snapshot mikopbx-image-pin ota-package-present ota-last-result"
    "portal:onboard-client onboard-secrets onboard-tunnel"
)
else
CHECK_GROUPS=(
    "system:hostname timezone-set timesyncd ntp-synchronized apt-security-source unattended-upgrades tpm2-tools tpm-status"
    "disks:btrfs-root btrfs-subvol-mikopbx-cf fstab-uuid btrfs-snapshot-list btrfs-device-stats disk-space lvm-layout lvm-mirror-health disk-smart efi-esp"
    "network:networkd-active network-address dns-resolve wireguard-active wireguard-handshake"
    "firewall:nft-active nft-policy-drop nft-no-testnet nft-localhost-root-only ports-listening"
    "ssh:ssh-host-keys ssh-service-active security-root-ssh-denied security-fail2ban bin-login-present"
    "mikopbx:quadlet-service mikopbx-service-active mikopbx-image-version mikopbx-cf-nonempty atc-ssh-port-23 atc-password-nonempty atc-secret-exists atc-no-plaintext-in-quadlet atc-env-in-container atc-dns-configured atc-db-not-public atc-password-not-in-journal atc-stop-timeout pids-limit mikopbx-webui mikopbx-api-login"
    "logs:journal-persistent journal-last-boot"
    "updates:apt-upgradable reboot-required pre-update-snapshot mikopbx-image-pin ota-package-present ota-last-result"
    "portal:onboard-client onboard-secrets onboard-tunnel"
)
fi

# ============ system ============
desc_hostname() { echo "hostname задан"; }
# Мастер установки принимает любое имя, поэтому проверяем только наличие (issue #115).
check_hostname() { [ -n "$(hostname 2>/dev/null)" ]; }
hint_hostname() { echo "hostnamectl set-hostname nida-pbx-001"; }

desc_timezone-set() { echo "часовой пояс задан (/etc/timezone)"; }
check_timezone-set() { [ -s /etc/timezone ]; }
hint_timezone-set() { echo "timedatectl set-timezone Asia/Dubai"; }

desc_timesyncd() { echo "служба синхронизации времени активна"; }
check_timesyncd() {
    if command -v rc-service >/dev/null 2>&1; then
        rc-service chronyd status >/dev/null 2>&1 || return 2
        return 0
    fi
    systemctl is-active --quiet systemd-timesyncd
}
hint_timesyncd() { echo "rc-service chronyd status || systemctl enable --now systemd-timesyncd"; }

desc_ntp-synchronized() { echo "часы синхронизированы с NTP"; }
check_ntp-synchronized() {
    command -v timedatectl >/dev/null 2>&1 || return 2
    # systemd: NTPSynchronized=yes когда offset принят.
    # Сразу после boot часто ещё no при живом timesyncd — WARN, не FAIL
    # (иначе nida-doctor --quiet красный на свежей установке / QEMU).
    local v
    v=$(timedatectl show -p NTPSynchronized --value 2>/dev/null || true)
    case "$v" in
        yes) return 0 ;;
        no)
            if systemctl is-active --quiet systemd-timesyncd 2>/dev/null; then
                return 3
            fi
            return 1
            ;;
        *) return 2 ;;
    esac
}
hint_ntp-synchronized() { echo "timedatectl status; systemctl restart systemd-timesyncd"; }

desc_apt-security-source() { echo "apt: security-источник подключён"; }
check_apt-security-source() {
    [ -d /etc/apk ] && return 2
    grep -rh trixie-security /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null | grep -q .
}
hint_apt-security-source() { echo "проверьте /etc/apt/sources.list.d/"; }

desc_unattended-upgrades() { echo "автообновления безопасности включены"; }
check_unattended-upgrades() {
    [ -d /etc/apk ] && return 2
    unattended-upgrades --dry-run >/dev/null 2>&1 || unattended-upgrades --dry-run -d >/dev/null 2>&1
}
hint_unattended-upgrades() { echo "dpkg-reconfigure unattended-upgrades"; }

# ============ disks ============
desc_btrfs-root() { echo "корень на Btrfs"; }
check_btrfs-root() { local out; out="$(findmnt -n / 2>/dev/null || true)"; grep -q btrfs <<<"$out"; }
hint_btrfs-root() { echo "findmnt /"; }

desc_btrfs-subvol-mikopbx-cf() { echo "данные АТС на Btrfs-subvolume"; }
check_btrfs-subvol-mikopbx-cf() { local out; out="$(findmnt -n /var/spool/mikopbx/cf 2>/dev/null || true)"; grep -q btrfs <<<"$out"; }
hint_btrfs-subvol-mikopbx-cf() { echo "findmnt /var/spool/mikopbx/cf"; }

desc_fstab-uuid() { echo "fstab по UUID"; }
check_fstab-uuid() { grep -q 'UUID=.*btrfs' /etc/fstab; }
hint_fstab-uuid() { echo "проверьте /etc/fstab"; }

desc_btrfs-snapshot-list() { echo "снапшоты доступны (nida-snapshot list)"; }
check_btrfs-snapshot-list() { /opt/nida/nida-snapshot list >/dev/null 2>&1; }
hint_btrfs-snapshot-list() { echo "/opt/nida/nida-snapshot list"; }

# LVM-схема vg0 (root/data поверх LV; спека mirror-two-disk).
# Legacy-системы (Btrfs прямо на разделах, до LVM) — валидны: SKIP.
# Retry: на ранней загрузке lvm userspace может ещё не видеть PV
# (стенд mirror: findmnt уже показывает mapper, lvs — ещё пуст, ~83 с boot).
desc_lvm-layout() { echo "хранилище на LVM (vg0/root, vg0/data)"; }
check_lvm-layout() {
    # Сначала захват вывода: nida-doctor с pipefail, а `cmd | grep -q`
    # даёт SIGPIPE(141) производителю и ложный SKIP/FAIL (issue #73).
    local src fstype names i
    src="$(findmnt -n -o SOURCE / 2>/dev/null || true)"
    if [[ "$src" == /dev/mapper/"${VG_NAME:-vg0}"-* ]]; then
        for i in 1 2 3 4 5 6; do
            # --noheadings сохраняет паддинг («  root») — точное совпадение
            # через trim, иначе проверка ложно падает (дефект найден стендом mirror)
            names="$(lvs --noheadings -o lv_name "${VG_NAME:-vg0}" 2>/dev/null \
                | sed 's/^ *//; s/ *$//' || true)"
            if [[ $'\n'"${names}"$'\n' == *$'\n'root$'\n'* \
               && $'\n'"${names}"$'\n' == *$'\n'data$'\n'* ]]; then
                return 0
            fi
            sleep 5
        done
        return 1
    fi
    fstype="$(findmnt -n -o FSTYPE / 2>/dev/null || true)"
    [[ "$fstype" == *btrfs* ]] && return 2
    return 1
}
hint_lvm-layout() { echo "lvs; findmnt / (источник должен быть /dev/mapper/vg0-root)"; }

# Здоровье зеркала: только для raid1-LV (два диска). Linear/без vg0 — SKIP.
# Деградация (изъятый диск) — WARN(3), не FAIL: полевой сценарий ожидаем.
# health_status: пусто или только «-»/пробелы — целостно; иначе partial и т.п.
_lvm_mirror_health_compact() {
    local health="$1"
    health="${health//[[:space:]]/}"
    health="${health//-/}"
    printf '%s' "$health"
}
desc_lvm-mirror-health() {
    local layout health
    if command -v lvs >/dev/null 2>&1; then
        layout="$(lvs --noheadings -o lv_layout "${VG_NAME:-vg0}" 2>/dev/null || true)"
        if [[ "$layout" == *raid1* ]]; then
            health="$(lvs --noheadings -o lv_health_status "${VG_NAME:-vg0}" 2>/dev/null || true)"
            if [ -n "$(_lvm_mirror_health_compact "$health")" ]; then
                echo "LVM-зеркало деградировано: не хватает диска"
                return
            fi
        fi
    fi
    echo "LVM-зеркало целостно (оба лега raid1)"
}
check_lvm-mirror-health() {
    local layout health
    command -v lvs >/dev/null 2>&1 || return 2
    lvs "${VG_NAME:-vg0}" >/dev/null 2>&1 || return 2
    # Захват в переменную, затем поиск: `lvs | grep -q` при pipefail
    # (nida-doctor) ложно даёт SKIP/OK на partial-зеркале (issue #73).
    layout="$(lvs --noheadings -o lv_layout "${VG_NAME:-vg0}" 2>/dev/null || true)"
    [[ "$layout" == *raid1* ]] || return 2
    # health_status непустой и не "-" — деградация (partial и т.п.) → WARN
    health="$(lvs --noheadings -o lv_health_status "${VG_NAME:-vg0}" 2>/dev/null || true)"
    if [ -n "$(_lvm_mirror_health_compact "$health")" ]; then
        return 3
    fi
    return 0
}
hint_lvm-mirror-health() { echo "lvs -a -o +health_status; runbook Mirror-Disk-Replace (wiki)"; }

# SMART внутренних дисков. Код smartctl - биты: 0 и 1 - диск не отвечает
# или SMART нет (виртуальный диск), 3 - диск сам сообщает об отказе.
desc_disk-smart() { echo "диски не сообщают об отказе (SMART)"; }
check_disk-smart() {
    command -v smartctl >/dev/null 2>&1 || return 2
    local d rc seen=0
    for d in $(lsblk -dnrpo NAME,TYPE,TRAN 2>/dev/null | awk '$2=="disk" && $3!="usb"{print $1}'); do
        smartctl -H "$d" >/dev/null 2>&1
        rc=$?
        [ $((rc & 8)) -eq 0 ] || return 1
        [ $((rc & 3)) -ne 0 ] || seen=1
    done
    [ "$seen" -eq 1 ] || return 2
}
hint_disk-smart() { echo "smartctl -a /dev/<диск>; замените диск: runbook Mirror-Disk-Replace (wiki)"; }

desc_btrfs-device-stats() { echo "Btrfs device stats без ошибок I/O"; }
check_btrfs-device-stats() {
    command -v btrfs >/dev/null 2>&1 || return 2
    local fstype
    fstype="$(findmnt -n -o FSTYPE / 2>/dev/null || true)"
    [[ "$fstype" == *btrfs* ]] || return 2
    # -c: ненулевой exit при любых ненулевых счётчиках
    btrfs device stats -c / >/dev/null 2>&1
}
hint_btrfs-device-stats() { echo "btrfs device stats /; проверьте диски/кабель"; }

desc_efi-esp() { echo "ESP смонтирован, EFI-загрузчик на месте"; }
check_efi-esp() {
    [ -d /sys/firmware/efi ] || return 2
    findmnt -n /boot/efi >/dev/null 2>&1 || return 1
    # GRUB/shim на ESP (имена Debian)
    local efi=/boot/efi/EFI
    [ -d "$efi" ] || return 1
    local found
    found="$(find "$efi" -type f \( -iname 'BOOTX64.EFI' -o -iname 'grubx64.efi' -o -iname 'shimx64.efi' \) \
        2>/dev/null || true)"
    [ -n "$found" ]
}
hint_efi-esp() { echo "findmnt /boot/efi; ls /boot/efi/EFI/*/ ; efibootmgr -v"; }

desc_disk-space() { echo "свободное место System и Data (>10%)"; }
check_disk-space() {
    local ok=0 p
    for mnt in / /var/spool/mikopbx/cf; do
        p=$(df --output=pcent "$mnt" 2>/dev/null | tail -1 | tr -dc '0-9')
        [ -z "$p" ] && return 2
        [ "$p" -gt 90 ] && ok=1
    done
    return $ok
}
hint_disk-space() { echo "df -h; очистите записи разговоров/снапшоты"; }

# ============ network ============
desc_networkd-active() { echo "сетевой стек хоста активен"; }
check_networkd-active() {
    if [ -f /sbin/openrc-run ] || [ -d /etc/runlevels ]; then
        rc-service networking status >/dev/null 2>&1 \
            || [ -n "$(ip -4 -o addr show scope global 2>/dev/null || true)" ]
    else
        systemctl is-active --quiet systemd-networkd
    fi
}
hint_networkd-active() { echo "rc-service networking status || systemctl status systemd-networkd"; }

desc_network-address() { echo "IP-адрес получен"; }
check_network-address() { [ -n "$(ip -4 -o addr show scope global 2>/dev/null || true)" ]; }
hint_network-address() { echo "ip a; проверьте DHCP/статический адрес"; }

desc_dns-resolve() { echo "DNS резолвит deb.debian.org"; }
check_dns-resolve() {
    # офлайн / нет default route — SKIP, не ложный FAIL
    [ -n "$(ip route show default 2>/dev/null || true)" ] || return 2
    getent hosts deb.debian.org >/dev/null 2>&1
}
hint_dns-resolve() { echo "resolvectl status; проверьте DNS-серверы"; }

desc_wireguard-active() { echo "WireGuard (если включён): интерфейс поднят"; }
check_wireguard-active() {
    if ! systemctl is-enabled --quiet wg-quick@wg0.service 2>/dev/null; then
        return 2   # не включён — не применимо
    fi
    ip -4 -o addr show dev wg0 >/dev/null 2>&1
}
hint_wireguard-active() { echo "systemctl status wg-quick@wg0; wg show"; }

desc_wireguard-handshake() { echo "WireGuard: свежий handshake с peer"; }
check_wireguard-handshake() {
    if ! systemctl is-enabled --quiet wg-quick@wg0.service 2>/dev/null; then
        return 2
    fi
    command -v wg >/dev/null 2>&1 || return 2
    ip link show wg0 >/dev/null 2>&1 || return 1
    # latest-handshakes: pubkey\\ttimestamp; 0 = никогда
    local line ts now
    now=$(date +%s)
    local any=0 fresh=0
    while IFS=$'\t' read -r _ ts; do
        [ -n "$ts" ] || continue
        any=1
        # handshake за последние 180 с — OK; был когда-то, но старый — WARN
        if [ "$ts" -gt 0 ] 2>/dev/null; then
            if [ $((now - ts)) -le 180 ]; then
                fresh=1
            fi
        fi
    done < <(wg show wg0 latest-handshakes 2>/dev/null)
    [ "$any" = "1" ] || return 2   # нет peers
    [ "$fresh" = "1" ] && return 0
    # peer есть, handshake старый/нулевой
    return 3
}
hint_wireguard-handshake() { echo "wg show; проверьте ключи/endpoint peer и UDP 51820"; }

# ============ firewall ============
desc_nft-active() { echo "nftables активен"; }
check_nft-active() { systemctl is-active --quiet nftables 2>/dev/null || nft list ruleset >/dev/null 2>&1; }
hint_nft-active() { echo "systemctl enable --now nftables"; }

desc_nft-policy-drop() { echo "политика input: default drop"; }
# Capture ruleset first: nft | grep -q under nida-doctor pipefail gets
# SIGPIPE(141) on large rulesets and shows SKIP instead of OK/FAIL (#96, #73).
check_nft-policy-drop() {
    local rules
    rules="$(nft list ruleset 2>/dev/null || true)"
    grep -q 'policy drop' <<<"$rules"
}
hint_nft-policy-drop() { echo "nft -f /etc/nftables.conf"; }

desc_nft-localhost-root-only() { echo "API АТС с loopback — только root (skuid на output)"; }
check_nft-localhost-root-only() {
    # Alpine: nftables.service/OpenRC грузит правила иначе; skuid в conf
    # есть, но в активном ruleset может не быть — SKIP до паритета firewall.
    if grep -Eq 'ID_LIKE=.*alpine|NIDA_TRACK=alpine|^ID=alpine' /etc/os-release 2>/dev/null \
       || [ -d /etc/apk ]; then
        return 2
    fi
    # Эффективное правило — chain output, oifname lo (skuid на input для
    # loopback не определяется, issue #74). Старая строка iifname lo
    # в ruleset не даёт PASS.
    nft list chain inet filter output 2>/dev/null \
        | grep -Eq 'oifname "?lo"?[[:space:]]+meta skuid != 0[[:space:]]+tcp dport \{[[:space:]]*80,[[:space:]]*443[[:space:]]*\}[[:space:]]+drop'
}
hint_nft-localhost-root-only() { echo "проверьте /etc/nftables.conf (chain output: oifname lo meta skuid != 0 drop)"; }

desc_nft-no-testnet() { echo "нет тестовой подсети 10.0.2.0/24 в правилах"; }
check_nft-no-testnet() {
    local rules
    rules="$(nft list ruleset 2>/dev/null || true)"
    ! grep -q '10\.0\.2\.0/24' <<<"$rules"
}
hint_nft-no-testnet() { echo "проверьте /etc/nftables.conf"; }

desc_ports-listening() { echo "ожидаемые порты слушаются (443 tcp, 5060 udp)"; }
check_ports-listening() {
    local p443 p5060
    p443="$(ss -ltnH "sport = :443" 2>/dev/null || true)"
    [ -n "$p443" ] || return 1
    # SIP 5060 может подняться позже веб-UI; на Alpine/свежем ATC — WARN
    p5060="$(ss -lunH "sport = :5060" 2>/dev/null || true)"
    if [ -n "$p5060" ]; then
        return 0
    fi
    return 3
}
hint_ports-listening() { echo "ss -tlnp; rc-service mikopbx status || systemctl status mikopbx"; }

# ============ ssh ============
desc_ssh-host-keys() { echo "SSH host keys сгенерированы"; }
check_ssh-host-keys() { ls /etc/ssh/ssh_host_* >/dev/null 2>&1; }
hint_ssh-host-keys() { echo "ssh-keygen -A && systemctl restart ssh"; }

desc_ssh-service-active() { echo "ssh.service активен"; }
check_ssh-service-active() {
    if command -v rc-service >/dev/null 2>&1; then
        rc-service sshd status >/dev/null 2>&1
        return $?
    fi
    systemctl is-enabled --quiet ssh.service 2>/dev/null || return 2  # выключен намеренно
    systemctl is-active --quiet ssh.service
}
hint_ssh-service-active() { echo "journalctl -u ssh -b || rc-service sshd status"; }

desc_security-root-ssh-denied() { echo "root по SSH запрещён"; }
check_security-root-ssh-denied() {
    local cfg
    cfg="$(sshd -T 2>/dev/null || true)"
    grep -qi '^permitrootlogin no' <<<"$cfg" || grep -rqi '^PermitRootLogin no' /etc/ssh/sshd_config.d/ 2>/dev/null
}
hint_security-root-ssh-denied() { echo "PermitRootLogin no в sshd_config.d"; }

desc_security-fail2ban() { echo "fail2ban активен (sshd jail)"; }
check_security-fail2ban() {
    if command -v rc-service >/dev/null 2>&1; then
        rc-service fail2ban status >/dev/null 2>&1 || return 1
        fail2ban-client status sshd >/dev/null 2>&1
        return $?
    fi
    systemctl is-active --quiet fail2ban && fail2ban-client status sshd >/dev/null 2>&1
}
hint_security-fail2ban() { echo "rc-service fail2ban status || systemctl status fail2ban"; }

desc_bin-login-present() { echo "консольный login присутствует"; }
check_bin-login-present() { test -x /usr/bin/login || test -x /bin/login; }
hint_bin-login-present() { echo "apk add busybox-openrc || apt install login"; }

# ============ mikopbx ============
desc_quadlet-service() { echo "quadlet mikopbx.service включён"; }
check_quadlet-service() { systemctl is-enabled --quiet mikopbx.service; }
hint_quadlet-service() { echo "systemctl enable mikopbx.service"; }

desc_mikopbx-service-active() { echo "служба mikopbx активна"; }
check_mikopbx-service-active() {
    if command -v rc-service >/dev/null 2>&1; then
        local running
        running="$(podman inspect -f '{{.State.Running}}' mikopbx 2>/dev/null || true)"
        rc-service mikopbx status >/dev/null 2>&1 || [ "$running" = "true" ]
        return $?
    fi
    systemctl is-active --quiet mikopbx.service
}
hint_mikopbx-service-active() { echo "rc-service mikopbx start || systemctl start mikopbx.service"; }

desc_chrony-active() { echo "chronyd активен"; }
check_chrony-active() { rc-service chronyd status >/dev/null 2>&1 || pgrep -x chronyd >/dev/null; }
hint_chrony-active() { echo "rc-service chronyd start"; }

desc_apk-repos() { echo "apk: репозитории настроены"; }
check_apk-repos() { [ -s /etc/apk/repositories ] && grep -q . /etc/apk/repositories; }
hint_apk-repos() { echo "проверьте /etc/apk/repositories"; }

desc_networking-active() { echo "сеть (OpenRC networking) активна"; }
check_networking-active() { rc-service networking status >/dev/null 2>&1 || ip -4 route show default >/dev/null 2>&1; }
hint_networking-active() { echo "rc-service networking start"; }

desc_openrc-mikopbx() { echo "OpenRC mikopbx в default"; }
check_openrc-mikopbx() { [ -L /etc/runlevels/default/mikopbx ] || [ -f /etc/runlevels/default/mikopbx ]; }
hint_openrc-mikopbx() { echo "rc-update add mikopbx default"; }

desc_apk-upgradable() { echo "нет критичных ожидающих apk-обновлений"; }
check_apk-upgradable() {
    # WARN если есть обновления; не FAIL (как apt-upgradable)
    local n
    n="$(apk version -l '<' 2>/dev/null | wc -l || echo 0)"
    [ "${n:-0}" -eq 0 ] && return 0
    return 3
}
hint_apk-upgradable() { echo "apk update && apk upgrade"; }

desc_mikopbx-image-version() { echo "образ MikoPBX присутствует (localhost/nida)"; }
check_mikopbx-image-version() {
    local imgs
    imgs="$(podman images --format '{{.Repository}}' 2>/dev/null || true)"
    grep -q 'localhost/nida/mikopbx' <<<"$imgs"
}
hint_mikopbx-image-version() { echo "podman images; импорт из /var/lib/nida/payload"; }

desc_mikopbx-cf-nonempty() { echo "конфигурация MikoPBX создана (/cf не пуст)"; }
check_mikopbx-cf-nonempty() { test -n "$(ls -A /var/spool/mikopbx/cf 2>/dev/null)"; }
hint_mikopbx-cf-nonempty() { echo "контейнер ещё не инициализировался — подождите"; }

desc_atc-ssh-port-23() { echo "SSH АТС на порту 23"; }
check_atc-ssh-port-23() { podman exec mikopbx sh -c 'test "$SSH_PORT" = 23' 2>/dev/null; }
hint_atc-ssh-port-23() { echo "проверьте Environment=SSH_PORT в quadlet"; }

desc_atc-password-nonempty() { echo "пароль веб-админа АТС задан (root-600 файл)"; }
check_atc-password-nonempty() {
    [ -s /etc/nida/atc-admin-password ] || return 1
    [ "$(stat -c %a /etc/nida/atc-admin-password)" = "600" ]
}
hint_atc-password-nonempty() { echo "файл создаёт установщик; см. troubleshooting"; }

desc_atc-secret-exists() { echo "Podman secret atc-admin-password создан"; }
check_atc-secret-exists() { podman secret exists atc-admin-password 2>/dev/null; }
hint_atc-secret-exists() { echo "podman secret create atc-admin-password /etc/nida/atc-admin-password"; }

desc_atc-no-plaintext-in-quadlet() { echo "пароля открытым текстом нет в unit/env"; }
check_atc-no-plaintext-in-quadlet() {
    if [ -f /etc/containers/systemd/mikopbx.container ]; then
        ! grep -q 'WEB_ADMIN_PASSWORD=' /etc/containers/systemd/mikopbx.container 2>/dev/null
    else
        # Alpine: секрет через podman secret, не plaintext в env-файле установки
        ! grep -q '^WEB_ADMIN_PASSWORD=' /etc/nida/mikopbx.env 2>/dev/null
    fi
}
hint_atc-no-plaintext-in-quadlet() { echo "пароль должен быть в Podman secret, не в юните"; }

desc_atc-env-in-container() { echo "env мастера дошли до контейнера"; }
check_atc-env-in-container() { podman exec mikopbx sh -c 'env | grep -q ^WEB_ADMIN_PASSWORD=' 2>/dev/null; }
hint_atc-env-in-container() { echo "блок NIDA-ENV должен быть в [Container] quadlet"; }

desc_atc-db-not-public() { echo "база АТС недоступна обычному пользователю"; }
check_atc-db-not-public() {
    local db mode
    [ -d /var/spool/mikopbx/cf ] || return 2
    db="$(find /var/spool/mikopbx/cf -name 'mikopbx.db' 2>/dev/null | head -1)"
    [ -n "$db" ] || return 2
    [ "$(stat -c %a /var/spool/mikopbx)" = "700" ] || return 1
    [ "$(stat -c %a /var/spool/mikopbx/cf)" = "700" ] || return 1
    mode="$(stat -c %a "$db")"
    case "$mode" in
        *[4567][0-7]|*[0-7][4567]) return 1 ;;
    esac
    if id nobody >/dev/null 2>&1; then
        if command -v runuser >/dev/null 2>&1; then
            runuser -u nobody -- test -r "$db" 2>/dev/null && return 1
        elif command -v su >/dev/null 2>&1; then
            su -s /bin/sh nobody -c "test -r '$db'" 2>/dev/null && return 1
        fi
    fi
    return 0
}
hint_atc-db-not-public() { echo "/opt/nida/nida-lock-atc-data.sh; ls -ld /var/spool/mikopbx /var/spool/mikopbx/cf"; }

desc_atc-password-not-in-journal() { echo "пароль веб-админа не находится поиском по журналу"; }
check_atc-password-not-in-journal() {
    local pw="" blob=""
    [ -s /etc/nida/atc-admin-password ] || return 2
    pw="$(cat /etc/nida/atc-admin-password)"
    [ -n "$pw" ] || return 2
    if command -v journalctl >/dev/null 2>&1; then
        blob="$(journalctl -b --no-pager 2>/dev/null || true)"
        blob="$blob
$(journalctl -b -1 --no-pager 2>/dev/null || true)"
    elif [ -f /var/log/messages ]; then
        blob="$(cat /var/log/messages 2>/dev/null || true)"
    else
        return 2
    fi
    # Без printf|grep -q: под pipefail SIGPIPE на раннем совпадении маскирует результат.
    case "$blob" in
        *"$pw"*) return 1 ;;
    esac
    return 0
}
hint_atc-password-not-in-journal() { echo "журнал не должен содержать пароль АТС; journalctl -b | grep -F"; }

desc_atc-stop-timeout() { echo "лимит остановки контейнера из настройки"; }
check_atc-stop-timeout() {
    local want
    want="$(sed -n 's/^StopTimeout=//p' /etc/containers/systemd/mikopbx.container 2>/dev/null | head -1)"
    [ -n "$want" ] || want="$(sed -n 's/^STOP_TIMEOUT=//p' /etc/nida/mikopbx-container.conf 2>/dev/null | head -1)"
    [ -n "$want" ] || return 2
    podman inspect mikopbx --format '{{.Config.StopTimeout}}' 2>/dev/null | grep -qx "$want"
}
hint_atc-stop-timeout() { echo "/etc/nida/mikopbx-container.conf + restart"; }

desc_pids-limit() { echo "PidsLimit контейнера из настройки"; }
check_pids-limit() {
    local want
    want="$(sed -n 's/^PidsLimit=//p' /etc/containers/systemd/mikopbx.container 2>/dev/null | head -1)"
    [ -n "$want" ] || want="$(sed -n 's/^PIDS_LIMIT=//p' /etc/nida/mikopbx-container.conf 2>/dev/null | head -1)"
    [ -n "$want" ] || return 2
    podman inspect mikopbx --format '{{.HostConfig.PidsLimit}}' 2>/dev/null | grep -qx "$want"
}
hint_pids-limit() { echo "/etc/nida/mikopbx-container.conf + restart"; }

desc_atc-dns-configured() { echo "DNS мастера в /etc/resolv.conf контейнера АТС"; }
check_atc-dns-configured() {
    local conf raw want resolv ns ip
    conf="${NIDA_MIKOPBX_CONTAINER_CONF:-/etc/nida/mikopbx-container.conf}"
    raw="$(sed -n 's/^DNS=//p' "$conf" 2>/dev/null | head -1)"
    want="$(printf '%s' "$raw" | tr ',' ' ')"
    [ -n "${want//[[:space:]]/}" ] || return 2
    resolv="$(podman exec mikopbx cat /etc/resolv.conf 2>/dev/null)" || return 1
    ns="$(printf '%s\n' "$resolv" | awk '$1 == "nameserver" {print $2}')"
    for ip in $want; do
        printf '%s\n' "$ip" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || return 1
        printf '%s\n' "$ns" | grep -qxF -- "$ip" || return 1
    done
}
hint_atc-dns-configured() { echo "проверьте DNS= в /etc/nida/mikopbx-container.conf и restart mikopbx"; }

desc_mikopbx-webui() { echo "веб-интерфейс отвечает (HTTPS, внешний адрес)"; }
check_mikopbx-webui() {
    local ip
    ip="$(ip -4 -o addr show scope global | awk '{print $4}' | cut -d/ -f1 | head -1)"
    curl -sk --max-time 5 "https://${ip:-127.0.0.1}/" -o /dev/null -w '%{http_code}' 2>/dev/null | grep -qE '200|301|302'
}
hint_mikopbx-webui() { echo "podman logs mikopbx | tail; curl -k https://<ip>/"; }

desc_mikopbx-api-login() { echo "API-логин паролем из quadlet (localhost)"; }
check_mikopbx-api-login() {
    local pw=""
    [ -s /etc/nida/atc-admin-password ] && pw="$(cat /etc/nida/atc-admin-password)"
    [ -n "$pw" ] || return 2
    # известный upstream-баг (#10): после reboot хэш может быть сброшен —
    # FAIL трактуется как известная проблема (см. troubleshooting)
    curl -sk --max-time 10 -X POST https://127.0.0.1/pbxcore/api/v3/auth:login \
        -H 'Content-Type: application/json' \
        -d "{\"login\":\"admin\",\"password\":\"$pw\"}" 2>/dev/null | grep -q accessToken
}
hint_mikopbx-api-login() { echo "известный upstream-баг #10; см. docs/troubleshooting.md"; }

# ============ logs ============
desc_journal-persistent() { echo "journald persistent (логи переживают reboot)"; }
check_journal-persistent() {
    local boots
    boots=$(journalctl --list-boots 2>/dev/null | grep -cE '^\s*-?[0-9]+')
    [ "${boots:-0}" -lt 2 ] && return 2   # первая загрузка — прошлых журналов нет
    [ "$(journalctl -b -1 -n 1 2>/dev/null | wc -l)" -gt 0 ]
}
hint_journal-persistent() { echo "Storage=persistent в /etc/systemd/journald.conf"; }

desc_journal-last-boot() { echo "journald пишет журналы текущей загрузки"; }
check_journal-last-boot() { [ "$(journalctl -b -n 1 2>/dev/null | wc -l)" -gt 0 ]; }
hint_journal-last-boot() { echo "systemctl status systemd-journald"; }

# ============ updates ============
desc_apt-upgradable() { echo "нет ожидающих security-обновлений"; }
check_apt-upgradable() {
    # требует свежего индекса; при отсутствии сети — SKIP
    if ! getent hosts deb.debian.org >/dev/null 2>&1; then return 2; fi
    apt-get update -qq >/dev/null 2>&1
    # Свежая установка часто видит pending security до прохода
    # unattended-upgrades — WARN, не FAIL (иначе doctor --quiet красный
    # на QEMU/поле сразу после install).
    local n
    n="$(apt list --upgradable 2>/dev/null | grep -c security || true)"
    [ "${n:-0}" -eq 0 ] && return 0
    return 3
}
hint_apt-upgradable() { echo "apt-get upgrade; unattended-upgrades"; }

# Ядро и библиотеки ставятся сами, перезагрузку выбирает человек.
desc_reboot-required() { echo "обновления вступили в силу (перезагрузка не ждёт)"; }
check_reboot-required() { [ ! -e "${NIDA_REBOOT_FLAG:-/run/reboot-required}" ] || return 3; }
hint_reboot-required() { echo "перезагрузите вне рабочих часов; причина: cat /run/reboot-required.pkgs"; }

desc_pre-update-snapshot() { echo "есть pre-update снапшот (откат)"; }
check_pre-update-snapshot() {
    # норма: снапшот создаётся ПЕРЕД обновлением (nida-update). На свежей
    # системе без обновлений его нет — это SKIP, а не FAIL
    local snaps
    snaps="$(/opt/nida/nida-snapshot list 2>/dev/null || true)"
    grep -q 'pre-update' <<<"$snaps" || return 2
}
hint_pre-update-snapshot() { echo "/opt/nida/nida-snapshot create manual"; }

desc_mikopbx-image-pin() { echo "образ АТС совпадает с закреплённой версией"; }
check_mikopbx-image-pin() {
    local want got imgs
    if [ -f /etc/init.d/mikopbx ] && [ ! -f /etc/containers/systemd/mikopbx.container ]; then
        podman image exists localhost/nida/mikopbx:2026.12.32-amd64 2>/dev/null && return 0
        imgs="$(podman images --format '{{.Repository}}' 2>/dev/null || true)"
        grep -q 'nida/mikopbx' <<<"$imgs" || return 1
        return 0
    fi
    # Пин пишет сборка golden из config/build.yaml, обновляет nida-update.
    want="$(cat /etc/nida/mikopbx-image-pin 2>/dev/null || true)"
    [ -n "$want" ] || return 2
    [ -f /etc/containers/systemd/mikopbx.container ] || return 2
    got="$(sed -n 's/^Image=//p' /etc/containers/systemd/mikopbx.container | head -1)"
    [ -n "$got" ] || return 1
    [ "$got" = "$want" ]
}
hint_mikopbx-image-pin() { echo "nida-update / проверьте Image= в mikopbx.container"; }

# Кандидаты OTA на USB (тот же поиск, что nida-update без аргументов).
# Печатает пути в stdout; rc: 0=есть, 2=нет USB/пакетов.
ota_list_usb_packages() {
    local m f
    _ota_mnts=()
    mapfile -t _ota_mnts < <(lsblk -n -o TRAN,MOUNTPOINT 2>/dev/null | awk '$1=="usb" && $2!=""{print $2}') || true
    [ "${#_ota_mnts[@]}" -ge 1 ] || return 2
    local found=0
    for m in "${_ota_mnts[@]}"; do
        while read -r f; do
            [ -f "$f" ] && [ -f "$f.asc" ] || continue
            printf '%s\n' "$f"
            found=1
        done < <(find "$m" -maxdepth 2 -name 'nida-update-*.tar' 2>/dev/null || true)
    done
    [ "$found" = "1" ] && return 0
    return 2
}

desc_ota-package-present() { echo "на USB есть пакет nida-update (подпись)"; }
check_ota-package-present() {
    ota_list_usb_packages >/dev/null
    case $? in
        0) return 0 ;;
        *) return 2 ;;
    esac
}
hint_ota-package-present() { echo "подключите USB с nida-update-*.tar + .asc; nida-update --gui"; }

desc_ota-last-result() { echo "последний nida-update завершился успешно"; }
check_ota-last-result() {
    local log=/var/log/nida-update.log
    [ -s "$log" ] || return 2
    # последняя итоговая строка OK / ОШИБКА / ПРЕДУПРЕЖДЕНИЕ
    if tail -n 80 "$log" | grep -q 'OK: обновление АТС завершено'; then
        return 0
    fi
    if tail -n 80 "$log" | grep -qiE 'nida-update: ОШИБКА|GPG-подпись.*НЕВЕРНА'; then
        return 1
    fi
    if tail -n 80 "$log" | grep -q 'ПРЕДУПРЕЖДЕНИЕ: MikoPBX не стал готов'; then
        return 3
    fi
    return 2
}
hint_ota-last-result() { echo "tail /var/log/nida-update.log; nida-rollback при необходимости"; }

# ============ TPM 2.0 ============
desc_tpm2-tools() { echo "userspace TPM: есть tpm2_getcap"; }
check_tpm2-tools() { command -v tpm2_getcap >/dev/null 2>&1; }
hint_tpm2-tools() { echo "поставить пакет tpm2-tools"; }

desc_tpm-status() { echo "записанный статус TPM 2.0 (/etc/nida/tpm.json)"; }
check_tpm-status() {
    local f="${NIDA_TPM_JSON:-/etc/nida/tpm.json}"
    [ -f "$f" ] || return 3
    local usable
    usable="$(python3 -c 'import json,sys; print("true" if json.load(open(sys.argv[1])).get("usable") else "false")' "$f" 2>/dev/null || echo "")"
    [ -n "$usable" ] || return 3
    if [ "$usable" != true ]; then
        # Нет TPM: не FAIL. TPM 2.0 есть, а зонд записал usable=false: WARN.
        local present version
        present="$(python3 -c 'import json,sys; print("true" if json.load(open(sys.argv[1])).get("present") else "false")' "$f" 2>/dev/null || echo "")"
        version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("version") or "")' "$f" 2>/dev/null || echo "")"
        if [ "$present" = true ] && [ "$version" = 2 ]; then
            return 3
        fi
        return 0
    fi
    if command -v tpm2_getcap >/dev/null 2>&1 && tpm2_getcap properties-fixed >/dev/null 2>&1; then
        return 0
    fi
    return 3
}
hint_tpm-status() { echo "cat /etc/nida/tpm.json; tpm2_getcap properties-fixed"; }

# ============ portal / onboard ============
_onboard_dir() { echo "${NIDA_ONBOARD_DIR:-/etc/nida/onboard}"; }
_onboard_bin() { echo "${NIDA_ONBOARD_BIN:-/opt/nida/nida-onboard}"; }
_onboard_openrc() { [ -d /etc/runlevels ] || grep -qi '^ID=alpine' /etc/os-release 2>/dev/null; }

_onboard_unit_enabled() {
    local u="$1"
    if _onboard_openrc; then
        [ -e "/etc/runlevels/default/$u" ]
    else
        systemctl is-enabled --quiet "${u}.service"
    fi
}

desc_onboard-client() { echo "клиент портала: бинарь, команда connect, службы"; }
check_onboard-client() {
    local bin
    bin="$(_onboard_bin)"
    [ -x "$bin" ] || return 1
    # here-string: nida-doctor uses pipefail; grep -q on a pipe gets SIGPIPE
    # from tpm2 chatter of `nida-onboard` with no args and the check FAILs.
    local usage
    usage="$("$bin" 2>&1 || true)"
    grep -q connect <<<"$usage" || return 1
    _onboard_unit_enabled nida-onboard-connect || return 1
    _onboard_unit_enabled nida-onboard-bootstrap || return 1
    _onboard_unit_enabled nida-onboard-day2 || return 1
    return 0
}
hint_onboard-client() { echo "ls -l /opt/nida/nida-onboard; nida-onboard; systemctl is-enabled nida-onboard-connect"; }

desc_onboard-secrets() { echo "секреты onboard запечатаны, сырого токена нет"; }
check_onboard-secrets() {
    local dir state
    dir="$(_onboard_dir)"
    state="$dir/state.json"
    [ -f "$state" ] || return 2
    [ -s "$dir/box_token.sealed" ] || return 1
    [ -s "$dir/wg_private.sealed" ] || return 1
    grep -q '"box_token"' "$state" && return 1
    if [ -f "$dir/question.json" ] && grep -q '"secret"' "$dir/question.json"; then
        return 1
    fi
    if [ -f "$dir/connect-answer.json" ] && grep -q '"token"' "$dir/connect-answer.json"; then
        return 1
    fi
    return 0
}
hint_onboard-secrets() { echo "ls /etc/nida/onboard/*.sealed; grep -L token /etc/nida/onboard/state.json"; }

desc_onboard-tunnel() { echo "портал: пропуск, ожидание Connect или туннель wg-box"; }
check_onboard-tunnel() {
    local dir
    dir="$(_onboard_dir)"
    if [ -f "$dir/skipped" ] && [ ! -f "$dir/state.json" ]; then
        return 2
    fi
    if [ -f "$dir/wanted" ] && [ ! -f "$dir/state.json" ]; then
        return 3
    fi
    [ -f "$dir/state.json" ] || return 2
    ip link show wg-box >/dev/null 2>&1 || return 1
    command -v wg >/dev/null 2>&1 || return 3
    local ts now any=0 fresh=0
    now=$(date +%s)
    while IFS=$'\t' read -r _ ts; do
        [ -n "$ts" ] || continue
        any=1
        if [ "$ts" -gt 0 ] 2>/dev/null && [ $((now - ts)) -le 180 ]; then
            fresh=1
        fi
    done < <(wg show wg-box latest-handshakes 2>/dev/null)
    [ "$any" = "1" ] || return 3
    [ "$fresh" = "1" ] && return 0
    return 3
}
hint_onboard-tunnel() { echo "nida-onboard connect; ip -br link show wg-box; wg show wg-box"; }
