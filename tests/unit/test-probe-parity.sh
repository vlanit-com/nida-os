#!/usr/bin/env bash
# unit: поведение nida-probe и Bash-обёрток, снятое со старой реализации (#141).
# Эталон: tests/fixtures/probe/expected.txt.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FIX="$ROOT/tests/fixtures/probe"
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
INST="$ROOT/installer"
PROBE="$INST/bin/nida-probe"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin" "$WORK/sys" "$WORK/iso/payload" "$WORK/dev/lib"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$WORK/bin/$1"; chmod +x "$WORK/bin/$1"; }
stub ip "cat '$FIX/ip-link.txt'"
stub lsblk "cat '$FIX/lsblk.json'"
stub findmnt "echo /dev/nidaf1"
stub nproc "echo 4"
stub udevadm "exit 0"
stub tpm2_getcap "exit \${FAKE_GETCAP:-0}"
export PATH="$WORK/bin:$PATH"
export ISO_MOUNT="$WORK/iso" PAYLOAD="$WORK/iso/payload"
export NIDA_TPM_SKIP_MODPROBE=1 NIDA_TPM_SYSFS="$WORK/sys"
export NIDA_TPM_DEV_RM="$WORK/tpmrm0" NIDA_TPM_DEV="$WORK/tpm0"
export NIDA_TPM_GETCAP_TRIES=2 NIDA_TPM_GETCAP_SLEEP=0 INSTALL_LANG=en
unset NIDA_LANG WARN_DISK_GB

printf 'installer:\n  # c\n  min_ram_mb: 999999999   # always low\n  warn_disk_gb: 80\n' > "$PAYLOAD/build.yaml"
printf '# m\ndistro:\n  name: Nida OS\n  version: "9.8.7"\ndebian:\n  version: "13"\n' > "$PAYLOAD/release-manifest.yaml"

canon() { python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin), ensure_ascii=False, sort_keys=True))'; }
lib() { ( . "$INST/lib/common.sh"; . "$INST/lib/hardware.sh"; . "$INST/lib/disk.sh"; . "$INST/lib/network.sh"
          ISO_MOUNT="$WORK/iso"; PAYLOAD="$WORK/iso/payload"; "$@" ); }
globals() { collect_tpm_info; echo "$HW_TPM_PRESENT|$HW_TPM_VERSION|$HW_TPM_DEVICE|$HW_TPM_USABLE|$HW_TPM_REASON"; }
# shellcheck disable=SC2034
warns() { HW_RAM_MB=$1; HW_BOOT_MODE=$2; hardware_warnings | sed 's/^/> /'; }
hwg() { collect_hardware_info; echo "$HW_CPU_CORES $((HW_RAM_KB / 1024 == HW_RAM_MB)) $(echo $HW_INTERFACES)"; }

tpm_case() {
    echo "## tpm $1 ($INSTALL_LANG)"
    lib globals
    lib tpm_status_line
    lib tpm_short_status
    lib tpm_confirm_line
    lib tpm_status_json | canon
}

capture() {
    echo "## cli"
    "$PROBE" bogus >/dev/null; echo "rc=$?"
    "$PROBE" >/dev/null; echo "rc=$?"
    "$PROBE" version | canon
    "$PROBE" disks | canon
    "$PROBE" ifaces | canon
    "$PROBE" hardware | python3 -c '
import json,sys
d=json.load(sys.stdin)
print(json.dumps({k:type(v).__name__ for k,v in sorted(d.items())}))
d["cpu"]="<cpu>"; d["ram_mb"]=0
d["warnings"]=d["warnings"].replace(str(json.load(open(sys.argv[1]))["ram_mb"]),"<ram>")
d["warnings"]=d["warnings"].replace(sys.argv[2]+" ","").replace(sys.argv[2],"")
d["boot_mode"]="<mode>"
print(json.dumps(d,ensure_ascii=False,sort_keys=True))' <("$PROBE" hardware) "$(lib nida_msg hw.warn.uefi)"

    echo "## lib"
    lib list_candidate_disks
    lib disk_has_nida /dev/nidaa; echo "rc=$?"
    lib list_interfaces
    lib iface_mac lo
    lib iface_mac nida-missing; echo "rc=$?"
    lib hwg
    lib warns 1024 Legacy/CSM
    lib warns 999999999 UEFI

    for l in en ru; do
        export INSTALL_LANG=$l FAKE_GETCAP=0
        rm -rf "${WORK:?}/sys"/* "${WORK:?}"/tpm*0
        tpm_case none
        mkdir "$WORK/sys/tpm0"
        tpm_case unknown
        echo 1 > "$WORK/sys/tpm0/tpm_version_major"; : > "$WORK/tpm0"
        tpm_case v1
        rm "$WORK/tpm0"; mkdir "$WORK/sys/tpm1"; echo 2 > "$WORK/sys/tpm1/tpm_version_major"
        tpm_case nodev
        : > "$WORK/tpm0"
        tpm_case raw
        : > "$WORK/tpmrm0"
        tpm_case ok
        FAKE_GETCAP=1 tpm_case noresp
        lib warns 1024 UEFI
        FAKE_GETCAP=1 lib warns 1024 UEFI
    done
    export INSTALL_LANG=en

    echo "## installed system (no lang.sh)"
    cp "$INST/lib/hardware.sh" "$WORK/dev/lib/"
    mkdir -p "$WORK/dev/bin"; ln -s "$PROBE" "$WORK/dev/bin/nida-probe"
    dev() { ( unset INSTALLER_DIR; . "$WORK/dev/lib/hardware.sh"; tpm_status_json ) | canon; }
    dev
    FAKE_GETCAP=1 dev
    rm "$WORK"/tpm*0; dev
    echo 1 > "$WORK/sys/tpm1/tpm_version_major"; dev
    echo 3 > "$WORK/sys/tpm1/tpm_version_major"; dev
    rm -rf "${WORK:?}/sys"/*; dev

    echo "## no payload"
    rm "${PAYLOAD:?}"/*
    "$PROBE" version | canon
    "$PROBE" disks | python3 -c 'import json,sys; print(json.load(sys.stdin)["warn_disk_gb"])'
    lib warns 1024 UEFI
}

capture 2>&1 | sed "s|$WORK|<W>|g" > "$WORK/actual.txt"
# Отличия от старой реализации (docs/specs/rust-nida-probe.md)
[ "$(WARN_DISK_GB=100 "$PROBE" disks | python3 -c 'import json,sys; print(json.load(sys.stdin)["warn_disk_gb"])')" = 100 ] \
    || { echo "FAIL WARN_DISK_GB"; exit 1; }
( unset INSTALL_LANG; NIDA_LANG=ru "$PROBE" hardware ) | grep 'TPM не обнаружен' >/dev/null \
    || { echo "FAIL NIDA_LANG"; exit 1; }

if diff -u "$FIX/expected.txt" "$WORK/actual.txt"; then
    echo "PASS test-probe-parity"
else
    echo "FAIL test-probe-parity"; exit 1
fi
