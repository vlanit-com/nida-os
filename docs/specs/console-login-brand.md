# Консоль логина: цвет логотипа и кириллица

Статус: **as-built**. OpenSpec: `openspec/changes/console-brand-alpine-field/`.

## Корень

Linux VT обычно 16 цветов. SGR truecolor `38;2;109;155;10` ближайший к палитре VGA — коричневый `(170, 85, 0)`. На Alpine live `UniCyr` грузится только в установщике; установленная система оставалась на `default8x16`, MOTD становился квадратами. В `UniCyr_8x16` нет U+2014, поэтому тире в issue и MOTD на Alpine ASCII. Админ Alpine в `wheel`, стоковый sudoers держал `%wheel` выключенным.

## Решение

| Что | Значение | Файл на устройстве | Проверка |
|---|---|---|---|
| Логотип tty | `\033[1;32m` | `/etc/issue` | кадр логина, `scripts/check-console-login.py --mode login` |
| Баннер SSH | truecolor `#6D9B0A` | `/etc/issue.net` | файл в golden |
| Debian шрифт | `CyrSlav-DejaVu30x16` | `/etc/vconsole.conf` (часто symlink на `/etc/default/keyboard`) | агент `console-font-cyrillic`, MOTD |
| Alpine шрифт | `UniCyr_8x16.psf.gz` | `/etc/conf.d/consolefont`, `consolefont` в boot | агент `console-font-cyrillic`, MOTD |
| Alpine тире | ASCII `-`, не U+2014 | `/etc/issue`, `/etc/issue.net`, `/etc/motd`, строки установщика на tty | `tests/unit/test-console-login-brand.sh`, кадр MOTD |
| Alpine GRUB | `fbcon=nodefer` | `/etc/default/grub` | cmdline после установки |
| Alpine sudo | `%wheel ALL=(ALL:ALL) ALL` | `/etc/sudoers.d/wheel` | агент `sudo-works`, `sudo` админа |

## Отклонено

- Truecolor в `/etc/issue`: на VT коричневый.
- Своя палитра VT под точный `#6D9B0A`.
- Клиент `nida-onboard` в Alpine ISO в этом change.

## Проверка

- `bash tests/unit/test-console-login-brand.sh`
- `bash tests/unit/test-onboard-install.sh`
- QEMU `-smp 2`: логин и MOTD после установки
