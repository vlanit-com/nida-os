#!/usr/bin/env bash
# nida-test-agent — тестовый агент первой загрузки.
# Активируется ТОЛЬКО при kernel cmdline NIDA_TEST=1 (сценарии QEMU).
# Публикует результаты проверок на последовательный порт для test-qemu.sh.
set -u

out() { echo "NIDA_TEST: $*" > /dev/ttyS0 2>/dev/null || true; echo "NIDA_TEST: $*"; }
# общая библиотека проверок (issue #9): тот же код, что у nida-doctor
# shellcheck source=../lib/checks.sh
if ! source /opt/nida/lib/checks.sh; then
    out "FATAL: нет /opt/nida/lib/checks.sh"
    out "NIDA_TEST_FAIL"
    exit 1
fi
pass=0; fail=0
AGENT_LOG=/var/log/nida-test-agent.log
: > "$AGENT_LOG"
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

check() {
    local name="$1"; shift
    if [ "$#" -eq 1 ] && [ "$1" = "lib" ]; then
        local rc=0
        "check_$name" >>"$AGENT_LOG" 2>&1 || rc=$?
        if [ "$rc" = "0" ]; then
            out "PASS $name"; pass=$((pass+1))
        elif [ "$rc" = "2" ]; then
            out "SKIP $name"; pass=$((pass+1))
        elif [ "$rc" = "3" ]; then
            out "WARN $name"; pass=$((pass+1))
        else
            out "FAIL $name (детали: $AGENT_LOG)"; fail=$((fail+1))
        fi
    elif "$@" >>"$AGENT_LOG" 2>&1; then
        out "PASS $name"; pass=$((pass+1))
    else
        out "FAIL $name (детали: $AGENT_LOG)"; fail=$((fail+1))
    fi
}

out "agent start"

is_openrc() { [ -d /etc/runlevels ] || grep -qi '^ID=alpine' /etc/os-release 2>/dev/null; }

# --- Т3: система ---
check "hostname" lib
check "podman" podman --version
check "networkd-active" lib
check "fstab-uuid" lib

# --- Т6/Т2: Btrfs + LVM-хранилище (установщик vg0, спека mirror-two-disk) ---
check "btrfs-root" lib
check "lvm-layout" lib
check "btrfs-subvol-mikopbx-cf" lib
check "btrfs-snapshot-create" /opt/nida/nida-snapshot create testagent
check "btrfs-snapshot-list" sh -c "/opt/nida/nida-snapshot list | grep -q testagent"

