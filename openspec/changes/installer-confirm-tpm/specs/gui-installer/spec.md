# gui-installer (delta)

## ADDED Requirements

### Requirement: Confirm summary shows TPM 2.0

Сводка шага подтверждения MUST показать статус TPM 2.0, уже собранный
зондом оборудования. Текст MUST быть на выбранном языке установки
(English или Русский). Отсутствие TPM MUST NOT блокировать установку.

#### Scenario: Confirm includes TPM in English

- **WHEN** оператор доходит до шага Check and confirm при языке English
- **THEN** сводка MUST содержать строку TPM 2.0 со статусом зонда

#### Scenario: Confirm includes TPM in Russian

- **WHEN** оператор выбрал Русский и доходит до подтверждения
- **THEN** сводка MUST содержать строку TPM 2.0 на русском

#### Scenario: Missing TPM still allows install

- **WHEN** зонд сообщает, что TPM нет, а оператор на подтверждении
- **THEN** сводка MUST сказать, что TPM 2.0 нет
- **AND** установка MUST оставаться доступной
