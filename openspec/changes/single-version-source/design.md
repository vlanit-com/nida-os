## Решения

- Тег берётся из `mikopbx.image`. Ключи `mikopbx.tag`, `mikopbx.local_name`
  и `output.iso_name` удалены, их значения вычисляет `scripts/versions-common.sh`.
- `config/release-manifest.yaml` удалён: его читала только сборка.
  `scripts/40-staging.sh` создаёт манифест с прежними полями.
- `quadlet/mikopbx.container` и `rootfs/etc-os-release` содержат
  подстановки `@MIKOPBX_IMAGE@` и `@NIDA_VERSION@`.
- Установщик выводит тег из `mikopbx.image` и проверяет поля манифеста в
  `verify_payload` до разметки диска.
- `nida-firstboot` читает `/etc/nida/mikopbx-image-pin`, который обновляет
  `nida-update`. Без пина doctor по-прежнему даёт SKIP ради старых устройств.
- `nida-ota-test` запоминает исходный образ рядом с файлом фазы.
- Аудит compliance считает текущим самый новый опубликованный релиз.

## Отклонённые варианты

- Генерировать манифест в git: лишний шаг при бампе, потребителей нет.
- Выводить `CURRENT_TAG` из `config/build.yaml`: между бампом и публикацией
  такой версии ещё нет среди релизов.
- Брать минимальную версию OTA-пакета из `config/build.yaml`: старые
  устройства перестали бы принимать пакеты, собранные без третьего аргумента.

## Проверка

Unit-тесты (`make unit`). Отдельно `make iso` и QEMU `install`, `ota`, `errors`.
