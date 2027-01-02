#!/usr/bin/env bash
# scripts/ci-qemu.sh — QEMU-проверка собранного ISO на GitHub-раннере (issue #135).
# Потребители: .github/workflows/build-iso.yml, nightly-iso.yml.
# Удаляет предустановленные пакеты раннера и build/rootfs, на своей машине не запускать.
#
#   ci-qemu.sh free-disk        до сборки: освободить место
#   ci-qemu.sh run install ota  после make iso; логи в build/qemu-logs
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "ci-qemu: только для GitHub Actions" >&2; exit 2; }

LOGS="$ROOT/build/qemu-logs"
LIMIT=45m

free_disk() {
    df -h /
    sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc \
        /usr/local/.ghcup /opt/hostedtoolcache/CodeQL /usr/local/share/boost
    df -h /
}

setup() {
    [ -e /dev/kvm ] || { echo "ci-qemu: на раннере нет /dev/kvm" >&2; exit 2; }
    echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' \
        | sudo tee /etc/udev/rules.d/99-kvm4all.rules >/dev/null
    sudo udevadm control --reload-rules
    sudo udevadm trigger --name-match=kvm
    sudo chmod 0666 /dev/kvm
    [ -r /dev/kvm ] && [ -w /dev/kvm ] || { echo "ci-qemu: нет доступа к /dev/kvm" >&2; exit 2; }

    sudo apt-get update
    sudo apt-get install -y --no-install-recommends \
        qemu-system-x86 qemu-utils xorriso python3-pil python3-yaml zstd

    # build/ создан контейнером от root. rootfs после сборки не нужен.
    sudo rm -rf build/rootfs build/tmp
    sudo chown -R "$(id -u):$(id -g)" build dist

    # OVMF из Debian 13, как на локальном стенде: в Ubuntu 26.04 пакет ovmf
    # разбит на части. xorriso берём с хоста, чтобы не грузить чужой glibc.
    docker run --rm -v "$ROOT/tools:/tools" -e OWNER="$(id -u):$(id -g)" nida-build:1.2 \
        bash -c 'apt-get update -qq && bash /tools/fetch-tools.sh && chown -R "$OWNER" /tools'
    rm -rf tools/root/usr/lib
    ln -sf "$(command -v xorriso)" tools/root/usr/bin/xorriso
    mkdir -p "$LOGS"
}

stop_vms() {
    local f
    for f in build/qemu/2*/*.pid; do
        [ -f "$f" ] || continue
        kill -9 "$(cat "$f")" 2>/dev/null || true
    done
}

save_logs() {
    local s="$1" d
    mkdir -p "$LOGS/$s"
    for d in build/qemu/2*; do
        [ -d "$d" ] || continue
        (cd "$d" && find . -type f \( -name '*.log' -o -name '*.txt' -o -name '*.env' -o -name '*.png' \) \
            -exec cp --parents -t "$LOGS/$s" {} +)
        rm -rf "${d:?}"
    done
}

# Тестовый OTA-пакет подписывается ключом релиза: гость доверяет только
# /etc/nida/release.pub. Ключ живёт во временном GNUPGHOME до конца сценария.
prepare_ota() {
    [ -n "${RELEASE_GPG_PRIVATE_KEY:-}" ] || { echo "ci-qemu: для ota нужен RELEASE_GPG_PRIVATE_KEY" >&2; exit 2; }
    GNUPGHOME="$(mktemp -d)"
    export GNUPGHOME
    # shellcheck source=scripts/gpg-release-common.sh
    ( source scripts/gpg-release-common.sh
      echo probe > "$GNUPGHOME/probe"
      gpg_release_sign "$GNUPGHOME/probe" )
    unset RELEASE_GPG_PRIVATE_KEY
    gpgv --keyring "$ROOT/rootfs/etc-nida-release.pub" "$GNUPGHOME/probe.asc" "$GNUPGHOME/probe" \
        || { echo "ci-qemu: ключ из секрета не подходит к rootfs/etc-nida-release.pub" >&2; exit 2; }
}

drop_key() {
    [ -n "${GNUPGHOME:-}" ] || return 0
    gpgconf --kill gpg-agent 2>/dev/null || true
    rm -rf "${GNUPGHOME:?}"
    unset GNUPGHOME
}

run_one() {
    local s="$1" rc=0
    [ "$s" != ota ] || prepare_ota
    df -h "$ROOT"
    env -u RELEASE_GPG_PRIVATE_KEY QEMU_ACCEL=kvm QEMU_SMP=2 PERF_BASELINE_UPDATE=0 \
        timeout --kill-after=30s "$LIMIT" bash scripts/test-qemu.sh "$s" 2>&1 | tee "$LOGS/$s.out.log" || rc=$?
    drop_key
    stop_vms
    save_logs "$s"
    if [ "$rc" -ne 0 ]; then
        echo "ci-qemu: сценарий $s провален (код $rc, 124 = лимит $LIMIT)" >&2
        tail -n 40 "$LOGS/$s"/*_serial.log 2>/dev/null || true
        exit "$rc"
    fi
}

case "${1:-}" in
    free-disk) free_disk ;;
    run)
        shift
        [ $# -gt 0 ] || { echo "ci-qemu: укажите сценарии" >&2; exit 2; }
        trap 'drop_key; stop_vms' EXIT
        setup
        for s in "$@"; do run_one "$s"; done
        # Публикуется тот же ISO, что был собран.
        (cd dist && sha256sum -c ./*.iso.sha256)
        ;;
    *) echo "usage: ci-qemu.sh free-disk | run <сценарий>..." >&2; exit 2 ;;
esac
