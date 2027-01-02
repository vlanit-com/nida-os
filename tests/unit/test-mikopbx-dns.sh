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
        "interfaces": [
            {
                "id": "1", "name": "eth0", "interface": "eth0",
                "ipaddr": "192.168.1.50", "currentIpaddr": "192.168.1.50",
                "subnet": "24", "gateway": "192.168.1.1",
                "dhcp": True, "internet": True, "disabled": False,
                "hostname": "mikopbx", "domain": "example.local",
                "primarydns": p, "secondarydns": s,
                "ipv6_mode": "0", "ipv6addr": "", "vlanid": "0",
            },
            {
                "id": "3", "name": "wg0", "interface": "wg0",
                "ipaddr": "10.66.66.1", "currentIpaddr": "10.66.66.1",
                "subnet": "24", "gateway": "",
                "dhcp": True, "internet": False, "disabled": False,
                "hostname": "mikopbx", "domain": "",
                "primarydns": "", "secondarydns": "",
            },
        ],
        "nat": {
            "usenat": True, "extipaddr": "",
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
assert p["usenat"] is True and p["extipaddr"], "SaveConfigAction требует непустой extipaddr при usenat"
assert p["ipaddr_3"] == "10.66.66.1" and p["subnet_3"] == "24", "ip/subnet других интерфейсов нельзя стирать"
assert "primarydns_3" not in p and "secondarydns_3" not in p
assert "gateway_1" in p and "disabled_3" not in p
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

# --- 3b. Medium 2 hunter: 3+ токена -> первые 2 уникальных, дубли -> 1 везде ---
D_CAP="$(make_target dcap debian)"
SYS_MNT="$D_CAP"
configure_target_mikopbx "PBX" "admin" "Passw0rd123" "UTC" "9.9.9.9 149.112.112.112 1.1.1.1"
QCAP="$(quadlet_of "$D_CAP")"
CAP_Q_LINES="$(grep '^DNS=' "$QCAP")"
CAP_CONF_DNS="$(sed -n 's/^DNS=//p' "$D_CAP/etc/nida/mikopbx-container.conf")"
[ "$CAP_Q_LINES" = $'DNS=9.9.9.9\nDNS=149.112.112.112' ] \
    && [ "$CAP_CONF_DNS" = "9.9.9.9,149.112.112.112" ] \
    && ok "deploy: 3 DNS токена -> ровно 2 в quadlet и в conf CSV" \
    || bad "deploy 3->2 cap: quadlet='$CAP_Q_LINES' conf='$CAP_CONF_DNS'"

D_DUP="$(make_target ddup debian)"
SYS_MNT="$D_DUP"
configure_target_mikopbx "PBX" "admin" "Passw0rd123" "UTC" "9.9.9.9,9.9.9.9"
QDUP="$(quadlet_of "$D_DUP")"
[ "$(grep -c '^DNS=' "$QDUP")" = "1" ] \
    && grep -q '^DNS=9\.9\.9\.9$' "$D_DUP/etc/nida/mikopbx-container.conf" \
    && ok "deploy: дублирующиеся DNS -> 1 строка в quadlet и conf" \
    || bad "deploy dedup дублей DNS"

CAP_OPENRC="$TMP/cap-openrc.conf"
printf 'DNS=9.9.9.9,149.112.112.112,1.1.1.1\n' > "$CAP_OPENRC"
CAP_DNS_OUT="$(source "$ROOT/rootfs/alpine/mikopbx.openrc"; CONF_FILE="$CAP_OPENRC"; _dns_args)"
[ "$CAP_DNS_OUT" = "--dns=9.9.9.9 --dns=149.112.112.112 " ] \
    && ok "OpenRC _dns_args ограничивает список двумя IPv4" \
    || bad "OpenRC _dns_args cap 3->2: '$CAP_DNS_OUT'"

printf 'DNS=9.9.9.9,9.9.9.9\n' > "$CAP_OPENRC"
DUP_DNS_OUT="$(source "$ROOT/rootfs/alpine/mikopbx.openrc"; CONF_FILE="$CAP_OPENRC"; _dns_args)"
[ "$DUP_DNS_OUT" = "--dns=9.9.9.9 " ] \
    && ok "OpenRC _dns_args убирает дубли DNS" \
    || bad "OpenRC _dns_args dedup: '$DUP_DNS_OUT'"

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
        ROOT="$1"
        source "$ROOT/tests/unit/lib-doctor.sh"
        doctor_adapter "$2" || exit 9
        check_atc-dns-configured
    ' _ "$ROOT" "$TMP" >/dev/null 2>&1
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

check_dns_case "check_atc-dns-configured: conf после cap 3->2 согласован с resolv" \
    "$CAP_CONF_DNS" $'nameserver 127.0.0.1\nnameserver 9.9.9.9\nnameserver 149.112.112.112' 0

# --- 5. Medium 1 / Low hunter: порядок sync_dns, лимиты, unit timeout, banner ---
grep -q '^TimeoutStartSec=900$' "$ROOT/rootfs/nida-atc-password-heal.service" \
    && ok "nida-atc-password-heal.service задаёт TimeoutStartSec=900" \
    || bad "в heal.service нет TimeoutStartSec=900"

python3 - "$ROOT/rootfs/nida-atc-password-heal.sh" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
body = text.split("sync_dns() {", 1)[1].split("\n}\n", 1)[0]
assert "--max-time 5" in body, "sync_dns должен использовать --max-time 5"
assert "--max-time 15" not in body, "sync_dns не должен использовать --max-time 15"
m = re.search(r"for attempt in ([^;]+); do", body)
assert m and m.group(1).split() == ["1", "2"], f"sync_dns должно быть не более 2 попыток, получено {m.group(1) if m else None}"
PY
[ $? -eq 0 ] && ok "sync_dns ограничен --max-time 5 и не более чем 2 попытками" \
    || bad "параметры попыток/max-time в sync_dns прежние"

# Сквозной прогон heal с экспортированными функциями-моками и упорядоченным логом curl.
HEAL_COPY="$TMP/heal-hunter.sh"
sed \
    -e "s|/etc/nida/atc-admin-password|$FH/pw|g" \
    -e "s|/etc/timezone|$FH/tz|g" \
    -e "s|/var/lib/nida/|$TMP/var-lib-nida/|g" \
    "$ROOT/rootfs/nida-atc-password-heal.sh" > "$HEAL_COPY"
chmod +x "$HEAL_COPY"
mkdir -p "$TMP/var-lib-nida"
printf 'STOP_TIMEOUT=120\nPIDS_LIMIT=8192\nDNS=1.1.1.1,1.0.0.1\n' > "$TMP/hunter-dns.conf"
write_get_fixture "149.112.112.112" "8.8.8.8"
GET_FIXTURE="$FH/get.json"

run_heal_inline() {
    local scenario="$1" mode="$2"
    SCENARIO="$scenario" SLEEP_MODE="$mode" \
    ORDER_LOG="$TMP/order-$scenario.log" OUT_LOG="$TMP/out-$scenario.log" \
    SLEEP_LOG="$TMP/sleep-$scenario.log" \
    GET_JSON_SRC="$GET_FIXTURE" POST_COPY="$TMP/post-$scenario.json" \
    NIDA_MIKOPBX_CONTAINER_CONF="$TMP/hunter-dns.conf" HEAL_COPY="$HEAL_COPY" \
    bash -c '
        rm -f "$ORDER_LOG" "$SLEEP_LOG"
        : > "$ORDER_LOG"
        systemctl() { return 0; }
        logger() { :; }
        podman() {
            case "${1:-}" in
                inspect) echo true ;;
                logs) echo "MikoPBX All services are fully loaded welcome" ;;
            esac
            return 0
        }
        curl() {
            local url="" prev="" out="" body="" x
            for x in "$@"; do
                case "$x" in http*) url="$x" ;; esac
                [ "$prev" = "-o" ] && out="$x"
                [ "$prev" = "--data-binary" ] && body="$x"
                prev="$x"
            done
            case "$url" in
                *network:getConfig*) echo "network:getConfig" >> "$ORDER_LOG" ;;
                *network:saveConfig*) echo "network:saveConfig" >> "$ORDER_LOG" ;;
                *auth:login*) echo "auth:login" >> "$ORDER_LOG" ;;
                *general-settings*) echo "general-settings" >> "$ORDER_LOG" ;;
                *time-settings*) echo "time-settings" >> "$ORDER_LOG" ;;
            esac
            case "$url" in
                *network:getConfig*)
                    if [ "$SCENARIO" = http_err ]; then
                        echo "<html>500 Internal Server Error</html>"
                        return 0
                    fi
                    cat "$GET_JSON_SRC"
                    ;;
                *network:saveConfig*)
                    [ -n "$body" ] && cp "${body#@}" "$POST_COPY"
                    if [ -n "$out" ]; then echo "{\"result\":true}" > "$out"; else echo "{\"result\":true}"; fi
                    ;;
                *auth:login*)
                    if [ "$SCENARIO" = pw_fail ]; then echo "{\"result\":false}"; else echo "{\"accessToken\":\"ok\"}"; fi
                    ;;
                *general-settings*)
                    echo "{\"result\":false}"
                    ;;
                *time-settings*)
                    echo "{\"PBXTimezone\":\"Europe/Moscow\"}"
                    ;;
                *) echo "{}" ;;
            esac
            return 0
        }
        sleep() {
            echo "$1" >> "$SLEEP_LOG"
            if [ "$SLEEP_MODE" = real ]; then command sleep "$1"; fi
            return 0
        }
        export -f systemctl logger podman curl sleep
        bash "$HEAL_COPY" >"$OUT_LOG" 2>&1
    '
}

