#!/usr/bin/env bash
# /opt/nida/nida-firstboot.sh — идемпотентная первая загрузка.
# Все операции безопасны при повторном запуске (прерывание/сбой).
set -Eeuo pipefail

LOG_TAG="nida-firstboot"
log() { logger -t "$LOG_TAG" -- "$*"; echo "[nida-firstboot] $*"; }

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
    # shellcheck disable=SC1091
    set -a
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

fb_log "старт первичной настройки" "starting first-boot setup"

# machine-id
if [ ! -s /etc/machine-id ]; then
    systemd-machine-id-setup || log "WARN: machine-id setup failed"
fi

# SSH host keys: sshd-keygen.service не срабатывает (ConditionFirstBoot
# перекрыт нашим firstboot) — генерируем сами, идемпотентно.
# ssh.service к этому моменту уже мог стартовать и упасть без ключей —
# после генерации перезапускаем.
if ! ls /etc/ssh/ssh_host_* >/dev/null 2>&1; then
    ssh-keygen -A || fb_log "WARN: генерация SSH host keys не удалась" "WARN: SSH host key generation failed"
    # ssh.service упал на старте без ключей и ушёл в rate limit:
    # сбрасываем состояние, затем безусловный restart
    systemctl reset-failed ssh.service 2>/dev/null || true
    systemctl restart ssh.service 2>/dev/null || systemctl start ssh.service || true
fi

# www в образе MikoPBX — uid/gid 1011 (совпадает с quadlet ID_WWW_USER/GROUP)
mkdir -p /var/spool/mikopbx/cf /var/spool/mikopbx/storage
chown -R 1011:1011 /var/spool/mikopbx
# issue #88: обычный пользователь не читает базу с паролем веб-админа
if [ -x /opt/nida/nida-lock-atc-data.sh ]; then
    /opt/nida/nida-lock-atc-data.sh
else
    chmod 700 /var/spool/mikopbx /var/spool/mikopbx/cf /var/spool/mikopbx/storage
fi

# идемпорт payload-образа MikoPBX (если установщик его не импортировал)
# Пин записывает сборка golden, обновляет nida-update.
IMAGE_REF="$(cat /etc/nida/mikopbx-image-pin 2>/dev/null || true)"
if [ -z "$IMAGE_REF" ]; then
    fb_log "ERROR: нет пина образа в /etc/nida/mikopbx-image-pin" "ERROR: no image pin in /etc/nida/mikopbx-image-pin"
    exit 1
fi
if ! podman image exists "$IMAGE_REF" 2>/dev/null; then
    PAYLOAD="$(find /var/lib/nida/payload /opt/nida/payload -maxdepth 1 -name 'mikopbx-*.tar.zst' 2>/dev/null | head -1)"
    if [ -n "$PAYLOAD" ]; then
        fb_log "импорт образа MikoPBX из $PAYLOAD" "importing MikoPBX image from $PAYLOAD"
        zcat "$PAYLOAD" | podman load
        podman tag "$(podman images --format '{{.Repository}}:{{.Tag}}' | grep mikopbx | head -1)" "$IMAGE_REF" 2>/dev/null || true
    else
        fb_log "WARN: payload образа не найден, предполагается предварительный импорт" "WARN: image payload not found, assuming a prior import"
    fi
else
    fb_log "образ $IMAGE_REF уже присутствует" "image $IMAGE_REF already present"
fi

# Podman secret создаёт служба nida-atc-secret.service (до старта
# контейнера, без зависимости от firstboot — иначе цикл порядка загрузки,
# issue #34). Здесь только проверка, что secret появился.
if ! podman secret exists atc-admin-password 2>/dev/null; then
    fb_log "WARN: secret atc-admin-password отсутствует (nida-atc-secret не отработал?)" "WARN: secret atc-admin-password is missing (did nida-atc-secret fail?)"
fi

# активация quadlet-службы MikoPBX
systemctl daemon-reload
if systemctl cat mikopbx.service >/dev/null 2>&1; then
    systemctl enable mikopbx.service 2>/dev/null || true
    # --no-block: не блокировать firstboot (медленный старт контейнера)
    systemctl start --no-block mikopbx.service || fb_log "WARN: не удалось запустить mikopbx.service" "WARN: could not start mikopbx.service"
else
    fb_log "ERROR: quadlet mikopbx.service не создан systemd-генератором" "ERROR: quadlet mikopbx.service was not created by the systemd generator"
    exit 1
fi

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
    install -d -m 0755 /etc/nida
    tpm_status_json > /etc/nida/tpm.json || log "WARN: TPM status refresh failed"
    chmod 644 /etc/nida/tpm.json 2>/dev/null || true
fi

mkdir -p /var/lib/nida
date -Is > /var/lib/nida/firstboot-done

# контроль стандартного пароля веб-админа MikoPBX + самолечение сброса
# provisioning'ом (известная проблема upstream, issue #10): перенесено в
# службу nida-atc-password-heal (запускается на каждой загрузке после
# mikopbx.service — firstboot выполняется один раз, а сброс повторяется).
if [ "$SETUP_LANG" = "ru" ]; then
    log "первичная настройка завершена"
else
    log "first-boot setup complete"
fi
