#!/usr/bin/env bash
# prod-readiness-check.sh: check an already INSTALLED Nida OS box.
# Language: --lang en|ru (default en). See --help.
set -uo pipefail

PROG="$(basename "$0")"
CMD=""

OUT="${PROD_CHECK_OUT:-./prod-readiness}"
FS_ROOT="${NIDA_CHECK_ROOT:-}"
INTERACTIVE=0
EXPECT_MIRROR=0
HOURS=72
INTERVAL=600
CYCLES=""
ASSUME_YES=0
POS1=""
POS2=""
MARK_NOTE=""
WANT_HELP=0

# UI language: --lang en|ru, or PROD_CHECK_LANG. Default: en.
# Last explicit choice is stored in --out/lang so later report runs keep it.
LANG_UI="en"
LANG_FROM_CLI=0

normalize_lang() {
    case "${1:-}" in
        ru|RU|ru_RU|ru_RU.UTF-8|russian) printf 'ru' ;;
        en|EN|en_US|en_US.UTF-8|english|"") printf 'en' ;;
        *) printf '' ;;
    esac
}

t() {
    local key="$1"; shift || true
    local fmt=""
    case "$LANG_UI:$key" in
        en:need_root) fmt='%s: subcommand %s requires root (run with sudo)' ;;
        ru:need_root) fmt='%s: субкоманда %s требует root (запустите через sudo)' ;;
        en:unknown_flag) fmt='%s: unknown flag %s' ;;
        ru:unknown_flag) fmt='%s: неизвестный флаг %s' ;;
        en:extra_arg) fmt='%s: extra argument %s' ;;
        ru:extra_arg) fmt='%s: лишний аргумент %s' ;;
        en:usb_not_mounted) fmt='%s: %s is on the root filesystem; USB is not mounted' ;;
        ru:usb_not_mounted) fmt='%s: %s лежит на корневой ФС; USB не смонтирована' ;;
        en:unknown_cmd) fmt='%s: unknown subcommand %s (see --help)' ;;
        ru:unknown_cmd) fmt='%s: неизвестная субкоманда %s (см. --help)' ;;
        en:bad_lang) fmt='%s: --lang must be en or ru' ;;
        ru:bad_lang) fmt='%s: --lang должен быть en или ru' ;;
        en:need_out) fmt='--out requires a path' ;;
        ru:need_out) fmt='--out требует путь' ;;
        en:need_hours) fmt='--hours requires a number' ;;
        ru:need_hours) fmt='--hours требует число' ;;
        en:need_interval) fmt='--interval requires seconds' ;;
        ru:need_interval) fmt='--interval требует секунды' ;;
        en:need_cycles) fmt='--cycles requires a number' ;;
        ru:need_cycles) fmt='--cycles требует число' ;;
        en:cycles_invalid) fmt='--cycles: integer > 0' ;;
        ru:cycles_invalid) fmt='--cycles: целое > 0' ;;
        en:hours_invalid) fmt='--hours: integer > 0' ;;
        ru:hours_invalid) fmt='--hours: целое > 0' ;;
        en:interval_invalid) fmt='--interval: integer seconds > 0' ;;
        ru:interval_invalid) fmt='--interval: целое секунд > 0' ;;
        en:note_prompt) fmt='  Comment (optional, Enter to skip): ' ;;
        ru:note_prompt) fmt='  Комментарий (необязательно, Enter — пропустить): ' ;;
        en:mark_prompt) fmt='  Mark [ok / no / skip]: ' ;;
        ru:mark_prompt) fmt='  Отметка [ok / no / skip / ок / нет / пропуск]: ' ;;
        en:mark_retry) fmt='  Enter ok, no, or skip' ;;
        ru:mark_retry) fmt='  Введите ok, no, skip, ок, нет или пропуск' ;;
        en:pending_manual) fmt='not confirmed (manual test: %s)' ;;
        ru:pending_manual) fmt='не подтверждено (ручной тест: %s)' ;;
        en:confirmed_manual) fmt='confirmed by the operator on the installed OS' ;;
        ru:confirmed_manual) fmt='подтверждено оператором на установленной ОС' ;;
        en:operator_fail) fmt='operator: %s' ;;
        ru:operator_fail) fmt='оператор: %s' ;;
        en:operator_skip) fmt='operator: %s' ;;
        ru:operator_skip) fmt='оператор: %s' ;;
        en:failed_word) fmt='failed' ;;
        ru:failed_word) fmt='провалено' ;;
        en:no_reason) fmt='no reason given' ;;
        ru:no_reason) fmt='без причины' ;;
        en:mark_need_id) fmt='mark: specify a check id (for example voice.aes-gcm-call)' ;;
        ru:mark_need_id) fmt='mark: укажите id проверки (например voice.aes-gcm-call)' ;;
        en:mark_bad_status) fmt='mark: status must be ok, no, or skip' ;;
        ru:mark_bad_status) fmt='mark: статус должен быть ok, no, skip, ок, нет или пропуск' ;;
        en:marked_by_op) fmt='marked by the operator' ;;
        ru:marked_by_op) fmt='отмечено оператором' ;;
        en:img_unknown) fmt='unknown' ;;
        ru:img_unknown) fmt='не-определён' ;;
        en:os_info_title) fmt='Installed system facts' ;;
        ru:os_info_title) fmt='Сведения об установленной системе' ;;
        en:os_info_detail) fmt='%s (%s); PBX image: %s; uptime: %s' ;;
        ru:os_info_detail) fmt='%s (%s); образ АТС: %s; uptime: %s' ;;
        en:doctor_title) fmt='nida-doctor has no FAIL' ;;
        ru:doctor_title) fmt='nida-doctor без FAIL' ;;
        en:doctor_fail_detail) fmt='FAIL=%s, WARN=%s (lists in doctor-failures.txt)' ;;
        ru:doctor_fail_detail) fmt='FAIL=%s, WARN=%s (списки в doctor-failures.txt)' ;;
        en:doctor_ok_detail) fmt='FAIL=0, WARN=%s' ;;
        ru:doctor_ok_detail) fmt='FAIL=0, WARN=%s' ;;
        en:doctor_json_bad) fmt='nida-doctor --json did not return valid JSON (see doctor-stderr.log)' ;;
        ru:doctor_json_bad) fmt='nida-doctor --json не вернул валидный JSON (см. doctor-stderr.log)' ;;
        en:doctor_pair) fmt='doctor check %s -> %s' ;;
        ru:doctor_pair) fmt='проверка doctor %s → %s' ;;
        en:title_image_pin) fmt='PBX image matches the pin' ;;
        ru:title_image_pin) fmt='Образ АТС по пину' ;;
        en:title_timezone) fmt='Timezone is set' ;;
        ru:title_timezone) fmt='Часовой пояс задан' ;;
        en:title_ntp) fmt='NTP is synchronized' ;;
        ru:title_ntp) fmt='NTP синхронизирован' ;;
        en:title_disk) fmt='Free disk space' ;;
        ru:title_disk) fmt='Свободное место на дисках' ;;
        en:title_root_ssh) fmt='Root SSH login is denied' ;;
        ru:title_root_ssh) fmt='Вход root по SSH запрещён' ;;
        en:title_nft_policy) fmt='nftables policy is DROP' ;;
        ru:title_nft_policy) fmt='Политика nftables DROP' ;;
        en:title_dns) fmt='Wizard DNS inside the container' ;;
        ru:title_dns) fmt='DNS мастера в контейнере' ;;
        en:title_resolve) fmt='Name resolution works' ;;
        ru:title_resolve) fmt='Разрешение имён работает' ;;
        en:portal_doctor_title) fmt='Doctor onboarding checks' ;;
        ru:portal_doctor_title) fmt='Проверки онбординга doctor' ;;
        en:web_title) fmt='PBX is active and answers HTTPS' ;;
        ru:web_title) fmt='АТС активна и отвечает по HTTPS' ;;
        en:web_ok) fmt='service active, local code %s' ;;
        ru:web_ok) fmt='служба активна, локальный код %s' ;;
        en:web_bad_code) fmt='service active, but HTTP code %s' ;;
        ru:web_bad_code) fmt='служба активна, но HTTP код %s' ;;
        en:web_inactive) fmt='mikopbx service is not active' ;;
        ru:web_inactive) fmt='служба mikopbx не активна' ;;
        en:tz_file_title) fmt='File /etc/timezone' ;;
        ru:tz_file_title) fmt='Файл /etc/timezone' ;;
        en:api_title) fmt='PBX API on loopback is root-only' ;;
        ru:api_title) fmt='API АТС на loopback только для root' ;;
        en:api_fail) fmt='root=%s, nobody=%s (expected 200 and !=200)' ;;
        ru:api_fail) fmt='root=%s, nobody=%s (ожидалось 200 и !=200)' ;;
        en:nft_lo_title) fmt='Drop rule for ports 80/443 on lo' ;;
        ru:nft_lo_title) fmt='Правило закрытия портов 80/443 на lo' ;;
        en:nft_lo_ok) fmt='drop rule for skuid != 0 is present' ;;
        ru:nft_lo_ok) fmt='правило drop для skuid != 0 присутствует' ;;
        en:nft_lo_fail) fmt='drop rule for skuid != 0 was not found' ;;
        ru:nft_lo_fail) fmt='правило drop для skuid != 0 не найдено' ;;
        en:ports_title) fmt='No DB or Podman API ports open externally' ;;
        ru:ports_title) fmt='Нет открытых наружу портов БД и Podman API' ;;
        en:ports_ok) fmt='no forbidden ports; external listeners: %s' ;;
        ru:ports_ok) fmt='запрещённых портов нет; внешние слушатели: %s' ;;
        en:ports_fail) fmt='a DB/Podman API port is open, see ss-tulpn.txt' ;;
        ru:ports_fail) fmt='открыт порт БД/Podman API, см. ss-tulpn.txt' ;;
        en:db_title) fmt='PBX database permissions are closed' ;;
        ru:db_title) fmt='Права на базу АТС закрыты' ;;
        en:db_ok) fmt='directories 0700, mikopbx.db* has no group/other bits, nobody cannot read' ;;
        ru:db_ok) fmt='каталоги 0700, у mikopbx.db* нет group/other прав, nobody не читает' ;;
        en:db_fail) fmt='mode_rc=%s, nobody=%s' ;;
        ru:db_fail) fmt='rc режимов=%s, nobody=%s' ;;
        en:pw_title) fmt='PBX password is absent from the system journal' ;;
        ru:pw_title) fmt='Пароль АТС отсутствует в системном журнале' ;;
        en:pw_ok) fmt='doctor=%s, direct value search: not found' ;;
        ru:pw_ok) fmt='doctor=%s, прямой поиск значения: не найден' ;;
        en:pw_fail) fmt='doctor=%s, found in logs: %s' ;;
        ru:pw_fail) fmt='doctor=%s, найден в логах: %s' ;;
        en:timer_title) fmt='Scheduled doctor is running' ;;
        ru:timer_title) fmt='Периодический doctor работает' ;;
        en:timer_ok) fmt='schedule enabled, doctor-last.json age %s s' ;;
        ru:timer_ok) fmt='расписание включено, возраст doctor-last.json %s с' ;;
        en:timer_warn) fmt='sched=%s, json age=%s s' ;;
        ru:timer_warn) fmt='sched=%s, возраст json=%s с' ;;
        en:timer_missing) fmt='doctor-last.json is missing or invalid' ;;
        ru:timer_missing) fmt='doctor-last.json не создан или битый' ;;
        en:debug_title) fmt='Diagnostic archive has no secrets' ;;
        ru:debug_title) fmt='Диагностический архив без секретов' ;;
        en:debug_ok) fmt='nida-debug.tar.gz built and independently checked' ;;
        ru:debug_ok) fmt='nida-debug.tar.gz собран и независимо проверен' ;;
        en:debug_fail) fmt='build_rc=%s, leak_check=%s' ;;
        ru:debug_fail) fmt='rc сборки=%s, leak_check=%s' ;;
        en:debug_missing) fmt='nida-debug was not found' ;;
        ru:debug_missing) fmt='nida-debug не найден' ;;
        en:btrfs_title) fmt='No Btrfs device errors' ;;
        ru:btrfs_title) fmt='Ошибок устройств Btrfs нет' ;;
        en:btrfs_ok) fmt='sum of error counters = 0' ;;
        ru:btrfs_ok) fmt='сумма счётчиков ошибок = 0' ;;
        en:btrfs_fail) fmt='sum of error counters = %s' ;;
        ru:btrfs_fail) fmt='сумма счётчиков ошибок = %s' ;;
        en:mirror_title) fmt='Volumes are raid1' ;;
        ru:mirror_title) fmt='Тома в raid1' ;;
        en:mirror_ok) fmt='lv_layout contains raid1' ;;
        ru:mirror_ok) fmt='lv_layout содержит raid1' ;;
        en:mirror_fail) fmt='mirror expected, raid1 not found' ;;
        ru:mirror_fail) fmt='ожидалось зеркало, raid1 не найден' ;;
        en:mirror_degraded) fmt='mirror degraded, lv_health_status: %s' ;;
        ru:mirror_degraded) fmt='зеркало деградировано, lv_health_status: %s' ;;
        en:mirror_skip) fmt='raid1 not found (single-disk box)' ;;
        ru:mirror_skip) fmt='raid1 не обнаружен (однодисковый бокс)' ;;
        en:srtp_title) fmt='No SRTP policies errors in logs' ;;
        ru:srtp_title) fmt='В логах нет ошибок SRTP policies' ;;
        en:srtp_ok) fmt='0 matches' ;;
        ru:srtp_ok) fmt='0 совпадений' ;;
        en:srtp_warn) fmt='found %s lines over all time; the voice.aes-gcm-call test decides' ;;
        ru:srtp_warn) fmt='найдено %s строк за всё время; решает тестовый звонок voice.aes-gcm-call' ;;
        en:tpm_title) fmt='TPM 2.0 is usable' ;;
        ru:tpm_title) fmt='TPM 2.0 пригоден' ;;
        en:tpm_fail) fmt='TPM 2.0 is present, but usable != true' ;;
        ru:tpm_fail) fmt='TPM 2.0 есть, но usable != true' ;;
        en:tpm_bad) fmt='cannot read tpm.json' ;;
        ru:tpm_bad) fmt='не удалось прочитать tpm.json' ;;
        en:tpm_none) fmt='no TPM 2.0 on this box' ;;
        ru:tpm_none) fmt='на этом боксе нет TPM 2.0' ;;
        en:tpm_skip) fmt='tpm.json was not created' ;;
        ru:tpm_skip) fmt='tpm.json не создан' ;;
        en:sign_title) fmt='Portal signing key is in the image' ;;
        ru:sign_title) fmt='Ключ подписи портала в образе' ;;
        en:sign_ok) fmt='portal-signing-keys.json is present and valid' ;;
        ru:sign_ok) fmt='portal-signing-keys.json присутствует и валиден' ;;
        en:sign_fail) fmt='portal is connected, but the key is missing; settings signatures are not checked' ;;
        ru:sign_fail) fmt='портал подключён, но ключа нет; подпись настроек не проверяется' ;;
        en:sign_skip) fmt='portal is not connected' ;;
        ru:sign_skip) fmt='портал не подключён' ;;
        en:wg_title) fmt='wg-box tunnel handshake is fresh' ;;
        ru:wg_title) fmt='Handshake туннеля wg-box свежий' ;;
        en:wg_ok) fmt='%s s ago' ;;
        ru:wg_ok) fmt='%s с назад' ;;
        en:wg_old) fmt='%s s ago (>300 s)' ;;
        ru:wg_old) fmt='%s с назад (>300 с)' ;;
        en:wg_none) fmt='handshake has not happened yet' ;;
        ru:wg_none) fmt='handshake ещё не было' ;;
        en:wg_skip) fmt='wg-box interface is absent' ;;
        ru:wg_skip) fmt='интерфейс wg-box отсутствует' ;;
        en:manual_call_title) fmt='Test call between internal numbers' ;;
        ru:manual_call_title) fmt='Тестовый звонок между внутренними номерами' ;;
        en:manual_call_hint) fmt='check two-way audio and the CDR record' ;;
        ru:manual_call_hint) fmt='проверить голос в обе стороны и запись в CDR' ;;
        en:manual_aes_title) fmt='Call with AES-GCM first in SRTP' ;;
        ru:manual_aes_title) fmt='Звонок с AES-GCM первым в SRTP' ;;
        en:manual_aes_hint) fmt='check two-way audio; this call must not log SRTP errors' ;;
        ru:manual_aes_hint) fmt='проверить двусторонний голос; ошибок SRTP на этом звонке быть не должно' ;;
        en:manual_ssh_title) fmt='SSH login as a normal user from the laptop' ;;
        ru:manual_ssh_title) fmt='Вход по SSH под обычным пользователем с ноутбука' ;;
        en:manual_ssh_hint) fmt='check a real SSH login' ;;
        ru:manual_ssh_hint) fmt='проверить реальный вход по SSH' ;;
        en:ota_call_title) fmt='Call after the PBX update' ;;
        ru:ota_call_title) fmt='Звонок после обновления АТС' ;;
        en:ota_call_hint) fmt='two-way audio and the new image version' ;;
        ru:ota_call_hint) fmt='голос в обе стороны и версия образа новая' ;;
        en:rb_call_title) fmt='Call after the PBX rollback' ;;
        ru:rb_call_title) fmt='Звонок после отката АТС' ;;
        en:rb_call_hint) fmt='two-way audio and the previous configuration is in place' ;;
        ru:rb_call_hint) fmt='голос в обе стороны и прежняя конфигурация на месте' ;;
        en:trunk_in_title) fmt='Incoming call through the carrier' ;;
        ru:trunk_in_title) fmt='Входящий звонок через оператора' ;;
        en:trunk_out_title) fmt='Outgoing call through the carrier' ;;
        ru:trunk_out_title) fmt='Исходящий звонок через оператора' ;;
        en:no_boot_id) fmt='%s: cannot read boot_id' ;;
        ru:no_boot_id) fmt='%s: не удалось прочитать boot_id' ;;
        en:no_reboot) fmt='%s: the box has not rebooted since the previous step; nothing recorded' ;;
        ru:no_reboot) fmt='%s: после предыдущего шага бокс не перезагружался; ничего не записано' ;;
        en:wait_atc) fmt='Waiting up to 5 min for the PBX web and nida-atc-password-heal...' ;;
        ru:wait_atc) fmt='Жду до 5 мин веб-АТС и nida-atc-password-heal...' ;;
        en:heal_title) fmt='heal reruns after a PBX restart' ;;
        ru:heal_title) fmt='heal перезапускается вслед за АТС' ;;
        en:heal_rerun) fmt='this build leaves PBX database permissions open after a PBX restart; the script restarted nida-atc-password-heal' ;;
        ru:heal_rerun) fmt='эта сборка оставляет права на базу АТС открытыми после перезапуска АТС; скрипт перезапустил nida-atc-password-heal' ;;
        en:manual_pending) fmt='%s; confirm: mark %s ok' ;;
        ru:manual_pending) fmt='%s; подтвердить: mark %s ok' ;;
        en:mir_no_raid) fmt='mirror: raid1 not found' ;;
        ru:mir_no_raid) fmt='mirror: raid1 не найден' ;;
        en:mir_need_full) fmt='mirror: start with a healthy, fully synced mirror (lv_health_status: %s, sync: %s)' ;;
        ru:mir_need_full) fmt='mirror: начните с целого синхронизированного зеркала (lv_health_status: %s, sync: %s)' ;;
        en:mir_pull) fmt='mirror: shut the box down, remove disk %s, boot, and run mirror again' ;;
        ru:mir_pull) fmt='mirror: выключите бокс, выньте диск %s, загрузитесь и снова запустите mirror' ;;
        en:mir_pull2) fmt='mirror: shut the box down, remove the other disk, boot, and run mirror again' ;;
        ru:mir_pull2) fmt='mirror: выключите бокс, выньте другой диск, загрузитесь и снова запустите mirror' ;;
        en:mir_back) fmt='mirror: shut the box down, put the disk back, boot, and run mirror again' ;;
        ru:mir_back) fmt='mirror: выключите бокс, верните диск, загрузитесь и снова запустите mirror' ;;
        en:mir_same) fmt='mirror: the same disk was removed again; remove the other one' ;;
        ru:mir_same) fmt='mirror: снова вынут тот же диск; выньте другой' ;;
        en:mir_no_pv) fmt='mirror: expected exactly one present PV, found: %s' ;;
        ru:mir_no_pv) fmt='mirror: ожидался ровно один доступный PV, найдено: %s' ;;
        en:mir_stopped) fmt='mirror: %s is marked FAIL, the scenario is stopped; to retry, use a new --out' ;;
        ru:mir_stopped) fmt='mirror: %s отмечен как FAIL, сценарий остановлен; для повтора возьмите новый --out' ;;
        en:por_stuck) fmt='the portal accepted the box, but the tunnel was not ready in 5 min; check nida-onboard connect output' ;;
        ru:por_stuck) fmt='портал принял бокс, но туннель не поднялся за 5 мин; смотрите вывод nida-onboard connect' ;;
        en:mir_done) fmt='mirror: both disks are already checked' ;;
        ru:mir_done) fmt='mirror: оба диска уже проверены' ;;
        en:mir_boot_title) fmt='Boot without disk %s' ;;
        ru:mir_boot_title) fmt='Загрузка без диска %s' ;;
        en:mir_boot_detail) fmt='running on %s (pv %s), lv_health_status: %s, PBX HTTP %s' ;;
        ru:mir_boot_detail) fmt='работа на %s (pv %s), lv_health_status: %s, АТС HTTP %s' ;;
        en:mir_call_title) fmt='Call without disk %s' ;;
        ru:mir_call_title) fmt='Звонок без диска %s' ;;
        en:mir_call_hint) fmt='two-way audio' ;;
        ru:mir_call_hint) fmt='голос в обе стороны' ;;
        en:mir_sync_title) fmt='Mirror synced after disk %s was returned' ;;
        ru:mir_sync_title) fmt='Зеркало синхронизировано после возврата диска %s' ;;
        en:mir_sync_ok) fmt='both disks present, sync: %s' ;;
        ru:mir_sync_ok) fmt='оба диска на месте, sync: %s' ;;
        en:mir_sync_wait) fmt='sync in progress: %s; run mirror again later' ;;
        ru:mir_sync_wait) fmt='идёт синхронизация: %s; позже запустите mirror снова' ;;
        en:mir_sync_bad) fmt='cannot read sync_percent: %s' ;;
        ru:mir_sync_bad) fmt='не удалось прочитать sync_percent: %s' ;;
        en:por_conn_title) fmt='Portal connected, wg-box tunnel is up' ;;
        ru:por_conn_title) fmt='Портал подключён, туннель wg-box поднят' ;;
        en:por_conn_hint) fmt='get the code (sudo nida-onboard connect), press Connect on the portal, run portal again' ;;
        ru:por_conn_hint) fmt='получите код (sudo nida-onboard connect), нажмите «Подключить» на портале и снова запустите portal' ;;
        en:por_rb_title) fmt='wg-box tunnel came up after reboot' ;;
        ru:por_rb_title) fmt='Туннель wg-box поднялся после перезагрузки' ;;
        en:por_rb_hint) fmt='reboot the box and run portal again' ;;
        ru:por_rb_hint) fmt='перезагрузите бокс и снова запустите portal' ;;
        en:por_lost) fmt='portal connection state is missing after reboot' ;;
        ru:por_lost) fmt='после перезагрузки нет состояния подключения к порталу' ;;
        en:pc_no_reboot) fmt='powercut: the box has not rebooted since cycle %s; cycle not counted' ;;
        ru:pc_no_reboot) fmt='powercut: после цикла %s бокс не перезагружался; цикл не засчитан' ;;
        en:pc_prompt) fmt='Power-cut cycle %s of %s: check web PBX login with the previous password (wait up to 5 min for heal).
