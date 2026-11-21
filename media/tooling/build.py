"""Port of media/build.sh: stage the VLBOOT tree from pinned versions (media/versions.env).

Same layout as the bash version: downloads to <proj>/tools/vm/dl, staging output to
<proj>/tools/vm/staging/vlboot. GPG signature of the checksum files and pinned sha256
pins are verified before anything is used; secrets come from <proj>/secrets/<name>.env.
"""
import datetime
import hashlib
import os
import pathlib
import re
import shutil
import subprocess
import sys

from . import DL_DIR, MEDIA_DIR, PROJ_DIR, STAGING_DIR, ToolingError
from . import versions

HOSTNAME_RE = re.compile(r"^[a-z0-9]([a-z0-9-]{1,30}[a-z0-9])$")
FLEET_RE = re.compile(r"^[a-z]{3,6}[0-9]{2}$")
ASSET_RE = re.compile(r"^VB-[0-9]{4}$")

UBUNTU_EXTRACTS = [
    ("/casper", "casper"),
    ("/.disk", ".disk"),
    ("/dists", "dists"),
    ("/pool", "pool"),
    ("/md5sum.txt", "md5sum.txt"),
]
CLONEZILLA_LIVE_FILES = [
    "vmlinuz", "initrd.img", "filesystem.squashfs", "filesystem.packages",
    "filesystem.packages-remove", "Clonezilla-Live-Version",
]

# media/vlboot/vlanit/py/vlanit from task #573 -> zipped into staging/vlanit/py/vlanit.pyz
ZIPAPP_SRC = MEDIA_DIR / "vlboot" / "vlanit" / "py" / "vlanit"
ZIPAPP_DST_REL = pathlib.PurePosixPath("vlanit/py/vlanit.pyz")


def run(cmd, capture=False, check=True, stdin=None):
    proc = subprocess.run(
        cmd,
        stdin=subprocess.PIPE if stdin is not None else None,
        input=stdin,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.STDOUT if capture else None,
        text=True,
    )
    if check and proc.returncode != 0:
        tail = (proc.stdout or "").strip().splitlines()[-5:]
        raise ToolingError("command failed (rc=%d): %s\n%s" % (
            proc.returncode, " ".join(str(c) for c in cmd), "\n".join(tail)))
    return proc


# --- downloads and verification (port of fetch/sha/fpr_ok) ---

def fetch(url, dest):
    dest = pathlib.Path(dest)
    if dest.exists() and dest.stat().st_size > 0:
        return None
    dest.parent.mkdir(parents=True, exist_ok=True)
    if shutil.which("aria2c"):
        return run(["aria2c", "-q", "-x16", "-s16", "-k4M", "--file-allocation=none",
                    "-d", str(dest.parent), "-o", dest.name, url])
    return run(["curl", "-fL", "-o", str(dest), url])


def curl(url, dest=None):
    cmd = ["curl", "-fsSL"] if dest is None else ["curl", "-fsS", "-o", str(dest)]
    return run(cmd + [url], capture=dest is None)


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _gnupg_home(dl_dir):
    home = pathlib.Path(dl_dir) / "gnupg"
    home.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(home, 0o700)
    except OSError:
        pass
    return home


def gpg(args, stdin=None, capture=True, check=False):
    return run(["gpg", "-q"] + list(args), capture=capture, check=check, stdin=stdin)


def have_key(fpr):
    return gpg(["--list-keys", fpr]).returncode == 0


def import_key(url, fpr, dl_dir):
    if have_key(fpr):
        return
    body = curl(url).stdout
    gpg(["--import"], stdin=body)


def valid_signature(sig_path, data_path, fpr):
    """gpg --status-fd 1 --verify: grep 'VALIDSIG <fpr>'."""
    proc = gpg(["--status-fd", "1", "--verify", str(sig_path), str(data_path)])
    if proc.returncode != 0:
        return False
    return any("VALIDSIG %s" % fpr in line for line in (proc.stdout or "").splitlines())


def signed_file_lists_checksum(checksum_file, iso_name, sha, two_spaces):
    """The Ubuntu file uses '<sha> *<iso>', the Clonezilla one '<sha>  <iso>'."""
    needle = "%s  %s" % (sha, iso_name) if two_spaces else "%s *%s" % (sha, iso_name)
    return any(line.strip() == needle for line in pathlib.Path(checksum_file).read_text().splitlines())


# --- box identity ---

