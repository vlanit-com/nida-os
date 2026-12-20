## Why

Debian ISO 1.4.9 уже ставит glibc-клиент `nida-onboard`. Alpine ISO
собирается на musl/OpenRC и клиента не кладёт: `configure_target_onboard`
выходит сразу, установщик пишет «клиент nida-onboard в Alpine ISO не
ставится». Оператор Alpine-коробки не может пройти тот же портальный
путь, что Debian. Этот change планирует порт, код сейчас не пишется.

Источник правды на время реализации: этот change. As-built после
появления клиента в образе: `docs/specs/alpine-dual-track.md` и
`docs/onboard.md`. Wiki не дублирует требования. Pin Alpine остаётся
`alpine:3.21`. Задача трекера: [#76](https://github.com/vlanit-com/nida-os/issues/76).

## What Changes

- Собрать `nida-onboard` под musl (static или Alpine-native), не класть
  Debian glibc-бинарь в Alpine ISO.
- Положить бинарь в `/opt/nida/nida-onboard` и ссылку
  `/usr/local/sbin/nida-onboard`, как на Debian.
- Добавить OpenRC-службы bootstrap и day-2, аналоги Debian
  `nida-onboard-bootstrap.service` и `nida-onboard-day2.service`.
- Научить production executor клиента вызывать OpenRC/rc-service там,
  где сейчас только `systemctl`; имена unit из pack по-прежнему не
  исполняются.
- Alpine-установщик пишет skip/wanted и `portal-url` так же, как Debian,
  и перестаёт логировать, что клиент не ставится.
- Текст экрана «Портал» и финиш на Alpine обещают клиент, когда он есть
  в образе. Это снимает честный отказ 1.4.9 из
  `console-brand-alpine-field`.
- TPM seal: Alpine уже несёт `tpm2-tools`; поведение то же, что на
  Debian. QEMU часто без TPM: отсутствие модуля не стоп установки и не
  стоп проверки «бинарь запускается».
- Тест-агент: проверка `onboard-client` и на Alpine (OpenRC), не только
  Debian.
- Документы, которые сейчас пишут «в Alpine ISO нет клиента»,
  обновляются, когда порт ляжет в образ, не в этом черновике плана.

## Capabilities

### New Capabilities

- `alpine-onboard-client`: musl-клиент на Alpine ISO, OpenRC bootstrap/day-2,
  путь команды, TPM seal на Alpine, проверка запуска на госте.

### Modified Capabilities

- `alpine-track`: Alpine ISO ставит клиент портала; установщик
  конфигурирует skip/wanted и не пишет, что клиента нет.
- `gui-installer`: текст «Портал» и финиш упоминают `nida-onboard`, когда
  клиент есть в устанавливаемом образе, включая Alpine.

## Impact

- `scripts/build-onboard.sh`, `scripts/alpine/10-golden-rootfs.sh`,
  `scripts/alpine/build.sh`
- `onboard/src/bootstrap.rs` (systemctl сегодня; OpenRC на Alpine)
- `rootfs/alpine/` OpenRC init, `rootfs/nida-test-agent.sh`
- `installer/lib/onboard.sh`, `installer/lib/install-run.sh`,
  `installer/gui/server.py`, `tests/unit/test-onboard-install.sh`
- Документы оператора и as-built после реализации, не сейчас

## Non-goals

- Реализация порта в этом ходе: только план.
- Бамп Alpine с `3.21` (установленный образ 3.21.10; свежий upstream
  отдельно).
- Включение `PORTAL_ENROL_MAC`.
- Смена production enrol hold и выдача кодов 1.4.9.
- Перепись тега `v1.4.9` и пересборка ISO в этом ходе.
- Смена Debian glibc-пути и systemd unit.
- LUKS, PCR-политика сверх уже принятого seal.
- netsurf-fb и Plymouth на Alpine.
