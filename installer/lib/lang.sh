# Язык установщика: en (дефолт) | ru. Каталоги installer/i18n/*.json.

: "${INSTALLER_DIR:=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

nida_lang_normalize() {
    local raw
    raw="$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z')"
    case "$raw" in
        ru|ru_*|russian) echo ru ;;
        *) echo en ;;
    esac
}

nida_lang_from_cmdline() {
    local arg
    for arg in $(cat /proc/cmdline 2>/dev/null); do
        case "$arg" in
            nida.lang=*) nida_lang_normalize "${arg#nida.lang=}"; return 0 ;;
        esac
    done
    echo ""
}

nida_lang_default() {
    local cmd stored
    if [ -n "${INSTALL_LANG:-}" ]; then
        nida_lang_normalize "$INSTALL_LANG"
        return 0
    fi
    if [ -f /run/nida/lang ]; then
        stored="$(tr -d '[:space:]' < /run/nida/lang)"
        nida_lang_normalize "$stored"
        return 0
    fi
    cmd="$(nida_lang_from_cmdline)"
    if [ -n "$cmd" ]; then
        echo "$cmd"
        return 0
    fi
    echo en
}

nida_locale_for() {
    case "$(nida_lang_normalize "$1")" in
        ru) echo ru_RU.UTF-8 ;;
        *) echo en_US.UTF-8 ;;
    esac
}

nida_locale_supported() {
    python3 -c 'import locale, sys; locale.setlocale(locale.LC_CTYPE, sys.argv[1])' "$1" >/dev/null 2>&1
}

nida_lang_apply() {
    local lang loc
    lang="$(nida_lang_normalize "${1:-$(nida_lang_default)}")"
    loc="$(nida_locale_for "$lang")"
    # Alpine/musl без сгенерированной локали: несуществующий LC_ALL ломает UTF-8 в dialog.
    # Язык интерфейса остаётся INSTALL_LANG, а локаль процесса падает на C.UTF-8.
    nida_locale_supported "$loc" || loc="C.UTF-8"
    INSTALL_LANG="$lang"
    export INSTALL_LANG
    export LANG="$loc"
    export LANGUAGE="${loc%%.*}"
    export LC_ALL="$loc"
    if mkdir -p /run/nida 2>/dev/null && [ -w /run/nida ]; then
        printf '%s\n' "$lang" > /run/nida/lang
    fi
}

# nida_msg KEY [k=v ...]
nida_msg() {
    local key="$1"
    shift
    python3 - "$INSTALLER_DIR" "$(nida_lang_default)" "$key" "$@" <<'PY'
import json, sys
from pathlib import Path
root, lang, key = sys.argv[1], sys.argv[2], sys.argv[3]
path = Path(root) / "i18n" / f"{lang}.json"
fallback = Path(root) / "i18n" / "en.json"
data = {}
for p in (fallback, path):
    try:
        data.update(json.loads(p.read_text(encoding="utf-8")))
    except OSError:
        pass
text = str(data.get(key, key))
fmt = {}
for item in sys.argv[4:]:
    if "=" in item:
        k, _, v = item.partition("=")
        fmt[k] = v
try:
    print(text.format(**fmt) if fmt else text)
except Exception:
    print(text)
PY
}
