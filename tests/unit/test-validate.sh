#!/usr/bin/env bash
# #144: единая проверка настроек для GUI, dialog и autoinstall.
# Запускается копия nida-installer с подменёнными путями и этапами установки.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fail=0
ok()  { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }
BIN="$ROOT/installer/bin/nida-validate"
FIX="$ROOT/tests/fixtures/validate"

# Паритет со старой network_validate_static.
n=0
while IFS='|' read -r a g d want; do
    req="$(python3 -c 'import json,sys
a,g,d=sys.argv[1:]
print(json.dumps({"config":{"network":{"mode":"static","address":a,"gateway":g,"dns":d}},"facts":{}}))' "$a" "$g" "$d")"
    got="$(printf '%s' "$req" | "$BIN" check --json --scope static |
        python3 -c 'import json,sys; e=json.load(sys.stdin)["errors"]; print(e[0]["code"] if e else "ok")')"
    [ "$got" = "$want" ] || bad "parity $a $g $d: $got != $want"
    n=$((n + 1))
done < "$FIX/static-parity.txt"
[ "$n" -gt 10 ] && ok "static parity ($n)" || bad "static parity fixture"

# У каждого кода ошибки есть текст на обоих языках.
"$BIN" codes | python3 -c 'import json,sys
codes=sys.stdin.read().split()
for l in ("en","ru"):
    cat=json.load(open(f"{sys.argv[1]}/{l}.json",encoding="utf-8"))
    miss=[c for c in codes+["val.unavailable"] if not cat.get(c)]
    assert codes and not miss, (l,miss)' "$ROOT/installer/i18n" && ok "i18n codes" || bad "i18n codes"

# Стенд: копия установщика во временном каталоге.
I="$WORK/inst"
mkdir -p "$I/bin" "$WORK/run" "$WORK/iso/payload" "$WORK/stubs"
cp -a "$ROOT/installer/"{lib,gui,i18n,screens.yaml,portal-url.default,branding} "$I/"
cp "$ROOT/config/build.yaml" "$WORK/iso/payload/"
printf 'distro:\n  version: "9.8.7"\nmikopbx:\n  version: "2099.1.2"\n  image: mikopbx/mikopbx:2099.1.2-amd64\n' > "$WORK/iso/payload/release-manifest.yaml"
cat > "$I/bin/nida-validate" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$WORK/argv"
exec "$BIN" "\$@"
EOF
cat > "$I/bin/nida-probe" <<'EOF'
#!/usr/bin/env bash
echo '{"boot_mode":"UEFI","disks":[],"interfaces":[]}'
EOF
chmod +x "$I/bin/"*

