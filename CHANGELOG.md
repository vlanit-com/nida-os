# Changelog Nida OS

Формат: секция `## X.Y.Z (дата)` на релиз. Workflow build-iso при публикации
релиза по тегу `vX.Y.Z` берёт текст секции из этого файла как описание релиза
(идея #11: тег не меняется, описание — часть исходников на коммите тега).

## Unreleased

- `nida-atc-password-heal` пишет в журнал код ответа и текст ошибки API при
  неудачном входе в MikoPBX. Пароль и токены скрываются.
- Тест-агент ждёт завершения `nida-atc-password-heal` до 900 с вместо 120 с.
- Отчёт о лицензиях в CI распаковывает live-образ без прав root. Раньше
  сборка `build-iso` останавливалась на этом шаге.
- QEMU-сценарий `ota` больше не теряет ошибки ранних фаз после
  перезагрузки. Ожидание в `scripts/test-qemu.sh` прерывается сразу на
  маркере ошибки.
- CI перед публикацией релиза проверяет ISO в QEMU сценариями `install` и
  `ota`. При ошибке релиз не публикуется. Логи сохраняются в артефактах.
- Каждую ночь CI собирает Debian ISO из `master` и ставит его в QEMU. При
  ошибке открывается issue.
- В `pr-check` добавлены shellcheck, clippy, cargo audit и ruff. Замечания
  в старом коде учтены в `config/lint-baseline.tsv`.
- Версия Nida OS, тег и digest MikoPBX задаются только в `config/build.yaml`.
  Сборка подставляет их в `os-release`, quadlet и манифест ISO, установщик
  читает манифест. Файл `config/release-manifest.yaml` удалён из репозитория.
- Тест-агент проверяет `mikopbx-image-version`, `mikopbx-image-pin` и
  подстановку версий при сборке (`build-versions-rendered`).
- Сервер графического установщика переписан на Rust (`nida-gui`). Экраны
  прежние. Файл с настройками установки доступен только владельцу,
  повторное подтверждение не запускает установку второй раз (#145).
- GUI, dialog и autoinstall проверяют настройки установки одним модулем
  `nida-validate` на Rust и показывают одинаковые ошибки. Занятый или
  слишком малый диск отклоняется сразу на шаге выбора. Установка
  разрешена только на внутренние диски из списка кандидатов, а JSON без
  `confirm: yes` больше не запускает установку (#144).
- `nida-doctor-scheduled` на Debian переписан на Rust. Расписание, формат
  отчёта и уведомления прежние. Зависший doctor принудительно завершается
  через 5 с после таймаута (#143).
- `nida-doctor` на Debian переписан на Rust. Команды и формат отчёта
  прежние. Диагностика больше не обновляет индекс apt (#142).
- `nida-doctor` и GUI находят пакет обновления на разделе USB-диска.
  Пароль АТС при проверке входа в API больше не виден в списке процессов.
- Alpine-трек заморожен: Alpine ISO больше не собирается по тегу релиза.
- `nida-probe` переписан на Rust. Установщик показывает полное название
  модели диска и правильный тип подключения (#141).
- Права на `mikopbx.db` закрываются после каждого запуска контейнера, в том
  числе после перезапуска. Раньше файл оставался с правами 644 до перезагрузки.
- `nida-doctor` принимает любое заданное имя хоста. Проверка
  `mikopbx-image-pin` на Debian сверяет образ с `/etc/nida/mikopbx-image-pin`,
  который обновляет `nida-update`. Раньше она всегда пропускалась.
- Стенд QEMU запускает ISO, явно указанный в `NIDA_TEST_ISO`. Тест-агент ждёт
  настройку DNS перед `nida-doctor`, выводит имя упавшей проверки и до 240 с
  ждёт результат `doctor-scheduled`.

- `nida-rollback`, `nida-backup` и `nida-update` без аргумента больше не падают;
  раздел на USB находится. Откат проверяет все четыре части снапшота до остановки
  АТС и сохраняет записи разговоров, сделанные после снапшота.
  `nida-update --online` ставит обновления безопасности (раньше был только
  пробный прогон).
- Установка поверх прежней Nida OS проходит (раньше: «pvcreate failed» или
  «Device or resource busy»). Диск с готовой системой помечен в мастере,
  `autoinstall.yaml` стирает её только с `overwrite: yes`. Журнал установки
  остаётся в `/var/log/nida-install.log`.
- `nida-clock`: часы проверяются до старта `wg-box`. Если сервер времени молчит,
  время берётся из ответа портала по HTTPS.
- `nida-esp-sync`: после обновления GRUB загрузчик обновляется и на втором диске
  зеркала. `nida-doctor`: проверки `disk-smart` и `reboot-required`.
- MikoPBX обновлён до `2026.12.32-amd64` (digest `sha256:99ba3c06…`): исправлен
  обрыв связи при перехвате вызова из голосового меню, PHP 8.4.29 с
  исправлениями безопасности. Изменения внесены в те же места, что и для
  `2026.11.1`.
- В Debian-образ добавлен пакет `gpgv`. Без него `nida-update` в 1.4.13
  отклонял любой пакет обновления, в том числе подписанный ключом релиза, с
  сообщением о неверной подписи. Если программы нет, `nida-update` теперь
  пишет об этом. На установленной 1.4.13 перед обновлением:
  `apt-get install gpgv`.

## 1.4.13 (2026-12-30)

- CI `pr-check`: на pull request и push в `master` запускается `make unit`
  (`tests/unit` и `cargo test` в onboard и TUI). Сборка ISO по-прежнему
  только по тегу `v*`.
- После успешного `scripts/test-qemu.sh` удаляются ISO прошлых версий из `dist/`.
  Текущая версия, её суммы и `build/payload` сохраняются.
- MikoPBX обновлён до `2026.11.1-amd64` (digest `sha256:868b61d2…`) с фиксом
  сбоя звука при AES-GCM первым в списке шифров SRTP (issue #95). Изменения
  внесены в манифесты сборки, quadlet, OpenRC и проверки OTA.
- `nida-doctor` запускается по расписанию (issue #87): systemd-таймер на Debian
  (`OnBootSec=2min`, `OnUnitActiveSec=5min`), cron на Alpine. Результат пишется
  в `/var/lib/nida/doctor-last.json` с `checked_at`. В журнал (`-t nida-doctor`)
  отправляются только переходы между статусами (`FAIL`/`WARN` и `RECOVERED`).
- Мастер установки (issue #96): статический IPv4 принимается только с маской
  префикса и шлюзом (TUI, GUI и preflight до разметки диска). В списках языка,
  диска, интерфейса и режима сети Enter продолжает мастер, на экранах TUI есть
  подсказка клавиш, над переключателем `On/Off` указано `SSH:`. На странице
  подтверждения выводятся адрес с маской, шлюз и DNS.
- Финишный экран (issue #96): текст `fin.portal_later` о выводе кода подключения
  после перезагрузки показывается при `PORTAL_SKIP=no`. Раньше проверка файла
  в уже размонтированной целевой системе скрывала этот текст.
- Язык отчёта `nida-doctor` (issue #96): берётся из `NIDA_DOCTOR_LANG`, затем из
  `/etc/nida/lang`, затем из локали. При английском языке `desc`, `hint` и `SUMMARY`
  выводятся по-английски на Debian и на Alpine. В проверках убран `| grep -q`
  под `pipefail`: `nft-policy-drop` больше не получает `SKIP` из-за SIGPIPE.
- `nida-onboard connect` (issue #89): после перезагрузки поднимает туннель, `up`
  ставится только после handshake, служба повторно запускается. `401` считается
  отзывом только при `gone`, для `409` учитывается `Retry-After`. QR рисуется
  полными блоками под шрифт консоли без полублоков. Запросы к хабу по `http://`
  идут только при поднятом `wg-box`, повтор после `401` раз в
  `poll_interval_seconds`. На Alpine day-2 перезапускает службу, запись
  состояния идёт с `fsync`. Публичного ключа подписи портала в образе нет
  (`config/portal-signing-keys.json` отсутствует): без ключа day-2 принимает
  документ по токену ящика. Обязательную проверку ключа включает файл
  `/etc/nida/onboard/portal-key-required`.
- Пароль веб-админа АТС (issue #88): каталоги `/var/spool/mikopbx` имеют режим
  `0700`, база `mikopbx.db*` недоступна group/other, владелец `www` (uid/gid 1011)
  контейнера. Лог контейнера пишется через `k8s-file` в `ctr.log` только для root
  (лимит 10 МБ) вместо journald, потому что баннер MikoPBX выводит `CloudInstanceId`
  с начальным паролем.
- Команда `nida-debug`: собирает локальный архив для поддержки без паролей,
  ключей WG, токенов и sealed-блобов. Пароль не передаётся в аргументах
  командной строки, из журнала удаляются `Authorization: Bearer` и JSON `token`.
- На Alpine служба `nida-onboard-connect` после успешного connect не
  перезапускается каждые 15 с; код выводится на консоль.
- Повреждённый файл ключей подписи портала отклоняется day-2 (ранее считался
  отсутствием ключа).
- DNS из мастера установки (до 2 уникальных IPv4, по умолчанию `9.9.9.9`) задаётся
  и в контейнере MikoPBX (`DNS=` в Quadlet на Debian, `--dns=` в OpenRC на Alpine),
  и на сетевом интерфейсе АТС через REST. После перезагрузки в `/etc/resolv.conf`
  контейнера остаются выбранные адреса вместо встроенных `1.1.1.1`, `8.8.8.8`,
  `77.88.8.8` (issue #94). Проверка `atc-dns-configured` есть в doctor и тест-агенте.
- На Alpine live русский `dialog` использует шрифт Terminus `ter-v16n` из пакета
  `terminus-font` (запасной `UniCyr`), в базовом образе установлен `musl-locales`.
  Если выбранная локаль недоступна в musl, процесс получает `C.UTF-8`, а язык
  интерфейса (`INSTALL_LANG`) остаётся выбранным.
- Не проверено на стенде: живой звонок с AES-GCM первым шифром SRTP на образе
  `2026.11.1` (issue #95) и показ кода подключения на `tty1` при рабочем TPM 2.0
  (на QEMU без TPM клиент не запускает connect, issue #85).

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
