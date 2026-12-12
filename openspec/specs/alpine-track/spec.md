# alpine-track Specification

## Purpose
Alpine-based dual-track install ISO (OpenRC + apk + Podman) alongside the
Debian track; greenfield only. As-built: `docs/specs/alpine-dual-track.md`.
## Requirements
### Requirement: Alpine-track ISO is buildable and installable
The system SHALL provide an Alpine-based install ISO that performs
greenfield installation onto a device using the same installer config
contract as the Debian track (`/run/nida/install-config.json` and
existing probe/deploy storage semantics for LVM/Btrfs/ESP).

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

