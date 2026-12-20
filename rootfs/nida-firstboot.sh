#!/usr/bin/env bash
# /opt/nida/nida-firstboot.sh — идемпотентная первая загрузка.
# Все операции безопасны при повторном запуске (прерывание/сбой).
set -Eeuo pipefail

LOG_TAG="nida-firstboot"
log() { logger -t "$LOG_TAG" -- "$*"; echo "[nida-firstboot] $*"; }

log "старт первичной настройки"

# machine-id
if [ ! -s /etc/machine-id ]; then
    systemd-machine-id-setup || log "WARN: machine-id setup failed"
fi

# SSH host keys: sshd-keygen.service не срабатывает (ConditionFirstBoot
# перекрыт нашим firstboot) — генерируем сами, идемпотентно.
# ssh.service к этому моменту уже мог стартовать и упасть без ключей —
# после генерации перезапускаем.
if ! ls /etc/ssh/ssh_host_* >/dev/null 2>&1; then
    ssh-keygen -A || log "WARN: генерация SSH host keys не удалась"
    # ssh.service упал на старте без ключей и ушёл в rate limit:
    # сбрасываем состояние, затем безусловный restart
    systemctl reset-failed ssh.service 2>/dev/null || true
    systemctl restart ssh.service 2>/dev/null || systemctl start ssh.service || true
fi

# пользователь владения данными MikoPBX
if ! id nida-www >/dev/null 2>&1; then
    useradd --system --uid 1001 --user-group --home-dir /var/spool/mikopbx \
        --shell /usr/sbin/nologin nida-www
fi
mkdir -p /var/spool/mikopbx/cf /var/spool/mikopbx/storage
chown -R 1001:1001 /var/spool/mikopbx

# идемпорт payload-образа MikoPBX (если установщик его не импортировал)
IMAGE_REF="localhost/nida/mikopbx:2026.6.99-amd64"
if ! podman image exists "$IMAGE_REF" 2>/dev/null; then
    PAYLOAD="$(find /var/lib/nida/payload /opt/nida/payload -maxdepth 1 -name 'mikopbx-*.tar.zst' 2>/dev/null | head -1)"
    if [ -n "$PAYLOAD" ]; then
        log "импорт образа MikoPBX из $PAYLOAD"
        zcat "$PAYLOAD" | podman load
        podman tag "$(podman images --format '{{.Repository}}:{{.Tag}}' | grep mikopbx | head -1)" "$IMAGE_REF" 2>/dev/null || true
    else
        log "WARN: payload образа не найден, предполагается предварительный импорт"
    fi
else
    log "образ $IMAGE_REF уже присутствует"
fi

# Podman secret создаёт служба nida-atc-secret.service (до старта
# контейнера, без зависимости от firstboot — иначе цикл порядка загрузки,
# issue #34). Здесь только проверка, что secret появился.
if ! podman secret exists atc-admin-password 2>/dev/null; then
    log "WARN: secret atc-admin-password отсутствует (nida-atc-secret не отработал?)"
fi

# активация quadlet-службы MikoPBX
systemctl daemon-reload
if systemctl cat mikopbx.service >/dev/null 2>&1; then
    systemctl enable mikopbx.service 2>/dev/null || true
    # --no-block: не блокировать firstboot (медленный старт контейнера)
    systemctl start --no-block mikopbx.service || log "WARN: не удалось запустить mikopbx.service"
else
    log "ERROR: quadlet mikopbx.service не создан systemd-генератором"
    exit 1
fi

# клиент портала: skip не блокирует загрузку; enrol остаётся ручным
if [ -x /opt/nida/nida-onboard ]; then
    if [ -f /etc/nida/onboard/skipped ]; then
        log "клиент портала: настройка пропущена. Позже: sudo nida-onboard unskip && sudo nida-onboard enrol --box-name NAME --code CODE"
    elif [ ! -f /etc/nida/onboard/state.json ]; then
        log "клиент портала установлен. MAC: sudo nida-onboard mac. Enrol: sudo nida-onboard enrol --box-name NAME --code CODE. Пропуск: sudo nida-onboard skip"
    fi
fi

mkdir -p /var/lib/nida
date -Is > /var/lib/nida/firstboot-done

# контроль стандартного пароля веб-админа MikoPBX + самолечение сброса
# provisioning'ом (известная проблема upstream, issue #10): перенесено в
# службу nida-atc-password-heal (запускается на каждой загрузке после
# mikopbx.service — firstboot выполняется один раз, а сброс повторяется).
log "первичная настройка завершена"
