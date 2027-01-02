#!/usr/bin/env bash
# scripts/build-probe.sh — сборка nida-probe (rust/nida-probe).
#   (без аргумента) glibc → installer/bin/nida-probe: docker nida-rust:1.85
#                   или NIDA_RUST_IMAGE, иначе host cargo (внутри nida-build).
#   musl            static musl → rust/bin/nida-probe-musl (Alpine-трек).
#   dev             debug-сборка host cargo для unit-тестов.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WS="$PROJECT_ROOT/rust"
OUT="$PROJECT_ROOT/installer/bin/nida-probe"
LOCAL_IMAGE="${NIDA_RUST_LOCAL_IMAGE:-nida-rust:1.85}"
RUST_IMAGE="${NIDA_RUST_IMAGE:-rust:1.85-bookworm}"
BUILD='cargo test --locked && cargo build --locked --release'

die() { echo "[probe] $*" >&2; exit 1; }
have_docker() { command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; }
put() {
    install -D -m 0755 "$1" "$2"
    echo "[probe] → $2 ($(du -h "$2" | awk '{print $1}'))"
}
# Отдельный target для docker: root-файлы не мешают host cargo.
in_docker() {
    local image="$1" sub="$2" cmd="$3"
    mkdir -p "$WS/target/$sub"
    docker run --rm -v "$WS:/crate" -w /crate \
        -e CARGO_TARGET_DIR="/crate/target/$sub" "$image" sh -c "$cmd"
}

mkdir -p "$WS/target"
case "${1:-}" in
dev)
    command -v cargo >/dev/null 2>&1 || die "нет cargo: unit-тестам нужен nida-probe"
    ( cd "$WS" && CARGO_TARGET_DIR="$WS/target" cargo build --locked --quiet ) \
        || die "nida-probe не собран"
    install -D -m 0755 "$WS/target/debug/nida-probe" "$OUT"
    ;;
musl)
    have_docker || die "для musl нужен docker"
    t=x86_64-unknown-linux-musl
    in_docker "$RUST_IMAGE" musl "rustup target add $t && $BUILD --target $t"
    put "$WS/target/musl/$t/release/nida-probe" "$WS/bin/nida-probe-musl"
    ;;
"")
    if have_docker; then
        docker image inspect "$LOCAL_IMAGE" >/dev/null 2>&1 \
            || docker build -f "$PROJECT_ROOT/scripts/Dockerfile.rust" -t "$LOCAL_IMAGE" "$PROJECT_ROOT" \
            || true
        for image in "$LOCAL_IMAGE" "$RUST_IMAGE"; do
            echo "[probe] docker $image"
            if in_docker "$image" docker "$BUILD"; then
                put "$WS/target/docker/release/nida-probe" "$OUT"
                exit 0
            fi
        done
        echo "[probe] docker build failed — пробую host cargo" >&2
    fi
    command -v cargo >/dev/null 2>&1 || die "нет docker/cargo"
    echo "[probe] host cargo"
    ( cd "$WS" && CARGO_TARGET_DIR="$WS/target" sh -c "$BUILD" )
    put "$WS/target/release/nida-probe" "$OUT"
    ;;
*)
    die "usage: build-probe.sh [musl|dev]"
    ;;
esac
