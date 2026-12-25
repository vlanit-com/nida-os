# Установка Nida OS

## 1. Создание загрузочной флэшки

Ниже — несколько способов записать ISO на USB-накопитель (8+ ГБ).
Все способы равнозначны; выберите удобный. **Внимание: все данные
на флэшке будут удалены.**

### Способ 1. Linux: скрипт write-usb.sh (рекомендуемый)

Самый безопасный способ: скрипт показывает модель и размер диска,
проверяет смонтированные разделы и требует явного подтверждения.

```bash
sudo bash scripts/write-usb.sh dist/Nida-OS-1.4.11-amd64.iso /dev/sdX
```

(`/dev/sdX` — ваша флэшка, например `/dev/sdb`; точное имя смотрите
в выводе `lsblk -o NAME,SIZE,MODEL,TRAN`.)

Эквивалент вручную:

```bash
sudo dd if=Nida-OS-1.4.11-amd64.iso of=/dev/sdX bs=4M status=progress oflag=sync
sync
```

### Способ 2. Linux: графические утилиты (без терминала)

- **GNOME Disks (Диски)** — Ubuntu/Fedora/Debian с GNOME:
  выбрать флэшку → меню ⋮ → «Восстановить образ диска» → выбрать ISO.
- **KDE ISO Image Writer** — в KDE: «Запись образа» → выбрать ISO и флэшку.
- **balenaEtcher** — кроссплатформенная (Linux/Windows/macOS):
  скачать с https://etcher.balena.io → «Flash from file» → выбрать ISO и
  накопитель → Flash.

### Способ 3. Windows: Rufus или balenaEtcher

