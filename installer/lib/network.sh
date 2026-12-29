# Настройка сети: выбор интерфейса, DHCP/static; конфиг для установленной системы.
list_interfaces() {
    # eth0@if3 → eth0 (sysfs без суффикса)
    ip -o link show | awk -F': ' '
        $2 != "lo" && $2 !~ /^docker|^veth|^br-/ {
            split($2, a, "@"); print a[1]
        }'
}

iface_mac() {
    cat "/sys/class/net/$1/address" 2>/dev/null || printf ''
}

network_is_ipv4() {
    local ip="$1" a b c d extra o
    case "$ip" in
        *[!0-9.]*) return 1 ;;
    esac
    IFS='.' read -r a b c d extra <<< "$ip"
    [ -n "${d:-}" ] && [ -z "${extra:-}" ] || return 1
    for o in "$a" "$b" "$c" "$d"; do
        [ -n "$o" ] && [ "${#o}" -le 3 ] || return 1
        case "$o" in 0?*) return 1 ;; esac
        [ "$o" -le 255 ] || return 1
    done
    return 0
}

network_ipv4_u32() {
    local a b c d
    IFS='.' read -r a b c d <<< "$1"
    echo $(( (a << 24) | (b << 16) | (c << 8) | d ))
}

network_netmask_u32() {
    local p="$1"
    if [ "$p" -eq 0 ]; then
        echo 0
    else
        echo $(( (0xFFFFFFFF << (32 - p)) & 0xFFFFFFFF ))
    fi
}

network_netmask_dotted() {
    local m
    m="$(network_netmask_u32 "$1")"
    echo "$(( (m >> 24) & 255 )).$(( (m >> 16) & 255 )).$(( (m >> 8) & 255 )).$(( m & 255 ))"
}

# network_validate_static <address> <gateway> <dns> — rc 0, иначе rc 1 + текст ошибки
network_validate_static() {
    local addr="$1" gw="$2" dns="$3" ip pfx mask ip_u gw_u d
    case "$addr" in
        */*) ;;
        *)
            nida_msg net.addr_cidr "addr=$addr"
            return 1 ;;
    esac
    ip="${addr%/*}"
    pfx="${addr#*/}"
    case "$pfx" in
        ''|*[!0-9]*)
            nida_msg net.addr_cidr "addr=$addr"
            return 1 ;;
    esac
    if [ "${#pfx}" -gt 2 ] || { [ "${#pfx}" -eq 2 ] && [ "${pfx:0:1}" = "0" ]; } \
        || [ "$pfx" -gt 32 ] || ! network_is_ipv4 "$ip"; then
        nida_msg net.addr_cidr "addr=$addr"
        return 1
    fi
    if [ -n "$gw" ]; then
        if [ "$pfx" -eq 0 ] || ! network_is_ipv4 "$gw"; then
            if [ "$pfx" -eq 0 ]; then
                nida_msg net.addr_cidr "addr=$addr"
            else
                nida_msg net.gw_bad "gw=$gw"
            fi
            return 1
        fi
        mask="$(network_netmask_u32 "$pfx")"
        ip_u="$(network_ipv4_u32 "$ip")"
        gw_u="$(network_ipv4_u32 "$gw")"
        if [ "$((ip_u & mask))" -ne "$((gw_u & mask))" ]; then
            nida_msg net.gw_subnet "addr=$addr" "gw=$gw"
            return 1
        fi
    fi
    for d in $dns; do
        if ! network_is_ipv4 "$d"; then
            nida_msg net.dns_bad "dns=$dns"
            return 1
        fi
    done
    return 0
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
