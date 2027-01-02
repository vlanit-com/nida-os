#!/usr/bin/env bash
# unit: версии Nida OS и MikoPBX заданы только в config/build.yaml (issue #136).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
fails() { ! ( "$@" ) >/dev/null 2>&1; }
eq() { [ "$1" = "$2" ] || { echo "  '$1' != '$2'"; return 1; }; }

# shellcheck source=../../scripts/versions-common.sh
source "$ROOT/scripts/versions-common.sh"
nida_versions_load || { echo "FAIL config/build.yaml"; exit 1; }

# --- поиск захардкоженных версий ---
cat > "$TMP/scan.py" <<'PY'
import os, re, subprocess, sys
root, ver, digest = sys.argv[1:4]
# Записи о конкретном опубликованном релизе: при бампе не меняются.
HISTORICAL = {"compliance/policy.yaml", "scripts/compliance/restore.py", "scripts/compliance/alpine_kit.py"}
v = re.escape(ver)
miko = re.compile(r"(?<![\d.])20[2-9]\d\.\d{1,2}\.\d+")
nida = re.compile(r"Nida[ -]OS[ -]v?\d+\.\d+|(?:VERSION(?:_ID)?|version)[\"']?\s*[=:]\s*[\"']?v?" + v + r"(?![\d.])")
files = subprocess.run(["git", "-C", root, "ls-files", "-co", "--exclude-standard", "-z"],
                       capture_output=True, check=True).stdout.decode().split("\0")
hits = 0
for f in files:
    if not f or f == "config/build.yaml" or f.startswith(("docs/", "openspec/", "tests/")) \
            or f.endswith((".md", ".lock")) or f == "compliance/crate-licenses.json":
        continue
    try:
        text = open(os.path.join(root, f), encoding="utf-8").read()
    except (OSError, UnicodeDecodeError):
        continue
    for n, line in enumerate(text.splitlines(), 1):
        if miko.search(line) or digest in line or (f not in HISTORICAL and nida.search(line)):
            print(f"  {f}:{n}: {line.strip()}")
            hits += 1
