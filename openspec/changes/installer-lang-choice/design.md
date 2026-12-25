# Design: installer-lang-choice

## Context

Сейчас UI установщика на русском, live Debian `LANG=ru_RU.UTF-8`.
Клиент `nida-onboard` уже рисует enrol/connect по `NIDA_ONBOARD_LANG`
или `LANG` (иначе English). См. proposal.md.

## Goals / Non-Goals

**Goals:**
- Первый экран — язык; дефолт English; Русский доступен.
- Один код языка для GUI, TUI, dialog, цели и setup.
- Autoinstall и отсутствие ключа → English.

**Non-Goals:**
- Перевод всех системных служб и doctor.
- Пропуск экрана языка при интерактивной установке.

## Decisions

1. Код языка `en` | `ru`, не полный locale в JSON.
   На цель пишется `LANG=en_US.UTF-8` или `ru_RU.UTF-8`.
   *Альтернатива:* только locale без `lang` — UI-строки сложнее мапить.

2. Экран `lang` в `screens.yaml` первым collect.
   Заголовок двуязычный (`Language / Язык`), чтобы экран читался до выбора.
   *Альтернатива:* `nida.lang=` сразу пропускает экран — человек не выбирает.

3. Каталоги `installer/i18n/en.json` и `ru.json`.
   GUI и TUI читают JSON; bash — через короткий python lookup.
   *Альтернатива:* gettext — лишняя зависимость в live.

4. `nida.lang=` только предвыбор на первом экране, не пропуск.
   Autoinstall: ключ `lang`, иначе `en`. Экран не показывается.

5. Setup: `/etc/nida/lang` + `/etc/nida/locale.env`
   (`LANG=…`, `NIDA_ONBOARD_LANG=…`). Connect unit читает locale.env,
   иначе файл `lang`. Клиент: `NIDA_ONBOARD_LANG`, иначе `/etc/nida/lang`,
   иначе `LANG`. Нет файла → English. Alpine login читает
   `/etc/profile.d/nida-lang.sh`.

6. Строки зонда TPM/`warnings` локализуются по `INSTALL_LANG`.
   Поля `tpm.json` те же; текст `reason` на языке установки.

## Risks / Trade-offs

- [Старый install-config без lang] → English.
- [Прогресс GUI после collect] → читать `/run/nida/lang` и JSON.
- [Alpine live LANG=C.UTF-8] → UI всё равно по выбранному `lang`, не по locale.
- [Alpine login без PAM locale] → `/etc/profile.d/nida-lang.sh`.
- [Dialog не писал JSON] → после collect `config_json_save`.

## Verify

- Unit: JSON lang, GUI первый экран English, POST ru, screens.yaml,
  dialog/Alpine (`C.UTF-8`, firstboot, profile.d, walk language).
- HTML-скрины языка и обновлённой галереи (`scripts/shot-gui-html.sh`).
- Dialog language frame: локальный рендер → `docs/alpine-installer/shots/02-language.png`.
- ISO/QEMU — отдельная сессия.
