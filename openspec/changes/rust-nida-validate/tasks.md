# Tasks: rust-nida-validate

## 1. Подготовка

- [x] 1.1 proposal, design, specs, tasks; `openspec validate rust-nida-validate`
- [x] 1.2 Собрать перечень правил и снять поведение старой проверки сети

## 2. Реализация

- [x] 2.1 Crate `nida-validate`: контракт, правила, CLI
- [x] 2.2 Обёртки в `installer/lib/` и сбор сведений о машине
- [x] 2.3 Подключить dialog, autoinstall и GUI, удалить повторы правил
- [x] 2.4 В dialog проверять `vg0` после выбора зеркала

## 3. Сборка

- [x] 3.1 `scripts/build-rust.sh`, live rootfs Debian и Alpine, `.gitignore`
- [x] 3.2 Проверка лицензий

## 4. Тесты и документация

- [x] 4.1 Негативные fixtures и проверка, что установка не стартует
- [x] 4.2 `docs/specs/rust-nida-validate.md`, README, архитектура, CHANGELOG
- [x] 4.3 Прогнать `make unit`

## 5. Образы (отдельная сессия)

- [x] 5.1 `make iso` и QEMU (`-smp 2`): профили autoinstall и mirror ставятся
- [x] 5.2 QEMU: негативные сценарии Т7
- [ ] 5.3 QEMU: static-сеть доступна после перезагрузки
- [ ] 5.4 QEMU: ошибки GUI и dialog совпадают