sys.exit(1 if hits else 0)
PY
check "нет захардкоженных версий вне config/build.yaml" python3 "$TMP/scan.py" "$ROOT" "$NIDA_VERSION" "$MIKOPBX_DIGEST"
check "тег MikoPBX в config/build.yaml записан один раз" eq "$(grep -c "${MIKOPBX_VERSION//./\\.}" "$ROOT/config/build.yaml")" 1
check "config/release-manifest.yaml не хранится в git" test ! -e "$ROOT/config/release-manifest.yaml"

mkdir "$TMP/scan"
git -C "$TMP/scan" init -q
for sample in 'Image=localhost/nida/mikopbx:2031.2.3-amd64' "d=$MIKOPBX_DIGEST" 'iso=Nida-OS-7.7.7-amd64.iso' "VERSION_ID=\"$NIDA_VERSION\""; do
    echo "$sample" > "$TMP/scan/x.sh"
    check "сканер ловит: $sample" fails python3 "$TMP/scan.py" "$TMP/scan" "$NIDA_VERSION" "$MIKOPBX_DIGEST"
done

# --- шаблоны ---
for f in rootfs/etc-os-release rootfs/alpine/etc-os-release rootfs/etc-motd rootfs/etc-motd.ru; do
    check "$f: подстановка версии" bash -c "source '$ROOT/scripts/versions-common.sh'; nida_versions_load; nida_render '$ROOT/$f' | grep -qF '$NIDA_VERSION'"
done
check "quadlet: подстановка образа" eq "$(nida_render "$ROOT/quadlet/mikopbx.container" | grep '^Image=')" "Image=$MIKOPBX_PIN"
for f in quadlet/mikopbx.container rootfs/etc-os-release; do
    check "golden рендерит $f" grep -q "nida_render \"\$PROJECT_ROOT/$f\"" "$ROOT/scripts/10-golden-rootfs.sh"
done

# --- staging с выдуманными версиями ---
S="$TMP/repo"
DIGEST="sha256:$(printf 'a%.0s' $(seq 64))"
mkdir -p "$S/scripts" "$S/config" "$S/build/payload" "$TMP/bin"
cp "$ROOT/scripts/40-staging.sh" "$ROOT/scripts/versions-common.sh" "$S/scripts/"
cat > "$S/config/build.yaml" <<CFG
distro:
  name: Nida OS
  version: "9.8.7"
  arch: amd64
debian:
  suite: trixie
mikopbx:
  image: mikopbx/mikopbx:2099.1.2-amd64
  digest: "$DIGEST"
installer:
  version: "3.2.1"
provisioning:
  schema_version: 1
CFG
for p in golden.tar.zst mikopbx-2099.1.2-amd64.tar.zst; do
    echo "$p" > "$S/build/payload/$p"
    ( cd "$S/build/payload" && sha256sum "$p" > "$p.sha256" )
done
echo '{}' > "$S/build/facts.json"
printf '#!/bin/sh\ncase "$2" in .mikopbx_pin*) echo "${GOLDEN_PIN:-}";; *) echo 13.9;; esac\n' > "$TMP/bin/jq"; chmod +x "$TMP/bin/jq"
check "40-staging отрабатывает" env PATH="$TMP/bin:$PATH" bash "$S/scripts/40-staging.sh"

INSTALLER_DIR="$ROOT/installer"
# shellcheck source=../../installer/lib/common.sh
source "$INSTALLER_DIR/lib/common.sh"
# shellcheck source=../../installer/lib/deploy.sh
source "$INSTALLER_DIR/lib/deploy.sh"
# shellcheck source=../../installer/lib/install-run.sh
source "$INSTALLER_DIR/lib/install-run.sh"
LOG_FILE="$TMP/install.log"
log() { :; }
die() { echo "$*" >> "$LOG_FILE"; exit 1; }
PAYLOAD="$S/build/iso-staging/payload"
M="$PAYLOAD/release-manifest.yaml"
check "манифест: distro.version" eq "$(yaml_get "$M" distro.version)" 9.8.7
check "манифест: installer_version" eq "$(yaml_get "$M" distro.installer_version)" 3.2.1
check "манифест: debian.version" eq "$(yaml_get "$M" debian.version)" 13.9
check "манифест: mikopbx.version" eq "$(yaml_get "$M" mikopbx.version)" 2099.1.2
check "манифест: mikopbx.digest" eq "$(yaml_get "$M" mikopbx.digest)" "$DIGEST"
check "манифест: место для iso_sha256" grep -q '  iso_sha256: null' "$M"

# --- установщик ---
eval "$(sed -n '/^    verify_payload() {/,/^    }/p' "$INSTALLER_DIR/lib/install-run.sh")"
( set -e; verify_payload ) && ok "verify_payload берёт файл из манифеста" || bad "verify_payload упал"
SYS_MNT="$TMP/sys"
mount_chroot_fs() { :; }
chroot() { echo "$*" > "$TMP/chroot"; }
( set -e; import_mikopbx_image ) || bad "import_mikopbx_image упал"
check "импорт копирует файл из манифеста" test -f "$SYS_MNT/var/lib/nida/payload/mikopbx-2099.1.2-amd64.tar.zst"
check "импорт ставит тег из манифеста" grep -q 'localhost/nida/mikopbx:2099.1.2-amd64' "$TMP/chroot"
# shellcheck disable=SC2034
finish() { ( ip() { echo "3: t0 inet 10.0.0.2/24"; }; NET_IFACE=t0 SYS_HOSTNAME=h PBX_ADMIN_LOGIN=admin; install_finish_text ); }
check "финальный экран: версия MikoPBX" grep -qx 'MikoPBX: 2099.1.2' <<<"$(finish)"

cp "$M" "$TMP/m.good"
sed -i 's|^  image: .*|  image: x:1;id|' "$M"
check "недопустимый тег отклоняется" fails manifest_mikopbx_tag
grep -v 'image:' "$TMP/m.good" > "$M"
check "без mikopbx.image verify_payload падает" fails bash -c "$(declare -f); set -e; verify_payload"
check "без mikopbx.image импорт падает" fails bash -c "$(declare -f); set -e; import_mikopbx_image"
rm "$M"
check "без манифеста финальный экран падает" fails finish

check "staging отвергает golden с другим пином" fails env GOLDEN_PIN=localhost/nida/mikopbx:2099.0.1-amd64 PATH="$TMP/bin:$PATH" bash "$S/scripts/40-staging.sh"

# --- ошибки конфига ---
for key in 'version: "9' image digest; do
    grep -v "  $key" "$S/config/build.yaml" > "$TMP/bad.yaml"
    check "конфиг без ${key%%:*} — ошибка" fails nida_versions_load "$TMP/bad.yaml"
done
sed 's/2099.1.2-amd64/latest/' "$S/config/build.yaml" > "$TMP/bad.yaml"
check "тег latest — ошибка" fails nida_versions_load "$TMP/bad.yaml"

# --- устройство ---
R="$TMP/dev"
mkdir -p "$R/etc/nida" "$R/etc/containers/systemd"
sandbox() { sed -E "s#(/etc/|/var/l|/opt/nida/)#$R\1#g"; }
FB="$(sed -n '/^IMAGE_REF=/,/^fi$/p' "$ROOT/rootfs/nida-firstboot.sh" | sandbox)"
fb() { bash -ec "fb_log() { :; }; $FB; echo \"\$IMAGE_REF\""; }
check "firstboot без пина падает" fails fb
echo localhost/nida/mikopbx:2099.1.2-amd64 > "$R/etc/nida/mikopbx-image-pin"
check "firstboot читает пин" eq "$(fb)" localhost/nida/mikopbx:2099.1.2-amd64

OTA="$(sed -n '/^atc_image() {/,/^USB_MNT=/p' "$ROOT/rootfs/nida-ota-test.sh" | grep -v '^USB_MNT=' | sandbox)"
Q="$R/etc/containers/systemd/mikopbx.container"
reverted() { bash -c "atc_openrc() { return 1; }; ORIG_FILE='$TMP/orig'; $OTA; atc_image_reverted"; }
echo 'Image=localhost/nida/mikopbx:2099.1.2-amd64' > "$Q"
check "ota-test без исходного образа — FAIL" fails reverted
echo localhost/nida/mikopbx:2099.1.2-amd64 > "$TMP/orig"
check "ota-test: откат прошёл" reverted
echo 'Image=localhost/nida/mikopbx:2099.1.2-test1-amd64' > "$Q"
check "ota-test: отката не было — FAIL" fails reverted

for id in mikopbx-image-version mikopbx-image-pin build-versions-rendered; do
    check "тест-агент: $id" grep -q "check \"$id\"" "$ROOT/rootfs/nida-test-agent.sh"
done
exit "$fail"
