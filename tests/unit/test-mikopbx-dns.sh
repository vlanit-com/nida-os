#!/usr/bin/env bash
# tests/unit/test-mikopbx-dns.sh — DNS мастера в контейнере MikoPBX (issue #94).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail=0
ok()  { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

check() {
    local name="$1"
    shift
    if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi
}

export PYTHONPATH="$ROOT/provisioning${PYTHONPATH:+:$PYTHONPATH}"
export LOG_FILE="$TMP/install.log"
# shellcheck source=../../installer/lib/common.sh
. "$ROOT/installer/lib/common.sh"
# shellcheck source=../../installer/lib/deploy.sh
. "$ROOT/installer/lib/deploy.sh"

make_target() {
    local name="$1"
    local track="$2"
    local root="$TMP/$name"
    mkdir -p "$root/etc/nida"
    cp "$ROOT/rootfs/etc-nida-mikopbx-container.conf" "$root/etc/nida/mikopbx-container.conf"
    if [ "$track" = alpine ]; then
        printf 'ID=alpine\n' > "$root/etc/os-release"
        mkdir -p "$root/etc/init.d"
        printf '#!/sbin/openrc-run\n' > "$root/etc/init.d/mikopbx"
        chmod +x "$root/etc/init.d/mikopbx"
    else
        printf 'ID=debian\n' > "$root/etc/os-release"
        mkdir -p "$root/etc/containers/systemd"
        cp "$ROOT/quadlet/mikopbx.container" "$root/etc/containers/systemd/mikopbx.container"
    fi
    printf '%s\n' "$root"
}

quadlet_of() { printf '%s/etc/containers/systemd/mikopbx.container\n' "$1"; }

# --- 1. Debian deploy.sh: 1 DNS, повторный вызов с 2 DNS, переживает NIDA-ENV ---
D1="$(make_target d1 debian)"
SYS_MNT="$D1"
configure_target_mikopbx "PBX" "admin" "SecretPass123" "Asia/Dubai" "149.112.112.112"
Q1="$(quadlet_of "$D1")"
[ "$(grep -c '^DNS=' "$Q1")" = "1" ] && grep -q '^DNS=149\.112\.112\.112$' "$Q1" \
    && ok "Debian 1 DNS записан одной строкой DNS= в quadlet" \
    || bad "Debian 1 DNS в quadlet"
grep -q '^DNS=149\.112\.112\.112$' "$D1/etc/nida/mikopbx-container.conf" \
    && ok "Debian 1 DNS сохранён в mikopbx-container.conf" \
    || bad "Debian 1 DNS в mikopbx-container.conf"
grep -q '^STOP_TIMEOUT=120$' "$D1/etc/nida/mikopbx-container.conf" \
    && ok "mikopbx-container.conf сохранил STOP_TIMEOUT" || bad "STOP_TIMEOUT потерян"
! grep -q 'SecretPass123' "$Q1" \
    && ok "пароль не попал в quadlet" || bad "пароль в открытом виде в quadlet"
[ "$(stat -c %a "$Q1")" = "600" ] && ok "quadlet остался 0600" || bad "права quadlet"

SYS_MNT="$D1"
configure_target_mikopbx "PBX" "admin" "SecretPass123" "Asia/Dubai" "1.1.1.1 1.0.0.1"
PYTHONPATH="$ROOT/provisioning" python3 - "$Q1" <<'PY'
import sys
sys.path.insert(0, "/opt/nida/provisioning")
import nida_quadlet
p = sys.argv[1]
nida_quadlet.write_env_block(p, [("PBX_NAME", "Reprovisioned"), ("PBX_TIMEZONE", "UTC")])
nida_quadlet.write_env_block(p, [("PBX_NAME", "Reprovisioned2")])
PY
DNS_LINES="$(grep '^DNS=' "$Q1")"
[ "$DNS_LINES" = $'DNS=1.1.1.1\nDNS=1.0.0.1' ] \
    && ok "Debian 2 DNS порядок сохранён, старый DNS удалён, переживает повторный write_env_block" \
    || bad "Debian 2 DNS / write_env_block: $DNS_LINES"
grep -q '^DNS=1\.1\.1\.1,1\.0\.0\.1$' "$D1/etc/nida/mikopbx-container.conf" \
    && ok "mikopbx-container.conf хранит CSV двух DNS" || bad "CSV двух DNS в conf"
[ "$(grep -c 'NIDA-ENV-BEGIN' "$Q1")" = "1" ] \
    && ok "маркер NIDA-ENV-BEGIN один" || bad "дубль NIDA-ENV"

# Quadlet 5.4 dryrun (если бинарь есть на хосте): DNS= превращается в --dns
if [ -x /usr/libexec/podman/quadlet ]; then
    QDRY="$TMP/quadlet-dry"
    mkdir -p "$QDRY"
    cp "$Q1" "$QDRY/mikopbx.container"
    if QUADLET_UNIT_DIRS="$QDRY" /usr/libexec/podman/quadlet -dryrun >"$TMP/dry.out" 2>"$TMP/dry.err" \
        && grep -q -- '--dns 1.1.1.1' "$TMP/dry.out" && grep -q -- '--dns 1.0.0.1' "$TMP/dry.out"; then
        ok "quadlet -dryrun генерирует --dns 1.1.1.1 и --dns 1.0.0.1"
    else
        bad "quadlet -dryrun не сгенерировал --dns"
    fi
fi

# DNS из NET_DNS при вызове с 4 аргументами (совместимость сигнатуры)
D3="$(make_target d3 debian)"
SYS_MNT="$D3"
NET_DNS="9.9.9.10" configure_target_mikopbx "PBX" "admin" "Passw0rd123" "UTC"
grep -q '^DNS=9\.9\.9\.10$' "$(quadlet_of "$D3")" \
    && ok "4-аргументный вызов берёт NET_DNS" || bad "fallback на NET_DNS"

D4="$(make_target d4 debian)"
(unset NET_DNS; SYS_MNT="$D4"; export SYS_MNT; configure_target_mikopbx "PBX" "admin" "Passw0rd123")
grep -q '^DNS=9\.9\.9\.9$' "$(quadlet_of "$D4")" \
    && ok "дефолт без NET_DNS — 9.9.9.9" || bad "дефолт 9.9.9.9"

# Инъекции и невалидные адреса -> 9.9.9.9
for idx in 1 2 3 4; do
    D_BAD="$(make_target "bad$idx" debian)"
    case "$idx" in
        1) BAD_DNS=$'9.9.9.9\nExecStart=/tmp/nida-injected-pwn' ;;
        2) BAD_DNS="9.9.9.9;touch $TMP/nida-shell-pwn" ;;
        3) BAD_DNS="999.1.1.1" ;;
        4) BAD_DNS="2001:db8::1" ;;
    esac
    SYS_MNT="$D_BAD"
    configure_target_mikopbx "PBX" "admin" "Passw0rd123" "UTC" "$BAD_DNS"
    QB="$(quadlet_of "$D_BAD")"
    [ "$(grep -c '^DNS=' "$QB")" = "1" ] && grep -q '^DNS=9\.9\.9\.9$' "$QB" \
        && ! grep -q 'nida-injected-pwn' "$QB" \
        && ok "инъекция/невалид #$idx заменена дефолтом 9.9.9.9" \
        || bad "инъекция/невалид #$idx не обезврежена"
