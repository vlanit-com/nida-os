# Язык установки и первичной настройки

Статус: **as-built**. OpenSpec: `openspec/changes/installer-lang-choice/`.

## Корень

Установщик и live Debian раньше стартовали на русском. Нужен English
по умолчанию и выбор языка на первом экране. Русский остаётся.
То же поведение на Alpine ISO: live UI — dialog, не HTML.

## Решение

| Что | Значение | Файл на устройстве | Проверка |
|---|---|---|---|
| Дефолт UI | English | Debian live `/etc/default/locale` (`en_US.UTF-8`); Alpine live `C.UTF-8` | первый экран мастера / dialog |
| Выбор | `en` или `ru` | GRUB второй пункт; первый экран мастера оба пункта видны; `/run/nida/lang`, `install-config.json` `lang` | `tests/unit/test-installer-lang.sh` |
| MOTD | English по умолчанию; `ru` → русский текст | `/etc/motd`, шаблоны `/etc/nida/motd.en` и `/etc/nida/motd.ru` | после входа `cat /etc/motd` |
| Цель | тот же код | `/etc/nida/lang`, `/etc/nida/locale.env`, `/etc/default/locale`; Alpine ещё `/etc/profile.d/nida-lang.sh` | `cat /etc/nida/lang` |
| Setup | firstboot и консоль `nida-onboard` | locale.env / `/etc/nida/lang`; нет файла → English | экран connect, логи firstboot |
| Autoinstall | ключ `lang`, иначе `en` | те же файлы цели | YAML без `lang` |
| Предвыбор | `nida.lang=en\|ru` | kernel cmdline live | первый экран с этим пунктом |
| Alpine live | UI по `lang`, locale `C.UTF-8` | `scripts/alpine/20-live-rootfs.sh` | dialog первый экран English |

Каталоги строк: `installer/i18n/en.json`, `installer/i18n/ru.json`.
На Alpine live locale не переключают на `en_US.UTF-8`: musl/ncurses
держат `C.UTF-8`, строки dialog читают каталог выбранного языка.
Сводка confirm (в т.ч. `cfm.tpm`) идёт на том же языке.

## Отклонено

- Пропуск экрана языка при интерактивной установке.
- Третий язык.
- Закрытие issue #84 этим изменением.
- Смена Alpine live UI с dialog на HTML.

## Проверка

- `bash tests/unit/test-installer-lang.sh`
- `bash tests/unit/test-config-json.sh`
- Скрин `docs/gui-installer/shots/01-language.png`
- Скрин `docs/alpine-installer/shots/02-language.png`
- Скрин Alpine confirm: `docs/alpine-installer/shots/08-summary.png`
