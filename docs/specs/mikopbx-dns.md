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

Два согласованных контура от единого конфига устройства `/etc/nida/mikopbx-container.conf` (`DNS=<IPv4>[,<IPv4>]`, до 2 уникальных адресов — CSV без пробелов, потому что так значение безопасно читается через `sed` и не ломает shell даже при source). Список всегда ограничен **первыми 2 уникальными** валидными IPv4 (дубли удаляются, сохраняя порядок первого вхождения) и одинаково передаётся и Podman, и в `LanInterfaces` MikoPBX.

1. **Podman при создании контейнера получает явные DNS.**
   - Debian: в `[Container]` файла `/etc/containers/systemd/mikopbx.container` строки **`DNS=<ip>`** — по одной на каждый IPv4. Ключ именно `DNS=` в верхнем регистре: проверено на бинаре Quadlet `5.4.2` (`/usr/libexec/podman/quadlet -dryrun` с `QUADLET_UNIT_DIRS`), строки `Dns=` игнорируются, а две строки `DNS=` дают `podman run ... --dns 1.1.1.1 --dns 1.0.0.1 --network host ...`.
   - Запись делает общий модуль `nida_quadlet.write_dns` (вызывается из `configure_target_mikopbx` в `deploy.sh`). Он удаляет прежние `^DNS=` и вставляет новые сразу после `[Container]` — вне маркеров `NIDA-ENV-BEGIN/END`. Поэтому последующие `write_env_block` и `nida-provision` (который вызывает `write_env_block`) строки `DNS=` не затирают. `nida-update` меняет в quadlet только строку `Image=`.
   - Alpine: `mikopbx.openrc` функцией `_dns_args` читает `DNS=` из `/etc/nida/mikopbx-container.conf`, проверяет каждый токен IPv4 (4 октета 0–255, без ведущих нулей), убирает повторы и передаёт в `podman run` не более двух отдельных аргументов `--dns=<ip>`. Если валидных нет — `--dns=9.9.9.9`. `_env_args` и `mikopbx.env` не используются.
2. **Настройки DNS внутри самой MikoPBX синхронизируются штатным REST v3 — после лечения пароля и TZ.**
   - Существующий скрипт `rootfs/nida-atc-password-heal.sh` (`/opt/nida/nida-atc-password-heal.sh` на устройстве, установлен и включён на Debian systemd и Alpine OpenRC) выполняется в фоне на каждой загрузке после баннера готовности и синхронизирует часовой пояс (`sync_timezone`) и пароль веб-админа. В его systemd unit `/etc/systemd/system/nida-atc-password-heal.service` задан `TimeoutStartSec=900`, потому что `Type=oneshot` иначе ограничен дефолтными 90 с systemd, а цикл ожидания баннера в скрипте — до 10 мин. В Alpine OpenRC служба стартует через `start-stop-daemon --background` и 90-секундного systemd-таймаута не имеет (изменение unit там не требуется).
   - Порядок на путях успеха общий через обёртку `sync_timezone_and_dns`: `sync_timezone`, затем `sync_dns` — после того, как пароль проверен (`login_ok`) или успешно вылечен через REST. Ранние выходы при отсутствующем файле пароля или остановленном контейнере `sync_dns` не вызывают (быстрый безопасный `exit 0`). На окончательной ошибке лечения пароля перед `exit 1` при запущенном контейнере дополнительно выполняется одна короткая попытка `sync_dns`, чтобы сеть/DNS работали даже при сломанном пароле. При любой ошибке самой `sync_dns` логируется WARN и код возврата соответствующей ветки не меняется.
   - `sync_dns` берёт до двух уникальных валидных IPv4 из `DNS=` `mikopbx-container.conf` (первый → `primarydns`, второй → `secondarydns`; при одном сервере `secondarydns` очищается) — те же самые адреса, что переданы Podman в `DNS=` / `--dns=`.
   - Делается `curl -fsk --max-time 5` `GET https://127.0.0.1/pbxcore/api/v3/network:getConfig` (localhost-доступ `SecurityType::LOCALHOST`, токен не нужен; `-f` сразу отбрасывает HTTP 4xx/5xx без разбора HTML-страницы ошибки). Если текущие `primarydns`/`secondarydns` internet-интерфейса уже равны желаемым — выход без POST (нет лишнего reload сети).
   - При расхождении `python3` (есть в Debian и Alpine golden) собирает плоский JSON-payload из текущего `getConfig` — сохраняет `internet_interface`, `usenat`/`extipaddr`/`exthostname`, `ipaddr_<id>`/`subnet_<id>`/`dhcp_<id>`/`hostname_<id>`/`domain_<id>`; не передаёт `disabled_<id>` (удаление интерфейса), `staticRoutes` и IPv6-ключи (`fillEthStructure` пропущенные ключи не меняет). Запрос `POST /pbxcore/api/v3/network:saveConfig` с телом из файла (`--data-binary @...`) и `curl -fsk --max-time 5`, успех — `"result": true` в ответе. Максимум **2 попытки**, пауза между ними `sleep 2`; плюс общий мягкий бюджет `deadline = старт + 9 с` (перед GET нужен остаток `> 0` с, перед POST — `> 5` с), поэтому весь вызов `sync_dns` гарантированно укладывается **менее чем в 15 с** (худший предел ~13–14 с вместе с перерасходом последнего `curl --max-time 5`).
   - Сохранение модели `LanInterfaces` запускает штатный `WorkerModelsEvents` → `ReloadNetworkAction` → `DnsConf::resolveConfGenerate(getHostDNS())` и перезапуск dnsmasq (только DNS, без перезапуска DHCP и смены IP). А на следующих загрузках `SystemLoader` сразу читает уже сохранённые DNS из БД `/cf/conf/mikopbx.db`. PHP нашими скриптами и прямой `sqlite3` по файлу БД не используются.
