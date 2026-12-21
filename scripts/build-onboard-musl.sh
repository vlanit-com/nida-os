#!/usr/bin/env bash
# scripts/build-onboard-musl.sh — musl nida-onboard → onboard/bin/nida-onboard-musl.
# Следует той же версии Alpine, что и образ ОС: NIDA_ALPINE_IMAGE
# (по умолчанию alpine:3.25). Debian glibc остаётся
# scripts/build-onboard.sh → onboard/bin/nida-onboard.
# Этот скрипт не кладёт бинарь в ISO/golden и не трогает glibc-артефакт.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CRATE="$PROJECT_ROOT/onboard"
OUT="$PROJECT_ROOT/onboard/bin/nida-onboard-musl"
GLIBC_OUT="$PROJECT_ROOT/onboard/bin/nida-onboard"
TARGET_DIR="$CRATE/target-musl"
ALPINE_IMAGE="${NIDA_ALPINE_IMAGE:-alpine:3.25}"

if [[ "$OUT" == "$GLIBC_OUT" ]]; then
    echo "[onboard-musl] отказ: musl-артефакт совпал с glibc-путём $GLIBC_OUT" >&2
    exit 1
fi

if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
    echo "[onboard-musl] нужен docker" >&2
    exit 1
fi

if [[ "${1:-}" == "test" ]]; then
    MODE=test
else
    MODE=build
fi

mkdir -p "$TARGET_DIR" "$(dirname "$OUT")"

if ! docker image inspect "$ALPINE_IMAGE" >/dev/null 2>&1; then
    echo "[onboard-musl] тяну $ALPINE_IMAGE"
    docker pull "$ALPINE_IMAGE" >/dev/null
fi

ALPINE_RELEASE="$(docker run --rm "$ALPINE_IMAGE" cat /etc/alpine-release | tr -d '\r')"
ALPINE_MM="$(printf '%s\n' "$ALPINE_RELEASE" | awk -F. '{print $1"."$2}')"
echo "[onboard-musl] OS image $ALPINE_IMAGE → Alpine $ALPINE_RELEASE"

# Официальный rust:1.85-alpineX.Y, если тег есть и это та же ветка ОС.
# Иначе distro rust/cargo внутри NIDA_ALPINE_IMAGE: клиент собирается
# на той же версии Alpine, что и образ. На 3.21 distro rust = 1.83,
# crate требует 1.85, поэтому для 3.21 остаётся rust:1.85-alpine3.21.
pick_builder() {
    local tagged="rust:1.85-alpine${ALPINE_MM}"
    if [[ -n "${NIDA_ONBOARD_MUSL_IMAGE:-}" ]]; then
        printf '%s\n' "$NIDA_ONBOARD_MUSL_IMAGE"
        return
    fi
    if docker manifest inspect "$tagged" >/dev/null 2>&1; then
        local tagged_rel
        tagged_rel="$(docker run --rm "$tagged" cat /etc/alpine-release | tr -d '\r')"
        local tagged_mm
        tagged_mm="$(printf '%s\n' "$tagged_rel" | awk -F. '{print $1"."$2}')"
        if [[ "$tagged_mm" == "$ALPINE_MM" ]]; then
            printf '%s\n' "$tagged"
            return
        fi
    fi
    printf '%s\n' "$ALPINE_IMAGE"
}

RUST_IMAGE="$(pick_builder)"
echo "[onboard-musl] builder $RUST_IMAGE ($MODE), verify image $ALPINE_IMAGE"

# rust:*-alpine ships gcc without musl headers; ring needs musl-dev.
# Distro path: apk rust cargo musl-dev gcc; rustc must be >= 1.85.
docker_musl() {
    local prep
    if [[ "$RUST_IMAGE" == "$ALPINE_IMAGE" ]]; then
        prep='apk add --no-cache rust cargo musl-dev gcc >/dev/null
rustc --version
cargo --version
need=1.85.0
have=$(rustc --version | awk "{print \$2}")
awk -v have="$have" -v need="$need" "BEGIN {
  split(have,h,\".\"); split(need,n,\".\");
  for (i=1;i<=3;i++) {
    hv=h[i]+0; nv=n[i]+0;
    if (hv>nv) exit 0;
    if (hv<nv) exit 1;
  }
  exit 0
}" || { echo "[onboard-musl] rustc $have < $need" >&2; exit 1; }'
    else
        prep='apk add --no-cache musl-dev >/dev/null'
    fi
    docker run --rm \
        -v "$CRATE:/crate" \
        -v "$TARGET_DIR:/crate/target-musl" \
        -w /crate \
        -e CARGO_TARGET_DIR=/crate/target-musl \
        "$RUST_IMAGE" \
        sh -c "$prep && $1"
}

# Run binary in the same Alpine OS image used for the ISO.
verify_in_os_image() {
    docker run --rm \
        -v "$OUT:/nida-onboard:ro" \
        "$ALPINE_IMAGE" \
        sh -c 'echo "os=$(cat /etc/alpine-release)"; /nida-onboard >/tmp/out 2>&1 || true; cat /tmp/out; grep -q usage /tmp/out; echo "--- ldd ---"; ldd /nida-onboard || true'
}

if [[ "$MODE" == test ]]; then
    docker_musl 'cargo test'
    exit 0
fi

# Global RUSTFLAGS=+crt-static ломает proc-macro на alpine host.
# Тесты без static; release через rustc flags, чтобы бинарь был static-pie.
docker_musl 'cargo test && cargo rustc --release --bin nida-onboard -- -C target-feature=+crt-static'

install -D -m 0755 "$TARGET_DIR/release/nida-onboard" "$OUT"
echo "[onboard-musl] → $OUT ($(du -h "$OUT" | awk '{print $1}'))"
verify_in_os_image
