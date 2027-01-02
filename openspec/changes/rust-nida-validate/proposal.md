# Proposal: rust-nida-validate

## Why

Правила проверки настроек установщика повторялись в `network.sh`,
`install-run.sh`, `config-json.sh`, `nida-installer` и `gui/server.py` и
местами расходились (#96). Задача #144 (эпик #138) переносит их в одно
ядро на Rust по `docs/adr/0006-rust-system-tools.md` и
`docs/adr/0007-installer-gui-dialog.md`.

Источник правды на время реализации — этот change. As-built —
`docs/specs/rust-nida-validate.md`. Wiki не меняется.

## What Changes

- Crate `rust/nida-validate`: библиотека с типизированными настройками,
  сведениями о машине и ошибками, плюс CLI.
- GUI, dialog и autoinstall проверяют настройки через этот CLI.
- Повторы правил в Bash и Python удалены, остались тонкие обёртки.
- `config_json_load` получает значения по умолчанию из ядра.
- Бинарник собирается для Debian и Alpine и ставится в live.

## Capabilities

### New Capabilities

- `nida-validate`: единая проверка настроек установки.

### Modified Capabilities

- (нет)

## Impact

`rust/`, `installer/lib/`, `installer/nida-installer`,
`installer/gui/server.py`, `installer/i18n/`, скрипты сборки,
`scripts/compliance/`, unit-тесты.

## Non-goals

- Подключение и удаление Cursive TUI.
- Перенос сервера GUI на Rust (#145).
- Перенос разметки дисков и этапов установки.
- Изменение формата `/run/nida/install-config.json`.
