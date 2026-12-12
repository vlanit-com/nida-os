# nida-doctor-gui Specification

## Purpose
HTML+framebuffer UI для диагностики установленной Nida OS поверх
существующего CLI `nida-doctor`, без изменения контракта проверок.
## Requirements
### Requirement: GUI launch on installed system

На установленной ОС MUST существовать способ запустить локальный
read-only GUI диагностики (команда `nida-doctor --gui` и/или
`nida-doctor-gui`). GUI MUST обслуживаться HTTP только на loopback и
отображаться через framebuffer-браузер при наличии `/dev/fb0`.

#### Scenario: Launch with framebuffer

- **WHEN** пользователь с root (или достаточными правами) запускает GUI
  и `/dev/fb0` доступен
- **THEN** открывается HTML-интерфейс doctor на локальном порту через
  framebuffer-браузер

#### Scenario: No framebuffer

- **WHEN** GUI запускают без доступного `/dev/fb0`
- **THEN** процесс MUST завершиться с ненулевым кодом и подсказать
  использовать CLI `nida-doctor` (без зависания)

### Requirement: Same checks as CLI

GUI MUST отображать результаты тех же проверок и групп, что даёт
`nida-doctor --json` / библиотека checks. Статусы MUST быть
`OK` / `FAIL` / `WARN` / `SKIP`. GUI MUST NOT изменять систему.
GUI MUST показывать индикатор ожидания во время прогона и MUST
поддерживать фильтр проблем (FAIL и WARN).

#### Scenario: Overview matches JSON result

- **WHEN** прогон завершён
- **THEN** сводка показывает общий результат и перечень групп со
  счётчиками, согласованными с JSON того же прогона

#### Scenario: Group detail and hints

- **WHEN** пользователь открывает группу с FAIL
- **THEN** видны имя проверки, статус и hint исправления (как
  `--fix-hints`), без вывода секретов

### Requirement: CLI unchanged

Существующий CLI (`nida-doctor`, флаги `--quiet` / `--fix-hints` /
`--json`, код возврата 0/1) MUST сохранить поведение для SSH, агента и
скриптов.

#### Scenario: Agent still uses CLI

- **WHEN** тест-агент вызывает `nida-doctor --quiet`
- **THEN** поведение и смысл кода возврата MUST совпадать с as-built
  CLI (без зависимости от GUI)

