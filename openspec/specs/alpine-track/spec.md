# alpine-track Specification

## Purpose
Alpine-based dual-track install ISO (OpenRC + apk + Podman) alongside the
Debian track; greenfield only. As-built: `docs/specs/alpine-dual-track.md`.

## Requirements

### Requirement: Alpine-track ISO is buildable and installable
The system SHALL provide an Alpine-based install ISO that performs
greenfield installation onto a device using the same installer config
contract as the Debian track (`/run/nida/install-config.json` and
existing probe/deploy storage semantics for LVM/Btrfs/ESP). New images
SHALL use volume/ESP labels `NIDA_OS` / `NIDA_EFI` / `NIDA-ESPB` while
still accepting legacy `NIDA_*` labels when reading media for one
release.

#### Scenario: Offline install from Alpine ISO
- **WHEN** an operator boots the Alpine-track ISO on compatible x86-64
  hardware or QEMU/UEFI without network
- **THEN** the installer completes disk layout, copies the Golden Image,
  installs the bootloader, and imports the bundled MikoPBX image

### Requirement: OpenRC host runs core services after first boot
After Alpine-track installation and reboot, the device SHALL run OpenRC
(not systemd) and SHALL start SSH, host firewall (nftables), WireGuard
when configured at install, and the MikoPBX container via Podman under
an OpenRC service (not systemd Quadlet).

#### Scenario: ATC container is up
- **WHEN** first boot finishes on a freshly installed Alpine-track device
- **THEN** `podman` reports the `mikopbx` container running with host
  networking and the configured `/cf` and `/storage` volumes

#### Scenario: No Quadlet dependency
- **WHEN** an Alpine-track device is inspected after install
- **THEN** ATC autostart does not require systemd Quadlet unit files

### Requirement: Host package updates use apk
On Alpine-track devices, system package updates SHALL use apk. ATC
updates SHALL continue to use the signed tar package path shared with
the Debian track.

#### Scenario: Doctor does not require apt on Alpine
- **WHEN** `nida-doctor` runs on an Alpine-track device
- **THEN** checks that assume apt/`unattended-upgrades` do not FAIL solely
  because the host is Alpine; apk-oriented checks apply instead

### Requirement: Debian track remains unchanged
Shipping or building the Alpine track SHALL NOT change the required
behavior of the Debian-track ISO, installer, or systemd/Quadlet runtime.

#### Scenario: Debian ISO still builds
- **WHEN** the Debian build entrypoint is invoked
- **THEN** it produces a Debian-track ISO without requiring Alpine tools
  in the Debian golden rootfs

### Requirement: Dual-track field policy is greenfield-only
Alpine-track SHALL be offered only for new installations. In-place
migration from an installed Debian-track device to Alpine-track is out
of contract.

#### Scenario: No Debian-to-Alpine upgrade path required
- **WHEN** documenting or implementing Alpine-track updates
- **THEN** the product does not claim or require an in-place OS migration
  from Debian-track to Alpine-track

### Requirement: WireGuard starts by interface name on OpenRC
When the installer enables WireGuard on an Alpine-track target, the host SHALL start that interface through an OpenRC service named for the interface (`wg-quick.wg0` for interface `wg0`). Calling the unspecialized `wg-quick` init script SHALL NOT be the enabled boot service.

#### Scenario: Installed system brings up wg0
- **WHEN** an Alpine-track install completes with WireGuard enabled and the device boots
- **THEN** OpenRC starts `wg-quick.wg0` and the `wg0` interface exists with the configured address

### Requirement: RAID1 root mounts after reboot
An Alpine-track install that creates LVM raid1 logical volumes SHALL boot into the installed system. The initramfs SHALL activate the raid1 volumes and mount the root filesystem.

#### Scenario: Mirror install leaves emergency shell
- **WHEN** a two-disk Alpine-track install with raid1 root and data volumes reboots from either ESP
- **THEN** the boot does not stop in the initramfs emergency shell for a failed mount of the root volume

### Requirement: Update and backup tools follow OpenRC
On an Alpine-track host, `nida-update`, `nida-rollback`, and `nida-backup`
SHALL restart or stop the MikoPBX service through OpenRC. They SHALL NOT
invoke apt or systemd. QEMU scenarios that set `NIDA_TEST=ota` or
`NIDA_TEST=backup` SHALL run the corresponding test program and print
their result marker (`NIDA_OTA` / `NIDA_BAK`, compat чтения старых
`VLANIT_*` маркеров не требуется для новых сценариев) on the serial console.

#### Scenario: OTA test marker on Alpine
- **WHEN** an Alpine-track system installed with `NIDA_TEST=ota` boots with the signed update package available
- **THEN** the serial log contains `NIDA_OTA: OTA_TEST_PASS` or an explicit `NIDA_OTA` failure line, and the run does not stay silent because no test service started

#### Scenario: Backup test marker on Alpine
- **WHEN** an Alpine-track system installed with `NIDA_TEST=backup` boots with the backup USB attached
- **THEN** the serial log contains `NIDA_BAK: BACKUP_TEST_PASS` or an explicit `NIDA_BAK` failure line

#### Scenario: Update does not call apt
- **WHEN** `nida-update` applies a signed ATC package on Alpine
- **THEN** it does not run apt and it restarts the ATC service with OpenRC

### Requirement: Alpine dialog live renders Cyrillic with valid locale
The Alpine live installer SHALL set a console font covering Cyrillic on `tty1` before starting the installer. When applying a locale for `dialog`, the installer SHALL verify support in libc and fall back `LC_ALL` to `C.UTF-8` if the locale is unavailable, without changing the selected interface language (`INSTALL_LANG`).

#### Scenario: Russian dialog on Alpine live without ru_RU locale in libc
- **WHEN** the operator selects Russian on Alpine live and libc rejects `ru_RU.UTF-8`
- **THEN** `LC_ALL` becomes `C.UTF-8`, `INSTALL_LANG` stays `ru`, and `dialog` receives valid UTF-8 without tofu squares

#### Scenario: Cyrillic font before dialog start
- **WHEN** Alpine live starts `nida-installer` on `/dev/tty1`
- **THEN** a Cyrillic UTF-8 console font (Terminus `ter-v16n` or UniCyr fallback) was applied with `setfont` and `kbd_mode -u`
