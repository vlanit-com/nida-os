# Design

## Context

- В мастере DNS хранится в `NET_DNS` (`/run/nida/install-config.json` → `network.dns`, дефолт `9.9.9.9`, строка с пробельным разделителем). Хост получает его через `write_target_network`, а контейнер — никак: `install-run.sh` вызывает `configure_target_mikopbx` без DNS.
- Контейнер работает в `Network=host`. Без `--dns` Podman копирует в `/etc/resolv.conf` хостовый файл на момент создания (на systemd-resolved это часто stub `127.0.0.53`).
- Проверка исходников тега MikoPBX `2026.6.99` (как текста, без запуска PHP):
  - `SystemLoader::startSystem()` на каждом старте вызывает `DnsConf::resolveConfGenerate($network->getHostDNS())` (строка ~359) **до** `CloudProvisioning::start()` (~398).
  - `getHostDNS()` читает `primarydns`/`secondarydns` записи `LanInterfaces` с `internet='1'` в БД `/cf/conf/mikopbx.db` (volume `/cf`, переживает ребут). При пустых значениях `DnsConf` пишет встроенные `1.1.1.1`, `8.8.8.8`, `77.88.8.8`.
  - `DnsConf` также добавляет в `resolv.conf` `nameserver 127.0.0.1` и прописывает upstream'ы `server=` в `/etc/dnsmasq.conf` (локальный dnsmasq на `127.0.0.1` форвардит на выбранные DNS).
  - `DockerCloud::fromEnvironment()` маппит только константы `PbxSettings`; констант для `primarydns`/`secondarydns` там нет (`LxcCloud` парсит `resolv.conf`, `DockerCloud` — нет).
  - Запись модели `LanInterfaces` через `POST /pbxcore/api/v3/network:saveConfig` вызывает model events → `ReloadNetworkAction` → пересоздание `resolv.conf` и перезапуск dnsmasq. У ресурса `network` `ResourceSecurity` с `SecurityType::LOCALHOST` (как у уже используемого heal-скриптом `time-settings`).
- Проверка Quadlet `5.4.2` (`/usr/libexec/podman/quadlet -dryrun` с `QUADLET_UNIT_DIRS` на хосте): ключ называется **`DNS=`** (верхний регистр); `Dns=` игнорируется. Несколько строк `DNS=` дают несколько `--dns <ip>` в `ExecStart` (`--network host` им не мешает).

## Goals / Non-Goals

**Goals:**
- Один источник истины на устройстве для DNS контейнера: `DNS=` (список IPv4 через запятую) в `/etc/nida/mikopbx-container.conf`.
- И контейнер создаётся Podman с явными `--dns`, и сама MikoPBX хранит эти DNS в `LanInterfaces` (не возвращается к встроенному списку после своей генерации `resolv.conf`).
- Работа и на Debian (Quadlet/systemd), и на Alpine (OpenRC); повторная загрузка и `nida-provision` не ломают результат.

**Non-Goals:**
- Поддержка IPv6 в `LanInterfaces` (`primarydns6`/`secondarydns6`) и >2 DNS в самой АТС (ограничение схемы MikoPBX).
- Изменение экранов мастера или сетевых настроек хоста.

## Decisions

1. **Двойной контур: Podman `DNS=`/`--dns=` + штатная настройка LAN DNS в MikoPBX через REST.**
   - Podman ключ гарантирует корректный `resolv.conf` при создании контейнера и `podman inspect`.
   - Настройка `primarydns`/`secondarydns` в `LanInterfaces` делает устойчивой штатную генерацию `resolv.conf` самой MikoPBX после каждого старта. Выбранные серверы присутствуют в `/etc/resolv.conf` строками `nameserver`; дополнительно там остаётся `127.0.0.1` локального dnsmasq MikoPBX, который форвардит именно на них (`server=` в `dnsmasq.conf`).
   - Отклонено: **только** `DNS=`/`--dns=` — MikoPBX перезаписывает файл на каждом старте встроенным списком, issue останется.

2. **Ключ Quadlet `DNS=` (не `Dns=`) без маркерного блока, общий модуль `nida_quadlet.write_dns`.**
   - `write_dns(path, servers)` удаляет старые строки `^DNS=` и вставляет новые сразу после `[Container]` (вне маркеров `NIDA-ENV-BEGIN/END`). Существующий `write_env_block` и вызывающий его `nida-provision` трогают только свой маркерный блок — `DNS=` сохраняется. Это проверяется unit-тестом.
   - Шаблон `quadlet/mikopbx.container` содержит дефолт `DNS=9.9.9.9`; установщик заменяет его списком мастера.
   - Отклонено: `PodmanArgs=--dns=...` (дублирует механизм при смене списка) и `Dns=` (неверный регистр, игнорируется Quadlet 5.4.2).

