# Tasks

## 1. OpenSpec

- [x] 1.1 proposal, design, delta spec, tasks; `openspec validate connect-edge-ask`

## 2. Client

- [x] 2.1 ask/poll/connected: контракт, проверка ответа, cargo test на FakeTransport
- [x] 2.2 команда `nida-onboard connect`: ключ, экран, туннель, TPM, старый enrol жив
- [x] 2.3 службы Debian и Alpine, firstboot, golden rootfs; connect только при `wanted` и без `state.json`
- [x] 2.4 секрет poll и токен connected в TPM; plaintext нет в каталоге состояния; cargo test

## 3. Docs

- [x] 3.1 `docs/onboard.md` и as-built спека нового порядка; старый enrol описан как запасной; секреты connect в TPM
- [x] 3.2 тест-агент: бинарь знает `connect`, служба есть на образе
- [x] 3.3 `nida-doctor`: проверки клиента, секретов TPM и `wg-box`; unit-тест lib

## 4. Verify

- [x] 4.1 `cargo test` в `onboard/` зелёный
- [x] 4.2 QEMU нового пути: код на serial, Connect, `wg-box`, doctor portal OK
