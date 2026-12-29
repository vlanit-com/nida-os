# Design: field-wizard-network-96

## Корни дефектов (подтверждены по коду base 2e9318f)

1. **Адрес без маски.** UI проверял только `addr` и `gw` непустыми.
   `network.sh` писал `Address=10.77.0.13` в systemd-networkd (и
   `netmask 255.255.255.0` в Alpine независимо от префикса). В
   `nida-installer` `apply_live_network` стоял до `install_validate_preflight`,
   то есть битый конфиг применялся к live до любой проверки. Маска без `/`
   systemd-networkd трактует как `/32` — отсюда потеря маршрута и молчаливый
   login.
2. **Сводка сети.** Общий ключ `cfm.net` содержит только `{mode}` и `{iface}`.
   Адрес/шлюз/DNS не выводили ни TUI, ни dialog, ни HTML GUI.
3. **Мёртвый Enter в TUI.** В Cursive `SelectView` обрабатывает
   `Key::Enter` только при заданном `on_submit`; иначе возвращает
   `EventResult::Ignored`. `Dialog` при `Ignored` от content переводит фокус
   на кнопки только по `Tab`/`Down`, поэтому Enter оставался мёртвой клавишей.
4. **Шаг 5 On/Off без подписи.** На экране системы `LinearLayout` добавлял
   `ssh.with_name("ssh")` сразу после `ListView` полей без `TextView`-метки
   (ключ `sys.ssh` в каталогах уже есть, но не рендерился).
5. **Финиш про код.** `fin.portal_later` говорил только про ручной запуск
   после перезагрузки и не упоминал автоматический код. При этом служба
   `nida-onboard-connect.service` (`ConditionPathExists=wanted`,
   `StandardOutput=journal+console`) запускает `nida-onboard connect`, а
   `connect.rs` пишет код в `/dev/tty1` и stdout. Маркер `wanted` ставится
   при `PORTAL_SKIP=no`.
6. **Doctor на русском.** `lib-checks.sh` содержит только русские
   `desc_*`/`hint_*`; `nida-doctor` печатал их и русские строки
   `исправить`/`см.`/`не применимо`/`ИТОГ` независимо от `/etc/nida/lang`,
   который пишет `write_target_lang` (`deploy.sh`).
7. **SKIP у nft-policy-drop.** В `nida-doctor` включён `pipefail`.
   `nft list ruleset | grep -q 'policy drop'`: `grep -q` выходит на первом
   совпадении, `nft` получает SIGPIPE (141), pipeline возвращает 141.
   В `report()` `case "$rc"`: `0→OK`, `1→FAIL`, `3→WARN`, `*→SKIP` — 141
   превращается в SKIP. `nft-no-testnet` с `! ... | grep -q` инвертировал
   141 в `0` (ложный OK при наличии тестовой подсети).

## Решение

### Сеть и preflight

- Общая bash-библиотека `installer/lib/network.sh` (сорсится всеми
  режимами `nida-installer`): `network_is_ipv4` (строгие 4 октета 0–255 без
  ведущих нулей), `network_netmask_u32`/`network_netmask_dotted` (чистый
  bash, без python), `network_validate_static <addr> <gw> <dns>` (печатает
  переведённое сообщение из `nida_msg` и возвращает 1 при ошибке).
  Правило префикса: 0..32, а при непустом шлюзе 1..32; шлюз обязан быть в
  той же подсети; DNS — IPv4 через пробел. `network_confirm_details`
  форматирует блок `cfm.net_static` или строку `cfm.net_dhcp`.
- `install_validate_preflight` вызывает `network_validate_static` для
  любого `NET_MODE != dhcp` (писатели сети всё не-`dhcp` пишут как static).
  В `nida-installer` порядок стал: `install_ensure_pbx_password` →
  `install_validate_preflight` → `apply_live_network` → этапы установки.
  Autoinstall проходит тот же preflight и падает через `die` до разметки
  и до правки live-сети (`AUTOMODE` пишет `NIDA_INSTALL_FAILED` в консоль).
- `apply_live_network` и `write_target_network` в режиме static сами
  вызывают `network_validate_static` (защита при прямом вызове функций).
  В Alpine `netmask` считается из `${address#*/}` через
  `network_netmask_dotted`.
