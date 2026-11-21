# Переход стика на Debian 13 — план (v2, 15.11.2026)

База стика и устанавливаемой системы — **Debian 13 (trixie)**. На стике
остаётся **один** Debian live, который исполняет установку. Clonezilla
исключается полностью — не как «среда, которую надо чем-то заменить», а
просто удаляется: **Windows мы не используем, боксы ставятся на чистое
железо с очисткой разделов**, поэтому imaging-этап (бэкап/образы/restore)
не нужен вовсе.

## Решения (утверждено)

1. **База — Debian 13 trixie**, один live на всё; устанавливается тоже
   Debian 13. Ubuntu live-server и Clonezilla снимаются со стика и из build.
2. **Без imaging.** Stage 1 «бэкап Windows» удаляется целиком: ocs-sr,
   partclone, формат образов, backup.ok, проверки NTFS/BitLocker/hiberfil,
   restore (пункт 5 меню) — всё выводится. Никаких образов на US9.
3. **Flow — одна стадия:** загрузка → определение 1–2 внутренних NVMe →
   facts (серийники) → **очистка дисков** → разметка (ESP + md0, существующая
   математика gate) → установка (debootstrap) → маркер installed → reboot.
4. **Secure Boot не требуется:** unsigned GRUB, тесты стенда с SB off;
   на боксах SB выключен.
5. **Офлайн-установка сохраняется:** частичное зеркало trixie на VLBOOT
   (debootstrap base + ядро + пакеты бокса + firmware), ~1–1.5 ГБ.
6. **Эксплуатация:** новые боксы — Debian 13 (security-трек Debian;
   Livepatch/ESM Ubuntu не нужны). Существующие Ubuntu-боксы не трогаем.
   MikoPBX (rootful Podman) совместим с trixie — версии podman/netavark/
   nftables проверить на фазе 0.

## Что сохраняется из текущего кода (эпик #570)

- `common.py` — машинный ключ, детект дисков, blank-парсеры, логирование.
- Математика разметки gate: ESP 1 ГиБ, резерв 2 ГиБ, md0 RAID1 + bitmap,
  LVM vg0/root (включая ветку малого диска).
- late-логика: box-release, маркеры `<key>.installed`/`.hold`, логи на US9.
- `add-mirror-disk` — порт на месте, проверить на Debian.
- `media/tooling/` — сборка стика перенастраивается, CLI остаётся.
- QEMU-стенд (`run_adaptive_disks.py`) — рецепты перерабатываются.

## Что удаляется

- `vlanit/backup.py`, `restore.py`, будущий imaging-модуль (не пишется).
- backup.ok и режимы image/blank-pair/blank-single; erasable-логика
  упрощается до «очистить найденные внутренние NVMe и записать факт».
- Проверки BitLocker/dirty/hiberfil, MSDM-ключ (Windows-лицензия не нужна).
- BootNext-логика stage 1 (нечего цеплять обратно — install сам ставит
  UEFI-запись и её же ставит первой).
- Пункты меню 1 (backup) и 5 (restore); US9-раздел остаётся для логов/
  фактов/зеркала, образы не хранят.
- Clonezilla и Ubuntu пины в `versions.env`, xorriso-распаковка ISO.
- Тестовые пейлоды: prep-windows-standin, restore-test.

## Фазы

### Фаза 0 — live-образ и спайка (2–3 дня)
- live-build на этой машине (Debian 13): ядро trixie 6.12, live-boot,
  python3, mdadm, lvm2, gdisk, efibootmgr, grub-efi (unsigned), debootstrap,
  ca-certs; без GUI, без shim. Артефакты: vmlinuz/initrd/rootfs.squashfs.
- QEMU: грузится ли с OVMF (SB off), live-boot монтирует VLBOOT,
  python3 на месте, сеть virtio/r8169 (для 4 проверить compat драйвера).

