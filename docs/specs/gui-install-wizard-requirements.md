# Требования: графический мастер установки (замена TUI)

Статус: **переносимые требования** (as-built эталон: Debian-трек GUI
1.4.x; идея #12 / эпик #46). Цель файла — один источник, по которому
собирают **другое аналогичное меню установки** (другой трек ОС,
другой бренд, тот же поток Nida).

Эталон в коде: `installer/gui/`, `installer/screens.yaml`,
`/run/nida/install-config.json`. As-built спека:
[`gui-installer.md`](gui-installer.md). Галерея:
[`../gui-installer.md`](../gui-installer.md). OpenSpec:
[`openspec/specs/gui-installer/spec.md`](../../openspec/specs/gui-installer/spec.md).

Аналог сейчас: Alpine ISO — тот же бэкенд, live без `netsurf-fb`,
мастер на `dialog` ([`../alpine-installer.md`](../alpine-installer.md)).
Новый трек **MUST** закрыть требования этого файла, не копировать
dialog как primary.

Изменение установщика (кроме бампа версии) — через OpenSpec
(`docs/agent/openspec.md`). Этот файл не заменяет change.

---

## 0. Как пользоваться при клоне меню

1. Скопировать этот файл в `docs/specs/<track>-gui-installer-requirements.md`.
2. Заменить слоты §2 (пути, бренд, имя продукта, cmdline).
3. Оставить неизменным §3–§8, если поток установки тот же
   (диск / сеть / система / WG / confirm / progress / finish).
4. Реализация: реестр экранов → HTTP GUI → fallback TUI → тот же JSON →
   те же stages. UI **не** вызывает `mkfs` / `lvcreate`.
5. Критерий готовности — §11.

---

## 1. Цель замены TUI на GUI

**MUST**

| ID | Требование |
|---|---|
| G-01 | Primary UI — графический HTML-мастер на локальном framebuffer. |
| G-02 | Смена UI **не** меняет этапы разметки, deploy, bootloader, импорт MikoPBX. |
| G-03 | Все фронтенды (GUI, TUI, dialog, autoinstall) пишут **один** JSON-контракт. |
| G-04 | TUI остаётся запасным: установка на машине без рабочего GUI завершается. |
| G-05 | Autoinstall YAML идёт мимо UI; схема YAML без новых обязательных ключей. |
| G-06 | Установка офлайн: интернет на целевом устройстве не требуется. |
| G-07 | Язык UI — русский; шрифт с кириллицей (нет «квадратов»). |
| G-08 | UEFI-only: без `/sys/firmware/efi` мастер дальше экрана оборудования не пускает. |

**MUST NOT**

| ID | Запрет |
|---|---|
| G-N1 | X11 / Wayland / Chromium / GTK / Qt / Calamares как primary. |
| G-N2 | JavaScript в мастере (целевой браузер без JS). |
| G-N3 | Удалённый веб-мастер в v1 (слушатель только loopback). |
| G-N4 | Дублирование install-логики внутри UI. |
| G-N5 | Жёсткая нумерация `step==N` по коду при добавлении экрана. |

---

## 2. Слоты аналога (заполнять при клоне)

| Слот | Эталон Nida Debian | Аналог заполняет |
|---|---|---|
| Продукт / heading | `Nida OS` / «установка» | |
| Live mount ISO | `/media/nida` | |
| Payload | `/media/nida/payload` | |
| Run dir | `/run/nida/` | |
| JSON конфиг | `/run/nida/install-config.json` | |
| Probe | `installer/bin/nida-probe` | |
| Реестр экранов | `installer/screens.yaml` | |
| GUI HTTP | `127.0.0.1:8765` (`NIDA_GUI_PORT`) | |
| Браузер | `netsurf-fb`, surface `sdl`+`SDL_VIDEODRIVER=fbcon` | |
| Бренд | `installer/branding/<profile>/`, `NIDA_BRANDING` | |
| Принудительный UI | cmdline `<product>.ui=gui\|tui\|dialog` (эталон `nida.ui=`) | |
| Fallback 1 | Cursive TUI бинарь | |
| Fallback 2 | `dialog` (переходный) | |
| Лог установки | `/var/log/nida-install.log` | |
| Журнал GUI | `/run/nida/gui-netsurf.log` | |

Имена слотов в JSON (§5) **MUST** совпадать с эталоном, пока бэкенд
один (`install-run.sh` + `config-json.sh`).

---

## 3. Архитектура

```
entry установщика
  ├─ autoinstall.yaml ──────────────────────────► stages (без UI)
  ├─ UI collect  ──► install-config.json ───────► preflight → stages
  │     ├─ GUI: HTTP + FB-браузер
  │     ├─ TUI: Cursive
  │     └─ dialog (если нет TUI-бинаря)
  └─ progress / finish ── progress.json, finish.txt
```

**MUST**

| ID | Требование |
|---|---|
| A-01 | Entry пробует primary, при fail — fallback; лог `UI frontend: gui\|tui\|dialog`. |
| A-02 | GUI: локальный HTTP (Python stdlib) + статика + шаблон layout. |
| A-03 | Данные железа — только через probe JSON (`hardware` / `disks` / `ifaces` / `version`). |
| A-04 | Probe ifaces: список **через env**, не `list \| python3 <<` (heredoc съедает stdin → пустой список, полевой #64). |
| A-05 | После confirm GUI пишет JSON + флаг done и завершается; stages читают JSON. |
| A-06 | GUI доступен, если есть браузер, `server.py`, launcher и (`/dev/fb0` или явно разрешённый SDL). |
| A-07 | Смерть браузера до done → ненулевой выход GUI → fallback, без вечного экрана ошибки surface. |
| A-08 | Запуск браузера: `chvt` на tty1, `FRAMEBUFFER`/`SDL_FBDEV`, stderr в лог, grace + один retry. |
| A-09 | Эталон Debian: у `netsurf-fb` нет surface `linux`; дефолт `sdl`+fbcon. Override env surface. |
| A-10 | Нет бинаря TUI в ISO → hard-fail сборки (не тихий skip). |

---

## 4. Реестр экранов и навигация

Файл реестра: список `{id, title, enabled, phase}`.
`phase`: `collect` \| `progress` \| `finish`.

Эталон порядка collect:

1. `hardware` — Проверка оборудования  
2. `disk` — Выбор диска  
3. `network` — Настройка сети  
4. `system` — Система и MikoPBX  
5. `wireguard` — WireGuard  
6. `confirm` — Подтверждение  

Затем `progress` (Установка), `finish` (Установка завершена).

**MUST**

| ID | Требование |
|---|---|
| S-01 | Порядок и состав collect задаёт реестр, не хардкод в навигации. |
| S-02 | `enabled: false` → экран пропускается «Далее»/«Назад». |
| S-03 | Новый collect-экран = запись в реестре + renderer/handler + TUI-эквивалент при затронутом fallback. |
| S-04 | Заголовок collect: «Экран N. \<title\>», N по включённым collect. |
| S-05 | `progress`/`finish` не собирают новые поля конфигурации. |
| S-06 | «Назад» на первом collect отсутствует или no-op; состояние черновика сохраняется. |
| S-07 | Ошибка валидации: та же страница, блок ошибки, введённые значения не сбрасываются. |
| S-08 | Confirm — последний collect; «Начать установку» после явного подтверждения (деструктив). |
| S-09 | GUI и запасной TUI показывают **тот же** набор collect-полей. |

---

## 5. Контракт JSON (UI → stages)

Путь эталона: `/run/nida/install-config.json`. UTF-8, один объект.

```json
{
  "disk": "/dev/nvme0n1",
  "mirror_disk": "",
  "system_size_pct": "",
  "network": {
    "interface": "enp1s0",
    "mode": "dhcp",
    "address": "",
    "gateway": "",
    "dns": "9.9.9.9"
  },
  "hostname": "nida-pbx",
  "admin": { "user": "nida", "password": "********" },
  "ssh_enabled": "yes",
  "timezone": "Asia/Dubai",
  "wireguard": {
    "enabled": "no",
    "address": "10.66.66.1/24",
    "listen_port": "51820"
  },
  "mikopbx": {
    "name": "Nida-OS",
    "web_admin_login": "admin",
    "web_admin_password": ""
  },
  "confirm": "yes",
  "kernel_args": ""
}
```

**MUST**

| ID | Требование |
|---|---|
| C-01 | `mirror_disk` пуст при режиме «один диск»; иначе устройство второго диска, ≠ `disk`. |
| C-02 | `network.mode`: `dhcp` \| `static`. Static: адрес CIDR и шлюз обязательны. |
| C-03 | `ssh_enabled` / `wireguard.enabled`: `yes` \| `no` (допустимы true/false на чтении). |
| C-04 | Пустой `mikopbx.web_admin_password` → stages генерируют пароль и показывают на finish. |
| C-05 | `confirm` = `yes` только после экрана подтверждения (autoinstall — явное `confirm: yes`). |
| C-06 | UI не пишет секреты в world-readable пути кроме этого JSON в tmpfs `/run` на время установки. |
| C-07 | Ключи autoinstall YAML семантически те же (`disk`, `mirror`, `network.*`, `admin.*`, `wireguard.*`, `mikopbx.*`). |

Probe JSON (минимум):

- `hardware`: `cpu`, `cores`, `ram_mb`, `boot_mode`, `interfaces[]`, `warnings`
- `disks`: `disks[]` `{dev, size_bytes, size_gib, tran, model}`, `warn_disk_gb`
- `ifaces`: `interfaces[]` `{name, mac}`
- `version`: `version`

Кандидаты дисков: внутренние накопители; установочный USB **исключён**.

---

## 6. Требования по экранам

### 6.1 Оборудование (`hardware`)

| ID | Требование |
|---|---|
| H-01 | Показать CPU, число ядер, ОЗУ МБ, список интерфейсов, режим загрузки. |
| H-02 | Предупреждения: мало ОЗУ (`installer.min_ram_mb`); не-UEFI. |
| H-03 | `boot_mode != UEFI` → ошибка, дальше нельзя. |
| H-04 | Кнопка только «Далее». Полей ввода нет. |

### 6.2 Диск (`disk`)

| ID | Требование |
|---|---|
| D-01 | Выбор целевого диска из probe (имя, размер GiB, модель, шина). |
| D-02 | Текст: выбранный диск будет полностью очищен. |
| D-03 | GUI: схема разметки одного диска (ESP / System / Data) картинкой. |
| D-04 | ≥2 дисков: режим «Один диск» \| «Зеркало RAID1» + второй диск. |
| D-05 | GUI: схема зеркала при ≥2 дисках. Схемы **не** ломают колонки формы (схема сверху, форма ниже, не третья колонка). |
| D-06 | RAID1 без второго диска → ошибка. Второй диск ≠ целевой. |
| D-07 | TUI: те же поля; схемы картинок не обязательны. |
| D-08 | Минимум размера: Data-LV ≥ 8 GiB при `system_size_pct` (дефолт 25 %). Отказ **до** деструктивных операций — на preflight stages; UI может предупредить. |

### 6.3 Сеть (`network`)

| ID | Требование |
|---|---|
| N-01 | Интерфейс из probe (имя + MAC). |
| N-02 | Режим DHCP \| статический IPv4 на **одной** странице. |
| N-03 | Static: адрес с префиксом, шлюз, DNS (дефолт DNS `9.9.9.9`). |
| N-04 | Поля static видны и при DHCP (NetSurf без JS не прячет строки); при DHCP stages игнорируют пустые/неиспользуемые. |
| N-05 | Нет интерфейса → ошибка. Static без адреса/шлюза → ошибка. |

### 6.4 Система и MikoPBX (`system`)

| ID | Требование |
|---|---|
| Y-01 | Поля: hostname, пользователь админа, пароль, SSH вкл/выкл, часовой пояс IANA, имя АТС, пароль веб-админа АТС. |
| Y-02 | Полей WireGuard на этом экране **нет**. |
| Y-03 | Пароль ОС ≥ 8 символов; иначе повтор на той же странице (не обрыв установки). |
| Y-04 | Неизвестный TZ (`/usr/share/zoneinfo/...`) → повторный ввод. |
| Y-05 | Дефолты эталона: hostname `nida-pbx`, user `nida`, SSH yes, TZ `Asia/Dubai`, PBX name `Nida-OS`. Аналог подставляет свой бренд. |
| Y-06 | Пароль веб-АТС можно оставить пустым (автоген на stages). |
| Y-07 | Пароль ОС: пустой submit не затирает уже введённый пароль в черновике GUI. |

### 6.5 WireGuard (`wireguard`)

| ID | Требование |
|---|---|
| W-01 | Явный выбор: включить после установки \| не включать. |
| W-02 | При включении: адрес wg0 CIDR и listen port; дефолты `10.66.66.1/24` и `51820`. |
| W-03 | «Не включать»: адрес/порт можно игнорировать. |
| W-04 | Порт при включении — целое число. |
| W-05 | Peers autoinstall YAML сохраняются; GUI v1 peers не собирает. |

### 6.6 Подтверждение (`confirm`)

| ID | Требование |
|---|---|
| F-01 | Сводка: диск, зеркало если есть, сеть, hostname, TZ, админ, SSH, имя АТС, WireGuard вкл/выкл (и адрес/порт если вкл). |
| F-02 | Явное предупреждение: все данные на диске будут удалены. |
| F-03 | «Начать установку» пишет JSON и переводит в progress. «Назад» возвращает на предыдущий collect. |
| F-04 | До confirm деструктивных операций нет. |

### 6.7 Прогресс (`progress`)

| ID | Требование |
|---|---|
| P-01 | Процент, текст этапа, по возможности ETA «осталось ~N мин». |
| P-02 | GUI: meta-refresh (эталон 2 с) и/или `/progress` JSON; без JS. |
| P-03 | Stages пишут `/run/nida/progress.json` `{percent, text}`. |
| P-04 | Лог этапов — в файл установки и serial; на GUI-экран не сыпать вывод `sgdisk`/`tar`. |
| P-05 | Ошибка этапа: сообщение + путь к журналу; не оставлять бесконечный progress. |
| P-06 | Autoinstall: без UI-gauge; serial как раньше (агент парсит маркеры). |

### 6.8 Завершение (`finish`)

| ID | Требование |
|---|---|
| Z-01 | Текст: версии, IP, URL веб-АТС, при наличии — сгенерированный пароль веб-админа, WG pubkey, статус зеркала. Alpine-аналог: строка идентификации трека (`Alpine:`). |
| Z-02 | Кнопка перезагрузки. |
| Z-03 | Stages пишут `/run/nida/finish.txt` до показа экрана. |

---

## 7. Вёрстка HTML (ограничения NetSurf)

| ID | Требование |
|---|---|
| L-01 | Один layout: логотип, `<h1>` заголовка экрана, тело, без бокового меню. |
| L-02 | Формы: метка и контрол в одной строке; левые края контролов совпадают. |
| L-03 | Колонка меток фиксированной ширины; контрол ограничен по ширине, **не** на всю карточку и не уезжает вправо. |
| L-04 | Выравнивание работает без JavaScript. Не опираться только на `table-layout:fixed` / `<col>` — NetSurf их часто игнорирует; эталон: таблица `table.form` фиксированной ширины (~34em), ячейки `lbl`/`ctl`. |
| L-05 | Поля и кнопки достаточно крупные для касания/мыши на FB (~48px высота контрола). |
| L-06 | Картинки схем и логотипа — PNG (SVG как запасной, если браузер тянет). Генерация PNG при сборке из SVG; в git без лишних бинарников, где так принято проектом. |
| L-07 | Ошибка — заметный блок над формой, не `alert()`. |
| L-08 | Парольные поля `type=password`. |

Эталон CSS: `installer/gui/static/style.css`, токены —
`installer/branding/<profile>/theme.css`.

---

## 8. Брендинг

| ID | Требование |
|---|---|
| B-01 | Профиль: `branding.yaml` (имя, heading, logo, цвета) + `theme.css` + logo. |
| B-02 | Переключение профиля env без пересборки логики экранов. |
| B-03 | Смена профиля меняет логотип и цвета **на всех** экранах мастера. |
| B-04 | Тёмная палитра продукта; акцент — цвет кнопок/полосы прогресса. |
| B-05 | Doctor GUI и OTA GUI (если есть) — тот же визуальный стиль, что мастер. |
| B-06 | Пользовательские доки и wiki — под GUI-мастер; текст и скрины обновлять вместе. Галерея: `docs/gui-installer/shots/` (для аналога — свой каталог shots). |

---

## 9. Выбор UI и fallback

| Условие | Поведение |
|---|---|
| autoinstall.yaml на ISO | Без UI |
| cmdline `*.ui=gui\|tui\|dialog` | Принудительно этот фронт |
| иначе fb + браузер | GUI |
| GUI fail / нет fb | TUI |
| нет TUI-бинаря | dialog |
| принудительный `tui` без бинаря | переход на dialog, не глухой fail |

**MUST** логировать chosen frontend и причину fallback. QEMU headless
часто не держит netsurf — это не повод делать TUI primary на железе.

Кириллица в fallback TUI/dialog: UTF-8 locale + консольный шрифт
(Alpine: `musl-locales`, `fbcon=nodefer` чтобы `setfont` не падал).

---

## 10. Preflight stages (после любого UI)

До первой записи на диск **MUST**:

- UEFI;
- диск `/dev/...`, из кандидатов, без смонтированных разделов;
- зеркало: второй диск валиден и отличен от первого;
- пароль админа ≥ 8;
- известный TZ;
- выбран интерфейс;
- размер диска(ов) даёт Data ≥ 8 GiB.

Нарушение → отказ с текстом, диск не трогать.

---

## 11. Приёмка аналога

Готово, когда все пункты истинны:

1. Интерактив на FB: GUI проходит все включённые экраны, JSON валиден, установка до finish.
2. Без fb / убитый браузер: TUI (или dialog) доводит до того же JSON.
3. `*.ui=tui` и `*.ui=dialog` открывают соответствующий мастер.
4. Autoinstall YAML без UI; регресс установки зелёный.
5. Ошибки: короткий пароль, плохой TZ, не-UEFI, RAID1 без второго диска — повтор/отказ, не чёрный экран.
6. Формы: одна вертикаль полей на каждом collect-экране с полями.
7. Скрины GUI всех collect + progress + finish в каталоге галереи аналога.
8. Пользовательская дока/wiki описывает GUI, не «только TUI».
9. Unit: контракт JSON (save/load) и при необходимости helpers запуска FB.
10. Бренд: смена профиля меняет логотип/цвета без правки handlers.

Проверки эталона: `tests/unit/test-config-json.sh`,
`scripts/shot-gui-html.sh`, матрица `docs/agent/verification.md`.

---

## 12. Вне скоупа

- Удалённая установка по сети.
- Смена дисковой схемы / OTA / doctor в этом же мастере.
- Полный отказ от TUI/dialog до стабилизации GUI на флоте.
- Сбор WireGuard peers в GUI.
- Secure Boot, Legacy BIOS.
- Миграция уже установленного Debian-устройства на Alpine (и наоборот).

---

## 13. Отклонённые альтернативы (не повторять в аналоге)

- Оставить dialog primary.
- whiptail/newt как «графика».
- Chromium + X ради HTML.
- Валидация только на клиенте (JS).
- Отдельный конфиг-формат на каждый UI.
- Нумерация экранов, зашитая в десятки `if step==3`.
