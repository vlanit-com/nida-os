## 1. Inventory (#121)

- [x] 1.1 `scripts/compliance/` читает Debian dpkg, Alpine apk, Cargo.lock, fonts, boot, MikoPBX docker-save, OTA tar; пишет JSON/TSV/SPDX.
- [x] 1.2 `make compliance-inventory` принимает ISO или rootfs.
- [x] 1.3 Unit: добавление пакета и смена digest ловятся.
- [x] 1.4 Прогнать инвентаризацию Debian/Alpine ISO 1.4.13 без пересборки.

## 2. Policy and sources (#122)

- [x] 2.1 `compliance/policy.yaml` и генерация `decisions.yaml`.
- [x] 2.2 `make compliance-check` блокирует unknown, mismatch, expired exception.
- [x] 2.3 `make compliance-bundle` собирает notices и индекс исходников; кэш по hash.
- [x] 2.4 slim копирует Debian copyright в `/usr/share/licenses/nida/`.
- [x] 2.5 `debian_kit.py` и `sources.py`: черновик Debian kit и URL соответствующих исходников без скачивания tarball.
- [x] 2.6 `restore_copyrights.py`: copyright для slim ISO с sources.debian.org / snapshot .deb.

## 3. CI gate (#123)

- [x] 3.1 Makefile: inventory/check/bundle/verify.
- [x] 3.2 build-iso и build-iso-alpine пишут отчёт; при `enforce: report` BLOCK не останавливает публикацию. На новый тег: Debian/Alpine kit и `sources-urls.json`.
- [x] 3.3 pr-check: быстрый pin/lock/license scan без ISO.
- [x] 3.4 Негативные unit: unknown, missing copyright path, digest mismatch.

## 4. Incremental, audit, restore (#124–#126)

- [x] 4.1 Diff двух inventory JSON.
- [x] 4.2 Workflow `compliance-audit.yml`: weekly + dispatch, проверка URL комплектов.
- [x] 4.3 Матрица опубликованных релизов; 1.4.13 без перезаписи ассетов.
- [x] 4.4 Weekly audit обходит все опубликованные релизы; Alpine/исторические дыры — gap, не crash.
- [x] 4.5 Исторические ISO 1.4.12 скачаны, sha256 совпал, инвентарь и черновики kit локально; ассеты GitHub не переписывались.

## 5. Docs

- [x] 5.1 `docs/specs/license-compliance.md`, architecture, release-ci.
