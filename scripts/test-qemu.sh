#!/usr/bin/env bash
# scripts/test-qemu.sh — автоматизированные тесты Nida OS в QEMU/KVM.
#
# Сценарии:
#   bash scripts/test-qemu.sh boot     — Т1: загрузка ISO (UEFI), запуск установщика
#   bash scripts/test-qemu.sh install  — Т2+Т3+Т4+Т6: установка, первая загрузка, MikoPBX, Btrfs
#   bash scripts/test-qemu.sh offline  — Т5: установка и работа без сети
#   bash scripts/test-qemu.sh errors   — Т7: ошибочные сценарии
#   bash scripts/test-qemu.sh ota      — Т8: обновление и откат (nida-update/rollback)
#   bash scripts/test-qemu.sh backup   — Т9: бэкап на USB и восстановление
#   bash scripts/test-qemu.sh mirror   — Т-mirror: зеркало RAID1 (установка, degraded, замена диска)
#   bash scripts/test-qemu.sh all      — всё вышеперечисленное
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_ROOT"

parse_tpm_report() {
    python3 -c '
import json, sys
text = sys.stdin.read()
ver = None
for line in text.splitlines():
    s = line.strip()
    if s == "2":
        ver = "2"
        break
start, end = text.find("{"), text.rfind("}")
if start < 0 or end < start:
    raise SystemExit("нет JSON tpm.json")
info = json.loads(text[start:end + 1])
if ver != "2":
    raise SystemExit("tpm_version_major=%s" % ver)
if str(info.get("version")) != "2" or info.get("usable") is not True:
    raise SystemExit("tpm.json version=%s usable=%s" % (info.get("version"), info.get("usable")))
lines = [ln.strip() for ln in text.splitlines()]
getcap_ok = False
for ln in lines:
    if ln == "GETCAP_OK":
        getcap_ok = True
    elif ln.endswith(" GETCAP_OK") and "[sudo] password" in ln.lower():
        getcap_ok = True
if "GETCAP_FAIL" in lines or not getcap_ok:
    raise SystemExit("tpm2_getcap не прошёл")
'
}

if [ "${1:-}" = parse-tpm-report ]; then
    parse_tpm_report
    exit $?
fi

filter_guest_ssh_output() {
    python3 -c '
import os, sys
password = os.environ.get("GUEST_SSH_PASS", "")
text = sys.stdin.read()
lines = []
for line in text.splitlines():
    low = line.lower()
    if low.startswith("[sudo] password"):
        rest = line.split(":", 1)[-1].strip()
        if rest:
            lines.append(rest)
        continue
    if "password:" in low or "warning: permanently added" in low:
        continue
    if password and line.strip() == password:
        continue
    lines.append(line)
sys.stdout.write("\n".join(lines) + ("\n" if lines else ""))
'
}

if [ "${1:-}" = filter-guest-ssh ]; then
    filter_guest_ssh_output
    exit $?
fi

if [ "${1:-}" = guest-ssh-selftest ]; then
    python3 - <<'PY'
import os, pty, select, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execvp("/bin/echo", ["/bin/echo", "GETCAP_OK"])
    os._exit(127)
buf = b""
deadline = time.time() + 5
status = None
while time.time() < deadline:
    ready, _, _ = select.select([fd], [], [], 0.3)
    if fd in ready:
        try:
            chunk = os.read(fd, 4096)
        except OSError:
            chunk = b""
        if not chunk:
            break
        buf += chunk
    waited = os.waitpid(pid, os.WNOHANG)
    if waited[0] == pid:
        status = waited[1]
        break
if status is None:
    if time.time() >= deadline:
        try:
            os.kill(pid, 9)
        except OSError:
            pass
        os.waitpid(pid, 0)
        sys.exit(1)
    try:
        status = os.waitpid(pid, 0)[1]
    except ChildProcessError:
        status = 0
text = buf.decode("utf-8", "replace")
if "GETCAP_OK" not in text:
    sys.exit(1)
sys.exit(0 if os.WIFEXITED(status) and os.WEXITSTATUS(status) == 0 else 1)
PY
    exit $?
fi

# версия — из config/build.yaml (тот же источник, что имя ISO в 50-iso.sh):
# литералы здесь уже давали рассинхрон при бампе (аудит версий 1.3.2).
VERSION="$(sed -n 's/^  version: //p' config/build.yaml | head -1 | tr -d '"')"
ISO="${NIDA_TEST_ISO:-dist/Nida-OS-$VERSION-amd64.iso}"
STAGING="build/iso-staging"
EFI_IMG="build/grub/efi.img"
# изолированный каталог на каждый запуск (защита от параллельных/старых прогонов)
TESTDIR="build/qemu/$(date +%Y%m%d_%H%M%S)_$$"
OVMF_DIR="tools/root/usr/share/OVMF"
OVMF_CODE="$OVMF_DIR/OVMF_CODE_4M.fd"
OVMF_VARS_SRC="$OVMF_DIR/OVMF_VARS_4M.fd"
XORRISO="tools/root/usr/bin/xorriso"
export LD_LIBRARY_PATH="$PROJECT_ROOT/tools/root/usr/lib/x86_64-linux-gnu"

QEMU_MEM="${QEMU_MEM:-3072}"
QEMU_SMP="${QEMU_SMP:-2}"
# kvm по умолчанию. tcg — если нет /dev/kvm (медленнее, таймауты длиннее).
if [ -z "${QEMU_ACCEL:-}" ]; then
    if [ -e /dev/kvm ]; then QEMU_ACCEL=kvm; else QEMU_ACCEL=tcg; fi
fi
case "$QEMU_ACCEL" in
    kvm|tcg) ;;
    *) echo "QEMU_ACCEL должен быть kvm или tcg" >&2; exit 2 ;;
esac
if [ "$QEMU_ACCEL" = kvm ] && [ ! -e /dev/kvm ]; then
    echo "QEMU_ACCEL=kvm: нет /dev/kvm" >&2
    exit 2
fi
WAIT_SCALE=1
# TCG медленнее KVM, но множитель 6 давал ожидание агента до трёх часов.
# Прогон Alpine 1.4.13 на TCG уложился в agent_sec=1611 при лимите фазы 1800.
[ "$QEMU_ACCEL" = tcg ] && WAIT_SCALE=3
# 0 = обычные тесты без TPM. 1 = стенд с swtpm, TPM 2.0 обязателен.
NIDA_QEMU_TPM="${NIDA_QEMU_TPM:-0}"
QEMU_SSH_PORT="${QEMU_SSH_PORT:-2222}"
# Virt-диск по умолчанию 20G (override: DISK_SIZE_GB=N). Mirror-профиль
# 13G доказан на стенде; 20G даёт запас под ota/backup без раздувания
# хоста. Полевой warn_disk_gb в build.yaml не трогаем.
DISK_SIZE_GB="${DISK_SIZE_GB:-20}"

case "$NIDA_QEMU_TPM" in
    0|1) ;;
    *) echo "NIDA_QEMU_TPM должен быть 0 или 1" >&2; exit 2 ;;
esac
if [ "$NIDA_QEMU_TPM" = 1 ]; then
    command -v swtpm >/dev/null 2>&1 || { echo "NIDA_QEMU_TPM=1: нет swtpm" >&2; exit 2; }
    command -v ssh >/dev/null 2>&1 || { echo "NIDA_QEMU_TPM=1: нет ssh" >&2; exit 2; }
fi
[ -f "$ISO" ] || { echo "Нет $ISO — выполните make iso"; exit 1; }
[ -f "$OVMF_CODE" ] || { echo "Нет OVMF — скачайте пакет ovmf в tools/"; exit 1; }
# Локальная сборка: staging + efi.img. Опубликованный ISO: graft autoinstall.
# Явный NIDA_TEST_ISO всегда идёт через graft: staging может остаться от
# другой сборки (например, Debian при make test-alpine).
if [ -z "${NIDA_TEST_ISO:-}" ] && [ -d "$STAGING" ] && [ -f "$EFI_IMG" ]; then
    TEST_ISO_MODE=staging
