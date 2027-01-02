# Единая проверка настроек установщика на Rust

Статус: **as-built**. OpenSpec: `openspec/changes/rust-nida-validate/`.
Задача #144 (эпик #138), решения `docs/adr/0006-rust-system-tools.md` и
`docs/adr/0007-installer-gui-dialog.md`.

## Корень

Правила проверки повторялись в Bash-библиотеках, `nida-installer` и
`gui/server.py`. Они расходились: например, список допустимых дисков
проверял только autoinstall, а отказ `config_json_load` без `confirm`
не останавливал установку.

## Решение

| Что | Значение | Файл на устройстве | Проверка |
|---|---|---|---|
| Ядро проверки | `nida-validate check`: код 0 — верно, 1 — ошибка, 2 — неверный вызов | `/opt/nida/installer/bin/nida-validate` | `cargo test -p nida-validate` |
| Сбор сведений о машине | `install_validate [scope]`; GUI запускает файл напрямую | `/opt/nida/installer/lib/validate.sh` | `tests/unit/test-validate.sh` |
| Финальная проверка | `install_validate_preflight` до настройки сети и разметки | `/opt/nida/installer/lib/install-run.sh` | `tests/unit/test-validate.sh`, QEMU Т7 |
| Значения по умолчанию | задаёт `nida-validate export`; формат JSON прежний | `/run/nida/install-config.json` | `tests/unit/test-config-json.sh` |
| Геометрия диска | ESP 1024 МиБ, запас 128 МиБ, root 1–90 %, Data от 8 ГиБ | `rust/nida-validate/src/disk.rs` | `tests/unit/test-disk-lib.sh` |
| Тексты ошибок | ключ каталога равен коду ошибки | `/opt/nida/installer/i18n/{en,ru}.json` | `nida-validate codes` |

Исходники: `rust/nida-validate`. Сборка: `scripts/build-rust.sh`
(`installer/bin/nida-validate`) и `scripts/build-rust.sh musl` для Alpine
(`rust/bin/nida-validate-musl`). На установленную систему бинарник не
ставится, поэтому отдельной проверки тест-агента нет.

### CLI

- `check [--json] [--kv] [--scope LIST]` читает stdin:
  `{"config": <install-config>, "facts": {...}}`. С `--kv` вход — записи
  `config.network.address=...`, разделённые NUL.
- `facts`: `boot_mode`, `candidates`, `disks` (`dev`, `size_bytes`,
  `mounted`, `has_nida`), `vg0_pvs`, `timezone_exists`, `autoinstall`,
  `overwrite`, `mirror_required`, `system_size_pct`.
- Группы `--scope`: `confirm`, `boot`, `disk`, `password`, `timezone`,
  `iface`, `static`, `wireguard`.
- Ответ `--json`: `{"ok": false, "errors": [{"code", "field", "args", "message"}]}`.
  Без флага печатается текст первой ошибки.
- `export` — присваивания Bash для `config_json_load`.
- `static`, `netmask`, `usable`, `root`, `data` — вход Bash-обёрток.

Пароли передаются только через stdin. Если бинарник или сбор сведений
завершились сбоем, установка останавливается.

В dialog на шаге выбора первого диска проверяются его доступность и
размер. Правило о `vg0` на невыбранном диске применяется после выбора
режима зеркала, в том числе для одного диска и когда второго диска нет.
Так можно переустановить систему поверх прежнего зеркала. При ошибке
мастер возвращается к выбору диска. Финальная проверка применяет все
правила.

## Отличия от старой реализации

| Правило | Было | Стало |
|---|---|---|
| Диск из списка кандидатов | только autoinstall; GUI и preflight принимали любой `/dev/*` | для всех путей, включая второй диск зеркала (строже) |
| `confirm` | `config_json_load` принимал `1`, а отказ терялся в `eval "$(...)"` | только `yes`/`true`, как в autoinstall; отказ останавливает установку |
| Пустой адрес static | GUI: `net.need_static`; preflight: `net.addr_cidr` | `net.addr_cidr`, как в preflight |
| Неизвестный режим сети | GUI проверял static для любого режима кроме `dhcp`, но пустые поля — только для `static` | любой режим кроме `dhcp` проверяется как static |
| Разделители DNS | GUI делил по любым пробельным символам Unicode | пробел, табуляция, перевод строки, как в preflight |
| IPv4 с точкой в конце | Bash принимал `1.2.3.4.` | отклоняется, как в GUI |
| Порт WireGuard | GUI и dialog: только цифры; preflight не проверял | цифры в диапазоне 0–65535 во всех путях |
| Часовой пояс | принимались пути вне `/usr/share/zoneinfo` (`..`, в GUI абсолютные) | такие пути отклоняются |
| Пустой часовой пояс | `config_json_load` подставлял `UTC` | отклоняется во всех путях; `UTC` только если ключа нет |
| Пустые поля dialog и autoinstall | уходили в установку пустыми | подставляются значения по умолчанию `config_json_load` |
| Флаги autoinstall | `ssh.enabled` и `wireguard.enabled` не принимали `1` | принимают `1`, как `config_json_load` |
| Тексты ошибок | разные для GUI, preflight и autoinstall | один текст на ошибку |
| Порядок ошибок autoinstall | сначала диск, `confirm` в конце | `confirm` первым, далее порядок preflight |
| Ранние проверки в мастере | занятый или малый диск находился после подтверждения | GUI и dialog сообщают об этом на шаге выбора диска; dialog повторяет ввод порта WireGuard |

## Отклонённые варианты

- Сбор сведений внутри CLI: дублирует функции `disk.sh`.
- Встроенные в бинарник переводы: вторая копия каталога.
- Отдельная старая ветка проверок для Alpine: проще собрать musl-бинарник.

## Проверка

`tests/unit/test-validate.sh` с fixtures в `tests/fixtures/validate/`,
`tests/unit/test-network-wizard.sh`, `tests/unit/test-second-install.sh`.
`scripts/mock-validate.sh` подключает ядро к GUI с поддельным `nida-probe`.
