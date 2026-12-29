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

3. **Единое хранение в `mikopbx-container.conf` и CSV без пробелов.**
   - Формат `DNS=9.9.9.9,149.112.112.112` (или один `DNS=9.9.9.9`): нет пробелов и кавычек — безопасен при чтении через `sed`, если файл случайно source'ится, и легко разбирается в shell/Python. Потребители разделяют запятые (и пробельные разделители при вводе мастера). `mikopbx.env` и `_env_args` не трогаем — DNS не является env MikoPBX.

4. **Строгая валидация IPv4, безопасный дефолт при ошибке.**
   - В установщике список нормализуется (разделители — пробелы/запятые) и проверяется `ipaddress.IPv4Address` + каноническое совпадение строки; любой невалидный токен → весь список заменяется `9.9.9.9` (fallback, чтобы не ронять установку на этапе 72 после разметки диска). `write_dns` повторно валидирует адреса перед записью в unit.
   - В `mikopbx.openrc` `_dns_args()` читает `DNS=` из `mikopbx-container.conf`, проверяет каждый токен IPv4 (awk по 4 октетам 0–255) и печатает только безопасные токены `--dns=<ip>`; при отсутствии валидных — `--dns=9.9.9.9`. В `_env_args` не попадает ничего нового.
   - Отклонено: `die` на невалидный DNS в середине установки (дорого для пользователя после разметки диска) и слепая фильтрация части токенов с сохранением неоднозначного списка.

5. **Синхронизация DNS АТС — в существующем `nida-atc-password-heal.sh` после готовности приложения.**
   - Скрипт уже установлен, включён на обоих треках, запускается в фоне на **каждой** загрузке, ждёт баннер готовности и уже делает аналогичный `sync_timezone` через REST с `127.0.0.1`. Новых systemd/OpenRC unit не добавляем.
   - `sync_dns` (до ветки `login_ok`, неблокирующий итог скрипта при ошибке — WARN в лог, повтор при следующей загрузке):
     - читает до двух валидных IPv4 из `mikopbx-container.conf` (дефолт `9.9.9.9`);
     - делает `GET /pbxcore/api/v3/network:getConfig` и через `python3` сравнивает текущие `primarydns`/`secondarydns` internet-интерфейса с желаемыми — если совпадают, выходит без POST (нет лишних model events и перезапусков сети);
     - при расхождении собирает полный плоский JSON-payload для `POST /pbxcore/api/v3/network:saveConfig` из текущего `getConfig` (сохраняет `internet_interface`, `usenat`/`extipaddr`/`exthostname`, `ipaddr_`/`subnet_`/`dhcp_`/`hostname_`/`domain_`; не передаёт `disabled_`, `staticRoutes` и IPv6-ключи — `fillEthStructure` неизменённые ключи оставляет как есть), ставит `primarydns_<id>` и `secondarydns_<id>` (пустая строка вторичного валидатор `SaveConfigAction` пропускает и очищает поле) и проверяет `"result": true` в ответе; до 3 попыток с паузой 10 с.
   - Отклонено: прямой `sqlite3` в `/cf/conf/mikopbx.db` (обход ORM/валидации и запрещённое в `docs/mikopbx-research.md` §9 редактирование БД; плюс race с работающей БД), PHP-вызовы из скрипта (запрещены и хрупки), `podman exec` с кастомным PHP (нельзя использовать PHP), парсинг `resolv.conf` в `DockerCloud` (мы не патчим образ MikoPBX), отдельный новый сервис (дубль ожидания готовности и лишний unit на два init).

6. **Проверка `atc-dns-configured` — один id на фичу, в тест-агенте после перезагрузки.**
   - `check_atc-dns-configured` сравнивает валидные IPv4 из `DNS=` `mikopbx-container.conf` с `nameserver` из `podman exec mikopbx cat /etc/resolv.conf`: все ожидаемые адреса должны присутствовать; пустое ожидание → SKIP (2), контейнер/файл недоступен или адрес отсутствует → FAIL (1). Поддерживает `NIDA_MIKOPBX_CONTAINER_CONF` для тестов (паттерн `NIDA_TPM_JSON`).
   - Добавляется в `mikopbx` в `CHECK_GROUPS` обоих треков и в `nida-test-agent.sh` в ветке после перезагрузки (после ожидания активности АТС) — сразу проверяет критерий «и так остаётся после ребута» без гонки с первичной фоновой синхронизацией (к ребуту БД уже содержит DNS).

## Risks / Trade-offs

- [Асинхронный `ReloadNetworkAction` после первого POST] → После первой загрузки синхронизация меняет БД и `resolv.conf` в фоне; постоянная гарантия — с самого следующего `SystemLoader`, читающего уже сохранённые `primarydns`/`secondarydns` из БД `/cf`. Тест-агент проверяет после reboot.
- [`127.0.0.1` рядом с выбранными `nameserver` в `/etc/resolv.conf`] → Штатное поведение MikoPBX (локальный dnsmasq с `server=<wizard DNS>`), выбранные серверы присутствуют явными строками `nameserver`, встроенный fallback исчезает. Зафиксировано в as-built спеке.
- [Ручная смена DNS администратором в веб-кабинете MikoPBX перезапишется при следующей загрузке] → В appliance-модели Nida источник истины — конфиг установки/устройства (`/etc/nida/mikopbx-container.conf`), как уже сделано для `TZ`/`PBX_TIMEZONE`. Чтобы сменить DNS — править `DNS=` в этом файле и перезапустить контейнер (или `nida-atc-password-heal.sh`).
- [Существующие устройства без переустановки] → Получают фикс только при обновлении host rootfs / новой установке; OTA-пакет АТС меняет только образ контейнера — зафиксировано в Non-goals.

## Verify impact

- **Unit (обязательно, без ISO/QEMU/PHP):** `tests/unit/test_quadlet_escape.py` (сохранение `DNS=` в `write_env_block`, идемпотентная замена `write_dns`) и новый `tests/unit/test-mikopbx-dns.sh` (автодискаверится `scripts/run-unit.sh`): `configure_target_mikopbx` на Debian/Alpine с 1 и 2 DNS, невалидный/инъекционный ввод, `_dns_args`/`start` OpenRC с мокнутым `podman`, сквозной прогон `sync_dns` в heal-скрипте с мокнутыми `curl`/`podman`/`systemctl` (совпадение → без POST, расхождение → корректный JSON и сохранение остальных полей), `check_atc-dns-configured`. Плюс точечное расширение `test_quadlet_escape.py` и `test-doctor-lib.sh`. Полный прогон `bash scripts/run-unit.sh` и `openspec validate mikopbx-dns-from-wizard`.
- **ISO/QEMU (отдельная сессия, в этом PR не запускается):** сценарий `install` на Debian и Alpine с нестандартным DNS в мастере, проверка `podman exec mikopbx cat /etc/resolv.conf` до и после перезагрузки и `NIDA_TEST` `PASS atc-dns-configured` / `NIDA_TEST_PASS`.