elif [ -f "$ISO" ]; then
    TEST_ISO_MODE=graft
else
    echo "Нет $EFI_IMG — сборка ISO не завершена корректно" >&2
    exit 1
fi

# preflight: место на диске хоста. qcow2 разрастаются в процессе установки;
# переполнение хост-ФС даёт бесшумный I/O-сталл внутри ВМ (установка
# «виснет» без диагностики — найдено стендом mirror, 15.11.2026).
avail_mb="$(df -m --output=avail "$PROJECT_ROOT" | tail -1 | tr -dc '0-9')"
if [ "${avail_mb:-0}" -lt 16384 ]; then
    echo "FATAL: мало места на диске: нужно ≥16 ГБ свободно (virt-диск по умолчанию ${DISK_SIZE_GB}G; пик одного сценария ~15 ГБ; накопление предотвращает очистка regress-full / clean-tests) (сейчас $(( ${avail_mb:-0} / 1024 )) ГБ)" >&2
    exit 2
fi
mkdir -p "$TESTDIR"
TESTDIR="$(realpath "$TESTDIR")"

FAILED=0
say()  { printf '\n=== %s ===\n' "$*"; }
pass() { printf 'PASS: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; FAILED=1; }
die()  { printf 'FATAL: %s\n' "$*" >&2; exit 2; }

# очистка зависших ВМ прошлых прогонов (только наши, по -name nida-)
for pid in $(pgrep -f "qemu-system.*-name nida-" 2>/dev/null); do
    kill -9 "$pid" 2>/dev/null || true
done
# swtpm стартует с относительным dir=build/qemu/...; абсолютный шаблон его не ловит.
for pid in $(pgrep -f "swtpm socket --tpm2 --tpmstate dir=.*build/qemu/" 2>/dev/null); do
    kill -9 "$pid" 2>/dev/null || true
done
for pid in $(pgrep -f "nida-serial-mux" 2>/dev/null); do
    kill -9 "$pid" 2>/dev/null || true
done

# Сборка тестового ISO из staging (+ опциональная подмена/добавление файлов)
# make_test_iso <out.iso> <iso9660_path=hostfile> [...]
make_test_iso() {
    local out="$1"; shift
    local -a maps=()
    while [ $# -gt 0 ]; do maps+=( "${1%%=*}=${1#*=}" ); shift; done
    if [ "$TEST_ISO_MODE" = staging ]; then
        # graft-points: iso_path=host_path
        "$XORRISO" -as mkisofs \
            -V NIDA_OS -A "Nida OS $VERSION test" \
            -graft-points \
            -o "$out" \
            -e boot/grub/efi.img -no-emul-boot \
            -append_partition 2 0xef "$EFI_IMG" \
            -partition_cyl_align all \
            "$STAGING" "${maps[@]}"
        return
    fi
    local -a xargs=( -indev "$ISO" -outdev "$out" -boot_image any replay )
    local m iso_path host_path
    for m in "${maps[@]}"; do
        iso_path="${m%%=*}"
        host_path="${m#*=}"
        xargs+=( -map "$host_path" "$iso_path" )
    done
    "$XORRISO" "${xargs[@]}"
}

make_disk() { qemu-img create -f qcow2 "$1" "${DISK_SIZE_GB}G" >/dev/null; }

# Скриншот экрана ВМ через monitor (screendump PPM -> PNG).
# shot <имя> <vm-name>
shot() {
    local name="$1" vm="$2"
    local mon="$TESTDIR/${vm}.monitor"
    local dir
    dir="$(mkdir -p "$TESTDIR/${vm}_shots" && realpath "$TESTDIR/${vm}_shots")"
    [ -S "$mon" ] || return 0
    MON_ABS="$(realpath "$mon")"
    printf 'screendump %s/%s.ppm\n' "$dir" "$name" | \
        python3 -c 'import socket,sys,time; s=socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.sendall(sys.stdin.buffer.read()); time.sleep(0.5)' "$MON_ABS" 2>/dev/null || return 0
    sleep 2
    [ -f "$dir/$name.ppm" ] && python3 "$PROJECT_ROOT/scripts/ppm2png.py" \
        "$dir/$name.ppm" "$dir/$name.png" >/dev/null 2>&1 && rm -f "$dir/$name.ppm"
}

mon_cmd() {
    local vm="$1" cmd="$2"
    local mon="$TESTDIR/${vm}.monitor"
    [ -S "$mon" ] || return 1
    python3 -c 'import socket,sys,time; s=socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.sendall((sys.argv[2]+"\n").encode()); time.sleep(0.12)' \
        "$(realpath "$mon")" "$cmd"
}

# hostfwd в user-net слушает порт хоста. После старта ВМ порт уже занят QEMU.
host_tcp_open() {
    python3 -c 'import socket,sys
s=socket.socket(); s.settimeout(1)
try:
    s.connect(("127.0.0.1", int(sys.argv[1])))
except OSError:
    sys.exit(1)
finally:
    s.close()
' "$1" 2>/dev/null
}

# hostfwd в user-net слушает порт хоста. В среде без bind порт недоступен.
host_tcp_free() {
    python3 -c 'import socket,sys
try:
    s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("127.0.0.1", int(sys.argv[1])))
except OSError:
    sys.exit(1)
finally:
    try:
        s.close()
    except Exception:
        pass
' "$1" 2>/dev/null
}

user_netdev() {
    # user_netdev [hostfwd_spec ...]
    local spec="user,id=n0"
    local fwd
    for fwd in "$@"; do
        spec+=",hostfwd=$fwd"
    done
    printf '%s' "$spec"
}

# Логин/пароль стенда из autoinstall.yaml. На консоль, не в лог.
yaml_admin() {
    python3 - "$PROJECT_ROOT/tests/integration/autoinstall.yaml" "$1" <<'PY'
import sys
key = sys.argv[2]
text = open(sys.argv[1], encoding="utf-8").read().splitlines()
in_admin = False
for line in text:
    if line.startswith("admin:"):
        in_admin = True
        continue
    if in_admin:
        if line and not line.startswith(" ") and not line.startswith("\t"):
            break
        if line.strip().startswith(key + ":"):
            val = line.split(":", 1)[1].strip().strip('"').strip("'")
            print(val)
            break
PY
}

# SSH в гостя. Пароль из autoinstall, на диск не пишем.
guest_ssh() {
    local user pass cmd out rc
    user="$(yaml_admin user)"
    pass="$(yaml_admin password)"
    cmd="$1"
    if out="$(GUEST_SSH_USER="$user" GUEST_SSH_PASS="$pass" GUEST_SSH_PORT="$QEMU_SSH_PORT" \
        GUEST_SSH_CMD="$cmd" python3 - <<'PY'
import os, pty, select, sys, time
user = os.environ["GUEST_SSH_USER"]
password = os.environ["GUEST_SSH_PASS"]
port = os.environ["GUEST_SSH_PORT"]
cmd = os.environ["GUEST_SSH_CMD"]
argv = [
    "ssh", "-T", "-p", port,
    "-o", "StrictHostKeyChecking=no",
    "-o", "UserKnownHostsFile=/dev/null",
    "-o", "PreferredAuthentications=password",
    "-o", "PubkeyAuthentication=no",
    "-o", "ConnectTimeout=5",
    "-o", "NumberOfPasswordPrompts=1",
    f"{user}@127.0.0.1",
    cmd,
]
pid, fd = pty.fork()
if pid == 0:
    os.execvp("ssh", argv)
    os._exit(127)
buf = b""
sent = False
deadline = time.time() + 25
status = None
while time.time() < deadline:
    ready, _, _ = select.select([fd], [], [], 0.3)
    if fd in ready:
        try:
            chunk = os.read(fd, 4096)
        except OSError:
            chunk = b""
        if not chunk:
            break
        buf += chunk
        if (not sent) and (b"password:" in buf.lower() or b"Password:" in buf):
            os.write(fd, (password + "\n").encode())
            sent = True
    waited = os.waitpid(pid, os.WNOHANG)
    if waited[0] == pid:
        status = waited[1]
        break
if status is None:
    if time.time() >= deadline:
        try:
            os.kill(pid, 9)
        except OSError:
            pass
        os.waitpid(pid, 0)
        sys.stderr.write(buf.decode("utf-8", "replace"))
        sys.exit(1)
    try:
        status = os.waitpid(pid, 0)[1]
    except ChildProcessError:
        status = 0
# drain
while True:
    ready, _, _ = select.select([fd], [], [], 0.1)
    if fd not in ready:
        break
    try:
        chunk = os.read(fd, 4096)
    except OSError:
        break
    if not chunk:
        break
    buf += chunk
text = buf.decode("utf-8", "replace")
code = os.WEXITSTATUS(status) if os.WIFEXITED(status) else 1
sys.stdout.write(text)
sys.exit(code)
PY
)"; then
        printf '%s' "$out" | GUEST_SSH_PASS="$pass" filter_guest_ssh_output
        return 0
    else
        rc=$?
        printf '%s' "$out" | GUEST_SSH_PASS="$pass" filter_guest_ssh_output
        return "$rc"
    fi
}

