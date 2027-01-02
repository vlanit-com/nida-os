#!/usr/bin/env python3
"""Линтеры CI pr-check: shellcheck, ruff, clippy, cargo audit (issue #135).

  python3 scripts/lint.py install DIR   скачать закреплённые версии в DIR
  python3 scripts/lint.py [check]       запустить все линтеры
  python3 scripts/lint.py baseline      перезаписать config/lint-baseline.tsv

Старые замечания записаны в baseline числом на (инструмент, файл, код).
Падает только превышение этого числа. Новый код в baseline не попадает.
"""
import collections
import hashlib
import io
import json
import os
import re
import subprocess
import sys
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINE = ROOT / "config/lint-baseline.tsv"

# имя: (версия, URL архива x86_64, sha256 архива)
TOOLS = {
    "shellcheck": (
        "0.12.0",
        "https://github.com/koalaman/shellcheck/releases/download/v0.12.0/shellcheck-v0.12.0.linux.x86_64.tar.xz",
        "28827970d4166f58329182a0593f506ea54b40e34f18414ff43392baff9dc754",
    ),
    "ruff": (
        "0.17.8",
        "https://github.com/astral-sh/ruff/releases/download/0.17.8/ruff-x86_64-unknown-linux-gnu.tar.gz",
        "eb8f0373b712c82e328f85665d1db98ca3442c7e3a7bf6ba64bc9cbaaf94d5d5",
    ),
    "cargo-audit": (
        "0.23.0",
        "https://github.com/rustsec/rustsec/releases/download/cargo-audit/v0.23.0/"
        "cargo-audit-x86_64-unknown-linux-gnu-v0.23.0.tgz",
        "b77993532b253fcbf550996d7716465ec3d734d4e74e7f87bfb65a19add0fb59",
    ),
}
CLIPPY_RUST = "1.85.0"

SHEBANG = re.compile(rb"^#!\s*(?:\S*/)?(?:env\s+(?:-S\s+)?)?(?:\S*/)?(?:busybox\s+)?(bash|dash|ash|sh|openrc-run|python[0-9.]*)\b")
# Трек Alpine заморожен, его каталоги не проверяются.
FROZEN = ("scripts/alpine/", "rootfs/alpine/")


def run(cmd, ok=(0,), cwd=ROOT):
    try:
        p = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, errors="replace")
    except FileNotFoundError:
        sys.exit(f"lint: нет {cmd[0]} (python3 scripts/lint.py install DIR)")
    if p.returncode not in ok:
        sys.exit(f"lint: {' '.join(cmd[:4])} завершился с кодом {p.returncode}\n{p.stdout[-4000:]}{p.stderr[-4000:]}")
    return p.stdout


def install(dest):
    dest = Path(dest)
    dest.mkdir(parents=True, exist_ok=True)
    for name, (ver, url, sha) in TOOLS.items():
        with urllib.request.urlopen(url, timeout=120) as resp:
            data = resp.read()
        if hashlib.sha256(data).hexdigest() != sha:
            sys.exit(f"lint: sha256 не совпал для {url}")
        with tarfile.open(fileobj=io.BytesIO(data)) as tar:
            member = next(m for m in tar.getmembers() if m.isfile() and Path(m.name).name == name)
            (dest / name).write_bytes(tar.extractfile(member).read())
        (dest / name).chmod(0o755)
        print(f"{name} {ver} -> {dest / name}")


def check_versions():
    want = {name: t[0] for name, t in TOOLS.items()}
    want["rustc"] = CLIPPY_RUST
    for name, ver in want.items():
        got = run([name, "--version"])
        if not re.search(rf"(?<![\d.]){re.escape(ver)}(?![\d.])", got):
            msg = f"lint: {name}: ожидалась версия {ver}, найдена {' '.join(got.split())}"
            if os.environ.get("CI"):
                sys.exit(msg)
            print(f"WARN {msg}")


