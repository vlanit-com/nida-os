# Tasks: field-wizard-network-96

## 1. OpenSpec

- [x] 1.1 `proposal.md`, `design.md`, `tasks.md`, delta specs `gui-installer` и `nida-doctor`
- [x] 1.2 `openspec validate field-wizard-network-96` проходит

## 2. Network CIDR validation, netmask, preflight (point 1)

- [x] 2.1 Падающие unit-тесты `test-network-wizard.sh` до реализации
- [x] 2.2 Валидаторы `network_validate_static` и `network_netmask_dotted` в `network.sh`; вывод `netmask` из префикса; повторная проверка в `apply_live_network`/`write_target_network`
- [x] 2.3 Валидация `NET_MODE != dhcp` в `install_validate_preflight`; перенос `install_validate_preflight` до `apply_live_network` в `nida-installer`
- [x] 2.4 Цикл повторного ввода static в dialog с `network_validate_static`
- [x] 2.5 Валидация CIDR в TUI (`validate_static_network`) и HTML GUI (`validate_static_network` в `validate_and_advance`), `net.static_hint` на HTML-сети

## 3. Wizard UX points 2, 3, 4, 5

- [x] 3.1 Сводка подтверждения: `cfm.net_static` / `cfm.net_dhcp` и общий `network_confirm_details` в TUI, dialog и HTML GUI
- [x] 3.2 TUI `on_submit` у всех `SelectView`: выбор+Next на списках выбора, фокус/переход на формах; общие next-функции без дублирования
- [x] 3.3 Подсказка клавиш `tui.keys_hint` на всех экранах TUI и подпись `SSH:` над селектором SSH
- [x] 3.4 Текст `fin.portal_later` (en/ru) про автоматический код подключения на экране и консоли после перезагрузки + fallback-команда `sudo nida-onboard connect`
- [x] 3.5 Паритет ключей `en.json` и `ru.json`

## 4. Doctor i18n and pipefail (points 6, 7)

- [x] 4.1 Падающие unit-тесты `test-doctor-i18n-nft.sh` (включая chunked fake `nft` SIGPIPE) до фикса
- [x] 4.2 Английский каталог `rootfs/lib-checks-en.sh` для всех id `CHECK_GROUPS` и двух id PR #97; установка в `checks-en.sh` Debian и Alpine golden-скриптами
- [x] 4.3 Выбор языка в `nida-doctor` (`NIDA_DOCTOR_LANG` → `/etc/nida/lang` → `LANG` → en), локализация `desc`/`hint` в plain и `--json`, английские подписи и `SUMMARY`; JSON-схема и группы сохранены
- [x] 4.4 Замена `| grep -q` на capture+here-string вне строк 425–480 и `CHECK_GROUPS` (`nft-policy-drop`, `nft-no-testnet`, network/disk/ports/images и др.)

## 5. Docs and verification

- [x] 5.1 As-built `docs/specs/field-wizard-network-96.md`, README «Системные настройки по умолчанию», `docs/architecture.md`, `CHANGELOG.md` (`## Unreleased`), строка про `checks-en.sh` в `AGENTS.md`
- [x] 5.2 `bash scripts/run-unit.sh` и `cd installer/tui-cursive && cargo test` зелёные; `openspec validate field-wizard-network-96` зелёный
- [x] 5.3 ISO + QEMU ручная TUI-установка по сценарию issue #96 (`nida.ui=tui`, `-smp 2`): Enter в списках языка/диска/интерфейса/режима работает, без маски `10.77.0.13` popup Error с CIDR-подсказкой, confirm показывает IP `10.0.2.15/24`/шлюз `10.0.2.2`/DNS `9.9.9.9`, подпись `SSH:` и `tui.keys_hint` на кадрах QMP; после ребута `10.0.2.15/24` и `default via 10.0.2.2` на месте, `nida-doctor` `desc` на en (`/etc/nida/lang=en`, `NIDA_DOCTOR_LANG=ru` даёт ru), `nft-policy-drop` OK. Найден и исправлен баг п.5: `install_finish_text` после `unmount_target` проверял `-x $SYS_MNT/opt/nida/nida-onboard` и скрывал `fin.portal_later`/`fin.portal_skip` — RED→GREEN в `test-network-wizard.sh`. На QEMU без TPM служба `nida-onboard-connect` стартует (маркер `wanted`, unit enabled/active), но код на tty1 не рисует по TPM-seal политике (`connect will not store a box token in the clear` в журнале) — вывод кода проверяется на железе с TPM

## 6. Hunter follow-up (PR #104, 3 low)

- [x] 6.1 ASCII-only проверка префикса CIDR и порта WG в `installer/gui/server.py` + падающий HTTP unit-тест `/²` до фикса
- [x] 6.2 Обязательный шлюз в общем `network_validate_static` (и TUI/Python валидаторах), `net.need_static`; сохранение значений при retry в dialog; падающие unit-тесты до фикса
- [x] 6.3 Блок `tui cargo test` в `scripts/run-unit.sh` (crossterm, без системных ncurses-библиотек; CI workflow уже вызывает `scripts/run-unit.sh`) + unit-проверка; обновление `docs/agent/verification.md` и `release-ci.md`

