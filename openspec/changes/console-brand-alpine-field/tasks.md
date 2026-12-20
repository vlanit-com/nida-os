## 1. OpenSpec

- [x] 1.1 proposal, design, delta specs, tasks

## 2. Console and Alpine host

- [x] 2.1 `/etc/issue` ANSI green; `/etc/issue.net` truecolor
- [x] 2.2 Alpine UniCyr + consolefont boot + GRUB `fbcon=nodefer`
- [x] 2.3 Alpine `%wheel` sudoers drop-in; агент `sudo-works` смотрит правило группы
- [x] 2.4 Alpine issue/MOTD: ASCII `-`, без U+2014

## 3. Installer

- [x] 3.1 Alpine: нет обещания клиента портала и `nida-onboard`
- [x] 3.2 `progress_stage` не пишет в fd 9 без gauge

## 4. Verify and docs

- [x] 4.1 Unit
- [x] 4.2 docs/specs as-built, README defaults
- [x] 4.3 QEMU login/MOTD Debian; Alpine если ISO собран
