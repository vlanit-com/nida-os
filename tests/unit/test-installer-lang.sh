#!/usr/bin/env bash
# Язык установщика: дефолт English, выбор ru, screens.yaml, JSON lang.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/installer/lib/lang.sh"

fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

[ "$(nida_lang_normalize "")" = en ] && ok "empty → en" || bad "empty normalize"
[ "$(nida_lang_normalize ru_RU.UTF-8)" = ru ] && ok "ru_RU → ru" || bad "ru_RU"
[ "$(nida_locale_for en)" = en_US.UTF-8 ] && ok "locale en" || bad "locale en"
[ "$(nida_locale_for ru)" = ru_RU.UTF-8 ] && ok "locale ru" || bad "locale ru"

python3 - "$ROOT/installer/i18n/en.json" "$ROOT/installer/i18n/ru.json" <<'PY'
import json, sys
en = json.load(open(sys.argv[1], encoding="utf-8"))
ru = json.load(open(sys.argv[2], encoding="utf-8"))
missing = sorted(set(en) - set(ru) | set(ru) - set(en))
if missing:
    raise SystemExit("i18n key mismatch: " + ",".join(missing[:20]))
print("i18n keys", len(en))
PY
ok "i18n catalogs share keys"

python3 - "$ROOT/installer/screens.yaml" <<'PY'
import sys, yaml
screens = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["screens"]
ids = [s["id"] for s in screens if s.get("enabled", True) and s.get("phase") == "collect"]
assert ids[0] == "lang", ids
assert ids[1] == "hardware", ids
print("first collect", ids[0])
PY
ok "screens.yaml starts with lang"

# GUI: первый экран English, выбор ru → оборудование на русском
TMP="$(mktemp -d)"
PORT=18765
cleanup() { kill "$SRV" 2>/dev/null || true; rm -rf "$TMP"; }
trap cleanup EXIT
mkdir -p "$TMP/bin" "$TMP/run"
cp -a "$ROOT/installer/gui" "$TMP/gui"
cp -a "$ROOT/installer/screens.yaml" "$TMP/screens.yaml"
cp -a "$ROOT/installer/portal-url.default" "$TMP/portal-url.default"
cp -a "$ROOT/installer/branding" "$TMP/branding"
cp -a "$ROOT/installer/i18n" "$TMP/i18n"
cat > "$TMP/bin/nida-probe" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
hardware) printf '%s\n' '{"cpu":"test","cores":2,"ram_mb":4096,"boot_mode":"UEFI","interfaces":["eth0"],"warnings":"","tpm_present":true,"tpm_usable":true,"tpm_reason":"TPM 2.0 available"}' ;;
disks) printf '%s\n' '{"warn_disk_gb":64,"disks":[{"dev":"/dev/sda","size_bytes":512110190592,"size_gib":476.9,"tran":"sata","model":"Test"}]}' ;;
ifaces) printf '%s\n' '{"interfaces":[{"name":"eth0","mac":"00:11:22:33:44:55"}]}' ;;
*) echo '{}' ;;
esac
EOF
chmod +x "$TMP/bin/nida-probe"
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
bash "$ROOT/scripts/mock-validate.sh" "$TMP"
# server uses INSTALLER_DIR/bin/nida-probe
export INSTALLER_DIR="$TMP"
export NIDA_GUI_STATIC="$TMP/gui/static"
export NIDA_GUI_PORT="$PORT"
export NIDA_GUI_MODE=collect
export NIDA_RUN_DIR="$TMP/run"
python3 "$TMP/gui/server.py" >/tmp/nida-lang-gui.log 2>&1 &
SRV=$!
for _ in $(seq 1 50); do
  python3 -c "import socket;s=socket.socket();s.settimeout(0.2);s.connect(('127.0.0.1',$PORT))" 2>/dev/null && break
  sleep 0.1
done