3. **Единое хранение в `mikopbx-container.conf`, не более 2 уникальных IPv4 и CSV без пробелов.**
   - Формат `DNS=9.9.9.9,149.112.112.112` (или один `DNS=9.9.9.9`): нет пробелов и кавычек — безопасен при чтении через `sed`, если файл случайно source'ится, и легко разбирается в shell/Python. Потребители разделяют запятые (и пробельные разделители при вводе мастера). `mikopbx.env` и `_env_args` не трогаем — DNS не является env MikoPBX.
   - Список везде ограничен первыми **2 уникальными** валидными IPv4: в `normalize_dns`, в `write_dns`, в `mikopbx-container.conf`, в строках `DNS=` Quadlet, в `--dns=` OpenRC и в `primarydns`/`secondarydns` MikoPBX. Так `mikopbx-container.conf` и `LanInterfaces` никогда не расходятся, и `atc-dns-configured` не FAIL-ит из-за 3-го адреса, который `DnsConf` физически не пишет в `resolv.conf`.

4. **Строгая валидация IPv4 и единый cap/dedup, безопасный дефолт при ошибке.**
   - В установщике список нормализуется (разделители — пробелы/запятые), проверяется `ipaddress.IPv4Address` + каноническое совпадение строки, дедуплицируется с сохранением порядка и обрезается до `[:2]`; любой невалидный токен → весь список заменяется `9.9.9.9`. `write_dns` повторно валидирует адреса и тоже применяет dedup+`[:2]` перед записью в unit.
   - В `mikopbx.openrc` `_dns_args()` читает `DNS=` из `mikopbx-container.conf`, проверяет каждый токен IPv4 (awk по 4 октетам 0–255), пропускает уже выведенные адреса (`case` по списку с пробелами) и останавливается после 2 серверов; при отсутствии валидных — `--dns=9.9.9.9`. В `_env_args` не попадает ничего нового.
   - Отклонено: `die` на невалидный DNS в середине установки (дорого для пользователя после разметки диска), передача >2 адресов в Podman при двух слотах `LanInterfaces` (рассинхрон `resolv.conf` с проверкой `atc-dns-configured`) и слепая фильтрация невалидных токенов при вводе мастера.

5. **Синхронизация DNS АТС — в `nida-atc-password-heal.sh` ПОСЛЕ лечения пароля и TZ.**
   - Скрипт уже установлен, включён на обоих треках и запускается в фоне на **каждой** загрузке после баннера готовности. Новых unit не добавляем; в существующий `nida-atc-password-heal.service` добавлен `TimeoutStartSec=900` (ранее `Type=oneshot` с дефолтным `TimeoutStartSec=90` systemd мог убить скрипт, ожидающий баннер до 10 мин). На Alpine OpenRC служба стартует через `start-stop-daemon --background` и не ограничена 90-секундным systemd-таймаутом.
   - Порядок вызова: обёртка `sync_timezone_and_dns` (`sync_timezone` затем `sync_dns`) вызывается на обоих путях успеха (`login_ok` сразу или после успешного heal пароля) перед `exit 0`. На ранних `exit 0` (нет файла пароля, контейнер остановлен) `sync_dns` не вызывается. На финальной ошибке лечения пароля перед `exit 1` дополнительно делается короткий `if mikopbx_running; then sync_dns; fi` — сеть/DNS работают, даже когда пароль сломан. Ранний итог `sync_dns` при ошибке неблокирующий (WARN, возврат 0).
   - `sync_dns` ограничен по ресурсам: `curl -fsk --max-time 5` (HTTP 4xx/5xx сразу считаются сбоем без чтения/разбора HTML-тела), максимум 2 попытки (`for attempt in 1 2`), пауза `sleep 2` между ними и общий мягкий бюджет `deadline=$((SECONDS + 9))`: перед GET требуется `rem > 0`, перед POST — остаток бюджета `> 5` с. Вместе с `max-time 5` худший вызов не превышает ~13–14 с (<15 с). POST не выполняется при совпадении текущих `primarydns`/`secondarydns` (сравнение через `GET network:getConfig` и `python3`).
   - При расхождении собирается плоский JSON-payload для `POST /pbxcore/api/v3/network:saveConfig` из текущего `getConfig` (сохраняет `internet_interface`, `usenat`/`extipaddr`/`exthostname`, `ipaddr_`/`subnet_`/`dhcp_`/`hostname_`/`domain_`; не передаёт `disabled_`, `staticRoutes` и IPv6-ключи), ставит `primarydns_<id>`/`secondarydns_<id>` и проверяет `"result": true` в ответе. Желаемые адреса в Python также дедуплицируются и обрезаются до `[:2]`.
   - Отклонено: вызов `sync_dns` до `login_ok` (задерживает лечение пароля до дефолтного 90-с таймаута systemd и при HTTP 500 без `-f` тратит 3×10 с на паузы), прямой `sqlite3` по `/cf/conf/mikopbx.db`, запуск PHP, отдельный новый сервис.

