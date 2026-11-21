"""Port of media/scripts/stick_guard.sh: identify AK's Netac stick by every known fingerprint.

Prints the whole-disk id (e.g. disk4) or raises ToolingError. Fingerprint parity with the
bash version; the internal-disk check stays as the last gate before accepting a match.
"""
import sys

from . import ToolingError
from . import macos

EXP_MEDIA = "DISK 3.2"
EXP_BYTES = 512110190592
EXP_US9_PARTUUID = "8F8A3024-C230-46ED-9595-102EBFCC9D12"
EXP_EFI_PARTUUID = "7D82F0B5-7226-4003-BD04-E527D3340B7F"


def _match(info, media_name, size, protocol, location):
    return (
        media_name == EXP_MEDIA
        and size == EXP_BYTES
        and protocol == "USB"
        and location == "External"
        and info is not None
    )


def find_stick(verbose=False, err=None):
    """Returns the whole-disk id (diskN) of the single matching stick."""
    err = err if err is not None else sys.stderr
    listing = macos.diskutil_list("external", "physical")
    found = None
    for disk in macos.all_disks(listing):
        disk_id = disk.get("DeviceIdentifier")
        if not disk_id:
            continue
        try:
            info = macos.diskutil_info(disk_id)
        except ToolingError:
            continue  # device vanished between list and info (bash: `|| continue`)
        media_name = info.get("MediaName")
        size = info.get("TotalSize") or info.get("Size") or disk.get("Size")
        protocol = info.get("Protocol")
        location = info.get("DeviceLocation") or info.get("Location")
        if not _match(info, media_name, size, protocol, location):
            continue
        s1 = macos.diskutil_info("%ss1" % disk_id)
        s2 = macos.diskutil_info("%ss2" % disk_id)
        s2_name = macos.volume_name(s2)
        s2_uuid = macos.uuid_of(s2)
        s1_uuid = macos.uuid_of(s1)
        if not (s2_name == "US9" and s2_uuid == EXP_US9_PARTUUID and s1_uuid == EXP_EFI_PARTUUID):
            print("MISMATCH on %s: s2name=%s s2uuid=%s s1uuid=%s" % (disk_id, s2_name, s2_uuid, s1_uuid), file=err)
            continue
        # the internal Mac disk must never match
        if macos.is_internal(info):
            print("REFUSE: %s is internal" % disk_id, file=err)
            continue
        if found is not None:
            raise ToolingError("ABORT: more than one matching disk (%s, %s)" % (found, disk_id))
        found = disk_id
    if found is None:
        raise ToolingError("ABORT: Netac stick not found or fingerprint mismatch")
    if verbose:
        print("OK: %s media='%s' bytes=%d s1=%s s2=US9 %s" % (
            found, EXP_MEDIA, EXP_BYTES, EXP_EFI_PARTUUID, EXP_US9_PARTUUID), file=err)
    return found


def main(argv=None):
    import argparse
    parser = argparse.ArgumentParser(prog="tooling guard", description=__doc__)
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args(argv)
    try:
        print(find_stick(verbose=args.verbose))
    except ToolingError as exc:
        print(exc, file=sys.stderr)
        return 1
    return 0
