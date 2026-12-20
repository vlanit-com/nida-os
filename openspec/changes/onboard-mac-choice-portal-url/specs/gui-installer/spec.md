## MODIFIED Requirements

### Requirement: Master screen sequence

Мастер MUST вести пользователя по экранам в порядке: оборудование →
диск → сеть → система → WireGuard → портал → подтверждение → прогресс →
завершение. Шаги progress/finish не собирают новые поля конфигурации.

#### Scenario: Forward navigation reaches WireGuard after system

- **WHEN** пользователь успешно завершает экран «Система» и нажимает «Далее»
- **THEN** следующий экран MUST быть «WireGuard»

#### Scenario: Confirm follows WireGuard

- **WHEN** пользователь завершает экран «Портал», который идёт после WireGuard
- **THEN** следующий экран MUST быть «Подтверждение» со сводкой, включающей
  состояние WireGuard (вкл/выкл) и портала

#### Scenario: Portal follows WireGuard

- **WHEN** пользователь завершает экран WireGuard
- **THEN** следующий экран MUST быть «Портал»

## ADDED Requirements

### Requirement: Portal URL default on the portal screen

Экран «Портал» MUST подставлять адрес `https://portal.nida.ae/` в поле
адреса. Оператор MUST мочь заменить адрес вручную. Пустое поле при
записи на установленную систему MUST сохранять дефолтный адрес.

#### Scenario: Default URL shown

- **WHEN** оператор открывает экран «Портал» и не менял адрес
- **THEN** поле адреса содержит `https://portal.nida.ae/`

#### Scenario: Manual URL kept

- **WHEN** оператор вводит другой адрес портала
- **THEN** установщик сохраняет введённый адрес
