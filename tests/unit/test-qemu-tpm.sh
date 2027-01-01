#!/usr/bin/env bash
# unit: стенд QEMU с TPM — флаги, swtpm, отказ без обхода при NIDA_QEMU_TPM=1
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$ROOT/scripts/test-qemu.sh"
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

grep -q 'NIDA_QEMU_TPM="${NIDA_QEMU_TPM:-0}"' "$SCRIPT" \
  && ok "по умолчанию NIDA_QEMU_TPM=0" \
  || bad "нет дефолта NIDA_QEMU_TPM=0"

grep -q 'NIDA_QEMU_TPM должен быть 0 или 1' "$SCRIPT" \
  && ok "принимаются только 0 и 1" \
  || bad "нет проверки значения NIDA_QEMU_TPM"

grep -q 'swtpm socket --tpm2' "$SCRIPT" \
  && ok "swtpm стартует как TPM 2.0" \
  || bad "нет swtpm socket --tpm2"

grep -q 'tpm-crb,tpmdev=tpm0' "$SCRIPT" \
  && ok "гостю отдаётся tpm-crb" \
  || bad "нет устройства tpm-crb"

grep -q 'tpm_version_major' "$SCRIPT" \
  && grep -q 'usable' "$SCRIPT" \
  && grep -q 'tpm2_getcap properties-fixed' "$SCRIPT" \
  && ok "после установки проверяются версия 2.0, usable и tpm2_getcap" \
  || bad "нет проверки TPM 2.0 в госте"

grep -q 'QEMU_ACCEL=tcg' "$SCRIPT" \
  && grep -q -- '-accel tcg' "$SCRIPT" \
  && ok "без /dev/kvm доступен TCG" \
  || bad "нет запасного запуска QEMU на TCG"

grep -q 'TEST_ISO_MODE=graft' "$SCRIPT" \
  && ok "опубликованный ISO можно взять без staging" \
  || bad "нет режима graft для опубликованного ISO"

grep -q -- '-boot_image any replay' "$SCRIPT" \
  && ok "graft сохраняет загрузочную запись исходного ISO" \
  || bad "graft без -boot_image any replay"

grep -q 'stop_swtpm "$1"' "$SCRIPT" \
  && ok "kill_qemu останавливает swtpm" \
  || bad "kill_qemu не останавливает swtpm"

grep -q 'swtpm socket --tpm2 --tpmstate dir=.*build/qemu/' "$SCRIPT" \
  && ok "очистка ловит swtpm с относительным dir=build/qemu" \
  || bad "очистка swtpm не ловит относительный путь состояния"

grep -Fq 'tcp::${QEMU_SSH_PORT}-:22' "$SCRIPT" \
  && grep -q 'check_guest_tpm_console' "$SCRIPT" \
  && grep -q 'guest_console_login' "$SCRIPT" \
  && grep -q 'nida-serial-mux' "$SCRIPT" \
  && grep -q 'serial.sock' "$SCRIPT" \
  && ok "SSH hostfwd и serial-проверка TPM есть" \
  || bad "нет SSH/serial проверки TPM для NIDA_QEMU_TPM=1"

grep -q 'Failed to start.\*nida-test-agent.service' "$SCRIPT" \
  && ok "обрыв агента без маркера не ждёт полный таймаут" \
  || bad "нет раннего выхода, если nida-test-agent убит без NIDA_TEST_FAIL"

grep -q 'WAIT_SCALE=3' "$SCRIPT" \
  && ok "TCG множитель ожидания равен 3" \
  || bad "TCG WAIT_SCALE не равен 3"

grep -q 'TimeoutStartSec=5400' "$ROOT/rootfs/nida-test-agent.service" \
  && ok "Debian test-agent ждёт дольше наблюдаемого TCG-прогона" \
  || bad "TimeoutStartSec агента короче TCG-прогона"

grep -q '_agent_serial.log' "$SCRIPT" \
  && ok "serial первой загрузки сохраняется до T4" \
  || bad "нет копии serial первой загрузки"

grep -q 'нет login: на serial' "$SCRIPT" \
  && ok "serial-логин без приглашения отвергается" \
  || bad "нет отказа serial-логина без login:"

grep -q 'host_tcp_open "$QEMU_SSH_PORT"' "$SCRIPT" \
  && ok "после старта ВМ SSH проверяется по открытому порту" \
  || bad "проверка TPM после старта ВМ не смотрит открытый SSH-порт"

grep -q 'BlockingIOError' "$SCRIPT" \
  && ok "serial mux не считает BlockingIOError обрывом" \
  || bad "serial mux обрывает лог на BlockingIOError"

grep -q 'serial log missing' "$SCRIPT" \
  && ok "нет serial-лога — стенд сразу падает" \
  || bad "run_qemu продолжает работу без serial-лога"

python3 - <<'PY' && ok "serial-логин ждёт запрос пароля" || bad "serial-логин шлёт пароль без Password:"
from pathlib import Path
text = Path("scripts/test-qemu.sh").read_text()
start = text.index("guest_console_login()")
end = text.index("\nsend_console()", start)
body = text[start:end]
assert "Password:" in body
PY