def repo_files():
    out = run(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"])
    return sorted(f for f in set(out.split("\0"))
                  if f and not f.startswith(FROZEN) and (ROOT / f).is_file() and not (ROOT / f).is_symlink())


def classify(files):
    shell, shell_lib, python, locks = [], [], [], []
    for f in files:
        if Path(f).name == "Cargo.lock":
            locks.append(f)
            continue
        with open(ROOT / f, "rb") as fh:
            m = SHEBANG.match(fh.readline(200))
        kind = m.group(1).decode() if m else ""
        if f.endswith(".py") or kind.startswith("python"):
            python.append(f)
        elif kind:
            shell.append(f)
        elif f.endswith(".sh"):
            shell_lib.append(f)
    return shell, shell_lib, python, locks


def lint_shell(files, extra=()):
    if not files:
        return
    out = run(["shellcheck", "--norc", "-f", "json1", "-S", "warning", *extra, "--", *files], ok=(0, 1))
    for c in json.loads(out)["comments"]:
        yield ("shellcheck", c["file"], f"SC{c['code']}"), f"{c['file']}:{c['line']}:{c['column']}: {c['message']}"


def lint_python(files):
    if not files:
        return
    out = run(["ruff", "check", "--isolated", "--no-cache", "--select", "E9,F",
               "--output-format", "json", "--", *files], ok=(0, 1))
    for c in json.loads(out):
        f = os.path.relpath(c["filename"], ROOT)
        loc = c["location"]
        yield ("ruff", f, c["code"] or "syntax"), f"{f}:{loc['row']}:{loc['column']}: {c['message']}"


def lint_clippy(lock):
    crate = str(Path(lock).parent)
    out = run(["cargo", "clippy", "--locked", "--workspace", "--all-targets", "--message-format=json"],
              cwd=ROOT / crate)
    seen = set()
    for line in out.splitlines():
        msg = json.loads(line)
        if msg.get("reason") != "compiler-message":
            continue
        m = msg["message"]
        spans = [s for s in m["spans"] if s["is_primary"]]
        if m["level"] != "warning" or not spans:
            continue
        s = spans[0]
        code = m["code"]["code"] if m["code"] else "rustc"
        # --all-targets повторяет одно замечание для bin и test.
        ident = (s["file_name"], s["line_start"], s["column_start"], code)
        if ident in seen:
            continue
        seen.add(ident)
        yield ("clippy", lock, code), f"{crate}/{s['file_name']}:{s['line_start']}: {m['message']}"


def lint_audit(lock):
    out = run(["cargo-audit", "audit", "--json", "--file", lock], ok=(0, 1))
    try:
        found = json.loads(out)["vulnerabilities"]["list"]
    except (ValueError, KeyError):
        sys.exit(f"lint: cargo audit не отработал для {lock}\n{out[-2000:]}")
    for v in found:
        adv, pkg = v["advisory"]["id"], v["package"]
        yield ("audit", lock, adv), f"{lock}: {pkg['name']} {pkg['version']}: {v['advisory']['title']}"


def collect():
    shell, shell_lib, python, locks = classify(repo_files())
    if not locks:
        sys.exit("lint: не найдено ни одного Cargo.lock")
    found = collections.defaultdict(list)
    sources = [lint_shell(shell), lint_shell(shell_lib, ("-s", "bash")), lint_python(python)]
    for lock in locks:
        print(f"cargo: {lock}", flush=True)
        sources += [lint_clippy(lock), lint_audit(lock)]
    for src in sources:
        for key, text in src:
            found[key].append(text)
    return found


def read_baseline():
    base = {}
    for line in BASELINE.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            tool, path, code, count = line.split("\t")
            base[(tool, path, code)] = int(count)
    return base


def write_baseline(found):
    lines = ["# Старые замечания линтеров: инструмент, файл, код, допустимое число.",
             "# Новые замечания исправлять в коде. См. docs/specs/pr-check.md."]
    lines += ["\t".join((*key, str(len(found[key])))) for key in sorted(found)]
    BASELINE.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"записано {len(found)} строк в {BASELINE.relative_to(ROOT)}")


def compare(found, base):
    failed = 0
    for key in sorted(found):
        allowed, items = base.get(key, 0), found[key]
        if len(items) > allowed:
            failed += 1
            tool, path, code = key
            print(f"FAIL {tool} {code} {path}: {len(items)}, допустимо {allowed}")
            for text in items:
                print(f"  {text}")
    fixed = sum(max(0, n - len(found.get(k, ()))) for k, n in base.items())
    if fixed:
        print(f"Исправлено замечаний из baseline: {fixed}. Обновить: python3 scripts/lint.py baseline")
    return failed


def main(argv):
    cmd = argv[0] if argv else "check"
    if cmd == "install" and len(argv) == 2:
        install(argv[1])
        return 0
    if cmd not in ("check", "baseline") or len(argv) > 1:
        sys.exit(__doc__)
    check_versions()
    found = collect()
    if cmd == "baseline":
        write_baseline(found)
        return 0
    if compare(found, read_baseline()):
        print("LINT FAILED")
        return 1
    print(f"LINT PASSED (в baseline остаётся {sum(map(len, found.values()))})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