# A. HTTP-ошибка/мусор в network:getConfig: password login раньше любого network: REST,
#    sync_dns занимает мало времени (не 3x10s sleep).
start_s=$(date +%s)
run_heal_inline http_err real
rc_http=$?
elapsed_s=$(( $(date +%s) - start_s ))
[ "$rc_http" -eq 0 ] && [ "$elapsed_s" -lt 8 ] \
    && ok "sync_dns на HTTP-ошибке ограничен по времени (${elapsed_s}s < 8s), скрипт exit 0" \
    || bad "sync_dns на HTTP-ошибке слишком долгий: rc=$rc_http elapsed=${elapsed_s}s (ожидали <8s)"

python3 - "$TMP/order-http_err.log" <<'PY'
import sys
events = open(sys.argv[1], encoding="utf-8").read().splitlines()
assert "auth:login" in events and "network:getConfig" in events, events
assert events.index("auth:login") < events.index("network:getConfig"), events
PY
[ $? -eq 0 ] && ok "password login выполняется до sync_dns REST-запросов" \
    || bad "sync_dns запускается до password login/heal: $(cat "$TMP/order-http_err.log" | tr '\n' ' ')"

# B. Пароль окончательно не принимается: после heal-попыток всё равно пробуем короткий sync_dns, exit 1.
run_heal_inline pw_fail noop
rc_pw=$?
[ "$rc_pw" -eq 1 ] \
    && ok "при окончательном сбое heal пароля скрипт возвращает exit 1" \
    || bad "при pw_fail ожидался rc=1, получен $rc_pw"

