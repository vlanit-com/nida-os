#!/usr/bin/env bash
# Issue #96: static CIDR validation, preflight before live/disk changes,
# Alpine netmask from prefix, network confirm summary, portal code on finish.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail=0
ok()  { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

export INSTALLER_DIR="$ROOT/installer"
export INSTALL_LANG=en
export LOG_FILE="$WORK/install.log"
unset AUTOMODE
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"

# shellcheck source=../../installer/lib/lang.sh
source "$ROOT/installer/lib/lang.sh"
# shellcheck source=../../installer/lib/common.sh
source "$ROOT/installer/lib/common.sh"
# shellcheck source=../../installer/lib/disk.sh
source "$ROOT/installer/lib/disk.sh"
# shellcheck source=../../installer/lib/network.sh
source "$ROOT/installer/lib/network.sh"
# shellcheck source=../../installer/lib/install-run.sh
source "$ROOT/installer/lib/install-run.sh"

if declare -F network_validate_static >/dev/null; then
    ok "network_validate_static defined"
else
    bad "network_validate_static missing"
fi

if declare -F network_validate_static >/dev/null; then
    valid_static() {
        network_validate_static "$1" "$2" "$3" >/dev/null 2>&1
    }
    valid_static "10.77.0.13/24" "10.77.0.1" "9.9.9.9" \
        && ok "valid /24 accepted" || bad "valid /24 rejected"
    valid_static "10.77.0.13/16" "10.77.0.1" "9.9.9.9 1.1.1.1" \
        && ok "valid /16 with two DNS accepted" || bad "valid /16 rejected"
    valid_static "10.0.0.1/0" "" "" \
        && bad "static without gateway accepted (prefix /0)" || ok "static without gateway rejected"
    if out_now=$(network_validate_static "10.0.0.10/24" "" "9.9.9.9" 2>&1); then
        bad "network_validate_static accepted empty gateway"
    else
        expected_err="$(nida_msg net.need_static)"
        if [ "$out_now" = "$expected_err" ]; then
            ok "network_validate_static rejects empty gateway with net.need_static"
        else
            bad "network_validate_static empty gateway wrong message: $out_now"
        fi
    fi

    for bad_spec in \
        "10.77.0.13|10.77.0.1|9.9.9.9|missing mask" \
        "10.77.0.13/|10.77.0.1|9.9.9.9|empty prefix" \
        "10.77.0.13/33|10.77.0.1|9.9.9.9|prefix 33" \
        "10.77.0.13/-1|10.77.0.1|9.9.9.9|negative prefix" \
        "10.77.0.13/024|10.77.0.1|9.9.9.9|leading zero prefix" \
        "10.77.0.13/0|10.77.0.1|9.9.9.9|prefix 0 with gateway" \
        "10.77.0.999/24|10.77.0.1|9.9.9.9|bad IPv4 octet" \
        "10.77.0/24|10.77.0.1|9.9.9.9|short IPv4" \
        "a.b.c.d/24|10.77.0.1|9.9.9.9|non-numeric IP" \
        "10.77.0.13/24|10.77.0|9.9.9.9|bad gateway syntax" \
        "10.77.0.13/24|192.168.1.1|9.9.9.9|gateway outside subnet" \
        "10.77.0.13/24|10.77.0.1|999.1.1.1|bad DNS" \
        "10.77.0.13/24|10.77.0.1|9.9.9.9 bad|bad DNS second token"; do
        IFS='|' read -r a g d label <<< "$bad_spec"
        if valid_static "$a" "$g" "$d"; then
            bad "accepted invalid static: $label ($a)"
        else
            ok "rejected invalid static: $label"
        fi
    done

    nm16="$(network_netmask_dotted 16)"
    [ "$nm16" = "255.255.0.0" ] && ok "netmask /16 -> 255.255.0.0" || bad "netmask /16: $nm16"
    [ "$(network_netmask_dotted 24)" = "255.255.255.0" ] \
        && ok "netmask /24 -> 255.255.255.0" || bad "netmask /24"
    [ "$(network_netmask_dotted 0)" = "0.0.0.0" ] \
        && ok "netmask /0 -> 0.0.0.0" || bad "netmask /0"
fi

preflight_rc() {
    local mode="$1" addr="$2" gw="$3" dns="$4"
    (
        die() { echo "DIE:$*" >&2; exit 1; }
        disk_is_clean_target() { return 0; }
        disk_size_bytes() { echo $((128 * 1024 * 1024 * 1024)); }
        HW_BOOT_MODE=UEFI TARGET_DISK=/dev/sda MIRROR_DISK=""
        ADMIN_PASS=secret12345 TZ_NAME=Asia/Dubai NET_IFACE=eth0
        list_candidate_disks() { echo "/dev/sda|0||"; }
        vg0_pvs() { :; }
        disk_has_nida() { return 1; }
        NET_MODE="$mode" NET_ADDR="$addr" NET_GW="$gw" NET_DNS="$dns"
        install_validate_preflight >/dev/null 2>&1
    )
}

if preflight_rc static "10.77.0.13/24" "10.77.0.1" "9.9.9.9"; then
    ok "preflight accepts valid static"
else
    bad "preflight rejected valid static"
fi
if preflight_rc dhcp "" "" "9.9.9.9"; then
    ok "preflight preserves DHCP"
else
    bad "preflight rejected DHCP"
fi
if preflight_rc static "10.77.0.13" "10.77.0.1" "9.9.9.9"; then
    bad "preflight accepted address without mask"
else
    ok "preflight rejects address without mask"
fi
if AUTOMODE=1 preflight_rc static "10.77.0.13" "10.77.0.1" "9.9.9.9"; then
    bad "autoinstall preflight accepted address without mask"
else
    ok "autoinstall preflight rejects address without mask"
fi
if preflight_rc static "10.77.0.13/24" "192.168.1.1" "9.9.9.9"; then
    bad "preflight accepted gateway outside subnet"
else
    ok "preflight rejects gateway outside subnet"
fi
if preflight_rc static "10.0.0.10/24" "" "9.9.9.9"; then
    bad "preflight accepted static with empty gateway"
else
    ok "preflight rejects static with empty gateway"
fi

# Dialog loop: shared validator in loop + retry preserves typed values
python3 - "$ROOT/installer/nida-installer" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read()
start = text.index('NET_MODE="static"\n        local net_err')
end = text.index("    SYS_HOSTNAME=", start)
block = text[start:end]
assert "network_validate_static" in block, "dialog loop lacks shared static validator"
lines = [l.strip() for l in block.splitlines() if "--inputbox" in l]
assert len(lines) == 3, lines
assert '"$NET_ADDR"' in lines[0] and "8 64 --stdout" not in lines[0], lines[0]
assert '"$NET_GW"' in lines[1], lines[1]
assert '"$NET_DNS"' in lines[2], lines[2]
print("dialog static retry preserves values and checks gateway")
PY
[ $? -eq 0 ] && ok "dialog static loop gateway check + retry preserves values" \
    || bad "dialog static loop loses values or lacks gateway check"

# write_target_network: Alpine netmask from prefix; reject missing mask
TARGET="$WORK/target"
mkdir -p "$TARGET/etc"
echo 'ID=alpine' > "$TARGET/etc/os-release"
[ "$(iface_mac lo)" = "00:00:00:00:00:00" ] && ok "iface_mac lo" || bad "iface_mac lo"
[ -z "$(iface_mac nida-missing)" ] && ok "iface_mac missing is empty" || bad "iface_mac missing"
iface_mac() { echo "00:11:22:33:44:55"; }

if ( die() { exit 1; }; write_target_network "$TARGET" eth0 static "10.77.0.13/16" "10.77.0.1" "9.9.9.9" ); then
    if grep -q '^    netmask 255\.255\.0\.0$' "$TARGET/etc/network/interfaces"; then
        ok "Alpine interfaces netmask derived from /16"
    else
        bad "Alpine interfaces netmask wrong: $(cat "$TARGET/etc/network/interfaces")"
    fi
else
    bad "write_target_network failed on valid /16"
fi
if ( die() { exit 1; }; write_target_network "$TARGET" eth0 static "10.77.0.13" "10.77.0.1" "9.9.9.9" ) 2>/dev/null; then
    bad "write_target_network accepted address without mask"
else
    ok "write_target_network rejects address without mask"
fi

# nida-installer: preflight before apply_live_network; dialog loop validates static
preflight_line="$(grep -n '^install_validate_preflight$' "$ROOT/installer/nida-installer" | head -1 | cut -d: -f1)"
live_line="$(grep -n '^apply_live_network ' "$ROOT/installer/nida-installer" | head -1 | cut -d: -f1)"
if [ -n "$preflight_line" ] && [ -n "$live_line" ] && [ "$preflight_line" -lt "$live_line" ]; then
    ok "preflight runs before apply_live_network"
else
    bad "preflight must run before apply_live_network (preflight=$preflight_line live=$live_line)"
fi
if grep -q 'network_validate_static' "$ROOT/installer/nida-installer"; then
    ok "dialog static input uses network_validate_static"
else
    bad "dialog static input lacks network_validate_static"
fi

# Confirm summary network details
if declare -F network_confirm_details >/dev/null; then
    INSTALL_LANG=en
    s_en="$(network_confirm_details static "10.77.0.13/16" "10.77.0.1" "9.9.9.9")"
    echo "$s_en" | grep -q '10.77.0.13/16' && echo "$s_en" | grep -q '10.77.0.1' \
        && echo "$s_en" | grep -q '9.9.9.9' \
        && ok "confirm details static en include addr/gw/dns" || bad "confirm details static en: $s_en"
    d_en="$(network_confirm_details dhcp "" "" "")"
    echo "$d_en" | grep -qi 'DHCP' && ok "confirm details DHCP en mentions DHCP" || bad "confirm DHCP: $d_en"
    INSTALL_LANG=ru
    s_ru="$(network_confirm_details static "10.77.0.13/16" "10.77.0.1" "9.9.9.9")"
    echo "$s_ru" | grep -q '10.77.0.13/16' && ok "confirm details static ru" || bad "confirm details static ru"
    INSTALL_LANG=en
    grep -q 'network_confirm_details' "$ROOT/installer/nida-installer" \
        && ok "dialog summary includes network_confirm_details" || bad "dialog summary lacks network_confirm_details"
    grep -q 'network_confirm_details\|cfm.net_static' "$ROOT/installer/tui-cursive/src/main.rs" \
        && ok "TUI confirm includes static network details" || bad "TUI confirm lacks static network details"
    grep -q 'cfm.net_static\|confirm_net' "$ROOT/rust/nida-gui/src/render.rs" \
        && ok "HTML GUI confirm includes static network details" || bad "HTML GUI confirm lacks static network details"
else
    bad "network_confirm_details missing"
fi

# Finish text: portal enabled -> connection code after reboot on screen/console
PAYLOAD="$WORK/payload"
mkdir -p "$PAYLOAD" "$WORK/sys/opt/nida"
cat > "$PAYLOAD/release-manifest.yaml" <<'EOF'
distro:
  version: 1.4.13
podman: "5.4"
debian:
  version: "13"
EOF
touch "$WORK/sys/opt/nida/nida-onboard"
chmod +x "$WORK/sys/opt/nida/nida-onboard"
SYS_MNT="$WORK/sys"
SYS_HOSTNAME="nida-test"
NET_IFACE="test0"
PBX_ADMIN_LOGIN="admin"
PBX_ADMIN_PASS="secret123"
WG_PUBKEY=""
yaml_get() {
    case "$2" in
        podman) echo "5.4" ;;
        distro.version) echo "1.4.13" ;;
        mikopbx.version) echo "2099.1.1" ;;
        debian.version) echo "13" ;;
        *) echo "${3:-}" ;;
    esac
}
ip() {
    if [ "$1" = "-4" ]; then
        echo "3: test0    inet 10.77.0.13/24 scope global test0"
    fi
}