- В UI с теми же правилами и теми же ключами каталога:
  - HTML GUI: `validate_static_network` на stdlib `ipaddress.IPv4Address`
    в `validate_and_advance`; ошибка остаётся на шаге сети (`state["error"]`).
  - TUI: `validate_static_network` на `std::net::Ipv4Addr` в Next-кнопке
    шага сети; `show_error` остаётся на шаге сети.
  - Dialog: цикл ввода static с `network_validate_static` и `msgbox`
    ошибки до успешного ввода.
- Ключи `net.addr_cidr`, `net.gw_bad`, `net.gw_subnet`, `net.dns_bad`,
  `cfm.net_static`, `cfm.net_dhcp`, `tui.keys_hint` добавлены в оба
  `en.json` и `ru.json` (паритет ключей проверяется тестом). Обновлён
  `net.static_hint` с явным примером `192.168.1.10/24`. HTML-сеть
  показывает `net.static_hint` под таблицей без JavaScript.

### TUI Enter, подписи, confirm, hint

| Экран / список | Действие Enter (`on_submit`) |
|---|---|
| Язык (`lang`) | тот же переход, что `<Next>` (`lang_next`) |
| Диск (`disk`) | тот же переход, что `<Next>` (`disk_next`) |
| Режим диска (`mmode`) | тот же переход, что `<Next>` (`mirror_mode_next`) |
| Второй диск (`mdisk`) | тот же переход, что `<Next>` (`mirror_pick_next`) |
| Интерфейс (`iface`) | фокус на `nmode` |
| Режим сети (`nmode`) | фокус на `addr` |
| SSH (`ssh`) | переход `<Next>` (`system_next`, с валидацией формы) |
| WireGuard (`wg`) | фокус на `wgaddr` |
| Портал (`portal_skip`) | фокус на `portalurl` |

- Общие переходы вынесены в функции, чтобы кнопка `<Next>` и `on_submit`
  не дублировали логику (правило ponytail).
- Видимая подсказка `tui.keys_hint` внизу всех экранов TUI (на confirm
  вне скролл-области текста). `TextView` с подписью `SSH:` стоит прямо над
  селектором SSH. Подписи снабжены именами `ssh_label`/`keys_hint` для
  unit-тестов Cursive через `cursive::dummy()` + `runner()`.
- Confirm в TUI/dialog/GUI добавляет `confirm_net_details` сразу под
  строкой `cfm.net`. В dialog высота `--yesno` увеличена с 24 до 28.
  JSON-контракт (`install-config.json`) не менялся.

### Doctor i18n

- Новый файл `rootfs/lib-checks-en.sh` содержит функции `desc_en_<id>` и
  `hint_en_<id>` для всех id из `CHECK_GROUPS` обеих веток (Debian и
  Alpine), а также для PR #97 `atc-db-not-public` и
  `atc-password-not-in-journal`. Чисто командные подсказки вызывают
  `hint_<id>` из `checks.sh`, чтобы не дублировать строки команд.
  `desc_en_lvm-mirror-health` повторяет динамику здоровья зеркала по-английски.
- Установка файла: `scripts/10-golden-rootfs.sh` и
  `scripts/alpine/10-golden-rootfs.sh` кладут его в
  `/opt/nida/lib/checks-en.sh` рядом с `checks.sh` — отдельная строка
  установки, без зависимости от OTA-пакетов.
- `nida-doctor` определяет `DOCTOR_LANG` до загрузки библиотек, сорсит
  `checks-en.sh` один раз (ноль новых процессов на проверку — функции
  чистый bash). `doctor_desc`/`doctor_hint` выбирают `desc_en_*`/`hint_en_*`
  при `en` и откатываются на русские `desc_*`/`hint_*` только для
  отсутствующих в каталоге id. Схема JSON, статусы и группы неизменны,
  поэтому `doctor/gui/server.py` и таймер работают как раньше.
  Внешние env-override только для тестов/явного выбора: `NIDA_DOCTOR_LANG`,
  `NIDA_DOCTOR_LANG_FILE`, `NIDA_DOCTOR_CHECKS_LIB`, `NIDA_DOCTOR_CHECKS_EN`.

### Pipefail sweep