html="$(python3 -c "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:$PORT/').read().decode())")"
echo "$html" | grep -q 'Language / Язык' && ok "first screen bilingual title" || bad "first screen title"
echo "$html" | grep -q 'name="lang" value="en" checked' && ok "English selected by default" || bad "English default"
echo "$html" | grep -q 'name="lang" value="ru"' && ok "Russian item visible" || bad "Russian item missing"
echo "$html" | grep -q 'Русский' && ok "Russian label visible" || bad "Russian label missing"
echo "$html" | grep -q 'Choose the language' && ok "English prompt" || bad "English prompt"
echo "$html" | grep -q 'Hardware check' && bad "hardware leaked on first screen" || ok "hardware not first"

python3 - "$PORT" <<'PY'
import urllib.parse, urllib.request, sys
port = sys.argv[1]
data = urllib.parse.urlencode({"screen": "lang", "lang": "en", "action": "next"}).encode()
req = urllib.request.Request(f"http://127.0.0.1:{port}/", data=data, method="POST")
html = urllib.request.urlopen(req).read().decode()
assert "Hardware check" in html, html[:400]
assert "Processor:" in html, html[:400]
print("en hardware ok")
PY
ok "English after default language"
[ "$(tr -d '[:space:]' < "$TMP/run/lang")" = en ] && ok "lang file en" || bad "lang file en"

python3 - "$PORT" <<'PY'
import urllib.parse, urllib.request, sys
port = sys.argv[1]
data = urllib.parse.urlencode({"screen": "lang", "lang": "ru", "action": "next"}).encode()
req = urllib.request.Request(f"http://127.0.0.1:{port}/", data=data, method="POST")
html = urllib.request.urlopen(req).read().decode()
assert "Проверка оборудования" in html, html[:400]
assert "Процессор:" in html, html[:400]
print("ru hardware ok")
PY
ok "Russian after language choice"
[ "$(tr -d '[:space:]' < "$TMP/run/lang")" = ru ] && ok "lang file ru" || bad "lang file"

# dialog (Alpine live UI): первый шаг — язык, дефолт English
grep -q 'dlg.lang_title' "$ROOT/installer/nida-installer" \
  && ok "dialog lang screen" || bad "dialog lang screen missing"
grep -q 'default_item=1' "$ROOT/installer/nida-installer" \
  && ok "dialog default English item" || bad "dialog default item"
grep -q 'config_json_save /run/nida/install-config.json' "$ROOT/installer/nida-installer" \
  && ok "dialog/autoinstall persist json" || bad "json persist missing"

python3 - "$ROOT/installer/i18n/en.json" <<'PY'
import json, sys
en = json.load(open(sys.argv[1], encoding="utf-8"))
assert en["dlg.lang_title"] == "Language / Язык"
assert "Choose the language" in en["dlg.lang_prompt"]
assert en["dlg.hw_title"].startswith("Step 2")
print("dialog i18n language strings ok")
PY
ok "dialog i18n English first screen"

# Alpine live: C.UTF-8 для ncurses, UI всё равно по lang
grep -q 'export LANG=C.UTF-8' "$ROOT/scripts/alpine/20-live-rootfs.sh" \
  && ok "Alpine live LANG=C.UTF-8" || bad "Alpine live locale"
grep -q 'installer/i18n/en.json' "$ROOT/scripts/alpine/20-live-rootfs.sh" \
  && ok "Alpine live copies i18n" || bad "Alpine live i18n guard"
grep -q 'tpm_confirm_line' "$ROOT/scripts/alpine/20-live-rootfs.sh" \
  && ok "Alpine live copies confirm TPM" || bad "Alpine live confirm TPM guard"
