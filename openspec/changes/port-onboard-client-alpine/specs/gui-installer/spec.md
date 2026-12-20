## ADDED Requirements

### Requirement: Alpine portal copy names the client when it ships

Когда Alpine-образ содержит `nida-onboard`, экран «Портал» и текст
финиша MUST упоминать клиент так же, как Debian. Текст MUST NOT
утверждать, что клиент в Alpine ISO не ставится.

#### Scenario: Alpine portal screen with client in image
- **WHEN** Alpine-установщик показывает шаг портала и клиент есть в образе
- **THEN** подсказка говорит, что клиент уже в образе, и называет `sudo nida-onboard`

#### Scenario: Alpine finish text with client in image
- **WHEN** Alpine-установка завершается и клиент есть в образе
- **THEN** финиш пишет статус skip или wanted и команду `sudo nida-onboard`, без фразы что клиента нет
