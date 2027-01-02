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

## Решение

| Что | Значение | Файл на устройстве / в сборке | Как проверяется |
|---|---|---|---|
| Образ при сборке | `mikopbx/mikopbx:2026.12.32-amd64` | `config/build.yaml` (`mikopbx.image`, `tag`, `local_name`, `digest`), `scripts/pull-mikopbx.sh` | `pull-mikopbx.sh` сверяет `RepoDigests` после `docker pull` |
| Digest | `sha256:99ba3c068e4d1a09af33a821a6a24feea72876cbc5ddb8d64a9246888c02e87d` | `config/build.yaml`, `config/release-manifest.yaml`, `scripts/pull-mikopbx.sh` | fail при несовпадении digest |
| Имя образа на устройстве | `localhost/nida/mikopbx:2026.12.32-amd64` | `quadlet/mikopbx.container` (`Image=`), `/etc/conf.d/mikopbx` (`IMAGE_REF`, Alpine), импорт в `deploy.sh` и `nida-firstboot.sh` | doctor/агент `mikopbx-image-version` |
| Пин на устройстве (Debian) | `localhost/nida/mikopbx:2026.12.32-amd64`, после OTA — новый образ | `/etc/nida/mikopbx-image-pin` | doctor `mikopbx-image-pin`: сравнивает с `Image=` в quadlet |
| Файл payload | `mikopbx-2026.12.32-amd64.tar.zst` (+ `.sha256`) | `/var/lib/nida/payload/`, `scripts/40-staging.sh`, `install-run.sh` | preflight sha256, QEMU install |
| Проверка OTA/возврата | `2026.12.32-amd64` | `rootfs/nida-ota-test.sh` | QEMU `ota` |
| Манифест ISO | `mikopbx.image`, `mikopbx.version` `2026.12.32`, `digest` | `config/release-manifest.yaml` | чтение манифеста установщиком |

Все места с тегом меняются одним коммитом — рассинхрон файла payload и
`Image=` в quadlet приводит к отказу импорта на установке.

### Проверка `mikopbx-image-pin` на Debian (issue #115)

Раньше проверка искала `build.yaml` в `/var/lib/nida/payload`, но установщик
его не копирует, и результат всегда был SKIP.

- Сборка golden (`scripts/10-golden-rootfs.sh`) записывает
  `mikopbx.local_name` из `config/build.yaml` в `/etc/nida/mikopbx-image-pin`.
- `nida-update` при смене `Image=` записывает туда же новый образ.
- Файл лежит в `/etc` на томе `@`, как и quadlet. `nida-rollback` возвращает
  оба файла вместе, `nida-backup` тоже сохраняет их в одном архиве.
- Совпадение — OK, расхождение или пустой `Image=` — FAIL. Если файла пина
  нет, проверка даёт SKIP. Ветка Alpine не менялась.

## Отклонённые варианты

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
3. ISO `make iso` + QEMU `install` (`-smp 2`): тест-агент `mikopbx-image-version`
   и `mikopbx-image-pin` PASS, контейнер на `2026.12.32`.
4. Полевая проверка звука AES-GCM первым (Linphone) — по критерию #95.
