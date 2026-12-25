# Proposal: installer-lang-choice

## Why

Установщик и live Debian раньше стартовали на русском (`LC_ALL=ru_RU.UTF-8`,
live `/etc/default/locale`). Alpine live — dialog, строки установщика
тоже были на русском. Issue #84 про английский установщик был
отложен. Нужен английский по умолчанию при установке и первичной
настройке на Debian и Alpine, с выбором языка на самом первом экране.
Русский остаётся.

Источник правды на время реализации — этот change. As-built после
archive — `docs/specs/`. Wiki не дублирует требования. Issue #84 этим
change не закрывается.

## What Changes

- GRUB: первый пункт English по умолчанию; второй пункт ставит Русский
  (`nida.lang=ru`). Первый collect-экран мастера тоже даёт выбрать язык.
  По умолчанию English. На экране оба пункта видны сразу: English и
  Русский. Русский каталог остаётся.
- После выбора установка идёт на выбранном языке (GUI, TUI, dialog).
- Выбор пишется в `install-config.json` (`lang`: `en`|`ru`),
  `/run/nida/lang` и на цель: `/etc/nida/lang`, `/etc/nida/locale.env`,
  `/etc/default/locale`.
- Если выбора нет (autoinstall без `lang`, старый JSON) — English.
- Первичная настройка (firstboot, экран connect клиента портала) читает
  сохранённый язык; без файла — English. MOTD следует тому же языку:
  нет файла → English, `ru` → русский текст.
- Live Debian locale по умолчанию `en_US.UTF-8`. Alpine live locale
  остаётся `C.UTF-8`; UI dialog читает выбранный `lang`. На Alpine
  цель дополнительно получает `/etc/profile.d/nida-lang.sh` (login не
  читает `/etc/default/locale`). Опционально `nida.lang=en|ru` задаёт
  предвыбор на первом экране.

## Capabilities

### New Capabilities

- `installer-lang`: язык установки и первичной настройки, хранение
  выбора, дефолт English.

### Modified Capabilities

- `gui-installer`: первый экран — язык; дальше порядок прежний.

## Impact

- `installer/screens.yaml`, GUI, TUI, dialog, `config-json`, deploy
- live locale Debian, Alpine live/dialog, firstboot, службы
  `nida-onboard-connect`
- unit-тесты, галерея `docs/gui-installer.md`, `docs/alpine-installer.md`,
  README настроек

## Non-goals

- Закрытие GitHub issue #84 или любых других issues.
- Полный перевод doctor, OTA GUI, wiki, `docs/onboard.md`.
- Третий язык кроме English и Русский.
- Смена primary UI (`nida.ui=` по-прежнему только принудительно).
- ISO/QEMU в этой сессии: unit + HTML-скрины; образ — отдельная verify.
