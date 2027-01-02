# Правила проекта Nida OS

Инструкции для агента/разработчика. Always-on — этот файл. Детали по
подсистемам: `docs/agent/` (читать по таблице ниже; **не** автозагрузка).

## Карта источников

| Нужно | Куда |
|---|---|
| Термины | `CONTEXT.md` |
| Установщик / GUI / UI-доки | `docs/agent/installer-gui.md` |
| CI / релиз / теги / CHANGELOG | `docs/agent/release-ci.md` |
| Какие тесты запускать, гейт merge | `docs/agent/verification.md` |
| OpenSpec change / validate | `docs/agent/openspec.md` |
| Learned / continual-learning | `docs/agent/memory.md` |
| Пауза / смена агента | `docs/agent/checkpoint.template.md` → `openspec/changes/<id>/checkpoint.md` |
| As-built спеки | `docs/specs/` |
| Принятые OpenSpec specs | `openspec/specs/` |
| Полевая/wiki дока | wiki проекта (не дублировать сюда) |

## Обязательное

1. **Документируем настройки устройства** (Golden Image, установщик,
   контейнер, сетевые/системные службы) в тот же коммит или сразу после:
   README («Системные настройки по умолчанию») · спека `docs/specs/`
   (корень → решение → отклонённые → проверка) · `docs/architecture.md`
   при затронутых разделах · ADR при hard-to-reverse + surprising
   trade-off. Формат: что · значение · файл на устройстве · как
   проверяется. Спека → **as-built**.
2. **В git нет бинарников пакетов:** `tools/fetch-tools.sh` + манифест;
   PNG/PF2 и т.п. — генерация при сборке из SVG/скриптов.
3. **Тест-агент** — единый источник id-проверок: новая функциональность →
   проверка агента (одна фича — одна проверка).
4. **Установщик (кроме бампа версии)** — через OpenSpec; во время
   реализации главный источник — `openspec/changes/<id>/`. См.
   `docs/agent/openspec.md`.
5. **Релизные инварианты** (детали — `docs/agent/release-ci.md`): тег и
   артефакты релиза не переписывать; ISO с тега через CI; GPG-проверка
   checksums обязательна; версию бампить везде до тега; CHANGELOG-секция
   до тега, без нейрослопа.
6. **Параллельная работа:** фичи в своей ветке/worktree; не ломать чужой
   master и чужую сборку образа.

## Ponytail (анти-овер-инжиниринг)

Уроки аудита 2026-11-14 (#21–#28):

- Каждый конфиг — с потребителем; мёртвые ключи не копить
  (`config/build.yaml` / `installer.*` — место дефолтов).
- Нет мёртвого кода: символ + вызов; перед коммитом `grep` на имя.
- Нет артефактов в git (`__pycache__`, отчёты, `build/`, `dist/` — gitignore).
- Нет дублей логики: на втором появлении — общий модуль.
- Нет настроек «на вырост»; YAGNI: «что ломается, если удалить?»
- Раз в квартал — ponytail-audit → issue `tech-debt`.

## Сессии и проверки

- Один чат ≈ один эпик (OpenSpec/implement **или** ISO/QEMU **или**
  docs/wiki). Длинный verify — отдельная сессия; состояние — checkpoint.
- Матрица проверок и гейт merge: `docs/agent/verification.md`. Docs-only → без
  `make iso`/QEMU. Код: `make unit`, CI `pr-check` до merge.

## Learned User Preferences

- GUI-установщик: HTML+FB primary; Cursive TUI затем dialog — запасные;
  `nida.ui=` только принудительно.
- UI править в `installer/gui/` / `doctor/gui/` / `update/gui/`
  (+fallback при нужде); скрины после UI; doctor и OTA-GUI — один стиль.
- Формы: одна вертикаль полей; схемы дисков не ломать колонки.
- Wiki/user docs установки — под GUI-мастер; текст+скрины вместе.
- Ответы агента: просто и понятно, без нейрослопа. Факт, что сделано,
  что осталось. Без штампов, воды и «важно отметить».
- Контур, роли, skills и субагенты — не каждый ход. Только по запросу
  или если без них задачу нельзя закрыть. Обычный вопрос — без контура.
- Тесты образов в QEMU: два ядра (`-smp 2`).

Правила записи/prune: `docs/agent/memory.md`. **Не** писать сюда текущую
git-ветку или одноразовый статус задачи.

## Learned Workspace Facts

- Контракт установщика: `/run/nida/install-config.json`, `nida-probe`,
  `install-run.sh`; GUI `installer/gui/` + `rust/nida-gui`; TUI `installer/tui-cursive/`.
  Probe ifaces: не `| python3 <<` (heredoc съедает stdin) — через env
  (`IFACES_RAW`); спека `docs/specs/field-tui-disk-64.md`.
- Экраны: `installer/screens.yaml`; брендинг: `installer/branding/<profile>/`
  (`NIDA_BRANDING`).
- OpenSpec установщика: `openspec/changes/` → archive → `openspec/specs/`.
- `make iso` в worktree: нужен реальный `build/payload` (symlink часто
  не виден в docker-mount).
- TUI-сборка: `scripts/build-tui.sh` → `installer/bin/nida-tui`
  (хост: docker `rust:1.85-bookworm`; внутри `nida-build:1.2+`: apt cargo;
  `build.sh` hard-fail без бинаря).
- netsurf-fb: Debian без surface `linux` → `sdl`+`SDL_VIDEODRIVER=fbcon`
  (`installer/lib/netsurf-fb.sh`: chvt/SDL_FBDEV, лог
  `/run/nida/gui-netsurf.log`, grace+retry); смерть browser → fallback
  TUI/dialog. QEMU headless часто без устойчивого netsurf — виден TUI,
  primary на железе остаётся HTML.
- Галереи UI: installer `docs/gui-installer.md` + `shots/`; doctor
  `docs/doctor-gui.md` + `shots/`; OTA `docs/update-gui.md` + `shots/`;
  установка `docs/installation.md`.
- Doctor: CLI, проверки и строки RU/EN в `rust/nida-doctor` + GUI
  `doctor/gui/` (`nida-doctor --gui`); `rootfs/lib-checks.sh` — адаптер,
  Bash-версия для Alpine в `rootfs/alpine/` (язык из `/etc/nida/lang`);
  pending NTP / apt-security → WARN (не FAIL); кнопка OTA →
  `nida-update --gui`, иначе CLI на консоли; OTA GUI `update/gui/`
  (токены `#0a0a0a` / `#6D9B0A`, как у doctor).
- Pin MikoPBX и версия ОС: только `config/build.yaml` (`mikopbx.image`,
  `distro.version`), чтение — `scripts/versions-common.sh`; OTA-спека `docs/specs/ota-update.md`.
- ISO slim: `scripts/slim-rootfs.sh` (locale/doc/plymouth; из golden/live
  rootfs hooks).
- Plymouth без железа: QEMU burst PPM / `virtio-vga` —
  `docs/specs/1.3.2-plymouth-verify.md`.
- Часовой пояс: дефолт мастера `Asia/Dubai`; в NIDA-ENV —
  `TZ` + `PBX_TIMEZONE` (DockerCloud → `PBXTimezone` с первого старта);
  `nida-atc-password-heal` при stop mikopbx → exit 0 (без degraded);
  спека `docs/specs/field-tz-heal-18-45.md`.
