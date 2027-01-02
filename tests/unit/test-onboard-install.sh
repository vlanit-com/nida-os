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

# Alpine: те же skip/wanted/portal-url, без отказа «не ставится»
mkdir -p "$SYS_MNT/etc"
printf 'ID=alpine\nNIDA_TRACK=alpine\n' > "$SYS_MNT/etc/os-release"
export PORTAL_SKIP=yes PORTAL_URL="https://portal.example"
rm -rf "$SYS_MNT/etc/nida"
log_alpine="$(configure_target_onboard 2>&1)"
[ -f "$SYS_MNT/etc/nida/onboard/skipped" ]
[ ! -f "$SYS_MNT/etc/nida/onboard/wanted" ]
[ "$(cat "$SYS_MNT/etc/nida/onboard/portal-url")" = "https://portal.example" ]
printf '%s\n' "$log_alpine" | grep -vq 'не ставится'

export PORTAL_SKIP=no PORTAL_URL="https://portal.example"
rm -rf "$SYS_MNT/etc/nida"
configure_target_onboard
[ ! -f "$SYS_MNT/etc/nida/onboard/skipped" ]
[ -f "$SYS_MNT/etc/nida/onboard/wanted" ]

# команда в PATH установленной/live системы
grep -q 'ln -sfn /opt/nida/nida-onboard "$ROOTFS/usr/local/sbin/nida-onboard"' \
    "$ROOT/scripts/10-golden-rootfs.sh"
grep -q 'ln -sfn /opt/nida/nida-onboard "$ROOTFS/usr/local/sbin/nida-onboard"' \
    "$ROOT/scripts/20-live-rootfs.sh"
grep -q 'nida-onboard-musl' "$ROOT/scripts/alpine/10-golden-rootfs.sh"
grep -q 'ln -sfn /opt/nida/nida-onboard "$R/usr/local/sbin/nida-onboard"' \
    "$ROOT/scripts/alpine/10-golden-rootfs.sh"
grep -q 'ALPINE_IMAGE:-alpine:3.25' "$ROOT/scripts/alpine/build.sh"
grep -q 'nida-onboard-musl' "$ROOT/scripts/alpine/build.sh"
! grep -q 'Alpine ISO не ставится' "$ROOT/installer/lib/onboard.sh"
! grep -q 'в Alpine ISO нет nida-onboard' "$ROOT/installer/lib/install-run.sh"
! grep -q 'Alpine ISO не ставится' "$ROOT/installer/gui/server.py"
! grep -q 'Alpine ISO не ставится' "$ROOT/installer/nida-installer"
# служба первой загрузки повторяет после сбоя, туннель поднимается после ребута
grep -q 'nida-onboard connect --loop' "$ROOT/rootfs/nida-onboard-connect.service"
grep -q '^Restart=on-failure' "$ROOT/rootfs/nida-onboard-connect.service"
grep -q 'connect --loop' "$ROOT/rootfs/alpine/nida-onboard-connect.openrc"
grep -q 'supervise-daemon' "$ROOT/rootfs/alpine/nida-onboard-connect.openrc"
grep -q '^Restart=on-failure' "$ROOT/rootfs/wg-quick@wg-box.service.d/10-nida.conf"
if grep -q '^After=nida-onboard-bootstrap' "$ROOT/rootfs/wg-quick@wg-box.service.d/10-nida.conf"; then
    echo "FAIL: bootstrap ждёт wg-quick, а wg-quick ждёт bootstrap" >&2; exit 1
fi
grep -q '^TimeoutStartSec=' "$ROOT/rootfs/wg-quick@wg-box.service.d/10-nida.conf"
grep -q 'wg-quick@wg-box.service.d/10-nida.conf' "$ROOT/scripts/10-golden-rootfs.sh"
for s in scripts/10-golden-rootfs.sh scripts/alpine/10-golden-rootfs.sh; do
    grep -q 'usr/share/nida/portal-signing-keys.json' "$ROOT/$s"
    grep -q 'day-2 не проверяет подпись' "$ROOT/$s"
    grep -q 'qrencode' "$ROOT/$s"
done
# публичный ключ портала: плоский JSON {id: base64 от 32 байт}, иначе day-2 отклонит каждый документ
python3 - "$ROOT/config/portal-signing-keys.json" <<'PY'
import base64, json, sys
keys = json.load(open(sys.argv[1], encoding="utf-8"))
assert keys and all(k and len(base64.b64decode(v, validate=True)) == 32 for k, v in keys.items()), "portal-signing-keys.json"
PY
echo "PASS test-onboard-install"
