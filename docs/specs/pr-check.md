# Спека: CI `pr-check` (as-built)

## Корень

Merge в `master` проходил без GitHub checks. Unit и `cargo test` жили
только на машине агента. `FakeTransport` не ловил отсутствие TLS у `ureq`.
Линтеров в CI не было, часть unit-тестов искала строки в исходниках (#135).

## Решение

| Что | Значение | Файл | Как проверяется |
|---|---|---|---|
| Триггер | `pull_request`, push в `master` | `.github/workflows/pr-check.yml` | run на PR |
| Набор | `cargo fmt`, `clippy`, `test` в `rust/` + все `tests/unit` + `cargo test` onboard и tui | `scripts/run-unit.sh` | `make unit` |
| Rust | 1.85.0 + rustfmt, clippy | workflow шаг «Rust 1.85» | `rustc --version` в логе |
| Python | `python3-pil`, `python3-yaml`, `squashfs-tools` | workflow шаг «Python deps» | `test-console-login-brand.sh`, `test-installer-lang.sh`, `test-compliance-inventory.sh` |
| ISO | на PR не собирается | тег `v*` → `build-iso`, ночью `nightly-iso` | `docs/specs/1.2.6-ci-release.md`, `docs/specs/ci-qemu.md` |
| Лицензии | pin MikoPBX, lock-файлы, slim copyright; длительность `duration_ms` | `scripts/compliance/pr_scan.py` | шаг `License pin/lock scan` |
| shellcheck | 0.12.0, уровень `warning` и выше; `*.sh` и файлы с shebang (включая `#!/bin/busybox sh`), библиотеки без shebang как bash | `scripts/lint.py`, job `lint` | `python3 scripts/lint.py` |
| ruff | 0.17.8, правила `E9,F` (синтаксис и ошибки pyflakes) | там же | там же |
| clippy | Rust 1.85.0, `--locked --workspace --all-targets`, все предупреждения | там же | там же |
| cargo audit | 0.23.0, уязвимости RustSec; yanked и unmaintained не блокируют | там же | там же |
| Baseline | число старых замечаний на (инструмент, файл, код) | `config/lint-baseline.tsv` | `tests/unit/test-ci-qemu-lint.sh` |

Гейт охоты по diff — `docs/agent/verification.md`, не CI.

### Линтеры

- Архивы инструментов скачиваются с GitHub Releases и сверяются по sha256
  из `scripts/lint.py`. В CI несовпадение версии останавливает job.
- `clippy` и `cargo audit` идут по всем `Cargo.lock` в репозитории. Новый
  workspace подхватывается сам и должен быть чистым.
- `scripts/alpine/` и `rootfs/alpine/` не проверяются: трек заморожен.
- Job падает, если замечаний одного кода в файле больше, чем в baseline.
  Новые замечания исправляют в коде. После исправления старых baseline
  перезаписывают командой `python3 scripts/lint.py baseline`.
- Новая уязвимость RustSec в зависимостях останавливает `pr-check`. Нужно
  обновить зависимость. Если обновления нет, строку `audit` добавляют в
  baseline отдельным осознанным решением в PR.
- На старте в baseline: shellcheck 164, clippy 18, ruff 2, cargo audit 15
  (12 в `onboard`, 3 в `installer/tui-cursive`).
- Чтобы линтеры блокировали merge, в защите ветки `master` должны быть
  обязательные проверки `unit` и `lint`.

## Unit-тесты на поиске строк в исходниках

Заменены проверками поведения:

| Тест | Что проверяется запуском |
|---|---|
| `test-update-gpgv.sh` | `nida-update` без `gpgv` называет причину; неверная подпись отклоняет пакет |
| `test-rollback-backup-args.sh` | `nida-backup` и `nida-update` без аргумента; `--online` запускает `unattended-upgrades` без `--dry-run` |
| `test-qemu-failures.sh` | ошибки ota после reboot, ранний выход `wait_serial`, одно ожидание фазы 2 |
| `test-atc-db-lock.sh` | lock не вызывает `chown`; heal закрывает базу; проверки `atc-db-not-public` и `atc-password-not-in-journal` |

Остались (в большинстве файлов рядом есть проверки поведения):

| Тест | Что ищется в исходниках |
|---|---|
| `test-tpm-packages.sh` | весь файл: пакеты TPM в скриптах сборки, вызов в firstboot |
| `test-qemu-tpm.sh` | флаги QEMU и swtpm, таймауты в `scripts/test-qemu.sh` |
| `test-network-wizard.sh` | порядок preflight в `nida-installer`, строки в TUI и GUI, `run-unit.sh` |
| `test-mikopbx-image-pin.sh` | вызов `restore "@"` в `nida-rollback` (сам откат `@` проверяет `test-rollback-backup-args.sh`) |
| `test-nida-debug.sh` | отсутствие `curl`/`wget` и утечки пароля в аргументы, установка в golden |
| `test-mikopbx-dns.sh` | таймауты `sync_dns`, порядок проверок тест-агента, unit-файл heal |
| `test-atc-db-lock.sh` | вызовы в firstboot и `deploy.sh`, тест-агент, quadlet и unit-файлы |
| `test-update-gpgv.sh` | `gpgv` в списках пакетов |
| `test-onboard-install.sh` | установка onboard в golden/live, unit-файлы |
| `test-clock-before-tunnel.sh` | drop-in `wg-quick`, установка в golden |
| `test-doctor-scheduled.sh` | unit-файлы, preset, cron, установка в golden, тест-агент |
| `test-doctor-i18n-nft.sh` | установка `lib-checks-en.sh` в golden |
| `test-doctor-lib.sh` | описание `hostname`, состав `CHECK_GROUPS` |
| `test-installer-lang.sh` | шаги `nida-installer`, `deploy.sh`, меню GRUB, скрипты Alpine |
| `test-console-login-brand.sh` | установка баннера, строки в `installer/lib` |
| `test-clean-old-versions.sh` | передача `CLEAN_KEEP_ISO_NAME`, цель в `Makefile` |
| `test-alpine-connect-service.sh` | параметры OpenRC-службы |
| `test-compliance-check.sh`, `test-compliance-audit.sh` | строки в workflow и `build-update-package.sh` |

Проверки состава пакетов, unit-файлов и workflow остаются текстовыми: без
сборки образа или запуска в CI их не исполнить.

## Отклонённые варианты

- ISO + QEMU на каждый PR: сборка и прогон долгие. Проверка идёт ночью и
  перед публикацией релиза.
- Обязательный OhMyBug в CI: код уходит во внешнее облако, ставится только
  по слову человека.
- Линт только изменённых файлов: любая правка `test-qemu.sh` требовала бы
  чинить все старые замечания, а на push в `master` нужна отдельная логика.
- Только уровень `error` у shellcheck: почти все полезные находки имеют
  уровень `warning`.

## Проверка

```bash
make unit
python3 scripts/lint.py install /var/tmp/lint-bin
PATH=/var/tmp/lint-bin:$PATH RUSTUP_TOOLCHAIN=1.85.0 python3 scripts/lint.py
```

После push ветки: зелёный workflow `pr-check` на PR.
