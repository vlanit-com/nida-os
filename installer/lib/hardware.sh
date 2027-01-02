# Сбор сведений об оборудовании: обёртки над nida-probe (rust/nida-probe).
# TPM: пути можно подменить в unit-тестах (NIDA_TPM_*).
: "${INSTALLER_DIR:=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
if ! command -v nida_msg >/dev/null 2>&1 && [ -f "$INSTALLER_DIR/lib/lang.sh" ]; then
    # shellcheck disable=SC1091
    . "$INSTALLER_DIR/lib/lang.sh"
fi

# Бинарь печатает присваивания HW_* и _nida_probe_out.
_nida_probe_hw() {
    local _vars _nida_probe_out=""
    # shellcheck disable=SC2097,SC2098
    _vars="$(INSTALLER_DIR="$INSTALLER_DIR" INSTALL_LANG="${INSTALL_LANG:-}" \
        PAYLOAD="${PAYLOAD:-}" ISO_MOUNT="${ISO_MOUNT:-}" \
        NIDA_TPM_SYSFS="${NIDA_TPM_SYSFS:-}" NIDA_TPM_DEV_RM="${NIDA_TPM_DEV_RM:-}" \
        NIDA_TPM_DEV="${NIDA_TPM_DEV:-}" NIDA_TPM_SKIP_MODPROBE="${NIDA_TPM_SKIP_MODPROBE:-}" \
        NIDA_TPM_GETCAP_TRIES="${NIDA_TPM_GETCAP_TRIES:-}" \
        NIDA_TPM_GETCAP_SLEEP="${NIDA_TPM_GETCAP_SLEEP:-}" \
        "$INSTALLER_DIR/bin/nida-probe" lib "$@")" || return $?
    eval "$_vars"
    [ -z "$_nida_probe_out" ] || printf '%s\n' "$_nida_probe_out"
}

# Выставляет HW_TPM_PRESENT, HW_TPM_VERSION, HW_TPM_DEVICE, HW_TPM_USABLE, HW_TPM_REASON.
collect_tpm_info() { _nida_probe_hw collect_tpm_info; }
tpm_status_line() { _nida_probe_hw tpm_status_line; }
# Короткий статус для сводки confirm: без повторного «TPM 2.0:».
tpm_short_status() { _nida_probe_hw tpm_short_status; }
tpm_confirm_line() { _nida_probe_hw tpm_confirm_line; }
# JSON для /etc/nida/tpm.json
tpm_status_json() { _nida_probe_hw tpm_status_json; }

# HW_CPU_MODEL, HW_CPU_CORES, HW_RAM_KB, HW_RAM_MB, HW_BOOT_MODE, HW_INTERFACES и HW_TPM_*.
collect_hardware_info() { _nida_probe_hw collect_hardware_info; }

hardware_warnings() {
    local disks=0
    if declare -F list_candidate_disks >/dev/null; then disks=1; fi
    _nida_probe_hw hardware_warnings "${HW_RAM_MB:-}" "${HW_BOOT_MODE:-}" "$disks"
}
