# Настройка сети: выбор интерфейса, DHCP/static; конфиг для установленной системы.
NIDA_PROBE_BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/nida-probe"
# Логика в rust/nida-probe.
list_interfaces() { "$NIDA_PROBE_BIN" lib list_interfaces; }
iface_mac() { "$NIDA_PROBE_BIN" lib iface_mac "$1"; }

NIDA_VALIDATE_BIN="${NIDA_PROBE_BIN%/*}/nida-validate"

network_netmask_dotted() { "$NIDA_VALIDATE_BIN" netmask "$1"; }

# network_validate_static <address> <gateway> <dns> — rc 0, иначе rc 1 + текст ошибки
network_validate_static() {
    local rc=0 out
    out="$(INSTALLER_DIR="$INSTALLER_DIR" INSTALL_LANG="$(nida_lang_default)" \
        "$NIDA_VALIDATE_BIN" static "$1" "$2" "$3")" || rc=$?
    [ "$rc" -ne 0 ] || return 0
    [ "$rc" -eq 1 ] && [ -n "$out" ] || out="$(nida_msg val.unavailable)"
    printf '%s\n' "$out"
    return 1
}

network_confirm_details() {
    local mode="$1" addr="$2" gw="$3" dns="$4"
    if [ "$mode" = "dhcp" ]; then
        nida_msg cfm.net_dhcp
    else
        nida_msg cfm.net_static "addr=$addr" "gw=$gw" "dns=$dns"
    fi
}

# Применить конфиг к живой среде (чтобы post-install проверки работали)
apply_live_network() {
    local ifname="$1" mode="$2" address="$3" gateway="$4" dns="$5" net_err
    if [ "$mode" != "dhcp" ]; then
        net_err="$(network_validate_static "$address" "$gateway" "$dns")" || {
            die "$net_err"
            return 1
        }
    fi
    if is_alpine_root; then
        mkdir -p /etc/network
        {
            echo "auto lo"
            echo "iface lo inet loopback"
            echo
            echo "auto $ifname"
            if [ "$mode" = "dhcp" ]; then
                echo "iface $ifname inet dhcp"
            else
                echo "iface $ifname inet static"
                echo "    address ${address%/*}"
                echo "    netmask $(network_netmask_dotted "${address#*/}")"
                [ -n "$gateway" ] && echo "    gateway $gateway"
                for d in $dns; do echo "    dns-nameservers $d"; done
            fi
        } >/etc/network/interfaces
        ifup "$ifname" 2>/dev/null || true
        return 0
    fi
    mkdir -p /etc/systemd/network
    cat > /etc/systemd/network/10-nida-installer.network <<EOF
[Match]
Name=$ifname

[Network]
EOF
    if [ "$mode" = "dhcp" ]; then
        echo "DHCP=yes" >> /etc/systemd/network/10-nida-installer.network
    else
        {
            echo "Address=$address"
            echo "Gateway=$gateway"
            for d in $dns; do echo "DNS=$d"; done
        } >> /etc/systemd/network/10-nida-installer.network
    fi
    systemctl restart systemd-networkd 2>/dev/null || true
}

# Записать конфиг в установленную систему (привязка по MAC — защита от переименования)
write_target_network() {
    local target="$1" ifname="$2" mode="$3" address="$4" gateway="$5" dns="$6"
    local mac net_err
    if [ "$mode" != "dhcp" ]; then
        net_err="$(network_validate_static "$address" "$gateway" "$dns")" || {
            die "$net_err"
            return 1
        }
    fi
    mac="$(iface_mac "$ifname")"
    [ -n "$mac" ] || die "$(nida_msg die.mac "iface=$ifname")"
    if is_alpine_root "$target"; then
        mkdir -p "$target/etc/network"
        {
            echo "auto lo"
            echo "iface lo inet loopback"
            echo
            echo "auto $ifname"
            if [ "$mode" = "dhcp" ]; then
                echo "iface $ifname inet dhcp"
            else
                echo "iface $ifname inet static"
                echo "    address ${address%/*}"
                echo "    netmask $(network_netmask_dotted "${address#*/}")"
                [ -n "$gateway" ] && echo "    gateway $gateway"
                for d in $dns; do echo "    dns-nameservers $d"; done
            fi
            echo "# MAC $mac"
        } >"$target/etc/network/interfaces"
        return 0
    fi
    mkdir -p "$target/etc/systemd/network"
    {
        echo "[Match]"
        echo "MACAddress=$mac"
        echo
        echo "[Network]"
        if [ "$mode" = "dhcp" ]; then
            echo "DHCP=yes"
        else
            echo "Address=$address"
            echo "Gateway=$gateway"
            for d in $dns; do echo "DNS=$d"; done
        fi
    } > "$target/etc/systemd/network/10-nida.network"
}
