# Tasks: rust-nida-probe

## 1. Подготовка

- [x] 1.1 proposal, design, specs, tasks; `openspec validate rust-nida-probe`
- [x] 1.2 Снять поведение старой реализации в `tests/fixtures/probe/`

## 2. Реализация

- [x] 2.1 Workspace `rust/` и crate `nida-probe`
- [x] 2.2 Заменить логику в `hardware.sh`, `disk.sh`, `network.sh` обёртками
- [x] 2.3 Исправить разбор модели диска

## 3. Сборка и CI

- [x] 3.1 `scripts/build-probe.sh`, подключение к сборке Debian и Alpine
- [x] 3.2 Установка бинарника в live и golden обоих треков
- [x] 3.3 fmt, clippy, `cargo test` в `scripts/run-unit.sh` и `pr-check`
- [x] 3.4 `rust/Cargo.lock` в проверке лицензий
- [x] 3.5 Проверка `nida-probe` в тест-агенте

## 4. Тесты и документация

- [x] 4.1 Обновить unit-тесты
- [x] 4.2 `docs/specs/rust-nida-probe.md`, README, архитектура, CHANGELOG
- [x] 4.3 Прогнать `make unit`

## 5. Образы (отдельная сессия)

- [x] 5.1 `make iso` и QEMU install с TPM (`-smp 2`)
- [x] 5.2 QEMU: повторная установка поверх Nida OS и сценарий mirror
