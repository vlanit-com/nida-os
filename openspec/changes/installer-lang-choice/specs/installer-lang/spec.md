# installer-lang (delta)

## ADDED Requirements

### Requirement: Default language English

Пока оператор не выбрал язык, установщик и первичная настройка MUST
использовать English. Код языка MUST быть `en` или `ru`.

#### Scenario: Fresh interactive start is English

- **WHEN** интерактивная установка стартует без сохранённого языка
- **THEN** первый экран показывает выбор языка с выбранным English
- **AND** подписи этого экрана читаются на English (заголовок MAY быть двуязычным)

#### Scenario: Alpine dialog start is English

- **WHEN** Alpine live стартует установщик в `dialog` с locale `C.UTF-8`
- **THEN** первый экран MUST быть выбором языка с выбранным English
- **AND** последующие экраны MUST идти на выбранном языке, не на locale live

#### Scenario: Missing stored language is English

- **WHEN** на устройстве нет `/etc/nida/lang`
- **THEN** первичная настройка и клиент портала MUST использовать English

### Requirement: Language choice at the start

Меню GRUB MUST начинаться с English. Второй пункт MUST ставить Русский
(`nida.lang=ru`). Первый шаг интерактивного мастера MUST показать оба
пункта сразу: English и Русский. English MUST быть выбран по умолчанию.
После выбора последующие экраны установки MUST быть на выбранном языке.
Русский каталог MUST оставаться.

#### Scenario: GRUB offers Russian as the second item

- **WHEN** устройство загружает установочный ISO
- **THEN** первый пункт GRUB MUST быть English
- **AND** следующий пункт MUST запускать установку с Русским

#### Scenario: GUI shows both language items

- **WHEN** открыт первый экран HTML-мастера
- **THEN** на экране MUST быть видны пункты English и Русский
- **AND** English MUST быть отмечен

#### Scenario: Russian continues in Russian

- **WHEN** оператор выбирает Русский и нажимает Далее
- **THEN** экран оборудования и следующие экраны MUST быть на русском

#### Scenario: English continues in English

- **WHEN** оператор оставляет English и продолжает
- **THEN** следующие экраны установки MUST быть на English

### Requirement: Persist chosen language

Выбор MUST сохраняться в `/run/nida/install-config.json` как `lang`.
Установщик MUST записать на цель `/etc/nida/lang` и locale
(`en_US.UTF-8` или `ru_RU.UTF-8`). На Alpine цель MUST также получить
login-фрагмент, который выставляет `LANG` и `NIDA_ONBOARD_LANG`.
Autoinstall MAY задать `lang`; без ключа MUST быть `en`.

#### Scenario: Target stores Russian

- **WHEN** установка завершена с `lang=ru`
- **THEN** `/etc/nida/lang` содержит `ru`
- **AND** `/etc/default/locale` задаёт `LANG=ru_RU.UTF-8`

#### Scenario: Autoinstall without lang is English

- **WHEN** autoinstall YAML не содержит `lang`
- **THEN** цель получает `en` и English locale

#### Scenario: Alpine target keeps chosen language for setup

- **WHEN** Alpine установка завершена с `lang=ru`
- **THEN** `/etc/nida/lang` содержит `ru`
- **AND** login и первичная настройка MUST использовать Русский
- **AND** без `/etc/nida/lang` setup MUST использовать English
