# Runbooks (зеркало wiki)

Полевые runbooks со скринами живут в wiki (быстрее править без релиза ISO):

| Тема | Wiki | Issue |
|---|---|---|
| Обновление / откат / бэкап / миграция АТС | [Runbooks](https://github.com/vlanit-com/nida-os/wiki/Runbooks) | #41 |
| Замена диска, зеркало LVM | [Mirror-Disk-Replace](https://github.com/vlanit-com/nida-os/wiki/Mirror-Disk-Replace) | #39 |
| Паритет со старым боксом | [Parity-Matrix](https://github.com/vlanit-com/nida-os/wiki/Parity-Matrix) | #40 |

Скрины (иллюстрации + консоль стенда): `docs/runbooks/shots/` (копия `wiki/images/runbooks-1.4.1/`).

- `00-installer-mirror.png` — GUI мастер, режим зеркала (тёмный Nida)
- `15-lvs-console.png`, `16-doctor.png` — консоль / `nida-doctor` (Nida OS)
- `01`–`05` — иллюстрации типового вывода (`nida-backup`, `NIDA-ESPB`)

Диагностика: CLI `nida-doctor` / на консоли с FB — `nida-doctor --gui`
(HTML+netsurf; #56). Руководство + скрины: [`docs/doctor-gui.md`](doctor-gui.md).

Спеки: `docs/specs/mirror-two-disk.md`, `docs/specs/backup-usb.md`,
`docs/specs/parity-matrix.md`.
