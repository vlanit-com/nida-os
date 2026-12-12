## Why

Debian-трек даёт рабочий appliance, но ISO тяжёлый (~850 МиБ). Нужен
параллельный Alpine-трек с меньшим host-слоем при паритете установки и
сервисов (АТС в Podman, сеть, WG, doctor, OTA АТС), без ломки полевых
Debian-устройств.

## What Changes

- Установочный ISO **Alpine-трека**: OpenRC, apk, Podman без Quadlet.
- Сборка dual-track: Debian pipeline без регрессии; Alpine — отдельные
  шаги/`make` target на ветке.
- Установщик и firstboot на Alpine: те же контракты
  (`install-config.json`, LVM/Btrfs, payload АТС), адаптация init/сервисов
  под OpenRC.
- Doctor / online host-update: apk вместо apt на Alpine-треке.
- QEMU: сценарий install + проверка сервисов/АТС по аналогии с Debian.
- OpenSpec delta + as-built в `docs/specs/` после verify.

## Non-goals

- In-place миграция уже установленных Debian-устройств на Alpine.
- Cutover: удаление Debian-трека из продукта.
- Жёсткий потолок «ISO с АТС ≤500 МиБ» (payload АТС доминирует).
- Alpine + systemd ради сохранения Quadlet.
- Полный паритет GUI netsurf-fb, если пакета нет в Alpine — допустим
  TUI/dialog fallback на первом релизе трека (зафиксировать в design).
- Бамп релизного тега Debian master в этом change.

## Capabilities

### New Capabilities
- `alpine-track`: сборка/установка Alpine-образа, OpenRC-хост, Podman АТС
  без Quadlet, apk host-update, greenfield-only контракт.

### Modified Capabilities
- (нет обязательных изменений принятых Debian-capabilities; поведение
  Debian-трека не меняется)

## Impact

- `scripts/` (alpine rootfs/ISO), `Makefile`, overlays OpenRC,
  `installer/lib/*` (ветвление init), `rootfs/lib-checks.sh`,
  `snapshots/nida-update` online-ветка, QEMU tests
- Доки: этот change → archive → `openspec/specs/alpine-track/`;
  as-built `docs/specs/alpine-dual-track.md`
- Verify: `make` Alpine ISO + `scripts/test-qemu.sh install` (или
  alpine-обёртка) + doctor checks

## Source of truth

`openspec/changes/alpine-dual-track/` до archive. Полевой wiki не дублировать.
