## 1. WireGuard OpenRC

- [x] 1.1 В `installer/lib/wireguard.sh` для Alpine: симлинк `wg-quick.wg0` и `rc-update add wg-quick.wg0`. Голый `wg-quick` в default не добавлять. `local.d` оставить только если init-скрипта нет
- [ ] 1.2 Строка в `docs/specs/alpine-dual-track.md`: включение `wg-quick.wg0`, не шаблона

## 2. Initramfs raid1

- [x] 2.1 Feature mkinitfs `raid` (Alpine 3.21) кладёт `dm-raid`
- [x] 2.2 Тот же список features в `scripts/alpine/10-golden-rootfs.sh` и `installer/lib/deploy.sh`. После `mkinitfs` проверка: в cpio есть `dm-raid`. Доп.: `nida-test-agent` `mirror-degraded-boot` принимает SOURCE `/dev/vg0/*` (Alpine), не только `/dev/mapper/vg0-*`
- [ ] 2.3 As-built: имя feature и что linear и raid1 делят один initramfs

## 3. OTA и бэкап на OpenRC

Скрипты, которые едут в образ Debian, — ветка `fix/debian-atc-scripts` (worktree `_wt/nida-os-debian-atc`, коммит поверх master). На Debian остаются systemctl, quadlet и apt. Проверка: ISO этой ветки и ISO Alpine-трека.

- [x] 3.1 `snapshots/nida-update`, `nida-rollback`, `nida-backup`: на Alpine `rc-service mikopbx` вместо `systemctl`; `nida-update` не вызывает `apt-get`. Ветка Debian без изменений. Коммит на `fix/debian-atc-scripts`. Доп.: `nida-backup` — `|| true` на GNU `df --output=avail` (Busybox + `set -e/pipefail` иначе silent exit → FAIL backup-created)
- [x] 3.2 `rootfs/nida-ota-test.sh` и `rootfs/nida-backup-test.sh`: проверка и stop/start АТС через OpenRC, когда нет systemd
- [x] 3.3 OpenRC oneshot `nida-ota-test` (cmdline `NIDA_TEST=ota`) и `nida-backup-test` (`NIDA_TEST=backup`). Без этого cmdline — выход 0. Поставить скрипты и runlevel в `scripts/alpine/10-golden-rootfs.sh`

## 4. Харнес QEMU

- [x] 4.1 `run_usb_scenario`: таймаут и `_TEST_FAIL` возвращают 1, чтобы `&& pass` не печатал ложный PASS
- [x] 4.2 `report_failures`: пустой `grep` не роняет сценарий при `set -e`

## 5. Проверка

- [x] 5.1 `make iso-alpine` (ISO `dist/Nida-OS-1.4.4-alpine-amd64.iso`)
- [x] 5.2 QEMU Alpine: Т2 install PASS; `ota` Т8 PASS; `backup` Т9 PASS; `mirror` (install+health+degraded+replace) PASS. Без emergency shell на raid1
