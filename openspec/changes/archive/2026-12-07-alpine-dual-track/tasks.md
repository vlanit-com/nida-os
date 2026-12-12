## 1. OpenSpec / docs

- [x] 1.1 proposal + design + delta `alpine-track`
- [x] 1.2 `openspec validate alpine-dual-track`
- [x] 1.3 as-built sync `docs/specs/alpine-dual-track.md` после verify

## 2. Alpine rootfs / runtime

- [x] 2.1 `scripts/alpine/10-golden-rootfs.sh` (apk + OpenRC + Podman + storage/net)
- [x] 2.2 OpenRC unit АТС + overlays (os-release, nft, ssh, doctor apk checks)
- [x] 2.3 `scripts/alpine/20-live-rootfs.sh` + initramfs/mkinitfs path
- [x] 2.4 staging/ISO (`scripts/alpine/build.sh` + reuse 40/50)
- [x] 2.5 `make iso-alpine` без регрессии `make iso`

## 3. Installer adaptations

- [x] 3.1 Ветки OpenRC/`mkinitfs` в `installer/lib/deploy.sh` (и boot `/dev/vg0/root`)
- [x] 3.2 Сеть/WG firstboot без systemd-networkd на Alpine
- [x] 3.3 UI: GUI если доступно, иначе TUI/dialog (live installer path)

## 4. Doctor / OTA host

- [x] 4.1 apk checks в `lib-checks.sh` (не FAIL из‑за отсутствия apt)
- [ ] 4.2 online host-update path на apk в `nida-update` (follow-up)

## 5. Verify

- [x] 5.1 `make iso-alpine` → артефакт в `dist/`
- [x] 5.2 QEMU install + first boot + Podman АТС + agent `NIDA_TEST_PASS`
- [ ] 5.3 `openspec validate` + archive / as-built
