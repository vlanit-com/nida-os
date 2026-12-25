# Брендинг Nida OS

Продукт: **Nida OS**; устройство: **Nida Edge**. Kit:
[`branding/nida/`](../branding/nida/) (wordmark SVG, WOFF, `nida.css`).
Wiki: [Брендинг](https://github.com/vlanit-com/nida-os/wiki/Branding).

## GUI (installer / doctor / update)

Тёмная палитра на всех этапах (не light portal):

| Token | Hex | Use |
|---|---|---|
| bg | `#0a0a0a` | фон страницы |
| card / surface | `#141414` | карточки, инпуты |
| text | `#F6F7FA` | основной текст, primary button fill |
| muted | `#9AA0A8` | вторичный текст |
| accent | `#6D9B0A` | ссылки, th, borders selected |
| accent-2 | `#BAD52A` | highlights, `.g` в заголовке |
| accent deep | `#4A6A06` | запасной / градиент boot |
| border | `#2a2a2a` | рамки |

Профиль: `installer/branding/nida/` (`NIDA_BRANDING=nida`; compat один
релиз: `VLANIT_BRANDING`). PNG логотип из
`nida-wordmark-on-dark.svg` генерируется при сборке
(`scripts/install-nida-branding.sh` / `scripts/render-nida-logo.py`) —
в git только SVG. Kit `nida.css` остаётся справочником light portal
(сайт/Figma); product GUI используют dark-адаптацию выше.

Шрифты Inter/Bebas — WOFF в kit; в rootfs `/usr/share/nida/fonts/`.
NetSurf-fb: TTF при удачной конвертации, иначе fallback DejaVu.

dialog (VGA 16): фон BLACK, акцент YELLOW (ближайший к зелёному).

Консоль логина `/etc/issue`: wordmark `\033[1;32m`. Truecolor на linux VT становится VGA-коричневым. SSH-баннер `/etc/issue.net` оставляет `#6D9B0A`. Спека: `docs/specs/console-login-brand.md`.

## Boot (GRUB / Plymouth)

Тёмный фон + `nida-wordmark-on-dark.svg`, акцент зелёный (не золото).
GRUB: `branding/make-grub-bg.py` + меню `Install Nida OS …` (English
первым; Русский — второй пункт).
Plymouth тема `nida`: `scripts/install-plymouth-theme.sh`.

![Plymouth: фирменная заставка](branding/shots/plymouth-splash.png)

## Labels

Новые образы: ISO `NIDA_OS`, ESP `NIDA_EFI`, mirror ESP `NIDA-ESPB`.
Live/agent один релиз читают и старые `VLANIT_PBX_OS` / `VLANIT_EFI` /
`VLANIT-ESPB`.
