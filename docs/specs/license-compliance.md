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
| Распаковка live | `unsquashfs -no-xattrs -excludes ... dev`: без root и без каталога `/dev`; остальные ошибки распаковки останавливают шаг | `inventory.py` (`_extract_squash`) | unit `test-compliance-inventory.sh` |
| Политика | unknown = BLOCK в отчёте; `enforce: report` пока не стопит релиз | `compliance/policy.yaml` | `make compliance-check` |
| Slim | copyright → `/usr/share/licenses/nida/debian/` | `scripts/slim-rootfs.sh` | `tests/unit/test-slim-rootfs.sh` |
| Отчёт CI | inventory + verify до публикации ISO и OTA; BLOCK пишется в `check.json`; на новый тег кладутся SBOM, notices, diff, `sources-urls.json` и kit (`licences.tar.gz`); Alpine и Debian kit собираются локально в workflow | `build-iso.yml`, `build-iso-alpine.yml`, `build-update-package.sh` | workflow на теге |
| PR | pin/lock/slim scan, карта crate-лицензий, `duration_ms` | `pr-check.yml` | `pr_scan.py` |
| Diff релиза | `inventory.diff.json` + `inventory.diff.txt`; CI качает inventory предыдущего релиза | `diff.py`; upload на новый тег | unit `test-compliance-diff.sh`, `test-compliance-check.sh` |
| Кэш bundle | ключ: inventory+policy+decisions; не reuse при expired | `bundle.py` | unit `test-compliance-check.sh` |
| Alpine kit | черновик комплекта: PACKAGES.tsv (колонка text), тексты с ISO или SPDX для L:, OFL из `compliance/fonts/`, APKBUILD на pin aports; T2 не заполняется | `scripts/compliance/alpine_kit.py` | `make compliance-alpine-kit`; unit `test-compliance-alpine-kit.sh` |
| Debian kit | черновик комплекта: PACKAGES.tsv, copyright из ISO (`--iso`, golden и live) или каталога, nida LICENSE, RUST.tsv, OFL из `compliance/fonts/`; T2 не заполняется | `scripts/compliance/debian_kit.py` | `make compliance-debian-kit ISO=...`; unit `test-compliance-debian-kit.sh` |
| Restore copyright | для slim ISO без `/usr/share/doc`: copyright с sources.debian.org, иначе из `.deb` на snapshot.debian.org | `scripts/compliance/restore_copyrights.py` | `make compliance-restore-copyrights FETCH=1`; unit `test-compliance-restore-copyrights.sh` |
| Индекс исходников | URL snapshot.debian.org / aports commit / crates.io; tarball не качается | `scripts/compliance/sources.py` | `make compliance-sources`; unit `test-compliance-sources.sh` |
| Аудит | weekly URL по всем опубликованным релизам (текущий — самый новый опубликованный, пустой список валит job), матрица, план issue fingerprint, cron health; пропуски Alpine/исторических комплектов пишутся как gap и не валят weekly job; ошибка API `nida-os` валит job; отчёты сохраняются и при падении (`if: always()`) | `compliance-audit.yml` | `make compliance-audit` |
| Fallback API исходников | при ошибке API `nida-os-sources` для каждого релиза с Debian ISO проверяются прямые URL `.../nida-os-sources/releases/download/<tag>/Nida-OS-<ver>-source.tar` и `.sha256`: доступный файл считается опубликованным, 404 идёт по обычным правилам gap, любой другой ответ или сбой сети валит job; в `note` пишется `sources-api-fallback` | `audit.py` (`load_sources`), `restore.py` | unit `test-compliance-audit.sh` |
| Issues | dry-run; `--apply --store` только локальный файл | `issues.py` | unit fingerprint lifecycle |
| Матрица | ISO/OTA digest, coverage, local ISO evidence; при ошибке API исходников тот же fallback, что в аудите (`sources_digest` тогда пустой); если probe не дал ответа, матрица не пишется и план issue не строится | `restore.py` | `build/compliance-restore-matrix.json` |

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
- Черновик Debian kit 1.4.13 собран локально из уже выложенного
  комплекта copyright: 382/382 пакета с текстом. На опубликованный
  релиз не кладётся.
- MikoPBX 2026.12.32: та же дыра T2, что у 2026.11.1. Нет dpkg/apk,
  нет `.desc`, PSF только у python. php 8.4.28 → 8.4.29. Лицензии
  T2 из каталога t2linux.com не подставляются.
- Релизы до 1.4.13: комплектов лицензий/исходников нет.
- Исторические ISO, которых нет локально, в матрице получают блокер
  `historical-*-iso-not-local`. ISO не публикуются поверх неизменяемого
  релиза. Локальный restore 1.4.12: sha256 Debian
  `dd6e0b30…e235ad`, Alpine `2541c587…888eea`. Slim Debian 1.4.12 уже
  снял copyright: 712 строк dpkg без лицензии. После
  `restore_copyrights.py` тексты есть у 379/380 пакетов; нет файла у
  метапакета `linux-image-amd64`. У 60 пакетов copyright без поля
  `License:` — лицензия не выводится из прозы, в отчёте BLOCK.
  Alpine 1.4.12: у apk есть `L:`, BLOCK только T2/pjproject/mikopbx-os
  (214). Черновики kit 1.4.12 на GitHub не выкладываются.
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

- Распаковка через `sudo` в CI: остаются файлы root, нужно менять владельца.
- Syft как обязательный сканер: свой SPDX из фактических БД пакетов.
- Пересборка 1.4.13 ради copyright в старом ISO.
- Подставить GPL MikoPBX Core на всю ОС T2.
- Считать исходники отсутствующими при сбое API `nida-os-sources`: ложные gap и план issue.
- Валить weekly job при любом сбое API `nida-os-sources`, хотя файлы доступны по прямым URL.

## Проверка

```bash
make unit
make compliance-inventory ISO=/path/Nida-OS-1.4.13-amd64.iso
make compliance-check INVENTORY=build/compliance/inventory.json
```