Login works? [ok/no]: ' ;;
        ru:pc_prompt) fmt='Power-cut цикл %s из %s: проверьте вход в веб-АТС прежним паролем (подождите до 5 мин heal).
Вход работает? [ok/no/ок/нет]: ' ;;
        en:pc_note) fmt='cycle #%s, doctor_rc=%s, btrfs_err=%s, service=%s, mirror=%s, web_ok=%s' ;;
        ru:pc_note) fmt='цикл #%s, doctor_rc=%s, btrfs_err=%s, service=%s, mirror=%s, web_ok=%s' ;;
        en:pc_retry) fmt='Enter ok or no' ;;
        ru:pc_retry) fmt='Введите ok, no, ок или нет' ;;
        en:pc_mark_bad) fmt='mark: %s accepts only ok or no, and only for a recorded cycle with web_ok=PENDING' ;;
        ru:pc_mark_bad) fmt='mark: %s принимает только ok или no и только для записанного цикла с web_ok=PENDING' ;;
        en:pc_cycle_title) fmt='Power-cut cycle %s of %s' ;;
        ru:pc_cycle_title) fmt='Power-cut цикл %s из %s' ;;
        en:pc_sum_title) fmt='Hard power-cut series' ;;
        ru:pc_sum_title) fmt='Серия жёстких снятий питания' ;;
        en:pc_sum_ok_title) fmt='Hard power-cut series passed' ;;
        ru:pc_sum_ok_title) fmt='Серия жёстких снятий питания пройдена' ;;
        en:pc_sum_fail) fmt='failures: %s, recorded cycles: %s of %s' ;;
        ru:pc_sum_fail) fmt='провалов: %s, записано циклов: %s из %s' ;;
        en:pc_sum_ok) fmt='%s/%s cycles OK, web password kept on checkpoint cycles' ;;
        ru:pc_sum_ok) fmt='%s/%s циклов OK, веб-пароль на контрольных циклах сохранён' ;;
        en:pc_sum_pend) fmt='recorded %s of %s cycles; unconfirmed web logins: %s' ;;
        ru:pc_sum_pend) fmt='записано %s из %s циклов; неподтверждённых веб-входов: %s' ;;
        en:ota_need_pkg) fmt='ota: specify the path to nida-update-*.tar' ;;
        ru:ota_need_pkg) fmt='ota: укажите путь к пакету nida-update-*.tar' ;;
        en:ota_need_sig) fmt='ota: signature file %s is missing' ;;
        ru:ota_need_sig) fmt='ota: нет файла подписи %s' ;;
        en:ota_need_bin) fmt='ota: nida-update was not found on the box' ;;
        ru:ota_need_bin) fmt='ota: nida-update не найден на боксе' ;;
        en:ota_bad_title) fmt='Broken OTA package signature is rejected' ;;
        ru:ota_bad_title) fmt='Битая подпись OTA-пакета отклоняется' ;;
        en:ota_bad_ok) fmt='rc=%s, snapshot was not created' ;;
        ru:ota_bad_ok) fmt='rc=%s, снапшот не создавался' ;;
        en:ota_bad_fail) fmt='rc=%s, snapshot %s->%s (see ota-bad-sig.log)' ;;
        ru:ota_bad_fail) fmt='rc=%s, snapshot %s→%s (см. ota-bad-sig.log)' ;;
        en:ota_need_tty) fmt='ota: package not applied; a terminal for YES or --yes is required' ;;
        ru:ota_need_tty) fmt='ota: пакет не применён; нужен терминал для ввода YES либо флаг --yes' ;;
        en:ota_running) fmt='Starting stock nida-update: %s' ;;
        ru:ota_running) fmt='Запускаю штатный nida-update: %s' ;;
        en:ota_yes_hint) fmt='After the package summary, type YES and press Enter (the prompt is hidden); any other answer cancels' ;;
        ru:ota_yes_hint) fmt='После сводки пакета введите YES и нажмите Enter (приглашение скрыто); любой другой ответ отменяет' ;;
        en:ota_declined) fmt='ota: cancelled by the operator; the package was not applied' ;;
        ru:ota_declined) fmt='ota: отменено оператором; пакет не применён' ;;
        en:ota_apply_title) fmt='nida-update applied normally' ;;
        ru:ota_apply_title) fmt='nida-update применён штатно' ;;
        en:ota_apply_ok) fmt='rc=0, pre-update snapshot created, time %s s' ;;
        ru:ota_apply_ok) fmt='rc=0, снапшот pre-update создан, время %s с' ;;
        en:ota_apply_fail) fmt='rc=%s, pre-update=%s (see ota-update.log; on failure, rollback)' ;;
        ru:ota_apply_fail) fmt='rc=%s, pre-update=%s (см. ota-update.log; при сбое сделайте rollback)' ;;
        en:ota_health_title) fmt='PBX is healthy after the update' ;;
        ru:ota_health_title) fmt='АТС здорова после обновления' ;;
        en:ota_health_ok) fmt='image now: %s (before update %s); doctor_rc=0' ;;
        ru:ota_health_ok) fmt='образ сейчас: %s (до обновления %s); doctor_rc=0' ;;
        en:ota_health_fail) fmt='image now: %s, doctor_rc=%s; check and run rollback' ;;
        ru:ota_health_fail) fmt='образ сейчас: %s, doctor_rc=%s; проверить и сделать rollback' ;;
        en:ota_call_pending) fmt='confirm manually: mark ota.post-update-call ok' ;;
        ru:ota_call_pending) fmt='подтвердить вручную: mark ota.post-update-call ok' ;;
        en:rb_missing) fmt='rollback: nida-rollback was not found' ;;
        ru:rb_missing) fmt='rollback: nida-rollback не найден' ;;
        en:rb_no_snap) fmt='rollback: snapshot %s is missing parts: %s; nothing changed (see nida-snapshot list)' ;;
        ru:rb_no_snap) fmt='rollback: в снапшоте %s нет частей: %s; ничего не изменено (см. nida-snapshot list)' ;;
        en:rb_warn) fmt='WARNING: nida-rollback will roll back and reboot the box. After boot, run post-rollback with the same --out' ;;
        ru:rb_warn) fmt='ВНИМАНИЕ: nida-rollback выполнит откат и перезагрузит бокс. После загрузки выполните post-rollback с тем же --out' ;;
        en:rb_need_tty) fmt='rollback: a terminal (or --yes) is required' ;;
        ru:rb_need_tty) fmt='rollback: требуется терминал (или --yes)' ;;
        en:rb_out_lost) fmt='rollback: %s (%s, %s) would be lost in the rollback; nothing changed. Use --out on a mounted USB' ;;
        ru:rb_out_lost) fmt='rollback: %s (%s, %s) пропадёт при откате; ничего не изменено. Укажите --out на смонтированной USB' ;;
        en:rb_no_subvols) fmt='rollback: cannot list Btrfs subvolumes; nothing changed' ;;
        ru:rb_no_subvols) fmt='rollback: не удалось получить список подтомов Btrfs; ничего не изменено' ;;
        en:rb_not_run) fmt='post-rollback: no recorded rollback in %s; run rollback first; nothing recorded' ;;
        ru:rb_not_run) fmt='post-rollback: в %s нет записанного отката; сначала выполните rollback; ничего не записано' ;;
        en:rb_not_done) fmt='no new @.rolled-back-* subvolume, rollback did not happen' ;;
        ru:rb_not_done) fmt='нет нового подтома @.rolled-back-*, откат не выполнен' ;;
        en:rb_auto_title) fmt='Rollback restored the original PBX image (auto)' ;;
        ru:rb_auto_title) fmt='Откат вернул исходный образ АТС (авто)' ;;
        en:rb_auto_detail) fmt='target=%s, now=%s, before update=%s, doctor_rc=%s' ;;
        ru:rb_auto_detail) fmt='target=%s, сейчас=%s, до обновления=%s, doctor_rc=%s' ;;
        en:rb_manual_title) fmt='Manual PBX rollback (call and configuration)' ;;
        ru:rb_manual_title) fmt='Ручной откат АТС (звонок и конфигурация)' ;;
        en:rb_manual_detail) fmt='auto image matched: %s; confirm the call: mark ota.rollback ok <comment>' ;;
        ru:rb_manual_detail) fmt='авто-образ совпал: %s; подтвердить звонок: mark ota.rollback ok <комментарий>' ;;
        en:bak_need_dir) fmt='backup: specify an existing writable USB directory' ;;
        ru:bak_need_dir) fmt='backup: укажите существующий смонтированный каталог USB' ;;
        en:bak_not_mount) fmt='WARNING: %s is not a mount point; check that this is the USB!' ;;
        ru:bak_not_mount) fmt='ВНИМАНИЕ: %s не является точкой монтирования; проверьте, что это USB!' ;;
        en:bak_missing) fmt='backup: nida-backup was not found' ;;
        ru:bak_missing) fmt='backup: nida-backup не найден' ;;
        en:bak_create_title) fmt='PBX data backup created' ;;
        ru:bak_create_title) fmt='Бэкап данных АТС создан' ;;
        en:bak_create_ok) fmt='%s; PBX is active after backup' ;;
        ru:bak_create_ok) fmt='%s; АТС после бэкапа активна' ;;
        en:bak_create_fail) fmt='rc=%s, dir=%s (see nida-backup-run.log)' ;;
        ru:bak_create_fail) fmt='rc=%s, каталог=%s (см. nida-backup-run.log)' ;;
        en:bak_sha_title) fmt='Backup contents and SHA256 are valid' ;;
        ru:bak_sha_title) fmt='Состав и SHA256 бэкапа верны' ;;
        en:bak_sha_ok) fmt='SHA256SUMS matched, data.tar.zst and manifest are present' ;;
        ru:bak_sha_ok) fmt='SHA256SUMS совпали, data.tar.zst и manifest на месте' ;;
        en:bak_sha_fail) fmt='see backup-sha256.log (bdir=%s)' ;;
        ru:bak_sha_fail) fmt='см. backup-sha256.log (bdir=%s)' ;;
        en:rst_bad) fmt='restore-data: backup directory is invalid or SHA256SUMS did not match: %s (see %s)' ;;
        ru:rst_bad) fmt='restore-data: каталог бэкапа невалиден или не совпал SHA256SUMS: %s (см. %s)' ;;
        en:rst_warn1) fmt='Restore will overwrite current PBX data (cf and storage) from %s/data.tar.zst.' ;;
        ru:rst_warn1) fmt='Восстановление перезапишет текущие данные АТС (cf и storage) из %s/data.tar.zst.' ;;
        en:rst_warn2) fmt='system-etc.tar.zst is NOT extracted (system, network, and fstab stay current).' ;;
        ru:rst_warn2) fmt='system-etc.tar.zst НЕ распаковывается (система, сеть и fstab остаются текущими).' ;;
        en:rst_prompt) fmt='Type RESTORE to continue: ' ;;
        ru:rst_prompt) fmt='Введите RESTORE для продолжения: ' ;;
        en:rst_cancel) fmt='Cancelled' ;;
        ru:rst_cancel) fmt='Отменено' ;;
        en:rst_title) fmt='Backup data restored on the installed OS' ;;
        ru:rst_title) fmt='Восстановление данных бэкапа на установленной ОС' ;;
        en:rst_ok) fmt='data extracted, PBX passed health-check, doctor_rc=0; time %s s' ;;
        ru:rst_ok) fmt='данные распакованы, АТС прошла health-check, doctor_rc=0; время %s с' ;;
        en:rst_doctor) fmt='PBX came up, but doctor_rc=%s (check nida-doctor)' ;;
        ru:rst_doctor) fmt='АТС поднялась, но doctor_rc=%s (проверьте nida-doctor)' ;;
        en:rst_fail) fmt='rc=%s, PBX was not ready within 5 min (see restore-extract.log)' ;;
        ru:rst_fail) fmt='rc=%s, АТС не стала готовой за 5 мин (см. restore-extract.log)' ;;
        en:soak_start) fmt='soak: writing %s every %s s (%s h)' ;;
        ru:soak_start) fmt='soak: пишу в %s каждые %s с (%s ч)' ;;
        en:soak_short) fmt='soak-eval: soak.csv has fewer than two valid samples' ;;
        ru:soak_short) fmt='soak-eval: в soak.csv меньше двух валидных замеров' ;;
        en:soak_pend_title) fmt='Long run (still in progress)' ;;
        ru:soak_pend_title) fmt='Длительный прогон (ещё идёт)' ;;
        en:soak_fail_title) fmt='Long run: metric degradation' ;;
        ru:soak_fail_title) fmt='Длительный прогон: деградация метрик' ;;
        en:soak_ok_title) fmt='Long run passed on metrics' ;;
        ru:soak_ok_title) fmt='Длительный прогон пройден по метрикам' ;;
        en:soak_logs_title) fmt='Log size after the soak' ;;
        ru:soak_logs_title) fmt='Размер логов после выдержки' ;;
        en:help) fmt='prod-readiness-check.sh: check an already INSTALLED Nida OS box.

