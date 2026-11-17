#!/usr/bin/env python3
"""Generates ShotGuide/LUTSources/copenhagen_blossom.cube (33-point, Rec.709 in/out).

LUTCPH1031: Copenhagen spring look, tuned on Google image references for "copenhagen cherry blossom
spring pink pastel": pastel pink blossoms, a pale lilac-pink sky, fresh muted grass, high-key airy
exposure with milky lifted blacks and low contrast. Skin tones are left alone.
Built from scratch (no third-party LUT), so it carries no licence terms.
"""
import colorsys
import math
import sys

SIZE = 33


def contrast(x: float) -> float:
    # High-key, low-contrast curve: midtones lifted, milky black, highlights gently rolled off.
    x = min(1.0, max(0.0, x)) ** 0.82
    s = x - 0.10 * x * (1 - x) * (2 * x - 1)
    return 0.06 + 0.92 * min(1.0, max(0.0, s))


def hue_weight(h: float, chroma: float, center: float, width: float) -> float:
    # Near-grey colours have an unstable hue, so hue-specific changes fade out with low saturation;
    # otherwise neighbouring grey lattice points get different tweaks and gradients band.
    d = abs((h - center + 0.5) % 1.0 - 0.5)
    base = math.cos(min(1.0, d / width) * math.pi / 2) if d < width else 0.0
    return base * min(1.0, chroma * 4)


def grade(r: float, g: float, b: float):
    r, g, b = contrast(r), contrast(g), contrast(b)

    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    pink = hue_weight(h, s, 330 / 360, 35 / 360)    # blossoms, lilac-pink sky
    green = hue_weight(h, s, 100 / 360, 45 / 360)   # grass, leaves
    blue = hue_weight(h, s, 215 / 360, 35 / 360)    # clear sky
    warm = hue_weight(h, s, 28 / 360, 22 / 360)     # skin, paths, bark
    h = (h - green * 10 / 360 + blue * 14 / 360) % 1.0  # greens → fresh yellow-green, blue sky → lilac
    s *= 0.88 + 0.12 * pink - 0.28 * green - 0.18 * blue + 0.04 * warm  # pastel: calmer, pink kept
    v = min(1.0, v + 0.05 * pink + 0.02 * green)  # luminous blossoms
    r, g, b = colorsys.hsv_to_rgb(h, min(1.0, s), v)

    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    shadow = (1 - y) ** 1.7
    high = y ** 1.6
    r += 0.022 * shadow + 0.014 * high
    g += -0.006 * shadow + 0.002 * high
    b += 0.020 * shadow - 0.004 * high  # mauve shadows, warm-white highlights
    return tuple(min(1.0, max(0.0, c)) for c in (r, g, b))


def main(path: str) -> None:
    lines = ['TITLE "Copenhagen"', f"LUT_3D_SIZE {SIZE}", ""]
    step = 1 / (SIZE - 1)
    for bi in range(SIZE):
        for gi in range(SIZE):
            for ri in range(SIZE):  # red varies fastest (.cube convention)
                out = grade(ri * step, gi * step, bi * step)
                lines.append(" ".join(f"{c:.6f}" for c in out))
    with open(path, "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTSources/copenhagen_blossom.cube")
