#!/usr/bin/env bash
# Round-trip install-config.json → env (контракт UI ↔ stages).
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
# shellcheck disable=SC1091
. "$ROOT/installer/lib/common.sh"
# shellcheck disable=SC1091
. "$ROOT/installer/lib/config-json.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CFG="$TMP/install-config.json"

export TARGET_DISK=/dev/vda MIRROR_DISK="" NET_IFACE=eth0 NET_MODE=dhcp
export NET_ADDR="" NET_GW="" NET_DNS="9.9.9.9"
export SYS_HOSTNAME=test-pbx ADMIN_USER=nida ADMIN_PASS=secret123
export SSH_ENABLED=yes TZ_NAME=Europe/Moscow
export WG_ENABLED=no WG_ADDR=10.66.66.1/24 WG_PORT=51820
export PORTAL_SKIP=yes PORTAL_URL=""
export PBX_NAME=Nida-OS PBX_ADMIN_LOGIN=admin PBX_ADMIN_PASS=""
export KERNEL_ARGS="" SYS_SIZE_PCT_OVERRIDE="" INSTALL_LANG=en

config_json_save "$CFG"
grep -q '"disk": "/dev/vda"' "$CFG"
grep -q '"hostname": "test-pbx"' "$CFG"

# сброс и загрузка
unset TARGET_DISK SYS_HOSTNAME ADMIN_PASS
config_json_load "$CFG"
[ "$TARGET_DISK" = "/dev/vda" ]
[ "$SYS_HOSTNAME" = "test-pbx" ]
[ "$ADMIN_PASS" = "secret123" ]
[ "$NET_IFACE" = "eth0" ]
[ "$PORTAL_SKIP" = "yes" ]

# старый JSON без portal: skip по умолчанию
python3 - "$CFG" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p, encoding="utf-8"))
d.pop("portal", None)
json.dump(d, open(p, "w", encoding="utf-8"))
PY
unset PORTAL_SKIP PORTAL_URL
config_json_load "$CFG"
[ "$PORTAL_SKIP" = "yes" ]

export PORTAL_SKIP=no PORTAL_URL="https://portal.example"
config_json_save "$CFG"
config_json_load "$CFG"
[ "$PORTAL_SKIP" = "no" ]
[ "$PORTAL_URL" = "https://portal.example" ]
[ "$INSTALL_LANG" = "en" ]

export INSTALL_LANG=ru
config_json_save "$CFG"
grep -q '"lang": "ru"' "$CFG"
unset INSTALL_LANG
config_json_load "$CFG"
[ "$INSTALL_LANG" = "ru" ]

# старый JSON без lang → English
python3 - "$CFG" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p, encoding="utf-8"))
d.pop("lang", None)
json.dump(d, open(p, "w", encoding="utf-8"))
PY
unset INSTALL_LANG
config_json_load "$CFG"
[ "$INSTALL_LANG" = "en" ]
echo "PASS test-config-json"
