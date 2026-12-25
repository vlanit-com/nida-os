# Выбор фронтенда: HTML (netsurf-fb) primary → Cursive TUI → dialog.

ui_gui_available() {
    command -v netsurf-fb >/dev/null 2>&1 || return 1
    [ -f "$INSTALLER_DIR/gui/server.py" ] || return 1
    [ -f "$INSTALLER_DIR/gui/launch-gui.sh" ] || return 1
    # fb0 или sdl-поверхность (QEMU)
    [ -c /dev/fb0 ] && return 0
    # без fb — можно sdl, если явно разрешено
    [ "${NIDA_ALLOW_SDL:-0}" = "1" ] && return 0
    return 1
}

ui_cursive_available() {
    local bin="$INSTALLER_DIR/bin/nida-tui"
    [ -x "$bin" ] || return 1
    return 0
}

# ui_force from cmdline: nida.ui=gui|tui|dialog
# Alpine live: local.d exports NIDA_UI=dialog (cmdline может не задавать).
ui_from_cmdline() {
    local arg
    for arg in $(cat /proc/cmdline 2>/dev/null); do
        case "$arg" in
            nida.ui=*) echo "${arg#nida.ui=}"; return 0 ;;
        esac
    done
    case "${NIDA_UI:-}" in
        gui|tui|dialog) echo "$NIDA_UI"; return 0 ;;
    esac
    echo ""
}

# UI_FRONTEND=gui|tui|dialog — фактический фронт после collect
UI_FRONTEND=""

# ui_collect_config — заполняет /run/nida/install-config.json; 0=ok
# return 2 → вызвать dialog collect
ui_collect_config() {
    local force mode fallback
    force="$(ui_from_cmdline)"
    mkdir -p /run/nida
    rm -f /run/nida/install-config.json /run/nida/gui-done /run/nida/lang
    UI_FRONTEND=""

    mode=""
    case "$force" in
        gui|tui|dialog) mode="$force" ;;
        *)
            if ui_gui_available; then mode=gui
            elif ui_cursive_available; then mode=tui
            else mode=dialog
            fi
            ;;
    esac

    if ui_cursive_available; then
        fallback=tui
    else
        fallback=dialog
    fi
    case "$mode" in
        gui)
            log "UI primary=gui; fallback=$fallback"
            ;;
        tui)
            log "UI primary=tui; fallback=dialog"
            ;;
        dialog)
            log "UI primary=dialog"
            ;;
    esac
    log "UI frontend: $mode"

    case "$mode" in
        gui)
            if bash "$INSTALLER_DIR/gui/launch-gui.sh"; then
                UI_FRONTEND=gui
            else
                if ui_cursive_available; then
                    log "GUI fail → fallback tui"
                    "$INSTALLER_DIR/bin/nida-tui" || return 1
                    UI_FRONTEND=tui
                else
                    log "GUI fail → fallback dialog"
                    return 2
                fi
            fi
            ;;
        tui)
            if ! ui_cursive_available; then
                log "nida-tui is missing, falling back to dialog (#61)"
                return 2
            fi
            "$INSTALLER_DIR/bin/nida-tui" || return 1
            UI_FRONTEND=tui
            ;;
        dialog)
            return 2
            ;;
    esac
    export UI_FRONTEND
    [ -f /run/nida/install-config.json ] || return 1
    return 0
}
