#!/usr/bin/env python3
"""Generates ShotGuide/LUTSources/helsinki_blue.cube (33-point, Rec.709 in/out).

LUTBLU1031C (user): a cold look with the blue family emphasised — icy blue-white balance, crisp
contrast, blues and cyans richer and a touch deeper, warm colours (skin, wood, orange light) cooled
and quieted but not removed. Unlike Stockholm (dark day-for-night) or Santorini (airy, low contrast),
Helsinki keeps normal exposure and a clean, frosty feel.
Built from scratch (no third-party LUT), so it carries no licence terms.
"""
import colorsys
import math
import sys

SIZE = 33


def band(h: float, center: float, full: float, fade: float, s: float) -> float:
    d = abs((h - center / 360 + 0.5) % 1.0 - 0.5) * 360
    w = 1.0 if d <= full else (0.0 if d >= fade else 0.5 + 0.5 * math.cos((d - full) / (fade - full) * math.pi))
    return w * min(1.0, s * 4)


def shoulder(c: float, knee: float = 0.9) -> float:
    return c if c <= knee else knee + (1 - knee) * math.tanh((c - knee) / (1 - knee))


def grade(r: float, g: float, b: float):
    # Crisp, slightly cool contrast.
    r, g, b = (0.02 + 0.96 * min(1.0, max(0.0, c + 0.18 * c * (1 - c) * (2 * c - 1))) for c in (r, g, b))
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    blue = band(h, 220, 30, 65, s)
    cyan = band(h, 188, 18, 45, s)
    warm = band(h, 28, 35, 75, s)
    green = band(h, 105, 35, 65, s)
    h = (h + warm * 6 / 360 - blue * 4 / 360) % 1.0       # blues lean a little toward ultramarine
    s *= 1.0 + 0.50 * blue + 0.35 * cyan - 0.40 * warm - 0.20 * green   # greens quieter than Oslo
    s = s / (1 + max(0.0, s - 0.85) * 0.6)
    v *= 1.0 - 0.06 * blue
    r, g, b = colorsys.hsv_to_rgb(h, min(1.0, s), min(1.0, v))
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    shadow = (1 - y) ** 1.6
    high = y ** 1.8
    # Icy balance: blue shadows, cool blue-white highlights.
    r += -0.065 * shadow - 0.040 * high
    g += 0.006 * shadow + 0.008 * high
    b += 0.085 * shadow + 0.045 * high
    return tuple(min(1.0, max(0.0, shoulder(c))) for c in (r, g, b))


def main(path: str) -> None:
    lines = ['TITLE "Helsinki"', f"LUT_3D_SIZE {SIZE}", ""]
    step = 1 / (SIZE - 1)
    for bi in range(SIZE):
        for gi in range(SIZE):
            for ri in range(SIZE):
                lines.append(" ".join(f"{c:.6f}" for c in grade(ri * step, gi * step, bi * step)))
    with open(path, "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTSources/helsinki_blue.cube")