# Несуществующая в musl локаль падает на C.UTF-8, но UI остаётся русским (INSTALL_LANG=ru).
musl_fb="$(
  INSTALLER_DIR="$ROOT/installer" LC_ALL=C.UTF-8 \
    bash -c '. "$INSTALLER_DIR/lib/lang.sh"
      nida_locale_supported() { [ "$1" != "ru_RU.UTF-8" ]; }
      nida_lang_apply ru
      printf "%s|%s" "$LC_ALL" "$(nida_msg dlg.hw_title)"'
)"
case "$musl_fb" in
  C.UTF-8\|*оборудования*) ok "lang apply musl fallback C.UTF-8 keeps ru UI" ;;
  *) bad "lang apply musl fallback: $musl_fb" ;;
esac
sup="$(
  INSTALLER_DIR="$ROOT/installer" LC_ALL=C.UTF-8 \
    bash -c '. "$INSTALLER_DIR/lib/lang.sh"
      nida_locale_supported() { return 0; }
      nida_lang_apply ru
      printf "%s" "$LC_ALL"'
)"
[ "$sup" = "ru_RU.UTF-8" ] && ok "lang apply uses ru_RU.UTF-8 when supported" || bad "supported locale: $sup"

# nida_msg при C.UTF-8 без INSTALL_LANG → English
unset INSTALL_LANG || true
rm -f /run/nida/lang 2>/dev/null || true
msg="$(
  INSTALLER_DIR="$ROOT/installer" LC_ALL=C.UTF-8 LANG=C.UTF-8 \
    bash -c '. "$INSTALLER_DIR/lib/lang.sh"; nida_msg dlg.hw_title'
)"
echo "$msg" | grep -q 'Hardware check' && ok "C.UTF-8 default English UI" || bad "C.UTF-8 default UI: $msg"
msg_ru="$(
  INSTALLER_DIR="$ROOT/installer" LC_ALL=C.UTF-8 LANG=C.UTF-8 INSTALL_LANG=ru \
    bash -c '. "$INSTALLER_DIR/lib/lang.sh"; nida_msg dlg.hw_title'
)"
echo "$msg_ru" | grep -q 'оборудования' && ok "C.UTF-8 UI follows INSTALL_LANG=ru" || bad "C.UTF-8 ru UI: $msg_ru"

# После apply LC_ALL валиден для libc (на musl без en_US — C.UTF-8)
kept="$(
  INSTALLER_DIR="$ROOT/installer" LC_ALL=C.UTF-8 \
    bash -c '. "$INSTALLER_DIR/lib/lang.sh"; nida_lang_apply en; printf %s "$LC_ALL"'
)"
if LC_ALL="$kept" python3 -c 'import locale, os; locale.setlocale(locale.LC_CTYPE, os.environ["LC_ALL"])' 2>/dev/null; then
  ok "apply LC_ALL valid for libc: $kept"
else
  bad "LC_ALL after apply invalid for libc: $kept"
fi
grep -q 'musl-locales' "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
  && ok "Alpine golden includes musl-locales" || bad "Alpine golden musl-locales"
# Генерация local.d из heredoc: внешние f/FONT не должны схлопнуть переменные цикла.
heredoc_out="$TMP/live-local.d"
(
  f=outer_f FONT=outer_font
  eval "$(sed -n '/^cat >\/live\/etc\/local.d\/nida-installer.start <<EOF$/,/^EOF$/p' "$ROOT/scripts/alpine/20-live-rootfs.sh" | sed "s|/live/etc/local.d/nida-installer.start|$TMP/live-local.d|")"
)
if grep -q 'for f in ' "$heredoc_out" && grep -q '\[ -f "\$f" \]' "$heredoc_out" && grep -q 'setfont -C /dev/tty1 "\$FONT"' "$heredoc_out"; then
  ok "local.d heredoc escapes loop vars"
else
  bad "local.d heredoc expanded loop vars at build time"
fi
grep -q 'ter-v16n.psf.gz' "$ROOT/scripts/alpine/20-live-rootfs.sh" \
  && ok "Alpine live sets Terminus font" || bad "Alpine live Terminus font"

# Alpine setup: firstboot English без файла; OpenRC connect; profile.d
grep -q 'starting first-boot setup (alpine)' "$ROOT/rootfs/alpine/nida-firstboot.sh" \
  && ok "Alpine firstboot English default" || bad "Alpine firstboot English"
