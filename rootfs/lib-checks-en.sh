# shellcheck shell=bash
# English desc/hint catalog for nida-doctor (/opt/nida/lib/checks-en.sh).
# Loaded by nida-doctor when install language is en (or NIDA_DOCTOR_LANG=en).
# Sourced after checks.sh; falls back to Russian desc_/hint_ for unknown ids.

desc_en_hostname() { echo "hostname is set (nida)"; }
hint_en_hostname() { hint_hostname; }

desc_en_timezone-set() { echo "time zone is set (/etc/timezone)"; }
hint_en_timezone-set() { hint_timezone-set; }

desc_en_timesyncd() { echo "time synchronization service is active"; }
hint_en_timesyncd() { hint_timesyncd; }

desc_en_ntp-synchronized() { echo "clock is synchronized with NTP"; }
hint_en_ntp-synchronized() { hint_ntp-synchronized; }

desc_en_apt-security-source() { echo "apt: security repository enabled"; }
hint_en_apt-security-source() { echo "check /etc/apt/sources.list.d/"; }

desc_en_unattended-upgrades() { echo "unattended security upgrades enabled"; }
hint_en_unattended-upgrades() { hint_unattended-upgrades; }

desc_en_btrfs-root() { echo "root filesystem on Btrfs"; }
hint_en_btrfs-root() { hint_btrfs-root; }

desc_en_btrfs-subvol-mikopbx-cf() { echo "PBX data on a Btrfs subvolume"; }
hint_en_btrfs-subvol-mikopbx-cf() { hint_btrfs-subvol-mikopbx-cf; }

desc_en_fstab-uuid() { echo "fstab mounts by UUID"; }
hint_en_fstab-uuid() { echo "check /etc/fstab"; }

desc_en_btrfs-snapshot-list() { echo "snapshots available (nida-snapshot list)"; }
hint_en_btrfs-snapshot-list() { hint_btrfs-snapshot-list; }

desc_en_lvm-layout() { echo "storage on LVM (vg0/root, vg0/data)"; }
hint_en_lvm-layout() { echo "lvs; findmnt / (source must be /dev/mapper/vg0-root)"; }

desc_en_lvm-mirror-health() {
    local layout health
    if command -v lvs >/dev/null 2>&1; then
        layout="$(lvs --noheadings -o lv_layout "${VG_NAME:-vg0}" 2>/dev/null || true)"
        if [[ "$layout" == *raid1* ]]; then
            health="$(lvs --noheadings -o lv_health_status "${VG_NAME:-vg0}" 2>/dev/null || true)"
            health="${health//[[:space:]]/}"
            health="${health//-/}"
            if [ -n "$health" ]; then
                echo "LVM mirror degraded: a disk is missing"
                return
            fi
        fi
    fi
    echo "LVM mirror intact (both raid1 legs healthy)"
}
hint_en_lvm-mirror-health() { echo "lvs -a -o +health_status; Mirror-Disk-Replace runbook (wiki)"; }

desc_en_btrfs-device-stats() { echo "Btrfs device stats report no I/O errors"; }
hint_en_btrfs-device-stats() { echo "btrfs device stats /; check disks/cables"; }

desc_en_disk-smart() { echo "no disk reports a failure (SMART)"; }
hint_en_disk-smart() { echo "smartctl -a /dev/<disk>; replace the disk: runbook Mirror-Disk-Replace (wiki)"; }

desc_en_reboot-required() { echo "updates are in effect (no restart is due)"; }
hint_en_reboot-required() { echo "restart outside working hours; reason: cat /run/reboot-required.pkgs"; }

desc_en_efi-esp() { echo "ESP mounted, EFI bootloader present"; }
hint_en_efi-esp() { hint_efi-esp; }

desc_en_disk-space() { echo "free space on System and Data (>10%)"; }
hint_en_disk-space() { echo "df -h; clean up call recordings / snapshots"; }

desc_en_networkd-active() { echo "host network stack is active"; }
hint_en_networkd-active() { hint_networkd-active; }

