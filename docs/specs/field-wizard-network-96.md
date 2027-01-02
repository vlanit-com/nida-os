# Спецификация: мастер установки, сеть CIDR, Enter в TUI и язык `nida-doctor` (#96)

Статус: **as-built по коду и unit-тестам** (ISO и ручной QEMU-прогон — отдельная сессия, см. «Проверка»).
OpenSpec: `openspec/changes/field-wizard-network-96/`. Issue: #96 (также ссылка на SIGPIPE #73).

Проверка static в Bash и GUI перенесена в `nida-validate` (#144), см.
`docs/specs/rust-nida-validate.md`.

## Корень

В 1.4.12 ручная установка текстовым мастером в QEMU выявила семь дефектов:

1. Статический адрес без маски (`10.77.0.13`) проходил проверки UI. После перезагрузки интерфейс получал `/32` без маршрута, на экране оставался только login. Причины в коде:
   - UI проверял только непустоту `addr`/`gw`;
   - `installer/nida-installer` вызывал `apply_live_network` **до** `install_validate_preflight`;
   - `installer/lib/network.sh` для Alpine жёстко писал `netmask 255.255.255.0` при любом префиксе.
2. Строка сводки `cfm.net` выводила только `{mode}` и `{iface}` — без IP с префиксом, шлюза и DNS.
3. В Cursive TUI у `SelectView` не был задан `on_submit`: библиотека возвращает `EventResult::Ignored` на Enter, а `Dialog` переводит фокус на кнопки только по Tab/Down. Подсказки клавиш на экранах не было.
4. На шаге «Система» (шаг 5) селектор `On`/`Off` стоял после таблицы полей без подписи — непонятно, что это SSH.
5. Ключ `fin.portal_later` упоминал только ручной enrol/`connect` и не говорил, что служба `nida-onboard-connect` сама выведет код подключения на экран и консоль после перезагрузки (при `PORTAL_SKIP=no` ставится маркер `/etc/nida/onboard/wanted`).
6. `nida-doctor` брал русские `desc_*`/`hint_*` из `checks.sh` и печатал жёстко русские `исправить`/`см.`/`не применимо`/`ИТОГ`, игнорируя `/etc/nida/lang`, записанный установщиком.
7. В `nida-doctor` включён `pipefail`. В `nft list ruleset | grep -q 'policy drop'` `grep -q` выходит на первом совпадении, `nft` получает SIGPIPE (141), pipeline возвращает 141. `report()` мапит только `0→OK`, `1→FAIL`, `3→WARN`, остальное в `SKIP` — поэтому действующая политика drop давала ложный SKIP.

## Решение

| Что | Значение | Файл на устройстве | Как проверяется |
|---|---|---|---|
| Валидация static IPv4 CIDR | Формат `IPv4/prefix`; шлюз обязателен (пустой шлюз — ошибка `net.need_static`), поэтому префикс для static фактически 1–32, без ведущих нулей и только ASCII-цифры; шлюз в подсети адреса; DNS — IPv4 через пробел | `/opt/nida/installer/lib/network.sh` (`network_validate_static` → `nida-validate`) | `tests/unit/test-network-wizard.sh` |
| UI-валидация static | HTML GUI вызывает `nida-validate` (`²` и др. Unicode-цифры отклоняются), TUI `validate_static_network` (`std::net::Ipv4Addr`, шлюз обязателен), dialog цикл повторного ввода с сохранением `$NET_ADDR`, `$NET_GW`, `$NET_DNS` в `inputbox` | GUI/TUI процесс live: `/opt/nida/installer/gui/server.py`, `installer/bin/nida-tui` | `test-network-wizard.sh` (HTTP GUI), `cargo test` в `installer/tui-cursive` |
| Preflight до сети и диска | `install_validate_preflight` проверяет через `nida-validate` при `NET_MODE != dhcp`; в `nida-installer` порядок: `install_validate_preflight` → `apply_live_network` → этапы записи диска. `apply_live_network`/`write_target_network` также валидируют static. Autoinstall без маски падает через `die` до разметки (`NIDA_INSTALL_FAILED`) | `/opt/nida/installer/lib/install-run.sh`, `/opt/nida/installer/nida-installer` | `test-network-wizard.sh` (в т.ч. `AUTOMODE=1` и проверка порядка вызовов) |
| Alpine `netmask` из префикса | `network_netmask_dotted <prefix>`: `/24` → `255.255.255.0`, `/16` → `255.255.0.0` | Цель: `/etc/network/interfaces`; live: `/etc/network/interfaces` | `test-network-wizard.sh` проверяет `netmask 255.255.0.0` для `10.77.0.13/16` |
| Сеть в confirm | После строки `cfm.net` (режим + интерфейс): для static — блок `cfm.net_static` (IP с префиксом, шлюз, DNS), для DHCP — строка `cfm.net_dhcp` (`DHCP`) | Мастер: HTML, TUI, dialog; ключи в `/opt/nida/installer/i18n/{en,ru}.json` | `test-network-wizard.sh`, `cargo test` |
| TUI Enter и подсказки | Каждый `SelectView` имеет `on_submit`: `lang`/`disk`/`mmode`/`mdisk` → переход `<Next>`; `iface` → фокус `nmode`, `nmode` → `addr`, `wg` → `wgaddr`, `portal_skip` → `portalurl`, `ssh` → `system_next`. Внизу экранов строка `tui.keys_hint` (en/ru) | TUI бинарь `/opt/nida/installer/bin/nida-tui` (сборка из `installer/tui-cursive/src/main.rs`) | `cargo test` (`cursive::dummy()` + `Enter`); ручной QEMU TUI |
| Подпись SSH | Текст `SSH:` (`sys.ssh`) непосредственно над селектором On/Off; у WireGuard над селектором остаётся подпись `wg.after` | `installer/tui-cursive/src/main.rs` (`nida-tui`) | `cargo test` (`ssh_label`) |
| Подсказка кода портала на finish | `fin.portal_later` (en/ru): после перезагрузки код подключения появится автоматически на экране и в консоли; если нет — войти и выполнить `sudo nida-onboard connect`; строка MAC сохранена. Показывается по `PORTAL_SKIP` без проверки бинаря в `$SYS_MNT` (к моменту finish цель уже размонтирована), dialog finish `--msgbox` 26x78; при `PORTAL_SKIP=no` — `fin.portal_later`, иначе `fin.portal_skip` | `/run/nida/finish.txt` → экран finish / dialog finish / консоль autoinstall | `test-network-wizard.sh` (`install_finish_text` en/ru/skip, пустой размонтированный `SYS_MNT`) |
| Язык `nida-doctor` | Приоритет: `NIDA_DOCTOR_LANG` → `/etc/nida/lang` → `LC_ALL`/`LANG` (`ru*`) → `en`. При `en` — `desc_en_*`/`hint_en_*` из `checks-en.sh` (plain и `--json`), подписи `fix:`/`see:`, `(not applicable)`, `SUMMARY: ...`; fallback на русский только для неизвестного каталогу id. При `ru` — прежний русский текст | `/usr/local/sbin/nida-doctor`, Debian: каталог в `rust/nida-doctor/src/catalog.rs`; Alpine: `/opt/nida/lib/checks-en.sh` (из `rootfs/alpine/lib-checks-en.sh`), `/etc/nida/lang` | `tests/unit/test-doctor-i18n-nft.sh` |
| Покрытие английского каталога | Все id из `CHECK_GROUPS` (Debian и Alpine) + `atc-db-not-public` и `atc-password-not-in-journal` из PR #97; `desc_en_lvm-mirror-health` отражает деградацию/здоровье зеркала | Debian: `/usr/local/sbin/nida-doctor`; Alpine: `/opt/nida/lib/checks-en.sh` | `test-doctor-i18n-nft.sh` (`declare -F`, непустота, отсутствие кириллицы) |
| JSON-контракт doctor | Ключи `group`, `check`, `status`, `desc`, `hint`, статусы `OK`/`FAIL`/`WARN`/`SKIP`, код возврата `--quiet` (0 нет FAIL, 1 есть FAIL), имена групп — без изменений. Doctor GUI получает английские `desc`/`hint` автоматически из `nida-doctor --json` | `nida-doctor --json` → `/opt/nida/doctor/server.py` | `test-doctor-i18n-nft.sh` (схема ключей), `test-doctor-gui.sh` |
| `nft-policy-drop` и SIGPIPE | Вывод команд сначала в локальную переменную (`|| true`), затем поиск через `grep -q ... <<<"$var"`. `check_nft-policy-drop` возвращает 0 при `policy drop` и 1 при `policy accept` (не 141). Аналогично исправлены `nft-no-testnet` и крупные producer вне строк 425–480 `lib-checks.sh` | `/usr/local/sbin/nida-doctor`, `/opt/nida/lib/checks.sh` | `test-doctor-i18n-nft.sh` (chunked fake `nft` с задержками, `policy drop`/`accept`/`10.0.2.0/24` в начале большого вывода) |

Каталоги строк мастера: `installer/i18n/en.json` и `installer/i18n/ru.json` — ключи строго совпадают. JSON `/run/nida/install-config.json` не менялся (S-09, G-03).

## Отклонено

- Проверка только в UI без preflight: autoinstall и прямой вызов этапов обошли бы её.
- Опциональный пустой шлюз в `network_validate_static` (была рассинхронизация dialog/preflight с GUI/TUI; унифицировано — шлюз обязателен).
- Оставлять `apply_live_network` до preflight «чтобы post-install проверки работали»: битый static ломал live-сеть до ошибки.
- Единый фиксированный `netmask 255.255.255.0` или CIDR-only строка вместо явной маски: маска из префикса явна и совместима с ifupdown Alpine.
- На формах с текстовыми полями привязывать Enter в любом селекторе к отправке всей формы: риск случайного перехода при выборе порта/режима. Выбран переход фокуса к следующему полю (на чистых списках — `<Next>`).
- Перевод `nida-doctor` через отдельный JSON с запуском python на каждую проверку или `case` на сотни строк внутри `report`: функции bash в `checks-en.sh` сорсятся один раз и не добавляют процессов.
- Переименование групп `system`/`network`/... в русские названия в JSON: сломало бы потребителей контракта.
- Правка `CHECK_GROUPS` и строк 425–480 `rootfs/lib-checks.sh` в этой ветке: избегаем конфликта с параллельным PR #97 (его pipefail-фикс #471 и новые id в `CHECK_GROUPS` остаются за ним).
- Перевод кнопок/заголовков `doctor/gui/server.py` и съёмка TUI-скринов из QEMU в этой сессии: вне scope (HTML-скрины сети и confirm обновлены).

## Проверка

Выполнено в ветке (без PHP, без ISO/QEMU/docker):

- `bash tests/unit/test-network-wizard.sh`
- `bash tests/unit/test-doctor-i18n-nft.sh`
- `bash tests/unit/test-doctor-lib.sh`
- `cd installer/tui-cursive && cargo test`
- `bash scripts/run-unit.sh` (теперь включает `tui cargo test` для `installer/tui-cursive`, `crossterm` без системной ncurses; блок добавлен в `scripts/run-unit.sh`, поэтому CI `pr-check` гоняет его автоматически)
- `openspec validate field-wizard-network-96`

Для проверки основным агентом после сборки ISO и в QEMU (`-smp 2`, `nida.ui=tui` и `nida.ui=dialog`):

1. Шаг сети static: `10.77.0.13` без маски не пускает дальше, ошибка на языке мастера; `10.77.0.13/24` проходит; шлюз вне подсети отклоняется.
2. Сводка: видны интерфейс, режим, `IP/префикс`, шлюз, DNS; при DHCP — строка DHCP. У On/Off на шаге системы видна подпись `SSH:`. Enter в списках выбирает/продолжает, Tab ведёт к кнопкам, подсказка клавиш читается.
3. После установки и ребута: `ip -4 addr show dev <iface>` показывает заданный префикс (не `/32`), `ip route` содержит маршрут по умолчанию через шлюз. Если портал не пропущен (`wanted`), на tty1 автоматически появляется код подключения, как обещает finish-экран.
4. На английской установке `cat /etc/nida/lang` → `en`, `nida-doctor` и `nida-doctor --json` выводят английские `desc`/`hint` без русского, `nft-policy-drop` — `OK`. На русской (`ru`) `nida-doctor` остаётся на русском.
5. Кадры HTML `docs/gui-installer/shots/04-network.png` и `08-confirm.png` уже обновлены (mock probe Playwright). При желании снять TUI-кадры в сессии ISO/QEMU.
