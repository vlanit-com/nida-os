# Выполнение этапов установки из уже выставленных переменных окружения.
# Вызывается после collect (dialog / HTML / Cursive / autoinstall).
# Требует: TARGET_DISK, NET_*, SYS_*, ADMIN_*, PBX_*, WG_* (опц.), AUTOMODE.

# install_validate_preflight — проверки до деструктивных операций
install_validate_preflight() {
    [ "$HW_BOOT_MODE" = "UEFI" ] || die "$(nida_msg die.uefi)"
    [ -n "$TARGET_DISK" ] || die "$(nida_msg die.no_disk)"
    echo "$TARGET_DISK" | grep -q "^/dev/" || die "$(nida_msg die.bad_disk "disk=$TARGET_DISK")"
    disk_is_clean_target "$TARGET_DISK" || die "$(nida_msg die.mounted "disk=$TARGET_DISK")"
    if [ -n "${MIRROR_DISK:-}" ]; then
        [ "$MIRROR_DISK" != "$TARGET_DISK" ] || die "$(nida_msg die.mirror_same)"
        disk_is_clean_target "$MIRROR_DISK" || die "$(nida_msg die.mounted "disk=$MIRROR_DISK")"
    fi
    local d other
    # Без человека у экрана готовая система не стирается: флешка, забытая
    # в устройстве, иначе ставила бы её заново при каждой загрузке.
    if [ -n "${AUTOMODE:-}" ] && [ "${AUTO_OVERWRITE:-no}" != "yes" ]; then
        for d in "$TARGET_DISK" ${MIRROR_DISK:-}; do
            disk_has_nida "$d" && die "$(nida_msg die.auto_installed "disk=$d")"
        done
    fi
    other="$(vg0_elsewhere "$TARGET_DISK" ${MIRROR_DISK:-})"
    [ -z "$other" ] || die "$(nida_msg die.vg0_elsewhere "disk=$other")"
    [ -n "$ADMIN_PASS" ] || die "$(nida_msg die.admin_pass)"
    [ "${#ADMIN_PASS}" -ge 8 ] || die "$(nida_msg die.pass_short)"
    [ -f "/usr/share/zoneinfo/$TZ_NAME" ] || die "$(nida_msg die.tz "tz=$TZ_NAME")"
    [ -n "$NET_IFACE" ] || die "$(nida_msg die.no_iface)"
    if [ "${NET_MODE:-dhcp}" != "dhcp" ]; then
        local net_err
        net_err="$(network_validate_static "${NET_ADDR:-}" "${NET_GW:-}" "${NET_DNS:-}")" || die "$net_err"
    fi
    for d in "$TARGET_DISK" ${MIRROR_DISK:-}; do
        [ -n "$d" ] || continue
        size_bytes="$(disk_size_bytes "$d")"
        usable="$(usable_mib "$size_bytes")"
        sys_mib="$(installer_root_mib "$usable")"
        data_mib=$(( usable - sys_mib ))
        min_data_mib=$(( DATA_MIN_GIB * 1024 ))
        [ "$data_mib" -ge "$min_data_mib" ] || \
            die "$(nida_msg die.disk_small "size=$(human_gb "$size_bytes")" "min=$DATA_MIN_GIB")"
    done
}

# install_ensure_pbx_password — пустой → автоген
install_ensure_pbx_password() {
    PBX_PASS_GENERATED="${PBX_PASS_GENERATED:-0}"
    if [ -z "${PBX_ADMIN_PASS:-}" ]; then
        PBX_ADMIN_PASS="$(openssl rand -base64 18 | tr -dc 'a-zA-Z0-9' | head -c 16)"
        PBX_PASS_GENERATED=1
    fi
    export PBX_ADMIN_PASS PBX_PASS_GENERATED
}

