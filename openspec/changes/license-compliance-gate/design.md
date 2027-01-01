## Context

ISO собирается отдельно для Debian и Alpine. Slim Debian удаляет
`/usr/share/doc`. У Alpine лицензия есть в apk `L:`. MikoPBX 2026.11.1 —
T2/Linux без dpkg/apk; в слоях есть LICENSE vendor PHP. Ручной Debian
комплект 1.4.13 лежит на GitHub, Alpine комплекта нет.

## Goals / Non-Goals

**Goals:** воспроизводимая инвентаризация, BLOCK на неизвестном в
отчёте, офлайн copyright после slim, CI пишет отчёт, аудит ссылок.
Сейчас `enforce: report`.

**Non-Goals:** юридическое заключение; пересборка 1.4.13; Syft как
обязательный сканер.

## Decisions

- Один Python 3 stdlib-пакет `scripts/compliance/` плюс PyYAML, уже
  в pr-check. Парсеры dpkg/apk/docker-save без chroot.
- SPDX JSON пишется из инвентаря. Syft не добавляем: нет потребителя
  сверх своего SPDX.
- Решения `compliance/decisions.yaml` генерируются из инвентаря;
  неизвестное остаётся BLOCK в `check.json`.
- `policy.enforce: report` — CI и OTA пишут отчёт и не валят релиз.
  `enforce: block` включают после решения по лицензиям MikoPBX.
- Исходники Debian 1.4.13 сверяются с уже опубликованным
  `nida-os-sources`. Для Alpine фиксируем origin+aports commit.
  `sources.py` пишет URL snapshot/aports/crates.io и не качает
  многогигабайтные исходники. Debian kit собирается из copyright
  в образе после slim.
- Публикация ISO остаётся immutable; отчёт пишется до `gh release create`
  / upload.
- Владелец правовых решений в политике: VLANIT FOR INFORMATION TECHNOLOGY
  (Nida), `support@nida.ae`. Назначение владельца не является юридическим
  заключением.

Rejected: полный юридический allowlist «все GPL запрещены» — ISO сам
состоит из GPL-системы. Rejected: хранить copyright в `/usr/share/doc`
после slim — ломает #30 по весу сильнее, чем копия одних copyright.

## Risks / Trade-offs

- Копия copyright увеличит ISO. Guard размера проверяется на следующей
  сборке ISO, не на 1.4.13.
- У T2 нет пакетной БД: инвентарь MikoPBX опирается на LICENSE-файлы и
  digest образа, дыры помечаются BLOCK/review.

## Verify

- `make unit` (новые `tests/unit/test-compliance-*.sh`, slim).
- `openspec validate license-compliance-gate`.
- Инвентаризация локальных ISO 1.4.13 без пересборки.
- ISO/QEMU в этой сессии не гоняем.