send_serial() {
    local vm="$1" text="$2"
    local fifo="$TESTDIR/${vm}.serial.cmd"
    [ -p "$fifo" ] || return 1
    if [ -f "$TESTDIR/${vm}.serial.pid" ] && ! kill -0 "$(cat "$TESTDIR/${vm}.serial.pid")" 2>/dev/null; then
        return 1
    fi
    timeout 5 bash -c 'printf "%s\n" "$1" > "$2"' _ "$text" "$fifo"
}

guest_console_login() {
    local vm="$1" user passw log i saw=0
    user="$(yaml_admin user)"
    passw="$(yaml_admin password)"
    log="$TESTDIR/${vm}_serial.log"
    for i in $(seq 1 60); do
        if grep -q "login:" "$log" 2>/dev/null; then
            saw=1
            break
        fi
        sleep 2
    done
    if [ "$saw" != 1 ]; then
        echo "нет login: на serial $vm" >&2
        return 1
    fi
    send_serial "$vm" "$user" || true
    saw=0
    for i in $(seq 1 30); do
        if grep -q "Password:" "$log" 2>/dev/null; then
            saw=1
            break
        fi
        sleep 1
    done
    if [ "$saw" != 1 ]; then
        echo "нет Password: на serial $vm" >&2
        return 1
    fi
    send_serial "$vm" "$passw" || true
    sleep 2
}

send_console() {
    local vm="$1" text="$2"
    SEND_MON="$(realpath "$TESTDIR/${vm}.monitor")" SEND_TEXT="$text" python3 - <<'PY'
import os, socket, time
mon = os.environ["SEND_MON"]
text = os.environ["SEND_TEXT"]
plain = {
    " ": "spc", "-": "minus", "=": "equal", "/": "slash", "\\": "backslash",
    ";": "semicolon", "'": "apostrophe", ",": "comma", ".": "dot", "`": "grave_accent",
    "[": "bracket_left", "]": "bracket_right",
}
shifted = {
    "_": "minus", "+": "equal", "?": "slash", "|": "backslash", ":": "semicolon",
    '"': "apostrophe", "<": "comma", ">": "dot", "~": "grave_accent",
    "{": "bracket_left", "}": "bracket_right", "!": "1", "@": "2", "#": "3",
    "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
}
def send(cmd):
    s = socket.socket(socket.AF_UNIX)
    s.connect(mon)
    s.sendall((cmd + "\n").encode())
    time.sleep(0.08)
    s.close()
for ch in text:
    if ch.isalpha():
        key = ch.lower()
        send(("sendkey shift-" + key) if ch.isupper() else ("sendkey " + key))
    elif ch.isdigit():
        send("sendkey " + ch)
    elif ch in plain:
        send("sendkey " + plain[ch])
    elif ch in shifted:
        send("sendkey shift-" + shifted[ch])
    else:
        raise SystemExit("нет sendkey для %r" % ch)
send("sendkey ret")
PY
}

check_guest_tpm_console() {
    local vm="$1" log="$2" passw
    passw="$(yaml_admin password)"
    guest_console_login "$vm" || return 1
    send_serial "$vm" "echo NIDA_TPM_BEGIN"
    send_serial "$vm" "cat /sys/class/tpm/tpm0/tpm_version_major"
    send_serial "$vm" "printf '%s\\n' '$passw' | sudo -S cat /etc/nida/tpm.json"
    sleep 2
    send_serial "$vm" "printf '%s\\n' '$passw' | sudo -S tpm2_getcap properties-fixed >/dev/null && echo GETCAP_OK || echo GETCAP_FAIL"
    sleep 3
    send_serial "$vm" "echo NIDA_TPM_END"
    local i
    for i in $(seq 1 40); do
        grep -q NIDA_TPM_END "$log" 2>/dev/null && break
        sleep 1
    done
    awk '/NIDA_TPM_BEGIN/{p=1;next} /NIDA_TPM_END/{exit} p' "$log"
}

# Короткий SSH-бюджет: hostfwd слушает порт даже пока sshd ещё не готов.
TPM_SSH_TRIES="${TPM_SSH_TRIES:-6}"

check_guest_tpm() {
    local tag="$1" net="$2" vm="${3:-${1}_p2}"
    local i out parsed log
    out=""
    parsed=0
    log="$TESTDIR/${vm}_serial.log"
    if [ "$net" = "user" ] && host_tcp_open "$QEMU_SSH_PORT"; then
        for i in $(seq 1 "$TPM_SSH_TRIES"); do
            if out="$(guest_ssh 'cat /sys/class/tpm/tpm0/tpm_version_major; echo ---; cat /etc/nida/tpm.json; echo ---; printf "%s\n" "'"$(yaml_admin password)"'" | sudo -S tpm2_getcap properties-fixed >/dev/null && echo GETCAP_OK')"; then
                if printf '%s\n' "$out" | parse_tpm_report; then
                    parsed=1
                    break
                fi
            else
                out=""
            fi
            sleep 5
        done
    fi
    if [ "$parsed" != 1 ]; then
        if ! grep -q "login:" "$log" 2>/dev/null; then
            fail "$tag: NIDA_QEMU_TPM=1 нет login: на serial, проверка TPM через консоль невозможна"
            return 1
        fi
        out="$(check_guest_tpm_console "$vm" "$log" || true)"
        if printf '%s\n' "$out" | parse_tpm_report; then
            parsed=1
        fi
    fi
    if [ "$parsed" != 1 ]; then
        if [ -z "$out" ]; then
            fail "$tag: NIDA_QEMU_TPM=1 нет ответа гостя для проверки TPM"
        else
            fail "$tag: проверка TPM 2.0 не прошла"
            printf '%s\n' "$out" >&2
        fi
        return 1
    fi
    pass "$tag: TPM 2.0 usable, tpm2_getcap OK"
    return 0
}

send_text() {
    local vm="$1" text="$2" ch key
    local i
    for ((i = 0; i < ${#text}; i++)); do
        ch="${text:i:1}"
        case "$ch" in
            " ") key="spc" ;;
            "-") key="minus" ;;
            *) key="$ch" ;;
        esac
        mon_cmd "$vm" "sendkey $key" || return 1
    done
    mon_cmd "$vm" "sendkey ret"
}

