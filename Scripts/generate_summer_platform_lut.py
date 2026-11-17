#!/usr/bin/env python3
"""Generates ShotGuide/LUTSources/summer_platform.cube (33-point, Rec.709 in/out).

LUTSUM1031: a warm summer-afternoon film look — teal shadows, orange highlights,
deep cyan-blue skies, olive-muted greens, punchy midtone contrast with a slightly
lifted black. Built from scratch (no third-party LUT), so it carries no licence terms.
"""
import colorsys
import math
import sys

SIZE = 33


def shoulder(c: float, knee: float = 0.9) -> float:
    # LUTREAL1031: verified on the user's iPhone photos — a bright warm surface (yellow deck at sunset)
    # pushed one channel flat. Above the knee the curve rolls off instead of clipping.
    return c if c <= knee else knee + (1 - knee) * math.tanh((c - knee) / (1 - knee))


def contrast(x: float) -> float:
    # LUTDIST1031: this look owns brightness — midtones lifted (gamma), soft contrast, milky lifted black,
    # highlights rolled off so the frame reads bright and airy.
    x = min(1.0, max(0.0, x)) ** 0.78
    s = x + 0.18 * x * (1 - x) * (2 * x - 1)
    return 0.07 + 0.92 * min(1.0, max(0.0, s))


def hue_weight(h: float, chroma: float, center: float, width: float) -> float:
    # LUTDIST1031: near-grey colours have an unstable hue, so hue-specific changes fade out with low
    # saturation; otherwise neighbouring grey lattice points get different tweaks and gradients band.
    d = abs((h - center + 0.5) % 1.0 - 0.5)
    base = math.cos(min(1.0, d / width) * math.pi / 2) if d < width else 0.0
    return base * min(1.0, chroma * 4)


def grade(r: float, g: float, b: float):
    r, g, b = contrast(r), contrast(g), contrast(b)

    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    blue = hue_weight(h, s, 205 / 360, 40 / 360)    # sky, shade, train livery
    green = hue_weight(h, s, 105 / 360, 45 / 360)   # foliage
    warm = hue_weight(h, s, 30 / 360, 25 / 360)     # skin, sunlit wood
    h = (h - green * 14 / 360 - blue * 8 / 360) % 1.0  # greens → olive, blues → cyan
    s *= 1.15 + 0.55 * blue - 0.15 * green + 0.10 * warm
    v *= 1.0 - 0.02 * blue  # deeper skies
    r, g, b = colorsys.hsv_to_rgb(h, min(1.0, s), v)

    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    shadow = (1 - y) ** 1.6
    high = y ** 1.5
    r += -0.040 * shadow + 0.045 * high
    g += 0.012 * shadow + 0.014 * high
    b += 0.040 * shadow - 0.045 * high
    return tuple(min(1.0, max(0.0, shoulder(c))) for c in (r, g, b))


def main(path: str) -> None:
    lines = ['TITLE "Seoul"', f"LUT_3D_SIZE {SIZE}", ""]
    step = 1 / (SIZE - 1)
    for bi in range(SIZE):
        for gi in range(SIZE):
            for ri in range(SIZE):  # red varies fastest (.cube convention)
                out = grade(ri * step, gi * step, bi * step)
                lines.append(" ".join(f"{c:.6f}" for c in out))
    with open(path, "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTSources/summer_platform.cube")
