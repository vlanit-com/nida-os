#!/usr/bin/env bash
# unit: поведение nida-doctor, снятое со старой реализации на Bash (#142).
# Эталоны: tests/fixtures/doctor/*.txt. Команды подменены, файлы лежат
# в песочнице NIDA_DOCTOR_ROOT.
# shellcheck disable=SC1090
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FIX="$ROOT/tests/fixtures/doctor"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-doctor.sh"
DOCTOR="$NIDA_DOCTOR_BIN"
ADAPTER="$ROOT/rootfs/lib-checks.sh"

R="$WORK/r"
export NIDA_DOCTOR_ROOT="$R" M="$WORK/mock"
mkdir -p "$WORK/tools" "$WORK/bin" "$M"
# Изолированный PATH: команды хоста в проверки не попадают.
for c in bash sh cat sed env mkdir rm python3; do
    ln -s "$(command -v "$c")" "$WORK/tools/$c"
done

# Заглушка: $M/<cmd> — правила «шаблон аргументов|код|вывод» (\n в выводе).
cat > "$WORK/stub" <<'EOF'
#!/bin/sh
name=${0##*/}
[ -f "$M/$name" ] || exit 0
while IFS='|' read -r pat rc out; do
    # shellcheck disable=SC2254
    case "$*" in
        $pat) [ -z "$out" ] || printf '%b\n' "$out"; exit "$rc" ;;
    esac
done < "$M/$name"
exit 0
EOF
chmod +x "$WORK/stub"
CMDS="hostname systemctl timedatectl tpm2_getcap unattended-upgrades findmnt lvs btrfs df lsblk smartctl ip getent wg nft ss sshd fail2ban-client podman id runuser curl journalctl apt logger"
for c in $CMDS; do cp "$WORK/stub" "$WORK/bin/$c"; done
mock() { local c=$1; shift; printf '%s\n' "$@" > "$M/$c"; }
put() { mkdir -p "$(dirname "$R$1")"; printf '%b' "$2" > "$R$1"; }

