#!/usr/bin/env bash
# unit: prod-readiness-check.sh — проверка установленной ОС и отчёт.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$ROOT/scripts/prod-readiness-check.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

bash -n "$SCRIPT" || fail "bash -n"

item_status() {
    python3 - "$1/report.json" "$2" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for it in d["items"]:
    if it["id"] == sys.argv[2]:
        print(it["status"])
        sys.exit(0)
sys.exit(2)
PY
}

# Language: default English; --lang ru and saved --out/lang keep Russian.
bash "$SCRIPT" --help | grep 'Language: --lang en|ru (default: en)' >/dev/null || fail "default --help is not English"
bash "$SCRIPT" --lang ru --help | grep 'Язык: --lang en|ru' >/dev/null || fail "--lang ru --help is not Russian"
bash "$SCRIPT" --lang=ru --help | grep 'Язык:' >/dev/null || fail "--lang=ru --help is not Russian"

# 1. Базовый отчёт без запуска auto: только 3 ручных PENDING блокируют вердикт,
# незапущенные сценарии указаны отдельно и не дают FAIL.
R1="$TMP/r1"
bash "$SCRIPT" report --out "$R1" >/dev/null || fail "пустой report должен давать rc=0"
python3 - "$R1" <<'PY' || fail "начальный report.json некорректен"
import json, sys
d = json.load(open(sys.argv[1] + "/report.json"))
assert d["passed"] is False
assert d["verdict"].startswith("MANUAL TESTS NEED CONFIRMATION"), d["verdict"]
assert len(d["not_run_scenarios"]) >= 4, d["not_run_scenarios"]
ids = [i["id"] for i in d["items"]]
assert "2.1" not in ids and "8.4" not in ids, ids
PY

# mark трёх ручных пунктов закрывает базовый вердикт без запуска сценариев.
# English answers are the default; Russian synonyms stay accepted.
bash "$SCRIPT" mark voice.test-call ok "call 101-102 heard" --out "$R1" >/dev/null
bash "$SCRIPT" mark voice.aes-gcm-call ок "AES-GCM voice present" --out "$R1" >/dev/null
bash "$SCRIPT" mark sec.ssh-login ok "ssh logged in" --out "$R1" >/dev/null
python3 - "$R1" <<'PY' || fail "после 3 mark вердикт не закрыт"
import json, sys
d = json.load(open(sys.argv[1] + "/report.json"))
assert d["passed"] is True, d["verdict"]
assert d["verdict"] == "All executed checks on the installed OS passed", d["verdict"]
assert d["not_run_scenarios"], "не должны скрывать список незапущенных сценариев"
PY

# mark no -> FAIL and rc=1. Russian нет still works.
rc=0
bash "$SCRIPT" mark voice.aes-gcm-call нет "silence on the call" --out "$R1" >/dev/null || rc=$?
[ "$rc" -eq 1 ] || fail "mark нет должен дать rc=1"
[ "$(item_status "$R1" voice.aes-gcm-call)" = "FAIL" ] || fail "после mark нет статус != FAIL"
bash "$SCRIPT" mark voice.aes-gcm-call ok "call retest ok" --out "$R1" >/dev/null

R_RU="$TMP/r-ru"
bash "$SCRIPT" report --lang ru --out "$R_RU" >/dev/null || fail "report --lang ru rc!=0"
python3 - "$R_RU" <<'PY' || fail "report --lang ru не на русском"
import json, sys
d = json.load(open(sys.argv[1] + "/report.json"))
assert d["verdict"].startswith("ТРЕБУЕТСЯ ПОДТВЕРЖДЕНИЕ"), d["verdict"]
PY
bash "$SCRIPT" report --out "$R_RU" >/dev/null || fail "saved lang report rc!=0"
python3 - "$R_RU" <<'PY' || fail "сохранённый язык --out/lang не применился"
import json, sys
d = json.load(open(sys.argv[1] + "/report.json"))
assert d["verdict"].startswith("ТРЕБУЕТСЯ ПОДТВЕРЖДЕНИЕ"), d["verdict"]
PY
bash "$SCRIPT" report --lang en --out "$R_RU" >/dev/null || fail "report --lang en rc!=0"
python3 - "$R_RU" <<'PY' || fail "--lang en не перекрыл сохранённый русский"
import json, sys
d = json.load(open(sys.argv[1] + "/report.json"))
assert d["verdict"].startswith("MANUAL TESTS NEED CONFIRMATION"), d["verdict"]
PY

