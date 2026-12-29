#!/usr/bin/env bash
# scripts/shot-alpine-installer-walk.sh — dialog-мастер Alpine ISO → PNG.
# Паритет scripts/shot-installer-walk.sh (Debian TUI).
set -Eeuo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_ROOT"

VERSION="$(sed -n 's/^  version: //p' config/build.yaml | head -1 | tr -d '"')"
ISO="${ISO:-$PROJECT_ROOT/dist/Nida-OS-$VERSION-alpine-amd64.iso}"
# usb-storage QEMU RW: root-owned ISO → копия
if [ ! -w "$ISO" ]; then
    cp -f "$ISO" /tmp/nida-alpine-walk.iso
    ISO=/tmp/nida-alpine-walk.iso
    chmod 644 "$ISO"
fi
OUT="${OUT:-build/alpine-shots}"
TESTDIR="build/qemu/alpine-walk_$$"
OVMF_DIR="tools/root/usr/share/OVMF"
OVMF_CODE="$OVMF_DIR/OVMF_CODE_4M.fd"
OVMF_VARS_SRC="$OVMF_DIR/OVMF_VARS_4M.fd"

[ -f "$ISO" ] || { echo "Нет $ISO — make iso-alpine"; exit 1; }
[ -f "$OVMF_CODE" ] || { echo "Нет OVMF"; exit 1; }
mkdir -p "$OUT" "$TESTDIR"
rm -f "$OUT"/*.png
OUT="$(realpath "$OUT")"
TESTDIR="$(realpath "$TESTDIR")"

MON="$TESTDIR/vm.monitor"
PIDF="$TESTDIR/vm.pid"
VARS="$TESTDIR/OVMF_VARS.fd"
DISK1="$TESTDIR/d1.qcow2"
DISK2="$TESTDIR/d2.qcow2"
cp "$OVMF_VARS_SRC" "$VARS"
qemu-img create -f qcow2 "$DISK1" 16G >/dev/null
qemu-img create -f qcow2 "$DISK2" 16G >/dev/null

mon() {
    local i=0
    while [ ! -S "$MON" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i+1)); done
    python3 -c '
import socket,sys,time
s=socket.socket(socket.AF_UNIX); s.connect(sys.argv[1])
s.sendall((sys.argv[2]+"\n").encode())
time.sleep(0.2)
' "$MON" "$1"
}
sendkeys() {
    local k
    for k in $1; do
        mon "sendkey $k"
        sleep 0.08
    done
}
shot() {
    local name="$1"
    local ppm="$TESTDIR/$name.ppm"
    mon "screendump $ppm"
    local j=0
    while [ ! -f "$ppm" ] && [ "$j" -lt 30 ]; do sleep 0.2; j=$((j+1)); done
    [ -f "$ppm" ] || { echo "WARN: нет $ppm"; return 1; }
    python3 "$PROJECT_ROOT/scripts/ppm2png.py" "$ppm" "$OUT/$name.png" >/dev/null
    echo "shot $OUT/$name.png"
}

cleanup() { [ -f "$PIDF" ] && kill "$(cat "$PIDF")" 2>/dev/null || true; }
trap cleanup EXIT

qemu-system-x86_64 \
    -name nida-alpine-walk \
    -machine q35 -enable-kvm -m 4096 -smp 2 \
    -drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE" \
    -drive "if=pflash,format=raw,file=$VARS" \
    -drive "file=$DISK1,if=virtio,format=qcow2" \
    -drive "file=$DISK2,if=virtio,format=qcow2" \
    -device qemu-xhci,id=xhci \
    -drive "file=$ISO,if=none,id=instiso,format=raw" \
    -device "usb-storage,drive=instiso" \
    -netdev user,id=n0 -device virtio-net-pci,netdev=n0 \
    -serial "file:$TESTDIR/serial.log" \
    -monitor "unix:$MON,server,nowait" \
    -vga std \
    -display none -pidfile "$PIDF" -daemonize

sleep 5; shot "01-grub-menu"
sleep 50; shot "02-language"
sendkeys "ret"; sleep 3
shot "03-hardware"
sendkeys "ret"; sleep 3

shot "04-disk-select"
sendkeys "ret"; sleep 2
shot "04b-disk-confirm"
sendkeys "ret"; sleep 2

sendkeys "down"; sleep 0.5
shot "05-disk-mode"
sendkeys "ret"; sleep 2
shot "05b-mirror-disk2"
sendkeys "ret"; sleep 2
shot "06-mirror-confirm"
sendkeys "ret"; sleep 2

shot "07-network"
sendkeys "ret"; sleep 2
sendkeys "ret"; sleep 2

# dialog: hostname → user → pass → SSH → TZ → PBX name → PBX pass → WG
shot "08-system-params"
sendkeys "ret"; sleep 1.5                  # hostname
sendkeys "ret"; sleep 1.5                  # admin user
sendkeys "p a s s w 0 r d"; sendkeys "ret"; sleep 1.5
sendkeys "ret"; sleep 1.5                  # SSH вкл
sendkeys "ret"; sleep 1.5                  # TZ Europe/Moscow
sendkeys "ret"; sleep 1.5                  # PBX name
sendkeys "ret"; sleep 2                    # PBX pass empty
sendkeys "ret"; sleep 1.5                  # WG: включить (пункт 1)
sendkeys "ret"; sleep 1.5                  # адрес wg0 по умолчанию
shot "07b-wireguard-port"
sendkeys "ret"; sleep 1.5                  # listen port 51820
sendkeys "ret"; sleep 1.5                  # портал: skip
sendkeys "ret"; sleep 2                    # адрес портала (дефолт)

shot "09-summary"
sendkeys "ret"; sleep 4                    # yesno подтверждение

shot "10-gauge-early"
sleep 40; shot "11-gauge-mid"
for i in $(seq 1 50); do
    sleep 30
    if grep -qE 'NIDA_INSTALL_DONE|Installation complete|Установка завершена|100% Готово' "$TESTDIR/serial.log" 2>/dev/null; then
        break
    fi
    if (( i % 4 == 0 )); then shot "12-gauge-progress" || true; fi
done
sleep 3
shot "13-finish" || true

# reboot → firstboot / console setup
sendkeys "ret"; sleep 2                    # закрыть финиш
sendkeys "ret"; sleep 5                    # подтвердить перезагрузку
sleep 90
shot "14-post-reboot-console" || true
sleep 60
shot "15-setup-running" || true

echo "готово: $OUT ($(ls -1 "$OUT"/*.png 2>/dev/null | wc -l) png)"
ls -1 "$OUT"
