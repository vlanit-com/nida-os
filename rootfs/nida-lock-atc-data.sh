#!/bin/sh
# /opt/nida/nida-lock-atc-data.sh — каталоги и база MikoPBX закрыты для
# обычного пользователя хоста (issue #88). Владельца и остальные права не
# меняем: контейнер работает с ними под своим www (uid 1011), а смена
# владельца на чужой uid ломает php-fpm (HTTP 500 на всех страницах).
set -eu

BASE="${NIDA_MIKOPBX_DATA:-/var/spool/mikopbx}"
[ -d "$BASE" ] || exit 0

chmod go-rwx "$BASE"
for d in "$BASE/cf" "$BASE/storage"; do
    if [ -d "$d" ]; then
        chmod go-rwx "$d"
    fi
done

# База и её журналы SQLite (WAL/SHM): владелец сохраняется.
if [ -d "$BASE/cf" ]; then
    find "$BASE/cf" -xdev -type f -name 'mikopbx.db*' -exec chmod go-rwx {} + 2>/dev/null || true
fi
