## Why

Позже секреты после enrol будут запечатываться в TPM 2.0. Сейчас установщик
не смотрит, есть ли TPM 2.0 и можно ли с ним говорить, а в Debian и Alpine
образах нет userspace для TPM. Без этой проверки нельзя заранее знать,
можно ли использовать модуль.

Источник правды на время реализации — этот change. As-built после archive —
`docs/specs/`. Wiki не дублирует требования.

## What Changes

- На экране проверки оборудования установщик определяет TPM 2.0 и показывает,
  можно ли его использовать дальше.
- Отсутствие TPM 2.0 или TPM 1.2 не блокирует установку: факт пишется в
  установленную систему.
- Результат сохраняется в `/etc/nida/tpm.json` (`present`, `version`,
  `device`, `usable`, `reason`).
- В Debian golden и live, и в Alpine golden (live копирует golden) входят
  пакеты для работы с TPM 2.0.
- Тесты: unit на зонд с поддельным sysfs; проверка наличия `tpm2-tools` в
  списках пакетов; тест-агент и doctor.

## Capabilities

### New Capabilities

- `tpm2-runtime`: обнаружение TPM 2.0 на настройке системы, запись
  пригодности и пакеты TPM в образах Debian и Alpine.

### Modified Capabilities

- `gui-installer`: экран оборудования показывает статус TPM 2.0. Отсутствие
  TPM 2.0 не запрещает «Далее».

## Impact

- `installer/lib/hardware.sh`, `installer/bin/nida-probe`, GUI, TUI, dialog
- `installer/lib/deploy.sh` (запись статуса на цель)
- `scripts/10-golden-rootfs.sh`, `scripts/20-live-rootfs.sh`,
  `scripts/alpine/10-golden-rootfs.sh`
- `rootfs/lib-checks.sh`, `rootfs/nida-test-agent.sh`
- `tests/unit/`
- Документы установщика и README «Системные настройки по умолчанию»

## Non-goals

- Запечатывание секретов (отдельный change `seal-onboard-secrets-tpm`).
- LUKS, измеренная загрузка, PCR-политика.
- Отказ установки без TPM.
- Обязательный `tpm2-abrmd`: достаточно ядерного resource manager
  (`/dev/tpmrm0`).
- Пересъём скринов и полный ISO/QEMU в этом черновике спеки; они входят в
  задачи реализации и идут отдельной verify-сессией.
