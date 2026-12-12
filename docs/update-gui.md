# Руководство: nida-update GUI

Мастер обновления образа MikoPBX на консоли (HTML + `netsurf-fb`).
Тот же визуальный стиль, что doctor: тёмный фон `#0a0a0a`,
акцент зелёный `#6D9B0A` / `#BAD52A`, кнопки primary/secondary,
logo `nida-wordmark-on-dark`.

Issue [#58](https://github.com/vlanit-com/nida-os/issues/58).
Спека: [`docs/specs/nida-update-gui.md`](specs/nida-update-gui.md).
Связано: doctor GUI [`docs/doctor-gui.md`](doctor-gui.md), pin/bump
[`docs/specs/mikopbx-update.md`](specs/mikopbx-update.md).

Скрины ниже — mock (`scripts/shot-update-gui.sh`). На устройстве тот же UI;
пакет с USB, путь реальный.

Пересъёмка:

```bash
bash scripts/shot-update-gui.sh
# → docs/update-gui/shots/*.png
# → docs/doctor-gui/shots/05-overview-update.png, 06-handoff.png
```

## Запуск

```bash
sudo nida-update --gui
# или с явным пакетом:
sudo nida-update --gui /media/…/nida-update-*.tar
```

Нужны `/dev/fb0` и `netsurf-fb`. Иначе exit ≠0 и hint CLI:
`nida-update [пакет]`. Стенд QEMU: `NIDA_FB_SURFACE=sdl`.

Из **doctor GUI**: кнопка **Обновить АТС** (если USB-пакет найден) →
handoff сюда; без FB — fallback CLI на консоли.

## Пошагово

### 1. Выбор пакета

USB с `nida-update-*.tar` + `.asc` (GPG). Один или несколько кандидатов.

![1. Выбор пакета](update-gui/shots/01-package.png)

### 2. Сводка и confirm

Показ пути/размера. Будет снапшот `pre-update`. Без **YES** система не
меняется. Откат позже: `nida-rollback`.

![2. Confirm YES](update-gui/shots/02-confirm.png)

### 3. Применение

Снапшот → import образа → `Image=` в quadlet → restart mikopbx → health.

![3. Запуск](update-gui/shots/03-progress.png)

### 4. Готово

OK и хвост лога. При сбое — текст ошибки и `/var/log/nida-update.log`.

![4. Успех](update-gui/shots/04-done.png)

## CLI (без GUI)

```bash
nida-update                          # сканирует USB
nida-update /path/to/nida-update-*.tar
nida-update --online                 # если настроен update_url
NIDA_ASSUME_YES=1 nida-update …    # неинтерактивно (агент/скрипты)
```
