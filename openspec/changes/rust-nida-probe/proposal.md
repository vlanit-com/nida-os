# Proposal: rust-nida-probe

## Why

Обнаружение оборудования, TPM, дисков и сетевых интерфейсов написано на
Bash с вставками awk и Python. Разбор вывода `lsblk` режет модель диска
по пробелам. Это первый шаг переноса системных утилит на Rust
(#141, эпик #138, `docs/adr/0006-rust-system-tools.md`).

Источник правды на время реализации — этот change. As-built —
`docs/specs/rust-nida-probe.md`. Wiki не меняется.

## What Changes

- Cargo workspace `rust/` и crate `rust/nida-probe`.
- `installer/bin/nida-probe` становится бинарником с прежним CLI и JSON.
- Функции обнаружения в `hardware.sh`, `disk.sh` и `network.sh` остаются
  обёртками над бинарником.
- Исправлен разбор модели диска из нескольких слов.
- Бинарник собирается для Debian и Alpine и ставится в live и golden.
- `rust/Cargo.lock` входит в проверку лицензий; fmt, clippy и тесты — в
  `make unit`.

## Capabilities

### New Capabilities

- `nida-probe`: контракт зонда оборудования и его поставка.

### Modified Capabilities

- (нет)

## Impact

`rust/`, `installer/lib/{hardware,disk,network}.sh`, `scripts/build-probe.sh`,
скрипты сборки обоих треков, `scripts/compliance/`, `scripts/run-unit.sh`,
`.github/workflows/pr-check.yml`, `rootfs/nida-test-agent.sh`, unit-тесты.

## Non-goals

- Изменение GUI, TUI и экранов dialog.
- Перенос разметки дисков, настройки сети и `lang.sh`.
- Доставка бинарника на уже установленные системы через OTA.
- Перенос `onboard/` и `installer/tui-cursive/` в workspace `rust/`.
