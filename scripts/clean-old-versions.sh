#!/usr/bin/env bash
# После успешной проверки: убрать ISO прошлых версий из dist/.
# Текущая версия из config/build.yaml остаётся (Debian и Alpine + суммы).
# build/payload, staging и текущий прогон QEMU не трогает.
set -Eeuo pipefail

ROOT="${NIDA_CLEAN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
VERSION="$(sed -n 's/^  version: //p' "$ROOT/config/build.yaml" | head -1 | tr -d '"')"
[ -n "$VERSION" ] || { echo "ERROR: нет version в config/build.yaml" >&2; exit 1; }

dist="$ROOT/dist"
[ -d "$dist" ] || exit 0

removed=0
shopt -s nullglob
for iso in "$dist"/Nida-OS-*-amd64.iso; do
    base="$(basename "$iso")"
    ver="${base#Nida-OS-}"
    ver="${ver%-alpine-amd64.iso}"
    ver="${ver%-amd64.iso}"
    if [ "$ver" = "$VERSION" ]; then
        continue
    fi
    echo "clean-old: $base"
    rm -f "$iso" "$iso.sha256" "$iso.sha256.asc"
    removed=$((removed + 1))
done
shopt -u nullglob

echo "clean-old: удалено ISO прошлых версий: $removed; текущая $VERSION оставлена"
