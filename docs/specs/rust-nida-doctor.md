# nida-doctor на Rust

Статус: **as-built**. OpenSpec: `openspec/changes/rust-nida-doctor/`.
Задача #142 (эпик #138), решение `docs/adr/0006-rust-system-tools.md`.

## Корень

`nida-doctor` и общие проверки были написаны на Bash. Конвейеры под
`pipefail` давали ложные статусы (#73, #96), JSON собирался вызовом
Python на каждое поле.

## Решение

| Что | Значение | Файл на устройстве | Проверка |
|---|---|---|---|
| Диагностика | бинарник; `--quiet`, `--json`, `--fix-hints`, `--gui`, `--help`; код 0 без FAIL, 1 при FAIL, 2 при ошибке вызова | `/usr/local/sbin/nida-doctor` | `tests/unit/test-doctor-parity.sh` |
| Адаптер | `CHECK_GROUPS`, `check_/desc_/hint_<id>`, `ota_list_usb_packages` → `nida-doctor lib ...` | `/opt/nida/lib/checks.sh` | тест-агент `nida-doctor-rust` |
| Язык | `NIDA_DOCTOR_LANG`, `/etc/nida/lang`, `LC_ALL`/`LANG`, `en`; каталоги внутри бинарника | `/etc/nida/lang` | `tests/unit/test-doctor-i18n-nft.sh` |
| WARN | ожидание NTP, ожидающие security-обновления, выпавший диск зеркала | — | `tests/unit/test-doctor-lib.sh` |
| Переопределения | `NIDA_DOCTOR_LANG_FILE`, `NIDA_DOCTOR_GUI`, `NIDA_DOCTOR_ROOT`, `NIDA_TPM_JSON`, `NIDA_ONBOARD_DIR`, `NIDA_ONBOARD_BIN`, `NIDA_REBOOT_FLAG`, `NIDA_MIKOPBX_CONTAINER_CONF`, `VG_NAME` | — | `tests/unit/test-doctor-lib.sh` |

Исходники: `rust/nida-doctor` (`catalog.rs` — порядок и тексты,
`checks.rs` — проверки). Сборка: `scripts/build-rust.sh` →
`rust/bin/nida-doctor`. Unit-тесты собирают debug-версию через
`scripts/build-rust.sh dev`.

`nida-doctor lib groups|check|desc|hint|ota-packages` — внутренний вход
адаптера. `desc` и `hint` в нём, как и раньше, на русском.

Потребители: `rootfs/nida-test-agent.sh`, `doctor/gui/server.py`,
`update/gui/server.py` (поиск пакетов), `nida-doctor-scheduled`,
`nida-doctor-gui`, `nida-debug`, `scripts/prod-readiness-check.sh`.

Alpine-трек заморожен и ставит прежнюю Bash-реализацию из
`rootfs/alpine/{nida-doctor,lib-checks.sh,lib-checks-en.sh}`.

## Сохранённое поведение кодов возврата

Если проверка в Bash заканчивалась внешней командой, её код передаётся
как есть. Поэтому остановленная служба (`systemctl is-active`, код 3)
даёт WARN, неудачный `getent` (код 2), отсутствие `/etc/fstab` или
ключей SSH (код 2) и ошибки `btrfs device stats -c` (код 64) дают SKIP.
Отсутствующая утилита (127) в таких проверках тоже даёт SKIP.

## Отличия от реализации на Bash

- `apt-upgradable` не запускает `apt-get update` и читает текущий индекс,
  который обновляет `apt-daily`. Сразу после установки, до первого
  обновления индекса, ожидающие обновления могут быть не видны.
- Ветки OpenRC/apk не перенесены. Наличие `rc-service`, `/etc/apk`,
  `/etc/runlevels` или `/etc/init.d/mikopbx` на результат не влияет.
- `NIDA_DOCTOR_CHECKS_LIB` и `NIDA_DOCTOR_CHECKS_EN` удалены: проверки и
  оба каталога встроены в бинарник. Пропала ошибка об отсутствующей
  библиотеке.
- Для тестов добавлен `NIDA_DOCTOR_ROOT`: префикс системных путей.
  Адаптер берёт путь к бинарнику из `NIDA_DOCTOR_BIN`.
- Не-ASCII символы в JSON выводятся как есть, без `\uXXXX`.
- `--help` печатает только справку, без строки `#!` и комментариев
  `shellcheck`.
- Пароль в теле запроса `mikopbx-api-login` экранируется как JSON.
- Тело запроса `mikopbx-api-login` передаётся `curl` через stdin
  (`-d @-`), поэтому пароль АТС не виден в списке процессов.
- Поиск OTA-пакетов (`ota-package-present`, `ota_list_usb_packages`)
  определяет USB по диску и просматривает все его точки монтирования,
  как `usb_mounts` в `nida-update`. Пакеты на разделах USB-диска теперь
  находятся, даже если у раздела пустой `TRAN`.
- `atc-stop-timeout` и `pids-limit` сравнивают значение буквально, а не
  как регулярное выражение.
- `ota-last-result` сравнивает кириллицу без учёта регистра и в локали C.
- Файлы обходятся в алфавитном порядке: от этого зависят порядок
  OTA-пакетов и выбор `mikopbx.db`, если их несколько.
- Конвейеров нет, поэтому ложный SKIP из-за SIGPIPE невозможен.
- Вывод и ошибки внешних команд больше не попадают в журнал тест-агента
  и в stderr `--json` (раньше туда шла ошибка отсутствующего `hostname`).
- Адаптер не определяет внутренние функции (`_lvm_mirror_health_compact`,
  `_onboard_*`). Переопределения путей нужно экспортировать.

## Отклонено

- Привести все ненулевые коды внешних команд к FAIL: это меняет итог
  отчёта, например при недоступном DNS, и требует отдельной задачи.
- Сборка `nida-doctor` под musl: Alpine-трек заморожен.
- Crate `regex` ради нескольких шаблонов.

## Проверка

- `make unit`: `cargo fmt`, `cargo clippy`, `cargo test` и unit-тесты.
- `tests/unit/test-doctor-parity.sh` сверяет текст и JSON с эталонами
  `tests/fixtures/doctor/`, снятыми с реализации на Bash.
- `make iso` и QEMU (`-smp 2`): установка, mirror, OTA.
