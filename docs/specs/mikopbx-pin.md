# Спека: пин образа MikoPBX (as-built)

Статус: **as-built**.

## Корень

На образе MikoPBX `2026.6.99` при вызове с AES-GCM первым в списке кодеков
звук не идёт (`Could not set SRTP policies`, issue #95): криптобиблиотека
образа собрана без AES-GCM, а Asterisk предложение принимает. В MikoPBX
`2026.11.1` исправлено (подтверждено в #95 на Nida OS 1.4.12 заменой образа).

С `2026.12.32` (30.12.2026) пин поднят ещё раз: исправлен обрыв связи при
перехвате вызова из голосового меню, обновлён PHP до 8.4.29, ужесточены
проверки прав ключей API.

Тег MikoPBX был записан вручную в 16 файлах, версия Nida OS тоже
повторялась. Рассинхрон файла payload и `Image=` в quadlet ломает импорт
образа при установке (issue #136).

## Решение

Версия Nida OS, тег и digest MikoPBX задаются только в `config/build.yaml`
(`distro.version`, `mikopbx.image`, `mikopbx.digest`). Скрипты сборки читают
их через `scripts/versions-common.sh` и вычисляют производные значения.
Отсутствующее или неверное значение останавливает сборку.

| Что | Значение | Файл на устройстве / в сборке | Как проверяется |
|---|---|---|---|
| Образ и digest при сборке | `mikopbx.image`, `mikopbx.digest` | `config/build.yaml`, `scripts/pull-mikopbx.sh` | `pull-mikopbx.sh` сверяет `RepoDigests` после `docker pull` |
| Файл payload | `mikopbx-<tag>.tar.zst` (+ `.sha256`) | `scripts/build.sh`, `scripts/40-staging.sh`, `/var/lib/nida/payload/` | preflight sha256, QEMU install |
| Манифест ISO | `distro.version`, `mikopbx.image`, `mikopbx.version`, `mikopbx.digest` | `payload/release-manifest.yaml` на ISO, создаёт `scripts/40-staging.sh` | `tests/unit/test-single-version.sh` |
| Имя ISO | `Nida-OS-<version>-<arch>.iso` | `scripts/50-iso.sh` | CI `build-iso` |
| Версия ОС на устройстве | `distro.version` вместо `@NIDA_VERSION@` | `/etc/os-release`, `/usr/lib/os-release`, `/etc/motd` | тест-агент `build-versions-rendered` |
| Имя образа на устройстве | `localhost/nida/mikopbx:<tag>` вместо `@MIKOPBX_IMAGE@` | `/etc/containers/systemd/mikopbx.container` (`Image=`), `/etc/conf.d/mikopbx` (`IMAGE_REF`, Alpine) | тест-агент `mikopbx-image-version`, `mikopbx-image-pin` |
| Пин на устройстве (Debian) | `localhost/nida/mikopbx:<tag>`, после OTA — новый образ | `/etc/nida/mikopbx-image-pin` | doctor `mikopbx-image-pin`: сравнивает с `Image=` в quadlet |
| Импорт в установщике | тег из `mikopbx.image` манифеста | `installer/lib/common.sh`, `install-run.sh`, `deploy.sh` | `verify_payload` до разметки диска |
| Первая загрузка | образ из файла пина | `/opt/nida/nida-firstboot.sh` | без пина служба завершается с ошибкой |
| Проверка OTA/возврата | образ, записанный до обновления | `/.snapshots/.nida-ota-orig`, `rootfs/nida-ota-test.sh` | QEMU `ota` |

`scripts/40-staging.sh` останавливается, если golden собран с другим пином
(`mikopbx_pin` в `build/facts.json`). Установщик без нужных полей манифеста
прерывает работу до разметки диска.

Формат пакета OTA и поведение `nida-update` не менялись. Устройства старых
релизов обновляются прежним `nida-update`.

### Проверка `mikopbx-image-pin` на Debian (issue #115)

Раньше проверка искала `build.yaml` в `/var/lib/nida/payload`, но установщик
его не копирует, и результат всегда был SKIP.

- Сборка golden (`scripts/10-golden-rootfs.sh`) записывает
  образ, вычисленный из `mikopbx.image` (`config/build.yaml`), в `/etc/nida/mikopbx-image-pin`.
- `nida-update` при смене `Image=` записывает туда же новый образ.
- Файл лежит в `/etc` на томе `@`, как и quadlet. `nida-rollback` возвращает
  оба файла вместе, `nida-backup` тоже сохраняет их в одном архиве.
- Совпадение — OK, расхождение или пустой `Image=` — FAIL. Если файла пина
  нет, doctor даёт SKIP (устройства до #115), а тест-агент на свежей
  установке считает это ошибкой. На Alpine проверяется наличие образа
  `nida/mikopbx`.

## Отклонённые варианты

- Оставить `config/release-manifest.yaml` в git: его читала только сборка,
  а копию пришлось бы перегенерировать при каждом бампе.
- Отдельные ключи `mikopbx.tag`, `mikopbx.local_name`, `output.iso_name`:
  дублируют значения, которые выводятся из тега и версии.
- Копировать `build.yaml` на устройство: после OTA пин в нём устаревает,
  а править пришлось бы ещё и установщик.
- Брать пин из имени файла payload: после OTA он тоже устаревает.
- `latest` вместо точного тега: невоспроизводимая сборка ISO.
- Оставить `2026.6.99` и править Asterisk SRTP вручную: в #95 уже показано,
  что проблема в сборке криптобиблиотеки образа и решена в `2026.11.1`.

## Проверка

1. `scripts/pull-mikopbx.sh` — digest совпадает, экспортирован payload и `.sha256`.
2. `bash scripts/run-unit.sh` — unit и проверки конфигов зелёные.
   `tests/unit/test-mikopbx-image-pin.sh` проверяет пин после установки,
   при расхождении, после `nida-update` и после отката.
   `tests/unit/test-single-version.sh` падает при новом захардкоженном теге
   и проверяет манифест, установщик и службы на выдуманных версиях.
3. ISO `make iso` + QEMU `install` (`-smp 2`): тест-агент `mikopbx-image-version`,
   `mikopbx-image-pin` и `build-versions-rendered` PASS. QEMU `ota` проходит.
4. Полевая проверка звука AES-GCM первым (Linphone) — по критерию #95.
