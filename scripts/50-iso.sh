#!/usr/bin/env bash
# scripts/50-iso.sh — GRUB UEFI + сборка ISO через xorriso.
# Выполняется внутри build-контейнера от root.
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build"
STAGING="$BUILD_DIR/iso-staging"
GRUB_DIR="$BUILD_DIR/grub"
DIST_DIR="$PROJECT_ROOT/dist"
# имя ISO и версия — из config/build.yaml, единый источник.
# Хардкод версии в этом скрипте уже однажды дал релиз с чужими
# строками (1.3.0 собрал артефакты 1.2.9, 1.3.1 — меню GRUB «1.2.9»)
# — имя и версия только из конфигурации.
ISO_NAME="$(sed -n 's/^  iso_name: //p' "$PROJECT_ROOT/config/build.yaml" | head -1)"
VERSION="$(sed -n 's/^  version: //p' "$PROJECT_ROOT/config/build.yaml" | head -1 | tr -d '"')"
[ -n "$ISO_NAME" ] || { echo "[iso] ОШИБКА: iso_name не найден в config/build.yaml" >&2; exit 1; }
[ -n "$VERSION" ] || { echo "[iso] ОШИБКА: version не найден в config/build.yaml" >&2; exit 1; }
mkdir -p "$STAGING/boot/grub" "$GRUB_DIR" "$DIST_DIR"

log() { printf '[iso] %s\n' "$*"; }

# --- фирменные ассеты генерируются при сборке (в git не хранятся) ---
BRAND_OUT="$BUILD_DIR/branding-out"
mkdir -p "$BRAND_OUT"
log_brand() { printf '[brand] %s\n' "$*"; }
log_brand "фон GRUB (генерация из SVG-логотипа)"
GRUB_SVG="$PROJECT_ROOT/branding/nida/logo/nida-wordmark-on-dark.svg"
[ -f "$GRUB_SVG" ] || GRUB_SVG="$PROJECT_ROOT/branding/nida-logo-on-dark.svg"
python3 "$PROJECT_ROOT/branding/make-grub-bg.py" \
    "$GRUB_SVG" \
    "$BRAND_OUT/nida-grub-bg.png"
log_brand "unicode.pf2 (DejaVu Sans Mono, U+20–U+2FFF)"
grub-mkfont -o "$BRAND_OUT/unicode.pf2" -s 32 -r 0x20-0x2FFF \
    /usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf

# --- grub.cfg на ISO (фирменная тема Nida: палитра с nida.com) ---
cp "$BRAND_OUT/nida-grub-bg.png" "$STAGING/boot/grub/nida-grub-bg.png"
cat > "$STAGING/boot/grub/grub.cfg" <<EOF
set timeout=5
set default=0

# фирменная тема Nida (#09090b / светлый текст / зелёный #6D9B0A);
# все модули встроены в core-образ, insmod не нужен.
# Шрифт unicode.pf2 (DejaVu Sans Mono, диапазон U+20–U+2FFF: кириллица,
# стрелки, рамки) — без него встроенный шрифт рисует рамку меню 'd'.
loadfont /boot/grub/unicode.pf2
terminal_output gfxterm
background_image /boot/grub/nida-grub-bg.png
set color_normal=white/black
set color_highlight=black/light-green
set menu_color_normal=white/black
set menu_color_highlight=black/light-green

search --no-floppy --set=root --label NIDA_OS

EOF
# Alpine dialog: CONFIG_FRAMEBUFFER_CONSOLE_DEFERRED_TAKEOVER
# держит dummy console → setfont rc=71 (кириллица = тофу).
# fbcon=nodefer биндит fb сразу, UniCyr грузится.
# nida.ui=dialog: Alpine live без netsurf; glibc nida-tui не стартует на musl.
NORMAL_EXTRA=" splash"
DEBUG_EXTRA=""
case "${NIDA_ISO_SUFFIX:-}" in
    *alpine*)
        NORMAL_EXTRA=" fbcon=nodefer nida.ui=dialog"
        DEBUG_EXTRA=" fbcon=nodefer nida.ui=dialog"
        ;;
esac
cat >> "$STAGING/boot/grub/grub.cfg" <<EOF
menuentry "Install Nida OS $VERSION (UEFI)" --class debian --class gnu-linux {
    linux /live/vmlinuz ro quiet loglevel=3 nida.live nida.lang=en console=tty0 console=ttyS0,115200${NORMAL_EXTRA}
    initrd /live/initrd
}

