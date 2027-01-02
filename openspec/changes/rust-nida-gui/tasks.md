# Tasks: rust-nida-gui

## 1. Подготовка

- [x] 1.1 proposal, design, specs, tasks; `openspec validate rust-nida-gui`
- [x] 1.2 Записать ответы `server.py` в `tests/fixtures/gui/`

## 2. Реализация

- [x] 2.1 Crate `nida-gui`: HTTP, разбор YAML, экраны, формы
- [x] 2.2 Права файла настроек, запрет повторного запуска
- [x] 2.3 Сверить с fixtures и удалить `server.py`

## 3. Подключение

- [x] 3.1 `launch-gui.sh`, `ui-select.sh`, `nida-installer`
- [x] 3.2 Сборка, live rootfs, Alpine, `.gitignore`, лицензии
- [x] 3.3 Тесты и `scripts/shot-gui-html.sh`

## 4. Проверка и документация

- [x] 4.1 Тесты на ошибки HTTP, повторный запуск и секреты
- [x] 4.2 `docs/specs/rust-nida-gui.md`, README, архитектура, CHANGELOG
- [x] 4.3 Прогнать `make unit`

## 5. Образы и поле (отдельная сессия)

- [ ] 5.1 `make iso` и QEMU (`-smp 2`): установка через GUI до перезагрузки
- [ ] 5.2 QEMU: запасной интерфейс при сбое GUI
- [ ] 5.3 Полевой прогон `netsurf-fb` (#49)
