## 1. OpenSpec

- [x] 1.1 proposal, design, delta specs, tasks: `openspec validate port-onboard-client-alpine`
- [x] 1.2 Задача трекера: https://github.com/vlanit-com/nida-os/issues/76

## 2. Musl build

- [x] 2.1 Собрать musl `nida-onboard` (static или Alpine-native в `alpine:3.21`), не glibc Debian; проверка: бинарь стартует в контейнере `alpine:3.21`, `ldd` не показывает glibc
- [x] 2.2 Отдельный артефакт от `onboard/bin/nida-onboard`; проверка: Debian `scripts/build-onboard.sh` по-прежнему даёт glibc-бинарь, Alpine golden читает musl-путь
- [x] 2.3 `cargo test` crate; если стенд позволяет, прогон тестов и на musl toolchain

## 3. Client OpenRC executor

- [x] 3.1 Production bootstrap на OpenRC: фиксированные `nida-onboard-bootstrap`, `nida-onboard-day2`, `wg-quick.wg-box`; проверка: `cargo test` с fake executor, pack unit names по-прежнему игнор
- [x] 3.2 Debian путь `systemctl` не сломан; проверка: существующие cargo-тесты bootstrap

## 4. Alpine golden and OpenRC

- [x] 4.1 Положить musl-бинарь в Alpine golden: `/opt/nida/nida-onboard`, ссылка `/usr/local/sbin/nida-onboard`; проверка: grep `scripts/alpine/10-golden-rootfs.sh` и наличие файлов в golden после сборки образа
- [x] 4.2 OpenRC init bootstrap и day-2 в `rootfs/alpine/`, enable в default; проверка: файлы `/etc/init.d/nida-onboard-bootstrap` и `nida-onboard-day2`, симлинки runlevel
- [x] 4.3 `scripts/alpine/build.sh` требует musl-бинарь до golden, pin остаётся `alpine:3.21`; проверка: сборка падает без musl-артефакта, `ALPINE_IMAGE` не бампается

## 5. Installer

- [x] 5.1 Убрать ранний выход Alpine в `configure_target_onboard`; skip/wanted/`portal-url` как на Debian; проверка: `bash tests/unit/test-onboard-install.sh` на Alpine os-release пишет маркеры, лог без «не ставится»
- [x] 5.2 Финиш `install-run.sh` и GUI `portal_client_in_image()`: Alpine с клиентом обещает `sudo nida-onboard`; проверка: тексты без «Alpine ISO нет nida-onboard» / «не ставится»
- [x] 5.3 Тест-агент `onboard-client` на OpenRC: бинарь, PATH, службы enabled, skip; проверка: id остаётся `onboard-client`, на Alpine не зовётся `systemctl`

## 6. Docs after the port lands

Не править as-built и операторские доки, пока клиент не в Alpine ISO.

- [x] 6.1 Когда порт в образе: обновить `docs/onboard.md`, `docs/installation.md`, `docs/gui-installer.md`, `docs/specs/alpine-dual-track.md`, README, CHANGELOG, `onboard/README.md`, `docs/testing.md`; проверка: нет утверждения «Alpine ISO клиента не ставит»

## 7. ISO and QEMU (separate verify session)

Не выполнять в ходе черновика плана.

- [x] 7.1 `make iso-alpine` без бампа Alpine 3.21
- [x] 7.2 QEMU install `-smp 2`: на госте запускается `/opt/nida/nida-onboard`, PATH `/usr/local/sbin/nida-onboard`, OpenRC bootstrap/day-2 enabled, агент `onboard-client` PASS
- [x] 7.3 TPM: seal как на Debian при пригодном модуле; QEMU без TPM не валит проверку запуска бинаря

## Workflow follow-up

- Не реализовывать порт, не пересобирать ISO, не коммитить и не пушить в ходе записи этого плана.
- Archive: сначала `console-brand-alpine-field`, затем этот change, иначе в specs вернётся запрет обещать клиент на Alpine.
- Не включать `PORTAL_ENROL_MAC`, не снимать production enrol hold, не переписывать тег `v1.4.9`.
