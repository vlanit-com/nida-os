## 1. Реализация

- [x] 1.1 `musl-locales` и `terminus-font` в golden Alpine.
- [x] 1.2 Копирование и установка шрифта `CyrSlav-DejaVu30x16` (fallback Terminus/UniCyr) в live Alpine.
- [x] 1.3 Проверка локали через `setlocale` с fallback `C.UTF-8` в `nida_lang_apply` и unit-тесты.

## 2. Проверка

- [x] 2.1 `tests/unit/test-installer-lang.sh` и `openspec validate alpine-dialog-cyrillic`.
- [ ] 2.2 Сборка Alpine ISO и проверка dialog с выбранным русским языком в QEMU (после merge, не блокер кода).