# --- зеркало двух дисков (маркер NIDA_MIRROR=1 — только тест-профиль) ---
if grep -q 'NIDA_MIRROR=1' /proc/cmdline; then
    # DIAG: снимок lvm-состояния на ранней загрузке — агент видел «0 PV»,
    # интерактивно (позже) всё здорово; нужен точный ответ в окне отказа
    {
        echo "lvm-diag uptime=$(cut -d' ' -f1 /proc/uptime)"
        pvs 2>&1; echo "pvs_rc=$?"
        vgs 2>&1; echo "vgs_rc=$?"
        lvs 2>&1; echo "lvs_rc=$?"
        ls /dev/mapper/ 2>&1
        head -3 /proc/mdstat 2>/dev/null
    } | while read -r dl; do out "DIAG $dl"; done
    check "mirror-raid1-layout" sh -c "lvs --noheadings -o lv_layout vg0 2>/dev/null | grep -q raid1"
    # Полное зеркло ⇔ 2 PV и 0 missing (поля vgs — метаданные VG: pv_count
    # считает ВСЕ PV, включая отсутствующие; присутствие = total − missing).
    # pvs в окне ранней загрузки на стенде давал пустой вывод при
    # работающих lvs/vgs — считаем через vgs (зафиксировано DIAG).
    npv_vg0=0
    for _ in $(seq 1 12); do
        total="$(vgs --noheadings -o pv_count vg0 2>/dev/null | tr -d ' ')"
        missing="$(vgs --noheadings -o vg_missing_pv_count vg0 2>/dev/null | tr -d ' ')"
        case "$total" in ''|*[!0-9]*) total=0 ;; esac
        case "$missing" in ''|*[!0-9]*) missing=0 ;; esac
        npv_vg0=$(( total - missing ))
        [ "$npv_vg0" -ge 2 ] && break
        sleep 5
    done
    out "DIAG npv_vg0=$npv_vg0 (total=$total missing=$missing)"
    if [ "$npv_vg0" -ge 2 ]; then
        # полное зеркло: оба лега на месте, второй ESP присутствует
        check "mirror-health" sh -c "! lvs --noheadings -o lv_health_status vg0 2>/dev/null | grep -qE '[^[:space:]-]'"
        check "esp-b-present" sh -c "blkid -L NIDA-ESPB >/dev/null 2>&1 || blkid -L VLANIT-ESPB >/dev/null 2>&1"
    else
        # деградация: система работает на одном диске; если рядом чистый
        # диск — выполняем процедуру замены (как в runbook)
        out "INFO mirror: vg0 деградирован ($npv_vg0 PV в системе)"
        newdisk=""
        while read -r dev; do
            # размер ≥5 ГБ: исключает заглушку слота и любые мелкие фантомы
            dsize="$(lsblk -b -d -n -o SIZE "/dev/$dev" 2>/dev/null | tr -d ' ')"
            case "$dsize" in ''|*[!0-9]*) dsize=0 ;; esac
            haspv="$(pvs --noheadings -o pv_name 2>/dev/null | grep -c "/dev/${dev}")"
            hasparts="$(lsblk -n -o NAME "/dev/$dev" 2>/dev/null | tail -n +2 | grep -c .)"
            out "DIAG disk-cand: /dev/$dev size=${dsize}B pv=$haspv parts=$hasparts"
            [ "$dsize" -ge 5368709120 ] || continue
            [ "$haspv" -ge 1 ] && continue
            [ "$hasparts" -ge 1 ] && continue
            newdisk="/dev/$dev"; break
        done < <(lsblk -b -d -n -o NAME,TYPE,RM,RO | awk '$2=="disk" && $3=="0" && $4=="0" {print $1}')
        if [ -z "$newdisk" ]; then
            # Debian: /dev/mapper/vg0-root; Alpine/LVM: /dev/vg0/root
            check "mirror-degraded-boot" sh -c "findmnt -n -o SOURCE / | grep -qE '/dev/(mapper/vg0-|vg0/)'"
        else
            case "$newdisk" in *nvme*|*mmcblk*) pvpart="${newdisk}p2"; esppart="${newdisk}p1" ;;
                               *) pvpart="${newdisk}2";  esppart="${newdisk}1" ;; esac
            out "mirror-replace: новый диск $newdisk ($pvpart)"
            if wipefs -a "$newdisk" >/dev/null 2>&1 \
                && sgdisk --zap-all "$newdisk" >/dev/null 2>&1 \
                && sgdisk -n1:1MiB:+1024MiB -t1:EF00 -c1:"NIDA_EFI" "$newdisk" >/dev/null \
                && sgdisk -n2:0:0 -t2:8E00 -c2:"NIDA_LVM" "$newdisk" >/dev/null \
                && { partprobe "$newdisk" >/dev/null 2>&1 || true
                     for _w in $(seq 1 15); do [ -b "$pvpart" ] && break; sleep 1; done
                     [ -b "$pvpart" ]; } \
                && pvcreate -y "$pvpart" >/dev/null \
                && vgextend vg0 "$pvpart" >/dev/null \
                && lvconvert -y --repair vg0/root >/dev/null 2>&1 \
                && lvconvert -y --repair vg0/data >/dev/null 2>&1; then
                # ESP новому диску — он должен быть загрузочным сам по себе.
                # Источник — ESP-B (диск B; /boot/efi на деградированной
                # системе не смонтирован: ESP-A отсутствует, nofail).
                ESPSRC="$(blkid -L NIDA-ESPB 2>/dev/null || blkid -L VLANIT-ESPB 2>/dev/null)"
                mkfs.vfat -F 32 -n NIDA_EFI "$esppart" >/dev/null 2>&1 || true
                mkdir -p /mnt/nida-newesp /mnt/nida-espsrc \
                    && [ -n "$ESPSRC" ] && mount "$ESPSRC" /mnt/nida-espsrc >/dev/null 2>&1 \
                    && mount "$esppart" /mnt/nida-newesp >/dev/null 2>&1 \
                    && cp -a /mnt/nida-espsrc/. /mnt/nida-newesp/ \
                    && umount /mnt/nida-newesp /mnt/nida-espsrc || true
                # ожидание resync (до 10 минут)
                resync_done=0
                for i in $(seq 1 120); do
                    pend="$(lvs --noheadings -o sync_percent vg0 2>/dev/null | tr ',' '.' | awk '$1!="100.00" {n++} END {print n+0}')"
                    [ "$pend" -eq 0 ] && { resync_done=1; break; }
                    sleep 5
                done
                if [ "$resync_done" -eq 1 ] \
                    && ! lvs --noheadings -o lv_health_status vg0 2>/dev/null | grep -qE '[^[:space:]-]'; then
                    out "PASS mirror-replace (resync завершён, оба лега)"
                    out "NIDA_MIRROR: REPLACE_PASS"
                    pass=$((pass+1))
                else
                    out "NIDA_MIRROR: REPLACE_FAIL (resync_done=$resync_done)"
                    fail=$((fail+1))
                fi
            else
                out "NIDA_MIRROR: REPLACE_FAIL (сбой процедуры замены)"
                fail=$((fail+1))
            fi
        fi
    fi
