## Why

Клиент Nida OS 1.4.9 и контракт pack ещё не закрывают ревью: pack качается
с адреса внутри туннеля до поднятия WG, day-2 принимает документ без
подписи, pack может включить любой unit, self-check считает handshake 0
успехом, приватный ключ WG приходит с портала. Пока это не исправлено,
production enrol тратит одноразовый код.

Источник правды на время реализации — этот change. Портальная сторона —
change `remediate-onboard-pack-review` в репозитории портала. Wiki не
дублирует требования.

## What Changes

- После enrol клиент качает pack и шлёт bootstrap-status на тот же
  публичный HTTPS origin, что и enrol. **BREAKING** для клиента, который
  ходит за pack только на `agent_url` внутри туннеля.
- Коробка сама генерирует ключ WireGuard и шлёт на enrol только
  `wg_pubkey`. Pack больше не источник приватного ключа.
- Day-2 документ без `sig` или `key_id`, с неизвестным ключом или плохой
  подписью не применяется.
- Неизвестные поля pack schema v1 отклоняются. Имена unit из pack не
  исполняются: включается только фиксированный набор на образе.
- На Nida OS не ищется `vlanit-agent.service`.
- Bootstrap-ready только после ненулевого handshake с hub.
- После первой успешной настройки boot не качает pack снова; при
  недоступном портале уже ready коробка не валит oneshot и не делает
  систему degraded.
- Day-2 loop ждёт bootstrap-ready в процессе, без рестарта каждые 10 с.
- `applied` уходит на портал только после реального применения в АТС;
  запись `desired-state.json` сама по себе не считается apply.
- Production enrol 1.4.9 остаётся на hold, пока эти правки и портальные
  не влиты (#3052).

Задачи: #3043 (клиент), #3047, #3048, #3049, #3050, #3051, #3052.

## Capabilities

### New Capabilities

- `onboard-bootstrap-hardening`: pack по публичному HTTPS, ключ WG на
  коробке, fail-closed day-2, allowlist pack и unit, ready после handshake.

### Modified Capabilities

- нет в `openspec/specs/` (поведение клиента ещё не заархивировано).

## Impact

- `onboard/src/` (`flow`, `bootstrap`, `contracts`, `day2`, `enrol`, `state`)
- unit-тесты crate и `scripts/build-onboard.sh` (`cargo test`)
- `docs/onboard.md` при смене операторского контракта
- Согласование с порталом: pack без `PrivateKey`, публичные
  `/agent/bootstrap-pack` и `/agent/bootstrap-status`

## Non-goals

- Запечатывание токена в TPM (`seal-onboard-secrets-tpm`).
- Alpine-клиент onboard (Debian-трек 1.4.9).
- Выдача production enrol-кодов.
- Смена правила доверия код+MAC.
