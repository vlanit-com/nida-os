#!/usr/bin/env bash
# Старые ISO уходят, текущая версия и payload остаются.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/config" "$TMP/dist" "$TMP/build/payload"
printf 'build:\n  version: "1.4.12"\n' > "$TMP/config/build.yaml"
printf 'payload\n' > "$TMP/build/payload/mikopbx.tar.zst"

touch \
  "$TMP/dist/Nida-OS-1.4.12-amd64.iso" \
  "$TMP/dist/Nida-OS-1.4.12-amd64.iso.sha256" \
  "$TMP/dist/Nida-OS-1.4.12-alpine-amd64.iso" \
  "$TMP/dist/Nida-OS-1.4.11-amd64.iso" \
  "$TMP/dist/Nida-OS-1.4.11-amd64.iso.sha256" \
  "$TMP/dist/Nida-OS-1.4.1-amd64.iso" \
  "$TMP/dist/Nida-OS-1.4.11-alpine-amd64.iso"

NIDA_CLEAN_ROOT="$TMP" bash "$ROOT/scripts/clean-old-versions.sh" >/dev/null

fail=0
for keep in \
  dist/Nida-OS-1.4.12-amd64.iso \
  dist/Nida-OS-1.4.12-amd64.iso.sha256 \
  dist/Nida-OS-1.4.12-alpine-amd64.iso \
  build/payload/mikopbx.tar.zst
do
  if [ ! -e "$TMP/$keep" ]; then
    echo "FAIL: должен остаться $keep"
    fail=1
  fi
done

for gone in \
  dist/Nida-OS-1.4.11-amd64.iso \
  dist/Nida-OS-1.4.11-amd64.iso.sha256 \
  dist/Nida-OS-1.4.1-amd64.iso \
  dist/Nida-OS-1.4.11-alpine-amd64.iso
do
  if [ -e "$TMP/$gone" ]; then
    echo "FAIL: должен быть удалён $gone"
    fail=1
  fi
done

if [ "$fail" -ne 0 ]; then
  exit 1
fi
echo "PASS: clean-old-versions"
