# Спека: DNS мастера установки в контейнере MikoPBX (#94, as-built)

Статус: **реализовано** (ветка `fix/issue-94-pbx-dns`; unit-тесты и OpenSpec проверены, сценарий QEMU `install` с перезагрузкой — отдельной сессией). Изменение установщика оформлено OpenSpec change `mikopbx-dns-from-wizard`.

## Корень (issue #94: АТС использует 1.1.1.1, 8.8.8.8, 77.88.8.8)

Причина двухуровневая:

1. **DNS мастера до Podman не доходил.** Поле `network.dns` (`NET_DNS`, дефолт `9.9.9.9` во всех UI) записывалось только в сетевой конфиг хоста (`write_target_network`). Вызов `configure_target_mikopbx` получал только имя/логин/пароль АТС и часовой пояс. Контейнер работает с `Network=host` / `--network=host` без `--dns`: Podman при создании контейнера копирует хостовый `/etc/resolv.conf` (при `systemd-resolved` — часто stub `127.0.0.53`).
2. **Сам MikoPBX перезаписывает `/etc/resolv.conf` при каждом старте.** Проверка исходников тега `2026.6.99` (только чтение исходного текста, без запуска PHP):
   - `SystemLoader::startSystem()` вызывает `DnsConf::resolveConfGenerate($network->getHostDNS())` до `CloudProvisioning::start()`.
   - `Network::getHostDNS()` возвращает `primarydns` и `secondarydns` записи таблицы `LanInterfaces` с `internet = '1'` (БД `/cf/conf/mikopbx.db` на постоянном volume `/cf`).
   - `DockerCloud::fromEnvironment()` маппит только константы `PbxSettings`; констант для DNS LAN-интерфейса там нет (`LxcCloud` умеет читать `resolv.conf`, `DockerCloud` — нет). Поэтому `primarydns`/`secondarydns` пустые.
   - `DnsConf` при пустом `$dns` записывает встроенный список (`1.1.1.1`, `8.8.8.8`, `77.88.8.8`, для RU-локали — сначала Яндекс). Дополнительно `DnsConf` всегда ставит первым `nameserver 127.0.0.1` (локальный dnsmasq) и пишет upstream-серверы `server=<dns>` в `/etc/dnsmasq.conf`.

Одних строк `DNS=` в Quadlet недостаточно: Podman создаст правильный файл, а `SystemLoader` при первом же старте заменит его встроенным списком.

## Решение

Два согласованных контура от единого конфига устройства `/etc/nida/mikopbx-container.conf` (`DNS=<IPv4>[,<IPv4>...]` — CSV без пробелов, потому что так значение безопасно читается через `sed` и не ломает shell даже при source):

1. **Podman при создании контейнера получает явные DNS.**
   - Debian: в `[Container]` файла `/etc/containers/systemd/mikopbx.container` строки **`DNS=<ip>`** — по одной на каждый IPv4. Ключ именно `DNS=` в верхнем регистре: проверено на бинаре Quadlet `5.4.2` (`/usr/libexec/podman/quadlet -dryrun` с `QUADLET_UNIT_DIRS`), строки `Dns=` игнорируются, а две строки `DNS=` дают `podman run ... --dns 1.1.1.1 --dns 1.0.0.1 --network host ...`.
   - Запись делает общий модуль `nida_quadlet.write_dns` (вызывается из `configure_target_mikopbx` в `deploy.sh`). Он удаляет прежние `^DNS=` и вставляет новые сразу после `[Container]` — вне маркеров `NIDA-ENV-BEGIN/END`. Поэтому последующие `write_env_block` и `nida-provision` (который вызывает `write_env_block`) строки `DNS=` не затирают. `nida-update` меняет в quadlet только строку `Image=`.
   - Alpine: `mikopbx.openrc` функцией `_dns_args` читает `DNS=` из `/etc/nida/mikopbx-container.conf`, проверяет каждый токен IPv4 (4 октета 0–255, без ведущих нулей) и передаёт в `podman run` отдельные аргументы `--dns=<ip>`. Если валидных нет — `--dns=9.9.9.9`. `_env_args` и `mikopbx.env` не используются.
