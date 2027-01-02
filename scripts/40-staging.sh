#!/usr/bin/env bash
# scripts/40-staging.sh — формирование payload и генерация release-manifest.
# Выполняется внутри build-контейнера от root.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build"
STAGING="$BUILD_DIR/iso-staging"
PAYLOAD_SRC="$PROJECT_ROOT/build/payload"
# shellcheck source=scripts/versions-common.sh
source "$PROJECT_ROOT/scripts/versions-common.sh"
nida_versions_load
CFG="$PROJECT_ROOT/config/build.yaml"
DISTRO_NAME="$(nida_cfg "$CFG" distro name)"
INSTALLER_VERSION="$(nida_cfg "$CFG" installer version)"
SCHEMA_VERSION="$(nida_cfg "$CFG" provisioning schema_version)"
DEBIAN_SUITE="$(nida_cfg "$CFG" debian suite)"
# чистим ТОЛЬКО каталоги, которые наполняются на этом шаге и позже.
# staging/live наполняется шагом 30-initramfs — его трогать нельзя
# (иначе в ISO без vmlinuz/initrd/squashfs, найдено сборкой 1.2.9).
# Удалённые из репо файлы (config/defaults.yaml, #21) оседали именно в
# payload — чистка payload достаточна.
rm -rf "$STAGING/payload" "$STAGING/boot"
mkdir -p "$STAGING/payload" "$STAGING/boot/grub"

log() { printf '[staging] %s\n' "$*"; }

log "копирование payload"
cp -a "$PAYLOAD_SRC/golden.tar.zst" "$PAYLOAD_SRC/golden.tar.zst.sha256" "$STAGING/payload/"
cp -a "$PAYLOAD_SRC/$MIKOPBX_PAYLOAD" "$PAYLOAD_SRC/$MIKOPBX_PAYLOAD.sha256" "$STAGING/payload/"

# defaults для установщика
cp -a "$CFG" "$STAGING/payload/build.yaml"

GOLDEN_SHA="$(awk '{print $1}' "$STAGING/payload/golden.tar.zst.sha256")"
MIKOPBX_SHA="$(awk '{print $1}' "$STAGING/payload/$MIKOPBX_PAYLOAD.sha256")"
FACTS="$BUILD_DIR/facts.json"
# Golden, собранный до смены тега, разошёлся бы с payload (Alpine поле не пишет).
GOLDEN_PIN="$(jq -r '.mikopbx_pin // empty' "$FACTS")"
[ -z "$GOLDEN_PIN" ] || [ "$GOLDEN_PIN" = "$MIKOPBX_PIN" ] || {
    echo "[staging] ОШИБКА: golden собран с $GOLDEN_PIN, в config/build.yaml $MIKOPBX_PIN" >&2; exit 1; }
DEBIAN_VERSION="$(jq -r .debian_version "$FACTS")"
KERNEL_VERSION="$(jq -r .kernel_version "$FACTS")"
PODMAN_VERSION="$(jq -r .podman_version "$FACTS")"
BUILD_DATE="$(date -u +%Y-%m-%dT%H:%M:%S+00:00)"

log "release-manifest.yaml"
# iso_sha256 заполняет scripts/50-iso.sh в копии staging.
cat > "$STAGING/payload/release-manifest.yaml" <<EOF
# Release Manifest Nida OS. Создан scripts/40-staging.sh из config/build.yaml.
distro:
  name: $DISTRO_NAME
  version: "$NIDA_VERSION"
  installer_version: "$INSTALLER_VERSION"
  schema_version: $SCHEMA_VERSION
  build_date: "$BUILD_DATE"
debian:
  suite: $DEBIAN_SUITE
  version: "$DEBIAN_VERSION"
  kernel: "$KERNEL_VERSION"
arch: $NIDA_ARCH
podman: "$PODMAN_VERSION"
mikopbx:
  image: $MIKOPBX_IMAGE
  version: "$MIKOPBX_VERSION"
  digest: "$MIKOPBX_DIGEST"
payload:
  golden_tar: "$GOLDEN_SHA"
  mikopbx_tar: "$MIKOPBX_SHA"
  iso_sha256: null
EOF
cat "$STAGING/payload/release-manifest.yaml" > /dev/stderr || true
log "staging сформирован"