# install_run_stages — разметка, deploy, bootloader, …
install_run_stages() {
    local progress_file="${PROGRESS_FILE:-/run/nida/progress.json}"
    mkdir -p "$(dirname "$progress_file")"
    log "$(nida_msg log.install_start "disk=$TARGET_DISK")"

    # PROGRESS_UI=dialog|json|none — dialog gauge только для dialog-фронта
    : "${PROGRESS_UI:=dialog}"
    if [ -n "${AUTOMODE:-}" ]; then
        PROGRESS_UI=none
        echo "Nida Installer, log: $LOG_FILE"
    elif [ "$PROGRESS_UI" = "dialog" ]; then
        progress_begin "$(nida_msg prog.title)"
    else
        PROGRESS_START="$(date +%s)"
        progress_init_calibration
    fi

    # Пишем progress.json для HTML poll (и при dialog gauge)
    _progress_json() {
        local pct="$1" text="$2"
        printf '{"percent":%s,"text":%s}\n' "$pct" "$(python3 -c "import json,sys; print(json.dumps(sys.argv[1]))" "$text")" \
            > "$progress_file" 2>/dev/null || true
    }

    verify_payload() {
        local tag
        # До разметки диска: эти поля понадобятся при импорте и на финальном экране.
        manifest_require distro.version >/dev/null || exit 1
        manifest_require mikopbx.version >/dev/null || exit 1
        tag="$(manifest_mikopbx_tag)" || exit 1
        ( cd "$PAYLOAD" && sha256sum -c golden.tar.zst.sha256 ) || \
            die "$(nida_msg die.golden_sum)"
        ( cd "$PAYLOAD" && sha256sum -c "mikopbx-$tag.tar.zst.sha256" ) || \
            die "$(nida_msg die.mikopbx_sum)"
        log "$(nida_msg log.payload_ok)"
    }
    stage_partitions() {
        partition_disk "$TARGET_DISK"
        [ -z "${MIRROR_DISK:-}" ] || partition_disk "$MIRROR_DISK"
    }
    stage_deploy() { deploy_golden "$TARGET_DISK"; }
    stage_mikopbx_env() { configure_target_mikopbx "$PBX_NAME" "$PBX_ADMIN_LOGIN" "$PBX_ADMIN_PASS" "$TZ_NAME" "${NET_DNS:-9.9.9.9}"; }

    # обёртка: тик JSON + run_stage
    run_stage_ui() {
        local pct="$1" text="$2"
        shift 2
        _progress_json "$pct" "$text"
        if [ "$PROGRESS_UI" = "dialog" ]; then
            run_stage "$pct" "$text" "$@"
        elif [ -n "${AUTOMODE:-}" ]; then
            progress_stage "$pct" "$text"
            "$@"
        else
            # json UI: без gauge; лог в файл, тик в progress.json
            progress_stage "$pct" "$text"
            { "$@" >> "$LOG_FILE" 2>&1; } </dev/null || die "$(nida_msg die.stage "text=$text")"
        fi
    }

    run_stage_ui 3 "$(nida_msg prog.verify)" verify_payload
    run_stage_ui 8 "$(nida_msg prog.part)" stage_partitions
    run_stage_ui 13 "$(nida_msg prog.store)" create_storage "$TARGET_DISK" ${MIRROR_DISK:-}
    run_stage_ui 60 "$(nida_msg prog.deploy)" stage_deploy
    run_stage_ui 65 "$(nida_msg prog.cfg)" \
        configure_target_system "$SYS_HOSTNAME" "$ADMIN_USER" "$ADMIN_PASS" "$SSH_ENABLED" "$TZ_NAME" "${KERNEL_ARGS:-}"
    run_stage_ui 68 "$(nida_msg prog.net)" \
        write_target_network "$SYS_MNT" "$NET_IFACE" "$NET_MODE" "$NET_ADDR" "$NET_GW" "$NET_DNS"
    if [ "${WG_ENABLED:-no}" = "yes" ]; then
        run_stage_ui 70 "$(nida_msg prog.wg)" \
            configure_target_wireguard "$WG_ADDR" "$WG_PORT" "${WG_PEERS_FILE:-}"
    fi
    run_stage_ui 71 "$(nida_msg prog.portal)" configure_target_onboard
    run_stage_ui 72 "$(nida_msg prog.pbx)" stage_mikopbx_env
    run_stage_ui 85 "$(nida_msg prog.import)" import_mikopbx_image
    run_stage_ui 95 "$(nida_msg prog.boot)" install_bootloader ${MIRROR_DISK:-}

    stage_finalize() {
        post_install_report "$TARGET_DISK"
        mount -o subvolid=5 LABEL=nida-system /mnt 2>/dev/null && {
            btrfs subvolume snapshot -r /mnt/@ /mnt/@snapshots/post-install-@ 2>/dev/null || true
            # журнал установки жил только в памяти live-среды
            install -m 0600 "$LOG_FILE" /mnt/@var_log/nida-install.log || true
            umount /mnt
        } || true
    }
    run_stage_ui 98 "$(nida_msg prog.final)" stage_finalize

    WG_PUBKEY=""
    [ "${WG_ENABLED:-no}" = "yes" ] && WG_PUBKEY="$(wireguard_pubkey)"
    export WG_PUBKEY
    unmount_target

    _progress_json 100 "$(nida_msg prog.done)"
    if [ "$PROGRESS_UI" = "dialog" ]; then
        progress_end
    else
        log "$(nida_msg log.install_done)"
    fi
}

