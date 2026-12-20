# Checkpoint: debian-build-current-packages

| Поле | Значение |
|---|---|
| OpenSpec change | debian-build-current-packages |
| Stage | implement |
| Done (кратко) | 2.1 замер текущего full-upgrade; 3.1–3.3 скрипты; 4.1 as-built/README/CHANGELOG/architecture |
| Remaining (кратко) | 3.4 замер после правки; 5.1 make iso; 5.2 QEMU install |
| Files touched | scripts/10-golden-rootfs.sh, scripts/20-live-rootfs.sh, docs/specs/1.2.5-kernel-latest.md, docs/specs/1.2.3-field-fixes.md, README.md, CHANGELOG.md, docs/architecture.md, tasks.md, checkpoint.md |
| Last verify | grep 10/20 + bash -n + `openspec validate debian-build-current-packages` и `--strict`: PASS. `make iso` в этой сессии не запускался |
| Blockers | нет для реализации. Verify ISO/QEMU отдельно. Во время 3.4/ISO не пересекаться с чужим Alpine QEMU в этом worktree |
| Next action | verify-сессия: `make iso`, логи без full-upgrade, guard ядра, затем QEMU `-smp 2` |

## Замеры

Скрипты до правки не писали секунды в журнал. Замер: шаги 10 и 20 в
`nida-build:1.2`, wall-clock от строки `apt full-upgrade` до
`проверка последнего ядра`. Полный `make iso` для 2.1 не гонялся.

До правки (2026-12-20, текущие кандидаты trixie на момент прогона):

- golden `full-upgrade`: 65.262 с
- live `full-upgrade`: 67.751 с
- golden `mmdebstrap` в том же прогоне: 254.3354 с (это bootstrap, не upgrade)

После правки: не измерялось. Сравнение с 2.1 будет в verify после сборки
golden/live. Экономию заранее не обещать.

## Поведение после правки

`mmdebstrap` 1.5.7 получает сьют `trixie` и три MIRROR в apt one-line:

```
deb http://deb.debian.org/debian trixie main contrib non-free-firmware
deb http://deb.debian.org/debian-security trixie-security main contrib non-free-firmware
deb http://deb.debian.org/debian trixie-updates main contrib non-free-firmware
```

`debian.list` с теми же строками пишется после bootstrap. Guard
`--only-upgrade linux-image-amd64` и `Installed == Candidate` на месте.
`apt-get update` оставлен перед guard: mmdebstrap чистит apt lists.
