#!/usr/bin/env bash
# scripts/build.sh — оркестратор сборки Nida OS.
# Выполняется ВНУТРИ привилегированного build-контейнера (scripts/Dockerfile.build).
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build"
LOG_DIR="$BUILD_DIR/logs"
mkdir -p "$LOG_DIR"

log()  { printf '[build %s] %s\n' "$(date +%H:%M:%S)" "$*"; }
fail() { printf '[build] ОШИБКА: %s\n' "$*" >&2; exit 1; }

# --- проверка зависимостей внутри контейнера ---
for t in mmdebstrap xorriso mksquashfs grub-mkimage mcopy zstd tar python3; do
    command -v "$t" >/dev/null || fail "в контейнере нет инструмента: $t"
done

# shellcheck source=scripts/versions-common.sh
source "$PROJECT_ROOT/scripts/versions-common.sh"
nida_versions_load
[ -f "$BUILD_DIR/payload/$MIKOPBX_PAYLOAD" ] || \
    fail "нет build/payload/$MIKOPBX_PAYLOAD — выполните scripts/pull-mikopbx.sh на хосте"

# --- верификация payload по манифесту ---
log "проверка SHA256 payload"
( cd "$BUILD_DIR/payload" && sha256sum -c "$MIKOPBX_PAYLOAD.sha256" ) || \
    fail "контрольная сумма $MIKOPBX_PAYLOAD не соответствует манифесту"

log "=== сборка nida-tui (Cursive) ==="
bash "$PROJECT_ROOT/scripts/build-tui.sh" 2>&1 | tee "$LOG_DIR/build-tui.log" || \
    fail "nida-tui: build-tui.sh завершился с ошибкой"
[ -x "$PROJECT_ROOT/installer/bin/nida-tui" ] || \
    fail "nida-tui не собран (нужен cargo в nida-build ≥1.2; см. #61)"

log "=== сборка nida-onboard (Rust) ==="
bash "$PROJECT_ROOT/scripts/build-onboard.sh" 2>&1 | tee "$LOG_DIR/build-onboard.log" || \
    fail "nida-onboard: build-onboard.sh завершился с ошибкой"
[ -x "$PROJECT_ROOT/onboard/bin/nida-onboard" ] || \
    fail "nida-onboard не собран (нужен cargo в nida-build ≥1.2)"

log "=== сборка rust/ (nida-probe, nida-validate, nida-gui, nida-doctor, nida-doctor-scheduled) ==="
bash "$PROJECT_ROOT/scripts/build-rust.sh" 2>&1 | tee "$LOG_DIR/build-rust.log" || \
    fail "rust/: build-rust.sh завершился с ошибкой"
for bin in nida-probe nida-validate nida-gui; do
    [ -x "$PROJECT_ROOT/installer/bin/$bin" ] || \
        fail "$bin не собран (нужен cargo в nida-build ≥1.2)"
done
[ -x "$PROJECT_ROOT/rust/bin/nida-doctor" ] || \
    fail "nida-doctor не собран (нужен cargo в nida-build ≥1.2)"
[ -x "$PROJECT_ROOT/rust/bin/nida-doctor-scheduled" ] || \
    fail "nida-doctor-scheduled не собран (нужен cargo в nida-build ≥1.2)"

STEPS=(10-golden-rootfs 20-live-rootfs 30-initramfs 40-staging 50-iso)
for step in "${STEPS[@]}"; do
    log "=== шаг $step ==="
    bash "$PROJECT_ROOT/scripts/$step.sh" 2>&1 | tee "$LOG_DIR/$step.log" || \
        fail "шаг $step завершился с ошибкой (журнал: build/logs/$step.log)"
done

log "сборка завершена"
ls -la "$PROJECT_ROOT/dist/"