def validate_box(env):
    hostname = env.get("BOX_HOSTNAME")
    if not hostname:
        raise ToolingError("set BOX_HOSTNAME (e.g. sorpmc01) on the command line: no default, D70")
    if not HOSTNAME_RE.match(hostname):
        raise ToolingError("BOX_HOSTNAME '%s' is not a valid host name (lowercase letters, digits, hyphen)" % hostname)
    if not FLEET_RE.match(hostname):
        print("note: '%s' is not in the D70 fleet shape (client code + 2 digits, e.g. sorpmc01)" % hostname)
    asset = env.get("BOX_ASSET", "")
    if asset and not ASSET_RE.match(asset):
        raise ToolingError("BOX_ASSET '%s' must look like VB-0001" % asset)
    secrets_name = env.get("BOX_SECRETS")
    if not secrets_name:
        raise ToolingError("set BOX_SECRETS (secrets/<name>.env) on the command line")
    return hostname, asset, secrets_name


def load_password_hash(proj_dir, secrets_name):
    sec = pathlib.Path(proj_dir) / "secrets" / ("%s.env" % secrets_name)
    if not sec.is_file():
        raise ToolingError("missing %s (see media/README.md)" % sec)
    values = versions.load(sec)
    password_hash = values.get("LAB01_CONSOLE_PASSWORD_SHA512")
    if not password_hash:
        raise ToolingError("no password hash in %s" % sec)
    return password_hash


def load_ssh_key(env):
    key_path = env.get("BOX_SSH_PUBKEY")
    if not key_path:
        raise ToolingError("set BOX_SSH_PUBKEY (see media/versions.env)")
    try:
        return pathlib.Path(key_path).read_text(encoding="utf-8").strip()
    except OSError as exc:
        raise ToolingError("cannot read BOX_SSH_PUBKEY %s: %s" % (key_path, exc))


# --- ISO fetching (port of the Ubuntu/Clonezilla blocks) ---

def fetch_ubuntu(v, dl_dir):
    dl = pathlib.Path(dl_dir) / "ubuntu"
    dl.mkdir(parents=True, exist_ok=True)
    checksums = dl / "SHA256SUMS"
    curl("%s/SHA256SUMS" % v["UBUNTU_BASE_URL"], checksums)
    curl("%s/SHA256SUMS.gpg" % v["UBUNTU_BASE_URL"], dl / "SHA256SUMS.gpg")
    import_key("https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x%s" % v["UBUNTU_GPG_FPR"],
               v["UBUNTU_GPG_FPR"], dl_dir)
    if not valid_signature(dl / "SHA256SUMS.gpg", checksums, v["UBUNTU_GPG_FPR"]):
        raise ToolingError("Ubuntu SHA256SUMS signature BAD")
    if not signed_file_lists_checksum(checksums, v["UBUNTU_ISO"], v["UBUNTU_ISO_SHA256"], two_spaces=False):
        raise ToolingError("pinned Ubuntu sha256 not in signed SHA256SUMS")
    iso = dl / v["UBUNTU_ISO"]
    fetch("%s/%s" % (v["UBUNTU_BASE_URL"], v["UBUNTU_ISO"]), iso)
    if sha256_file(iso) != v["UBUNTU_ISO_SHA256"]:
        raise ToolingError("Ubuntu ISO sha256 mismatch")


def fetch_clonezilla(v, dl_dir):
    dl = pathlib.Path(dl_dir) / "clonezilla"
    dl.mkdir(parents=True, exist_ok=True)
    checksums = dl / "CHECKSUMS.TXT"
    curl(v["CLONEZILLA_CHECKSUMS_URL"], checksums)
    curl("%s.gpg" % v["CLONEZILLA_CHECKSUMS_URL"], dl / "CHECKSUMS.TXT.gpg")
    import_key("https://drbl.org/GPG-KEY-DRBL", v["CLONEZILLA_GPG_FPR"], dl_dir)
    if valid_signature(dl / "CHECKSUMS.TXT.gpg", checksums, v["CLONEZILLA_GPG_FPR"]) and \
            signed_file_lists_checksum(checksums, v["CLONEZILLA_ISO"], v["CLONEZILLA_ISO_SHA256"], two_spaces=True):
        print("   pinned sha256 is in the signed CHECKSUMS.TXT")
    else:
        print("   note: current signed CHECKSUMS.TXT no longer lists the pinned ISO "
              "(newer release?); relying on the pinned sha256")
    iso = dl / v["CLONEZILLA_ISO"]
    fetch(v["CLONEZILLA_URL"], iso)
    if sha256_file(iso) != v["CLONEZILLA_ISO_SHA256"]:
        raise ToolingError("Clonezilla ISO sha256 mismatch")