grep -q '/etc/nida/lang' "$ROOT/rootfs/alpine/nida-onboard-connect.openrc" \
  && ok "Alpine connect reads lang file" || bad "Alpine connect lang file"
grep -q 'nida-lang.sh' "$ROOT/installer/lib/deploy.sh" \
  && ok "Alpine profile.d lang" || bad "Alpine profile.d missing"
grep -q '02-language' "$ROOT/scripts/shot-alpine-installer-walk.sh" \
  && ok "Alpine walk shots language" || bad "Alpine walk language shot"
grep -q 'Install Nida OS $VERSION (UEFI)' "$ROOT/scripts/50-iso.sh" \
  && ok "GRUB English first" || bad "GRUB English missing"
grep -q 'Установить Nida OS $VERSION (UEFI, Русский)' "$ROOT/scripts/50-iso.sh" \
  && ok "GRUB Russian item" || bad "GRUB Russian item missing"
grep -q 'nida.lang=ru' "$ROOT/scripts/50-iso.sh" \
  && ok "GRUB Russian sets nida.lang=ru" || bad "GRUB Russian lang"
grep -q 'Useful commands:' "$ROOT/rootfs/etc-motd" \
  && ok "MOTD default English" || bad "MOTD default"
grep -q 'Полезные команды:' "$ROOT/rootfs/etc-motd.ru" \
  && ok "MOTD Russian kept" || bad "MOTD Russian missing"
grep -q 'motd.ru' "$ROOT/installer/lib/deploy.sh" \
  && ok "deploy writes MOTD by lang" || bad "deploy MOTD"
grep -q '/etc/nida/lang' "$ROOT/onboard/src/ui.rs" \
  && ok "onboard reads /etc/nida/lang" || bad "onboard lang file"

# firstboot helper: нет файла → en
fb_lang="$(
  bash -c '
    nida_setup_lang() {
      local lang=en
      if [ -f /etc/nida/lang ]; then
        lang="$(tr -d "[:space:]" < /etc/nida/lang)"
      fi
      case "$lang" in
        ru|ru_*) echo ru ;;
        *) echo en ;;
      esac
    }
    nida_setup_lang
  '
)"
[ "$fb_lang" = en ] && ok "missing lang file → en" || bad "missing lang file: $fb_lang"

# Confirm: TPM line from hardware probe, en and ru
python3 - "$ROOT/installer/i18n/en.json" "$ROOT/installer/i18n/ru.json" <<'PY'
import json, sys
en = json.load(open(sys.argv[1], encoding="utf-8"))
ru = json.load(open(sys.argv[2], encoding="utf-8"))
assert en["cfm.tpm"] == "TPM 2.0: {tpm}"
assert ru["cfm.tpm"] == "TPM 2.0: {tpm}"
assert en["cfm.tpm_ok"] == "ready to use"
assert ru["cfm.tpm_ok"] == "можно использовать"
assert "cannot be used" in en["cfm.tpm_no"]
assert "использовать нельзя" in ru["cfm.tpm_no"]
assert "none" in en["cfm.tpm_none"]
assert "нет" in ru["cfm.tpm_none"]
print("cfm.tpm catalog strings ok")
PY
ok "confirm TPM catalog keys"

