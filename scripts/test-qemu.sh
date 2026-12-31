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

QEMU_MEM="${QEMU_MEM:-4096}"
QEMU_SMP="${QEMU_SMP:-2}"
# Virt-диск по умолчанию 20G (override: DISK_SIZE_GB=N). Mirror-профиль
# 13G доказан на стенде; 20G даёт запас под ota/backup без раздувания
# хоста. Полевой warn_disk_gb в build.yaml не трогаем.
DISK_SIZE_GB="${DISK_SIZE_GB:-20}"

[ -f "$ISO" ] || { echo "Нет $ISO — выполните make iso"; exit 1; }
[ -f "$OVMF_CODE" ] || { echo "Нет OVMF — скачайте пакет ovmf в tools/"; exit 1; }
[ -f "$EFI_IMG" ] || { echo "Нет $EFI_IMG — сборка ISO не завершена корректно"; exit 1; }

# preflight: место на диске хоста. qcow2 разрастаются в процессе установки;
# переполнение хост-ФС даёт бесшумный I/O-сталл внутри ВМ (установка
# «виснет» без диагностики — найдено стендом mirror, 15.11.2026).
avail_mb="$(df -m --output=avail "$PROJECT_ROOT" | tail -1 | tr -dc '0-9')"
if [ "${avail_mb:-0}" -lt 16384 ]; then
    echo "FATAL: мало места на диске: нужно ≥16 ГБ свободно (virt-диск по умолчанию ${DISK_SIZE_GB}G; пик одного сценария ~15 ГБ; накопление предотвращает очистка regress-full / clean-tests) (сейчас $(( ${avail_mb:-0} / 1024 )) ГБ)" >&2
    exit 2
fi
mkdir -p "$TESTDIR"

