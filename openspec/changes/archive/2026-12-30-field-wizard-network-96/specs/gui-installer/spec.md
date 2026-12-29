# gui-installer (delta)

## ADDED Requirements

### Requirement: Static network requires IPv4 CIDR before live or disk writes

Мастер (HTML GUI, Cursive TUI, dialog) и preflight MUST принимать static
только с IPv4 CIDR (`IP/префикс`, только ASCII-цифры префикса) и непустым
шлюзом в подсети адреса. Preflight проверяет static до live-сети и записи
на диск (включая autoinstall). Схема `install-config.json` MUST быть прежней.

#### Scenario: Address without mask rejected on network screen

- **WHEN** пользователь вводит static address без `/префикса`, пустой шлюз, префикс вне 1–32 или с не-ASCII цифрой, шлюз вне подсети или некорректный IP/DNS в TUI, HTML GUI или dialog
- **THEN** мастер MUST показать ошибку и остаться на шаге сети
- **AND** переход к следующему экрану MUST NOT выполниться

#### Scenario: Dialog retry keeps entered values

- **WHEN** в dialog static введены адрес с опечаткой, шлюз и DNS и проверка отклонила ввод
- **THEN** следующий цикл `inputbox` подставляет текущие значения адреса, шлюза и DNS вместо очистки полей

#### Scenario: Preflight rejects static without mask before disk or live changes

- **WHEN** в `install-config.json` или autoinstall `network.mode=static` и `network.address` задан без `/префикса` (или с недопустимым префиксом)
- **THEN** установщик MUST завершиться ошибкой preflight до `apply_live_network` и до первого этапа записи на диск

#### Scenario: Non-/24 prefix writes matching netmask on Alpine

- **WHEN** static address `10.77.0.13/16` прошёл проверку и целевая система — Alpine
- **THEN** `/etc/network/interfaces` на цели MUST содержать `netmask 255.255.0.0` и `address 10.77.0.13`

#### Scenario: DHCP unchanged

- **WHEN** выбран режим `dhcp` и задан интерфейс
- **THEN** мастер MUST переходить дальше без проверки статических полей, а на цель MUST быть записан DHCP (поведение прежнее)

### Requirement: Confirm summary shows full network settings

Сводка шага подтверждения во всех фронтендах (HTML GUI, Cursive TUI, dialog)
MUST показывать сетевой интерфейс и режим, а также: при static — IP-адрес
с префиксом, шлюз и DNS; при DHCP — явное указание автоматического
получения адреса, шлюза и DNS по DHCP. Текст MUST быть на выбранном языке
мастера.

#### Scenario: Static confirm shows address gateway and DNS

- **WHEN** пользователь выбрал static `10.77.0.13/16`, шлюз `10.77.0.1`, DNS `9.9.9.9` и дошёл до подтверждения
- **THEN** страница подтверждения MUST содержать `10.77.0.13/16`, `10.77.0.1`, `9.9.9.9` и имя интерфейса

#### Scenario: DHCP confirm shows DHCP state cleanly

- **WHEN** пользователь выбрал `dhcp` и дошёл до подтверждения
- **THEN** сводка MUST показать интерфейс и состояние DHCP без вывода пустых static-полей

### Requirement: TUI list Enter, key hints, and SSH label

В Cursive TUI у каждого `SelectView` MUST быть обработчик Enter: на
экранах выбора одного пункта — действие `<Next>`, на формах — переход к
следующему полю (для SSH — `<Next>`). На экранах MUST быть видимая
подсказка клавиш. Селектор SSH (`On`/`Off`) MUST иметь подпись `SSH:` над ним.

#### Scenario: Enter on language list advances

- **WHEN** открыт экран выбора языка в TUI и пользователь нажимает Enter на выбранном языке
- **THEN** выбранный язык применяется и мастер переходит на следующий экран без Tab

#### Scenario: Enter on disk list advances

- **WHEN** открыт экран выбора диска в TUI и пользователь нажимает Enter на диске
- **THEN** диск сохраняется в черновик и выполняется переход дальше

#### Scenario: SSH selector has visible label and forms move focus on Enter

- **WHEN** открыт шаг «Система» в TUI
- **THEN** непосредственно над списком `On`/`Off` виден текст `SSH:`

#### Scenario: Form selector Enter moves to next field

- **WHEN** фокус в списке интерфейсов на шаге сети и пользователь нажимает Enter
- **THEN** выбранный интерфейс остаётся выбранным, фокус переходит к выбору режима сети, подсказка клавиш видна на экране

### Requirement: Finish screen explains portal code after reboot

Экран завершения установки (`install_finish_text` для dialog, HTML GUI и
autoinstall-консоли) при включённой (не пропущенной) настройке портала и
установленном клиенте портала MUST сообщать на языке мастера, что после
перезагрузки код подключения к порталу появится автоматически на экране и
в консоли, и давать команду ручного запуска `sudo nida-onboard connect`
на случай, если код не отобразился. При пропущенном портале прежнее
сообщение о пропуске MUST сохраняться.

#### Scenario: Finish mentions code after restart when portal enabled

- **WHEN** установка завершилась с `PORTAL_SKIP=no` и клиентом портала на цели при языке English
- **THEN** текст завершения MUST упомянуть, что после перезагрузки код подключения появится на экране/консоли

#### Scenario: Finish in Russian mentions code

- **WHEN** установка завершилась с `PORTAL_SKIP=no` при языке Русский
- **THEN** текст завершения MUST сообщать про автоматическое появление кода подключения после перезагрузки
