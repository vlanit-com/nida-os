"""Parser for media/versions.env: simple KEY=VALUE lines, '#' comments, no quoting."""
import pathlib


def parse_lines(text):
    values = {}
    for lineno, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if "=" not in line:
            raise ValueError("versions.env:%d: not a KEY=VALUE line: %r" % (lineno, raw))
        key, _, value = line.partition("=")
        key = key.strip()
        if not key:
            raise ValueError("versions.env:%d: empty key: %r" % (lineno, raw))
        values[key] = value.strip()
    return values


def load(path):
    path = pathlib.Path(path)
    return parse_lines(path.read_text(encoding="utf-8"))


def require(values, key):
    value = values.get(key)
    if not value:
        raise ValueError("%s must be set (see media/versions.env)" % key)
    return value
