# nida-brand Specification

## Purpose

TBD - created by archiving change nida-brand-rename. Update Purpose after archive.

## Requirements

### Requirement: Product identity is Nida OS

User-visible product name MUST be **Nida OS**; the appliance device MUST
be referred to as **Nida Edge** (or «edge»). ISO filename MUST match
`Nida-OS-<version>-amd64.iso` (Alpine: `Nida-OS-<version>-alpine-amd64.iso`).
`/etc/os-release` and MOTD MUST identify Nida OS.

#### Scenario: ISO artifact name

- **WHEN** Debian or Alpine ISO build completes
- **THEN** the artifact under `dist/` is named `Nida-OS-*.iso`

#### Scenario: os-release

- **WHEN** an installed system boots
- **THEN** `PRETTY_NAME` (or equivalent) contains «Nida OS»

### Requirement: Runtime paths and binaries use nida

Host tools MUST be installed as `nida-*` (installer, doctor, update,
snapshot, backup, rollback, probe, init, test-agent, firstboot). Runtime
trees MUST use `/opt/nida`, `/usr/share/nida`, `/etc/nida`, `/run/nida`,
`/var/lib/nida`. Leftover `vlanit-*` command symlinks MUST NOT ship
except documented one-release disk-label/env compat.

#### Scenario: Installer binary path

- **WHEN** live ISO boots the installer
- **THEN** the entrypoint is `/opt/nida/installer/nida-installer` (or
  equivalent under `/opt/nida`)

### Requirement: Branding env NIDA_BRANDING

Active GUI branding profile MUST be selected by `NIDA_BRANDING`. For one
release, if `NIDA_BRANDING` is unset, `VLANIT_BRANDING` MAY be read as
fallback. Default profile MUST be `nida` (or a profile that presents
Nida dark tokens).

#### Scenario: Compat branding env

- **WHEN** only `VLANIT_BRANDING=nida` is set and `NIDA_BRANDING` is unset
- **THEN** the GUI loads the `nida` profile

### Requirement: Disk and ISO volume labels

New installations MUST write GPT/FAT labels `NIDA_OS` (ISO volume),
`NIDA_EFI` (ESP), `NIDA-ESPB` (mirror ESP). Live init, installer, and
test agent MUST accept previous labels `VLANIT_PBX_OS` (ISO), `VLANIT_EFI`
(ESP) and `VLANIT-ESPB` (mirror ESP) for one release when reading media.

#### Scenario: New install writes Nida labels

- **WHEN** a fresh install partitions the disk
- **THEN** ESP is labeled `NIDA_EFI` (and mirror ESP `NIDA-ESPB` when RAID)

#### Scenario: Old ISO label still mounts

- **WHEN** live init searches for the install payload volume
- **THEN** it finds a volume labeled `NIDA_OS` or `VLANIT_PBX_OS`

### Requirement: QEMU / test markers

Automated QEMU markers MUST use `NIDA_TEST`, `NIDA_OTA`, `NIDA_BAK` (and
pass/fail lines derived from them). Harness env for selecting ISO MUST
be `NIDA_TEST_ISO`.

#### Scenario: Install agent PASS line

- **WHEN** QEMU install scenario succeeds
- **THEN** serial log contains `NIDA_TEST_PASS` (or equivalent PASS marker)

### Requirement: Boot branding

GRUB menu MUST offer «Установить Nida OS …». GRUB background and Plymouth
theme MUST use dark background with Nida wordmark-on-dark and green accent
(not legacy gold). Plymouth theme name MUST be `nida`.

#### Scenario: Plymouth theme selected

- **WHEN** golden/live rootfs is built with Plymouth
- **THEN** `/etc/plymouth/plymouthd.conf` sets `Theme=nida`