### Фаза 1 — установщик (1–2 недели, главный объём)
- `vlanit/install.py`:
  1. gate-упрощённый: стик (VLBOOT/US9), машинный ключ, 1–2 внутренних
     NVMe (иначе refuse с hold-маркером, как раньше);
  2. facts на US9 (без Windows-специфики: serial/model/size, dmidecode,
     efibootmgr, nvme smart — что доступно);
  3. очистка: sgdisk --zap-all + wipefs каждого целевого диска
     (запись в facts «wiped=...»);
  4. разметка + md0 + LVM — существующий код gate/storage_config
     без YAML (сразу действия, не конфиг для curtin);
  5. debootstrap trixie из пула стика → /target; fstab, hostname, user
     vlanit + SSH-ключ, timezone, сеть (systemd-networkd, DHCP, optional);
  6. пакеты бокса из пула; загрузчик: grub-efi на оба ESP, efibootmgr
     (по entry на диск, порядок — internal first);
  7. degraded boot: dracut (есть в trixie) либо initramfs-tools — решить
     на спайке, конфиг-аналог 90-vlanit-degraded-boot;
  8. late-логика: box-release, маркеры, логи на US9, nftables-базлайн.
- Тесты: установщик на loop-образах без QEMU где возможно; сценарии
  two-disk/one-disk, resume после сбоя.

### Фаза 2 — build, меню, раскладка стика (2–3 дня)
- `tooling` build: убрать ISO Ubuntu/Clonezilla; собирать VLBOOT из
  live-артефактов + зеркала trixie + `vlanit/`; MANIFEST/read-back — как есть.
- GRUB: один kernel/initrd/squashfs; пункты: Install (cmdline
  `vl_stage=install`), Firmware setup, Show hold. Маркерная логика меню
  (installed/hold) — без изменений. Запуск: live-сервис → `vlanit.pyz install`.
- `versions.env`: пины trixie (Release/keyring, список пакетов пула).

### Фаза 3 — стенд и первый бокс (неделя)
- Рецепты стенда: t6-аналог (два blank NVMe → зеркало по меньшему),
  t8-аналог (один blank → md0 одним членом), **t-wipe** (диск с данными →
  очищен и поставлен), degraded-boot (изъятие диска), add-mirror-disk.
  Windows-стендины и t5/t7/t9-семантика (защита от стирания) уходят.
- Первый живой бокс с ручным контролем.

### Фаза 4 — вывод (1–2 дня)
- README/media, удаление stage1/Clonezilla/Ubuntu из build и тестов,
  обновление `PYTHON_PORT_PROPOSAL.md` (статус: порты stage 1/2 мигрируют
  в install-процесс Debian; backup/restore/imaging не переносятся).

## Риски

- **Установщик** — главный риск (debootstrap, grub-efi, dracut vs
  initramfs-tools). Митигация: спайка на фазе 0, go/no-go после фазы 1;
  fallback — d-i preseed как временный компромисс.
- **Сеть/драйверы trixie на GMKtec M8 (RTL8125)** — проверить на фазе 0/3.
- **Зеркало пакетов** — поддерживать в актуальном виде (security-обновления
  пула при пересборке стика).

## Оценка

~2–3 недели (фаза 0 ≈ 2–3 дня, фаза 1 ≈ 1–2 недели, фазы 2–4 ≈ 1.5 недели).
Исключение imaging и Secure Boot сняло с плана v1 около недели работы
и все вопросы формата образов/подписей.

## Матрица переноса настроек системы (проверка полноты)

Источник истины по текущему составу: `media/config/user-data.tmpl`
(identity/ssh/packages/network), `stage2/late.sh` (box-release, ufw,
dracut, ESP-B, mdadm, маркеры, логи), `stage2/add-mirror-disk.sh`,
README «Installed system (stage 2)». Статусы: ✅ в плане · ⚠ решить ·
➡ граница (не стик, проверить отдельно).

