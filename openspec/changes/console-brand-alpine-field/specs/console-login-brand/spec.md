## ADDED Requirements

### Requirement: Local console wordmark is green
The local login banner in `/etc/issue` MUST color the NIDA wordmark with a 16-color ANSI green sequence. It MUST NOT use a truecolor SGR sequence that the linux VT maps to VGA brown.

#### Scenario: Installed login screen
- **WHEN** a freshly installed system shows `/etc/issue` on tty1
- **THEN** the wordmark pixels are green, not VGA brown `(170, 85, 0)`

### Requirement: Network banner may keep truecolor
`/etc/issue.net` MAY keep the brand truecolor SGR for SSH clients.

#### Scenario: SSH banner file
- **WHEN** the golden image is built
- **THEN** `/etc/issue.net` contains the brand truecolor sequence

### Requirement: Alpine console banners avoid missing UniCyr glyphs
Alpine `/etc/issue`, `/etc/issue.net`, `/etc/motd`, and installer lines printed on the Alpine tty MUST NOT contain U+2014. `UniCyr_8x16` draws that character as a replacement box.

#### Scenario: Alpine golden console text
- **WHEN** the Alpine golden image is built
- **THEN** those banner files and the tty installer lines use an ASCII hyphen instead of an em dash