cat >> "$I/lib/disk.sh" <<'EOF'
list_candidate_disks() {
    for d in vda vdb vdc vdd; do echo "/dev/$d|$(disk_size_bytes /dev/$d)|virtio|Test"; done
}
disk_size_bytes() {
    case "$1" in
        /dev/vdd) echo $((10 * 1024 ** 3)) ;;
        *) echo $(( ${FAKE_GIB:-64} * 1024 ** 3 )) ;;
    esac
}
disk_is_clean_target() { [ "$1" != /dev/vdc ]; }
disk_has_nida() { [ "$1" = "${FAKE_NIDA:-}" ]; }
vg0_pvs() { :; }
partition_disk() { echo partition >> "$FAKE_CALLS"; }
EOF
cat >> "$I/lib/hardware.sh" <<'EOF'
collect_hardware_info() {
    HW_BOOT_MODE="${FAKE_BOOT:-UEFI}" HW_CPU_MODEL=cpu HW_CPU_CORES=2 HW_RAM_MB=4096 HW_INTERFACES=eth0
}
hardware_warnings() { :; }
tpm_status_line() { echo tpm; }
tpm_confirm_line() { echo tpm; }
EOF
cat >> "$I/lib/network.sh" <<'EOF'
list_interfaces() { [ -n "${FAKE_NO_IFACE:-}" ] || echo eth0; }
iface_mac() { echo 00:11:22:33:44:55; }
apply_live_network() { echo live-network >> "$FAKE_CALLS"; }
EOF
cat >> "$I/lib/install-run.sh" <<'EOF'
install_run_stages() { echo "stages $TARGET_DISK ${MIRROR_DISK:-}" >> "$FAKE_CALLS"; exit 0; }
EOF
cat >> "$I/lib/ui-select.sh" <<'EOF'
ui_collect_config() {
    [ -n "${FAKE_JSON:-}" ] || return 2
    cp "$FAKE_JSON" "$FAKE_RUN/install-config.json"
    UI_FRONTEND=test
}
EOF
# Ускорение: локаль и разбор YAML здесь не проверяются.
cat >> "$I/lib/lang.sh" <<'EOF'
nida_locale_supported() { return 1; }
nida_msg() {
    local t a
    t="$(awk -F'\t' -v k="$1" '$1==k{print $2}' "$FAKE_WORK/${INSTALL_LANG:-en}.tsv")"
    shift
    for a in "$@"; do t="${t//"{${a%%=*}}"/"${a#*=}"}"; done
    echo "$t"
}
EOF
for l in en ru; do
    python3 -c 'import json,sys
for k,v in json.load(open(sys.argv[1],encoding="utf-8")).items(): print(k, str(v).replace("\n"," "), sep="\t")' \
        "$I/i18n/$l.json" > "$WORK/$l.tsv"
done
cat >> "$I/lib/common.sh" <<'EOF'
LOG_FILE="$FAKE_WORK/install.log"
log() { echo "$*" | tee -a "$LOG_FILE"; }
# Тот же разбор, что в yaml_get, но один раз на файл.
yaml_get() {
    local cache="$FAKE_WORK/yaml.cache"
    if [ ! -s "$cache" ] || [ "$1" -nt "$cache" ] || [ "$(cat "$cache.path" 2>/dev/null)" != "$1" ]; then
        python3 - "$1" > "$cache" <<'PYC'
import sys, yaml
def walk(d, pre=""):
    for k, v in d.items():
        if isinstance(v, dict):
            walk(v, f"{pre}{k}.")
        else:
            print(f"{pre}{k}\t{'' if v is None else v}")
try:
    walk(yaml.safe_load(open(sys.argv[1])) or {})
except OSError:
    pass
print("#")
PYC
        echo "$1" > "$cache.path"
    fi
    awk -F'\t' -v k="$2" -v d="${3:-}" '$1==k{print $2; f=1; exit} END{if(!f) print d}' "$cache"
}
# Ответы dialog по очереди из файла; после конца файла — отмена.
dialog() {
    echo "$*" >> "$FAKE_WORK/dialog.log"
    case "$*" in
        *--stdout*)
            local a
            a="$(head -n 1 "$FAKE_WORK/answers")"
            [ -s "$FAKE_WORK/answers" ] || return 1
            sed -i 1d "$FAKE_WORK/answers"
            printf '%s' "$a" ;;
    esac
}
EOF
sed -e "s|/media/nida|$WORK/iso|g" -e "s|/run/nida|$WORK/run|g" \
    "$ROOT/installer/nida-installer" > "$I/nida-installer"
sed -i "s|/run/nida|$WORK/run|g" "$I/lib/"*.sh
export FAKE_CALLS="$WORK/calls" FAKE_RUN="$WORK/run" FAKE_WORK="$WORK"
unset AUTOMODE INSTALL_LANG

run_installer() {
    : > "$FAKE_CALLS"; : > "$WORK/install.log"; : > "$WORK/dialog.log"
    rm -f "${WORK:?}/run/"* "$WORK/yaml.cache"
    bash "$I/nida-installer" > "$WORK/out" 2>&1
}
started() { grep -q '^stages' "$FAKE_CALLS"; }

# Все профили autoinstall проходят.
for y in "$ROOT"/tests/integration/autoinstall*.yaml; do
    cp "$y" "$WORK/iso/autoinstall.yaml"
    gib=64 want="stages /dev/vda "
    case "$y" in *mirror*) gib=13 want="stages /dev/vda /dev/vdb" ;; esac
    FAKE_GIB=$gib run_installer
    grep -qx "$want" "$FAKE_CALLS" && ok "$(basename "$y")" || bad "$y: $(cat "$WORK/out")"
