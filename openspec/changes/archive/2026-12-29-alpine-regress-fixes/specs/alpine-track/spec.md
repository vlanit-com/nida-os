## ADDED Requirements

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
On an Alpine-track host, `nida-update`, `nida-rollback`, and `nida-backup` SHALL restart or stop the MikoPBX service through OpenRC. They SHALL NOT invoke apt or systemd. QEMU scenarios that set `NIDA_TEST=ota` or `NIDA_TEST=backup` SHALL run the corresponding test program and print their result marker on the serial console.

#### Scenario: OTA test marker on Alpine
- **WHEN** an Alpine-track system installed with `NIDA_TEST=ota` boots with the signed update package available
- **THEN** the serial log contains `NIDA_OTA: OTA_TEST_PASS` or an explicit `NIDA_OTA` failure line, and the run does not stay silent because no test service started

#### Scenario: Backup test marker on Alpine
- **WHEN** an Alpine-track system installed with `NIDA_TEST=backup` boots with the backup USB attached
- **THEN** the serial log contains `NIDA_BAK: BACKUP_TEST_PASS` or an explicit `NIDA_BAK` failure line

#### Scenario: Update does not call apt
- **WHEN** `nida-update` applies a signed ATC package on Alpine
- **THEN** it does not run apt and it restarts the ATC service with OpenRC
