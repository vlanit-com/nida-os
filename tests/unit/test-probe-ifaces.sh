#!/usr/bin/env bash
# unit: nida-probe ifaces отдаёт найденные интерфейсы (#64)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
PROBE="$ROOT/installer/bin/nida-probe"
export INSTALLER_DIR="$ROOT/installer"

out="$("$PROBE" ifaces)"
echo "$out" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert "interfaces" in d and isinstance(d["interfaces"], list), d
# на обычном Linux есть eth/wlan/en* — если пусто, всё равно валидный JSON
for i in d["interfaces"]:
    assert "name" in i and "mac" in i, i
    assert "@" not in i["name"], i  # суффикс @ifN срезан
print("ifaces_count", len(d["interfaces"]))
'

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/ip" <<'EOF'
#!/bin/sh
printf '1: lo: <UP>\n2: ens3: <UP>\n3: eth0@if7: <UP>\n'
EOF
chmod +x "$WORK/ip"
# stdin закрыт: данные не должны зависеть от него
PATH="$WORK:$PATH" "$PROBE" ifaces </dev/null | python3 -c '
import json,sys
names=[i["name"] for i in json.load(sys.stdin)["interfaces"]]
assert names==["ens3","eth0"], names'

echo "PASS test-probe-ifaces"