# Кадр логина: логотип зелёный. После входа: MOTD без квадратов.
check_installed_console() {
    local vm="$1"
    local dir="$TESTDIR/${vm}_shots"
    local user admin_pw
    shot "03-installed-system" "$vm"
    if [ ! -f "$dir/03-installed-system.png" ]; then
        fail "$vm: нет скриншота консоли после установки"
        return 1
    fi
    if python3 "$PROJECT_ROOT/scripts/check-console-login.py" \
            "$dir/03-installed-system.png" --mode login; then
        pass "$vm: логотип консоли зелёный"
    else
        fail "$vm: логотип консоли не фирменный зелёный"
    fi
    user="$(yaml_admin user)"
    admin_pw="$(yaml_admin password)"
    send_text "$vm" "$user" || true
    sleep 0.6
    send_text "$vm" "$admin_pw" || true
    sleep 1.2
    shot "04-console-motd" "$vm"
    if [ ! -f "$dir/04-console-motd.png" ]; then
        fail "$vm: нет скриншота MOTD"
        return 1
    fi
    if python3 "$PROJECT_ROOT/scripts/check-console-login.py" \
            "$dir/04-console-motd.png" --mode motd; then
        pass "$vm: MOTD на консоли"
    else
        fail "$vm: MOTD на консоли не отрисован"
    fi
}

# Чистка старых прогонов: оставляем KEEP_RUNS последних каталогов
cleanup_runs() {
    local keep="${KEEP_RUNS:-3}"
    ls -1dt "$PROJECT_ROOT"/build/qemu/2* 2>/dev/null | tail -n +$((keep + 1)) | \
        while read -r d; do echo "cleanup: $d"; rm -rf "$d"; done
    # shot-*-walk.sh: alpine-walk_$$ / walk-theme_$$ — не матчят 2* и копят qcow2
    local d
    shopt -s nullglob
    for d in "$PROJECT_ROOT"/build/qemu/alpine-walk_* \
             "$PROJECT_ROOT"/build/qemu/walk-theme_* \
             "$PROJECT_ROOT"/build/qemu/walk_*; do
        [ -d "$d" ] || continue
        echo "cleanup: $d"; rm -rf "$d"
    done
    shopt -u nullglob
    rm -rf /tmp/nida-*-usb-*.raw /tmp/nida-*-pkg-*
}

qemu_vbase() {
    local vbase="$1"
    while [[ "$vbase" =~ _p[0-9]+$ ]]; do vbase="${vbase%_p*}"; done
    printf '%s' "$vbase"
}

stop_swtpm() {
    local vbase pidfile pid
    vbase="$(qemu_vbase "$1")"
    pidfile="$TESTDIR/${vbase}_swtpm.pid"
    [ -f "$pidfile" ] || return 0
    pid="$(cat "$pidfile")"
    kill "$pid" 2>/dev/null || true
    for _ in $(seq 1 20); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.2
    done
    kill -9 "$pid" 2>/dev/null || true
    rm -f "$pidfile" "$TESTDIR/${vbase}.swtpm.sock"
}

start_swtpm() {
    local vbase state sock pidfile
    vbase="$(qemu_vbase "$1")"
    state="$TESTDIR/${vbase}_tpmstate"
    sock="$TESTDIR/${vbase}.swtpm.sock"
    pidfile="$TESTDIR/${vbase}_swtpm.pid"
    stop_swtpm "$vbase"
    mkdir -p "$state"
    rm -f "$sock"
    swtpm socket --tpm2 --tpmstate "dir=$state" \
        --ctrl "type=unixio,path=$sock" \
        --pid "file=$pidfile" --daemon \
        --flags not-need-init,startup-clear \
        --log "file=$TESTDIR/${vbase}_swtpm.log" \
        || die "NIDA_QEMU_TPM=1: swtpm не запустился"
    local i
    for i in $(seq 1 50); do
        if [ -S "$sock" ] && [ -f "$pidfile" ] && kill -0 "$(cat "$pidfile")" 2>/dev/null; then
            return 0
        fi
        sleep 0.1
    done
    die "NIDA_QEMU_TPM=1: сокет swtpm не появился"
}

stop_serial_mux() {
    local name="$1" pidfile pid
    pidfile="$TESTDIR/${name}.serial.pid"
    if [ -f "$pidfile" ]; then
        pid="$(cat "$pidfile")"
        kill "$pid" 2>/dev/null || true
        sleep 0.2
        kill -9 "$pid" 2>/dev/null || true
        rm -f "$pidfile"
    fi
    rm -f "$TESTDIR/${name}.serial.cmd" "$TESTDIR/${name}.serial.sock"
}

start_serial_mux() {
    local name="$1"
    local sock="$TESTDIR/${name}.serial.sock"
    local log="$TESTDIR/${name}_serial.log"
    local fifo="$TESTDIR/${name}.serial.cmd"
    if [ -f "$TESTDIR/${name}.serial.pid" ]; then
        kill "$(cat "$TESTDIR/${name}.serial.pid")" 2>/dev/null || true
        rm -f "$TESTDIR/${name}.serial.pid"
    fi
    rm -f "$fifo" "$log"
    mkfifo "$fifo"
    # nida-serial-mux: один клиент serial-сокета, лог + команды в FIFO.
    python3 - "$sock" "$log" "$fifo" <<'PY' &
import os, select, socket, sys, time
sock_path, log_path, fifo_path = sys.argv[1], sys.argv[2], sys.argv[3]
deadline = time.time() + 15
s = None
while time.time() < deadline:
    try:
        s = socket.socket(socket.AF_UNIX)
        s.connect(sock_path)
        break
    except OSError:
        if s is not None:
            s.close()
        s = None
        time.sleep(0.1)
if s is None:
    raise SystemExit("serial socket missing")
s.setblocking(False)
fd = os.open(fifo_path, os.O_RDWR | os.O_NONBLOCK)
log = open(log_path, "ab", buffering=0)
try:
    while True:
        ready, _, _ = select.select([s, fd], [], [], 0.5)
        if s in ready:
            try:
                chunk = s.recv(4096)
            except (BlockingIOError, InterruptedError):
                chunk = None
            except OSError:
                chunk = b""
            if chunk == b"":
                break
            if chunk:
                log.write(chunk)
        if fd in ready:
            try:
                cmd = os.read(fd, 4096)
            except OSError:
                cmd = b""
            if cmd:
                s.setblocking(True)
                s.sendall(cmd)
                s.setblocking(False)
finally:
    log.close()
    os.close(fd)
    s.close()
PY
    echo $! > "$TESTDIR/${name}.serial.pid"
}

run_qemu() {
    # run_qemu <name> <iso|-> <disk|-> [extra args...]
    local name="$1" iso="$2" disk="$3"; shift 3
    # NVRAM общий для фаз одного сценария (t2_p1/t2_p2/t2m_p4 → t2/t2m):
    # фаза с чистым NVRAM может зависнуть на PXE («UEFI Misc Device»)
    # вместо перехода к ESP диска (flake OVMF, найден mirror-фазой 4).
    local vbase vars
    vbase="$(qemu_vbase "$name")"
    vars="$TESTDIR/${vbase}_OVMF_VARS.fd"
    cp -n "$OVMF_VARS_SRC" "$vars" 2>/dev/null || true
    stop_serial_mux "$name"
    rm -f "$TESTDIR/${name}.serial.sock"
    local -a args=(
        -name "nida-$name"
        -machine q35 -m "$QEMU_MEM" -smp "$QEMU_SMP"
        -drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE"
        -drive "if=pflash,format=raw,file=$vars"
        -chardev "socket,id=nidaser,path=$TESTDIR/${name}.serial.sock,server=on,wait=off"
        -serial chardev:nidaser
        -monitor "unix:$TESTDIR/${name}.monitor,server,nowait"
        -display none -pidfile "$TESTDIR/${name}.pid" -daemonize
    )
    if [ "$QEMU_ACCEL" = kvm ]; then
        args+=( -enable-kvm )
    else
        args+=( -accel tcg )
    fi
    if [ "$NIDA_QEMU_TPM" = 1 ]; then
        start_swtpm "$vbase"
        args+=(
            -chardev "socket,id=chrtpm,path=$TESTDIR/${vbase}.swtpm.sock"
            -tpmdev emulator,id=tpm0,chardev=chrtpm
            -device tpm-crb,tpmdev=tpm0
        )
    fi
    if [ "$disk" != "-" ]; then
        # .raw — размеченные заглушки (GPT-скрипт), остальное — qcow2
        case "$disk" in *.raw) args+=( -drive "file=$disk,if=virtio,format=raw" ) ;;
                         *) args+=( -drive "file=$disk,if=virtio,format=qcow2" ) ;; esac
    fi
    if [ "$iso" != "-" ]; then
        if [ "${MEDIA:-usb}" = "usb" ]; then
            # реалистичный путь железа: ISO записан на флешку (dd) и
            # подключён как USB-накопитель; UEFI грузит ESP-раздел (FAT)
            args+=( -device qemu-xhci,id=xhci
                    -drive "file=$iso,if=none,id=instiso,format=raw"
                    -device "usb-storage,drive=instiso" )
        else
            args+=( -cdrom "$iso" )
        fi
    fi
    qemu-system-x86_64 "${args[@]}" "$@"
    sleep 0.4
    if [ ! -f "$TESTDIR/${name}.pid" ] || ! kill -0 "$(cat "$TESTDIR/${name}.pid")" 2>/dev/null; then
        die "$name: qemu не запустился"
    fi
    start_serial_mux "$name"
    local i
    for i in $(seq 1 50); do
        [ -f "$TESTDIR/${name}_serial.log" ] && break
        sleep 0.1
    done
    if [ ! -f "$TESTDIR/${name}_serial.log" ]; then
        die "$name: serial log missing"
    fi
    if [ -f "$TESTDIR/${name}.serial.pid" ] && ! kill -0 "$(cat "$TESTDIR/${name}.serial.pid")" 2>/dev/null; then
        die "$name: serial mux exited"
    fi
}

