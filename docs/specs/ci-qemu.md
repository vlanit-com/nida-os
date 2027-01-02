# Спека: QEMU-проверка ISO в CI (as-built, #135)

## Корень

`build-iso` публиковал ISO сразу после сборки, а опубликованный тег менять
нельзя. Ошибки сборки и установки находили поздно, как с лимитом размера
Alpine ISO в 1.4.13 (#110).

## Решение

Только Debian. `build-iso-alpine.yml` не менялся.

| Что | Значение | Файл | Как проверяется |
|---|---|---|---|
| Ночной прогон | 01:23 UTC и вручную; `master`, `make iso`, guard размера, QEMU `install` | `.github/workflows/nightly-iso.yml` | `gh run list -w nightly-iso.yml` |
| Без публикации и ключа | `contents: read`, секретов нет, ISO не выгружается | там же | `tests/unit/test-ci-qemu-lint.sh` |
| Сообщение об ошибке | issue от `github-actions`; повтор пишет комментарий, зелёный прогон закрывает issue | job `report` | открытые issues |
| Гейт релиза | `install` и `ota` после compliance, до подписи и публикации; идёт и при ручном запуске | `.github/workflows/build-iso.yml` | `tests/unit/test-ci-qemu-lint.sh` |
| Стенд | `QEMU_ACCEL=kvm`, `QEMU_SMP=2`, `PERF_BASELINE_UPDATE=0` | `scripts/ci-qemu.sh` | там же |
| Логи | вывод сценария, serial-логи, скриншоты, метрики; артефакт на 14 дней, выгружается всегда (`always()`) | `build/qemu-logs/` | артефакты прогона |
| Таймауты | 45 мин на сценарий; у каждого шага свой лимит, сумма меньше лимита job (`build-iso` 260 мин, `nightly-iso` 150 мин), поэтому зависший шаг даёт failure и issue | скрипт и workflow | код 124 в логе; `tests/unit/test-ci-qemu-lint.sh` |
| Ошибки ota | счётчик ошибок гостя переживает reboot; хост валит сценарий при любой строке `NIDA_OTA: FAIL`; при ошибке `nida-update` в serial идут последние 20 строк вывода | `/.snapshots/.nida-ota-fail`, `rootfs/nida-ota-test.sh`, `scripts/test-qemu.sh` | `tests/unit/test-qemu-failures.sh` |
| Ранний выход | ожидание успеха прерывается на `NIDA_INSTALL_FAILED`, `RESULT FAIL`, `*_TEST_FAIL`, `REPLACE_FAIL`; после таймаута фазы 2 второго ожидания нет | `scripts/test-qemu.sh`, `wait_serial` | там же |

### Что нужно `scripts/test-qemu.sh` на раннере

- **KVM.** `/dev/kvm` на раннере недоступен пользователю. Скрипт открывает
  доступ правилом udev. Без `/dev/kvm` прогон падает сразу: на TCG лимиты
  утраиваются.
- **Диск.** Скрипт требует 16 ГБ свободного места. До сборки удаляются
  предустановленные toolchain раннера, после сборки `build/rootfs`, после
  каждого сценария диски ВМ.
- **Права.** `build/` создаёт контейнер от root, владелец меняется на
  пользователя раннера.
- **Инструменты.** `tools/root` нет в git. OVMF берётся из Debian 13 через
  `tools/fetch-tools.sh` в `nida-build:1.2`: в Ubuntu 26.04 пакет `ovmf`
  пустой и тянет отдельные пакеты. `xorriso`, QEMU, Pillow, PyYAML и zstd
  ставятся из apt раннера.
- **ota.** Нужны `build/payload/mikopbx-2026.12.32-amd64.tar.zst`, образ
  `nida-build:1.2`, `make`, PyYAML, zstd и ключ релиза: гость доверяет только
  `/etc/nida/release.pub`. Ключ импортируется во временный `GNUPGHOME`,
  сверяется с `rootfs/etc-nida-release.pub` и удаляется после сценария.
  Пакет с этой подписью в артефакты не попадает.
- **clean-old-versions.** После успеха удаляет ISO других версий из `dist/`.
  На раннере там один ISO. После прогона его sha256 сверяется повторно.

Тестовый ISO собирается из `build/iso-staging`, как на локальном стенде.

## Отклонённые варианты

- Одноразовый ключ для ota с подменой `release.pub` в копии golden: тест
  шёл бы на изменённом образе и не проверял бы, что секрет подходит к ключу
  в образе.
- Отдельный job для QEMU: пришлось бы передавать ISO, staging и payload
  между раннерами.
- Только письмо GitHub об упавшем cron: его получает один человек, автор
  последней правки расписания.

## Ограничения

- `build-iso-alpine` ждёт релиз 45 минут. Если QEMU задержит публикацию
  дольше, Alpine-job упадёт, и его нужно перезапустить после выхода релиза.
- GitHub отключает расписание в публичном репозитории после 60 дней без
  активности.

## Проверка

```bash
bash tests/unit/test-ci-qemu-lint.sh
bash tests/unit/test-qemu-failures.sh
actionlint .github/workflows/nightly-iso.yml
gh workflow run nightly-iso.yml      # после merge в master
gh workflow run build-iso.yml        # без публикации
```
