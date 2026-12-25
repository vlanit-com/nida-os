# Tasks: installer-lang-choice

## 1. OpenSpec

- [x] 1.1 proposal, design, delta specs, tasks

## 2. Language storage and first screen

- [x] 2.1 Каталоги i18n, helper `lang`, дефолт `en`
- [x] 2.2 `screens.yaml`: экран `lang` первым collect
- [x] 2.3 GUI: первый экран язык, English выбран; дальше выбранный язык
- [x] 2.7 GUI: оба пункта English и Русский видны сразу, не спрятаны в закрытый список
- [x] 2.8 GRUB: первый пункт English, второй пункт Русский (`nida.lang=ru`)
- [x] 2.9 MOTD: дефолт English; `lang=ru` пишет русский MOTD
- [x] 2.4 TUI и dialog: тот же первый шаг и язык
- [x] 2.5 `install-config.json` поле `lang`; нет ключа → `en`
- [x] 2.6 Deploy: `/etc/nida/lang`, locale.env, `/etc/default/locale`

## 3. Setup after install

- [x] 3.1 firstboot сообщения по `/etc/nida/lang`, иначе English
- [x] 3.2 connect (systemd и OpenRC) берёт locale.env / English
- [x] 3.3 Live Debian locale `en_US.UTF-8`; `nida.lang=` предвыбор

## 4. Tests and docs

- [x] 4.1 unit: config-json lang, GUI первый экран, screens.yaml
- [x] 4.2 as-built spec, README настройки, галерея GUI, installation.md
- [x] 4.3 скрин первого экрана языка; пересъём галереи GUI если рендер есть
- [x] 4.4 `openspec validate installer-lang-choice`

## 5. Alpine parity

- [x] 5.1 Dialog: первый экран язык, JSON `lang`, live `C.UTF-8` + i18n
- [x] 5.2 Цель Alpine: profile.d; firstboot/connect без файла → English
- [x] 5.3 Walk/docs/shots языка; unit Alpine/dialog
- [x] 5.4 OpenSpec/as-built: Alpine не Debian-only