PORTAL_SKIP=no
INSTALL_LANG=en
fin_en="$(install_finish_text)"
if echo "$fin_en" | grep -qi 'code' && echo "$fin_en" | grep -qiE 'restart|reboot' \
   && echo "$fin_en" | grep -qiE 'screen|console'; then
    ok "finish text en explains connection code after restart on screen/console"
else
    bad "finish text en missing portal code note: $fin_en"
fi
INSTALL_LANG=ru
fin_ru="$(install_finish_text)"
if echo "$fin_ru" | grep -q 'код' && echo "$fin_ru" | grep -qiE 'перезагруз' \
   && echo "$fin_ru" | grep -qiE 'экран|консол'; then
    ok "finish text ru explains connection code after reboot"
else
    bad "finish text ru missing portal code note: $fin_ru"
fi
INSTALL_LANG=en
PORTAL_SKIP=yes
fin_skip="$(install_finish_text)"
if echo "$fin_skip" | grep -qi 'skipped'; then
    ok "finish text portal skipped unchanged"
else
    bad "finish text portal skip: $fin_skip"
fi

# After unmount_target SYS_MNT is an empty mountpoint (no $SYS_MNT/opt/nida/nida-onboard)
mkdir -p "$WORK/sys-unmounted"
SYS_MNT="$WORK/sys-unmounted"
PORTAL_SKIP=no
fin_en_unmounted="$(install_finish_text)"
if echo "$fin_en_unmounted" | grep -qi 'code' && echo "$fin_en_unmounted" | grep -qiE 'restart|reboot'; then
    ok "finish text en portal code note survives target unmount"