# 2. soak-eval на стабовом journalctl с реальным форматом вывода `take up 139.4M`.
STUB_J="$TMP/stubj"
mkdir -p "$STUB_J"
cat > "$STUB_J/journalctl" <<'EOF'
#!/usr/bin/env bash
printf 'Archived and active journals take up %s in the file system.\n' "${STUB_J_SIZE:-139.4M}"
EOF
chmod +x "$STUB_J/journalctl"

S_OK="$TMP/soak-ok"
mkdir -p "$S_OK"
echo 24 > "$S_OK/soak.hours"
echo 3600 > "$S_OK/soak.interval"
python3 - "$S_OK/soak.csv" <<'PY'
import sys
with open(sys.argv[1], "w") as f:
    f.write("epoch,time,doctor_rc,mem_avail_mb,var_used_pct,pids,restarts\n")
    base = 1700000000
    for i in range(26):
        f.write(f"{base + i*3600},t,0,{4000 - (i%3)},{30},500,0\n")
PY
PATH="$STUB_J:$PATH" bash "$SCRIPT" soak-eval --out "$S_OK" >/dev/null || fail "стабильный soak-eval вернул rc!=0"
PATH="$STUB_J:$PATH" bash "$SCRIPT" soak-eval --out "$S_OK" >/dev/null || fail "повторный soak-eval вернул rc!=0"
[ "$(grep -c '^soak.run	' "$S_OK/results.tsv")" -eq 1 ] || fail "дубль soak.run после повторного soak-eval"
[ "$(item_status "$S_OK" soak.run)" = "OK" ] || fail "стабильный soak.run != OK"
[ "$(item_status "$S_OK" soak.logs)" = "OK" ] || fail "soak.logs для 139.4M должен быть OK"

S_LEAK="$TMP/soak-leak"
mkdir -p "$S_LEAK"
echo 24 > "$S_LEAK/soak.hours"
echo 3600 > "$S_LEAK/soak.interval"
python3 - "$S_LEAK/soak.csv" <<'PY'
import sys
with open(sys.argv[1], "w") as f:
    f.write("epoch,time,doctor_rc,mem_avail_mb,var_used_pct,pids,restarts\n")
    base = 1700000000
    for i in range(26):
        f.write(f"{base + i*3600},t,0,{4000 - i*100},30,500,0\n")
PY
rc=0
PATH="$STUB_J:$PATH" bash "$SCRIPT" soak-eval --out "$S_LEAK" >/dev/null || rc=$?
[ "$rc" -eq 1 ] || fail "утечка памяти в soak не дала rc=1"
[ "$(item_status "$S_LEAK" soak.run)" = "FAIL" ] || fail "утечка soak.run != FAIL"

S_PART="$TMP/soak-part"
mkdir -p "$S_PART"
echo 72 > "$S_PART/soak.hours"
echo 600 > "$S_PART/soak.interval"
python3 - "$S_PART/soak.csv" <<'PY'
import sys
with open(sys.argv[1], "w") as f:
    f.write("epoch,time,doctor_rc,mem_avail_mb,var_used_pct,pids,restarts\n")
    base = 1700000000
    for i in range(13):
        f.write(f"{base + i*600},t,0,4000,30,500,0\n")
PY
PATH="$STUB_J:$PATH" bash "$SCRIPT" soak-eval --out "$S_PART" >/dev/null || fail "незавершённый soak дал rc!=0"
[ "$(item_status "$S_PART" soak.run)" = "PENDING" ] || fail "неполный soak.run != PENDING"

# 3. auto на фейковом дереве установленной системы и стабах команд.
FAKE="$TMP/root"
STUB="$TMP/stub"
BIN="$TMP/bin"
mkdir -p "$FAKE/etc/nida" "$FAKE/var/spool/mikopbx/cf/conf" "$FAKE/var/lib/nida" \
         "$FAKE/var/log" "$STUB" "$BIN"
