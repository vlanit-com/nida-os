#!/usr/bin/env python3
"""Build RU/EN HTML how-to pages for the installed-OS prod check."""
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SHA = "c013a713ad3f8c51dbe5103d07b8620e658b1abb73effb295ca656362c30e32a"
SCRIPT = "https://raw.githubusercontent.com/wiki/vlanit-com/nida-os/prod-readiness-check.sh"
CACHE = "9"

PAGES = {
    "ru": {
        "lang": "ru",
        "other": "en.html",
        "other_label": "English",
        "title": "Проверка установленной Nida OS перед продом",
        "h1": "Проверить бокс до выхода в прод",
        "lead": "Скрипт снимает службы, диски, безопасность и портал на установленной Nida OS и пишет отчёт в --out. Пакеты он не ставит. Установщик и загрузка с live USB в эту проверку не входят.",
        "chips": ["Nida OS 1.4.13", "Debian 13 и Alpine 3.25", "UI по умолчанию на английском"],
        "copy": "Копировать",
        "copied": "Скопировано",
        "wiki": "https://github.com/vlanit-com/nida-os/wiki/Prod-Readiness-Check",
        "wiki_label": "В wiki",
        "note": "Команды сверены со скриптом. На живом боксе эту последовательность при подготовке страницы не прогоняли. Powercut, OTA и rollback сначала делайте на тестовом боксе. Пакеты на проверяемом боксе не ставьте.",
        "rail": [
            ("s1", "1. Скачать"),
            ("s2", "2. Каталог --out"),
            ("s3", "3. auto"),
            ("s4", "4. Ручные тесты"),
            ("s5", "5. Вердикт"),
            ("s6", "6. Сценарии"),
            ("fail", "Если не проходит"),
            ("ref", "Справка"),
        ],
        "img": "assets/ru",
    },
    "en": {
        "lang": "en",
        "other": "ru.html",
        "other_label": "Русский",
        "title": "Check an installed Nida OS box before production",
        "h1": "Check the box before production",
        "lead": "The script records services, disks, security, and the portal on an installed Nida OS box and writes the report to --out. It installs no packages. The installer and a live USB boot are outside this check.",
        "chips": ["Nida OS 1.4.13", "Debian 13 and Alpine 3.25", "UI defaults to English"],
        "copy": "Copy",
        "copied": "Copied",
        "wiki": "https://github.com/vlanit-com/nida-os/wiki/Prod-Readiness-Check-EN",
        "wiki_label": "Wiki",
        "note": "Commands match the script. This sequence was not run on a live box while the page was written. Run powercut, OTA, and rollback on a test box first. Do not install packages on the box under test.",
        "rail": [
            ("s1", "1. Download"),
            ("s2", "2. --out directory"),
            ("s3", "3. auto"),
            ("s4", "4. Manual tests"),
            ("s5", "5. Verdict"),
            ("s6", "6. Scenarios"),
            ("fail", "If a command fails"),
            ("ref", "Reference"),
        ],
        "img": "assets/en",
    },
}


def cmd(text, copy, copied):
    escaped = (
        text.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
    )
    return (
        f'<div class="cmd"><button class="copy" type="button" data-done="{copied}">{copy}</button>'
        f"<pre>{escaped}</pre></div>"
    )


def shot(src, alt, caption):
    return f'<figure class="shot"><img src="{src}" alt="{alt}"><figcaption>{caption}</figcaption></figure>'


