"""Port of media/scripts/stick_snapshot.sh: read-only snapshot of the Netac stick.

Sections (same headers as the bash version):
  ### snapshot <date> disk=<D>
  ### diskutil list <D>          (rendered from `diskutil list -plist`)
  ### gpt (sgdisk -p, read-only) (never fails the snapshot: rights may be missing)
  ### diskutil info <p>          (per partition, volatile fields filtered out)
  ### US9 recursive listing      (size mtime path; .Spotlight-V100/.fseventsd excluded)
  ### US9 system folders         (sizes of the two macOS-managed folders)
"""
import datetime
import os
import pathlib

from . import US9_MOUNT, ToolingError
from . import guard, macos

SYSTEM_FOLDERS = (".Spotlight-V100", ".fseventsd")
SNAPSHOT_HEADER = "### snapshot"


def take_snapshot(disk, outfile):
    """Write the snapshot to outfile (absolute or media-relative); returns line count."""
    out = pathlib.Path(outfile)
    lines = []
    now = datetime.datetime.now().astimezone()
    lines.append("%s %s disk=%s" % (SNAPSHOT_HEADER, now.strftime("%Y-%m-%d %H:%M:%S %z"), disk))

    lines.append("### diskutil list %s" % disk)
    listing = macos.diskutil_list(disk)
    for disk_entry in macos.all_disks(listing):
        if disk_entry.get("DeviceIdentifier") != disk:
            continue
        lines.extend(macos.render_disk(disk_entry))

    lines.append("### gpt (sgdisk -p, read-only)")
    rc, sgdisk_out = macos.sgdisk_print(disk)
    lines.extend((sgdisk_out or "").rstrip("\n").splitlines() or [""])

    parts = [disk]
    for disk_entry in macos.all_disks(listing):
        if disk_entry.get("DeviceIdentifier") == disk:
            parts.extend(p.get("DeviceIdentifier") for p in macos.partitions(disk_entry) if p.get("DeviceIdentifier"))
    for part in parts:
        lines.append("### diskutil info %s" % part)
        lines.extend(macos.render_info(macos.diskutil_info(part)))

    lines.append("### US9 recursive listing: size path (system folders "
                 ".Spotlight-V100 .fseventsd listed separately)")
    lines.extend(list_us9(US9_MOUNT))
    lines.append("### US9 system folders (macOS managed, may change on their own)")
    for folder in SYSTEM_FOLDERS:
        lines.extend(system_folder_lines(US9_MOUNT, folder))

    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return len(lines)


def list_us9(root):
    """size mtime path for every file/dir under root (root itself first, as `find .` does),
    macOS system folders pruned, sorted by path."""
    root = pathlib.Path(root)
    entries = []

    def describe(full, rel):
        try:
            st = full.lstat()
        except OSError:
            return None
        mtime = datetime.datetime.fromtimestamp(st.st_mtime).strftime("%Y-%m-%dT%H:%M:%S")
        return "%d %s %s" % (st.st_size, mtime, rel)

    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in SYSTEM_FOLDERS)
        for name in dirnames + sorted(filenames):
            full = pathlib.Path(dirpath) / name
            rel = "./%s" % full.relative_to(root)
            line = describe(full, rel)
            if line:
                entries.append(line)
    root_line = describe(root, ".")
    if root_line:
        entries.append(root_line)
    return sorted(entries, key=lambda line: line.split(" ", 2)[2])


def system_folder_lines(root, folder):
    """`du -sk`-equivalent for one macOS-managed folder; empty if it does not exist."""
    root = pathlib.Path(root)
    target = root / folder
    if not target.is_dir():
        return []
    total = 0
    for dirpath, _dirnames, filenames in os.walk(target):
        for name in filenames:
            try:
                total += (pathlib.Path(dirpath) / name).lstat().st_size
            except OSError:
                pass
    return ["%d\t%s" % ((total + 1023) // 1024, "./%s" % folder)]


def diff_snapshots(before_path, after_path, diff_path):
    """diff before/after with the volatile '### snapshot' header lines removed; returns diff line count."""
    def filtered(path):
        return [line for line in pathlib.Path(path).read_text(encoding="utf-8").splitlines()
                if not line.startswith(SNAPSHOT_HEADER)]

    import difflib
    diff = list(difflib.unified_diff(
        filtered(before_path), filtered(after_path),
        fromfile=str(before_path), tofile=str(after_path), lineterm=""))
    pathlib.Path(diff_path).write_text("\n".join(diff) + ("\n" if diff else ""), encoding="utf-8")
    return len(diff)


def take_guarded_snapshot(outfile, err=None):
    """stick_snapshot.sh entry point: guard first, then snapshot. Returns (disk, line count)."""
    import sys
    err = err if err is not None else sys.stderr
    disk = guard.find_stick()
    count = take_snapshot(disk, outfile)
    print("written %s (%d lines)" % (outfile, count), file=err)
    return disk, count


def main(argv=None):
    import argparse
    parser = argparse.ArgumentParser(prog="tooling snapshot", description=__doc__)
    parser.add_argument("outfile", help="snapshot output file")
    args = parser.parse_args(argv)
    try:
        take_guarded_snapshot(args.outfile)
    except ToolingError as exc:
        print(exc, file=__import__("sys").stderr)
        return 1
    return 0
