#!/usr/bin/env bash
# /opt/nida/nida-atc-password-heal.sh — самолечение пароля веб-админа
# MikoPBX (issue #10, известный upstream-баг: provisioning сбрасывает хэш
# пароля на перезагрузке, маркер CLOUD_INSTANCE_ID не даёт повторно
# применить WEB_ADMIN_PASSWORD из окружения).
#
# Логика: дождаться готовности приложения → проверить логин паролем из
# quadlet → при FAIL применить пароль через REST v3 PATCH general-settings
# (localhost bypass: токен не нужен) → перепроверить.
# Идемпотентно и безопасно при повторном запуске (каждая загрузка).
#
# Issue #45: если mikopbx остановлен во время ожидания — выход 0 без
# 10‑мин кручения и без failed/degraded.
set -uo pipefail

LOG_TAG="nida-atc-heal"
log() { logger -t "$LOG_TAG" -- "$*"; echo "[$LOG_TAG] $*"; }

mikopbx_running() {
    # юнит active ИЛИ контейнер Running
    if systemctl is-active --quiet mikopbx.service 2>/dev/null; then
        return 0
    fi
    local st
    st="$(podman inspect -f '{{.State.Running}}' mikopbx 2>/dev/null || true)"
    case "$st" in
        true|True) return 0 ;;
        *) return 1 ;;
    esac
}

LOCK_ATC="/opt/nida/nida-lock-atc-data.sh"
lock_atc_data() {
    [ -x "$LOCK_ATC" ] && "$LOCK_ATC" || true
}

# источник пароля: root-600 файл (Podman secret), НЕ quadlet (секьюрити-фидбек)
PW_FILE="/etc/nida/atc-admin-password"
PW=""
[ -s "$PW_FILE" ] && PW="$(cat "$PW_FILE")"
if [ -z "$PW" ]; then
    log "пароль веб-админа отсутствует (/etc/nida/atc-admin-password) — нечего лечить, выход"
    lock_atc_data
    exit 0
fi

# контейнер создаёт mikopbx.db после старта — закрываем файлы на каждом витке
lock_atc_data

# ожидание готовности приложения (до 10 минут); стоп контейнера → выход 0
log "ожидание готовности MikoPBX"
ready=0
for i in $(seq 1 120); do
    lock_atc_data
    if podman logs mikopbx 2>/dev/null | grep -q "All services are fully loaded welcome"; then
        ready=1
        break
    fi
    if ! mikopbx_running; then
        log "mikopbx остановлен во время ожидания готовности — выход без ошибки (issue #45)"
        exit 0
    fi
    sleep 5
done

if [ "$ready" != "1" ]; then
    if ! mikopbx_running; then
        log "таймаут ожидания и mikopbx не запущен — выход без ошибки (issue #45)"
        exit 0
    fi
    log "таймаут ожидания баннера готовности — пробуем API"
fi

# Причина неудачного входа: код HTTP и текст ошибок. Пароль и токены скрыты,
# поле data и тело не в формате JSON в лог не попадают.
login_error() {
    NIDA_PW="$PW" python3 -c '
import json, os, re, sys

body, rc = sys.stdin.read(), sys.argv[1]
body, sep, code = body.rpartition("\nHTTP:")
if not sep:
    body, code = code, "?"

def texts(v):
    if isinstance(v, str):
        yield v
    elif isinstance(v, (dict, list)):
        for x in (v.values() if isinstance(v, dict) else v):
            yield from texts(x)

try:
    d = json.loads(body)
    msg = "; ".join(texts([d.get(k) for k in ("messages", "message", "error")])) or "нет текста ошибки"
except (ValueError, AttributeError):
    msg = "ответ не JSON" if body.strip() else "пустой ответ"
pw = os.environ["NIDA_PW"]
msg = msg.replace(pw, "***").replace(json.dumps(pw)[1:-1], "***")
msg = re.sub(r"[A-Za-z0-9_.=+/-]{24,}", "***", msg)
msg = " ".join("".join(c if c.isprintable() else " " for c in msg).split())[:200]
print(f"HTTP {code}" + (f", curl {rc}" if rc != "0" else "") + f": {msg}")
' "$1" 2>/dev/null || echo "ответ не разобран"
}

LOGIN_ERR=""
try_login() {
    local resp rc=0 err
    resp="$(curl -sk --max-time 10 -X POST https://127.0.0.1/pbxcore/api/v3/auth:login \
        -H 'Content-Type: application/json' \
        -w '\nHTTP:%{http_code}' \
        -d "{\"login\":\"admin\",\"password\":\"$PW\"}")" || rc=$?
    [ "$rc" = 0 ] && grep -q accessToken <<<"$resp" && return 0
    err="$(login_error "$rc" <<<"$resp")"
    if [ "$err" != "$LOGIN_ERR" ]; then
        log "вход в API не прошёл: $err"
        LOGIN_ERR="$err"
    fi
    return 1
}

