## Context

Сейчас `scripts/build-onboard.sh` собирает glibc-бинарь в
`onboard/bin/nida-onboard`. Debian golden кладёт его в
`/opt/nida/nida-onboard` и включает systemd unit. Alpine golden
(`scripts/alpine/10-golden-rootfs.sh`, pin `alpine:3.21`) клиента не
копирует. `installer/lib/onboard.sh` на Alpine сразу выходит.
`portal_client_in_image()` в GUI считает Alpine без клиента.
Production executor в `onboard/src/bootstrap.rs` зовёт только
`systemctl`. TPM на Alpine уже есть: пакет `tpm2-tools`. См. proposal.md.

`console-brand-alpine-field` честно запретил обещать клиент на Alpine.
После порта этот запрет снимается: клиент в образе есть.

## Goals / Non-Goals

**Goals:** musl-бинарь на Alpine, OpenRC bootstrap/day-2, тот же
installer skip/wanted, PATH как на Debian, seal через `tpm2-tools`.

**Non-Goals:** реализация в этом ходе; бамп Alpine; `PORTAL_ENROL_MAC`;
снятие production enrol hold; перепись `v1.4.9`; пересборка ISO сейчас.

## Decisions

1. Отдельный musl-артефакт, не glibc-бинарь Debian.
   Сборка: контейнер Alpine 3.21 (`apk add rust cargo`) или
   `x86_64-unknown-linux-musl`. Результат кладётся отдельно от
   glibc `onboard/bin/nida-onboard`, чтобы Debian ISO не получил musl
   и наоборот. Предпочтение: Alpine-native dynamic musl в контейнере
   3.21; static допустим, если dynamic не стартует на golden.
   *Отклонено:* копировать Debian glibc-бинарь; `gcompat` как костыль.

2. Те же пути, что Debian.
   `/opt/nida/nida-onboard` и symlink `/usr/local/sbin/nida-onboard`.
   OpenRC `command=` смотрит в `/opt/nida`.
   *Отклонено:* только `/usr/bin`; другой каталог «чтобы не путать треки».

3. OpenRC init по образцу `rootfs/alpine/*.openrc`.
   `nida-onboard-bootstrap`: oneshot, нужен `state.json`, после сети.
   `nida-onboard-day2`: long-running `day2 --loop`, после bootstrap.
   В default runlevel, как прочие nida-службы Alpine. Эквивалент
   systemd `ConditionPathExists`: служба не считает ошибкой отсутствие
   state до enrol.
   *Отклонено:* systemd на Alpine; local.d вместо init.d.

4. Executor клиента ветвится по init.
   На OpenRC: `rc-update add` / `rc-service start` для фиксированных
   имён `nida-onboard-bootstrap`, `nida-onboard-day2` и
   `wg-quick.wg-box` (симлинк как у `wg-quick.wg0` в alpine-regress).
   Имена из pack игнорируются. На Debian остаётся `systemctl`.
   *Отклонено:* всегда `systemctl`; исполнять `units_enable` из pack.

5. Установщик без раннего Alpine-выхода.
   `configure_target_onboard` пишет skip/wanted на обоих треках.
   `install-run.sh` финиш, GUI `portal_client_in_image()`, unit-тест
   `test-onboard-install.sh` больше не ждут отказ Alpine.
   Dialog Alpine live берёт финиш из `install-run.sh`.
   *Отклонено:* оставить skip только на Debian.

6. TPM.
   Те же вызовы `tpm2_*`, пакет уже в Alpine golden. QEMU без TPM:
   проверять запуск бинаря и наличие служб; seal на QEMU не блокер,
   как в `seal-onboard-secrets-tpm`.
   *Отклонено:* требовать swtpm для приёмки порта.

7. Документы as-built и операторские.
   `docs/onboard.md`, `docs/installation.md`, `docs/gui-installer.md`,
   `docs/specs/alpine-dual-track.md`, README, CHANGELOG, `onboard/README.md`
   правятся когда клиент реально в Alpine ISO, не в черновике плана.

8. Архив.
   Если `console-brand-alpine-field` ещё не в `openspec/specs/`,
   сначала архивировать его, затем этот change: иначе archive вернёт
   запрет «Alpine не обещает клиент».

## Risks / Trade-offs

- [musl и ring/rustls] → crate уже на rustls без OpenSSL; проверить
  `cargo test` и запуск на Alpine 3.21 до ISO.
- [OpenRC нет ConditionPathExists] → start_pre выходит 0 без state,
  служба не валит boot.
- [wg-quick на Alpine] → тот же симлинк `wg-quick.<iface>`, что уже
  принят для `wg0`.
- [Два бинарных артефакта] → golden Debian и Alpine читают разные пути
  сборки; unit-тест ловит перепутанный glibc на Alpine (`ldd` / musl).

## Migration Plan

Реализация отдельной сессией после принятия плана. Debian ISO не
меняется по контракту. Уже установленные Alpine 1.4.9 без клиента
портал не получают задним числом: только новая установка с ISO после
порта. Откат: предыдущий Alpine ISO без клиента. Тег `v1.4.9` не
переписывать.

## Verify

- `cargo test` (логика не зависит от libc).
- Musl-сборка: бинарь стартует в `alpine:3.21`, unit/cargo если стенд
  позволяет.
- `bash tests/unit/test-onboard-install.sh` после смены Alpine-ветки.
- `make iso-alpine` и QEMU install `-smp 2`: бинарь на госте, PATH,
  OpenRC enabled, skip по умолчанию. Отдельная verify-сессия.
- TPM seal на железе с модулем; QEMU без TPM не валит проверку запуска.

## Open Questions

- Static musl vs Alpine-native: выбрать на первой сборке по факту
  запуска на golden 3.21, без смены pin.