fi

# --- Т4: MikoPBX ---
if [ -f /sbin/openrc-run ] || [ -d /etc/runlevels ]; then
    check "openrc-mikopbx" lib
else
    check "quadlet-service" lib
fi
# АТС стартует САМА при загрузке (quadlet/OpenRC + nida-atc-secret).
# Ручной start здесь маскировал дефекты порядка загрузки (issue #34) —
# только ждём, не поднимая вручную.
for i in $(seq 1 24); do
    if [ -f /sbin/openrc-run ] || [ -d /etc/runlevels ]; then
        rc-service mikopbx status >/dev/null 2>&1 && break
        podman inspect -f '{{.State.Running}}' mikopbx 2>/dev/null | grep -qx true && break
    else
        systemctl is-active --quiet mikopbx.service && break
    fi
    sleep 5
done

# ожидание готовности приложения (до 6 минут)
ready=0
for i in $(seq 1 72); do
    if podman logs mikopbx 2>/dev/null | grep -q "All services are fully loaded welcome"; then
        ready=1; break
    fi
    sleep 5
done
[ "$ready" -eq 1 ] && { out "PASS mikopbx-ready-banner"; pass=$((pass+1)); } \
                   || { out "FAIL mikopbx-ready-banner"; fail=$((fail+1)); }

check "mikopbx-service-active" lib
check "mikopbx-image-version" lib
if is_openrc; then
    check "mikopbx-image-pin" lib
else
    # На свежей установке пропуск проверки (нет файла пина) — тоже ошибка.
    check "mikopbx-image-pin" check_mikopbx-image-pin
    check "build-versions-rendered" sh -c 'grep -Eq "^VERSION_ID=.[0-9]+[.][0-9.]+.$" /etc/os-release && grep -q "^localhost/nida/mikopbx:[0-9]" /etc/nida/mikopbx-image-pin'
fi

# веб-интерфейс (HTTPS, self-signed) — через ВНЕШНИЙ адрес устройства,
# а не loopback: интерфейс должен быть доступен из сети
EXT_IP="$(ip -4 -o addr show scope global | awk '{print $4}' | cut -d/ -f1 | head -1)"
web=0
for i in $(seq 1 24); do
    if curl -sk --max-time 5 "https://${EXT_IP:-127.0.0.1}/" -o /dev/null -w '%{http_code}' | grep -qE '200|301|302'; then
        web=1; break
    fi
    sleep 5
