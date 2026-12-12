#!/usr/bin/env bash
# Установить brand kit Nida в rootfs: SVG, PNG логотипы, шрифты (TTF если
# удалось сконвертировать WOFF, иначе только WOFF + fallback DejaVu в CSS).
# Вызов: install-nida-branding.sh <rootfs> [live|golden]
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOTFS="${1:?usage: install-nida-branding.sh <rootfs>}"
MODE="${2:-golden}"

log() { printf '[brand] %s\n' "$*"; }

install -d -m 0755 \
    "$ROOTFS/usr/share/nida/branding" \
    "$ROOTFS/usr/share/nida/fonts" \
    "$ROOTFS/opt/nida/installer/branding/nida" \
    "$ROOTFS/opt/nida/installer/branding/default"

# SVG kit (без сохранения uid хоста — golden проверяет root-владение)
if [ -d "$PROJECT_ROOT/branding/nida" ]; then
    tar -C "$PROJECT_ROOT/branding/nida" --owner=0 --group=0 -cf - . \
        | tar -C "$ROOTFS/usr/share/nida/branding" -xf -
fi
for svg in nida-logo-on-dark.svg; do
    [ -f "$PROJECT_ROOT/branding/$svg" ] && \
        install -o root -g root -m 0644 "$PROJECT_ROOT/branding/$svg" \
            "$ROOTFS/usr/share/nida/branding/$svg"
done

# Профили GUI
if [ -d "$PROJECT_ROOT/installer/branding" ]; then
    tar -C "$PROJECT_ROOT/installer/branding" --owner=0 --group=0 -cf - . \
        | tar -C "$ROOTFS/opt/nida/installer/branding" -xf -
fi

# PNG из SVG (если есть cairosvg в build-среде)
render() {
    local kind="$1" dest="$2" width="${3:-320}"
    python3 "$PROJECT_ROOT/scripts/render-nida-logo.py" "$kind" "$dest" "$width" 2>/dev/null \
        || log "WARN: не удалось сгенерировать $dest"
}
render dark "$ROOTFS/opt/nida/installer/branding/nida/logo.png" 320
render dark "$ROOTFS/opt/nida/installer/branding/default/logo.png" 320
if [ "$MODE" = "live" ]; then
    install -d -m 0755 "$ROOTFS/opt/nida/installer/gui/static"
    render dark "$ROOTFS/opt/nida/installer/gui/static/logo.png" 320
fi
# doctor/update logos (golden)
if [ -d "$ROOTFS/opt/nida/doctor/static" ]; then
    render dark "$ROOTFS/opt/nida/doctor/static/logo.png" 320
fi
if [ -d "$ROOTFS/opt/nida/update/static" ]; then
    render dark "$ROOTFS/opt/nida/update/static/logo.png" 320
fi


# WOFF → TTF (опционально; NetSurf часто не ест WOFF)
python3 - <<PY 2>/dev/null || log "fonts: WOFF as-is / DejaVu fallback"
from pathlib import Path
src = Path("$PROJECT_ROOT/branding/nida/fonts")
dst = Path("$ROOTFS/usr/share/nida/fonts")
dst.mkdir(parents=True, exist_ok=True)
copied = 0
for woff in src.glob("*.woff"):
    target = dst / woff.name
    target.write_bytes(woff.read_bytes())
    copied += 1
    # попытка TTF через fontTools
    try:
        from fontTools.ttLib import TTFont
        ttf_path = dst / (woff.stem + ".ttf")
        font = TTFont(woff)
        font.flavor = None
        font.save(ttf_path)
        print("ttf", ttf_path.name)
    except Exception as e:
        print("skip-ttf", woff.name, e)
print("woff-copied", copied)
PY

# владелец root: иначе 10-golden-rootfs падает на stray uid>999
chown -R root:root \
    "$ROOTFS/usr/share/nida" \
    "$ROOTFS/opt/nida/installer/branding" \
    2>/dev/null || true
[ -d "$ROOTFS/opt/nida/doctor/static" ] && chown -R root:root "$ROOTFS/opt/nida/doctor/static" || true
[ -d "$ROOTFS/opt/nida/update/static" ] && chown -R root:root "$ROOTFS/opt/nida/update/static" || true
[ -d "$ROOTFS/opt/nida/installer/gui/static" ] && chown -R root:root "$ROOTFS/opt/nida/installer/gui/static" || true

log "branding installed ($MODE)"
