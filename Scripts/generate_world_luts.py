#!/usr/bin/env python3
"""Generates twelve city looks into ShotGuide/LUTs (33-point, Rec.709 in/out). LUTWORLD1031.

Each look fills a gap the existing set did not cover (user: "make every combination we don't have,
each with its own character"). All are built from scratch — no third-party LUT data.

  reykjavik_mono      Reykjavik   true black & white, deep blacks, crisp contrast (red-filter tonality)
  istanbul_sepia      Istanbul    one-colour sepia print, warm brown shadows, cream paper highlights
  budapest_bleach     Budapest    bleach bypass: silvery, half-saturation, hard contrast, cool-neutral
  dublin_green        Dublin      grey picture with only greens kept (Berlin = warm, Helsinki = blue)
  santorini_airy      Santorini   high-key airy: bright, low contrast, clean slightly cool whites, soft pastels
  stockholm_night     Stockholm   day-for-night: dark, desaturated moonlight blue, highlights held down
  amsterdam_cross     Amsterdam   cross-processed slide film: yellow-green highlights, blue shadows, punchy
  bali_infrared       Bali        infrared false colour: foliage turns pink-white, sky deep teal-blue
  dubai_cyber         Dubai       cyberpunk: teal shadows, magenta highlights, neon cyan and pink pushed
  marrakech_desert    Marrakech   desert: terracotta and sand, creamy warm highlights, dusty muted blues
  lisbon_polaroid     Lisbon      instant film: lifted milky blacks, cyan shadows, warm yellow highlights
  barcelona_kodachrome Barcelona  vintage slide: dense rich reds and blues, deep shadows, warm neutral
"""
import colorsys
import math
import sys
from pathlib import Path

from lut_skin_guard import guard  # LUTSKIN1101D: selfie check — faces keep a believable colour

SIZE = 33


def shoulder(c: float, knee: float = 0.9) -> float:
    # LUTREAL1031: verified on the user's iPhone photos — a bright warm surface (yellow deck at sunset)
    # pushed one channel flat. Above the knee the curve rolls off instead of clipping.
    return c if c <= knee else knee + (1 - knee) * math.tanh((c - knee) / (1 - knee))


def clamp(x):
    return min(1.0, max(0.0, x))


def luma(r, g, b):
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def scurve(x, k):
    x = clamp(x)
    return clamp(x + k * x * (1 - x) * (2 * x - 1))


def band(h, center, full, fade, s=1.0):
    d = abs((h - center / 360 + 0.5) % 1.0 - 0.5) * 360
    w = 1.0 if d <= full else (0.0 if d >= fade else 0.5 + 0.5 * math.cos((d - full) / (fade - full) * math.pi))
    return w * min(1.0, s * 4)


def split(r, g, b, shadow_rgb, high_rgb, sp=1.7, hp=1.7):
    y = luma(r, g, b)
    sh, hi = (1 - y) ** sp, y ** hp
    return tuple(clamp(c + sh * s + hi * h) for c, s, h in zip((r, g, b), shadow_rgb, high_rgb))


def selective(r, g, b, weight_fn, grey_tint, keep=1.0):
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    w = weight_fn(h, s, v) * keep
    y = 0.035 + 0.93 * scurve(luma(r, g, b), 0.22)
    sh, hi = (1 - y) ** 1.6, y ** 2
    grey = [y + grey_tint[0] * sh + grey_tint[3] * hi, y + grey_tint[1] * sh + grey_tint[4] * hi,
            y + grey_tint[2] * sh + grey_tint[5] * hi]
    cr, cg, cb = colorsys.hsv_to_rgb(h, clamp(s * 1.12), clamp((0.035 + 0.93 * scurve(v, 0.22)) * 0.95))
    return tuple(clamp(gv * (1 - w) + c * w) for gv, c in zip(grey, (cr, cg, cb)))


def gate(s, v):
    return min(1.0, max(0.0, (s - 0.15) / 0.25)) * min(1.0, v / 0.2)


# --- looks -------------------------------------------------------------------------------------

def reykjavik(r, g, b):
    y = 0.40 * r + 0.50 * g + 0.10 * b           # red-filter weighting: darker skies, bright skin
    y = scurve(y ** 1.05, 0.38)
    y = 0.012 + 0.985 * y
    return (y, y, y)


def istanbul(r, g, b):
    y = 0.03 + 0.92 * scurve(luma(r, g, b), 0.18)
    sh, hi = (1 - y) ** 1.4, y ** 1.5
    return (clamp(y + 0.06 * sh + 0.035 * hi), clamp(y + 0.012 * sh + 0.012 * hi), clamp(y - 0.075 * sh - 0.055 * hi))


def budapest(r, g, b):
    y = luma(r, g, b)
    r, g, b = (clamp(y + (c - y) * 0.40) for c in (r, g, b))   # less than half the colour
    r, g, b = (scurve(c, 0.55) for c in (r, g, b))             # hard silver contrast
    return split(r, g, b, (-0.020, 0.0, 0.025), (-0.004, 0.004, 0.016))


