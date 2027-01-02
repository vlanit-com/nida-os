# Nida OS

Собственный установочный ISO для автоматического развёртывания MikoPBX
на физических x86-64 устройствах: Debian 13 (trixie) Minimal + Podman +
MikoPBX в контейнере + Btrfs со снапшотами + преднастроенный WireGuard.
Установка полностью автономна (интернет на целевом устройстве не требуется).

Это самостоятельный продукт: Nida Portal и его зависимости в состав не входят.

**Документация:** пользовательская и полевая — в [Wiki проекта](https://github.com/vlanit-com/nida-os/wiki)
(быстрый старт, FAQ, runbooks, совместимое железо, release notes); техническая — в `docs/` репозитория.

**Автор и мейнтейнер:** Максим Пуганов (MaksimPuganov).
**Лицензия:** Apache-2.0 (см. LICENSE).

## Возможности 1.2

- **OTA-обновления**: `nida-update` / `nida-update --gui` — подписанные GPG пакеты (USB или
  `--online`), снапшот перед применением, health-check MikoPBX;
  `nida-rollback` — откат системы из Btrfs-снапшота с перезагрузкой.
- **Безопасность**: unattended-upgrades (security-источники с 1.2.3),
  запрет root по SSH, host fail2ban (journald), контроль стандартного
  пароля веб-админа, quadlet с правами 0600, firewall default-deny (1.2.4).
- **Бэкап**: `nida-backup` — tar (`/cf` + `/storage` + `/etc`) на USB.
- **WireGuard VPN**: своя пара ключей при установке, wg0 с автозапуском,
  форвардинг, публичный ключ показывается на экране завершения.
- **Брендинг ОС**: фон и цвета GRUB (логотип), Plymouth-заставка
  (логотип по центру, 1.4.1+ — `docs/branding.md`), os-release,
  консольные баннеры, шрифт консоли с кириллицей.

- **Актуальные пакеты при сборке**: golden/live bootstrap `mmdebstrap`
  сразу видит `trixie` + `trixie-updates` + `trixie-security`
  (`scripts/10-golden-rootfs.sh`, `scripts/20-live-rootfs.sh`). Pin сьюта
  `trixie`. Отдельный upgrade-проход после bootstrap не выполняется.
  В образ всегда попадает последнее ядро (`linux-image-amd64` == Candidate),
  старые ядра вычищаются. Guard в сборке: несовпадение версии ядра =
  ошибка шага. На устройстве источники:
  `/etc/apt/sources.list.d/debian.list`. Проверка: лог сборки
  `kernel installed=... candidate=...`, `nida-doctor` (apt security).

## Системные настройки по умолчанию (1.2.4)

**Диски (LVM под Btrfs, эпик #36/#37).** Разметка каждого диска: ESP 1 ГиБ
+ PV (остаток); VG `vg0`, LV `root` (25 % usable-диска: диск − ESP −
запас 128 МиБ, ключ `installer.system_size_pct` в `config/build.yaml`)
и `data` (остаток, минимум 8 ГиБ); Btrfs с subvolumes поверх LV. Один
диск — `linear`; два диска — зеркало RAID1 (`lvcreate --type raid1`, ESP
на обоих, fallback `BOOTX64.EFI` на обоих; хук local-block принудительно
активирует vg0 деградированно в initramfs). Спека:
`docs/specs/mirror-two-disk.md`, ADR-0004. Проверки: `nida-doctor`
(`lvm-layout`, `lvm-mirror-health`).

**Установщик (1.4.8).** Primary — HTML + `netsurf-fb` (локальный HTTP);
реестр экранов `installer/screens.yaml`, брендинг
`installer/branding/<profile>/` (`NIDA_BRANDING`). Fallback — Cursive
TUI (`nida-tui`), затем `dialog` в фирменной теме
(`installer/dialogrc`). Общий бэкенд этапов и autoinstall YAML. Kernel
cmdline: `nida.ui=gui|tui|dialog`. Первый экран — язык, дефолт English
(`en`); Русский доступен. Выбор пишется в `install-config.json` (`lang`),
на устройстве `/etc/nida/lang` и `/etc/default/locale`
(`en_US.UTF-8` или `ru_RU.UTF-8`). Нет выбора — English. Live Debian
locale: `en_US.UTF-8` (`scripts/20-live-rootfs.sh`). Alpine live
UI — dialog, locale `C.UTF-8`; язык мастера тот же выбор. На Alpine
цель дополнительно получает `/etc/profile.d/nida-lang.sh`. Предвыбор:
`nida.lang=en|ru`. Проверка: первый экран мастера, `cat /etc/nida/lang`.
Спеки:
`docs/specs/gui-installer.md`, `docs/specs/installer-lang.md`,
`docs/specs/field-wizard-network-96.md`, галерея
`docs/gui-installer.md`,
`docs/specs/1.3.2-installer-ui.md`, `docs/specs/1.3.3-installer-theme.md`.

**Сеть мастера и TUI (issue #96).** Статический IPv4-адрес задаётся только
с префиксом CIDR (`10.0.0.10/24`, префикс 0–32; при шлюзе 1–32); шлюз — IPv4
в подсети адреса, DNS — IPv4 через пробел. Проверка на шаге сети и в
preflight до применения live-сети и разметки диска (включая autoinstall).
На Alpine `netmask` вычисляется из префикса. Сводка подтверждения показывает
интерфейс, режим, адрес с префиксом (или DHCP), шлюз и DNS. В Cursive TUI
Enter в списках выбирает/переходит дальше (на формах — к следующему полю),
под экранами есть подсказка клавиш, у On/Off на шаге системы есть подпись
`SSH:`. Экран завершения при непропущенном портале сообщает, что после
перезагрузки код подключения появится автоматически на экране и консоли.
Спека: `docs/specs/field-wizard-network-96.md`.

**Клиент портала.** Debian ISO ставит glibc `/opt/nida/nida-onboard`.
Alpine ISO ставит musl-бинарь по тому же пути и ссылку
`/usr/local/sbin/nida-onboard`. После установки команда `sudo nida-onboard`.
Экран «Портал» по умолчанию пропускает enrol и пишет
`/etc/nida/onboard/skipped`. Адрес портала на устройстве:
`/etc/nida/onboard/portal-url`, дефолт `https://portal.nida.ae/`
(`installer/portal-url.default`). Поле мастера можно заменить. MAC
для enrol клиент снимает с карты маршрута по умолчанию; при нескольких
поднятых картах в терминале спрашивает выбор. Рабочий enrol:
`sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX`.
NAME копируют с экрана портала вместе с кодом. Проверка:
`sudo nida-onboard mac`, `cat /etc/nida/onboard/portal-url`. Спека:
`docs/specs/gui-installer.md`, шаги: `docs/onboard.md`,
English: `docs/onboard.en.md`.

**Лицензии Debian (slim).** Что: тексты copyright пакетов. Значение:
копия до удаления doc. Файл на устройстве:
`/usr/share/licenses/nida/debian/<pkg>/copyright`. `/usr/share/doc` и
`/usr/share/man` на образе нет. Проверка:
`test -f /usr/share/licenses/nida/debian/bash/copyright`. Спека:
`docs/specs/license-compliance.md`, `docs/specs/iso-size-slim.md`.

**Сеть (nftables, ADR-0003).** Политика `input: default drop`; открыто только
необходимое (файл `/etc/nftables.conf` на устройстве):

| Направление | Порты | Назначение |
|---|---|---|
| tcp | 22 | SSH устройства (root отключён, fail2ban) |
| udp | 51820 | WireGuard |
| tcp | 80, 443 | веб-интерфейс MikoPBX |
| tcp | 5060, 5061 | SIP / SIP-TLS |
| udp | 5060, 10000–10800 | SIP / RTP |

Ограничение управления подсетями админа: заменить `accept` на
`ip saddr { 10.x.0.0/16 } accept` для tcp/22 и udp/51820 в `/etc/nftables.conf`.
Форвардинг разрешён только для WireGuard (road-warrior доступ к АТС).

**API АТС с loopback — только root.** Что: локальный non-root не ходит
на TCP 80/443 через `lo` (localhost bypass MikoPBX без токена). Значение:
chain `output`, `oifname "lo" meta skuid != 0 tcp dport { 80, 443 } drop`.
Файл на устройстве: `/etc/nftables.conf`. Проверка:
`nft list chain inet filter output`; от пользователя не-root
`curl -sk https://127.0.0.1/pbxcore/api/v3/extensions` без токена не
даёт 200, от root — 200. Спека: `docs/specs/1.2.8-field-fixes-r2.md`.

**Периодическая диагностика `nida-doctor` (issue #87).** На установленной
системе `nida-doctor --json` запускается каждые 5 минут: Debian —
`nida-doctor-scheduled.timer` (`OnUnitActiveSec=5min`), Alpine — busybox
`crond` (`/etc/crontabs/root`). Последний результат с временем проверки —
`/var/lib/nida/doctor-last.json` (`checked_at`, `status`, `exit_code`,
`checks`; режим `0644`). Новые `FAIL`/`WARN` и их возврат в `OK` пишутся в
журнал (`logger -t nida-doctor` + stdout) по одному разу. На live-установщике
не запускается. Проверка: `cat /var/lib/nida/doctor-last.json`,
`journalctl -t nida-doctor`. На Debian `/usr/local/sbin/nida-doctor-scheduled` —
бинарник на Rust из `rust/nida-doctor` (таймаут 180 с, проверка тест-агента
`nida-doctor-scheduled-rust`). Спека: `docs/specs/doctor-scheduled.md`.

**SSH и вход.** Host-ключи генерируются drop-in'ом `ssh.service.d/00-keygen.conf`
(`ssh-keygen -A` до старта sshd; с 1.2.9 — ssh.service стартует без падений,
firstboot-логика осталась идемпотентной подстраховкой). root по SSH запрещён,
`MaxAuthTries 5`. Консоль — программа `login`, пароль локального администратора
из мастера. Баннер `/etc/issue`: wordmark ANSI green; `/etc/issue.net`: truecolor.
Debian шрифт консоли `CyrSlav-DejaVu30x16`. Alpine: `UniCyr_8x16.psf.gz`, служба
`consolefont`, GRUB `fbcon=nodefer`. Alpine sudo: `/etc/sudoers.d/wheel`.
Спека: `docs/specs/console-login-brand.md`.

**Alpine-трек заморожен** до выбора базовой ОС (#133). По тегу Alpine ISO
не собирается, новые функции делаются для Debian. Подробности:
`docs/specs/alpine-dual-track.md`.

**Alpine pin.** Образ dual-track ISO: `alpine:3.25`
(`/etc/alpine-release` на golden 3.25.1). Файлы:
`scripts/alpine/10-golden-rootfs.sh`, `20-live-rootfs.sh`,
`30-initramfs.sh`. Проверка: `make iso-alpine`, `build/facts.json`,
`docs/specs/alpine-3.25-iso.md`.

**TPM 2.0.** Установщик на экране оборудования и в сводке подтверждения
показывает пригодность; на цель пишет `/etc/nida/tpm.json`
(`present`, `version`, `device`, `usable`, `reason`).
Нет TPM 2.0 или есть только TPM 1.2: `usable=false`, установка идёт дальше.
В Debian golden/live стоят `tpm2-tools` и `tpm-udev`; в Alpine golden
`tpm2-tools`. Проверка: `nida-probe hardware`, `nida-doctor` (`tpm2-tools`,
`tpm-status`). Спека: `docs/specs/tpm2-runtime.md`.

**Зонд оборудования.** `nida-probe` написан на Rust (`rust/nida-probe`,
сборка `scripts/build-rust.sh`). В live он лежит в
`/opt/nida/installer/bin/nida-probe`, на системе в `/opt/nida/bin/nida-probe`;
`/opt/nida/lib/hardware.sh` вызывает его. Проверка: тест-агент `nida-probe`.
Для `make unit` нужны `rustfmt` и `clippy`. Спека: `docs/specs/rust-nida-probe.md`.

**Проверка настроек установки.** Общие правила для GUI, dialog и
autoinstall собраны в `nida-validate` (`rust/nida-validate`). В live он
лежит в `/opt/nida/installer/bin/nida-validate`, сведения о машине
собирает `lib/validate.sh`. Data-раздел от 8 ГиБ. Проверка:
`tests/unit/test-validate.sh`. Спека: `docs/specs/rust-nida-validate.md`.

**Сервер GUI установщика.** `nida-gui` (`rust/nida-gui`) лежит в live в
`/opt/nida/installer/bin/nida-gui` и слушает только `127.0.0.1:8765`.
`/run/nida/install-config.json` создаётся с правами `0600`. Проверка:
`tests/unit/test-gui-server.sh`. Спека: `docs/specs/rust-nida-gui.md`.

**Владение файлами (1.2.9).** Вся система — root:root (guard сборки:
файлы uid/gid ≥ 1000 обрывают сборку; сборка только в build-контейнере,
`make iso`). sudo: root-owned + setuid, с паролем администратора. Debian: группа `sudo`.
Alpine: группа `wheel` и `/etc/sudoers.d/wheel`.

**Контейнер АТС (quadlet).** Секция `[Container]`: `PidsLimit` и
`StopTimeout` задаются установщиком из `/etc/nida/mikopbx-container.conf`
(по умолчанию 8192 и 120 с; issue #16 — раньше контейнер убивался через
10 с, лимит был жёстко 4096), env-параметры Nida (в т.ч.
`WEB_ADMIN_PASSWORD`) — блок `NIDA-ENV` строго в `[Container]` (Quadlet
передаёт `Environment=` в контейнер только оттуда; кавычкование значений
с пробелами). Файл quadlet: 0600.

**Пин образа АТС (Debian).** Ожидаемый образ хранится в
`/etc/nida/mikopbx-image-pin`: при сборке вычисляется из `mikopbx.image`
(`config/build.yaml`) и подставляется в `Image=` quadlet. Его читает
`nida-firstboot`, `nida-update` заменяет новым. Проверка: `nida-doctor`
(`mikopbx-image-pin`). Спека: `docs/specs/mikopbx-pin.md`.

**Версия ОС.** `distro.version` из `config/build.yaml` сборка записывает в
`/etc/os-release` (`VERSION_ID`) и `/etc/motd`. Проверка: тест-агент
`build-versions-rendered`.

**DNS контейнера АТС (issue #94).** Что: серверы имён АТС берутся из
`network.dns` мастера (дефолт `9.9.9.9`), невалидный/инъекционный ввод
заменяется дефолтом `9.9.9.9`. Из списка берутся не более 2 уникальных IPv4
(первые 1–2 без дублей — ограничение слотов `LanInterfaces` MikoPBX). На
устройстве хранятся в `/etc/nida/mikopbx-container.conf` (`DNS=` через
запятую). Контейнер создаётся с теми же строками `DNS=<ip>` в `[Container]`
quadlet (Debian) или `--dns=` в `podman run` OpenRC `mikopbx` (Alpine).
Дополнительно загрузочный `nida-atc-password-heal.sh` (после проверки/лечения
пароля и синхронизации TZ; причину неудачного входа пишет в журнал без секретов; таймаут unit `TimeoutStartSec=900`) идемпотентно
записывает этот же список в `LanInterfaces.primarydns`/`secondarydns`
MikoPBX через REST v3 — иначе
MikoPBX при каждом старте пересоздаёт `/etc/resolv.conf` со встроенным
списком `1.1.1.1`, `8.8.8.8`, `77.88.8.8` (штатно там также стоит
`nameserver 127.0.0.1` его локального dnsmasq, который форвардит на эти
серверы). Проверка: `podman exec mikopbx cat /etc/resolv.conf` до и после
ребута, `nida-doctor` (`atc-dns-configured`). Спека:
`docs/specs/mikopbx-dns.md`.

**Журналы.** systemd-journald: `Storage=persistent`, `/var/log/journal`
(subvolume `@var_log`), лимит `SystemMaxUse=200M` — журналы переживают перезагрузку.
Журналы OTA/бэкапа: `/var/log/nida-update.log`, `/var/log/nida-backup.log`.
Пароль веб-админа АТС в журнал не пишется. Проверка:
`atc-password-not-in-journal`. Спека: `docs/specs/atc-db-permissions.md`.

**Данные АТС.** Каталоги `/var/spool/mikopbx`, `cf`, `storage` — режим
`0700`, владелец — `www` контейнера (uid/gid 1011:1011, он же в quadlet
`ID_WWW_USER/GROUP`). База `mikopbx.db*` без битов group/other; владелец
и права остальных файлов не меняются. Права базы закрываются заново после
каждого запуска контейнера, включая restart (`nida-atc-password-heal`). stdout контейнера пишется драйвером
`k8s-file` в `ctr.log` внутри root-only хранилища Podman (лимит 10 МБ), а не
в journald — баннер MikoPBX печатает `CloudInstanceId` открытым текстом.
Проверки: `atc-db-not-public`, `atc-password-not-in-journal`.
Спека: `docs/specs/atc-db-permissions.md`.

**Архив поддержки.** `sudo nida-debug` пишет `.tar.gz` в `/var/tmp`
и печатает путь. В архиве нет паролей, приватных ключей WG, токенов и
sealed-блобов. В облако не отправляется. Проверка: `nida-debug-no-secrets`.
Спека: `docs/specs/nida-debug.md`.

**Контейнер АТС (quadlet).** `PidsLimit=4096`, `TimeoutStopSec=120`,
`Restart=always`; сеть host + `NET_ADMIN`; конфигурационный файл — права `0600`
(пароль веб-админа). `MemoryMax` осознанно не задан (риск для длинных звонков).

**Кнопка питания (logind).** Короткое нажатие — игнор; длинное (>5 с) —
штатное выключение. Случайное нажатие не роняет телефонию.

**Время.** `systemd-timesyncd` (FallbackNTP: debian pool), часовой пояс —
из мастера установки (`/etc/timezone`).

## Трекер задач

Плановая работа ведётся в [GitHub Issues](https://github.com/vlanit-com/nida-os/issues):
майлстоун **1.2.9** — тестовая инфраструктура Т10–Т17 + nida-doctor.
Метки: `test` (автотесты), `planned` (спека готова), `upstream`
(зависит от MikoPBX), `field` (полевой фидбек), `security`.

## Плановые доработки

- **Тестирование Т10, Т12–Т17** — дорожная карта: power-cut, веб-QA
  MikoPBX, WireGuard e2e, apt-security, TUI sendkey, SIP-стресс, soak.
  **Т11 (performance baseline) — сделано:** метрики Т2 в
  `docs/testing.md`, `scripts/perf-baseline.sh`.
  Спека: `docs/specs/testing-roadmap-t10-t17.md`.
- **Полевой первый бокс (#42)** — чеклист `docs/specs/field-first-box.md`.
- **GUI-установщик (#12)** — HTML + netsurf-fb, fallback Cursive; ветка
  `feature/gui-installer`. Полевой спайк fb на ≥2 моделях до GA.

## Диагностика на устройстве

**`nida-doctor`** (с 1.2.8) — сводный контроль здоровья установленной ОС:

```bash
nida-doctor              # полный отчёт (OK/FAIL/WARN/SKIP)
nida-doctor --quiet      # 0 = нет FAIL (WARN допустим, напр. degraded mirror)
nida-doctor --fix-hints  # под FAIL/WARN — команда исправления
nida-doctor --json       # машиночитаемый вывод
nida-doctor --gui        # HTML + framebuffer на консоли (#56)
# или: nida-doctor-gui
```

На Debian `/usr/local/sbin/nida-doctor` — бинарник на Rust
(`rust/nida-doctor`, сборка `scripts/build-rust.sh`). Тест-агент вызывает
те же проверки через адаптер `/opt/nida/lib/checks.sh`. Проверка:
тест-агент `nida-doctor-rust`. Спека: `docs/specs/rust-nida-doctor.md`.
Язык `desc`/`hint` и итога: `/etc/nida/lang` (`en` → English,
`ru` → Русский), переопределение — `NIDA_DOCTOR_LANG=en|ru`.
Спека языка и SIGPIPE-фикса: `docs/specs/field-wizard-network-96.md`.
Руководство + скрины: [`docs/doctor-gui.md`](docs/doctor-gui.md),  
OTA GUI: [`docs/update-gui.md`](docs/update-gui.md),  
после установки: [`docs/installation.md`](docs/installation.md) §5.  
Спеки: `docs/specs/1.2.8-nida-doctor.md`, `docs/specs/nida-doctor-gui.md`,
`docs/specs/nida-update-gui.md`.

## Требования к сборочной машине

- Debian 13 (trixie) amd64 (проверено), или иной Linux с Docker.
- Docker с доступом пользователя (сборка выполняется в привилегированном
  build-контейнере `scripts/Dockerfile.build`; root на сборочной машине
  не требуется).
  **Docker — только инструмент сборочной машины. В самом продукте
  (Nida OS) Docker отсутствует: контейнерный рантайм — Podman
  (rootful, systemd Quadlet).** Rootless Podman как build-рантайм на
  сборочной машине не используется: в ряде окружений блокируется
  (newuidmap EPERM), rootful требует sudo.
- RAM ≥ 8 ГБ, диск ≥ 30 ГБ свободно (ISO ~1.3 ГБ + сборочные каталоги).
- KVM для тестов (для скорости; без KVM тесты работают в эмуляции — медленно).

## Команды

```bash
# подготовка payload (один раз, нужен docker)
bash scripts/pull-mikopbx.sh

# сборка ISO
make iso            # == bash scripts/build.sh в build-контейнере

# тесты в QEMU/KVM (нужны: ovmf — apt-get download ovmf + dpkg -x; python3-pil — скриншоты)
bash scripts/test-qemu.sh all        # все сценарии
bash scripts/test-qemu.sh install    # только установка/загрузка/MikoPBX

# подпись контрольных сумм релиза (GPG, ключ релиза)
bash scripts/sign-release.sh   # dist/*.iso.sha256 -> .asc

# релиз через CI: git tag vX.Y.Z && git push origin vX.Y.Z
# workflow build-iso собирает ISO из исходников тега и публикует релиз
# с подписанными контрольными суммами (идея #11, см. ниже «Правило релизов»)

# запись на USB (требует root, ДЕСТРУКТИВНО)
sudo bash scripts/write-usb.sh dist/Nida-OS-X.Y.Z-amd64.iso /dev/sdX
# другие способы (dd, GNOME Disks, KDE ISO Image Writer, Rufus, balenaEtcher,
# macOS dd, Ventoy) — docs/installation.md, раздел «Создание загрузочной флэшки»

make clean          # очистка build/{rootfs,live,iso-staging}, dist
make clean-old      # после проверки: ISO прошлых версий, текущую оставить
```

## Артефакты

| Путь | Назначение |
|---|---|
| `dist/Nida-OS-X.Y.Z-amd64.iso` | итоговый загрузочный ISO (UEFI) |
| `dist/Nida-OS-X.Y.Z-amd64.iso.sha256` | контрольная сумма |
| `build/payload/mikopbx-*.tar.zst` | экспортированный образ MikoPBX (+sha256) |
| `build/payload/golden.tar.zst` | Golden Image устанавливаемой системы |
| `build/logs/` | журналы шагов сборки |

## Состав ISO

- `live/` — ядро Debian, initramfs со скриптом `nida-init` (монтирует ISO
  по метке `NIDA_OS`, squashfs rootfs + overlayfs) и rootfs Live-среды.
- `payload/` — Golden Image (tar.zst), образ MikoPBX (tar.zst), манифест
  версий, контрольные суммы, дефолты установщика.
- `boot/grub/` — GRUB UEFI (`grub.cfg`, `efi.img`).

## Важно

- Установка только UEFI (Legacy BIOS — не в v1, архитектура это допускает).
- Установщик и его автономный режим описаны в `docs/installation.md`.
- Исследование MikoPBX: `docs/mikopbx-research.md`.
- Результаты тестов: `docs/testing.md`.

## Правило релизов (CI)

1. На pull request и push в `master` CI `pr-check` гоняет `make unit` и линтеры
   (`scripts/lint.py`).
   Merge — после зелёного `pr-check`. ISO на PR не собирается.
2. Тег и файлы релиза после публикации не меняются. Версия релиза
   задаётся только в `config/build.yaml` (`distro.version`).
3. Каждый релиз собирает CI из запушенных исходников: `git tag vX.Y.Z &&
   git push origin vX.Y.Z` запускает `build-iso` (Debian ISO, `--verify-tag`).
   `build-iso-alpine` на время заморозки запускается только вручную.
   Ручной запуск — `workflow_dispatch`. До публикации `build-iso` проверяет ISO в QEMU
   (`install`, `ota`). Каждую ночь `nightly-iso` собирает `master` и
   проверяет установку (`docs/specs/ci-qemu.md`).
4. Контрольные суммы ISO подписаны GPG-ключом релиза (публичный ключ —
   `rootfs/etc-nida-release.pub`, приватный — GitHub Secret
   `RELEASE_GPG_PRIVATE_KEY`). Проверка перед записью на USB:

   ```bash
   gpg --no-default-keyring --keyring rootfs/etc-nida-release.pub \
       --verify dist/Nida-OS-X.Y.Z-amd64.iso.sha256.asc
   sha256sum -c dist/Nida-OS-X.Y.Z-amd64.iso.sha256
   ```

   Спека пайплайна: `docs/specs/1.2.9-ci-release.md`.
