## Purpose

Настройка системы узнаёт, есть ли TPM 2.0 и можно ли им пользоваться
позже, а образы Debian и Alpine содержат userspace для работы с TPM.

## ADDED Requirements

### Requirement: Setup reports TPM 2.0 usability

На этапе настройки системы (экран проверки оборудования установщика и
тот же зонд без UI) система MUST определить наличие TPM 2.0 и MUST
показать, можно ли его использовать. Пригодность MUST быть истинной
только когда устройство TPM отвечает как версия 2. TPM 1.2 MUST
считаться непригодным. Отсутствие TPM, TPM 1.2 или ошибка связи MUST
NOT останавливать установку и MUST NOT блокировать переход дальше при
UEFI.

#### Scenario: TPM 2.0 present
- **WHEN** на машине есть TPM 2.0 и устройство доступно
- **THEN** зонд сообщает present и usable, а экран оборудования показывает, что TPM 2.0 можно использовать

#### Scenario: No TPM
- **WHEN** TPM нет
- **THEN** зонд сообщает, что TPM 2.0 использовать нельзя, установка продолжается, переход с экрана оборудования разрешён при UEFI

#### Scenario: TPM 1.2 only
- **WHEN** обнаружен только TPM 1.2
- **THEN** usable ложно, причина указывает версию, установка не останавливается

### Requirement: Usability is persisted on the installed system

Установщик MUST записать результат зонда в установленную систему в
`/etc/nida/tpm.json` с полями `present`, `version`, `device`, `usable`
и `reason`. Файл MUST быть читаем root. Повторная установка MUST
перезаписать файл актуальным зондом live-среды.

#### Scenario: Status file after install
- **WHEN** установка завершилась
- **THEN** на целевой системе есть `/etc/nida/tpm.json` с булевым `usable` и текстовой причиной

### Requirement: TPM userspace ships on Debian and Alpine

Образ установленной Debian-системы и live-среда установщика Debian MUST
содержать `tpm2-tools` и `tpm-udev`. Образ Alpine golden MUST содержать
`tpm2-tools`; live Alpine MUST получить их вместе с копией golden.
После установки команда `tpm2_getcap` MUST быть доступна. Пакет
`tpm2-abrmd` MUST NOT быть обязательным.

#### Scenario: Debian image has tpm2 tools
- **WHEN** собран Debian golden или live rootfs
- **THEN** в образе установлены `tpm2-tools` и `tpm-udev`

#### Scenario: Alpine image has tpm2 tools
- **WHEN** собран Alpine golden
- **THEN** в образе установлен `tpm2-tools`

### Requirement: Diagnostics see tools and recorded status

Doctor и тест-агент MUST проверять наличие userspace TPM. Отсутствие
`tpm2-tools` MUST быть FAIL. Отсутствие самого TPM MUST NOT быть FAIL:
проверка статуса читает записанный файл и при `usable=false` сообщает
факт без провала установки. Если `usable=true`, а устройство или
`tpm2_getcap` больше не отвечает, проверка MUST дать WARN.

#### Scenario: QEMU without TPM stays green
- **WHEN** тест-агент работает на установленной системе без TPM, а `tpm2-tools` есть и статус записан с `usable=false`
- **THEN** проверка tools проходит, проверка статуса не даёт FAIL

#### Scenario: Tools missing
- **WHEN** в установленной системе нет `tpm2_getcap`
- **THEN** проверка tools даёт FAIL
