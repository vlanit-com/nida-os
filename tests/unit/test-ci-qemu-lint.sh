#!/usr/bin/env bash
# unit: обёртка QEMU для CI и линтеры (issue #135). sudo, docker, QEMU и
# линтеры заменены заглушками.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
deny() { local name="$1"; shift; if "$@"; then bad "$name"; else ok "$name"; fi; }
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$TMP/bin/$1"; chmod +x "$TMP/bin/$1"; }

R="$TMP/repo"
mkdir -p "$TMP/bin" "$R"/{scripts,dist,tools,rootfs,build/rootfs}
sed "s#/dev/kvm#$TMP/kvm#g" "$ROOT/scripts/ci-qemu.sh" > "$R/scripts/ci-qemu.sh"
cp "$ROOT/scripts/gpg-release-common.sh" "$R/scripts/"
touch "$TMP/kvm"
echo iso > "$R/dist/a.iso"
(cd "$R/dist" && sha256sum a.iso > a.iso.sha256)

stub sudo 'case "$1" in tee) cat >/dev/null;; rm) [ "$3" = build/rootfs ] && rm -rf "$3"; exit 0;; esac'
stub xorriso 'exit 0'
stub docker 'mkdir -p tools/root/usr/bin tools/root/usr/lib'
# Подпись = содержимое ключа: gpgv сверяет её с публичным ключом.
stub gpg 'if [[ "$*" == *--import* ]]; then cat > "$GNUPGHOME/key"; else cp "$GNUPGHOME/key" "${@: -2:1}"; fi'
stub gpgv 'cmp -s "$2" "$3"'
stub gpgconf 'exit 0'
cat > "$R/scripts/test-qemu.sh" <<EOF
d=build/qemu/20270101_\$\$; mkdir -p "\$d/shots"
echo "\$1 \$QEMU_ACCEL \$QEMU_SMP \$PERF_BASELINE_UPDATE key=\${RELEASE_GPG_PRIVATE_KEY:-} home=\${GNUPGHOME:-}" >> "$TMP/calls"
echo "run \$1"; echo serial > "\$d/t_serial.log"; touch "\$d/shots/a.png" "\$d/disk.qcow2"
[ "\$1" != "\${FAIL_ON:-}" ]
EOF
ci() { env -u GNUPGHOME -u RELEASE_GPG_PRIVATE_KEY GITHUB_ACTIONS=true PATH="$TMP/bin:$PATH" "$@" > "$TMP/out" 2>&1; }
gate() { local envs=(); while [[ "$1" == *=* ]]; do envs+=("$1"); shift; done; ci "${envs[@]}" bash "$R/scripts/ci-qemu.sh" run "$@"; }
clean_disks() { [ ! -e "$R/build/qemu-logs/install/disk.qcow2" ] && [ -z "$(ls -A "$R/build/qemu")" ]; }
stopped() { ! gate FAIL_ON=install install ota && ! grep -q "^ota" "$TMP/calls"; }
key_gone() { [ -n "$home" ] && [ ! -e "$home" ]; }

deny "вне GitHub Actions не запускается" env -u GITHUB_ACTIONS bash "$R/scripts/ci-qemu.sh" free-disk 2>/dev/null
check "install проходит без ключа" gate install
check "KVM, два ядра, docs не меняются" grep -qx 'install kvm 2 0 key= home=' "$TMP/calls"
check "serial-лог сохранён" test -f "$R/build/qemu-logs/install/t_serial.log"
check "скриншот сохранён" test -f "$R/build/qemu-logs/install/shots/a.png"
check "диски ВМ удалены" clean_disks
check "ошибка install останавливает прогон" stopped
check "логи упавшего прогона сохранены" test -s "$R/build/qemu-logs/install.out.log"
deny "ota без ключа — ошибка" gate ota
echo good > "$R/rootfs/etc-nida-release.pub"
deny "ota с чужим ключом — ошибка" gate RELEASE_GPG_PRIVATE_KEY=other ota
check "ota проходит с ключом" gate RELEASE_GPG_PRIVATE_KEY=good ota
home="$(sed -n 's/^ota kvm 2 0 key= home=//p' "$TMP/calls")"
check "временный GNUPGHOME удалён" key_gone
echo changed > "$R/dist/a.iso"
deny "изменённый ISO — ошибка" gate install

# Порядок шагов в workflow: QEMU до публикации, без обхода ошибки.
check "build-iso: QEMU до публикации; nightly без ключа" python3 - "$ROOT/.github/workflows" <<'PY'
import sys, yaml
from pathlib import Path
wf = Path(sys.argv[1])
steps = yaml.safe_load((wf / "build-iso.yml").read_text())["jobs"]["build"]["steps"]
runs = [s.get("run", "") for s in steps]
gate = next(i for i, r in enumerate(runs) if "ci-qemu.sh run install ota" in r)
pub = next(i for i, r in enumerate(runs) if "gh release create" in r)
assert gate < pub
assert "continue-on-error" not in steps[gate] and "if" not in steps[gate]
assert "always" not in steps[pub]["if"] and "failure" not in steps[pub]["if"]
nightly = (wf / "nightly-iso.yml").read_text()
assert "RELEASE_GPG" not in nightly and "gh release" not in nightly
PY
check "таймауты шагов меньше таймаута job, логи всегда" python3 - "$ROOT/.github/workflows" <<'PY'
import sys, yaml
from pathlib import Path
for wf, name in (("build-iso.yml", "build"), ("nightly-iso.yml", "nightly")):
    job = yaml.safe_load((Path(sys.argv[1]) / wf).read_text())["jobs"][name]
    assert sum(s["timeout-minutes"] for s in job["steps"]) < job["timeout-minutes"], wf
    logs = next(s for s in job["steps"] if "qemu-logs" in str(s.get("with", {}).get("path", "")))
    assert logs["if"] == "${{ always() }}", wf
PY

# Линтеры: поиск файлов и сравнение с baseline.
lint_selftest() { python3 -B - "$ROOT/scripts" "$TMP/lint"  <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import lint
root = Path(sys.argv[2])
files = {"a": "#!/bin/sh\n", "b": "#!/usr/bin/env bash\n", "lib.sh": "x=1\n",
         "c": "#!/usr/bin/env python3\n", "d.py": "", "e": "text\n", "bb": "#!/bin/busybox sh\n",
         "rust/Cargo.lock": "", "onboard/Cargo.lock": ""}
for name, body in files.items():
    (root / name).parent.mkdir(parents=True, exist_ok=True)
    (root / name).write_text(body)
lint.ROOT = root
assert lint.classify(sorted(files)) == (["a", "b", "bb"], ["lib.sh"], ["c", "d.py"], ["onboard/Cargo.lock", "rust/Cargo.lock"])
key = ("shellcheck", "a", "SC2034")
assert lint.compare({key: ["m"]}, {key: 1}) == 0
assert lint.compare({}, {key: 1}) == 0
assert lint.compare({key: ["m", "n"]}, {key: 1}) == 1
assert lint.compare({key: ["m"]}, {}) == 1
PY
}
if lint_selftest >/dev/null; then ok "lint: поиск файлов и baseline"; else bad "lint: поиск файлов и baseline"; fi

exit "$fail"