menuentry "Установить Nida OS $VERSION (UEFI, Русский)" --class debian --class gnu-linux {
    linux /live/vmlinuz ro quiet loglevel=3 nida.live nida.lang=ru console=tty0 console=ttyS0,115200${NORMAL_EXTRA}
    initrd /live/initrd
}

menuentry "Install Nida OS $VERSION (debug)" {
    linux /live/vmlinuz ro loglevel=7 NIDA_DEBUG=1 nida.live nida.lang=en console=tty0 console=ttyS0,115200${DEBUG_EXTRA}
    initrd /live/initrd
}
EOF

# --- GRUB EFI-образ ---
log "grub-mkimage (x86_64-efi)"
GRUB_MODS_DIR=""
for d in /usr/lib/grub /usr/lib/grub2; do
    [ -d "$d/x86_64-efi" ] && GRUB_MODS_DIR="$d/x86_64-efi" && break
done
[ -n "$GRUB_MODS_DIR" ] || { echo "модули grub x86_64-efi не найдены"; exit 1; }

grub-mkimage -O x86_64-efi \
    -p /boot/grub \
    -o "$GRUB_DIR/bootx64.efi" \
    part_gpt part_msdos iso9660 fat png normal linux echo test all_video \
    gfxterm gfxterm_background bitmap bitmap_scale \
    search search_fs_uuid search_label configfile

# --- ESP-образ (FAT16) с BOOTX64.EFI ---
log "EFI System Partition image (efi.img)"
rm -f "$GRUB_DIR/efi.img"
dd if=/dev/zero of="$GRUB_DIR/efi.img" bs=1M count=4 status=none
# явная геометрия: mtools 4.0.48 не определяет размер мелких образов
mformat -i "$GRUB_DIR/efi.img" -C -t 256 -h 2 -s 16 -v NIDA_EFI ::
mmd -i "$GRUB_DIR/efi.img" ::/EFI
mmd -i "$GRUB_DIR/efi.img" ::/EFI/BOOT
mcopy -i "$GRUB_DIR/efi.img" "$GRUB_DIR/bootx64.efi" ::/EFI/BOOT/BOOTX64.EFI
cp "$STAGING/boot/grub/grub.cfg" "$GRUB_DIR/grub.cfg"
mmd -i "$GRUB_DIR/efi.img" ::/boot
mmd -i "$GRUB_DIR/efi.img" ::/boot/grub
mcopy -i "$GRUB_DIR/efi.img" "$GRUB_DIR/grub.cfg" ::/boot/grub/grub.cfg
# фон, тема и шрифт — и в ESP-раздел (загрузка с флешки), и в ISO9660
# фирменный фон и шрифт — и в ESP-раздел (загрузка с флешки), и в ISO9660
cp "$BRAND_OUT/unicode.pf2" "$STAGING/boot/grub/unicode.pf2"
mcopy -i "$GRUB_DIR/efi.img" "$BRAND_OUT/unicode.pf2" ::/boot/grub/unicode.pf2
mcopy -i "$GRUB_DIR/efi.img" "$BRAND_OUT/nida-grub-bg.png" ::/boot/grub/nida-grub-bg.png
cp "$GRUB_DIR/efi.img" "$STAGING/boot/grub/efi.img"

# --- ISO ---
log "xorriso"
ISO_PATH="$DIST_DIR/$ISO_NAME"
rm -f "$ISO_PATH"
xorriso -as mkisofs \
    -V NIDA_OS \
    -A "Nida OS $VERSION" \
    -quiet \
    -o "$ISO_PATH" \
    -e boot/grub/efi.img -no-emul-boot \
    -append_partition 2 0xef "$GRUB_DIR/efi.img" \
    -partition_cyl_align all \
    "$STAGING"

log "SHA256"
( cd "$DIST_DIR" && sha256sum "$ISO_NAME" > "$ISO_NAME.sha256" )
# зафиксировать SHA в staging-манифесте (копия уже внутри ISO)
ISO_SHA="$(awk '{print $1}' "$DIST_DIR/$ISO_NAME.sha256")"
sed -i "s/  iso_sha256: null/  iso_sha256: \"$ISO_SHA\"/" "$STAGING/payload/release-manifest.yaml"

ls -la "$DIST_DIR"
log "готово: $ISO_PATH"
