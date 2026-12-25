# gui-installer (delta)

## MODIFIED Requirements

### Requirement: Master screen sequence

Мастер MUST вести пользователя по экранам в порядке: язык →
оборудование → диск → сеть → система → WireGuard → портал →
подтверждение → прогресс → завершение. Шаги progress/finish не собирают
новые поля конфигурации. Экран языка MUST быть первым collect-шагом.
По умолчанию выбран English.

#### Scenario: Language is first

- **WHEN** открывается интерактивный HTML-мастер
- **THEN** первый экран MUST быть выбором языка
- **AND** English MUST быть выбран по умолчанию

#### Scenario: Alpine dialog language is first

- **WHEN** открывается интерактивный dialog-мастер (Alpine live)
- **THEN** первый экран MUST быть выбором языка
- **AND** English MUST быть выбран по умолчанию

#### Scenario: Hardware follows language

- **WHEN** оператор подтверждает язык и нажимает Далее
- **THEN** следующий экран MUST быть проверка оборудования

#### Scenario: Forward navigation reaches WireGuard after system

- **WHEN** пользователь успешно завершает экран «Система» и нажимает «Далее»
- **THEN** следующий экран MUST быть «WireGuard»

#### Scenario: Confirm follows WireGuard

- **WHEN** пользователь завершает экран WireGuard и портал выключен в реестре
- **THEN** следующий экран MUST быть «Подтверждение» со сводкой, включающей
  состояние WireGuard (вкл/выкл)

#### Scenario: Portal follows WireGuard

- **WHEN** пользователь завершает экран WireGuard и экран портала включён
- **THEN** следующий экран MUST быть «Портал»

#### Scenario: Confirm follows portal

- **WHEN** пользователь завершает экран «Портал», который идёт после WireGuard
- **THEN** следующий экран MUST быть «Подтверждение» со сводкой, включающей
  состояние WireGuard (вкл/выкл) и портала
