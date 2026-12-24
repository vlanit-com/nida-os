# Checkpoint: fix-onboard-debian-connect

Date: 2026-12-24
Branch: `fix/onboard-connect-1411`
Worktree: `/home/marvel/projects/_wt/nida-onboard-connect-fix`
Issues: nida-os #83, portal #3449

## Done

- Ready report includes `trust`
- Bootstrap does not start its own unit
- Day-2 systemd start uses `--no-block`
- Portal pack omits `poll_interval_note`
- `cargo test`: 75 passed
- Portal pack test: 1 passed

## Left

- QEMU connect regress without lab workarounds, after new binary in ISO
- PR вместе с connect-edge-ask на той же ветке
- Do not close #83 / #3449 / #75
