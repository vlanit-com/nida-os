# Design: rust-nida-probe

## Context

`nida-probe` вызывают GUI и TUI. Те же Bash-функции нужны
`nida-installer`, `install-run.sh`, `deploy.sh` и обоим firstboot.

## Decisions

1. **Отдельная сборка под каждый трек.** Debian: glibc через
   `scripts/build-probe.sh`. Alpine: static musl через
   `scripts/build-probe.sh musl` в `rust/bin/nida-probe-musl`.
   `scripts/build.sh` работает внутри `nida-build`, где есть только
   apt-сборка rustc без цели musl и нет docker. Раздельные файлы не дают
   glibc-бинарнику попасть в Alpine ISO.
   *Отклонено:* один musl-бинарник на оба трека — нужен новый образ
   `nida-build` или отдельный шаг на хосте.
2. **Одна зависимость `serde_json`.** Версии в `Cargo.lock` взяты из
   `onboard/Cargo.lock`: они собираются на 1.85 и уже есть в
   `compliance/crate-licenses.json`. Три скаляра YAML читаются своим
   разбором. *Отклонено:* YAML-crate ради трёх ключей.
3. **Внешние команды прежние** (`ip`, `lsblk`, `findmnt`, `nproc`,
   `tpm2_getcap`, `blkid`, `mount`): порядок интерфейсов и фильтры
   совпадают, тесты подменяют команды через PATH.
   *Отклонено:* netlink и разбор sysfs — больше кода и расхождений.
4. **Обёртки** вызывают `nida-probe lib <функция>`. Для `hardware.sh`
   бинарник печатает экранированные присваивания, обёртка делает `eval`.
   Так сохраняются многострочные значения и глобальные `HW_TPM_*`.
   *Отклонено:* разбор JSON в Bash через python3 или jq.
5. **Раскладка.** Обёртка ищет `../bin/nida-probe`, поэтому в golden
   бинарник лежит в `/opt/nida/bin/nida-probe`. OTA везёт только образ
   АТС, других мест копирования `hardware.sh` нет.
6. **Локализация.** Каталог используется, только если рядом есть
   `lib/lang.sh`. Иначе действуют прежние английские запасные строки.
   Порядок выбора языка: `INSTALL_LANG`, `NIDA_LANG`, `/run/nida/lang`,
   `nida.lang=`, `en`.
7. **Тест-агент.** Добавлена проверка `nida-probe`: `tpm-status` без
   файла даёт только WARN и не поймает пропавший бинарник.

## Отличия от старой реализации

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

## Risks / Trade-offs

- [Локально нет rustfmt или clippy] → `make unit` падает; компоненты
  ставятся через `rustup component add rustfmt clippy`.
- [Имя первого раздела считается и в Rust, и в `partition_device`] →
  правило из двух случаев оставлено в обоих местах.

## Verify

Unit: `make unit`, включая `test-probe-parity.sh`. Затронуты live и
golden, поэтому до merge нужны ISO и QEMU обоих треков в отдельной сессии.
