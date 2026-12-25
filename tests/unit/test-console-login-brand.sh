#!/usr/bin/env bash
# Скриншот консоли: зелёный логотип и кириллица MOTD, без VGA-коричневого и тофу.
# Плюс исходники баннера: локальный issue без truecolor.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CHK="$ROOT/scripts/check-console-login.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

python3 - "$TMP" <<'PY'
import sys
from pathlib import Path
from PIL import Image

tmp = Path(sys.argv[1])

def blank():
    return Image.new("RGB", (320, 240), (0, 0, 0))

# зелёный логотип
im = blank()
for y in range(20, 90):
    for x in range(10, 180):
        im.putpixel((x, y), (109, 155, 10))
im.save(tmp / "login-green.png")

# коричневый VGA, как сломанная консоль
im = blank()
for y in range(20, 90):
    for x in range(10, 180):
        im.putpixel((x, y), (170, 85, 0))
im.save(tmp / "login-brown.png")

# MOTD с обычными буквами: ширина строки гуляет по сканам
im = blank()
for y in range(150, 210):
    width = 40 + (y * 5) % 37
    for x in range(8, 8 + width):
        im.putpixel((x, y), (170, 170, 170))
im.save(tmp / "motd-ok.png")

# MOTD-тофу: семь строк одной ширины
im = blank()
for y in range(150, 157):
    for x in range(8, 100):
        im.putpixel((x, y), (170, 170, 170))
im.save(tmp / "motd-tofu.png")
PY

python3 "$CHK" "$TMP/login-green.png" --mode login
if python3 "$CHK" "$TMP/login-brown.png" --mode login; then
    echo "FAIL: коричневый логотип должен быть отвергнут" >&2
    exit 1
fi
python3 "$CHK" "$TMP/motd-ok.png" --mode motd
if python3 "$CHK" "$TMP/motd-tofu.png" --mode motd; then
    echo "FAIL: тофу MOTD должен быть отвергнут" >&2
    exit 1
fi

# локальный баннер: ANSI green, не truecolor
python3 - "$ROOT" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1])
for rel in ("rootfs/etc-issue", "rootfs/alpine/etc-issue"):
    raw = (root / rel).read_bytes()
    assert b"\033[1;32m" in raw, rel
    assert b"\033[38;2;" not in raw, rel
for rel in ("rootfs/etc-issue.net", "rootfs/alpine/etc-issue.net"):
    raw = (root / rel).read_bytes()
    assert b"\033[38;2;109;155;10m" in raw, rel
print("issue color sources ok")
PY

grep -q 'etc-issue.net' "$ROOT/scripts/10-golden-rootfs.sh"
grep -q 'etc-issue.net' "$ROOT/scripts/alpine/10-golden-rootfs.sh"
grep -q 'consolefont="UniCyr_8x16.psf.gz"' "$ROOT/scripts/alpine/10-golden-rootfs.sh"
grep -q 'sudoers.d/wheel' "$ROOT/scripts/alpine/10-golden-rootfs.sh"
grep -q 'fbcon=nodefer' "$ROOT/installer/lib/deploy.sh"
grep -q 'PROGRESS_GAUGE_PID' "$ROOT/installer/lib/progress.sh"

# UniCyr_8x16 не содержит U+2014: на консоли Alpine это квадрат.
python3 - "$ROOT" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1])
for rel in (
    "rootfs/alpine/etc-issue",
    "rootfs/alpine/etc-issue.net",
    "rootfs/alpine/etc-motd",
    "rootfs/alpine/nida-test-agent.openrc",
):
    text = (root / rel).read_text(encoding="utf-8")
    assert "\u2014" not in text, rel
for rel, needle in (
    ("installer/lib/install-run.sh", 'Nida Installer, log:'),
    ("installer/lib/disk.sh", "LVM PV takes the rest"),
    ("installer/lib/deploy.sh", "data takes the rest"),
    ("installer/i18n/ru.json", "Порт WireGuard - целое число."),
):
    text = (root / rel).read_text(encoding="utf-8")
    assert needle in text, rel
    assert "\u2014" not in needle
print("alpine console ascii dash ok")
PY

# progress_stage без gauge не должен ругаться на fd 9
# shellcheck disable=SC1091
. "$ROOT/installer/lib/progress.sh"
PROGRESS_GAUGE_PID=""
PROGRESS_START=0
PROGRESS_CUM_EXP=""
PROGRESS_TOTAL_EXP=0
log() { :; }
out="$(progress_stage 8 "Разметка" 2>&1)"
echo "$out" | grep -q "Неправильный дескриптор" && {
    echo "FAIL: progress_stage пишет в закрытый fd 9" >&2
    exit 1
}

echo "PASS test-console-login-brand"
