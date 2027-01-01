# Спека: лицензионное соответствие (as-built каркас)

Статус: **каркас в ветке `feat/license-compliance`**. Юридическое
заключение этим документом не является. Владелец правовых решений:
VLANIT FOR INFORMATION TECHNOLOGY (Nida), `support@nida.ae`.

## Корень

Релиз раздаёт Debian ISO, Alpine ISO и контейнер MikoPBX. Slim Debian
снимал `/usr/share/doc` вместе с copyright. Alpine комплекта лицензий
нет. У образа MikoPBX 2026.11.1 база T2/Linux без dpkg/apk; в
`offload/package-manifest.tsv` пакеты T2 и bundled без колонки лицензии.
В образе нет `/var/adm/packages`. Репозиторий сборки MikoPBX `t2_linux5`
с `.desc` публично не открыт. Текущий каталог t2linux.com нельзя брать
как доказательство: у большинства пакетов другая версия.

## Решение

| Что | Значение | Файл | Проверка |
|---|---|---|---|
| Инвентарь | dpkg / apk / docker-save / Cargo.lock / boot; live и golden отдельно | `scripts/compliance/inventory.py` | `make compliance-inventory ISO=...` |
| Политика | unknown = BLOCK в отчёте; `enforce: report` пока не стопит релиз | `compliance/policy.yaml` | `make compliance-check` |
| Slim | copyright → `/usr/share/licenses/nida/debian/` | `scripts/slim-rootfs.sh` | `tests/unit/test-slim-rootfs.sh` |
| Отчёт CI | inventory + verify до публикации ISO и OTA; BLOCK пишется в `check.json`; на новый тег кладутся SBOM, notices, diff; Alpine ещё kit | `build-iso.yml`, `build-iso-alpine.yml`, `build-update-package.sh` | workflow на теге |
| PR | pin/lock/slim scan, карта crate-лицензий, `duration_ms` | `pr-check.yml` | `pr_scan.py` |
| Diff релиза | `inventory.diff.json` + `inventory.diff.txt` | `diff.py`; upload на новый тег | unit `test-compliance-diff.sh` |
| Кэш bundle | ключ: inventory+policy+decisions; не reuse при expired | `bundle.py` | unit `test-compliance-check.sh` |
| Alpine kit | черновик комплекта: PACKAGES.tsv (колонка text), тексты с ISO или SPDX для L:, APKBUILD на pin aports; T2 не заполняется | `scripts/compliance/alpine_kit.py` | `make compliance-alpine-kit`; unit `test-compliance-alpine-kit.sh` |
| Аудит | weekly URL, матрица, план issue fingerprint, cron health | `compliance-audit.yml` | `make compliance-audit` |
| Issues | dry-run; `--apply --store` только локальный файл | `issues.py` | unit fingerprint lifecycle |
| Матрица | ISO/OTA digest, coverage, local ISO evidence | `restore.py` | `build/compliance-restore-matrix.json` |

Опубликованный ISO 1.4.13 не пересобирается. Для его инвентаря Debian
лицензии берутся из уже выложенного `PACKAGES.tsv` (`--license-map`),
потому что copyright в образе уже сняты.

## Baseline 1.4.13 (локальные ISO, sha256 совпали)

- Debian/Alpine: BLOCK на пакетах T2, `bundled` pjproject и `mikopbx-os`.
  Лицензии T2 из текущего каталога t2linux.com не подставляются.
- Composer-пакеты MikoPBX (41) взяты из `vendor/composer/installed.json`.
- Лицензия контейнера читается из `usr/www/composer.json`
  (`GPL-3.0-or-later`). На `mikopbx-os` она не копируется.
- Комплект лицензий и исходников есть только у Debian 1.4.13.
  Черновик Alpine 1.4.13 не опубликован: на ISO нет `/usr/share/doc`
  и `/usr/share/licenses`; тексты PSF/MIT есть только у python3 и
  py3-yaml. T2 по-прежнему без лицензий.
- Релизы до 1.4.13: комплектов лицензий/исходников нет.
- Исторические ISO, которых нет локально под `/home/marvel/projects`,
  в матрице получают блокер `historical-*-iso-not-local`. ISO не
  скачиваются и не публикуются поверх неизменяемого релиза.
- У релизов GitHub сейчас нет ассетов `nida-update-*`: OTA в матрице
  `absent`, digest пустой.
- Публичного `t2_linux5` нет. GitLab `mikoiot.com/mikopbx/t2_linux5`
  требует вход. Исходники Core 2026.11.1 не содержат `.desc`.
- В образе есть PSF LICENSE только у `python`. Остальные T2 без лицензии.

Отчёт следующего релиза останется BLOCK, пока у пакетов T2 нет
лицензий и доказательств. Пока `enforce: report`, этот BLOCK не
останавливает публикацию. Черновик Alpine-комплекта на релиз 1.4.13
не публикуется.

## Отклонённые

- Syft как обязательный сканер: свой SPDX из фактических БД пакетов.
- Пересборка 1.4.13 ради copyright в старом ISO.
- Подставить GPL MikoPBX Core на всю ОС T2.

## Проверка

```bash
make unit
make compliance-inventory ISO=/path/Nida-OS-1.4.13-amd64.iso
make compliance-check INVENTORY=build/compliance/inventory.json
```