done
cp "$ROOT/tests/integration/autoinstall.yaml" "$WORK/iso/autoinstall.yaml"
FAKE_NIDA=/dev/vda run_installer
! [ -s "$FAKE_CALLS" ] && grep -q 'overwrite: yes' "$WORK/out" && ok "autoinstall keeps existing Nida" || bad "existing Nida"
echo 'overwrite: yes' >> "$WORK/iso/autoinstall.yaml"
FAKE_NIDA=/dev/vda run_installer
started && ok "overwrite: yes" || bad "overwrite: $(cat "$WORK/out")"
sed 's/^confirm:.*/confirm: no/' "$ROOT/tests/integration/autoinstall.yaml" > "$WORK/iso/autoinstall.yaml"
run_installer
! [ -s "$FAKE_CALLS" ] && grep -q 'confirm: yes' "$WORK/out" && ok "autoinstall without confirm" || bad "confirm"
rm "$WORK/iso/autoinstall.yaml"

# Один JSON: CLI, GUI, preflight после GUI и autoinstall дают одну ошибку.
python3 - "$ROOT" "$WORK" <<'PY' || bad "shared fixtures"
import copy, html, json, os, re, socket, subprocess, sys, urllib.parse, urllib.request
from pathlib import Path
import yaml
sys.dont_write_bytecode = True
root, work = Path(sys.argv[1]), Path(sys.argv[2])
inst, fix = work / "inst", root / "tests/fixtures/validate"
os.environ.update(INSTALLER_DIR=str(inst), NIDA_RUN_DIR=str(work / "run"), PYTHONDONTWRITEBYTECODE="1")
CONFIG, DONE = work / "run/install-config.json", work / "run/gui-done"
base = json.loads((fix / "valid.json").read_text())

def installer(env=None):
    calls = work / "calls"
    calls.write_text("")
    (work / "yaml.cache").unlink(missing_ok=True)
    r = subprocess.run(["bash", str(inst / "nida-installer")], env={**os.environ, **(env or {})},
                       capture_output=True, text=True)
    return calls.read_text(), r.stdout + r.stderr

