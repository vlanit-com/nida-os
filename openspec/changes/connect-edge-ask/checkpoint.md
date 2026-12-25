# Checkpoint: connect-edge-ask

| Поле | Значение |
|---|---|
| OpenSpec change | connect-edge-ask |
| Stage | verify |
| Done (кратко) | connect + TPM; doctor portal; ISO; QEMU: код, Connect, туннель; doctor pipefail починен, ISO пересобран; стенд портала `a/edge-pages-3342` отдаёт `/add` |
| Remaining (кратко) | PR; ветки портала не в main и не на бою; job хаба по-прежнему ручной |
| Files touched | lib-checks.sh, nida-test-agent.sh, test-doctor-lib.sh, docs, tasks |
| Last verify | `/add` 200, `/connect?code=` 302 на `/add`; frontend addEdge3342/scanQr3342; pytest 46; API waiting после входа |
| Blockers | нет для пути connect на стенде; бой и origin/main без `#3341`/`#3342` |
| Next action | PR в nida-os; не мержить |
