## 1. OpenSpec

- [x] 1.1 proposal, design, delta specs, tasks

## 2. Preconditions

- [x] 2.1 Не начинать код, пока не приняты `detect-tpm2-at-setup` и `harden-onboard-bootstrap`

## 3. Seal

- [x] 3.1 Trait TPM и реализация через `tpm2-tools`
- [x] 3.2 После enrol seal box token; `state.json` без сырого токена; legacy plaintext больше не источник
- [x] 3.3 Seal приватного ключа WG; tmpfs 0600 только для `wg-quick`
- [x] 3.4 `usable=false` или ошибка unseal: нет plaintext и нет вызова портала
- [ ] 3.5 Зафиксировать в docs политику reboot/PCR или явный отказ от PCR после проверки на лабе

## 4. Tests

- [x] 4.1 cargo test с mock TPM: после enrol в каталоге состояния нет строки token
- [x] 4.2 cargo test: unseal fail не читает диск и не зовёт transport
- [x] 4.3 cargo test: WG private на диске только как sealed blob
- [ ] 4.4 Лаба tpm0: reboot и day-2; swtpm в QEMU по желанию

## 5. Docs

- [x] 5.1 `docs/onboard.md`: что запечатано, поведение reboot, отказ unseal
