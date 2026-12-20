#!/usr/bin/env bash
# Skip marker on the installed target (installer portal step).
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/installer/lib/common.sh"
# shellcheck disable=SC1091
. "$ROOT/installer/lib/onboard.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export SYS_MNT="$TMP/target"
mkdir -p "$SYS_MNT"

export INSTALLER_DIR="$ROOT/installer"
export PORTAL_SKIP=yes PORTAL_URL="https://portal.example"
configure_target_onboard
[ -f "$SYS_MNT/etc/nida/onboard/skipped" ]
[ ! -f "$SYS_MNT/etc/nida/onboard/wanted" ]
[ "$(cat "$SYS_MNT/etc/nida/onboard/portal-url")" = "https://portal.example" ]

export PORTAL_SKIP=no PORTAL_URL="https://portal.example"
configure_target_onboard
[ ! -f "$SYS_MNT/etc/nida/onboard/skipped" ]
[ -f "$SYS_MNT/etc/nida/onboard/wanted" ]
[ "$(cat "$SYS_MNT/etc/nida/onboard/portal-url")" = "https://portal.example" ]

# пустой URL = дефолт портала
export PORTAL_SKIP=no PORTAL_URL=""
configure_target_onboard
[ "$(cat "$SYS_MNT/etc/nida/onboard/portal-url")" = "https://portal.nida.ae/" ]
[ "$(tr -d '[:space:]' < "$ROOT/installer/portal-url.default")" = "https://portal.nida.ae/" ]
grep -q 'portal_url: "https://portal.nida.ae/"' "$ROOT/config/build.yaml"

# пустой PORTAL_SKIP = skip (как autoinstall без секции)
unset PORTAL_SKIP
configure_target_onboard
[ -f "$SYS_MNT/etc/nida/onboard/skipped" ]

# Alpine ISO без клиента: skip-маркер не пишем
mkdir -p "$SYS_MNT/etc"
printf 'ID=alpine\nNIDA_TRACK=alpine\n' > "$SYS_MNT/etc/os-release"
export PORTAL_SKIP=yes PORTAL_URL="https://portal.example"
rm -rf "$SYS_MNT/etc/nida"
configure_target_onboard
[ ! -e "$SYS_MNT/etc/nida/onboard/skipped" ]

# команда в PATH установленной/live системы
grep -q 'ln -sfn /opt/nida/nida-onboard "$ROOTFS/usr/local/sbin/nida-onboard"' \
    "$ROOT/scripts/10-golden-rootfs.sh"
grep -q 'ln -sfn /opt/nida/nida-onboard "$ROOTFS/usr/local/sbin/nida-onboard"' \
    "$ROOT/scripts/20-live-rootfs.sh"
echo "PASS test-onboard-install"
