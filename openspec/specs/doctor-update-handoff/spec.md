# doctor-update-handoff Specification

## Purpose
Handoff из `nida-doctor` (CLI/GUI) в `nida-update` для OTA обновления АТС: doctor показывает статус/наличие пакета и запускает updater, но сам не применяет пакет и не шлёт авто-YES.

TBD - created by archiving change nida-update-gui. Update Purpose after archive.

## Requirements

### Requirement: Doctor shows update action when package present

Doctor GUI MUST показывать кнопку запуска обновления только когда
обнаружен кандидат пакета OTA (`nida-update-*.tar` + `.asc` на USB
или эквивалент check `ota-package-present` = OK). При отсутствии пакета
кнопка MUST NOT предлагать apply.

#### Scenario: Package on USB

- **WHEN** overview/group updates отрисован и пакет найден
- **THEN** видна кнопка «Обновить» (или эквивалент)

#### Scenario: No package

- **WHEN** пакета нет
- **THEN** кнопки запуска нет; остаётся hint CLI при необходимости

### Requirement: Handoff to nida-update

Нажатие кнопки MUST запускать `nida-update --gui` с выбранным/единственным
пакетом (не применять обновление внутри процесса doctor). Doctor MUST NOT
передавать auto-YES. Confirm остаётся в updater.

#### Scenario: GUI starts

- **WHEN** handoff успешен и FB доступен
- **THEN** пользователь продолжает в мастере `nida-update --gui`

#### Scenario: GUI unavailable

- **WHEN** update GUI не стартовал (нет fb/netsurf)
- **THEN** MUST выполнить fallback: `nida-update` в консольном режиме
  на tty; doctor MAY показать сообщение «смотрите консоль»

### Requirement: Doctor checks stay side-effect free for --json/--quiet

Новые checks (`mikopbx-image-pin`, `ota-package-present`, `ota-last-result`)
MUST быть read-only. `nida-doctor --json` / `--quiet` MUST NOT запускать
обновление.

#### Scenario: Quiet does not spawn updater

- **WHEN** вызывают `nida-doctor --quiet` или `--json`
- **THEN** процесс MUST NOT запускать `nida-update` / `--gui`