## 1. OpenSpec

- [x] 1.1 proposal, design, delta specs, tasks: `openspec validate debian-build-current-packages` и `--strict`

## 2. Measure current upgrade (implementation session)

Не выполнять в ходе черновика плана. Длительность сейчас неизвестна.

- [x] 2.1 На текущих `scripts/10-golden-rootfs.sh` и `scripts/20-live-rootfs.sh` замерить wall-clock блоков `log "apt full-upgrade"` (golden и live) в одной сборке `make iso` либо отдельно шагов 10/20; проверка: в журнале есть секунды обоих `full-upgrade`, цифра записана в checkpoint change, без выдуманной длительности

## 3. Bootstrap with current packages

- [x] 3.1 В `scripts/10-golden-rootfs.sh` и `scripts/20-live-rootfs.sh` передать `mmdebstrap` три источника `trixie` + `trixie-security` + `trixie-updates` (`deb.debian.org`, компоненты `main contrib non-free-firmware`), pin сьюта `trixie` не менять; проверка: grep обоих скриптов показывает три `deb` строки на вызове `mmdebstrap`, литерал сьюта остаётся `trixie`, snapshot в скриптах нет
- [x] 3.2 Сразу собирать golden и live с кандидатами этих источников и убрать `apt-get -y -qq full-upgrade` из обоих скриптов; `debian.list` с тремя источниками оставить; проверка: grep не находит `full-upgrade` в `scripts/10-golden-rootfs.sh` и `scripts/20-live-rootfs.sh`, grep находит запись `debian.list` с `trixie-security` и `trixie-updates`
- [x] 3.3 Сохранить guard ядра 1.2.5 в обоих скриптах (`--only-upgrade linux-image-amd64`, purge старых ядер, `Installed == Candidate`); проверка: grep guard остаётся, при несовпадении шаг падает
- [ ] 3.4 Повторить замер времени golden/live после правки и сравнить с 2.1; проверка: в checkpoint есть оба замера и разница, без заранее обещанной экономии

## 4. Docs after the build change lands

Не править as-built и операторские доки, пока правка не в скриптах сборки.

- [x] 4.1 Когда сборка уже без `full-upgrade`: обновить `docs/specs/1.2.5-kernel-latest.md`, при необходимости `docs/specs/1.2.3-field-fixes.md`, README («Полное обновление при сборке»), CHANGELOG Unreleased, `docs/architecture.md` если затронут конвейер; проверка: документы описывают bootstrap с тремя источниками и отсутствие upgrade-прохода, pin `trixie` на месте

## 5. ISO and QEMU (separate verify session)

Не выполнять в ходе черновика плана. Не переписывать тег `v1.4.9`.

- [ ] 5.1 `make iso` в verify-сессии: golden и live без `full-upgrade`, guard ядра проходит, `build/facts.json` содержит актуальные `debian_version` и `kernel_version`; проверка: логи `build/logs/10-golden-rootfs.log` и `20-live-rootfs.log`
- [ ] 5.2 QEMU install `-smp 2`: установка проходит, на госте apt sources содержат security/updates, ядро одно; проверка: `scripts/test-qemu.sh install`

## Workflow follow-up

- Не реализовывать правку, не пересобирать ISO, не коммитить и не пушить в ходе записи этого плана.
- Не добавлять эту задачу в `port-onboard-client-alpine`: тот change только musl-клиент и Debian-путь не меняет.
- Не менять Alpine pin, не портировать `nida-onboard`, не включать `PORTAL_ENROL_MAC`, не снимать security-источники, не переписывать тег `v1.4.9`.
