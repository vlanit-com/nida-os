## Why

Сборка Debian ISO сейчас ставит golden и live через `mmdebstrap` только
из базового сьюта `trixie`, затем в chroot гоняет `apt-get full-upgrade`,
чтобы подтянуть `trixie-updates` и `trixie-security`. Этот проход
удлиняет `make iso`. Цель плана: сразу собирать rootfs с актуальными
версиями из настроенных apt-источников и пропускать upgrade-проход.
Длительность текущего `full-upgrade` в этом черновике не измерялась.

Источник правды на время реализации: этот change. As-built после
появления в образе: `docs/specs/1.2.5-kernel-latest.md`,
`docs/specs/1.2.3-field-fixes.md`, README. Wiki не дублирует требования.
Pin остаётся сьют `trixie` и зеркало `http://deb.debian.org/debian`.
Снимка `snapshot.debian.org` в дереве нет.

## What Changes

- Передавать в `mmdebstrap` для golden и live те же три источника, что
  сейчас пишутся в `/etc/apt/sources.list.d/debian.list` уже после
  bootstrap: `trixie`, `trixie-security`, `trixie-updates`.
- Ставить пакеты сразу с кандидатами этих источников, без последующего
  `apt-get -y -qq full-upgrade` в `scripts/10-golden-rootfs.sh` и
  `scripts/20-live-rootfs.sh`.
- Сохранить запись `debian.list` с тремя источниками: она нужна
  установленной системе и `unattended-upgrades`.
- Сохранить guard последнего ядра (`--only-upgrade linux-image-amd64`,
  `Installed == Candidate`, purge старых ядер).
- На реализации замерить время шага `full-upgrade` до правки и время
  нового bootstrap после. В плане длительность не указана.
- As-built, README и CHANGELOG Unreleased обновляются, когда правка
  ляжет в сборку, в этом черновике плана документы не пишутся.

## Capabilities

### New Capabilities

- `debian-image-packages`: Debian golden и live собираются сразу с
  актуальными пакетами `trixie` + updates + security; upgrade-проход
  сборки пропускается; pin сьюта и security-источники сохраняются.

### Modified Capabilities

- нет в `openspec/specs/` (поведение состава пакетов Debian ISO ещё не
  описано принятой спекой).

## Impact

- `scripts/10-golden-rootfs.sh`, `scripts/20-live-rootfs.sh`
- `config/build.yaml` (`debian.suite`, `debian.mirror`): pin не меняется
- As-built `docs/specs/1.2.5-kernel-latest.md` после реализации
- Проверка: unit/grep скриптов сразу; `make iso` и QEMU в отдельной
  verify-сессии

## Non-goals

- Реализация в этом ходе: только план.
- Пересборка ISO, замер времени и правка скриптов сейчас.
- Смена pin `trixie` / зеркала и переход на snapshot, testing, unstable.
- Отключение `trixie-security` или `trixie-updates`.
- Смена Alpine pin `alpine:3.21`.
- Порт `nida-onboard` и change `port-onboard-client-alpine`.
- Включение `PORTAL_ENROL_MAC`.
- Перепись тега `v1.4.9` и артефактов уже опубликованного релиза.
  Будущая пересборка образа отдельна от этого плана.
