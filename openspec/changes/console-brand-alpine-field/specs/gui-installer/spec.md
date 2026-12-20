## ADDED Requirements

### Requirement: Portal copy matches the image
Installer portal and finish text MUST mention `nida-onboard` only when that client is present in the image being installed.

#### Scenario: Debian portal screen
- **WHEN** the Debian installer shows the portal step
- **THEN** the text may say the client is already in the image

#### Scenario: Alpine portal screen
- **WHEN** the Alpine installer shows the portal step
- **THEN** the text does not say the client is already in the image

### Requirement: Autoinstall progress does not write a closed gauge fd
When the dialog gauge is not open, progress updates MUST NOT write to file descriptor 9.

#### Scenario: Autoinstall console
- **WHEN** autoinstall reports a progress stage
- **THEN** the console does not print a bad file descriptor error for fd 9
