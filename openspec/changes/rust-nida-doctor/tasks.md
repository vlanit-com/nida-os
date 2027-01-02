# Tasks: rust-nida-doctor

## 1. Подготовка

- [x] 1.1 proposal, design, specs, tasks; `openspec validate rust-nida-doctor`
- [x] 1.2 Снять поведение старой реализации в `tests/fixtures/doctor/`

## 2. Реализация

- [x] 2.1 Crate `rust/nida-doctor`: проверки, каталог RU/EN, CLI
- [x] 2.2 Перенести Bash-реализацию в `rootfs/alpine/`
- [x] 2.3 Адаптер `rootfs/lib-checks.sh`

## 3. Сборка

- [x] 3.1 Обобщить `scripts/build-rust.sh` в `scripts/build-rust.sh`
- [x] 3.2 Установка бинарника и адаптера в golden Debian
- [x] 3.3 Crate в проверке лицензий
- [x] 3.4 Проверка `nida-doctor-rust` в тест-агенте

## 4. Тесты и документация

- [x] 4.1 Перевести unit-тесты на бинарник
- [x] 4.2 `docs/specs/rust-nida-doctor.md`, README, архитектура, доки doctor, CHANGELOG
- [x] 4.3 Прогнать `make unit`

## 5. Образы (отдельная сессия)

- [x] 5.1 `make iso` и QEMU install с TPM (`-smp 2`)
- [x] 5.2 QEMU: сценарий mirror с выпадением диска
- [x] 5.3 QEMU: сценарий OTA