def ru_body(p):
    c, d, img = p["copy"], p["copied"], p["img"]
    return f"""
<section class="step" id="s1">
  <h2><span class="num">1</span>Скачайте скрипт и сверьте сумму</h2>
  <p>Файл: <a href="{SCRIPT}">prod-readiness-check.sh</a>. На ноутбуке с сетью:</p>
  {cmd(f'''curl -fsSL {SCRIPT} -o prod-readiness-check.sh
echo "{SHA}  prod-readiness-check.sh" | sha256sum -c''', c, d)}
  <p>Вторая команда должна напечатать <code>prod-readiness-check.sh: OK</code>. Если сумма не совпала, не копируйте файл на бокс. Скачайте заново.</p>
  {shot(f"{img}/01-download-and-hash.png", "Скачивание скрипта и сверка SHA256", "Прогон на ноутбуке. После sha256sum -c нужна строка prod-readiness-check.sh: OK.")}
  <p>Скопируйте проверенный файл на бокс. Подставьте логин и адрес в виде <code>USER@IP</code>, например <code>admin@192.168.1.10</code>.</p>
  {cmd("scp prod-readiness-check.sh USER@IP:/tmp/", c, d)}
</section>

<section class="step" id="s2">
  <h2><span class="num">2</span>Выберите каталог --out</h2>
  <p>Все субкоманды пишут в один каталог. По умолчанию это <code>./prod-readiness</code>. Для приёмки указывайте один и тот же путь во всех запусках.</p>
  <p>Для короткой базовой проверки без перезагрузок достаточно каталога на боксе:</p>
  {cmd("--out /tmp/prod-check", c, d)}
  <p>Если дальше будут <code>powercut</code>, <code>mirror</code>, <code>portal</code> или <code>rollback</code>, сразу пишите <code>--out</code> на смонтированную USB. <code>nida-rollback</code> откатывает корневой subvolume: файлы в <code>/tmp</code> и <code>/home</code>, появившиеся после снапшота, пропадут.</p>
  <p>Раздел сверьте по <code>lsblk</code>.</p>
  {cmd("sudo mkdir -p /mnt/usb-bak\nsudo mount /dev/sdX1 /mnt/usb-bak", c, d)}
  {cmd("--out /mnt/usb-bak/prod-check", c, d)}
  <p>Если путь начинается с <code>/mnt/</code> или <code>/media/</code>, скрипт проверяет, что USB смонтирована. Иначе он завершается с кодом <code>3</code> и отчёт на корневой диск не пишет.</p>
  {shot(f"{img}/05-out-on-usb.png", "Каталог --out на USB", "Точка монтирования USB и путь --out внутри неё.")}
  <p>До первого <code>powercut</code> прогоните <code>auto</code> в тот же <code>--out</code>. Когда <code>auto</code> находит raid1, он создаёт <code>mirror.expected</code>.</p>
</section>

<section class="step" id="s3">
  <h2><span class="num">3</span>Запустите автопроверки</h2>
  <p>Нужны SSH с <code>sudo</code> и терминал <code>ssh -t</code>. Без <code>sudo</code> скрипт печатает, что субкоманда <code>auto</code> требует root, и выходит с кодом <code>1</code>.</p>
  {cmd("ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh --lang ru auto --out /tmp/prod-check'", c, d)}
  <p>Для бокса с зеркалом добавьте <code>--expect-mirror</code>. Без raid1 тогда будет <code>FAIL</code> строки <code>mirror.layout</code>. Деградированное зеркало, например без одного диска, даёт <code>FAIL</code> и без флага. На однодисковом боксе без этого флага и без файла <code>mirror.expected</code> строка получает <code>SKIP</code>.</p>
  {cmd("ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh --lang ru auto --expect-mirror --out /tmp/prod-check'", c, d)}
  <p><code>auto</code> конфигурацию ОС не меняет. Три ручных теста остаются <code>PENDING</code>, пока вы их не отметите. Код <code>1</code> ставится только при <code>FAIL</code>.</p>
  {shot(f"{img}/02-auto-run.png", "Прогон auto", "Пример вывода. Это не снимок живого бокса. Нужны статусы и строка Вердикт.")}
  <p>Если удобнее ответить в терминале сразу после <code>auto</code>, добавьте <code>--interactive</code>.</p>
  {cmd("ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh --lang ru auto --interactive --out /tmp/prod-check'", c, d)}
</section>

<section class="step" id="s4">
  <h2><span class="num">4</span>Закройте три ручных теста</h2>
  <p>Звонки и вход по SSH скрипт не выполняет.</p>
  <p><strong>voice.test-call.</strong> Два внутренних номера, например 101 и 102. Голос в обе стороны, запись в CDR.</p>
  <p><strong>voice.aes-gcm-call.</strong> AES-GCM первым в SRTP. Нужен двусторонний звук. На этом звонке не должно быть <code>Could not set SRTP policies</code>. Если звука нет, отметьте <code>нет</code>.</p>
  <p><strong>sec.ssh-login.</strong> Вход с ноутбука под обычным пользователем. Root по SSH уже проверяет <code>auto</code>.</p>
  {cmd("ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh --lang ru mark voice.test-call ок \"звонок 101-102, голос в обе стороны, запись в CDR\" --out /tmp/prod-check'\nssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh --lang ru mark voice.aes-gcm-call ок \"AES-GCM первым, голос в обе стороны\" --out /tmp/prod-check'\nssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh --lang ru mark sec.ssh-login ок \"вход с ноутбука прошёл\" --out /tmp/prod-check'", c, d)}
  {shot(f"{img}/04-mark-manual.png", "Отметка ручных тестов", "У voice.test-call, voice.aes-gcm-call и sec.ssh-login должен быть OK.")}
  <p>Вместо <code>ок</code> допустимы <code>нет</code> или <code>пропуск</code>. После отметок скачайте каталог отчёта:</p>
  {cmd("scp -r USER@IP:/tmp/prod-check ./prod-check-отчёт", c, d)}
</section>

<section class="step" id="s5">
  <h2><span class="num">5</span>Прочитайте отчёт и примите решение</h2>
  <p>Откройте <code>report.md</code>. В начале файла стоит вердикт по уже выполненным проверкам. Та же сводка лежит в <code>report.json</code>.</p>
  {shot(f"{img}/03-report-verdict.png", "Вердикт в report.md", "Вердикт и список сценариев, которые ещё не запускались.")}
  <div class="verdicts">
    <div class="verdict fail"><strong>ПРОВАЛ: есть FAIL (...)</strong>Бокс к проду не принимайте. Не закрывайте ошибку через <code>mark ок</code>.</div>
    <div class="verdict pend"><strong>ТРЕБУЕТСЯ ПОДТВЕРЖДЕНИЕ ручных тестов (...)</strong>Вернитесь к шагу 4.</div>
    <div class="verdict pend"><strong>ЕСТЬ НЕЗАВЕРШЁННЫЕ тесты (...) — FAIL нет</strong>Доведите soak, OTA, powercut или явно исключите сценарий из решения.</div>
    <div class="verdict ok"><strong>Все выполненные проверки на установленной ОС пройдены</strong>Откройте список незапущенных сценариев. Этот вердикт не закрывает soak и откат, если их не запускали.</div>
  </div>
  {cmd("ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh --lang ru report --out /tmp/prod-check'", c, d)}
</section>

<section class="step" id="s6">
  <h2><span class="num">6</span>Дополнительные сценарии</h2>
  <p>Во всех командах указывайте тот же <code>--out</code>. Кроме <code>mark</code>, <code>soak-eval</code> и <code>report</code>, субкоманды требуют root.</p>
  <details class="block">
    <summary>Звонки через оператора</summary>
    <div class="inner">
      <p>Настройте транк оператора. Позвоните с внешнего телефона на номер АТС и обратно. В обоих звонках нужен голос в обе стороны. Если транка нет, поставьте <code>пропуск</code> с причиной.</p>
      {cmd('sudo bash /tmp/prod-readiness-check.sh --lang ru mark voice.trunk-in ок "голос в обе стороны" --out /mnt/usb-bak/prod-check\nsudo bash /tmp/prod-readiness-check.sh --lang ru mark voice.trunk-out ок "голос в обе стороны" --out /mnt/usb-bak/prod-check', c, d)}
    </div>
  </details>
  <details class="block">
    <summary>Извлечение дисков зеркала (mirror)</summary>
    <div class="inner">
      <p>Вынимайте и возвращайте диски только при выключенном боксе. Запускайте одну команду на каждом шаге: до начала, после загрузки без первого диска и после его возврата. Затем повторите для второго диска.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh --lang ru mirror --out /mnt/usb-bak/prod-check", c, d)}
      <p>Звонок без диска отметьте через <code>mark mirror.disk1-call ок</code> и <code>mark mirror.disk2-call ок</code>. Пока идёт синхронизация, повторяйте <code>mirror</code>. Не запускайте <code>auto</code>, пока диск вынут. Итог в строке <code>mirror.summary</code>.</p>
    </div>
  </details>
  <details class="block">
    <summary>Подключение портала (portal)</summary>
    <div class="inner">
      <p>Нужен TPM 2.0. Получите код командой <code>sudo nida-onboard connect</code>, откройте на портале <code>/add</code> и нажмите «Подключить». Запустите <code>portal</code>, перезагрузите бокс и запустите снова. Скрипт до 5 минут ждёт туннель <code>wg-box</code>.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh --lang ru portal --out /mnt/usb-bak/prod-check", c, d)}
    </div>
  </details>
  <details class="block" open>
    <summary>Отключение питания (powercut)</summary>
    <div class="inner">
      <p>Между циклами выдёргивайте питание. Скрипт питание не снимает. Повторный запуск без перезагрузки цикл не засчитывает. Если цикл дал FAIL, остановите серию.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh --lang ru powercut --out /mnt/usb-bak/prod-check", c, d)}
      <p>По умолчанию 10 циклов. На цикле 1, на середине и в конце скрипт спрашивает вход в веб прежним паролем.</p>
    </div>
  </details>
  <details class="block">
    <summary>Обновление и откат АТС</summary>
    <div class="inner">
      <p>Нужен подписанный пакет и файл <code>.asc</code>. Не запускайте <code>ota</code> на боевой площадке без согласованного простоя.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh --lang ru ota /mnt/ota-usb/nida-update-ПАКЕТ.tar --out /mnt/usb-bak/prod-check", c, d)}
      <p>Сначала проверяется отказ битой подписи со строкой <code>GPG-подпись пакета НЕВЕРНА</code>, затем штатный <code>nida-update</code>.</p>
      {cmd('sudo bash /tmp/prod-readiness-check.sh --lang ru mark ota.post-update-call ок "голос в обе стороны, образ новый" --out /mnt/usb-bak/prod-check', c, d)}
      {cmd("sudo bash /tmp/prod-readiness-check.sh --lang ru rollback pre-update --out /mnt/usb-bak/prod-check", c, d)}
      <p>Скрипт берёт последний снапшот <code>pre-update</code> и проверяет все четыре его части. Если чего-то нет, откат не начинается.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh --lang ru post-rollback --out /mnt/usb-bak/prod-check", c, d)}
      {cmd('sudo bash /tmp/prod-readiness-check.sh --lang ru mark ota.rollback ок "голос есть, прежняя конфигурация на месте" --out /mnt/usb-bak/prod-check', c, d)}
      <p>После отката закрывайте именно <code>mark ota.rollback</code>. Отметка <code>ota.rollback-call</code> эту строку не закрывает.</p>
    </div>
  </details>
  <details class="block">
    <summary>Бэкап и восстановление данных</summary>
    <div class="inner">
      {cmd("sudo bash /tmp/prod-readiness-check.sh --lang ru backup /mnt/usb-bak --out /mnt/usb-bak/prod-check", c, d)}
      <p><code>restore-data</code> принимает каталог бэкапа. Имя выглядит как <code>nida-backup-HOST-ДАТА.tar.zst</code>: это папка, внутри лежит <code>data.tar.zst</code>. Команда распаковывает только данные АТС. Текущие номера, история и настройки, которых нет в бэкапе, пропадут. Для продолжения введите <code>RESTORE</code>.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh --lang ru restore-data /mnt/usb-bak/nida-backup-HOST-ДАТА.tar.zst --out /mnt/usb-bak/prod-check", c, d)}
      <p>Имя каталога возьмите из вывода <code>backup</code> или из <code>last-backup-dir.txt</code> в <code>--out</code>.</p>
    </div>
  </details>
  <details class="block">
    <summary>Длительный прогон soak</summary>
    <div class="inner">
      <p>По умолчанию 72 часа с интервалом 600 секунд. Нагрузку звонками создаёте вы.</p>
      {cmd("sudo nohup bash /tmp/prod-readiness-check.sh --lang ru soak --hours 72 --interval 600 --out /mnt/usb-bak/prod-check > /mnt/usb-bak/prod-check/soak-run.log 2>&1 &", c, d)}
      {cmd("sudo bash /tmp/prod-readiness-check.sh --lang ru soak-eval --out /mnt/usb-bak/prod-check", c, d)}
    </div>
  </details>
</section>

<section class="step" id="fail">
  <h2>Если команда не проходит</h2>
  <table>
    <thead><tr><th>Что видите</th><th>Что сделать</th></tr></thead>
    <tbody>
      <tr><td><code>sha256sum</code> не дал OK</td><td>Скачайте скрипт заново и снова сверьте сумму.</td></tr>
      <tr><td>субкоманда требует root</td><td>Запустите через <code>sudo</code>.</td></tr>
      <tr><td>USB не смонтирована</td><td>Смонтируйте USB в ту же точку и повторите команду.</td></tr>
      <tr><td>mark: статус должен быть ok, no, skip, ок, нет или пропуск</td><td>Передайте один из этих статусов.</td></tr>
      <tr><td>ota: нет файла подписи</td><td>Положите <code>.asc</code> рядом с пакетом.</td></tr>
      <tr><td>нужен терминал</td><td>Запустите <code>ssh -t</code> или добавьте <code>--yes</code>.</td></tr>
      <tr><td>restore-data: каталог бэкапа невалиден</td><td>Укажите каталог после успешного <code>backup</code>, не отдельный файл.</td></tr>
      <tr><td>Отменено</td><td>Введите <code>RESTORE</code> целиком или передайте <code>--yes</code>.</td></tr>
      <tr><td>Вердикт ТРЕБУЕТСЯ ПОДТВЕРЖДЕНИЕ</td><td>Выполните звонки и вход по SSH, затем <code>mark</code>.</td></tr>
      <tr><td>Вердикт ПРОВАЛ: есть FAIL</td><td>Откройте ID в скобках. Не закрывайте пункт через <code>mark ок</code>.</td></tr>
    </tbody>
  </table>
</section>

<section class="step" id="ref">
  <h2>Справка</h2>
  <p>На боксе: <code>bash prod-readiness-check.sh --lang ru --help</code>. Без субкоманды скрипт выполняет <code>auto</code>.</p>
  <table>
    <thead><tr><th>Субкоманда</th><th>Root</th><th>Что остаётся человеку</th></tr></thead>
    <tbody>
      <tr><td><code>auto</code></td><td>да</td><td>Закрыть три ручных теста</td></tr>
      <tr><td><code>mark</code></td><td>нет</td><td>Сначала выполнить само действие</td></tr>
      <tr><td><code>mirror</code></td><td>да</td><td>Вынимать и возвращать диски, звонить</td></tr>
      <tr><td><code>portal</code></td><td>да</td><td>Подтвердить код на портале, перезагрузить бокс</td></tr>
      <tr><td><code>powercut</code></td><td>да</td><td>Выдернуть питание между циклами</td></tr>
      <tr><td><code>ota</code> / <code>rollback</code></td><td>да</td><td>Звонок после обновления и после отката</td></tr>
      <tr><td><code>backup</code> / <code>restore-data</code></td><td>да</td><td>Смонтировать USB, проверить веб</td></tr>
      <tr><td><code>soak</code></td><td>да</td><td>Нагрузка звонками</td></tr>
      <tr><td><code>report</code></td><td>нет</td><td>Только читает отчёт</td></tr>
    </tbody>
  </table>
</section>
"""


