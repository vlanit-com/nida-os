#!/usr/bin/env bash
# #145: nida-gui повторяет контракт прежнего server.py и защищает запуск установки.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
WORK="$(mktemp -d)"
trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$WORK"' EXIT
fail=0
ok()  { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }
BIN="$ROOT/installer/bin/nida-gui"
FIX="$ROOT/tests/fixtures/gui"
unset INSTALL_LANG NIDA_LANG NIDA_GUI_MODE NIDA_GUI_STATIC NIDA_BRANDING VLANIT_BRANDING AUTOMODE

python3 "$FIX/drive.py" "$ROOT" "$WORK/drive" "$WORK/out" "$BIN" \
    && diff -ru "$FIX/expected" "$WORK/out" > "$WORK/diff" \
    && ok "parity with recorded server.py" || { cat "$WORK/diff" 2>/dev/null; bad "parity"; }

python3 - "$ROOT" "$BIN" <<'PY' && ok "YAML matches PyYAML" || bad "YAML"
import glob, json, subprocess, sys, yaml
for f in [sys.argv[1] + "/installer/screens.yaml", *glob.glob(sys.argv[1] + "/installer/branding/*/branding.yaml")]:
    got = json.loads(subprocess.check_output([sys.argv[2], "yaml", f]))
    assert got == yaml.safe_load(open(f, encoding="utf-8")), f
PY

I="$WORK/inst"
mkdir -p "$I/bin" "$WORK/run" "$WORK/stubs"
cp -a "$ROOT/installer/"{gui,i18n,branding,screens.yaml,portal-url.default} "$I/"
cat > "$I/bin/nida-probe" <<EOF
#!/bin/sh
echo "\$*" >> "$WORK/argv"
[ -f "$WORK/noprobe" ] && exit 1
case "\$1" in
hardware) echo '{"boot_mode":"UEFI","interfaces":["eth0"]}' ;;
disks) echo '{"disks":[{"dev":"/dev/sda","size_bytes":512110190592,"size_gib":476.9}]}' ;;
*) echo '{"interfaces":[{"name":"eth0"}]}' ;;
esac
EOF
chmod +x "$I/bin/nida-probe"
bash "$ROOT/scripts/mock-validate.sh" "$I"
mv "$I/lib/validate.sh" "$I/lib/validate-real.sh"
cat > "$I/lib/validate.sh" <<EOF
echo "\$*" >> "$WORK/argv"
[ -z "\$1" ] && echo full >> "$WORK/full"
exec bash "$I/lib/validate-real.sh" "\$@"
EOF

python3 - "$BIN" "$WORK" <<'PY' || bad "security and lifecycle"
import http.client, os, socket, stat, subprocess, sys, threading, urllib.parse
from pathlib import Path
binary, work = sys.argv[1], Path(sys.argv[2])
run = work / "run"
cfg, done, log = run / "install-config.json", run / "gui-done", work / "log"
os.umask(0o022)
with socket.socket() as s:
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
env = {**os.environ, "INSTALLER_DIR": str(work / "inst"), "NIDA_RUN_DIR": str(run), "NIDA_GUI_PORT": str(port)}

def start(**extra):
    p = subprocess.Popen([binary], env={**env, **extra}, stdout=subprocess.PIPE, stderr=open(log, "a"))
    assert p.stdout.readline().startswith(b"[gui] http://127.0.0.1:")
    return p

def req(method="GET", path="/", **form):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=30)
    c.request(method, path, body=urllib.parse.urlencode(form) if method == "POST" else None)
    r = c.getresponse()
    body = r.read().decode()
    c.close()
    assert "S3cret" not in body, form
    return r.status, body

def raw(data):
    with socket.create_connection(("127.0.0.1", port), 10) as s:
        s.sendall(data)
        return int(s.recv(100).split()[1])

for extra in ({"NIDA_GUI_MODE": "bogus"}, {"NIDA_GUI_PORT": "x"}, {"INSTALLER_DIR": str(work)}):
    assert subprocess.run([binary], env={**env, **extra}, capture_output=True, timeout=10).returncode == 1
print("PASS invalid start rejected")

