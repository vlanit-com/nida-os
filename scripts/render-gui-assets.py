#!/usr/bin/env python3
"""SVG → PNG для HTML-установщика (NetSurf/Chromium)."""
from pathlib import Path
import cairosvg

ROOT = Path(__file__).resolve().parents[1]
static = ROOT / "installer" / "gui" / "static"
static.mkdir(parents=True, exist_ok=True)

for name in ("disk-scheme", "mirror-scheme"):
    svg = static / f"{name}.svg"
    png = static / f"{name}.png"
    cairosvg.svg2png(url=str(svg), write_to=str(png), output_width=640)
    print(f"{png.name} {png.stat().st_size}")

logo_svg = ROOT / "branding" / "nida" / "logo" / "nida-wordmark-on-dark.svg"
if not logo_svg.is_file():
    logo_svg = ROOT / "branding" / "nida-logo-on-dark.svg"

logo_png = static / "logo.png"
if logo_svg.is_file():
    cairosvg.svg2png(url=str(logo_svg), write_to=str(logo_png), output_width=320)
    print(f"{logo_png.name} {logo_png.stat().st_size}")
# также в профили branding (без коммита бинарников — только при локальной генерации)
for profile in ("nida", "default"):
    dest = ROOT / "installer" / "branding" / profile / "logo.png"
    dest.parent.mkdir(parents=True, exist_ok=True)
    if logo_svg.is_file():
        cairosvg.svg2png(url=str(logo_svg), write_to=str(dest), output_width=320)
        print(f"{dest.relative_to(ROOT)} {dest.stat().st_size}")
