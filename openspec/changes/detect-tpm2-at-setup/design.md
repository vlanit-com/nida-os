## Context

Экран оборудования (`installer/lib/hardware.sh`, `nida-probe hardware`)
сейчас отдаёт CPU, ОЗУ, интерфейсы и режим загрузки. Пакетов TPM в
`GOLDEN_PACKAGES`, live Debian и Alpine golden нет. См. proposal.md.

## Goals / Non-Goals

**Goals:**
- Один зонд для GUI, TUI, dialog и записи на цель.
- Userspace TPM на Debian и Alpine.
- Тесты без реального TPM.

**Non-Goals:**
- Запечатывание секретов.
- Остановка установки без TPM.

## Decisions

1. Зонд по ядру, не только по `tpm2_getcap`.
   Модули `tpm`, `tpm_tis`, `tpm_crb` грузятся по возможности. Версия —
   `/sys/class/tpm/tpm*/tpm_version_major`. Устройство — `/dev/tpmrm0`,
   иначе `/dev/tpm0`. Если есть `tpm2_getcap`, успешный
   `properties-fixed` подтверждает usable. Нет tools в live до правки
   пакетов — sysfs всё равно даёт ответ.
   *Альтернатива:* только `tpm2_getcap` — live без пакета слепой.

2. Нет TPM не стоп.
   QEMU-регресс и часть железа без модуля. Факт `usable=false` пишется
   в `/etc/nida/tpm.json`. Запечатывание позже само откажет.
   *Альтернатива:* hard-fail установки — ломает стенд и коробки без TPM.

3. Пакеты.
   Debian golden и live: `tpm2-tools`, `tpm-udev`. Alpine golden:
   `tpm2-tools` (тянет `tpm2-tss`). Live Alpine копирует golden.
   `tpm2-abrmd` не ставим: ядро даёт `/dev/tpmrm0`.

4. Диагностика.
   Две проверки: `tpm2-tools` (FAIL если нет бинаря) и `tpm-status`
   (файл есть; `usable=true` без ответа TPM → WARN; нет TPM → не FAIL).
   Тест-агент вызывает те же id.

5. Проверка сборки.
   Unit читает списки пакетов в скриптах rootfs. Наличие бинаря в уже
   собранном rootfs — отдельный grep после ISO, не блокер unit.

## Risks / Trade-offs

- [Модуль TPM не загрузился в live] → явный modprobe в зонде.
- [Права на `/dev/tpmrm0`] → `tpm-udev` на Debian; на Alpine udev из golden.
- [Скрин оборудования устареет] → пересъём после UI, отдельной сессией вместе с ISO.

## Migration Plan

Новая установка пишет `/etc/nida/tpm.json`. Уже установленные коробки
файла не имеют: doctor WARN, не FAIL, пока образ не обновлён.
Откат — предыдущий ISO; файл на диске безвреден.

## Verify

- `tests/unit/test-tpm-probe.sh` — фиктивный sysfs: нет TPM, 1.2, 2.0.
- `tests/unit/test-tpm-packages.sh` — строки пакетов в трёх скриптах.
- `tests/unit/test-doctor-lib.sh` — контракт новых check id.
- ISO/`make iso` и Alpine ISO — после правок пакетов, отдельная сессия.
- Полный `regress-full.sh` не входит в первый apply unit.