| Настройка | Сейчас (Ubuntu 26.04) | В Debian 13 | Статус |
|---|---|---|---|
| Hostname из BOX_HOSTNAME (без дефолта) | user-data identity | install.sh: hostnamectl/файлы | ✅ |
| User `vlanit`, sudo | identity + sudo group | useradd + sudo (deb sudo) | ✅ |
| SSH: ключ только, password auth off | ssh: allow-pw false, authorized-keys | sshd_config.d dropin + authorized_keys | ✅ |
| Console password (hash из secrets/<box>.env) | identity password hash | usermod -p <hash>; root lock | ⚠ добавлено в фазу 1 (в v2 плана не было — пробел закрыт) |
| Часовой пояс Asia/Dubai | user-data timezone | timedatectl + tzdata | ✅ |
| Пакеты бокса (openssh, avahi, libnss-mdns, qemu-system-x86, qemu-utils, libvirt, virtinst, podman, netavark, aardvark-dns, nftables, mdadm, lvm2, restic, wireguard(-tools), chrony, ufw, efibootmgr, nvme-cli, smartmontools) | user-data packages (пул ISO) | те же имена из зеркала trixie; версии — сверить на фазе 0 | ⚠ список принять как есть, проверка версий |
| Сеть: wired-only, DHCP на обоих RTL8125, client-id=MAC, optional, без Wi-Fi; virtio_net только для теста | user-data netplan v2 | systemd-networkd .network (DHCP, ClientIdentifier=mac, RequiredForOnline=no) | ✅ |
| Firewall: deny in, allow out, OpenSSH, 5353/udp mdns | late.sh ufw + ENABLED=yes | ufw как сейчас (есть в trixie) — не уходить на голый nftables, чтобы Ansible-роли не менять | ⚠ решение: оставить ufw |
| Без swap, vg0 свободен под thin pool | storage config (swap size 0) | LVM: только root LV | ✅ |
| Разметка: ESP 1ГиБ ×N + md0 (bitmap) + vg0/root 64ГиБ | gate.sh (сохраняется) | тот же код gate | ✅ |
| Degraded boot: hostonly_cmdline=no, rd.md.uuid, rd.lvm.lv=vg0/root; /boot/efi nofail 10s | late.sh dracut conf + fstab sed | dracut (trixie) или initramfs-tools — спайка фазы 0 | ⚠ открытый выбор |
| GRUB: оба ESP, по UEFI-записи на диск, internal первым | late.sh debconf + dpkg-reconfigure | grub-install --efi-dir per ESP + efibootmgr | ✅ |
| ESP-B = копия ESP-A (byte-for-byte) | late.sh cp + diff -r | shutil/filecmp | ✅ |
| mdadm.conf ARRAY + initramfs update | late.sh | то же (mdadm + dracut/initramfs-tools) | ✅ |
| box-release (box/asset/serials/media_version/layout) | late.sh | late-логика сохраняется | ✅ |
| Маркеры `<key>.installed`/`.hold`, меню-логика GRUB | grub.cfg + late.sh | без изменений | ✅ |
| Логи на US9: install-logs/<key>/<ts>/, machines/<key>/facts | late.sh/error.sh | late-логика сохраняется | ✅ |
| add-mirror-disk на старом боксе | /usr/local/sbin (pyz) | порт на месте, проверить в фазе 3 | ✅ |
| MikoPBX: rootful Podman, bridge br0, nft | README + Ansible | пакеты в пуле + Ansible поверх | ➡ Ansible-воркстрим: совместимость ролей с trixie |
| md_autoheal (GRUB 5s, rd.retry=30, ESP 10s) | Ansible-роль | Ansible поверх | ➡ граница стик/Ansible — не меняется |
| Ubuntu Pro / Livepatch / ESM | unattached, Ansible token | не переносится; альтернативы — раздел «Livepatch на Debian» | ⚠ открыто (по умолчанию — без livepatch) |
| Secure Boot | signed shim+GRUB | SB off, unsigned GRUB (решение 4) | ✅ отпадает |
| linux-firmware (RTL8125/r8169) | в ISO Ubuntu | **non-free-firmware** компонент в зеркале — обязателен | ⚠ добавить компонент в пул |
| locale en_US.UTF-8 | live defaults | localed/tzdata в install | ✅ мелочь |

### Пробелы, закрытые этой сверкой (добавить в фазу 1)

