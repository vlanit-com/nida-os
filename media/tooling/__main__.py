"""CLI for the VLANit stick tooling: python3 -m tooling build|guard|snapshot|write|refresh.

Run from media/ (so that `tooling` is importable) or with PYTHONPATH=<repo>/media.
The bash originals stay as fallback until the QEMU stand tests pass.
"""
import sys

USAGE = """usage: python3 -m tooling <command> [args]

commands:
  build              stage the VLBOOT tree (port of media/build.sh)
  guard [--verbose]  identify the Netac stick, print diskN
  snapshot <outfile> read-only stick snapshot
  write              first write of the stick (adds the VLBOOT partition)
  refresh            update VLBOOT from a fresh staging
"""


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv or argv[0] in ("-h", "--help", "help"):
        print(USAGE)
        return 0 if argv else 2
    command, rest = argv[0], argv[1:]
    if command == "build":
        from . import build
        return build.main(rest)
    if command == "guard":
        from . import guard
        return guard.main(rest)
    if command == "snapshot":
        from . import snapshot
        return snapshot.main(rest)
    if command == "write":
        from . import write
        return write.main(rest)
    if command == "refresh":
        from . import refresh
        return refresh.main(rest)
    print("unknown command: %s" % command, file=sys.stderr)
    print(USAGE, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
