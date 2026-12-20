## ADDED Requirements

### Requirement: Installed Alpine console loads a Cyrillic font
After Alpine-track installation, the console font MUST be a Cyrillic Unicode font and the `consolefont` service MUST start at boot. Russian MOTD text MUST render as letters, not replacement boxes.

#### Scenario: MOTD after login
- **WHEN** the operator logs in on tty1 of a freshly installed Alpine-track device
- **THEN** `/etc/motd` Russian lines are readable Cyrillic

### Requirement: Alpine admin can use sudo
The Alpine golden image MUST allow the `wheel` group to use sudo. The installer MUST add the local administrator to `wheel`.

#### Scenario: Admin sudo
- **WHEN** the installed administrator runs `sudo`
- **THEN** the account is allowed by sudoers

### Requirement: Alpine installer does not claim the portal client
The Alpine installer MUST NOT tell the operator that `nida-onboard` is already in the image.

#### Scenario: Finish text
- **WHEN** Alpine-track installation finishes
- **THEN** the finish text does not mention `nida-onboard`
