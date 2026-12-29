## 1. Реализация

- [x] 1.1 `musl-locales` и `terminus-font` в golden Alpine.
- [x] 1.2 Установка шрифта Terminus `ter-v16n` (fallback UniCyr) из пакета `terminus-font` в live Alpine.
- [x] 1.3 Проверка локали через `setlocale` с fallback `C.UTF-8` в `nida_lang_apply` и unit-тесты.

## 2. Проверка

- [x] 2.1 `tests/unit/test-installer-lang.sh` и `openspec validate alpine-dialog-cyrillic`.
- [x] 2.2 Сборка Alpine ISO и проверка dialog с выбранным русским языком в QEMU (Terminus `ter-v16n` из интеграционного Alpine ISO, screendump кадры языка и русского экрана без тофу).
