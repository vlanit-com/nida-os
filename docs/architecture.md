# Архитектура Nida OS

## Общая схема

```
Сборочная машина (docker)
  Dockerfile.build (Debian 13 + mmdebstrap/xorriso/grub + cargo/rustc → nida-tui)
    10-golden-rootfs.sh   Golden Image: Debian 13 + podman + Nida-службы
                         mmdebstrap: trixie + trixie-security + trixie-updates
    20-live-rootfs.sh     Live: ядро + GUI/TUI установщик + netsurf-fb -> squashfs
                         тот же bootstrap с тремя apt-источниками
    30-initramfs.sh       initramfs с кастомным nida-init
    40-staging.sh         payload + release-manifest из config/build.yaml
    50-iso.sh             GRUB UEFI + xorriso -> dist/*.iso

Целевое устройство (UEFI)
  ISO (NIDA_OS)
    -> GRUB -> vmlinuz + initrd (nida-init)
       -> монтирование /dev/sr0 по метке, squashfs + overlayfs (tmpfs)
       -> switch_root -> systemd -> Nida Installer
            (primary: HTML+netsurf-fb; fallback: nida-tui / dialog)
            -> разметка GPT: EFI 1GiB + LVM PV; vg0: root = system_size_pct %
               usable, data = остаток (минимум Data ≥ DATA_MIN_GIB)
            -> Btrfs поверх LV: @, @var_log, @snapshots | mikopbx-cf, mikopbx-storage
            -> два диска: LV типа raid1 (зеркало), ESP на обоих дисках
            -> развёртывание Golden Image, fstab по UUID
            -> grub-install (x86_64-efi) в chroot, update-initramfs
            -> импорт образа MikoPBX в rootful Podman (offline, из payload)
            -> первая загрузка: nida-firstboot -> systemd Quadlet
               -> mikopbx.service (podman, network=host, NET_ADMIN)
                  -> MikoPBX: env provisioning (PBX_NAME, пароль и т.д.)
```

## Версии

Версия Nida OS, тег и digest MikoPBX хранятся в `config/build.yaml`.
`10-golden-rootfs.sh` подставляет их в `os-release`, motd, quadlet и
`/etc/nida/mikopbx-image-pin`. `40-staging.sh` создаёт
`payload/release-manifest.yaml`, из которого версии читает установщик.
Спека: `docs/specs/mikopbx-pin.md`.

## Golden Image

Переносимый образ файловой системы (tar.zst), а не поблочный образ диска —
поэтому установка возможна на накопители разного размера (минимум —
Data-LV ≥ 8 GiB; продакшен ≥ 50 GiB).

Сборка golden и live (`scripts/10-golden-rootfs.sh`,
`scripts/20-live-rootfs.sh`): `mmdebstrap` с сьютом `trixie` и тремя
источниками `deb.debian.org` (`trixie`, `trixie-security`,
`trixie-updates`, компоненты `main contrib non-free-firmware`). После
bootstrap пишется `/etc/apt/sources.list.d/debian.list` с теми же
источниками. Отдельный upgrade-проход пакетов не выполняется. Guard
ядра: `linux-image-amd64` == Candidate, одно ядро в `/lib/modules`.
Pin сьюта не snapshot. Спека: `docs/specs/1.2.5-kernel-latest.md`.

Из Golden Image удаляются все уникальные идентификаторы: machine-id
(пустой файл → systemd генерирует при первой загрузке), SSH host keys,
hostname, журналы. Секретов в образе нет: пароли администратора и веб-админа
задаются установщиком на устройстве.

## Загрузка Live

initramfs собирается initramfs-tools с hook `nida-live`, который копирует
busybox, скрипт `/nida-init` и модули (squashfs, isofs, loop, overlay,
virtio/sata/nvme, cdrom). `nida-init`:

1. монтирует devtmpfs/proc/sysfs;
2. ищет блочное устройство с меткой `NIDA_OS` (без фиксированных имён);
3. монтирует ISO и squashfs rootfs;
4. поднимает overlayfs с tmpfs upper (Live-среда не пишет на носитель);
5. `switch_root` в систему; ISO остаётся смонтирован в `/media/nida`
   (оттуда установщик берёт payload).

Диагностика: пункт меню GRUB «режим отладки» (`NIDA_DEBUG=1`) открывает
shell в initramfs.

## Дисковая схема (LVM под Btrfs)

Разметка каждого диска (GPT):

| Раздел | Размер | Тип | Назначение |
|---|---|---|---|
| 1 | 1 GiB | FAT32 (EF00) | ESP: GRUB (+ fallback `BOOTX64.EFI`) |
| 2 | остаток | LVM (8E00) | PV в VG `vg0` |