kill_qemu() {
    local pidfile="$TESTDIR/$1.pid"
    if [ -f "$pidfile" ]; then
        local pid; pid="$(cat "$pidfile")"
        kill "$pid" 2>/dev/null || true
        # дожидаемся освобождения образов (write-lock qcow2): installer делает
        # reboot -f сразу после маркера, SIGTERM может обрабатываться долго
        for _ in $(seq 1 30); do
            kill -0 "$pid" 2>/dev/null || break
            sleep 1
        done
        kill -9 "$pid" 2>/dev/null || true
        sleep 1
        rm -f "$pidfile"
    fi
    stop_serial_mux "$1"
    stop_swtpm "$1"
}

wait_serial() {
    local log="$1" pat="$2" timeout="$3" i=0 abort=""
    timeout=$((timeout * WAIT_SCALE))
    # Маркер ошибки прерывает ожидание успеха. Сценарий errors сам ждёт
    # NIDA_INSTALL_FAILED, для него abort пуст.
    case "$pat" in
        NIDA_INSTALL_DONE) abort="NIDA_INSTALL_FAILED" ;;
        NIDA_TEST_PASS) abort="NIDA_TEST_FAIL" ;;
        *_TEST_PASS) abort="${pat%%:*}: (RESULT FAIL|[A-Z]+_TEST_FAIL)" ;;
        "NIDA_MIRROR: REPLACE_PASS") abort="NIDA_MIRROR: REPLACE_FAIL" ;;
    esac
    while [ "$i" -lt "$timeout" ]; do
        grep -q "$pat" "$log" 2>/dev/null && return 0
        if [ -n "$abort" ] && grep -qE "$abort" "$log" 2>/dev/null; then
            return 1
        fi
        # Агент убит по TimeoutStartSec: маркера NIDA_TEST_FAIL нет.
        if [ "$pat" = "NIDA_TEST_PASS" ] \
            && grep -q "Failed to start.*nida-test-agent.service" "$log" 2>/dev/null \
            && ! grep -q "NIDA_TEST_PASS" "$log" 2>/dev/null \
            && ! grep -q "NIDA_TEST_FAIL" "$log" 2>/dev/null; then
            return 1
        fi
        sleep 5; i=$((i+5))
    done
    return 1
}

report_failures() {
    local log="$1"
    grep "NIDA_TEST: FAIL" "$log" 2>/dev/null | sort -u | while read -r l; do
        fail "$l"
    done || true
    grep -o "NIDA_TEST: DIAG nida-doctor: .*" "$log" 2>/dev/null | tr -d '\r' | sort -u || true
    grep -E "NIDA_INSTALL_FAILED" "$log" 2>/dev/null | head -1 | while read -r l; do
        fail "$l"
    done || true
}

# ------------------------------------------------------------------
test_boot() {
    say "Т1: загрузка ISO (UEFI) и запуск установщика"
    local name="t1boot"
    make_test_iso "$TESTDIR/t1.iso" /autoinstall.yaml=tests/integration/autoinstall.yaml
    rm -f "$TESTDIR/${name}_serial.log"
    run_qemu "$name" "$TESTDIR/t1.iso" "-"
    # серия кадров: меню GRUB показывается ~5 с с момента старта ВМ
    for t in 3 4 5 6 7 8; do sleep 1; shot "00-grub-t${t}s" "$name"; done
    if wait_serial "$TESTDIR/${name}_serial.log" "autoinstall" 300; then
        sleep 10; shot "01-installer-running" "$name"
        pass "T1: UEFI-загрузка live-среды и запуск Nida Installer"
    else
        fail "T1: установщик не запустился (см. $TESTDIR/${name}_serial.log)"
    fi
    kill_qemu "$name"
}

# Фаза 1: установка (ISO). Фаза 2: первая загрузка с диска (без ISO).
# Т11: пишет $TESTDIR/${tag}_perf.env (install_sec, agent_sec, p1_start).
install_two_phases() {
    local tag="$1" net="${2:-user}" yaml="${3:-tests/integration/autoinstall.yaml}"
    local p1="${tag}_p1" p2="${tag}_p2"
    local disk="$TESTDIR/${tag}_disk.qcow2"
    local iso="$TESTDIR/${tag}.iso"
    local t_p1_start t_install_done t_p2_start t_agent_done

    make_test_iso "$iso" /autoinstall.yaml="$yaml"
    rm -f "$disk" "$TESTDIR/${p1}_serial.log" "$TESTDIR/${p2}_serial.log"
    make_disk "$disk"

    # --- фаза 1: установка ---
    local -a netargs1=()
    if [ "$net" = "user" ]; then
        netargs1=( -netdev "user,id=n0" -device virtio-net-pci,netdev=n0 )
    fi
    t_p1_start="$(date +%s)"
    run_qemu "$p1" "$iso" "$disk" "${netargs1[@]}"
    sleep 35; shot "01-install-progress" "$p1"   # этап разметки/развёртывания
    if ! wait_serial "$TESTDIR/${p1}_serial.log" "NIDA_INSTALL_DONE" 1800; then
        report_failures "$TESTDIR/${p1}_serial.log"
        shot "01-install-failed" "$p1"
        fail "$tag: установка не завершена (фаза 1)"
        kill_qemu "$p1"
        return 1
    fi
    t_install_done="$(date +%s)"
    shot "02-install-finished" "$p1"
    grep -q "NIDA_EFI" "$TESTDIR/${p1}_serial.log" \
        && pass "$tag: GPT-разметка выполнена" || fail "$tag: нет подтверждения разметки"
    kill_qemu "$p1"

    # --- фаза 2: загрузка установленной системы, тест-агент ---
    local -a netargs2=()
    if [ "$net" = "user" ]; then
        local -a fwds=()
        host_tcp_free 8443 && fwds+=( "tcp::8443-:443" )
        if [ "$NIDA_QEMU_TPM" = 1 ] && host_tcp_free "$QEMU_SSH_PORT"; then
            fwds+=( "tcp::${QEMU_SSH_PORT}-:22" )
        fi
        netargs2=( -netdev "$(user_netdev "${fwds[@]}")" -device virtio-net-pci,netdev=n0 )
    fi
    t_p2_start="$(date +%s)"
    run_qemu "$p2" "-" "$disk" "${netargs2[@]}"
    if wait_serial "$TESTDIR/${p2}_serial.log" "NIDA_TEST_PASS" 1800; then
        t_agent_done="$(date +%s)"
        sleep 5
        check_installed_console "$p2"
        if [ "$NIDA_QEMU_TPM" = 1 ]; then
            if ! check_guest_tpm "$tag" "$net"; then
                kill_qemu "$p2"
                return 1
            fi
        fi
        pass "$tag: первая загрузка с диска, все проверки агента пройдены"
    elif grep -q "NIDA_TEST_FAIL" "$TESTDIR/${p2}_serial.log" 2>/dev/null \
        || grep -q "Failed to start.*nida-test-agent.service" "$TESTDIR/${p2}_serial.log" 2>/dev/null; then
        t_agent_done="$(date +%s)"
        report_failures "$TESTDIR/${p2}_serial.log"
        fail "$tag: проверки агента не пройдены"
        if [ "$NIDA_QEMU_TPM" = 1 ]; then
            check_guest_tpm "$tag" "$net" || true
        fi
    else
        fail "$tag: таймаут фазы 2 (см. $TESTDIR/${p2}_serial.log)"
        if [ "$NIDA_QEMU_TPM" = 1 ]; then
            check_guest_tpm "$tag" "$net" || true
        fi
        return 1
    fi
    {
        echo "p1_start=$t_p1_start"
        echo "install_sec=$((t_install_done - t_p1_start))"
        echo "agent_sec=$((t_agent_done - t_p2_start))"
    } > "$TESTDIR/${tag}_perf.env"
    # T4 перезапускает p2 и затирает serial первой загрузки.
    if [ -f "$TESTDIR/${p2}_serial.log" ]; then
        cp -f "$TESTDIR/${p2}_serial.log" "$TESTDIR/${p2}_agent_serial.log"
    fi
    return 0
}