Runs only on an installed system (not live USB, not the installer):
services, security, logs, disks/mirror, tunnel/portal, and, via separate
subcommands, power-cut, PBX update+rollback, backup with data restore on
this same box, disk removal, portal connection, and a long soak.
The script is not in the ISO: copy it to the box and run it by hand. It
does not install packages. All artifacts and the report go to --out.

Language: --lang en|ru (default: en). Russian: --lang ru
Also accepted: PROD_CHECK_LANG=ru

Subcommands:
  auto [--interactive] [--expect-mirror]  automatic checks of the installed system
  mark <id> <ok|no|skip> [text]           mark a manual test (voice.test-call, voice.trunk-in, ...)
  powercut [--cycles 10]                  one run after a hard power-cut
  mirror                                  pull each disk in turn: boot, call, resync
  portal                                  portal connection and tunnel after reboot
  ota <package.tar> [--yes]               bad-signature check + nida-update
  rollback [snapshot]                     nida-rollback (reboots the box)
  post-rollback                           check the system after rollback reboot
  backup <mounted_USB>                    nida-backup + sha256 check
  restore-data <backup_dir> [--yes]       restore data.tar.zst on this same box
  soak [--hours 72] [--interval 600]      collect metrics of the installed system
  soak-eval                               turn soak.csv into report rows
  report                                  rebuild report.md/report.json

Report exit code: 0 if no FAIL among executed checks; 1 if any FAIL.
PENDING rows do not change the exit code, but keep the verdict open.' ;;
        ru:help) fmt='prod-readiness-check.sh: проверка уже УСТАНОВЛЕННОЙ Nida OS.

Работает только на установленной системе (не live USB, не мастер установки):
службы, безопасность, логи, диски/зеркало, туннель/портал и, по отдельным
субкомандам, power-cut, обновление+откат АТС, бэкап с восстановлением данных
на этом же боксе, извлечение дисков, подключение портала и длительная нагрузка.
Скрипт не входит в ISO: копируется на бокс и запускается вручную. Пакеты в
систему не ставит. Все артефакты и отчёт пишет в --out.

Язык: --lang en|ru (по умолчанию en). Русский: --lang ru
Также: PROD_CHECK_LANG=ru

Субкоманды:
  auto [--interactive] [--expect-mirror]  авто-проверки установленной системы
  mark <id> <ok|no|skip|ок|нет|пропуск> [текст]
  powercut [--cycles 10]                  прогон после одного жёсткого power-cut
  mirror                                  каждый диск по очереди: загрузка, звонок, сборка
  portal                                  подключение портала и туннель после ребута
  ota <пакет.tar> [--yes]                 проверка подписи (негатив) + nida-update
  rollback [снапшот]                      nida-rollback (перезагружает бокс)
  post-rollback                           проверка системы после ребута отката
  backup <смонтированная_USB>             nida-backup + проверка sha256
  restore-data <каталог_бэкапа> [--yes]   восстановление data.tar.zst на этом же боксе
  soak [--hours 72] [--interval 600]      сбор метрик установленной системы
  soak-eval                               пересчёт soak.csv в строки отчёта
  report                                  пересобрать report.md/report.json

Код выхода отчёта: 0, если нет FAIL среди проведённых проверок; 1, если есть FAIL.
Строки PENDING код выхода не меняют, но держат вердикт открытым.' ;;
        *) fmt="$key" ;;
    esac
    if [ "$#" -gt 0 ]; then
        # shellcheck disable=SC2059
        printf "$fmt" "$@"
    else
        printf "%s" "$fmt"
    fi
}

print_help() {
    t help
    printf '\n'
}

# Flags may appear before or after the subcommand:
#   script --lang ru auto ...
#   script auto --lang ru ...
# The first non-option token is the subcommand. Default: auto.
while [ $# -gt 0 ]; do
    case "$1" in
        --out) [ $# -ge 2 ] || { echo "$PROG: $(t need_out)" >&2; exit 2; }; OUT="$2"; shift 2 ;;
        --interactive|-i) INTERACTIVE=1; shift ;;
        --expect-mirror) EXPECT_MIRROR=1; shift ;;
        --hours) [ $# -ge 2 ] || { echo "$PROG: $(t need_hours)" >&2; exit 2; }; HOURS="$2"; shift 2 ;;
        --interval) [ $# -ge 2 ] || { echo "$PROG: $(t need_interval)" >&2; exit 2; }; INTERVAL="$2"; shift 2 ;;
        --cycles) [ $# -ge 2 ] || { echo "$PROG: $(t need_cycles)" >&2; exit 2; }; CYCLES="$2"; shift 2 ;;
        --yes|-y) ASSUME_YES=1; shift ;;
        --lang)
            [ $# -ge 2 ] || { echo "$PROG: $(t bad_lang)" >&2; exit 2; }
            LANG_UI="$(normalize_lang "$2")"
            [ -n "$LANG_UI" ] || { echo "$PROG: $(t bad_lang)" >&2; exit 2; }
            LANG_FROM_CLI=1
            shift 2 ;;
        --lang=*)
            LANG_UI="$(normalize_lang "${1#--lang=}")"
            [ -n "$LANG_UI" ] || { echo "$PROG: $(t bad_lang)" >&2; exit 2; }
            LANG_FROM_CLI=1
            shift ;;
        -h|--help) WANT_HELP=1; shift ;;
        --*) echo "$PROG: $(t unknown_flag "$1")" >&2; exit 2 ;;
        *)
            if [ -z "$CMD" ]; then
                CMD="$1"; shift
            elif [ -z "$POS1" ]; then POS1="$1"; shift
            elif [ -z "$POS2" ] && [ "$CMD" = "mark" ]; then POS2="$1"; shift
            elif [ "$CMD" = "mark" ]; then MARK_NOTE="$MARK_NOTE $1"; shift
            else echo "$PROG: $(t extra_arg "$1")" >&2; exit 2; fi ;;
    esac
done

[ -n "$CMD" ] || CMD="auto"
if [ -n "${PROD_CHECK_LANG:-}" ] && [ "$LANG_FROM_CLI" -eq 0 ]; then
    LANG_UI="$(normalize_lang "$PROD_CHECK_LANG")"
    [ -n "$LANG_UI" ] || { echo "$PROG: $(t bad_lang)" >&2; exit 2; }
fi
if [ "$WANT_HELP" -eq 1 ]; then
    print_help
    exit 0
fi
case "$CMD" in -h|--help) print_help; exit 0 ;; esac

TSV="$OUT/results.tsv"
mkdir -p "$OUT"
if [ "$LANG_FROM_CLI" -eq 1 ]; then
    printf '%s\n' "$LANG_UI" > "$OUT/lang"
elif [ -z "${PROD_CHECK_LANG:-}" ] && [ -f "$OUT/lang" ]; then
    saved="$(normalize_lang "$(cat "$OUT/lang" 2>/dev/null || true)")"
    [ -n "$saved" ] && LANG_UI="$saved"
fi
export PROD_CHECK_LANG="$LANG_UI"

