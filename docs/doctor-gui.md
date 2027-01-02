# Руководство: nida-doctor GUI

Диагностика установленной Nida OS на консоли (HTML + `netsurf-fb`),
по аналогии с GUI-установщиком. Issue #56.
Спека: [`docs/specs/nida-doctor-gui.md`](specs/nida-doctor-gui.md).
CLI as-built: [`docs/specs/rust-nida-doctor.md`](specs/rust-nida-doctor.md),
[`docs/specs/1.2.8-nida-doctor.md`](specs/1.2.8-nida-doctor.md).
Установка / после firstboot: [`docs/installation.md`](installation.md) §5.
OTA с консоли: [`docs/update-gui.md`](update-gui.md) (issue #58).

Скрины — mock: `scripts/shot-update-gui.sh` (05–06 + update GUI);
00–04 — тот же doctor server с fixture JSON (как `tests/unit/test-doctor-gui.sh`).
На боксе тот же UI, данные живые.

## Запуск

На устройстве (нужен `/dev/fb0`, обычно root):

```bash
sudo nida-doctor --gui
# или
sudo nida-doctor-gui
```

Без framebuffer — exit ≠0 и hint CLI. Стенд QEMU: `NIDA_FB_SURFACE=sdl`.

CLI (SSH / скрипты):

```bash
nida-doctor              # полный отчёт
nida-doctor --quiet      # 0 = нет FAIL (WARN допустим)
nida-doctor --fix-hints
nida-doctor --json
```

## Что видно

1. **Progress** — идёт прогон (до ~30 с), auto-refresh.
2. **Сводка** — итог OK / WARN / FAIL, счётчики по группам.
3. **Группа** — каждая проверка + hint при FAIL/WARN.
4. **Только FAIL/WARN** — фильтр проблем.
5. **Обновить АТС** — только если на USB есть `nida-update-*.tar`+`.asc`
   → handoff в `nida-update --gui` (нет FB → CLI на консоли).
   Confirm YES **не** в doctor — только в мастере обновления.

Статусы: **OK** · **FAIL** · **WARN** · **SKIP**.
Проверки read-only (`--json` / `--quiet` не запускают OTA).

Группа **updates** (в т.ч.): `apt-upgradable`, `pre-update-snapshot`,
`mikopbx-image-pin`, `ota-package-present`, `ota-last-result`.
`apt-upgradable` читает текущий индекс apt и сам его не обновляет.

---

## Progress

![Progress](doctor-gui/shots/00-progress.png)

## Сводка

![Сводка](doctor-gui/shots/01-overview.png)

## Только FAIL/WARN

![Проблемы](doctor-gui/shots/02-problems.png)

## Группа disks (WARN зеркало)

![disks](doctor-gui/shots/03-group-disks.png)

## Группа system (FAIL NTP)

![system](doctor-gui/shots/04-group-system.png)

## Сводка с кнопкой «Обновить АТС»

Появляется, когда найден USB-пакет OTA. Имя пакета — над рядом кнопок.

![Сводка + Обновить АТС](doctor-gui/shots/05-overview-update.png)

## Handoff → nida-update --gui

После нажатия doctor сообщает о запуске мастера и предлагает закрыться
(освободить framebuffer). Дальше — шаги в [`update-gui.md`](update-gui.md).

![Handoff](doctor-gui/shots/06-handoff.png)