6. **Проверка `atc-dns-configured` — один id на фичу, в тест-агенте после перезагрузки и баннера.**
   - `check_atc-dns-configured` сравнивает валидные IPv4 из `DNS=` `mikopbx-container.conf` (теперь ≤2) с `nameserver` из `podman exec mikopbx cat /etc/resolv.conf`: все ожидаемые адреса должны присутствовать; пустое ожидание → SKIP (2), контейнер/файл недоступен или адрес отсутствует → FAIL (1). Поддерживает `NIDA_MIKOPBX_CONTAINER_CONF` для тестов (паттерн `NIDA_TPM_JSON`).
   - Добавляется в `mikopbx` в `CHECK_GROUPS` обоих треков и в `nida-test-agent.sh` в ветке после перезагрузки — **после** цикла ожидания баннера `All services are fully loaded welcome` (MikoPBX уже пересоздал `resolv.conf` своим `DnsConf`), с предварительным ретраем `check_atc-dns-configured` до 12×5 с (≈60 с) и одним вызовом `check "atc-dns-configured" lib`. Это исключает проверку исходного файла Podman до перезаписи его АТС и не дублирует id в выводе.

## Risks / Trade-offs

- [Асинхронный `ReloadNetworkAction` после первого POST] → После первой загрузки синхронизация меняет БД и `resolv.conf` в фоне; постоянная гарантия — с самого следующего `SystemLoader`, читающего уже сохранённые `primarydns`/`secondarydns` из БД `/cf`. Тест-агент проверяет после reboot.
- [`127.0.0.1` рядом с выбранными `nameserver` в `/etc/resolv.conf`] → Штатное поведение MikoPBX (локальный dnsmasq с `server=<wizard DNS>`), выбранные серверы присутствуют явными строками `nameserver`, встроенный fallback исчезает. Зафиксировано в as-built спеке.
- [Ручная смена DNS администратором в веб-кабинете MikoPBX перезапишется при следующей загрузке] → В appliance-модели Nida источник истины — конфиг установки/устройства (`/etc/nida/mikopbx-container.conf`), как уже сделано для `TZ`/`PBX_TIMEZONE`. Чтобы сменить DNS — править `DNS=` в этом файле и перезапустить контейнер (или `nida-atc-password-heal.sh`).
- [Существующие устройства без переустановки] → Получают фикс только при обновлении host rootfs / новой установке; OTA-пакет АТС меняет только образ контейнера — зафиксировано в Non-goals.

## Verify impact

- **Unit (обязательно, без ISO/QEMU/PHP):** `tests/unit/test_quadlet_escape.py` (сохранение `DNS=`, `write_dns`, cap/dedup до 2) и `tests/unit/test-mikopbx-dns.sh` (`deploy.sh` 1/2/3+/дубли DNS, инъекции, OpenRC `_dns_args`/`start`, `sync_dns` сквозной POST, порядок после пароля/TZ, время <8 с на ошибке HTTP и отсутствие долгих пауз на пути `exit 1`, `TimeoutStartSec=900`, позиция после баннера в `test-agent`). Плюс `test-atc-heal-stop.sh`, `test-doctor-lib.sh`. Полный `bash scripts/run-unit.sh` (с cargo) гоняет CI `pr-check` на GitHub; в локальной сессии правок ревью cargo-тесты не параллелятся из-за идущей сборки ISO на хосте. Плюс `openspec validate mikopbx-dns-from-wizard --strict`.
- **ISO/QEMU (отдельная сессия, в этом PR не запускается):** сценарий `install` на Debian и Alpine с нестандартным DNS в мастере, проверка `podman exec mikopbx cat /etc/resolv.conf` до и после перезагрузки и `NIDA_TEST` `PASS atc-dns-configured` / `NIDA_TEST_PASS`.
