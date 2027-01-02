# Спецификация: Alpine ISO на 3.25

Статус: **as-built**, трек заморожен (`docs/specs/alpine-dual-track.md`). Дата: 2026-12-21.
Worktree этой сборки: ветка `feature/1.4.10-alpine-3.25`.
Продуктовый pin ISO-скриптов в этом worktree: `alpine:3.25`.

## 0. Корень

Latest stable Alpine на 2026-12-21: **3.25.1**.
Источник: https://alpinelinux.org/downloads/
(«Current Alpine Version 3.25.1 (Released Dec 15, 2026)»).
Подтверждение minirootfs:
https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/x86_64/latest-releases.yaml
(`version: 3.25.1`). Контейнер `alpine:3.25`: `/etc/alpine-release` = `3.25.1`.

Предыдущая проверка на 1.4.9 собирала ISO с `NIDA_ALPINE_IMAGE=alpine:3.25`,
pin оставался `alpine:3.21`. Stock `apk add` golden на 3.25 падал:
trigger `grub-2.16` запускал `update-grub`, `grub-probe` не канонизировал
`overlay`, apk 3.25 считал ошибку trigger фатальной. На 3.21 тот же probe
печатался, apk возвращал 0. Branding copy шёл через busybox `tar` без GNU
`--owner=0`, каталоги kit в golden оставались пустыми.

Клиент портала уже в master (PR 79): musl `/opt/nida/nida-onboard`,
OpenRC bootstrap/day-2. Этот бамп pin сохраняет тот порт.
`PORTAL_ENROL_MAC` не включался.

## 1. Решение

Pin · значение · файл · проверка:

- Образ Alpine для ISO · `alpine:3.25` (факт 3.25.1) ·
  `scripts/alpine/10-golden-rootfs.sh`, `20-live-rootfs.sh`,
  `30-initramfs.sh`, `scripts/measure-alpine-host.sh` ·
  `make iso-alpine`; `build/facts.json` поле `alpine_version`;
  `/etc/alpine-release` в golden.
- GRUB trigger при docker overlay · перед `apk add` пишется
  `/etc/update-grub.conf` с `disable_trigger=1` (штатный выход trigger
  пакета grub). После установки файл удаляется, в golden его нет.
  Прочие ошибки apk остаются фатальными. После `apk add` проверяются
  пакеты `openrc`, `linux-lts`, `grub`, `grub-efi`, `mkinitfs`, `podman`,
  `tar`. Файл: `scripts/alpine/10-golden-rootfs.sh`.
- Branding copy · в контейнере minirootfs ставится GNU `tar` из apk,
  затем прежний `tar --owner=0 --group=0`. Сборка падает, если нет
  `nida.css` и профилей `default`/`nida`. Файл:
  `scripts/alpine/10-golden-rootfs.sh`. На устройстве:
  `/usr/share/nida/branding/`, `/opt/nida/installer/branding/`.
- Musl-клиент · собирается на той же ветке Alpine, что образ:
  `scripts/build-onboard-musl.sh`, default `alpine:3.25`, артефакт
  `onboard/bin/nida-onboard-musl`. `scripts/alpine/build.sh` pin
  `alpine:3.25`, собирает musl до golden. Golden кладёт бинарь в
  `/opt/nida/nida-onboard`.
- Fallback экрана завершения установщика · `3.25`, если нет
  `/etc/alpine-release` · `installer/lib/install-run.sh`.

`scripts/alpine/build.sh` принимает только `alpine:3.25` /
`alpine:3.25.*`. Другой `NIDA_ALPINE_IMAGE` останавливает сборку ISO.

## 2. Отклонённые варианты

- Оставить default pin `alpine:3.21` после успешной сборки ISO 3.25.
- Глотать любой ненулевой код `apk add`.
- Класть Debian glibc `onboard/bin/nida-onboard` в Alpine ISO.
- Откатывать порт клиента из master при бампе pin.
- Собирать musl-клиент на `alpine:3.21`, пока образ ISO на `3.25`.
- Включать `PORTAL_ENROL_MAC`.

## 3. Проверка (факт)

### ISO

`make iso-alpine` в этом worktree: PASS, без `NIDA_ALPINE_IMAGE`.

- golden `/etc/alpine-release` = `3.25.1`
- kernel `7.3.10-0-lts`
- `build/facts.json` `alpine_version` = `3.25.1`
- branding: `nida.css` 6084 байт, logo SVG, профили `default` и `nida`
  с `logo.png`; `/etc/update-grub.conf` в golden нет
- ISO `dist/Nida-OS-1.4.10-alpine-amd64.iso` 647M
- SHA256 `81ff36901e3495ae0dc46c5736e9092386361380ef2c5370d28c4491baa47466`
- golden: `/opt/nida/nida-onboard` static-pie musl, ссылка
  `/usr/local/sbin/nida-onboard`, OpenRC `nida-onboard-bootstrap` и
  `nida-onboard-day2` в default

### QEMU

`make test-alpine` (`-smp 2`): PASS. Агент `NIDA_TEST_PASS` (49 checks),
включая `onboard-client`. Консоль: зелёный логотип, русский MOTD.
WARN: hostfwd `:8443` с хоста недоступен, `mikopbx-webui` у агента PASS.

### Клиент

- путь: `onboard/bin/nida-onboard-musl`
- `file`: `ELF 64-bit LSB pie executable, x86-64, static-pie linked`
- сборка: distro rust 1.100.1 внутри `alpine:3.25` (нет
  `rust:1.85-alpine3.25`)
- контейнер `alpine:3.25`: `os=3.25.1`, бинарь печатает usage
- `cargo test`: 72 passed
- golden `/opt/nida/nida-onboard`: тот же static-pie musl
- Debian glibc бинарь в этот worktree не собирался и в ISO не клался

## 4. Что остаётся

- Hostfwd HTTPS `:8443` с хоста в этом прогоне не ответил (агент webui PASS).
- Production enrol-коды на hold. `PORTAL_ENROL_MAC` не включать.
