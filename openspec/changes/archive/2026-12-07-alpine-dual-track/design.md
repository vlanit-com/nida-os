## Context

Debian pipeline: `mmdebstrap` → golden/live → initramfs-tools → ISO;
runtime = systemd + Quadlet Podman. Alpine spike уже показал host
~219 MiB vs Debian golden ~354 MiB (`scripts/measure-alpine-host.sh`).
ADR-0005: OpenRC, dual-track, greenfield. See proposal.md — Why.

## Goals / Non-Goals

**Goals:**
- Собираемый Alpine ISO с тем же installer-контрактом и payload АТС.
- После install: OpenRC поднимает сеть/ssh/nft/WG/Podman АТС; doctor
  checks зелёные/WARN по аналогии с Debian (без apt-only FAIL).
- QEMU install-сценарий как доказательство.

**Non-Goals (design-level):**
- Общий `DISTRO=` в master до стабилизации ветки.
- Идентичный набор apt-пакетов один-в-один на apk.

## Decisions

1. **Init = OpenRC** (не systemd на Alpine).  
   Alt: Alpine+systemd — меньше правок Quadlet, слабее выигрыш размера.

2. **АТС = Podman + OpenRC service** (`/etc/init.d/mikopbx`), конфиг
   volume/env/secret как у Quadlet.  
   Alt: Docker Compose — ломает ADR «Podman в продукте».

3. **Сборка Alpine** отдельными скриптами `scripts/alpine/*.sh` +
   `make iso-alpine`; Debian `scripts/1x-*.sh` не трогать без нужды.  
   Alt: ветвление внутри 10-golden — выше риск регрессии Debian.

4. **Installer**: общий bash; ветки `systemctl`/`update-initramfs` →
   OpenRC/`mkinitfs` по `/etc/os-release ID=alpine`.  
   Alt: форк всего installer — дубль логики LVM/Btrfs.

5. **UI live**: primary GUI если пакет FB-браузера доступен; иначе
   TUI/dialog без снижения install-контракта.  
   Alt: блокировать Alpine без netsurf — слишком жёстко для spike→MVP.

6. **Host update**: apk + doctor checks; tar-OTA АТС без изменений.

## Risks / Trade-offs

- [netsurf-fb отсутствует в apk] → TUI/dialog; GUI — follow-up.
- [mkinitfs ≠ initramfs-tools hooks] → перенос nida-init + LVM
  degraded отдельной задачей; QEMU mirror — после базового install.
- [musl host + glibc MikoPBX image] → проверить podman run на QEMU.
- [Объём порта OpenRC] → вертикальный срез: boot→install→АТС→doctor
  до archive; полный паритет doctor WARN-матрицы итерациями.

## Migration Plan

Greenfield only. Rollback продукта = продолжать Debian ISO. Откат
ветки = не мержить Alpine target в release.

## Verify impact

- Unit: shellcheck/`bash -n` alpine scripts; doctor checks без apt.
- ISO: `make iso-alpine` → артефакт в `dist/`.
- QEMU: install + first boot + `podman ps` / doctor (аналог
  `test-qemu.sh install`).
