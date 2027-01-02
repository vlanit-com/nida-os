# Proposal: rust-nida-doctor

## Why

`nida-doctor` и общая библиотека проверок `rootfs/lib-checks.sh` написаны
на Bash. Конвейеры под `pipefail` уже давали ложные статусы (#73, #96),
а для JSON и разбора `tpm.json` нужен Python. Это второй шаг переноса
системных утилит на Rust (#142, эпик #138,
`docs/adr/0006-rust-system-tools.md`).

Источник правды на время реализации — этот change. As-built —
`docs/specs/rust-nida-doctor.md`. Wiki не меняется.

## What Changes

- Crate `rust/nida-doctor` с проверками Debian, каталогом RU/EN и CLI.
- `/usr/local/sbin/nida-doctor` на Debian становится бинарником с прежними
  опциями, форматами и кодами возврата.
- `rootfs/lib-checks.sh` → `/opt/nida/lib/checks.sh` становится тонким
  адаптером для тест-агента и поиска OTA-пакетов в GUI.
- Bash-реализация переносится без изменений в `rootfs/alpine/` и нужна
  только замороженному Alpine-треку.
- `scripts/build-rust.sh` обобщается в `scripts/build-rust.sh`.
- `apt-upgradable` больше не запускает `apt-get update`.

## Capabilities

### New Capabilities

- `nida-doctor`: контракт диагностики здоровья и её поставка.

### Modified Capabilities

- (нет)

## Impact

`rust/`, `rootfs/`, `scripts/build-rust.sh`, `scripts/build.sh`,
`scripts/10-golden-rootfs.sh`, пути в `scripts/alpine/`,
`scripts/compliance/`, `compliance/crate-licenses.json`,
`rootfs/nida-test-agent.sh`, unit-тесты и документация.

## Non-goals

- Перенос веток OpenRC/apk и сборка `nida-doctor` под musl.
- Перенос `nida-doctor-scheduled` (#143) и backend GUI.
- Новые проверки и исправление кодов возврата внешних команд.
- Доставка бинарника на уже установленные системы через OTA.