# Защита от записи в несмонтированную точку /mnt или /media после ребута.
case "$OUT" in
    /mnt/*|/media/*)
        if command -v findmnt >/dev/null 2>&1; then
            mp_target=$(findmnt -n -o TARGET -T "$OUT" 2>/dev/null || true)
            if [ -z "$mp_target" ] || [ "$mp_target" = "/" ]; then
                echo "$(t usb_not_mounted "$PROG" "$OUT")" >&2
                exit 3
            fi
        fi ;;
esac

need_root() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "$(t need_root "$PROG" "$CMD")" >&2
        exit 1
    fi
}

find_bin() {
    local name="$1" p
    p="$(command -v "$name" 2>/dev/null || true)"
    if [ -n "$p" ]; then printf '%s' "$p"; return 0; fi
    for p in "/usr/local/sbin/$name" "/usr/local/bin/$name" "/opt/nida/$name" "/usr/sbin/$name"; do
        [ -x "$p" ] && { printf '%s' "$p"; return 0; }
    done
    return 1
}

clean_field() {
    local s="${1-}"
    s="${s//$'\n'/ }"
    s="${s//$'\t'/ }"
    printf '%s' "$s"
}

record() {
    local id status title detail
    id="$(clean_field "$1")"
    status="$(clean_field "$2")"
    title="$(clean_field "$3")"
    detail="$(clean_field "${4-}")"
    local tmp="$OUT/.results.$$"
    if [ -f "$TSV" ]; then
        awk -F '\t' -v id="$id" '$1 != id' "$TSV" > "$tmp"
        mv "$tmp" "$TSV"
    fi
    printf '%s\t%s\t%s\t%s\n' "$id" "$status" "$title" "$detail" >> "$TSV"
    printf '[%s] %s — %s (%s)\n' "$status" "$id" "$title" "$detail"
}

has_tty() { [ -c /dev/tty ] && (exec 3</dev/tty) 2>/dev/null; }

read_note() {
    local n=""
    t note_prompt >/dev/tty
    IFS= read -r n </dev/tty || true
    clean_field "$n"
}

ask_human() {
    local id="$1" title="$2" hint="${3-}" ans note
    if [ "$INTERACTIVE" -ne 1 ] || ! has_tty; then
        record "$id" PENDING "$title" "$(t pending_manual "$hint")"
        return 0
    fi
    while true; do
        printf '\n[%s] %s\n  %s\n' "$id" "$title" "$hint" >/dev/tty
        t mark_prompt >/dev/tty
        IFS= read -r ans </dev/tty || ans="skip"
        case "$ans" in
            ok|OK|yes|Yes|YES|ок|o|O|y|Y|1) record "$id" OK "$title" "$(t confirmed_manual)"; break ;;
            no|No|NO|fail|Fail|FAIL|нет|н|n|N|0) note="$(read_note)"; record "$id" FAIL "$title" "$(t operator_fail "${note:-$(t failed_word)}")"; break ;;
            skip|Skip|SKIP|пропуск|п|s|S) note="$(read_note)"; record "$id" SKIP "$title" "$(t operator_skip "${note:-$(t no_reason)}")"; break ;;
            *) t mark_retry >/dev/tty; printf '\n' >/dev/tty ;;
        esac
    done
}

is_openrc() {
    [ -d "$FS_ROOT/etc/runlevels" ] || grep -q '^ID=alpine' "$FS_ROOT/etc/os-release" 2>/dev/null
}

atc_active() {
    if is_openrc; then
        rc-service mikopbx status >/dev/null 2>&1
    else
        systemctl is-active --quiet mikopbx.service 2>/dev/null
    fi
}

atc_ctl() {
    if is_openrc; then
        rc-service mikopbx "$1"
    else
        systemctl "$1" mikopbx.service
    fi
}

current_atc_image() {
    podman ps --format '{{.Names}} {{.Image}}' 2>/dev/null | awk '$1 == "mikopbx" {print $2; exit}'
}

doctor_quiet_rc() {
    local d rc=0
    d="$(find_bin nida-doctor || true)"
    if [ -z "$d" ]; then echo 127; return 0; fi
    "$d" --quiet >/dev/null 2>&1 || rc=$?
    echo "$rc"
}

btrfs_err_count() {
    btrfs device stats / 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+$/ && $i+0 != 0) s+=$i} END{print s+0}'
}

raid1_present() {
    local layout
    layout=$(lvs --noheadings -o lv_layout 2>/dev/null || true)
    [[ "$layout" == *raid1* ]]
}

# Непустой lv_health_status (partial и т.п.): зеркало деградировано.
raid1_health() {
    lvs --noheadings -o lv_health_status 2>/dev/null | awk 'NF && $1 != "-" {$1 = $1; print}' | sort -u | paste -sd, -
}

# Процент синхронизации томов raid1; пустой или нечитаемый — "?".
raid1_sync() {
    lvs --noheadings -o lv_layout,sync_percent 2>/dev/null | tr ',' '.' |
        awk '$1 ~ /raid1/ {print ($2 ~ /^[0-9]+(\.[0-9]+)?$/) ? $2 : "?"}' | paste -sd' ' -
}

raid1_synced() {
    [ -n "$1" ] && awk '{for (i = 1; i <= NF; i++) if ($i + 0 < 100) exit 1}' <<< "$1"
}

# Доступные PV: "<устройство> <uuid>". Имена /dev/sdX меняются, uuid — нет.
present_pvs() {
    local vg
    vg=$(lvs --noheadings -o vg_name,lv_layout 2>/dev/null | awk '$2 ~ /raid1/ {print $1; exit}')
    pvs --noheadings -o pv_name,pv_uuid -S "vg_name=$vg" 2>/dev/null | awk '$1 ~ /^\/dev\// {print $1, $2}'
}

read_boot_id() {
    BOOT_ID=$(cat "$FS_ROOT/proc/sys/kernel/random/boot_id" 2>/dev/null || true)
    [ -n "$BOOT_ID" ] || { echo "$(t no_boot_id "$CMD")" >&2; exit 1; }
}

need_reboot() {
    [ "$BOOT_ID" != "$1" ] || { echo "$(t no_reboot "$CMD")" >&2; exit 1; }
}

# Код ответа веб-АТС; 0, если АТС отвечает.
web_code() {
    WEB_CODE=000
    atc_active || return 1
    WEB_CODE=$(curl -sk -m 15 -o /dev/null -w '%{http_code}' https://127.0.0.1/ 2>/dev/null || true)
    case "$WEB_CODE" in 200|301|302|401|403) return 0 ;; esac
    return 1
}

# Как _heal_running в nida-test-agent: на Debian готовый heal остаётся active.
heal_running() {
    local pid
    if is_openrc; then
        pid="$(cat "$FS_ROOT/run/nida-atc-password-heal.pid" 2>/dev/null)"
        [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
    else
        [ "$(systemctl show nida-atc-password-heal.service -p ActiveState --value 2>/dev/null)" = activating ]
    fi
}

# Ждёт веб-АТС и heal не дольше ~5 минут; итог всё равно выносит doctor.
wait_atc_settled() {
    local i end=$(( $(date +%s) + 300 ))
    for i in $(seq 1 61); do
        if web_code && ! heal_running; then return 0; fi
        [ "$i" -lt 61 ] && [ "$(date +%s)" -lt "$end" ] || break
        if [ "$i" -eq 1 ]; then t wait_atc; echo; fi
        sleep 5
    done
}

# В 1.4.13 heal не идёт за перезапуском АТС, и mikopbx.db остаётся 644.
rerun_heal() {
    local u=nida-atc-password-heal i
    atc_active || return 0
    if is_openrc; then
        [ -f "$FS_ROOT/etc/init.d/$u" ] || return 0
        ! grep -q "$u" "$FS_ROOT/etc/init.d/mikopbx" 2>/dev/null || return 0
        t wait_atc; echo
        rc-service "$u" restart >/dev/null 2>&1 || true
        # OpenRC запускает heal в фоне.
        for i in $(seq 1 120); do
            heal_running || break
            sleep 5
        done
    else
        [ "$(systemctl show "$u.service" -p LoadState --value 2>/dev/null)" = loaded ] || return 0
        case " $(systemctl show "$u.service" -p PartOf --value 2>/dev/null) " in
            *" mikopbx.service "*) return 0 ;;
        esac
        t wait_atc; echo
        systemctl restart "$u.service" >/dev/null 2>&1 || true
    fi
    record "svc.heal-rerun" WARN "$(t heal_title)" "$(t heal_rerun)"
}

# Ждёт свежий handshake wg-box до 5 минут, итог в WG_DETAIL.
wait_wg() {
    local i last age
    for i in $(seq 1 61); do
        WG_DETAIL="$(t wg_skip)"
        if ip link show wg-box >/dev/null 2>&1; then
            last=$(wg show wg-box latest-handshakes 2>/dev/null | awk '{print $2}' | sort -n | tail -1)
            WG_DETAIL="$(t wg_none)"
            if [ "${last:-0}" -gt 0 ] 2>/dev/null; then
                age=$(( $(date +%s) - last ))
                if [ "$age" -le 300 ]; then WG_DETAIL="handshake: $(t wg_ok "$age")"; return 0; fi
                WG_DETAIL="handshake: $(t wg_old "$age")"
            fi
        fi
        [ "$i" -eq 61 ] || sleep 5
    done
    return 1
}

row_status() {
    [ -f "$TSV" ] && awk -F '\t' -v id="$1" '$1 == id {print $2; exit}' "$TSV"
    return 0
}

DOCTOR_JSON_OK=0
run_doctor_json() {
    local d rc=0
    d="$(find_bin nida-doctor || true)"
    if [ -z "$d" ]; then
        echo '{"result":"FAIL","checks":[]}' > "$OUT/doctor.json"
        DOCTOR_JSON_OK=0
        return 0
    fi
    "$d" --json > "$OUT/doctor.json.tmp" 2>"$OUT/doctor-stderr.log" || rc=$?
    mv "$OUT/doctor.json.tmp" "$OUT/doctor.json"
    if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if isinstance(d.get("checks"), list) else 1)' "$OUT/doctor.json" 2>/dev/null; then
        DOCTOR_JSON_OK=1
    else
        DOCTOR_JSON_OK=0
    fi
}

doctor_check_status() {
    python3 - "$OUT/doctor.json" "$1" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(1)
for c in d.get("checks", []):
    if c.get("check") == sys.argv[2]:
        print(c.get("status", "SKIP"))
        sys.exit(0)
sys.exit(1)
PY
}

cmd_report() {
    python3 - "$OUT" "$TSV" "$LANG_UI" <<'PY'
import datetime, json, os, socket, sys

out, tsv, lang = sys.argv[1], sys.argv[2], sys.argv[3]
# Постоянно видимые ручные пункты базовой проверки установленной ОС.
core_manual_ru = [
    ("voice.test-call", "voice", "Тестовый звонок между внутренними номерами"),
    ("voice.aes-gcm-call", "voice", "Звонок с AES-GCM первым в SRTP"),
    ("sec.ssh-login", "sec", "Вход по SSH под обычным пользователем с ноутбука"),
]
core_manual_en = [
    ("voice.test-call", "voice", "Test call between internal numbers"),
    ("voice.aes-gcm-call", "voice", "Call with AES-GCM first in SRTP"),
    ("sec.ssh-login", "sec", "SSH login as a normal user from the laptop"),
]
core_manual = core_manual_ru if lang == "ru" else core_manual_en

BLOCK_ORDER = ["sys", "svc", "sec", "voice", "net", "mirror", "disk", "portal",
               "powercut", "ota", "backup", "soak"]
BLOCK_TITLES_RU = {
    "sys": "Информация о системе",
    "svc": "Службы, АТС и система", "sec": "Безопасность",
    "voice": "Звонки и медиа", "net": "Сеть и DNS", "mirror": "Зеркало дисков",
    "disk": "Файловая система", "portal": "Портал, TPM и WireGuard",
    "powercut": "Перезагрузки по питанию (power-cut)", "ota": "Обновление и откат АТС",
    "backup": "Бэкап и восстановление данных", "soak": "Длительный прогон и нагрузка",
}
BLOCK_TITLES_EN = {
    "sys": "System information",
    "svc": "Services, PBX, and system", "sec": "Security",
    "voice": "Calls and media", "net": "Network and DNS", "mirror": "Disk mirror",
    "disk": "Filesystem", "portal": "Portal, TPM, and WireGuard",
    "powercut": "Power-cut reboots", "ota": "PBX update and rollback",
    "backup": "Backup and data restore", "soak": "Long run and load",
}
BLOCK_TITLES = BLOCK_TITLES_RU if lang == "ru" else BLOCK_TITLES_EN

rows = {}
order = []
if os.path.exists(tsv):
    for line in open(tsv, encoding="utf-8"):
        parts = line.rstrip("\n").split("\t")
        if len(parts) < 3:
            continue
        cid = parts[0]
        if cid not in rows:
            order.append(cid)
        rows[cid] = {
            "id": cid, "status": parts[1], "title": parts[2],
            "detail": parts[3] if len(parts) > 3 else "",
        }

merged = dict(rows)
item_order = list(order)

# Сводка сценария mirror считается здесь, чтобы её обновлял и mark звонков.
mir = [f"mirror.disk{n}-{k}" for n in (1, 2) for k in ("boot", "call", "sync")]
if any(c in rows for c in mir):
    sts = [rows.get(c, {}).get("status", "PENDING") for c in mir]
    st = "FAIL" if "FAIL" in sts else "PENDING" if "PENDING" in sts else "WARN" if "SKIP" in sts else "OK"
    merged["mirror.summary"] = {
        "id": "mirror.summary", "status": st,
        "title": "Извлечение каждого диска по очереди" if lang == "ru" else "Each disk removed in turn",
        "detail": (f"пройдено шагов: {sts.count('OK')} из {len(mir)}" if lang == "ru" else f"steps passed: {sts.count('OK')} of {len(mir)}"),
    }
    item_order.append("mirror.summary")

for cid, blk, title in core_manual:
    if cid not in merged:
        merged[cid] = {"id": cid, "status": "PENDING", "title": title,
                       "detail": ("подтвердить через mark или auto --interactive" if lang == "ru" else "confirm with mark or auto --interactive")}
        item_order.append(cid)

def bkey(cid):
    if cid.startswith("powercut.c"):
        return "powercut_cycles"
    return cid.split(".", 1)[0]

blocks = {}
for cid in item_order:
    b = bkey(cid)
    if b == "powercut_cycles":
        continue
    blocks.setdefault(b, []).append(merged[cid])

def summarize(rs):
    if any(r["status"] == "FAIL" for r in rs):
        return "FAIL"
    if any(r["status"] == "PENDING" for r in rs):
        return "PENDING"
    if all(r["status"] == "SKIP" for r in rs):
        return "SKIP"
    if any(r["status"] == "WARN" for r in rs):
        return "WARN"
    return "OK"

block_order = [b for b in BLOCK_ORDER if b in blocks] + [b for b in blocks if b not in BLOCK_ORDER]
block_summary = {b: summarize(blocks[b]) for b in block_order}

all_items = list(merged.values())
fails = [r["id"] for r in all_items if r["status"] == "FAIL"]
pend_core = [r["id"] for r in all_items if r["status"] == "PENDING" and r["id"] in {c[0] for c in core_manual}]
pend_rest = [r["id"] for r in all_items if r["status"] == "PENDING" and r["id"] not in pend_core]

if fails:
    verdict = (("ПРОВАЛ: есть FAIL (" if lang == "ru" else "FAIL: checks failed (") + ", ".join(fails) + ")")
elif pend_core:
    verdict = (("ТРЕБУЕТСЯ ПОДТВЕРЖДЕНИЕ ручных тестов (" if lang == "ru" else "MANUAL TESTS NEED CONFIRMATION (") + ", ".join(pend_core) + ")")
elif pend_rest:
    verdict = (("ЕСТЬ НЕЗАВЕРШЁННЫЕ тесты (" if lang == "ru" else "UNFINISHED TESTS (") + ", ".join(pend_rest) + (") — FAIL нет" if lang == "ru" else "); no FAIL"))
else:
    verdict = "Все выполненные проверки на установленной ОС пройдены" if lang == "ru" else "All executed checks on the installed OS passed"

# Информационно: какие сценарии на этом боксе ещё не запускались (не блокирует базовый вердикт).
not_run = []
trunk = [c for c in ("voice.trunk-in", "voice.trunk-out") if c not in merged]
if trunk:
    not_run.append(("звонки через оператора (mark " if lang == "ru" else "calls through the carrier (mark ") + ", ".join(trunk) + ")")
if os.path.exists(os.path.join(out, "mirror.expected")) and "mirror.summary" not in merged:
    not_run.append("извлечение каждого диска зеркала (субкоманда mirror)" if lang == "ru" else "removing each mirror disk (subcommand mirror)")
if "portal.connect" not in merged:
    not_run.append("подключение портала и туннель после перезагрузки (субкоманда portal)" if lang == "ru" else "portal connection and tunnel after reboot (subcommand portal)")
if "powercut.summary" not in merged:
    not_run.append("серия power-cut (субкоманда powercut)" if lang == "ru" else "power-cut series (subcommand powercut)")
elif merged["powercut.summary"]["status"] == "PENDING":
    not_run.append("серия power-cut не завершена" if lang == "ru" else "power-cut series is not finished")
if "ota.apply" not in merged:
    not_run.append("обновление пакета OTA (субкоманда ota)" if lang == "ru" else "OTA package update (subcommand ota)")
if "ota.rollback" not in merged:
    not_run.append("откат nida-rollback (субкоманды rollback + post-rollback)" if lang == "ru" else "nida-rollback (subcommands rollback + post-rollback)")
if "backup.create" not in merged:
    not_run.append("бэкап на USB (субкоманда backup)" if lang == "ru" else "USB backup (subcommand backup)")
if "backup.restore" not in merged:
    not_run.append("восстановление данных из бэкапа (субкоманда restore-data)" if lang == "ru" else "data restore from backup (subcommand restore-data)")
if "soak.run" not in merged:
    not_run.append("длительный прогон soak (субкоманды soak / soak-eval)" if lang == "ru" else "long soak run (subcommands soak / soak-eval)")
elif merged["soak.run"]["status"] == "PENDING":
    not_run.append("длительный прогон soak ещё идёт" if lang == "ru" else "long soak run is still in progress")

host_os = ""
for r in all_items:
    if r["id"] == "sys.os-info":
        host_os = r["detail"]

esc = lambda s: str(s).replace("|", "\\|").replace("\n", " ")
md = []
md.append((f"# Отчёт проверки установленной Nida OS: {socket.gethostname()}\n\n" if lang == "ru" else f"# Installed Nida OS check report: {socket.gethostname()}\n\n"))
md.append((f"Сформировано: `{datetime.datetime.now().astimezone().isoformat(timespec='seconds')}`\n\n" if lang == "ru" else f"Generated: `{datetime.datetime.now().astimezone().isoformat(timespec='seconds')}`\n\n"))
if host_os:
    md.append((f"Система: `{esc(host_os)}`\n\n" if lang == "ru" else f"System: `{esc(host_os)}`\n\n"))
md.append((f"**Вердикт по проведённым проверкам:** {verdict}\n\n" if lang == "ru" else f"**Verdict for executed checks:** {verdict}\n\n"))
md.append(("Статусы: `OK` пройдено, `FAIL` провал, `WARN` замечание, `SKIP` не применимо/пропуск, `PENDING` не подтверждено. Код возврата скрипта `1` ставится только при наличии `FAIL`.\n\n" if lang == "ru" else "Statuses: `OK` passed, `FAIL` failed, `WARN` warning, `SKIP` not applicable or skipped, `PENDING` not confirmed. Exit code `1` is set only when a `FAIL` is present.\n\n"))
md.append(("## Сводка по группам\n\n| Группа | Статус |\n|---|---|\n" if lang == "ru" else "## Group summary\n\n| Group | Status |\n|---|---|\n"))
for b in block_order:
    md.append(f"| {esc(BLOCK_TITLES.get(b, b))} | {block_summary[b]} |\n")
md.append(("\n## Результаты проверок\n\n| ID | Статус | Проверка | Детали |\n|---|---|---|---|\n" if lang == "ru" else "\n## Check results\n\n| ID | Status | Check | Details |\n|---|---|---|---|\n"))
for cid in item_order:
    b = bkey(cid)
    if b == "powercut_cycles":
        continue
    r = merged[cid]
    md.append(f"| {esc(r['id'])} | {r['status']} | {esc(r['title'])} | {esc(r['detail'])} |\n")

pc = sorted(c for c in item_order if bkey(c) == "powercut_cycles")
md.append(("\n## Циклы power-cut\n\n| Запись | Статус | Детали |\n|---|---|---|\n" if lang == "ru" else "\n## Power-cut cycles\n\n| Record | Status | Details |\n|---|---|---|\n"))
if pc:
    for cid in pc:
        r = merged[cid]
        md.append(f"| {esc(cid)} | {r['status']} | {esc(r['detail'])} |\n")
else:
    md.append(("| — | — | прогоны powercut не записаны |\n" if lang == "ru" else "| n/a | n/a | no powercut runs recorded |\n"))

md.append(("\n## Сценарии, которые ещё не запускались на этом боксе\n\n" if lang == "ru" else "\n## Scenarios that have not been run on this box yet\n\n"))
if not_run:
    for x in not_run:
        md.append(f"- {x}\n")
    md.append(("\nЭто не FAIL базовой проверки: список показывает, что именно не подтверждено на этой установленной системе.\n" if lang == "ru" else "\nThis is not a FAIL of the baseline check: the list shows what is still unconfirmed on this installed system.\n"))
else:
    md.append(("- все сценарии запускались\n" if lang == "ru" else "- all scenarios were run\n"))

md.append(("\n## Файлы-доказательства в каталоге отчёта\n\n" if lang == "ru" else "\n## Evidence files in the report directory\n\n"))
md.append("`doctor.json`, `doctor-failures.txt`, `ss-tulpn.txt`, `nft-ruleset.txt`, `lvs.txt`, "
          "`podman-images.txt`, `btrfs-device-stats.txt`, `nida-debug.tar.gz`"
          + (" (если собраны в этом запуске), логи OTA/бэкапа и `soak.csv` (если выполнялись).\n" if lang == "ru" else " (if collected in this run), OTA/backup logs, and `soak.csv` (if those runs happened).\n"))

with open(os.path.join(out, "report.md"), "w", encoding="utf-8") as f:
    f.write("".join(md))

payload = {
    "host": socket.gethostname(),
    "os_info": host_os,
    "verdict": verdict,
    "passed": not fails and not pend_core and not pend_rest,
    "blocks": block_summary,
    "not_run_scenarios": not_run,
    "counts": {s: sum(1 for r in all_items if r["status"] == s) for s in ("OK", "FAIL", "WARN", "SKIP", "PENDING")},
    "items": all_items,
}
with open(os.path.join(out, "report.json"), "w", encoding="utf-8") as f:
    json.dump(payload, f, ensure_ascii=False, indent=2)

print((f"\nВердикт: {verdict}" if lang == "ru" else f"\nVerdict: {verdict}"))
print(" ".join(f"{k}={v}" for k, v in payload["counts"].items()))
print((f"Отчёты: {os.path.join(out, 'report.md')} , {os.path.join(out, 'report.json')}" if lang == "ru" else f"Reports: {os.path.join(out, 'report.md')} , {os.path.join(out, 'report.json')}"))
sys.exit(1 if fails else 0)
PY
}

cmd_auto() {
    need_root
    run_doctor_json
    ss -tulpn > "$OUT/ss-tulpn.txt" 2>&1 || true
    nft list ruleset > "$OUT/nft-ruleset.txt" 2>&1 || true
    lvs -a -o+devices,health_status > "$OUT/lvs.txt" 2>&1 || true
    podman images > "$OUT/podman-images.txt" 2>&1 || true
    btrfs device stats / > "$OUT/btrfs-device-stats.txt" 2>&1 || true
    local pretty ver cur_img
    pretty=$(. "$FS_ROOT/etc/os-release" 2>/dev/null; printf '%s' "${PRETTY_NAME:-unknown}")
    ver=$(. "$FS_ROOT/etc/os-release" 2>/dev/null; printf '%s' "${VERSION_ID:-?}")
    cur_img=$(current_atc_image); cur_img=${cur_img:-$(t img_unknown)}
    record "sys.os-info" OK "$(t os_info_title)" "$(t os_info_detail "$pretty" "$ver" "$cur_img" "$(uptime 2>/dev/null || true)")"

    if [ "$DOCTOR_JSON_OK" -eq 1 ]; then
        local counts fail_n warn_n
        counts=$(python3 - "$OUT/doctor.json" "$OUT/doctor-failures.txt" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
bad = [c for c in d["checks"] if c.get("status") == "FAIL"]
warn = [c for c in d["checks"] if c.get("status") == "WARN"]
with open(sys.argv[2], "w") as f:
    for c in bad:
        f.write(f"FAIL {c['group']}/{c['check']}: {c.get('hint','')}\n")
    for c in warn:
        f.write(f"WARN {c['group']}/{c['check']}\n")
print(f"{len(bad)} {len(warn)}")
PY
)
        fail_n=$(echo "$counts" | awk '{print $1}')
        warn_n=$(echo "$counts" | awk '{print $2}')
        if [ "$fail_n" -gt 0 ]; then
            record "svc.doctor" FAIL "$(t doctor_title)" "$(t doctor_fail_detail "$fail_n" "$warn_n")"
        else
            record "svc.doctor" OK "$(t doctor_title)" "$(t doctor_ok_detail "$warn_n")"
        fi

        local st pair
        for pair in \
            "mikopbx-image-pin:svc.image-pin:$(t title_image_pin)" \
            "timezone-set:svc.timezone:$(t title_timezone)" \
            "ntp-synchronized:svc.time-sync:$(t title_ntp)" \
            "disk-space:svc.disk-space:$(t title_disk)" \
            "security-root-ssh-denied:sec.root-ssh:$(t title_root_ssh)" \
            "nft-policy-drop:sec.nft-policy:$(t title_nft_policy)" \
            "atc-dns-configured:net.dns:$(t title_dns)" \
            "dns-resolve:net.resolve:$(t title_resolve)"; do
            st=$(doctor_check_status "${pair%%:*}" || echo SKIP)
            local rest id title
            rest="${pair#*:}"
            id="${rest%%:*}"
            title="${rest#*:}"
            record "$id" "$st" "$title" "$(t doctor_pair "$pair" "$st")"
        done

        local oc os ot pstatus
        oc=$(doctor_check_status onboard-client || echo SKIP)
        os=$(doctor_check_status onboard-secrets || echo SKIP)
        ot=$(doctor_check_status onboard-tunnel || echo SKIP)
        if [ "$oc" = "FAIL" ] || [ "$os" = "FAIL" ] || [ "$ot" = "FAIL" ]; then pstatus="FAIL"
        elif [ "$oc" = "SKIP" ] && [ "$ot" = "SKIP" ]; then pstatus="SKIP"
        elif [ "$ot" = "WARN" ] || [ "$oc" = "WARN" ]; then pstatus="WARN"
        else pstatus="OK"; fi
        record "portal.doctor" "$pstatus" "$(t portal_doctor_title)" "onboard-client=$oc, onboard-secrets=$os, onboard-tunnel=$ot"
    else
        record "svc.doctor" FAIL "$(t doctor_title)" "$(t doctor_json_bad)"
    fi

    local code
    if atc_active; then
        code=$(curl -sk -m 15 -o /dev/null -w '%{http_code}' https://127.0.0.1/ 2>/dev/null || echo 000)
        case "$code" in
            200|301|302|401|403) record "svc.web" OK "$(t web_title)" "$(t web_ok "$code")" ;;
            *) record "svc.web" FAIL "$(t web_title)" "$(t web_bad_code "$code")" ;;
        esac
    else
        record "svc.web" FAIL "$(t web_title)" "$(t web_inactive)"
    fi

    local tz="$FS_ROOT/etc/timezone"
    if [ -s "$tz" ]; then
        record "sys.timezone-file" OK "$(t tz_file_title)" "$(cat "$tz")"
    fi

    local api_root api_user
    api_root=$(curl -sk -m 15 -o /dev/null -w '%{http_code}' https://127.0.0.1/pbxcore/api/v3/extensions 2>/dev/null || echo 000)
    api_user=$(su -s /bin/sh nobody -c 'curl -sk -m 15 -o /dev/null -w "%{http_code}" https://127.0.0.1/pbxcore/api/v3/extensions 2>/dev/null' 2>/dev/null || echo 000)
    if [ "$api_root" = "200" ] && [ "$api_user" != "200" ]; then
        record "sec.api-loopback" OK "$(t api_title)" "root=$api_root, nobody=$api_user"
    else
        record "sec.api-loopback" FAIL "$(t api_title)" "$(t api_fail "$api_root" "$api_user")"
    fi

    local norm_nft
    norm_nft=$(nft list chain inet filter output 2>/dev/null | tr -s '[:space:]' ' ' || true)
    if printf '%s' "$norm_nft" | grep -Fq 'oifname "lo" meta skuid != 0 tcp dport { 80, 443 } drop'; then
        record "sec.nft-loopback" OK "$(t nft_lo_title)" "$(t nft_lo_ok)"
    else
        record "sec.nft-loopback" FAIL "$(t nft_lo_title)" "$(t nft_lo_fail)"
    fi

    local port_rc=0 port_sum
    python3 - "$OUT/ss-tulpn.txt" <<'PY'
import sys
bad_ports = {3306, 5432, 6379, 27017, 2375, 2376}
hits, ext_listeners = [], []
for line in open(sys.argv[1], encoding="utf-8", errors="replace"):
    parts = line.split()
    if len(parts) < 6 or parts[0] not in ("tcp", "udp") or ":" not in parts[4]:
        continue
    addr, port_s = parts[4].rsplit(":", 1)
    addr = addr.strip("[]")
    try:
        port = int(port_s)
    except ValueError:
        continue
    if addr not in ("127.0.0.1", "127.0.0.53", "127.0.0.54", "::1"):
        ext_listeners.append(f"{parts[0]} {addr}:{port}")
        if parts[1] == "LISTEN" and port in bad_ports:
            hits.append(f"{addr}:{port} ({parts[0]})")
open(sys.argv[1] + ".summary", "w").write("\n".join(ext_listeners) + "\n")
sys.exit(1 if hits else 0)
PY
    port_rc=$?
    port_sum=$(tr '\n' ',' < "$OUT/ss-tulpn.txt.summary" 2>/dev/null | cut -c1-400)
    if [ "$port_rc" -eq 0 ]; then
        record "sec.ports" OK "$(t ports_title)" "$(t ports_ok "$port_sum")"
    else
        record "sec.ports" FAIL "$(t ports_title)" "$(t ports_fail)"
    fi

    local db_rc=0 db_leak
    python3 - "$FS_ROOT" <<'PY' || db_rc=$?
import glob, os, sys
root = sys.argv[1]
for d in (root + "/var/spool/mikopbx", root + "/var/spool/mikopbx/cf"):
    if not os.path.isdir(d) or (os.stat(d).st_mode & 0o777) != 0o700:
        sys.exit(1)
for f in glob.glob(root + "/var/spool/mikopbx/cf/**/mikopbx.db*", recursive=True):
    if os.stat(f).st_mode & 0o077:
        sys.exit(1)
