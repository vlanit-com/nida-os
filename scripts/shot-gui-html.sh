#!/usr/bin/env bash
# scripts/shot-gui-html.sh — скрины HTML-мастера (mock probe, без ISO).
# Выход: build/release-shots/gui-installer/*.png
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${SHOT_OUT:-$PROJECT_ROOT/build/release-shots/gui-installer}"
PORT="${NIDA_GUI_PORT:-8765}"
# shellcheck source=scripts/versions-common.sh
source "$PROJECT_ROOT/scripts/versions-common.sh"
nida_versions_load
WORKDIR="$(mktemp -d)"
trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "$WORKDIR"' EXIT

mkdir -p "$OUT" "$WORKDIR/bin" "$WORKDIR/gui"
cp -a "$PROJECT_ROOT/installer/gui/." "$WORKDIR/gui/"
cp -a "$PROJECT_ROOT/installer/screens.yaml" "$WORKDIR/screens.yaml"
cp -a "$PROJECT_ROOT/installer/portal-url.default" "$WORKDIR/portal-url.default"
cp -a "$PROJECT_ROOT/installer/branding" "$WORKDIR/branding"
cp -a "$PROJECT_ROOT/installer/i18n" "$WORKDIR/i18n"
# mock probe
cat > "$WORKDIR/bin/nida-probe" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
hardware)
  printf '%s\n' '{"cpu":"Intel(R) Core(TM) i5-10400 CPU @ 2.90GHz","cores":6,"ram_mb":8192,"boot_mode":"UEFI","interfaces":["enp1s0","enp2s0"],"warnings":"","tpm_present":true,"tpm_version":"2","tpm_usable":true,"tpm_reason":"TPM 2.0 available","tpm_device":"/dev/tpmrm0"}'
  ;;
disks)
  printf '%s\n' '{"warn_disk_gb":64,"disks":[{"dev":"/dev/sda","size_bytes":512110190592,"size_gib":476.9,"tran":"sata","model":"Samsung SSD 870"},{"dev":"/dev/sdb","size_bytes":512110190592,"size_gib":476.9,"tran":"sata","model":"Samsung SSD 870"}]}'
  ;;
ifaces)
  printf '%s\n' '{"interfaces":[{"name":"enp1s0","mac":"52:54:00:12:34:56"},{"name":"enp2s0","mac":"52:54:00:65:43:21"}]}'
  ;;
version)
  printf '%s\n' '{"version":"@NIDA_VERSION@"}'
  ;;
*) echo "usage: $0 hardware|disks|ifaces|version" >&2; exit 2 ;;
esac
EOF
sed -i "s/@NIDA_VERSION@/$NIDA_VERSION/" "$WORKDIR/bin/nida-probe"
chmod +x "$WORKDIR/bin/nida-probe"

# finish/progress fixtures for late screens
mkdir -p /run/nida 2>/dev/null || mkdir -p "$WORKDIR/run"
RUNDIR="${NIDA_RUN_DIR:-/run/nida}"
if [ ! -w "$(dirname "$RUNDIR")" ] 2>/dev/null; then
  RUNDIR="$WORKDIR/run"
fi
mkdir -p "$RUNDIR"
# server hardcodes /run/nida — use sudo or patch via bind. Prefer env override.
# Temporary: symlink if possible, else patch copy of server for shot.
if [ "$RUNDIR" != "/run/nida" ]; then
  sed -i "s|/run/nida|$RUNDIR|g" "$WORKDIR/gui/server.py"
fi

export INSTALLER_DIR="$WORKDIR"
export NIDA_GUI_STATIC="$WORKDIR/gui/static"
export NIDA_GUI_PORT="$PORT"
export NIDA_GUI_MODE=collect

python3 "$WORKDIR/gui/server.py" &
SRV=$!
for _ in $(seq 1 50); do
  python3 -c "import socket;s=socket.socket();s.settimeout(0.2);s.connect(('127.0.0.1',$PORT))" 2>/dev/null && break
  sleep 0.1
done

python3 - "$PORT" "$OUT" <<'PY'
import json, sys, time, urllib.parse, urllib.request
from pathlib import Path

port = int(sys.argv[1])
out = Path(sys.argv[2])
base = f"http://127.0.0.1:{port}"

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    print("need: pip install playwright && playwright install chromium", file=sys.stderr)
    sys.exit(2)

def get(path="/"):
    with urllib.request.urlopen(base + path) as r:
        return r.read()

def post(form: dict):
    data = urllib.parse.urlencode(form, doseq=True).encode()
    req = urllib.request.Request(base + "/", data=data, method="POST")
    with urllib.request.urlopen(req) as r:
        return r.read()

shots = []

