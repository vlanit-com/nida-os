# Сбор сведений об оборудовании
# TPM: пути можно подменить в unit-тестах (NIDA_TPM_*).
: "${INSTALLER_DIR:=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
if ! command -v nida_msg >/dev/null 2>&1 && [ -f "$INSTALLER_DIR/lib/lang.sh" ]; then
    # shellcheck disable=SC1091
    . "$INSTALLER_DIR/lib/lang.sh"
fi

tpm_sysfs_root() { echo "${NIDA_TPM_SYSFS:-/sys/class/tpm}"; }
tpm_dev_rm() { echo "${NIDA_TPM_DEV_RM:-/dev/tpmrm0}"; }
tpm_dev_raw() { echo "${NIDA_TPM_DEV:-/dev/tpm0}"; }

# Зонд TPM 2.0: ядро/sysfs, устройство, optional tpm2_getcap.
# Выставляет HW_TPM_PRESENT, HW_TPM_VERSION, HW_TPM_DEVICE, HW_TPM_USABLE, HW_TPM_REASON.
collect_tpm_info() {
    HW_TPM_PRESENT=false
    HW_TPM_VERSION=""
    HW_TPM_DEVICE=""
    HW_TPM_USABLE=false
    HW_TPM_REASON="$(nida_msg hw.tpm.none 2>/dev/null || echo "TPM not detected")"

    if [ "${NIDA_TPM_SKIP_MODPROBE:-}" != 1 ]; then
        modprobe tpm 2>/dev/null || true
        modprobe tpm_tis 2>/dev/null || true
        modprobe tpm_crb 2>/dev/null || true
    fi

    local sys root chip ver=""
    sys="$(tpm_sysfs_root)"
    root=""
    if [ -d "$sys" ]; then
        for chip in "$sys"/tpm*; do
            [ -e "$chip" ] || continue
            HW_TPM_PRESENT=true
            if [ -r "$chip/tpm_version_major" ]; then
                ver="$(tr -d ' \n' < "$chip/tpm_version_major")"
            elif [ -r "$chip/caps" ]; then
                ver=""
            fi
            [ -n "$root" ] || root="$chip"
            # Предпочитаем TPM 2.0, если чипов несколько.
            if [ "$ver" = "2" ]; then
                root="$chip"
                break
            fi
        done
    fi

    if [ "$HW_TPM_PRESENT" != true ]; then
        HW_TPM_REASON="$(nida_msg hw.tpm.none 2>/dev/null || echo "TPM not detected")"
        return 0
    fi

    HW_TPM_VERSION="${ver:-unknown}"
    if [ -e "$(tpm_dev_rm)" ]; then
        HW_TPM_DEVICE="$(tpm_dev_rm)"
    elif [ -e "$(tpm_dev_raw)" ]; then
        HW_TPM_DEVICE="$(tpm_dev_raw)"
    else
        HW_TPM_DEVICE=""
    fi

    if [ "$HW_TPM_VERSION" = "1" ]; then
        HW_TPM_USABLE=false
        HW_TPM_REASON="$(nida_msg hw.tpm.v1 2>/dev/null || echo "only TPM 1.2 found, TPM 2.0 is required")"
        return 0
    fi
    if [ "$HW_TPM_VERSION" != "2" ]; then
        HW_TPM_USABLE=false
        HW_TPM_REASON="$(nida_msg hw.tpm.unknown 2>/dev/null || echo "TPM version is not 2.0")"
        return 0
    fi
    if [ -z "$HW_TPM_DEVICE" ]; then
        HW_TPM_USABLE=false
        HW_TPM_REASON="$(nida_msg hw.tpm.nodev 2>/dev/null || echo "TPM 2.0 is in sysfs, device is not available")"
        return 0
    fi

    if command -v tpm2_getcap >/dev/null 2>&1; then
        local tries sleep_s i tcti
        tries="${NIDA_TPM_GETCAP_TRIES:-5}"
        sleep_s="${NIDA_TPM_GETCAP_SLEEP:-1}"
        tcti="device:${HW_TPM_DEVICE}"
        if command -v udevadm >/dev/null 2>&1; then
            udevadm settle --timeout=5 >/dev/null 2>&1 || true
        fi
        for i in $(seq 1 "$tries"); do
            if TPM2TOOLS_TCTI="$tcti" tpm2_getcap properties-fixed >/dev/null 2>&1 \
                || tpm2_getcap properties-fixed >/dev/null 2>&1; then
                HW_TPM_USABLE=true
                HW_TPM_REASON="$(nida_msg hw.tpm.ok 2>/dev/null || echo "TPM 2.0 available")"
                return 0
            fi
            [ "$i" -lt "$tries" ] && sleep "$sleep_s"
        done
        HW_TPM_USABLE=false
        HW_TPM_REASON="$(nida_msg hw.tpm.noresp 2>/dev/null || echo "TPM 2.0 did not answer tpm2_getcap")"
        return 0
    fi

    # Live без пакета: sysfs и узел устройства дают ответ.
    HW_TPM_USABLE=true
    HW_TPM_REASON="$(nida_msg hw.tpm.sysfs 2>/dev/null || echo "TPM 2.0 found via sysfs (tpm2_getcap is not in this environment)")"
}

