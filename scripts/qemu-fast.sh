#!/usr/bin/env bash
# scripts/qemu-fast.sh — локальная пирамида быстрых проверок (см. docs/agent/verification.md).
# CI на PR пока не подключать — обкатка здесь.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="$(sed -n 's/^  version: //p' config/build.yaml | head -1 | tr -d '"')"
ISO="${ISO:-$ROOT/dist/VLANit-PBX-${VERSION}-amd64.iso}"

usage() {
    cat <<EOF
Usage: bash scripts/qemu-fast.sh <level>

  html-smoke  GUI HTML без ISO (часто, правки installer/gui/)
  boot        QEMU: ISO boot + установщик жив (часто)
  ui-walk     QEMU: проход TUI-мастера + скрины (часто)
  install     QEMU: полная установка (реже / перед тегом)

  help        эта справка

Env: ISO=/path/to.iso  (default: dist/VLANit-PBX-${VERSION}-amd64.iso)
EOF
}

need_iso() {
    if [ ! -f "$ISO" ]; then
        echo "Нет ISO: $ISO — сделайте make iso или ISO=..." >&2
        exit 2
    fi
    if [ ! -r "$ISO" ]; then
        echo "ISO не читается: $ISO" >&2
        exit 2
    fi
}

level="${1:-}"
case "$level" in
    html-smoke|html)
        echo "=== qemu-fast: html-smoke ==="
        bash "$ROOT/scripts/shot-gui-html.sh"
        ;;
    boot)
        echo "=== qemu-fast: boot ==="
        need_iso
        ISO="$ISO" bash "$ROOT/scripts/test-qemu.sh" boot
        ;;
    ui-walk|walk)
        echo "=== qemu-fast: ui-walk ==="
        need_iso
        ISO="$ISO" bash "$ROOT/scripts/shot-installer-walk.sh"
        ;;
    install)
        echo "=== qemu-fast: install (долго) ==="
        need_iso
        ISO="$ISO" bash "$ROOT/scripts/test-qemu.sh" install
        ;;
    help|-h|--help|"")
        usage
        [ -n "$level" ] || exit 2
        ;;
    *)
        echo "Неизвестный уровень: $level" >&2
        usage >&2
        exit 2
        ;;
esac
