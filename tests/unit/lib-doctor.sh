# Подключается тестами, которым нужен nida-doctor. Требует ROOT.
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
export NIDA_DOCTOR_BIN="$ROOT/rust/bin/nida-doctor"

# doctor_adapter <временный каталог>: загружает адаптер и передаёт бинарю моки-функции и переменные теста.
doctor_adapter() {
    # shellcheck disable=SC1091
    . "$ROOT/rootfs/lib-checks.sh" || return 1
    _MOCKS="$1/mocks"
    mkdir -p "$_MOCKS"
    local g id f
    for g in "${CHECK_GROUPS[@]}"; do
        for id in ${g#*:}; do
            for f in check desc hint; do
                eval "${f}_${id}() { _doctor_mocked $f $id; }"
            done
        done
    done
}

_doctor_mocked() (
    local c
    for c in $(compgen -A function); do
        case "$c" in check_*|desc_*|hint_*|_*|ota_*|doctor_adapter|ok|bad|command|smart|fresh|sync_esp|expect|sandbox|stub) continue ;; esac
        { echo '#!/bin/bash'; declare -f "$c"; echo "$c \"\$@\""; } > "$_MOCKS/$c"
        chmod +x "$_MOCKS/$c"
    done
    for c in NIDA_TPM_JSON NIDA_ONBOARD_DIR NIDA_ONBOARD_BIN NIDA_REBOOT_FLAG; do
        [ -z "${!c:-}" ] || export "${c?}"
    done
    PATH="$_MOCKS:$PATH" "$_NIDA_DOCTOR_LIB" lib "$@"
    c=$?
    rm -f "${_MOCKS:?}"/*
    return "$c"
)
