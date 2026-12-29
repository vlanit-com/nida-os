# Proposal

## Why

На установленной системе MikoPBX (2026.6.99) не получает серверы имён, выбранные в мастере установки (`network.dns`), и при пустом DNS интерфейса АТС использует встроенный список `1.1.1.1`, `8.8.8.8`, `77.88.8.8` (issue #94). Нужно, чтобы выбранные DNS попадали в `/etc/resolv.conf` контейнера и сохранялись там после перезагрузки.

## What Changes

- Проверенный список из 1–2 уникальных IPv4 DNS из `NET_DNS` мастера передаётся в контейнер Podman: строки `DNS=` в `[Container]` Quadlet (Debian) и флаги `--dns=` в `podman run` службы OpenRC `mikopbx` (Alpine). Дефолт — `9.9.9.9`, совпадающий с дефолтом мастера.
- Тот же список (максимум 2 уникальных IPv4, дубли удалены) сохраняется в `/etc/nida/mikopbx-container.conf` (`DNS=` через запятую) и не затирается перезаписью блока `NIDA-ENV` в `nida_quadlet.write_env_block` / `nida-provision`.
- Потому что MikoPBX при каждом старте сам пересоздаёт `/etc/resolv.conf` из `LanInterfaces.primarydns`/`secondarydns` (через локальный dnsmasq `127.0.0.1`), загрузочный `nida-atc-password-heal.sh` (оба трека) синхронизирует те же 1–2 уникальных IPv4 в MikoPBX штатным REST v3 `network:saveConfig` (localhost) идемпотентно, без PHP и без прямой правки SQLite. Синхронизация идёт после лечения пароля/TZ на путях успеха (и короткой попыткой после окончательного сбоя heal пароля), ограничена по времени (<15 с), а unit `nida-atc-password-heal.service` получает `TimeoutStartSec=900`.
- Невалидные или инъекционные значения DNS безопасно заменяются дефолтом `9.9.9.9` и никогда не попадают в unit/командную строку без проверки.
- Добавляется одна проверка тест-агента и doctor `atc-dns-configured` (после перезагрузки в агенте): ожидаемые DNS присутствуют среди `nameserver` в `/etc/resolv.conf` контейнера.

## Capabilities

### New Capabilities

- `mikopbx-dns`: передача DNS из мастера установки в контейнер MikoPBX (Quadlet и OpenRC), хранение в конфиге контейнера, идемпотентная синхронизация настроек DNS самой MikoPBX и проверка `resolv.conf` после перезагрузки.

### Modified Capabilities

- Нет.

## Non-goals

- Изменение экранов, форм и дефолтного поля DNS самого мастера установки (GUI/Cursive/dialog не меняются).
- Передача IPv6 DNS в `primarydns6`/`secondarydns6` MikoPBX и поддержка более двух upstream DNS вообще (ограничение схемы `LanInterfaces` — два слота `primarydns`/`secondarydns`; в Podman передаются те же 1–2 уникальных IPv4).
- Перенастройка upstream DNS у уже запущенного хоста (`write_target_network` и `systemd-resolved`/DHCP хоста не меняются).
- Отдельный механизм миграции quadlet на уже установленных устройствах через OTA-пакет образа АТС (`nida-update` обновляет только образ АТС).

## Source of truth

Во время реализации главный источник — `openspec/changes/mikopbx-dns-from-wizard/`. As-built фиксируется в `docs/specs/mikopbx-dns.md`; полевой wiki не дублирует спеку.

## Impact

- Установщик: `installer/lib/deploy.sh` (`configure_target_mikopbx`, необязательный 5-й аргумент), `installer/lib/install-run.sh`, шаблон `quadlet/mikopbx.container`.
- Provisioning: `provisioning/nida_quadlet.py` (новый `write_dns`; `write_env_block` сохраняет `DNS=`).
- Устройство: `rootfs/etc-nida-mikopbx-container.conf`, `rootfs/alpine/mikopbx.openrc`, `rootfs/nida-atc-password-heal.sh` (уже установлен и включён на Debian и Alpine), `rootfs/lib-checks.sh`, `rootfs/nida-test-agent.sh`.
- Тесты и доки: `tests/unit/test_quadlet_escape.py`, новый `tests/unit/test-mikopbx-dns.sh`, точечные проверки `test-doctor-lib.sh`; `docs/specs/mikopbx-dns.md`, `README.md`, `docs/architecture.md`, `CHANGELOG.md`.
