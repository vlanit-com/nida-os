## Purpose

Секреты после авторизации на портале хранятся в TPM 2.0, а не открытым
текстом на диске, и без успешного unseal коробка не ходит на портал.

## ADDED Requirements

### Requirement: Box token is sealed after enrol

После успешного enrol клиент MUST запечатать box token в TPM 2.0.
`state.json` MUST хранить несекретные поля и MUST NOT содержать сырой
токен. Unseal MUST выполняться только для запросов onboard (pack,
status, day-2). Enrol-код MUST NOT сохраняться: он потрачен при
авторизации.

#### Scenario: Token absent from state dir
- **WHEN** enrol завершился и TPM 2.0 пригоден
- **THEN** поиск по каталогу состояния onboard не находит строку box token

#### Scenario: Day-2 still authenticates after reboot
- **WHEN** коробка перезагружена и TPM unseal успешен
- **THEN** day-2 запрос уходит с тем же box token

### Requirement: On-box WireGuard private key is sealed

Когда приватный ключ WireGuard создан на коробке, клиент MUST хранить
его запечатанным в TPM 2.0 так же, как box token. Открытый ключ MAY
оставаться обычным текстом.

#### Scenario: Private key not left in the clear
- **WHEN** bootstrap поднял туннель и TPM пригоден
- **THEN** постоянная копия приватного ключа на диске запечатана, а незапечатанный ключ для `wg-quick` допускается только во временном файле с режимом 0600 на время работы интерфейса

### Requirement: No plaintext fallback

Если `/etc/nida/tpm.json` говорит `usable=false`, TPM недоступен или
unseal не удался, клиент MUST NOT записать box token или приватный ключ
WG открытым текстом и MUST NOT ходить на портал с токеном, скопированным
с диска. Состояние MUST остаться не ready для портальных вызовов.

#### Scenario: Unseal failure does not use a disk token
- **WHEN** unseal не удался
- **THEN** клиент не читает сырой токен из state и не вызывает portal API

#### Scenario: No TPM does not write a clear token
- **WHEN** TPM 2.0 непригоден
- **THEN** после попытки enrol/seal сырой box token не появляется в каталоге состояния

### Requirement: Unseal policy is documented

Документация MUST сказать, переживает ли unseal обычную перезагрузку и
что происходит после обновления прошивки или ОС. Политика PCR, если
используется, MUST быть описана там же.

#### Scenario: Operator docs state reboot behaviour
- **WHEN** change реализован
- **THEN** `docs/onboard.md` описывает unseal после reboot и отказ после смены, которая ломает политику

### Requirement: Seal is covered by tests

Автотесты MUST подменять TPM. После enrol тест MUST проверить, что в
каталоге состояния нет строки токена. QEMU со swtpm MAY дополнять
проверку и MUST NOT быть единственным доказательством.

#### Scenario: Mock TPM unit test
- **WHEN** прогоняется набор тестов клиента
- **THEN** тест с поддельным TPM подтверждает отсутствие сырого токена в state после enrol