else
    bad "finish text lost portal_later after target unmount: $fin_en_unmounted"
fi
PORTAL_SKIP=yes
fin_skip_unmounted="$(install_finish_text)"
if echo "$fin_skip_unmounted" | grep -qi 'skipped'; then
    ok "finish text portal skip survives target unmount"
else
    bad "finish text lost portal_skip after target unmount: $fin_skip_unmounted"
fi

# TUI static label / Enter hint / SSH label / keys in catalogs
python3 - "$ROOT/installer/i18n/en.json" "$ROOT/installer/i18n/ru.json" <<'PY'
import json, sys
en = json.load(open(sys.argv[1], encoding="utf-8"))
ru = json.load(open(sys.argv[2], encoding="utf-8"))
assert set(en) == set(ru), "i18n key mismatch"
for k in ("net.addr_cidr", "net.gw_bad", "net.gw_subnet", "net.dns_bad",
          "cfm.net_static", "cfm.net_dhcp", "tui.keys_hint"):
    assert k in en and en[k].strip() and ru[k].strip(), k
assert "SSH" in en["sys.ssh"] and "SSH" in ru["sys.ssh"]
PY
[ $? -eq 0 ] && ok "i18n keys for #96 present with exact parity" || bad "i18n #96 keys missing"

# Low 3: make unit / run-unit.sh runs TUI cargo test (crossterm backend, no ncurses)
python3 - "$ROOT/scripts/run-unit.sh" <<'PY'
import sys
s = open(sys.argv[1], encoding="utf-8").read()
assert "installer/tui-cursive" in s and "cargo test" in s, "run-unit.sh lacks TUI cargo test"
PY
[ $? -eq 0 ] && ok "run-unit.sh runs TUI cargo test" || bad "run-unit.sh does not run TUI cargo test"

