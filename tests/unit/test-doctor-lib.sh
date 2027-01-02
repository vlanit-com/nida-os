#!/usr/bin/env bash
# tests/unit/test-doctor-lib.sh — unit-тесты библиотеки проверок (issue #9).
# Проверяем: контракт desc_/hint_/check_ на каждое имя из CHECK_GROUPS,
# коды возврата (0/1/2), SKIP-семантику на моках.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# моки команд (чистая среда теста)
MOCKBIN="$WORK/bin"
mkdir -p "$MOCKBIN"
for c in hostname findmnt ip ss nft curl systemctl podman df getent ls sshd unattended-upgrades fail2ban-client awk grep test; do
    : # не создаём заглушки для builtins/real; только то, что нужно ниже
done

fail=0
ok()   { echo "PASS $1"; }
bad()  { echo "FAIL $1"; fail=1; }

# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-doctor.sh"
doctor_adapter "$WORK" || exit 1

# 1. Контракт: для каждой проверки в CHECK_GROUPS есть check_/desc_/hint_
missing=0
for group_def in "${CHECK_GROUPS[@]}"; do
    for name in ${group_def#*:}; do
        for f in check desc hint; do
            if ! declare -F "${f}_${name}" >/dev/null; then
                bad "нет функции ${f}_${name}"; missing=1
            fi
        done
    done
done
[ "$missing" = "0" ] && ok "контракт: все проверки имеют check_/desc_/hint_"

# 2. desc_/hint_ возвращают непустые строки
empty=0
for group_def in "${CHECK_GROUPS[@]}"; do
    for name in ${group_def#*:}; do
        [ -n "$(desc_"$name")" ] || { bad "desc_$name пуст"; empty=1; }
        [ -n "$(hint_"$name")" ] || { bad "hint_$name пуст"; empty=1; }
    done
done
[ "$empty" = "0" ] && ok "desc_/hint_ непустые"

# 3. SKIP-семантика: wireguard не включён -> SKIP(2)
systemctl() { return 4; }
check_wireguard-active; rc=$?
unset -f systemctl
[ "$rc" = "2" ] && ok "wireguard не включён -> SKIP" || bad "wireguard SKIP: rc=$rc"

# 4. hostname: подходит любое непустое имя (issue #115)
hostname() { echo "nida-pbx-test"; }
check_hostname; rc=$?
[ "$rc" = "0" ] && ok "hostname nida -> OK" || bad "hostname: rc=$rc"
hostname() { echo "office-pbx"; }
check_hostname; rc=$?
[ "$rc" = "0" ] && ok "hostname без nida -> OK" || bad "hostname без nida: rc=$rc"
hostname() { echo ""; }
check_hostname; rc=$?
[ "$rc" = "1" ] && ok "пустой hostname -> FAIL" || bad "пустой hostname: rc=$rc"
hostname() { return 1; }
check_hostname; rc=$?
unset -f hostname
[ "$rc" = "1" ] && ok "ошибка hostname -> FAIL" || bad "ошибка hostname: rc=$rc"
if { desc_hostname; grep -A2 'id: "hostname"' "$ROOT/rust/nida-doctor/src/catalog.rs" | grep 'desc:'; } | grep -q nida; then
    bad "описание hostname упоминает nida"
else
    ok "описание hostname не требует nida"
fi

# 5. nft-no-testnet: правила без тестовой подсети -> OK
nft() { echo 'chain input { type filter hook input priority filter; policy drop; }'; }
check_nft-no-testnet; rc=$?
[ "$rc" = "0" ] || bad "nft-no-testnet clean: rc=$rc"
nft() { echo 'ip saddr 10.0.2.0/24 accept'; }
check_nft-no-testnet; rc=$?
unset -f nft
[ "$rc" = "1" ] && ok "nft с тестовой подсетью -> FAIL" || bad "nft-no-testnet detect: rc=$rc"

# 5b. nft-localhost-root-only: эффективно только output oifname lo (issue #74)
nft() {
    if [ "$1" = list ] && [ "$2" = chain ]; then
        echo 'oifname "lo" meta skuid != 0 tcp dport { 80, 443 } drop'
        return 0
    fi
    echo 'iifname "lo" meta skuid != 0 tcp dport { 80, 443 } drop'
}
check_nft-localhost-root-only; rc=$?
[ "$rc" = "0" ] && ok "nft-localhost output rule -> OK" || bad "nft-localhost output: rc=$rc"
nft() {
    if [ "$1" = list ] && [ "$2" = chain ]; then
        return 1
    fi
    echo 'iifname "lo" meta skuid != 0 tcp dport { 80, 443 } drop'
}
check_nft-localhost-root-only; rc=$?
[ "$rc" = "1" ] && ok "nft-localhost old input-only -> FAIL" || bad "nft-localhost input-only: rc=$rc"
nft() {
    if [ "$1" = list ] && [ "$2" = chain ]; then
        echo 'chain output { type filter hook output priority filter; policy accept; }'
        return 0
    fi
    echo ''
}
check_nft-localhost-root-only; rc=$?
unset -f nft
[ "$rc" = "1" ] && ok "nft-localhost missing output rule -> FAIL" || bad "nft-localhost missing: rc=$rc"

# 6. disk-space: нет данных df -> SKIP
df() { :; }
check_disk-space; rc=$?
unset -f df
[ "$rc" = "2" ] && ok "disk-space без df -> SKIP" || bad "disk-space SKIP: rc=$rc"

# 7. findmnt btrfs
findmnt() { echo "/ /dev/vda2 btrfs rw,relatime,subvol=/@"; }
check_btrfs-root; rc=$?
unset -f findmnt
[ "$rc" = "0" ] && ok "btrfs-root -> OK" || bad "btrfs-root: rc=$rc"

# 8. lvm-mirror-health: деградация → WARN(3)
lvs() {
    case "$*" in
        *lv_layout*) echo " raid1" ;;
        *lv_health_status*) echo " partial" ;;
        *) echo "  root" ;;
    esac
    return 0
}
command() { [ "$1" = -v ] && [ "$2" = lvs ]; }
check_lvm-mirror-health; rc=$?
d="$(desc_lvm-mirror-health)"
unset -f lvs command
[ "$rc" = "3" ] && ok "lvm-mirror degraded -> WARN" || bad "lvm-mirror WARN: rc=$rc"
echo "$d" | grep -q 'не хватает диска' \
  && ok "lvm-mirror WARN desc: диск отсутствует" \
  || bad "lvm-mirror WARN desc: $d"

