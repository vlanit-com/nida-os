# Proposal

## Why

Регресс Debian ISO 1.4.11 на QEMU с локальным порталом: enrol проходит,
дальше коробка не становится ready. Pack с лишним полем клиент отвергает
по уже принятому allowlist. На systemd bootstrap стартует свой unit,
ready-отчёт без `trust` портал не принимает, после ребута bootstrap и
day-2 ждут друг друга.

Источник правды на время реализации — этот change. Wiki не дублирует
требования. Задачи: nida-os #83, портал #3449.

## What Changes

- Ready-отчёт MUST включать шаг `trust` (enrol уже прошёл).
- На systemd bootstrap MUST NOT стартовать `nida-onboard-bootstrap.service`
  из процесса bootstrap. Enable юнита остаётся.
- Старт day-2 из bootstrap MUST NOT ждать окончания oneshot
  (`systemctl start --no-block`), иначе `After=nida-onboard-bootstrap`
  даёт взаимную блокировку на каждой загрузке.
- Портал (отдельный репозиторий, #3449): убрать `poll_interval_note`
  из pack. Клиент по-прежнему отвергает неизвестные поля.

## Capabilities

### New Capabilities

- `onboard-debian-connect`: ready с `trust`, без self-start bootstrap на
  systemd, day-2 без блокировки oneshot.

### Modified Capabilities

- нет в `openspec/specs/` (поведение клиента ещё не заархивировано).

## Impact

- `onboard/src/bootstrap.rs` и cargo-тесты
- `docs/onboard.md` — проверка после enrol
- Портал: `portal/backend/app/bootstrap.py` в репозитории портала
- Проверка: `cargo test`; QEMU-регресс подключения — отдельная сессия
  после бинаря в образе

## Non-goals

- Применение day-2 документа в АТС.
- Включение `PORTAL_ENROL_MAC`.
- Слияние портального PR #3042.
- Выдача production enrol-кодов.
- Пересборка ISO в этой сессии, пока нет команды на образ.
