# Pack: выбор проверок

Читать перед запуском тестов / ISO / QEMU. **Не отключать** обязательные
релизные и installer safety gates. Длинные ISO/QEMU — по возможности
**отдельная** агентная сессия (не смешивать с docs-only / OpenSpec-draft).

## Матрица по типу изменения

| Характер diff | Минимум | Когда больше |
|---|---|---|
| Только `docs/`, wiki, `docs/agent/`, `CONTEXT.md`, `AGENTS.md` | Ссылки, орфография смысла; если трогали OpenSpec change — `openspec validate`. CI `pr-check` всё равно бежит | ISO/QEMU **не** нужны |
| `openspec/config.yaml` / change artifacts | `openspec doctor`; `openspec validate <change>` | — |
| Любой код / PR | `make unit`, `python3 scripts/lint.py`; CI `pr-check` (jobs `unit` и `lint`) зелёный до merge | Гейт ниже, если diff не docs-only |
| `installer/**`, `tests/unit/**` (без live/rootfs) | `make unit` (точечно — релевантные `tests/unit/*`) | Затронут поток GUI/TUI → переснять скрины; ISO — если нужно подтвердить live-пакеты |
| `live/`, `rootfs/`, payload, пакеты в образе, Plymouth, сервисы live, `onboard/` в образе | `make unit` + **ISO** (`make iso`) и целевой QEMU-сценарий | Полный `scripts/regress-full.sh` перед релизом / крупным installer change |
| `.github/workflows/`, `scripts/ci-qemu.sh` | `actionlint`, `bash tests/unit/test-ci-qemu-lint.sh` | Ручной `build-iso` без публикации до тега |
| Бамп версии / тег / release notes | Чеклист [release-ci.md](release-ci.md); последний `nightly-iso` зелёный; CI `build-iso` на теге | Локальный ISO не заменяет публикацию с тега |
| Зеркало дисков / LVM | Сценарий mirror в QEMU / тест-агент | См. `docs/specs/mirror-two-disk.md`, wiki Mirror-Disk-Replace |

Alpine-трек заморожен: `make iso-alpine` и QEMU для Alpine не требуются.

## Инструменты (как есть)

- `make unit` / `scripts/run-unit.sh` — fmt, clippy, test в `rust/` (нужны
  rustfmt и clippy), все `tests/unit` + `cargo test` в
  `onboard/` и `installer/tui-cursive/`. Тот же набор гоняет CI `pr-check`.
- `python3 scripts/lint.py` — shellcheck, ruff, clippy, cargo audit (job
  `lint`). Установка: `python3 scripts/lint.py install DIR`, нужен Rust
  1.85.0 с clippy. Новые замечания чинить в коде. `config/lint-baseline.tsv`
  хранит старые; подробности в `docs/specs/pr-check.md`.
- `make check` / `make test` — docker-хост и QEMU.
- `tests/unit/` — точечные unit (disk, doctor, config-json, quadlet, …).
  Новый тест запускает код и проверяет результат. Поиск строк в исходниках
  допустим для списков пакетов, unit-файлов и workflow.
- `scripts/test-qemu.sh` — QEMU-сценарии (`-smp 2`, 3 ГБ памяти, меняется через `QEMU_MEM`). После установки
  кадр логина и MOTD: `scripts/check-console-login.py`.
- `scripts/ci-qemu.sh` — тот же стенд в CI: `install` каждую ночь,
  `install` и `ota` перед публикацией. Логи в артефактах прогона.
  Спека: `docs/specs/ci-qemu.md`.
- `scripts/regress-full.sh` — полный регресс.
- Тест-агент на устройстве: `rootfs/nida-test-agent.sh` (id: одна фича —
  одна проверка) — единый источник полевых/стендовых id-проверок.

`cargo test` с `FakeTransport` не ловит отсутствие TLS у `ureq`. Живой
тест `ureq_get_https_portal_has_tls_backend` входит в `make unit`.

## Перед merge (код, не docs-only)

Merge только после зелёного `pr-check`. Дальше, до merge:

1. Охота по **финальному** diff. Охотник — отдельный контекст, не автор
   патча. Допустимо: второй агент или OhMyBug (`/bughunter:review`).
   OhMyBug шлёт diff/снимок репо в своё облако; ставить только по слову
   человека.
2. Второй агент (другая сессия, не автор) сверяет каждую находку с кодом:
   `REAL` / `NOT_REAL` / `UNCLEAR`. Чинит только `REAL`.
3. На каждый `REAL` high/medium: сначала тест, который **падает** на
   текущем коде, потом фикс.
4. Снова охота по новому diff. Стоп: нет `REAL`/`UNCLEAR` high/medium.
   Потолок — 3 круга, дальше человеку. `UNCLEAR` merge не открывает.
5. ISO / QEMU / живой HTTPS / сверка с порталом — по матрице выше, до
   тега. Чистый hunt баги не отменяет.

Готово: `pr-check` зелёный, гейт закрыт или diff docs-only, матрица
для этого diff выполнена.

## Перед ISO/QEMU

1. Остановить ненужные VM (`pgrep`/терминалы QEMU).
2. Worktree: реальный `build/payload` (не битый symlink в docker-mount).
3. После UI, попадающего в ISO: пересобрать ISO и прогнать согласованный
   регресс — в **отдельном** чате/агенте, с checkpoint если смена инструмента.
4. Успешный `scripts/test-qemu.sh` сам вызывает `scripts/clean-old-versions.sh`:
   ISO прошлых версий из `dist/` удаляются, текущая и проверенная версии и `build/payload`
   остаются. При FAIL артефакты не трогаются.

## Plymouth без железа

QEMU burst screendump (~0.2–0.5 с, сырые PPM, `virtio-vga`). Конфиг-чек ≠
отрисованный splash. Спека: `docs/specs/1.3.2-plymouth-verify.md`.
