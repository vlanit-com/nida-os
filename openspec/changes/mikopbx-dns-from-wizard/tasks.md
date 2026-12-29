# Tasks

## 1. Общий модуль и шаблоны DNS

- [x] 1.1 Добавить в `provisioning/nida_quadlet.py` функции `normalize_dns(raw)` (строгие IPv4, fallback `["9.9.9.9"]`) и `write_dns(path, servers)` (замена `^DNS=` в `[Container]` с валидацией) и расширить `tests/unit/test_quadlet_escape.py` проверками замены, идемпотентности и сохранения `DNS=` при последующих `write_env_block`; проверить `python3 tests/unit/test_quadlet_escape.py`
- [x] 1.2 Добавить `DNS=9.9.9.9` в `quadlet/mikopbx.container` и `rootfs/etc-nida-mikopbx-container.conf` с комментарием о потребителях; проверить `grep -n '^DNS='` в обоих файлах

## 2. Установщик (Debian Quadlet и Alpine OpenRC)

- [x] 2.1 Обновить `configure_target_mikopbx` в `installer/lib/deploy.sh` (необязательный 5-й параметр `dns`, запись `DNS=` в `mikopbx-container.conf` обоих треков, вызов `nida_quadlet.write_dns` для Debian) и передать `${NET_DNS:-9.9.9.9}` из `installer/lib/install-run.sh`; проверить наличие единственного вызова `grep -rn configure_target_mikopbx installer`
- [x] 2.2 Добавить в `rootfs/alpine/mikopbx.openrc` валидацию IPv4 и `_dns_args`, подключить к `podman run` без изменения `_env_args`; проверить синтаксис `bash -n` и `sh -n` (или `dash -n` для функций)

## 3. Настройки DNS внутри MikoPBX и проверка диагностики

- [x] 3.1 Добавить `sync_dns` (чтение `DNS=` из `/etc/nida/mikopbx-container.conf` с поддержкой `NIDA_MIKOPBX_CONTAINER_CONF`, сравнение через `GET network:getConfig`, безопасный JSON-payload в `POST network:saveConfig` с `python3`, без PHP) и вызов после готовности приложения в `rootfs/nida-atc-password-heal.sh`; проверить `bash -n` и `tests/unit/test-atc-heal-stop.sh`
- [x] 3.2 Добавить `atc-dns-configured` (`desc_`/`check_`/`hint_`) в группу `mikopbx` обоих треков `rootfs/lib-checks.sh` и вызов `check "atc-dns-configured" lib` после перезагрузки в `rootfs/nida-test-agent.sh`; проверить `bash -n` и контракт в `test-doctor-lib.sh`
- [x] 3.3 Написать `tests/unit/test-mikopbx-dns.sh` (Debian/Alpine `deploy.sh` с 1 и 2 DNS, инъекции → `9.9.9.9`, OpenRC `_dns_args`/`start` с мокнутым `podman`, `sync_dns` с мокнутыми `curl`/`podman`/`systemctl` включая идемпотентность, `check_atc-dns-configured`) и точечно расширить `tests/unit/test-doctor-lib.sh`; проверить запуск обоих файлов с exit 0

## 4. Документация и интеграционная проверка

- [x] 4.1 Написать as-built `docs/specs/mikopbx-dns.md` (корень → решение → отклонённые → проверка, таблица что · значение · файл на устройстве · как проверяется, включая `nameserver 127.0.0.1` локального dnsmasq и `DNS=` vs `Dns=`), дополнить `README.md` («Системные настройки по умолчанию»), `docs/architecture.md` и `CHANGELOG.md` (`## Unreleased`, refs #94, без трогания блоков версий); проверить ссылки на существующие файлы
- [x] 4.2 Запустить `openspec validate mikopbx-dns-from-wizard` (и `--strict` при отсутствии внешних ошибок) и `bash scripts/run-unit.sh` (exit 0); проверить `git status --short` на отсутствие `__pycache__` и побочных файлов и отметить чекбоксы этого change

## 5. Исправления независимого ревью (PR #103)

- [x] 5.1 TDD red→green: cap+dedup до первых 2 уникальных IPv4 в `normalize_dns`, `write_dns`, `deploy.sh` (`mikopbx-container.conf`, quadlet) и OpenRC `_dns_args`; проверено падением тестов до фикса и прохождением `test_quadlet_escape.py` / `test-mikopbx-dns.sh` после
- [x] 5.2 TDD red→green: `sync_dns` перенесён после лечения пароля и `sync_timezone` через общую `sync_timezone_and_dns` на обоих успешных путях `exit 0`, добавлена короткая попытка на пути `exit 1`, лимиты `--max-time 5`/`curl -fsk` ≤2 попытки/`sleep 2`/бюджет <15 с и `TimeoutStartSec=900` в `nida-atc-password-heal.service`; проверено падением тестов до фикса и PASS после
- [x] 5.3 TDD red→green: `check "atc-dns-configured" lib` в `nida-test-agent.sh` перенесён после post-reboot ожидания баннера `All services are fully loaded welcome` с ограниченным ретраем (~60 с) и сохранением одного вызова id; проверено падением/прохождением unit
- [x] 5.4 Обновлены `proposal.md`, `design.md`, delta `spec.md`, as-built `docs/specs/mikopbx-dns.md`, `README.md`, `docs/architecture.md` под cap 2 уникальных IPv4 и новые таймауты; точечные тесты зелёные, `openspec validate --strict` PASS

## Workflow follow-up

- Отдельной сессией прогнать QEMU-сценарий `install` (Debian и Alpine) с нестандартным DNS мастера: `podman exec mikopbx cat /etc/resolv.conf` до и после перезагрузки + `atc-dns-configured` тест-агента; результаты — в PR/issue #94.
- Archive `mikopbx-dns-from-wizard` после ревью и принятия PR по правилам проекта.