- **Rufus** (https://rufus.ie): выбрать ISO → в диалоге режима записи
  выбрать **«DD-образ»** (важно: не «ISO-образ») → «Старт».
- **balenaEtcher**: как в способе 2.

### Способ 4. macOS: dd или balenaEtcher

```bash
# узнать идентификатор флэшки, например disk4
diskutil list
diskutil unmountDisk /dev/disk4
sudo dd if=Nida-OS-1.4.11-amd64.iso of=/dev/rdisk4 bs=4m
diskutil eject /dev/disk4
```

### Способ 5 (опционально). Ventoy

Если флэшка уже подготовлена [Ventoy](https://ventoy.net), достаточно
скопировать ISO обычным копированием в корень флэшки. Загрузка
выполняется через меню Ventoy (выбрать ISO → UEFI).

### Проверка записи

Контрольные суммы релиза подписаны GPG-ключом релиза (CI, с 1.2.9).
Проверяйте подпись перед записью — так вы убеждаетесь, что ISO пришёл
неизменённым от сборки:

```bash
# 1) подпись контрольной суммы (публичный ключ — в репозитории, rootfs/etc-nida-release.pub)
gpg --no-default-keyring --keyring rootfs/etc-nida-release.pub \
    --verify dist/Nida-OS-1.4.11-amd64.iso.sha256.asc
# ожидается: «Действительная подпись Nida OS Release»

# 2) целостность образа
sha256sum -c dist/Nida-OS-1.4.11-amd64.iso.sha256   # сверить образ до записи
# после записи — сравнить первые блоки (Linux):
sudo head -c 1G /dev/sdX | sha256sum   # должно совпасть с началом образа
```

## 2. Загрузка устройства

1. Вставьте USB, включите устройство, войдите в меню загрузки (F11/F12/Boot Menu).
2. Выберите UEFI-загрузку с USB. Требуется UEFI (Legacy BIOS не поддерживается).
3. В меню GRUB первый пункт — `Install Nida OS … (UEFI)` (English).
   Русский: `Установить Nida OS … (UEFI, Русский)`.

Live-среда загрузится и запустит Nida Installer. **Primary** —
графический HTML-мастер (`netsurf-fb` на framebuffer). **Запасные:**
Cursive TUI (`nida-tui`), затем `dialog` (если нет бинаря TUI или GUI
не удержался). Параметр GRUB `nida.ui=gui|tui|dialog` только
принудительно переключает UI; без него всегда пробуется HTML.
Alpine ISO live запускает тот же установщик в `dialog`
(`nida.ui=dialog`); HTML на Alpine нет. Первый экран мастера —
язык: English выбран по умолчанию, Русский можно выбрать.
`nida.lang=en|ru` только задаёт предвыбор. Дальше установка и
первичная настройка идут на выбранном языке.

Галерея экранов: [`docs/gui-installer.md`](gui-installer.md).
Alpine dialog: [`docs/alpine-installer.md`](alpine-installer.md).

## 3. Мастер установки

Экраны задаются реестром `installer/screens.yaml` (порядок / `enabled`);
GUI и TUI — одни шаги, бэкенд общий. Галерея:
[`docs/gui-installer.md`](gui-installer.md).

1. **Язык** — English (по умолчанию) или Русский. Дальше мастер и
   первичная настройка идут на выбранном языке.
2. **Оборудование** — CPU, ОЗУ, накопители, сеть, UEFI. Без UEFI —
   дальше нельзя.
3. **Диск** — целевой накопитель (USB исключён); схема ESP / System /
   Data. При втором диске — один диск или **зеркало RAID1**.
4. **Сеть** — интерфейс, DHCP или static.
5. **Система** — hostname, админ (пароль ≥ 8), SSH, TZ, имя/пароль
   веб-АТС (пустой → автоген).
6. **WireGuard** — включить после установки или нет; адрес wg0 и порт
   (при «нет» не применяются).
7. **Портал** — пропустить настройку клиента (по умолчанию) или
   оставить enrol на первую загрузку. Клиент уже в образе Debian ISO.
   Адрес Nida Portal `https://portal.nida.ae/` подставлен, его можно заменить.
8. **Подтверждение** — сводка (в т.ч. TPM 2.0, WG и портал) перед стиранием диска.
9. **Установка** — прогресс % / статус / ETA; журнал
   `/var/log/nida-install.log`.
10. **Завершение** — IP, URL веб, пароль АТС / WG pubkey при наличии,
   reboot.

Минимум диска: Data-LV ≥ 8 GiB при `installer.system_size_pct` (по
умолчанию 25 % usable). Для продакшена ориентир ≥ 50 GiB. Меньше
минимума — отказ с пояснением до деструктивных этапов.

## Часовой пояс

Мастер (экран «Система», с 1.2.9) спрашивает IANA-часовой пояс
(по умолчанию `Asia/Dubai`). Установщик пишет `/etc/timezone` и
`/etc/localtime`, в контейнер АТС — `TZ` + `PBX_TIMEZONE` (DockerCloud
применяет `PBXTimezone` при каждом старте). Синхронизация —
systemd-timesyncd. Через autoinstall.yaml: ключ `timezone`
(например `Asia/Dubai`).

## Клиент портала (ISO)

Debian ISO кладёт glibc `/opt/nida/nida-onboard` и systemd-службы
bootstrap/day-2. Alpine ISO кладёт musl-бинарь по тому же пути и
OpenRC-службы `nida-onboard-bootstrap` и `nida-onboard-day2`.
После установки команда: `sudo nida-onboard`. Экран «Портал» по
умолчанию пишет skip-маркер `/etc/nida/onboard/skipped`, чтобы QEMU
и автоустановка не ждали код. Позже: `sudo nida-onboard unskip`,
затем `sudo nida-onboard mac` и
`sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX`. NAME копируют
с экрана портала вместе с кодом: это то же имя, которое уже выбрал
портал, новое имя не задают. Если `--box-name` не указан и команда
идёт в терминале, клиент спрашивает имя с экрана Nida Portal. Без
терминала `--box-name` обязателен. MAC клиент снимает сам; если
поднятых карт несколько, в терминале будет выбор. Адрес портала
пишется в `/etc/nida/onboard/portal-url` (дефолт
`https://portal.nida.ae/`, пустой `portal.url` тоже даёт дефолт).
Autoinstall без секции `portal` тоже пропускает. `portal.skip: no`
оставляет enrol на первую загрузку.
Пошагово, со скринами: [`docs/onboard.md`](onboard.md).
English: [`onboard.en.md`](onboard.en.md).

## WireGuard VPN (преднастройка при установке)

Если WireGuard включён в мастере (экран «WireGuard»), установщик:

- генерирует уникальную пару ключей устройства (`wg genkey`);
- создаёт `/etc/wireguard/wg0.conf` (адрес, например `10.66.66.1/24`,
  порт 51820, права 600);
- включает `wg-quick@wg0.service` (автозапуск при загрузке);
- включает форвардинг IPv4/IPv6 (`/etc/sysctl.d/99-nida-wireguard.conf`);
- показывает **публичный ключ устройства** на экране завершения — его нужно
  добавить на пир.

Пиры добавляются вручную в `/etc/wireguard/wg0.conf` (шаблон в файле) или
через autoinstall (`wireguard.peers`):

```yaml
wireguard:
  enabled: true
  address: 10.66.66.1/24
  listen_port: 51820
  peers:
    - public_key: "<публичный ключ пира>"
      allowed_ips: "10.66.66.2/32"
```

Проверка после установки: `wg show`, `systemctl status wg-quick@wg0`.

## 4. Первоначальный доступ

После перезагрузки система выполнит первичную настройку (одноразово,
1–3 минуты), затем автоматически запустит MikoPBX. Первая инициализация
MikoPBX занимает до 3–6 минут.

- Веб-интерфейс АТС: `https://<IP-адрес>` (логин/пароль заданы в мастере;
  если пароль не задан — стандартные `admin`/`admin`, смените сразу).
- SSH на устройство: пользователь из мастера, порт 22.
- Консольное меню MikoPBX: `podman exec -it mikopbx /etc/rc/console_menu`.

## 5. Диагностика после установки

Сводный контроль — **`nida-doctor`** (read-only; те же проверки, что у
тест-агента). На консоли с монитором удобнее GUI:

```bash
sudo nida-doctor                 # CLI: OK / FAIL / WARN / SKIP
sudo nida-doctor --fix-hints     # команды исправления под FAIL/WARN
sudo nida-doctor --gui           # HTML + framebuffer (как установщик)
# или: sudo nida-doctor-gui
```

- Код `--quiet`: **0** = нет FAIL (WARN допустим, напр. degraded зеркало).
- GUI: сводка → группы; «Только FAIL/WARN»; без `/dev/fb0` — подсказка CLI.
- USB с пакетом OTA → кнопка **Обновить АТС** → [`nida-update --gui`](update-gui.md).
- Галереи: [`doctor-gui.md`](doctor-gui.md), [`update-gui.md`](update-gui.md).

![Сводка doctor](doctor-gui/shots/01-overview.png)

![Сводка + Обновить АТС](doctor-gui/shots/05-overview-update.png)

Дополнительно вручную:

```bash
systemctl status mikopbx          # состояние контейнера
podman logs mikopbx               # журнал MikoPBX
journalctl -u nida-firstboot    # первичная настройка
journalctl -b                     # журнал загрузки
btrfs subvolume list /            # subvolumes
nida-snapshot list              # снапшоты
ip a; ip r                        # сеть
```

Признак готовности MikoPBX в журнале контейнера:
`All services are fully loaded welcome`.

## Автоматическая установка (для тестов/массового развёртывания)

Если в корне ISO есть `/autoinstall.yaml`, UI не запускается — те же этапы
из YAML (см. `tests/integration/autoinstall.yaml`):

```yaml
disk: /dev/sda
# mirror: yes            # зеркало RAID1 двух дисков
# mirror_disk: /dev/sdb # второй диск (если не задан — первый другой кандидат)
hostname: nida-pbx-001
network: { mode: dhcp }
admin: { user: nida, password: "..." }
mikopbx: { name: Nida-OS-001, web_admin_password: "..." }
confirm: yes
```

Защита: диск из списка внутренних кандидатов; Data ≥ `DATA_MIN_GIB`
(при зеркале — у каждого); checksums payload до разметки.
На железе осторожно: `confirm: yes` = полное стирание.