sys.exit(0)
PY
    db_leak=$(su -s /bin/sh nobody -c "test -r '$FS_ROOT/var/spool/mikopbx/cf/conf/mikopbx.db' && echo LEAK" 2>/dev/null || true)
    if [ "$db_rc" -eq 0 ] && [ "$db_leak" != "LEAK" ]; then
        record "sec.db-perms" OK "$(t db_title)" "$(t db_ok)"
    else
        record "sec.db-perms" FAIL "$(t db_title)" "$(t db_fail "$db_rc" "$db_leak")"
    fi

    local atc_pw="" j_st pw_in_log=0
    [ -s "$FS_ROOT/etc/nida/atc-admin-password" ] && atc_pw=$(cat "$FS_ROOT/etc/nida/atc-admin-password")
    j_st=$(doctor_check_status atc-password-not-in-journal || echo SKIP)
    if [ -n "$atc_pw" ]; then
        if command -v journalctl >/dev/null 2>&1 && ! is_openrc; then
            if journalctl --no-pager -o cat 2>/dev/null | NIDA_CHECK_PW="$atc_pw" python3 -c 'import os,sys; sys.exit(0 if os.environ["NIDA_CHECK_PW"] in sys.stdin.buffer.read().decode("utf-8", "replace") else 1)'; then pw_in_log=1; fi
        elif [ -f "$FS_ROOT/var/log/messages" ]; then
            if NIDA_CHECK_PW="$atc_pw" python3 -c 'import os,sys; sys.exit(0 if os.environ["NIDA_CHECK_PW"] in open(sys.argv[1], errors="replace").read() else 1)' "$FS_ROOT/var/log/messages"; then pw_in_log=1; fi
        fi
    fi
    if [ "$j_st" = "OK" ] && [ "$pw_in_log" -eq 0 ]; then
        record "sec.pw-journal" OK "$(t pw_title)" "$(t pw_ok "$j_st")"
    else
        record "sec.pw-journal" FAIL "$(t pw_title)" "$(t pw_fail "$j_st" "$pw_in_log")"
    fi

    if [ -s "$FS_ROOT/var/lib/nida/doctor-last.json" ] && python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$FS_ROOT/var/lib/nida/doctor-last.json" 2>/dev/null; then
        local age sched=0
        age=$(( $(date +%s) - $(stat -c %Y "$FS_ROOT/var/lib/nida/doctor-last.json" 2>/dev/null || echo 0) ))
        if is_openrc; then
            grep -q nida-doctor-scheduled "$FS_ROOT/etc/crontabs/root" 2>/dev/null && sched=1 || true
        else
            systemctl is-enabled --quiet nida-doctor-scheduled.timer 2>/dev/null && sched=1 || true
        fi
        if [ "$sched" -eq 1 ] && [ "$age" -le 900 ]; then
            record "svc.doctor-timer" OK "$(t timer_title)" "$(t timer_ok "$age")"
        else
            record "svc.doctor-timer" WARN "$(t timer_title)" "$(t timer_warn "$sched" "$age")"
        fi
    else
        record "svc.doctor-timer" WARN "$(t timer_title)" "$(t timer_missing)"
    fi

    local nd_bin nd_rc leak_rc=1
    nd_bin="$(find_bin nida-debug || true)"
    if [ -n "$nd_bin" ]; then
        nd_rc=0
        "$nd_bin" --out "$OUT/nida-debug.tar.gz" > "$OUT/nida-debug-path.log" 2>"$OUT/nida-debug-err.log" || nd_rc=$?
        if [ -s "$OUT/nida-debug.tar.gz" ] && [ "$nd_rc" -eq 0 ]; then
            if tar -xOzf "$OUT/nida-debug.tar.gz" 2>/dev/null | NIDA_CHECK_PW="$atc_pw" python3 -c '
