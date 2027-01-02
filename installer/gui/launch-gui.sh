#!/usr/bin/env bash
# Запуск HTML-UI: HTTP + netsurf-fb. Конфиг → /run/nida/install-config.json.
# Primary UI; при fail — ui-select уходит в TUI/dialog.
set -Eeuo pipefail

INSTALLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/netsurf-fb.sh
. "$INSTALLER_DIR/lib/netsurf-fb.sh"
export INSTALLER_DIR
export NIDA_GUI_STATIC="$INSTALLER_DIR/gui/static"
export NIDA_GUI_PORT="${NIDA_GUI_PORT:-8765}"
export NIDA_GUI_MODE="${NIDA_GUI_MODE:-collect}"
RUN_DIR="${NIDA_RUN_DIR:-/run/nida}"
export NIDA_GUI_LOG_DIR="$RUN_DIR"
mkdir -p "$RUN_DIR" "$NIDA_GUI_STATIC"

# логотип PNG: профиль branding → dark wordmark (если есть cairosvg)
if [ ! -f "$NIDA_GUI_STATIC/logo.png" ]; then
    for cand in \
        "/opt/nida/installer/branding/${NIDA_BRANDING:-${VLANIT_BRANDING:-nida}}/logo.png" \
        /opt/nida/installer/branding/nida/logo.png \
        /usr/share/nida/branding/logo/nida-wordmark-on-dark.svg \
        /usr/share/nida/branding/nida-wordmark-on-dark.svg \
        /usr/share/nida/branding/nida-logo-on-dark.svg; do

        if [ -f "$cand" ]; then
            case "$cand" in
                *.png) cp -f "$cand" "$NIDA_GUI_STATIC/logo.png"; break ;;
                *.svg)
                    python3 - <<PY 2>/dev/null || true
import os
from pathlib import Path
src = Path("$cand")
dst = Path(os.environ["NIDA_GUI_STATIC"]) / "logo.png"
try:
    import cairosvg
    cairosvg.svg2png(url=str(src), write_to=str(dst), output_width=320)
except Exception:
    pass
PY
                    [ -f "$NIDA_GUI_STATIC/logo.png" ] && break
                    ;;
            esac
        fi
    done
fi
export NIDA_BRANDING="${NIDA_BRANDING:-${VLANIT_BRANDING:-nida}}"

SURFACE="$(nida_fb_pick_surface)" || {
    echo "nida-gui: no /dev/fb0 and no NIDA_FB_SURFACE, falling back to TUI/dialog" >&2
    exit 1
}

rm -f "$RUN_DIR/gui-done"
"$INSTALLER_DIR/bin/nida-gui" &
SRV_PID=$!
NS_PID=""
cleanup() {
    kill "$NS_PID" 2>/dev/null || true
    kill "$SRV_PID" 2>/dev/null || true
}
trap cleanup EXIT

# ждём порт
for _ in $(seq 1 50); do
    kill -0 "$SRV_PID" 2>/dev/null || { echo "nida-gui: server did not start" >&2; exit 1; }
    if (exec 3<>"/dev/tcp/127.0.0.1/$NIDA_GUI_PORT") 2>/dev/null; then
        break
    fi
    sleep 0.1
done

URL="http://127.0.0.1:${NIDA_GUI_PORT}/"
if ! nida_fb_serve_browser "$URL" "$SURFACE" "$SRV_PID" "$RUN_DIR/gui-done"; then
    echo "nida-gui: netsurf-fb ($SURFACE) did not start or stopped, falling back" >&2
    exit 1
fi
NS_PID="${NIDA_FB_LAST_NS_PID:-}"

kill "$NS_PID" 2>/dev/null || true
wait "$NS_PID" 2>/dev/null || true
kill "$SRV_PID" 2>/dev/null || true
wait "$SRV_PID" 2>/dev/null || true
trap - EXIT

[ -f "$RUN_DIR/install-config.json" ] || exit 1
exit 0
