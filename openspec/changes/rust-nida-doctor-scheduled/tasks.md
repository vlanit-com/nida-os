# Tasks: rust-nida-doctor-scheduled

## 1. Подготовка

- [x] 1.1 proposal, design, specs, tasks; `openspec validate rust-nida-doctor-scheduled`
- [x] 1.2 Снять поведение старой реализации в `tests/fixtures/doctor-scheduled/`

## 2. Реализация

- [x] 2.1 Бинарник `nida-doctor-scheduled` в crate `rust/nida-doctor`
- [x] 2.2 Перенести Bash-скрипт в `rootfs/alpine/`

## 3. Сборка

- [x] 3.1 Подключить бинарник в `scripts/build-rust.sh`, `scripts/build.sh` и golden
- [x] 3.2 Проверка `nida-doctor-scheduled-rust` в тест-агенте

## 4. Тесты и документация

- [x] 4.1 Перевести unit-тесты на бинарник
- [x] 4.2 `docs/specs/doctor-scheduled.md`, README, архитектура, CHANGELOG
- [x] 4.3 Прогнать `make unit`

## 5. Образы (отдельная сессия)

- [x] 5.1 `make iso` и QEMU install (`-smp 2`): `doctor-scheduled` и `nida-doctor-scheduled-rust`
- [x] 5.2 QEMU: запуск по таймеру, журнал и файл после деградации и восстановления
