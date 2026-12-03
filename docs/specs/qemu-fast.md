# Спека: быстрый QEMU (пирамида уровней)

Статус: **as-built** (локальная обёртка; CI на PR — later).

## Корень

Полный `test-qemu.sh install` / `regress-full` слишком долгий для
ежедневных правок UI/live. Нужна явная лестница: часто — короткое;
полный install — реже (перед тегом).

## Решение

- Уровни: `html-smoke` → `boot` → `ui-walk` → `install`.
- Единая точка: `scripts/qemu-fast.sh <level>` (делегирует в уже
  существующие `shot-gui-html.sh`, `test-qemu.sh`, `shot-installer-walk.sh`).
- Когда какой уровень + команды — `docs/agent/verification.md`
  («Быстрый QEMU»).
- ISO: `dist/VLANit-PBX-<version>-amd64.iso` или `ISO=…`.
- CI лёгкий на PR / тяжёлый на тег — **не** в этом изменении; сначала
  локальная обкатка.

| Уровень | Что проверяет | Нужен ISO |
|---|---|---|
| html-smoke | HTML GUI рендер (без framebuffer) | нет |
| boot | UEFI boot, установщик стартовал | да |
| ui-walk | проход TUI-мастера + скрины | да |
| install | полная установка (Т2…) | да |

## Отклонённые

- Сразу вешать уровни в CI PR — рано, пока не обкатаны локально.
- Новый длинный QEMU-сценарий вместо обёртки — дубль `test-qemu.sh`.
- Критерий PASS = HTML на QEMU screendump — отдельный follow-up после
  железа (`field-gui-tui-60-61`); headless часто → TUI fallback.

## Проверка

```bash
bash scripts/qemu-fast.sh help          # usage, exit 0
bash scripts/qemu-fast.sh html-smoke     # без ISO (нужен Playwright)
# с ISO:
bash scripts/qemu-fast.sh boot
bash scripts/qemu-fast.sh ui-walk
# редко:
bash scripts/qemu-fast.sh install
```

Неизвестный уровень / нет ISO для boot|ui-walk|install → exit 2.
