#!/usr/bin/env python3
"""Сгенерировать PNG логотип Nida из SVG (в git только SVG).

Usage: render-nida-logo.py <light|dark> <out.png> [width]
"""
from __future__ import annotations

import sys
from pathlib import Path

import cairosvg

ROOT = Path(__file__).resolve().parents[1]
# default dark — product GUIs / boot use wordmark-on-dark
kind = (sys.argv[1] if len(sys.argv) > 1 else "dark").lower()
out = Path(sys.argv[2] if len(sys.argv) > 2 else "logo.png")
width = int(sys.argv[3] if len(sys.argv) > 3 else "320")
name = "nida-wordmark-on-dark.svg" if kind.startswith("d") else "nida-wordmark-on-light.svg"
src = ROOT / "branding" / "nida" / "logo" / name
if not src.is_file():
    # fallback на legacy dark wordmark в branding/
    src = ROOT / "branding" / "nida-logo-on-dark.svg"
cairosvg.svg2png(url=str(src), write_to=str(out), output_width=width)
print(out)