2. **Настройки DNS внутри самой MikoPBX синхронизируются штатным REST v3.**
   - Существующий скрипт `rootfs/nida-atc-password-heal.sh` (`/opt/nida/nida-atc-password-heal.sh` на устройстве, установлен и включён на Debian systemd и Alpine OpenRC) выполняется в фоне на каждой загрузке после баннера готовности и уже синхронизирует часовой пояс (`sync_timezone`). Добавлена `sync_dns` (вызывается один раз сразу после ожидания готовности).
   - `sync_dns` берёт до двух валидных IPv4 из `DNS=` `mikopbx-container.conf` (первый → `primarydns`, второй → `secondarydns`; при одном сервере `secondarydns` очищается). Больше двух в `LanInterfaces` схема MikoPBX не хранит; все валидные IPv4 списка при этом переданы Podman.
   - Делается `GET https://127.0.0.1/pbxcore/api/v3/network:getConfig` (localhost-доступ `SecurityType::LOCALHOST`, токен не нужен — тот же механизм, что у `time-settings` в heal). Если текущие `primarydns`/`secondarydns` internet-интерфейса уже равны желаемым — выход без POST (нет лишнего reload сети).
   - При расхождении `python3` (есть в Debian и Alpine golden) собирает плоский JSON-payload из текущего `getConfig` — сохраняет `internet_interface`, `usenat`/`extipaddr`/`exthostname`, `ipaddr_<id>`/`subnet_<id>`/`dhcp_<id>`/`hostname_<id>`/`domain_<id>`; не передаёт `disabled_<id>` (удаление интерфейса), `staticRoutes` и IPv6-ключи (`fillEthStructure` пропущенные ключи не меняет). Запрос `POST /pbxcore/api/v3/network:saveConfig` с телом из файла (`--data-binary @...`), до 3 попыток, успех — `"result": true` в ответе. При ошибке — WARN в лог и общий выход скрипта не ломается (повтор при следующей загрузке).
   - Сохранение модели `LanInterfaces` запускает штатный `WorkerModelsEvents` → `ReloadNetworkAction` → `DnsConf::resolveConfGenerate(getHostDNS())` и перезапуск dnsmasq (только DNS, без перезапуска DHCP и смены IP). А на следующих загрузках `SystemLoader` сразу читает уже сохранённые DNS из БД `/cf/conf/mikopbx.db`. PHP нашими скриптами и прямой `sqlite3` по файлу БД не используются.
3. **Валидация ввода при установке.**
   - `configure_target_mikopbx` принимает необязательный 5-й параметр `dns` (`install-run.sh` передаёт `${NET_DNS:-9.9.9.9}`; при вызове с 4 аргументами берётся `NET_DNS`, иначе `9.9.9.9` — старые вызовы не ломаются).
   - Нормализация `nida_quadlet.normalize_dns`: разделители пробелы и/или запятые, каждый токен проверяется `ipaddress.IPv4Address` и каноническому виду. Пустой ввод или любой невалидный/инъекционный токен (перенос строки, `;`, `$`, `999.x`, ведущий ноль, IPv6) → весь список заменяется `9.9.9.9`. Установка на этапе 72 после разметки диска не падает, а чужие строки в unit не попадают. `write_dns` повторно валидирует список и выбрасывает `ValueError` при невалидном адресе.

### Сводная таблица (что · значение · файл на устройстве · как проверяется)

| Что | Значение | Файл / место на устройстве | Как проверяется |
|---|---|---|---|
| DNS-конфиг контейнера (единый источник на устройстве) | `DNS=9.9.9.9` по умолчанию или выбранные IPv4 через запятую (`DNS=1.1.1.1,1.0.0.1`), без пробелов | `/etc/nida/mikopbx-container.conf` (рядом с `STOP_TIMEOUT`, `PIDS_LIMIT`) | `grep '^DNS=' /etc/nida/mikopbx-container.conf` |
| Quadlet Debian | `DNS=<ip>` в `[Container]` по строке на сервер (ключ строго `DNS=`), quadlet `0600` | `/etc/containers/systemd/mikopbx.container` | `grep '^DNS=' /etc/containers/systemd/mikopbx.container`; `podman inspect mikopbx` / `--dns` в unit |
| Служба OpenRC Alpine | Отдельные флаги `--dns=<ip>` в `podman run`, только валидные IPv4 (fallback `9.9.9.9`) | `/etc/init.d/mikopbx` читает `/etc/nida/mikopbx-container.conf` | `ps -ef` / `podman inspect` после рестарта; unit-тест argv `start()` |
| DNS интерфейса в БД MikoPBX | `LanInterfaces.primarydns` / `secondarydns` internet-интерфейса = первые 1–2 DNS из `DNS=` | БД `/cf/conf/mikopbx.db` внутри volume `/cf` (хостовый путь `/var/spool/mikopbx/cf`) — пишется только через REST | `curl -sk https://127.0.0.1/pbxcore/api/v3/network:getConfig` |
| `/etc/resolv.conf` контейнера после ребута | Содержит `nameserver <каждый выбранный DNS>`; дополнительно штатно присутствует `nameserver 127.0.0.1` локального dnsmasq MikoPBX, в `dnsmasq.conf` у которого `server=<выбранные DNS>`; встроенных fallback нет | `/etc/resolv.conf` внутри контейнера `mikopbx` и `/etc/dnsmasq.conf` | `podman exec mikopbx cat /etc/resolv.conf`; `nida-doctor` проверка `atc-dns-configured`; `nida-test-agent.sh` `PASS atc-dns-configured` после перезагрузки |

## Отклонённые альтернативы

