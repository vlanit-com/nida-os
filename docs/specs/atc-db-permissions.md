# Спека: пароль веб-админа АТС не читается обычным пользователем (as-built)

Статус: **в работе**, nida-os #88.

## Корень

Пароль веб-админа лежит в базе MikoPBX (`mikopbx.db`). Каталоги
`/var/spool/mikopbx` создавались с режимом 755, файлы контейнера — 644.
Обычный пользователь хоста открывал базу. Тот же пароль нельзя оставлять
в журнале после установки и перезагрузки.

Файл `/etc/nida/atc-admin-password` уже был 0600 root. Этого мало: база
на томе данных оставалась читаемой.

## Решение

| Что | Значение | Файл на устройстве | Как проверяется |
|---|---|---|---|
| Каталоги данных АТС | `0700`, владелец `nida-www` (uid 1001) | `/var/spool/mikopbx`, `.../cf`, `.../storage` | `stat`; агент `atc-db-not-public` |
| Файлы базы | без битов group/other | `.../cf/**/mikopbx.db` | `stat`; `runuser -u nobody -- test -r` даёт отказ |
| umask контейнера | `0077` | quadlet `PodmanArgs=--umask=0077`; Alpine `podman run --umask 0077` | `grep umask quadlet/mikopbx.container` |
| Закрытие на каждой загрузке | firstboot + heal каждый виток ожидания | `/opt/nida/nida-lock-atc-data.sh` | unit `test-atc-db-lock.sh` |
| Журнал | пароль не ищется в journalctl / messages | journald persistent | агент `atc-password-not-in-journal` |

Скрипты Nida пароль в журнал не пишут. Heal читает его из root-файла и
передаёт в curl без echo.

## Отклонённые варианты

- Шифровать `mikopbx.db` на хосте: контейнер должен открывать базу как есть.
- Сменить владельца на root: MikoPBX пишет от uid 1001.
- Править исходники образа MikoPBX.

## Проверка

```bash
bash tests/unit/test-atc-db-lock.sh
# на устройстве после старта АТС:
sudo nida-doctor
# от обычного пользователя:
test -r /var/spool/mikopbx/cf/conf/mikopbx.db && echo LEAK || echo closed
```

ISO/QEMU: агент `atc-db-not-public` и `atc-password-not-in-journal` после
установки и после reboot-фазы.
