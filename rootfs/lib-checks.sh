# shellcheck shell=bash
# /opt/nida/lib/checks.sh — адаптер к проверкам nida-doctor (rust/nida-doctor).
# Контракт: check_<id> -> 0 OK, 1 FAIL, 2 SKIP, 3 WARN; desc_<id>, hint_<id>;
# CHECK_GROUPS ("group:id id ..."); ota_list_usb_packages.
# Потребители: nida-test-agent, doctor/gui, update/gui.
_NIDA_DOCTOR_LIB="${NIDA_DOCTOR_BIN:-/usr/local/sbin/nida-doctor}"
_nida_groups="$("$_NIDA_DOCTOR_LIB" lib groups)" || return 1
mapfile -t CHECK_GROUPS <<<"$_nida_groups"
for _nida_g in "${CHECK_GROUPS[@]}"; do
    for _nida_id in ${_nida_g#*:}; do
        for _nida_f in check desc hint; do
            eval "${_nida_f}_${_nida_id}() { \"\$_NIDA_DOCTOR_LIB\" lib $_nida_f $_nida_id; }"
        done
    done
done
unset _nida_groups _nida_g _nida_id _nida_f

# Печатает пути пакетов; rc: 0 — есть, 2 — нет.
ota_list_usb_packages() { "$_NIDA_DOCTOR_LIB" lib ota-packages; }