- **Только `DNS=` в Quadlet / `--dns` Podman:** MikoPBX `SystemLoader` перезаписывает файл своей генерацией `DnsConf` с встроенным списком — issue не закрывается.
- **`Dns=` (смешанный регистр) или `PodmanArgs=--dns=...`:** `Dns=` Quadlet 5.4.2 игнорирует (проверено `-dryrun`); `PodmanArgs` дублирует нативный ключ `DNS=` и сложнее перезаписывается.
- **Переменная окружения DNS для MikoPBX (`DockerCloud`):** в `ProvisioningConfig::fromEnvironment()` тега `2026.6.99` нет маппинга env на `primarydns`/`secondarydns` (только константы `PbxSettings`). Прямая запись `Environment=primarydns=...` в БД интерфейса не попадёт.
- **Прямой `sqlite3` по `/cf/conf/mikopbx.db` или запуск PHP внутри контейнера:** прямое редактирование БД запрещено политикой проекта (`docs/mikopbx-research.md` §9) и обходит ORM/кэш валидации; PHP запрещён инструкцией и ломается при смене внутренних классов. REST v3 использует штатную модель и события перезагрузки сети.
- **Новый systemd/OpenRC сервис под DNS:** дублирует ожидание готовности и добавляет unit на оба трека; существующий `nida-atc-password-heal.sh` уже стартует при каждой загрузке и уже делает аналогичный `sync_timezone`.
- **`die` установщика при невалидном DNS мастера:** обрывал бы установку на этапе 72 после разметки дисков; безопасный дефолт `9.9.9.9` предсказуем и соответствует дефолту поля.

## Проверка

- Unit (выполнено):
  - `python3 tests/unit/test_quadlet_escape.py` — `normalize_dns`, замена и идемпотентность `write_dns`, отказ от инъекции, сохранение `DNS=` при повторных `write_env_block` (механизм `nida-provision`).
  - `bash tests/unit/test-mikopbx-dns.sh` (автозапускается в `scripts/run-unit.sh`) — Debian/Alpine `configure_target_mikopbx` с 1 и 2 DNS, чтение `NET_DNS`, fallback на `9.9.9.9` при 4 инъекциях/невалидах, реальный `quadlet -dryrun` (`--dns` в `ExecStart`), OpenRC `_dns_args` и полный `start()` с мокнутым `podman` (отдельные argv без инъекции), сквозной `sync_dns` heal-скрипта с мокнутыми `curl`/`podman`/`systemctl` (POST с правильными `primarydns_<id>`/`secondarydns_<id>` и сохранением полей, очистка `secondarydns`, идемпотентность без POST), проверка `check_atc-dns-configured` и post-reboot позиции в тест-агенте.
  - `bash tests/unit/test-doctor-lib.sh` — контракт `check_/desc_/hint_` и наличие `atc-dns-configured` в `mikopbx`-группах обоих треков; `bash tests/unit/test-atc-heal-stop.sh` — прежнее поведение при остановленном контейнере.
- На живой системе / QEMU (отдельная сессия):
  1. В мастере задать, например, `9.9.9.9` или два адреса, установить, дождаться полной загрузки.
  2. `cat /etc/nida/mikopbx-container.conf` → `DNS=` из мастера.
  3. `podman exec mikopbx cat /etc/resolv.conf` → строки `nameserver` с выбранными серверами (и `127.0.0.1` локального dnsmasq), без `1.1.1.1`/`8.8.8.8`/`77.88.8.8`, если они не выбирались в мастере. При желании проверить `server=` в `/etc/dnsmasq.conf` контейнера.
  4. Выполнить `reboot` (и отдельно `systemctl restart mikopbx` / `rc-service mikopbx restart`), снова проверить `podman exec mikopbx cat /etc/resolv.conf` — список не меняется.
  5. `nida-doctor` → `atc-dns-configured` OK; при `NIDA_TEST=1` в serial-логе `PASS atc-dns-configured` после фазы перезагрузки и итоговый `NIDA_TEST_PASS`.

### Как поменять DNS вручную на установленном устройстве

Изменить `DNS=` (через запятую, без пробелов) в `/etc/nida/mikopbx-container.conf`. На Debian также привести строки `DNS=` в `/etc/containers/systemd/mikopbx.container` к тому же списку и выполнить `systemctl daemon-reload && systemctl restart mikopbx` (на Alpine достаточно `rc-service mikopbx restart` — служба пересоздаст контейнер с новыми `--dns`). Через несколько минут после баннера готовности `nida-atc-password-heal.sh` синхронизирует DNS в самой АТС (либо запустить `/opt/nida/nida-atc-password-heal.sh` вручную от root). Изменение `DNS=` в веб-кабинете MikoPBX само по себе перезапишется значением из `mikopbx-container.conf` при следующей загрузке — в модели Nida appliance источник истины конфиг установки/устройства.
