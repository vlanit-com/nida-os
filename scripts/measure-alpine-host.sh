#!/usr/bin/env bash
# Size spike: slim Alpine host (apk) vs Debian golden payload on disk.
# Requires: docker. Does not build a bootable ISO.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${NIDA_ALPINE_SPIKE_DIR:-$ROOT/build/alpine-spike}"
ALPINE_IMAGE="${NIDA_ALPINE_IMAGE:-alpine:3.21}"
REPORT="$OUT/report.md"
ROOTFS_TAR="$OUT/alpine-host.tar.zst"
SPEC="$ROOT/docs/specs/alpine-dual-track.md"

mkdir -p "$OUT"

log() { printf '[alpine-spike] %s\n' "$*"; }

bytes_of() {
    local f="$1"
    if [[ -L "$f" ]]; then
        f="$(readlink -f "$f")"
    fi
    if [[ -f "$f" ]]; then
        stat -c '%s' "$f"
    else
        echo 0
    fi
}

mib_of_bytes() {
    echo $(( $1 / 1024 / 1024 ))
}

DEBIAN_GOLDEN="$ROOT/build/payload/golden.tar.zst"
MIKOPBX="$ROOT/build/payload/mikopbx.tar.zst"
if [[ -L "$MIKOPBX" || -f "$MIKOPBX" ]]; then
    MIKOPBX="$(readlink -f "$MIKOPBX" 2>/dev/null || true)"
fi
if [[ -z "${MIKOPBX:-}" || ! -f "$MIKOPBX" ]]; then
    MIKOPBX="$(ls -1 "$ROOT"/build/payload/mikopbx-*.tar.zst 2>/dev/null | head -1 || true)"
fi

ISO_BASELINE_MIB="$(
    awk '/iso_baseline_mib:/ {print $2; exit}' "$ROOT/config/build.yaml" 2>/dev/null || echo 849
)"

command -v docker >/dev/null || { echo "ERROR: docker required"; exit 1; }
docker info >/dev/null 2>&1 || { echo "ERROR: docker daemon unavailable"; exit 1; }

log "building Alpine host rootfs via $ALPINE_IMAGE"

# Package set approximates product host needs (OpenRC + Podman + storage/net).
# Not a full parity install (no netsurf-fb / plymouth / installer GUI).
docker run --rm -v "$OUT:/out" "$ALPINE_IMAGE" sh -c '
set -euo pipefail
apk update -q
apk add --no-cache \
    openrc \
    linux-lts \
    linux-firmware-none \
    grub grub-efi efibootmgr \
    lvm2 btrfs-progs e2fsprogs dosfstools sgdisk \
    wireguard-tools nftables iptables \
    podman crun conmon \
    openssh-server openssh-client \
    bash curl ca-certificates \
    python3 \
    squashfs-tools xorriso \
    busybox-openrc \
    util-linux \
    tzdata \
    tar zstd \
    >/tmp/apk-add.log 2>&1 || { tail -80 /tmp/apk-add.log; exit 1; }

du -sb / 2>/dev/null | awk "{print \$1}" > /out/alpine-root-du-bytes.txt || echo 0 > /out/alpine-root-du-bytes.txt

# GNU tar + zstd (BusyBox tar has no --zstd)
tar -C / \
    --exclude=./out \
    --exclude=./proc \
    --exclude=./sys \
    --exclude=./dev \
    --exclude=./run \
    --exclude=./tmp \
    --exclude=./var/cache/apk \
    -cf - . | zstd -T0 -q -o /out/alpine-host.tar.zst
'

ALPINE_BYTES="$(bytes_of "$ROOTFS_TAR")"
DEBIAN_BYTES="$(bytes_of "$DEBIAN_GOLDEN")"
PBX_BYTES="0"
if [[ -n "${MIKOPBX:-}" && -f "$MIKOPBX" ]]; then
    PBX_BYTES="$(bytes_of "$MIKOPBX")"
fi
ALPINE_MIB="$(mib_of_bytes "$ALPINE_BYTES")"
DEBIAN_MIB="$(mib_of_bytes "$DEBIAN_BYTES")"
PBX_MIB="$(mib_of_bytes "$PBX_BYTES")"
SUM_DEB=$(( DEBIAN_MIB + PBX_MIB ))
SUM_ALP=$(( ALPINE_MIB + PBX_MIB ))
HOST_DELTA=$(( DEBIAN_MIB - ALPINE_MIB ))

if [[ "$DEBIAN_MIB" -gt 0 && "$HOST_DELTA" -ge $(( DEBIAN_MIB / 5 )) ]]; then
    HOST_VERDICT="GO host: Alpine host ≥20% lighter than Debian golden (${HOST_DELTA} MiB)"
    HOST_GO=1