printf 'NAME="Nida OS"\nPRETTY_NAME="Nida OS unit"\nID=nida\nVERSION_ID="1.4.13"\n' > "$FAKE/etc/os-release"
printf 'Asia/Dubai\n' > "$FAKE/etc/timezone"
printf 'unit-test-secret-pw\n' > "$FAKE/etc/nida/atc-admin-password"
chmod 700 "$FAKE/var/spool/mikopbx" "$FAKE/var/spool/mikopbx/cf"
printf 'db' > "$FAKE/var/spool/mikopbx/cf/conf/mikopbx.db"
chmod 600 "$FAKE/var/spool/mikopbx/cf/conf/mikopbx.db"
printf '{"status":"OK"}\n' > "$FAKE/var/lib/nida/doctor-last.json"
printf 'normal log line\n' > "$STUB/journal.txt"
printf 'tcp LISTEN 0 128 0.0.0.0:22 0.0.0.0:*\ntcp LISTEN 0 128 0.0.0.0:443 0.0.0.0:*\n' > "$STUB/ss.txt"
printf 'chain output { oifname "lo" meta skuid != 0 tcp dport { 80, 443 } drop; }\n' > "$STUB/nft.txt"
printf '  root raid1\n  data raid1\n' > "$STUB/lvs.txt"
printf '[/dev/dm-0].write_io_errs 0\n[/dev/dm-0].read_io_errs 0\n' > "$STUB/btrfs.txt"
printf '' > "$STUB/podman-logs.txt"
printf '200' > "$STUB/curl-root.txt"
printf '401' > "$STUB/curl-user.txt"
python3 - "$STUB/doctor.json" <<'PY'
import json, sys
names = [
    "mikopbx-image-pin", "timezone-set", "ntp-synchronized", "disk-space",
    "security-root-ssh-denied", "nft-policy-drop", "atc-dns-configured",
    "dns-resolve", "atc-password-not-in-journal",
]
checks = [{"group": "g", "check": n, "status": "OK"} for n in names]
checks += [
    {"group": "portal", "check": "onboard-client", "status": "SKIP"},
    {"group": "portal", "check": "onboard-secrets", "status": "OK"},
    {"group": "portal", "check": "onboard-tunnel", "status": "SKIP"},
]
json.dump({"host": "t", "result": "OK", "checks": checks}, open(sys.argv[1], "w"))
PY

cat > "$BIN/id" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-u" ]; then echo 0; else /usr/bin/id "$@"; fi
EOF
cat > "$BIN/ss" <<'EOF'
#!/usr/bin/env bash
cat "$STUB_DIR/ss.txt"
EOF
cat > "$BIN/nft" <<'EOF'
#!/usr/bin/env bash
cat "$STUB_DIR/nft.txt"
EOF
printf '  \n  \n' > "$STUB/lvs-health.txt"
cat > "$BIN/lvs" <<'EOF'
#!/usr/bin/env bash
case "$*" in
    *lv_health_status*) cat "$STUB_DIR/lvs-health.txt" ;;
    *) cat "$STUB_DIR/lvs.txt" ;;
esac
EOF
cat > "$BIN/btrfs" <<'EOF'
#!/usr/bin/env bash
cat "$STUB_DIR/btrfs.txt"
EOF
cat > "$BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$BIN/journalctl" <<'EOF'
#!/usr/bin/env bash
cat "$STUB_DIR/journal.txt"
EOF
cat > "$BIN/curl" <<'EOF'
#!/usr/bin/env bash
cat "$STUB_DIR/curl-root.txt"
EOF
cat > "$BIN/su" <<'EOF'
#!/usr/bin/env bash
for last; do :; done
case "$last" in
    *extensions*) cat "$STUB_DIR/curl-user.txt" ;;
    *test*) cat "$STUB_DIR/nobody-leak.txt" 2>/dev/null || true ;;
esac
EOF
cat > "$BIN/ip" <<'EOF'
#!/usr/bin/env bash
if [ "${3:-}" = "wg-box" ]; then exit 1; fi
exit 0
EOF
cat > "$BIN/podman" <<'EOF'
#!/usr/bin/env bash
case "$*" in
    ps*) echo "mikopbx localhost/nida/mikopbx:unit" ;;
    images*) echo "localhost/nida/mikopbx:unit" ;;
    logs*) cat "$STUB_DIR/podman-logs.txt" ;;
    exec*resolv.conf*) printf 'nameserver 192.0.2.53\n' ;;
    *) exit 0 ;;
esac
EOF
cat > "$BIN/nida-doctor" <<'EOF'
#!/usr/bin/env bash
for a in "$@"; do
    if [ "$a" = "--json" ]; then cat "$STUB_DIR/doctor.json"; exit 0; fi