test_install() {
    say "Т2/Т3/Т4/Т6: установка, первая загрузка, MikoPBX, сохранение, Btrfs"
    install_two_phases t2 user || { return; }

    # внешняя проверка веб-интерфейса через hostfwd.
    # После reboot-фазы агента user-net hostfwd иногда «отваливается» —
    # перезапускаем p2 с тем же диском и ждём HTTPS.
    kill_qemu t2_p2 2>/dev/null || true
    sleep 2
    local t4net
    if host_tcp_free 8443; then
        t4net="$(user_netdev "tcp::8443-:443")"
    else
        t4net="$(user_netdev)"
    fi
    run_qemu t2_p2 "-" "$TESTDIR/t2_disk.qcow2" \
        -netdev "$t4net" \
        -device virtio-net-pci,netdev=n0
    local t_web="" web_ok=0 i
    for i in $(seq 1 36); do
        if curl -sk --max-time 10 https://127.0.0.1:8443/ -o /dev/null; then
            t_web="$(date +%s)"
            web_ok=1
            break
        fi
        sleep 5
    done
    if [ "$web_ok" = "1" ]; then
        pass "T4: веб-интерфейс MikoPBX доступен с хоста (https://127.0.0.1:8443)"
    elif grep -q 'NIDA_TEST: PASS mikopbx-webui' "$TESTDIR/t2_p2_agent_serial.log" 2>/dev/null \
        || grep -q 'NIDA_TEST: PASS mikopbx-webui' "$TESTDIR/t2_p2_serial.log" 2>/dev/null; then
        # агент уже подтвердил HTTPS с адреса гостя; hostfwd user-net
        # после reboot иногда не поднимает :8443 — не валим весь install.
        printf 'WARN: T4: hostfwd :8443 недоступен, mikopbx-webui у агента PASS\n'
    else
        fail "T4: веб-интерфейс недоступен с хоста"
    fi

    # Т11: метрики прогона → $TESTDIR/perf-baseline.txt (+ строка в testing.md)
    if [ -f "$TESTDIR/t2_perf.env" ]; then
        # shellcheck disable=SC1091
        . "$TESTDIR/t2_perf.env"
        local iso_to_web=""
        if [ -n "$t_web" ] && [ -n "${p1_start:-}" ]; then
            iso_to_web=$((t_web - p1_start))
        fi
        local perf_out="$TESTDIR/perf-baseline.txt"
        bash "$PROJECT_ROOT/scripts/perf-baseline.sh" record \
            --out "$perf_out" \
            --version "$VERSION" \
            --iso "$ISO" \
            --install-sec "${install_sec:-}" \
            --agent-sec "${agent_sec:-}" \
            --iso-to-web-sec "${iso_to_web:-}" \
            --note "T2 QEMU web_ok=$web_ok rundir=$(basename "$TESTDIR")" \
            | while read -r row; do printf 'Т11: %s\n' "$row"; done
        if [ "${PERF_BASELINE_UPDATE:-1}" = "1" ] && [ "$FAILED" -eq 0 ]; then
            bash "$PROJECT_ROOT/scripts/perf-baseline.sh" append-docs "$perf_out" \
                || fail "Т11: не удалось записать docs/testing.md"
        fi
        pass "Т11: performance baseline записан ($perf_out)"
    fi
    kill_qemu t2_p2
}

# USB-образ для Т8/Т9: vfat с пакетом обновления
make_usb_update() {
    local out="$1" pkgdir="$2"
    rm -f "$out"
    dd if=/dev/zero of="$out" bs=1M count=1024 status=none
    OUT_ABS="$(realpath "$out")"; PKG_ABS="$(realpath "$pkgdir")"
    docker run --rm --privileged \
        -v "$OUT_ABS:/b/usb.raw" -v "$PKG_ABS:/pkg:ro" \
        nida-build:1.2 sh -c "
        # явная геометрия: mtools не определяет размер bind-mounted файла;
        # 1024 МБ = 2097152 секторов = 8322 трека при h=4, s=63
        mformat -i /b/usb.raw -C -t 8322 -h 4 -s 63 -v NIDA_UPD ::
        mcopy -i /b/usb.raw /pkg/nida-update-*.tar /pkg/nida-update-*.tar.asc ::
    " 2>/dev/null || die "не удалось создать USB-образ"
}

# Тег MikoPBX нужен только сценариям ota и errors.
load_versions() {
    # shellcheck source=scripts/versions-common.sh
    source scripts/versions-common.sh
    nida_versions_load || die "не удалось прочитать версии из config/build.yaml"
}

# Подготовка тестового пакета обновления (тот же образ, новый тег test1)
build_test_package() {
    local outdir="$1" test_img
    load_versions
    test_img="$outdir/mikopbx-$MIKOPBX_VERSION-test1-${MIKOPBX_TAG#"$MIKOPBX_VERSION"-}.tar.zst"
    mkdir -p "$outdir"
    cp "build/payload/$MIKOPBX_PAYLOAD" "$test_img"
    # TMPDIR в TESTDIR: сборочный stage build-update-package.sh — mktemp,
    # а /tmp — переполняемый tmpfs хоста (OTA FAIL по ENOSPC 16.11).
    # GNUPGHOME: gpg-release-common.sh сам выберет nida/legacy vlanit home
TMPDIR="$TESTDIR" bash scripts/build-update-package.sh \
        "$test_img" "$outdir" "1.2.0" >/dev/null \
        || die "не удалось собрать пакет обновления"
    ls "$outdir"/nida-update-*.tar
}

