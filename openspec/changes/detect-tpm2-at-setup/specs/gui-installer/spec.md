## ADDED Requirements

### Requirement: Hardware screen shows TPM 2.0

Экран «Проверка оборудования» MUST показать, есть ли TPM 2.0 и можно ли
его использовать дальше. Текст MUST совпадать по смыслу в GUI, TUI и
dialog. `usable=false` MUST быть предупреждением и MUST NOT запрещать
кнопку «Далее». Запрет перехода по-прежнему только при не-UEFI.

#### Scenario: Hardware screen includes TPM line
- **WHEN** оператор открывает экран оборудования
- **THEN** на экране есть статус TPM 2.0 рядом с CPU, ОЗУ, интерфейсами и режимом загрузки

#### Scenario: Missing TPM does not block Next
- **WHEN** TPM 2.0 нет, а загрузка в UEFI
- **THEN** оператор может нажать «Далее» и продолжить установку
