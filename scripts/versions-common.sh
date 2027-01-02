# shellcheck disable=SC2034
# scripts/versions-common.sh — версии Nida OS и MikoPBX из config/build.yaml
# (issue #136). Подключается через source, затем вызывается nida_versions_load.

# nida_cfg <file> <section> <key> — значение ключа; пустое или отсутствующее — ошибка.
nida_cfg() {
    local val
    val="$(awk -v s="$2:" -v k="$3:" '
        /^[^ #]/ { cur = $1; next }
        cur == s && $1 == k {
            sub(/^[^:]*:[ \t]*/, ""); sub(/[ \t]+#.*$/, ""); sub(/[ \t]+$/, "")
            gsub(/^["\047]|["\047]$/, ""); print; exit
        }' "$1")" || val=""
    [ -n "$val" ] || { echo "ОШИБКА: нет $2.$3 в $1" >&2; return 1; }
    printf '%s\n' "$val"
}

# nida_versions_load [config/build.yaml]
nida_versions_load() {
    local cfg="${1:-$(dirname "${BASH_SOURCE[0]}")/../config/build.yaml}"
    NIDA_VERSION="$(nida_cfg "$cfg" distro version)" || return 1
    NIDA_ARCH="$(nida_cfg "$cfg" distro arch)" || return 1
    MIKOPBX_IMAGE="$(nida_cfg "$cfg" mikopbx image)" || return 1
    MIKOPBX_DIGEST="$(nida_cfg "$cfg" mikopbx digest)" || return 1
    # Значения попадают в sed, имена файлов и команды chroot.
    [[ "$NIDA_VERSION" =~ ^[0-9]+(\.[0-9]+)+$ ]] ||
        { echo "ОШИБКА: неверный distro.version в $cfg: $NIDA_VERSION" >&2; return 1; }
    [[ "$NIDA_ARCH" =~ ^[a-z0-9]+$ ]] ||
        { echo "ОШИБКА: неверный distro.arch в $cfg: $NIDA_ARCH" >&2; return 1; }
    [[ "$MIKOPBX_IMAGE" =~ ^[A-Za-z0-9./_-]+:([0-9]+\.[0-9.]*[0-9])(-[A-Za-z0-9.]+)*$ ]] ||
        { echo "ОШИБКА: неверный mikopbx.image в $cfg: $MIKOPBX_IMAGE" >&2; return 1; }
    MIKOPBX_VERSION="${BASH_REMATCH[1]}"
    [[ "$MIKOPBX_DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] ||
        { echo "ОШИБКА: неверный mikopbx.digest в $cfg: $MIKOPBX_DIGEST" >&2; return 1; }
    MIKOPBX_TAG="${MIKOPBX_IMAGE##*:}"
    MIKOPBX_PIN="localhost/nida/mikopbx:$MIKOPBX_TAG"
    MIKOPBX_PAYLOAD="mikopbx-$MIKOPBX_TAG.tar.zst"
    NIDA_ISO_NAME="Nida-OS-$NIDA_VERSION-$NIDA_ARCH.iso"
}

# nida_render <шаблон> — подставляет @NIDA_VERSION@ и @MIKOPBX_IMAGE@, пишет в stdout.
nida_render() {
    sed -e "s|@NIDA_VERSION@|$NIDA_VERSION|g" -e "s|@MIKOPBX_IMAGE@|$MIKOPBX_PIN|g" "$1"
}
