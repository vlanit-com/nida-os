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
| Часы до туннеля | сервер времени или заголовок `Date` портала по HTTPS; сервер времени молчит 20 с, а портал говорит «неверно»: время берётся у портала; ждёт до 40 с и туннель не закрывает | `nida-clock`, `ExecStartPre` в `10-nida.conf` (Debian) | unit `test-clock-before-tunnel.sh` |
| Токен | после `connected`, в TPM | `box_token.sealed`, не в `state.json` | тест seal |
| Служба | старт если `wanted` и нет `state.json`; повтор после сбоя | `nida-onboard-connect.service` (`connect --loop`, `Restart=on-failure`); Alpine `supervise-daemon` + wrapper `nida-onboard-connect-run` (после exit 0 остаётся живым, при ненулевом коде выходит для respawn; SIGTERM/INT передаёт дочернему connect, сирот нет) | тест-агент `onboard-client`; unit `test-onboard-install.sh`, `test-alpine-connect-service.sh` |
| После ребута | конфиг WG на tmpfs пишется снова, туннель стартует | `restore_connect_wg` | cargo `after_a_restart_the_tunnel_is_started` |
| QR | рядом с кодом, если есть `qrencode`; на `/dev/tty1` полными блоками и только при помещении в экран (`stty size`) | пакет `qrencode` / `libqrencode-tools` | cargo `the_qr_needs_no_half_blocks_of_the_font`; unit: пакет в golden scripts |
| Опрос day-2 без туннеля | по `http://` не идёт, если интерфейс `wg-box` отсутствует, не в `IFF_UP` или его флаги не читаются; после 401 следующий запрос через `poll_interval_seconds` | `would_leave_the_tunnel`, `delay_after` в `nida-onboard` | cargo `no_plain_request_without_the_tunnel`, `a_refused_token_waits_the_steady_interval` |
| Ключи day-2 | публичный ключ портала в образе, привязка необязательна | `/usr/share/nida/portal-signing-keys.json` из `config/portal-signing-keys.json` | ключ есть — подпись проверяется; ключа нет — документ принимается по токену ящика; битый файл ключей — документ отклоняется |
| Жёсткая привязка | выключить необязательный режим | `/etc/nida/onboard/portal-key-required` или `NIDA_PORTAL_KEY_REQUIRED=1` | без ключа day-2 отклоняет документ |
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