srv = start()
try:
    socks = [l.split()[1] for l in open("/proc/net/tcp").readlines()[1:] if l.split()[3] == "0A"]
    assert [a for a in socks if a.endswith(f":{port:04X}")] == [f"0100007F:{port:04X}"]
    print("PASS loopback only")

    done.write_text("keep\n")
    assert subprocess.run([binary], env=env, capture_output=True, timeout=10).returncode == 1
    assert done.read_text() == "keep\n"
    done.unlink()
    print("PASS second instance leaves files alone")

    idle = socket.create_connection(("127.0.0.1", port))
    assert raw(b"garbage\r\n\r\n") == 400
    assert raw(b"POST / HTTP/1.1\r\nContent-Length: 70000\r\n\r\n") == 413
    assert raw(b"GET / HTTP/1.1\r\nX: " + b"a" * 17000) == 431
    assert req("GET", "/?admin_pass=S3cretAdminPw")[0] == 200
    idle.close()
    print("PASS bad requests and idle client")

    (work / "noprobe").touch()
    assert req("POST", screen="lang", lang="en")[0] == 500
    assert req("POST", screen="confirm")[0] == 500
    (work / "noprobe").unlink()
    assert not cfg.exists() and not done.exists()
    print("PASS probe failure gives 500")

    assert req("POST", screen="lang", action="reboot")[0] == 409
    code, body = req("POST", screen="confirm")
    assert code == 200 and 'class="err"' in body and not cfg.exists() and not done.exists()
    print("PASS invalid start of installation rejected")

    req("POST", screen="disk", disk="/dev/sda")
    req("POST", screen="network", iface="eth0")
    req("POST", screen="system", admin_pass="S3cretAdminPw", pbx_pass="S3cretPbxPw", timezone="Mars/X")
    req("POST", screen="system", admin_pass="S3cretAdminPw", pbx_pass="S3cretPbxPw")
    req("POST", screen="portal")
    cfg.write_text("old")
    (work / "full").unlink()
    codes = []
    ts = [threading.Thread(target=lambda: codes.append(req("POST", screen="confirm")[0])) for _ in range(4)]
    for t in ts: t.start()
    for t in ts: t.join()
    assert sorted(codes) == [200, 409, 409, 409], codes
    assert (work / "full").read_text() == "full\n"
    assert stat.S_IMODE(cfg.stat().st_mode) == 0o600
    assert "S3cretAdminPw" in cfg.read_text() and done.read_text() == "ok\n"
    assert srv.wait(10) == 0
    print("PASS one start, config 0600, server exits")
finally:
    srv.kill()

srv = start(NIDA_GUI_MODE="progress")
assert 'http-equiv="refresh"' in req("POST", screen="confirm")[1]
srv.terminate()
assert srv.wait(10) != 0
srv = start()
assert not done.exists()
srv.terminate()
srv.wait(10)
print("PASS stop and restart")
assert "S3cret" not in log.read_text() and "S3cret" not in (work / "argv").read_text()
print("PASS no secrets in log and argv")
PY

# launch-gui.sh: подтверждение через поддельный браузер, затем отказ сервера.
rm -f "${WORK:?}/run/"*
cp "$BIN" "$I/bin/nida-gui"
printf '#!/bin/sh\nexit 0\n' > "$WORK/stubs/chvt"
cat > "$WORK/stubs/netsurf-fb" <<'EOF'
#!/usr/bin/env python3
import sys, time, urllib.parse, urllib.request
url = sys.argv[-1]
for f in ("screen=disk&disk=/dev/sda", "screen=network&iface=eth0",
          "screen=system&admin_pass=S3cretAdminPw", "screen=confirm"):
    urllib.request.urlopen(url, f.encode()).read()
time.sleep(30)
EOF
chmod +x "$WORK/stubs/"*
export PATH="$WORK/stubs:$PATH" NIDA_FB_SURFACE=ram NIDA_RUN_DIR="$WORK/run" NIDA_NETSURF_GRACE=0.5
NIDA_GUI_PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
export NIDA_GUI_PORT
timeout 30 bash "$I/gui/launch-gui.sh" > "$WORK/launch" 2>&1 && [ -f "$WORK/run/install-config.json" ] \
    && ok "launch-gui collects config" || bad "launch-gui: $(cat "$WORK/launch")"
avail() { INSTALLER_DIR="$I" NIDA_ALLOW_SDL=1 bash -c '. "$INSTALLER_DIR/lib/ui-select.sh"; ui_gui_available'; }
avail && ok "ui-select sees nida-gui" || bad "ui-select"
rm "$I/bin/nida-gui"
! avail && ! timeout 10 bash "$I/gui/launch-gui.sh" > /dev/null 2>&1 && ok "missing binary falls back" || bad "fallback"

[ ! -e "$ROOT/installer/gui/server.py" ] \
    && grep -q 'installer/bin/nida-gui' "$ROOT/scripts/20-live-rootfs.sh" \
    && grep -q 'installer/bin/nida-gui' "$ROOT/scripts/30-initramfs.sh" \
    && grep -q 'nida-gui' "$ROOT/scripts/build.sh" \
    && grep -q 'rm -f /live/opt/nida/installer/bin/nida-gui' "$ROOT/scripts/alpine/20-live-rootfs.sh" \
    && git -C "$ROOT" check-ignore -q installer/bin/nida-gui && ok "build wiring" || bad "build wiring"
exit "$fail"
