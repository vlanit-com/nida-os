# Changelog Nida OS

Формат: секция `## X.Y.Z (дата)` на релиз. Workflow build-iso при публикации
релиза по тегу `vX.Y.Z` берёт текст секции из этого файла как описание релиза
(идея #11: тег не меняется, описание — часть исходников на коммите тега).

# Changelog Nida OS

Формат: секция `## X.Y.Z (дата)` на релиз. Workflow build-iso при публикации
релиза по тегу `vX.Y.Z` берёт текст секции из этого файла как описание релиза
(идея #11: тег не меняется, описание — часть исходников на коммите тега).

## Unreleased

- Пин образа MikoPBX обновлён с `2026.6.99` до `2026.11.1-amd64`
  (`sha256:868b61d2…`): в образе нет сбоя звука при AES-GCM первым в списке
  шифров SRTP (issue #95). Обновлены payload, quadlet, OpenRC и OTA-проверки.
- CI `pr-check`: на pull request и push в `master` гоняет `make unit`
  (`tests/unit` + `cargo test` onboard). ISO по-прежнему только с тега.
- После успешного `scripts/test-qemu.sh` удаляются ISO прошлых версий
  из `dist/`. Текущая версия, её суммы и `build/payload` остаются.
- `nida-onboard connect`: туннель после ребута, `up` после handshake,
  повтор службы, 401 только при `gone`, 409 и `Retry-After`, QR полными
  блоками (шрифт консоли без полублоков), запросы хаба по `http://` только
  при поднятом `wg-box`, повтор после 401 раз в `poll_interval_seconds`,
  Alpine day-2 `restart`, запись с `fsync`. Issue #89.
  Ключ подписи портала в образ не положен: нет `config/portal-signing-keys.json`.
  Привязка к ключу необязательна: без ключа day-2 принимает документ
  по токену ящика. Жёсткую проверку включает файл
  `/etc/nida/onboard/portal-key-required`.
- Пароль веб-админа АТС: каталоги `/var/spool/mikopbx` закрыты режимом
  `0700`, база `mikopbx.db*` без прав group/other, владелец — `www`
  контейнера (uid/gid 1011). Лог контейнера идёт через `k8s-file` в
  root-only `ctr.log` (лимит 10 МБ), а не в journald: баннер MikoPBX
  печатает `CloudInstanceId` с начальным паролем. Issue #88.
- Команда `nida-debug`: локальный архив для поддержки без паролей,
  ключей WG, токенов и sealed-блобов. Пароль не передаётся в argv;
  из журнала вычищаются `Authorization: Bearer` и JSON `token`.
- Alpine `nida-onboard-connect`: после успешного connect служба не
  перезапускается каждые 15 с; код печатается на консоль.
- Битый файл ключей подписи портала отклоняет day-2, а не принимается
  как отсутствие ключа.
- DNS из мастера установки (до 2 уникальных IPv4, дефолт `9.9.9.9`) доходит до
  контейнера MikoPBX (Quadlet `DNS=` на Debian, `--dns=` OpenRC на Alpine) и
  настроек интерфейса самой АТС через REST, поэтому в `/etc/resolv.conf`
  контейнера остаются после перезагрузки,
  а не встроенный список `1.1.1.1`, `8.8.8.8`, `77.88.8.8`. Проверка
  `atc-dns-configured` в doctor и тест-агенте. Issue `#94`, спека
  `docs/specs/mikopbx-dns.md`.
- Установленная система запускает `nida-doctor --json` каждые 5 минут
  (systemd timer на Debian, cron на Alpine; #87). Последний результат —
  `/var/lib/nida/doctor-last.json` с временем проверки; новые `FAIL`/`WARN`
  и их возврат в `OK` пишутся в журнал по одному разу. Спека:
  `docs/specs/doctor-scheduled.md`.
- Установщик (#96): статический адрес без маски (`10.77.0.13`) отклоняется
  в мастерах и в preflight до правки live-сети и записи на диск (включая
  autoinstall). Шлюз проверяется по подсети, DNS — по IPv4. На Alpine
  `netmask` считается из префикса, а не фиксированный `/24`.
- Установщик (#96): на подтверждении показаны интерфейс, режим, IP с
  префиксом (или DHCP), шлюз и DNS. В TUI Enter в списках выбирает или
  ведёт дальше, есть подсказка клавиш и подпись `SSH:` у On/Off. Экран
  завершения при непропущенном портале сообщает о коде подключения на
  экране и консоли после перезагрузки.
- Установщик (#96, догоняющие правки ревью): для static шлюз обязателен во всех
  путях (включая dialog и preflight); повторный ввод в dialog сохраняет введённые
  значения. Префикс CIDR и порт WireGuard проверяются только по ASCII-цифрам
  (Unicode-цифры вроде `²` не вызывают сбой HTTP-потока GUI). `scripts/run-unit.sh`
  (`make unit`, CI `pr-check`) теперь гоняет и `cargo test` в `installer/tui-cursive`.
- `nida-doctor` (#96): язык `desc`/`hint` (plain и `--json`) и итога берётся
  из `/etc/nida/lang` (`NIDA_DOCTOR_LANG` — override); на английской
  установке вывод английский. `nft-policy-drop` больше не даёт ложный SKIP
  из-за SIGPIPE `grep -q` под `pipefail` (проверка читает ruleset в
  переменную; аналогично поправлены остальные крупные `| grep -q` вне
  блока параллельного PR). Спека: `docs/specs/field-wizard-network-96.md`.

## 1.4.12 (2026-12-25)

- Клиент `nida-onboard`: HTTPS к порталу. Сборка ureq с feature `tls`
  (rustls); одного `rustls` без `tls` недостаточно.
- Новый путь подключения: `nida-onboard connect`. Edge сам делает ключ
  WireGuard, спрашивает портал и показывает код. Служба
  `nida-onboard-connect` на первой загрузке, если установщик не
  пропускал портал. Старый enrol остаётся. Секрет poll и токен
  connected в TPM. Doctor и тест-агент проверяют клиент, секреты и
  `wg-box`. Спека: `docs/specs/edge-connect.md`. Портал: `#3341` / `#3342`.
- Debian bootstrap: ready-отчёт содержит шаг `trust`; bootstrap не
  стартует свой unit; day-2 на systemd стартует с `--no-block`.
  Задачи: `#83`.
- Установщик: GRUB первым показывает English, второй пункт — Русский.
  Первый экран мастера показывает оба пункта, по умолчанию English.
  Русский каталог остаётся. MOTD после установки на выбранном языке,
  без файла — English. На Alpine ISO тот же первый шаг в dialog;
  live locale остаётся `C.UTF-8`. Спека: `docs/specs/installer-lang.md`.
- Установщик: шаг Check and confirm показывает статус TPM 2.0 на
  English и Русском (тот же зонд, что экран оборудования). Нет TPM
  установку не останавливает.

## 1.4.11 (2026-12-21)

- Alpine ISO ставит musl-клиент `nida-onboard` в
  `/opt/nida/nida-onboard`, ссылка `/usr/local/sbin/nida-onboard`.
  OpenRC поднимает `nida-onboard-bootstrap` и `nida-onboard-day2`.
  Установщик пишет skip, wanted и `portal-url` как на Debian.
- Pin Alpine ISO: `alpine:3.25`, golden `/etc/alpine-release` 3.25.1.
  Musl-клиент собирается на той же ветке Alpine, что образ.
- При `apk add` в docker overlay grub-trigger отключается на время
  установки. Branding в golden копируется GNU `tar`.
- Production enrol-коды остаются на hold. `PORTAL_ENROL_MAC` не
  включать. Спека pin: `docs/specs/alpine-3.25-iso.md`.

## 1.4.10 (2026-12-21)

- Сборка Debian golden/live: `mmdebstrap` получает `trixie`,
  `trixie-security` и `trixie-updates`. Пакеты ставятся с кандидатами
  этих источников. Отдельный `apt-get full-upgrade` после bootstrap
  больше не выполняется. Pin сьюта `trixie`. Guard последнего ядра
  сохранён.
- Консоль логина: wordmark `/etc/issue` ANSI green. Truecolor остаётся
  в `/etc/issue.net`.
- Alpine после установки грузит `UniCyr_8x16`, служба `consolefont`,
  GRUB `fbcon=nodefer`. В issue, MOTD и строках установщика тире ASCII:
  в UniCyr нет U+2014.
- Alpine sudo: `%wheel` через `/etc/sudoers.d/wheel`.
- Установщик Alpine не обещает клиент `nida-onboard`. Autoinstall
  больше не пишет ошибку fd 9.
- Экран оборудования показывает TPM 2.0. Установщик пишет
  `/etc/nida/tpm.json`. В образы входят `tpm2-tools` (Debian ещё
  `tpm-udev`). Нет TPM установку не останавливает.
- `nida-onboard`: pack с origin enrol, ключ WG на коробке, day-2 только
  с подписью, фиксированные unit, ready после ненулевого handshake.
  Box token и ключ WG запечатываются в TPM 2.0. Production enrol-коды
  1.4.10 на hold.
- `nida-onboard`: абсолютный pack/status URL внутри туннеля
  переписывается на origin enrol; pack с PrivateKey не ретраится;
  handshake hub ждётся с повтором.
- `nida-doctor` `lvm-mirror-health`: вывод `lvs` сначала в переменную,
  без `| grep -q` при `pipefail`. Деградация зеркала всегда WARN
  «не хватает диска».
- nftables: API АТС с loopback только для root. Правило в chain
  `output`: `oifname "lo" meta skuid != 0 tcp dport { 80, 443 } drop`.
  В `input` `meta skuid` для loopback не срабатывал.
- `nida-onboard`: после первой настройки pack берётся из
  `/etc/nida/onboard/bootstrap-pack.json`, при загрузке портал не
  опрашивается. `day2 --loop` ждёт bootstrap-ready в том же процессе.
  Запись `desired-state.json` не считается `applied`.

## 1.4.9 (2026-12-20)

- В Debian ISO клиент `nida-onboard`: бинарь `/opt/nida/nida-onboard`,
  после установки команда `sudo nida-onboard`.
- Экран установщика «Портал» по умолчанию «Пропустить». Адрес
  `https://portal.nida.ae/`, поле можно заменить. Пропуск пишет
  `/etc/nida/onboard/skipped` и адрес портала.
- Enrol передаёт имя оборудования с экрана портала и MAC сетевой
  карты. Несколько поднятых карт в терминале спрашивают выбор.

## 1.4.8 (2026-12-12)

- Переименование продукта в Nida OS: ISO `Nida-OS-*-amd64.iso`, брендинг
  (wordmark, токены, тёмная тема GRUB/Plymouth/installer).
- Alpine dual-track: `make iso-alpine` → `Nida-OS-*-alpine-amd64.iso`
  (OpenRC); CI `build-iso-alpine` на тот же тег `v*` догружает alpine
  в релиз без перезаписи Debian ISO.
- QEMU/regress Alpine: правки walk/install; docs `alpine-installer`,
  ADR-0005.

## 1.4.7 (2026-11-27)

- HTML GUI — primary: harden `netsurf-fb` (`chvt`, `SDL_FBDEV`, лог
  `/run/nida/gui-netsurf.log`, grace ~1.2 с, один retry). Общий путь
  installer / doctor / update.
- `ui-select`: лог `UI primary=gui; fallback=tui|dialog` и
  `GUI fail → fallback …`. Порядок без изменений: HTML → Cursive →
  dialog; `nida.ui=` только принудительно.
- QEMU headless часто не удерживает netsurf — fallback TUI/dialog
  (спека `field-gui-tui-60-61`); на железе с `fb0` primary остаётся HTML.

## 1.4.6 (2026-11-25)

- Поле #64: `nida-probe ifaces` — данные через `IFACES_RAW` (heredoc
  больше не глотает pipe). TUI после экрана «Диск» открывает «Сеть»
  вместо «не удалось собрать параметры установки (UI)».
- TUI: probe без panic; пустые SelectView не строятся.

## 1.4.5 (2026-11-24)

- Поле #18: дефолт часового пояса мастера `Asia/Dubai`; в NIDA-ENV —
  `TZ` + `PBX_TIMEZONE` (DockerCloud → `PBXTimezone` с первого старта).
- Поле #45: `nida-atc-password-heal` при stop mikopbx → exit 0 (без
  `degraded`).
- Поле #60: Debian `netsurf-fb` без surface `linux` → `sdl` +
  `SDL_VIDEODRIVER=fbcon`; смерть browser → fallback TUI/dialog
  (installer/doctor/update).
- Поле #61: `nida-build:1.2` с apt cargo/rustc; `make iso` hard-fail
  без `nida-tui`; force `nida.ui=tui` без бинаря → dialog.

## 1.4.4 (2026-11-22)

- Сборка: пересборка Golden/Live с актуальным Debian 13 (trixie) +
  `trixie-updates` + `debian-security` (point release 13.8 и DSA на
  дату сборки). Цель — подтянуть закрытые уязвимости в пакетах ОС.
- Security в пакетах golden (есть в образе; DSA → CVE):
  - `gpgme1.0` / `libgpgme11t64` — DSA-6646, CVE-2026-129975
    (OpenPGP user id → info leak / DoS / RCE)
  - `openssl` / `libssl3t64` — DSA-6531 (и обновления до
    `3.5.9-1~deb13u1`)
  - `curl` / `libcurl4t64` — DSA-6558 (`8.14.1-2+deb13u7`)
  - `xz-utils` / `liblzma5` — DSA-6549
  - `expat` / `libexpat1` — DSA-6566
  - `libpng1.6` — DSA-6537
  - `brotli` — DSA-6582
  - `pcre2` — DSA-6530
  - `ca-certificates` — DSA-6572
  - `jq` — DSA-6416
  - `zlib` — DSA-6613
  - `linux` `6.12.118` (было `6.12.117` в 1.4.3) — DSA-6628 /
    DSA-6616 / DSA-6602 (и др. в 13.8)
- Не в образе (DSA не применяется): `webkit2gtk` DSA-6647, chromium,
  libreoffice и пр. Консольный GUI — `netsurf-fb`.

## 1.4.3 (2026-11-21)

- Doctor GUI: HTML + `netsurf-fb` поверх `nida-doctor` (сводка,
  фильтр FAIL/WARN, группы); pending NTP/apt → WARN. Issue #56.
- OTA GUI: `nida-update --gui` (пакет → YES → apply); кнопка
  «Обновить АТС» в doctor при USB-пакете → handoff / CLI fallback.
  Стиль как у doctor. Issue #58.

## 1.4.2 (2026-11-20)

- Сборка: slim rootfs (locale `en*`/`ru*`, без doc/man; plymouth
  `nida`+`text`+`details`; font `CyrSlav-DejaVu30x16`) на golden и
  live; live-initrd `MODULES=list` + nida-live modules. ISO ≈777 MiB
  (было ≈892). Issues #29–#32. Guard `iso_baseline_mib: 777`.

## 1.4.1 (2026-11-19)

- Plymouth: логотип — основной элемент splash (animation/throbber +
  watermark RGB на `#09090b`); wait DRM перед plymouthd; docs/wiki
  скрин `docs/branding/shots/plymouth-splash.png`.

## 1.4.0 (2026-11-19)

- Установщик: primary UI — HTML + `netsurf-fb`; fallback Cursive
  (`nida-tui`), затем `dialog`. Реестр экранов
  `installer/screens.yaml` (порядок / `enabled`); профили брендинга
  `installer/branding/<profile>/` (`NIDA_BRANDING`). Спека:
  `docs/specs/gui-installer.md`, галерея `docs/gui-installer.md`.
- Установщик: WireGuard — отдельный шаг мастера (включить после
  установки или нет; адрес/порт). Схема JSON `wireguard.*` без
  изменений. Формы GUI: метки и поля рядом (`table.form`, NetSurf).
- Сборка TUI: `scripts/build-tui.sh` → `installer/bin/nida-tui`.
  Kernel cmdline: `nida.ui=gui|tui|dialog`.

## 1.3.3 (2026-11-18)

- Установщик: `dialogrc` дополнен всеми ключами темы (menubox/form/
  searchbox/…). Пропуски давали defaults Debian — серые списки и чужие
  акценты на скринах 1.3.2. Выделение — чёрный на белом (не жёлтый фон
  VGA → коричневый). Спека: `docs/specs/1.3.3-installer-theme.md`.
  Скриншоты: `build/release-shots/1.3.3/`, прогон
  `scripts/shot-installer-walk.sh`.

## 1.3.2 (2026-11-18)

- Версия дистрибутива в конфигах/os-release/именах ISO: 1.3.2 (работа
  ниже сидела в дереве при литералах 1.3.1).
- Т11 performance baseline: после прогона Т2 пишутся iso_mib,
  install_sec, agent_sec, iso_to_web_sec в `docs/testing.md`
  (`scripts/perf-baseline.sh`; отклонение >20% — WARN, не FAIL).
  Спека: `docs/specs/t11-performance-baseline.md`.
- Полевой чеклист первого бокса (#42): `docs/specs/field-first-box.md`.

- Установщик: оценка «осталось ~N мин» переписана с линейной формулы на
  калиброванные длительности этапов (таблица в progress.sh из
  фактических прогонов стенда, поправка скорости по прошедшему времени) —
  раньше почти всегда показывала «~0 мин», т.к. скачковая шкала
  завышала прогресс на долгих этапах.
- Установщик: пароль ОС короче 8 символов и невалидный часовой пояс
  возвращают к повторному вводу вместо обрыва установки с чёрным экраном
  (issue #44, спека 1.3.2-issues-44-45).
- Загрузка: nida-atc-password-heal больше не WantedBy=multi-user.target
  (теперь mikopbx.service) — не задерживает multi-user ~2,5 минуты на
  медленной загрузке и не откладывает nida-firstboot (issue #45).
- Версии: строка «устанавливается только на UEFI» в мастере теперь из
  release-manifest (был литерал «1.0»); scripts/test-qemu.sh: имя ISO и
  Application ID из build.yaml (без литералов); nida-doctor печатает
  версию ОС в шапке отчёта (аудит версий 1.3.2).

- Установщик: экран установки — gauge-прогресс со статусами этапов и
  оценкой «осталось ~N мин» (калиброванные длительности этапов, не
  «~0 мин»); autoinstall без изменений: вывод в serial для агента.
  Суб-прогресс по du для долгих этапов пробовал и УДАЛИЛ в той же
  итерации: фоновый du по целевой ФС дважды зависал навсегда (зеркало
  и linear). Спека: docs/specs/1.3.2-installer-ui.md.
- Установщик: фирменная тема псевдографики (installer/dialogrc: тёмный
  фон, золотые акценты; backtitle «Nida OS <версия> — установка»)
  на всех диалогах мастера, включая gauge и экраны ошибок.
- Диски: root-LV в процентах от usable-диска — installer.system_size_pct:
  25 вместо фиксированных 40960 МиБ; Data — остаток, минимум 8 ГиБ
  (проверка до деструктивных операций). Тот же ключ читают расчёт LV,
  минимум диска и autoinstall-переопределение (малый профиль стенда
  mirror: 25 % на 13 ГиБ ≈ 3 ГиБ root).
- Установщик: суб-прогресс по du (развёртывание, импорт образа) —
  только интерактив на одном диске; на зеркале RAID1 чтения Btrfs во
  время фонового initial sync зависают (dm-raid1 idle × btrfs commit,
  issue #43 — найдено стендом 1.3.2, gauge встал на развёртывании).

- Сборка: версия в строках артефактов (меню GRUB, Application ID ISO,
  первая строка /etc/motd) берётся из `config/build.yaml`
  (`distro.version`) вместо литерала. В 1.3.1 меню GRUB внутри ISO
  говорит «1.2.9», /etc/motd установленной системы — «1.2.9» (оба
  найдены скриншотами стенда, спека 1.3.2-iso-version-strings) — тот же
  хардкод, из-за которого 1.3.0 получил чужие имена ассетов. Теперь имя
  файла, меню GRUB, Application ID и motd — из одного ключа
  конфигурации; пустой `version:` останавливает сборку с ошибкой.

## 1.3.1 (2026-11-17)

- Сборка: имя ISO больше не захардкожено в `scripts/50-iso.sh` — берётся
  из `config/build.yaml` (`output.iso_name`). В 1.3.0 релиз собрался
  корректно по составу, но имена артефактов содержали «1.2.9» — этот
  релиз заменяет 1.3.0. Функциональных изменений нет (та же кодовая
  база + строки версии).

## 1.3.0 (2026-11-17)

- Зеркало двух дисков (эпик #36, спека mirror-two-disk, ADR-0004):
  разметка ESP+PV → vg0 (root/data, linear или raid1 по выбору в
  мастере) → Btrfs с прежними метками; autoinstall: `mirror`,
  `mirror_disk`, `system_size_mib`. Полевые данные: двухдисковое
  железо флота — штатная конфигурация.
- Degraded-boot: хук local-block активирует vg0 в initramfs
  (штатная автоактивация udev работает только для полной VG); ESP
  в fstab с `nofail` — без этого загрузка уходит в emergency mode.
- ESP-B на втором диске (метка `NIDA-ESPB`, ≤11 символов) + UEFI-
  запись на оба диска (`efibootmgr` в составе системы).
- nida-doctor: проверки `lvm-layout` и `lvm-mirror-health`
  (SKIP на системах до введения LVM — старые установки валидны).
- Установщик: минимальный размер диска выводится из конфигурации
  (раньше захардкожен 50 ГиБ); команды хранилища завершаются
  диагностикой `NIDA_INSTALL_FAILED`, а не молчаливым обрывом.
- Тестовая инфраструктура: сценарий mirror (4 фазы: установка на
  зеркало, проверки агента, degraded-загрузка со второго диска,
  замена диска), `regress-full.sh`, unit-тест disk-lib; агент —
  55 проверок.
- Исправления по результатам стенда (17 дефектов): метка ESP-B
  обрезана до лимита FAT (раньше установка обрывалась без сообщения),
  partprobe, паддинг `lvs --noheadings`, locale `sync_percent`,
  общий NVRAM фаз сценария, отказ тестов от `/tmp` хоста.

Тестирование (QEMU/KVM, UEFI): полный регресс Т1–Т9 и mirror
(4 фазы, включая degraded-загрузку и замену диска) — PASS,
55 проверок агента, 0 FAIL. Фазы mirror — на дисках 13 ГиБ
(root 3 ГиБ); продакшн-геометрия (≥50 ГиБ) — полевой прогон (#42).

## 1.2.9 (2026-11-15)

- АТС стартует после перезагрузки (issue #34): служба
  `nida-atc-secret` создаёт Podman secret до старта контейнера,
  зависимость от firstboot убрана — systemd больше не удаляет job
  mikopbx из-за цикла порядка загрузки.
- nftables: фильтр API АТС с loopback (только root) перенесён до
  `iifname lo accept` — раньше accept срабатывал первым и API без
  токена был открыт любому локальному пользователю. С issue #74
  правило стоит в chain `output` (`oifname "lo"`): в `input`
  `meta skuid` для loopback не определяется.
- Бэкап: пароль веб-админа (`/etc/nida/atc-admin-password`) исключён
  из архива /etc — после восстановления пароль ротируется автоматически.
- Тест-агент: ручной старт АТС убран (маскировал дефекты загрузки),
  +2 проверки (atc-secret-service, no-ordering-cycle).

Тестирование (QEMU/KVM, UEFI): агент PASS, перезагрузочная фаза без
ручного старта АТС.

## 1.2.8 (2026-11-14)

- Provisioning MikoPBX: маркер `/.dockerenv:ro` (issue #10, полевой
  фидбек). Без него DockerCloud не применяет env (имя/порты/пароль из
  мастера). Upstream: mikopbx/Core#1104.
- SSH host keys генерируются при установке (issue #17): sshd стартует
  с первой загрузки без падений; drop-in сбрасывает ExecStartPre и ставит
  `ssh-keygen -A` до `sshd -t`.
- Часовой пояс АТС = пояс устройства (issue #18): `/etc/localtime` и
  `TZ` проброшены в контейнер, heal выравнивает `PBXTimezone` через
  REST v3 (time-settings).
- Безопасность (фидбек, не issue): пароль веб-админа перенесён из quadlet
  в Podman secret (`Secret=`, источник — `/etc/nida/atc-admin-password`
  0600); API АТС с loopback без токена ограничен root (`meta skuid != 0`).
  С issue #74 правило в chain `output` (`oifname "lo"`), не в `input`.
- `nida-doctor` (issue #9): диагностика установленной системы по
  группам (система, диски/Btrfs, сеть, firewall, SSH, MikoPBX, журналы,
  обновления), вывод OK/FAIL/SKIP, `--quiet` / `--fix-hints` / `--json`,
  код возврата 0/1. Проверки агента и doctor читают одну библиотеку
  `/opt/nida/lib/checks.sh`; unit-тесты tests/unit/test-doctor-lib.sh.
- Самолечение пароля веб-админа АТС (issue #10, обход upstream-бага
  MikoPBX): служба `nida-atc-password-heal` на каждой загрузке проверяет
  логин паролем из quadlet и при сбросе применяет пароль через REST v3
  (PATCH general-settings, localhost bypass).
- Ядро 6.12.117+deb13-amd64.

Тестирование (QEMU/KVM, UEFI): 49 проверок агента PASS, 0 WARN.

## 1.2.7 (2026-11-14)

- **Первый релиз, собранный полностью через CI** по правилу релизов: тег →
  сборка из исходников тега → GPG-подпись контрольных сумм → публикация.
- Экран 1 «Проверка оборудования» в мастере установки: CPU, ОЗУ, сетевые
  интерфейсы, режим загрузки, предупреждения (ОЗУ < 2 ГБ и т.п.).
- Рефакторинг по аудиту на овер-инжиниринг (issue #21–#28): удалён фантомный
  config/defaults.yaml (дефолты — в build.yaml), мёртвый код, артефакты
  (__pycache__, .gstack) вычищены из git; общие модули nida_quadlet и
  gpg-release-common вместо дублированной логики (−~120 строк).
- Ядро 6.12.117+deb13-amd64 (trixie-security).

Тестирование (QEMU/KVM, UEFI): 42 проверки агента PASS + WARN-CHECK
reboot-api-login (известный upstream-баг MikoPBX, #10).

## 1.2.6 (2026-11-13)

Полевые исправления по тесту 1.2.4 (issue #15–#19):

- sudo и владение файлами: вся система root:root; guard сборки от uid/gid ≥
  1000, сборка только в build-контейнере.
- Firewall: убрано тестовое правило 10.0.2.0/24 accept.
- Пароль веб-админа из мастера реально доходит до MikoPBX (NIDA-ENV в
  секции [Container] quadlet; Environment= из [Service] контейнеру не
  передаётся).
- Остановка контейнера 120 с (было 10); PidsLimit 8192 — оба параметра в
  настройке /etc/nida/mikopbx-container.conf.
- ssh.service стартует без падений: drop-in генерирует host keys до старта sshd.
- Часовой пояс спрашивается в мастере (дефолт Europe/Moscow).

Тестирование: 42 проверки агента PASS + WARN-CHECK #10.
Спека: docs/specs/1.2.6-field-fixes.md.

## 1.2.5 (2026-11-13)

- Гарантия последнего ядра в образе: guard сборки Installed==Candidate,
  источники security/updates до full-upgrade, resolv.conf в chroot,
  явный purge старых ядер (issue #11).

## 1.2.4 (2026-11-13)

- Харденинг: вход в систему (login + SSH host keys), nftables default-deny
  (ADR-0003), persistent journal (200 МБ), лимиты контейнера, кнопка питания
  (короткое нажатие — игнор).

## 1.2.3 (2026-11-13)

- apt security/updates-источники, NTP (timesyncd), консольный шрифт с
  кириллицей, автогенерация пароля АТС при пустом, quadlet 0600.

## 1.2.2 (2026-11-13)

- Логотип Nida в меню GRUB, фирменная тема Plymouth, фирменные цвета GRUB
  установленной системы.

## 1.2.1 (2026-11-13)

- **Важно для железа:** загрузка с USB-флешки (GRUB fat-модуль, usb-модули,
  поиск носителя в initramfs). Брендинг nida.com, репозиторий очищен от
  бинарников.

## 1.2.0 (2026-11-12)

- OTA-обновления (nida-update/nida-rollback, GPG-подпись пакетов),
  безопасность (unattended-upgrades, запрет root по SSH, fail2ban),
  nida-backup на USB, WireGuard VPN, CI workflow build-iso.

Релизы 1.0–1.1.x: начальная версия — установщик, Golden Image, Podman +
MikoPBX, Btrfs-снапшоты, автономная установка, QEMU-тесты (см. git log).
