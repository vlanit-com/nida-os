#!/usr/bin/env bash
# scripts/build-onboard-musl.sh — musl nida-onboard → onboard/bin/nida-onboard-musl.
# Alpine-native в контейнере Alpine 3.21. Distro rust/cargo 3.21 = 1.83, crate
# требует rust-version 1.85, поэтому образ rust:1.85-alpine3.21 (тот же pin 3.21).
# Debian glibc остаётся scripts/build-onboard.sh → onboard/bin/nida-onboard.
# Этот скрипт не кладёт бинарь в ISO/golden и не трогает glibc-артефакт.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CRATE="$PROJECT_ROOT/onboard"
OUT="$PROJECT_ROOT/onboard/bin/nida-onboard-musl"
GLIBC_OUT="$PROJECT_ROOT/onboard/bin/nida-onboard"
TARGET_DIR="$CRATE/target-musl"
ALPINE_IMAGE="${NIDA_ALPINE_IMAGE:-alpine:3.21}"
RUST_IMAGE="${NIDA_ONBOARD_MUSL_IMAGE:-rust:1.85-alpine3.21}"

if [[ "$OUT" == "$GLIBC_OUT" ]]; then
    echo "[onboard-musl] отказ: musl-артефакт совпал с glibc-путём $GLIBC_OUT" >&2
    exit 1
fi

case "$ALPINE_IMAGE" in
    alpine:3.21|alpine:3.21.*) ;;
    *)
        echo "[onboard-musl] pin Alpine должен остаться 3.21, сейчас NIDA_ALPINE_IMAGE=$ALPINE_IMAGE" >&2
        exit 1
        ;;
esac

if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
    echo "[onboard-musl] нужен docker и образ $RUST_IMAGE" >&2
    exit 1
fi

if [[ "${1:-}" == "test" ]]; then
    MODE=test
else
    MODE=build
fi

mkdir -p "$TARGET_DIR" "$(dirname "$OUT")"

echo "[onboard-musl] docker $RUST_IMAGE ($MODE), verify image $ALPINE_IMAGE"

# rust:*-alpine ships gcc without musl headers; ring needs musl-dev.
docker_musl() {
    docker run --rm \
        -v "$CRATE:/crate" \
        -v "$TARGET_DIR:/crate/target-musl" \
        -w /crate \
        -e CARGO_TARGET_DIR=/crate/target-musl \
        "$RUST_IMAGE" \
        sh -c "apk add --no-cache musl-dev >/dev/null && $1"
}

if [[ "$MODE" == test ]]; then
    docker_musl 'cargo test'
    exit 0
fi

docker_musl 'cargo test && cargo build --release'

install -D -m 0755 "$TARGET_DIR/release/nida-onboard" "$OUT"
echo "[onboard-musl] → $OUT ($(du -h "$OUT" | awk '{print $1}'))"
