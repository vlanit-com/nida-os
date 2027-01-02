# Спека: GUI-установщик HTML + Cursive fallback (идея #12)

Статус: **as-built / эпик #46 закрыт** (релизы 1.4.0–1.4.1, 2026-11-19).

## Корень

TUI на `dialog` не закрывает бренд (схемы дисков, картинки) и
multi-field формы. Нужен графический primary с обязательным TUI-fallback;
экраны и бренд — декларативно, без жёсткой нумерации в коде.

## Решение (as-built)

- **Primary:** HTML + HTTP (`nida-gui`, `docs/specs/rust-nida-gui.md`, `127.0.0.1:8765`) +
  `netsurf-fb`. Без JS — валидация на POST.
- **Реестр:** `installer/screens.yaml` — id / title / enabled / phase
  (`collect|progress|finish`). Навигация GUI по включённым collect;
  обработчики в `rust/nida-gui/src/`. Первый collect-экран — язык (`lang`).
- **Язык:** дефолт English; Русский на первом экране. Выбор в
  `install-config.json` (`lang`), на цели `/etc/nida/lang` и locale.
  Нет выбора → English. Alpine live — тот же шаг в dialog.
  Спека: `docs/specs/installer-lang.md`.
- **Шаблоны:** `installer/gui/templates/layout.html` (chrome + brand CSS).
- **Брендинг:** `installer/branding/<profile>/` (`branding.yaml`,
  `theme.css`, logo); `NIDA_BRANDING` (default `default`).
- **WireGuard:** отдельный collect-экран (вкл после установки / нет +
  адрес/порт).
- **Портал:** отдельный collect-экран; default skip. Клиент в Debian
  ISO; enrol после первой загрузки, если skip снят. После установки
  команда `sudo nida-onboard`; бинарь `/opt/nida/nida-onboard`.
  Рабочий enrol:
  `sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX`.
  NAME копируют с экрана портала вместе с одноразовым кодом: портал
  уже выбрал имя, новое имя не задают. Если `--box-name` нет и есть
  терминал, клиент спрашивает имя с экрана Nida Portal; без терминала
  `--box-name` обязателен. Поле адреса
  подставляет `https://portal.nida.ae/` (`installer/portal-url.default`,
  `config/build.yaml` `installer.portal_url`); оператор может заменить.
  Пустое поле и skip тоже пишут `/etc/nida/onboard/portal-url`.
  Проверка: открыть экран «Портал», поле непустое; unit
  `tests/unit/test-onboard-install.sh`.
- **Fallback:** `nida-tui` (Cursive), затем `dialog` (переходный).
- **Контракт:** `/run/nida/install-config.json` + `nida-probe`;
  stages — `install-run.sh`. Autoinstall YAML: опциональный ключ `lang`
  (`en`|`ru`); без ключа — English.
- **Оборудование:** экран показывает TPM 2.0 (`usable` / причина). Нет TPM
  не блокирует «Далее». Статус пишется в `/etc/nida/tpm.json`. Спека:
  `docs/specs/tpm2-runtime.md`.
- **Подтверждение:** сводка включает ту же строку TPM 2.0 (готов /
  нельзя / нет). Зонд тот же `nida-probe hardware`. Нет TPM установку
  не останавливает. Строки: `cfm.tpm` в `installer/i18n/en.json` и
  `ru.json`.
- **Сборка TUI:** `scripts/build-tui.sh` → `installer/bin/nida-tui`.

## Отклонённые альтернативы

- X/Chromium, Calamares/Agama, GTK/Qt, whiptail как primary.
- Полный YAML-драйвер Cursive (пока handlers в Rust).

## Проверка (факты закрытия эпика)

- OpenSpec `installer-wg-step-form-align` → archived
  `openspec/changes/archive/2026-11-19-installer-wg-step-form-align/`
- Unit: `tests/unit/test-config-json.sh` PASS
- Shots: `docs/gui-installer/shots/` (`scripts/shot-gui-html.sh`)
- Регресс QEMU: `regress-full.sh` Т1–Т9+mirror PASS на ISO 1.4.0
  (`docs/testing.md`)
- Релиз: теги `v1.4.0` / `v1.4.1`, wiki Installation-Screens / Branding
- Fallback cmdline: `nida.ui=gui|tui|dialog`

Критерий эпика #46 (код + стенд + docs/wiki) — выполнен. Полевой
netsurf-fb / скрины с флота — **не** критерий закрытия эпика; вынесены
в follow-up (см. ниже).

## Follow-up (вне эпика)

- Полевой прогон GUI/`netsurf-fb` на ≥2 моделях + скрины live ISO —
  issue #49; пересекается с #42.
- Удаление dialog-пути — после стабилизации Cursive на флоте (отдельный
  issue, не сейчас).