LV поверх Btrfs (метки ФС сохранены — тулинг по меткам не меняется):

| LV | Размер | ФС | Назначение |
|---|---|---|---|
| `vg0/root` | 40 GiB | Btrfs (`nida-system`) | `@` (root), `@var_log`, `@snapshots` |
| `vg0/data` | остаток | Btrfs (`nida-data`) | `mikopbx-cf` (конфигурация АТС), `mikopbx-storage` (записи), `.snapshots` |

Два диска — режим «зеркало»: оба диска размечаются одинаково, LV типа
`raid1` (по легу на диск, размер — по меньшему диску), ESP-B — байт-в-байт
копия ESP-A + UEFI-запись (фallback `BOOTX64.EFI` есть на обоих). Смерть
диска не останавливает АТС: хук `/etc/initramfs-tools/scripts/local-block/
nida-lvm` принудительно активирует vg0 в initramfs — штатная
автоактивация (udev 69-lvm.rules) срабатывает только когда VG полна
(все PV на месте), без хука при пропаже диска корень не находится.
Активация деградированной VG — дефолт `activation_mode=degraded` (trixie).

Один диск — та же схема, LV типа `linear` (единый кодовый путь установщика;
зркало добавляется потом вторым PV + `lvconvert --type raid1`).

Спека: `docs/specs/mirror-two-disk.md`, решение и цена: `docs/adr/0004`.
fstab генерируется по UUID. Монтирование: `compress=zstd,noatime` для
данных. Снапшоты — команда `nida-snapshot` (read-only, `/.snapshots`).

Ограничение v1: rollback работающей БД MikoPBX автоматически не выполняется
(нет подтверждённого механизма согласованного восстановления); снапшоты
создаются перед обновлениями вручную/скриптово.

## Podman и MikoPBX

- Rootful Podman (обоснование: host-network + NET_ADMIN + владение данными,
  максимальная совместимость с docker-run параметрами MikoPBX).
- Автозапуск — **systemd Quadlet** `/etc/containers/systemd/mikopbx.container`
  (Podman 5.4 в trixie, генератор в комплекте). `Restart=always`,
  `TimeoutStopSec=90` (entrypoint MikoPBX корректно обрабатывает SIGTERM).
- `Network=host` (требование MikoPBX для SIP/RTP/fail2ban),
  `AddCapability=NET_ADMIN`.
- DNS контейнера — из мастера (`network.dns`, дефолт `9.9.9.9`, до 2
  уникальных IPv4): одинаковый список пишется в ключи `DNS=` `[Container]`
  Quadlet (Debian) / флаги `--dns=` в `podman run` OpenRC (Alpine) и хранится
  как CSV `DNS=` в `/etc/nida/mikopbx-container.conf`. Так как сам MikoPBX
  пересоздаёт `/etc/resolv.conf` из `LanInterfaces.primarydns/secondarydns`,
  загрузочный `nida-atc-password-heal.sh` после лечения пароля и `TZ`
  идемпотентно синхронизирует те же 1–2 адреса в эти поля через REST v3
  (`network:saveConfig`, best-effort до ~13–14 с). В unit службы задан
  `TimeoutStartSec=900`. Спека: `docs/specs/mikopbx-dns.md`.
