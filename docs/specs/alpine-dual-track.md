# Спецификация: Alpine dual-track (as-built)

Статус: **as-built** (ISO + QEMU install/agent verify). ADR:
`docs/adr/0005-alpine-dual-track-openrc.md`. OpenSpec change:
`openspec/changes/alpine-dual-track` (archive after validate).

## Заморозка

С 2027-01-02 трек заморожен до выбора базовой ОС (#133).

| Что | Значение | Файл | Проверка |
|---|---|---|---|
| Сборка в CI | только вручную, по тегу `v*` не запускается | `.github/workflows/build-iso-alpine.yml` | `tests/unit/test-compliance-check.sh` |
| Код трека | остаётся в репозитории, новые функции не добавляются | `scripts/alpine/`, `rootfs/alpine/` | — |
| Doctor | прежняя Bash-реализация, на Debian заменена Rust (#142) | `rootfs/alpine/{nida-doctor,lib-checks.sh,lib-checks-en.sh}` | `tests/unit/test-doctor-parity.sh` |
| Периодический doctor | прежний скрипт, на Debian заменён Rust (#143) | `rootfs/alpine/nida-doctor-scheduled.sh` | `tests/unit/test-doctor-scheduled.sh` |
| Проверки | `make iso-alpine` и QEMU для Alpine не требуются | `docs/agent/verification.md` | — |

Разморозка: вернуть в workflow триггер `push.tags: ["v*"]` и проверить
паритет с Debian. Уже выпущенные Alpine ISO остаются в релизах.

## 0. Корень

Dual-track: Debian (systemd/Quadlet/apt) остаётся; Alpine (OpenRC/Podman/apk)
— второй установочный ISO. Поле: только greenfield. Payload АТС общий.

## 1. Артефакты

| Артефакт | Как получить |
|---|---|
| Alpine ISO | `make iso-alpine` → `dist/Nida-OS-*-alpine-amd64.iso` (~600 MiB) |
| Alpine ISO в CI | ручной запуск `build-iso-alpine` (отдельно от `build-iso`) |
| Debian ISO | `make iso` (без регрессии) |
| QEMU install | `make test-alpine` или `NIDA_TEST_ISO=dist/…-alpine-….iso bash scripts/test-qemu.sh install` |

Сборка Alpine: `scripts/alpine/{10,20,30,build}.sh` + reuse `40-staging` / `50-iso`.
Pin образа: `alpine:3.25` (`NIDA_ALPINE_IMAGE`, факт `/etc/alpine-release`).
Спека бампа: `docs/specs/alpine-3.25-iso.md`.

## 2. Runtime

| Тема | Реализация |
|---|---|
| Init | OpenRC; `rc_cgroup_mode=unified` + `cgroups` в sysinit |
| АТС | `rootfs/alpine/mikopbx.openrc` + Podman (`--cgroup-manager=cgroupfs`) |
| Firstboot | `nida-firstboot` (oneshot `start()`); не стартует mikopbx сам (нет deadlock) |
| Secret | `nida-atc-secret` oneshot → `podman secret` |
| Doctor | `rootfs/alpine/lib-checks.sh` ветка `ID_LIKE=alpine` / `NIDA_TRACK=alpine` (apk, OpenRC) |
| Test agent | OpenRC `nida-test-agent` при `NIDA_TEST=1` |

## 3. Boot / installer

- `mkinitfs` features: `base keymap ata scsi usb virtio lvm btrfs raid` (feature `raid` даёт `dm-raid`; linear и raid1 используют один и тот же initramfs)
- Golden пересобирает `initramfs-lts` (не stock alpine без `sbin/lvm`)
- Installer chroot: жёсткий mount `/dev`/`/sys` (efivarfs для grub), verify `sbin/lvm`+`sbin/btrfs` в initrd
- GRUB: `root=/dev/vg0/root` + `rootflags=subvol=@` (mdev/LVM; не `/dev/mapper` и не UUID→`dm-N`)
- Overlay golden: скрипт-файл (`build/alpine-overlay.sh`), без вложенных `sh -c '…'` кавычек; без `/.dockerenv` в tar

## 4. Verify (факт)

Прогон QEMU (2026-12-07): `NIDA_TEST_PASS` (45 checks) — install, OpenRC,
SSH, nftables, Btrfs/LVM, Podman АТС (ready banner + webui внутри гостя),
doctor/apk-совместимые проверки. ISO ~599 MiB.

## 5. Паритет Debian → Alpine (сверка 2026-12-07)

| Фича (Debian) | Alpine | Статус |
|---|---|---|
| OpenRC/Podman АТС + firstboot + secret | да | OK |
| Doctor CLI + `lib-checks` alpine | да | OK |
| ATC password heal (#10) | OpenRC `nida-atc-password-heal` | OK (после rebuild ISO) |
| fail2ban sshd jail | apk + jail.d (polling/messages) | OK (после rebuild) |
| Doctor/OTA GUI ассеты (#56/#58) | файлы в golden | OK; runtime без `netsurf-fb` |
| `nida-update` / rollback / backup | да | OK |
| nftables / sshd harden / registries | да | OK |
| Installer primary HTML+FB | live `NIDA_UI=dialog` на tty1 | GAP GUI (нет netsurf-fb); dialog OK |
| Live dialog locale/font | `LANG=C.UTF-8` + `setfont UniCyr_8x16` + GRUB `fbcon=nodefer nida.ui=dialog` (`NIDA_ISO_SUFFIX` → docker `50-iso`); без glibc `nida-tui` в live | OK |
| Язык установки | dialog первый экран, дефолт English; цель `/etc/nida/lang` + profile.d | как Debian; спека `docs/specs/installer-lang.md` |
| TPM на confirm | dialog сводка: `tpm_confirm_line` (`cfm.tpm`); нет TPM не стоп | как Debian GUI; кадры `docs/alpine-installer/shots/08-summary.png` |
| issue/motd Alpine branding | `/etc/issue` ANSI green; `/etc/issue.net` truecolor; `rootfs/alpine/etc-{issue,motd}` | см. `docs/specs/console-login-brand.md` |
| Консоль после установки | `consolefont` boot + `UniCyr_8x16.psf.gz`, GRUB `fbcon=nodefer`; тире issue/MOTD ASCII | кириллица MOTD |
| sudo администратора | группа `wheel`, `/etc/sudoers.d/wheel` | `sudo` с паролем |
| Клиент портала | musl `/opt/nida/nida-onboard`, OpenRC bootstrap/day-2 | установщик пишет skip/wanted и `portal-url` |
| Plymouth тема nida | нет | GAP (follow-up) |
| unattended-upgrades apt | apk / chrony | N/A (другой стек) |
| logind HandlePowerKey | нет | N/A OpenRC |
| Quadlet / systemd units | OpenRC equivalents | N/A |

Скрины dialog-установки: `ISO=… bash scripts/shot-alpine-installer-walk.sh`
→ `build/alpine-shots/` (`-vga std`, sendkeys).

## 6. Follow-up

- Hostfwd HTTPS с хоста (`:8443`) — retries в `test-qemu.sh`; при FAIL смотреть nft/timing
- nft `skuid` localhost rule — паритет с Debian ruleset
- Online host-update path на apk в `nida-update` (частично)
- Plymouth theme + netsurf-fb (GUI doctor/installer) на Alpine

WireGuard: установщик включает `wg-quick.wg0` (симлинк OpenRC), не шаблон
`wg-quick`. Initramfs: feature `raid` (`dm-raid`) в golden и `install_bootloader`.
OTA: пакет `gpgv` в golden (проверка подписи `nida-update`).

Клиент портала: `scripts/build-onboard-musl.sh` собирает static-pie musl
`onboard/bin/nida-onboard-musl`. Golden кладёт его в
`/opt/nida/nida-onboard`, ссылка `/usr/local/sbin/nida-onboard`.
OpenRC: `/etc/init.d/nida-onboard-bootstrap` и `nida-onboard-day2` в
default. Production executor на Alpine зовёт `rc-update` / `rc-service`
для фиксированных имён, включая `wg-quick.wg-box`. Имена unit из pack
не исполняются. Pin образа: `alpine:3.25`.
