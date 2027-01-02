#!/usr/bin/env bash
# unit: зонд TPM на фиктивном sysfs (нет TPM, 1.2, 2.0)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/tests/unit/lib-probe.sh"
export INSTALL_LANG=en
# shellcheck disable=SC1091
. "$ROOT/installer/lib/hardware.sh"

fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

export NIDA_TPM_SKIP_MODPROBE=1
export NIDA_TPM_SYSFS="$WORK/sys"
export NIDA_TPM_DEV_RM="$WORK/tpmrm0"
export NIDA_TPM_DEV="$WORK/tpm0"
mkdir -p "$NIDA_TPM_SYSFS"

# PATH без tpm2_getcap
mkdir -p "$WORK/bin"
PATH="$WORK/bin:/usr/bin:/bin"

# 1. нет TPM
collect_tpm_info
[ "$HW_TPM_PRESENT" = false ] && [ "$HW_TPM_USABLE" = false ] \
  && ok "нет TPM: present=false usable=false" \
  || bad "нет TPM: present=$HW_TPM_PRESENT usable=$HW_TPM_USABLE reason=$HW_TPM_REASON"

# 2. TPM 1.2
mkdir -p "$NIDA_TPM_SYSFS/tpm0"
echo 1 > "$NIDA_TPM_SYSFS/tpm0/tpm_version_major"
: > "$NIDA_TPM_DEV"
collect_tpm_info
[ "$HW_TPM_PRESENT" = true ] && [ "$HW_TPM_VERSION" = 1 ] && [ "$HW_TPM_USABLE" = false ] \
  && echo "$HW_TPM_REASON" | grep -q '1.2' \
  && ok "TPM 1.2: usable=false, причина про версию" \
  || bad "TPM 1.2: present=$HW_TPM_PRESENT ver=$HW_TPM_VERSION usable=$HW_TPM_USABLE reason=$HW_TPM_REASON"

# 3. TPM 2.0
echo 2 > "$NIDA_TPM_SYSFS/tpm0/tpm_version_major"
: > "$NIDA_TPM_DEV_RM"
collect_tpm_info
[ "$HW_TPM_PRESENT" = true ] && [ "$HW_TPM_VERSION" = 2 ] && [ "$HW_TPM_USABLE" = true ] \
  && [ "$HW_TPM_DEVICE" = "$NIDA_TPM_DEV_RM" ] \
  && ok "TPM 2.0: usable=true, device tpmrm0" \
  || bad "TPM 2.0: present=$HW_TPM_PRESENT ver=$HW_TPM_VERSION usable=$HW_TPM_USABLE dev=$HW_TPM_DEVICE"

json="$(tpm_status_json)"
echo "$json" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["usable"] is True and d["present"] is True and d["version"]=="2", d'
ok "tpm.json поля present/version/usable"

# tpm2_getcap: повтор после временного отказа.
# В одной попытке зонд зовёт TCTI и запасной getcap, поэтому успех со 2-го
# вызова ещё не доказывает цикл NIDA_TPM_GETCAP_TRIES.
export NIDA_TPM_GETCAP_TRIES=3
export NIDA_TPM_GETCAP_SLEEP=0
cat > "$WORK/bin/tpm2_getcap" <<'EOF'
#!/bin/sh
nfile="${NIDA_TPM_GETCAP_COUNT:?}"
n=0
[ -f "$nfile" ] && n="$(cat "$nfile")"
n=$((n + 1))
echo "$n" > "$nfile"
printf '%s\n' "${TPM2TOOLS_TCTI:-}" >> "${NIDA_TPM_GETCAP_TCTI:?}"
[ "$n" -ge 3 ]
EOF
chmod +x "$WORK/bin/tpm2_getcap"
export NIDA_TPM_GETCAP_COUNT="$WORK/getcap.count"
export NIDA_TPM_GETCAP_TCTI="$WORK/getcap.tcti"
PATH="$WORK/bin:/usr/bin:/bin"
collect_tpm_info
count="$(cat "$WORK/getcap.count" 2>/dev/null || echo 0)"
[ "$HW_TPM_USABLE" = true ] && [ "$count" -ge 3 ] \
  && grep -q "device:${NIDA_TPM_DEV_RM}" "$WORK/getcap.tcti" \
  && ok "tpm2_getcap: повтор после отказа даёт usable=true" \
  || bad "tpm2_getcap retry: usable=$HW_TPM_USABLE count=$count reason=$HW_TPM_REASON"

# постоянный отказ
cat > "$WORK/bin/tpm2_getcap" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$WORK/bin/tpm2_getcap"
collect_tpm_info
[ "$HW_TPM_USABLE" = false ] \
  && echo "$HW_TPM_REASON" | grep -q 'tpm2_getcap' \
  && ok "tpm2_getcap: постоянный отказ даёт usable=false" \
  || bad "tpm2_getcap fail: usable=$HW_TPM_USABLE reason=$HW_TPM_REASON"

# раскладка установленной системы: /opt/nida/{lib,bin}, без lang.sh
mkdir -p "$WORK/opt/lib" "$WORK/opt/bin"
cp "$ROOT/installer/lib/hardware.sh" "$WORK/opt/lib/"
cp "$ROOT/installer/bin/nida-probe" "$WORK/opt/bin/"
dev_json="$(unset INSTALLER_DIR; set -Eeuo pipefail; . "$WORK/opt/lib/hardware.sh"; tpm_status_json)"
echo "$dev_json" | grep -q 'did not answer tpm2_getcap' \
  && ok "раскладка /opt/nida: tpm_status_json работает" || bad "раскладка /opt/nida: $dev_json"
rm "$WORK/opt/bin/nida-probe"
if ( unset INSTALLER_DIR; . "$WORK/opt/lib/hardware.sh"; tpm_status_json ) >/dev/null 2>&1; then
  bad "без бинаря tpm_status_json вернул 0"
else
  ok "без бинаря tpm_status_json возвращает ошибку"
fi

exit $fail
