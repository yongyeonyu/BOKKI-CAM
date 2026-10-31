#!/usr/bin/env python3
"""Generates ShotGuide/LUTs/berlin_gray.cube (33-point, Rec.709 in/out).

LUTGRAY1031D (user): only red, blue, green and yellow keep their colour; everything else — orange,
cyan, magenta, purple, skin — goes to neutral grey (LUTGRAY1031E).
Helsinki is the exact opposite. Built from scratch (no third-party LUT), so it carries no licence terms.
"""
import colorsys
import math
import sys

SIZE = 33
# LUTGRAY1031D (user): the four primaries Berlin keeps and Helsinki drops — centre hue, full width, fade.
PRIMARIES = ((0, 12, 26), (55, 10, 22), (105, 28, 48), (225, 18, 36))  # green reaches real grass (yellow-green)


def tone(x: float) -> float:
    x = min(1.0, max(0.0, x))
    s = x + 0.22 * x * (1 - x) * (2 * x - 1)
    return 0.035 + 0.93 * min(1.0, max(0.0, s))


def band(h: float, center: float, full: float, fade: float) -> float:
    d = abs((h - center / 360 + 0.5) % 1.0 - 0.5) * 360
    if d <= full:
        return 1.0
    if d >= fade:
        return 0.0
    return 0.5 + 0.5 * math.cos((d - full) / (fade - full) * math.pi)


def primary_weight(h: float) -> float:
    return max(band(h, c, f, d) for c, f, d in PRIMARIES)


def colour_gate(s: float, v: float) -> float:
    # Near-greys and deep shadows have an unstable hue; they always stay grey so nothing speckles.
    return min(1.0, max(0.0, (s - 0.12) / 0.22)) * min(1.0, v / 0.18)


def skin_weight(h: float, s: float, v: float) -> float:
    # LUTSKIN1101 (user): faces turned half skin, half grey because skin sits on the red band's fade.
    # Only the narrow skin range keeps colour — orange-red hue 10–34°, saturation 0.18–0.52, lit (v > 0.35).
    # LUTSKIN1101B (user: "Berlin became a plain picture"): the first, wider range kept wood, walls and warm
    # light in colour too, so it was narrowed to this window.
    sat = min(1.0, max(0.0, (s - 0.18) / 0.08)) * min(1.0, max(0.0, (0.52 - s) / 0.08))
    return band(h, 22, 6, 12) * sat * min(1.0, max(0.0, (v - 0.35) / 0.15))


def grade_with(keep, grey_tint, keep_skin=False):
    def grade(r: float, g: float, b: float):
        h, s, v = colorsys.rgb_to_hsv(r, g, b)
        w = keep(h) * colour_gate(s, v)
        if keep_skin:
            k = skin_weight(h, s, v)
            if k > 0:
                # Skin is not boosted like the primaries: natural saturation, same tone curve.
                sr, sg, sb = colorsys.hsv_to_rgb(h, s * 0.85, min(1.0, tone(v) * 0.96))
                base = grade_plain(r, g, b, h, s, v, w)
                return tuple(min(1.0, max(0.0, c0 * (1 - k) + c1 * k))
                             for c0, c1 in zip(base, (sr, sg, sb)))
        return grade_plain(r, g, b, h, s, v, w)

    def grade_plain(r, g, b, h, s, v, w):
        y = tone(0.2126 * r + 0.7152 * g + 0.0722 * b)
        sh, hi = (1 - y) ** 1.6, y ** 2
        grey = [y + grey_tint[0] * sh + grey_tint[3] * hi, y + grey_tint[1] * sh + grey_tint[4] * hi,
                y + grey_tint[2] * sh + grey_tint[5] * hi]
        cr, cg, cb = colorsys.hsv_to_rgb(h, min(1.0, s * 1.12), min(1.0, tone(v) * 0.96))
        return tuple(min(1.0, max(0.0, gv * (1 - w) + c * w)) for gv, c in zip(grey, (cr, cg, cb)))
    return grade


def write(path: str, title: str, grade) -> None:
    lines = [f'TITLE "{title}"', f"LUT_3D_SIZE {SIZE}", ""]
    step = 1 / (SIZE - 1)
    for bi in range(SIZE):
        for gi in range(SIZE):
            for ri in range(SIZE):
                lines.append(" ".join(f"{c:.6f}" for c in grade(ri * step, gi * step, bi * step)))
    with open(path, "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    write(sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTs/berlin_gray.cube", "Berlin",
          grade_with(primary_weight, (0.0, 0.0, 0.0, 0.0, 0.0, 0.0),   # LUTGRAY1031E: neutral grey
                     keep_skin=True))
