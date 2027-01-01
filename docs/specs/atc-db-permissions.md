# Спека: пароль веб-админа АТС не читается обычным пользователем (as-built)

Статус: **as-built**, nida-os #88.

## Корень

1. Пароль веб-админа лежит в базе MikoPBX (`/var/spool/mikopbx/cf/conf/mikopbx.db`).
   Каталоги данных имели режим 0755, файлы базы — 0644: обычный пользователь
   хоста читал базу.
2. MikoPBX при применении `WEB_ADMIN_PASSWORD` сохраняет начальный пароль
   открытым текстом в настройку `CloudInstanceId` и печатает его в стартовом
   баннере контейнера (`SystemMessages`). При лог-драйвере `journald` stdout
   контейнера попадает в `journalctl`.
3. Первая версия фикса задавала `umask=0077` и `chown 1001:1001`:
   - `umask=0077` создавал `/var/etc/sentry.conf` с правами `0600 root:root`;
     php-fpm работает под uid 1011, не мог прочитать файл и отдавал HTTP 500.
   - В `/etc/passwd` образа `www` имеет uid 1011, при `ID_WWW_USER=1001` MikoPBX
     менял uid только в `/etc/shadow`. После `chown 1001` и `chmod 700` php-fpm
     под 1011 терял доступ к БД (`SQLITE_CANTOPEN`).

## Решение

| Что | Значение | Файл на устройстве | Как проверяется |
|---|---|---|---|
| Каталоги данных АТС | режим `0700` (`chmod go-rwx`, владелец сохраняется) | `/var/spool/mikopbx`, `.../cf`, `.../storage` | `stat`; `atc-db-not-public` |
| База и WAL/SHM | без битов group/other, владелец сохраняется | `.../cf/**/mikopbx.db*` | `stat`; `runuser -u nobody -- test -r` |
| Остальные файлы АТС | права и владельца не трогаем | `/var/spool/mikopbx/**` | unit `test-atc-db-lock.sh` |
| Владелец при подготовке | `1011:1011` (родной `www` образа) | `/var/spool/mikopbx` в `nida-firstboot.sh` | `stat` |
| UID/GID `www` в контейнере | `1011` / `1011` (`ID_WWW_USER`, `ID_WWW_GROUP`) | `quadlet/mikopbx.container`, `/etc/nida/mikopbx.env` (Alpine через `deploy.sh`) | `id www` / совпадение с `/etc/passwd` |
| `umask` контейнера | не переопределяется (обычный `0022`) | quadlet, `mikopbx.openrc` | unit-тест отсутствия `umask 0077` |
| Вывод контейнера | `LogDriver=k8s-file`, `LogOpt=max-size=10m` (`ctr.log` внутри `/var/lib/containers/storage/...`, каталоги root-only) | quadlet `mikopbx.container`; Alpine `mikopbx.openrc` (`--log-driver k8s-file --log-opt max-size=10m`) | `journalctl` и `podman logs` доступны, пароль в `journalctl` не ищется |
| Запуск закрытия прав | firstboot, `start_pre` (Alpine), heal после старта | `/opt/nida/nida-lock-atc-data.sh` | `test-atc-db-lock.sh` |
| Повтор после restart АТС | MikoPBX при старте возвращает базе `0644`, heal запускается заново: `PartOf=mikopbx.service` (Debian), `start_post` перезапускает heal (Alpine) | `/etc/systemd/system/nida-atc-password-heal.service`, `/etc/init.d/mikopbx` | после restart и готовности АТС `atc-db-not-public` = OK |

`podman logs mikopbx` продолжает работать с `k8s-file` — heal использует его
для ожидания баннера готовности.

## Отклонённые варианты

- `PodmanArgs=--umask=0077` / `--umask 0077`: ломает чтение `/var/etc/sentry.conf`
  процессами uid 1011 (HTTP 500 веб-интерфейса и REST API).
- `chown -R 1001:1001` в lock-скрипте: php-fpm продолжает работать под uid 1011.
- Смена `CloudInstanceId` в БД вручную: MikoPBX перезаписывает его при
  provisioning из env; драйвер `k8s-file` убирает stdout баннера из journald.
- Ключ Quadlet `UMask=`: Podman 5.4 Quadlet его не знает и не генерирует юнит.

## Проверка

```bash
bash tests/unit/test-atc-db-lock.sh
# на устройстве после установки и перезагрузки:
sudo nida-doctor
runuser -u nobody -- test -r /var/spool/mikopbx/cf/conf/mikopbx.db && echo LEAK
```

QEMU `install` (тест-агент): `atc-db-not-public`, `atc-password-not-in-journal`,
`mikopbx-webui`, `mikopbx-api-login` должны быть PASS и до, и после reboot-фазы.
