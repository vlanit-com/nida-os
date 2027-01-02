#!/usr/bin/env python3
"""Сценарии HTTP-контракта GUI установщика (#145).

drive.py <root> <workdir> <outdir> <server command...>
Ответы записаны с installer/gui/server.py до переноса на Rust.
Исключение: ответы на POST в finish.txt (намеренное отличие, см.
docs/specs/rust-nida-gui.md).
"""
import http.client
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import time
import urllib.parse
from pathlib import Path

root, work, out = (Path(a) for a in sys.argv[1:4])
cmd = sys.argv[4:]
out.mkdir(parents=True, exist_ok=True)
inst, run, fake = work / "inst", work / "run", work / "fake"

HW = {"cpu": "Test <CPU> & Co", "cores": 4, "ram_mb": 8192, "boot_mode": "UEFI",
      "interfaces": ["eth0", "eth1"], "warnings": "", "tpm_present": True,
      "tpm_usable": True, "tpm_reason": "TPM 2.0 is available"}
DISKS = {"disks": [
    {"dev": "/dev/sda", "size_bytes": 53687091200, "size_gib": 50.0, "tran": "sata", "model": "Disk \"A\""},
    {"dev": "/dev/sdb", "size_bytes": 1000204886016, "size_gib": 931.5, "tran": "", "model": "unknown"}]}
IFACES = {"interfaces": [{"name": "eth0", "mac": "00:11:22:33:44:55"}, {"name": "eth1", "mac": ""}]}


def put(path, data):
    path.write_text(data if isinstance(data, str) else json.dumps(data), encoding="utf-8")


def setup():
    shutil.rmtree(work, ignore_errors=True)
    for d in (inst / "bin", inst / "lib", run, fake):
        d.mkdir(parents=True)
    for d in ("gui", "branding", "i18n"):
        shutil.copytree(root / "installer" / d, inst / d)
    # Выбор подсказки зависит от /opt/nida/nida-onboard на хосте.
    for f in (inst / "i18n").glob("*.json"):
        cat = json.loads(f.read_text(encoding="utf-8"))
        cat["portal.hint_client"] = cat["portal.hint"]
        put(f, cat)
    for f in ("screens.yaml", "portal-url.default"):
        shutil.copy(root / "installer" / f, inst / f)
    put(inst / "bin/nida-probe", f'#!/bin/sh\ncat "{fake}/$1.json"\n')
    (inst / "bin/nida-probe").chmod(0o755)
    # Подменённая проверка: фиксирует scope и окружение, правила здесь не нужны.
    put(inst / "lib/validate.sh", f'''cat >/dev/null
echo "scope=$1 lang=$INSTALL_LANG mirror=$MIRROR_REQUIRED boot=${{HW_BOOT_MODE:-}}" >> "{fake}/calls"
if [ -f "{fake}/reject" ]; then
  echo '{{"errors":[{{"message":"rejected <'$1'> & more"}}]}}'; exit 1
fi
[ -f "{fake}/broken" ] && exit 2
exit 0
''')
    put(fake / "hardware.json", HW)
    put(fake / "disks.json", DISKS)
    put(fake / "ifaces.json", IFACES)


