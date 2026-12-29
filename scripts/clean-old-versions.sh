#!/usr/bin/env bash
# После успешной проверки: убрать ISO прошлых версий из dist/.
# Текущая версия из config/build.yaml и проверенный CLEAN_KEEP_ISO_NAME остаются.
# build/payload, staging и текущий прогон QEMU не трогает.
set -Eeuo pipefail

ROOT="${NIDA_CLEAN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
VERSION="$(sed -n 's/^  version: //p' "$ROOT/config/build.yaml" | head -1 | tr -d '"')"
[ -n "$VERSION" ] || { echo "ERROR: нет version в config/build.yaml" >&2; exit 1; }

dist="$ROOT/dist"
[ -d "$dist" ] || exit 0
keep_name="${CLEAN_KEEP_ISO_NAME:-}"

version_of_base() {
    local ver="${1#Nida-OS-}"
    ver="${ver%-alpine-amd64.iso}"
    ver="${ver%-amd64.iso}"
    printf '%s' "$ver"
}

removed=0
shopt -s nullglob
for iso in "$dist"/Nida-OS-*-amd64.iso; do
    base="$(basename "$iso")"
    ver="$(version_of_base "$base")"
    if [ "$ver" = "$VERSION" ] || { [ -n "$keep_name" ] && [ "$base" = "$keep_name" ]; }; then
        continue
    fi
    echo "clean-old: $base"
    rm -f "$iso" "$iso.sha256" "$iso.sha256.asc"
    removed=$((removed + 1))
done
# Осиротевшие суммы без .iso тех же старых версий.
for sum in "$dist"/Nida-OS-*-amd64.iso.sha256 "$dist"/Nida-OS-*-amd64.iso.sha256.asc; do
    base="$(basename "$sum")"
    iso_base="${base%.asc}"
    iso_base="${iso_base%.sha256}"
    ver="$(version_of_base "$iso_base")"
    if [ "$ver" != "$VERSION" ] && [ "$iso_base" != "$keep_name" ]; then
        rm -f "$sum"
    fi
done
shopt -u nullglob

echo "clean-old: удалено ISO прошлых версий: $removed; оставлены $VERSION и проверенный ${keep_name:-$VERSION}"