done
[ ! -e "$TMP/nida-shell-pwn" ] && ok "shell-инъекция DNS не выполнилась" || bad "создан файл инъекции"

# --- 2. Alpine deploy.sh и OpenRC podman run ---
A1="$(make_target a1 alpine)"
SYS_MNT="$A1"
configure_target_mikopbx "PBX-A" "admin" "SecretPass123" "UTC" "1.1.1.1,1.0.0.1"
grep -q '^DNS=1\.1\.1\.1,1\.0\.0\.1$' "$A1/etc/nida/mikopbx-container.conf" \
    && ok "Alpine DNS CSV в mikopbx-container.conf" || bad "Alpine DNS CSV"
! grep -q '^DNS=' "$A1/etc/nida/mikopbx.env" \
    && ok "Alpine DNS не кладётся в mikopbx.env (не ломает _env_args)" || bad "DNS попал в mikopbx.env"
grep -q '^PBX_TIMEZONE=UTC$' "$A1/etc/nida/mikopbx.env" \
    && ok "Alpine mikopbx.env сохраняет остальные переменные" || bad "mikopbx.env испорчен"

ALP_CONF="$A1/etc/nida/mikopbx-container.conf"
DNS_OUT="$(source "$ROOT/rootfs/alpine/mikopbx.openrc"; CONF_FILE="$ALP_CONF"; _dns_args)"
[ "$DNS_OUT" = "--dns=1.1.1.1 --dns=1.0.0.1 " ] \
    && ok "OpenRC _dns_args возвращает два --dns" || bad "OpenRC _dns_args: $DNS_OUT"

