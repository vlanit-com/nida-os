#!/usr/bin/env bash
# Alpine-трек: идемпотентная первая загрузка (OpenRC, без systemd/Quadlet).
set -Eeuo pipefail

LOG_TAG="nida-firstboot"
log() { logger -t "$LOG_TAG" -- "$*" 2>/dev/null || true; echo "[nida-firstboot] $*"; }

nida_setup_lang() {
    local lang=en
    if [ -f /etc/nida/lang ]; then
        lang="$(tr -d '[:space:]' < /etc/nida/lang)"
    fi
    case "$lang" in
        ru|ru_*) echo ru ;;
        *) echo en ;;
    esac
}
SETUP_LANG="$(nida_setup_lang)"
if [ -f /etc/nida/locale.env ]; then
    set -a
    # shellcheck disable=SC1091
    . /etc/nida/locale.env
    set +a
elif [ "$SETUP_LANG" = "ru" ]; then
    export LANG=ru_RU.UTF-8 NIDA_ONBOARD_LANG=ru
else
    export LANG=en_US.UTF-8 NIDA_ONBOARD_LANG=en
fi

fb_log() {
    if [ "$SETUP_LANG" = "ru" ]; then
        log "$1"
    else
        log "$2"
    fi
}

fb_log "старт первичной настройки (alpine)" "starting first-boot setup (alpine)"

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

# www в образе MikoPBX — uid/gid 1011
mkdir -p /var/spool/mikopbx/cf /var/spool/mikopbx/storage
chown -R 1011:1011 /var/spool/mikopbx
# issue #88: обычный пользователь не читает базу с паролем веб-админа
if [ -x /opt/nida/nida-lock-atc-data.sh ]; then
    /opt/nida/nida-lock-atc-data.sh
else
    chmod 700 /var/spool/mikopbx /var/spool/mikopbx/cf /var/spool/mikopbx/storage
fi

IMAGE_REF="localhost/nida/mikopbx:2026.12.32-amd64"
mkdir -p /etc/conf.d
if grep -q '^IMAGE_REF=' /etc/conf.d/mikopbx 2>/dev/null; then
    sed -i "s|^IMAGE_REF=.*|IMAGE_REF=$IMAGE_REF|" /etc/conf.d/mikopbx
else
    echo "IMAGE_REF=$IMAGE_REF" >> /etc/conf.d/mikopbx
fi
if ! podman image exists "$IMAGE_REF" 2>/dev/null; then
    PAYLOAD="$(find /var/lib/nida/payload /opt/nida/payload -maxdepth 1 -name 'mikopbx-*.tar.zst' 2>/dev/null | head -1)"
    if [ -n "$PAYLOAD" ]; then
        fb_log "импорт образа MikoPBX из $PAYLOAD" "importing MikoPBX image from $PAYLOAD"
        zstd -dc "$PAYLOAD" | podman load
        podman tag "$(podman images --format '{{.Repository}}:{{.Tag}}' | grep mikopbx | head -1)" "$IMAGE_REF" 2>/dev/null || true
    else
        fb_log "WARN: payload образа не найден" "WARN: image payload not found"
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
        if [ "$SETUP_LANG" = "ru" ]; then
            log "клиент портала: настройка пропущена. Позже: sudo nida-onboard unskip && sudo nida-onboard connect"
        else
            log "portal client: setup skipped. Later: sudo nida-onboard unskip && sudo nida-onboard connect"
        fi
    elif [ ! -f /etc/nida/onboard/state.json ]; then
        if [ "$SETUP_LANG" = "ru" ]; then
            log "клиент портала установлен. Код на экране: sudo nida-onboard connect. Старый enrol: sudo nida-onboard enrol --box-name NAME --code CODE. Пропуск: sudo nida-onboard skip"
        else
            log "portal client installed. Code on screen: sudo nida-onboard connect. Legacy enrol: sudo nida-onboard enrol --box-name NAME --code CODE. Skip: sudo nida-onboard skip"
        fi
    fi
fi

# Live-зонд мог записать usable=false до готовности tpm2_getcap.
if [ -f /opt/nida/lib/hardware.sh ]; then
    # shellcheck disable=SC1091
    . /opt/nida/lib/hardware.sh
    mkdir -p /etc/nida
    tpm_status_json > /etc/nida/tpm.json || log "WARN: TPM status refresh failed"
    chmod 644 /etc/nida/tpm.json 2>/dev/null || true
fi

mkdir -p /var/lib/nida
date -Is >/var/lib/nida/firstboot-done
if [ "$SETUP_LANG" = "ru" ]; then
    log "первичная настройка завершена"
else
    log "first-boot setup complete"
fi