walk_confirm() {
  python3 - "$PORT" "$1" <<'PY'
import urllib.parse, urllib.request, sys
port, lang = sys.argv[1], sys.argv[2]

def post(form):
    data = urllib.parse.urlencode(form).encode()
    req = urllib.request.Request(f"http://127.0.0.1:{port}/", data=data, method="POST")
    return urllib.request.urlopen(req).read().decode()

html = post({"screen": "lang", "lang": lang, "action": "next"})
html = post({"screen": "hardware", "action": "next"})
html = post({"screen": "disk", "disk": "/dev/sda", "mirror_mode": "single", "mirror_disk": "", "action": "next"})
html = post({"screen": "network", "iface": "eth0", "net_mode": "dhcp", "net_addr": "", "net_gw": "", "net_dns": "9.9.9.9", "action": "next"})
html = post({"screen": "system", "hostname": "nida-pbx", "admin_user": "nida", "admin_pass": "secret12345", "ssh": "yes", "timezone": "Asia/Dubai", "pbx_name": "Nida-OS", "pbx_pass": "", "action": "next"})
html = post({"screen": "wireguard", "wg": "no", "wg_addr": "10.66.66.1/24", "wg_port": "51820", "action": "next"})
html = post({"screen": "portal", "portal_skip": "yes", "portal_url": "https://portal.nida.ae/", "action": "next"})
assert "TPM 2.0:" in html, html[:800]
if lang == "ru":
    assert "можно использовать" in html, html[:800]
    assert "Проверка" in html or "подтверд" in html.lower() or "Язык:" in html, html[:400]
else:
    assert "ready to use" in html, html[:800]
    assert "Check and confirm" in html, html[:400]
print(lang, "confirm tpm ok")
PY
}

walk_confirm en && ok "GUI confirm TPM English" || bad "GUI confirm TPM English"
walk_confirm ru && ok "GUI confirm TPM Russian" || bad "GUI confirm TPM Russian"

grep -q 'tpm_confirm_line' "$ROOT/installer/nida-installer" \
  && ok "dialog confirm uses tpm_confirm_line" || bad "dialog confirm TPM missing"
grep -q 'cfm.tpm' "$ROOT/installer/tui-cursive/src/main.rs" \
  && ok "TUI confirm uses cfm.tpm" || bad "TUI confirm TPM missing"

# dialog/bash helper: same probe, both languages
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
TPM_WORK="$(mktemp -d)"
mkdir -p "$TPM_WORK/sys/tpm0" "$TPM_WORK/bin"
echo 2 > "$TPM_WORK/sys/tpm0/tpm_version_major"
: > "$TPM_WORK/tpmrm0"
dlg_en="$(
  INSTALLER_DIR="$ROOT/installer" INSTALL_LANG=en \
    NIDA_TPM_SKIP_MODPROBE=1 NIDA_TPM_SYSFS="$TPM_WORK/sys" \
    NIDA_TPM_DEV_RM="$TPM_WORK/tpmrm0" NIDA_TPM_DEV="$TPM_WORK/tpm0" \
    PATH="$TPM_WORK/bin:/usr/bin:/bin" \
    bash -c '. "$INSTALLER_DIR/lib/lang.sh"; . "$INSTALLER_DIR/lib/hardware.sh"; tpm_confirm_line'
)"
echo "$dlg_en" | grep -q 'TPM 2.0: ready to use' \
  && ok "dialog helper TPM English" || bad "dialog helper TPM English: $dlg_en"
dlg_ru="$(
  INSTALLER_DIR="$ROOT/installer" INSTALL_LANG=ru \
    NIDA_TPM_SKIP_MODPROBE=1 NIDA_TPM_SYSFS="$TPM_WORK/sys" \
    NIDA_TPM_DEV_RM="$TPM_WORK/tpmrm0" NIDA_TPM_DEV="$TPM_WORK/tpm0" \
    PATH="$TPM_WORK/bin:/usr/bin:/bin" \
    bash -c '. "$INSTALLER_DIR/lib/lang.sh"; . "$INSTALLER_DIR/lib/hardware.sh"; tpm_confirm_line'
)"
echo "$dlg_ru" | grep -q 'TPM 2.0: можно использовать' \
  && ok "dialog helper TPM Russian" || bad "dialog helper TPM Russian: $dlg_ru"
rm -rf "$TPM_WORK"

if [ "$fail" -ne 0 ]; then
  echo "FAIL test-installer-lang"
  exit 1
fi
echo "PASS test-installer-lang"
