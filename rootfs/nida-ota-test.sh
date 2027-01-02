#!/usr/bin/env bash
# nida-ota-test — сценарий Т8 (обновление и откат). Только при NIDA_TEST=ota.
set -u
out() { echo "NIDA_OTA: $*" > /dev/ttyS0 2>/dev/null || true; echo "NIDA_OTA: $*"; }
pass=0
ok()  { out "PASS $1"; pass=$((pass+1)); }
# Не на @ / data: rollback откатывает эти тома и сбрасывал бы фазу.
PHASE_FILE=/.snapshots/.nida-ota-phase
ORIG_FILE=/.snapshots/.nida-ota-orig
# Ошибки ранних фаз должны дожить до итога после reboot.
FAIL_FILE=/.snapshots/.nida-ota-fail
fail=$(cat "$FAIL_FILE" 2>/dev/null || echo 0)
bad() { out "FAIL $1"; fail=$((fail+1)); echo "$fail" > "$FAIL_FILE"; sync; }
upd_log() { while read -r ll; do out "  upd-log: $ll"; done < <(tail -20 /tmp/nida-update.log 2>/dev/null); }
atc_openrc() { [ -d /etc/runlevels ] || grep -q '^ID=alpine' /etc/os-release 2>/dev/null; }
atc_active() {
    if atc_openrc; then rc-service mikopbx status >/dev/null 2>&1
    else systemctl is-active --quiet mikopbx.service
    fi
}
atc_image_has() {
    if atc_openrc; then grep -q "$1" /etc/conf.d/mikopbx 2>/dev/null
    else grep -q "$1" /etc/containers/systemd/mikopbx.container
    fi
}
atc_image() {
    if atc_openrc; then sed -n 's/^IMAGE_REF=//p' /etc/conf.d/mikopbx 2>/dev/null | head -1
    else sed -n 's/^Image=//p' /etc/containers/systemd/mikopbx.container 2>/dev/null | head -1
    fi
}
atc_image_reverted() {
    local orig
    orig="$(cat "$ORIG_FILE" 2>/dev/null)"
    [ -n "$orig" ] && [ "$(atc_image)" = "$orig" ]
}

USB_MNT=/mnt/nida-usb

# --- подготовка USB (идемпотентно) ---
if ! mountpoint -q "$USB_MNT"; then
    mkdir -p "$USB_MNT"
    for dev in /dev/sda /dev/sdb /dev/sda1 /dev/sdb1; do
        [ -b "$dev" ] || continue
        mount "$dev" "$USB_MNT" 2>/dev/null && break
    done
fi
mountpoint -q "$USB_MNT" || { bad "usb-mount"; out "RESULT FAIL"; exit 1; }
PKG="$(ls "$USB_MNT"/nida-update-*.tar 2>/dev/null | head -1)"
[ -n "$PKG" ] || { bad "package-not-found"; out "RESULT FAIL"; exit 1; }

PHASE="$(cat "$PHASE_FILE" 2>/dev/null || echo 1)"

case "$PHASE" in
    1)
        # негатив: испорченный пакет отклонён
        cp "$PKG" /tmp/bad.tar; printf 'X' | dd of=/tmp/bad.tar bs=1 seek=100000 conv=notrunc 2>/dev/null
        cp "$PKG.asc" /tmp/bad.tar.asc 2>/dev/null || cp "${PKG}.asc" /tmp/bad.tar.asc
        if NIDA_ASSUME_YES=1 nida-update /tmp/bad.tar >/tmp/nida-update.log 2>&1; then
            bad "corrupt-package-accepted"
            upd_log
        else
            ok "corrupt-package-rejected"
        fi
        # исходный образ для сверки после отката
        atc_image > "$ORIG_FILE"
        [ -s "$ORIG_FILE" ] || { bad "original-image"; out "RESULT FAIL"; exit 1; }
        # позитив: обновление применено
        if NIDA_ASSUME_YES=1 nida-update "$PKG" >/tmp/nida-update.log 2>&1; then
            ok "update-applied"
        else
            bad "update-applied"
            upd_log
        fi
        atc_image_has 'test1' \
            && ok "quadlet-new-tag" || bad "quadlet-new-tag"
        atc_active && ok "mikopbx-active-after-update" \
            || bad "mikopbx-active-after-update"
        /opt/nida/nida-snapshot list 2>/dev/null | grep -q pre-update \
            && ok "pre-update-snapshot" || bad "pre-update-snapshot"
        echo 2 > "$PHASE_FILE"; sync; sleep 2; reboot -f
        ;;
    2)
        # откат, затем reboot для проверки чистого состояния
        out "PHASE2: откат"
        # имя снапшота корня: …-pre-update-@ (не …-@var_log)
        SNAP="$(ls /.snapshots/ 2>/dev/null | grep -- '-pre-update-@$' | head -1 | sed 's/-@$//')"
        echo 3 > "$PHASE_FILE"; sync
        if [ -n "$SNAP" ] && NIDA_ASSUME_YES=1 nida-rollback "$SNAP" >/tmp/nida-rollback.log 2>&1; then
            ok "rollback-executed"
        else
            bad "rollback-executed"
            [ -n "$SNAP" ] || out "  rollback: нет снапшота *-pre-update-@"
            while read -r ll; do out "  rb-log: $ll"; done < <(tail -8 /tmp/nida-rollback.log 2>/dev/null)
        fi
        # nida-rollback сам перезагружает при успехе; иначе reboot здесь
        sleep 5; reboot -f
        ;;
    *)
        # фаза 3: после отката — проверка возврата версии
        sleep 90   # дать контейнеру подняться
        if atc_image_reverted; then
            ok "version-reverted"
        else
            bad "version-reverted"
        fi
        atc_active && ok "mikopbx-active-after-rollback" \
            || bad "mikopbx-active-after-rollback"
        if [ "$fail" -eq 0 ]; then
            out "OTA_TEST_PASS ($pass checks)"
        else
            out "OTA_TEST_FAIL ($fail из $((pass+fail)))"
        fi
        ;;
esac