run_openrc_start() {
    local conf="$1" envf="$2" args_file="$3"
    ARGS_FILE="$args_file" OPENRC_CONF="$conf" OPENRC_ENV="$envf" bash -c '
        source "$1"
        CONF_FILE="$OPENRC_CONF"
        ENV_FILE="$OPENRC_ENV"
        IMAGE_REF="localhost/nida/mikopbx:test"
        ebegin() { :; }
        eend() { :; }
        podman() {
            if [ "$1" = run ]; then
                shift
                printf "%s\n" "$@" > "$ARGS_FILE"
            fi
            return 0
        }
        start >/dev/null
    ' _ "$ROOT/rootfs/alpine/mikopbx.openrc"
}

ENV_OK="$TMP/env-ok"
printf 'PBX_NAME=PBX-A\nTZ=UTC\n' > "$ENV_OK"
ARGS1="$TMP/openrc-args-1"
run_openrc_start "$ALP_CONF" "$ENV_OK" "$ARGS1"
grep -qx -- '--dns=1.1.1.1' "$ARGS1" && grep -qx -- '--dns=1.0.0.1' "$ARGS1" \
    && grep -qx -- '--network=host' "$ARGS1" \
    && ok "OpenRC podman run получает отдельные argv --dns=..." || bad "OpenRC podman run argv DNS"

BAD_CONF="$TMP/bad-dns.conf"
printf 'STOP_TIMEOUT=120\nDNS=9.9.9.9;touch\n' > "$BAD_CONF"
ARGS_BAD="$TMP/openrc-args-bad"
run_openrc_start "$BAD_CONF" "$ENV_OK" "$ARGS_BAD"
grep -qx -- '--dns=9.9.9.9' "$ARGS_BAD" \
    && ! grep -qE 'touch|999\.|[;$\`]' "$ARGS_BAD" \
    && ok "OpenRC повреждённый DNS -> только безопасный --dns=9.9.9.9" || bad "OpenRC инъекция DNS"

printf 'DNS=999.1.1.1,1.0.0.1\n' > "$BAD_CONF"
MIX_OUT="$(source "$ROOT/rootfs/alpine/mikopbx.openrc"; CONF_FILE="$BAD_CONF"; _dns_args)"
[ "$MIX_OUT" = "--dns=1.0.0.1 " ] \
    && ok "OpenRC отбрасывает невалидный токен из смешанного CSV" || bad "OpenRC mixed CSV: $MIX_OUT"

# --- 3. sync_dns в nida-atc-password-heal.sh (моки curl/podman/systemctl, без PHP) ---
FH="$TMP/healcase"
mkdir -p "$FH/bin"
printf 'admin-secret-pass' > "$FH/pw"
printf 'Europe/Moscow\n' > "$FH/tz"
cat > "$FH/mikopbx-container.conf" <<'EOF'
STOP_TIMEOUT=120
PIDS_LIMIT=8192
DNS=1.1.1.1,1.0.0.1
EOF

cat > "$FH/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$FH/bin/logger" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$FH/bin/podman" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
    inspect) echo true ;;
    logs) echo "MikoPBX 2026.6.99 All services are fully loaded welcome" ;;
