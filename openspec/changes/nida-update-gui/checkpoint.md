# Checkpoint: nida-update-gui

| Поле | Значение |
|---|---|
| OpenSpec change | `nida-update-gui` (#58) |
| Stage | implement / verify |
| Done (кратко) | checks + update GUI + doctor handoff; units PASS |
| Remaining (кратко) | QEMU ota; commit/PR; project board вручную |
| Files touched | lib-checks, update/gui, doctor/gui, nida-update, golden |
| Last verify | test-doctor-lib + doctor-gui + update-gui PASS |
| Blockers | gh project: нет scope read:project |
| Next action | commit/push; `bash scripts/test-qemu.sh ota` |
