#!/usr/bin/env bash
# scripts/gpg-release-common.sh — общий префикс GPG-подписи релизными ключом.
# Источник: sign-release.sh (ISO) и build-update-package.sh (OTA-пакеты).
# Вызывающий скрипт: source этот файл, затем gpg_release_sign <файл> (подпись
# -> <файл>.asc рядом).
set -Eeuo pipefail

# Предпочтительно ~/.nida-release-gnupg; один релиз — fallback на ~/.vlanit-release-gnupg
if [ -z "${GNUPGHOME:-}" ]; then
    if [ -d "$HOME/.nida-release-gnupg" ]; then
        GNUPGHOME="$HOME/.nida-release-gnupg"
    elif [ -d "$HOME/.vlanit-release-gnupg" ]; then
        GNUPGHOME="$HOME/.vlanit-release-gnupg"
    else
        GNUPGHOME="$HOME/.nida-release-gnupg"
    fi
fi
export GNUPGHOME
# CI: приватный ключ приезжает из секрета в стандартный GNUPGHOME
if [ -n "${RELEASE_GPG_PRIVATE_KEY:-}" ] && [ ! -d "$GNUPGHOME/private-keys-v1.d" ]; then
    mkdir -p "$GNUPGHOME"
    chmod 700 "$GNUPGHOME"
    echo "$RELEASE_GPG_PRIVATE_KEY" | gpg --batch --import
fi

[ -d "$GNUPGHOME" ] || {
    echo "gpg-release: приватный ключ релиза не найден (GNUPGHOME=$GNUPGHOME)" >&2
    echo "  локально: GNUPGHOME=\$HOME/.nida-release-gnupg (или legacy ~/.vlanit-release-gnupg)" >&2
    echo "  CI: задайте секрет RELEASE_GPG_PRIVATE_KEY" >&2
    exit 1
}

# gpg_release_sign <файл> — detached ascii-armored подпись -> <файл>.asc
# (ключ без passphrase — batch-подпись)
gpg_release_sign() {
    gpg --batch --yes --armor --detach-sign -o "$1.asc" "$1"
}
