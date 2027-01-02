#!/usr/bin/env bash
# scripts/mock-validate.sh <dir> — настоящий nida-validate для GUI с
# поддельным nida-probe (тесты, скриншоты). Диски берутся из ответа
# `<dir>/bin/nida-probe disks`, диски хоста не опрашиваются.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIR="$1"
[ -x "$ROOT/installer/bin/nida-validate" ] || bash "$ROOT/scripts/build-rust.sh" dev
mkdir -p "$DIR/bin"
cp -a "$ROOT/installer/lib" "$DIR/lib"
cp "$ROOT/installer/bin/nida-validate" "$DIR/bin/"
cat >> "$DIR/lib/disk.sh" <<'SH'
list_candidate_disks() {
    "$NIDA_PROBE_BIN" disks | python3 -c 'import json,sys
for d in json.load(sys.stdin)["disks"]: print(d["dev"], d["size_bytes"], "", "", sep="|")'
}
disk_size_bytes() { list_candidate_disks | awk -F'|' -v d="$1" '$1==d{print $2}'; }
disk_is_clean_target() { return 0; }
disk_has_nida() { return 1; }
vg0_pvs() { :; }
SH
