# Checkpoint: single-version-source

| Поле | Значение |
|---|---|
| OpenSpec change | single-version-source |
| Stage | verify |
| Done (кратко) | Реализация, unit-тест и документация по issue #136 |
| Remaining (кратко) | Ревью, `make iso`, QEMU `install`, `ota`, `errors` |
| Files touched | `config/`, `scripts/`, `quadlet/`, `rootfs/`, `installer/`, `tests/unit/`, docs |
| Last verify | `bash scripts/run-unit.sh`: PASS (47) |
| Blockers | нет |
| Next action | Собрать ISO и прогнать `scripts/test-qemu.sh install` |