elif [[ "$DEBIAN_MIB" -gt 0 && "$HOST_DELTA" -gt 0 ]]; then
    HOST_VERDICT="WEAK host: Alpine lighter, but under 20% (${HOST_DELTA} MiB)"
    HOST_GO=0
elif [[ "$DEBIAN_MIB" -eq 0 ]]; then
    HOST_VERDICT="UNKNOWN host: missing build/payload/golden.tar.zst"
    HOST_GO=0
else
    HOST_VERDICT="NO-GO host: Alpine not lighter than Debian golden"
    HOST_GO=0
fi

PORT_NOTE="OpenRC full parity (network, logging, fail2ban, plymouth, netsurf-fb, mkinitfs LVM) remains large; size spike does not shrink that work."

if [[ "$HOST_GO" -eq 1 ]]; then
    GONOGO="**GO (size gate)** — продолжать порт OpenRC имеет смысл по размеру host; объём порта всё ещё высокий (см. риски)."
else
    GONOGO="**NO-GO / HOLD (size gate)** — сначала пересмотреть цель размера или состав пакетов spike; полный порт не стартовать."
fi

{
    echo "# Alpine host size spike"
    echo
    echo "Generated: $(date -u +%Y-%m-%dT%H:%MZ)"
    echo "Alpine image: \`$ALPINE_IMAGE\`"
    echo "Artifact: \`$ROOTFS_TAR\` ($ALPINE_MIB MiB)"
    echo
    echo "## Table"
    echo
    echo "| Слой | Debian | Alpine spike | Примечание |"
    echo "|---|---|---|---|"
    echo "| Golden/host tar.zst | ${DEBIAN_MIB} MiB | ${ALPINE_MIB} MiB | Debian = \`build/payload/golden.tar.zst\`; Alpine = apk spike |"
    echo "| Payload АТС | ${PBX_MIB} MiB | ${PBX_MIB} MiB | тот же mikopbx tar.zst |"
    echo "| Сумма host+payload | ${SUM_DEB} MiB | ${SUM_ALP} MiB | не полный ISO |"
    echo "| ISO baseline продукта | ${ISO_BASELINE_MIB} MiB | — | \`config/build.yaml\` iso_baseline_mib |"
    echo
    echo "## Verdict"
    echo
    echo "- $HOST_VERDICT"
    echo "- Host delta (Debian − Alpine): **${HOST_DELTA} MiB**"
    echo "- $PORT_NOTE"
    echo
    echo "## Go/no-go (этап 1)"
    echo
    echo "$GONOGO"
} | tee "$REPORT"

# Refresh Size gate block in the spec (until ### Effort gate or next ##).
if [[ -f "$SPEC" ]]; then
    python3 - "$SPEC" "$DEBIAN_MIB" "$ALPINE_MIB" "$HOST_DELTA" "$PBX_MIB" "$SUM_DEB" "$SUM_ALP" "$ISO_BASELINE_MIB" "$GONOGO" <<'PY'
import sys
from pathlib import Path

spec_path = Path(sys.argv[1])
debian_mib, alpine_mib, host_delta, pbx_mib, sum_deb, sum_alp, iso_base = sys.argv[2:9]
gonogo = sys.argv[9]

text = spec_path.read_text(encoding="utf-8")
marker = "### Size gate\n"
idx = text.find(marker)
if idx < 0:
    raise SystemExit(f"marker not found in {spec_path}")
head = text[: idx + len(marker)]
rest = text[idx + len(marker) :]
cut = len(rest)
for token in ("\n### Effort gate", "\n## "):
    pos = rest.find(token)
    if pos >= 0:
        cut = min(cut, pos)
tail = rest[cut:]
pct = ""
if int(debian_mib) > 0:
    pct = f", ≈{int(host_delta) * 100 // int(debian_mib)}% легче"
body = f"""
Автозаполнено из `build/alpine-spike/report.md`.

- Host Debian golden: **{debian_mib} MiB**
- Host Alpine spike: **{alpine_mib} MiB** (delta **{host_delta} MiB**{pct})
- Payload АТС: **{pbx_mib} MiB**
- Сумма host+payload: Debian **{sum_deb} MiB**, Alpine **{sum_alp} MiB**
- ISO baseline: **{iso_base} MiB**

{gonogo} Потолок экономии полного ISO ≈ вес хоста, не payload АТС.

Детали: `build/alpine-spike/report.md`.
"""
spec_path.write_text(head + body + tail, encoding="utf-8")
PY
    log "updated $SPEC Size gate"
fi

log "report → $REPORT"
log "done"
