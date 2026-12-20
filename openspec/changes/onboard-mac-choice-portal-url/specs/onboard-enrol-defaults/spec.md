## ADDED Requirements

### Requirement: MAC is claimed automatically

The on-box client MUST claim a MAC without the operator typing it. The
default MUST be the NIC that owns the default IPv4 route. If that iface
has no valid MAC, the next default route with a valid MAC MUST be used.
If none, the first UP non-loopback NIC with a valid MAC.

#### Scenario: One usable NIC
- **WHEN** the operator runs `nida-onboard mac` or `enrol` on a box with
  one UP non-loopback NIC
- **THEN** that NIC MAC is used and no choice is asked

### Requirement: Choice when several NICs

When more than one UP non-loopback NIC has a valid MAC and stdin is a
terminal, the client MUST ask which NIC to claim. `--iface` MUST skip
the question. Without a terminal the client MUST keep the automatic
default and MUST NOT block on a question.

#### Scenario: Two UP NICs on a terminal
- **WHEN** the box has two UP NICs and the operator runs enrol on a
  terminal without `--iface`
- **THEN** the client asks which NIC and claims the chosen MAC

#### Scenario: Explicit iface
- **WHEN** the operator passes `--iface`
- **THEN** that NIC is claimed and no choice is asked

### Requirement: Portal URL default and override

The client MUST use `https://portal.nida.ae/` when no other URL is set.
An explicit URL MUST win, in this order: `--portal-url`,
`NIDA_PORTAL_URL`, `/etc/nida/onboard/portal-url`, then the default.
The installer MUST prefill the portal URL field with the default and
MUST allow the operator to replace it.

#### Scenario: Enrol without URL flag
- **WHEN** enrol runs with a code and no `--portal-url` and no env URL
- **THEN** the client posts to the saved portal URL, or to
  `https://portal.nida.ae/` if the file is absent

#### Scenario: Manual URL
- **WHEN** the operator sets another portal URL in the installer or
  with `--portal-url`
- **THEN** enrol uses that URL

### Requirement: Enrol sends the portal box name

Nida Portal shows the box name together with the one-time code. Enrol
MUST send that same name. The working operator command MUST be
`sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX`, where
NAME is the name from the portal screen. The operator MUST copy the
name the portal already chose and MUST NOT choose a new name. After
install the operator command MUST be `sudo nida-onboard`. The binary
MUST live at `/opt/nida/nida-onboard`. A symlink
`/usr/local/sbin/nida-onboard` MUST point at that binary.

#### Scenario: Enrol with portal box name
- **WHEN** the operator runs
  `sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX`
  with the name shown on the portal screen
- **THEN** enrol sends that same box name with the code and MAC

#### Scenario: Missing box name on a terminal
- **WHEN** `--box-name` is omitted and enrol runs in a terminal
- **THEN** the client asks for the name shown by Nida Portal

#### Scenario: Missing box name without a terminal
- **WHEN** `--box-name` is omitted and enrol runs without a terminal
- **THEN** `--box-name` is required and enrol does not invent a name

### Requirement: Operator enrol docs

Operator documentation MUST show the working enrol command as
`sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX`. The
default portal URL MUST remain `https://portal.nida.ae/`. A manual
override example MAY use `https://portal.example`. The main enrol
command and the main enrol screenshot caption MUST NOT present
`portal.example` as the normal path.

#### Scenario: Documented enrol command
- **WHEN** an operator follows `docs/onboard.md`
- **THEN** the documented enrol command includes `--box-name NAME` and
  `--code XXXX-XXXX-XXXX`, and the default URL is
  `https://portal.nida.ae/`
