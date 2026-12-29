# Alpine installer — dialog walk (скрины)

Live Alpine: `NIDA_UI=dialog` на `/dev/tty1`. Локаль процесса выбирает
`nida_lang_apply`: `ru_RU.UTF-8`/`en_US.UTF-8` через `musl-locales`, если
libc их поддерживает, иначе `C.UTF-8`. Язык мастера берётся из выбора
(`INSTALL_LANG` / `/run/nida/lang`), не из locale. Шрифт VT — `ter-v16n` из пакета `terminus-font` (Terminus с кириллицей), fallback UniCyr. GRUB Alpine: `fbcon=nodefer nida.ui=dialog`
(через `NIDA_ISO_SUFFIX=-alpine` в docker `50-iso`). Без `fbcon=nodefer`
deferred fbcon → `setfont` rc=71 → тофу вместо кириллицы. Снять:
`bash scripts/shot-alpine-installer-walk.sh` → `build/alpine-shots/`
и копия в `docs/alpine-installer/shots/`.

Первый шаг dialog — язык: English по умолчанию, Русский доступен.
Дальше установка и первичная настройка идут на выбранном языке.
Кадры мастера dialog (язык, оборудование, диск, зеркало, сеть,
система, сводка, gauge) сняты локальным рендером (`C.UTF-8`,
шрифт с кириллицей, тема `installer/dialogrc`, текущие каталоги
`installer/i18n`). Язык галереи — English; рядом — русские кадры
оборудования и сводки. Walk нового Alpine ISO подтвердил GRUB
English/Русский, порт WireGuard, финиш и login.
HTML-мастер Debian — `docs/gui-installer/shots/`.

---

## GRUB

Первый пункт — `Install Nida OS … (UEFI)` (English). Второй —
`Установить Nida OS … (UEFI, Русский)`. Кадр снят с Alpine ISO 1.4.11.

![GRUB](alpine-installer/shots/01-grub-menu.png)

## Экран 1 — язык

English выбран по умолчанию. Заголовок двуязычный (`Language / Язык`).
`nida.lang=en|ru` только предвыбор, экран не пропускается.

![Язык](alpine-installer/shots/02-language.png)

## Экран 2 — оборудование

CPU, память, сетевые порты, UEFI и статус TPM 2.0. Без UEFI мастер
не пускает дальше. Нет TPM 2.0 установку не останавливает.
English: `TPM 2.0: ready to use`. Русский: `TPM 2.0: можно использовать`.

![Оборудование](alpine-installer/shots/02-hardware.png)

![Оборудование, Русский](alpine-installer/shots/02-hardware-ru.png)

## Экран 3 — диск

![Выбор диска](alpine-installer/shots/03-disk-select.png)

![Подтверждение диска](alpine-installer/shots/03b-disk-confirm.png)

### Режим / зеркало RAID1

![Режим дисков](alpine-installer/shots/04-disk-mode.png)

![Второй диск](alpine-installer/shots/04b-mirror-disk2.png)

![Подтверждение зеркала](alpine-installer/shots/05-mirror-confirm.png)

## Экран 4 — сеть

![Сеть](alpine-installer/shots/06-network.png)

## Экран 5 — система

![Параметры системы](alpine-installer/shots/07-system-params.png)

## WireGuard (пример «вкл»)

![Listen port](alpine-installer/shots/07b-wireguard-port.png)

## Сводка

Сводка перед установкой включает язык и статус TPM 2.0 на выбранном
языке (тот же зонд, что на экране оборудования). Нет TPM установку
не останавливает.
English: `TPM 2.0: ready to use` / `TPM 2.0: cannot be used (…)` /
`TPM 2.0: none (the installation goes on without it)`.
Русский: `TPM 2.0: можно использовать` / `TPM 2.0: использовать нельзя (…)` /
`TPM 2.0: нет (установку не останавливает)`.
Кадры ниже — локальный dialog. Walk ISO показал ту же сводку:
язык и статус TPM 2.0.

![Сводка](alpine-installer/shots/08-summary.png)

![Сводка, Русский](alpine-installer/shots/08-summary-ru.png)

## Прогресс установки

Кадры gauge — локальный `dialog --gauge` с теми же строками, что
`installer/i18n/en.json` (`Checking the files`, `Copying the system`,
`Adding the phone system`).

![Ранний gauge](alpine-installer/shots/09-gauge-early.png)

![Середина](alpine-installer/shots/10-gauge-mid.png)

![Позже (~MikoPBX)](alpine-installer/shots/11-gauge-progress.png)

---

## После установки — boot

![Boot GRUB→kernel](alpine-installer/shots/13-post-reboot-console.png)

## Login

![Login](alpine-installer/shots/15-login-or-console.png)

Баннер login: `rootfs/alpine/etc-issue` — Alpine + OpenRC + Podman + MikoPBX.

Выбор языка пишется на цель: `/etc/nida/lang`, `/etc/nida/locale.env`,
`/etc/profile.d/nida-lang.sh`. Нет файла — English. Firstboot и
`nida-onboard-connect` читают тот же язык.

---

## GUI (HTML-мастер)

Тот же мастер, что primary на Debian (`netsurf-fb`). На Alpine ISO
`netsurf-fb` нет — live остаётся dialog. Кадры мастера —
`docs/gui-installer/shots/`. Финиш на Alpine пишет `Alpine:`
(`install_finish_text`), отдельный кадр ниже.

![Экран 1. Language](gui-installer/shots/01-language.png)

![Экран 2. Hardware check](gui-installer/shots/02-hardware.png)

![Экран 3. Disk](gui-installer/shots/03-disk.png)

![Экран 3. RAID1](gui-installer/shots/03b-disk-raid.png)

![Экран 4. Network](gui-installer/shots/04-network.png)

![Экран 5. System](gui-installer/shots/05-system.png)

![Экран 6. WireGuard](gui-installer/shots/06-wireguard.png)

![Экран 7. Portal](gui-installer/shots/07-portal.png)

![Экран 8. Confirm](gui-installer/shots/08-confirm.png)

![Прогресс](gui-installer/shots/09-progress.png)

![Финиш](alpine-installer/shots/gui-08-finish.png)