def en_body(p):
    c, d, img = p["copy"], p["copied"], p["img"]
    return f"""
<section class="step" id="s1">
  <h2><span class="num">1</span>Download the script and check the hash</h2>
  <p>File: <a href="{SCRIPT}">prod-readiness-check.sh</a>. On a laptop with network access:</p>
  {cmd(f'''curl -fsSL {SCRIPT} -o prod-readiness-check.sh
echo "{SHA}  prod-readiness-check.sh" | sha256sum -c''', c, d)}
  <p>The second command must print <code>prod-readiness-check.sh: OK</code>. If the hash does not match, do not copy the file to the box. Download it again.</p>
  {shot(f"{img}/01-download-and-hash.png", "Download and SHA256 check", "Laptop run. After sha256sum -c the line should read prod-readiness-check.sh: OK.")}
  <p>Copy the verified file to the box. Use <code>USER@IP</code>, for example <code>admin@192.168.1.10</code>.</p>
  {cmd("scp prod-readiness-check.sh USER@IP:/tmp/", c, d)}
</section>

<section class="step" id="s2">
  <h2><span class="num">2</span>Choose the --out directory</h2>
  <p>Every subcommand writes to one directory. The default is <code>./prod-readiness</code>. Use the same path on every run.</p>
  <p>For a short baseline check with no reboots, a directory on the box is enough:</p>
  {cmd("--out /tmp/prod-check", c, d)}
  <p>If you will run <code>powercut</code>, <code>mirror</code>, <code>portal</code>, or <code>rollback</code>, put <code>--out</code> on a mounted USB. <code>nida-rollback</code> rolls back the root subvolume. Files that appeared in <code>/tmp</code> and <code>/home</code> after the snapshot disappear.</p>
  <p>Check the partition with <code>lsblk</code>.</p>
  {cmd("sudo mkdir -p /mnt/usb-bak\nsudo mount /dev/sdX1 /mnt/usb-bak", c, d)}
  {cmd("--out /mnt/usb-bak/prod-check", c, d)}
  <p>If the path starts with <code>/mnt/</code> or <code>/media/</code>, the script checks that the USB is mounted. Otherwise it exits with code <code>3</code> and does not write the report to the root disk.</p>
  {shot(f"{img}/05-out-on-usb.png", "--out on USB", "USB mount point, with --out inside that path.")}
  <p>Run <code>auto</code> into the same <code>--out</code> before the first <code>powercut</code>. When <code>auto</code> finds raid1, it creates <code>mirror.expected</code>.</p>
</section>

<section class="step" id="s3">
  <h2><span class="num">3</span>Run the automatic checks</h2>
  <p>You need SSH with <code>sudo</code> and a terminal (<code>ssh -t</code>). Without <code>sudo</code> the script prints that <code>auto</code> requires root and exits with code <code>1</code>.</p>
  {cmd("ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh auto --out /tmp/prod-check'", c, d)}
  <p>On a mirrored box, add <code>--expect-mirror</code>. Missing raid1 then gives <code>FAIL</code> on <code>mirror.layout</code>. A degraded mirror, for example with one disk missing, gives <code>FAIL</code> even without the flag. On a single-disk box without that flag and without <code>mirror.expected</code>, the row gets <code>SKIP</code>.</p>
  {cmd("ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh auto --expect-mirror --out /tmp/prod-check'", c, d)}
  <p><code>auto</code> does not change OS configuration. The three manual tests stay <code>PENDING</code> until you mark them. Exit code <code>1</code> is set only on <code>FAIL</code>.</p>
  {shot(f"{img}/02-auto-run.png", "auto run", "Sample output. This is not a live-box capture. Statuses and the Verdict line.")}
  <p>To answer in the terminal right after <code>auto</code>, add <code>--interactive</code>.</p>
  {cmd("ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh auto --interactive --out /tmp/prod-check'", c, d)}
</section>

<section class="step" id="s4">
  <h2><span class="num">4</span>Close the three manual tests</h2>
  <p>The script does not place calls and does not log in over SSH.</p>
  <p><strong>voice.test-call.</strong> Two internal numbers, for example 101 and 102. Two-way audio and a CDR row.</p>
  <p><strong>voice.aes-gcm-call.</strong> AES-GCM first in SRTP. You need two-way audio. This call must not produce <code>Could not set SRTP policies</code>. If there is no audio, mark <code>no</code>.</p>
  <p><strong>sec.ssh-login.</strong> Log in from the laptop as a normal user. Root SSH is already checked by <code>auto</code>.</p>
  {cmd("ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh mark voice.test-call ok \"call 101-102, two-way audio, CDR row\" --out /tmp/prod-check'\nssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh mark voice.aes-gcm-call ok \"AES-GCM first, two-way audio\" --out /tmp/prod-check'\nssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh mark sec.ssh-login ok \"login from the laptop succeeded\" --out /tmp/prod-check'", c, d)}
  {shot(f"{img}/04-mark-manual.png", "Mark manual tests", "voice.test-call, voice.aes-gcm-call, and sec.ssh-login should be OK.")}
  <p>Instead of <code>ok</code> you can pass <code>no</code> or <code>skip</code>. Russian <code>ок</code>, <code>нет</code>, and <code>пропуск</code> are also accepted. Then download the report directory:</p>
  {cmd("scp -r USER@IP:/tmp/prod-check ./prod-check-report", c, d)}
</section>

<section class="step" id="s5">
  <h2><span class="num">5</span>Read the report and decide</h2>
  <p>Open <code>report.md</code>. The top of the file is the verdict for checks that already ran. The same summary is in <code>report.json</code>.</p>
  {shot(f"{img}/03-report-verdict.png", "Verdict in report.md", "The verdict and the scenarios that have not been run yet.")}
  <div class="verdicts">
    <div class="verdict fail"><strong>FAIL: checks failed (...)</strong>Do not accept the box. Do not close the failed item with <code>mark ok</code>.</div>
    <div class="verdict pend"><strong>MANUAL TESTS NEED CONFIRMATION (...)</strong>Return to step 4.</div>
    <div class="verdict pend"><strong>UNFINISHED TESTS (...); no FAIL</strong>Finish soak, OTA, or powercut, or record that the scenario is outside this decision.</div>
    <div class="verdict ok"><strong>All executed checks on the installed OS passed</strong>Open the list of scenarios that were not run. This verdict does not close soak or rollback if they were not run.</div>
  </div>
  {cmd("ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh report --out /tmp/prod-check'", c, d)}
</section>

<section class="step" id="s6">
  <h2><span class="num">6</span>Extra scenarios</h2>
  <p>Pass the same <code>--out</code> in every command. Except for <code>mark</code>, <code>soak-eval</code>, and <code>report</code>, these subcommands require root.</p>
  <details class="block">
    <summary>Calls through the carrier</summary>
    <div class="inner">
      <p>Set up the carrier trunk. Call the PBX number from an external phone and call back. Both calls need two-way audio. If there is no trunk, mark <code>skip</code> with a reason.</p>
      {cmd('sudo bash /tmp/prod-readiness-check.sh mark voice.trunk-in ok "two-way audio" --out /mnt/usb-bak/prod-check\nsudo bash /tmp/prod-readiness-check.sh mark voice.trunk-out ok "two-way audio" --out /mnt/usb-bak/prod-check', c, d)}
    </div>
  </details>
  <details class="block">
    <summary>Removing mirror disks (mirror)</summary>
    <div class="inner">
      <p>Remove and return disks only when the box is shut down. Run the same command at each step: before you start, after booting without the first disk, and after returning it. Then repeat for the second disk.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh mirror --out /mnt/usb-bak/prod-check", c, d)}
      <p>Mark the calls with <code>mark mirror.disk1-call ok</code> and <code>mark mirror.disk2-call ok</code>. Repeat <code>mirror</code> while syncing. Do not run <code>auto</code> while a disk is out. The result is in <code>mirror.summary</code>.</p>
    </div>
  </details>
  <details class="block">
    <summary>Portal connection (portal)</summary>
    <div class="inner">
      <p>TPM 2.0 is required. Get the code with <code>sudo nida-onboard connect</code>, open <code>/add</code> on the portal, and press Connect. Run <code>portal</code>, reboot the box, and run it again. The script waits up to 5 minutes for the <code>wg-box</code> tunnel.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh portal --out /mnt/usb-bak/prod-check", c, d)}
    </div>
  </details>
  <details class="block" open>
    <summary>Power cut (powercut)</summary>
    <div class="inner">
      <p>Unplug power between cycles. The script does not cut power itself. A repeated run without a reboot does not count as a cycle. If a cycle gives FAIL, stop the series.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh powercut --out /mnt/usb-bak/prod-check", c, d)}
      <p>The default series is 10 cycles. On cycle 1, the middle cycle, and the last cycle the script asks about web login with the previous password.</p>
    </div>
  </details>
  <details class="block">
    <summary>PBX update and rollback</summary>
    <div class="inner">
      <p>You need a signed package and a <code>.asc</code> file. Do not run <code>ota</code> on a production site without an agreed outage window.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh ota /mnt/ota-usb/nida-update-PACKAGE.tar --out /mnt/usb-bak/prod-check", c, d)}
      <p>The script first checks that a bad signature is rejected with <code>GPG-подпись пакета НЕВЕРНА</code>, then runs stock <code>nida-update</code>.</p>
      {cmd('sudo bash /tmp/prod-readiness-check.sh mark ota.post-update-call ok "two-way audio, image is new" --out /mnt/usb-bak/prod-check', c, d)}
      {cmd("sudo bash /tmp/prod-readiness-check.sh rollback pre-update --out /mnt/usb-bak/prod-check", c, d)}
      <p>The script picks the latest <code>pre-update</code> snapshot and checks all four of its parts. If anything is missing, rollback does not start.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh post-rollback --out /mnt/usb-bak/prod-check", c, d)}
      {cmd('sudo bash /tmp/prod-readiness-check.sh mark ota.rollback ok "audio present, previous configuration is in place" --out /mnt/usb-bak/prod-check', c, d)}
      <p>After rollback, close <code>mark ota.rollback</code>. The <code>ota.rollback-call</code> mark does not close that row.</p>
    </div>
  </details>
  <details class="block">
    <summary>Backup and data restore</summary>
    <div class="inner">
      {cmd("sudo bash /tmp/prod-readiness-check.sh backup /mnt/usb-bak --out /mnt/usb-bak/prod-check", c, d)}
      <p><code>restore-data</code> takes the backup directory. The name looks like <code>nida-backup-HOST-DATE.tar.zst</code>: it is a folder, and <code>data.tar.zst</code> sits inside it. The command unpacks only PBX data. Numbers, history, and settings that are not in the backup disappear. Type <code>RESTORE</code> to continue.</p>
      {cmd("sudo bash /tmp/prod-readiness-check.sh restore-data /mnt/usb-bak/nida-backup-HOST-DATE.tar.zst --out /mnt/usb-bak/prod-check", c, d)}
      <p>Take the directory name from the <code>backup</code> output or from <code>last-backup-dir.txt</code> in <code>--out</code>.</p>
    </div>
  </details>
  <details class="block">
    <summary>Long soak run</summary>
    <div class="inner">
      <p>The default is 72 hours with a 600-second interval. You create the call load.</p>
      {cmd("sudo nohup bash /tmp/prod-readiness-check.sh soak --hours 72 --interval 600 --out /mnt/usb-bak/prod-check > /mnt/usb-bak/prod-check/soak-run.log 2>&1 &", c, d)}
      {cmd("sudo bash /tmp/prod-readiness-check.sh soak-eval --out /mnt/usb-bak/prod-check", c, d)}
    </div>
  </details>
</section>

<section class="step" id="fail">
  <h2>If a command fails</h2>
  <table>
    <thead><tr><th>What you see</th><th>What to do</th></tr></thead>
    <tbody>
      <tr><td><code>sha256sum</code> did not print OK</td><td>Download the script again and check the hash.</td></tr>
      <tr><td>subcommand requires root</td><td>Run with <code>sudo</code>.</td></tr>
      <tr><td>USB is not mounted</td><td>Mount the USB at the same point and repeat the command.</td></tr>
      <tr><td>mark: status must be ok, no, or skip</td><td>Pass <code>ok</code>, <code>no</code>, or <code>skip</code>. Russian <code>ок</code>, <code>нет</code>, and <code>пропуск</code> are also accepted.</td></tr>
      <tr><td>ota: signature file is missing</td><td>Put <code>.asc</code> next to the package.</td></tr>
      <tr><td>a terminal is required</td><td>Use <code>ssh -t</code> or add <code>--yes</code>.</td></tr>
      <tr><td>restore-data: backup directory is invalid</td><td>Pass the directory from a successful <code>backup</code>, not a single file.</td></tr>
      <tr><td>Cancelled</td><td>Type <code>RESTORE</code> in full, or pass <code>--yes</code>.</td></tr>
      <tr><td>Verdict MANUAL TESTS NEED CONFIRMATION</td><td>Place the calls and the SSH login, then <code>mark</code>.</td></tr>
      <tr><td>Verdict FAIL: checks failed</td><td>Open the IDs in parentheses. Do not close the item with <code>mark ok</code>.</td></tr>
    </tbody>
  </table>
</section>

<section class="step" id="ref">
  <h2>Reference</h2>
  <p>On the box: <code>bash prod-readiness-check.sh --help</code>. With no subcommand the script runs <code>auto</code>.</p>
  <table>
    <thead><tr><th>Subcommand</th><th>Root</th><th>What a person still does</th></tr></thead>
    <tbody>
      <tr><td><code>auto</code></td><td>yes</td><td>Close the three manual tests</td></tr>
      <tr><td><code>mark</code></td><td>no</td><td>Do the action first</td></tr>
      <tr><td><code>mirror</code></td><td>yes</td><td>Remove and return disks, make calls</td></tr>
      <tr><td><code>portal</code></td><td>yes</td><td>Confirm the code on the portal, reboot the box</td></tr>
      <tr><td><code>powercut</code></td><td>yes</td><td>Unplug power between cycles</td></tr>
      <tr><td><code>ota</code> / <code>rollback</code></td><td>yes</td><td>Call after update and after rollback</td></tr>
      <tr><td><code>backup</code> / <code>restore-data</code></td><td>yes</td><td>Mount the USB, check the web UI</td></tr>
      <tr><td><code>soak</code></td><td>yes</td><td>Call load</td></tr>
      <tr><td><code>report</code></td><td>no</td><td>Reads the report only</td></tr>
    </tbody>
  </table>
</section>
"""


