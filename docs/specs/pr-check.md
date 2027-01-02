# Спека: CI `pr-check` (as-built)

## Корень

Merge в `master` проходил без GitHub checks. Unit и `cargo test` жили
только на машине агента. `FakeTransport` не ловил отсутствие TLS у `ureq`.

## Решение

| Что | Значение | Файл | Как проверяется |
|---|---|---|---|
| Триггер | `pull_request`, push в `master` | `.github/workflows/pr-check.yml` | run на PR |
| Набор | `cargo fmt`, `clippy`, `test` в `rust/` + все `tests/unit` + `cargo test` onboard и tui | `scripts/run-unit.sh` | `make unit` |
| Rust | 1.85.0 + rustfmt, clippy | workflow шаг «Rust 1.85» | `rustc --version` в логе |
| Python | `python3-pil`, `python3-yaml` | workflow шаг «Python deps» | `test-console-login-brand.sh`, `test-installer-lang.sh` |
| ISO | на PR не собирается | тег `v*` → `build-iso` | `docs/specs/1.2.6-ci-release.md` |
| Лицензии | pin MikoPBX, lock-файлы, slim copyright; длительность `duration_ms` | `scripts/compliance/pr_scan.py` | шаг `License pin/lock scan` |

Гейт охоты по diff — `docs/agent/verification.md`, не CI.

## Отклонённые варианты

- ISO + QEMU на каждый PR: нет стабильного KVM на `ubuntu-latest`, сборка
  длинная. Остаётся локально / на теге.
- Обязательный OhMyBug в CI: код уходит во внешнее облако, ставится только
  по слову человека.

## Проверка

```bash
make unit
```

После push ветки: зелёный workflow `pr-check` на PR.
