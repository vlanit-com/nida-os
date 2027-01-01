## Purpose

Релиз Nida OS сверяет фактический состав Debian ISO, Alpine ISO, OTA и
контейнера MikoPBX с лицензиями и точными исходниками. Неполный комплект
не публикуется.

## ADDED Requirements

### Requirement: Inventory reflects shipped artifacts

Инвентаризация MUST читать распространяемые артефакты, а не только
списки зависимостей сборки. Debian MUST брать пакеты из
`var/lib/dpkg/status` отдельно для live и golden. Alpine MUST брать
пакеты из `lib/apk/db/installed`. Контейнер MikoPBX MUST разбираться
без запуска контейнера. Результат MUST включать JSON, TSV и SPDX JSON
с SHA-256 входа и Git SHA.

#### Scenario: Debian live and golden differ
- **WHEN** инвентаризация получает Debian ISO
- **THEN** отчёты live и golden пишутся раздельно

#### Scenario: Component added or digest changed
- **WHEN** в фикстуре появляется пакет или меняется digest контейнера
- **THEN** инвентаризация отражает изменение

### Requirement: Unknown license blocks the release

Неизвестная или пустая лицензия, компонент без решения, несовпадение
версии или хеша исходника и просроченное исключение MUST давать BLOCK.
Исключение MUST NOT снимать обязательные исходники copyleft.

#### Scenario: Unknown license
- **WHEN** у компонента нет лицензии
- **THEN** `compliance-check` завершается ненулевым кодом

### Requirement: Slim keeps Debian copyright texts

До удаления `/usr/share/doc` Debian slim MUST скопировать файлы
`copyright` в `/usr/share/licenses/nida/`.

#### Scenario: copyright survives slim
- **WHEN** в rootfs есть `/usr/share/doc/foo/copyright`
- **THEN** после slim этот текст остаётся под `/usr/share/licenses/nida/`

### Requirement: Publish waits for a complete kit

Публикация ISO и OTA MUST выполняться только после inventory, check и
сверки комплекта. pr-check MUST проверять изменения pin и lock-файлов
без сборки ISO.

#### Scenario: Incomplete kit
- **WHEN** check вернул BLOCK
- **THEN** workflow не публикует ISO
