#!/usr/bin/env python3
"""Generates ShotGuide/LUTSources/singapore_neon.cube (33-point, Rec.709 in/out).

LUTSGP1031 (user reference: Euljiro alley under neon at night): punchy night neon — deep blacks and
strong contrast, hot orange-amber highlights, magenta and pink neon pushed, blue-teal shadows;
yellows lean amber and greens fall back so the warm/magenta pair carries the picture.
Built from scratch (no third-party LUT), so it carries no licence terms.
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
    x = x + 0.34 * x * (1 - x) * (2 * x - 1)  # LUTFINE1031: harder
    # LUTDUSK1101 (user reference: lit houses at dusk): blacks sit deeper.
    return 0.006 + 0.956 * min(1.0, max(0.0, x)) ** 1.08  # LUTNIGHT1031: white point held below clip


def hue_weight(h: float, s: float, center: float, width: float) -> float:
    d = abs((h - center + 0.5) % 1.0 - 0.5)
    base = math.cos(min(1.0, d / width) * math.pi / 2) if d < width else 0.0
    return base * min(1.0, s * 4)


def grade(r: float, g: float, b: float):
    r, g, b = tone(r), tone(g), tone(b)
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    magenta = hue_weight(h, s, 320 / 360, 40 / 360)
    orange = hue_weight(h, s, 28 / 360, 25 / 360)
    yellow = hue_weight(h, s, 55 / 360, 35 / 360)  # wide band: a narrow one folds hues into a stripe
    green = hue_weight(h, s, 120 / 360, 50 / 360)
    skin = hue_weight(h, s, 22 / 360, 15 / 360) * (1 - min(1.0, max(0.0, (s - 0.45) / 0.2)))
    h = (h - yellow * 8 / 360 + green * 12 / 360) % 1.0        # yellow → amber, green → teal
    s *= 1.0 + 0.60 * magenta + 0.38 * orange - 0.25 * green - 0.12 * skin   # LUTDUSK1101: lit trees keep some green
    s = s / (1 + max(0.0, s - 0.8) * 0.7)
    v *= 1.0 + 0.08 * magenta + 0.06 * orange
    r, g, b = colorsys.hsv_to_rgb(h, min(1.0, s), min(1.0, v))
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    shadow = (1 - y) ** 2
    high = y ** 1.7
    # LUTDUSK1101: near-neutral charcoal shadows, hotter amber highlights (sky and lamps).
    r += -0.008 * shadow + 0.110 * high  # LUTNIGHT1031: hold highlights
    g += 0.002 * shadow + 0.010 * high
    b += 0.018 * shadow - 0.125 * high
    return tuple(min(1.0, max(0.0, shoulder(c))) for c in (r, g, b))


guarded = guard(grade)


def main(path: str) -> None:
    lines = ['TITLE "Singapore"', f"LUT_3D_SIZE {SIZE}", ""]
    step = 1 / (SIZE - 1)
    for bi in range(SIZE):
        for gi in range(SIZE):
            for ri in range(SIZE):
                lines.append(" ".join(f"{c:.6f}" for c in guarded(ri * step, gi * step, bi * step)))
    with open(path, "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTSources/singapore_neon.cube")