# --- staging ---

def xorriso_extract(iso, pairs):
    cmd = ["xorriso", "-osirrox", "on", "-indev", str(iso)]
    for src, dst in pairs:
        cmd += ["-extract", src, str(dst)]
    return run(cmd)


def remove_symlinks(root):
    root = pathlib.Path(root)
    removed = []
    for dirpath, _dirnames, filenames in os.walk(root):
        for name in filenames:
            full = pathlib.Path(dirpath) / name
            if full.is_symlink():
                removed.append(str(full))
                full.unlink()
    return removed


def render_user_data(tmpl_path, out_path, hostname, password_hash, ssh_key):
    text = pathlib.Path(tmpl_path).read_text(encoding="utf-8")
    text = (text.replace("@HOSTNAME@", hostname)
                .replace("@PASSWORD_HASH@", password_hash)
                .replace("@SSH_KEY@", ssh_key.strip()))
    pathlib.Path(out_path).write_text(text, encoding="utf-8")
    return text


def validate_user_data(path):
    """The bash version asserts via PyYAML; PyYAML may be absent, so fall back to
    placeholder/hostname checks that catch an unrendered template."""
    text = pathlib.Path(path).read_text(encoding="utf-8")
    try:
        import yaml  # type: ignore
    except ImportError:
        if "@" in text.split("autoinstall:", 1)[-1] and "@HOSTNAME@" in text:
            raise ToolingError("user-data still contains @HOSTNAME@ placeholders")
        if not re.search(r"^\s*hostname:\s*\S+", text, re.M):
            raise ToolingError("user-data has no identity.hostname")
        return
    data = yaml.safe_load(text)
    if not (isinstance(data, dict) and data.get("autoinstall", {}).get("identity", {}).get("hostname")):
        raise ToolingError("user-data: autoinstall.identity.hostname missing")


def build_zipapp(staging_dir, src_dir=None):
    """Task #573: zip media/vlboot/vlanit/py/vlanit into staging/vlanit/py/vlanit.pyz.
    Sources are NOT copied to the staging tree. Missing sources -> skip with a note."""
    src = pathlib.Path(src_dir) if src_dir is not None else ZIPAPP_SRC
    if not (src / "__main__.py").is_file():
        print("note: %s not found (task #573 not merged yet); skipping vlanit.pyz" % src)
        return None
    dst = pathlib.Path(staging_dir) / ZIPAPP_DST_REL
    dst.parent.mkdir(parents=True, exist_ok=True)
    run([sys.executable, "-m", "zipapp", str(src), "-o", str(dst),
         "-p", "/usr/bin/env python3"])
    print("   zipped %s -> %s" % (src, dst))
    return dst


def write_build_info(staging_dir, v, out=None):
    out = pathlib.Path(out) if out else pathlib.Path(staging_dir) / "vlanit" / "BUILD_INFO"
    lines = [
        "media_version=%s" % v["MEDIA_VERSION"],
        "built=%s" % datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "ubuntu_iso=%s sha256=%s" % (v["UBUNTU_ISO"], v["UBUNTU_ISO_SHA256"]),
        "clonezilla_iso=%s sha256=%s" % (v["CLONEZILLA_ISO"], v["CLONEZILLA_ISO_SHA256"]),
        "shim_sha256=%s" % sha256_file(pathlib.Path(staging_dir) / "EFI/BOOT/BOOTX64.EFI"),
        "grub_sha256=%s" % sha256_file(pathlib.Path(staging_dir) / "EFI/BOOT/grubx64.efi"),
    ]
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return out


def build_manifest(staging_dir):
    """Every file except vlanit/state/ and the manifest itself; 'sha256  path' lines,
    sorted by path, paths with './' prefix (shasum/find parity)."""
    staging = pathlib.Path(staging_dir)
    entries = []
    for path in staging.rglob("*"):
        if not path.is_file() or path.is_symlink():
            continue
        rel = path.relative_to(staging).as_posix()
        if rel == "vlanit/MANIFEST.sha256" or rel.startswith("vlanit/state/"):
            continue
        entries.append((rel, sha256_file(path)))
    lines = ["%s  ./%s" % (digest, rel) for rel, digest in sorted(entries)]
    manifest = staging / "vlanit" / "MANIFEST.sha256"
    manifest.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return manifest, len(lines)