login_ok() {
    # ретраи: DockerCloud применяет env асинхронно после баннера готовности
    local i
    for i in 1 2 3; do
        if ! mikopbx_running; then
            return 1
        fi
        try_login && return 0
        [ "$i" -lt 3 ] && sleep 10
    done
    return 1
}

# DNS АТС = DNS мастера (/etc/nida/mikopbx-container.conf, issue #94):
# MikoPBX пересоздаёт /etc/resolv.conf при старте из LanInterfaces
# (primarydns/secondarydns) и при пустых пишет встроенный список DNS.
# Синхронизируем до двух IPv4 штатным REST v3 (localhost), без правки БД.
# При совпадении POST не отправляем (без лишнего reload сети); при сбое
# DNS — WARN в лог и выход 0 (повтор при следующей загрузке).
# Best-effort с мягким лимитом бюджета: весь вызов укладывается <15 с.
sync_dns() {
    local conf attempt tmpdir want_list py_rc deadline rem
    conf="${NIDA_MIKOPBX_CONTAINER_CONF:-/etc/nida/mikopbx-container.conf}"
    [ -r "$conf" ] || { log "WARN: $conf не найден — sync_dns пропущен"; return 0; }
    deadline=$((SECONDS + 9))
    for attempt in 1 2; do
        rem=$((deadline - SECONDS))
        [ "$rem" -le 0 ] && break
        if ! mikopbx_running; then
            log "mikopbx не запущен — sync_dns пропущен"
            return 0
        fi
        tmpdir="$(mktemp -d /tmp/nida-atc-dns.XXXXXX 2>/dev/null)" || return 0
        if curl -fsk --max-time 5 https://127.0.0.1/pbxcore/api/v3/network:getConfig \
                -o "$tmpdir/get.json" 2>/dev/null; then
            want_list="$(python3 - "$tmpdir/get.json" "$tmpdir/post.json" "$conf" <<'PYEOF'
import ipaddress, json, sys

get_path, post_path, conf_path = sys.argv[1:4]
raw = ""
with open(conf_path, encoding="utf-8") as fh:
    for line in fh:
        if line.startswith("DNS="):
            raw = line[4:].strip()
            break

def ok_ip(t):
    try:
        return str(ipaddress.IPv4Address(t)) == t
    except ipaddress.AddressValueError:
        return False

seen = []
for tok in raw.replace(",", " ").split():
    if ok_ip(tok) and tok not in seen:
        seen.append(tok)
want = (seen or ["9.9.9.9"])[:2]
want_primary = want[0]
want_secondary = want[1] if len(want) > 1 else ""

with open(get_path, encoding="utf-8") as fh:
    body = json.load(fh)
data = body.get("data") or {}
interfaces = data.get("interfaces") or []
if body.get("result") is not True or not interfaces:
    sys.exit(1)

internet_id = str(data.get("internetInterfaceId") or "")
target = next((i for i in interfaces if str(i.get("id")) == internet_id), None)
if target is None:
    target = next((i for i in interfaces if i.get("internet")), interfaces[0])
internet_id = str(target["id"])

if (str(target.get("primarydns") or "") == want_primary
        and str(target.get("secondarydns") or "") == want_secondary):
    sys.exit(10)

nat = data.get("nat") or {}
usenat = bool(nat.get("usenat"))
# SaveConfigAction rejects usenat with empty extipaddr+exthostname (HTTP 422);
# when omitted, MikoPBX itself defaults extipaddr to interface ipaddr.
ext_ip = str(nat.get("extipaddr") or "") or str(target.get("currentIpaddr") or target.get("ipaddr") or "")
if usenat and not ext_ip:
    sys.exit(1)
payload = {
    "internet_interface": internet_id,
    "usenat": usenat,
    "extipaddr": ext_ip,
    "exthostname": str(nat.get("exthostname") or ""),
    "AUTO_UPDATE_EXTERNAL_IP": bool(nat.get("AUTO_UPDATE_EXTERNAL_IP")),
}
for iface in interfaces:
    iid = str(iface["id"])
    # fillEthStructure clears ipaddr/subnet when keys omitted; disabled_<id> deletes interface.
    payload[f"ipaddr_{iid}"] = str(iface.get("ipaddr") or iface.get("currentIpaddr") or "")
    payload[f"subnet_{iid}"] = str(iface.get("subnet") or "24")
    payload[f"dhcp_{iid}"] = bool(iface.get("dhcp"))
    if iface.get("gateway"):
        payload[f"gateway_{iid}"] = str(iface["gateway"])
    if iid == internet_id:
        payload[f"primarydns_{iid}"] = want_primary
        payload[f"secondarydns_{iid}"] = want_secondary
        payload[f"hostname_{iid}"] = str(iface.get("hostname") or "")
        payload[f"domain_{iid}"] = str(iface.get("domain") or "")

with open(post_path, "w", encoding="utf-8") as fh:
    json.dump(payload, fh)
print(" ".join(want))
PYEOF
)"
            py_rc=$?
            if [ "$py_rc" -eq 10 ]; then
                rm -f "$tmpdir/get.json" "$tmpdir/post.json"
                rmdir "$tmpdir" 2>/dev/null || true
                log "DNS АТС уже совпадают с mikopbx-container.conf — изменение не требуется"
                return 0
            elif [ "$py_rc" -eq 0 ] && [ -n "$want_list" ] \
                    && [ $((deadline - SECONDS)) -gt 5 ]; then
                if curl -fsk --max-time 5 -X POST \
                        https://127.0.0.1/pbxcore/api/v3/network:saveConfig \
                        -H 'Content-Type: application/json' \
                        --data-binary "@$tmpdir/post.json" -o "$tmpdir/resp.json" 2>/dev/null \
                    && grep -qE '"result": ?true' "$tmpdir/resp.json"; then
                    rm -f "$tmpdir/get.json" "$tmpdir/post.json" "$tmpdir/resp.json"
                    rmdir "$tmpdir" 2>/dev/null || true
                    log "DNS АТС синхронизированы из конфигурации мастера: $want_list"
                    return 0
                fi
            fi
        fi
        rm -f "$tmpdir/get.json" "$tmpdir/post.json" "$tmpdir/resp.json"
        rmdir "$tmpdir" 2>/dev/null || true
        if [ "$attempt" -eq 1 ] && [ $((deadline - SECONDS)) -gt 2 ]; then
            sleep 2
        fi
    done
    log "WARN: не удалось синхронизировать DNS АТС через API — повтор при следующей загрузке"
    return 0
}