# TUI source checks: on_submit on SelectViews, SSH label above ssh selector
grep -q 'on_submit' "$ROOT/installer/tui-cursive/src/main.rs" \
    && ok "TUI SelectView has on_submit" || bad "TUI SelectView lacks on_submit"
grep -q 'tui.keys_hint' "$ROOT/installer/tui-cursive/src/main.rs" \
    && ok "TUI renders key hint" || bad "TUI lacks key hint"

# HTML GUI network validation + confirm summary over HTTP (no JS)
python3 - "$ROOT" <<'PY'
import json, os, shutil, socket, subprocess, sys, tempfile, time, urllib.parse, urllib.request
from pathlib import Path

root = Path(sys.argv[1])
tmp = Path(tempfile.mkdtemp(prefix="nida-gui96-"))
srv = None
try:
    (tmp / "bin").mkdir()
    (tmp / "run").mkdir()
    shutil.copytree(root / "installer/gui", tmp / "gui")
    for f in ("screens.yaml", "portal-url.default"):
        shutil.copy2(root / "installer" / f, tmp / f)
    for d in ("branding", "i18n"):
        shutil.copytree(root / "installer" / d, tmp / d)
    probe = tmp / "bin/nida-probe"
    probe.write_text("""#!/usr/bin/env bash
case "${1:-}" in
hardware) echo '{"cpu":"test","cores":2,"ram_mb":4096,"boot_mode":"UEFI","interfaces":["eth0"],"warnings":"","tpm_present":false,"tpm_usable":false,"tpm_reason":"none"}' ;;
disks) echo '{"warn_disk_gb":64,"disks":[{"dev":"/dev/sda","size_bytes":512110190592,"size_gib":476.9,"tran":"sata","model":"Test"}]}' ;;
ifaces) echo '{"interfaces":[{"name":"eth0","mac":"00:11:22:33:44:55"}]}' ;;
*) echo '{}' ;;
esac
""", encoding="utf-8")
    probe.chmod(0o755)
    subprocess.run(["bash", str(root / "scripts/mock-validate.sh"), str(tmp)], check=True)
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    env = dict(os.environ,
               INSTALLER_DIR=str(tmp),
               NIDA_GUI_STATIC=str(tmp / "gui/static"),
               NIDA_GUI_PORT=str(port),
               NIDA_GUI_MODE="collect",
               NIDA_RUN_DIR=str(tmp / "run"))
    srv = subprocess.Popen([str(root / "installer/bin/nida-gui")],
                           env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(60):
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=0.3).read()
            break
        except Exception:
            time.sleep(0.05)

    def post(form):
        data = urllib.parse.urlencode(form).encode()
        req = urllib.request.Request(f"http://127.0.0.1:{port}/", data=data, method="POST")
        return urllib.request.urlopen(req, timeout=5).read().decode()

    def walk_to_confirm(addr, gw, dns, mode="static"):
        post({"screen": "lang", "lang": "en", "action": "next"})
        post({"screen": "hardware", "action": "next"})
        post({"screen": "disk", "disk": "/dev/sda", "mirror_mode": "single", "mirror_disk": "", "action": "next"})
        html = post({"screen": "network", "iface": "eth0", "net_mode": mode,
                     "net_addr": addr, "net_gw": gw, "net_dns": dns, "action": "next"})
        if 'name="net_addr"' in html:
            return html, False
        html = post({"screen": "system", "hostname": "nida-pbx", "admin_user": "nida",
                     "admin_pass": "secret12345", "ssh": "yes", "timezone": "Asia/Dubai",
                     "pbx_name": "Nida-OS", "pbx_pass": "", "action": "next"})
        html = post({"screen": "wireguard", "wg": "no", "wg_addr": "10.66.66.1/24", "wg_port": "51820", "action": "next"})
        html = post({"screen": "portal", "portal_skip": "no", "portal_url": "https://portal.nida.ae/", "action": "next"})
        return html, True

    html, advanced = walk_to_confirm("10.77.0.13", "10.77.0.1", "9.9.9.9")
    if advanced or "net.addr_cidr" in html or "10.77.0.13" not in html:
        raise SystemExit("GUI accepted static address without mask")
    assert "error" in html.lower() or "prefix" in html.lower() or "CIDR" in html, html[:600]
    print("PASS GUI rejects address without mask")

    html, advanced = walk_to_confirm("10.77.0.13/33", "10.77.0.1", "9.9.9.9")
    if advanced:
        raise SystemExit("GUI accepted prefix /33")
    print("PASS GUI rejects prefix /33")

    html, advanced = walk_to_confirm("10.77.0.13/24", "192.168.1.1", "9.9.9.9")
    if advanced:
        raise SystemExit("GUI accepted gateway outside subnet")
    print("PASS GUI rejects gateway outside subnet")

    try:
        html, advanced = walk_to_confirm("192.168.1.10/²", "192.168.1.1", "9.9.9.9")
    except Exception as exc:
        raise SystemExit(f"GUI dropped HTTP connection on unicode prefix /²: {exc!r}")
    if advanced or 'name="net_addr"' not in html:
        raise SystemExit("GUI accepted unicode digit prefix /² or crashed")
    print("PASS GUI rejects unicode digit prefix without crashing")

    html, advanced = walk_to_confirm("10.0.0.10/24", "", "9.9.9.9")
    if advanced:
        raise SystemExit("GUI accepted empty gateway for static")
    print("PASS GUI rejects empty gateway for static")

    html = post({"screen": "network", "iface": "eth0", "net_mode": "static",
                 "net_addr": "10.77.0.13/24", "net_gw": "10.77.0.1", "net_dns": "9.9.9.9", "action": "next"})
    assert 'name="admin_pass"' in html, "expected system screen before wireguard"
    html = post({"screen": "system", "hostname": "nida-pbx", "admin_user": "nida",
                 "admin_pass": "secret12345", "ssh": "yes", "timezone": "Asia/Dubai",
                 "pbx_name": "Nida-OS", "pbx_pass": "", "action": "next"})
    assert 'name="wg_port"' in html, "expected wireguard screen"
    html = post({"screen": "wireguard", "wg": "yes", "wg_addr": "10.66.66.1/24", "wg_port": "²", "action": "next"})
    assert 'name="wg_port"' in html, "WG port unicode digit should be rejected on wireguard page"
    assert 'name="portal_skip"' not in html, "WG unicode port advanced to portal"
    print("PASS GUI rejects unicode WG port")

    html, advanced = walk_to_confirm("10.77.0.13/16", "10.77.0.1", "9.9.9.9")
    if not advanced:
        raise SystemExit(f"GUI rejected valid /16 static: {html[:400]}")
    for needle in ("10.77.0.13/16", "10.77.0.1", "9.9.9.9", "eth0"):
        assert needle in html, f"{needle} missing on confirm: {html[:1200]}"
    print("PASS GUI confirm shows static IP/prefix, gateway, DNS, interface")

    html, advanced = walk_to_confirm("", "", "9.9.9.9", mode="dhcp")
    if not advanced:
        raise SystemExit("GUI DHCP network rejected")
    assert "eth0" in html and "DHCP" in html, html[:1200]
    print("PASS GUI DHCP confirm clean")
finally:
    if srv is not None:
        srv.terminate()
        try:
            srv.wait(timeout=3)
        except Exception:
            srv.kill()
    shutil.rmtree(tmp, ignore_errors=True)
PY
[ $? -eq 0 ] || bad "GUI network/confirm checks failed"

# Confirm TUI Rust strings / labels via cargo unit tests run separately
if [ "$fail" -ne 0 ]; then
    echo "FAIL test-network-wizard"
    exit 1
fi
echo "PASS test-network-wizard"