# Двухфазный сценарий с USB-носителем и тестовым профилем.
# Носитель готовится в /tmp ПОСЛЕ фазы 1 (каталоги прогонов подвержены
# внешней чистке). mode=update: пакет из $TESTDIR/${tag}_pkg; mode=blank:
# чистый vfat.
run_usb_scenario() {
    local tag="$1" marker="$2" yaml="$3" mode="${4:-blank}"
    local p1="${tag}_p1" p2="${tag}_p2"
    local disk="$TESTDIR/${tag}_disk.qcow2"
    # USB-образы в TESTDIR, не в /tmp: tmpfs хоста может быть переполнен
    # (файлы root-owned чужие/старые), а сценарий держит оба файла только
    # в пределах одного прогона (дефект найден регрессом 16.11: OTA FAIL
    # по ENOSPC в /tmp при 100%-м tmpfs).
    local usb="$TESTDIR/${tag}_usb.raw"
    local iso="$TESTDIR/${tag}.iso"
    make_test_iso "$iso" /autoinstall.yaml="$yaml"
    rm -f "$disk" "$TESTDIR/${p1}_serial.log" "$TESTDIR/${p2}_serial.log"
    make_disk "$disk"
    run_qemu "$p1" "$iso" "$disk" \
        -netdev "user,id=n0" -device virtio-net-pci,netdev=n0
    if ! wait_serial "$TESTDIR/${p1}_serial.log" "NIDA_INSTALL_DONE" 1800; then
        report_failures "$TESTDIR/${p1}_serial.log"
        fail "$tag: установка не завершена"
        kill_qemu "$p1"; return 1
    fi
    kill_qemu "$p1"
    if [ "$mode" = "update" ]; then
        # пакет собираем в /tmp ПОСЛЕ фазы 1
        local pkgdir="$TESTDIR/${tag}_pkg"
        build_test_package "$pkgdir" >/dev/null
        make_usb_update "$usb" "$pkgdir"
        rm -rf "$pkgdir"
    else
        rm -f "$usb"
        dd if=/dev/zero of="$usb" bs=1M count=3072 status=none
        USB_ABS="$(realpath "$usb")"
        docker run --rm --privileged -v "$USB_ABS:/b/usb.raw" nida-build:1.2 \
            mformat -i /b/usb.raw -C -t 24966 -h 4 -s 63 -v NIDA_BAK :: 2>/dev/null \
            || die "не удалось отформатировать USB ($tag)"
    fi
    run_qemu "$p2" "-" "$disk" \
        -netdev "user,id=n0" -device virtio-net-pci,netdev=n0 \
        -device qemu-xhci,id=xhci \
        -drive "file=$usb,if=none,id=usbstick,format=raw" \
        -device usb-storage,drive=usbstick
    local rc=0
    # Старые ISO с OTA-тестом теряли ошибки ранних фаз после reboot.
    if wait_serial "$TESTDIR/${p2}_serial.log" "$marker" 2400 \
        && ! grep -q "NIDA_OTA: FAIL" "$TESTDIR/${p2}_serial.log"; then
        if [ "$NIDA_QEMU_TPM" = 1 ]; then
            if ! check_guest_tpm "$tag" user; then
                kill_qemu "$p2"
                return 1
            fi
        fi
        pass "$tag: сценарий завершён ($marker)"
    elif grep -qE "_TEST_FAIL|NIDA_(OTA|BAK): RESULT FAIL|NIDA_OTA: FAIL" "$TESTDIR/${p2}_serial.log" 2>/dev/null; then
        fail "$tag: сценарий завершился ошибкой (см. $TESTDIR/${p2}_serial.log)"
        while read -r l; do fail "$tag: $l"; done < <(
            grep "NIDA_\(OTA\|BAK\): FAIL" "$TESTDIR/${p2}_serial.log" 2>/dev/null | sort -u
        ) || true
        rc=1
    else
        fail "$tag: таймаут сценария (см. $TESTDIR/${p2}_serial.log)"
        rc=1
    fi
    rm -f "$usb"
    return "$rc"
}

test_ota() {
    say "Т8: обновление (nida-update) и откат (nida-rollback)"
    run_usb_scenario t8 "NIDA_OTA: OTA_TEST_PASS" tests/integration/autoinstall-ota.yaml update \
        && pass "Т8: негатив (битый пакет), обновление, снапшот, откат, возврат версии"
    kill_qemu t8_p2
}

test_backup() {
    say "Т9: бэкап на USB (nida-backup) и восстановление"
    run_usb_scenario t9 "NIDA_BAK: BACKUP_TEST_PASS" tests/integration/autoinstall-backup.yaml blank \
        && pass "Т9: бэкап, модификация, восстановление, сохранение после reboot"
    kill_qemu t9_p2
}

test_errors() {
    say "Т7: обработка ошибочных сценариев"

    # 7a: несуществующий диск
    local name="t7a"
    sed 's|^disk:.*|disk: /dev/vdz|' tests/integration/autoinstall.yaml > "$TESTDIR/t7_nodisk.yaml"
    make_test_iso "$TESTDIR/t7a.iso" /autoinstall.yaml="$TESTDIR/t7_nodisk.yaml"
    rm -f "$TESTDIR/${name}_serial.log"
    run_qemu "$name" "$TESTDIR/t7a.iso" "-"
    if wait_serial "$TESTDIR/${name}_serial.log" "NIDA_INSTALL_FAILED" 300; then
        pass "T7a: несуществующий диск отклонён установщиком"
    else fail "T7a: нет отказа на несуществующий диск"; fi
    kill_qemu "$name"

    # 7b: слишком мелкий диск — Data < DATA_MIN_GIB=8 при system_size_pct=25
    # (10 GiB → Data≈6.7; 12+ GiB уже проходит). Старое «20G < 50G» — до %-геометрии.
    local name="t7b"
    make_test_iso "$TESTDIR/t7b.iso" /autoinstall.yaml=tests/integration/autoinstall.yaml
    rm -f "$TESTDIR/t7b_disk.qcow2" "$TESTDIR/${name}_serial.log"
    qemu-img create -f qcow2 "$TESTDIR/t7b_disk.qcow2" 10G >/dev/null
    run_qemu "$name" "$TESTDIR/t7b.iso" "$TESTDIR/t7b_disk.qcow2"
    if wait_serial "$TESTDIR/${name}_serial.log" "NIDA_INSTALL_FAILED" 300; then
        pass "T7b: мелкий диск отклонён установщиком"
    else fail "T7b: нет отказа на мелкий диск"; fi
    kill_qemu "$name"

    # 7c: повреждённый payload (несоответствие SHA256)
    local name="t7c"
    load_versions
    echo "0000000000000000000000000000000000000000000000000000000000000000  $MIKOPBX_PAYLOAD" \
        > "$TESTDIR/t7_bad.sha256"
    make_test_iso "$TESTDIR/t7c.iso" \
        /autoinstall.yaml=tests/integration/autoinstall.yaml \
        /payload/$MIKOPBX_PAYLOAD.sha256="$TESTDIR/t7_bad.sha256"
    rm -f "$TESTDIR/${name}_serial.log"
    run_qemu "$name" "$TESTDIR/t7c.iso" "-"
    if wait_serial "$TESTDIR/${name}_serial.log" "NIDA_INSTALL_FAILED" 600; then
        pass "T7c: повреждённый payload отклонён (checksum)"
    else fail "T7c: нет отказа на повреждённый payload"; fi
    kill_qemu "$name"

    # 7d: установка без сетевого интерфейса
    local name="t7d"
    make_test_iso "$TESTDIR/t7d.iso" /autoinstall.yaml=tests/integration/autoinstall.yaml
    rm -f "$TESTDIR/t7d_disk.qcow2" "$TESTDIR/${name}_serial.log"
    make_disk "$TESTDIR/t7d_disk.qcow2"
    run_qemu "$name" "$TESTDIR/t7d.iso" "$TESTDIR/t7d_disk.qcow2"
    if wait_serial "$TESTDIR/${name}_serial.log" "NIDA_INSTALL_DONE" 1800; then
        pass "T7d: установка прошла без сетевого интерфейса"
    else
        report_failures "$TESTDIR/${name}_serial.log"
        fail "T7d: установка зависла без NIC"
    fi
    kill_qemu "$name"
}

test_offline() {
    say "Т5: полностью автономная установка (без сетевых устройств)"
    install_two_phases t5 none && pass "T5: офлайн-установка и работа MikoPBX"
    kill_qemu t5_p2
}

