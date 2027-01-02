# Pack: сборка, CI, релизы

Читать при бампе версии, тегах, CHANGELOG, правках `.github/workflows/`,
подписи ISO, слиянии длинных feature-веток.

## CI `pr-check`

- Workflow: `.github/workflows/pr-check.yml`.
- Триггеры: `pull_request` и push в `master`.
- Шаги: `python3-pil` + `python3-yaml`, Rust 1.85, `scripts/run-unit.sh`
  (`tests/unit` + `cargo test` в `onboard/` и `installer/tui-cursive/`).
- Job `lint`: `scripts/lint.py` — shellcheck 0.12.0, ruff 0.17.8, clippy
  1.85.0, cargo audit 0.23.0 по всем `Cargo.lock`. Старые замечания в
  `config/lint-baseline.tsv`. Спека: `docs/specs/pr-check.md`.
- Чтобы красный `pr-check` блокировал merge, в защите ветки `master`
  нужны обязательные проверки `unit` и `lint`.
- ISO на PR **не** собирается. Сборка образа — тег `v*`, `workflow_dispatch`
  и ночной `nightly-iso`.

## CI `nightly-iso`

- Workflow: `.github/workflows/nightly-iso.yml`, 01:23 UTC или вручную.
- Собирает Debian ISO из `master`, проверяет размер и гоняет QEMU `install`.
  Ничего не публикует, ключ релиза не получает.
- При ошибке или таймауте шага открывает issue, при успехе закрывает его. Логи в артефакте
  `nightly-logs-*`. Перед тегом убедиться, что последний прогон зелёный.
- Merge в `master` — после зелёного `pr-check`. Гейт охоты: [verification.md](verification.md).
- Push workflow-файлов требует scope `workflow` у токена
  (`gh auth refresh -s workflow`).

## CI `build-iso` (с 1.2.6)

- Workflow Debian: `.github/workflows/build-iso.yml`.
- Push тега `v*` → `build-iso` из исходников тега. Debian публикует релиз
  (`--verify-tag`).
- Alpine-трек **заморожен** до решения #133: новые функции и перенос на
  Rust делаются только для Debian. Код Alpine остаётся в репозитории.
- Workflow Alpine: `.github/workflows/build-iso-alpine.yml` — только
  вручную. Собирает `make iso-alpine`, подписывает checksums, с
  `release: true` догружает `*-alpine-amd64.iso` в релиз от `build-iso`
  (без `--clobber`). Разморозка: вернуть в `on:` триггер `push.tags: ["v*"]`.
- Ручной запуск: `workflow_dispatch` (артефакт или `release: true`).
- **Тег и файлы релиза после публикации не меняются.** Локально ISO не
  пересобирать «поверх» опубликованного релиза — бамп версии → новый тег.
- Подпись: `scripts/sign-release.sh` → `dist/*.iso.sha256`; pub —
  `rootfs/etc-nida-release.pub`; секрет CI —
  `RELEASE_GPG_PRIVATE_KEY`. Проверка подписи обязательна при выкладке
  ISO из любого источника.
- **License report** (после size guard, до публикации):
  `make compliance-inventory` + `make compliance-verify`. Сейчас
  `compliance/policy.yaml` `enforce: report`: BLOCK пишется в
  `check.json` и не останавливает ISO/OTA. `enforce: block` включают
  отдельно. На новый тег кладутся `inventory.json`,
  `inventory.diff.{json,txt}`, SBOM SPDX, notices, `sources-urls.json`
  и `licences.tar.gz` (Debian и Alpine kit);
  уже опубликованные файлы не заменяются.
  Если Alpine ISO этой версии уже лежит в релизе, новые compliance-файлы
  на тот же тег не добавляются.   Diff берёт `inventory.json` предыдущего
  релиза через `gh release download`. Нет ассета — stub. Ошибка
  скачивания, если ассет уже есть в релизе, валит job.
  OTA: `scripts/build-update-package.sh` тот же отчёт.
  Спека: `docs/specs/license-compliance.md`.
- **QEMU до публикации**: `scripts/ci-qemu.sh run install ota` после
  compliance и до подписи. Ошибка или таймаут (45 мин на сценарий)
  останавливает job, релиз не создаётся. Логи в артефакте `qemu-logs-*`.
  Тестовый OTA-пакет подписывается ключом релиза. После случайного сбоя
  перезапустить job; при настоящей ошибке исправить и выпустить новую
  версию. Спека: `docs/specs/ci-qemu.md`.
- **Guard размера ISO** (после `make iso`): `scripts/check-iso-size.sh`
  против `output.iso_baseline_mib` / `iso_size_margin_pct` в
  `config/build.yaml`. Спека: `docs/specs/iso-size-guard.md`. При
  осознанном росте образа — поднять baseline в том же PR.

## Бамп и changelog

До тега обновить `distro.version` в `config/build.yaml`. Это единственное
место с версией: имя ISO, `/etc/os-release`, motd и `release-manifest.yaml`
сборка формирует сама (`scripts/versions-common.sh`).

Смена MikoPBX: `mikopbx.image` и `mikopbx.digest` в том же файле, затем
`scripts/pull-mikopbx.sh`. Копии тега в коде ловит
`tests/unit/test-single-version.sh`. Спека: `docs/specs/mikopbx-pin.md`.

Секция `## X.Y.Z` в `CHANGELOG.md` — **до** тега (часть исходников
коммита тега). Без секции workflow опубликует автогенерацию + WARN.

CHANGELOG — через stop-slop: факты, без штампов («починен корнем»,
«вообще», «один источник правды» и т.п.).

Документы: README «Правило релизов (CI)»; идея #11 в
`docs/ideas/engine-package.md` (РЕАЛИЗОВАНО).

## Параллельные ветки

- Полевые фиксы, релизы и перенос на Rust — короткие ветки → master.
- Перенос на Rust: один модуль на PR, правила в
  `docs/adr/0006-rust-system-tools.md`. Срочный фикс того же модуля
  вливается первым, затем ветка переноса обновляется.
- Ветки `feature/python-migration` и `feature/media-python-port`
  заморожены.

## Полевой фидбек

Пункты тестов на железе — спека (корень → решение → проверка) до или
вместе с фиксом; открытые пункты — в notes релиза.
План выезда: `docs/specs/field-visit-plan.md`.
Бланк отметок на объекте: `docs/hardware-checklist.md`.
Приёмка сборки к проду: `docs/prod-readiness-checklist.md`.
