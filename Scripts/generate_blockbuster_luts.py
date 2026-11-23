#!/usr/bin/env python3
"""Generates two blockbuster looks (33-point, Rec.709 in/out) into ShotGuide/LUTSources/.

LUTBB1031 (user: "마블 스타일 / 캐리비안의 해적"). Product names are trademarks, so the
filters carry generic names. Both are built from scratch (no third-party LUT data).

  hero_cinema.cube  "Los Angeles" (was "Hero Cinema")  — superhero-franchise look: clean, slightly flat with a
                    lifted black (no pure black), mild teal shadows / warm skin, neutral
                    highlights, moderate saturation.
  pirate_gold.cube  "Paris" (was "Pirate Gold")  — swashbuckler look: golden amber mids and highlights,
                    deep olive-teal shadows, rich contrast, sea and sky pulled to teal and
                    muted, warm saturation kept.
"""
import colorsys
import math
import os
import sys

SIZE = 33


def shoulder(c: float, knee: float = 0.9) -> float:
    # LUTREAL1031: verified on the user's iPhone photos — a bright warm surface (yellow deck at sunset)
    # pushed one channel flat. Above the knee the curve rolls off instead of clipping.
    return c if c <= knee else knee + (1 - knee) * math.tanh((c - knee) / (1 - knee))


def hue_weight(h: float, chroma: float, center: float, width: float) -> float:
    # LUTDIST1031: near-grey colours have an unstable hue, so hue-specific changes fade out with low
    # saturation; otherwise neighbouring grey lattice points get different tweaks and gradients band.
    d = abs((h - center + 0.5) % 1.0 - 0.5)
    base = math.cos(min(1.0, d / width) * math.pi / 2) if d < width else 0.0
    return base * min(1.0, chroma * 4)


def s_curve(x: float, amount: float, black: float, white: float) -> float:
    s = x + amount * x * (1 - x) * (2 * x - 1)
    return black + (white - black) * min(1.0, max(0.0, s))


def hero(r: float, g: float, b: float):
    # LUTDIST1031: this look owns contrast. LUTBB1031b (user: darker darks, brighter brights): deep shadows and bright, clean highlights
    # with a cinema S-curve; teal shadows, warm skin, neutral highlights.
    r, g, b = (s_curve(c, 0.85, 0.008, 1.0) for c in (r, g, b))
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    skin = hue_weight(h, s, 25 / 360, 25 / 360)
    blue = hue_weight(h, s, 210 / 360, 45 / 360)
    green = hue_weight(h, s, 110 / 360, 45 / 360)
    h = (h - blue * 8 / 360 - green * 10 / 360) % 1.0
    s *= 0.95 + 0.16 * skin + 0.12 * blue - 0.15 * green
    r, g, b = colorsys.hsv_to_rgb(h, min(1.0, s), v)
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    shadow = (1 - y) ** 2.5
    mid = 4 * y * (1 - y)
    high = y ** 3.0
    r += -0.028 * shadow + 0.022 * mid + 0.010 * high
    g += 0.006 * shadow + 0.004 * mid + 0.008 * high
    b += 0.034 * shadow - 0.022 * mid + 0.004 * high
    return shoulder(r), shoulder(g), shoulder(b)


def pirate(r: float, g: float, b: float):
    # LUTBB1031b (user: too close to the Hanoi look): no green cast. Stormy steel-blue shadows, sun-bleached
    # brown-gold midtones, crimson kept but darkened, foliage bleached toward khaki, overall saturation down,
    # crushed deep blacks.
    r, g, b = (s_curve(c, 0.80, 0.0, 0.96) for c in (r, g, b))
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    warm = hue_weight(h, s, 32 / 360, 35 / 360)      # skin, wood, candle, sunset
    red = hue_weight(h, s, 355 / 360, 25 / 360)      # crimson coats, flags
    blue = hue_weight(h, s, 205 / 360, 50 / 360)     # sea, sky
    green = hue_weight(h, s, 110 / 360, 55 / 360)    # jungle
    h = (h - green * 40 / 360 - blue * 6 / 360) % 1.0  # foliage → khaki
    # LUTDIST1031: this look owns saturation — everything bleached toward a gold sepia, only warm and crimson
    # keep some colour.
    s *= 0.42 + 0.25 * warm + 0.25 * red - 0.15 * green - 0.15 * blue
    v *= 1.0 - 0.12 * red - 0.08 * green
    r, g, b = colorsys.hsv_to_rgb(h, min(1.0, s), v)
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    # Blend 35% toward a gold sepia ramp of the same luminance.
    sepia = (min(1.0, y * 1.10 + 0.02), y * 0.95, y * 0.70)
    r, g, b = (0.65 * c + 0.35 * t for c, t in zip((r, g, b), sepia))
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    shadow = (1 - y) ** 1.8
    mid = 4 * y * (1 - y)
    high = y ** 1.6
    r += -0.030 * shadow + 0.045 * mid + 0.030 * high
    g += -0.004 * shadow + 0.020 * mid + 0.018 * high
    b += 0.040 * shadow - 0.050 * mid - 0.055 * high
    return shoulder(r), shoulder(g), shoulder(b)


LOOKS = {
    "hero_cinema": ("Los Angeles", hero),  # LUTCITY1031: was "Hero Cinema", then "USA"
    "pirate_gold": ("Paris", pirate),  # LUTCITY1031: was "Pirate Gold", then "France"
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