import os, re, sys
data = sys.stdin.buffer.read().decode("utf-8", errors="replace")
pw = os.environ.get("NIDA_CHECK_PW", "")
bad = bool(re.search(r"PrivateKey[ \t]*=[ \t]*[^<\s]", data))
bad = bad or bool(re.search(r"BEGIN [A-Z ]*PRIVATE KEY", data))
bad = bad or bool(pw and pw in data)
sys.exit(0 if not bad else 1)'; then
                leak_rc=0
            fi
        fi
        if [ "$nd_rc" -eq 0 ] && [ "$leak_rc" -eq 0 ]; then
            record "sec.debug-archive" OK "$(t debug_title)" "$(t debug_ok)"
        else
            record "sec.debug-archive" FAIL "$(t debug_title)" "$(t debug_fail "$nd_rc" "$leak_rc")"
        fi
    else
        record "sec.debug-archive" FAIL "$(t debug_title)" "$(t debug_missing)"
    fi

    local b_err
    b_err=$(btrfs_err_count)
    if [ "$b_err" = "0" ]; then
        record "disk.btrfs-errors" OK "$(t btrfs_title)" "$(t btrfs_ok)"
    else
        record "disk.btrfs-errors" FAIL "$(t btrfs_title)" "$(t btrfs_fail "$b_err")"
    fi

    if raid1_present; then
        local health
        health=$(raid1_health)
        if [ -n "$health" ]; then
            record "mirror.layout" FAIL "$(t mirror_title)" "$(t mirror_degraded "$health")"
        else
            record "mirror.layout" OK "$(t mirror_title)" "$(t mirror_ok)"
        fi
        touch "$OUT/mirror.expected"
    elif [ "$EXPECT_MIRROR" -eq 1 ] || [ -f "$OUT/mirror.expected" ]; then
        record "mirror.layout" FAIL "$(t mirror_title)" "$(t mirror_fail)"
    else
        record "mirror.layout" SKIP "$(t mirror_title)" "$(t mirror_skip)"
    fi

    local srtp_a srtp_b srtp_n
    srtp_a=$(podman logs mikopbx 2>/dev/null | grep -c -F 'Could not set SRTP policies' || true)
    srtp_b=$(podman exec mikopbx sh -c 'grep -R -F "Could not set SRTP policies" /var/log /storage 2>/dev/null | wc -l' 2>/dev/null || echo 0)
    srtp_n=$(( ${srtp_a:-0} + ${srtp_b:-0} ))
    if [ "$srtp_n" -eq 0 ]; then
        record "voice.srtp-log" OK "$(t srtp_title)" "$(t srtp_ok)"
    else
        record "voice.srtp-log" WARN "$(t srtp_title)" "$(t srtp_warn "$srtp_n")"
    fi

    if [ -f "$FS_ROOT/etc/nida/tpm.json" ]; then
        # tpm.json пишется всегда; без TPM 2.0 проверка не применима.
        local tpm
        tpm=$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