esac
exit 0
EOF
cat > "$FH/bin/curl" <<'EOF'
#!/usr/bin/env bash
url=""
out=""
prev=""
for a in "$@"; do
    case "$a" in http*) url="$a" ;; esac
    [ "$prev" = "-o" ] && out="$a"
    prev="$a"
done
printf '%s\n' "$*" >> "$FAKE_DIR/curl-calls.log"
case "$url" in
    *network:getConfig*)
        cp "$FAKE_DIR/get.json" "$out"
        ;;
    *network:saveConfig*)
        for a in "$@"; do
            case "$a" in @*) cp "${a#@}" "$FAKE_DIR/last-post.json" ;; esac
        done
        printf '{"result":true,"data":{}}\n' > "$out"
        ;;
    *auth:login*)
        printf '{"accessToken":"fake-token"}\n'
        ;;
    *time-settings*)
        case " $* " in
            *" -X PATCH "*) printf '{"result":true}\n' ;;
            *) printf '{"PBXTimezone":"Europe/Moscow"}\n' ;;
        esac
        ;;
    *)
        printf '{"result":true}\n'
        ;;
esac
exit 0
EOF
chmod +x "$FH/bin/"*

sed \
    -e "s|/etc/nida/atc-admin-password|$FH/pw|g" \
    -e "s|/etc/timezone|$FH/tz|g" \
    "$ROOT/rootfs/nida-atc-password-heal.sh" > "$FH/heal.sh"
chmod +x "$FH/heal.sh"

write_get_fixture() {
    local p="$1" s="$2"
    python3 - "$FH/get.json" "$p" "$s" <<'PY'
import json, sys
path, p, s = sys.argv[1:4]
data = {
    "result": True,
    "data": {
        "internetInterfaceId": "1",
        "interfaces": [{
            "id": "1", "name": "eth0", "interface": "eth0",
            "ipaddr": "192.168.1.50", "subnet": "24", "gateway": "192.168.1.1",
            "dhcp": True, "internet": True, "disabled": False,
            "hostname": "mikopbx", "domain": "example.local",
            "primarydns": p, "secondarydns": s,
            "ipv6_mode": "0", "ipv6addr": "", "vlanid": "0",
        }],
        "nat": {
            "usenat": False, "extipaddr": "",
            "exthostname": "", "AUTO_UPDATE_EXTERNAL_IP": True,
        },
        "staticRoutes": [{"id": "9", "network": "10.0.0.0", "subnet": "255.0.0.0"}],
    },
}
with open(path, "w", encoding="utf-8") as fh:
    json.dump(data, fh)
PY
}

run_heal() {
    FAKE_DIR="$FH" NIDA_MIKOPBX_CONTAINER_CONF="$FH/mikopbx-container.conf" \
        PATH="$FH/bin:$PATH" bash "$FH/heal.sh"
}

write_get_fixture "" ""
if run_heal > "$FH/out1.log" 2>&1 && [ -f "$FH/last-post.json" ]; then
    if python3 - "$FH/last-post.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1], encoding="utf-8"))
assert p["internet_interface"] == "1"
assert p["primarydns_1"] == "1.1.1.1"
assert p["secondarydns_1"] == "1.0.0.1"
assert p["hostname_1"] == "mikopbx"
assert p["domain_1"] == "example.local"
assert p["ipaddr_1"] == "192.168.1.50"
assert p["subnet_1"] == "24"
assert p["dhcp_1"] is True
assert "disabled_1" not in p and "staticRoutes" not in p
assert not any(k.startswith(("ipv6_mode_", "ipv6addr_", "vlanid_")) for k in p)
PY
    then
        ok "sync_dns POST network:saveConfig с нужными primary/secondary DNS и сохранением полей"
    else
        bad "sync_dns payload неверный"
    fi
else
    bad "sync_dns первый запуск не выполнил POST (лог: $(tail -5 "$FH/out1.log"))"
fi

