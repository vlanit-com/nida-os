# Proposal: rust-nida-doctor-scheduled

## Why

Периодический запуск `nida-doctor` написан на Bash со встроенным Python
и молча работает без блокировки и таймаута, если нет `flock` или
`timeout`. Это третий шаг переноса системных утилит на Rust (#143,
эпик #138, `docs/adr/0006-rust-system-tools.md`).

Источник правды на время реализации — этот change. As-built —
`docs/specs/doctor-scheduled.md`. Wiki не меняется.

## What Changes

- Второй бинарник `nida-doctor-scheduled` в crate `rust/nida-doctor`.
- `/usr/local/sbin/nida-doctor-scheduled` на Debian становится бинарником
  с прежними расписанием, форматом отчёта и уведомлениями.
- Bash-скрипт переносится без изменений в `rootfs/alpine/`.
- Проверка `nida-doctor-scheduled-rust` в тест-агенте.

## Capabilities

### New Capabilities

- (нет)

### Modified Capabilities

- `nida-doctor`: добавляется контракт периодического запуска.

## Impact

`rust/nida-doctor`, `rootfs/`, `scripts/build-rust.sh`, `scripts/build.sh`,
`scripts/10-golden-rootfs.sh`, путь в `scripts/alpine/10-golden-rootfs.sh`,
`rootfs/nida-test-agent.sh`, unit-тесты и документация.

## Non-goals

- Отправка отчёта на портал (#140).
- Сборка под musl и изменения Alpine-трека.
- Изменение расписания, формата отчёта и правил уведомлений.
- Доставка бинарника на уже установленные системы через OTA.
