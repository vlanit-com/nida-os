## Context

См. proposal.md. Наблюдения прогона 2026-12-08:

- Т8/Т9: OpenRC доходит до АТС, затем `nida-test-agent` пишет `NIDA_TEST=1 not set` (в cmdline `ota` или `backup`) и `wg-quick` падает с требованием симлинка `wg-quick.<iface>`. Маркеров `NIDA_OTA` / `NIDA_BAK` нет.
- Установщик при наличии `/etc/init.d/wg-quick` делает `rc-update add wg-quick`, то есть запускает шаблон без имени интерфейса. Debian включает `wg-quick@wg0`.
- mirror: установка PASS (`зеркало: /dev/vdb`). Фаза 2 грузится с ESP `NIDA-B` и падает в initramfs: `device-mapper: reload ioctl … Invalid argument`, `mount /dev/vg0/root` failed. В `mkinitfs.conf` (golden и `install_bootloader`) features без raid/dm-raid.
- `run_usb_scenario` после таймаута возвращает 0, и `&& pass` печатает ложный PASS. `report_failures` при пустом `grep` роняет mirror через `set -e` до строки FAIL.
- `snapshots/nida-update` вызывает `apt-get` и `systemctl restart mikopbx.service`. Тестовые скрипты Т8/Т9 тоже зовут `systemctl`. На Alpine сервис АТС — OpenRC `mikopbx`.

## Goals / Non-Goals

**Goals:**

- Три красных сценария доходят до своего маркера или до явного FAIL продукта, а не до тишины и emergency shell.
- Линейная загрузка (Т2) остаётся живой после добавления модулей raid в общий initramfs.

**Non-Goals:**

- Менять порядок UEFI-записей `NIDA` / `NIDA-B`. Фаза 2 упала на mount, не на выборе ESP.
- Второй набор скриптов update/backup только для Alpine.

## Decisions

1. **WireGuard.** Если в целевом root есть `/etc/init.d/wg-quick`, создать симлинк `wg-quick.wg0` и `rc-update add wg-quick.wg0`. Голый `wg-quick` в runlevel не добавлять. Ветка `local.d` остаётся только когда init-скрипта нет.
   - Отвергнуто: только `wg-quick up` из `local.d` при живом init-скрипте. Скрипт уже в образе, ломается способ вызова.

2. **Initramfs.** В оба места (`scripts/alpine/10-golden-rootfs.sh` и `installer/lib/deploy.sh`) добавить feature, которая кладёт `dm-raid` (штатная `raid` в mkinitfs Alpine 3.21, либо свой `features.d`, если имени `raid` нет). Проверка образа: в cpio есть `dm-raid`, как сейчас проверяется `sbin/lvm`. Один и тот же список features для linear и raid1: лишний модуль на одном диске не меняет разметку.
   - Отвергнуто: чинить boot order. Журнал фазы 2 — ошибка device-mapper, не отсутствие загрузчика.

3. **OTA и бэкап.** В `snapshots/nida-update`, `nida-rollback`, `nida-backup` ветка по `/etc/os-release` (`ID=alpine`): `rc-service mikopbx stop|start|restart`, без `apt-get` и без `systemctl`. На Debian команды те же, что сейчас.
   - Тестовые скрипты: та же проверка «сервис АТС активен» через `rc-service` на OpenRC.
   - OpenRC oneshot по образцу `nida-test-agent.openrc`: старт только при `NIDA_TEST=ota` или `NIDA_TEST=backup`. Скрипты и симлинки runlevel кладёт `10-golden-rootfs.sh`. На обычной загрузке без этого cmdline сервис выходит 0 и ничего не делает.
   - Отвергнуто: ослабить проверку `NIDA_TEST=1` у агента, чтобы он глотал `ota`/`backup`. Это чужие сценарии со своими скриптами.

4. **Харнес.** `run_usb_scenario` в ветке таймаута и `_TEST_FAIL` возвращает 1. `report_failures` не даёт `grep` с пустым совпадением уронить `set -e`.

## Risks / Trade-offs

- [Общий initramfs с dm-raid ломает linear boot] → один прогон Т2 (установка + агент) вместе с mirror.
- [Имя feature mkinitfs не `raid`] → задача проверяет каталог features в образе 3.21 и фиксирует фактическое имя в as-built.
- [`nida-update` на Alpine всё ещё упирается в quadlet/Image=] → критерий Т8 — маркер сценария. Если упадёт уже внутри update, это следующий дефект, не этот change молча расширять.

## Migration Plan

Новый ISO (`make iso-alpine`). Уже установленные диски QEMU не чинятся. Откат — не мержить change.

Проверка: не полный Т1–Т9. Минимум Т2 (регресс initramfs), затем `ota`, `backup`, `mirror`. Unit-тестов на mkinitfs нет.

## Open Questions

Нет. Имя feature mkinitfs выясняется в задаче по дереву Alpine 3.21 и не меняет контракт.
