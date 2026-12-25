# Proposal: installer-confirm-tpm

## Why

Экран «Проверка оборудования» уже показывает статус TPM 2.0, а шаг
«Check and confirm» сводку без TPM. Перед стиранием диска оператор
должен видеть тот же факт: модуль готов, непригоден или отсутствует.
Язык сводки — выбранный English или Русский.

Источник правды на время реализации — этот change. As-built после
archive — `docs/specs/`. Wiki не дублирует требования.
`installer-lang-choice` закрыт по задачам и про язык; TPM на confirm
вне его scope.

## What Changes

- Сводка подтверждения (GUI, TUI, dialog) MUST показать статус TPM 2.0
  из уже собранного зонда оборудования, без второго детектора.
- Строки каталогов: ключ `cfm.tpm` (`TPM 2.0: {tpm}`) в `en.json` и
  `ru.json`. Русский каталог остаётся. Дефолт языка English.
- Смысл статуса тот же, что на шаге оборудования: готов, нельзя
  использовать (причина), нет модуля (установку не останавливает).
- Нет TPM не блокирует установку.

## Capabilities

### New Capabilities

- (нет)

### Modified Capabilities

- `gui-installer`: сводка подтверждения включает статус TPM 2.0.

## Impact

- `installer/gui/server.py`, `installer/tui-cursive/src/main.rs`,
  `installer/nida-installer`, `installer/lib/hardware.sh`
- `installer/i18n/en.json`, `installer/i18n/ru.json`
- `tests/unit/test-installer-lang.sh`
- as-built: `docs/specs/gui-installer.md`, `docs/specs/tpm2-runtime.md`,
  `docs/gui-installer.md`, `docs/alpine-installer.md`,
  `docs/installation.md`, README TPM
- скрин `docs/gui-installer/shots/08-confirm.png`

## Non-goals

- Новый зонд TPM или смена полей `nida-probe hardware` / `tpm.json`.
- Стоп установки без TPM 2.0.
- Смена порядка экранов или языка по умолчанию.
- ISO/QEMU в этой сессии: unit + HTML-скрин confirm.
- Закрытие GitHub issues.
