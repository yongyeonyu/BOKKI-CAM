#!/usr/bin/env python3
"""Generates ShotGuide/LUTSources/oslo_fjord.cube (33-point, Rec.709 in/out).

LUTNOR1031: Norway fjord look, tuned on Google image references for "norway fjord green landscape":
saturated emerald and yellow-green slopes, jade-turquoise water, soft cool overcast sky, cold teal
shadows with gentle contrast. Green is the emphasised colour; skin tones are left alone.
Built from scratch (no third-party LUT), so it carries no licence terms.
"""
import colorsys
import math
import sys

SIZE = 33
# LUTNOR1031B (user): "stronger" — every grading term below is scaled by this factor.
STRENGTH = 2.1  # LUTFINE1031: further from the untouched picture


def contrast(x: float) -> float:
    # Soft, slightly lifted curve: overcast Nordic light, no crushed blacks.
    x = min(1.0, max(0.0, x))
    s = x + 0.10 * STRENGTH * x * (1 - x) * (2 * x - 1)
    return 0.025 + 0.965 * min(1.0, max(0.0, s))


def hue_weight(h: float, chroma: float, center: float, width: float) -> float:
    # Near-grey colours have an unstable hue, so hue-specific changes fade out with low saturation;
    # otherwise neighbouring grey lattice points get different tweaks and gradients band.
    d = abs((h - center + 0.5) % 1.0 - 0.5)
    base = math.cos(min(1.0, d / width) * math.pi / 2) if d < width else 0.0
    return base * min(1.0, chroma * 4)


def grade(r: float, g: float, b: float):
    r, g, b = contrast(r), contrast(g), contrast(b)

    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    green = hue_weight(h, s, 115 / 360, 50 / 360)   # slopes, forest, grass
    yellow = hue_weight(h, s, 75 / 360, 18 / 360)   # sunlit grass: pulled toward green (LUTREAL1031: not wood/sand)
    aqua = hue_weight(h, s, 172 / 360, 22 / 360)    # glacial water
    blue = hue_weight(h, s, 215 / 360, 35 / 360)    # sky, deep water
    warm = hue_weight(h, s, 28 / 360, 22 / 360)     # skin, rock, wood
    k = STRENGTH
    # Hue moves only a little more than before: a larger yellow→green turn folds neighbouring hues
    # onto each other and shows as a band between yellow and green.
    h = (h + 1.15 * (yellow * 20 / 360 + green * 4 / 360 - blue * 6 / 360)) % 1.0  # yellow-green → emerald
    s *= 1.0 + k * (0.30 * green + 0.22 * yellow + 0.28 * aqua - 0.22 * blue - 0.05 * warm)
    s = s / (1 + max(0.0, s - 0.75) * 0.6)  # soft knee: saturated greens keep detail instead of clipping
    v *= 1.0 + k * (-0.05 * green + 0.02 * aqua - 0.03 * blue)  # deeper greens, glowing water
    r, g, b = colorsys.hsv_to_rgb(h, min(1.0, s), min(1.0, v))

    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    shadow = (1 - y) ** 1.7
    high = y ** 1.6
    r += STRENGTH * (-0.034 * shadow - 0.012 * high)
    g += STRENGTH * (0.010 * shadow + 0.004 * high)
    b += STRENGTH * (0.038 * shadow + 0.016 * high)
    return tuple(min(1.0, max(0.0, c)) for c in (r, g, b))


def main(path: str) -> None:
    lines = ['TITLE "Oslo"', f"LUT_3D_SIZE {SIZE}", ""]
    step = 1 / (SIZE - 1)
    for bi in range(SIZE):
        for gi in range(SIZE):
            for ri in range(SIZE):  # red varies fastest (.cube convention)
                out = grade(ri * step, gi * step, bi * step)
                lines.append(" ".join(f"{c:.6f}" for c in out))
    with open(path, "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTSources/oslo_fjord.cube")
