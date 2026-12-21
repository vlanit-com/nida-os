#!/usr/bin/env bash
# Alpine-трек: идемпотентная первая загрузка (OpenRC, без systemd/Quadlet).
set -Eeuo pipefail

LOG_TAG="nida-firstboot"
log() { logger -t "$LOG_TAG" -- "$*" 2>/dev/null || true; echo "[nida-firstboot] $*"; }

log "старт первичной настройки (alpine)"

if [ ! -s /etc/machine-id ]; then
    if command -v dbus-uuidgen >/dev/null 2>&1; then
        dbus-uuidgen --ensure=/etc/machine-id || log "WARN: machine-id"
    else
        cat /proc/sys/kernel/random/uuid | tr -d '-' >/etc/machine-id || true
    fi
fi

if ! ls /etc/ssh/ssh_host_* >/dev/null 2>&1; then
    ssh-keygen -A || log "WARN: ssh-keygen -A"
    rc-service sshd restart 2>/dev/null || rc-service sshd start 2>/dev/null || true
fi

if ! id nida-www >/dev/null 2>&1; then
    addgroup -S -g 1001 nida-www 2>/dev/null || true
    adduser -S -u 1001 -G nida-www -H -h /var/spool/mikopbx -s /sbin/nologin nida-www 2>/dev/null || true
fi
mkdir -p /var/spool/mikopbx/cf /var/spool/mikopbx/storage
chown -R 1001:1001 /var/spool/mikopbx

IMAGE_REF="localhost/nida/mikopbx:2026.6.99-amd64"
mkdir -p /etc/conf.d
if grep -q '^IMAGE_REF=' /etc/conf.d/mikopbx 2>/dev/null; then
    sed -i "s|^IMAGE_REF=.*|IMAGE_REF=$IMAGE_REF|" /etc/conf.d/mikopbx
else
    echo "IMAGE_REF=$IMAGE_REF" >> /etc/conf.d/mikopbx
fi
if ! podman image exists "$IMAGE_REF" 2>/dev/null; then
    PAYLOAD="$(find /var/lib/nida/payload /opt/nida/payload -maxdepth 1 -name 'mikopbx-*.tar.zst' 2>/dev/null | head -1)"
    if [ -n "$PAYLOAD" ]; then
        log "импорт образа MikoPBX из $PAYLOAD"
        zstd -dc "$PAYLOAD" | podman load
        podman tag "$(podman images --format '{{.Repository}}:{{.Tag}}' | grep mikopbx | head -1)" "$IMAGE_REF" 2>/dev/null || true
    else
        log "WARN: payload образа не найден"
    fi
fi

if [ -f /etc/nida/atc-admin-password ] && ! podman secret exists atc-admin-password 2>/dev/null; then
    podman secret create atc-admin-password /etc/nida/atc-admin-password \
        || log "WARN: podman secret create"
fi

rc-update add mikopbx default 2>/dev/null || true
# НЕ стартуем mikopbx здесь: OpenRC ждёт after nida-firstboot —
# иначе deadlock (firstboot↔mikopbx) и timeout 60s.

# клиент портала: skip не блокирует загрузку; enrol остаётся ручным
if [ -x /opt/nida/nida-onboard ]; then
    if [ -f /etc/nida/onboard/skipped ]; then
        log "клиент портала: настройка пропущена. Позже: sudo nida-onboard unskip && sudo nida-onboard enrol --box-name NAME --code CODE"
    elif [ ! -f /etc/nida/onboard/state.json ]; then
        log "клиент портала установлен. MAC: sudo nida-onboard mac. Enrol: sudo nida-onboard enrol --box-name NAME --code CODE. Пропуск: sudo nida-onboard skip"
    fi
fi

mkdir -p /var/lib/nida
date -Is >/var/lib/nida/firstboot-done
log "первичная настройка завершена"
