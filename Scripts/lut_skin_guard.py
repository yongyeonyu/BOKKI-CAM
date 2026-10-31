"""LUTSKIN1101D: keeps faces believable under strongly tinted city looks.

Verified on the user's selfie: Barcelona, Singapore, Quebec and Maldives turned skin deep orange, Dubai
pink and Hanoi olive. `guard` wraps a look's grade function: for input colours in the skin range
(orange-red hue, moderate saturation, lit) the look keeps its tone and brightness, but its hue may move
skin only a few degrees and its saturation is capped near the original. Everything else is untouched.
"""
import colorsys
import math


def _band(h: float, center: float, full: float, fade: float) -> float:
    d = abs((h - center / 360 + 0.5) % 1.0 - 0.5) * 360
    if d <= full:
        return 1.0
    if d >= fade:
        return 0.0
    return 0.5 + 0.5 * math.cos((d - full) / (fade - full) * math.pi)


def skin_weight(h: float, s: float, v: float) -> float:
    # Hue 0–44°, saturation 0.10–0.62 (vivid orange wood and clothing stay out), not in deep shadow.
    sat = min(1.0, max(0.0, (s - 0.10) / 0.10)) * min(1.0, max(0.0, (0.62 - s) / 0.10))
    return _band(h, 22, 12, 22) * sat * min(1.0, max(0.0, (v - 0.15) / 0.20))


def guard(fn, sat_gain: float = 1.15, hue_shift: float = 8.0, strength: float = 1.0):
    def graded(r: float, g: float, b: float):
        out = fn(r, g, b)
        hs, ss, vs = colorsys.rgb_to_hsv(r, g, b)
        w = skin_weight(hs, ss, vs) * strength
        if w <= 0:
            return out
        ho, so, vo = colorsys.rgb_to_hsv(*(min(1.0, max(0.0, c)) for c in out))
        dh = ((ho - hs + 0.5) % 1.0) - 0.5
        dh = max(-hue_shift / 360, min(hue_shift / 360, dh))
        target = colorsys.hsv_to_rgb((hs + dh) % 1.0, min(so, ss * sat_gain), vo)
        return tuple(min(1.0, max(0.0, o * (1 - w) + t * w)) for o, t in zip(out, target))
    return graded