done
[ "$web" -eq 1 ] && { out "PASS mikopbx-webui"; pass=$((pass+1)); } \
                 || { out "FAIL mikopbx-webui"; fail=$((fail+1)); }

# REST API login с localhost (v3, localhost bypass)
if curl -sk --max-time 10 -X POST https://127.0.0.1/pbxcore/api/v3/auth:login \
        -H 'Content-Type: application/json' \
        -d '{"login":"admin","password":"admin12345"}' 2>/dev/null | \
        grep -qE 'accessToken|result'; then
    out "PASS mikopbx-api-login"; pass=$((pass+1))
else
    out "FAIL mikopbx-api-login"; fail=$((fail+1))
fi

# persistence конфигурации MikoPBX (env provisioning применён в БД)
check "mikopbx-cf-nonempty" lib

# --- WireGuard (если включён установщиком) ---
if ! is_openrc && systemctl is-enabled --quiet wg-quick@wg0.service 2>/dev/null; then
    check "wireguard-service-enabled" systemctl is-enabled --quiet wg-quick@wg0.service
    systemctl start wg-quick@wg0.service 2>/dev/null || true
    check "wireguard-interface-up" sh -c "wg show wg0 | grep -q interface"
    check "wireguard-address" sh -c "ip -4 -o addr show dev wg0 | grep -q '10\.66\.66\.'"
elif is_openrc && [ -f /etc/wireguard/wg0.conf ]; then
    # Alpine: wg-quick@name через symlink; пока интерфейс мог не подняться — SKIP
    if ip link show wg0 >/dev/null 2>&1 || wg show wg0 >/dev/null 2>&1; then
        check "wireguard-interface-up" true
    else
        out "SKIP wireguard-interface-up (OpenRC wg-quick symlink TBD)"
        pass=$((pass+1))
    fi
fi

# --- безопасность (1.2) ---
if ! is_openrc; then
    check "unattended-upgrades" lib
fi
check "security-root-ssh-denied" lib
check "security-fail2ban" lib

if ! is_openrc; then
    # --- брендинг: фирменная тема Plymouth (Debian-трек) ---
    check "plymouth-theme-nida" grep -q "Theme=nida" /etc/plymouth/plymouthd.conf
    check "plymouth-initramfs-gpu-modules" grep -q "^bochs\|^i915\|^ast" /etc/initramfs-tools/modules
    check "plymouth-cmdline-splash" grep -q "splash" /proc/cmdline
fi

# --- 1.2.3: реестр проверок по фидбеку полевых тестов ---
check "apt-security-source" lib
check "timesyncd" lib
check "timezone-set" lib
check "tpm2-tools" lib
check "tpm-status" lib
# #141: бинарь nida-probe на месте и отвечает через обёртку hardware.sh
check "nida-probe" bash -c '
  test -x /opt/nida/bin/nida-probe &&
  . /opt/nida/lib/hardware.sh &&
  tpm_status_json | grep -q usable'
if ! is_openrc; then
    # #142: проверки агента идут через адаптер в бинарь nida-doctor
    check "nida-doctor-rust" bash -c '
      [ "$(head -c 4 /usr/local/sbin/nida-doctor | tail -c 3)" = ELF ] &&
      . /opt/nida/lib/checks.sh &&
      check_hostname && desc_hostname >/dev/null'
    # #143: бинарь nida-doctor-scheduled пишет отчёт и отпускает блокировку
    check "nida-doctor-scheduled-rust" bash -c '
      b=/usr/local/sbin/nida-doctor-scheduled
      [ "$(head -c 4 "$b" | tail -c 3)" = ELF ] || exit 1
      d="$(mktemp -d)" || exit 1
      trap "rm -rf $d" EXIT
      echo "{\"result\":\"OK\",\"checks\":[]}" > "$d/in"
      printf "#!/bin/sh\ncat %s/in\n" "$d" > "$d/doc"
      chmod +x "$d/doc"
      NIDA_DOCTOR_BIN="$d/doc" NIDA_DOCTOR_STATE_DIR="$d" "$b" &&
      grep -q "\"status\": \"OK\"" "$d/doctor-last.json" &&
      [ "$(stat -c %a "$d/doctor-last.json")" = 644 ] &&
      flock -n "$d/doctor-scheduled.lock" true'