def via_gui(c):
    n, w = c["network"], c["wireguard"]
    CONFIG.unlink(missing_ok=True)
    DONE.unlink(missing_ok=True)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    srv = subprocess.Popen([str(root / "installer/bin/nida-gui")],
                           env={**os.environ, "NIDA_GUI_PORT": str(port), "NIDA_GUI_MODE": "collect"},
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    try:
        assert srv.stdout.readline(), "nida-gui did not start"

        def post(screen, **form):
            data = urllib.parse.urlencode({"screen": screen, **form}).encode()
            return urllib.request.urlopen(f"http://127.0.0.1:{port}/", data, timeout=30).read().decode()

        post("lang", lang=c["lang"])
        post("disk", disk=c["disk"], mirror_disk=c["mirror_disk"],
             mirror_mode="raid1" if c["mirror_disk"] else "single")
        post("network", iface=n["interface"], net_mode=n["mode"], net_addr=n["address"],
             net_gw=n["gateway"], net_dns=n["dns"])
        # Пустое поле формы означает значение по умолчанию, пробел даёт пустую строку.
        post("system", admin_pass=c["admin"]["password"], timezone=c["timezone"] or " ",
             pbx_pass=c["mikopbx"]["web_admin_password"])
        post("wireguard", wg=w["enabled"], wg_port=w["listen_port"])
        page = post("confirm", action="next")
        m = re.search(r'<div class="err">(.*?)</div>', page, re.S)
        if not m:
            assert srv.wait(10) == 0
        return html.unescape(m.group(1)) if m else ""
    finally:
        srv.kill()
        srv.wait()

def via_auto(c):
    a = copy.deepcopy(c)
    a["ssh"] = {"enabled": a.pop("ssh_enabled")}
    if a["mirror_disk"]:
        a["mirror"] = "yes"
    f = work / "iso/autoinstall.yaml"
    f.write_text(yaml.safe_dump(a))
    try:
        return installer({"FAKE_NO_IFACE": "1"})
    finally:
        f.unlink()

def via_json(c):
    f = work / "in.json"
    f.write_text(json.dumps(c))
    return installer({"FAKE_JSON": str(f)})

err = via_gui(base)
assert err == "" and DONE.exists(), err
assert "stages" in via_json(base)[0] and "stages" in via_auto(base)[0]
print("PASS valid fixture starts installation")

# Полный прогон nida-installer дорог: через него идут случаи из #144,
# остальные — через те же функции загрузки и preflight.
FULL = {"net.addr_cidr", "net.gw_subnet", "val.disk_forbidden", "die.admin_pass"}
LIB = """. "$INSTALLER_DIR/lib/common.sh"; . "$INSTALLER_DIR/lib/disk.sh"
. "$INSTALLER_DIR/lib/config-json.sh"; . "$INSTALLER_DIR/lib/install-run.sh"
HW_BOOT_MODE=UEFI; config_json_load "$1"; install_validate_preflight; echo stages >> $FAKE_CALLS"""

def via_lib(c, auto=""):
    f = work / "in.json"
    f.write_text(json.dumps(c))
    (work / "calls").write_text("")
    r = subprocess.run(["bash", "-c", LIB, "_", str(f)], capture_output=True, text=True,
                       env={**os.environ, "AUTOMODE": auto, "INSTALL_LANG": c["lang"]})
    return (work / "calls").read_text(), r.stdout + r.stderr

cases = json.loads((fix / "negative.json").read_text())
runs = [("en", k) for k in cases] + [("ru", k) for k in cases if k["code"] in FULL]
for lang, case in runs:
    cat = json.loads((inst / f"i18n/{lang}.json").read_text())
    c = copy.deepcopy(base)
    c["lang"] = lang
    for path, val in case["set"].items():
        *head, last = path.split(".")
        node = c
        for h in head:
            node = node[h]
        node[last] = val
    msg = via_gui(c)
    assert msg and not CONFIG.exists() and not DONE.exists(), case
    tpl = cat[case["code"]]
    assert msg.startswith(tpl.split("{")[0]) and msg.endswith(tpl.split("}")[-1]), (case, msg)
    if lang == "en" and case["code"] in FULL:
        results = [("json", via_json(c)), ("auto", via_auto(c))]
    else:
        results = [("lib", via_lib(c)), ("lib-auto", via_lib(c, "1"))]
    for name, (calls, out) in results:
        assert calls == "", (name, case, calls)
        assert f"ERROR: {msg}" in out, (name, case, msg, out)
        for secret in ("S3cretAdminPw", "S3cretPbxPw", "Zq7xK"):
            assert secret not in out and secret not in msg, (name, case)
    print(f"PASS [{lang}] {case['name']}")

# Неподтверждённый JSON останавливает установку.
c = dict(base, confirm="no")
calls, out = via_json(c)
assert calls == "" and "confirm: yes" in out, out
print("PASS unconfirmed JSON")
PY

# dialog: ошибки на шаге, затем успешная установка.
answers() { printf '%s\n' "$@" > "$WORK/answers"; }
answers 1 4 1 1 1 2 10.77.0.13 10.77.0.1 9.9.9.9 10.77.0.13/24 10.77.0.1 9.9.9.9 \
    nida-pbx nida Zq7xK S3cretAdminPw 1 "" Mars/Olympus UTC Nida-OS S3cretPbxPw 1 10.66.66.1/24 abc \
    10.66.66.1/24 51820 1 https://portal.nida.ae/
run_installer
started && ok "dialog valid flow" || bad "dialog flow: $(cat "$WORK/out" "$WORK/dialog.log")"
for m in 'too small' 'IPv4 with a prefix' 'shorter than 8' 'Mars/Olympus' 'whole number'; do
    grep -q "$m" "$WORK/dialog.log" && ok "dialog shows: $m" || bad "dialog lacks: $m"
done
answers 1 4
run_installer
! [ -s "$FAKE_CALLS" ] && ok "dialog stops on bad disk" || bad "dialog bad disk"
answers 1
FAKE_BOOT=BIOS run_installer
! [ -s "$FAKE_CALLS" ] && ok "dialog stops without UEFI" || bad "dialog BIOS"

# Тот же JSON через финальную проверку dialog (vg0 появился после выбора диска).
cp "$I/lib/disk.sh" "$WORK/disk.bak"
cat >> "$I/lib/disk.sh" <<'EOF'
vg0_pvs() { [ -n "${PORTAL_URL:-}" ] && echo /dev/vdb2; return 0; }
EOF
answers 1 1 1 1 1 nida-pbx nida S3cretAdminPw 1 UTC Nida-OS "" 2 1 https://portal.nida.ae/
run_installer
! [ -s "$FAKE_CALLS" ] && grep -q 'ERROR: /dev/vdb2' "$WORK/out" && ok "dialog preflight blocks start" || bad "dialog preflight: $(cat "$WORK/out")"
cp "$WORK/disk.bak" "$I/lib/disk.sh"

# dialog: vg0 прежнего зеркала проверяется после выбора режима.
echo 'vg0_pvs() { echo /dev/vda2; echo /dev/vdb2; }' >> "$I/lib/disk.sh"
back_to_disk() { grep -A1 -- '^--msgbox /dev/vd.2' "$WORK/dialog.log" | grep -- '18 78 10' >/dev/null; }
# Режим одного диска отклонён, затем выбрано зеркало.
answers 1 1 1 1 2 1 1 1 nida-pbx nida S3cretAdminPw 1 UTC Nida-OS "" 2 1 https://portal.nida.ae/
run_installer
back_to_disk && grep -qx 'stages /dev/vda /dev/vdb' "$FAKE_CALLS" && ok "dialog reinstalls over mirror" || bad "dialog over mirror: $(cat "$WORK/out" "$WORK/dialog.log")"
echo 'vg0_pvs() { echo /dev/vda2; echo /dev/vdb2; echo /dev/vdc2; }' >> "$I/lib/disk.sh"
answers 1 1 2 1
run_installer
! [ -s "$FAKE_CALLS" ] && back_to_disk && ok "dialog retries after bad mirror" || bad "dialog bad mirror: $(cat "$WORK/dialog.log")"
echo 'list_candidate_disks() { echo "/dev/vda|$(disk_size_bytes /dev/vda)|virtio|Test"; }' >> "$I/lib/disk.sh"
answers 1 1
run_installer
! [ -s "$FAKE_CALLS" ] && back_to_disk && grep -B1 -- '^--msgbox' "$WORK/dialog.log" | grep ' 12 70$' >/dev/null && ok "dialog checks vg0 with one disk" || bad "dialog one disk: $(cat "$WORK/dialog.log")"
cp "$WORK/disk.bak" "$I/lib/disk.sh"

grep -qE 'S3cret|Zq7xK' "$WORK/argv" && bad "secret in argv" || ok "no secrets in argv"

# Сбой сбора сведений или отсутствие бинаря останавливают установку.
echo 'disk_has_nida() { exit 127; }' >> "$I/lib/disk.sh"
cp "$ROOT/tests/integration/autoinstall.yaml" "$WORK/iso/autoinstall.yaml"
run_installer
! [ -s "$FAKE_CALLS" ] && grep -q 'nida-validate' "$WORK/out" && ok "probe failure stops" || bad "probe failure: $(cat "$WORK/out")"
cp "$WORK/disk.bak" "$I/lib/disk.sh"
rm "$I/bin/nida-validate"
run_installer
! [ -s "$FAKE_CALLS" ] && ok "missing binary stops" || bad "missing binary"
out="$(INSTALLER_DIR="$I" INSTALL_LANG=en bash -c '. "$INSTALLER_DIR/lib/common.sh"; . "$INSTALLER_DIR/lib/install-run.sh"; install_validate boot' 2>/dev/null)"
[ $? -eq 1 ] && [[ "$out" == *nida-validate* ]] && ok "missing binary reported" || bad "missing binary: $out"

# Поставка.
grep -q 'installer/bin/nida-validate' "$ROOT/scripts/20-live-rootfs.sh" \
  && grep -q 'nida-validate-musl' "$ROOT/scripts/alpine/20-live-rootfs.sh" \
  && git -C "$ROOT" check-ignore -q installer/bin/nida-validate && ok "build wiring" || bad "build wiring"
exit "$fail"
