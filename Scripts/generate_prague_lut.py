#!/usr/bin/env python3
"""Generates ShotGuide/LUTSources/prague_dusk.cube (33-point, Rec.709 in/out).

LUTPRG1031 (user reference: wedding film still with goldfish): low-key, soft romantic film —
darker mids, gently lifted blacks, a soft highlight roll-off; deep teal shadows, warm coral
midtones and skin, creamy highlights; greens drift toward teal, overall saturation a little lower.
Built from scratch (no third-party LUT), so it carries no licence terms.
"""
import colorsys
import math
import sys

SIZE = 33


def tone(x: float) -> float:
    x = min(1.0, max(0.0, x))
    x = x ** 1.30                          # low-key: mids sit lower (LUTFINE1031: deeper)
    x = x + 0.08 * x * (1 - x) * (2 * x - 1)
    x = 1 - (1 - x) ** 1.12                 # soft highlight shoulder
    return 0.03 + 0.92 * x


def hue_weight(h: float, s: float, center: float, width: float) -> float:
    d = abs((h - center + 0.5) % 1.0 - 0.5)
    base = math.cos(min(1.0, d / width) * math.pi / 2) if d < width else 0.0
    return base * min(1.0, s * 4)


def grade(r: float, g: float, b: float):
    r, g, b = tone(r), tone(g), tone(b)
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    skin = hue_weight(h, s, 22 / 360, 22 / 360)
    green = hue_weight(h, s, 110 / 360, 45 / 360)
    h = (h + green * 18 / 360) % 1.0        # greens toward teal
    s *= 0.80 + 0.12 * skin - 0.15 * green
    r, g, b = colorsys.hsv_to_rgb(h, min(1.0, s), v)
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    shadow = (1 - y) ** 1.8
    mid = 4 * y * (1 - y)
    high = y ** 2
    r += -0.075 * shadow + 0.045 * mid + 0.025 * high
    g += 0.004 * shadow - 0.020 * mid + 0.012 * high
    b += 0.080 * shadow - 0.026 * mid - 0.035 * high
    return tuple(min(1.0, max(0.0, c)) for c in (r, g, b))


def main(path: str) -> None:
    lines = ['TITLE "Prague"', f"LUT_3D_SIZE {SIZE}", ""]
    step = 1 / (SIZE - 1)
    for bi in range(SIZE):
        for gi in range(SIZE):
            for ri in range(SIZE):
                lines.append(" ".join(f"{c:.6f}" for c in grade(ri * step, gi * step, bi * step)))
    with open(path, "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTSources/prague_dusk.cube")
