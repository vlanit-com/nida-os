# As-built: Nida brand + rename

## Корень

Полный rename VLANit PBX OS → **Nida OS** (устройство **Nida Edge**):
UI dark + green на всех этапах (installer/doctor/update/dialog),
boot dark+green, пути `/opt/nida`, бинарники `nida-*`,
ISO `Nida-OS-*.iso`, labels `NIDA_*` (+ compat `VLANIT_*` на чтение).

## Решение

| Что | Значение | Файл / где | Проверка |
|---|---|---|---|
| product_name | Nida OS | `installer/branding/nida/branding.yaml`, os-release | GUI heading, `PRETTY_NAME` |
| UI palette | `#0a0a0a` / `#141414` / `#F6F7FA` / `#6D9B0A` / `#BAD52A` | `theme.css`, `*/gui/static/style.css` | shots GUI |
| Branding env | `NIDA_BRANDING` (+ `VLANIT_BRANDING`) | `rust/nida-gui/src/app.rs` | unit / ручной GUI |
| Paths | `/opt/nida`, `/etc/nida`, `/run/nida` | rootfs/installer/scripts | agent checks |
| Binaries | `nida-installer`, `nida-doctor`, … | `/usr/local/sbin`, `/opt/nida` | `command -v` |
| ISO | `Nida-OS-<ver>-amd64.iso` | `config/build.yaml` | `ls dist/` |
| Labels write | `NIDA_OS` / `NIDA_EFI` / `NIDA-ESPB` | `scripts/50-iso.sh`, `deploy.sh` | blkid |
| Labels read | + `VLANIT_PBX_OS` / `VLANIT-ESPB` | `live/nida-init`, agent | compat ISO |
| QEMU markers | `NIDA_TEST` / `NIDA_OTA` / `NIDA_BAK` | agent, OpenRC/systemd | regress-full |
| Plymouth | Theme=nida | `install-plymouth-theme.sh` | agent plymouth check |
| GRUB | dark+green wordmark | `make-grub-bg.py`, `50-iso.sh` | visual / ISO boot |

## Отклонённые

- Симлинки `vlanit-*` → `nida-*` (кроме label/env compat).
- Rename org `vlanit-com`, VG `vg0`, rewrite старых тегов.
- Cmdline compat старых `VLANIT_TEST` (только disk labels).

## Проверка

OpenSpec: `openspec/changes/nida-brand-rename/`.
Гейт: `make iso` + `make iso-alpine` + `scripts/regress-full.sh` на
обоих ISO → «ПОЛНЫЙ РЕГРЕСС ПРОЙДЕН».

## GAP

- Alpine: Plymouth может отсутствовать в live/golden — Debian path
  обязателен; Alpine зафиксирован как optional в dual-track.
