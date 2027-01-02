# Сбор сведений о машине для nida-validate (rust/nida-validate).
# Правила проверки живут только в Rust. Файл подключается из install-run.sh
# или запускается напрямую GUI: bash validate.sh [scope] < config.json

NIDA_VALIDATE_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NIDA_VALIDATE_BIN="$NIDA_VALIDATE_LIB/../bin/nida-validate"

_kv() { printf '%s=%s\0' "$1" "$2"; }

# validate_timezone_exists <tz>
validate_timezone_exists() { [ -f "/usr/share/zoneinfo/$1" ]; }

# Настройки и сведения передаются через stdin: пароли не попадают в argv.
_validate_request() {
    local scope=",${1:-}," d size mounted has_nida
    _kv config.disk "${TARGET_DISK:-}"
    _kv config.mirror_disk "${MIRROR_DISK:-}"
    _kv config.system_size_pct "${SYS_SIZE_PCT_OVERRIDE:-}"
    _kv config.network.interface "${NET_IFACE:-}"
    _kv config.network.mode "${NET_MODE:-dhcp}"
    _kv config.network.address "${NET_ADDR:-}"
    _kv config.network.gateway "${NET_GW:-}"
    _kv config.network.dns "${NET_DNS:-}"
    _kv config.admin.password "${ADMIN_PASS:-}"
    _kv config.timezone "${TZ_NAME:-}"
    _kv config.wireguard.enabled "${WG_ENABLED:-no}"
    _kv config.wireguard.listen_port "${WG_PORT:-}"
    _kv config.confirm "${INSTALL_CONFIRM-yes}"
    _kv facts.boot_mode "${HW_BOOT_MODE:-}"
    _kv facts.autoinstall "${AUTOMODE:-}"
    _kv facts.overwrite "${AUTO_OVERWRITE:-no}"
    _kv facts.mirror_required "${MIRROR_REQUIRED:-no}"
    if [ "$scope" = ",," ] || [[ "$scope" == *,timezone,* ]]; then
        if validate_timezone_exists "${TZ_NAME:-}"; then
            _kv facts.timezone_exists yes
        fi
    fi
    [ "$scope" = ",," ] || [[ "$scope" == *,disk,* ]] || return 0
    _kv facts.system_size_pct "$(installer_system_size_pct)"
    while IFS='|' read -r d _; do
        [ -z "$d" ] || _kv facts.candidates "$d"
    done < <(list_candidate_disks)
    while read -r d; do
        [ -z "$d" ] || _kv facts.vg0_pvs "$d"
    done < <(vg0_pvs)
    for d in "${TARGET_DISK:-}" "${MIRROR_DISK:-}"; do
        case "$d" in /dev/*) ;; *) continue ;; esac
        size="$(disk_size_bytes "$d" 2>/dev/null || true)"
        mounted=no has_nida=no
        disk_is_clean_target "$d" || mounted=yes
        if [ -n "${AUTOMODE:-}" ] && disk_has_nida "$d"; then has_nida=yes; fi
        _kv facts.disk "$d|$size|$mounted|$has_nida"
    done
}

# install_validate [scope] [--json] — rc 0; rc 1 и текст ошибки в stdout.
# Сбой сбора сведений или самого бинаря тоже останавливает установку.
install_validate() {
    local scope="${1:-}" rc=0 out
    shift || true
    local -a args=(check --kv "$@")
    [ -z "$scope" ] || args+=(--scope "$scope")
    # Сбой сбора сведений (exit в disk_has_nida) важнее ответа бинаря.
    out="$(set +e; _validate_request "$scope" |
        INSTALLER_DIR="$INSTALLER_DIR" INSTALL_LANG="$(nida_lang_default)" \
        "$NIDA_VALIDATE_BIN" "${args[@]}"
        st=("${PIPESTATUS[@]}")
        [ "${st[0]}" -eq 0 ] || exit 2
        exit "${st[1]}")" || rc=$?
    if [ "$rc" -gt 1 ] || { [ "$rc" -eq 1 ] && [ -z "$out" ]; }; then
        nida_msg val.unavailable
        return 1
    fi
    [ -z "$out" ] || printf '%s\n' "$out"
    return "$rc"
}

# Прямой запуск из GUI.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    set -uo pipefail
    INSTALLER_DIR="$(cd "$NIDA_VALIDATE_LIB/.." && pwd)"
    for lib in lang common disk config-json; do
        # shellcheck disable=SC1090
        . "$NIDA_VALIDATE_LIB/$lib.sh"
    done
    vars="$("$NIDA_VALIDATE_BIN" export)" || { nida_msg val.unavailable; exit 1; }
    eval "$vars"
    install_validate "${1:-}" --json
fi
