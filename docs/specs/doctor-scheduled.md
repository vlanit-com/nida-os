# Спека: периодический запуск `nida-doctor` (issue #87, as-built)

Статус: **as-built** (ветка `feat/doctor-scheduled-87`, issue #87).

## Корень

При выпадении диска из LVM-зеркала (raid1 `vg0`) АТС продолжает работать
деградированно. `nida-doctor` видит это (`lvm-mirror-health` → `WARN(3)`,
`desc`: «LVM-зеркало деградировано: не хватает диска»; прочие поломки →
`FAIL`, код возврата 1), но вручную его никто не запускает, поэтому о
деградации никто не узнаёт.

## Решение

На установленной системе `nida-doctor --json` запускается автоматически
раз в 5 минут обёрткой `/usr/local/sbin/nida-doctor-scheduled`
(`rootfs/nida-doctor-scheduled.sh`). На Debian вызывается бинарник
`rust/nida-doctor` (`docs/specs/rust-nida-doctor.md`).

- **Расписание.** Debian — systemd-таймер `nida-doctor-scheduled.timer`
  (`OnBootSec=2min`, `OnUnitActiveSec=5min`, `Persistent=true`) →
  `nida-doctor-scheduled.service` (`Type=oneshot`). Таймер включён в
  `99-nida.preset` и явно через `systemctl enable` в golden.
  Alpine — busybox `crond` (служба `crond` в default runlevel, зависит от
  `syslog`/`logger`), строка `*/5 * * * * /usr/local/sbin/nida-doctor-scheduled`
  в `/etc/crontabs/root`.
- **Не на live.** Debian live собирается отдельным mmdebstrap и таймера
  не получает; live preset не содержит `nida-doctor-scheduled.timer`.
  Alpine live копирует golden, поэтому в `scripts/alpine/20-live-rootfs.sh`
  явно удаляются `/live/etc/crontabs/root` и симлинк `crond`.
- **Один прогон за раз.** `flock -n` на файле
  `$STATE_DIR/doctor-scheduled.lock` (fd 9, `util-linux` в golden обоих
  треков): параллельный запуск сразу завершается с кодом 0.
- **Таймаут doctor.** `timeout` (coreutils / busybox) на вызов
  `nida-doctor --json` — 180 с по умолчанию (`NIDA_DOCTOR_TIMEOUT`).
- **Файл последнего результата** `/var/lib/nida/doctor-last.json`
  (режим `0644`, запись через temp-файл в том же каталоге + `os.replace`):
  - `checked_at` — ISO-8601 локального времени с часовым поясом;
  - `status` — итог `OK` / `WARN` / `FAIL` (из `result` doctor);
  - `exit_code` — код возврата `nida-doctor --json` (0 при OK и WARN, 1
    при FAIL, 124 при timeout);
  - `host` и `checks` — массив проверок doctor (`group`, `check`,
    `status` = `OK`/`WARN`/`FAIL`/`SKIP`, `desc`, `hint`). Секретов в
    `desc`/`hint` нет — поэтому файл читаем всем (`0644`), каталог
    `/var/lib/nida` — `0755`.
  - Если doctor не вернул валидный JSON (падение/timeout), файл всё равно
    перезаписывается с `status=FAIL` (при `exit_code!=0`), `exit_code` и
    полем `error` — пропажа вывода тоже видна. Массив `checks` при этом
    сохраняет последние известные статусы проверок из предыдущего файла:
    сбой вывода не стирает состояния, поэтому повторный `FAIL` проверки
    после возврата JSON не дублируется, а проверка, восстановившаяся во
    время сбоя, даёт один `RECOVERED`. Сам сбой JSON логируется как
    `FAIL doctor-json` / `RECOVERED doctor-json` по одному разу — по
    наличию ключа `error` в прошлом файле.
- **Журнал — только переходы, по одному разу.** Обёртка сравнивает
  статусы проверок с предыдущим `doctor-last.json` (отдельный state-файл
  не нужен). Каждая новая строка уходит и в `logger -t nida-doctor`
  (syslog → journald на Debian, syslogd на Alpine), и в stdout (journald
  для systemd-сервиса):
  - вошла в `FAIL` (предыдущий статус ≠ `FAIL`): `FAIL <check>: <desc>`;
  - вошла в `WARN` (предыдущий статус ≠ `WARN`): `WARN <check>: <desc>`;
  - вернулась из `FAIL`/`WARN` в `OK`: `RECOVERED <check> (was <prev>): <desc>`;
  - повторный прогон без смены статусов в журнал не пишет ничего;
    первый прогон при полном `OK` тоже не пишет.
- **Код возврата обёртки.** Всегда `0`, если файл результата записан
  (даже когда doctor нашёл `FAIL`): иначе oneshot-сервис уходил бы в
  `failed` и краснел в `systemctl --failed` из-за диагностируемой
  неисправности, а не сбоя самого сервиса.
- **Тест-агент.** Проверка id `doctor-scheduled` в
  `nida-test-agent.sh`: таймер enabled (Debian) или cron + `crond` (Alpine),
  один прогон обёртки и разбор `doctor-last.json` через `python3`
  (`checked_at`, `status` ∈ OK/WARN/FAIL, `exit_code` int, `checks` list).
  Статус `OK` не требуется — на стенде зеркало может быть деградировано.
- **Ожидание в тест-агенте.** Если блокировку уже держит прогон по
  расписанию (на Debian первый — через 2 мин после загрузки), обёртка
  выходит с 0 без записи. Первый прогон doctor занимает 50–115 с, поэтому
  агент ждёт `doctor-last.json` до 240 с, проверяя файл каждые 5 с. Если
  файла так и нет, агент запускает обёртку ещё один раз. Ожидание сделано
  простым циклом `test -s` + `sleep` и одинаково работает на Debian и Alpine.

### Параметры

| Что | Значение | Файл на устройстве | Как проверяется |
|---|---|---|---|
| Интервал проверки (Debian) | `OnUnitActiveSec=5min` (`OnBootSec=2min`) | `/etc/systemd/system/nida-doctor-scheduled.timer` | `systemctl list-timers nida-doctor-scheduled.timer`; `systemctl is-enabled nida-doctor-scheduled.timer` |
| Интервал проверки (Alpine) | `*/5 * * * * /usr/local/sbin/nida-doctor-scheduled` | `/etc/crontabs/root` (и `/etc/runlevels/default/crond`) | `cat /etc/crontabs/root`; `rc-service crond status` |
| Обёртка | bash, `flock -n`, `timeout 180` | `/usr/local/sbin/nida-doctor-scheduled` (`0755`) | `ls -l /usr/local/sbin/nida-doctor-scheduled` |
| Последний результат | JSON с `checked_at`, `status`, `exit_code`, `checks`, режим `0644` | `/var/lib/nida/doctor-last.json` | `python3 -m json.tool /var/lib/nida/doctor-last.json`; `stat -c %a ...` |
| Ожидание результата в тест-агенте | до 240 с, шаг 5 с, затем один повторный запуск | `/opt/nida/nida-test-agent.sh` | `NIDA_TEST: PASS doctor-scheduled` в serial; `tests/unit/test-agent-doctor.sh` |
| Журнал переходов | `FAIL <id>: <desc>` / `WARN <id>: <desc>` / `RECOVERED <id> (was …)` | journald (`journalctl -t nida-doctor` или `-u nida-doctor-scheduled`) / syslog | `journalctl -t nida-doctor --no-pager \| tail` |

## Отклонённые варианты

- **Периодический вызов из `nida-firstboot` или демон-цикл.** Нет
  `Persistent` / самовосстановления после ребута и лишний фоновый
  процесс; systemd timer и cron уже решают расписание штатно.
- **Отдельный файл `doctor-scheduled-state.json` для прошлых статусов.**
  Дублирует `checks` из `doctor-last.json`; два файла можно развести
  только рассинхроном. Сравнение с последним `doctor-last.json` атомарно
  согласовано с самим файлом результата.
- **Возврат кода `nida-doctor` наружу из обёртки.** Давал бы `failed`
  юнит systemd при штатном `FAIL` диагностики.
- **Запуск только `nida-doctor --quiet` без JSON.** Не даёт ни причины
  (`desc`), ни идентификатора проверки для журнала переходов и файла
  последнего результата.

## Проверка

- Unit: `tests/unit/test-doctor-scheduled.sh` (входит в `scripts/run-unit.sh`):
  последовательность `OK → WARN → WARN → FAIL → FAIL → OK → OK` с моком
  `nida-doctor` и `logger` — точное число строк в журнале, отсутствие
  дублей, `RECOVERED` на возврат, валидность и режим `0644`
  `doctor-last.json`, невалидный вывод doctor, блокировка параллельного
  прогона через `flock`, наличие таймера/cron, preset и отсутствие в live.
- Unit: `tests/unit/test-agent-doctor.sh` — агент дожидается результата
  параллельного прогона через 115 с, а без результата через 240 с
  запускает обёртку ещё раз.
- Поле / QEMU (отдельная сессия ISO+QEMU): установка на зеркале из двух
  дисков → `systemctl list-timers` / `crontab -l`-файл активен → вынуть
  один диск из зеркала → в течение 5 минут в
  `/var/lib/nida/doctor-last.json` `status` = `WARN` (`lvm-mirror-health`
  WARN) и в журнале одна строка `WARN lvm-mirror-health: ...` → вернуть
  диск / дождаться восстановления → одна строка
  `RECOVERED lvm-mirror-health ...` и `status` = `OK` в файле.