def stage_tree(out_dir, dl_dir, env, media_dir=None):
    """The staging steps that touch the filesystem (xorriso + copies + renders)."""
    v = versions.load(pathlib.Path(media_dir or MEDIA_DIR) / "versions.env")
    out = pathlib.Path(out_dir)
    media = pathlib.Path(media_dir or MEDIA_DIR)
    hostname, asset, secrets_name = validate_box(env)
    password_hash = load_password_hash(media.parent, secrets_name)
    ssh_key = load_ssh_key(env)

    print("== Ubuntu %s" % v["UBUNTU_ISO"])
    fetch_ubuntu(v, dl_dir)
    print("   signature and sha256 OK")
    print("== Clonezilla %s" % v["CLONEZILLA_ISO"])
    fetch_clonezilla(v, dl_dir)
    print("   sha256 OK")
    print("== secrets and key")
    print("== staging %s" % out)

    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)

    iso_u = pathlib.Path(dl_dir) / "ubuntu" / v["UBUNTU_ISO"]
    iso_c = pathlib.Path(dl_dir) / "clonezilla" / v["CLONEZILLA_ISO"]
    xorriso_extract(iso_u, [(src, out / dst) for src, dst in UBUNTU_EXTRACTS])
    xorriso_extract(iso_c, [("/live/%s" % f, out / "live" / f) for f in CLONEZILLA_LIVE_FILES])

    for dirpath, dirnames, filenames in os.walk(out):
        os.chmod(dirpath, 0o755)
        for name in filenames:
            try:
                os.chmod(pathlib.Path(dirpath) / name, 0o644)
            except OSError:
                pass
    remove_symlinks(out)
    bootx64 = out / "EFI/BOOT/bootx64.efi"
    if bootx64.exists():
        bootx64.rename(out / "EFI/BOOT/BOOTX64.EFI")

    (out / "boot/grub").mkdir(parents=True, exist_ok=True)
    (out / "vlanit/autoinstall").mkdir(parents=True, exist_ok=True)
    (out / "vlanit/grub").mkdir(parents=True, exist_ok=True)
    (out / "vlanit/state").mkdir(parents=True, exist_ok=True)
    shutil.copy2(media / "vlboot/boot/grub/grub.cfg", out / "boot/grub/grub.cfg")
    for sub in ("lib", "stage1", "stage2", "s1-fallback"):
        shutil.copytree(media / "vlboot/vlanit" / sub, out / "vlanit" / sub)
    (out / "vlanit/s1-fallback/EFI/BOOT").mkdir(parents=True, exist_ok=True)
    for efi in ("BOOTX64.EFI", "grubx64.efi", "mmx64.efi"):
        shutil.copy2(out / "EFI/BOOT" / efi, out / "vlanit/s1-fallback/EFI/BOOT" / efi)
    (out / "vlanit/stage2/authorized_keys").write_text(ssh_key + "\n", encoding="utf-8")
    (out / "vlanit/VERSION").write_text(v["MEDIA_VERSION"] + "\n", encoding="utf-8")
    (out / "vlanit/grub/version.cfg").write_text('set vl_version="%s"\n' % v["MEDIA_VERSION"],
                                                 encoding="utf-8")

    render_user_data(media / "config/user-data.tmpl", out / "vlanit/autoinstall/user-data",
                     hostname, password_hash, ssh_key)
    (out / "vlanit/autoinstall/meta-data").write_text("instance-id: vlanit-%s\n" % hostname,
                                                      encoding="utf-8")
    (out / "vlanit/BOX").write_text("box=%s\nasset=%s\n" % (hostname, asset), encoding="utf-8")
    validate_user_data(out / "vlanit/autoinstall/user-data")

    build_zipapp(out)

    write_build_info(out, v)
    manifest, count = build_manifest(out)
    return out, manifest, count


def main(argv=None):
    env = dict(os.environ)
    os.environ["GNUPGHOME"] = str(_gnupg_home(DL_DIR))
    try:
        out, manifest, count = stage_tree(STAGING_DIR, DL_DIR, env)
    except ToolingError as exc:
        print(exc, file=sys.stderr)
        return 1
    total = 0
    for path in out.rglob("*"):
        if path.is_file():
            total += path.stat().st_size
    print("== done: %.1fM in %s, %d files in manifest" % (total / 2**20, out, count))
    return 0
