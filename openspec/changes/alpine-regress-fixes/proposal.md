## Why

Полный QEMU-регресс Alpine ISO `1.4.4` (2026-12-08) остановился на Т8, Т9 и загрузке зеркала. Т1–Т7 прошли. Установка доходит до `NIDA_INSTALL_DONE`, но три пути, которые Debian уже закрывает, на OpenRC не работают.

Источник правды на время реализации — этот change. As-built после archive — `docs/specs/alpine-dual-track.md`. В wiki план не переносится.

## What Changes

- WireGuard при установке на Alpine включается как `wg-quick.wg0` (симлинк OpenRC), а не вызовом шаблона `wg-quick` без имени интерфейса.
- Initramfs Alpine (`mkinitfs` в golden и в установщике) собирает модули dm-raid, чтобы raid1 LV `vg0/root` монтировался после reboot.
- `nida-update`, `nida-rollback`, `nida-backup` на Alpine перезапускают АТС через `rc-service` и не вызывают apt. Скрипты QEMU Т8/Т9 так же проверяют OpenRC, а не `systemctl`.
- В golden появляются OpenRC-oneshot для `nida-ota-test` и `nida-backup-test` с тем же смыслом, что systemd `ConditionKernelCommandLine` (`NIDA_TEST=ota` / `backup`).
- `scripts/test-qemu.sh`: провал USB-сценария не печатает ложный PASS; `report_failures` при пустом журнале не роняет сценарий через `set -e`.

## Capabilities

### New Capabilities

- нет

### Modified Capabilities

- `alpine-track`: старт WireGuard через `wg-quick.<iface>`; загрузка raid1-зеркала с initramfs; OTA и бэкап на OpenRC без apt/`systemctl`.

## Impact

- `installer/lib/wireguard.sh`, `installer/lib/deploy.sh` (mkinitfs features)
- `scripts/alpine/10-golden-rootfs.sh`, новые `rootfs/alpine/*.openrc`
- `snapshots/nida-update`, `snapshots/nida-rollback`, `snapshots/nida-backup`
- `rootfs/nida-ota-test.sh`, `rootfs/nida-backup-test.sh`
- `scripts/test-qemu.sh`
- Повтор: `make iso-alpine`, затем `ota`, `backup`, `mirror` (Т1–Т7 уже зелёные на текущем ISO и этим diff не ломаются, кроме общего golden)

## Non-goals

- Hostfwd `:8443` (агент `mikopbx-webui` PASS, с хоста WARN).
- Plymouth, netsurf-fb, nft `skuid`.
- Отдельный канал обновления хоста через apk вне `nida-update`.
- Поведение Debian-трека (systemd unit `wg-quick@wg0`, apt в `nida-update` на Debian).
