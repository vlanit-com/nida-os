# media/ — boot stick Python port (WIP)

Moved from `vlanitcom/pbx-box-standard` (`docs/media-python-port` working tree)
into `vlanit-com/vlanit-pbx-os` on branch `feature/media-python-port`.

Contents:
- `vlboot/vlanit/py/` — stage1/stage2 zipapp sources (`vlanit.pyz` entrypoints)
- `tooling/` — Mac build/write/refresh/snapshot/guard (stdlib)
- `tests/` — pytest for the port and stand helpers
- `config/user-data.tmpl`, `vlboot/boot/grub/grub.cfg` — wiring to `python3 ... vlanit.pyz`
- `PYTHON_PORT_PROPOSAL.md`, `DEBIAN13_MIGRATION_PLAN.md`

Bash stage scripts and the rest of the stick tree still live in
`pbx-box-standard/media/` until a fuller import is decided.
