#!/usr/bin/env bash
# scripts/build-onboard.sh — сборка vlanit-onboard (Rust) → onboard/bin/vlanit-onboard.
# Предпочтительно: образ из scripts/Dockerfile.rust (vlanit-rust:1.85) или
# VLANIT_RUST_IMAGE (по умолчанию rust:1.85-bookworm). Fallback: host cargo.
# Нет docker/cargo — ошибка (onboard обязателен для #1345, в отличие от TUI).
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CRATE="$PROJECT_ROOT/onboard"
OUT="$PROJECT_ROOT/onboard/bin/vlanit-onboard"
DOCKERFILE="$PROJECT_ROOT/scripts/Dockerfile.rust"
LOCAL_IMAGE="${VLANIT_RUST_LOCAL_IMAGE:-vlanit-rust:1.85}"
RUST_IMAGE="${VLANIT_RUST_IMAGE:-rust:1.85-bookworm}"

build_local() {
    ( cd "$CRATE" && cargo build --release )
    install -D -m 0755 "$CRATE/target/release/vlanit-onboard" "$OUT"
}

ensure_local_image() {
    if docker image inspect "$LOCAL_IMAGE" >/dev/null 2>&1; then
        return 0
    fi
    echo "[onboard] building $LOCAL_IMAGE from scripts/Dockerfile.rust"
    docker build -f "$DOCKERFILE" -t "$LOCAL_IMAGE" "$PROJECT_ROOT"
}

build_docker() {
    local image="$1"
    docker run --rm \
        -v "$CRATE:/crate" \
        -v "$CRATE/target:/crate/target" \
        -w /crate \
        "$image" \
        cargo build --release
    install -D -m 0755 "$CRATE/target/release/vlanit-onboard" "$OUT"
}

test_docker() {
    local image="$1"
    docker run --rm \
        -v "$CRATE:/crate" \
        -v "$CRATE/target:/crate/target" \
        -w /crate \
        "$image" \
        cargo test
}

mkdir -p "$CRATE/target" "$(dirname "$OUT")"

if [[ "${1:-}" == "test" ]]; then
    MODE=test
else
    MODE=build
fi

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    if ensure_local_image; then
        echo "[onboard] docker $LOCAL_IMAGE ($MODE)"
        if [[ "$MODE" == test ]]; then
            test_docker "$LOCAL_IMAGE"
            exit 0
        fi
        if build_docker "$LOCAL_IMAGE"; then
            echo "[onboard] → $OUT ($(du -h "$OUT" | awk '{print $1}'))"
            exit 0
        fi
        echo "[onboard] $LOCAL_IMAGE failed — пробую $RUST_IMAGE" >&2
    fi
    echo "[onboard] docker $RUST_IMAGE ($MODE)"
    if [[ "$MODE" == test ]]; then
        test_docker "$RUST_IMAGE" && exit 0
    elif build_docker "$RUST_IMAGE"; then
        echo "[onboard] → $OUT ($(du -h "$OUT" | awk '{print $1}'))"
        exit 0
    fi
    echo "[onboard] docker build failed — пробую host cargo" >&2
fi

if command -v cargo >/dev/null 2>&1; then
    echo "[onboard] host cargo ($MODE)"
    if [[ "$MODE" == test ]]; then
        ( cd "$CRATE" && cargo test )
        exit 0
    fi
    build_local
    echo "[onboard] → $OUT ($(du -h "$OUT" | awk '{print $1}'))"
    exit 0
fi

echo "[onboard] нет docker/cargo — нужен scripts/Dockerfile.rust или Rust на хосте" >&2
exit 1
