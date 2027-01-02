# Спека: #64 TUI обрыв после «Диск» (as-built)

Статус: **в 1.4.6** (PR #65). Позже `nida-probe` переписан на Rust
(`rust-nida-probe.md`); регрессию ловит `tests/unit/test-probe-ifaces.sh`.

## Корень

`installer/bin/nida-probe` ветка `ifaces`:

```bash
{ … printf …; } | python3 - <<'PY'
for line in sys.stdin: …
PY
```

Heredoc перехватывает stdin у `python3 -` → pipe с интерфейсами
теряется → всегда `{"interfaces":[]}`.

TUI после экрана «Диск» (один диск → skip mirror) открывает
`screen_network` с пустым `SelectView` → процесс падает / выходит без
`install-config.json` → установщик: «не удалось собрать параметры
установки (UI)».

`nida.ui=dialog` не использует `nida-probe ifaces` — поэтому ставится.

`[]` в строке диска — пустой `tran` (virtio), не чекбокс.

## Решение

1. `ifaces`: данные через `IFACES_RAW` env + heredoc (как `disks`).
2. `list_interfaces` / hardware: срезать `eth0@ifN` → `eth0`.
3. TUI: `probe` без panic; не строить пустые SelectView; явный
   `set_selection(0)`.

## Аудит похожих мест

| Место | Паттерн `| cmd <<` | Статус |
|---|---|---|
| `nida-probe ifaces` | да | **исправлено** |
| `nida-probe hardware/disks` | env + heredoc | ок |
| `config-json.sh` | `python3 - "$path" <<` (argv) | ок |
| GUI `server.py` → probe ifaces | потребитель бага | чинится вместе с probe |
| dialog collect | свой `list_interfaces` | ок |

## Проверка

- `tests/unit/test-probe-ifaces.sh`
- `nida-probe ifaces` → непустой `interfaces` при наличии NIC
- TUI: Диск → Далее → экран «Сеть» (не die UI)