def page(key):
    p = PAGES[key]
    body = ru_body(p) if key == "ru" else en_body(p)
    chips = "".join(f'<span class="chip">{c}</span>' for c in p["chips"])
    rail = "".join(f'<a href="#{i}">{label}</a>' for i, label in p["rail"])
    current_ru = ' aria-current="page"' if key == "ru" else ""
    current_en = ' aria-current="page"' if key == "en" else ""
    return f"""<!DOCTYPE html>
<html lang="{p['lang']}">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
  <title>{p['title']}</title>
  <link rel="stylesheet" href="app.css?v={CACHE}">
</head>
<body>
  <div class="progress" aria-hidden="true"><span></span></div>
  <header class="top">
    <a href="index.html"><img src="assets/nida-wordmark-on-dark.svg" alt="Nida"></a>
    <div class="top-actions">
      <a class="lang" href="ru.html"{current_ru}>RU</a>
      <a class="lang" href="en.html"{current_en}>EN</a>
      <a class="ghost" href="{p['wiki']}">{p['wiki_label']}</a>
    </div>
  </header>
  <section class="hero">
    <div class="hero-inner">
      <h1>{p['h1']}</h1>
      <p>{p['lead']}</p>
      <div class="hero-meta">{chips}</div>
    </div>
  </section>
  <div class="layout">
    <nav class="rail" aria-label="steps">{rail}</nav>
    <main>
      <p class="note">{p['note']}</p>
      {body}
    </main>
  </div>
  <p class="footer">Nida OS · https://github.com/vlanit-com/nida-os · SHA256 {SHA}</p>
  <script src="app.js?v={CACHE}"></script>
</body>
</html>
"""


def chooser():
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
  <title>Nida OS prod check</title>
  <link rel="stylesheet" href="app.css?v={CACHE}">
</head>
<body class="chooser">
  <div class="chooser-card">
    <img src="assets/nida-wordmark-on-dark.svg" alt="Nida" height="36">
    <h1>Check before production</h1>
    <p>English how-to matches the default script. Russian how-to uses <code>--lang&nbsp;ru</code>.</p>
    <div class="choices">
      <a class="choice" href="en.html"><b>English</b>Script UI in English.</a>
      <a class="choice" href="ru.html"><b>Русский</b>Скрипт с <code>--lang&nbsp;ru</code>.</a>
    </div>
  </div>
</body>
</html>
"""


def main():
    (ROOT / "index.html").write_text(chooser(), encoding="utf-8")
    (ROOT / "ru.html").write_text(page("ru"), encoding="utf-8")
    (ROOT / "en.html").write_text(page("en"), encoding="utf-8")
    print("wrote", ROOT / "index.html")
    print("wrote", ROOT / "ru.html")
    print("wrote", ROOT / "en.html")


if __name__ == "__main__":
    main()
