## Purpose

Клиент onboard качает pack до туннеля, хранит ключ WireGuard на коробке
и считает коробку готовой только после настоящей проверки подписи,
фиксированных unit и ненулевого handshake.

## ADDED Requirements

### Requirement: Pack is fetched on the enrol HTTPS origin

После успешного enrol клиент MUST запросить `GET /agent/bootstrap-pack`
и `POST /agent/bootstrap-status` на том же публичном HTTPS origin, с
которого шёл enrol, с Bearer box token. Клиент MUST NOT требовать
адрес внутри WireGuard, чтобы скачать pack. `agent_url` из ответа enrol
MAY остаться адресом day-2 после поднятия туннеля. Неудачная загрузка
pack MUST повторяться и MUST NOT стирать токен.

#### Scenario: Pack download before the tunnel
- **WHEN** enrol прошёл по публичному HTTPS и туннеля ещё нет
- **THEN** клиент скачивает pack с того же origin, что enrol, и не обращается к адресу туннеля за pack

#### Scenario: Pack retry keeps token
- **WHEN** pack временно недоступен
- **THEN** клиент повторяет загрузку и сохраняет box token

### Requirement: Box generates the WireGuard key

Клиент MUST создать пару ключей WireGuard на коробке до enrol или в
ходе enrol и MUST отправить на портал только `wg_pubkey`. Приватный
ключ MUST остаться на коробке. Клиент MUST собрать локальный конфиг
WG из своего приватного ключа и публичных полей pack (ключ hub,
endpoint, AllowedIPs, адрес туннеля). Pack, в котором есть приватный
ключ коробки, MUST быть отвергнут.

#### Scenario: Enrol sends only the public key
- **WHEN** клиент выполняет enrol
- **THEN** запрос содержит `wg_pubkey`, и приватный ключ не уходит с коробки

#### Scenario: Pack with box private key refused
- **WHEN** pack содержит приватный ключ WireGuard коробки
- **THEN** bootstrap останавливается и коробка не становится ready

### Requirement: Day-2 desired state fails closed

Клиент MUST применять day-2 документ только после проверки подписи.
Нет `sig` или `key_id`, неизвестный `key_id`, пустой набор закреплённых
ключей или неверная подпись MUST означать отказ применять документ.
Текущее состояние MUST остаться без изменений.

#### Scenario: Unsigned document rejected
- **WHEN** day-2 ответ не содержит `sig`
- **THEN** документ не записывается и не применяется

#### Scenario: Bad signature rejected
- **WHEN** подпись не сходится с закреплённым ключом
- **THEN** документ не применяется

### Requirement: Pack schema and units are closed

Парсер pack schema v1 MUST отклонять неизвестные поля. Клиент MUST NOT
передавать имена unit из pack в `systemctl enable` или `start`.
Включаются и стартуют только unit из фиксированного набора образа:
WireGuard `wg-quick@wg-box` и unit onboard/day-2, которые реально есть
на Nida OS. `vlanit-agent.service` MUST NOT требоваться на Nida OS.
Имя интерфейса WG по-прежнему проходит проверку безопасного набора
символов.

#### Scenario: Unknown pack field refused
- **WHEN** pack содержит поле вне schema v1
- **THEN** bootstrap завершается ошибкой и коробка не ready

#### Scenario: Foreign unit is not enabled
- **WHEN** pack перечисляет `units_enable` с посторонним unit
- **THEN** этот unit не включается и не стартует

#### Scenario: Nida OS bootstrap does not look up vlanit-agent
- **WHEN** bootstrap start идёт на свежей Nida OS
- **THEN** клиент не вызывает enable/start для `vlanit-agent.service`

### Requirement: Ready requires a non-zero handshake

Self-check MUST разобрать вывод latest-handshakes и MUST считать
проверку пройденной только если handshake с peer hub не равен нулю.
Нулевой handshake MUST оставить коробку не ready, с повтором и с
сохранённым токеном. Успешный код выхода `wg` без разбора времени
MUST NOT быть достаточным.

#### Scenario: Zero handshake is not ready
- **WHEN** интерфейс поднят, а latest handshake равен 0
- **THEN** клиент не сообщает ready и повторяет проверку

#### Scenario: Handshake makes ready
- **WHEN** handshake с hub ненулевой и остальные шаги bootstrap прошли
- **THEN** клиент сообщает ready

### Requirement: Production enrol stays on hold

Пока этот change и портальный `remediate-onboard-pack-review` не
приняты, операторская документация MUST запрещать выдачу production
enrol-кодов для Nida OS 1.4.9. Лабораторный и staging портал MAY
использоваться для пробы клиента.

#### Scenario: Cutover note exists
- **WHEN** change ещё не закрыт
- **THEN** в операторских docs записано: не выдавать production-код 1.4.9 до снятия hold

### Requirement: Hardening is covered by automated tests

Каждый сценарий этой спеки MUST иметь автоматический тест crate
(`cargo test` через `scripts/build-onboard.sh`). Тесты MUST использовать
поддельный транспорт и поддельный вывод `wg`, без production-секретов.

#### Scenario: Suite maps scenarios
- **WHEN** прогоняется `cargo test` клиента
- **THEN** есть тесты на pack с origin enrol, отказ pack с PrivateKey, unsigned day-2, лишнее поле pack, чужой unit и handshake 0
