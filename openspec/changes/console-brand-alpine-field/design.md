## Context

Linux VT обычно 16 цветов. SGR `38;2;109;155;10` ближайший к VGA — коричневый `(170, 85, 0)`. Debian live уже рисует кириллицу `CyrSlav-DejaVu30x16`. Alpine live грузит `UniCyr` только в `nida-installer.start`; установленная система остаётся на `default8x16`, служба `consolefont` не в runlevel. Админ Alpine в `wheel`, стоковый sudoers оставляет `%wheel` закомментированным.

## Goals / Non-Goals

- Goals: зелёный логотип на tty1, русский MOTD на Alpine, рабочий sudo, честный текст установщика Alpine.
- Non-Goals: musl-клиент портала, перепись `v1.4.9`.

## Decisions

- Локальный `/etc/issue`: `\033[1;32m`. `/etc/issue.net`: прежний truecolor.
- Alpine: `/etc/conf.d/consolefont` = `UniCyr_8x16`, `consolefont` в boot, GRUB `fbcon=nodefer`.
- sudo: drop-in `/etc/sudoers.d/wheel`, не править весь стоковый sudoers.
- Alpine onboard: не писать skip/wanted и не обещать команду.

## Rejected

- Оставить truecolor в `/etc/issue`: на VT даёт коричневый.
- Свой palette VT под `#6D9B0A`: лишняя настройка, 16-цветный зелёный уже читается как бренд.
- Включить `%wheel` правкой только комментария стокового файла: drop-in переживает обновление sudoers.

## Risks

- Ярко-зелёный VGA не равен `#6D9B0A`, но это зелёный бренда, не коричневый.
- Без `fbcon=nodefer` `setfont` на Alpine может снова дать rc=71.

## Verify

- Unit: issue ANSI, progress без gauge, alpine overlay grep, onboard alpine skip.
- ISO + QEMU `-smp 2`: кадр логина и MOTD, `scripts/check-console-login.py`.
