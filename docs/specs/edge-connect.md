# Спека: Edge показывает код подключения (as-built)

Статус: **в работе**, nida-os #85. Портал: #3341 / #3342.

## Корень

Старый путь: портал выдаёт код и имя, устройство шлёт MAC. Новый путь:
Edge сам делает ключ, спрашивает портал, показывает код. Человек на
портале видит модель, серийный номер и код с экрана и жмёт «Подключить».
Код живёт 15 минут и срабатывает один раз.

## Решение

| Что | Значение | Файл на устройстве | Как проверяется |
|---|---|---|---|
| Команда | `nida-onboard connect` | `/opt/nida/nida-onboard` | `cargo test` в `onboard/` |
| Ключ WG | создаётся на Edge, на портал только public | TPM `wg_private.sealed` | тест ask без private |
| Вопрос | `request_id` на диске; секрет poll в TPM | `question.json` без секрета; `ask_secret.sealed` | тест: секрета нет в каталоге, poll с Bearer |
| Ответ connected | имя и туннель на диске; токен сразу в TPM | `connect-answer.json` без токена; `box_token.sealed` | тест seal |
| Код | 8 символов с портала, 15 минут | экран / stdout | тест waiting/expired |
| Туннель | `wg-box`, allowed_ips только хаб `/32` | `/etc/wireguard/wg-box.conf` → `/run/nida/wireguard/` | тест default route отказ |
| Токен | после `connected`, в TPM | `box_token.sealed`, не в `state.json` | тест seal |
| Служба | старт если `wanted` и нет `state.json` | `nida-onboard-connect.service` / OpenRC | тест-агент `onboard-client` |
| Doctor | клиент, секреты TPM, `wg-box` | `nida-doctor` группа `portal` | `onboard-client` `onboard-secrets` `onboard-tunnel` |
| Старый enrol | остаётся | та же команда `enrol` | прежние cargo-тесты |

Ответ `connected` проверяется до записи туннеля: адрес и маршруты —
IPv4 `/32` из `10.0.0.0/8`, без default route, без PrivateKey.

## Отклонённые варианты

- Отдельный Python `edge-connect` с флешки vlanit: другие пути, нет TPM Nida OS.
- Только ручной connect без службы: после установки код на экране не появится.
- Страница кода в офисной сети: не в этом срезе.

## Проверка

```bash
cd onboard && cargo test
bash tests/unit/test-doctor-lib.sh
# на устройстве:
sudo nida-doctor
```

QEMU: установщик `portal.skip: no`, TPM на установке и на первой
загрузке, код на serial, Connect на портале, `wg-box`, `nida-doctor`
группа portal.
