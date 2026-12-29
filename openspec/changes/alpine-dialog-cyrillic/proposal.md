# Change: alpine-dialog-cyrillic

## Why

На Alpine live `nida_lang_apply` получает `C.UTF-8` из local.d и раньше оставлял
его, а шрифт ограничивался `UniCyr_8x16`. Без `musl-locales` локаль `ru_RU.UTF-8`
недоступна в musl; при слепой установке `LC_ALL=ru_RU.UTF-8` `dialog` теряет UTF-8.
Шрифт `UniCyr` мал и не совпадает с Debian live.

Источник правды во время реализации — этот change. As-built после archive:
`docs/specs/alpine-dual-track.md` и `docs/alpine-installer.md`. Wiki не дублируется.

## What Changes

- Golden Alpine ставит `musl-locales` и `terminus-font`.
- Live Alpine ставит на `tty1` шрифт Terminus `ter-v16n.psf.gz` из пакета
  `terminus-font` самого Alpine (есть в чистом CI без Debian golden), fallback UniCyr.
- `nida_lang_apply` проверяет локаль через libc (`setlocale`) и падает на
  `C.UTF-8`, если выбранная локаль недоступна. Язык интерфейса (`INSTALL_LANG`)
  при fallback не меняется.

## Non-goals

- Перевод primary UI Alpine с dialog на HTML GUI в этом change.
- Пересъёмка галереи скриншотов без смены экранов и текстов.
- Настройка локали часового пояса или системных служб за пределами установщика.
