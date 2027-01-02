# nida-validate (delta)

## ADDED Requirements

### Requirement: Единая проверка настроек

GUI, dialog и autoinstall MUST проверять настройки через `nida-validate`.
Одни и те же настройки MUST давать одну и ту же ошибку во всех путях.

#### Scenario: Адрес без маски

- **WHEN** для static указан адрес `10.77.0.13`
- **THEN** GUI, dialog и autoinstall сообщают ошибку `net.addr_cidr`

#### Scenario: Запрещённый диск

- **WHEN** выбранного диска нет в списке кандидатов
- **THEN** проверка возвращает ошибку `val.disk_forbidden`

### Requirement: Проверка без изменения системы

Библиотека MUST получать сведения о машине на вход и MUST NOT размечать
диски. При ошибке проверки или сбое бинарника установка MUST NOT начинаться.

#### Scenario: Неполные настройки

- **WHEN** в настройках нет пароля администратора
- **THEN** сеть live не меняется и разметка не начинается

### Requirement: Контракт и секреты

Формат `/run/nida/install-config.json` MUST сохраниться. Тексты ошибок
MUST браться из `installer/i18n/`. Пароли MUST NOT попадать в аргументы
команд, журнал и тексты ошибок.

#### Scenario: Короткий пароль

- **WHEN** пароль короче 8 символов
- **THEN** ошибка `sys.pass_short` не содержит введённого пароля

### Requirement: Поставка бинарника

Сборка MUST остановиться, если `nida-validate` не собран.

#### Scenario: Live-образ

- **WHEN** собран live rootfs
- **THEN** бинарник лежит в `/opt/nida/installer/bin/nida-validate`
