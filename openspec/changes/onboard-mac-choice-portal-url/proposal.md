## Why

На устройстве MAC сейчас печатается командой, а enrol молча берёт карту
маршрута по умолчанию. Адрес портала оператор вводит руками. Нужно
подтянуть MAC сам и дать выбор, если сетевых карт несколько; адрес
нашего портала подставить сам и оставить ручную правку.

Портал показывает имя оборудования вместе с одноразовым кодом. Enrol
должен отправить то же имя. Оператор копирует имя, которое портал уже
выбрал, и не задаёт новое.

## What Changes

- `nida-onboard mac` и `enrol` сами выбирают MAC карты маршрута по
  умолчанию (иначе первую UP не-loopback).
- Если UP-карт с MAC больше одной и есть терминал, клиент спрашивает
  номер карты. `--iface` по-прежнему задаёт карту без вопроса.
- Без терминала вопрос не задаётся: остаётся автовыбор.
- Адрес Nida Portal по умолчанию `https://portal.nida.ae/`.
- Установщик подставляет этот адрес в поле; оператор может заменить.
- `enrol` берёт URL: `--portal-url`, иначе `NIDA_PORTAL_URL`, иначе
  `/etc/nida/onboard/portal-url`, иначе дефолт.
- Пустой `portal.url` в autoinstall = дефолт, не «указать потом».
- После установки команда оператора: `sudo nida-onboard`. Бинарь
  `/opt/nida/nida-onboard`; ссылка `/usr/local/sbin/nida-onboard`
  указывает на этот файл.
- Портал показывает имя оборудования вместе с одноразовым кодом.
  Рабочий enrol:
  `sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX`.
  NAME копируют с экрана портала.
- Если `--box-name` не указан и команда идёт в терминале, клиент
  спрашивает имя, которое показал Nida Portal. Без терминала
  `--box-name` обязателен.

## Capabilities

### New Capabilities

- `onboard-enrol-defaults`: авто-MAC с выбором карты и дефолтный URL
  портала с ручной заменой. Enrol отправляет имя оборудования с экрана
  портала.

### Modified Capabilities

- `gui-installer`: экран «Портал» показывает дефолтный адрес и даёт
  его изменить.

## Impact

- `onboard/src/`, `installer/gui/`, `installer/tui-cursive/`,
  `installer/nida-installer`, `installer/lib/onboard.sh`
- `config/build.yaml` (`installer.portal_url`)
- `docs/onboard.md`, `docs/installation.md`, `docs/gui-installer.md`,
  `docs/specs/gui-installer.md`, `onboard/README.md`
- Unit: cargo test, `tests/unit/test-onboard-install.sh`,
  `tests/unit/test-config-json.sh`

## Non-goals

- Автоподстановка MAC в форме портала: портал видит MAC только после
  enrol.
- Смена правила доверия код+MAC.
- Выбор нового имени оборудования на устройстве: имя уже выбрал портал.
- Alpine-клиент.
- Обязательный ISO/QEMU в этом change: проверка unit и cargo.