tpm_status_line() {
    collect_tpm_info
    if [ "$HW_TPM_USABLE" = true ]; then
        nida_msg hw.tpm.line_ok
    elif [ "$HW_TPM_PRESENT" = true ]; then
        nida_msg hw.tpm.line_no "reason=$HW_TPM_REASON"
    else
        nida_msg hw.tpm.line_none
    fi
}

# Короткий статус для сводки confirm: без повторного «TPM 2.0:».
tpm_short_status() {
    collect_tpm_info
    if [ "$HW_TPM_USABLE" = true ]; then
        nida_msg cfm.tpm_ok
    elif [ "$HW_TPM_PRESENT" = true ]; then
        nida_msg cfm.tpm_no "reason=$HW_TPM_REASON"
    else
        nida_msg cfm.tpm_none
    fi
}

tpm_confirm_line() {
    nida_msg cfm.tpm "tpm=$(tpm_short_status)"
}

# JSON для /etc/nida/tpm.json
tpm_status_json() {
    collect_tpm_info
    HW_TPM_PRESENT="$HW_TPM_PRESENT" HW_TPM_VERSION="$HW_TPM_VERSION" \
    HW_TPM_DEVICE="$HW_TPM_DEVICE" HW_TPM_USABLE="$HW_TPM_USABLE" \
    HW_TPM_REASON="$HW_TPM_REASON" python3 - <<'PY'
import json, os
present = os.environ.get("HW_TPM_PRESENT") == "true"
usable = os.environ.get("HW_TPM_USABLE") == "true"
print(json.dumps({
    "present": present,
    "version": os.environ.get("HW_TPM_VERSION") or None,
    "device": os.environ.get("HW_TPM_DEVICE") or None,
    "usable": usable,
    "reason": os.environ.get("HW_TPM_REASON") or "",
}, ensure_ascii=False))
PY
}

collect_hardware_info() {
    HW_CPU_MODEL="$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2- | xargs)"
    [ -n "$HW_CPU_MODEL" ] || HW_CPU_MODEL="$(grep -m1 'Model' /proc/cpuinfo | cut -d: -f2- | xargs)"
    HW_CPU_CORES="$(nproc)"
    HW_RAM_KB="$(awk '/MemTotal/ {print $2}' /proc/meminfo)"
    HW_RAM_MB=$((HW_RAM_KB / 1024))
    HW_BOOT_MODE="UEFI"
    [ -d /sys/firmware/efi ] || HW_BOOT_MODE="Legacy/CSM"
    HW_INTERFACES="$(ip -o link show | awk -F': ' '
        $2 != "lo" { split($2, a, "@"); print a[1] }')"
    collect_tpm_info
}

hardware_warnings() {
    local warnings=""
    local min_ram
    min_ram="$(yaml_get "$PAYLOAD/build.yaml" installer.min_ram_mb 2048)"
    if [ "$HW_RAM_MB" -lt "$min_ram" ]; then
        warnings="${warnings}$(nida_msg hw.warn.ram "ram=$HW_RAM_MB" "min=$min_ram")\n"
    fi
    [ "$HW_BOOT_MODE" = "UEFI" ] || warnings="${warnings}$(nida_msg hw.warn.uefi)\n"
    collect_tpm_info
    if [ "$HW_TPM_USABLE" != true ]; then
        warnings="${warnings}$(nida_msg hw.warn.tpm "reason=$HW_TPM_REASON")\n"
    fi
    if declare -F list_candidate_disks >/dev/null; then
        local dev _size _tran model
        while IFS='|' read -r dev _size _tran model; do
            case "$model" in
                *"Nida OS") warnings="${warnings}$(nida_msg hw.warn.nida "disk=$dev")\n" ;;
            esac
        done < <(list_candidate_disks)
    fi
    echo -e "${warnings:-}"
}
