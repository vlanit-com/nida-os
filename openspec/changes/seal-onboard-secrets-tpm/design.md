## Context

`state.rs` пишет `box_token` в `state.json` с режимом 0600. Legacy
`/etc/nida/portal_box_token` ещё читается. TPM-пакетов и факта
пригодности пока нет — их даёт `detect-tpm2-at-setup`. Ключ WG на
коробке даёт `harden-onboard-bootstrap`. См. proposal.md.

## Goals / Non-Goals

**Goals:** token и WG private не лежат открытым текстом; нет fallback
в plaintext; тесты с mock TPM.

**Non-Goals:** LUKS; работа seal без TPM 2.0.

## Decisions

1. Порядок apply: detect, затем harden, затем seal.
   Seal без tools и без ключа на коробке не начинать.

2. Хранение.
   Запечатанные blob рядом с состоянием onboard, режим 0600.
   `state.json` без поля сырого токена. Unseal в память процесса на
   время запроса. Legacy plaintext path после успешного seal удаляется
   и больше не читается как источник токена.

3. WG private.
   Постоянно — sealed blob. Для `wg-quick` unseal во временный конфиг
   0600 (tmpfs `/run`), не в постоянный `/etc/wireguard` открытым текстом.

4. Политика.
   Первая версия: unseal переживает обычный reboot той же машины.
   Смена прошивки, очистка TPM или обновление, которое меняет выбранные
   PCR, даёт отказ unseal. Конкретный набор PCR фиксируется в
   `docs/onboard.md` при реализации; до кода набор — PCR, которые не
   меняются обычным reboot без смены firmware. Если PCR окажутся
   нестабильны на лабе, политика без PCR допустима только если docs это
   явно говорят: защита тогда от снятого диска, не от загрузки той же
   машины.

5. Fail closed.
   `usable=false` или ошибка unseal: не писать plaintext, не звать API.

6. Тесты.
   Trait TPM в crate, mock seal/unseal. Проверка: после enrol grep
   каталога не находит тестовый token. swtpm в QEMU — необязательно.

## Risks / Trade-offs

- [PCR 7/0 меняются обновлением] → описать recovery: повторный enrol,
  не запись токена на диск.
- [Потеря blob] → повторный enrol новым кодом; старый токен с диска
  недоступен.

## Migration Plan

Уже enrolled лаб-коробка с plaintext: при первом запуске нового клиента
seal, затем стереть plaintext. Если TPM непригоден — стереть plaintext
нельзя молча оставить рабочий клиент: портальные вызовы стоп, оператор
видит отказ. Production hold до seal, если политика релиза требует TPM.

## Verify

- `cargo test` mock TPM.
- На лабе с tpm0: enrol, reboot, day-2, grep state dir.
- ISO после появления бинаря в golden — отдельная сессия.