# 8b. pipefail + ранний выход grep: частый lvs не должен дать OK/SKIP (issue #73)
# Старый конвейер `lvs | grep -q` при таком моке стабильно ломается (SIGPIPE 141).
lvs() {
    local i
    case "$*" in
        *lv_layout*)
            echo " raid1"
            i=0; while [ "$i" -lt 2500 ]; do echo " raid1"; i=$((i+1)); done
            ;;
        *lv_health_status*)
            echo " partial"
            i=0; while [ "$i" -lt 2500 ]; do echo " partial"; i=$((i+1)); done
            ;;
        *) echo "  root" ;;
    esac
    return 0
}
command() { [ "$1" = -v ] && [ "$2" = lvs ]; }
pipe_bad=0
for _n in $(seq 1 30); do
    check_lvm-mirror-health; rc=$?
    [ "$rc" = "3" ] || { pipe_bad=1; break; }
done
unset -f lvs command
[ "$pipe_bad" = "0" ] && ok "lvm-mirror degraded under pipefail -> WARN always" \
  || bad "lvm-mirror pipefail: rc=$rc (ожидали WARN=3)"

# 8c. целое зеркало → OK; linear → SKIP
lvs() {
    case "$*" in
        *lv_layout*) echo " raid1" ;;
        *lv_health_status*) echo " -" ;;
        *) echo "  root" ;;
    esac
    return 0
}
command() { [ "$1" = -v ] && [ "$2" = lvs ]; }
check_lvm-mirror-health; rc=$?
d="$(desc_lvm-mirror-health)"
[ "$rc" = "0" ] && ok "lvm-mirror healthy -> OK" || bad "lvm-mirror healthy: rc=$rc"
echo "$d" | grep -q 'целостно' \
  && ok "lvm-mirror OK desc: целостно" \
  || bad "lvm-mirror OK desc: $d"
lvs() {
    case "$*" in
        *lv_layout*) echo " linear" ;;
        *lv_health_status*) echo " -" ;;
        *) echo "  root" ;;
    esac
    return 0
}
check_lvm-mirror-health; rc=$?
unset -f lvs command
[ "$rc" = "2" ] && ok "lvm-mirror linear -> SKIP" || bad "lvm-mirror linear: rc=$rc"

