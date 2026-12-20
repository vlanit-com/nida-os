## Context

`flow.rs` качает pack с `state.agent_url`, который портал отдаёт как
`PORTAL_AGENT_URL` внутри туннеля. `contracts.rs` игнорирует лишние поля.
`day2.rs` проверяет подпись только если `sig` есть. `bootstrap.rs`
передаёт `units_enable` в systemctl и считает self-check успешным по
коду выхода `wg show … latest-handshakes`. Enrol пока не шлёт
`wg_pubkey`. См. proposal.md.

Портал чинится в `remediate-onboard-pack-review`. Клиент и портал
выкатываются вместе: иначе pack без PrivateKey или enrol без pubkey
ломают лабу.

## Goals / Non-Goals

**Goals:** закрыть клиентские дыры ревью и покрыть их `cargo test`.

**Non-Goals:** TPM seal; Alpine onboard; production enrol.

## Decisions

1. Origin pack = origin enrol.
   База для pack и bootstrap-status — URL портала, которым ходили на
   enrol (`portal-url`), не `agent_url`. `agent_url` сохраняется для
   day-2 после туннеля.
   *Альтернатива:* портал кладёт публичный pack URL в enrol — тоже
   приемлемо, если origin совпадает с enrol; клиент всё равно не ходит
   на tunnel URL за pack.

2. Ключ WG на коробке.
   Пара создаётся до POST enrol, приватный ключ в состоянии с режимом
   0600 до change seal. В запрос добавляется `wg_pubkey`. Конфиг
   интерфейса собирается локально. Строка `PrivateKey` в pack — отказ.

3. Day-2 всегда verify.
   Нет `sig`/`key_id` или пустой pin — не применять. Текущий тест
   «подпись только если есть» меняется.

4. Закрытый pack.
   Неизвестные ключи на объектах pack schema v1 — ошибка разбора.
   `units_enable` и `enable_unit` не исполняются. Фиксированный набор:
   `wg-quick@wg-box`, `nida-onboard-bootstrap.service`,
   `nida-onboard-day2.service` — только если unit есть на образе.

5. Handshake.
   Разбор `wg show <iface> latest-handshakes`: timestamp peer hub ≠ 0.
   Возраст handshake в этом change не ограничивается.

6. Hold.
   `docs/onboard.md`: не выдавать production-код 1.4.9 до снятия #3052.

7. Повторный boot (#75).
   После ready pack кэшируется в `bootstrap-pack.json` (без PrivateKey).
   Последующие `bootstrap` поднимают WG из кэша и не ходят на портал.
   Handshake на этом пути не требуется: хаб может быть недоступен.
   *Альтернатива:* каждый boot снова качать pack — отвергнута, портал
   down валит oneshot и делает систему degraded.

8. Day-2 до ready.
   `day2 --loop` ждёт phase `bootstrap_ready`, перечитывая state.
   Выход с ошибкой оставлен только для oneshot CLI.

9. Applied.
   Пока нет применения в PBX, FileDay2Applier не возвращает успех.
   Портал не получает `applied` из одной записи `desired-state.json`.

## Risks / Trade-offs

- [Портал ещё отдаёт PrivateKey] → клиент отвергает такой pack; лаба
  ждёт портальный change.
- [Старый клиент без wg_pubkey] → после портального отказа enrol;
  держать hold.

## Migration Plan

Сначала оба change на lab/staging. Production hold снимается отдельно.
Откат клиента — предыдущий бинарь только вместе с порталом, который ещё
принимает старый контракт. После BREAKING отката на смешанную пару нет.

## Verify

- `scripts/build-onboard.sh` с `cargo test`.
- Новые тесты в модулях crate, без сети продакшена.
- ISO не обязателен для логики клиента; образ нужен, когда бинарь
  кладётся в golden — отдельная сессия.
