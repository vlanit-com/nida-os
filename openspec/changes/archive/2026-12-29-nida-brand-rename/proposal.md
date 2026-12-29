## Why

Продукт переименован в **Nida OS** (устройство **Nida Edge**). Нужны единый
бренд (тёмный UI на всех этапах + тёмный boot, зелёные акценты),
полный rename путей/бинарников/env

и однорелизная совместимость по disk labels для полевых стиков.

## What Changes

- Профиль `installer/branding/nida` + light GUI (installer/doctor/update).
- GRUB/Plymouth: dark wordmark + зелёный акцент; тема `nida`.
- Полный rename: `vlanit-*` → `nida-*`, `/opt|/usr/share|/etc|/run/vlanit` →
  `/…/nida`, `VLANIT_*` → `NIDA_*` (compat `VLANIT_BRANDING` один релиз;
  disk labels: писать `NIDA_OS`/`NIDA_EFI`, читать и `VLANIT_PBX_OS`/`VLANIT_EFI`).
- ISO `Nida-OS-*.iso`; os-release/MOTD/units под Nida.
- Docs/wiki URLs → `github.com/vlanit-com/nida-os`; as-built + shots.
- Verify: `make iso` + `make iso-alpine` + `regress-full` на обоих треках.

## Capabilities

### New Capabilities
- `nida-brand`: продукт Nida OS / Nida Edge, brand kit, boot splash,
  ISO/disk labels с compat, env `NIDA_*`.

### Modified Capabilities
- `gui-installer`: профиль брендинга `nida`, env `NIDA_BRANDING`
  (+ compat `VLANIT_BRANDING`), product_name «Nida OS».
- `alpine-track`: пути `/opt/nida`, бинарники `nida-*`, маркеры
  `NIDA_TEST`/`NIDA_OTA`/`NIDA_BAK`, labels `NIDA_OS` (+ compat).

## Impact

- installer/doctor/update GUI, branding/, live/, rootfs/, snapshots/,
  scripts/, Makefile, CI workflows, OpenRC/systemd units, QEMU harness
- Docs: CONTEXT/AGENTS, branding, galleries, wiki clone
- Non-goals: rename org `vlanit-com`, VG `vg0`, rewrite старых тегов

## Source of truth

`openspec/changes/nida-brand-rename/` до archive. План:
`~/.cursor/plans/nida_design_rename_f8fd3391.plan.md`.
