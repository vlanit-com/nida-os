## Purpose

Сборка Debian golden и live ставит актуальные пакеты сьюта `trixie`
вместе с `trixie-updates` и `trixie-security` на первом bootstrap, без
отдельного upgrade-прохода, и сохраняет security-источники в образе.

## ADDED Requirements

### Requirement: Debian rootfs bootstrap uses current suite sources

Сборка Debian golden (`scripts/10-golden-rootfs.sh`) и live
(`scripts/20-live-rootfs.sh`) MUST передавать в `mmdebstrap` источники
`trixie`, `trixie-security` и `trixie-updates` с компонентами
`main contrib non-free-firmware`. Pin сьюта MUST остаться `trixie`.
Зеркало базового сьюта MUST остаться `http://deb.debian.org/debian`.
Security MUST остаться `http://deb.debian.org/debian-security`.
Сборка MUST NOT переходить на snapshot, `testing` или `unstable`.

#### Scenario: Bootstrap sees updates and security

- **WHEN** `mmdebstrap` создаёт golden или live rootfs
- **THEN** apt внутри bootstrap уже использует `trixie`, `trixie-security`
  и `trixie-updates`

#### Scenario: Suite pin stays trixie

- **WHEN** собирается Debian ISO
- **THEN** сьют bootstrap остаётся `trixie`, без snapshot и без смены
  на другой релиз Debian

### Requirement: Image build skips the post-bootstrap upgrade pass

После `mmdebstrap` сборка Debian golden и live MUST NOT выполнять
`apt-get full-upgrade` (и эквивалентный `dist-upgrade`) ради подтягивания
уже доступных updates/security. Пакеты образа MUST быть версиями
кандидатов настроенных источников на момент bootstrap. Файл
`/etc/apt/sources.list.d/debian.list` MUST по-прежнему содержать три
источника для установленной системы и `unattended-upgrades`.

#### Scenario: No full-upgrade during golden or live build

- **WHEN** отрабатывают `scripts/10-golden-rootfs.sh` и
  `scripts/20-live-rootfs.sh`
- **THEN** в журнале шага нет прохода `apt full-upgrade`, а rootfs уже
  содержит пакеты с updates и security

#### Scenario: Installed system keeps security sources

- **WHEN** golden rootfs упакован
- **THEN** в образе остаются `trixie-security` и `trixie-updates`

### Requirement: Latest kernel guard remains

После установки пакетов сборка MUST сохранить проверку последнего ядра:
`linux-image-amd64` совпадает с Candidate, в `/lib/modules` остаётся
одно ядро. Несовпадение MUST валить шаг сборки.

#### Scenario: Kernel matches candidate

- **WHEN** golden или live rootfs закончил установку пакетов
- **THEN** лог пишет `kernel installed=... candidate=...` с равными
  версиями, старые ядра вычищены

### Requirement: Security sources stay enabled

Этот change MUST сохранить `trixie-security` и `trixie-updates` в
сборке и в образе. Отказ от security-источников ради скорости MUST NOT
входить в реализацию.

#### Scenario: Security suite is not dropped

- **WHEN** план реализуется
- **THEN** `debian.list` golden и live по-прежнему содержит
  `trixie-security`
