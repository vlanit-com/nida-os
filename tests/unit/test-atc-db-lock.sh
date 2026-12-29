#!/usr/bin/env bash
# unit: lock каталогов MikoPBX закрывает чтение для others (issue #88).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

LOCK="$ROOT/rootfs/nida-lock-atc-data.sh"
[ -f "$LOCK" ] || { echo "FAIL: нет $LOCK"; exit 1; }

DATA="$TMP/mikopbx"
mkdir -p "$DATA/cf/conf" "$DATA/storage"
printf 'db-bytes' >"$DATA/cf/conf/mikopbx.db"
chmod 755 "$DATA" "$DATA/cf" "$DATA/storage" "$DATA/cf/conf"
chmod 644 "$DATA/cf/conf/mikopbx.db"

NIDA_MIKOPBX_DATA="$DATA" NIDA_WWW_UID="$(id -u)" NIDA_WWW_GID="$(id -g)" \
    sh "$LOCK"

[ "$(stat -c %a "$DATA")" = "700" ] || { echo "FAIL: base $(stat -c %a "$DATA")"; exit 1; }
[ "$(stat -c %a "$DATA/cf")" = "700" ] || { echo "FAIL: cf $(stat -c %a "$DATA/cf")"; exit 1; }
mode="$(stat -c %a "$DATA/cf/conf/mikopbx.db")"
case "$mode" in
    *[2367][0-7]|*[0-7][2367]) echo "FAIL: db mode $mode"; exit 1 ;;
esac

grep -q 'PodmanArgs=--umask=0077' "$ROOT/quadlet/mikopbx.container"
if grep -q '^UMask=' "$ROOT/quadlet/mikopbx.container"; then
    echo "FAIL: Quadlet Podman 5.4 не принимает UMask, mikopbx.service не создаётся"
    exit 1
fi
grep -q 'nida-lock-atc-data' "$ROOT/rootfs/nida-firstboot.sh"
grep -q 'nida-lock-atc-data' "$ROOT/rootfs/alpine/nida-firstboot.sh"
grep -q 'nida-lock-atc-data' "$ROOT/rootfs/nida-atc-password-heal.sh"
grep -q 'atc-db-not-public' "$ROOT/rootfs/lib-checks.sh"
grep -q 'atc-password-not-in-journal' "$ROOT/rootfs/lib-checks.sh"
grep -q 'atc-db-not-public' "$ROOT/rootfs/nida-test-agent.sh"

echo "PASS test-atc-db-lock"