if not d.get("present") or str(d.get("version")) != "2": print("none")
else: print("ok" if d.get("usable") is True else "fail")' "$FS_ROOT/etc/nida/tpm.json" 2>/dev/null || true)
        case "$tpm" in
            ok) record "portal.tpm" OK "$(t tpm_title)" "usable=true" ;;
            none) record "portal.tpm" SKIP "$(t tpm_title)" "$(t tpm_none)" ;;
            fail) record "portal.tpm" FAIL "$(t tpm_title)" "$(t tpm_fail)" ;;
            *) record "portal.tpm" FAIL "$(t tpm_title)" "$(t tpm_bad)" ;;
        esac
    else
        record "portal.tpm" SKIP "$(t tpm_title)" "$(t tpm_skip)"
    fi

    local portal_used=0
    if ls "$FS_ROOT"/etc/nida/onboard/*.sealed >/dev/null 2>&1; then portal_used=1; fi
    if ip link show wg-box >/dev/null 2>&1; then portal_used=1; fi
    if [ -s "$FS_ROOT/usr/share/nida/portal-signing-keys.json" ] && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if isinstance(d, dict) and len(d) > 0 else 1)' "$FS_ROOT/usr/share/nida/portal-signing-keys.json" 2>/dev/null; then
        record "portal.signing-key" OK "$(t sign_title)" "$(t sign_ok)"
    elif [ "$portal_used" -eq 1 ]; then
        record "portal.signing-key" FAIL "$(t sign_title)" "$(t sign_fail)"
    else
        record "portal.signing-key" SKIP "$(t sign_title)" "$(t sign_skip)"
    fi

    if ip link show wg-box >/dev/null 2>&1 && command -v wg >/dev/null 2>&1; then
        local now last_hs age_hs
        now=$(date +%s)
        last_hs=$(wg show wg-box latest-handshakes 2>/dev/null | awk '{print $2}' | sort -n | tail -1)
        last_hs=${last_hs:-0}
        if [ "$last_hs" -gt 0 ] 2>/dev/null; then
            age_hs=$(( now - last_hs ))
            if [ "$age_hs" -le 300 ]; then
                record "portal.wg-handshake" OK "$(t wg_title)" "$(t wg_ok "$age_hs")"
            else
                record "portal.wg-handshake" WARN "$(t wg_title)" "$(t wg_old "$age_hs")"
            fi
        else
            record "portal.wg-handshake" WARN "$(t wg_title)" "$(t wg_none)"
        fi
    else
        record "portal.wg-handshake" SKIP "$(t wg_title)" "$(t wg_skip)"
    fi

    if [ "$INTERACTIVE" -eq 1 ]; then
        ask_human "voice.test-call" "$(t manual_call_title)" "$(t manual_call_hint)"
        ask_human "voice.aes-gcm-call" "$(t manual_aes_title)" "$(t manual_aes_hint)"
        ask_human "sec.ssh-login" "$(t manual_ssh_title)" "$(t manual_ssh_hint)"
        if grep -q '^ota\.post-update	.*PENDING' "$TSV" 2>/dev/null; then
            ask_human "ota.post-update-call" "$(t ota_call_title)" "$(t ota_call_hint)"
        fi
        if grep -q '^ota\.rollback	.*PENDING' "$TSV" 2>/dev/null; then
            ask_human "ota.rollback-call" "$(t rb_call_title)" "$(t rb_call_hint)"
        fi
    fi

    cmd_report
}

cmd_mark() {
    local id="$1" ans="$2" note="${3-}" st
    [ -n "$id" ] || { echo "$(t mark_need_id)" >&2; exit 2; }
    note="${note# }"
    case "$ans" in
        ok|OK|yes|Yes|YES|ок|o|O|y|Y|1) st="OK" ;;
        no|No|NO|fail|Fail|FAIL|нет|н|n|N|0) st="FAIL" ;;
        skip|Skip|SKIP|пропуск|п|s|S) st="SKIP" ;;
        *) echo "$(t mark_bad_status)" >&2; exit 2 ;;
    esac
    local title="$id"
    if [ -f "$TSV" ]; then
        local found
        found=$(awk -F '\t' -v id="$id" '$1 == id {print $3; exit}' "$TSV")
        [ -n "$found" ] && title="$found"
    fi
    case "$id" in
        voice.test-call) title="$(t manual_call_title)" ;;
        voice.aes-gcm-call) title="$(t manual_aes_title)" ;;
        voice.trunk-in) title="$(t trunk_in_title)" ;;
        voice.trunk-out) title="$(t trunk_out_title)" ;;
        sec.ssh-login) title="$(t manual_ssh_title)" ;;
        ota.post-update-call) title="$(t ota_call_title)" ;;
        ota.rollback-call) title="$(t rb_call_title)" ;;
    esac
    case "$id" in
        powercut.c*)
            # Вручную закрывается только неподтверждённый веб-вход.
            local detail web=ok
            detail=$(awk -F '\t' -v id="$id" '$1 == id {print $4; exit}' "$TSV" 2>/dev/null || true)
            if [ "$st" = SKIP ] || [[ "$detail" != *web_ok=PENDING* ]]; then
                echo "$(t pc_mark_bad "$id")" >&2; exit 2
            fi
            [ "$st" = OK ] || web=fail
            [ "$(row_status "$id")" != FAIL ] || st=FAIL
            note="${detail/web_ok=PENDING/web_ok=$web}${note:+; $note}"
            ;;
    esac
    record "$id" "$st" "$title" "${note:-$(t marked_by_op)}"
    case "$id" in
        powercut.c*) load_cycles; powercut_summary ;;
    esac
    cmd_report
}

# Без --cycles берём длину серии из прошлого запуска.
load_cycles() {
    [ -n "$CYCLES" ] || CYCLES=$(cat "$OUT/powercut.target" 2>/dev/null || true)
    [ -n "$CYCLES" ] || CYCLES=10
    case "$CYCLES" in (*[!0-9]*|""|0) echo "$(t cycles_invalid)" >&2; exit 2 ;; esac
}

cmd_powercut() {
    need_root
    load_cycles
    local cf="$OUT/powercut.count" prev=0 n
    [ -f "$cf" ] && prev=$(cat "$cf" 2>/dev/null || echo 0)
    case "$prev" in (*[!0-9]*|"") prev=0 ;; esac
    local boot_id
    read_boot_id; boot_id="$BOOT_ID"
    if [ "$prev" -gt 0 ] && [ "$boot_id" = "$(cat "$OUT/powercut.boot_id" 2>/dev/null || true)" ]; then
        echo "$(t pc_no_reboot "$prev")" >&2; exit 1
    fi
    n=$(( prev + 1 ))
    echo "$n" > "$cf"
    echo "$boot_id" > "$OUT/powercut.boot_id"
    echo "$CYCLES" > "$OUT/powercut.target"

    local d_rc b_err svc mirror_info cyc_ok=1
    wait_atc_settled
    d_rc=$(doctor_quiet_rc)
    b_err=$(btrfs_err_count)
    if atc_active; then svc=active; else svc=inactive; cyc_ok=0; fi
    mirror_info="single"
    if [ -f "$OUT/mirror.expected" ] || [ "$EXPECT_MIRROR" -eq 1 ] || raid1_present; then
        if ! raid1_present; then mirror_info="MISSING_RAID"; cyc_ok=0
        elif [ -n "$(raid1_health)" ]; then mirror_info="DEGRADED_RAID"; cyc_ok=0
        else mirror_info="raid1"; fi
    fi
    if [ "$d_rc" -ne 0 ] || [ "$b_err" -ne 0 ]; then cyc_ok=0; fi
    if [ "$n" -gt "$CYCLES" ]; then cyc_ok=0; fi

    local web_state="n/a"
    if [ "$n" = "1" ] || [ "$n" = "$((CYCLES / 2))" ] || [ "$n" = "$CYCLES" ]; then
        web_state="PENDING"
        if has_tty; then
            local a
            while true; do
                t pc_prompt "$n" "$CYCLES" >/dev/tty
                IFS= read -r a </dev/tty || break
                case "$a" in
                    ok|OK|yes|Yes|YES|ок|o|O|y|Y) web_state="ok"; break ;;
                    no|No|NO|fail|Fail|FAIL|нет|н|n|N) web_state="fail"; cyc_ok=0; break ;;
                    *) t pc_retry >/dev/tty; printf '\n' >/dev/tty ;;
                esac
            done
        fi
    fi

    local note st
    note="$(t pc_note "$n" "$d_rc" "$b_err" "$svc" "$mirror_info" "$web_state")"
    st="OK"
    [ "$cyc_ok" -eq 1 ] || st="FAIL"
    if [ "$web_state" = "PENDING" ] && [ "$cyc_ok" -eq 1 ]; then st="WARN"; fi
    record "powercut.c$(printf '%03d' "$n")" "$st" "$(t pc_cycle_title "$n" "$CYCLES")" "$note"

    powercut_summary
    cmd_report
}

powercut_summary() {
    local cid s title detail count=0 failc=0 webpend=0
    if [ -f "$TSV" ]; then
        while IFS=$'\t' read -r cid s title detail; do
            case "$cid" in powercut.c*) ;; *) continue ;; esac
            count=$((count + 1))
            [ "$s" = "FAIL" ] && failc=$((failc + 1))
            case "$detail" in *web_ok=PENDING*) webpend=1 ;; esac
        done < "$TSV"
    fi
    if [ "$failc" -gt 0 ] || [ "$count" -gt "$CYCLES" ]; then
        record "powercut.summary" FAIL "$(t pc_sum_title)" "$(t pc_sum_fail "$failc" "$count" "$CYCLES")"
    elif [ "$count" -ge "$CYCLES" ] && [ "$webpend" -eq 0 ]; then
        record "powercut.summary" OK "$(t pc_sum_ok_title)" "$(t pc_sum_ok "$count" "$CYCLES")"
    else
        record "powercut.summary" PENDING "$(t pc_sum_title)" "$(t pc_sum_pend "$count" "$CYCLES" "$webpend")"
    fi
}

# Фаза определяется по состоянию зеркала: без диска — загрузка и звонок,
# с обоими — синхронизация. Состояние: "<раунд> <pull|back> <boot_id>".
cmd_mirror() {
    need_root
    read_boot_id
    raid1_present || { echo "$(t mir_no_raid)" >&2; exit 1; }
    local sf="$OUT/mirror.state" n phase prev health pct pv dev uuid i st id
    health=$(raid1_health)
    pct=$(raid1_sync)
    touch "$OUT/mirror.expected"
    if [ ! -s "$sf" ]; then
        if [ -n "$health" ] || ! raid1_synced "$pct"; then
            echo "$(t mir_need_full "${health:--}" "${pct:-?}")" >&2; exit 1
        fi
        echo "1 pull $BOOT_ID" > "$sf"
        for n in 1 2; do
            record "mirror.disk$n-boot" PENDING "$(t mir_boot_title "$n")" "$(t mir_pull "$n")"
            record "mirror.disk$n-call" PENDING "$(t mir_call_title "$n")" "$(t mir_call_hint)"
            record "mirror.disk$n-sync" PENDING "$(t mir_sync_title "$n")" "$(t mir_back)"
        done
        t mir_pull 1; echo
        cmd_report
        return
    fi
    read -r n phase prev < "$sf"
    [ "$n" -le 2 ] || { t mir_done; echo; cmd_report; return; }
    # В фазе pull FAIL у загрузки мог поставить только оператор через mark.
    if [ "$phase" = pull ] && [ "$(row_status "mirror.disk$n-boot")" = FAIL ]; then
        echo "$(t mir_stopped "mirror.disk$n-boot")" >&2; exit 1
    fi
    need_reboot "$prev"

    if [ -n "$health" ]; then
        pv=$(present_pvs)
        [ "$(grep -c . <<< "$pv")" = 1 ] || { echo "$(t mir_no_pv "$(grep -c . <<< "$pv")")" >&2; exit 1; }
        read -r dev uuid <<< "$pv"
        if [ "$n" = 2 ] && [ "$uuid" = "$(cat "$OUT/mirror.disk1.pv" 2>/dev/null)" ]; then
            echo "$(t mir_same)" >&2; exit 1
        fi
        echo "$uuid" > "$OUT/mirror.disk$n.pv"
        st=FAIL
        for i in $(seq 1 61); do
            if web_code; then st=OK; break; fi
            [ "$i" -eq 61 ] || sleep 5
        done
        lvs -a -o+devices,health_status > "$OUT/lvs-disk$n-out.txt" 2>&1 || true
        record "mirror.disk$n-boot" "$st" "$(t mir_boot_title "$n")" "$(t mir_boot_detail "$dev" "$uuid" "$health" "$WEB_CODE")"
        echo "$n back $prev" > "$sf"
        id="mirror.disk$n-call"
        if [ "$(row_status "$id")" = PENDING ]; then
            if [ "$INTERACTIVE" -eq 1 ]; then
                ask_human "$id" "$(t mir_call_title "$n")" "$(t mir_call_hint)"
            else
                record "$id" PENDING "$(t mir_call_title "$n")" "$(t manual_pending "$(t mir_call_hint)" "$id")"
            fi
        fi
        t mir_back; echo
    elif [ "$phase" = pull ]; then
        if [ "$n" = 1 ]; then echo "$(t mir_pull 1)" >&2; else echo "$(t mir_pull2)" >&2; fi
        exit 1
    elif [ -z "$pct" ] || [[ "$pct" == *'?'* ]]; then
        record "mirror.disk$n-sync" FAIL "$(t mir_sync_title "$n")" "$(t mir_sync_bad "${pct:-?}")"
    elif ! raid1_synced "$pct"; then
        record "mirror.disk$n-sync" PENDING "$(t mir_sync_title "$n")" "$(t mir_sync_wait "$pct")"
    else
        lvs -a -o+devices,health_status > "$OUT/lvs-disk$n-back.txt" 2>&1 || true
        record "mirror.disk$n-sync" OK "$(t mir_sync_title "$n")" "$(t mir_sync_ok "$pct")"
        echo "$(( n + 1 )) pull $BOOT_ID" > "$sf"
        if [ "$n" = 1 ]; then t mir_pull2; echo; fi
    fi
    cmd_report
}

# connect-answer.json есть с момента подтверждения на портале; state.json
# nida-onboard пишет только после handshake, до этого повторяет попытки.
wait_portal_state() {
    local i
    for i in $(seq 1 60); do
        [ ! -f "$1" ] && [ -f "$2" ] || break
        sleep 5
    done
    [ -f "$1" ]
}

cmd_portal() {
    need_root
    read_boot_id
    local bf="$OUT/portal.boot_id" state="$FS_ROOT/etc/nida/onboard/state.json" st=FAIL
    local answer="$FS_ROOT/etc/nida/onboard/connect-answer.json"
    if [ -s "$bf" ]; then
        need_reboot "$(cat "$bf")"
        if [ ! -f "$state" ]; then
            WG_DETAIL="$(t por_lost)"
        elif wait_wg; then
            st=OK
        fi
        record "portal.after-reboot" "$st" "$(t por_rb_title)" "$WG_DETAIL"
    elif [ ! -f "$state" ] && [ -f "$answer" ] && ! wait_portal_state "$state" "$answer"; then
        record "portal.connect" FAIL "$(t por_conn_title)" "$(t por_stuck)"
    elif [ ! -f "$state" ]; then
        record "portal.connect" PENDING "$(t por_conn_title)" "$(t por_conn_hint)"
    else
        if wait_wg; then
            st=OK
            echo "$BOOT_ID" > "$bf"
            record "portal.after-reboot" PENDING "$(t por_rb_title)" "$(t por_rb_hint)"
        fi
        record "portal.connect" "$st" "$(t por_conn_title)" "$WG_DETAIL"
    fi
    cmd_report
}

cmd_ota() {
    need_root
    if [ "$ASSUME_YES" -ne 1 ] && ! has_tty; then
        echo "$(t ota_need_tty)" >&2
        exit 3
    fi
    local pkg="$POS1"
    if [ -z "$pkg" ] || [ ! -f "$pkg" ]; then
        echo "$(t ota_need_pkg)" >&2; exit 2
    fi
    [ -f "${pkg}.asc" ] || { echo "$(t ota_need_sig "${pkg}.asc")" >&2; exit 2; }
    local ub nsnap
    ub="$(find_bin nida-update || true)"
    [ -x "$ub" ] || { echo "$(t ota_need_bin)" >&2; exit 1; }
    nsnap="$(find_bin nida-snapshot || true)"
    [ -x "$nsnap" ] || nsnap="/opt/nida/nida-snapshot"

    current_atc_image > "$OUT/ota-pre-image.txt"
    local pre_cnt_before
    pre_cnt_before=$(bash "$nsnap" list 2>/dev/null | grep -c pre-update || true)

    local tmpd rc=0 out_txt pre_cnt_after
    tmpd="$(mktemp -d)"
    ln -s "$(readlink -f "$pkg")" "$tmpd/pkg.tar"
    printf 'corrupted-signature-for-negative-test\n' > "$tmpd/pkg.tar.asc"
    # Копия без лога: иначе doctor (ota-last-result) увидит ошибку подписи.
    sed 's|^LOG=.*|LOG=/dev/null|' "$ub" > "$tmpd/nida-update"
    out_txt=$(bash "$tmpd/nida-update" "$tmpd/pkg.tar" </dev/null 2>&1) || rc=$?
    printf '%s\n' "$out_txt" > "$OUT/ota-bad-sig.log"
    rm -rf "$tmpd"
    pre_cnt_after=$(bash "$nsnap" list 2>/dev/null | grep -c pre-update || true)
    if [ "$rc" -ne 0 ] && printf '%s' "$out_txt" | grep -Fq 'GPG-подпись пакета НЕВЕРНА' && [ "$pre_cnt_before" = "$pre_cnt_after" ]; then
        record "ota.bad-sig" OK "$(t ota_bad_title)" "$(t ota_bad_ok "$rc")"
    else
        record "ota.bad-sig" FAIL "$(t ota_bad_title)" "$(t ota_bad_fail "$rc" "$pre_cnt_before" "$pre_cnt_after")"
    fi

    t ota_running "$pkg"; echo
    local t0 t1 dur urc=0
    t0=$(date +%s)
    if [ "$ASSUME_YES" -eq 1 ]; then
        # setsid отвязывает от терминала: nida-update читает ответ из /dev/tty.
        NIDA_ASSUME_YES=1 setsid -w bash "$ub" "$pkg" </dev/null 2>&1 | tee "$OUT/ota-update.log" || urc=${PIPESTATUS[0]}
    else
        t ota_yes_hint; echo
        bash "$ub" "$pkg" </dev/tty 2>&1 | tee "$OUT/ota-update.log" || urc=${PIPESTATUS[0]}
    fi
    t1=$(date +%s)
    dur=$(( t1 - t0 ))
    if [ "$urc" -eq 0 ] && grep -qx 'отменено' "$OUT/ota-update.log"; then
        echo "$(t ota_declined)" >&2
        exit 3
    fi
    # Результаты прошлого отката к новому обновлению не относятся.
    rm -f "$OUT/ota-rollback-target.txt" "$OUT/ota-rollback-state.txt"
    if [ -f "$TSV" ]; then
        awk -F '\t' 'index($1, "ota.rollback") != 1' "$TSV" > "$OUT/.results.$$"
        mv "$OUT/.results.$$" "$TSV"
    fi

    rerun_heal
    local has_pre=0
    bash "$nsnap" list 2>/dev/null | grep -q pre-update && has_pre=1 || true
    if [ "$urc" -eq 0 ] && grep -q 'OK: обновление АТС завершено' "$OUT/ota-update.log" && [ "$has_pre" -eq 1 ]; then
        record "ota.apply" OK "$(t ota_apply_title)" "$(t ota_apply_ok "$dur")"
    else
        record "ota.apply" FAIL "$(t ota_apply_title)" "$(t ota_apply_fail "$urc" "$has_pre")"
    fi

    local drc cur_img
    wait_atc_settled
    drc=$(doctor_quiet_rc)
    cur_img=$(current_atc_image); cur_img=${cur_img:-?}
    if [ "$drc" -eq 0 ] && atc_active; then
        record "ota.health" OK "$(t ota_health_title)" "$(t ota_health_ok "$cur_img" "$(cat "$OUT/ota-pre-image.txt" 2>/dev/null)")"
    else
        record "ota.health" FAIL "$(t ota_health_title)" "$(t ota_health_fail "$cur_img" "$drc")"
    fi
    record "ota.post-update-call" PENDING "$(t ota_call_title)" "$(t ota_call_pending)"
    cmd_report
}

# Подтома, в которые nida-rollback переименовывает прежний корень.
rolled_back_subvols() {
    local list
    list=$(btrfs subvolume list / 2>/dev/null) || return 1
    awk '{sub(/.*\//, "", $NF)} $NF ~ /^@\.rolled-back-/ {print $NF}' <<< "$list"
}

cmd_rollback() {
    need_root
    local mnt fstype old
    mnt=$(findmnt -n -o TARGET -T "$OUT" 2>/dev/null || true)
    fstype=$(findmnt -n -o FSTYPE -T "$OUT" 2>/dev/null || true)
    case "$fstype:$mnt" in
        *:/|*:"/var/log"|*:/var/spool/mikopbx|*:/var/spool/mikopbx/*|tmpfs:*|*:)
            echo "$(t rb_out_lost "$OUT" "${mnt:-?}" "${fstype:-?}")" >&2; exit 3 ;;
    esac
    local rb snap want nsnap parts part name names="" missing=""
    rb="$(find_bin nida-rollback || true)"
    [ -x "$rb" ] || { echo "$(t rb_missing)" >&2; exit 1; }
    want="${POS1:-pre-update}"
    snap="$want"
    # nida-rollback 1.4.13 ждёт полное имя и останавливает АТС до проверки снапшота.
    nsnap="$(find_bin nida-snapshot || true)"
    parts=$(bash "$nsnap" list 2>/dev/null | awk 'NF > 1 && $(NF-1) == "path" {print $NF}')
    while IFS= read -r part; do
        case "$part" in
            @snapshots/*-@) name="${part%-@}" ;;
            @snapshots/*-@var_log) name="${part%-@var_log}" ;;
            .snapshots/*-mikopbx-cf) name="${part%-mikopbx-cf}" ;;
            .snapshots/*-mikopbx-storage) name="${part%-mikopbx-storage}" ;;
            *) continue ;;
        esac
        names="$names${name#*/}"$'\n'
    done <<< "$parts"
    if ! grep -Fxq -- "$want" <<< "$names"; then
        while IFS= read -r name; do
            [[ "$name" =~ ^[0-9]{8}-[0-9]{6}-(.+)$ ]] && [ "${BASH_REMATCH[1]}" = "$want" ] && snap="$name"
        done < <(LC_ALL=C sort -u <<< "$names")
    fi
    for part in "@snapshots/$snap-@" "@snapshots/$snap-@var_log" ".snapshots/$snap-mikopbx-cf" ".snapshots/$snap-mikopbx-storage"; do
        grep -Fxq -- "$part" <<< "$parts" || missing="${missing:+$missing, }${part#*/"$snap"-}"
    done
    [ -z "$missing" ] || { echo "$(t rb_no_snap "$snap" "$missing")" >&2; exit 1; }
    if [ "$ASSUME_YES" -ne 1 ] && ! has_tty; then
        echo "$(t rb_need_tty)" >&2; exit 3
    fi
    read_boot_id
    old=$(rolled_back_subvols) || { echo "$(t rb_no_subvols)" >&2; exit 1; }
    t rb_warn; echo
    echo "$snap" > "$OUT/ota-rollback-target.txt"
    # Первая строка — boot_id, дальше подтома прошлых откатов.
    printf '%s\n%s\n' "$BOOT_ID" "$old" > "$OUT/ota-rollback-state.txt"
    sync
    if [ "$ASSUME_YES" -eq 1 ]; then
        NIDA_ASSUME_YES=1 bash "$rb" "$snap" </dev/null
    else
        bash "$rb" "$snap" </dev/tty
    fi
}