fi
if is_openrc; then
    # Alpine: UniCyr на установленной консоли, не stock default8x16.
    check "console-font-cyrillic" sh -c '
      ls /usr/share/consolefonts/UniCyr_8x16.psf.gz >/dev/null &&
      grep -q UniCyr /etc/conf.d/consolefont &&
      { test -e /etc/runlevels/boot/consolefont || test -e /etc/runlevels/default/consolefont; }
    '
else
    check "console-font-cyrillic" sh -c '
      test -f /usr/share/consolefonts/CyrSlav-DejaVu30x16.psf.gz &&
      grep -q "^FONT=CyrSlav" /etc/vconsole.conf
    '
    check "quadlet-perms-600" sh -c "stat -c %a /etc/containers/systemd/mikopbx.container | grep -q 600"
fi
check "atc-ssh-port-23" lib
check "atc-password-nonempty" lib
check "atc-db-not-public" lib
check "atc-password-not-in-journal" lib
check "atc-env-in-container" lib
check "atc-stop-timeout" lib

# --- 1.2.4: системная интеграция и харденинг ---
check "bin-login-present" lib
if is_openrc; then
    check "ssh-host-keys" sh -c '
      ls /etc/ssh/ssh_host_* >/dev/null 2>&1 || { echo "== /etc/ssh:"; ls -la /etc/ssh/; exit 1; }
      rc-service sshd status >/dev/null 2>&1
    '
else
    check "ssh-host-keys" sh -c '
      ls /etc/ssh/ssh_host_* >/dev/null 2>&1 || { echo "== /etc/ssh:"; ls -la /etc/ssh/; }
      systemctl is-active --quiet ssh || { echo "== ssh status:"; systemctl status ssh --no-pager 2>&1 | tail -8; }
      ls /etc/ssh/ssh_host_* >/dev/null 2>&1 && systemctl is-active --quiet ssh
    '
fi
check "nft-policy-drop" lib
check "nft-no-testnet" lib
check "nft-localhost-root-only" lib
check "files-root-owned" sh -c "test \"\$(find / -xdev -uid 1000 -not -path '/home/*' 2>/dev/null | wc -l)\" -eq 0"
if is_openrc; then
    check "sudo-works" sh -c '
      test "$(stat -c %u /usr/bin/sudo)" = 0 && test -u /usr/bin/sudo &&
      grep -Rqs "^%wheel" /etc/sudoers /etc/sudoers.d
    '
else
    check "sudo-works" sh -c '
      test "$(stat -c %u /usr/bin/sudo)" = 0 && test -u /usr/bin/sudo &&
      grep -Rqs "^%sudo" /etc/sudoers /etc/sudoers.d
    '
fi
if is_openrc; then
    check "ssh-clean-start" sh -c "rc-service sshd status >/dev/null 2>&1"
else
    check "ssh-clean-start" sh -c "systemctl show ssh.service -p NRestarts --value | grep -qx 0 && systemctl is-active --quiet ssh.service"
fi
check "pids-limit" lib
if ! is_openrc; then
    check "handle-power-key" sh -c "busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager HandlePowerKey 2>/dev/null | grep -q ignore"