- Volumes: `/var/spool/mikopbx/cf:/cf`, `/var/spool/mikopbx/storage:/storage`
  (Btrfs subvolumes, владелец `www` контейнера uid/gid 1011:1011 →
  `ID_WWW_USER/GROUP=1011`). Каталоги `0700`, файлы `mikopbx.db*` без
  group/other; владелец не переопределяется, `umask` контейнера не меняется.
  Лог контейнера — `LogDriver=k8s-file` (`LogOpt=max-size=10m`) в root-only
  `ctr.log` Podman, чтобы баннер с `CloudInstanceId` не попадал в journald
  (issue #88). Скрипт `/opt/nida/nida-lock-atc-data.sh`.
  Спека: `docs/specs/atc-db-permissions.md`.
- Внешние registry отключены (`unqualified-search-registries = []`) —
  образ импортируется из локального payload, интернет не нужен.

## Provisioning

Декларативная схема Nida (YAML, `schema_version: 1`), валидация —
`provisioning/nida-provision` (python3-yaml):

- **System**: hostname, network (DHCP/static), ssh, storage, container,
  wireguard (enabled, address, listen_port, peers).
- **PBX**: только подтверждённые переменные окружения MikoPBX
  (PBX_NAME, WEB_ADMIN_*, порты и др., см. docs/mikopbx-research.md §3).
  Они применяются механизмом DockerCloud при каждом старте контейнера
  и сохраняются в БД → конфигурация переживает обновление образа.
- Профили расширений (SIP extensions, trunks, routes, IVR и т.д.) заложены
  схемой, но не реализуются до подтверждения соответствующих API-ресурсов.

Идемпотентность: повторный запуск перезаписывает только изменившиеся блоки;
службы применяются через systemd (daemon-reload + restart).

## Systemd-службы (установленная система)

| Юнит | Назначение |
|---|---|
| `nida-firstboot.service` | одноразовая первичная настройка (маркер `/var/lib/nida/firstboot-done`) |
| `nida-atc-password-heal.service` | каждая загрузка: самолечение пароля АТС после upstream-сброса (1.2.8, issue #10), причина неудачного входа пишется в журнал без секретов; закрывает права тома АТС (#88) |
| `nida-debug` | `/usr/local/sbin/nida-debug`: локальный архив поддержки без секретов (`docs/specs/nida-debug.md`) |
| `mikopbx.service` | quadlet-служба контейнера MikoPBX |
| `nida-test-agent.service` | только при `NIDA_TEST=1` в cmdline (QEMU-тесты) |
| `nida-doctor-scheduled.timer` / `.service` | Debian: запуск `nida-doctor --json` раз в 5 минут (`OnUnitActiveSec=5min`, бинарник Rust, issue #87, #143); на Alpine то же делает cron `*/5` в `/etc/crontabs/root` |
| `systemd-timesyncd.service` | NTP-синхронизация (1.2.3; FallbackNTP pool.ntp.org) |
| `nftables.service` | firewall: input policy drop, явные разрешения (1.2.4, ADR-0003); API АТС с loopback только root: chain `output`, `oifname "lo" meta skuid != 0 tcp dport { 80, 443 } drop` (`/etc/nftables.conf`, issue #74) |
| `ssh.service.d/00-keygen.conf` | drop-in: `ssh-keygen -A` до старта sshd (1.2.6) |

## Диагностика и периодический doctor

`nida-doctor` (`/usr/local/sbin/nida-doctor`; на Debian бинарник
`rust/nida-doctor`, к которому тест-агент обращается через адаптер
`/opt/nida/lib/checks.sh`, спека `docs/specs/rust-nida-doctor.md`) выводит статусы `OK`/`FAIL`/`WARN`/`SKIP` и в
JSON (ключ `result` = `OK`/`WARN`/`FAIL`; код возврата 0 без `FAIL`, 1
при `FAIL`). На установленной системе его раз в 5 минут вызывает обёртка
`/usr/local/sbin/nida-doctor-scheduled` (Debian — бинарник из
`rust/nida-doctor` и systemd timer, Alpine — скрипт и `crond`); в
live-установщике периодический запуск отключён. Обёртка под
`flock` и с таймаутом 180 с атомарно пишет `/var/lib/nida/doctor-last.json`
(`checked_at`, `status`, `exit_code`, `checks`) и пишет в журнал
(`logger -t nida-doctor` и stdout → journald/syslog) только переходы
проверок: новый `FAIL`/`WARN` и возврат в `OK` — каждый по одному разу
(спека `docs/specs/doctor-scheduled.md`, issue #87). Деградация зеркала
при выпадении диска видна как `WARN` (`lvm-mirror-health`), поэтому
попадает и в файл, и в журнал без остановки АТС.

## Журналы и аудит

- systemd-journald: `Storage=persistent`, каталог `/var/log/journal`
  (Btrfs subvolume `@var_log`), `SystemMaxUse=200M` — журналы переживают
  перезагрузку (1.2.4).
- Аудит безопасности: `/cso` (daily). Отчёт 1.2.2: `.gstack/security-reports/2026-11-13-014500.json`
  (HIGH #1 — пароль в quadlet 0644 — исправлено в 1.2.3 правами 0600).

## Кнопка питания

logind (`/etc/systemd/logind.conf.d/01-nida.conf`, 1.2.4):
короткое нажатие — игнор, длинное (>5 с) — штатное выключение.
Апплаенс: случайное нажатие не должно ронять телефонию.

## Контейнер MikoPBX (лимиты, 1.2.6)

`PidsLimit` и `StopTimeout` задаются установщиком из настройки
`/etc/nida/mikopbx-container.conf` (дефолты 8192 и 120 с; раньше было
жёстко 4096, стоп 10 с — недостаточно для корректного завершения АТС).
`MemoryMax` — осознанно не задан (жёсткий лимит рискован для длинных звонков).

## Сборка релизов и цепочка доверия (CI, 1.2.6)

- Workflow `pr-check` (`.github/workflows/pr-check.yml`): `pull_request` и
  push в `master` → `scripts/run-unit.sh` (`tests/unit` + `cargo test`
  onboard) и `scripts/lint.py`. ISO на PR не собирается. Спека:
  `docs/specs/pr-check.md`.
- Workflow `build-iso` (`.github/workflows/build-iso.yml`): push тега `v*`
  → сборка Debian ISO из исходников тега в build-контейнере → QEMU `install` и
  `ota` → GPG-подпись контрольных сумм → публикация релиза (`--verify-tag`). Тег и уже
  опубликованные файлы после публикации не меняются (идея #11).
- Workflow `nightly-iso` (`.github/workflows/nightly-iso.yml`): ночная
  сборка `master` и QEMU `install` без публикации. Спека:
  `docs/specs/ci-qemu.md`.
- Workflow `build-iso-alpine` (`.github/workflows/build-iso-alpine.yml`):
  трек заморожен, запуск только вручную, отдельная сборка `make iso-alpine`. Pin контейнера сборки
  golden/live: `alpine:3.25` (`NIDA_ALPINE_IMAGE`). В релиз добавляются
  только `*-alpine-amd64.iso` и подписи; Debian ISO не пересобирается
  и не перезаписывается. Спека: `docs/specs/alpine-3.25-iso.md`.
- Подпись: `scripts/sign-release.sh`, detached-sign `*.iso.sha256` ключом
  релиза. Приватный ключ — GitHub Secret `RELEASE_GPG_PRIVATE_KEY`;
  публичный — `rootfs/etc-nida-release.pub` (ed25519,
  `2DACA38E…4CB4`), тот же, что подписывает OTA-пакеты — одна цепочка
  доверия на ISO и OTA.
- Проверка у получателя: `gpg --no-default-keyring --keyring
  rootfs/etc-nida-release.pub --verify <file>.sha256.asc`, затем
  `sha256sum -c <file>.sha256`.
- Спека: `docs/specs/1.2.6-ci-release.md`.
- Лицензии: перед публикацией ISO и OTA снимается инвентарь состава и
  пишется `compliance-verify`. Сейчас `enforce: report`: неизвестная
  лицензия остаётся в отчёте и не останавливает публикацию. Debian slim
  кладёт copyright в `/usr/share/licenses/nida/debian/`. На новый тег
  workflow собирает Debian/Alpine `licences.tar.gz` и индекс URL
  исходников. Спека: `docs/specs/license-compliance.md`.

## UI установщика (1.4.0)

- Реестр экранов: `installer/screens.yaml` (id / title / enabled / phase).
  Первый collect-экран — язык (дефолт English). Alpine live — dialog,
  тот же первый шаг; locale live `C.UTF-8`.
  GUI ходит только по `enabled: true` collect; обработчики в
  `rust/nida-gui/src/`.
  Сводка подтверждения показывает язык, TPM 2.0, диск, сеть (интерфейс,
  режим; для static — IP с префиксом, шлюз и DNS; для DHCP — строка DHCP)
  и портал. В TUI у списков есть `on_submit` на Enter, подпись `SSH:` и
  строка подсказки клавиш; спека `docs/specs/field-wizard-network-96.md`.
- Шаблоны: `installer/gui/templates/layout.html`.
- Брендинг: `installer/branding/<profile>/` + `NIDA_BRANDING`
  (default `default`).
- Контракт данных: `/run/nida/install-config.json` через
  `nida-probe` + `config-json.sh`; этапы — `install-run.sh`.
- Обнаружение оборудования, TPM, дисков и интерфейсов: Rust-бинарник
  `nida-probe` (`rust/nida-probe`). Bash-функции в `installer/lib/` —
  обёртки над ним. Спека: `docs/specs/rust-nida-probe.md`.
- Проверка настроек для GUI, dialog и autoinstall: Rust-бинарник
  `nida-validate` (`rust/nida-validate`). Сведения о машине собирает
  `installer/lib/validate.sh`. Спека: `docs/specs/rust-nida-validate.md`.
- HTTP-сервер GUI: Rust-бинарник `nida-gui` (`rust/nida-gui`),
  `127.0.0.1:8765`. Спека: `docs/specs/rust-nida-gui.md`.
- Спека / галерея: `docs/specs/gui-installer.md`, `docs/gui-installer.md`.

## Безопасность установщика

- Диски обнаруживаются динамически (`lsblk`), исключаются removable-носители,
  установочный USB и диски с смонтированными разделами.
- Нет фиксированных `/dev/sda|nvme0n1`.
- Деструктивные операции — только после явного подтверждения (интерактив)
  или `confirm: yes` (только автоустановка в тестах).
- Статический сетевой адрес — только IPv4 CIDR с префиксом; проверка
  через `nida-validate` в UI и в `install_validate_preflight` до `apply_live_network` и разметки диска
  (для JSON и autoinstall). Alpine `netmask` вычисляется из префикса.
- Контрольные суммы payload проверяются перед разметкой.
