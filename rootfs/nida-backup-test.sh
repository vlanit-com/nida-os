#!/usr/bin/env bash
# nida-backup-test — сценарий Т9 (бэкап на USB и восстановление). Только при NIDA_TEST=backup.
set -u
out() { echo "NIDA_BAK: $*" > /dev/ttyS0 2>/dev/null || true; echo "NIDA_BAK: $*"; }
pass=0; fail=0
ok()  { out "PASS $1"; pass=$((pass+1)); }
bad() { out "FAIL $1"; fail=$((fail+1)); }
atc_openrc() { [ -d /etc/runlevels ] || grep -q '^ID=alpine' /etc/os-release 2>/dev/null; }
atc_active() {
    if atc_openrc; then rc-service mikopbx status >/dev/null 2>&1
    else systemctl is-active --quiet mikopbx.service
    fi
}
atc_do() {
    if atc_openrc; then rc-service mikopbx "$1"
    else systemctl "$1" mikopbx.service
    fi
}

USB_MNT=/mnt/nida-usb
# Не на data-томе: иначе фазы теста путаются с содержимым бэкапа.
PHASE_FILE=/.snapshots/.nida-bak-phase

if ! mountpoint -q "$USB_MNT"; then
    mkdir -p "$USB_MNT"
    for dev in /dev/sda /dev/sdb /dev/sda1 /dev/sdb1; do
        [ -b "$dev" ] || continue
        mount "$dev" "$USB_MNT" 2>/dev/null && break
    done
fi
mountpoint -q "$USB_MNT" || { bad "usb-mount"; out "RESULT FAIL"; exit 1; }

# Дождаться АТС и томов данных: иначе nida-backup на раннем multi-user
# молча падал (du/pipefail) → FAIL backup-created за <1с.
ready=0
for _ in $(seq 1 90); do
    if atc_active \
       && [ -d /var/spool/mikopbx/storage ] && [ -d /var/spool/mikopbx/cf ]; then
        ready=1; break
    fi
    sleep 2
done
[ "$ready" -eq 1 ] || out "WARN mikopbx-not-ready-after-180s"

PHASE="$(cat "$PHASE_FILE" 2>/dev/null || echo 1)"

case "$PHASE" in
    1)
        echo "marker-original-$(date +%s)" > /var/spool/mikopbx/storage/.nida-bak-marker
        MARKER_ORIG="$(cat /var/spool/mikopbx/storage/.nida-bak-marker)"
        echo "$MARKER_ORIG" > /root/.nida-bak-expected
        if nida-backup "$USB_MNT" >/tmp/nida-bak.log 2>&1; then
            ok "backup-created"
        else
            # диагностика: причина отказа бэкапа — в его собственном журнале
            while read -r ll; do out "  bak-log: $ll"; done < <(tail -6 /tmp/nida-bak.log 2>/dev/null)
            bad "backup-created"
            cat /tmp/nida-bak.log | while read -r l; do out "  $l"; done
        fi
        ls -d "$USB_MNT"/nida-backup-*/data.tar.zst >/dev/null 2>&1 && ok "backup-files" || bad "backup-files"
        atc_active && ok "mikopbx-active-after-backup" \
            || bad "mikopbx-active-after-backup"
        echo "marker-MODIFIED" > /var/spool/mikopbx/storage/.nida-bak-marker
        echo 2 > "$PHASE_FILE"; sync
        # восстановление данных из бэкапа (вручную, по инструкции troubleshooting)
        atc_do stop 2>/dev/null || true
        BAKDIR="$(ls -d "$USB_MNT"/nida-backup-* | head -1)"
        out "  backup-dir: $BAKDIR"
        out "  marker-in-archive: $(tar -tf "$BAKDIR/data.tar.zst" 2>/dev/null | grep -c 'nida-bak-marker')"
        tar -C / --zstd -xf "$BAKDIR/data.tar.zst" 2>/tmp/nida-restore.err || { bad "restore-extract"; head -5 /tmp/nida-restore.err | while read -r l; do out "  $l"; done; }
        RESTORED="$(cat /var/spool/mikopbx/storage/.nida-bak-marker 2>/dev/null)"
        EXPECTED="$(cat /root/.nida-bak-expected)"
        out "  restored='$RESTORED' expected='$EXPECTED'"
        [ "$RESTORED" = "$EXPECTED" ] && ok "data-restored" || bad "data-restored"
        atc_do start
        echo 3 > "$PHASE_FILE"; sync; sleep 3; reboot -f
        ;;
    *)
        sleep 90
        RESTORED="$(cat /var/spool/mikopbx/storage/.nida-bak-marker 2>/dev/null)"
        EXPECTED="$(cat /root/.nida-bak-expected 2>/dev/null)"
        out "  final: restored='$RESTORED' expected='$EXPECTED'"
        [ "$RESTORED" = "$EXPECTED" ] && ok "data-persisted" || bad "data-persisted"
        atc_active && ok "mikopbx-active-final" || bad "mikopbx-active-final"
        if [ "$fail" -eq 0 ]; then
            out "BACKUP_TEST_PASS ($pass checks)"
        else
            out "BACKUP_TEST_FAIL ($fail из $((pass+fail)))"
        fi
        ;;
esac
