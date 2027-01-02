# Pack: установщик (GUI / TUI fallback)

Читать при работе с `installer/`, `docs/gui-installer*`, wiki установки,
экранами/брендингом.

## Primary / fallback

- **Primary:** HTML + FB-браузер (`installer/gui/`, обычно `netsurf-fb`).
- **Fallback:** Cursive TUI (`installer/tui-cursive/` → `installer/bin/nida-tui`).
- **dialog / whiptail / newt** — не primary (переходный fallback).
- Принудительно: kernel cmdline `nida.ui=gui|tui|dialog`.
- Язык: GRUB первым English, второй пункт Русский; первый экран мастера
  показывает оба пункта, дефолт English; `nida.lang=en|ru` только предвыбор.
- Alpine live: dialog (`nida.ui=dialog`), тот же первый экран языка;
  locale live `C.UTF-8`. Галерея: `docs/alpine-installer.md`.
- Источник требований при изменении установщика (кроме бампа версии):
  OpenSpec → см. [openspec.md](openspec.md).

## Контракт

- Конфиг: JSON `/run/nida/install-config.json`.
- Probe: `installer/bin/nida-probe` (исходники `rust/nida-probe`); раннер: `installer/lib/install-run.sh`.
- Сервер GUI: `installer/bin/nida-gui` (исходники `rust/nida-gui`). После
  правки HTML или `installer/i18n` обновить `tests/fixtures/gui/expected/`
  (`docs/specs/rust-nida-gui.md`).
- Проверка настроек: только `rust/nida-validate`, из Bash через
  `install_validate` (`installer/lib/validate.sh`).
- Реестр экранов: `installer/screens.yaml` (добавление/выключение шагов).
- Брендинг: `installer/branding/<profile>/`, переключение `NIDA_BRANDING`.

## UI и документация

- Править реальный UI в `installer/gui/` (и fallback при затронутом потоке),
  не только скрины/доки. После UI — переснять скрины.
- Поля форм: одна вертикаль контролов; не уводить далеко вправо; схемы
  дисков не ломать колонки полей.
- Пользовательские доки/wiki под **GUI-мастер** (не старый dialog-only):
  текст и скрины обновлять вместе.
- Галерея: `docs/gui-installer.md` + `docs/gui-installer/shots/`.
- Пользовательская установка: `docs/installation.md`.
- Wiki: [Home](https://github.com/vlanit-com/nida-os/wiki) —
  Quick-Start, Installation-Screens, Branding, Runbooks и др.

## Сборка TUI / payload в worktree

- TUI: `scripts/build-tui.sh` (Docker `rust:1.85-bookworm`) →
  `installer/bin/nida-tui`.
- Для `make iso` в worktree нужен **реальный** `build/payload` (symlink на
  payload другого checkout часто не виден в docker-mount).

## Проверки

Матрица — [verification.md](verification.md). ISO/QEMU — отдельная сессия
агента, не смешивать с чисто доксовой работой.
