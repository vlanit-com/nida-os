## Purpose

Alpine-трек Nida OS ставит и запускает клиент портала `nida-onboard`
на musl и OpenRC, с тем же операторским путём, что Debian-трек.

## ADDED Requirements

### Requirement: Alpine image ships a musl onboard client

Alpine ISO MUST содержать клиент `nida-onboard`, собранный под musl
(static или Alpine-native). Образ MUST NOT класть Debian glibc-бинарь.
После установки файл MUST быть `/opt/nida/nida-onboard`, команда в PATH
MUST быть `/usr/local/sbin/nida-onboard`. Pin Alpine MUST остаться
`alpine:3.21`.

#### Scenario: Binary runs on installed Alpine guest
- **WHEN** оператор после установки Alpine выполняет `nida-onboard` или `/opt/nida/nida-onboard`
- **THEN** процесс стартует на musl-госте и не требует glibc

#### Scenario: PATH matches Debian
- **WHEN** установлена Alpine-система из ISO этого change
- **THEN** `/usr/local/sbin/nida-onboard` указывает на `/opt/nida/nida-onboard`

### Requirement: OpenRC runs bootstrap and day-2

Установленная Alpine-система MUST включать OpenRC-службы bootstrap и
day-2, эквивалентные Debian `nida-onboard-bootstrap.service` и
`nida-onboard-day2.service`. Службы MUST вызывать
`/opt/nida/nida-onboard`. Клиент на Alpine MUST управлять фиксированным
набором служб через OpenRC, не через `systemctl`. Имена unit из pack
MUST NOT исполняться.

#### Scenario: Services enabled after install
- **WHEN** Alpine-установка завершена и система загружена
- **THEN** службы bootstrap и day-2 включены в OpenRC и не требуют systemd

#### Scenario: Bootstrap after enrol uses OpenRC
- **WHEN** на Alpine после enrol клиент применяет pack
- **THEN** он поднимает туннель и onboard-службы командами OpenRC, без `systemctl`

### Requirement: TPM seal matches Debian when TPM is usable

На Alpine клиент MUST запечатывать box token и приватный ключ WG в
TPM 2.0 тем же правилом, что Debian, через `tpm2-tools` образа. Если
TPM нет или `usable=false`, клиент MUST NOT писать секреты открытым
текстом. Отсутствие TPM в QEMU MUST NOT считаться провалом проверки
«бинарь запускается».

#### Scenario: Seal on Alpine with usable TPM
- **WHEN** enrol на Alpine прошёл и TPM 2.0 пригоден
- **THEN** в каталоге состояния нет сырого box token

#### Scenario: QEMU without TPM still runs the binary
- **WHEN** QEMU-гость Alpine не показывает пригодный TPM
- **THEN** `/opt/nida/nida-onboard` всё равно запускается, а seal не откатывается к plaintext
