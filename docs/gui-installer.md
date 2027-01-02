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
Язык: первый экран, дефолт English; каталоги `installer/i18n/`.

---

## Экран 1 — язык

На экране сразу два пункта: English и Русский. По умолчанию English.
Дальше мастер и первичная настройка идут на выбранном языке.

![Экран 1. Language](gui-installer/shots/01-language.png)

## Экран 2 — оборудование

CPU/ОЗУ/интерфейсы/UEFI и статус TPM 2.0. Без UEFI мастер не пускает дальше. Нет TPM 2.0 установку не останавливает.

![Экран 2. Hardware check](gui-installer/shots/02-hardware.png)

## Экран 3 — диск

Схема разметки (ESP / System LVM / Data). Диск будет очищен.

![Экран 3. Disk](gui-installer/shots/03-disk.png)

### Зеркало RAID1

Режим «Зеркало» + второй диск; схема двух дисков.

![Экран 3. RAID1](gui-installer/shots/03b-disk-raid.png)

## Экран 4 — сеть

Интерфейс, DHCP или static (адрес/шлюз/DNS на одной странице). Для static
адрес обязан быть с префиксом CIDR (например `192.168.1.10/24`), шлюз — в
той же подсети; проверка повторяется в preflight до разметки диска.

![Экран 4. Network](gui-installer/shots/04-network.png)

## Экран 5 — система и MikoPBX

Hostname, админ, пароль, SSH, TZ, имя/пароль АТС. Без WireGuard
(отдельный шаг). Валидация на сервере (NetSurf без JS).

![Экран 5. System and MikoPBX](gui-installer/shots/05-system.png)

## Экран 6 — WireGuard

Включить после установки или нет; адрес wg0 и порт (при «нет» —
игнорируются).

![Экран 6. WireGuard](gui-installer/shots/06-wireguard.png)

## Экран 7 — Nida Portal

На Debian ISO и Alpine ISO клиент уже в образе, экран это пишет.
По умолчанию «Skip»: установка не ждёт код Nida Portal.
«Set up after the installation» оставляет enrol на первую загрузку.
На Русском те же пункты: «Пропустить» и «Настроить после установки».
Кадр mock-probe снят без `/opt/nida/nida-onboard` и показывает подсказку
адреса. На ISO клиент уже в образе, и экран пишет, что Skip не ждёт код.
После установки команда `sudo nida-onboard`; рабочий enrol:
`sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX`, где
NAME копируют с экрана портала вместе с кодом. В поле адреса уже стоит
`https://portal.nida.ae/`; адрес можно заменить.
Дальше на устройстве: [`onboard.md`](onboard.md),
English: [`onboard.en.md`](onboard.en.md).

![Экран 7. Portal](gui-installer/shots/07-portal.png)

## Экран 8 — подтверждение

Сводка перед деструктивными этапами (в т.ч. состояние TPM 2.0, сеть и портал).
Сеть: интерфейс и режим; при static — IP с префиксом, шлюз и DNS, при DHCP —
строка про автоматическое назначение адреса, шлюза и DNS.
English: `TPM 2.0: ready to use` / `TPM 2.0: cannot be used (…)` /
`TPM 2.0: none (the installation goes on without it)`.
Русский: `TPM 2.0: можно использовать` / `TPM 2.0: использовать нельзя (…)` /
`TPM 2.0: нет (установку не останавливает)`.

![Экран 8. Confirm](gui-installer/shots/08-confirm.png)

## Экран 9 — прогресс

Percent + статус + ETA; meta-refresh без JS.

![Экран 9. Installing](gui-installer/shots/09-progress.png)

## Экран 10 — завершение

IP, URL веб-админки, опционально сген. пароль / WG pubkey / RAID,
статус клиента портала. При непропущенном портале текст говорит, что после
перезагрузки код подключения появится автоматически на экране и в консоли.

![Экран 10. Installation complete](gui-installer/shots/10-finish.png)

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
- `installer/i18n/{en,ru}.json` — строки мастера
- `installer/branding/<profile>/` — branding.yaml, theme.css, logo
- `installer/gui/` — запуск, templates, static
- `installer/bin/nida-gui` — HTTP-сервер (`rust/nida-gui`, `scripts/build-rust.sh`)
- `installer/bin/nida-probe` — JSON для UI
- `installer/lib/{config-json,install-run,ui-select,lang}.sh`
- `installer/tui-cursive/` — Cursive; сборка `scripts/build-tui.sh`