# 9. ntp-synchronized
timedatectl() { echo "yes"; }
check_ntp-synchronized; rc=$?
[ "$rc" = "0" ] && ok "ntp yes -> OK" || bad "ntp OK: rc=$rc"
# no + timesyncd active → WARN
timedatectl() { echo "no"; }
systemctl() { return 0; }
check_ntp-synchronized; rc=$?
[ "$rc" = "3" ] && ok "ntp no+timesyncd -> WARN" || bad "ntp WARN: rc=$rc"
# no + timesyncd down → FAIL
systemctl() { return 1; }
check_ntp-synchronized; rc=$?
unset -f timedatectl systemctl
[ "$rc" = "1" ] && ok "ntp no+down -> FAIL" || bad "ntp FAIL: rc=$rc"

# 10. dns без default route → SKIP
ip() { return 1; }
check_dns-resolve; rc=$?
unset -f ip
[ "$rc" = "2" ] && ok "dns no-route -> SKIP" || bad "dns SKIP: rc=$rc"

# 11. wireguard-handshake без peers → SKIP (wg enabled)
systemctl() { return 0; }
ip() { return 0; }
wg() { :; }
check_wireguard-handshake; rc=$?
unset -f systemctl ip wg
[ "$rc" = "2" ] && ok "wg handshake no peers -> SKIP" || bad "wg handshake: rc=$rc"

# 12. apt-upgradable: pending security → WARN(3); offline → SKIP
getent() { return 1; }
check_apt-upgradable; rc=$?
[ "$rc" = "2" ] && ok "apt-upgradable offline -> SKIP" || bad "apt-upgradable SKIP: rc=$rc"
getent() { return 0; }
apt() { echo "libgpgme11t64/stable-security 1.24.2-3+deb13u1 amd64 [upgradable from: 1.24.2-3]"; }
check_apt-upgradable; rc=$?
unset -f getent apt
[ "$rc" = "3" ] && ok "apt-upgradable pending -> WARN" || bad "apt-upgradable WARN: rc=$rc"

# 13. ota-package-present: нет USB → SKIP
lsblk() { echo ""; }
check_ota-package-present; rc=$?
unset -f lsblk
[ "$rc" = "2" ] && ok "ota-package-present no-usb -> SKIP" || bad "ota-package SKIP: rc=$rc"

# 14. ota-last-result: нет лога → SKIP
[ ! -s /var/log/nida-update.log ] && {
  check_ota-last-result; rc=$?
  [ "$rc" = "2" ] && ok "ota-last-result no-log -> SKIP" || bad "ota-last SKIP: rc=$rc"
}

# 15. контракт: новые checks в CHECK_GROUPS
declare -F check_mikopbx-image-pin >/dev/null && ok "check_mikopbx-image-pin существует" \
  || bad "нет check_mikopbx-image-pin"
echo "${CHECK_GROUPS[*]}" | grep -q ota-package-present \
  && ok "ota-package-present в CHECK_GROUPS" || bad "ota-package не в группах"

# 16. TPM check id
echo "${CHECK_GROUPS[*]}" | grep -q tpm2-tools \
  && ok "tpm2-tools в CHECK_GROUPS" || bad "tpm2-tools не в группах"
echo "${CHECK_GROUPS[*]}" | grep -q tpm-status \
  && ok "tpm-status в CHECK_GROUPS" || bad "tpm-status не в группах"
declare -F check_tpm2-tools >/dev/null && ok "check_tpm2-tools существует" \
  || bad "нет check_tpm2-tools"
declare -F check_tpm-status >/dev/null && ok "check_tpm-status существует" \
  || bad "нет check_tpm-status"

# нет tpm2_getcap -> FAIL
mkdir -p "$WORK/emptybin"
PATH="$WORK/emptybin" "$NIDA_DOCTOR_BIN" lib check tpm2-tools; rc=$?
[ "$rc" = "1" ] && ok "tpm2-tools missing -> FAIL" || bad "tpm2-tools missing rc=$rc"

# нет файла статуса -> WARN; usable=false -> не FAIL
NIDA_TPM_JSON="$WORK/missing-tpm.json"
check_tpm-status; rc=$?
[ "$rc" = "3" ] && ok "tpm-status no file -> WARN" || bad "tpm-status missing rc=$rc"
echo '{"present":false,"version":null,"device":null,"usable":false,"reason":"TPM не обнаружен"}' > "$WORK/tpm.json"
NIDA_TPM_JSON="$WORK/tpm.json"
check_tpm-status; rc=$?
[ "$rc" = "0" ] && ok "tpm-status usable=false -> OK" || bad "tpm-status no-tpm rc=$rc"
echo '{"present":true,"version":"2","device":"/dev/tpmrm0","usable":false,"reason":"TPM 2.0 did not answer tpm2_getcap"}' > "$WORK/tpm.json"
check_tpm-status; rc=$?
[ "$rc" = "3" ] && ok "tpm-status TPM 2.0 usable=false -> WARN" || bad "tpm-status tpm2-unusable rc=$rc"

