# GUI-установщик Nida OS

**Primary:** HTML-мастер на `netsurf-fb` (`sdl` + `SDL_VIDEODRIVER=fbcon`
на `/dev/fb0`). **Запасные:** Cursive TUI (`nida-tui`), затем `dialog`.
`nida.ui=gui|tui|dialog` — только принудительный выбор, не дефолт.
Спека: [`docs/specs/gui-installer.md`](specs/gui-installer.md);
полевое #60/#61: [`docs/specs/field-gui-tui-60-61.md`](specs/field-gui-tui-60-61.md).
Идея #12: [`docs/ideas/gui-installer.md`](ideas/gui-installer.md).

Скрины ниже — mock-probe (типичный 2×SSD UEFI), сняты
`scripts/shot-gui-html.sh` → `docs/gui-installer/shots/`. На железе/ISO
тот же UI; данные оборудования реальные. QEMU headless часто не
удерживает netsurf — тогда виден TUI (цепочка fallback), не смена primary.

Пересъёмка:

```bash
docker run --rm -v "$PWD:/build" -w /build nida-build:1.2 \
  python3 scripts/render-gui-assets.py
SHOT_OUT="$PWD/docs/gui-installer/shots" bash scripts/shot-gui-html.sh
# или: bash scripts/shot-gui-html.sh && cp -a build/release-shots/gui-installer/*.png docs/gui-installer/shots/
```

Брендинг: `NIDA_BRANDING=<profile>` → `installer/branding/<profile>/`.
Экраны: `installer/screens.yaml` (`enabled: false` — пропуск шага).

---

## Экран 1 — оборудование

CPU/ОЗУ/интерфейсы/UEFI и статус TPM 2.0. Без UEFI мастер не пускает дальше. Нет TPM 2.0 установку не останавливает.

![Экран 1. Проверка оборудования](gui-installer/shots/01-hardware.png)

## Экран 2 — диск

Схема разметки (ESP / System LVM / Data). Диск будет очищен.

![Экран 2. Выбор диска](gui-installer/shots/02-disk.png)

### Зеркало RAID1

Режим «Зеркало» + второй диск; схема двух дисков.

![Экран 2. RAID1](gui-installer/shots/02b-disk-raid.png)

## Экран 3 — сеть

Интерфейс, DHCP или static (адрес/шлюз/DNS на одной странице).

![Экран 3. Сеть](gui-installer/shots/03-network.png)

## Экран 4 — система и MikoPBX

Hostname, админ, пароль, SSH, TZ, имя/пароль АТС. Без WireGuard
(отдельный шаг). Валидация на сервере (NetSurf без JS).

![Экран 4. Система и MikoPBX](gui-installer/shots/04-system.png)

## Экран 5 — WireGuard

Включить после установки или нет; адрес wg0 и порт (при «нет» —
игнорируются).

![Экран 5. WireGuard](gui-installer/shots/05-wireguard.png)

## Экран 6 — Nida Portal

На Debian ISO клиент уже в образе. Alpine ISO клиента `nida-onboard`
не ставит, экран это пишет. По умолчанию «Пропустить»: установка не ждёт
код Nida Portal. «Настроить после установки» оставляет enrol на первую
загрузку. После установки команда `sudo nida-onboard`; рабочий enrol:
`sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX`, где
NAME копируют с экрана портала вместе с кодом. В поле адреса уже стоит
`https://portal.nida.ae/`; адрес можно заменить.
Дальше на устройстве: [`onboard.md`](onboard.md).

![Экран 6. Портал](gui-installer/shots/06-portal.png)

## Экран 7 — подтверждение

Сводка перед деструктивными этапами (в т.ч. состояние WG и портала).

![Экран 7. Подтверждение](gui-installer/shots/07-confirm.png)

## Экран 8 — прогресс

Percent + статус + ETA; meta-refresh без JS.

![Экран 8. Установка](gui-installer/shots/08-progress.png)

## Экран 9 — завершение

IP, URL веб-админки, опционально сген. пароль / WG pubkey / RAID,
статус клиента портала.

![Экран 9. Завершение](gui-installer/shots/09-finish.png)

---

## Primary / fallback

| Условие | UI |
|---|---|
| `/dev/fb0` + `netsurf-fb` | **HTML primary** (`sdl`+fbcon; Debian без surface `linux`, #60) |
| нет fb / GUI упал | Cursive TUI (`nida-tui`) |
| нет бинаря TUI | `dialog` (тема 1.3.3) |
| `nida.ui=…` | принудительно gui/tui/dialog |
| `autoinstall.yaml` | без UI |

Лог collect: `UI primary=gui; fallback=tui|dialog`; при падении netsurf —
`GUI fail → fallback tui` (лог `/run/nida/gui-netsurf.log`).

## Связанные файлы

- `installer/screens.yaml` — реестр экранов (порядок / enabled)
- `installer/branding/<profile>/` — branding.yaml, theme.css, logo
- `installer/gui/` — HTTP, templates, static
- `installer/bin/nida-probe` — JSON для UI
- `installer/lib/{config-json,install-run,ui-select}.sh`
- `installer/tui-cursive/` — Cursive; сборка `scripts/build-tui.sh`
