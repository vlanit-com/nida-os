# Alpine installer — dialog walk (скрины)

Live Alpine: `NIDA_UI=dialog` на `/dev/tty1` (`LANG=C.UTF-8`,
`setfont UniCyr_8x16`). GRUB Alpine: `fbcon=nodefer nida.ui=dialog`
(через `NIDA_ISO_SUFFIX=-alpine` в docker `50-iso`). Без `fbcon=nodefer`
deferred fbcon → `setfont` rc=71 → тофу вместо кириллицы. Снять:
`bash scripts/shot-alpine-installer-walk.sh` → `build/alpine-shots/`
и копия в `docs/alpine-installer/shots/`.

Кадры GRUB / dialog 01–11 — из `build/alpine-shots` (walk 1.4.7, Nida).
`07b` и login 13–15 — mock под текущий `/etc/issue` (NIDA wordmark);
полный post-reboot walk — после пересборки ISO с обновлённым
`rootfs/alpine/etc-issue`.

---

## GRUB

![GRUB](alpine-installer/shots/01-grub-menu.png)

## Экран 1 — оборудование

![Оборудование](alpine-installer/shots/02-hardware.png)

## Экран 2 — диск

![Выбор диска](alpine-installer/shots/03-disk-select.png)

![Подтверждение диска](alpine-installer/shots/03b-disk-confirm.png)

### Режим / зеркало RAID1

![Режим дисков](alpine-installer/shots/04-disk-mode.png)

![Второй диск](alpine-installer/shots/04b-mirror-disk2.png)

![Подтверждение зеркала](alpine-installer/shots/05-mirror-confirm.png)

## Экран 3 — сеть

![Сеть](alpine-installer/shots/06-network.png)

## Экран 4 — система

![Параметры системы](alpine-installer/shots/07-system-params.png)

## WireGuard (пример «вкл»)

![Listen port](alpine-installer/shots/07b-wireguard-port.png)

## Сводка

![Сводка](alpine-installer/shots/08-summary.png)

## Прогресс установки

![Ранний gauge](alpine-installer/shots/09-gauge-early.png)

![Середина](alpine-installer/shots/10-gauge-mid.png)

![Позже (~MikoPBX)](alpine-installer/shots/11-gauge-progress.png)

---

## После установки — boot

![Boot GRUB→kernel](alpine-installer/shots/13-post-reboot-console.png)

## Login

![Login](alpine-installer/shots/15-login-or-console.png)

Баннер login: `rootfs/alpine/etc-issue` — Alpine + OpenRC + Podman + MikoPBX.

---

## GUI (HTML-мастер)

Тот же мастер, что primary на Debian (`netsurf-fb`). На Alpine ISO
`netsurf-fb` нет — live остаётся dialog. Кадры мастера —
`docs/gui-installer/shots/`. Финиш на Alpine пишет `Alpine:`
(`install_finish_text`), отдельный кадр ниже.

![Экран 1. Оборудование](gui-installer/shots/01-hardware.png)

![Экран 2. Диск](gui-installer/shots/02-disk.png)

![Экран 2. RAID1](gui-installer/shots/02b-disk-raid.png)

![Экран 3. Сеть](gui-installer/shots/03-network.png)

![Экран 4. Система](gui-installer/shots/04-system.png)

![Экран 5. WireGuard](gui-installer/shots/05-wireguard.png)

![Экран 6. Подтверждение](gui-installer/shots/06-confirm.png)

![Прогресс](gui-installer/shots/07-progress.png)

![Финиш](alpine-installer/shots/gui-08-finish.png)
