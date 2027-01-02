#!/usr/bin/env bash
# unit: lock каталогов и базы MikoPBX закрывает others, не ломая владельца (issue #88).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

LOCK="$ROOT/rootfs/nida-lock-atc-data.sh"
[ -f "$LOCK" ] || { echo "FAIL: нет $LOCK"; exit 1; }

DATA="$TMP/mikopbx"
mkdir -p "$DATA/cf/conf" "$DATA/storage"
printf 'db-bytes' >"$DATA/cf/conf/mikopbx.db"
printf 'wal-bytes' >"$DATA/cf/conf/mikopbx.db-wal"
printf 'cfg' >"$DATA/cf/conf/other.conf"
chmod 755 "$DATA" "$DATA/cf" "$DATA/storage" "$DATA/cf/conf"
chmod 644 "$DATA/cf/conf/mikopbx.db" "$DATA/cf/conf/mikopbx.db-wal" "$DATA/cf/conf/other.conf"

NIDA_MIKOPBX_DATA="$DATA" sh "$LOCK"

[ "$(stat -c %a "$DATA")" = "700" ] || { echo "FAIL: base $(stat -c %a "$DATA")"; exit 1; }
[ "$(stat -c %a "$DATA/cf")" = "700" ] || { echo "FAIL: cf $(stat -c %a "$DATA/cf")"; exit 1; }
for f in "$DATA/cf/conf/mikopbx.db" "$DATA/cf/conf/mikopbx.db-wal"; do
    mode="$(stat -c %a "$f")"
    case "$mode" in
        *[4567][0-7]|*[0-7][4567]) echo "FAIL: $f mode $mode"; exit 1 ;;
    esac
done
# Чужие для базы файлы не трогаем, владельца не меняем.
[ "$(stat -c %a "$DATA/cf/conf/other.conf")" = "644" ] || { echo "FAIL: lock трогает чужие права файлов"; exit 1; }
! grep -q 'chown' "$LOCK" || { echo "FAIL: lock меняет владельца каталогов MikoPBX"; exit 1; }

! grep -q 'umask=0077' "$ROOT/quadlet/mikopbx.container" || {
    echo "FAIL: umask 0077 делает /var/etc/sentry.conf 0600 root и ломает веб"; exit 1;
}
grep -q 'LogDriver=k8s-file' "$ROOT/quadlet/mikopbx.container"
grep -q 'ID_WWW_USER=1011' "$ROOT/quadlet/mikopbx.container"
! grep -q -- '--umask 0077' "$ROOT/rootfs/alpine/mikopbx.openrc"
grep -q -- '--log-driver k8s-file' "$ROOT/rootfs/alpine/mikopbx.openrc"
grep -q 'ID_WWW_USER=1011' "$ROOT/installer/lib/deploy.sh"
grep -q 'nida-lock-atc-data' "$ROOT/rootfs/nida-firstboot.sh"
grep -q 'nida-lock-atc-data' "$ROOT/rootfs/alpine/nida-firstboot.sh"
grep -q 'nida-lock-atc-data' "$ROOT/rootfs/nida-atc-password-heal.sh"
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-doctor.sh"
groups="$("$NIDA_DOCTOR_BIN" lib groups)"
grep -q 'atc-db-not-public' <<<"$groups"
grep -q 'atc-password-not-in-journal' <<<"$groups"
grep -q 'atc-db-not-public' "$ROOT/rootfs/nida-test-agent.sh"

# После restart mikopbx heal должен пройти заново и снова закрыть базу.
grep -q '^PartOf=mikopbx.service$' "$ROOT/rootfs/nida-atc-password-heal.service" \
    || { echo "FAIL: heal не перезапускается вместе с mikopbx (Debian)"; exit 1; }
grep -q '^SuccessExitStatus=SIGTERM$' "$ROOT/rootfs/nida-atc-password-heal.service" \
    || { echo "FAIL: stop mikopbx во время heal оставляет heal в failed"; exit 1; }
# Alpine: need не поднимает heal после stop + start (nida-backup), поэтому
# heal перезапускает сам mikopbx.
! grep -Eq '^[[:space:]]*need .*mikopbx' "$ROOT/rootfs/alpine/nida-atc-password-heal.openrc" \
    || { echo "FAIL: need mikopbx оставляет heal остановленным после stop/start"; exit 1; }
grep -q 'rc-service --nodeps nida-atc-password-heal --ifstarted restart' "$ROOT/rootfs/alpine/mikopbx.openrc" \
    || { echo "FAIL: heal не перезапускается вместе с mikopbx (Alpine)"; exit 1; }

echo "PASS test-atc-db-lock"
