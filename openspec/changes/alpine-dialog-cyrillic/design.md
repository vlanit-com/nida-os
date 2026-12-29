# Design: alpine-dialog-cyrillic

- Проверка локали через `locale.setlocale` из python3 (python3 уже в live для
  `nida-probe` и `lang.sh`), а не `locale -a`: на musl список локалей зависит от
  `musl-locales` и не всегда отражает поддержку libc.
- `local.d` оставляет `LC_ALL=C.UTF-8` на старте процесса; `nida_lang_apply`
  перекрывает его выбранной локалью, если `setlocale` проходит. Так неизвестная
  локаль никогда не уходит в `dialog`.
- Terminus `ter-v16n.psf.gz` ставится из `font-terminus` в `terminus-font` самого Alpine
  3.25 — шрифт есть и в чистом CI `make iso-alpine`, не зависит от наличия Debian
  `build/rootfs/golden`. В PSF есть Unicode-таблица кириллицы (проверено для 3.25).

## Rejected alternatives

- Всегда `C.UTF-8` даже с `musl-locales`: `ru_RU.UTF-8` полезна для сортировки
  и программ, которые смотрят на locale, а не на `INSTALL_LANG`.
- Хранить `.psf.gz` бинарь в репозитории: правило AGENTS — генерация при сборке.

## Verify impact

- Unit: `tests/unit/test-installer-lang.sh` (проверка fallback и валидности LC_ALL).
- ISO/QEMU: сборка Alpine ISO; проверка кириллицы dialog при выборе Russian
  (`scripts/shot-alpine-installer-walk.sh` или ручной QEMU-прогон) отдельной сессией.
