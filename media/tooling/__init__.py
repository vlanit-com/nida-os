"""Python port of the Mac VLANit boot-stick pipeline (media/build.sh + media/scripts/*.sh).

Stdlib-only, macOS 3.9-compatible. The disk layer talks to diskutil via -plist
(structured XML through plistlib), never by parsing text output.
"""
import pathlib

# media/tooling/ -> media/ is the project root of this pipeline
MEDIA_DIR = pathlib.Path(__file__).resolve().parent.parent
PROJ_DIR = MEDIA_DIR.parent
STAGING_DIR = PROJ_DIR / "tools" / "vm" / "staging" / "vlboot"
DL_DIR = PROJ_DIR / "tools" / "vm" / "dl"
US9_MOUNT = "/Volumes/US9"

__all__ = ["MEDIA_DIR", "PROJ_DIR", "STAGING_DIR", "DL_DIR", "US9_MOUNT"]


class ToolingError(Exception):
    """Fatal pipeline error: print the message and exit non-zero (mirrors bash exit 1)."""
