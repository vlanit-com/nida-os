# nida-probe (delta)

## ADDED Requirements

### Requirement: Прежний контракт nida-probe

`nida-probe` MUST принимать команды `hardware`, `disks`, `ifaces`, `version`
и возвращать JSON с прежними ключами и типами. Тексты MUST браться из
`installer/i18n/*.json` на выбранном языке.

#### Scenario: Неизвестная команда

- **WHEN** `nida-probe` вызван без команды или с неизвестной командой
- **THEN** в stderr выводится `usage: nida-probe hardware|disks|ifaces|version`
- **AND** код возврата равен 2

#### Scenario: Язык запоминается

- **WHEN** выполнен публичный вызов `nida-probe` и `/run/nida` доступен на запись
- **THEN** выбранный язык записан в `/run/nida/lang`

### Requirement: Bash-обёртки без второй копии логики

Прежние имена функций обнаружения MUST сохраниться как обёртки над
бинарником и выставлять те же глобальные переменные `HW_*`.

#### Scenario: Установленная система

- **WHEN** firstboot вызывает `tpm_status_json` из `/opt/nida/lib/hardware.sh`
- **THEN** обёртка запускает `/opt/nida/bin/nida-probe`
- **AND** `reason` содержит прежнюю английскую запасную строку

### Requirement: Модель диска целиком

Список дисков MUST содержать полное название модели и правильный транспорт.

#### Scenario: Модель из нескольких слов

- **WHEN** `lsblk` сообщает модель `Samsung SSD 870` и транспорт `sata`
- **THEN** `model` равен `Samsung SSD 870`, `tran` равен `sata`

### Requirement: Поставка бинарника

Сборка Debian и Alpine MUST собрать `nida-probe` и остановиться, если
бинарника нет. `rust/Cargo.lock` MUST проверяться на лицензии.

#### Scenario: Проверка на устройстве

- **WHEN** тест-агент работает на установленной системе
- **THEN** проверка `nida-probe` подтверждает, что бинарник отвечает через обёртку
