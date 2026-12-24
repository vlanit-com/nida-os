# Spec Delta

## Purpose

Debian-коробка после enrol доходит до bootstrap-ready: портал принимает ready, systemd не блокирует oneshot, повторная загрузка поднимает WG.

## ADDED Requirements

### Requirement: Ready report includes trust

После успешного enrol и прохождения wireguard, agent, start и self_check клиент MUST отправить bootstrap-status `ready` со всеми шагами `trust`, `wireguard`, `agent`, `start`, `self_check` с `ok: true`.

#### Scenario: Portal accepts ready
- **WHEN** bootstrap завершился успешно
- **THEN** ready-отчёт содержит шаг `trust` с `ok: true` вместе с остальными шагами apply

### Requirement: Bootstrap does not start its own unit

Процесс bootstrap MUST NOT запускать unit bootstrap (`nida-onboard-bootstrap.service` на systemd, `nida-onboard-bootstrap` на OpenRC). Enable этого unit MAY выполняться.

#### Scenario: Systemd bootstrap start step
- **WHEN** на Debian шаг start поднимает фиксированные unit
- **THEN** клиент не вызывает start для `nida-onboard-bootstrap.service`

#### Scenario: OpenRC bootstrap start step
- **WHEN** на Alpine шаг start поднимает фиксированные unit
- **THEN** клиент не вызывает start для `nida-onboard-bootstrap`

### Requirement: Day-2 start does not block bootstrap oneshot

Старт day-2 из процесса bootstrap MUST NOT ждать, пока unit day-2 станет active, если day-2 объявлен After bootstrap. Иначе oneshot и day-2 ждут друг друга.

#### Scenario: Boot after ready
- **WHEN** уже ready коробка загружается и bootstrap восстанавливает WG из кэша
- **THEN** bootstrap oneshot завершается, day-2 стартует после него, система не остаётся в starting из-за этих двух unit

### Requirement: Pack without poll_interval_note

Клиент MUST разбирать pack schema v1 без поля `poll_interval_note`. Pack с этим полем MUST быть отвергнут как неизвестное поле.

#### Scenario: Live pack without the note
- **WHEN** портал отдаёт pack без `poll_interval_note`
- **THEN** клиент принимает pack и продолжает bootstrap
