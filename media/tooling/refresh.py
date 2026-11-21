"""Port of media/scripts/refresh-stick.sh: update the VLBOOT partition from a fresh staging.

Only files whose content differ are rewritten (-rtc); vlanit/state/ (per-machine markers)
is never touched. US9 is not written. Ends with the sha256 read-back and a fresh
stick_after.txt + diff against stick_before.txt.
"""
import datetime
import pathlib

from . import MEDIA_DIR, ToolingError
from . import guard, macos, snapshot
from .write import (check_mount_point, delete_appledouble, mount_vlboot, preflight,
                    readback_manifest, remount, rsync_copy, sync_disks)

REFRESH_EXCLUDES = ["/vlanit/state/", ".DS_Store", "/.Spotlight-V100/", "/.fseventsd/"]


def refresh_stick(staging_dir=None, media_dir=None):
    media = pathlib.Path(media_dir or MEDIA_DIR)
    staging = preflight(staging_dir or (media.parent / "tools/vm/staging/vlboot"))

    disk = guard.find_stick(verbose=True)
    vlb = "%ss3" % disk
    info = macos.diskutil_info(vlb)
    if macos.volume_name(info) != "VLBOOT":
        raise ToolingError("%s is not VLBOOT" % vlb)
    mnt, _already = mount_vlboot(vlb)
    check_mount_point(mnt)

    guard.find_stick()
    ts = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    log_path = media / ("stick_refresh_%s.txt" % ts)
    proc = rsync_copy(staging, mnt, ["-rtc", "--itemize-changes"], excludes=REFRESH_EXCLUDES)
    log_path.write_text(proc.stdout or "", encoding="utf-8")
    print((proc.stdout or "").rstrip("\n"))

    delete_appledouble(mnt)
    sync_disks()
    mnt = remount(vlb)
    ok, ok_n, bad_n, rb_path = readback_manifest(mnt, media)
    print("read-back: %s (%d OK, %d not OK)" % ("OK" if ok else "FAIL", ok_n, bad_n))

    snapshot.take_guarded_snapshot(media / "stick_after.txt")
    diff_lines = snapshot.diff_snapshots(media / "stick_before.txt", media / "stick_after.txt",
                                         media / "stick_diff.txt")
    print("diff lines: %d" % diff_lines)
    if not ok:
        raise ToolingError("read-back FAILED, see %s" % rb_path)
    return True


def main(argv=None):
    try:
        refresh_stick()
    except ToolingError as exc:
        print(exc, file=__import__("sys").stderr)
        return 1
    return 0
