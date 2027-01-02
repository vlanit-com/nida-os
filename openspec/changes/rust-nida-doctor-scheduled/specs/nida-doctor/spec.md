# nida-doctor (delta)

## ADDED Requirements

### Requirement: Периодический запуск диагностики

`nida-doctor-scheduled` MUST запускать `nida-doctor --json` по прежнему
расписанию и атомарно записывать `/var/lib/nida/doctor-last.json` с
правами `0644` и полями `checked_at`, `host`, `status`, `exit_code`,
`checks`.

#### Scenario: Диагностика нашла FAIL

- **WHEN** `nida-doctor --json` вернул отчёт с `FAIL` и код 1
- **THEN** в файле `status` равен `FAIL` и `exit_code` равен 1
- **AND** `nida-doctor-scheduled` завершается с кодом 0

#### Scenario: Параллельный запуск

- **WHEN** блокировку `doctor-scheduled.lock` держит другой прогон
- **THEN** новый запуск завершается с кодом 0 без вызова doctor

### Requirement: Уведомления только при переходе

`nida-doctor-scheduled` MUST сообщать в журнал только о новом `FAIL` или
`WARN` проверки и о её возврате в `OK`.

#### Scenario: Повторный FAIL

- **WHEN** проверка была `FAIL` в прошлом отчёте и осталась `FAIL`
- **THEN** в журнал ничего не пишется

#### Scenario: Восстановление

- **WHEN** проверка перешла из `WARN` в `OK`
- **THEN** в журнал один раз пишется `RECOVERED <check> (was WARN)`

### Requirement: Сбой doctor или записи

При невалидном выводе, падении или таймауте doctor
`nida-doctor-scheduled` MUST сохранить `host` и `checks` прошлого отчёта
и добавить поле `error`. При ошибке записи прошлый файл MUST остаться
без изменений.

#### Scenario: Таймаут

- **WHEN** doctor работает дольше `NIDA_DOCTOR_TIMEOUT` (по умолчанию 180 с)
- **THEN** doctor и его дочерние процессы завершаются
- **AND** `exit_code` в отчёте равен 124

#### Scenario: Прерывание обёртки сигналом

- **WHEN** `nida-doctor-scheduled` получил `SIGTERM` во время диагностики
- **THEN** doctor и его дочерние процессы завершаются
- **AND** прошлый отчёт цел, журнал не пишется, обёртка завершается сигналом `SIGTERM`

#### Scenario: Обрыв записи

- **WHEN** запись нового отчёта прервалась ошибкой
- **THEN** прошлый отчёт цел, временный файл удалён, код возврата равен 1

### Requirement: Поставка nida-doctor-scheduled

Сборка Debian MUST собрать бинарник `nida-doctor-scheduled` и
остановиться, если его нет.

#### Scenario: Проверка на устройстве

- **WHEN** тест-агент работает на Debian
- **THEN** проверка `nida-doctor-scheduled-rust` подтверждает, что бинарник пишет отчёт
