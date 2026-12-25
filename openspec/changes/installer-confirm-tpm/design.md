# Design: installer-confirm-tpm

## Context

Зонд TPM уже есть: `hardware.sh` / `nida-probe hardware`
(`tpm_present`, `tpm_usable`, `tpm_reason`). Экран оборудования
показывает статус. Confirm в GUI, TUI и dialog сводку без TPM.
Каталоги i18n уже локализуют hardware-строки. See proposal.md.

## Goals / Non-Goals

**Goals:**
- Одна строка TPM на confirm, те же поля зонда, оба языка.
- Dialog/bash: helper поверх существующего `collect_tpm_info`.

**Non-Goals:**
- Второй детектор TPM.
- Правка экрана оборудования, кроме общих catalog keys если не нужно.

## Decisions

1. Ключ `cfm.tpm`: `TPM 2.0: {tpm}`. `{tpm}` — короткий статус из
   `cfm.tpm_ok` / `cfm.tpm_no` / `cfm.tpm_none`, тон как у
   `hw.tpm.line_*`.
   *Альтернатива:* вставить целиком `hw.tpm.line_*` — получится
   двойной префикс «TPM 2.0».

2. Три состояния как `tpm_status_line`: usable → готов; present и
   не usable → нельзя (причина); иначе → нет.
   GUI confirm вызывает `nida-probe hardware` снова. Dialog на
   confirm снова зовёт `collect_tpm_info`.
   *Альтернатива:* кэш с экрана оборудования — лишнее состояние.

3. Причина на GUI проходит через уже существующий `tpm_reason_text`.

## Risks / Trade-offs

- [Зонд на confirm чуть дольше] → тот же `nida-probe hardware`, без
  нового кода детекции.
- [Скрин 08-confirm устареет] → пересъём `scripts/shot-gui-html.sh`.

## Verify

- `bash tests/unit/test-installer-lang.sh`: confirm HTML en/ru и
  dialog helper содержат TPM.
- HTML-скрин confirm. ISO не в этой сессии.
