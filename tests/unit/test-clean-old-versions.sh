#!/usr/bin/env bash
# Старые ISO уходят, текущая и только что проверенная версия остаются.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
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
  "$TMP/dist/Nida-OS-1.4.11-alpine-amd64.iso" \
  "$TMP/dist/Nida-OS-1.4.10-amd64.iso.sha256"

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
  dist/Nida-OS-1.4.11-alpine-amd64.iso \
  dist/Nida-OS-1.4.10-amd64.iso.sha256
do
  if [ -e "$TMP/$gone" ]; then
    echo "FAIL: должен быть удалён $gone"
    fail=1
  fi
done

[ "$fail" -eq 0 ] || exit 1

# Проверен через NIDA_TEST_ISO образ старой версии не должен удаляться после PASS.
TMP2="$(mktemp -d)"
mkdir -p "$TMP2/config" "$TMP2/dist"
trap 'rm -rf "$TMP" "$TMP2"' EXIT
printf 'build:\n  version: "1.4.12"\n' > "$TMP2/config/build.yaml"
touch \
  "$TMP2/dist/Nida-OS-1.4.11-alpine-amd64.iso" \
  "$TMP2/dist/Nida-OS-1.4.11-alpine-amd64.iso.sha256" \
  "$TMP2/dist/Nida-OS-1.4.11-amd64.iso"

NIDA_CLEAN_ROOT="$TMP2" CLEAN_KEEP_ISO_NAME="Nida-OS-1.4.11-alpine-amd64.iso" \
  bash "$ROOT/scripts/clean-old-versions.sh" >/dev/null

[ -e "$TMP2/dist/Nida-OS-1.4.11-alpine-amd64.iso" ] || { echo "FAIL: удалён только что проверенный ISO"; exit 1; }
[ -e "$TMP2/dist/Nida-OS-1.4.11-alpine-amd64.iso.sha256" ] || { echo "FAIL: удалена сумма проверенного ISO"; exit 1; }
[ ! -e "$TMP2/dist/Nida-OS-1.4.11-amd64.iso" ] || { echo "FAIL: не проверенный старый ISO остался"; exit 1; }

# test-qemu.sh передаёт проверенный ISO и Makefile выбирает версию из build.yaml
grep -q 'CLEAN_KEEP_ISO_NAME' "$ROOT/scripts/test-qemu.sh" || { echo "FAIL: test-qemu не передаёт проверенный ISO"; exit 1; }
grep -q 'version: //p' "$ROOT/Makefile" || { echo "FAIL: Makefile не читает версию build.yaml для test-alpine"; exit 1; }

echo "PASS: clean-old-versions"