healthy() {
    rm -rf "${R:?}" "${M:?}"/*
    for c in $CMDS; do [ -e "$WORK/bin/$c" ] || cp "$WORK/stub" "$WORK/bin/$c"; done
    put /etc/os-release 'ID=debian\nPRETTY_NAME="Nida OS 9.9"\n'
    put /etc/timezone 'Asia/Dubai\n'
    put /etc/apt/sources.list '# see sources.list.d\n'
    put /etc/apt/sources.list.d/debian.sources 'Suites: trixie-security\n'
    put /etc/fstab 'UUID=abc / btrfs subvol=@ 0 0\n'
    put /etc/nida/tpm.json '{"present": true, "version": "2", "usable": true}\n'
    put /boot/efi/EFI/BOOT/BOOTX64.EFI x
    mkdir -p "$R/sys/firmware/efi" "$R/run"
    put /etc/ssh/ssh_host_ed25519_key x
    put /etc/ssh/sshd_config.d/nida.conf 'PermitRootLogin no\n'
    put /usr/bin/login x; chmod +x "$R/usr/bin/login"
    put /etc/nida/atc-admin-password 'S3cret-pass\n'; chmod 600 "$R/etc/nida/atc-admin-password"
    put /etc/containers/systemd/mikopbx.container '[Container]\nImage=localhost/nida/mikopbx:1\nStopTimeout=30\nPidsLimit=512\n'
    put /etc/nida/mikopbx-image-pin 'localhost/nida/mikopbx:1\n'
    put /etc/nida/mikopbx-container.conf 'DNS=1.1.1.1,9.9.9.9\n'
    put /var/spool/mikopbx/cf/db/mikopbx.db x
    chmod 700 "$R/var/spool/mikopbx" "$R/var/spool/mikopbx/cf"; chmod 600 "$R/var/spool/mikopbx/cf/db/mikopbx.db"
    put /var/log/nida-update.log 'start\nOK: обновление АТС завершено\n'
    put /etc/nida/onboard/state.json '{"phase":"ready"}\n'
    put /etc/nida/onboard/box_token.sealed x
    put /etc/nida/onboard/wg_private.sealed x
    mkdir -p "$R/opt/nida"
    cp "$WORK/stub" "$R/opt/nida/nida-snapshot"; cp "$WORK/stub" "$R/opt/nida/nida-onboard"
    mkdir -p "$WORK/usb/sub"; touch "$WORK/usb/sub/nida-update-1.tar" "$WORK/usb/sub/nida-update-1.tar.asc"

    mock hostname '*|0|nida-pbx-001'
    mock timedatectl '*|0|yes'
    mock findmnt '*SOURCE*|0|/dev/mapper/vg0-root[/@]' '*FSTYPE*|0|btrfs' '*|0|/ /dev/mapper/vg0-root btrfs rw'
    mock lvs '*lv_name*|0|  data  \n  root  ' '*lv_layout*|0|  raid1,raid\n  raid1,raid' '*lv_health_status*|0|  \n  -'
    mock nida-snapshot '*|0|pre-update-1'
    mock nida-onboard '*|2|usage: nida-onboard connect'
    mock df '*|0|Use%\n 42%'
    mock lsblk '*NAME,TRAN|0|sda sata\nsdb usb' "*MOUNTPOINT /dev/sdb|0|$WORK/usb" '*|0|/dev/sda disk sata\n/dev/sdb disk usb\n/dev/sr0 rom sata'
    mock smartctl '*sdb|8|'
    mock ip '*route*|0|default via 192.0.2.1 dev eth0' '*|0|2: eth0    inet 192.0.2.10/24 brd 192.0.2.255 scope global eth0'
    mock wg '*|0|KEY=\t4102444800'
    mock nft '*chain*|0|    oifname "lo" meta skuid != 0 tcp dport { 80, 443 } drop' '*|0|type filter hook input priority filter; policy drop;'
    mock ss '*|0|LISTEN 0 128 0.0.0.0:443 0.0.0.0:*'
    mock sshd '*|0|permitrootlogin no'
    mock podman 'images*|0|localhost/nida/mikopbx' '*StopTimeout*|0|30' '*PidsLimit*|0|512' '*resolv.conf*|0|nameserver 1.1.1.1\nnameserver 9.9.9.9'
    mock runuser '*|1|'
    mock curl '*auth:login*|0|{"accessToken":"t"}' '*https://192.0.2.10/*|0|200' '*|7|000'
    mock journalctl '*--list-boots*|0|IDX BOOT ID\n -1 aaa\n  0 bbb' '*|0|Jan 01 boot ok'
    mock apt '*|0|Listing...'
}

run() { PATH="$WORK/bin:$WORK/tools" "$DOCTOR" "$@" 2>&1; echo "rc=$?"; }
# Компактный вид JSON: id=status.
brief() {
    local out rc
    out="$(PATH="$WORK/bin:$WORK/tools" "$DOCTOR" --json 2>/dev/null)"; rc=$?
    python3 -c '
import json,sys
d=json.loads(sys.argv[1])
print("result="+d["result"], "rc="+sys.argv[2])
print(" ".join(c["check"]+"="+c["status"] for c in d["checks"] if c["status"]!="OK") or "all OK")' "$out" "$rc"
}
# Канонический JSON, чтобы не зависеть от экранирования.
canon() {
    python3 -c '
import json,sys
d=json.loads(sys.stdin.read())
print(json.dumps(d,ensure_ascii=False).replace("}, {","},\n{"))'
}
json() { PATH="$WORK/bin:$WORK/tools" "$DOCTOR" --json | canon; echo "rc=${PIPESTATUS[0]}"; }

unset NIDA_DOCTOR_LANG_FILE NIDA_TPM_JSON NIDA_ONBOARD_DIR NIDA_ONBOARD_BIN NIDA_REBOOT_FLAG NIDA_MIKOPBX_CONTAINER_CONF VG_NAME LC_ALL
export LANG=C.UTF-8 NIDA_DOCTOR_LANG=ru

s_healthy() {
    healthy
    run --fix-hints; json
    NIDA_DOCTOR_LANG=en run --fix-hints; NIDA_DOCTOR_LANG=en json
    run --quiet; run --quiet --json | sed -n 1,4p
}

s_cli() {
    healthy
    run --bogus
    NIDA_DOCTOR_GUI="$WORK/none" run --gui
    printf '#!/bin/sh\necho gui-started $#\nexit 5\n' > "$WORK/gui"; chmod +x "$WORK/gui"
    NIDA_DOCTOR_GUI="$WORK/gui" run --gui --bogus
    run --bogus --help
    "$DOCTOR" --help >/dev/null; echo "help rc=$?"
    # выбор языка
    unset NIDA_DOCTOR_LANG
    for l in ru ru_RU.UTF-8 en_US.UTF-8 C; do echo "LANG=$l"; LANG=$l run | tail -2; done
    LC_ALL=C LANG=ru_RU.UTF-8 run | tail -2
    put /etc/nida/lang ' ru \n'; run | tail -2
    NIDA_DOCTOR_LANG=en run | tail -2
    put /etc/nida/lang 'de\n'; LANG=ru run | tail -2
    export NIDA_DOCTOR_LANG=ru
}

s_raid() {
    healthy
    mock lvs '*lv_name*|0|  data\n  root' '*lv_layout*|0|  raid1,raid' '*lv_health_status*|0|  partial\n  partial'
    run --fix-hints; json
    NIDA_DOCTOR_LANG=en run --fix-hints; NIDA_DOCTOR_LANG=en json
    run --quiet
    mock lvs '*lv_name*|0|  data\n  root' '*lv_layout*|0|  linear'
    echo "## linear"; brief
    mock lvs '*|5|'
    mock findmnt '*SOURCE*|0|/dev/sda2' '*|0|btrfs'
    echo "## legacy"; brief
    mock findmnt '*|0|/dev/sda2 ext4'
    echo "## ext4"; brief
}

s_tpm() {
    healthy
    mock tpm2_getcap '*|1|'
    run --fix-hints; NIDA_DOCTOR_LANG=en json
    for j in '{"present":true,"version":"2","usable":false}' '{"present":true,"version":2,"usable":false}' \
             '{"present":true,"version":"1","usable":false}' '{"present":false,"version":null,"usable":false}' \
             '{}' '[]' 'not json' ''; do
        printf '%s' "$j" > "$R/etc/nida/tpm.json"; echo "## $j"; brief
    done
    rm "$R/etc/nida/tpm.json"; echo "## no file"; brief
    rm "$WORK/bin/tpm2_getcap"; put /etc/nida/tpm.json '{"usable":true}'; echo "## no tool"; brief
}

s_service() {
    healthy
    mock systemctl 'is-active*mikopbx*|3|' 'is-enabled*ssh.service|1|' 'is-enabled*wg-quick*|4|' 'is-active*nftables|3|'
    mock timedatectl '*|0|no'
    mock apt '*|0|Listing...\nlibx/stable-security 1.0 amd64 [upgradable from: 0.9]'
    put /run/reboot-required x
    mock ss '*5060*|0|' '*|0|LISTEN'
    mock curl '*auth:login*|0|{"result":false}' '*|0|502'
    mock journalctl '*--list-boots*|0|  0 bbb' '*|0|leak S3cret-pass here'
    put /var/log/nida-update.log 'nida-update: ОШИБКА: сбой\n'
    run --fix-hints; json
    NIDA_DOCTOR_LANG=en run --fix-hints; NIDA_DOCTOR_LANG=en json
    run --quiet
}

s_missing() {
    healthy
    for c in timedatectl btrfs smartctl wg unattended-upgrades fail2ban-client sshd runuser journalctl; do rm "$WORK/bin/$c"; done
    put /var/log/messages 'boot ok\n'
    run --fix-hints; NIDA_DOCTOR_LANG=en json
    for c in $CMDS; do rm -f "$WORK/bin/$c"; done
    echo "## no tools"; brief
    rm -rf "${R:?}"; mkdir "$R"
    echo "## empty root"; run --fix-hints; json
}

s_perm() {
    healthy
    mock lvs '*|5|'; mock btrfs '*|1|'; mock nft '*|1|'; mock sshd '*|255|'
    mock unattended-upgrades '*|1|'; mock podman '*|125|'; mock smartctl '*|2|'
    mock tpm2_getcap '*|1|'; mock nida-snapshot '*|1|'; mock journalctl '*|1|'; mock runuser '*|1|'
    mock systemctl '*|4|'
    mock findmnt '*SOURCE*|0|/dev/sda2' '*|0|btrfs'
    run --fix-hints; NIDA_DOCTOR_LANG=en json
}

s_edges() {
    healthy
    edge() { echo "## $1"; brief; }
    mock df '*|0|Use%\n 95%'; mock smartctl '*|8|'; mock btrfs '*|64|'
    mock getent '*|2|'; mock wg '*|0|KEY=\t1000'; mock nft '*|0|ip saddr 10.0.2.0/24 accept'
    mock ss '*|0|'; mock sshd '*|0|permitrootlogin yes'; rm "$R/etc/ssh/sshd_config.d/nida.conf"
    mock podman '*StopTimeout*|0|10' '*PidsLimit*|125|' '*resolv.conf*|125|'
    chmod 644 "$R/etc/nida/atc-admin-password" "$R/var/spool/mikopbx/cf/db/mikopbx.db"
    put /etc/containers/systemd/mikopbx.container 'Environment=WEB_ADMIN_PASSWORD=x\nImage=other\n'
    put /etc/nida/mikopbx-container.conf 'DNS=1.1.1.1\nSTOP_TIMEOUT=30\nPIDS_LIMIT=512\n'
    put /var/log/nida-update.log 'ПРЕДУПРЕЖДЕНИЕ: MikoPBX не стал готов\n'
    put /etc/nida/onboard/question.json '{"secret":1}'
    rm -r "$R/boot/efi/EFI/BOOT" "$R/etc/ssh/ssh_host_ed25519_key" "$R/usr/bin/login" "$R/etc/apt/sources.list.d/debian.sources"
    mock timedatectl '*|0|no'; mock systemctl '*timesyncd*|3|'; mock nida-onboard '*|0|nothing'
    edge broken
    healthy
    mock df '*|1|'; mock smartctl '*|2|'; mock ip '*route*|0|' '*wg*|1|' '*|0|2: eth0 inet 192.0.2.10/24'
    mock nft '*chain*|0|oifname lo  meta skuid != 0\ttcp dport {80,443} drop' '*|0|policy drop'
    mock journalctl '*--list-boots*|0|-1 a\n 0 b' '*-1*|1|' '*|0|x'
    put /etc/containers/systemd/mikopbx.container '[Container]\n'
    put /etc/nida/mikopbx-container.conf 'DNS= , \n'
    put /var/log/nida-update.log 'gpg-ПОДПИСЬ пакета неверна\n'
    rm -r "$R/sys/firmware/efi" "$WORK/usb/sub/nida-update-1.tar.asc" "$R/etc/nida/onboard/state.json"
    put /etc/nida/onboard/wanted x
    : > "$R/etc/nida/atc-admin-password"
    mock timedatectl '*|1|'; mock runuser '*|0|'
    edge mixed
    healthy
    rm -r "$R/var/spool/mikopbx/cf" "$R/etc/containers/systemd/mikopbx.container" "$R/etc/nida/onboard/state.json"
    put /etc/nida/onboard/skipped x
    put /etc/nida/mikopbx.env 'WEB_ADMIN_PASSWORD=x\n'
    put /etc/nida/mikopbx-container.conf 'DNS=dns.example\n'
    put /var/log/nida-update.log 'just a line\n'
    mock wg '*|0|'; mock ip '*|1|'; mock curl '*https://127.0.0.1/*|0|302'
    edge absent
    healthy
    echo "## adapter"
    ( PATH="$WORK/bin:$WORK/tools"; . "$ADAPTER"
      printf '%s\n' "${CHECK_GROUPS[@]}"
      ota_list_usb_packages | sed "s#$WORK#<work>#"; echo "rc=${PIPESTATUS[0]}"
      check_hostname; echo "rc=$?"
      desc_hostname; hint_hostname )
    mock lsblk '*|0|sata'
    ( PATH="$WORK/bin:$WORK/tools"; . "$ADAPTER"; ota_list_usb_packages; echo "rc=$?" )
}

SCENARIOS="healthy cli raid tpm service missing perm edges"
for s in $SCENARIOS; do
    "s_$s" > "$WORK/$s.out" 2>&1
    sed -i "s#$WORK#<work>#g" "$WORK/$s.out"
    if diff -u "$FIX/$s.txt" "$WORK/$s.out" > "$WORK/diff"; then ok "паритет: $s"
    else bad "паритет: $s"; head -60 "$WORK/diff"; fi
done

in_box() { PATH="$WORK/bin:$WORK/tools" "$@"; }
one() { local rc=0; in_box "$DOCTOR" lib check "$1" || rc=$?; echo "$rc"; }

# OTA на разделе USB-диска: у раздела TRAN пуст, пакет на SATA не учитывается.
healthy
mkdir -p "$WORK/sata"; touch "$WORK/sata/nida-update-2.tar" "$WORK/sata/nida-update-2.tar.asc"
mock lsblk "*TRAN,MOUNTPOINT|0|sata\n     $WORK/sata\nusb\n     $WORK/usb" \
    '*NAME,TRAN|0|sda sata\nsdb usb\nsr0 ' \
    "*MOUNTPOINT /dev/sda|0|\n$WORK/sata" "*MOUNTPOINT /dev/sdb|0|\n$WORK/usb   " '*|0|'
pkgs="$(in_box "$DOCTOR" lib ota-packages)"
[ "$pkgs" = "$WORK/usb/sub/nida-update-1.tar" ] && [ "$(one ota-package-present)" = 0 ] \
    && ok "OTA-пакет на разделе USB-диска" || bad "OTA на разделе: '$pkgs'"

# Пароль АТС идёт в stdin curl, в аргументах его нет.
healthy
cat > "$WORK/bin/curl" <<EOF
#!/bin/sh
echo "\$*" > "$WORK/curl.args"
cat > "$WORK/curl.stdin"
echo '{"accessToken":"t"}'
EOF
code="$(one mikopbx-api-login)"
[ "$code" = 0 ] && ! grep -q S3cret-pass "$WORK/curl.args" && grep -q -- '-d @-' "$WORK/curl.args" \
    && [ "$(cat "$WORK/curl.stdin")" = '{"login":"admin","password":"S3cret-pass"}' ] \
    && ok "пароль АТС передаётся через stdin" || bad "пароль в аргументах curl: $(cat "$WORK/curl.args")"
cp "$WORK/stub" "$WORK/bin/curl"

# Выпавший диск зеркала: стабильный WARN.
healthy
mock lvs '*lv_name*|0|  data\n  root' '*lv_layout*|0|  raid1,raid' '*lv_health_status*|0|  partial'
codes="$(for _ in 1 2 3 4 5 6 7 8 9 10; do one lvm-mirror-health; done | sort -u)"
[ "$codes" = 3 ] && ok "выпавший диск: стабильный WARN" || bad "зеркало: $codes"

# Потребители: nida-doctor-scheduled и GUI.
out="$(in_box env NIDA_DOCTOR_STATE_DIR="$WORK/state" "$ROOT/rust/bin/nida-doctor-scheduled")"
[[ "$out" == *"WARN lvm-mirror-health: LVM-зеркало деградировано"* ]] \
    && grep -q '"status": "WARN"' "$WORK/state/doctor-last.json" \
    && ok "nida-doctor-scheduled принимает JSON" || bad "scheduled: $out"
html="$(in_box env PYTHONDONTWRITEBYTECODE=1 NIDA_DOCTOR_CMD="$DOCTOR --json" python3 -c '
import sys
sys.path.insert(0, sys.argv[1])
import server
data, err = server._run_doctor()
assert data and not err, err
print(server.page_overview(data, problems_only=True).decode())' "$ROOT/doctor/gui" 2>&1)"
[[ "$html" == *"lvm-mirror-health"* ]] && ok "GUI doctor читает JSON" || bad "GUI: $html"

# Каждая проверка агента есть в адаптере.
missing=""
for id in $(sed -n 's/.*check "\([a-z0-9-]*\)" lib.*/\1/p' "$ROOT/rootfs/nida-test-agent.sh"); do
    [ "$id" = openrc-mikopbx ] && continue
    ( . "$ADAPTER" && declare -F "check_$id" >/dev/null ) || missing="$missing $id"
done
[ -z "$missing" ] && ok "проверки тест-агента есть в адаптере" || bad "нет проверок:$missing"
( NIDA_DOCTOR_BIN="$WORK/none" . "$ADAPTER" ) 2>/dev/null && bad "адаптер без бинаря" || ok "адаптер без бинаря возвращает ошибку"

# Нечитаемые файлы (под root права не ограничивают).
if [ "$(id -u)" != 0 ]; then
    healthy
    chmod 000 "$R/etc/fstab" "$R/etc/nida/tpm.json" "$R/etc/nida/atc-admin-password" "$R/var/spool/mikopbx/cf"
    codes="$(one fstab-uuid) $(one tpm-status) $(one atc-password-nonempty) $(one mikopbx-api-login) $(one mikopbx-cf-nonempty) $(one atc-db-not-public)"
    chmod 700 "$R/var/spool/mikopbx/cf"
    [ "$codes" = "2 3 1 2 1 2" ] && ok "нечитаемые файлы" || bad "нечитаемые файлы: $codes"
fi

# Прогон ничего не меняет и не вызывает apt-get.
healthy
printf '#!/bin/sh\ntouch "%s/apt-get-called"\n' "$WORK" > "$WORK/bin/apt-get"; chmod +x "$WORK/bin/apt-get"
snap() { find "$R" -printf '%p %m %s %T@\n' | sort; find "$R" -type f -exec md5sum {} + | sort; }
before="$(snap)"
in_box "$DOCTOR" --quiet
[ "$before" = "$(snap)" ] && [ ! -e "$WORK/apt-get-called" ] \
    && ok "система не изменена" || bad "nida-doctor изменил систему"

# Поставка.
grep -q 'rust/bin/nida-doctor' "$ROOT/scripts/10-golden-rootfs.sh" \
    && grep -q 'rust/bin/nida-doctor' "$ROOT/scripts/build.sh" \
    && ! grep -q 'rootfs/nida-doctor"' "$ROOT/scripts/10-golden-rootfs.sh" \
    && grep -q 'check "nida-doctor-rust"' "$ROOT/rootfs/nida-test-agent.sh" \
    && ok "сборка, golden и тест-агент подключены" || bad "поставка nida-doctor"
for f in nida-doctor lib-checks.sh lib-checks-en.sh; do
    [ -f "$ROOT/rootfs/alpine/$f" ] && grep -q "rootfs/alpine/$f\"" "$ROOT/scripts/alpine/10-golden-rootfs.sh" \
        || bad "Alpine: нет $f"
done
exit "$fail"