class S:
    def __init__(self, name, mode="collect", **env):
        self.name, self.log = name, []
        self.static = Path(env.get("NIDA_GUI_STATIC", inst / "gui/static"))
        brand = env.get("NIDA_BRANDING") or env.get("VLANIT_BRANDING") or "nida"
        self.brand = inst / "branding" / brand
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]
        e = {k: v for k, v in os.environ.items()
             if k not in ("INSTALL_LANG", "NIDA_LANG", "NIDA_BRANDING", "VLANIT_BRANDING",
                          "HW_BOOT_MODE", "NIDA_GUI_STATIC")}
        e.update(INSTALLER_DIR=str(inst), NIDA_RUN_DIR=str(run), NIDA_GUI_PORT=str(self.port),
                 NIDA_GUI_MODE=mode, **env)
        self.p = subprocess.Popen(cmd, env=e, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(100):
            try:
                socket.create_connection(("127.0.0.1", self.port), 0.2).close()
                return
            except OSError:
                time.sleep(0.05)
        raise SystemExit(f"{name}: server did not start")

    def req(self, method, path="/", body=None):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        c.request(method, path, body=body)
        r = c.getresponse()
        data = r.read()
        ctype = r.getheader("Content-Type")
        c.close()
        self.log.append(f"### {method} {path} {body or ''}".rstrip())
        if r.status != 200:
            self.log.append(f"{r.status}")
            return
        assert int(r.getheader("Content-Length")) == len(data)
        self.log.append(f"{r.status} {ctype}")
        if path.startswith(("/static/", "/branding/")):
            kind, rel = path[1:].split("/", 1)
            base = self.static if kind == "static" else self.brand
            assert data == (base / rel.lstrip("/")).read_bytes(), path
            self.log.append("file content")
        else:
            html = data.decode()
            if self.name != "brand-custom":
                # Палитра репозитория не входит в контракт сервера.
                html = re.sub(r"<style>:root \{.*?</style>", "<style>BRAND</style>", html, flags=re.S)
            self.log.append(html)
        self.calls()

    def calls(self):
        f = fake / "calls"
        if f.exists():
            self.log.append("validate: " + f.read_text().strip())
            f.unlink()

    def get(self, path="/"):
        self.req("GET", path)

    def post(self, screen=None, **kw):
        if screen:
            kw = {"screen": screen, **kw}
        self.req("POST", "/", urllib.parse.urlencode(kw))

    def files(self):
        for f in sorted(run.iterdir()):
            text = f.read_text(encoding="utf-8")
            if f.name == "install-config.json":
                text = json.dumps(json.loads(text), sort_keys=True, ensure_ascii=False, indent=1)
            self.log.append(f"--- {f.name}\n{text}")

    def done(self, exits=False):
        self.files()
        if exits:
            self.log.append(f"exit {self.p.wait(10)}")
        else:
            time.sleep(0.05)
            self.log.append("running" if self.p.poll() is None else "exited")
            self.p.terminate()
            self.p.wait(10)
        (out / f"{self.name}.txt").write_text("\n".join(self.log) + "\n", encoding="utf-8")


def walk(s, lang="en"):
    s.get()
    s.post("lang", lang=lang, action="next")
    s.post("hardware", action="next")
    s.post("disk", disk="/dev/sda", mirror_mode="single", mirror_disk="/dev/sdb")
    s.post("network", iface=" eth0 ", net_mode="dhcp", net_addr="", net_gw="", net_dns="9.9.9.9")
    s.post("system", hostname="pbx", admin_user="ops", admin_pass="S3cretAdminPw", ssh="yes",
           timezone="UTC", pbx_name="PBX", pbx_pass="")
    s.post("wireguard", wg="no", wg_addr="10.66.66.1/24", wg_port="51820")
    s.post("portal", portal_skip="yes", portal_url="")


setup()
s = S("routes")
for p in ("/", "/?x=1", "/unknown", "/progress", "/progress?x=1", "/static/style.css",
          "/static//logo.png", "/static/disk-scheme.svg", "/static/", "/static/nope",
          "/static/../../screens.yaml", "/static/..", "/branding/logo.png",
          "/branding/theme.css", "/branding/branding.yaml", "/branding/../nida/logo.png"):
    s.get(p)
s.req("PUT")
s.req("HEAD")
s.req("DELETE")
s.req("POST", "/elsewhere", "screen=nope&action=next")
s.post()
s.post("lang", action="back")
s.req("POST", "/", "screen=lang&lang=ru&lang=en&&flag")
s.req("POST", "/", "screen=hardware&action=next&x=%zz%4")
s.post("system", hostname="%41+b&c=d'\"<>", admin_pass="S3cretAdminPw", pbx_pass="S3cretPbxPw")
s.post("wireguard", action="back")
s.done()

setup()
put(run / "gui-done", "stale\n")
s = S("flow-en")
s.files()
walk(s)
s.post("confirm", action="next")
s.done(exits=True)

setup()
s = S("flow-ru")
s.post("lang", lang="ru")
s.post("hardware")
s.post("disk", disk="/dev/sda", mirror_mode="raid1", mirror_disk="/dev/sdb")
s.post("network", action="back")
s.post("disk", disk="/dev/sda", mirror_mode="raid1", mirror_disk="/dev/sdb")
s.post("network", iface="eth1", net_mode="static", net_addr=" 10.0.0.2/24 ", net_gw="10.0.0.1", net_dns="1.1.1.1")
s.post("system", action="back")
s.post("system", hostname=" узел ", admin_user=" ops ", admin_pass="S3cretAdminPw", ssh="no",
       timezone=" Europe/Moscow ", pbx_name="АТС", pbx_pass="S3cretPbxPw")
s.post("wireguard", action="back")
s.post("system", hostname="узел", admin_user="ops", admin_pass="", ssh="no",
       timezone="Europe/Moscow", pbx_name="АТС", pbx_pass="S3cretPbxPw")
s.post("wireguard", wg="yes", wg_addr="10.9.0.1/24", wg_port="51999")
s.post("portal", action="back")
s.post("portal", portal_skip="no", portal_url=" https://p.example/?a=1&b=2 ")
s.post("confirm", action="back")
s.post("portal", portal_skip="no", portal_url="https://p.example/")
s.post("confirm")
s.done(exits=True)

setup()
s = S("defaults")
s.post("lang")
s.post("disk")
s.post("network")
s.post("system", hostname="  ", admin_user=" ", timezone="  ")
s.post("wireguard", wg_addr=" ", wg_port=" ")
s.post("portal", portal_skip="maybe")
s.post("confirm")
s.done(exits=True)

setup()
s = S("errors")
put(fake / "reject", "")
s.post("hardware")
s.post("disk", disk="/dev/sda", mirror_mode="raid1", mirror_disk="/dev/sdb")
s.post("network", iface="eth1", net_mode="static", net_addr="x", net_dns="")
s.post("system", hostname="h", admin_pass="S3cretAdminPw", pbx_pass="S3cretPbxPw", ssh="no")
s.post("wireguard", wg="yes", wg_port="abc")
s.post("confirm")
s.get()
s.files()
(fake / "reject").unlink()
put(fake / "broken", "")
s.post("confirm")
s.post("confirm", action="back")
s.done()

setup()
s = S("probe-variants", INSTALL_LANG="ru_RU.UTF-8")
for hw in ({**HW, "warnings": "Low <RAM>", "tpm_usable": False, "tpm_reason": "TPM 2.0 did not answer tpm2_getcap"},
           {**HW, "tpm_usable": False, "tpm_reason": "custom reason"},
           {**HW, "tpm_usable": False, "tpm_reason": ""},
           {"boot_mode": "BIOS", "interfaces": []}):
    put(fake / "hardware.json", hw)
    s.post("hardware", action="back")
    s.post("lang", lang="ru")
    s.post("portal")
put(fake / "disks.json", {"disks": []})
put(fake / "ifaces.json", {"interfaces": []})
s.post("hardware")
s.post("disk")
put(fake / "disks.json", {"disks": DISKS["disks"][:1]})
s.post("hardware")
s.done()

setup()
b = inst / "branding/acme"
b.mkdir()
put(b / "branding.yaml", '''# comment
product_name: 'Acme & "Co"'  # tail
logo: logo.png
colors:
    bg: "#101010"   # dark
    accent: red
    card: ""
    muted: 'rgb(1, 2, 3)'
''')
s = S("brand-custom", NIDA_BRANDING="acme")
s.get()
put(b / "logo.png", "png")
put(b / "theme.css", ".x{content:'$body'}\n")
s.get()
s.get("/branding/logo.png")
s.done()

setup()
s = S("brand-compat", VLANIT_BRANDING="default", NIDA_LANG="ru")
s.get()
s.get("/branding/branding.yaml")
s.done()

setup()
shutil.rmtree(inst / "branding")
(inst / "gui/templates/layout.html").unlink()
(inst / "portal-url.default").unlink()
st = work / "static"
st.mkdir()
put(st / "logo.svg", "<svg/>")
put(st / "disk-scheme.svg", "<svg/>")
put(run / "lang", "ru\n")
s = S("fallback", NIDA_BRANDING="missing", NIDA_GUI_STATIC=str(st))
s.get()
s.get("/static/logo.svg")
s.post("hardware")
s.post("wireguard")
s.done()

setup()
put(inst / "screens.yaml", '''screens:
- id: hardware
  phase: collect
- id: disk
  enabled: false
  phase: collect
- id: lang
  enabled: true
  phase: collect
- id: confirm
  phase: collect
- id: progress
  phase: progress
''')
s = S("screens")
s.get()
s.post()
s.post("lang")
s.post("confirm", action="back")
s.post("disk")
s.post("confirm")
s.done(exits=True)

setup()
s = S("progress", mode="progress")
s.get()
for p in ('{"percent":42,"text":"Copy <x>"}', '{"percent":0,"text":""}', '{"percent":-5,"text":"neg"}',
          '{"percent":"17","text":"str"}', '{"percent":33.7}', "{broken", ""):
    put(run / "progress.json", p)
    s.get()
    s.get("/progress")
put(run / "progress.json", '{"percent":100,"text":"done"}')
s.get()
put(run / "finish.txt", "Done <ok> & 'fine'\n")
s.get()
s.post("finish", action="reboot")
s.done()

setup()
put(run / "finish.txt", "Готово\n")
s = S("finish", mode="finish", INSTALL_LANG="ru")
s.get()
s.post("finish", action="next")
s.files()
s.post("finish", action="reboot")
s.done()