done
exit "${STUB_DOCTOR_RC:-0}"
EOF
cat > "$BIN/nida-debug" <<'EOF'
#!/usr/bin/env bash
out=""
while [ $# -gt 0 ]; do
    [ "$1" = "--out" ] && { out="$2"; shift 2; continue; }
    shift
done
d=$(mktemp -d)
mkdir -p "$d/nida-debug"
printf 'ok\n' > "$d/nida-debug/sysinfo.txt"
[ ! -f "$STUB_DIR/make-leak" ] || printf 'PrivateKey = ZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZZ=\n' > "$d/nida-debug/leak.txt"
tar -C "$d" -czf "$out" nida-debug
rm -rf "$d"
echo "$out"
EOF
chmod +x "$BIN"/*

export STUB_DIR="$STUB"
export NIDA_CHECK_ROOT="$FAKE"
AUTO_OUT="$TMP/auto-out"

if ! PATH="$BIN:$PATH" bash "$SCRIPT" auto --out "$AUTO_OUT" --expect-mirror > "$TMP/auto1.log" 2>&1; then
    cat "$TMP/auto1.log"
    fail "зелёный auto вернул rc!=0"
fi

for id in svc.doctor svc.web sec.root-ssh sec.ports sec.db-perms sec.pw-journal sec.debug-archive disk.btrfs-errors mirror.layout; do
    st=$(item_status "$AUTO_OUT" "$id") || fail "нет строки $id в report.json"
    [ "$st" = "OK" ] || { cat "$TMP/auto1.log"; fail "зелёный auto: $id=$st вместо OK"; }
done

# Повторный auto (неинтерактивный) НЕ должен сбрасывать ручные mark.
bash "$SCRIPT" mark voice.test-call ok "call confirmed before auto" --out "$AUTO_OUT" >/dev/null
bash "$SCRIPT" mark voice.aes-gcm-call ok "AES-GCM confirmed before auto" --out "$AUTO_OUT" >/dev/null
bash "$SCRIPT" mark sec.ssh-login ok "ssh confirmed before auto" --out "$AUTO_OUT" >/dev/null
PATH="$BIN:$PATH" bash "$SCRIPT" auto --out "$AUTO_OUT" --expect-mirror >/dev/null || fail "auto после mark упал"
python3 - "$AUTO_OUT/report.json" <<'PY' || fail "auto сбросил ручные mark или не поднял passed"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["passed"] is True, d["verdict"]
assert d["not_run_scenarios"], "незапущенные сценарии должны быть перечислены"
PY

# Инъекции отказов на установленной ОС.
printf 'tcp LISTEN 0 128 0.0.0.0:3306 0.0.0.0:*\n' >> "$STUB/ss.txt"
rc=0
PATH="$BIN:$PATH" bash "$SCRIPT" auto --out "$AUTO_OUT" --expect-mirror >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 1 ] || fail "порт 3306 наружу не дал rc=1"
[ "$(item_status "$AUTO_OUT" sec.ports)" = "FAIL" ] || fail "sec.ports должен быть FAIL"
[ "$(grep -c '^sec.ports	' "$AUTO_OUT/results.tsv")" -eq 1 ] || fail "дубль строки sec.ports"

: > "$STUB/make-leak"
sed -i '/0.0.0.0:3306/d' "$STUB/ss.txt"
rc=0
PATH="$BIN:$PATH" bash "$SCRIPT" auto --out "$AUTO_OUT" --expect-mirror >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 1 ] || fail "ключ в debug-архиве не дал rc=1"
[ "$(item_status "$AUTO_OUT" sec.debug-archive)" = "FAIL" ] || fail "sec.debug-archive должен быть FAIL"

rm -f "$STUB/make-leak"
printf 'leaked unit-test-secret-pw in log\n' >> "$STUB/journal.txt"
rc=0
PATH="$BIN:$PATH" bash "$SCRIPT" auto --out "$AUTO_OUT" --expect-mirror >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 1 ] || fail "пароль в журнале не дал rc=1"
[ "$(item_status "$AUTO_OUT" sec.pw-journal)" = "FAIL" ] || fail "sec.pw-journal должен быть FAIL"
printf 'normal log line\n' > "$STUB/journal.txt"

# Зеркало без одного диска: lv_layout остаётся raid1, но lv_health_status непустой.
printf '  partial\n  partial\n' > "$STUB/lvs-health.txt"
M_OUT="$TMP/mirror-degraded"
rc=0
PATH="$BIN:$PATH" bash "$SCRIPT" auto --out "$M_OUT" >/dev/null 2>&1 || rc=$?
[ "$(item_status "$M_OUT" mirror.layout)" = "FAIL" ] || fail "деградированное зеркало: mirror.layout должен быть FAIL"
[ "$rc" -eq 1 ] || fail "деградированное зеркало не дало rc=1"
printf '  \n  \n' > "$STUB/lvs-health.txt"

# 4. powercut без терминала: циклы считаются, но серия не объявляется OK без подтверждения веб.
BOOT_ID="$FAKE/proc/sys/kernel/random/boot_id"
mkdir -p "$(dirname "$BOOT_ID")"
PC_OUT="$TMP/pc-out"
echo boot-1 > "$BOOT_ID"
PATH="$BIN:$PATH" bash "$SCRIPT" powercut --cycles 2 --out "$PC_OUT" </dev/null >/dev/null
rc=0
PATH="$BIN:$PATH" bash "$SCRIPT" powercut --cycles 2 --out "$PC_OUT" </dev/null >/dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "powercut без перезагрузки должен отказать"
[ "$(cat "$PC_OUT/powercut.count")" = "1" ] || fail "powercut засчитал цикл без перезагрузки"
! grep -q '^powercut.c002' "$PC_OUT/results.tsv" || fail "записан цикл без перезагрузки"
echo boot-2 > "$BOOT_ID"
PATH="$BIN:$PATH" bash "$SCRIPT" powercut --cycles 2 --out "$PC_OUT" </dev/null >/dev/null
[ "$(item_status "$PC_OUT" powercut.summary)" = "PENDING" ] || fail "powercut без подтверждения веб не должен быть OK"

echo boot-3 > "$BOOT_ID"
STUB_DOCTOR_RC=1 PATH="$BIN:$PATH" bash "$SCRIPT" powercut --cycles 3 --out "$PC_OUT" </dev/null >/dev/null || true
# третий цикл запустится с fail doctor, но --cycles поменялся на 3; проверяем падение цикла
[ "$(item_status "$PC_OUT" powercut.c003)" = "FAIL" ] || fail "powercut при doctor_rc!=0 должен дать FAIL цикла"

printf '  partial\n  partial\n' > "$STUB/lvs-health.txt"
PATH="$BIN:$PATH" bash "$SCRIPT" powercut --cycles 2 --out "$TMP/pc-degraded" </dev/null >/dev/null || true
[ "$(item_status "$TMP/pc-degraded" powercut.c001)" = "FAIL" ] || fail "powercut при деградированном зеркале должен дать FAIL цикла"
printf '  \n  \n' > "$STUB/lvs-health.txt"

# 5. OTA негатив и позитив.
cat > "$BIN/nida-snapshot" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "list" ]; then
    [ ! -f "$STUB_DIR/snap-list.txt" ] || { cat "$STUB_DIR/snap-list.txt"; exit 0; }
    [ -f "$STUB_DIR/snap-created" ] && echo pre-update
fi
exit 0
EOF
cat > "$BIN/nida-update" <<'EOF'
#!/usr/bin/env bash
pkg="$1"
if grep -q corrupted "${pkg}.asc" 2>/dev/null; then
    if [ "${STUB_ACCEPT_BAD_SIG:-0}" = "1" ]; then
        touch "$STUB_DIR/snap-created"
        echo "OK: обновление АТС завершено"
        exit 0
    fi
    echo "nida-update: GPG-подпись пакета НЕВЕРНА — пакет отклонён"
    exit 2
fi
touch "$STUB_DIR/snap-created"
echo "OK: обновление АТС завершено"
exit 0
EOF
chmod +x "$BIN/nida-snapshot" "$BIN/nida-update"
PKG="$TMP/nida-update-test.tar"
echo dummy-payload > "$PKG"
echo good-sig > "${PKG}.asc"
OTA_OUT="$TMP/ota-ok"
STUB_ACCEPT_BAD_SIG=0 PATH="$BIN:$PATH" bash "$SCRIPT" ota "$PKG" --yes --out "$OTA_OUT" >/dev/null 2>&1 || fail "штатный ota rc!=0"
[ "$(item_status "$OTA_OUT" ota.bad-sig)" = "OK" ] || fail "ota.bad-sig != OK"
[ "$(item_status "$OTA_OUT" ota.apply)" = "OK" ] || fail "ota.apply != OK"

OTA_BAD="$TMP/ota-bad"
STUB_ACCEPT_BAD_SIG=1 PATH="$BIN:$PATH" bash "$SCRIPT" ota "$PKG" --yes --out "$OTA_BAD" >/dev/null 2>&1 && {
    fail "ota не дал FAIL при принятии битой подписи"
}
[ "$(item_status "$OTA_BAD" ota.bad-sig)" = "FAIL" ] || fail "ota.bad-sig должен быть FAIL"

# rollback: по метке берётся последний снапшот, в nida-rollback уходит полное имя.
cat > "$BIN/nida-rollback" <<'EOF'
#!/usr/bin/env bash
echo "$1" > "$STUB_DIR/rollback-arg"
EOF
chmod +x "$BIN/nida-rollback"
snap_list() {  # snap_list <имя> [часть для пропуска]
    local name="$1" part skip="${2:-}"
    for part in @snapshots/"$name"-@ @snapshots/"$name"-@var_log \
                .snapshots/"$name"-mikopbx-cf .snapshots/"$name"-mikopbx-storage; do
        [ "$part" = "$skip" ] || echo "ID 260 gen 30 cgen 30 top level 258 otime 2026-12-30 10:15:00 path $part"
    done
}
OLD=20261201-090000-pre-update
NEW=20261230-101500-pre-update
RB_OUT="$TMP/rb-out"
run_rb() {
    rm -f "$STUB/rollback-arg"
    PATH="$BIN:$PATH" bash "$SCRIPT" rollback "$@" --yes --out "$RB_OUT" >/dev/null 2>&1
}
{ snap_list "$NEW"; snap_list "$OLD"; snap_list 20261231-000000-pre-update-x; } > "$STUB/snap-list.txt"
run_rb pre-update || fail "rollback pre-update вернул rc!=0"
[ "$(cat "$STUB/rollback-arg")" = "$NEW" ] || fail "rollback pre-update не выбрал последний снапшот: $(cat "$STUB/rollback-arg")"
[ "$(cat "$RB_OUT/ota-rollback-target.txt")" = "$NEW" ] || fail "в ota-rollback-target.txt не полное имя"
run_rb || fail "rollback без аргумента вернул rc!=0"
[ "$(cat "$STUB/rollback-arg")" = "$NEW" ] || fail "rollback без аргумента не выбрал последний pre-update"
run_rb "$OLD" || fail "rollback по полному имени вернул rc!=0"
[ "$(cat "$STUB/rollback-arg")" = "$OLD" ] || fail "rollback по полному имени выбрал другой снапшот"

rm -f "$RB_OUT/ota-rollback-target.txt"
for part in "@snapshots/$NEW-@" "@snapshots/$NEW-@var_log" ".snapshots/$NEW-mikopbx-cf" ".snapshots/$NEW-mikopbx-storage"; do
    { snap_list "$OLD"; snap_list "$NEW" "$part"; } > "$STUB/snap-list.txt"
    ! run_rb pre-update || fail "rollback принял снапшот без $part"
    ! run_rb "$NEW" || fail "rollback по полному имени принял снапшот без $part"
    [ ! -e "$STUB/rollback-arg" ] || fail "nida-rollback вызван без части $part"
done
snap_list "$OLD" > "$STUB/snap-list.txt"
! run_rb no-such || fail "rollback принял несуществующий снапшот"
[ ! -e "$STUB/rollback-arg" ] || fail "nida-rollback вызван для несуществующего снапшота"
[ ! -e "$RB_OUT/ota-rollback-target.txt" ] || fail "отклонённый rollback записал target"

# 6. restore-data на установленной ОС (фейковый корень): данные восстанавливаются,
# system-etc.tar.zst НЕ применяется, при битой сумме — отказ до остановки АТС.
printf 'All services are fully loaded welcome\n' > "$STUB/podman-logs.txt"
BD="$TMP/usb/nida-backup-test-1.tar.zst"
mkdir -p "$BD" "$TMP/bak-src"
printf 'FROM_BACKUP\n' > "$FAKE/var/spool/mikopbx/cf/conf/marker-restored.txt"
printf 'BEFORE\n' > "$FAKE/var/spool/mikopbx/cf/conf/only-old.txt"
printf 'HACKED_HOST\n' > "$TMP/bak-src/hostname"
printf 'original-host\n' > "$FAKE/etc/hostname"
mkdir -p "$TMP/bak-data/var/spool/mikopbx/cf/conf" "$TMP/bak-etc/etc"
cp "$FAKE/var/spool/mikopbx/cf/conf/marker-restored.txt" "$TMP/bak-data/var/spool/mikopbx/cf/conf/"
cp "$FAKE/var/spool/mikopbx/cf/conf/only-old.txt" "$TMP/bak-data/var/spool/mikopbx/cf/conf/"
cp "$TMP/bak-src/hostname" "$TMP/bak-etc/etc/hostname"
tar -C "$TMP/bak-data" --zstd -cf "$BD/data.tar.zst" var
tar -C "$TMP/bak-etc" --zstd -cf "$BD/system-etc.tar.zst" etc
echo '{}' > "$BD/backup-manifest.json"
(cd "$BD" && sha256sum data.tar.zst system-etc.tar.zst > SHA256SUMS)

# Удаляем marker и меняем old-файл, чтобы проверить реальное восстановление.
rm "$FAKE/var/spool/mikopbx/cf/conf/marker-restored.txt"
printf 'CORRUPTED\n' > "$FAKE/var/spool/mikopbx/cf/conf/only-old.txt"

R_OUT="$TMP/restore-out"
PATH="$BIN:$PATH" bash "$SCRIPT" restore-data "$BD" --yes --out "$R_OUT" >/dev/null \
    || fail "restore-data вернул rc!=0"
[ "$(cat "$FAKE/var/spool/mikopbx/cf/conf/only-old.txt")" = "BEFORE" ] || fail "данные не восстановлены из бэкапа"
[ "$(cat "$FAKE/etc/hostname")" = "original-host" ] || fail "system-etc.tar.zst не должен перезаписывать /etc"
[ "$(item_status "$R_OUT" backup.restore)" = "OK" ] || fail "backup.restore != OK"

printf 'bad byte\n' >> "$BD/data.tar.zst"
rc=0
PATH="$BIN:$PATH" bash "$SCRIPT" restore-data "$BD" --yes --out "$R_OUT" >/dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "битый бэкап по sha256 должен отклоняться"

# 7. Звонки через оператора: отмечаются через mark, до этого числятся незапущенными.
not_run_has() { grep -q -- "$2" <(python3 -c 'import json,sys; print("\n".join(json.load(open(sys.argv[1]))["not_run_scenarios"]))' "$1/report.json"); }
not_run_has "$R1" voice.trunk-in || fail "звонки через оператора не в списке незапущенных"
not_run_has "$R1" 'subcommand portal' || fail "портал не в списке незапущенных"
not_run_has "$AUTO_OUT" 'subcommand mirror' || fail "зеркало не в списке незапущенных"
bash "$SCRIPT" mark voice.trunk-in ok --out "$R1" >/dev/null
not_run_has "$R1" voice.trunk-out || fail "исходящий звонок пропал из незапущенных"
bash "$SCRIPT" mark voice.trunk-out ok --out "$R1" >/dev/null
! not_run_has "$R1" voice.trunk || fail "отмеченные звонки остались в незапущенных"
grep -q 'Incoming call' "$R1/results.tsv" || fail "нет названия для voice.trunk-in"

printf '#!/bin/sh\nexit 0\n' > "$BIN/sleep"
cat > "$BIN/pvs" <<'EOF2'
#!/usr/bin/env bash
cat "$STUB_DIR/pvs.txt"
EOF2
sed -i 's|    \*lv_health_status\*)|    *sync_percent*) cat "$STUB_DIR/lvs-sync.txt" ;;\n&|' "$BIN/lvs"
chmod +x "$BIN/sleep" "$BIN/pvs"
run() { PATH="$BIN:$PATH" bash "$SCRIPT" "$@" </dev/null >/dev/null 2>&1; }
expect() { [ "$(item_status "$1" "$2")" = "$3" ] || fail "$2 != $3: $(cat "$1/results.tsv")"; }
both() { printf '  \n  \n' > "$STUB/lvs-health.txt"; printf '  /dev/sda2 uuid-a\n  /dev/sdb2 uuid-b\n' > "$STUB/pvs.txt"; }
only() { printf '  partial\n  partial\n' > "$STUB/lvs-health.txt"; printf '  /dev/sda2 %s\n  [unknown] uuid-x\n' "$1" > "$STUB/pvs.txt"; }
printf '  raid,raid1 100.00\n  raid,raid1 100,00\n' > "$STUB/lvs-sync.txt"

# 8. mirror: по очереди без каждого диска, затем возврат и синхронизация.
MIR="$TMP/mirror"
both; echo m1 > "$BOOT_ID"
run mirror --out "$MIR" || fail "старт mirror"
expect "$MIR" mirror.summary PENDING
! run mirror --out "$MIR" || fail "mirror без вынутого диска должен отказать"
only uuid-b
! run mirror --out "$MIR" || fail "mirror без перезагрузки должен отказать"
echo m2 > "$BOOT_ID"
run mirror --out "$MIR" || fail "mirror без первого диска"
expect "$MIR" mirror.disk1-boot OK
expect "$MIR" mirror.disk1-call PENDING
bash "$SCRIPT" mark mirror.disk1-call ok --out "$MIR" >/dev/null
run mirror --out "$MIR" || fail "повтор mirror без диска"
expect "$MIR" mirror.disk1-call OK
both; echo m3 > "$BOOT_ID"
printf '  raid,raid1 100.00\n  raid,raid1 42.50\n' > "$STUB/lvs-sync.txt"
run mirror --out "$MIR" || fail "mirror во время синхронизации"
expect "$MIR" mirror.disk1-sync PENDING
printf '  raid,raid1 100.00\n  raid,raid1 100.00\n' > "$STUB/lvs-sync.txt"
run mirror --out "$MIR" || fail "mirror после синхронизации"
expect "$MIR" mirror.disk1-sync OK
only uuid-b; echo m4 > "$BOOT_ID"
! run mirror --out "$MIR" || fail "повтор того же диска должен отказать"
only uuid-a
printf '503' > "$STUB/curl-root.txt"
! run mirror --out "$MIR" || fail "mirror с неработающей АТС должен дать rc=1"
expect "$MIR" mirror.disk2-boot FAIL
expect "$MIR" mirror.summary FAIL
printf '200' > "$STUB/curl-root.txt"
run mirror --out "$MIR" || fail "повтор mirror после сбоя"
both; echo m5 > "$BOOT_ID"
run mirror --out "$MIR" || fail "mirror после второго диска"
expect "$MIR" mirror.summary PENDING
bash "$SCRIPT" mark mirror.disk2-call ok --out "$MIR" >/dev/null
expect "$MIR" mirror.summary OK
! not_run_has "$MIR" 'subcommand mirror' || fail "пройденное зеркало осталось в незапущенных"

# Отмеченный вручную провал загрузки не затирается следующим запуском.
MF="$TMP/mirror-noboot"
run mirror --out "$MF" || fail "старт mirror"
bash "$SCRIPT" mark mirror.disk1-boot no --out "$MF" >/dev/null || true
only uuid-a; echo m6 > "$BOOT_ID"
! run mirror --out "$MF" || fail "mirror продолжил после ручного FAIL"
bash "$SCRIPT" report --out "$MF" >/dev/null || true
expect "$MF" mirror.disk1-boot FAIL
both

# 9. portal: подключение, туннель, перезагрузка.
POR="$TMP/portal"
cat > "$BIN/ip" <<'EOF2'
#!/usr/bin/env bash
[ "${3:-}" != "wg-box" ] || [ -f "$STUB_DIR/wg.txt" ]
EOF2
printf '#!/bin/sh\ncat "$STUB_DIR/wg.txt"\n' > "$BIN/wg"
chmod +x "$BIN/wg"
run portal --out "$POR" || fail "старт portal"
expect "$POR" portal.connect PENDING
mkdir -p "$FAKE/etc/nida/onboard"
# Портал принял подключение, но туннель не поднялся: state.json ещё нет.
echo '{}' > "$FAKE/etc/nida/onboard/connect-answer.json"
! run portal --out "$POR" || fail "portal без туннеля после подключения должен дать rc=1"
expect "$POR" portal.connect FAIL
rm "$FAKE/etc/nida/onboard/connect-answer.json"
echo '{}' > "$FAKE/etc/nida/onboard/state.json"
printf 'key\t0\n' > "$STUB/wg.txt"
! run portal --out "$POR" || fail "portal без handshake должен дать rc=1"
expect "$POR" portal.connect FAIL
printf 'key\t%s\n' "$(date +%s)" > "$STUB/wg.txt"
run portal --out "$POR" || fail "portal с туннелем"
expect "$POR" portal.connect OK
expect "$POR" portal.after-reboot PENDING
! run portal --out "$POR" || fail "portal без перезагрузки должен отказать"
echo p2 > "$BOOT_ID"
rm "$STUB/wg.txt"
! run portal --out "$POR" || fail "portal без туннеля после ребута должен дать rc=1"
expect "$POR" portal.after-reboot FAIL
printf 'key\t%s\n' "$(date +%s)" > "$STUB/wg.txt"
run portal --out "$POR" || fail "portal после ребута"
expect "$POR" portal.after-reboot OK
! not_run_has "$POR" 'subcommand portal' || fail "пройденный портал остался в незапущенных"

echo "PASS prod-readiness-check"
