#!/usr/bin/env bash
# Оркестратор Alpine-трека ISO. Хост: docker. ISO-шаги 40/50 — в debian build-контейнере.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build"
LOG_DIR="$BUILD_DIR/logs"
mkdir -p "$LOG_DIR"

log()  { printf '[alpine-build %s] %s\n' "$(date +%H:%M:%S)" "$*"; }
fail() { printf '[alpine-build] ОШИБКА: %s\n' "$*" >&2; exit 1; }

cd "$PROJECT_ROOT"

[ -f "$BUILD_DIR/payload/mikopbx.tar.zst" ] || \
    fail "нет build/payload/mikopbx.tar.zst — scripts/pull-mikopbx.sh"

ALPINE_IMAGE="${NIDA_ALPINE_IMAGE:-alpine:3.25}"
case "$ALPINE_IMAGE" in
    alpine:3.25|alpine:3.25.*) ;;
    *) fail "pin Alpine должен остаться 3.25, сейчас NIDA_ALPINE_IMAGE=$ALPINE_IMAGE" ;;
esac

log "=== сборка nida-onboard (musl) ==="
bash "$PROJECT_ROOT/scripts/build-onboard-musl.sh" \
    || fail "nida-onboard musl: build-onboard-musl.sh завершился с ошибкой"
[ -x "$PROJECT_ROOT/onboard/bin/nida-onboard-musl" ] || \
    fail "нет onboard/bin/nida-onboard-musl — Alpine ISO не кладёт glibc-бинарь"

log "=== сборка nida-probe и nida-validate (musl) ==="
bash "$PROJECT_ROOT/scripts/build-rust.sh" musl \
    || fail "nida-probe/nida-validate musl: build-rust.sh musl завершился с ошибкой"

log "=== 10-golden-rootfs ==="
bash "$PROJECT_ROOT/scripts/alpine/10-golden-rootfs.sh" 2>&1 | tee "$LOG_DIR/alpine-10-golden.log" \
    || fail "10-golden"

log "=== 20-live-rootfs ==="
bash "$PROJECT_ROOT/scripts/alpine/20-live-rootfs.sh" 2>&1 | tee "$LOG_DIR/alpine-20-live.log" \
    || fail "20-live"

log "=== 30-initramfs ==="
bash "$PROJECT_ROOT/scripts/alpine/30-initramfs.sh" 2>&1 | tee "$LOG_DIR/alpine-30-initramfs.log" \
    || fail "30-initramfs"

log "=== image nida-build (для 40/50) ==="
docker build -q -t nida-build:1.1 -f scripts/Dockerfile.build scripts/ >/dev/null

VERSION="$(sed -n 's/^  version: //p' config/build.yaml | head -1 | tr -d '"')"
# имя ISO с суффиксом alpine
export NIDA_ISO_SUFFIX="-alpine"

log "=== 40-staging + 50-iso (build container) ==="
# NIDA_ISO_SUFFIX обязан попасть В контейнер: 50-iso.sh по нему ставит
# fbcon=nodefer (иначе deferred fbcon → setfont rc=71 → тофу кириллицы).
# Host export сюда не наследуется.
docker run --rm --privileged \
    -e NIDA_ISO_SUFFIX="-alpine" \
    -v "$PROJECT_ROOT:/build" \
    nida-build:1.1 \
    bash -c '
set -euo pipefail
cd /build
export NIDA_ISO_SUFFIX="${NIDA_ISO_SUFFIX:--alpine}"
VER=$(sed -n "s/^  version: //p" config/build.yaml | head -1 | tr -d "\"")
SRC="/build/dist/Nida-OS-${VER}-amd64.iso"
DST="/build/dist/Nida-OS-${VER}-alpine-amd64.iso"
KEEP="/build/dist/.keep-Nida-OS-${VER}-amd64.iso"
# 50-iso строит имя ISO из build.yaml (без -alpine) — не затирать Debian ISO
if [ -f "$SRC" ]; then mv -f "$SRC" "$KEEP"; fi
[ -f "${SRC}.sha256" ] && mv -f "${SRC}.sha256" "${KEEP}.sha256" || true
bash scripts/40-staging.sh
bash scripts/50-iso.sh
# guard: Alpine cmdline без fbcon=nodefer = кириллица-тофу в dialog
grep -q "fbcon=nodefer" /build/build/iso-staging/boot/grub/grub.cfg \
  || { echo "ERROR: grub.cfg без fbcon=nodefer (NIDA_ISO_SUFFIX=$NIDA_ISO_SUFFIX)"; exit 1; }
mv -f "$SRC" "$DST"
sha256sum "$DST" | sed "s| /build/dist/| |" | sed "s|^.*/||" >"${DST}.sha256"
# восстановить Debian артефакт, если был
if [ -f "$KEEP" ]; then mv -f "$KEEP" "$SRC"; fi
if [ -f "${KEEP}.sha256" ]; then mv -f "${KEEP}.sha256" "${SRC}.sha256"; fi
ls -lh "$DST" "$SRC" 2>/dev/null || ls -lh "$DST"
' 2>&1 | tee "$LOG_DIR/alpine-40-50-iso.log" || fail "40/50 iso"

log "сборка Alpine ISO завершена"
ls -lh "$PROJECT_ROOT/dist/"*alpine* 2>/dev/null || ls -lh "$PROJECT_ROOT/dist/"*.iso | tail -5
