#!/usr/bin/env python3
"""Генерация фонового изображения GRUB в стилистике Nida OS
(тёмный фон + зелёный акцент #6D9B0A, wordmark-on-dark).
Выполняется в build-контейнере (scripts/Dockerfile.build: python3-cairosvg,
python3-pil, fonts-dejavu-core).

Использование: make-grub-bg.py <logo.svg> <out.png>
"""
import sys

import cairosvg
from PIL import Image, ImageDraw, ImageFont

LOGO, OUT = sys.argv[1], sys.argv[2]
W, H = 1920, 1080
BG = (9, 9, 11)          # #09090b
BG2 = (18, 18, 20)       # #121214
GREEN = (109, 155, 10)   # #6D9B0A
LIGHT = (246, 247, 250)  # #F6F7FA

img = Image.new("RGB", (W, H))
px = img.load()
for y in range(H):
    t = y / H
    c = tuple(int(BG[i] + (BG2[i] - BG[i]) * t) for i in range(3))
    for x in range(W):
        px[x, y] = c

draw = ImageDraw.Draw(img)
draw.rectangle([0, 0, W, 8], fill=GREEN)
draw.rectangle([0, H - 6, W, H], fill=GREEN)

cairosvg.svg2png(url=LOGO, write_to="/tmp/_nida_logo.png",
                 output_width=360, background_color="rgba(0,0,0,0)")
logo = Image.open("/tmp/_nida_logo.png").convert("RGBA")
mark_h = 44
mark = logo.resize((int(logo.width * mark_h / logo.height), mark_h), Image.LANCZOS)
fb = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 26)
d2 = ImageDraw.Draw(img)
w2 = int(d2.textlength("OS", font=fb))
total = mark.width + 14 + w2
x = (W - total) // 2
y = 72
img.paste(mark, (x, y), mark)
d2.text((x + mark.width + 14, y + 10), "OS", font=fb, fill=GREEN)

img.save(OUT, optimize=True)
print("фон GRUB:", OUT, img.size)
