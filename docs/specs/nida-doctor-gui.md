# Спецификация: GUI для `nida-doctor` (#56)

Статус: **in-progress** (OpenSpec `nida-doctor-gui`).

## 0. Корень

CLI `nida-doctor` на консоли с FB неудобен. Установщик уже HTML+netsurf-fb.

## 1. Решение

- `doctor/gui/server.py` + `launch-gui.sh` → `/opt/nida/doctor/`
- Данные: `nida-doctor --json` (поля `desc`, `hint`; статусы OK/FAIL/WARN/SKIP)
- Запуск: `nida-doctor --gui` / `nida-doctor-gui`
- Debian: JSON и поиск OTA-пакетов даёт бинарник `rust/nida-doctor`
  (`docs/specs/rust-nida-doctor.md`)
- Golden: пакеты `netsurf-fb` `netsurf-common`
- Без `/dev/fb0` → exit 2 + подсказка CLI (`NIDA_FB_SURFACE=sdl` для стенда)
- GUI: экран progress (meta-refresh), фильтр `?fail=1` (FAIL+WARN)
- Checks (поле): `ntp-synchronized`, `btrfs-device-stats`, `efi-esp`,
  `wireguard-handshake`; `lvm-mirror-health` деградация → **WARN(3)**;
  DNS без default route → SKIP. `--quiet` = 0 при только WARN.
  Портал: `onboard-client`, `onboard-secrets`, `onboard-tunnel`
  (skip SKIP, wanted без state WARN).

## 2. Отклонённые

- TUI/dialog fallback (v2)
- Fix-actions из GUI
- Слияние с installer `server.py`

## 3. Проверка

```bash
bash tests/unit/test-doctor-lib.sh
bash tests/unit/test-doctor-gui.sh
# на устройстве с FB:
sudo nida-doctor --gui
```

OpenSpec: `openspec/changes/nida-doctor-gui/`.
CLI as-built: `docs/specs/1.2.8-nida-doctor.md`.
