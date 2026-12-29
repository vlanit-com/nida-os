#!/bin/sh
# /opt/nida/nida-lock-atc-data.sh — каталоги и файлы MikoPBX без доступа
# для обычного пользователя (issue #88). База хранит пароль веб-админа.
# Владелец nida-www (uid 1001) читает свои файлы; остальные не входят в каталог.
set -eu

BASE="${NIDA_MIKOPBX_DATA:-/var/spool/mikopbx}"
WWW_UID="${NIDA_WWW_UID:-1001}"
WWW_GID="${NIDA_WWW_GID:-1001}"

[ -d "$BASE" ] || exit 0

chown -R "$WWW_UID:$WWW_GID" "$BASE" 2>/dev/null || true
chmod 700 "$BASE"
for d in "$BASE/cf" "$BASE/storage"; do
    [ -d "$d" ] || continue
    chmod 700 "$d"
done

# go-rwx: каталог остаётся проходимым для владельца, файл теряет чужое чтение
find "$BASE" -xdev \( -type d -o -type f \) -exec chmod go-rwx {} +