# 1 DNS очищает старый secondarydns
write_get_fixture "9.9.9.9" "1.0.0.1"
printf 'STOP_TIMEOUT=120\nPIDS_LIMIT=8192\nDNS=149.112.112.112\n' > "$FH/mikopbx-container.conf"
rm -f "$FH/last-post.json"
if run_heal > "$FH/out2.log" 2>&1 && python3 - "$FH/last-post.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1], encoding="utf-8"))
assert p["primarydns_1"] == "149.112.112.112"
assert p["secondarydns_1"] == ""
PY
then
    ok "sync_dns с 1 DNS ставит primary и очищает secondary"
else
    bad "sync_dns с 1 DNS не обновил secondary"
fi

# идемпотентность: уже совпадает -> POST не отправляется
write_get_fixture "149.112.112.112" ""
rm -f "$FH/last-post.json"
if run_heal > "$FH/out3.log" 2>&1 && [ ! -f "$FH/last-post.json" ] \
    && grep -q 'уже совпадают' "$FH/out3.log"; then
    ok "sync_dns идемпотентен: при совпадении DNS POST не отправляется"
else
    bad "sync_dns идемпотентность нарушена: $(cat "$FH/out3.log")"
fi

! grep -Eiq '\bphp\b|sqlite3' "$ROOT/rootfs/nida-atc-password-heal.sh" \
    && ok "heal-скрипт не вызывает PHP и sqlite3" || bad "PHP/sqlite3 найден в heal-скрипте"

# --- 4. check_atc-dns-configured ---
check_dns_case() {
    local name="$1" conf_dns="$2" resolv_text="$3" want_rc="$4"
    local c="$TMP/check-dns.conf" r="$TMP/check-resolv.conf"
    printf 'DNS=%s\n' "$conf_dns" > "$c"
    printf '%s\n' "$resolv_text" > "$r"
    local rc
    NIDA_MIKOPBX_CONTAINER_CONF="$c" MOCK_RESOLV="$r" bash -c '
        podman() { cat "$MOCK_RESOLV"; }
        export -f podman
        source "$1/rootfs/lib-checks.sh"
        check_atc-dns-configured
    ' _ "$ROOT" >/dev/null 2>&1
    rc=$?
    [ "$rc" = "$want_rc" ] && ok "$name (rc=$rc)" || bad "$name: ожидался rc=$want_rc, получен $rc"
}
check_dns_case "check_atc-dns-configured: все DNS в resolv.conf -> OK" "1.1.1.1,1.0.0.1" \
    $'nameserver 127.0.0.1\nnameserver 1.1.1.1\nnameserver 1.0.0.1' 0
check_dns_case "check_atc-dns-configured: потерян один DNS -> FAIL" "1.1.1.1,1.0.0.1" \
    $'nameserver 127.0.0.1\nnameserver 1.1.1.1' 1
check_dns_case "check_atc-dns-configured: встроенный список вместо мастера -> FAIL" "9.9.9.9" \
    $'nameserver 127.0.0.1\nnameserver 1.1.1.1\nnameserver 8.8.8.8' 1
check_dns_case "check_atc-dns-configured: нет подстроки-префикса (9.9.9.90 != 9.9.9.9)" "9.9.9.9" \
    'nameserver 9.9.9.90' 1
check_dns_case "check_atc-dns-configured: пустое ожидание -> SKIP" "" "" 2

python3 - "$ROOT/rootfs/nida-test-agent.sh" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read()
pos_dns = text.index('check "atc-dns-configured" lib')
pos_reboot = text.index('check "reboot-mikopbx-active"')
assert pos_dns > pos_reboot, "atc-dns-configured должен проверяться после reboot"
assert text.count('check "atc-dns-configured" lib') == 1
PY
[ $? -eq 0 ] && ok "test-agent вызывает atc-dns-configured один раз после reboot" \
    || bad "позиция atc-dns-configured в test-agent неверна"

if [ "$fail" -ne 0 ]; then
    echo "FAIL test-mikopbx-dns"
    exit 1
fi
echo "PASS test-mikopbx-dns"
