## Why

После успешного enrol box token лежит открытым текстом в
`/etc/nida/onboard/state.json` (и legacy `portal_box_token`). Копия диска
позволяет ходить на портал. Одноразовый enrol-код после авторизации уже
потрачен и не хранится. Секрет после авторизации — box token и, когда ключ
рождается на коробке, приватный ключ WireGuard.

Зависит от `detect-tpm2-at-setup` (пакеты и факт пригодности TPM) и от
`harden-onboard-bootstrap` (ключ WG на коробке). Задача #3053.

Источник правды — этот change. Wiki не дублирует требования.

## What Changes

- После enrol box token запечатывается в TPM 2.0 и снимается только для
  запросов `nida-onboard`.
- В `state.json` нет сырого токена.
- Тот же режим для приватного ключа WG, когда он хранится на коробке.
- Если TPM нет или unseal не удался, клиент не откатывается к записи
  токена открытым текстом.
- Тесты с поддельным TPM; после enrol в каталоге состояния нет строки
  токена.

## Capabilities

### New Capabilities

- `onboard-tpm-seal`: хранение секретов onboard в TPM 2.0 и отказ при
  невозможности unseal.

### Modified Capabilities

- нет

## Impact

- `onboard/src/state.rs` и вызовы, которым нужен токен
- `/etc/wireguard/` после генерации ключа на коробке
- unit-тесты crate; QEMU+swtpm по желанию, не блокер unit
- `docs/onboard.md`

## Non-goals

- Полный диск LUKS (#2900).
- Clevis / network-bound unlock.
- Хранение enrol-кода, публичных ключей подписи, пароля АТС.
- Запечатывание на машине без TPM 2.0 с запасным plaintext.