desc_en_network-address() { echo "IP address assigned"; }
hint_en_network-address() { echo "ip a; check DHCP / static address settings"; }

desc_en_dns-resolve() { echo "DNS resolves deb.debian.org"; }
hint_en_dns-resolve() { echo "resolvectl status; check DNS servers"; }

desc_en_wireguard-active() { echo "WireGuard (if enabled): interface is up"; }
hint_en_wireguard-active() { hint_wireguard-active; }

desc_en_wireguard-handshake() { echo "WireGuard: recent handshake with peer"; }
hint_en_wireguard-handshake() { echo "wg show; check peer keys/endpoint and UDP 51820"; }

desc_en_nft-active() { echo "nftables is active"; }
hint_en_nft-active() { hint_nft-active; }

desc_en_nft-policy-drop() { echo "input chain default policy: drop"; }
hint_en_nft-policy-drop() { hint_nft-policy-drop; }

desc_en_nft-localhost-root-only() { echo "PBX API from loopback: root only (skuid on output)"; }
hint_en_nft-localhost-root-only() { echo "check /etc/nftables.conf (chain output: oifname lo meta skuid != 0 drop)"; }

desc_en_nft-no-testnet() { echo "no test subnet 10.0.2.0/24 in rules"; }
hint_en_nft-no-testnet() { echo "check /etc/nftables.conf"; }

desc_en_ports-listening() { echo "expected ports listening (443 tcp, 5060 udp)"; }
hint_en_ports-listening() { hint_ports-listening; }

desc_en_ssh-host-keys() { echo "SSH host keys generated"; }
hint_en_ssh-host-keys() { hint_ssh-host-keys; }

desc_en_ssh-service-active() { echo "ssh.service is active"; }
hint_en_ssh-service-active() { hint_ssh-service-active; }

desc_en_security-root-ssh-denied() { echo "SSH login as root is denied"; }
hint_en_security-root-ssh-denied() { echo "PermitRootLogin no in sshd_config.d"; }

desc_en_security-fail2ban() { echo "fail2ban active (sshd jail)"; }
hint_en_security-fail2ban() { hint_security-fail2ban; }

desc_en_bin-login-present() { echo "console login binary present"; }
hint_en_bin-login-present() { hint_bin-login-present; }

desc_en_quadlet-service() { echo "quadlet mikopbx.service enabled"; }
hint_en_quadlet-service() { hint_quadlet-service; }

desc_en_mikopbx-service-active() { echo "mikopbx service is active"; }
hint_en_mikopbx-service-active() { hint_mikopbx-service-active; }

desc_en_chrony-active() { echo "chronyd is active"; }
hint_en_chrony-active() { hint_chrony-active; }

desc_en_apk-repos() { echo "apk: repositories configured"; }
hint_en_apk-repos() { echo "check /etc/apk/repositories"; }

desc_en_networking-active() { echo "networking (OpenRC) is active"; }
hint_en_networking-active() { hint_networking-active; }

desc_en_openrc-mikopbx() { echo "OpenRC mikopbx in default runlevel"; }
hint_en_openrc-mikopbx() { hint_openrc-mikopbx; }

desc_en_apk-upgradable() { echo "no critical pending apk updates"; }
hint_en_apk-upgradable() { hint_apk-upgradable; }

desc_en_mikopbx-image-version() { echo "MikoPBX image present (localhost/nida)"; }
hint_en_mikopbx-image-version() { echo "podman images; import from /var/lib/nida/payload"; }

desc_en_mikopbx-cf-nonempty() { echo "MikoPBX configuration created (/cf not empty)"; }
hint_en_mikopbx-cf-nonempty() { echo "container has not finished initializing yet — wait"; }

desc_en_atc-ssh-port-23() { echo "PBX SSH on port 23"; }
hint_en_atc-ssh-port-23() { echo "check Environment=SSH_PORT in the quadlet file"; }

desc_en_atc-password-nonempty() { echo "PBX web admin password set (root-600 file)"; }
hint_en_atc-password-nonempty() { echo "file is created by the installer; see troubleshooting"; }

