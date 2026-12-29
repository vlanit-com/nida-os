## ADDED Requirements

### Requirement: Alpine dialog live renders Cyrillic with valid locale
The Alpine live installer SHALL set a console font covering Cyrillic on `tty1` before starting the installer. When applying a locale for `dialog`, the installer SHALL verify support in libc and fall back `LC_ALL` to `C.UTF-8` if the locale is unavailable, without changing the selected interface language (`INSTALL_LANG`).

#### Scenario: Russian dialog on Alpine live without ru_RU locale in libc
- **WHEN** the operator selects Russian on Alpine live and libc rejects `ru_RU.UTF-8`
- **THEN** `LC_ALL` becomes `C.UTF-8`, `INSTALL_LANG` stays `ru`, and `dialog` receives valid UTF-8 without tofu squares

#### Scenario: Cyrillic font before dialog start
- **WHEN** Alpine live starts `nida-installer` on `/dev/tty1`
- **THEN** a Cyrillic UTF-8 console font (`CyrSlav-DejaVu30x16`, Terminus, or UniCyr fallback) was applied with `setfont` and `kbd_mode -u`