3. **Валидация ввода при установке.**
   - `configure_target_mikopbx` принимает необязательный 5-й параметр `dns` (`install-run.sh` передаёт `${NET_DNS:-9.9.9.9}`; при вызове с 4 аргументами берётся `NET_DNS`, иначе `9.9.9.9` — старые вызовы не ломаются).
   - Нормализация `nida_quadlet.normalize_dns`: разделители пробелы и/или запятые, каждый токен проверяется `ipaddress.IPv4Address` и каноническому виду, затем убираются дубли и берутся первые 2 уникальных (`dict.fromkeys` → `[:2]`). Пустой ввод или любой невалидный/инъекционный токен (перенос строки, `;`, `$`, `999.x`, ведущий ноль, IPv6) → весь список заменяется `9.9.9.9`. Установка на этапе 72 после разметки диска не падает, а чужие строки в unit не попадают. `write_dns` повторно применяет dedup+`[:2]` и валидирует адреса (`ValueError` при невалидном). Итог: `mikopbx-container.conf` никогда не содержит больше 2 уникальных адресов, поэтому `check_atc-dns-configured` (проверяющий все токены `DNS=`) согласован с тем, что реально запишет `DnsConf` MikoPBX из двух полей `LanInterfaces`.

### Сводная таблица (что · значение · файл на устройстве · как проверяется)

| Что | Значение | Файл / место на устройстве | Как проверяется |
|---|---|---|---|
| DNS-конфиг контейнера (единый источник на устройстве) | `DNS=9.9.9.9` по умолчанию или выбранные IPv4 через запятую (`DNS=1.1.1.1,1.0.0.1`), без пробелов | `/etc/nida/mikopbx-container.conf` (рядом с `STOP_TIMEOUT`, `PIDS_LIMIT`) | `grep '^DNS=' /etc/nida/mikopbx-container.conf` |
| Quadlet Debian | `DNS=<ip>` в `[Container]` по строке на сервер (ключ строго `DNS=`), quadlet `0600` | `/etc/containers/systemd/mikopbx.container` | `grep '^DNS=' /etc/containers/systemd/mikopbx.container`; `podman inspect mikopbx` / `--dns` в unit |
| Служба OpenRC Alpine | Отдельные флаги `--dns=<ip>` в `podman run` (1–2 уникальных валидных IPv4, без дублей; fallback `9.9.9.9`) | `/etc/init.d/mikopbx` читает `/etc/nida/mikopbx-container.conf` | `ps -ef` / `podman inspect` после рестарта; unit-тест argv `start()` |
| DNS интерфейса в БД MikoPBX | `LanInterfaces.primarydns` / `secondarydns` internet-интерфейса = тот же список 1–2 уникальных DNS из `DNS=` | БД `/cf/conf/mikopbx.db` внутри volume `/cf` (хостовый путь `/var/spool/mikopbx/cf`) — пишется только через REST | `curl -sk https://127.0.0.1/pbxcore/api/v3/network:getConfig` |
| Таймаут службы heal Debian | `TimeoutStartSec=900` (сек) в `[Service]` | `/etc/systemd/system/nida-atc-password-heal.service` | `systemctl show nida-atc-password-heal.service -p TimeoutStartUSec` |
| `/etc/resolv.conf` контейнера после ребута | Содержит `nameserver <каждый выбранный DNS>`; дополнительно штатно присутствует `nameserver 127.0.0.1` локального dnsmasq MikoPBX, в `dnsmasq.conf` у которого `server=<выбранные DNS>`; встроенных fallback нет | `/etc/resolv.conf` внутри контейнера `mikopbx` и `/etc/dnsmasq.conf` | `podman exec mikopbx cat /etc/resolv.conf`; `nida-doctor` проверка `atc-dns-configured`; `nida-test-agent.sh` `PASS atc-dns-configured` после перезагрузки и баннера готовности |

