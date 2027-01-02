# TPM 2.0 на настройке системы

Статус: **as-built**. OpenSpec: `openspec/changes/detect-tpm2-at-setup/`.
Задача: подготовка к #3053 (пакеты и факт пригодности).

## Корень

Секреты onboard позже запечатываются в TPM 2.0 (#3053). Установщик не
знал, есть ли модуль, а в образах не было `tpm2-tools`.

## Решение

| Что | Значение | Файл на устройстве | Проверка |
|---|---|---|---|
| Зонд | sysfs `tpm_version_major`, `/dev/tpmrm0` иначе `/dev/tpm0`, optional `tpm2_getcap properties-fixed` с TCTI `device:` и повтором | `/opt/nida/installer/bin/nida-probe` (live), `/opt/nida/bin/nida-probe` (firstboot) | `nida-probe hardware`, тест-агент `nida-probe` |
| Статус | `present`, `version`, `device`, `usable`, `reason` | `/etc/nida/tpm.json` | `cat /etc/nida/tpm.json` |
| Нет TPM / TPM 1.2 | `usable=false`, установка не стоп | тот же файл | экран оборудования и сводка confirm, Далее при UEFI |
| Debian пакеты | `tpm2-tools`, `tpm-udev` | golden и live | `tpm2_getcap` |
| Alpine пакеты | `tpm2-tools`, `tpm2-tss-tcti-device` | golden (live копирует) | `tpm2_getcap` |
| Doctor / агент | `tpm2-tools` FAIL без бинаря; `tpm-status` нет TPM не FAIL; TPM 2.0 с `usable=false` даёт WARN | `/usr/local/sbin/nida-doctor` | `nida-doctor` |

Логика зонда — `rust/nida-probe/src/tpm.rs`. `hardware.sh` только вызывает
бинарник (`docs/specs/rust-nida-probe.md`).

`tpm2-abrmd` не ставится: достаточно `/dev/tpmrm0`.

## Отклонено

- Стоп установки без TPM.
- Только `tpm2_getcap` без sysfs.
- LUKS и PCR в этом change.

## Проверка

- `bash tests/unit/test-tpm-probe.sh`
- `bash tests/unit/test-tpm-packages.sh`
- `bash tests/unit/test-probe-parity.sh`
- `bash tests/unit/test-doctor-lib.sh`
- ISO и наличие `tpm2_getcap` на установленной системе: Debian и Alpine
  `make iso` / `make iso-alpine`, QEMU install `-smp 2`; агент
  `tpm2-tools` PASS, в образе есть `/usr/bin/tpm2_getcap`.
