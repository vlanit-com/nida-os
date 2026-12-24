# Design

## Context

См. proposal.md. `ready_report()` перечисляет четыре шага apply и не
кладёт `trust`. `start()` пропускает повторный bootstrap только на
OpenRC. Day-2 unit: `After=nida-onboard-bootstrap.service`. Pack
портала содержит `poll_interval_note`; клиентский `PackAgent` это поле
не знает и режет его (`deny_unknown_fields`).

## Goals / Non-Goals

**Goals:** закрыть три клиентских deadlock/контракта и покрыть cargo-тестами.
Портал убирает лишнее поле pack.

**Non-Goals:** ISO в этой сессии; apply в АТС; production enrol.

## Decisions

1. Trust в ready.
   Enrol уже сохранил токен и ключ. Ready без `trust` портал отвергает.
   Добавить `trust` первым в список шагов ready.
   *Альтернатива:* ослабить портал — отвергнута, контракт портала уже
   требует пять шагов.

2. Не стартовать bootstrap из bootstrap.
   Тот же пропуск, что на OpenRC, для systemd-имени unit.
   *Альтернатива:* Type=simple — меняет unit без нужды.

3. Day-2 `--no-block`.
   `systemctl start --no-block` ставит job и не ждёт After.
   OpenRC `rc-service start` оставить: взаимного After как у systemd нет.
   *Альтернатива:* снять After у day-2 — loop и так ждёт ready, но
   порядок boot станет слабее.

4. Pack.
   Поле убрать на портале. Клиент не учит новое поле: allowlist уже
   требование #3049.
   *Альтернатива:* игнорировать unknown — ломает hardening.

## Risks / Trade-offs

- [Старый образ без нового бинаря] → QEMU-регресс только после golden.
- [Портал ещё шлёт note] → клиент отвергнет pack; лаба ждёт #3449.

## Migration Plan

Сначала клиент + портал на lab. Образ 1.4.11 на поле не подключать к
production, пока QEMU-регресс без обходов не зелёный.

## Verify

- `cargo test` в `onboard/`.
- Портал: pack без `poll_interval_note`.
- QEMU — отдельная сессия после бинаря в ISO.