def dublin(r, g, b):
    return selective(r, g, b, lambda h, s, v: band(h, 115, 34, 66) * gate(s, v),
                     (0.020, 0.018, -0.020, 0.018, 0.016, -0.026))   # LUTFINE1031: olive-grey base


def santorini(r, g, b):
    def t(c):
        c = clamp(c)
        c = c ** 0.78                       # lift everything
        return 0.10 + 0.89 * scurve(c, -0.18)   # low contrast, milky floor
    r, g, b = t(r), t(g), t(b)
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    r, g, b = colorsys.hsv_to_rgb(h, s * 0.55, v)   # LUTFINE1031: whiter and cooler than Copenhagen's pink
    return split(r, g, b, (-0.020, 0.0, 0.025), (-0.014, 0.0, 0.016))


def stockholm(r, g, b):
    y = luma(r, g, b)
    r, g, b = (y + (c - y) * 0.35 for c in (r, g, b))
    # LUTBRIGHT1101 (user: "too dark", twice): still a cool moonlit cast, but mid-grey now lands near 0.45.
    r, g, b = (clamp(c) ** 1.02 * 0.95 for c in (r, g, b))     # highlights still held a little below white
    return (clamp(r * 0.86 + 0.015), clamp(g * 0.96 + 0.022), clamp(shoulder(b * 1.10 + 0.045)))


def amsterdam(r, g, b):
    r = scurve(r ** 0.95, 0.30)
    g = scurve(g ** 0.92, 0.22)
    b = clamp(0.10 + 0.78 * scurve(b ** 1.05, -0.10))           # blue channel flattened, lifted
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    r, g, b = colorsys.hsv_to_rgb(h, clamp(s * 1.12), v)
    return split(r, g, b, (-0.03, 0.0, 0.05), (0.025, 0.038, -0.060))   # LUTNIGHT1031: softer yellow-green


def bali(r, g, b):
    # Aerochrome-style false colour (LUTFINE1031: hue-based, so the sky stays blue instead of purple):
    # foliage greens turn hot pink-magenta and brighten, reds and skin lean golden-orange,
    # blues deepen toward a dense cobalt, whites stay clean.
    r, g, b = (scurve(c, 0.20) for c in (r, g, b))
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    foliage = band(h, 110, 32, 58, s)   # LUTREAL1031: yellows (wood, sand) stay out
    # Only strong reds turn golden; skin (a pale, low-saturation orange-red) is left alone.
    red = band(h, 10, 20, 45, s) * min(1.0, max(0.0, (s - 0.50) / 0.20))
    blue = band(h, 210, 35, 70, s)
    target = 335 / 360
    dh = ((target - h + 0.5) % 1.0) - 0.5
    h = (h + foliage * dh + red * 22 / 360 + blue * 15 / 360) % 1.0
    s = clamp(s * (1 + 0.45 * foliage + 0.20 * red + 0.25 * blue))
    v = clamp(v * (1 + 0.30 * foliage - 0.12 * blue))
    r, g, b = colorsys.hsv_to_rgb(h, s, v)
    return split(r, g, b, (0.0, -0.005, 0.015), (0.010, 0.005, 0.0))


def dubai(r, g, b):
    r, g, b = (scurve(c, 0.30) for c in (r, g, b))
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    pink = band(h, 320, 25, 60, s)
    cyan = band(h, 190, 25, 60, s)
    # LUTNIGHT1031: only vivid oranges lean magenta — lamp-lit pavement (pale orange) stays put.
    warm = band(h, 40, 20, 50, s) * min(1.0, max(0.0, (s - 0.45) / 0.20))   # LUTREAL1031: reds stay red
    h = (h - warm * 30 / 360) % 1.0                              # oranges lean magenta-red
    s = clamp(s * (1.05 + 0.50 * pink + 0.50 * cyan - 0.15 * warm))   # LUTFINAL1031: stronger
    r, g, b = colorsys.hsv_to_rgb(h, s, v)
    return split(r, g, b, (-0.06, 0.04, 0.08), (0.050, -0.035, 0.040))   # LUTFINAL1031: teal/magenta split stronger


def marrakech(r, g, b):
    # LUTFINAL1031: desert medina — soft matte contrast (unlike neon Singapore's hard blacks), sun-bleached
    # cream highlights, terracotta-rose midtones, deep cobalt kept in the sky, greens dried to sand,
    # a cool hint in the shadows (unlike Quebec, which is warm all the way down).
    r, g, b = (0.06 + 0.90 * scurve(clamp(c), 0.06) for c in (r, g, b))
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    blue = band(h, 215, 30, 60, s)
    green = band(h, 110, 30, 60, s)
    terra = band(h, 15, 22, 45, s)
    skin = band(h, 22, 12, 26, s) * (1 - min(1.0, max(0.0, (s - 0.45) / 0.2)))
    h = (h - terra * 6 / 360 + blue * 8 / 360) % 1.0
    s = clamp(s * (0.95 + 0.40 * terra + 0.45 * blue - 0.65 * green - 0.25 * skin))
    v = clamp(v * (1 - 0.08 * blue))
    r, g, b = colorsys.hsv_to_rgb(h, s, v)
    y = luma(r, g, b)
    mid = 4 * y * (1 - y)
    r, g, b = r + 0.045 * mid, g - 0.010 * mid, b - 0.020 * mid      # terracotta-rose mids
    return tuple(shoulder(c) for c in split(r, g, b, (-0.020, 0.0, 0.030), (0.030, 0.025, -0.010), 1.8, 1.6))


