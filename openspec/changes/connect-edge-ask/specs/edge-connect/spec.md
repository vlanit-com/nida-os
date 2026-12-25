# Spec Delta

## Purpose

Nida Edge подключается к порталу сам: показывает код, ждёт «Подключить»,
затем поднимает туннель. Приватный ключ не покидает устройство.

## ADDED Requirements

### Requirement: Edge asks with its own public key

Клиент MUST создать ключ WireGuard на устройстве, если его ещё нет.
`POST /api/edge/ask` MUST содержать `public_key`, `request_id`, `model`,
`serial`, `version`. Приватный ключ MUST NOT попадать в запрос, на экран
и в журнал. `request_id` MUST сохраняться до ответа и повторяться при
ретрае.

#### Scenario: Ask body
- **WHEN** connect ещё не получил секрет вопроса
- **THEN** запрос ask содержит публичный ключ и факты устройства и не содержит приватный ключ

### Requirement: Screen shows model serial and code

Пока портал отвечает `waiting` или `expired`, клиент MUST показать на
консоли модель, серийный номер и код из ответа. Код MUST совпадать с
ответом портала.

#### Scenario: Waiting code
- **WHEN** ask вернул `waiting` и код `BCDF 2345`
- **THEN** вывод connect содержит модель, серийный номер и этот код

### Requirement: Poll until a person connects

После секрета клиент MUST вызывать `POST /api/edge/poll` с
`Authorization: Bearer`. `expired` MUST показать новый код. `denied`
MUST начать новый вопрос. До `connected` клиент MUST NOT поднимать
туннель и MUST NOT сохранять токен.

#### Scenario: Expired code
- **WHEN** poll вернул `expired` с новым кодом
- **THEN** на экране новый код, туннель не поднят

#### Scenario: Connected answer
- **WHEN** poll вернул `connected` с именем, токеном и туннелем хаба
- **THEN** клиент пишет ответ на диск, поднимает `wg-box` с адресом из ответа и allowed_ips только до хаба, затем сообщает `POST /api/edge/tunnel`

### Requirement: Tunnel answer is checked

Ответ `connected` MUST быть отвергнут, если адрес или allowed_ips не
IPv4 `/32` из `10.0.0.0/8`, если allowed_ips пускает не только хаб, или
если в ответе есть PrivateKey.

#### Scenario: Default route refused
- **WHEN** connected содержит allowed_ips `0.0.0.0/0`
- **THEN** туннель не пишется, клиент не считает устройство подключённым

### Requirement: Connect secrets are sealed in TPM

Секрет вопроса после `ask` MUST храниться запечатанным в TPM 2.0.
`question.json` MUST NOT содержать сырой секрет. Токен из ответа
`connected` MUST запечатываться до записи ответа на диск.
`connect-answer.json` MUST NOT содержать сырой токен. Если unseal не
удался, клиент MUST NOT читать секрет или токен открытым текстом с
диска и MUST NOT вызывать poll/tunnel с таким значением.

#### Scenario: Poll secret absent from state dir
- **WHEN** ask вернул секрет и TPM пригоден
- **THEN** поиск по каталогу состояния не находит строку секрета, poll всё равно уходит с Bearer

#### Scenario: Connected token absent from answer file
- **WHEN** poll вернул `connected`
- **THEN** `connect-answer.json` не содержит токен, токен лежит в `box_token.sealed`

### Requirement: First boot runs connect when portal is wanted

Если установщик записал `wanted` и ещё нет `state.json`, служба connect
MUST стартовать после сети. Маркер `skipped` MUST NOT запускать connect.
Команда `enrol` MUST остаться рабочей.

#### Scenario: Wanted first boot
- **WHEN** на устройстве есть `wanted` и нет `state.json`
- **THEN** служба connect запускает `nida-onboard connect`

#### Scenario: Skip stays skip
- **WHEN** на устройстве есть `skipped`
- **THEN** connect на загрузке не стартует

### Requirement: Doctor checks onboard connect

`nida-doctor` MUST проверять клиент onboard через общую библиотеку
проверок. Пропуск портала MUST NOT давать FAIL. Ожидание «Подключить»
MUST быть WARN. После ready MUST быть sealed-секреты без сырого токена
и поднятый `wg-box`. Секреты в отчёт MUST NOT попадать.

#### Scenario: Skipped portal
- **WHEN** есть маркер `skipped` и нет `state.json`
- **THEN** проверки туннеля и секретов SKIP, клиент на месте — OK

#### Scenario: Connected box
- **WHEN** есть `state.json` после connect
- **THEN** doctor видит `box_token.sealed` и `wg_private.sealed`, в каталоге нет сырого токена, `wg-box` поднят
