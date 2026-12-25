# Tasks: installer-confirm-tpm

## 1. OpenSpec

- [x] 1.1 proposal, design, delta specs, tasks

## 2. Confirm TPM line

- [x] 2.1 Каталоги: `cfm.tpm` и статусы в `en.json` и `ru.json`
- [x] 2.2 GUI `render_confirm`: зонд hardware, строка TPM
- [x] 2.3 TUI `screen_confirm`: та же строка из probe
- [x] 2.4 Dialog confirm: helper на `collect_tpm_info`

## 3. Tests and docs

- [x] 3.1 `tests/unit/test-installer-lang.sh`: TPM на confirm en/ru
- [x] 3.2 as-built: gui-installer, tpm2-runtime, галерея, installation, README
- [x] 3.3 скрин `docs/gui-installer/shots/08-confirm.png`
- [x] 3.4 `openspec validate installer-confirm-tpm`