# install_finish_text — текст экрана 7 (stdout)
install_finish_text() {
    local IP_ADDR="" podman_v
    for _ in $(seq 1 15); do
        IP_ADDR="$(ip -4 -o addr show dev "$NET_IFACE" 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -1)"
        [ -n "$IP_ADDR" ] && break
        sleep 1
    done
    [ -n "$IP_ADDR" ] || IP_ADDR="$(nida_msg fin.ip_later)"
    podman_v="$(yaml_get "$PAYLOAD/release-manifest.yaml" podman "")"
    [ -n "$podman_v" ] || podman_v="$(nida_msg fin.podman_img)"
    local ver pbx_ver os_line alpine_v
    ver="$(manifest_require distro.version)" || exit 1
    pbx_ver="$(manifest_require mikopbx.version)" || exit 1
    if is_alpine_root; then
        alpine_v=""
        [ -s /etc/alpine-release ] && alpine_v="$(cut -d. -f1-2 /etc/alpine-release)"
        [ -n "$alpine_v" ] || alpine_v="3.25"
        os_line="Alpine: $alpine_v"
    else
        os_line="Debian: $(yaml_get "$PAYLOAD/release-manifest.yaml" debian.version 13)"
    fi
    local text
    text="Nida OS $ver
$os_line
Podman: $podman_v
MikoPBX: $pbx_ver
Hostname: $SYS_HOSTNAME
$(nida_msg fin.ip "ip=$IP_ADDR")
$(nida_msg fin.pbx)
$(nida_msg fin.web "ip=$IP_ADDR" "login=$PBX_ADMIN_LOGIN")"
    [ -n "${MIRROR_DISK:-}" ] && text="$text
$(nida_msg fin.mirror "a=$TARGET_DISK" "b=$MIRROR_DISK")"
    [ "${PBX_PASS_GENERATED:-0}" = "1" ] && text="$text
$(nida_msg fin.pbx_gen "pass=$PBX_ADMIN_PASS")"
    [ -n "${WG_PUBKEY:-}" ] && text="$text
$(nida_msg fin.wg "addr=$WG_ADDR" "port=$WG_PORT" "key=$WG_PUBKEY")"
    if [ "${PORTAL_SKIP:-yes}" = "no" ]; then
        text="$text
$(nida_msg fin.portal_later)"
    else
        text="$text
$(nida_msg fin.portal_skip)"
    fi
    text="$text

$(nida_msg fin.usb)"
    printf '%s\n' "$text"
}