Тест-агент (`/opt/nida/nida-test-agent.sh`) перед запуском `nida-doctor` ждёт до 900 с завершения `nida-atc-password-heal` (предел `TimeoutStartSec` службы) и затем до 120 с, пока пройдёт `atc-dns-configured`. Иначе на первой загрузке doctor успевал проверить DNS раньше синхронизации и давал FAIL. На Debian heal считается работающим, пока `ActiveState=activating`; на Alpine — пока жив процесс из `/run/nida-atc-password-heal.pid`. Сама проверка в doctor не менялась. Unit-тест: `tests/unit/test-agent-doctor.sh`.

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
  - `bash tests/unit/test-mikopbx-dns.sh` (автозапускается в `scripts/run-unit.sh`) — Debian/Alpine `configure_target_mikopbx` с 1, 2, 3+ и дублирующимися DNS, чтение `NET_DNS`, fallback на `9.9.9.9` при инъекциях, реальный `quadlet -dryrun` (`--dns` в `ExecStart`), OpenRC `_dns_args` (cap 2 + dedup) и полный `start()` с мокнутым `podman`, сквозной `sync_dns` (POST с правильными полями, очистка `secondarydns`, идемпотентность без POST, запуск ПОСЛЕ password login/heal на успехе и после heal-попыток на `exit 1`, время на HTTP-ошибке ~2–3 с вместо 20+ с, `sleep` ≤ 2 с, лимит `--max-time 5` и 2 попытки, наличие `TimeoutStartSec=900`), проверка `check_atc-dns-configured` и позиции в тест-агенте после post-reboot баннера. Тесты этих замечаний сначала прогонялись на старом коде и падали (TDD red), после исправлений проходят (green).
  - `bash tests/unit/test-doctor-lib.sh` — контракт `check_/desc_/hint_` и наличие `atc-dns-configured` в `mikopbx`-группах обоих треков; `bash tests/unit/test-atc-heal-stop.sh` — прежнее поведение при остановленном контейнере.
- На живой системе / QEMU (отдельная сессия):
  1. В мастере задать, например, `9.9.9.9` или два адреса, установить, дождаться полной загрузки.
  2. `cat /etc/nida/mikopbx-container.conf` → `DNS=` из мастера.
  3. `podman exec mikopbx cat /etc/resolv.conf` → строки `nameserver` с выбранными серверами (и `127.0.0.1` локального dnsmasq), без `1.1.1.1`/`8.8.8.8`/`77.88.8.8`, если они не выбирались в мастере. При желании проверить `server=` в `/etc/dnsmasq.conf` контейнера.
  4. Выполнить `reboot` (и отдельно `systemctl restart mikopbx` / `rc-service mikopbx restart`), снова проверить `podman exec mikopbx cat /etc/resolv.conf` — список не меняется.
  5. `nida-doctor` → `atc-dns-configured` OK; при `NIDA_TEST=1` в serial-логе `PASS atc-dns-configured` после фазы перезагрузки и итоговый `NIDA_TEST_PASS`.

### Как поменять DNS вручную на установленном устройстве

Изменить `DNS=` (1–2 уникальных IPv4 через запятую, без пробелов) в `/etc/nida/mikopbx-container.conf`. На Debian также привести строки `DNS=` в `/etc/containers/systemd/mikopbx.container` к тому же списку и выполнить `systemctl daemon-reload && systemctl restart mikopbx` (на Alpine достаточно `rc-service mikopbx restart` — служба пересоздаст контейнер с новыми `--dns`). Через несколько минут после баннера готовности `nida-atc-password-heal.sh` синхронизирует DNS в самой АТС (либо запустить `/opt/nida/nida-atc-password-heal.sh` вручную от root). Изменение `DNS=` в веб-кабинете MikoPBX само по себе перезапишется значением из `mikopbx-container.conf` при следующей загрузке — в модели Nida appliance источник истины конфиг установки/устройства.