# часовой пояс АТС = пояс устройства (issue #18): TZ + PBX_TIMEZONE в env
# DockerCloud; heal — запасной PATCH через REST v3
sync_timezone() {
    local tz
    tz="$(cat /etc/timezone 2>/dev/null)"
    [ -z "$tz" ] && return 0
    if ! mikopbx_running; then
        log "mikopbx не запущен — sync_timezone пропущен"
        return 0
    fi
    local cur
    cur="$(curl -sk --max-time 10 https://127.0.0.1/pbxcore/api/v3/time-settings 2>/dev/null \
        | sed -n 's/.*"PBXTimezone":"\([^"]*\)".*/\1/p' | head -1)"
    if [ "$cur" != "$tz" ]; then
        log "выравнивание часового пояса АТС: $cur -> $tz"
        curl -sk --max-time 15 -X PATCH https://127.0.0.1/pbxcore/api/v3/time-settings \
            -H 'Content-Type: application/json' \
            -d "{\"PBXTimezone\":\"$tz\"}" >/dev/null 2>&1 || \
            log "WARN: не удалось применить PBXTimezone через API"
    fi
}

sync_timezone_and_dns() {
    sync_timezone
    sync_dns
}

if login_ok; then
    log "пароль веб-админа в порядке"
    rm -f /var/lib/nida/atc-password-broken
    sync_timezone_and_dns
    lock_atc_data
    exit 0
fi

if ! mikopbx_running; then
    log "mikopbx не запущен после ожидания — самолечение отложено, выход без ошибки (issue #45)"
    exit 0
fi

log "пароль quadlet не принимается — сброс upstream (issue #10), самолечение через REST v3"
touch /var/lib/nida/atc-password-broken

# повторное применение пароля (настройки применяются асинхронно — ждём и ретраим)
for i in 1 2 3; do
    if ! mikopbx_running; then
        log "mikopbx остановлен во время самолечения — выход без ошибки (issue #45)"
        exit 0
    fi
    HEAL="$(curl -sk --max-time 15 -X PATCH https://127.0.0.1/pbxcore/api/v3/general-settings \
        -H 'Content-Type: application/json' \
        -w '\nHTTP:%{http_code}' \
        -d "{\"WEB_ADMIN_PASSWORD\":\"$PW\"}")"
    echo "$HEAL" | grep -qE '"result": ?true' || {
        log "попытка $i: PATCH отклонён: $(echo "$HEAL" | tr -d '\n' | head -c 200)"
        sleep 10
        continue
    }
    # асинхронное применение: ждём, пока логин начнёт проходить (до 90 с)
    for j in $(seq 1 18); do
        if ! mikopbx_running; then
            log "mikopbx остановлен во время проверки пароля — выход без ошибки (issue #45)"
            exit 0
        fi
        if try_login; then
            log "самолечение успешно: пароль quadlet применён и проверен"
            rm -f /var/lib/nida/atc-password-broken
            sync_timezone_and_dns
            lock_atc_data
            exit 0
        fi
        sleep 5
    done
done

if ! mikopbx_running; then
    log "mikopbx не запущен — самолечение не завершено, выход без ошибки (issue #45)"
    exit 0
fi

# Пароль сломан, но сеть/DNS АТС должны работать: короткая попытка sync_dns.
if mikopbx_running; then
    sync_dns
fi

log "ОШИБКА: самолечение не удалось — пароль всё ещё не принимается (флаг /var/lib/nida/atc-password-broken)"
exit 1
