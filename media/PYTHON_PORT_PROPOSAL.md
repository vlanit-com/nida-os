# Перенос проекта ОС (media/) на Python — предложение

Аудит 14.11.2026. Объект: `media/` — загрузочная флешка VLANit и два этапа
превращения мини-ПК в бокс (stage 1: бэкап Windows через Clonezilla; stage 2:
gate + автоматическая установка Ubuntu 26.04 на RAID1).

## Состав и среды исполнения

| Компонент | Строк | Где выполняется | Python 3 на месте? |
|---|---|---|---|
| `vlboot/stage2/gate.sh` | 258 | early-command инсталлятора Ubuntu 26.04 | Да (subiquity на нём работает) |
| `vlboot/stage2/late.sh` + `add-mirror-disk.sh` + `error.sh` | 299 | late-commands / целевая система | Да |
| `vlboot/lib/common.sh` | 131 | общий для stage1/stage2 | — |
| `vlboot/stage1/backup.sh` + `restore.sh` | 316 | Clonezilla Live (Debian-based) | Не гарантировано, проверить на живой флешке |
| `build.sh` + `scripts/` (write/refresh/snapshot/guard) | ~250 | Mac (macOS, diskutil) | Да |
| `tests/` (QEMU-стенд t5–t9) | ~300 | Mac, оркестрация VM | Да |
| `grub.cfg` ×2, `user-data.tmpl` | 188 | GRUB / autoinstall | не код → остаются |

## Предложения (по выгоде/риску)

### 1. Mac-конвейер: build.sh + scripts/ → Python (лучший первый кандидат)

Скрипты парсят текстовый вывод `diskutil list` — самое храткое место.
macOS даёт `diskutil list -plist` (структурированный XML): в Python разбор
тривиален. Guard/snapshot/diff-логика становится кодом с типами.

Пакет `media/tooling/` (stdlib-only): `build` (стейджинг + MANIFEST.sha256),
`stick write|refresh|snapshot` через `-plist`. Бокс не трогает.
Оценка: 2–3 дня, риск нулевой.

### 2. QEMU-стенд tests/ → Python

Оркестрация VM через nc к monitor-сокетам, APFS-клоны стика, evidence текстом.
На Python: subprocess-менеджмент с таймаутами, результаты в junit.xml,
параллельность. Тесты t5–t9 нужны как приёмочный контроль для п.3–4.
Переносить вместе с п.1 (одна среда — Mac). Оценка: +2 дня.

### 3. Stage 2: gate.sh + late.sh + add-mirror-disk.sh + common.sh (~690 строк) → Python

Среда инсталлятора гарантированно имеет python3. Сейчас gate.sh определяет
диски, считает RAID по меньшему диску, пишет GPT через sgdisk и sed-ом правит
`/autoinstall.yaml` — всё на парсинге текстового вывода lsblk/parted.
В Python: `lsblk --json`, `sfdisk --json`, чистые функции с юнит-тестами.

Два обязательных условия:
- Только stdlib, упаковано в zipapp (`python3 -m zipapp`): на флешке нет pip.
- Приёмка — стенд t5–t9 целиком. gate.sh — предохранитель перед стиранием
  дисков; bash-версию держим до зелёных тестов.

autoinstall.yaml: PyYAML может отсутствовать в системном python3 — проверить
наличие, иначе аккуратный построчный редактор с тестами.
Оценка: 1 неделя + прогон стенда.

### 4. Stage 1: backup.sh + restore.sh (316 строк) — после проверки среды

Clonezilla Live не гарантирует python3. Сначала: `which python3` на живой
флешке. Если есть — переносим zipapp-ом по той же схеме; если нет — оставляем
bash (работа у ocs-sr, Python дал бы мало).

## Что остаётся как есть

- `grub.cfg` (язык GRUB), `user-data.tmpl` (данные, autoinstall YAML),
  `s1-fallback/boot/grub.cfg` (три строки).

## Итог

~2 недели суммарно. Mac-конвейер (1–2) — чистая выгода без риска; stage 2 (3)
— самое ценное (предохранитель дисков перестаёт зависеть от sed/grep), но
только zipapp+stdlib и под стендом; stage 1 (4) — решение после проверки.
Приёмочный критерий на всё — существующий QEMU-стенд issue 404.

## Задачи

- Epic: перенос media/ на Python
- #1 Mac-конвейер: build + stick scripts → Python
- #2 QEMU-стенд t5–t9 → Python
- #3 Stage 2 (gate/late/add-mirror-disk) → Python zipapp
- #4 Stage 1 (backup/restore) — проверить python3 в Clonezilla, затем решить