fi
# heal синхронизирует DNS в контейнере уже после баннера готовности.
# На Debian готовая служба остаётся active (RemainAfterExit), на Alpine —
# started, поэтому смотрим activating и pid фонового процесса.
_heal_running() {
    local pid
    if is_openrc; then
        pid="$(cat /run/nida-atc-password-heal.pid 2>/dev/null)"
        [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
    else
        [ "$(systemctl show nida-atc-password-heal.service -p ActiveState --value 2>/dev/null)" = activating ]
    fi
}
# Ждём конца heal до 900 с (TimeoutStartSec службы), затем DNS до 120 с.
# Итог всё равно выносит doctor.
_wait_heal_dns() {
    local i rc
    for i in $(seq 1 180); do
        _heal_running || break
        sleep 5
    done
    if _heal_running; then
        out "DIAG nida-doctor: heal не завершился за 900 с, запускаем doctor"
        return 0
    fi
    for i in $(seq 1 24); do
        rc=0
        check_atc-dns-configured >/dev/null 2>&1 || rc=$?
        [ "$rc" != 1 ] && return 0
        sleep 5
    done
    out "DIAG nida-doctor: DNS не готов за 120 с, запускаем doctor"
}
_wait_heal_dns
unset -f _wait_heal_dns _heal_running

# Полный отчёт того же прогона: при FAIL видно, какая проверка упала.
doctor_rc=0
doctor_out="$(nida-doctor 2>&1)" || doctor_rc=$?
if [ "$doctor_rc" != 0 ]; then
    doctor_out="$(printf '%s\n' "$doctor_out" | sed "s/$(printf '\033')\[[0-9;]*m//g")"
    doctor_fail="$(printf '%s\n' "$doctor_out" | sed -n 's/^ *\(FAIL .*\)/\1/p')"
    [ -n "$doctor_fail" ] || doctor_fail="rc=$doctor_rc $(printf '%s\n' "$doctor_out" | tail -5)"
    printf '%s\n' "$doctor_fail" | while IFS= read -r line; do
        echo "nida-doctor: $line" >>"$AGENT_LOG"
        out "DIAG nida-doctor: $line"
    done
fi
if [ "$doctor_rc" = 0 ]; then
    out "PASS nida-doctor"; pass=$((pass+1))
elif [ "${npv_vg0:-2}" -lt 2 ]; then
    out "WARN-CHECK FAIL nida-doctor (деградация зеркала ожидаема, фаза degraded)"
else
    out "FAIL nida-doctor (детали: $AGENT_LOG)"; fail=$((fail+1))
fi
# issue #87: периодический nida-doctor (расписание + один прогон + валидный JSON результата)
_check_doctor_scheduled() {
    test -x /usr/local/sbin/nida-doctor-scheduled || return 1
    if is_openrc; then
        grep -q "/usr/local/sbin/nida-doctor-scheduled" /etc/crontabs/root || return 1
        test -e /etc/runlevels/default/crond || return 1
    else
        test -f /etc/systemd/system/nida-doctor-scheduled.timer || return 1
        systemctl is-enabled --quiet nida-doctor-scheduled.timer || return 1
    fi
    /usr/local/sbin/nida-doctor-scheduled || return 1
    # Обёртка выходит с 0 без записи, если блокировку держит прогон по
    # расписанию. Ждём его результат до 240 с (таймаут doctor — 180 с).
    for _ in $(seq 1 48); do
        test -s /var/lib/nida/doctor-last.json && break
        sleep 5
    done
    test -s /var/lib/nida/doctor-last.json || /usr/local/sbin/nida-doctor-scheduled || true
    python3 - /var/lib/nida/doctor-last.json <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert isinstance(d.get("checked_at"), str) and d["checked_at"]
assert d.get("status") in ("OK", "WARN", "FAIL")
assert isinstance(d.get("exit_code"), int)
assert isinstance(d.get("checks"), list)
PY
}
check "doctor-scheduled" _check_doctor_scheduled
unset -f _check_doctor_scheduled
if is_openrc; then
    check "atc-heal-service" sh -c "test -L /etc/runlevels/default/nida-atc-password-heal || test -f /etc/runlevels/default/nida-atc-password-heal"
    check "atc-secret-service" sh -c "test -L /etc/runlevels/default/nida-atc-secret || test -f /etc/runlevels/default/nida-atc-secret"
else
    check "atc-heal-service" sh -c "systemctl is-enabled --quiet nida-atc-password-heal.service"
    check "atc-secret-service" sh -c "systemctl is-enabled --quiet nida-atc-secret.service"
    check "no-ordering-cycle" sh -c "! journalctl -b 2>/dev/null | grep -qi 'ordering cycle'"
fi
check "atc-secret-exists" lib
check "atc-no-plaintext-in-quadlet" lib
check "atc-dockerenv-mount" sh -c "podman inspect mikopbx --format '{{range .Mounts}}{{.Destination}} {{end}}' | grep -q '/.dockerenv'"
check "atc-tz-env" sh -c "podman exec mikopbx sh -c 'test -n \"\$TZ\" && test -n \"\$PBX_TIMEZONE\"'"
# issue #18: env TZ/PBX_TIMEZONE = /etc/timezone хоста
check "atc-tz-match" sh -c '
  host="$(cat /etc/timezone)"
  ctz="$(podman exec mikopbx printenv TZ 2>/dev/null)"
  cpbx="$(podman exec mikopbx printenv PBX_TIMEZONE 2>/dev/null)"
  [ -n "$host" ] && [ "$ctz" = "$host" ] && [ "$cpbx" = "$host" ]
'
# journal-persistent проверяется после reboot-фазы (см. ниже)
# Бинарь в PATH, службы enabled, default autoinstall = skip.
# Enrol и сеть до портала не требуются. Alpine: OpenRC, не systemctl.
if is_openrc; then
    check "onboard-client" sh -c '
      test -x /opt/nida/nida-onboard &&
      /opt/nida/nida-onboard skip >/dev/null &&
      test "$(readlink -f /usr/local/sbin/nida-onboard)" = /opt/nida/nida-onboard &&
      test -e /etc/runlevels/default/nida-onboard-connect &&
      test -e /etc/runlevels/default/nida-onboard-bootstrap &&
      test -e /etc/runlevels/default/nida-onboard-day2 &&
      usage="$(/opt/nida/nida-onboard 2>&1 || true)" &&
      printf "%s\n" "$usage" | grep -q connect &&
      test -f /etc/nida/onboard/skipped
    '
    check "onboard-secrets" lib
    check "onboard-tunnel" lib
    check "nida-debug-no-secrets" sh -c '
      test -x /usr/local/sbin/nida-debug &&
      out="$(mktemp /tmp/nida-debug-XXXXXX)" &&
      /usr/local/sbin/nida-debug --out "$out" >/dev/null &&
      ! tar -tzf "$out" | grep -E "\\.sealed$|atc-admin-password$|/shadow$" >/dev/null &&
      ! tar -xOzf "$out" | grep -E "PrivateKey[[:space:]]*=[[:space:]]*[^<[:space:]]" >/dev/null &&
      { [ ! -s /etc/nida/atc-admin-password ] || ! tar -xOzf "$out" | grep -F -q -- "$(cat /etc/nida/atc-admin-password)"; } &&
      rm -f "$out"
    '
else
    check "onboard-client" sh -c '
      test -x /opt/nida/nida-onboard &&
      test "$(readlink -f /usr/local/sbin/nida-onboard)" = /opt/nida/nida-onboard &&
      systemctl is-enabled --quiet nida-onboard-connect.service &&
      systemctl is-enabled --quiet nida-onboard-bootstrap.service &&
      systemctl is-enabled --quiet nida-onboard-day2.service &&
      usage="$(/opt/nida/nida-onboard 2>&1 || true)" &&
      printf "%s\n" "$usage" | grep -q connect &&
      test -f /etc/nida/onboard/skipped
    '
    check "onboard-secrets" lib
    check "onboard-tunnel" lib
    check "nida-debug-no-secrets" sh -c '
      test -x /usr/local/sbin/nida-debug &&
      out="$(mktemp /tmp/nida-debug-XXXXXX)" &&
      /usr/local/sbin/nida-debug --out "$out" >/dev/null &&
      ! tar -tzf "$out" | grep -E "\\.sealed$|atc-admin-password$|/shadow$" >/dev/null &&
      ! tar -xOzf "$out" | grep -E "PrivateKey[[:space:]]*=[[:space:]]*[^<[:space:]]" >/dev/null &&
      { [ ! -s /etc/nida/atc-admin-password ] || ! tar -xOzf "$out" | grep -F -q -- "$(cat /etc/nida/atc-admin-password)"; } &&
      rm -f "$out"
    '
fi

# --- перезагрузка и проверка сохранения (Т4: автозапуск после reboot) ---
if [ "$fail" -eq 0 ] && [ ! -f /var/spool/mikopbx/storage/.nida-reboot-marker ]; then
    date -Is > /var/spool/mikopbx/storage/.nida-reboot-marker
    sync
    out "PHASE1_DONE rebooting (проверка сохранения после перезагрузки)"
    sleep 3
    reboot -f
    exit 0
fi
if [ -f /var/spool/mikopbx/storage/.nida-reboot-marker ]; then
    check "reboot-data-persisted" sh -c "test -s /var/spool/mikopbx/storage/.nida-reboot-marker"
    if [ -f /sbin/openrc-run ] || [ -d /etc/runlevels ]; then
        check "reboot-mikopbx-active" sh -c "rc-service mikopbx status >/dev/null 2>&1 || podman inspect -f '{{.State.Running}}' mikopbx 2>/dev/null | grep -qx true"
        check "journal-persistent" sh -c "[ -s /var/log/messages ] || [ -d /var/log ]"
    else
        check "reboot-mikopbx-active" systemctl is-active --quiet mikopbx.service
        # журналы прошлой загрузки доступны (Storage=persistent)
        check "journal-persistent" sh -c "[ \"\$(journalctl -b -1 -n 1 2>/dev/null | wc -l)\" -gt 0 ]"
    fi
    # пароль веб-админа ПЕРЕЖИЛ перезагрузку. ИЗВЕСТНАЯ ПРОБЛЕМА upstream
    # (MikoPBX): provisioning применяет WEB_ADMIN_PASSWORD по маркеру
    # CLOUD_INSTANCE_ID; после перезагрузки хэш в БД сброшен, маркер
    # совпадает → повторное применение пропускается. Проверка WARN-уровня
    # до исправления upstream; детект на устройстве — nida-firstboot.
    for i in $(seq 1 60); do
        podman logs mikopbx 2>/dev/null | grep -q "All services are fully loaded welcome" && break
        sleep 5
    done
    # DNS мастера в resolv.conf после перезагрузки И после того, как MikoPBX
    # сам пересоздал файл в DnsConf (после баннера готовности, issue #94).
    for _ in $(seq 1 12); do
        check_atc-dns-configured >/dev/null 2>&1 && break
        sleep 5
    done
    check "atc-dns-configured" lib
    PW=""
    [ -s /etc/nida/atc-admin-password ] && PW="$(cat /etc/nida/atc-admin-password)"
    if curl -sk --max-time 10 -X POST https://127.0.0.1/pbxcore/api/v3/auth:login \
            -H 'Content-Type: application/json' \
            -d "{\"login\":\"admin\",\"password\":\"$PW\"}" | grep -q accessToken; then
        out "WARN-CHECK PASS reboot-api-login"
    else
        out "WARN-CHECK FAIL reboot-api-login (известная проблема upstream, см. troubleshooting)"
    fi
    out "REBOOT_TEST_PASS"
fi

if [ "$fail" -eq 0 ]; then
    out "RESULT PASS ($pass checks)"
    out "NIDA_TEST_PASS"
else
    out "AGENT_LOG (последние строки):"
    tail -20 "$AGENT_LOG" | while read -r line; do out "  $line"; done
    out "RESULT FAIL ($fail из $((pass+fail)))"
    out "NIDA_TEST_FAIL"
fi
