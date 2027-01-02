#!/usr/bin/env bash
# unit: выбор surface + смерть netsurf → fallback (#60) + harden helpers
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=../../installer/lib/netsurf-fb.sh
. "$ROOT/installer/lib/netsurf-fb.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# явный override
got="$(NIDA_FB_SURFACE=ram nida_fb_pick_surface)"
[ "$got" = "ram" ]

# без fb0 и без override → fail
unset NIDA_FB_SURFACE || true
if [ -c /dev/fb0 ]; then
    got="$(nida_fb_pick_surface)"
    # Debian: не linux
    [ "$got" = "sdl" ]
else
    if nida_fb_pick_surface >/dev/null; then
        echo "FAIL: pick без fb0 должен падать" >&2
        exit 1
    fi
fi

# log path helpers (без реального fb)
export NIDA_GUI_LOG_DIR="$TMP/run"
[ "$(nida_fb_log_dir)" = "$TMP/run" ]
[ "$(nida_fb_netsurf_log)" = "$TMP/run/gui-netsurf.log" ]
export NIDA_NETSURF_LOG="$TMP/custom-ns.log"
[ "$(nida_fb_netsurf_log)" = "$TMP/custom-ns.log" ]
unset NIDA_NETSURF_LOG

# prepare_console: не падает; при fb0 выставляет SDL_FBDEV
unset FRAMEBUFFER SDL_FBDEV || true
nida_fb_prepare_console
if [ -c /dev/fb0 ]; then
    [ "${FRAMEBUFFER:-}" = "/dev/fb0" ]
    [ "${SDL_FBDEV:-}" = "/dev/fb0" ]
fi

# wait_done: мёртвый ns → 1 (grace короткий для unit)
export NIDA_NETSURF_GRACE=0.2
donef="$TMP/done"
sleep 30 &
SRV=$!
if nida_fb_wait_done "$SRV" 999999 "$donef"; then
    kill "$SRV" 2>/dev/null || true
    echo "FAIL: wait_done должен вернуть 1 на мёртвом ns" >&2
    exit 1
fi
kill "$SRV" 2>/dev/null || true
wait "$SRV" 2>/dev/null || true

# wait_done: done-файл → 0
sleep 30 &
SRV=$!
sleep 30 &
NS=$!
( sleep 0.05; : >"$donef" ) &
nida_fb_wait_done "$SRV" "$NS" "$donef"
kill "$SRV" 2>/dev/null || true
wait "$SRV" 2>/dev/null || true

# wait_done: сервер записал done-файл и вышел до проверки → 0
nida_fb_wait_done "$SRV" "$NS" "$donef" || {
    kill "$NS" 2>/dev/null || true
    echo "FAIL: wait_done должен принять done-файл вышедшего сервера" >&2
    exit 1
}
# без done-файла смерть сервера → 1
rm -f "$donef"
if nida_fb_wait_done "$SRV" "$NS" "$donef"; then
    kill "$NS" 2>/dev/null || true
    echo "FAIL: wait_done должен вернуть 1 на мёртвом сервере" >&2
    exit 1
fi
kill "$NS" 2>/dev/null || true
wait "$NS" 2>/dev/null || true

echo "PASS test-netsurf-fb"
