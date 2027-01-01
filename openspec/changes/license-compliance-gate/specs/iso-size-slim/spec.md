## MODIFIED Requirements

### Requirement: Shared rootfs slim step

The build MUST run a shared slim step on both golden and live rootfs after
package install and Plymouth branding that: keeps only `en*`/`ru*` under
`/usr/share/locale`; copies every `/usr/share/doc/<pkg>/copyright` to
`/usr/share/licenses/nida/debian/<pkg>/copyright`; removes `/usr/share/doc`
and `/usr/share/man`; keeps only Plymouth themes `nida`, `text`, and
`details` (`details` required by initramfs-tools plymouth hook); keeps
only console font files matching `CyrSlav-DejaVu30x16`.

#### Scenario: Slim invoked from both rootfs scripts

- **WHEN** golden or live rootfs build finishes package and Plymouth setup
- **THEN** `scripts/slim-rootfs.sh` is executed against that rootfs

#### Scenario: copyright copied before doc removal

- **WHEN** slim обрабатывает rootfs с `/usr/share/doc/foo/copyright`
- **THEN** `/usr/share/doc` отсутствует, а
  `/usr/share/licenses/nida/debian/foo/copyright` содержит исходный текст