cmd_post_rollback() {
    need_root
    local drc cur_img pre_img target st detail fresh sf="$OUT/ota-rollback-state.txt"
    [ -s "$sf" ] || { echo "$(t rb_not_run "$OUT")" >&2; exit 1; }
    read_boot_id
    need_reboot "$(head -n 1 "$sf")"
    fresh=$(rolled_back_subvols | grep -vxFf <(tail -n +2 "$sf") || true)
    wait_atc_settled
    drc=$(doctor_quiet_rc)
    cur_img=$(current_atc_image); cur_img=${cur_img:-?}
    pre_img=$(cat "$OUT/ota-pre-image.txt" 2>/dev/null || echo "?")
    target=$(cat "$OUT/ota-rollback-target.txt" 2>/dev/null || echo "?")
    if [ -n "$fresh" ] && [ "$drc" -eq 0 ] && atc_active && [ "$cur_img" = "$pre_img" ]; then st="OK"; else st="FAIL"; fi
    detail="$(t rb_auto_detail "$target" "$cur_img" "$pre_img" "$drc")"
    [ -n "$fresh" ] || detail="$(t rb_not_done); $detail"
    record "ota.rollback-auto" "$st" "$(t rb_auto_title)" "$detail"
    record "ota.rollback" PENDING "$(t rb_manual_title)" "$(t rb_manual_detail "$st")"
    cmd_report
}

cmd_backup() {
    need_root
    local mnt="$POS1" bb rc=0
    [ -n "$mnt" ] && [ -d "$mnt" ] && [ -w "$mnt" ] || { echo "$(t bak_need_dir)" >&2; exit 2; }
    if command -v mountpoint >/dev/null 2>&1 && ! mountpoint -q "$mnt"; then
        t bak_not_mount "$mnt"; echo
    fi
    bb="$(find_bin nida-backup || true)"
    [ -x "$bb" ] || { echo "$(t bak_missing)" >&2; exit 1; }
    bash "$bb" "$mnt" 2>&1 | tee "$OUT/nida-backup-run.log" || rc=${PIPESTATUS[0]}
    rerun_heal
    local bdir
    bdir=$(ls -dt "$mnt"/nida-backup-*.tar.zst 2>/dev/null | head -1 || true)
    if [ "$rc" -eq 0 ] && [ -n "$bdir" ] && [ -d "$bdir" ] && atc_active; then
        record "backup.create" OK "$(t bak_create_title)" "$(t bak_create_ok "$bdir")"
    else
        record "backup.create" FAIL "$(t bak_create_title)" "$(t bak_create_fail "$rc" "$bdir")"
    fi
    if [ -n "$bdir" ] && verify_backup_dir "$bdir"; then
        record "backup.sha256" OK "$(t bak_sha_title)" "$(t bak_sha_ok)"
        printf '%s\n' "$bdir" > "$OUT/last-backup-dir.txt"
    else
        record "backup.sha256" FAIL "$(t bak_sha_title)" "$(t bak_sha_fail "$bdir")"
    fi
    cmd_report
}

verify_backup_dir() {
    local bdir="$1" sums f
    [ -d "$bdir" ] && [ -f "$bdir/SHA256SUMS" ] && [ -f "$bdir/data.tar.zst" ] && [ -f "$bdir/backup-manifest.json" ] || return 1
    # nida-backup 1.4.13 пишет в SHA256SUMS пути временного каталога.
    sums=$(sed 's#^\([0-9a-fA-F]\{64\} [ *]\).*/#\1#' "$bdir/SHA256SUMS")
    (
        cd "$bdir" || exit 1
        for f in data.tar.zst system-etc.tar.zst; do
            grep -Eq "^[0-9a-fA-F]{64} [ *]${f//./\\.}$" <<< "$sums" || { echo "SHA256SUMS: no entry for $f"; exit 1; }
        done
        sha256sum -c - <<< "$sums"
    ) > "$OUT/backup-sha256.log" 2>&1
}

wait_atc_ready() {
    local i
    for i in $(seq 1 60); do
        if podman logs mikopbx 2>/dev/null | grep -q 'All services are fully loaded welcome'; then
            return 0
        fi
        sleep 5
    done
    return 1
}

cmd_restore_data() {
    need_root
    local bdir="$POS1"
    if ! verify_backup_dir "$bdir"; then
        echo "$(t rst_bad "$bdir" "$OUT/backup-sha256.log")" >&2
        exit 1
    fi
    t rst_warn1 "$bdir"; echo
    t rst_warn2; echo
    if [ "$ASSUME_YES" -ne 1 ]; then
        local ans
        if has_tty; then
            t rst_prompt >/dev/tty
            IFS= read -r ans </dev/tty || ans=""
        else
            ans=""
        fi
        [ "$ans" = "RESTORE" ] || { t rst_cancel; echo; exit 3; }
    fi

    local t0 t1 rrc=0
    t0=$(date +%s)
    atc_ctl stop || rrc=$?
    if [ "$rrc" -eq 0 ]; then
        tar -C "${FS_ROOT:-/}" --zstd -xf "$bdir/data.tar.zst" > "$OUT/restore-extract.log" 2>&1 || rrc=$?
    fi
    atc_ctl start || true
    rerun_heal
    if [ "$rrc" -eq 0 ] && wait_atc_ready; then
        t1=$(date +%s)
        local drc
        wait_atc_settled
        drc=$(doctor_quiet_rc)
        if [ "$drc" -eq 0 ]; then
            record "backup.restore" OK "$(t rst_title)" "$(t rst_ok "$(( t1 - t0 ))")"
        else
            record "backup.restore" FAIL "$(t rst_title)" "$(t rst_doctor "$drc")"
        fi
    else
        t1=$(date +%s)
        record "backup.restore" FAIL "$(t rst_title)" "$(t rst_fail "$rrc")"
    fi
    cmd_report
}

cmd_soak() {
    need_root
    case "$HOURS" in (*[!0-9]*|""|0) echo "$(t hours_invalid)" >&2; exit 2 ;; esac
    case "$INTERVAL" in (*[!0-9]*|""|0) echo "$(t interval_invalid)" >&2; exit 2 ;; esac
    echo "$HOURS" > "$OUT/soak.hours"
    echo "$INTERVAL" > "$OUT/soak.interval"
    local csv="$OUT/soak.csv" end_t
    if [ ! -s "$csv" ]; then
        echo "epoch,time,doctor_rc,mem_avail_mb,var_used_pct,pids,restarts" > "$csv"
    fi
    end_t=$(( $(date +%s) + HOURS * 3600 ))
    t soak_start "$csv" "$INTERVAL" "$HOURS"; echo
    record "soak.run" PENDING "$(t soak_pend_title)" "$(t soak_start "$csv" "$INTERVAL" "$HOURS")"
    cmd_report >/dev/null || true
    while [ "$(date +%s)" -lt "$end_t" ]; do
        local ts_ep ts doctor_rc ma vp pc rc
        ts_ep=$(date +%s)
        ts=$(date -Is)
        doctor_rc=$(doctor_quiet_rc)
        ma=$(free -m | awk '/Mem:/{print $7}')
        vp=$(df -P /var 2>/dev/null | awk 'NR==2{gsub("%","",$5); print $5}')
        pc=$(ls -d /proc/[0-9]* 2>/dev/null | wc -l)
        if is_openrc; then
            rc="NA"
        else
            rc=$(systemctl show mikopbx -p NRestarts --value 2>/dev/null || echo NA)
        fi
        printf '%s,%s,%s,%s,%s,%s,%s\n' "$ts_ep" "$ts" "$doctor_rc" "${ma:-0}" "${vp:-0}" "${pc:-0}" "$rc" >> "$csv"
        sleep "$INTERVAL"
    done
    cmd_soak_eval
}

cmd_soak_eval() {
    python3 - "$OUT" "$HOURS" "$INTERVAL" "$LANG_UI" <<'PY'
import csv, os, re, shutil, statistics, subprocess, sys

out = sys.argv[1]
lang = sys.argv[4]
def read_int(name, default):
    p = os.path.join(out, name)
    if os.path.exists(p):
        try:
            return int(open(p).read().strip())
        except ValueError:
            pass
    return default

hours = read_int("soak.hours", int(sys.argv[2]))
interval = read_int("soak.interval", int(sys.argv[3]))
target_s = hours * 3600

csv_path = os.path.join(out, "soak.csv")
rows = []
if os.path.exists(csv_path):
    with open(csv_path, encoding="utf-8") as f:
        for r in csv.DictReader(f):
            try:
                rows.append({
                    "epoch": int(r["epoch"]), "doctor_rc": int(r["doctor_rc"]),
                    "mem": int(r["mem_avail_mb"]), "var": int(r["var_used_pct"]),
                    "restarts": None if r.get("restarts") in (None, "", "NA") else int(r["restarts"]),
                })
            except (ValueError, KeyError):
                continue

results = []
if len(rows) < 2:
    print("soak-eval: soak.csv has fewer than two valid samples" if lang != "ru" else "soak-eval: в soak.csv меньше двух валидных замеров")
    sys.exit(2)

first, last = rows[0]["epoch"], rows[-1]["epoch"]
span_s = last - first + interval
gaps = sum(1 for a, b in zip(rows, rows[1:]) if b["epoch"] - a["epoch"] > 2 * interval)
bad_doc = sum(1 for r in rows if r["doctor_rc"] != 0)
restarts = [r["restarts"] for r in rows if r["restarts"] is not None]
# После сброса счётчика (перезагрузка) новое значение целиком идёт в прирост.
r_delta = sum(b - a if b >= a else b for a, b in zip(restarts, restarts[1:])) if restarts else None

warm = [r["mem"] for r in rows if r["epoch"] - first >= 4 * 3600]
if len(warm) >= 12:
    base, tail = statistics.median(warm[:6]), statistics.median(warm[-6:])
else:
    k = max(2, len(rows) // 5)
    base = statistics.median([r["mem"] for r in rows[:k]])
    tail = statistics.median([r["mem"] for r in rows[-k:]])
drop_pct = ((base - tail) / base * 100.0) if base > 0 else 0.0
max_var = max(r["var"] for r in rows)

complete = span_s >= (target_s - interval)
if lang == "ru":
    detail_92 = (f"замеров={len(rows)}, покрыто {span_s/3600:.1f} ч из {hours} ч, doctor_rc!=0: {bad_doc}, "
                 f"пропусков интервала: {gaps}, прирост NRestarts={r_delta}, "
                 f"просадка доступной памяти={drop_pct:.1f}%, max /var={max_var}%")
    titles = ("Длительный прогон (ещё идёт)", "Длительный прогон: деградация метрик", "Длительный прогон пройден по метрикам")
    logs_title = "Размер логов после выдержки"
    mb = "МБ"
else:
    detail_92 = (f"samples={len(rows)}, covered {span_s/3600:.1f} h of {hours} h, doctor_rc!=0: {bad_doc}, "
                 f"interval gaps: {gaps}, NRestarts delta={r_delta}, "
                 f"available memory drop={drop_pct:.1f}%, max /var={max_var}%")
    titles = ("Long run (still in progress)", "Long run: metric degradation", "Long run passed on metrics")
    logs_title = "Log size after the soak"
    mb = "MB"
if not complete:
    results.append(("soak.run", "PENDING", titles[0], detail_92))
elif bad_doc or gaps or (r_delta is not None and r_delta > 0) or drop_pct >= 10.0 or max_var >= 90:
    results.append(("soak.run", "FAIL", titles[1], detail_92))
else:
    results.append(("soak.run", "OK", titles[2], detail_92))

fs_root = os.environ.get("NIDA_CHECK_ROOT", "")
if shutil.which("journalctl") and not os.path.exists(os.path.join(fs_root, "etc/alpine-release")):
    env = dict(os.environ, LC_ALL="C")
    txt = subprocess.run(["journalctl", "-q", "--disk-usage"], capture_output=True, text=True, env=env).stdout.strip()
    m = re.search(r"take up\s+([\d.]+)\s*([KMGT])B?\b", txt, re.I)
    j_ok = True
    if m:
        mult = {"": 1, "K": 1024, "M": 1024**2, "G": 1024**3, "T": 1024**4}[m.group(2).upper()]
        j_ok = float(m.group(1)) * mult <= 300 * 1024**2
    info = f"journald: {txt}"
else:
    txt = subprocess.run(["du", "-sm", "/var/log"], capture_output=True, text=True).stdout.strip()
    j_ok = bool(txt and txt.split()[0].isdigit() and int(txt.split()[0]) <= 500)
    info = f"/var/log: {txt} {mb}"
results.append(("soak.logs", "OK" if j_ok else "WARN", logs_title, f"{info}; max /var={max_var}%"))

tsv = os.path.join(out, "results.tsv")
ids = {r[0] for r in results}
existing = []
if os.path.exists(tsv):
    existing = [l.rstrip("\n") for l in open(tsv, encoding="utf-8") if l.split("\t")[0] not in ids]
clean = lambda s: str(s).replace("\t", " ").replace("\n", " ")
for cid, st, title, det in results:
    existing.append("\t".join([cid, st, clean(title), clean(det)]))
    print(f"[{st}] {cid} — {clean(det)}")
with open(tsv, "w", encoding="utf-8") as f:
    f.write("\n".join(existing) + "\n")
PY
    local rc=$?
    [ "$rc" -ne 0 ] && return "$rc"
    cmd_report
}

case "$CMD" in
    auto) cmd_auto ;;
    mark) cmd_mark "$POS1" "$POS2" "$MARK_NOTE" ;;
    powercut) cmd_powercut ;;
    mirror) cmd_mirror ;;
    portal) cmd_portal ;;
    ota) cmd_ota ;;
    rollback) cmd_rollback ;;
    post-rollback) cmd_post_rollback ;;
    backup) cmd_backup ;;
    restore-data) cmd_restore_data ;;
    soak) cmd_soak ;;
    soak-eval) cmd_soak_eval ;;
    report) cmd_report ;;
    *) echo "$(t unknown_cmd "$PROG" "$CMD")" >&2; exit 2 ;;
esac
