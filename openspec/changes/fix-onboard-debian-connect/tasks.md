# Tasks

## 1. OpenSpec

- [x] 1.1 proposal, design, delta spec, tasks; `openspec validate fix-onboard-debian-connect`

## 2. Client

- [x] 2.1 Ready-отчёт включает `trust`; cargo test проверяет список шагов
- [x] 2.2 Bootstrap не стартует свой unit на systemd и OpenRC; cargo test на имена
- [x] 2.3 Day-2 на systemd стартует с `--no-block`; cargo test на аргументы start

## 3. Portal and docs

- [x] 3.1 Портал не кладёт `poll_interval_note` в pack; тест pack это проверяет (#3449)
- [x] 3.2 `docs/onboard.md`: ready на портале и повторный boot без зависания unit

## 4. Verify

- [x] 4.1 `cargo test` в `onboard/` зелёный
- [ ] 4.2 QEMU-регресс подключения без обходов — отдельная сессия после бинаря в ISO
