# nida-probe на Rust

Статус: **as-built**. OpenSpec: `openspec/changes/rust-nida-probe/`.
Задача #141 (эпик #138), решение `docs/adr/0006-rust-system-tools.md`.

## Корень

Обнаружение оборудования было написано на Bash, awk и Python. awk резал
модель диска по пробелам, и второе слово попадало в поле транспорта.

## Решение

| Что | Значение | Файл на устройстве | Проверка |
|---|---|---|---|
| Зонд в live | `nida-probe hardware\|disks\|ifaces\|version`; неизвестная команда — код 2 | `/opt/nida/installer/bin/nida-probe` | `tests/unit/test-probe-parity.sh` |
| Зонд на системе | тот же бинарник, вызывается firstboot | `/opt/nida/bin/nida-probe` | тест-агент `nida-probe` |
| Обёртки | прежние функции и переменные `HW_*` | `/opt/nida/lib/hardware.sh`, в live `lib/{hardware,disk,network}.sh` | `tests/unit/test-tpm-probe.sh` |
| Язык | `INSTALL_LANG`, `NIDA_LANG`, `/run/nida/lang`, `nida.lang=`, `en`; публичный вызов пишет `/run/nida/lang` | `/opt/nida/installer/i18n/*.json` | `tests/unit/test-installer-lang.sh` |
| Строки на системе | без `lib/lang.sh` — английские запасные строки | `/etc/nida/tpm.json` | `cat /etc/nida/tpm.json` |
| Переопределения | `NIDA_TPM_*`, `ISO_MOUNT`, `PAYLOAD`, `WARN_DISK_GB` | — | `tests/unit/test-probe-parity.sh` |

Исходники: `rust/nida-probe`. Сборка: `scripts/build-probe.sh` (glibc,
`installer/bin/nida-probe`) и `scripts/build-probe.sh musl` (Alpine,
`rust/bin/nida-probe-musl`). Бинарники в git не хранятся. Unit-тесты
собирают debug-версию через `scripts/build-probe.sh dev`.

`nida-probe lib <функция>` — внутренний вход обёрток.

## Отличия от реализации на Bash

- Модель диска из нескольких слов выводится целиком (`lsblk -J`). Раньше
  awk брал первое слово, а второе попадало в `tran`. У диска без модели
  `tran` больше не попадает в `model`.
- `nida-probe` учитывает переменные окружения `ISO_MOUNT` и `PAYLOAD`.
  Раньше `common.sh` их перезаписывал. `PAYLOAD` по умолчанию
  `$ISO_MOUNT/payload`.
- `WARN_DISK_GB` переопределяет `warn_disk_gb` в `nida-probe disks`.
- `NIDA_LANG` задаёт язык, если `INSTALL_LANG` пуст (как в GUI).
- `nida-probe hardware` опрашивает TPM один раз вместо двух.
- Ключи JSON идут по алфавиту, без пробелов после `:` и `,`.
- `nida-probe` не меняет локаль дочерних команд.
- YAML читается простым разбором `section.key`. Нечисловой `min_ram_mb`
  заменяется на 2048. Без `model name` и `Model` в `/proc/cpuinfo`
  `cpu` пустой, раньше вызов падал.
- Сбой бинаря в `disk_has_nida` останавливает вызывающий скрипт.
- Внутренние функции `tpm_sysfs_root`, `tpm_dev_rm`, `tpm_dev_raw` и
  `live_source_device` удалены.

## Отклонено

- Один musl-бинарник на оба трека: в `nida-build` нет цели musl.
- YAML-crate ради трёх ключей.
- Чтение интерфейсов через netlink вместо `ip`.
- Разбор JSON в Bash-обёртках.

## Проверка

- `make unit`: `cargo fmt`, `cargo clippy`, `cargo test` в `rust/` и
  unit-тесты. Нужны компоненты `rustfmt` и `clippy`.
- `tests/unit/test-probe-parity.sh` сверяет вывод с эталоном
  `tests/fixtures/probe/expected.txt`, снятым с реализации на Bash.
- `make iso` и QEMU install (`-smp 2`): проверка
  агента `nida-probe`. Alpine подключён к сборке, но в QEMU не проверяется:
  трек заморожен.
