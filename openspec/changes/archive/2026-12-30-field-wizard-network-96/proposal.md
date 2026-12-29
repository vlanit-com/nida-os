# Proposal: field-wizard-network-96

## Why

GitHub issue #96 (1.4.12, текстовый мастер в QEMU, ручная установка):

1. Статический адрес без маски (`10.77.0.13`) принимался мастером. После
   перезагрузки интерфейс получил `/32`, маршрут отсутствовал, на экране
   только login без кода и причины. В `nida-installer` `apply_live_network`
   вызывался ещё до `install_validate_preflight`, а Alpine-конфиг писал
   `netmask 255.255.255.0` даже для других префиксов.
2. На шаге подтверждения не было адреса с префиксом, шлюза и DNS.
3. В списках Cursive TUI клавиша Enter не действовала (у `SelectView` не
   задан `on_submit` → `EventResult::Ignored`, `Dialog` переводит фокус на
   кнопки только по Tab/Down), подсказки клавиш не было.
4. На шаге «Система» (шаг 5) у выбора On/Off стоял голый список без
   подписи — это настройка SSH.
5. Последний экран не говорил, что после перезагрузки на экране/консоли
   появится код подключения к порталу (при включённом портале).
6. `nida-doctor` на английской установке писал описания, подсказки и
   итоговые строки по-русски.
7. `check_nft-policy-drop` показывал SKIP при действующей политике drop:
   `nft list ruleset | grep -q` под `pipefail` завершал `nft` по SIGPIPE
   (код 141), а `report()` в `nida-doctor` мапит коды кроме 0/1/3 в SKIP.

Источник правды во время реализации — этот change
(`openspec/changes/field-wizard-network-96/`). После archive принятые
требования живут в `openspec/specs/`, as-built и эксплуатационная
проверка — в `docs/specs/field-wizard-network-96.md` и README. Wiki
не дублирует спецификации (может ссылаться на поведение мастера после
ISO-проверки). Issue #96 закрывается после merge PR и подтверждения
сценария на собранном ISO.

## What Changes

- Статическая сеть: адрес обязан быть IPv4 CIDR (`x.x.x.x/p`, ASCII-цифры
  префикса), шлюз обязателен (префикс тем самым 1–32, без ведущих нулей);
  шлюз — корректный IPv4 в подсети адреса; DNS (через пробел) — IPv4.
  Проверка во всех мастерах (HTML GUI, Cursive TUI, dialog) и в
  `install_validate_preflight` для JSON и autoinstall. Preflight идёт
  до `apply_live_network` и до первого этапа записи на диск. Функции
  записи сети валидируют static повторно. Alpine `netmask` вычисляется
  из префикса. DHCP без изменений.
- Сводка подтверждения в HTML GUI, TUI и dialog показывает интерфейс и
  режим (как раньше), а для static — IP с префиксом, шлюз и DNS, для
  DHCP — явную строку автоматического получения адреса/шлюза/DNS.
- TUI: у каждого `SelectView` есть `on_submit` (Enter). На чистых
  списках выбора (`lang`, `disk`, режим зеркала, выбор второго диска)
  Enter выполняет то же действие, что `<Next>`. На формах с полями
  Enter в списке переводит фокус к следующему полю (для SSH — переход
  к следующему шагу). На экранах есть видимая строка подсказки клавиш
  (en/ru). Все списки остаются на месте, схема `install-config.json` и
  контракт `G-03` (один JSON) не меняются.
- TUI «Система»: над списком On/Off стоит подпись `SSH:` (`sys.ssh`).
  У WireGuard уже есть подпись-вопрос над списком.
- Экран завершения (`install_finish_text` / `fin.portal_later`, en и ru):
  при непропущенном портале сообщает, что после перезагрузки код
  подключения появится автоматически на экране и в консоли, и даёт
  команду `sudo nida-onboard connect`, если код не появился.
- `nida-doctor`: язык отчёта `NIDA_DOCTOR_LANG` → `/etc/nida/lang` →
  `LC_ALL`/`LANG` `ru*` → `en`. Английский каталог
  `rootfs/lib-checks-en.sh` ставится в `/opt/nida/lib/checks-en.sh`
  Debian и Alpine golden-сборками. При `en` локализуются `desc` и
  `hint` в plain и `--json`, подписи fix/see/SKIP и строка `SUMMARY`.
  При `ru` вывод остаётся русским. Ключи JSON (`group`, `check`,
  `status`, `desc`, `hint`), коды `check_*` и имена групп неизменны.
- Pipefail/SIGPIPE: `nft-policy-drop`, `nft-no-testnet` и другие проверки
  с крупным производителем вне блока PR #97 (строки 425–480) переведены
  на захват вывода в переменную и поиск через here-string (без `| grep -q`
  на живом pipe). `nft-policy-drop` при `policy accept` возвращает 1
  (FAIL), а не 141 (SKIP).

## Capabilities

### New Capabilities

- `nida-doctor`: язык вывода по языку установки и устойчивость проверок
  к SIGPIPE под `pipefail`.

### Modified Capabilities

- `gui-installer`: валидация статического CIDR во всех фронтендах и
  preflight, сеть в сводке подтверждения, поведение Enter и подсказки
  в TUI, подпись SSH, подсказка о коде портала на экране завершения.

## Impact

- Установщик: `installer/lib/network.sh`, `installer/lib/install-run.sh`,
  `installer/nida-installer`, `installer/gui/server.py`,
  `installer/tui-cursive/src/main.rs`, `installer/i18n/en.json`,
  `installer/i18n/ru.json`.
- Диагностика: `rootfs/nida-doctor`, `rootfs/lib-checks.sh`,
  новый `rootfs/lib-checks-en.sh`, `scripts/10-golden-rootfs.sh`,
  `scripts/alpine/10-golden-rootfs.sh`.
- Документы: `docs/specs/field-wizard-network-96.md`,
  `docs/architecture.md`, `README.md`, `CHANGELOG.md`, `AGENTS.md`.
- Тесты: `tests/unit/test-network-wizard.sh`,
  `tests/unit/test-doctor-i18n-nft.sh`, Rust unit-тесты в `main.rs`.

## Non-goals

- Сборка ISO (`make iso` / `make iso-alpine`), QEMU и длительный
  регресс в этой сессии — выполняет основной агент серийно.
- Смена primary UI (HTML GUI остаётся primary, TUI и dialog — fallback;
  `nida.ui=` по-прежнему только принудительно).
- Перевод внешней оболочки `doctor/gui/server.py` (кнопки/заголовки на
  русском) и смена идентификаторов групп `system`/`disks`/`...`. В GUI
  уезжают уже локализованные `desc`/`hint` из `nida-doctor --json`.
- Редактирование `CHECK_GROUPS` и строк 425–480 `lib-checks.sh` (там
  работает PR #97; его id `atc-db-not-public` и
  `atc-password-not-in-journal` уже покрыты английским каталогом).
- Новый протокол подключения портала: текст finish описывает уже
  существующую службу `nida-onboard-connect` и `nida-onboard connect`.
- Бамп версии, тег, merge PR (вне рамок этого change).
