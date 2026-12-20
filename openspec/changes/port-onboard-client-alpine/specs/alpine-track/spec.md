## ADDED Requirements

### Requirement: Alpine ISO includes the portal client

Alpine-track ISO MUST ставить клиент `nida-onboard` в golden и в
установленную систему. Установщик Alpine MUST писать skip или wanted и
`portal-url` так же, как Debian-установщик. Установщик MUST NOT
логировать, что клиент в Alpine ISO не ставится.

#### Scenario: Skip marker on Alpine autoinstall default
- **WHEN** Alpine-установка идёт с пропуском портала по умолчанию
- **THEN** на целевой системе есть `/etc/nida/onboard/skipped` и `/etc/nida/onboard/portal-url`

#### Scenario: Wanted marker when portal is chosen
- **WHEN** оператор Alpine выбирает настройку портала после установки
- **THEN** на целевой системе есть `/etc/nida/onboard/wanted` и нет skip-маркера

#### Scenario: Install log does not deny the client
- **WHEN** Alpine-установщик настраивает портал
- **THEN** журнал не содержит отказ «клиент nida-onboard в Alpine ISO не ставится»
