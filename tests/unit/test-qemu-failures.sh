#!/usr/bin/env bash
# unit: ошибки OTA-теста не теряются после reboot, стенд QEMU не ждёт
# полный таймаут после маркера ошибки. QEMU и гостевые команды — заглушки.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
deny() { local name="$1"; shift; if "$@"; then bad "$name"; else ok "$name"; fi; }
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$TMP/bin/$1"; chmod +x "$TMP/bin/$1"; }

# --- гость: rootfs/nida-ota-test.sh, три загрузки подряд ---
G="$TMP/g"
export G
mkdir -p "$TMP/bin" "$G/opt/nida"
sed -E "s#(/dev/|/etc/|/mnt/|/\.snapshots|/tmp/|/opt/nida)#$G\1#g" "$ROOT/rootfs/nida-ota-test.sh" > "$TMP/ota.sh"
Q="$G/etc/containers/systemd/mikopbx.container"
export Q
stub mountpoint 'exit 0'
stub systemctl 'exit 0'
stub sleep 'exit 0'
stub sync 'exit 0'
stub reboot 'exit 0'
stub nida-update '
echo "update-output-tail"
case "$1" in
    */bad.tar) [ "${BREAK:-}" = corrupt ]; exit ;;
esac
[ "${BREAK:-}" = update ] && exit 1
echo "Image=x:test1" > "$Q"; mkdir "$G/.snapshots/s1-pre-update-@"'
stub nida-rollback 'echo "Image=x:2026.12.32-amd64" > "$Q"; [ "${BREAK:-}" != rollback ]'
printf '#!/bin/bash\necho s1-pre-update\n' > "$G/opt/nida/nida-snapshot"
chmod +x "$G/opt/nida/nida-snapshot"

guest() {
    rm -rf "${G:?}/.snapshots" "${G:?}/tmp"
    mkdir -p "$G"/{dev,tmp,mnt/nida-usb,.snapshots,etc/containers/systemd}
    touch "$G/mnt/nida-usb/nida-update-1.tar" "$G/mnt/nida-usb/nida-update-1.tar.asc"
    echo "Image=x:2026.12.32-amd64" > "$Q"
    : > "$TMP/guest"
    for _ in 1 2 3; do
        BREAK="$1" PATH="$TMP/bin:$PATH" bash "$TMP/ota.sh" >> "$TMP/guest" 2>&1
    done
}
guest ""
check "ota без ошибок проходит" grep -q 'OTA_TEST_PASS' "$TMP/guest"
deny "вывод nida-update скрыт при успехе" grep -q 'update-output-tail' "$TMP/guest"
for b in corrupt update rollback; do
    guest "$b"
    check "ошибка $b доходит до итога после reboot" grep -q 'OTA_TEST_FAIL' "$TMP/guest"
done
guest update
check "хвост вывода nida-update при ошибке" grep -q 'NIDA_OTA: .*update-output-tail' "$TMP/guest"

# --- хост: функции scripts/test-qemu.sh ---
# shellcheck disable=SC2016
eval "$(sed -n -e '/^pass() /p' -e '/^fail() /p' -e '/^wait_serial() /,/^test_boot() /{/^test_boot() /!p}' \
    -e '/^install_two_phases() /,/^}/p' -e '/^run_usb_scenario() /,/^}/p' "$ROOT/scripts/test-qemu.sh")"
# shellcheck disable=SC2034  # читают функции из eval
WAIT_SCALE=1 NIDA_QEMU_TPM=0 TESTDIR="$TMP/host"
mkdir -p "$TESTDIR"
sleep() { echo "$1" >> "$TMP/slept"; }
slept() { awk '{s+=$1} END {print s+0}' "$TMP/slept"; }
make_test_iso() { :; }
make_disk() { :; }
shot() { :; }
kill_qemu() { :; }
host_tcp_free() { return 1; }
user_netdev() { :; }
check_installed_console() { :; }
build_test_package() { :; }
make_usb_update() { :; }
run_qemu() {
    case "$1" in
        *_p1) printf '%s\n' "$P1" > "$TESTDIR/$1_serial.log" ;;
        *_p2) printf '%s\n' "$P2" > "$TESTDIR/$1_serial.log" ;;
    esac
}

# aborts <ожидаемый маркер> <строка в логе>: выход с ошибкой без ожидания.
aborts() {
    : > "$TMP/slept"; echo "$2" > "$TMP/log"
    ! wait_serial "$TMP/log" "$1" 600 && [ "$(slept)" = 0 ]
}
check "ошибка установки прерывает ожидание" aborts NIDA_INSTALL_DONE "NIDA_INSTALL_FAILED: x"
check "ранний отказ ota прерывает ожидание" aborts "NIDA_OTA: OTA_TEST_PASS" "NIDA_OTA: RESULT FAIL"
check "итог FAIL ota прерывает ожидание" aborts "NIDA_OTA: OTA_TEST_PASS" "NIDA_OTA: OTA_TEST_FAIL (1 из 2)"
check "ранний отказ backup прерывает ожидание" aborts "NIDA_BAK: BACKUP_TEST_PASS" "NIDA_BAK: RESULT FAIL"
check "итог FAIL backup прерывает ожидание" aborts "NIDA_BAK: BACKUP_TEST_PASS" "NIDA_BAK: BACKUP_TEST_FAIL (1 из 2)"
check "отказ замены диска прерывает ожидание" aborts "NIDA_MIRROR: REPLACE_PASS" "NIDA_TEST: NIDA_MIRROR: REPLACE_FAIL (x)"
echo "NIDA_INSTALL_FAILED: x" > "$TMP/log"
check "errors: ожидаемый NIDA_INSTALL_FAILED засчитывается" wait_serial "$TMP/log" NIDA_INSTALL_FAILED 300

P1="NIDA_EFI NIDA_INSTALL_DONE"
install_run() { : > "$TMP/slept"; P2="$1"; install_two_phases t2 user > "$TMP/out" 2>&1; }
install_run "boot"
check "таймаут фазы 2 ждёт один раз" test "$(slept)" -lt 1900
check "таймаут фазы 2 назван" grep -q 'таймаут фазы 2' "$TMP/out"
install_run "NIDA_TEST: FAIL x
NIDA_TEST: NIDA_TEST_FAIL"
check "NIDA_TEST_FAIL назван" grep -q 'проверки агента не пройдены' "$TMP/out"

ota_run() { FAILED=0; P2="$1"; run_usb_scenario t8 "NIDA_OTA: OTA_TEST_PASS" a.yaml update > "$TMP/out" 2>&1 && [ "$FAILED" = 0 ]; }
check "хост принимает чистый OTA_TEST_PASS" ota_run "NIDA_OTA: OTA_TEST_PASS (2 checks)"
deny "хост валит ota при NIDA_OTA: FAIL до PASS" ota_run "NIDA_OTA: FAIL update-applied
NIDA_OTA: OTA_TEST_PASS (2 checks)"
check "причина FAIL ota в выводе" grep -q 'FAIL: t8: NIDA_OTA: FAIL update-applied' "$TMP/out"
ota_run "NIDA_OTA: FAIL usb-mount
NIDA_OTA: RESULT FAIL"
check "причина раннего отказа ota в выводе" grep -q 'FAIL: t8: NIDA_OTA: FAIL usb-mount' "$TMP/out"

exit "$fail"
