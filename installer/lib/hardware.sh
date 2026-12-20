# Сбор сведений об оборудовании (Экран 1)
# TPM: пути можно подменить в unit-тестах (NIDA_TPM_*).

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
    HW_TPM_REASON="TPM не обнаружен"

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
        HW_TPM_REASON="TPM не обнаружен"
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
        HW_TPM_REASON="обнаружен только TPM 1.2, нужен TPM 2.0"
        return 0
    fi
    if [ "$HW_TPM_VERSION" != "2" ]; then
        HW_TPM_USABLE=false
        HW_TPM_REASON="версия TPM не определена как 2.0"
        return 0
    fi
    if [ -z "$HW_TPM_DEVICE" ]; then
        HW_TPM_USABLE=false
        HW_TPM_REASON="TPM 2.0 есть в sysfs, устройство недоступно"
        return 0
    fi

    if command -v tpm2_getcap >/dev/null 2>&1; then
        if tpm2_getcap properties-fixed >/dev/null 2>&1; then
            HW_TPM_USABLE=true
            HW_TPM_REASON="TPM 2.0 доступен"
        else
            HW_TPM_USABLE=false
            HW_TPM_REASON="TPM 2.0 не ответил на tpm2_getcap"
        fi
        return 0
    fi

    # Live без пакета: sysfs и узел устройства дают ответ.
    HW_TPM_USABLE=true
    HW_TPM_REASON="TPM 2.0 найден по sysfs (tpm2_getcap нет в этой среде)"
}

tpm_status_line() {
    collect_tpm_info
    if [ "$HW_TPM_USABLE" = true ]; then
        echo "TPM 2.0: можно использовать"
    elif [ "$HW_TPM_PRESENT" = true ]; then
        echo "TPM 2.0: использовать нельзя (${HW_TPM_REASON})"
    else
        echo "TPM 2.0: нет (установку не останавливает)"
    fi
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
        warnings="${warnings}ОЗУ ${HW_RAM_MB} МБ меньше рекомендуемых ${min_ram} МБ (MikoPBX может работать нестабильно)\n"
    fi
    [ "$HW_BOOT_MODE" = "UEFI" ] || warnings="${warnings}Загрузка не в UEFI-режиме: установка невозможна (требуется UEFI)\n"
    collect_tpm_info
    if [ "$HW_TPM_USABLE" != true ]; then
        warnings="${warnings}TPM 2.0 использовать нельзя: ${HW_TPM_REASON}. Установка продолжается.\n"
    fi
    echo -e "${warnings:-}"
}
