#!/usr/bin/env python3
"""Generates ShotGuide/LUTSources/quebec_autumn.cube (33-point, Rec.709 in/out).

LUTQBC1031 (user reference: autumn forest chapel, maple garden): peak-foliage autumn — warm all the
way down (amber shadows, golden highlights), reds, oranges and yellows rich and saturated, greens
turned toward amber/olive so leaves read as autumn, blues pushed back to slate. Skin is kept warm
but not pushed. Built from scratch (no third-party LUT), so it carries no licence terms.
"""
import colorsys
import math
import sys

from lut_skin_guard import guard  # LUTSKIN1101D: selfie check — faces keep a believable colour

SIZE = 33


def shoulder(c: float, knee: float = 0.9) -> float:
    # LUTREAL1031: verified on the user's iPhone photos — a bright warm surface (yellow deck at sunset)
    # pushed one channel flat. Above the knee the curve rolls off instead of clipping.
    return c if c <= knee else knee + (1 - knee) * math.tanh((c - knee) / (1 - knee))


def tone(x: float) -> float:
    x = min(1.0, max(0.0, x))
    x = x + 0.22 * x * (1 - x) * (2 * x - 1)   # LUTFUJI1101: a little more golden-hour contrast
    return 0.012 + 0.968 * x


def hue_weight(h: float, s: float, center: float, width: float) -> float:
    d = abs((h - center + 0.5) % 1.0 - 0.5)
    base = math.cos(min(1.0, d / width) * math.pi / 2) if d < width else 0.0
    return base * min(1.0, s * 4)


def grade(r: float, g: float, b: float):
    r, g, b = tone(r), tone(g), tone(b)
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    red = hue_weight(h, s, 5 / 360, 25 / 360)
    orange = hue_weight(h, s, 30 / 360, 22 / 360)
    yellow = hue_weight(h, s, 52 / 360, 22 / 360)
    green = hue_weight(h, s, 105 / 360, 55 / 360)
    blue = hue_weight(h, s, 215 / 360, 50 / 360)
    skin = hue_weight(h, s, 22 / 360, 14 / 360) * (1 - min(1.0, max(0.0, (s - 0.45) / 0.2)))
    # LUTFUJI1101 (user reference: Mt Fuji in autumn, Kawaguchiko): maples lean red-orange, dry grass
    # stays a muted gold, and the sky keeps a clean soft blue instead of going slate.
    h = (h - green * 48 / 360 - orange * 4 / 360) % 1.0    # leaves: green → olive/amber, orange → maple
    s *= 1.0 + 0.38 * red + 0.34 * orange + 0.08 * yellow - 0.05 * green - 0.04 * blue - 0.18 * skin
    s = s / (1 + max(0.0, s - 0.82) * 0.7)                 # keep detail in saturated foliage
    v *= 1.0 - 0.05 * green - 0.02 * blue
    r, g, b = colorsys.hsv_to_rgb(h, min(1.0, s), min(1.0, v))
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    shadow = (1 - y) ** 1.8
    high = y ** 1.6
    mid = 4 * y * (1 - y)                                  # LUTFUJI1101: warm late-afternoon mid-tones
    r += 0.030 * mid
    b -= 0.030 * mid
    r += 0.040 * shadow + 0.075 * high
    g += -0.004 * shadow + 0.010 * high
    b += -0.040 * shadow - 0.080 * high
    return tuple(min(1.0, max(0.0, shoulder(c))) for c in (r, g, b))


guarded = guard(grade)


def main(path: str) -> None:
    lines = ['TITLE "Quebec"', f"LUT_3D_SIZE {SIZE}", ""]
    step = 1 / (SIZE - 1)
    for bi in range(SIZE):
        for gi in range(SIZE):
            for ri in range(SIZE):
                lines.append(" ".join(f"{c:.6f}" for c in guarded(ri * step, gi * step, bi * step)))
    with open(path, "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTSources/quebec_autumn.cube")
