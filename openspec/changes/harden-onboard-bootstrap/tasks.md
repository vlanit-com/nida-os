## 1. OpenSpec

- [x] 1.1 proposal, design, delta specs, tasks

## 2. Client contract

- [x] 2.1 Pack и bootstrap-status на origin enrol, не на tunnel `agent_url`
- [x] 2.2 Генерация ключа WG на коробке; enrol шлёт `wg_pubkey`; pack с PrivateKey отвергается
- [x] 2.3 Day-2 без валидной подписи не применяется
- [x] 2.4 Неизвестные поля pack v1 — ошибка; unit из pack не исполняются
- [x] 2.5 На Nida OS не enable/start `vlanit-agent.service`
- [x] 2.6 Ready только при ненулевом handshake hub

## 3. Tests

- [x] 3.1 cargo test: pack URL = origin enrol, retry сохраняет token
- [x] 3.2 cargo test: enrol body содержит `wg_pubkey`, pack с PrivateKey отказ
- [x] 3.3 cargo test: unsigned day-2 и плохая подпись не пишут состояние
- [x] 3.4 cargo test: лишнее поле pack и чужой unit
- [x] 3.5 cargo test: handshake 0 не ready, ненулевой — ready
- [x] 3.6 `scripts/build-onboard.sh` гоняет весь `cargo test`

## 4. Hold and docs

- [x] 4.1 `docs/onboard.md`: production enrol-код 1.4.9 не выдавать до снятия #3052
- [ ] 4.2 Согласовать выкат с портальным change `remediate-onboard-pack-review`
  Device-side hold: production enrol-коды Nida OS 1.4.9 не выдавать, пока
  портальный change не принят. Портал в этом checkout не правится.

## 5. Field #75

- [x] 5.1 Ready boot не качает pack; портал down не валит bootstrap
- [x] 5.2 Day-2 loop ждёт ready без рестарта каждые 10 с
- [x] 5.3 `applied` только после применения в PBX; запись файла не apply
- [x] 5.4 cargo test на три сценария #75
