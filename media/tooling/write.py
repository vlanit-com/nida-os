"""Port of media/scripts/write-stick.sh: first write of the VLANit boot media to the Netac stick.

Touches ONLY: a new FAT32 partition "VLBOOT" in the free space after US9, and a new folder
/Volumes/US9/VLANIT. Never formats or renames s1 (EFI) / s2 (US9). Flow mirrors the bash:
guard -> snapshot before -> addPartition -> guard -> rsync staging -> remount -> sha256
read-back against the manifest -> US9/VLANIT folders -> snapshot after -> diff.
"""
import datetime
import os
import pathlib
import shutil
import subprocess
import time

from . import MEDIA_DIR, US9_MOUNT, ToolingError
from . import guard, macos, snapshot, versions

VLBOOT_PREFIX = "/Volumes/VLBOOT"


def preflight(staging_dir):
    staging = pathlib.Path(staging_dir)
    if not (staging / "vlanit" / "MANIFEST.sha256").is_file():
        raise ToolingError("no staging build, run media/build.sh")
    if (staging / "vlanit" / "grub" / "test.cfg").is_file():
        raise ToolingError("staging contains test.cfg, refusing")
    return staging


# --- shared with refresh.py ---

def rsync_copy(src_dir, dst_dir, flags, excludes=()):
    cmd = ["rsync"] + list(flags)
    for pattern in excludes:
        cmd += ["--exclude", pattern]
    cmd += [str(src_dir).rstrip("/") + "/", str(dst_dir).rstrip("/") + "/"]
    return macos.run(cmd, capture=True)


def delete_appledouble(root):
    root = pathlib.Path(root)
    removed = 0
    for dirpath, _dirnames, filenames in os.walk(root):
        for name in filenames:
            if name.startswith("._"):
                try:
                    (pathlib.Path(dirpath) / name).unlink()
                    removed += 1
                except OSError:
                    pass
    return removed


def sync_disks():
    subprocess.run(["sync"])


def mount_vlboot(vlb_dev):
    """Mount VLBOOT if unmounted; returns (mount_point, was_already_mounted)."""
    info = macos.diskutil_info(vlb_dev)
    mnt = macos.mount_point(info)
    if mnt:
        return mnt, True
    macos.diskutil_mount(vlb_dev)
    mnt = macos.mount_point(macos.diskutil_info(vlb_dev))
    if not mnt:
        raise ToolingError("%s mounted but no MountPoint in diskutil info" % vlb_dev)
    return mnt, False


def check_mount_point(mnt):
    if not str(mnt).startswith(VLBOOT_PREFIX):
        raise ToolingError("unexpected mount point %s" % mnt)


