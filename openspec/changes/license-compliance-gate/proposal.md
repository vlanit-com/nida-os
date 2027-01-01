## Why

Релиз 1.4.13 раздаёт Debian ISO, Alpine ISO и контейнер MikoPBX без
обязательной проверки состава, лицензий и точных исходников. Ручной
комплект Debian появился после публикации. Следующий релиз снимает
состав и пишет отчёт. Блокировку публикации включают отдельно, после
созвона с MikoPBX (`enforce: block`).

Источник правды на время реализации — этот change. As-built после
archive — `docs/specs/license-compliance.md`. Wiki не дублирует
требования. Инженерный контур не является юридическим заключением.

## What Changes

- Инвентаризация фактического состава Debian/Alpine ISO, live/golden,
  boot, контейнера MikoPBX и OTA: JSON/TSV и SPDX JSON.
- Политика лицензий и решения по компонентам; неизвестная лицензия
  попадает в отчёт как BLOCK. Публикацию пока не останавливает.
- Офлайн-комплект лицензий; Debian slim сохраняет copyright до удаления
  `/usr/share/doc`.
- CI: inventory/check/bundle до публикации ISO; быстрый pr-check без
  сборки ISO; еженедельный аудит опубликованных комплектов.
- Diff состава между релизами и матрица исторических релизов.
- Опубликованный ISO 1.4.13 не пересобирается и не переписывается.

## Capabilities

### New Capabilities

- `license-compliance`: инвентаризация распространяемых артефактов,
  политика лицензий, комплект исходников, релизный гейт, аудит и
  восстановление исторических комплектов.

### Modified Capabilities

- `iso-size-slim`: Debian slim сохраняет copyright пакетов в
  `/usr/share/licenses/nida/` до удаления `/usr/share/doc`.

## Impact

- `scripts/compliance/*`, `compliance/policy.yaml`, `compliance/decisions.yaml`
- `scripts/slim-rootfs.sh`, Makefile, `.github/workflows/*`
- `docs/specs/license-compliance.md`, `docs/architecture.md`,
  `docs/agent/release-ci.md`

## Non-goals

- Юридическое заключение.
- Пересборка или замена опубликованных ISO 1.4.13.
- Объявление SBOM доказательством выполнения всех обязательств.
- Автозамена лицензий, исходников или бинарников по результатам аудита.
