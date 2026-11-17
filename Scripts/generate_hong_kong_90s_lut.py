#!/usr/bin/env python3
"""Generates the two Hong Kong looks (33-point, Rec.709 in/out) into ShotGuide/LUTSources/.

LUTHK1031c (user: "기존 홍콩 lut도 괜찮았는데 1/2로 나누자"):
  hong_kong_90s.cube     "Hong Kong" — the 1990s film look (Chungking Express / Fallen Angels era):
                         a fluorescent green cast through shadows and mids, neon reds, blues muted to teal,
                         milky black (LUTHK1031 / LUTDIST1031).
  hong_kong_street.cube  "Tokyo" (renamed by the user: Hong Kong 2 → Japan → Tokyo, LUTCITY1031) — today's street look from the user's reference (Threads @idler.bin,
                         Hong Kong wedding street set): a red–teal duotone, other hues muted, warm-brown
                         shadows, matte black (LUTHK1031b).
Built from scratch (no third-party LUT), so they carry no licence terms.
"""
import colorsys
import math
import os
import sys

from lut_skin_guard import guard  # LUTSKIN1101D: selfie check — faces keep a believable colour

SIZE = 33


def hue_weight(h: float, chroma: float, center: float, width: float) -> float:
    # LUTDIST1031: near-grey colours have an unstable hue, so hue-specific changes fade out with low
    # saturation; otherwise neighbouring grey lattice points get different tweaks and gradients band.
    d = abs((h - center + 0.5) % 1.0 - 0.5)
    base = math.cos(min(1.0, d / width) * math.pi / 2) if d < width else 0.0
    return base * min(1.0, chroma * 4)


HUE_POINTS = [(0, 0), (25, 24), (45, 34), (60, 44), (75, 80), (90, 125), (120, 160), (150, 172), (180, 177),
              (210, 183), (240, 196), (270, 255), (300, 305), (330, 338), (360, 360)]


def hue_map(degrees: float) -> float:
    for (x0, y0), (x1, y1) in zip(HUE_POINTS, HUE_POINTS[1:]):
        if degrees <= x1:
            return y0 + (y1 - y0) * (degrees - x0) / (x1 - x0)
    return degrees


def s_curve(x: float, amount: float, black: float, white: float) -> float:
    s = x + amount * x * (1 - x) * (2 * x - 1)
    return black + (white - black) * min(1.0, max(0.0, s))


def film(r: float, g: float, b: float):
    # Hong Kong: owns hue — a green cast through shadows and mids; mid contrast, milky black.
    r, g, b = (s_curve(c, 0.55, 0.035, 0.975) for c in (r, g, b))
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    red = hue_weight(h, s, 5 / 360, 30 / 360)        # neon signs, lipstick, taxis
    amber = hue_weight(h, s, 38 / 360, 22 / 360)     # tungsten, skin
    green = hue_weight(h, s, 130 / 360, 50 / 360)    # fluorescent tubes
    blue = hue_weight(h, s, 215 / 360, 45 / 360)     # night sky, shirts
    magenta = hue_weight(h, s, 320 / 360, 35 / 360)
    h = (h - blue * 22 / 360 + magenta * 18 / 360 + green * 10 / 360) % 1.0  # blue → teal, magenta → red
    s *= 0.95 + 0.40 * red + 0.10 * amber + 0.15 * green - 0.30 * blue - 0.20 * magenta
    v *= 1.0 - 0.10 * blue
    r, g, b = colorsys.hsv_to_rgb(h, min(1.0, s), v)
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    shadow = (1 - y) ** 1.4
    mid = 4 * y * (1 - y)
    high = y ** 1.8
    r += -0.050 * shadow - 0.035 * mid + 0.030 * high
    g += 0.045 * shadow + 0.060 * mid + 0.030 * high
    b += 0.000 * shadow - 0.030 * mid - 0.060 * high
    return r, g, b


def street(r: float, g: float, b: float):
    # Tokyo: red–teal duotone. Firm S-curve, black lifted just enough to look matte.
    r, g, b = (s_curve(c, 0.95, 0.03, 0.97) for c in (r, g, b))
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    chroma = min(1.0, s * 4)
    # Monotonic hue map (no hue order flips, so gradients stay smooth): greens and blues collapse onto one
    # aqua-teal, yellow leans orange, magenta leans red; red and skin stay put.
    mapped = hue_map(h * 360) / 360
    h = (h + chroma * (((mapped - h + 0.5) % 1.0) - 0.5)) % 1.0
    red = hue_weight(h, s, 354 / 360, 18 / 360)
    teal = hue_weight(h, s, 176 / 360, 32 / 360)
    skin = hue_weight(h, s, 24 / 360, 16 / 360)
    # LUTHK1031d (user: "특색이 부족"): harder duotone — other hues near-muted, red and teal pushed further,
    # red darkened to a deep tram red, teal kept luminous.
    # LUTHK1031e (user: lips and glasses reflections went deep red at 100%): the red boost is for colours
    # that are already strong red (trams, taxis, signs); pale pinks — lips, skin reflections, lens coating —
    # stay close to their own saturation.
    strong = min(1.0, max(0.0, (s - 0.40) / 0.30))
    s *= 0.50 + (0.30 + 0.45 * strong) * red + 0.95 * teal + 0.35 * skin
    v *= 1.0 - 0.14 * red * strong + 0.04 * teal
    r, g, b = colorsys.hsv_to_rgb(h, min(1.0, s), v)
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    shadow = (1 - y) ** 2.0
    mid = 4 * y * (1 - y)
    high = y ** 2.0
    # Warm-brown shadows, neutral mids, slightly warm highlights.
    r += 0.030 * shadow - 0.010 * mid + 0.035 * high
    g += 0.010 * shadow + 0.008 * mid + 0.018 * high
    b += -0.015 * shadow + 0.006 * mid - 0.040 * high
    return r, g, b


LOOKS = {
    "hong_kong_90s": ("Hong Kong", guard(film)),
    "hong_kong_street": ("Tokyo", street),
}


def write(path: str, title: str, grade) -> None:
    lines = [f'TITLE "{title}"', f"LUT_3D_SIZE {SIZE}", ""]
    step = 1 / (SIZE - 1)
    for bi in range(SIZE):
        for gi in range(SIZE):
            for ri in range(SIZE):  # red varies fastest (.cube convention)
                out = grade(ri * step, gi * step, bi * step)
                lines.append(" ".join(f"{min(1.0, max(0.0, c)):.6f}" for c in out))
    with open(path, "w") as handle:
        handle.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    directory = sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTSources"
    for file, (title, grade) in LOOKS.items():
        write(os.path.join(directory, f"{file}.cube"), title, grade)
