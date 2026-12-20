# Клиент портала на целевой системе: skip-маркер или «настроить позже».
# Бинарь и units уже в golden. Enrol интерактивный, установщик его не запускает.

# Дефолт совпадает с config/build.yaml installer.portal_url и
# onboard DEFAULT_PORTAL_URL. Ручная замена: PORTAL_URL.
nida_portal_url_default() {
    local f="${INSTALLER_DIR:-}/portal-url.default"
    if [ -f "$f" ]; then
        tr -d '[:space:]' < "$f"
    else
        printf '%s' "https://portal.nida.ae/"
    fi
}

configure_target_onboard() {
    if is_alpine_root "$SYS_MNT"; then
        log "портал: клиент nida-onboard в Alpine ISO не ставится"
        return 0
    fi
    local skip="${PORTAL_SKIP:-yes}"
    local dir="$SYS_MNT/etc/nida/onboard"
    local url="${PORTAL_URL:-}"
    mkdir -p "$dir"
    chmod 700 "$dir"
    rm -f "$dir/skipped" "$dir/wanted" "$dir/portal-url"
    [ -n "$url" ] || url="$(nida_portal_url_default)"
    printf '%s\n' "$url" > "$dir/portal-url"
    chmod 600 "$dir/portal-url"
    case "$skip" in
        yes|true|1)
            printf 'skipped\n' > "$dir/skipped"
            chmod 600 "$dir/skipped"
            log "портал: настройка пропущена (маркер $dir/skipped)"
            ;;
        *)
            printf 'wanted\n' > "$dir/wanted"
            chmod 600 "$dir/wanted"
            log "портал: клиент установлен, enrol после первой загрузки ($url)"
            ;;
    esac
}
