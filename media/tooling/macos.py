"""diskutil/sgdisk wrappers. Everything goes through `diskutil ... -plist` and plistlib;
text output of diskutil is never parsed. All getters are tolerant of missing keys (.get only).
"""
import plistlib
import subprocess

from . import ToolingError


def run(cmd, capture=False, check=True):
    """Run a command; returns CompletedProcess. check=True -> raise ToolingError with output."""
    proc = subprocess.run(
        cmd,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.STDOUT if capture else None,
        text=True,
    )
    if check and proc.returncode != 0:
        tail = (proc.stdout or "").strip().splitlines()[-5:]
        raise ToolingError("command failed (rc=%d): %s\n%s" % (
            proc.returncode, " ".join(cmd), "\n".join(tail)))
    return proc


def _plist_from(proc, cmd):
    try:
        return plistlib.loads(proc.stdout.encode("utf-8") if isinstance(proc.stdout, str) else proc.stdout)
    except Exception as exc:
        raise ToolingError("could not parse plist from: %s (%s)" % (" ".join(cmd), exc))


# --- diskutil ---

def diskutil_list(*args):
    """diskutil list -plist [args...] -> parsed plist dict (AllDisksAndPartitions, AllDisks)."""
    cmd = ["diskutil", "list", "-plist"] + [str(a) for a in args]
    return _plist_from(run(cmd, capture=True), cmd)


def diskutil_info(device):
    """diskutil info -plist <device> -> parsed plist dict. Raises if the device is gone."""
    cmd = ["diskutil", "info", "-plist", str(device)]
    return _plist_from(run(cmd, capture=True), cmd)


def diskutil_addpartition(device, fs_type, name, size):
    cmd = ["diskutil", "addPartition", str(device), fs_type, name, str(size)]
    run(cmd, capture=True)


def diskutil_mount(device):
    cmd = ["diskutil", "mount", str(device)]
    return run(cmd, capture=True)


def diskutil_unmount(device):
    cmd = ["diskutil", "unmount", str(device)]
    return run(cmd, capture=True)


# --- sgdisk (read-only use; may fail without rights -> caller decides) ---

def sgdisk_print(device):
    """sgdisk -p /dev/<disk>: returns (rc, combined output). Never raises."""
    cmd = ["sgdisk", "-p", "/dev/%s" % device if not str(device).startswith("/dev/") else str(device)]
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return proc.returncode, proc.stdout


# --- plist accessors ---

def all_disks(list_plist):
    """Whole-disk entries from `diskutil list -plist`: [{DeviceIdentifier, Size, Content, Partitions}]."""
    return list_plist.get("AllDisksAndPartitions") or []


def partitions(disk_entry):
    return disk_entry.get("Partitions") or []


def uuid_of(info):
    """Both spellings exist depending on whole vs partition and macOS version."""
    if not info:
        return None
    return info.get("DiskUUID") or info.get("VolumeUUID")


def is_internal(info):
    """diskutil info -plist: <key>Internal</key><true/>. Treat missing key as internal
    (safe default: a disk we cannot classify must never be written to)."""
    return bool(info.get("Internal", True))


def mount_point(info):
    return info.get("MountPoint")


def volume_name(info):
    return info.get("VolumeName")


def find_partition(list_plist, disk_id, volume_name):
    """Partition entry of <disk_id> whose VolumeName matches, else None."""
    for disk in all_disks(list_plist):
        if disk.get("DeviceIdentifier") != disk_id:
            continue
        for part in partitions(disk):
            if part.get("VolumeName") == volume_name:
                return part
    return None


def render_value(value):
    """Render a plist value snapshot-style (bools as Yes/No like diskutil text)."""
    if isinstance(value, bool):
        return "Yes" if value else "No"
    return str(value)


# Volatile keys dropped from `diskutil info` snapshots (change run to run,
# would pollute the before/after diff). Matched as substrings, case-sensitive.
VOLATILE_KEY_SUBSTRINGS = (
    "Free Space",
    "FreeSpace",
    "Volume Free",
    "VolumeFree",
    "Volume Used",
    "VolumeUsed",
    "Container Free",
    "ContainerFree",
    "Allocation Block",
    "AllocationBlock",
)


def is_volatile_key(key):
    return any(fragment in key for fragment in VOLATILE_KEY_SUBSTRINGS)


def render_info(info):
    """Deterministic 'key: value' lines for a diskutil info plist, volatile keys removed."""
    lines = []
    for key in sorted(info.keys()):
        if is_volatile_key(key):
            continue
        lines.append("%s: %s" % (key, render_value(info[key])))
    return lines


def render_disk(disk_entry):
    """Human-readable summary of one whole-disk entry from `diskutil list -plist`."""
    disk_id = disk_entry.get("DeviceIdentifier", "?")
    parts = ["/dev/%s:" % disk_id]
    size = disk_entry.get("Size")
    content = disk_entry.get("Content", "")
    if content or size:
        parts.append("  %s *%s" % (content, size if size is not None else "?"))
    for idx, part in enumerate(partitions(disk_entry), 0):
        desc = " ".join(str(part.get(k)) for k in ("Content", "VolumeName") if part.get(k)) or "?"
        parts.append("  %d: %s %s %s" % (idx, desc, part.get("Size", "?"), part.get("DeviceIdentifier", "?")))
    return parts
