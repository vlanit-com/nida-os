## 1. OpenSpec

- [x] 1.1 proposal, design, delta specs, tasks

## 2. Client

- [x] 2.1 Авто-MAC; на tty при нескольких UP-картах спросить выбор
- [x] 2.2 URL: флаг, env, файл, дефолт `https://portal.nida.ae/`
- [x] 2.3 cargo test: выбор карты и порядок URL

## 3. Installer

- [x] 3.1 Дефолт URL в GUI, TUI, dialog; поле остаётся редактируемым
- [x] 3.2 Пустой URL при записи на цель = дефолт; skip тоже пишет файл
- [x] 3.3 Unit: skip и wanted пишут portal-url

## 4. Docs

- [x] 4.1 `docs/onboard.md`, installation, gui-installer, as-built spec
- [x] 4.2 Переснять экран «Портал»
- [x] 4.3 Операторские шаги: `sudo nida-onboard`; enrol с
  `--box-name NAME --code XXXX-XXXX-XXXX`; имя копируют с экрана
  портала; без `--box-name` в терминале клиент спрашивает имя, без
  терминала флаг обязателен; дефолт URL `https://portal.nida.ae/`