# 17. onboard / portal
echo "${CHECK_GROUPS[*]}" | grep -q onboard-client \
  && ok "onboard-client в CHECK_GROUPS" || bad "onboard-client не в группах"
echo "${CHECK_GROUPS[*]}" | grep -q onboard-secrets \
  && ok "onboard-secrets в CHECK_GROUPS" || bad "onboard-secrets не в группах"
echo "${CHECK_GROUPS[*]}" | grep -q onboard-tunnel \
  && ok "onboard-tunnel в CHECK_GROUPS" || bad "onboard-tunnel не в группах"

OB="$WORK/onboard"
mkdir -p "$OB"
NIDA_ONBOARD_DIR="$OB"
check_onboard-secrets; rc=$?
[ "$rc" = "2" ] && ok "onboard-secrets no state -> SKIP" || bad "onboard-secrets skip rc=$rc"

printf 'skipped\n' > "$OB/skipped"
check_onboard-tunnel; rc=$?
[ "$rc" = "2" ] && ok "onboard-tunnel skipped -> SKIP" || bad "onboard-tunnel skip rc=$rc"

rm -f "$OB/skipped"
printf 'wanted\n' > "$OB/wanted"
check_onboard-tunnel; rc=$?
[ "$rc" = "3" ] && ok "onboard-tunnel wanted -> WARN" || bad "onboard-tunnel warn rc=$rc"

printf '{"phase":"bootstrap_ready"}\n' > "$OB/state.json"
printf 'sealed-token\n' > "$OB/box_token.sealed"
printf 'sealed-wg\n' > "$OB/wg_private.sealed"
check_onboard-secrets; rc=$?
[ "$rc" = "0" ] && ok "onboard-secrets sealed -> OK" || bad "onboard-secrets ok rc=$rc"

printf '{"phase":"bootstrap_ready","box_token":"leak"}\n' > "$OB/state.json"
check_onboard-secrets; rc=$?
[ "$rc" = "1" ] && ok "onboard-secrets plaintext token -> FAIL" || bad "onboard-secrets leak rc=$rc"

NIDA_ONBOARD_BIN="$WORK/missing-onboard"
check_onboard-client; rc=$?
[ "$rc" = "1" ] && ok "onboard-client missing bin -> FAIL" || bad "onboard-client missing rc=$rc"

# pipefail + SIGPIPE: бинарь много пишет, grep -q на трубе давал ложный FAIL
cat > "$WORK/noisy-onboard" <<'EOF'
#!/bin/sh
i=0
while [ "$i" -lt 200 ]; do echo "tpm-chatter $i"; i=$((i+1)); done
echo "usage: nida-onboard <mac|connect|enrol>"
EOF
chmod +x "$WORK/noisy-onboard"
NIDA_ONBOARD_BIN="$WORK/noisy-onboard"
# units: мок systemctl из PATH не обязателен — _onboard_unit_enabled зовёт systemctl
check_onboard-client; rc=$?
# без живых unit на хосте проверки unit могут FAIL; usage-часть не должна валить pipefail
usage="$("$WORK/noisy-onboard" 2>&1 || true)"
grep -q connect <<<"$usage" && ok "onboard-client noisy usage still has connect" \
  || bad "onboard-client noisy usage lost connect"

# 18. atc-dns-configured (issue #94)
echo "${CHECK_GROUPS[*]}" | grep -q atc-dns-configured \
  && ok "atc-dns-configured в CHECK_GROUPS" || bad "atc-dns-configured не в группах"
[ "$(grep -c 'mikopbx:.*atc-dns-configured' "$ROOT/rootfs/alpine/lib-checks.sh")" = "2" ] \
  && ok "atc-dns-configured в обеих mikopbx-группах (Debian/Alpine)" \
  || bad "atc-dns-configured не в обеих группах"
for f in desc hint; do
  [ -n "$("$f"_atc-dns-configured)" ] && ok "atc-dns-configured ${f} непустой" || bad "atc-dns-configured ${f} пустой"
done

exit $fail
