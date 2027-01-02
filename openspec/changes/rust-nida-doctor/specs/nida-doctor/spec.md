# nida-doctor (delta)

## ADDED Requirements

### Requirement: Прежний контракт nida-doctor

`nida-doctor` MUST сохранять ID и порядок проверок, статусы
`OK`/`FAIL`/`SKIP`/`WARN`, опции `--json`, `--quiet`, `--fix-hints`,
`--gui`, `--help`, языки RU/EN и коды возврата 0, 1 и 2.

#### Scenario: Неизвестная опция

- **WHEN** `nida-doctor` вызван с неизвестной опцией
- **THEN** в stderr выводится сообщение об ошибке и код возврата равен 2

#### Scenario: Только предупреждения

- **WHEN** среди результатов есть `WARN` и нет `FAIL`
- **THEN** `result` в JSON равен `WARN`, а код возврата равен 0

#### Scenario: Запуск GUI

- **WHEN** `nida-doctor --gui` вызван и `/opt/nida/doctor/launch-gui.sh` исполняем
- **THEN** управление передаётся этому запускателю
- **AND** при его отсутствии код возврата равен 2

### Requirement: Ожидаемые состояния дают WARN

Ожидание синхронизации NTP при активном `systemd-timesyncd`, ожидающие
security-обновления и выпавший диск зеркала MUST давать `WARN`.

#### Scenario: Выпал диск зеркала

- **WHEN** `lvs` сообщает `raid1` и непустой `lv_health_status`
- **THEN** `lvm-mirror-health` при каждом запуске возвращает `WARN`
- **AND** описание сообщает об отсутствии диска

### Requirement: Общие проверки через адаптер

`/opt/nida/lib/checks.sh` MUST предоставлять `CHECK_GROUPS`,
`check_<id>`, `desc_<id>`, `hint_<id>` и `ota_list_usb_packages`,
вызывая бинарник `nida-doctor`, без собственной логики проверок.

#### Scenario: Тест-агент

- **WHEN** тест-агент выполняет `check "<id>" lib`
- **THEN** результат вычисляет тот же бинарник, что строит отчёт

### Requirement: Диагностика не меняет систему

Проверки MUST NOT изменять конфигурацию, службы и индекс пакетов.

#### Scenario: Ожидающие обновления

- **WHEN** выполняется `apt-upgradable`
- **THEN** используется текущий индекс apt без `apt-get update`

### Requirement: Поставка бинарника

Сборка Debian MUST собрать `nida-doctor` и остановиться, если бинарника
нет. Crate MUST учитываться проверкой лицензий.

#### Scenario: Проверка на устройстве

- **WHEN** тест-агент работает на Debian
- **THEN** проверка `nida-doctor-rust` подтверждает, что адаптер вызывает бинарник
