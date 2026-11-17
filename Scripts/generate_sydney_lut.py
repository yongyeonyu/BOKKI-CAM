#!/usr/bin/env python3
"""Generates ShotGuide/LUTSources/sydney_print.cube (33-point, Rec.709 in/out).

LUTPRINT1101 (user reference: screen-printed city posters — Sydney, Tokyo, Seoul, New York): a
limited-ink print. Bright areas become warm paper, deep areas a teal-navy ink, and colours collapse
onto a few inks picked by hue (coral, ochre, forest green, harbour blue). Ink density follows the
brightness, so mid-tones read as the ink thinned on paper. Ink colours were sampled from the posters.
Built from scratch (no third-party LUT), so it carries no licence terms.
"""
import colorsys
import math
import sys

SIZE = 33

PAPER = (0.975, 0.965, 0.945)
NAVY = (0.075, 0.205, 0.315)
INKS = (  # hue centre (deg), ink
    (12, (0.925, 0.430, 0.320)),    # coral: reds, oranges, skin
    (50, (0.920, 0.735, 0.330)),    # ochre: yellows
    (115, (0.215, 0.445, 0.320)),   # forest green
    (210, (0.290, 0.510, 0.720)),   # harbour blue: cyan and blue
    (300, (0.560, 0.360, 0.520)),   # plum: purples and magentas (rare in the posters)
)


def smooth(x: float, a: float, b: float) -> float:
    t = min(1.0, max(0.0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)


def hue_ink(h: float):
    # Blend the two nearest inks around the hue circle so hue changes never band.
    deg = h * 360
    weights = []
    for centre, ink in INKS:
        d = abs((deg - centre + 180) % 360 - 180)
        weights.append((max(0.0, 1 - d / 70) ** 2, ink))
    total = sum(w for w, _ in weights) or 1.0
    return tuple(sum(w * ink[i] for w, ink in weights) / total for i in range(3))


def mix(a, b, t):
    return tuple(x + (y - x) * t for x, y in zip(a, b))


def grade(r: float, g: float, b: float):
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    # LUTPRINT1101C (user: grey/beige walls printed orange): colour is judged by absolute chroma
    # (max − min), not HSV saturation, which grows as a beige wall darkens. Beige ≈ 0.12, skin, grass
    # and sky ≥ 0.25.
    chroma = smooth(s * v, 0.12, 0.26)
    ink = mix(NAVY, hue_ink(h), chroma)
    # Deep tones print as solid navy whatever their hue.
    ink = mix(ink, NAVY, 1 - smooth(y, 0.10, 0.34))
    # Ink coverage falls with brightness; colours keep more ink than greys so they read as colour.
    coverage = 1 - smooth(y, 0.16, 0.86)
    # LUTPRINT1101B (user selfie): faces printed as a flat coral mask. Skin keeps the tonal ink
    # coverage only, so it reads as coral thinned on paper with its own shading.
    d = abs((h * 360 - 22 + 180) % 360 - 180)
    skin = (1 - smooth(d, 14, 26)) * (1 - smooth(s, 0.55, 0.70))
    coverage = max(coverage, chroma * 0.90 * (1 - 0.75 * skin) * (1 - smooth(y, 0.80, 0.97)))
    return tuple(min(1.0, max(0.0, c)) for c in mix(PAPER, ink, coverage))


def main(path: str) -> None:
    lines = ['TITLE "Sydney"', f"LUT_3D_SIZE {SIZE}", ""]
    step = 1 / (SIZE - 1)
    for bi in range(SIZE):
        for gi in range(SIZE):
            for ri in range(SIZE):
                lines.append(" ".join(f"{c:.6f}" for c in grade(ri * step, gi * step, bi * step)))
    with open(path, "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTSources/sydney_print.cube")
