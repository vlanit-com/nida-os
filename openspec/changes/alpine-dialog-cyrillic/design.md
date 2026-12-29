# Design: alpine-dialog-cyrillic

- Проверка локали через `locale.setlocale` из python3 (python3 уже в live для
  `nida-probe` и `lang.sh`), а не `locale -a`: на musl список локалей зависит от
  `musl-locales` и не всегда отражает поддержку libc.
- `local.d` оставляет `LC_ALL=C.UTF-8` на старте процесса; `nida_lang_apply`
  перекрывает его выбранной локалью, если `setlocale` проходит. Так неизвестная
  локаль никогда не уходит в `dialog`.
- `CyrSlav-DejaVu30x16.psf.gz` берётся из `build/rootfs/golden` Debian — пакет
  console-setup уже собирает этот шрифт, дублировать его в git не нужно.

## Rejected alternatives

- Всегда `C.UTF-8` даже с `musl-locales`: `ru_RU.UTF-8` полезна для сортировки
  и программ, которые смотрят на locale, а не на `INSTALL_LANG`.
- Хранить `.psf.gz` бинарь в репозитории: правило AGENTS — генерация при сборке.

## Verify impact

- Unit: `tests/unit/test-installer-lang.sh` (проверка fallback и валидности LC_ALL).
- ISO/QEMU: сборка Alpine ISO; проверка кириллицы dialog при выборе Russian
  (`scripts/shot-alpine-installer-walk.sh` или ручной QEMU-прогон) отдельной сессией.