desc_en_atc-secret-exists() { echo "Podman secret atc-admin-password created"; }
hint_en_atc-secret-exists() { hint_atc-secret-exists; }

desc_en_atc-no-plaintext-in-quadlet() { echo "no plaintext password in unit/env files"; }
hint_en_atc-no-plaintext-in-quadlet() { echo "password must be in a Podman secret, not in the unit file"; }

desc_en_atc-env-in-container() { echo "wizard env variables reached the container"; }
hint_en_atc-env-in-container() { echo "NIDA-ENV block must be in [Container] of the quadlet file"; }

# PR #97 check ids (functions land in lib-checks.sh after merge)
desc_en_atc-db-not-public() { echo "PBX database port is not exposed publicly"; }
hint_en_atc-db-not-public() { echo "check nft input rules and published quadlet ports (ss -ltnp)"; }

desc_en_atc-password-not-in-journal() { echo "admin password is not written to journal logs"; }
hint_en_atc-password-not-in-journal() { echo "check journalctl for password leaks and password logging settings"; }
desc_en_atc-dns-configured() { echo "ATC DNS servers match installer choice"; }
hint_en_atc-dns-configured() { echo "check DNS= in /etc/nida/mikopbx-container.conf and run password-heal sync"; }

desc_en_atc-stop-timeout() { echo "container stop timeout from settings"; }
hint_en_atc-stop-timeout() { hint_atc-stop-timeout; }

desc_en_pids-limit() { echo "container PidsLimit from settings"; }
hint_en_pids-limit() { hint_pids-limit; }

desc_en_mikopbx-webui() { echo "web interface responds (HTTPS, external address)"; }
hint_en_mikopbx-webui() { hint_mikopbx-webui; }

desc_en_mikopbx-api-login() { echo "API login with password from settings (localhost)"; }
hint_en_mikopbx-api-login() { echo "known upstream bug #10; see docs/troubleshooting.md"; }

desc_en_journal-persistent() { echo "journald persistent (logs survive reboot)"; }
hint_en_journal-persistent() { echo "Storage=persistent in /etc/systemd/journald.conf"; }

desc_en_journal-last-boot() { echo "journald writes current boot logs"; }
hint_en_journal-last-boot() { hint_journal-last-boot; }

desc_en_apt-upgradable() { echo "no pending security updates"; }
hint_en_apt-upgradable() { hint_apt-upgradable; }

desc_en_pre-update-snapshot() { echo "pre-update snapshot exists (rollback)"; }
hint_en_pre-update-snapshot() { hint_pre-update-snapshot; }

desc_en_mikopbx-image-pin() { echo "PBX image matches build.yaml pin"; }
hint_en_mikopbx-image-pin() { echo "nida-update / check Image= in mikopbx.container"; }

desc_en_ota-package-present() { echo "nida-update package on USB (signed)"; }
hint_en_ota-package-present() { echo "insert USB with nida-update-*.tar + .asc; nida-update --gui"; }

desc_en_ota-last-result() { echo "last nida-update finished successfully"; }
hint_en_ota-last-result() { echo "tail /var/log/nida-update.log; nida-rollback if needed"; }

desc_en_tpm2-tools() { echo "TPM userspace: tpm2_getcap present"; }
hint_en_tpm2-tools() { echo "install package tpm2-tools"; }

desc_en_tpm-status() { echo "recorded TPM 2.0 status (/etc/nida/tpm.json)"; }
hint_en_tpm-status() { hint_tpm-status; }

desc_en_onboard-client() { echo "portal client: binary, connect command, services"; }
hint_en_onboard-client() { hint_onboard-client; }

desc_en_onboard-secrets() { echo "onboard secrets sealed, no raw token on disk"; }
hint_en_onboard-secrets() { hint_onboard-secrets; }

desc_en_onboard-tunnel() { echo "portal: skipped, waiting for Connect, or wg-box tunnel"; }
hint_en_onboard-tunnel() { hint_onboard-tunnel; }
