# nida-doctor Specification

## Purpose

Диагностика установленной системы (`nida-doctor`): выбор языка отчёта по настройке установки (`en`/`ru`), английский каталог проверок и стабильная JSON-схема без ложных SKIP от pipefail/SIGPIPE.

## Requirements

### Requirement: Doctor report follows installation language

`nida-doctor` MUST выбирать язык по приоритету: `NIDA_DOCTOR_LANG`, затем
`/etc/nida/lang`, затем `ru*` из `LC_ALL`/`LANG`, иначе `en`. При `en`
`desc`/`hint` (plain и `--json`), подписи и итог `SUMMARY` MUST быть на
английском для всех id из английского каталога. Схема JSON и группы MUST
остаться неизменными. Английский каталог MUST покрывать все id `CHECK_GROUPS`.

#### Scenario: English install yields English JSON and plain report

- **WHEN** `/etc/nida/lang` содержит `en` и запущен `nida-doctor --json` или `nida-doctor --fix-hints`
- **THEN** `desc` и `hint` всех проверок из каталога MUST быть на английском без кириллицы
- **AND** plain-отчёт MUST использовать английские подписи и строку `SUMMARY:`

#### Scenario: Russian install stays Russian

- **WHEN** `/etc/nida/lang` содержит `ru` без переопределения `NIDA_DOCTOR_LANG`
- **THEN** `desc`/`hint` в `--json` и итог `ИТОГ:` в plain-отчёте MUST быть на русском

#### Scenario: JSON contract unchanged

- **WHEN** запущен `nida-doctor --json` при любом языке
- **THEN** каждая проверка содержит только ключи `group`, `check`, `status`, `desc`, `hint`, статусы `OK`/`FAIL`/`WARN`/`SKIP` и прежние имена групп

### Requirement: Firewall checks immune to pipefail SIGPIPE

Под `set -o pipefail` `check_nft-policy-drop` MUST возвращать `0`, когда в
ruleset присутствует `policy drop`, и `1` (а не код SIGPIPE 141), когда
действующая политика `accept`. `nft-policy-drop` MUST NOT получать `SKIP`
при действующей политике drop из-за раннего закрытия pipe `grep -q`.
Аналогичные конвейеры с крупным выводом producer и `grep -q` вне изменяемого
параллельным PR блока проверок MUST читать вывод в переменную перед поиском.

#### Scenario: Large ruleset with policy drop returns OK

- **WHEN** `nft list ruleset` печатает `policy drop` в начале и продолжает вывод правил дальше размера pipe buffer, а `nida-doctor` работает с `pipefail`
- **THEN** `check_nft-policy-drop` MUST вернуть 0, а `nida-doctor --json` MUST показать статус `OK` (не `SKIP`)

#### Scenario: Policy accept fails deterministically

- **WHEN** `nft list ruleset` содержит `policy accept` без `policy drop` и вывод большой
- **THEN** `check_nft-policy-drop` MUST вернуть код 1 (статус `FAIL`), а не 141/`SKIP`