with sync_playwright() as p:
    browser = p.chromium.launch(
        channel="chrome",
        args=["--disable-gpu", "--no-sandbox", "--disable-dev-shm-usage"],
    )
    page = browser.new_page(viewport={"width": 1024, "height": 768})
    page.goto(base + "/")
    page.wait_for_load_state("domcontentloaded")
    page.screenshot(path=str(out / "01-language.png"), full_page=True)
    shots.append("01-language.png")

    page.click('button[value="next"]')
    page.wait_for_load_state("networkidle")
    page.screenshot(path=str(out / "02-hardware.png"), full_page=True)
    shots.append("02-hardware.png")

    page.click('button[value="next"]')
    page.wait_for_load_state("networkidle")
    page.screenshot(path=str(out / "03-disk.png"), full_page=True)
    shots.append("03-disk.png")

    # кадр RAID (ещё на экране диска), потом выбрать второй диск и Далее
    page.select_option('select[name="mirror_mode"]', "raid1")
    page.select_option('select[name="mirror_disk"]', "/dev/sdb")
    page.screenshot(path=str(out / "03b-disk-raid.png"), full_page=True)
    shots.append("03b-disk-raid.png")

    page.click('button[value="next"]')
    page.wait_for_load_state("networkidle")
    page.screenshot(path=str(out / "04-network.png"), full_page=True)
    shots.append("04-network.png")

    page.click('button[value="next"]')
    page.wait_for_load_state("networkidle")
    page.wait_for_selector('input[name="admin_pass"]', timeout=10000)
    page.fill('input[name="admin_pass"]', "secret12345")
    page.screenshot(path=str(out / "05-system.png"), full_page=True)
    shots.append("05-system.png")

    page.click('button[value="next"]')
    page.wait_for_load_state("networkidle")
    page.wait_for_selector('select[name="wg"]', timeout=10000)
    page.screenshot(path=str(out / "06-wireguard.png"), full_page=True)
    shots.append("06-wireguard.png")

    page.click('button[value="next"]')
    page.wait_for_load_state("networkidle")
    page.wait_for_selector('select[name="portal_skip"]', timeout=10000)
    page.screenshot(path=str(out / "07-portal.png"), full_page=True)
    shots.append("07-portal.png")

    page.click('button[value="next"]')
    page.wait_for_load_state("networkidle")
    page.screenshot(path=str(out / "08-confirm.png"), full_page=True)
    shots.append("08-confirm.png")

    # не жмём «Начать» — сервер уйдёт в shutdown; progress/finish — отдельно
    browser.close()

print(json.dumps({"shots": shots, "out": str(out)}))
PY

# progress + finish screens (отдельный MODE)
kill "$SRV" 2>/dev/null || true
wait "$SRV" 2>/dev/null || true

printf '%s\n' 'en' > "$RUNDIR/lang"
printf '%s\n' '{"percent":42,"text":"Copying the system · about 4 min left"}' > "$RUNDIR/progress.json"
export NIDA_GUI_MODE=progress
python3 "$WORKDIR/gui/server.py" &
SRV=$!
sleep 0.5
python3 - "$PORT" "$OUT" <<'PY'
from pathlib import Path
import sys
from playwright.sync_api import sync_playwright
port, out = int(sys.argv[1]), Path(sys.argv[2])
with sync_playwright() as p:
    browser = p.chromium.launch(
        channel="chrome",
        args=["--disable-gpu", "--no-sandbox", "--disable-dev-shm-usage"],
    )
    page = browser.new_page(viewport={"width": 1024, "height": 768})
    page.goto(f"http://127.0.0.1:{port}/")
    page.wait_for_load_state("networkidle")
    page.screenshot(path=str(out / "09-progress.png"), full_page=True)
    browser.close()
print("09-progress.png")
PY
kill "$SRV" 2>/dev/null || true
wait "$SRV" 2>/dev/null || true

cat > "$RUNDIR/finish.txt" <<EOF
Nida OS $NIDA_VERSION
Debian: 13
Podman: (included)
MikoPBX: $MIKOPBX_VERSION
Hostname: nida-pbx
IP address: 192.168.1.50
Phone system: starts by itself after the restart
Phone system web page: https://192.168.1.50 (user name: admin)
Mirror: RAID1 is on (/dev/sda + /dev/sdb)

Take out the USB stick and restart the edge.
EOF
export NIDA_GUI_MODE=finish
python3 "$WORKDIR/gui/server.py" &
SRV=$!
sleep 0.5
python3 - "$PORT" "$OUT" <<'PY'
from pathlib import Path
import sys
from playwright.sync_api import sync_playwright
port, out = int(sys.argv[1]), Path(sys.argv[2])
with sync_playwright() as p:
    browser = p.chromium.launch(
        channel="chrome",
        args=["--disable-gpu", "--no-sandbox", "--disable-dev-shm-usage"],
    )
    page = browser.new_page(viewport={"width": 1024, "height": 768})
    page.goto(f"http://127.0.0.1:{port}/")
    page.wait_for_load_state("networkidle")
    page.screenshot(path=str(out / "10-finish.png"), full_page=True)
    browser.close()
print("10-finish.png")
PY

echo "shots → $OUT"
ls -la "$OUT"