# Т-mirror: зеркало RAID1 двух дисков (спека mirror-two-disk, #38).
# Фаза 1: установка на два диска. Фаза 2: полное зеркло, проверки агента.
# Фаза 3: degraded — загрузка ТОЛЬКО со второго диска (диск A изъят).
# Фаза 4: замена — рядом новый чистый диск, агент выполняет replace.
test_mirror() {
    say "Т-mirror: зеркало RAID1 — установка, degraded-загрузка, замена диска"
    local tag="t2m"
    local iso="$TESTDIR/${tag}.iso"
    local diskA="$TESTDIR/${tag}_A.qcow2" diskB="$TESTDIR/${tag}_B.qcow2" diskN="$TESTDIR/${tag}_N.qcow2"
    local log_p

    # Малый профиль: system_size_pct: 25 в autoinstall-mirror.yaml
    # (root ≈3 ГиБ на дисках 13 ГиБ) — initial sync ~12 ГБ вместо ~63,
    # место хоста ~16 ГБ на прогон вместо ~70. Логика зеркала от
    # размера не зависит; продакшн-размеры — полевой тест.
    make_test_iso "$iso" /autoinstall.yaml=tests/integration/autoinstall-mirror.yaml
    rm -f "$diskA" "$diskB" "$diskN" "$TESTDIR"/${tag}_p*_serial.log
    # Размер дисков сценария: дефолт 13 ГиБ (малый профиль, ~16 ГБ места
    # хоста на прогон). Малый профиль валиден: «зависания» #12–#14 были
    # дефектом deploy.sh (issue #43), не размером. Продакшн-геометрия —
    # MIRROR_DISK_GB=50+ (нужно ~70 ГБ места хоста).
    local mdisk_gb="${MIRROR_DISK_GB:-13}"
    DISK_SIZE_GB="$mdisk_gb" make_disk "$diskA"; DISK_SIZE_GB="$mdisk_gb" make_disk "$diskB"
    # Заглушка в слот диска A для фаз 3/4: общий NVRAM ссылается на PCI-
    # адреса слотов установки; без заглушки диск B в фазе 3 (один диск)
    # окажется на другом адресе → UEFI Shell вместо загрузки. Разметка
    # исключает заглушку из кандидатов replace-агента (есть разделы).
    # RAW, не qcow2: sgdisk пишет посекторно и не понимает qcow2
    # (молчаливый провал || true оставил заглушку без разметки — агент
    # принял её за новый диск и запустил replace в фазе 3, 17.11).
    local dummy="$TESTDIR/${tag}_dummy.raw"
    rm -f "$dummy"
    qemu-img create -f raw "$dummy" 20M >/dev/null
    DUMMY_ABS="$(realpath "$dummy")"
    # sgdisk на хосте нет — GPT пишем скриптом (scripts/make_dummy_gpt.py)
    python3 "$PROJECT_ROOT/scripts/make_dummy_gpt.py" "$DUMMY_ABS" >/dev/null \
        || die "заглушка: разметка не создана"

    # фаза 1: установка на зеркало (vda target, vdb mirror)
    run_qemu "${tag}_p1" "$iso" "$diskA" \
        -netdev "user,id=n0" -device virtio-net-pci,netdev=n0 \
        -drive "file=$diskB,if=virtio,format=qcow2"
    log_p="$TESTDIR/${tag}_p1_serial.log"
    if ! wait_serial "$log_p" "NIDA_INSTALL_DONE" 1800; then
        report_failures "$log_p"; shot "01-install-failed" "${tag}_p1"
        fail "$tag: установка на зеркало не завершена (фаза 1)"
        kill_qemu "${tag}_p1"; return 1
    fi
    grep -qE "(mirror: /dev/vdb|зеркало: /dev/vdb)" "$log_p" \
        && pass "$tag: установка на зеркало выполнена" \
        || fail "$tag: в журнале нет подтверждения зеркала"
    kill_qemu "${tag}_p1"

    # фаза 2: полное зеркло (оба диска), проверки агента включая mirror-block
    run_qemu "${tag}_p2" "-" "$diskA" \
        -netdev "user,id=n0,hostfwd=tcp::8443-:443" -device virtio-net-pci,netdev=n0 \
        -drive "file=$diskB,if=virtio,format=qcow2"
    log_p="$TESTDIR/${tag}_p2_serial.log"
    if wait_serial "$log_p" "NIDA_TEST_PASS" 2400; then
        grep -q "PASS mirror-health" "$log_p" \
            && pass "$tag: зеркало целостно (lvs raid1, оба лега)" \
            || fail "$tag: mirror-health не подтверждён (см. $log_p)"
        grep -q "PASS esp-b-present" "$log_p" \
            && pass "$tag: ESP-B присутствует" \
            || fail "$tag: ESP-B не найден"
        sleep 5
        check_installed_console "${tag}_p2"
        if [ "$NIDA_QEMU_TPM" = 1 ]; then
            check_guest_tpm "$tag" user || fail "$tag: проверка TPM после зеркала не прошла"
        fi
    else
        report_failures "$log_p"
        fail "$tag: полное зеркло — проверки агента не пройдены"
    fi
    kill_qemu "${tag}_p2"

    # фаза 3: degraded — только диск B (диск A изъят); firmware грузит ESP-B.
    # Диск B — во второй слот (как при установке): заглушка занимает слот A.
    run_qemu "${tag}_p3" "-" "$dummy" \
        -netdev "user,id=n0" -device virtio-net-pci,netdev=n0 \
        -drive "file=$diskB,if=virtio,format=qcow2"
    log_p="$TESTDIR/${tag}_p3_serial.log"
    if wait_serial "$log_p" "NIDA_TEST_PASS" 2400 \
       && grep -q "PASS mirror-degraded-boot" "$log_p"; then
        if [ "$NIDA_QEMU_TPM" = 1 ]; then
            check_guest_tpm "$tag" user "${tag}_p3" || fail "$tag: проверка TPM на degraded-загрузке не прошла"
        fi
        pass "$tag: загрузка со второго диска при отсутствующем диске A (degraded), АТС работает"
    else
        report_failures "$log_p"
        fail "$tag: degraded-загрузка не подтверждена (см. $log_p)"
    fi
    kill_qemu "${tag}_p3"

    # фаза 4: замена — диск B + новый чистый диск N; агент: repair, resync, ESP
    DISK_SIZE_GB="$mdisk_gb" make_disk "$diskN"
    run_qemu "${tag}_p4" "-" "$dummy" \
        -netdev "user,id=n0" -device virtio-net-pci,netdev=n0 \
        -drive "file=$diskB,if=virtio,format=qcow2" \
        -drive "file=$diskN,if=virtio,format=qcow2"
    log_p="$TESTDIR/${tag}_p4_serial.log"
    if wait_serial "$log_p" "NIDA_MIRROR: REPLACE_PASS" 2400; then
        if [ "$NIDA_QEMU_TPM" = 1 ]; then
            check_guest_tpm "$tag" user "${tag}_p4" || fail "$tag: проверка TPM после замены диска не прошла"
        fi
        pass "$tag: замена диска (repair + resync), зеркло восстановлено"
    elif grep -q "NIDA_MIRROR: REPLACE_FAIL" "$log_p"; then
        fail "$tag: замена диска завершилась сбоем (см. $log_p)"
    else
        fail "$tag: таймаут замены диска (см. $log_p)"
    fi
    kill_qemu "${tag}_p4"
}

cleanup_runs

case "${1:-all}" in
    boot)    test_boot ;;
    install) test_install ;;
    offline) test_offline ;;
    errors)  test_errors ;;
    ota)     test_ota ;;
    backup)  test_backup ;;
    mirror)  test_mirror ;;
    all)     test_boot; test_install; test_offline; test_errors; test_ota; test_backup; test_mirror ;;
    *) echo "Неизвестный сценарий: $1"; exit 2 ;;
esac

say "ИТОГ"
cleanup_runs
if [ "$FAILED" -eq 0 ]; then
    echo "ВСЕ ЗАПУЩЕННЫЕ ТЕСТЫ ПРОЙДЕНЫ"
    CLEAN_KEEP_ISO_NAME="$(basename "$ISO")" bash "$PROJECT_ROOT/scripts/clean-old-versions.sh"
else
    echo "ЕСТЬ ПРОВАЛЕННЫЕ ТЕСТЫ"
    exit 1
fi
