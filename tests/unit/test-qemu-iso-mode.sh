#!/usr/bin/env bash
# unit: явно заданный NIDA_TEST_ISO грузится через graft, даже если есть staging.
# Скрипт запускается в песочнице: xorriso только записывает аргументы и падает.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

mkdir -p "$TMP"/{scripts,config,dist,bin,build/iso-staging,build/grub} \
    "$TMP/tools/root/usr/share/OVMF" "$TMP/tools/root/usr/bin"
cp "$ROOT/scripts/test-qemu.sh" "$TMP/scripts/"
printf 'nida:\n  version: 9.9.9\n' > "$TMP/config/build.yaml"
touch "$TMP/dist/Nida-OS-9.9.9-amd64.iso" "$TMP/dist/Nida-OS-9.9.9-alpine-amd64.iso" \
    "$TMP/build/grub/efi.img" "$TMP/tools/root/usr/share/OVMF/OVMF_CODE_4M.fd"

stub() { printf '#!/bin/sh\n%s\n' "$2" > "$1"; chmod +x "$1"; }
stub "$TMP/tools/root/usr/bin/xorriso" "echo \"\$*\" > '$TMP/xorriso.args'; exit 1"
stub "$TMP/bin/df" 'echo 999999'
# Не трогаем чужие ВМ и временные файлы на хосте.
stub "$TMP/bin/pgrep" 'exit 1'
stub "$TMP/bin/qemu-system-x86_64" 'exit 1'
stub "$TMP/bin/rm" 'case "$*" in *"/tmp/nida-"*) exit 0;; esac; exec /bin/rm "$@"'

run() {
    /bin/rm -f "$TMP/xorriso.args"
    env -u NIDA_TEST_ISO PATH="$TMP/bin:$PATH" QEMU_ACCEL=tcg NIDA_QEMU_TPM=0 \
        "$@" bash "$TMP/scripts/test-qemu.sh" boot > "$TMP/out" 2>&1 || true
}

run
grep -q -- '-as mkisofs' "$TMP/xorriso.args" 2>/dev/null \
    && ok "без NIDA_TEST_ISO используется staging" \
    || bad "без NIDA_TEST_ISO не выбран staging: $(cat "$TMP/out")"

run NIDA_TEST_ISO=dist/Nida-OS-9.9.9-alpine-amd64.iso
grep -q -- '-indev dist/Nida-OS-9.9.9-alpine-amd64.iso ' "$TMP/xorriso.args" 2>/dev/null \
    && ok "явный NIDA_TEST_ISO берётся через graft при наличии staging" \
    || bad "явный NIDA_TEST_ISO проигнорирован: $(cat "$TMP/xorriso.args" 2>/dev/null || cat "$TMP/out")"

run NIDA_TEST_ISO=dist/missing.iso
if [ ! -e "$TMP/xorriso.args" ] && grep -q 'Нет dist/missing.iso' "$TMP/out"; then
    ok "отсутствующий NIDA_TEST_ISO — ошибка"
else
    bad "отсутствующий NIDA_TEST_ISO не дал ошибку: $(cat "$TMP/out")"
fi

exit "$fail"
