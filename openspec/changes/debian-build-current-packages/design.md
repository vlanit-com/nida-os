## Context

Debian ISO собирается так: `make iso` → контейнер `nida-build:1.2` →
`scripts/build.sh` → `scripts/10-golden-rootfs.sh` и
`scripts/20-live-rootfs.sh`. Оба скрипта вызывают `mmdebstrap` с
сьютом `trixie` и явным зеркалом-URI:

```
trixie "$ROOTFS" http://deb.debian.org/debian
```

В `nida-build:1.2` стоит `mmdebstrap` 1.5.7. Man-страница: если
`MIRROR` не задан и сьют не `testing`/`unstable`, добавляются
`SUITE-updates` и `SUITE-security`. Явный URI отключает это поведение.
Поэтому bootstrap видит только базовый `trixie`.

Сразу после `mmdebstrap` скрипты пишут
`/etc/apt/sources.list.d/debian.list`:

```
deb http://deb.debian.org/debian trixie main contrib non-free-firmware
deb http://deb.debian.org/debian-security trixie-security main contrib non-free-firmware
deb http://deb.debian.org/debian trixie-updates main contrib non-free-firmware
```

Затем chroot: `apt-get update -qq` и
`DEBIAN_FRONTEND=noninteractive apt-get -y -qq full-upgrade`.
Комментарий golden: «все пакеты последних версий (security/updates на
момент сборки)». Дальше guard ядра из спеки 1.2.5.

Pin:

- `config/build.yaml`: `distro.codename: trixie`, `debian.suite: trixie`,
  `debian.mirror: http://deb.debian.org/debian`. Ключи `debian.*`
  скрипты 10/20 сейчас не читают, значения захардкожены.
- `config/release-manifest.yaml`: `debian.suite: trixie`.
- Снимка пакетов и даты snapshot в дереве нет. «Новые версии» в этом
  плане: текущие кандидаты плавающего `trixie` плюс `trixie-updates`
  плюс `trixie-security` на дату сборки. Pin сьюта не снимается.

`scripts/Dockerfile.build` делает `apt-get update && apt-get install`
инструментов контейнера. Это не upgrade golden/live. Alpine-трек
(`apk update`) в этот change не входит. Длительность `full-upgrade`
не измерялась: в логах репозитория нет тайминга этого шага.

См. proposal.md.

## Goals / Non-Goals

**Goals:**

- Golden и live получают актуальные пакеты на первом `mmdebstrap`.
- Проход `apt-get full-upgrade` в сборке Debian rootfs пропускается.
- Security и updates остаются в источниках образа.
- Guard ядра 1.2.5 остаётся.

**Non-Goals:**

- Реализация, ISO, QEMU в ходе записи плана.
- Смена pin, snapshot, отказ от security-источников.
- Alpine, onboard, `PORTAL_ENROL_MAC`, перепись `v1.4.9`.

## Decisions

1. Три источника уже на вызове `mmdebstrap`.
   Передать те же три строки `deb ...`, что сейчас пишет `debian.list`,
   вместо одного URI. Пакеты `--include` ставятся с кандидатами
   updates/security. После bootstrap по-прежнему писать `debian.list`.
   *Альтернатива:* убрать URI и положиться на дефолт mmdebstrap.
   Дефолт security указывает на `http://security.debian.org/debian-security`,
   а образ с 1.2.3 пишет `http://deb.debian.org/debian-security`. Менять
   хост security в этом плане не нужно.
   *Альтернатива:* оставить `full-upgrade` и только ускорить apt.
   Пользовательская цель: не делать upgrade, сократить сборку.

2. `full-upgrade` убрать после того, как bootstrap уже видит три
   источника. `apt-get update` можно оставить для guard ядра
   (`apt-cache policy`). Снятие guard ядра в этом плане не делается:
   спека 1.2.5 требует `Installed == Candidate` и purge старых ядер.

3. Pin не трогать.
   Сьют остаётся `trixie`. «Новые версии» значат свежие кандидаты этого
   сьюта и его updates/security, без перехода на другой сьют и без
   snapshot. Подключать ли скрипты к `config/build.yaml` `debian.*`
   решается при реализации; сейчас pin записан и в yaml, и литералом.

4. Security-источники не снимать.
   Текущий upgrade как раз нужен из-за того, что bootstrap их не видит.
   Отказ от security укоротил бы сборку ценой устаревших пакетов и
   сломал бы `unattended-upgrades`. Это отвергнуто, не открытое решение.

5. Замер времени только на реализации.
   До правки снять wall-clock блоков `log "apt full-upgrade"` в обоих
   скриптах (или всего шага 10/20). После правки сравнить. Цифру в
   плане не ставить.

## Risks / Trade-offs

- [mmdebstrap с тремя `deb` строками ведёт себя иначе, чем с URI] →
  на реализации проверить `sources.list` сразу после bootstrap и версии
  `linux-image-amd64` / `openssl` до любого оставшегося apt в chroot.
- [Первый install уже тянет security, объём скачивания тот же] →
  выигрыш ожидается за счёт отсутствия второго прохода dpkg, не за счёт
  меньшего числа пакетов. Если замер покажет иначе, записать факт.
- [Ядро после bootstrap всё ещё не Candidate] → guard 1.2.5 остаётся
  страховкой; сборка по-прежнему падает при несовпадении.
- [Плавающий trixie меняется между сборками] → это уже текущее
  поведение pin; этот change воспроизводимость snapshot не добавляет.

## Migration Plan

Реализация отдельной сессией после принятия плана. Сначала замер
текущего `full-upgrade`, затем правка 10/20, затем `make iso` и QEMU
`-smp 2` в verify-сессии. Откат: вернуть вызов `mmdebstrap` с одним URI
и блок `full-upgrade`. Тег `v1.4.9` не переписывать; новая сборка
образа идёт отдельным релизом или локальной verify, не поверх
опубликованных артефактов.

## Verify

- Сейчас: только `openspec validate debian-build-current-packages`.
- На реализации: grep скриптов (три источника на `mmdebstrap`, нет
  `full-upgrade`); после ISO версии пакетов и guard ядра; QEMU install.
- ISO/QEMU в черновике плана не запускать.