def readback_manifest(mnt, media_dir, log_name="stick_readback.txt"):
    """shasum -c vlanit/MANIFEST.sha256 on the device after a remount (drop the cache)."""
    proc = subprocess.run(["shasum", "-a", "256", "-c", "vlanit/MANIFEST.sha256"],
                          cwd=str(mnt), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    out_path = pathlib.Path(media_dir) / log_name
    out_path.write_text(proc.stdout or "", encoding="utf-8")
    lines = (proc.stdout or "").splitlines()
    ok = sum(1 for line in lines if line.endswith(": OK"))
    not_ok = len(lines) - ok
    return proc.returncode == 0, ok, not_ok, out_path


def remount(vlb_dev):
    macos.diskutil_unmount(vlb_dev)
    macos.diskutil_mount(vlb_dev)
    mnt = macos.mount_point(macos.diskutil_info(vlb_dev))
    if not mnt:
        raise ToolingError("%s has no MountPoint after remount" % vlb_dev)
    return mnt


def rotate_snapshot(media_dir, name):
    target = pathlib.Path(media_dir) / name
    if target.is_file():
        ts = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
        first = target.with_name("stick_before_first_%s.txt" % ts)
        shutil.copy2(target, first)
        return first
    return None


# --- write flow ---

def vlboot_device(disk):
    part = macos.find_partition(macos.diskutil_list(disk), disk, "VLBOOT")
    if not part:
        raise ToolingError("VLBOOT partition not found on %s" % disk)
    return part.get("DeviceIdentifier")


def write_stick(staging_dir=None, media_dir=None):
    media = pathlib.Path(media_dir or MEDIA_DIR)
    staging = preflight(staging_dir or (media.parent / "tools/vm/staging/vlboot"))
    v = versions.load(media / "versions.env")

    disk = guard.find_stick(verbose=True)
    print("stick: %s" % disk)
    listing = macos.diskutil_list(disk)
    if macos.find_partition(listing, disk, "VLBOOT"):
        raise ToolingError("VLBOOT already exists on %s; use 'python3 -m tooling refresh'" % disk)
    # `diskutil list -plist` does not expose free space; show the current layout instead
    print("layout: %s" % "; ".join(
        "%s=%s" % (p.get("DeviceIdentifier"), p.get("VolumeName") or p.get("Content") or "?")
        for p in _partitions_of(listing, disk)))

    rotate_snapshot(media, "stick_before.txt")
    snapshot.take_guarded_snapshot(media / "stick_before.txt")

    disk = guard.find_stick()                      # re-verify right before the write
    print("adding VLBOOT (%s, FAT32) after %ss2" % (v["VLBOOT_SIZE"], disk))
    macos.diskutil_addpartition("%ss2" % disk, "MS-DOS FAT32", "VLBOOT", v["VLBOOT_SIZE"])
    time.sleep(3)

    disk = guard.find_stick()                      # US9/EFI fingerprints must be unchanged
    vlb_dev = vlboot_device(disk)
    if vlb_dev != "%ss3" % disk:
        raise ToolingError("VLBOOT is %s, expected %ss3: STOP" % (vlb_dev, disk))
    mnt, _already = mount_vlboot(vlb_dev)
    check_mount_point(mnt)
    print("VLBOOT mounted at %s" % mnt)

    guard.find_stick()
    pathlib.Path(mnt, ".metadata_never_index").touch(exist_ok=True)
    rsync_copy(staging, mnt, ["-rt", "--exclude", ".DS_Store"])
    delete_appledouble(mnt)
    sync_disks()

    mnt = remount(vlb_dev)                          # read back from the device, not the cache
    ok, ok_n, bad_n, rb_path = readback_manifest(mnt, media)
    print("read-back: %s (%d OK, %d not OK) -> %s" % ("OK" if ok else "FAIL", ok_n, bad_n, rb_path))

    guard.find_stick()
    us9 = pathlib.Path(US9_MOUNT)
    if not us9.is_dir():
        raise ToolingError("US9 not mounted")
    for sub in ("images", "machines", "install-logs"):
        (us9 / "VLANIT" / sub).mkdir(parents=True, exist_ok=True)
    (us9 / "VLANIT" / "README.txt").write_text(readme_text(v["MEDIA_VERSION"]), encoding="utf-8")
    delete_appledouble(us9 / "VLANIT")
    sync_disks()

    snapshot.take_guarded_snapshot(media / "stick_after.txt")
    diff_lines = snapshot.diff_snapshots(media / "stick_before.txt", media / "stick_after.txt",
                                         media / "stick_diff.txt")
    print("diff lines: %d -> %s" % (diff_lines, media / "stick_diff.txt"))
    if not ok:
        raise ToolingError("read-back FAILED, see %s" % rb_path)
    print("done")
    return True


def _partitions_of(listing, disk):
    for entry in macos.all_disks(listing):
        if entry.get("DeviceIdentifier") == disk:
            return macos.partitions(entry)
    return []


def readme_text(media_version):
    now = datetime.datetime.now().astimezone().strftime("%Y-%m-%d %H:%M %z")
    return (
        "VLANit boot stick data folder (created %s, media %s).\n"
        "images/<machine>/       Clonezilla images of the internal disk + backup.ok (stage 1)\n"
        "machines/<machine>/     firmware facts per run: MSDM key table, dmidecode, disks, NIC MACs\n"
        "install-logs/<machine>/ installer logs (stage 2), gate refusals\n"
        "The boot files live on the separate VLBOOT partition. Nothing else on this volume is used.\n"
    ) % (now, media_version)


def main(argv=None):
    try:
        write_stick()
    except ToolingError as exc:
        print(exc, file=__import__("sys").stderr)
        return 1
    return 0
