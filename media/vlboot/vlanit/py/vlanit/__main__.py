"""VLANit zipapp entry point: dispatch backup|restore|gate|late|error|add-mirror-disk."""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import add_mirror_disk
import backup
import error
import gate
import late
import restore

USAGE = """usage: vlanit.pyz <command> [args]

commands:
  gate              stage 2 gate: check the stage 1 record, then prepare the disks (early-commands)
  late              finish the installed system (late-commands)
  error             save logs to US9 and hold the stick (error-commands)
  add-mirror-disk   turn a newly inserted blank disk into the second mirror member
  backup            stage 1: check disks, back up Windows (or record blank disks), reboot
  restore           stage 1 manual restore: write a saved image back to the internal disk
"""

_COMMANDS = {
    'gate': gate.main,
    'late': late.main,
    'error': error.main,
    'add-mirror-disk': add_mirror_disk.main,
    'backup': backup.main,
    'restore': restore.main,
}


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if argv and argv[0] in ('-h', '--help'):
        sys.stdout.write(USAGE)
        return 0
    if not argv or argv[0] not in _COMMANDS:
        sys.stderr.write(USAGE)
        return 2
    return _COMMANDS[argv[0]](argv[1:])


if __name__ == '__main__':
    sys.exit(main())
