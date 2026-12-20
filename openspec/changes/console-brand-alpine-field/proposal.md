## Why

Полевая проверка ISO 1.4.9: на консоли логина логотип VGA-коричневый, на Alpine после установки русский MOTD становится квадратами, `sudo` у администратора не работает, установщик Alpine пишет что клиент портала уже в образе.

Источник правды на время реализации — этот change. As-built после правок — `docs/specs/console-login-brand.md` и `docs/specs/alpine-dual-track.md`. Wiki не дублировать.

## What Changes

- `/etc/issue` на локальной консоли красит wordmark ANSI-зелёным. Truecolor остаётся в `/etc/issue.net` для SSH.
- Alpine golden грузит `UniCyr_8x16` службой `consolefont` и ставит `fbcon=nodefer` в GRUB установленной системы.
- Alpine разрешает `%wheel` в sudoers. Администратор из мастера уже в `wheel`.
- Установщик Alpine не пишет, что клиент портала уже в образе, и не предлагает `sudo nida-onboard`.
- Autoinstall не пишет в закрытый fd 9 gauge.

## Capabilities

### New Capabilities

- `console-login-brand`: цвет логотипа консоли и кириллица MOTD после установки.

### Modified Capabilities

- `alpine-track`: шрифт консоли, sudo wheel, честный текст установщика про отсутствие клиента портала.
- `gui-installer`: текст экрана «Портал» и финиш не обещают клиент на Alpine; autoinstall без ошибки fd 9.

## Impact

- `rootfs/etc-issue`, `rootfs/alpine/etc-issue`, golden/live branding
- `scripts/alpine/10-golden-rootfs.sh`, `installer/lib/deploy.sh`
- `installer/lib/progress.sh`, `installer/lib/onboard.sh`, `installer/lib/install-run.sh`, GUI/TUI/dialog тексты портала
- `rootfs/nida-test-agent.sh`, unit, docs

## Non-goals

- Клиент `nida-onboard` в Alpine ISO (musl, отдельный бинарь).
- Пересборка и перепись тега `v1.4.9`.
- Truecolor на linux VT.
- Plymouth и netsurf-fb на Alpine.
