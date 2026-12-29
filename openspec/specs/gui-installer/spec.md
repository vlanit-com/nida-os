# gui-installer Specification

## Purpose
Мастер установки Nida OS (HTML GUI primary, Cursive/dialog fallback):
поток экранов настройки, отдельный шаг WireGuard и выравнивание полей
форм без JavaScript.

## Requirements

### Requirement: Master screen sequence

Мастер MUST вести пользователя по экранам в порядке: оборудование →
диск → сеть → система → WireGuard → подтверждение → прогресс → завершение.
Шаги progress/finish не собирают новые поля конфигурации.

#### Scenario: Forward navigation reaches WireGuard after system

- **WHEN** пользователь успешно завершает экран «Система» и нажимает «Далее»
- **THEN** следующий экран MUST быть «WireGuard»

#### Scenario: Confirm follows WireGuard

- **WHEN** пользователь завершает экран WireGuard
- **THEN** следующий экран MUST быть «Подтверждение» со сводкой, включающей
  состояние WireGuard (вкл/выкл)

### Requirement: WireGuard setup step

На экране WireGuard пользователь MUST явно выбрать, включать ли WireGuard
после установки. При включении MUST задаваться адрес интерфейса wg0 (CIDR)
и listen port; дефолты `10.66.66.1/24` и `51820`. При «не включать»
значения адреса/порта MAY игнорироваться установщиком. Контракт
autoinstall YAML / install-config.json (`wireguard.enabled|address|listen_port`)
MUST остаться совместимым.

#### Scenario: User disables WireGuard

- **WHEN** пользователь выбирает «Не включать» и продолжает
- **THEN** в конфиг пишется `wireguard.enabled` = no (или эквивалент) и
  этап настройки WireGuard на целевой системе не выполняется

#### Scenario: User enables WireGuard with defaults

- **WHEN** пользователь выбирает «Включить после установки», оставляет
  дефолтные адрес/порт и подтверждает установку
- **THEN** после установки WireGuard настроен с этими параметрами и
  автозапуском wg-quick

#### Scenario: Autoinstall unchanged

- **WHEN** установка идёт через `/autoinstall.yaml` с секцией `wireguard`
- **THEN** поведение MUST совпадать с прежним контрактом YAML без новых
  обязательных ключей

### Requirement: System screen without WireGuard

Экран «Система» MUST содержать hostname, локального администратора,
пароль, SSH, часовой пояс и поля MikoPBX. Поля WireGuard MUST NOT
присутствовать на этом экране.

#### Scenario: System form fields

- **WHEN** открыт экран «Система»
- **THEN** форма содержит системные и MikoPBX-поля и не содержит
  управления WireGuard

### Requirement: Form field alignment

HTML-формы мастера MUST выравнивать контролы по одной вертикали слева
от меток: колонка меток фиксированной ширины, поля ввода/select с
ограниченной шириной (не на всю карточку). Выравнивание MUST работать
без JavaScript и без единственной опоры на CSS `table-layout: fixed` /
элемент `<col>` (NetSurf-fb).

#### Scenario: Inputs share left edge

- **WHEN** на экране формы несколько строк метка+контрол
- **THEN** левые края контролов визуально совпадают, а ширина контрола
  не растягивается на всю ширину контейнера мастера

### Requirement: Screen registry

Порядок и состав экранов collect-фазы MUST задаваться декларативным
реестром (`screens.yaml` или эквивалент). Каждый экран имеет id,
заголовок и флаг enabled. Выключенный экран MUST быть пропущен при
навигации «Далее»/«Назад». Добавление нового collect-экрана MUST
сводиться к записи в реестре + обработчику/шаблону без правки
жёсткой нумерации step==N по всему коду.

#### Scenario: Disabled screen skipped

- **WHEN** в реестре экран `wireguard` имеет `enabled: false`
- **THEN** переход с «Система» ведёт на следующий включённый экран
  (обычно подтверждение), минуя WireGuard

#### Scenario: Enabled order preserved

- **WHEN** все стандартные экраны включены
- **THEN** порядок навигации совпадает с порядком записей в реестре

### Requirement: Branding profiles

Визуальный бренд GUI MUST загружаться из профиля брендинга и переключаться
через `NIDA_BRANDING` (compat один релиз: `VLANIT_BRANDING`, если
`NIDA_BRANDING` не задан) без пересборки логики экранов. Профиль по
умолчанию — тёмная палитра Nida (`#0a0a0a`, accent `#6D9B0A`/`#BAD52A`),
`product_name` «Nida OS». Смена профиля меняет логотип и цвета на всех
экранах мастера.

#### Scenario: Default branding applied

- **WHEN** GUI стартует с профилем по умолчанию
- **THEN** страница содержит логотип Nida и тёмный фон профиля

#### Scenario: Alternate branding via env

- **WHEN** задан `NIDA_BRANDING=<name>` и каталог профиля существует
- **THEN** GUI использует логотип и цвета этого профиля

#### Scenario: Compat VLANIT_BRANDING

- **WHEN** `NIDA_BRANDING` не задан, а `VLANIT_BRANDING=<name>` задан и
  каталог профиля существует
- **THEN** GUI использует этот профиль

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
