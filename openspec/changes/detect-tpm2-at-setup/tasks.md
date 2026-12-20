## 1. OpenSpec

- [x] 1.1 proposal, design, delta specs, tasks

## 2. Probe and installer

- [x] 2.1 Зонд TPM 2.0 в `hardware.sh`: sysfs, устройство, optional `tpm2_getcap`
- [x] 2.2 `nida-probe hardware` отдаёт `tpm_present`, `tpm_version`, `tpm_usable`, `tpm_reason`
- [x] 2.3 GUI, TUI и dialog показывают статус TPM; нет TPM не блокирует Далее
- [x] 2.4 Установщик пишет `/etc/nida/tpm.json` на цель

## 3. Packages

- [x] 3.1 Debian golden и live: `tpm2-tools`, `tpm-udev`
- [x] 3.2 Alpine golden: `tpm2-tools`

## 4. Tests

- [x] 4.1 `tests/unit/test-tpm-probe.sh`: нет TPM, TPM 1.2, TPM 2.0 на фиктивном sysfs
- [x] 4.2 `tests/unit/test-tpm-packages.sh`: пакеты в трёх скриптах rootfs
- [x] 4.3 doctor/test-agent: `tpm2-tools` и `tpm-status`; нет TPM не FAIL
- [x] 4.4 `tests/unit/test-doctor-lib.sh` видит новые check id

## 5. Docs

- [x] 5.1 README настройки, as-built spec, экран оборудования в docs установщика
- [x] 5.2 Пересъём скрина оборудования после UI — отдельная сессия вместе с ISO

## 6. Image verify

- [x] 6.1 После пакетов: Debian и Alpine ISO, на установленной системе есть `tpm2_getcap` — отдельная verify-сессия
