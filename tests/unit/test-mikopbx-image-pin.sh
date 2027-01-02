#!/usr/bin/env bash
# unit: mikopbx-image-pin на Debian сверяет Image= с пином на устройстве,
# nida-update обновляет пин, откат возвращает его вместе с quadlet (issue #115).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

R="$TMP/root"
Q="$R/etc/containers/systemd/mikopbx.container"
PIN="$R/etc/nida/mikopbx-image-pin"
mkdir -p "$R/etc/containers/systemd" "$R/etc/nida" "$R/var/log" "$R/opt/nida" "$TMP/bin" "$TMP/pkg"
cp "$ROOT/quadlet/mikopbx.container" "$Q"
sandbox() { sed -E "s#(/etc/|/var/l|/opt/nida/)#$R\1#g" "$1" > "$2"; }
sandbox "$ROOT/snapshots/nida-update" "$TMP/nida-update"
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-doctor.sh"
# shellcheck disable=SC1091
. "$ROOT/rootfs/lib-checks.sh" || exit 1

expect() { local rc=0; NIDA_DOCTOR_ROOT="$R" check_mikopbx-image-pin || rc=$?; [ "$rc" = "$1" ] && ok "$2" || bad "$2: rc=$rc, ждали $1"; }

expect 2 "без файла пина — SKIP"

# Запись пина при сборке golden.
PROJECT_ROOT="$ROOT" ROOTFS="$R" bash -euc "$(grep -E '^(MIKOPBX_PIN=|\[ -n "\$MIKOPBX_PIN"|printf .*MIKOPBX_PIN)' "$ROOT/scripts/10-golden-rootfs.sh")"
want="$(sed -n 's/^  local_name: //p' "$ROOT/config/build.yaml")"
[ -n "$want" ] && [ "$(cat "$PIN" 2>/dev/null)" = "$want" ] \
    && ok "golden записывает пин из config/build.yaml" || bad "golden не записал пин"
expect 0 "свежая установка — OK"

sed -i 's|^Image=.*|Image=localhost/nida/mikopbx:other|' "$Q"
expect 1 "чужой Image= — FAIL"
sed -i '/^Image=/d' "$Q"
expect 1 "нет Image= — FAIL"
cp "$ROOT/quadlet/mikopbx.container" "$Q"

# Настоящий nida-update с заглушками.
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$1"; chmod +x "$1"; }
stub "$TMP/bin/gpgv" 'exit 0'
stub "$TMP/bin/zstd" 'cat "$2"'
stub "$TMP/bin/systemctl" 'exit 0'
stub "$TMP/bin/podman" 'case "$1" in load) cat;; logs) echo "All services are fully loaded welcome";; esac'
stub "$R/opt/nida/nida-snapshot" "cp -a '$R/etc' '$TMP/snap-etc'"
echo 'VERSION_ID=9.9.9' > "$R/etc/os-release"
touch "$R/etc/nida/release.pub"
img=mikopbx-2099.1.1-amd64.tar.zst
echo payload > "$TMP/pkg/$img"
sha="$(sha256sum "$TMP/pkg/$img" | cut -d' ' -f1)"
printf '{"mikopbx_image":"%s","mikopbx_image_sha256":"%s","target_min_version":"1.0"}\n' "$img" "$sha" > "$TMP/pkg/manifest.json"
tar -cf "$TMP/nida-update-test.tar" -C "$TMP/pkg" manifest.json "$img"
touch "$TMP/nida-update-test.tar.asc"

if PATH="$TMP/bin:$PATH" NIDA_ASSUME_YES=1 setsid -w bash "$TMP/nida-update" "$TMP/nida-update-test.tar" </dev/null >"$TMP/upd.log" 2>&1 \
    && grep -q '^Image=localhost/nida/mikopbx:2099.1.1-amd64$' "$Q"; then
    ok "nida-update переключил образ"
else
    bad "nida-update: $(cat "$TMP/upd.log")"
fi
expect 0 "после OTA — OK"

# nida-rollback возвращает весь том @, где лежат и quadlet, и пин.
grep -q '^restore "\$SYS_MNT" "@" ' "$ROOT/snapshots/nida-rollback" \
    && ok "nida-rollback восстанавливает том @" || bad "nida-rollback не восстанавливает @"
rm -rf "${R:?}/etc"; cp -a "$TMP/snap-etc" "$R/etc"
grep -qx "Image=$want" "$Q" && ok "после отката прежний образ" || bad "откат не вернул образ"
expect 0 "после отката — OK"

exit "$fail"
