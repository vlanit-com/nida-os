# Proposal: rust-nida-gui

## Why

Локальный сервер графического мастера написан на Python
(`installer/gui/server.py`). Задача #145 (эпик #138) переносит его на
Rust по `docs/adr/0006-rust-system-tools.md` и
`docs/adr/0007-installer-gui-dialog.md`. Попутно закрываются слабые
места: файл настроек с паролями создавался с правами по умолчанию,
запросы обрабатывались параллельно, повторное подтверждение снова
запускало проверку и запись.

Источник правды на время реализации — этот change. As-built —
`docs/specs/rust-nida-gui.md`. Wiki не меняется: экраны прежние.

## What Changes

- Crate `rust/nida-gui` заменяет `installer/gui/server.py`.
- Ответы старого сервера записаны в fixtures до замены.
- `launch-gui.sh`, `ui-select.sh`, `nida-installer`, сборка и тесты
  используют бинарник `nida-gui`.
- Ограничены права на файл настроек, размер и время запроса; повторный
  запуск установки отклоняется.

## Capabilities

### New Capabilities

- (нет)

### Modified Capabilities

- `gui-installer`: требования к локальному серверу мастера.

## Impact

`rust/`, `installer/gui/`, `installer/lib/ui-select.sh`,
`installer/nida-installer`, скрипты сборки и скриншотов,
`scripts/compliance/`, unit-тесты.

## Non-goals

- Изменение HTML, CSS и работы с `netsurf-fb`.
- Удаление Cursive TUI.
- Перенос `doctor/gui` и `update/gui`.
- Изменение механизма запуска установки и формата настроек.
- Сборка `nida-gui` для замороженного Alpine-трека.
