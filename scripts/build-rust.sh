#!/usr/bin/env bash
# scripts/build-rust.sh — сборка workspace rust/.
#   (без аргумента) glibc → installer/bin/nida-probe,
#                   installer/bin/nida-validate,
#                   installer/bin/nida-gui, rust/bin/nida-doctor,
#                   rust/bin/nida-doctor-scheduled:
#                   docker nida-rust:1.85 или NIDA_RUST_IMAGE,
#                   иначе host cargo (внутри nida-build).
#   musl            static musl → rust/bin/nida-probe-musl,
#                   rust/bin/nida-validate-musl (Alpine-трек).
#   dev             debug-сборка host cargo для unit-тестов.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WS="$PROJECT_ROOT/rust"
LOCAL_IMAGE="${NIDA_RUST_LOCAL_IMAGE:-nida-rust:1.85}"
RUST_IMAGE="${NIDA_RUST_IMAGE:-rust:1.85-bookworm}"
BUILD='cargo test --locked && cargo build --locked --release'

die() { echo "[rust] $*" >&2; exit 1; }
have_docker() { command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; }
put() {
    install -D -m 0755 "$1" "$2"
    echo "[rust] → $2 ($(du -h "$2" | awk '{print $1}'))"
}
# install_all <каталог сборки> [quiet]
install_all() {
    local pair src dst
    for pair in nida-probe:installer/bin/nida-probe nida-validate:installer/bin/nida-validate \
                nida-gui:installer/bin/nida-gui \
                nida-doctor:rust/bin/nida-doctor \
                nida-doctor-scheduled:rust/bin/nida-doctor-scheduled; do
        src="$1/${pair%%:*}" dst="$PROJECT_ROOT/${pair#*:}"
        if [ -n "${2:-}" ]; then install -D -m 0755 "$src" "$dst"; else put "$src" "$dst"; fi
    done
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
    command -v cargo >/dev/null 2>&1 || die "нет cargo: unit-тестам нужны бинари rust/"
    ( cd "$WS" && CARGO_TARGET_DIR="$WS/target" cargo build --locked --quiet ) \
        || die "rust/ не собран"
    install_all "$WS/target/debug" quiet
    ;;
musl)
    have_docker || die "для musl нужен docker"
    t=x86_64-unknown-linux-musl
    in_docker "$RUST_IMAGE" musl "rustup target add $t && cargo test --locked -p nida-probe -p nida-validate && cargo build --locked --release -p nida-probe -p nida-validate --target $t"
    put "$WS/target/musl/$t/release/nida-probe" "$WS/bin/nida-probe-musl"
    put "$WS/target/musl/$t/release/nida-validate" "$WS/bin/nida-validate-musl"
    ;;
"")
    if have_docker; then
        docker image inspect "$LOCAL_IMAGE" >/dev/null 2>&1 \
            || docker build -f "$PROJECT_ROOT/scripts/Dockerfile.rust" -t "$LOCAL_IMAGE" "$PROJECT_ROOT" \
            || true
        for image in "$LOCAL_IMAGE" "$RUST_IMAGE"; do
            echo "[rust] docker $image"
            if in_docker "$image" docker "$BUILD"; then
                install_all "$WS/target/docker/release"
                exit 0
            fi
        done
        echo "[rust] docker build failed — пробую host cargo" >&2
    fi
    command -v cargo >/dev/null 2>&1 || die "нет docker/cargo"
    echo "[rust] host cargo"
    ( cd "$WS" && CARGO_TARGET_DIR="$WS/target" sh -c "$BUILD" )
    install_all "$WS/target/release"
    ;;
*)
    die "usage: build-rust.sh [musl|dev]"
    ;;
esac
