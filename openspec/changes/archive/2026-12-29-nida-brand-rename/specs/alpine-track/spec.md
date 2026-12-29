## MODIFIED Requirements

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

### Requirement: Host package updates use apk
On Alpine-track devices, system package updates SHALL use apk. ATC
updates SHALL continue to use the signed tar package path shared with
the Debian track.

#### Scenario: Doctor does not require apt on Alpine
- **WHEN** `nida-doctor` runs on an Alpine-track device
- **THEN** checks that assume apt/`unattended-upgrades` do not FAIL solely
  because the host is Alpine; apk-oriented checks apply instead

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
