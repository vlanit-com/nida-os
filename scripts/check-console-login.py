#!/usr/bin/env python3
"""Проверка скриншота консоли: фирменный зелёный логотип и кириллица MOTD.

Конфиг шрифта агент уже смотрит. Этот скрипт смотрит отрисованный кадр QEMU:
логотип /etc/issue не должен уходить в VGA-коричневый, а русский MOTD
не должен становиться рядом одинаковых квадратов.
"""
from __future__ import annotations

import argparse
import sys

try:
    from PIL import Image
except ImportError:
    sys.exit("check-console-login: нужен Pillow (python3-pil)")


def load(path: str) -> Image.Image:
    return Image.open(path).convert("RGB")


def logo_counts(im: Image.Image) -> tuple[int, int, int]:
    """Пиксели логотипа в верхней полосе: зелёные, коричневые VGA, прочие."""
    green = brown = other = 0
    top = min(160, im.height)
    for y in range(top):
        for x in range(im.width):
            r, g, b = im.getpixel((x, y))
            if r + g + b < 40:
                continue
            # серый текст issue не считаем логотипом
            if abs(r - g) < 20 and abs(g - b) < 20:
                continue
            if g > r + 20 and g > b + 20:
                green += 1
            elif r > g + 20 and r > b + 20:
                brown += 1
            else:
                other += 1
    return green, brown, other


def check_login(path: str) -> list[str]:
    im = load(path)
    green, brown, other = logo_counts(im)
    errs: list[str] = []
    if green < 800:
        errs.append(
            f"логотип не зелёный: green={green} brown={brown} other={other}"
        )
    if brown > green:
        errs.append(
            f"логотип ушёл в коричневый VGA: brown={brown} green={green}"
        )
    return errs


def gray_inks(im: Image.Image, y0: int = 140) -> list[tuple[int, int]]:
    rows: list[tuple[int, int]] = []
    for y in range(y0, im.height):
        n = 0
        for x in range(im.width):
            r, g, b = im.getpixel((x, y))
            if abs(r - g) < 20 and abs(g - b) < 20 and r > 120:
                n += 1
        rows.append((y, n))
    return rows


def tofu_runs(im: Image.Image) -> list[tuple[int, int, int]]:
    """Ряды одинаковых квадратов: ≥5 строк серого текста с почти одной шириной."""
    hits: list[tuple[int, int, int]] = []
    run: list[tuple[int, int]] = []

    def flush() -> None:
        if len(run) < 5:
            return
        vals = [n for _, n in run]
        if max(vals) - min(vals) <= 3:
            hits.append((run[0][0], run[-1][0], len(run)))

    for y, n in gray_inks(im):
        if n >= 40:
            run.append((y, n))
        else:
            flush()
            run = []
    flush()
    return hits


def check_motd(path: str) -> list[str]:
    im = load(path)
    hits = tofu_runs(im)
    if hits:
        y0, y1, n = hits[0]
        return [f"кириллица MOTD не отрисована, квадраты строк {y0}-{y1} ({n})"]
    # После входа должен быть серый текст MOTD, не пустой экран.
    text_rows = sum(1 for _, n in gray_inks(im) if n >= 40)
    if text_rows < 8:
        return [f"MOTD не виден: текстовых строк {text_rows}"]
    return []


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("png")
    p.add_argument("--mode", choices=("login", "motd"), required=True)
    args = p.parse_args()
    errs = check_login(args.png) if args.mode == "login" else check_motd(args.png)
    if errs:
        for e in errs:
            print(f"FAIL {args.mode}: {e}", file=sys.stderr)
        return 1
    print(f"PASS {args.mode}: {args.png}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
