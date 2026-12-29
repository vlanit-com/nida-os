#!/usr/bin/env bash
# Issue #96 points 6 & 7: doctor i18n by /etc/nida/lang (+ override),
# nft-policy-drop pipefail SIGPIPE false SKIP fix, sweep of risky | grep -q.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail=0
ok()  { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

EN_LIB="$ROOT/rootfs/lib-checks-en.sh"
if [ -f "$EN_LIB" ]; then
    ok "lib-checks-en.sh exists"
else
    bad "rootfs/lib-checks-en.sh missing"
fi

# shellcheck source=../../rootfs/lib-checks.sh
source "$ROOT/rootfs/lib-checks.sh"
[ -f "$EN_LIB" ] && source "$EN_LIB"

# 1. English catalog covers every check id in CHECK_GROUPS (both OS tracks)
# plus PR #97 check ids landing in mikopbx group.
mapfile -t ALL_IDS < <(python3 - "$ROOT/rootfs/lib-checks.sh" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
ids = set()
for m in re.finditer(r'^\s*"[a-z-]+:([a-z0-9 \-]+)"\s*$', text, re.M):
    ids.update(m.group(1).split())
for extra in ("atc-db-not-public", "atc-password-not-in-journal"):
    ids.add(extra)
for i in sorted(ids):
    print(i)
PY
)

if declare -F desc_en_hostname >/dev/null; then
    miss=0
    for name in "${ALL_IDS[@]}"; do
        for f in desc hint; do
            if ! declare -F "${f}_en_${name}" >/dev/null; then
                bad "missing ${f}_en_${name}"
                miss=1
            elif [ -z "$("${f}_en_${name}")" ]; then
                bad "empty ${f}_en_${name}"
                miss=1
            fi
        done
        # English strings must not be Russian (no Cyrillic)
        for f in desc hint; do
            if declare -F "${f}_en_${name}" >/dev/null; then
                val="$("${f}_en_${name}")"
                if python3 -c 'import sys; sys.exit(0 if any("Ѐ" <= c <= "ӿ" for c in sys.argv[1]) else 1)' "$val"; then
                    bad "${f}_en_${name} contains Cyrillic: $val"
                    miss=1
                fi
            fi
        done
    done
    [ "$miss" -eq 0 ] && ok "English catalog covers all ${#ALL_IDS[@]} check ids (no Cyrillic)"
fi

# 2. Golden rootfs scripts install lib-checks-en.sh next to checks.sh
for gs in "$ROOT/scripts/10-golden-rootfs.sh" "$ROOT/scripts/alpine/10-golden-rootfs.sh"; do
    if grep -q 'lib-checks-en.sh' "$gs" && grep -q 'lib/checks-en.sh' "$gs"; then
        ok "$(basename "$(dirname "$gs")")/$(basename "$gs") installs checks-en.sh"
    else
        bad "$gs does not install lib-checks-en.sh"
    fi
done

# 3. pipefail SIGPIPE tests with a large chunked producer
FAKEBIN="$WORK/bin"
mkdir -p "$FAKEBIN"
make_fake_nft() {
    local first_line="$1"
    cat > "$FAKEBIN/nft" <<EOF
#!/usr/bin/env python3
import sys, time
out = sys.stdout
out.write("table inet filter {\n  chain input {\n    type filter hook input priority filter; $first_line\n")
out.flush()
for i in range(600):
    out.write("      ip saddr 10.0.%d.0/24 tcp dport { 22, 80, 443, 5060 } accept comment \\"rule-%d padding padding padding\\"\n" % (i % 250, i))
    if i % 100 == 0:
        out.flush()
        time.sleep(0.002)
out.write("  }\n}\n")
out.flush()
EOF
    chmod +x "$FAKEBIN/nft"
}

set -o pipefail
OLD_PATH="$PATH"
PATH="$FAKEBIN:$OLD_PATH"
make_fake_nft "policy drop;"
nft_bad=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
    check_nft-policy-drop
    rc=$?
    [ "$rc" = "0" ] || nft_bad=1
done
[ "$nft_bad" = "0" ] && ok "nft-policy-drop returns 0 on large chunked ruleset with policy drop (pipefail)" \
    || bad "nft-policy-drop returned non-zero under pipefail despite policy drop"

make_fake_nft "policy accept;"
check_nft-policy-drop
rc=$?
[ "$rc" = "1" ] && ok "nft-policy-drop returns 1 (FAIL, not 141/SKIP) when policy accept" \
    || bad "nft-policy-drop policy accept returned rc=$rc (expected 1)"

make_fake_nft "policy drop;"
cat > "$FAKEBIN/nft2-testnet" <<'EOF'
EOF
# Inject testnet line at top of a large ruleset
python3 - "$FAKEBIN/nft" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace("out.flush()\nfor i in range(600):", 'out.write("      ip saddr 10.0.2.0/24 accept\\n")\nout.flush()\nfor i in range(600):')
open(p, "w", encoding="utf-8").write(s)
PY
check_nft-no-testnet
rc=$?
[ "$rc" = "1" ] && ok "nft-no-testnet detects testnet near top of large ruleset under pipefail (rc=1)" \
    || bad "nft-no-testnet pipefail/testnet returned rc=$rc (expected 1)"
PATH="$OLD_PATH"

# 4. Full nida-doctor output language (plain + --json) and nft status mapping
STUB="$WORK/checks.sh"
cat > "$STUB" <<EOF
source "$ROOT/rootfs/lib-checks.sh"
CHECK_GROUPS=(
    "system:hostname"
    "firewall:nft-policy-drop"
)
check_hostname() { return 0; }
desc_hostname() { echo "hostname задан (nida)"; }
hint_hostname() { echo "hostnamectl set-hostname nida-pbx-001"; }
EOF

make_fake_nft "policy drop;"
LANG_FILE="$WORK/nida-lang"
printf 'en\n' > "$LANG_FILE"

run_doctor() {
    NIDA_DOCTOR_CHECKS_LIB="$STUB" \
    NIDA_DOCTOR_CHECKS_EN="$EN_LIB" \
    NIDA_DOCTOR_LANG_FILE="$LANG_FILE" \
    NIDA_LANG_TEST_DIR="$WORK" \
    PATH="$FAKEBIN:$OLD_PATH" \
        bash "$ROOT/rootfs/nida-doctor" "$@"
}

json_en="$(NIDA_DOCTOR_LANG=en run_doctor --json)"
if python3 - "$json_en" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert set(d) >= {"host", "result", "checks"}
by = {c["check"]: c for c in d["checks"]}
for c in d["checks"]:
    assert set(c.keys()) == {"group", "check", "status", "desc", "hint"}, c.keys()
assert by["hostname"]["desc"] == "hostname is set (nida)", by["hostname"]
assert by["nft-policy-drop"]["status"] == "OK", by["nft-policy-drop"]
assert not any("\u0400" <= ch <= "\u04ff" for c in d["checks"] for ch in c["desc"] + c["hint"])
PY
then
    ok "nida-doctor --json in en is English, keeps schema keys, nft-policy-drop OK"
else
    bad "nida-doctor --json en failed: $json_en"
fi

printf 'ru\n' > "$LANG_FILE"
json_ru="$(NIDA_DOCTOR_LANG= run_doctor --json)"
if python3 - "$json_ru" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
by = {c["check"]: c for c in d["checks"]}
assert by["hostname"]["desc"] == "hostname задан (nida)", by["hostname"]
assert by["nft-policy-drop"]["status"] == "OK", by["nft-policy-drop"]
PY
then
    ok "nida-doctor --json in ru stays Russian"
else
    bad "nida-doctor --json ru failed: $json_ru"
fi

plain_en="$(NIDA_DOCTOR_LANG=en run_doctor --fix-hints)"
if python3 - "$plain_en" <<'PY'
import sys
s = sys.argv[1]
assert not any("\u0400" <= ch <= "\u04ff" for ch in s), s
assert "hostname is set (nida)" in s
assert "fix:" in s or "see:" in s or "SUMMARY: OK" in s
PY
then
    ok "nida-doctor plain report in en is fully English"
else
    bad "nida-doctor plain en still has Russian: $plain_en"
fi

# Plain en SKIP/FAIL/WARN labels and summary translations
cat > "$STUB" <<EOF
source "$ROOT/rootfs/lib-checks.sh"
CHECK_GROUPS=(
    "system:hostname timesyncd lvm-layout"
)
check_hostname() { return 1; }
desc_hostname() { echo "hostname задан (nida)"; }
hint_hostname() { echo "hostnamectl set-hostname nida-pbx-001"; }
check_timesyncd() { return 3; }
desc_timesyncd() { echo "служба синхронизации времени активна"; }
hint_timesyncd() { echo "rc-service chronyd status"; }
check_lvm-layout() { return 2; }
desc_lvm-layout() { echo "хранилище на LVM"; }
hint_lvm-layout() { echo "lvs"; }
EOF
printf 'en\n' > "$LANG_FILE"
plain_labels="$(NIDA_DOCTOR_LANG=en run_doctor --fix-hints)"
if python3 - "$plain_labels" <<'PY'
import sys
s = sys.argv[1]
assert not any("\u0400" <= ch <= "\u04ff" for ch in s), s
assert "SKIP" in s and "WARN" in s and "FAIL" in s
assert "SUMMARY:" in s
PY
then
    ok "nida-doctor en FAIL/WARN/SKIP lines and summary have no Russian"
else
    bad "nida-doctor en status lines/summary have Russian: $plain_labels"
fi

# Language detection from lang file without override, and NIDA_DOCTOR_LANG priority
cat > "$STUB" <<EOF
CHECK_GROUPS=("system:hostname")
check_hostname() { return 0; }
desc_hostname() { echo "hostname задан (nida)"; }
hint_hostname() { echo "hostnamectl set-hostname nida-pbx-001"; }
EOF
printf 'en\n' > "$LANG_FILE"
auto_en="$(env -u NIDA_DOCTOR_LANG NIDA_DOCTOR_CHECKS_LIB="$STUB" NIDA_DOCTOR_CHECKS_EN="$EN_LIB" NIDA_DOCTOR_LANG_FILE="$LANG_FILE" bash "$ROOT/rootfs/nida-doctor" --json)"
echo "$auto_en" | grep -q '"desc":"hostname is set (nida)"' \
    && ok "doctor lang auto-detected from /etc/nida/lang=en" \
    || bad "doctor lang auto-detect en failed: $auto_en"
printf 'ru\n' > "$LANG_FILE"
ov_en="$(NIDA_DOCTOR_LANG=en NIDA_DOCTOR_CHECKS_LIB="$STUB" NIDA_DOCTOR_CHECKS_EN="$EN_LIB" NIDA_DOCTOR_LANG_FILE="$LANG_FILE" bash "$ROOT/rootfs/nida-doctor" --json)"
echo "$ov_en" | grep -q '"desc":"hostname is set (nida)"' \
    && ok "NIDA_DOCTOR_LANG=en overrides lang file ru" \
    || bad "NIDA_DOCTOR_LANG override failed: $ov_en"
printf 'en\n' > "$LANG_FILE"
ov_ru="$(NIDA_DOCTOR_LANG=ru NIDA_DOCTOR_CHECKS_LIB="$STUB" NIDA_DOCTOR_CHECKS_EN="$EN_LIB" NIDA_DOCTOR_LANG_FILE="$LANG_FILE" bash "$ROOT/rootfs/nida-doctor" --json)"
echo "$ov_ru" | python3 -c 'import json,sys; assert "задан" in json.loads(sys.stdin.read())["checks"][0]["desc"]' \
    && ok "NIDA_DOCTOR_LANG=ru override verified" \
    || bad "NIDA_DOCTOR_LANG=ru override failed: $ov_ru"

if [ "$fail" -ne 0 ]; then
    echo "FAIL test-doctor-i18n-nft"
    exit 1
fi
echo "PASS test-doctor-i18n-nft"