- `nft-policy-drop` и `nft-no-testnet` сохраняют вывод `nft list ruleset`
  в локальную переменную (`|| true`), затем `grep -q ... <<<"$rules"`:
  producer полностью читается в переменную без SIGPIPE, here-string
  `grep -q` не даёт SIGPIPE никакому внешнему процессу.
  `check_nft-policy-drop` возвращает 0 при `policy drop` и ровно 1 при
  `policy accept` (не 141).
- Аналогично убраны `| grep -q` на живых pipe вне строк 425–480 и вне
  блока `CHECK_GROUPS`: `btrfs-root`, `btrfs-subvol-mikopbx-cf`,
  `btrfs-device-stats`, `efi-esp` (`find` в переменную), `networkd-active`,
  `network-address`, `dns-resolve`, `ports-listening`,
  `security-root-ssh-denied`, `mikopbx-service-active`,
  `mikopbx-image-version`, `pre-update-snapshot`, `mikopbx-image-pin`.
  Строки с гарантированно малым однократным выводом внутри 425–480
  (`mikopbx-api-login`, `atc-stop-timeout` и т.п.) не тронуты ради
  бесконфликтного merge с PR #97.

## Отклонённые варианты

- **Shell `case` на 200 строк внутри `nida-doctor` для каждого `desc_*`.**
  Было бы громоздко и дублировало `lib-checks.sh` в одном файле; отдельный
  `checks-en.sh` с функциями проще, поддерживает динамический
  `lvm-mirror-health` и покрывается `declare -F` тестом.
- **Внешний JSON-каталог с чтением через python на каждую проверку.**
  Умножал бы число запусков python (в `report` их уже 6 на проверку).
  Функции bash сорсятся один раз.
- **Опциональный шлюз для static или проверка gateway только в UI.**
  Общий `network_validate_static` (и Rust/Python валидаторы) требуют
  непустой шлюз с `net.need_static`; preflight, dialog, writers и UI
  используют одно правило (C-02/N-05).
- **Переопределение функций `desc_*` через `eval` при `lang=en`.**
  Отклонено в пользу явных `doctor_desc`/`doctor_hint` без `eval`.
- **Перевод всех русских строк `doctor/gui/server.py` и смена ключей JSON.**
  Сломало бы `test-doctor-gui.sh` и потребителей `--json` без нужды;
  `desc`/`hint` в GUI уже приходят английскими из JSON.
- **Исправление `| grep -q` в блоке PR #97 (строки 425–480) и правка
  `CHECK_GROUPS`.** Сознательно избегаем merge-конфликта с PR #97.
- **Снятие TUI/gallery-скринов в QEMU в этом PR.** Запрещено рамками
  сессии (параллельные сборки на основном агенте).

## Verify impact

- Unit (обязательно в этом PR):
  - `tests/unit/test-network-wizard.sh` (CIDR/prefix/gw/DNS unit + preflight
    static/autoinstall + Alpine netmask + порядок preflight + confirm
    details + finish en/ru + паритет i18n + живой HTTP-тест HTML GUI).
  - `tests/unit/test-doctor-i18n-nft.sh` (покрытие каталога всех id + 2 id
    PR #97, отсутствие кириллицы, chunked fake `nft` > pipe buffer с
    `policy drop` в начале → rc 0, `policy accept` → ровно 1,
    `nft-no-testnet` с testnet в начале → 1, полный `nida-doctor` plain и
    `--json` на `en`/`ru` и override, nft-policy-drop статус `OK` в JSON).
  - `cargo test` в `installer/tui-cursive` (CIDR, confirm details,
    подпись SSH + hint, реальный Enter на `lang` и `disk` через
    `cursive::dummy()`).
  - Полный `bash scripts/run-unit.sh` и `openspec validate`.
- Нужен ISO + QEMU (вне этой сессии, основной агент):
  - Ручная установка TUI в QEMU (`nida.ui=tui`): ввод static без маски
    остаётся на шаге сети; сводка показывает адрес/шлюз/DNS; Enter
    выбирает пункты и Tab ведёт на кнопки; у SSH видна подпись.
  - После ребута с `PORTAL_SKIP=no`: на tty1 появляется код, finish до
    ребута это обещает; сеть интерфейса имеет заданный префикс и маршрут.
  - `nida-doctor` на английской и русской установке (`--json` и plain) и
    статус `nft-policy-drop` = OK.
  - При желании снять TUI-кадры в QEMU (HTML-кадры `04-network.png` и
    `08-confirm.png` уже обновлены из HTML GUI в этом PR).