if grep -q 'нужна сеть user для проверки TPM' "$SCRIPT"; then
  bad "офлайн-сценарий с TPM падает из-за сети user"
else
  ok "проверка TPM при net=none идёт через serial"
fi

grep -q 'TPM_SSH_TRIES=' "$SCRIPT" \
  && ok "SSH-проверка TPM ограничена коротким числом попыток" \
  || bad "SSH-проверка TPM может ждать serial около 15 минут"

python3 - <<'PY' && ok "запись в serial FIFO ограничена по времени" || bad "send_serial может зависнуть, если mux уже вышел"
from pathlib import Path
text = Path("scripts/test-qemu.sh").read_text()
start = text.index("send_serial()")
end = text.index("\nguest_console_login()", start)
assert "timeout" in text[start:end]
PY

# Разбор ответа гостя вызывает сам стенд, не копию проверки.
ok_report=$'2\n{"present": true, "version": "2", "usable": true}\nGETCAP_OK\n'
if printf '%s' "$ok_report" | bash "$SCRIPT" parse-tpm-report >/dev/null; then
  ok "разбор ответа гостя принимает version 2, usable true и отдельную строку GETCAP_OK"
else
  bad "разбор ответа гостя отверг корректный отчёт"
fi
echoed_fail=$'2\n{"present": true, "version": "2", "usable": true}\nprintf ... && echo GETCAP_OK || echo GETCAP_FAIL\nGETCAP_FAIL\n'
if printf '%s' "$echoed_fail" | bash "$SCRIPT" parse-tpm-report >/dev/null; then
  bad "эхо команды с GETCAP_OK принято при ответе GETCAP_FAIL"
else
  ok "эхо команды с GETCAP_OK не считается успешным tpm2_getcap"
fi
sudo_glued=$'2\n{"present": true, "version": "2", "usable": true}\n[sudo] password for nida: GETCAP_OK\n'
if printf '%s' "$sudo_glued" | bash "$SCRIPT" parse-tpm-report >/dev/null; then
  ok "GETCAP_OK после sudo-приглашения без перевода строки принимается"
else
  bad "sudo-приглашение склеило GETCAP_OK и ложно отвергло успешный tpm2_getcap"
fi

selftest_fail=0
for _ in $(seq 1 20); do
  bash "$SCRIPT" guest-ssh-selftest >/dev/null || selftest_fail=1
done
if [ "$selftest_fail" = 0 ]; then
  ok "SSH-сессия не считает закрытый pty ошибкой до waitpid"
else
  bad "SSH-проверка TPM ложно падает, когда pty закрывается раньше waitpid"
fi

ssh_glued=$'nida@127.0.0.1\'s password:\n2\n{"present": true, "version": "2", "usable": true}\n[sudo] password for nida: GETCAP_OK\n'
ssh_out="$(printf '%s' "$ssh_glued" | GUEST_SSH_PASS=secret bash "$SCRIPT" filter-guest-ssh || true)"
if printf '%s\n' "$ssh_out" | grep -qx 'GETCAP_OK' \
  && ! printf '%s\n' "$ssh_out" | grep -q 'password'; then
  ok "SSH-фильтр оставляет GETCAP_OK после sudo-приглашения на той же строке"
else
  bad "SSH-фильтр съел GETCAP_OK вместе с sudo-приглашением"
fi

python3 - <<'PY' && ok "ota, backup и mirror проверяют TPM гостя" || bad "ota/backup/mirror не вызывают check_guest_tpm"
from pathlib import Path
text = Path("scripts/test-qemu.sh").read_text()
usb_start = text.index("run_usb_scenario()")
usb_end = text.index("\ntest_ota()", usb_start)
assert "check_guest_tpm" in text[usb_start:usb_end], "run_usb_scenario"
for name, nxt in (
    ("test_ota()", "test_backup()"),
    ("test_backup()", "test_errors()"),
):
    start = text.index(name)
    end = text.index(nxt, start)
    assert "run_usb_scenario" in text[start:end], name
start = text.index("test_mirror()")
end = text.index("cleanup_runs", start)
assert "check_guest_tpm" in text[start:end], "test_mirror"
PY

# Неверное значение — сразу выход, ISO не нужен.
if NIDA_QEMU_TPM=2 bash "$SCRIPT" install >/tmp/nida-qemu-tpm-bad.out 2>&1; then
    bad "NIDA_QEMU_TPM=2 должен завершаться ошибкой"
else
    grep -q 'NIDA_QEMU_TPM должен быть 0 или 1' /tmp/nida-qemu-tpm-bad.out \
      && ok "NIDA_QEMU_TPM=2 отвергается" \
      || bad "NIDA_QEMU_TPM=2: нет сообщения о допустимых значениях"
fi
rm -f /tmp/nida-qemu-tpm-bad.out

exit "$fail"