python3 - "$TMP/order-pw_fail.log" <<'PY'
import sys
events = open(sys.argv[1], encoding="utf-8").read().splitlines()
assert "general-settings" in events and "network:getConfig" in events, events
last_dns = max(i for i, e in enumerate(events) if e == "network:getConfig")
assert events.index("general-settings") < last_dns, events
PY
[ $? -eq 0 ] && ok "при сбое heal пароля короткий sync_dns пробуется после heal-попыток" \
    || bad "на пути exit 1 sync_dns не вызывается после password heal: $(cat "$TMP/order-pw_fail.log" | tr '\n' ' ')"

python3 - "$TMP/sleep-pw_fail.log" <<'PY'
import sys
vals = [float(x) for x in open(sys.argv[1], encoding="utf-8").read().split() if x.strip()]
assert all(v <= 2 for v in vals if v != 10), f"в sync_dns остались длинные sleep: {vals}"
PY
[ $? -eq 0 ] && ok "в sync_dns нет длинных sleep (<= 2 с)" || bad "в sync_dns есть длинный sleep"

python3 - "$ROOT/rootfs/nida-test-agent.sh" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read()
pos_dns = text.index('check "atc-dns-configured" lib')
pos_reboot = text.index('check "reboot-mikopbx-active"')
pos_banner = text.index('All services are fully loaded welcome', pos_reboot)
assert pos_dns > pos_reboot, "atc-dns-configured должен проверяться после reboot"
assert pos_dns > pos_banner, "atc-dns-configured должен идти после ожидания баннера MikoPBX"
assert text.count('check "atc-dns-configured" lib') == 1
PY
[ $? -eq 0 ] && ok "test-agent вызывает atc-dns-configured один раз после reboot и баннера готовности" \
    || bad "позиция atc-dns-configured в test-agent неверна"

if [ "$fail" -ne 0 ]; then
    echo "FAIL test-mikopbx-dns"
    exit 1
fi
echo "PASS test-mikopbx-dns"
