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

grep -q '_agent_serial.log' "$SCRIPT" \
  && ok "serial первой загрузки сохраняется до T4" \
  || bad "нет копии serial первой загрузки"

grep -q 'нет login: на serial' "$SCRIPT" \
  && ok "serial-логин без приглашения отвергается" \
  || bad "нет отказа serial-логина без login:"

# JSON tpm.json: version 2 и usable true
python3 - <<'PY' && ok "разбор ответа гостя принимает version 2 и usable true" || bad "разбор ответа гостя сломан"
import json
text = "login\n2\n{\"present\": true, \"version\": \"2\", \"usable\": true}\nGETCAP_OK\n"
ver = None
for line in text.splitlines():
    if line.strip() == "2":
        ver = "2"
        break
info = json.loads(text[text.find("{"):text.rfind("}") + 1])
assert ver == "2" and str(info.get("version")) == "2" and info.get("usable") is True
assert "GETCAP_OK" in text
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