FAILED=0
say()  { printf '\n=== %s ===\n' "$*"; }
pass() { printf 'PASS: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; FAILED=1; }
die()  { printf 'FATAL: %s\n' "$*" >&2; exit 2; }

# очистка зависших ВМ прошлых прогонов (только наши, по -name nida-)
for pid in $(pgrep -f "qemu-system.*-name nida-" 2>/dev/null); do
    kill -9 "$pid" 2>/dev/null || true
done

# Сборка тестового ISO из staging (+ опциональная подмена/добавление файлов)
# make_test_iso <out.iso> <iso9660_path=hostfile> [...]
make_test_iso() {
    local out="$1"; shift
    local -a maps=()
    while [ $# -gt 0 ]; do maps+=( "${1%%=*}=${1#*=}" ); shift; done
    # graft-points: iso_path=host_path
    "$XORRISO" -as mkisofs \
        -V NIDA_OS -A "Nida OS $VERSION test" \
        -graft-points \
        -o "$out" \
        -e boot/grub/efi.img -no-emul-boot \
        -append_partition 2 0xef "$EFI_IMG" \
        -partition_cyl_align all \
        "$STAGING" "${maps[@]}"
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

run_qemu() {
    # run_qemu <name> <iso|-> <disk|-> [extra args...]
    local name="$1" iso="$2" disk="$3"; shift 3
    # NVRAM общий для фаз одного сценария (t2_p1/t2_p2/t2m_p4 → t2/t2m):
    # фаза с чистым NVRAM может зависнуть на PXE («UEFI Misc Device»)
    # вместо перехода к ESP диска (flake OVMF, найден mirror-фазой 4).
    local vbase="$name"
    while [[ "$vbase" =~ _p[0-9]+$ ]]; do vbase="${vbase%_p*}"; done
    local vars="$TESTDIR/${vbase}_OVMF_VARS.fd"
    cp -n "$OVMF_VARS_SRC" "$vars" 2>/dev/null || true
    local -a args=(
        -name "nida-$name"
        -machine q35 -enable-kvm -m "$QEMU_MEM" -smp "$QEMU_SMP"
        -drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE"
        -drive "if=pflash,format=raw,file=$vars"
        -serial "file:$TESTDIR/${name}_serial.log"
        -monitor "unix:$TESTDIR/${name}.monitor,server,nowait"
        -display none -pidfile "$TESTDIR/${name}.pid" -daemonize
    )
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
}

kill_qemu() {
    local pidfile="$TESTDIR/$1.pid"
    [ -f "$pidfile" ] || return 0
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
}

wait_serial() {
    local log="$1" pat="$2" timeout="$3" i=0
    while [ "$i" -lt "$timeout" ]; do
        grep -q "$pat" "$log" 2>/dev/null && return 0
        sleep 5; i=$((i+5))
    done
    return 1
}

report_failures() {
    local log="$1"
    grep "NIDA_TEST: FAIL" "$log" 2>/dev/null | sort -u | while read -r l; do
        fail "$l"
    done || true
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
        netargs2=( -netdev "user,id=n0,hostfwd=tcp::8443-:443" -device virtio-net-pci,netdev=n0 )
    fi
    t_p2_start="$(date +%s)"
    run_qemu "$p2" "-" "$disk" "${netargs2[@]}"
    if wait_serial "$TESTDIR/${p2}_serial.log" "NIDA_TEST_PASS" 1800; then
        t_agent_done="$(date +%s)"
        sleep 5
        check_installed_console "$p2"
        pass "$tag: первая загрузка с диска, все проверки агента пройдены"
    elif wait_serial "$TESTDIR/${p2}_serial.log" "NIDA_TEST_FAIL" 1800; then
        t_agent_done="$(date +%s)"
        report_failures "$TESTDIR/${p2}_serial.log"
        fail "$tag: проверки агента не пройдены"
    else
        fail "$tag: таймаут фазы 2 (см. $TESTDIR/${p2}_serial.log)"
        return 1
    fi
    {
        echo "p1_start=$t_p1_start"
        echo "install_sec=$((t_install_done - t_p1_start))"
        echo "agent_sec=$((t_agent_done - t_p2_start))"
    } > "$TESTDIR/${tag}_perf.env"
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
    run_qemu t2_p2 "-" "$TESTDIR/t2_disk.qcow2" \
        -netdev "user,id=n0,hostfwd=tcp::8443-:443" \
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
    elif grep -q 'NIDA_TEST: PASS mikopbx-webui' "$TESTDIR/t2_p2_serial.log" 2>/dev/null; then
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
        if [ "${PERF_BASELINE_UPDATE:-1}" = "1" ]; then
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

# Подготовка тестового пакета обновления (тот же образ, новый тег test1)
build_test_package() {
    local outdir="$1"
    mkdir -p "$outdir"
    cp build/payload/mikopbx-2026.12.32-amd64.tar.zst \
        "$outdir/mikopbx-2026.12.32-test1-amd64.tar.zst"
    # TMPDIR в TESTDIR: сборочный stage build-update-package.sh — mktemp,
    # а /tmp — переполняемый tmpfs хоста (OTA FAIL по ENOSPC 16.11).
    # GNUPGHOME: gpg-release-common.sh сам выберет nida/legacy vlanit home
TMPDIR="$TESTDIR" bash scripts/build-update-package.sh \
        "$outdir/mikopbx-2026.12.32-test1-amd64.tar.zst" "$outdir" "1.2.0" >/dev/null \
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
    if wait_serial "$TESTDIR/${p2}_serial.log" "$marker" 2400; then
        pass "$tag: сценарий завершён ($marker)"
    elif grep -q "_TEST_FAIL" "$TESTDIR/${p2}_serial.log"; then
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
    echo "0000000000000000000000000000000000000000000000000000000000000000  mikopbx-2026.12.32-amd64.tar.zst" \
        > "$TESTDIR/t7_bad.sha256"
    make_test_iso "$TESTDIR/t7c.iso" \
        /autoinstall.yaml=tests/integration/autoinstall.yaml \
        /payload/mikopbx-2026.12.32-amd64.tar.zst.sha256="$TESTDIR/t7_bad.sha256"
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