def lisbon(r, g, b):
    r, g, b = (0.14 + 0.80 * scurve(c, 0.10) for c in (r, g, b))   # milky lifted blacks, soft whites
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    r, g, b = colorsys.hsv_to_rgb(h, s * 0.75, v)
    return split(r, g, b, (-0.050, 0.020, 0.055), (0.050, 0.045, -0.070), 1.5, 1.6)   # LUTFINE1031


def barcelona(r, g, b):
    r, g, b = (scurve(clamp(c) ** 1.18, 0.30) for c in (r, g, b))   # dense slide: deeper shadows
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    red = band(h, 2, 18, 40, s)
    blue = band(h, 222, 25, 55, s)
    yellow = band(h, 50, 18, 40, s)
    green = band(h, 120, 30, 60, s)
    s = clamp(s * (1.15 + 0.55 * red + 0.50 * blue + 0.25 * yellow - 0.20 * green))   # LUTFINE1031
    v = clamp(v * (1 - 0.05 * red - 0.06 * blue))
    r, g, b = colorsys.hsv_to_rgb(h, s, v)
    return split(r, g, b, (0.016, 0.004, -0.014), (0.045, 0.022, -0.050))


def maldives(r, g, b):
    # LUTFINAL1031: replaces the old CC0 "Teal Punch" (too close to the untouched picture). Velvia-style
    # vivid landscape — turquoise water, deep blue sky, lush greens, rich contrast; skin protected.
    r, g, b = (scurve(clamp(c) ** 1.08, 0.40) for c in (r, g, b))
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    aqua = band(h, 180, 25, 55, s)
    blue = band(h, 215, 25, 55, s)
    green = band(h, 115, 35, 65, s)
    skin = band(h, 22, 14, 30, s) * (1 - min(1.0, max(0.0, (s - 0.45) / 0.2)))
    h = (h + blue * 6 / 360 - aqua * 6 / 360) % 1.0
    s = clamp(s * (1.35 + 0.50 * aqua + 0.40 * blue + 0.35 * green - 0.40 * skin))
    v = clamp(v * (1 - 0.05 * blue + 0.04 * aqua))
    r, g, b = colorsys.hsv_to_rgb(h, s, v)
    return tuple(shoulder(c) for c in split(r, g, b, (-0.010, 0.0, 0.015), (0.010, 0.006, -0.010)))


def vienna(r, g, b):
    # LUTFINAL1031: replaces the old CC0 "Emerald Film". Duotone — the picture becomes two colours,
    # deep navy in the shadows to warm apricot-cream in the highlights (a look the set did not have).
    y = scurve(luma(r, g, b), 0.20)
    lo, mid, hi = (0.06, 0.08, 0.20), (0.55, 0.42, 0.40), (1.00, 0.90, 0.76)
    if y < 0.5:
        t = y / 0.5
        c = [a + (m - a) * t for a, m in zip(lo, mid)]
    else:
        t = (y - 0.5) / 0.5
        c = [m + (h - m) * t for m, h in zip(mid, hi)]
    return tuple(clamp(x) for x in c)


LOOKS = [
    ("reykjavik_mono", "Reykjavik", reykjavik),
    ("istanbul_sepia", "Istanbul", istanbul),
    ("budapest_bleach", "Budapest", budapest),
    ("dublin_green", "Dublin", dublin),
    ("santorini_airy", "Santorini", santorini),
    ("stockholm_night", "Stockholm", stockholm),
    ("amsterdam_cross", "Amsterdam", lambda r, g, b: tuple(map(shoulder, amsterdam(r, g, b)))),
    ("bali_infrared", "Bali", lambda r, g, b: tuple(map(shoulder, bali(r, g, b)))),
    ("dubai_cyber", "Dubai", guard(lambda r, g, b: tuple(map(shoulder, dubai(r, g, b))))),
    ("marrakech_desert", "Marrakech", marrakech),
    ("lisbon_polaroid", "Lisbon", lisbon),
    ("barcelona_kodachrome", "Barcelona", guard(barcelona)),
    ("maldives_vivid", "Maldives", guard(maldives)),
    ("vienna_duotone", "Vienna", vienna),
]


def write(path, title, fn):
    lines = [f'TITLE "{title}"', f"LUT_3D_SIZE {SIZE}", ""]
    step = 1 / (SIZE - 1)
    for bi in range(SIZE):
        for gi in range(SIZE):
            for ri in range(SIZE):
                lines.append(" ".join(f"{c:.6f}" for c in fn(ri * step, gi * step, bi * step)))
    Path(path).write_text("\n".join(lines) + "\n")


def main(directory: str) -> None:
    for file, title, fn in LOOKS:
        write(Path(directory) / f"{file}.cube", title, fn)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTSources")