1. Console password hash из secrets (не был упомянут в v2).
2. sshd dropin: PasswordAuthentication no, PermitRootLogin no.
3. Решение firewall: оставить ufw (паритет с текущим baseline и Ansible),
   не переходить на чистый nftables.
4. non-free-firmware в зеркале пакетов (драйвер RTL8125).
5. Список пакетов переносится без изменений; сверка версий (podman,
   netavark) — фаза 0.
6. Отдельный Ansible-воркстрим на совместимость trixie (md_autoheal,
   MikoPBX-контейнер, bridge, quadlet) — вне стика, но блокирует вывод
   первого бокса.

## Целевая разметка (без изменений относительно gate)

GPT на каждом внутреннем NVMe: p1 ESP 1 ГиБ (FAT32, EF00, старт 1 МиБ,
`esp-a`/`esp-b`, содержимое идентично), p2 член RAID (FD00) от 1 ГиБ+1 МиБ
до `min(диски) − 2 ГиБ` (округление вниз до МиБ), хвост 2 ГиБ не размечен.
/dev/md0: RAID1, metadata 1.2, internal bitmap. LVM vg0 → root 64 ГиБ ext4
(малые диски: 80% VG до 4 МиБ), остаток свободен, swap нет. /boot/efi —
ESP-A с nofail 10s; ESP-B — копия, не монтируется. Перед разметкой —
wipefs -a + sgdisk --zap-all каждого целевого диска.

## Граница установщик / firstboot

Установщик делает всё в chroot (до первой загрузки): debootstrap, пакеты,
hostname/user/SSH/sshd dropin, timezone/locale, networkd, ufw, mdadm.conf,
initramfs/dracut, grub-efi на оба ESP + efibootmgr, SSH host keys
(`ssh-keygen -A`), box-release, маркер installed, логи на US9.

Firstboot — systemd oneshot `vlanit-firstboot.service` (маркер
`/etc/vlanit/firstboot-done`, однократно):
1. Self-check: машинный ключ и серийники дисков против box-release;
   расхождение → журнал + hold-файл, без reboot-loop.
2. machine-id/locale если не заданы.
3. md0 resync: не блокировать, «rebuilding» в journal до завершения.
4. chrony первый sync, avahi-анонс.
5. Маркер done.

Ansible-поверх (MikoPBX, br0, quadlet, md_autoheal-тюнинг) firstboot
не трогает — граница как в текущей схеме.

## Livepatch на Debian (дополнение к решению 6)

Canonical Livepatch на Debian не работает: сервис отдаёт patch-модули
только под Ubuntu-ядра, клиент `canonical-livepatch` Ubuntu-only. Три
реальных пути:

1. **Без livepatch (по умолчанию, решение 6).** Security-обновления
   ядра ставятся пакетами, применяются в согласованное окно перезагрузки.
   Для боксов с договорёнными окнами — приемлемо, ноль стоимости.
2. **KernelCare (CloudLinux).** Единственный «из коробки» аналог:
   агент + коммерческая подписка поштучно, официально поддерживает
   Debian, патчит ядро без перезагрузки. Нужен интернет на боксе.
   Путь: пилот на одном боксе в фазе 3, оценка стоимости для флота.
3. **kpatch (upstream livepatch, self-built).** В trixie ядро собрано
   с CONFIG_LIVEPATCH (проверить на фазе 0), утилита `kpatch` в репозитории.
   НО: готового потока patch-модулей для Debian-стабильных ядер нет —
   каждый модуль собирается самим (`kpatch-build` по исходникам ядра
   Debian) под конкретный CVE. Трудоёмко, оправдано только при жёстком
   требовании «ядро без перезагрузок» и наличии инженерного ресурса.

Важно: любой livepatch закрывает только ядро. Userland-исправления
(libssl, systemd и т.п.) всё равно требуют рестартов сервисов, а libc —
перезагрузки; окна перезагрузки никуда не деваются полностью.

Отложено (15.11.2026): вопрос заморожен до вывода первого Debian-бокса,
дефолт — п.1 (без livepatch, окна перезагрузки); п.2 (KernelCare) вернуться
при появлении требования «длинные окна без ребута»; п.3 не планировать.
