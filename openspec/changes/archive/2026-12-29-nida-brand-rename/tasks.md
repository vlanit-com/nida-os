## 0. Sync

- [x] 0.1 Remote origin → `https://github.com/vlanit-com/nida-os.git`
- [x] 0.2 Merge `origin/master` в `spike/alpine-dual-track`; Alpine fixes retained
- [x] 0.3 OpenSpec change `nida-brand-rename` (proposal/design/tasks/specs)

## 1. Brand kit → UI

- [x] 1.1 Профиль `installer/branding/nida/` (branding.yaml **dark** tokens, logo SVG→PNG at build from wordmark-on-dark)
- [x] 1.2 installer/gui style + theme: dark Nida; `NIDA_BRANDING` + compat `VLANIT_BRANDING`
- [x] 1.3 doctor/gui + update/gui: dark Nida look + on-dark logo (не light portal)
- [x] 1.4 Fonts: WOFF kit → TTF/OTF в rootfs `/usr/share/nida/fonts/` или DejaVu fallback
- [x] 1.5 Пересмотр: пользователь запросил dark на всех этапах — light portal только в kit/Figma справочнике


## 2. Boot

- [x] 2.1 `make-grub-bg.py` + `scripts/50-iso.sh`: dark+green, «Установить Nida OS»
- [x] 2.2 Plymouth theme `nida` from wordmark-on-dark; Theme=nida

## 3. Rename sweep

- [x] 3.1 Binaries/scripts/units: `nida-*` → `nida-*` (no leftover nida-* symlinks)
- [x] 3.2 Paths: `/opt|/usr/share|/etc|/run|/var/lib/nida` → `/…/nida`
- [x] 3.3 Env/ISO/os-release: `NIDA_*`, `Nida-OS-*.iso`, product «Nida OS»
- [x] 3.4 CI artifact names + Makefile targets

## 4. Labels + harness

- [x] 4.1 Write `NIDA_OS`/`NIDA_EFI`/`NIDA-ESPB`; read also `NIDA_*`
- [x] 4.2 Live init label compat; agent markers `NIDA_TEST`/`NIDA_OTA`/`NIDA_BAK`
- [x] 4.3 `test-qemu.sh` + OpenRC conditions на новые имена

## 5. Docs / wiki / shots

- [x] 5.1 CONTEXT/AGENTS/branding docs + URLs `nida-os`
- [x] 5.2 Regenerate GUI/doctor/update/Plymouth shots where scripts exist
- [x] 5.3 Wiki clone update if present; as-built `docs/specs/`; mark tasks

## 6. Full regress

- [x] 6.1 `make iso` + `make iso-alpine` → `dist/Nida-OS-*-amd64.iso` (+ alpine)
- [x] 6.2 `regress-full.sh` Alpine → «ПОЛНЫЙ РЕГРЕСС ПРОЙДЕН»
- [x] 6.3 `regress-full.sh` Debian → «ПОЛНЫЙ РЕГРЕСС ПРОЙДЕН»
