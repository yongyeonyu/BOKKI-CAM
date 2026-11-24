#!/usr/bin/env python3
"""STORESHOT1124: App Store screenshots for BOKKI CAM. A real device capture (1320x2868) gets its viewfinder replaced by a
scenery photo (the app's own controls, grid and horizon lines are kept), then a localized caption goes above it.

  python3 Scripts/store_shots_cam.py scene <capture.png> <scenery.jpg> <out.png> [x_center 0..1]
  python3 Scripts/store_shots_cam.py shot <scene.png> <caption-key> <out dir> [locale ...]

Viewfinder rectangle, thumbnail and system-indicator areas are for the iPhone 18 Pro Max capture size.
"""
import json, os, sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageChops

HERE = os.path.dirname(os.path.abspath(__file__))
W, H = 1290, 2796
VF = (0, 528, 1320, 2281)               # viewfinder rectangle in the capture
THUMB = (65, 2600, 222, 2757)           # last-photo thumbnail circle bounding box
GEAR = (1172, 2137, 1304, 2269)         # bottom-right panel button disc
BLANK = [(1000, 30, 1320, 178), (650, 70, 700, 125), (0, 480, 170, 527)]
TOPGEAR = (1215, 55, 1295, 130)   # system ring and camera indicator at the top
SF = "/System/Library/Fonts/SFNS.ttf"
FONTS = {"ko": ("/System/Library/Fonts/AppleSDGothicNeo.ttc", 6), "cjk": ("/Library/Fonts/Arial Unicode.ttf", None),
         "th": ("/Library/Fonts/Arial Unicode.ttf", None), "ar": ("/Library/Fonts/Arial Unicode.ttf", None),
         "hi": ("/System/Library/Fonts/Supplemental/Devanagari Sangam MN.ttc", 1)}
SCRIPT = {"ko": "ko", "ja": "cjk", "zh-Hans": "cjk", "zh-Hant": "cjk", "th": "th", "ar-SA": "ar", "hi": "hi"}
CJK = {"ja", "zh-Hans", "zh-Hant", "ko"}


def cover(photo, size, cx=0.5):
    w, h = size
    s = max(w / photo.width, h / photo.height)
    p = photo.resize((round(photo.width * s), round(photo.height * s)), Image.LANCZOS)
    x = min(max(round(p.width * cx - w / 2), 0), p.width - w)
    return p.crop((x, 0, x + w, h))


def scene(capture, scenery, out, cx=0.5, redraw_only=False):
    cap = Image.open(capture).convert("RGB")
    x0, y0, x1, y1 = VF
    region = cap.crop(VF)
    photo = cover(Image.open(scenery).convert("RGB"), (x1 - x0, y1 - y0), cx)
    # overlay pixels (iOS blue / green / yellow horizon marks) are kept
    px = region.load()
    mask = Image.new("L", region.size, 0)
    mp = mask.load()
    for y in range(region.height):
        for x in range(region.width):
            r, g, b = px[x, y]
            blue = b > 200 and r < 70 and 90 < g < 175
            green = g > 170 and r < 90 and b < 110
            yellow = r > 230 and g > 180 and b < 60
            if blue or green or yellow:
                mp[x, y] = 255
    mask = mask.filter(ImageFilter.MaxFilter(3))
    comp = photo.copy()
    if not redraw_only:
        comp.paste(region, (0, 0), mask)
    # the horizon cross is re-drawn solid: its thin lines blend with the old scene and would show gaps over the new one
    box = mask.getbbox()
    if box:
        bx0, by0, bx1, by1 = box
        cols = [sum(1 for y in range(by0, by1) if mp[x, y]) for x in range(bx0, bx1)]
        rows = [sum(1 for x in range(bx0, bx1) if mp[x, y]) for y in range(by0, by1)]
        xc, yc = bx0 + cols.index(max(cols)), by0 + rows.index(max(rows))
        samples = sorted((px[x, y] for x in range(bx0, bx1, 3) for y in range(by0, by1, 3) if mp[x, y]), key=lambda c: -(max(c) - min(c)))
        col = samples[len(samples) // 20] if samples else (10, 132, 255)
        cd = ImageDraw.Draw(comp)
        cd.line([(bx0, yc), (bx1, yc)], fill=col, width=3)
        cd.line([(xc, by0), (xc, by1)], fill=col, width=3)
        cd.ellipse((xc - 17, yc - 17, xc + 17, yc + 17), fill=col)
    out_img = cap.copy()
    out_img.paste(comp, (x0, y0))
    d = ImageDraw.Draw(out_img, "RGBA")
    # panel button: dark disc over the photo, icon pixels copied back
    gx0, gy0, gx1, gy1 = GEAR
    icon = cap.crop(GEAR)
    disc = Image.new("L", icon.size, 0)
    ImageDraw.Draw(disc).ellipse((0, 0, icon.width - 1, icon.height - 1), fill=255)
    d.ellipse((gx0 - 6, gy0 - 6, gx1 + 6, gy1 + 6), fill=(28, 28, 30, 225))
    white = icon.convert("L").point(lambda v: 255 if v > 175 else 0)
    out_img.paste(icon, (gx0, gy0), ImageChops.multiply(white, disc).filter(ImageFilter.GaussianBlur(0.6)))
    # last-photo thumbnail shows the scenery instead of a personal screenshot
    tw = THUMB[2] - THUMB[0]
    th = Image.new("L", (tw, tw), 0)
    ImageDraw.Draw(th).ellipse((0, 0, tw - 1, tw - 1), fill=255)
    out_img.paste(cover(Image.open(scenery).convert("RGB"), (tw, tw), 0.35), THUMB[:2], th)
    ImageDraw.Draw(out_img).rectangle((0, y1, 1320, y1 + 14), fill=(0, 0, 0))
    for b in BLANK:
        ImageDraw.Draw(out_img).rectangle(b, fill=(0, 0, 0))
    g = cap.crop(TOPGEAR)
    out_img.paste(g, TOPGEAR[:2], g.convert("L").point(lambda v: 255 if v > 200 else 0))
    out_img.save(out)


def sheet(capture, scenery, out, left=62, right=1258, cx=0.5):
    """Screens with a full-height sheet over the viewfinder (the LUT list): only the strips beside the sheet show the scene."""
    cap = Image.open(capture).convert("RGB")
    x0, y0, x1, y1 = VF
    photo = cover(Image.open(scenery).convert("RGB"), (x1 - x0, y1 - y0), cx)
    for a, b in ((0, left), (right, x1)):
        cap.paste(photo.crop((a, 0, b, y1 - y0)), (a, y0))
    tw = THUMB[2] - THUMB[0]
    th = Image.new("L", (tw, tw), 0)
    ImageDraw.Draw(th).ellipse((0, 0, tw - 1, tw - 1), fill=255)
    cap.paste(cover(Image.open(scenery).convert("RGB"), (tw, tw), 0.35), THUMB[:2], th)
    g = Image.open(capture).convert("RGB").crop(TOPGEAR)
    for b in BLANK[:2] + [(0, 480, 62, 527)]:
        ImageDraw.Draw(cap).rectangle(b, fill=(0, 0, 0))
    cap.paste(g, TOPGEAR[:2], g.convert("L").point(lambda v: 255 if v > 200 else 0))
    cap.save(out)


def split(capture, scenery_top, scenery_bottom, out):
    """Multi Camera Equal Split: each pane gets its own scene; pill, panel buttons, size text, bottom bar and the horizon cross stay."""
    cap = Image.open(capture).convert("RGB")
    orig = cap.copy()
    px0, px1, ytop, ymid, ybot, ykeep, ystart = 258, 1063, 187, 1434, 2765, 2596, 300
    pa = cover(Image.open(scenery_top).convert("RGB"), (px1 - px0, ymid - ytop), 0.5)
    pb = cover(Image.open(scenery_bottom).convert("RGB"), (px1 - px0, ybot - ymid), 0.5)
    new = cap.copy()
    new.paste(pa, (px0, ytop))
    new.paste(pb, (px0, ymid))
    out_img = orig.copy()
    out_img.paste(new.crop((px0, ystart, px1, ybot)), (px0, ystart))
    ov = ImageDraw.Draw(out_img, "RGBA")

    def keep(box, bg, test):
        crop = orig.crop(box)
        mk = Image.new("L", crop.size, 0)
        mkp, cp = mk.load(), crop.load()
        for y in range(crop.height):
            for x in range(crop.width):
                if test(cp[x, y]):
                    mkp[x, y] = 255
        out_img.paste(crop, box[:2], mk.filter(ImageFilter.MaxFilter(3)).filter(ImageFilter.GaussianBlur(0.5)))

    bright = lambda c: max(c) > 175 or (max(c) - min(c)) > 70
    out_img.paste(new.crop((px0, ytop, px1, ystart)), (px0, ytop))
    ov.rectangle((px0, ytop, px1, ystart), fill=(0, 0, 0, 150))
    keep((px0, ytop, px1, ystart), None, lambda c: max(c) > 190 or (max(c) - min(c)) > 80)
    pill = (290, 300, 1030, 450)
    ov.rounded_rectangle(pill, radius=75, fill=(52, 52, 54, 235))
    pcrop = orig.crop(pill)
    pm = Image.new("L", pcrop.size, 0)
    pmp, pcp = pm.load(), pcrop.load()
    inside = Image.new("L", pcrop.size, 0)
    ImageDraw.Draw(inside).rounded_rectangle((0, 0, pcrop.width - 1, pcrop.height - 1), radius=75, fill=255)
    ip = inside.load()
    for y in range(pcrop.height):
        for x in range(pcrop.width):
            if ip[x, y] and bright(pcp[x, y]):
                pmp[x, y] = 255
    out_img.paste(pcrop, pill[:2], pm.filter(ImageFilter.MaxFilter(3)).filter(ImageFilter.GaussianBlur(0.5)))
    for cx, cy in ((983, 1357), (983, 1514)):
        ov.ellipse((cx - 68, cy - 68, cx + 68, cy + 68), fill=(28, 28, 30, 235))
        keep((cx - 55, cy - 55, cx + 55, cy + 55), None, lambda c: min(c) > 175)
    ov.rectangle((px0, 2596, px1, ybot), fill=(0, 0, 0, 175))
    keep((px0, 2596, 540, ybot), None, lambda c: min(c) > 200)
    keep((530, 2560, 790, ybot), None, lambda c: max(c) > 175 or (max(c) - min(c)) > 70)
    keep((480, 2470, 840, 2570), None, lambda c: min(c) > 245)
    ImageDraw.Draw(out_img).rectangle((px0, ymid - 2, px1, ymid + 2), fill=(0, 0, 0))
    # horizon cross: re-draw
    region = orig.crop((px0, ystart, px1, ykeep))
    rp = region.load()
    mask = Image.new("L", region.size, 0)
    mp = mask.load()
    for y in range(region.height):
        for x in range(region.width):
            r, g, b = rp[x, y]
            if b > 200 and r < 70 and 90 < g < 175:
                mp[x, y] = 255
    box = mask.getbbox()
    if box:
        bx0, by0, bx1, by1 = box
        cols = [sum(1 for y in range(by0, by1) if mp[x, y]) for x in range(bx0, bx1)]
        rows = [sum(1 for x in range(bx0, bx1) if mp[x, y]) for y in range(by0, by1)]
        xc, yc = bx0 + cols.index(max(cols)) + px0, by0 + rows.index(max(rows)) + ystart
        d = ImageDraw.Draw(out_img)
        col = (10, 132, 255)
        d.line([(bx0 + px0, yc), (bx1 + px0, yc)], fill=col, width=3)
        d.line([(xc, by0 + ystart), (xc, by1 + ystart)], fill=col, width=3)
        d.ellipse((xc - 17, yc - 17, xc + 17, yc + 17), fill=col)
    tw = THUMB[2] - THUMB[0]
    th = Image.new("L", (tw, tw), 0)
    ImageDraw.Draw(th).ellipse((0, 0, tw - 1, tw - 1), fill=255)
    out_img.paste(cover(Image.open(scenery_top).convert("RGB"), (tw, tw), 0.35), THUMB[:2], th)
    for b in BLANK[:2]:
        ImageDraw.Draw(out_img).rectangle(b, fill=(0, 0, 0))
    g = orig.crop(TOPGEAR)
    out_img.paste(g, TOPGEAR[:2], g.convert("L").point(lambda v: 255 if v > 200 else 0))
    out_img.save(out)


def creator(capture, scenery, out, cx=0.5):
    """Creator with the script panel: the viewfinder fills the screen, so the whole frame is replaced and every translucent
    control is re-drawn as a dark glass shape with its bright icons and text copied back from the capture."""
    orig = Image.open(capture).convert("RGB")
    k = 2.2
    new = cover(Image.open(scenery).convert("RGB"), orig.size, cx)
    d = ImageDraw.Draw(new, "RGBA")

    def box(b):
        return tuple(round(v * k) for v in b)

    def glass(b, radius, fill, test, mask_shape="rr"):
        b = box(b)
        r = round(radius * k)
        w, h = b[2] - b[0], b[3] - b[1]
        shape = Image.new("L", (w, h), 0)
        sd = ImageDraw.Draw(shape)
        if mask_shape == "ellipse":
            sd.ellipse((0, 0, w - 1, h - 1), fill=255)
        elif mask_shape == "rr":
            sd.rounded_rectangle((0, 0, w - 1, h - 1), radius=r, fill=255)
        else:
            sd.rectangle((0, 0, w - 1, h - 1), fill=255)
        if fill:
            layer = Image.new("RGBA", (w, h), fill)
            new.paste(layer, b[:2], Image.composite(layer.split()[3], Image.new("L", (w, h), 0), shape))
        crop = orig.crop(b)
        cp = crop.load()
        sp = shape.load()
        mk = Image.new("L", (w, h), 0)
        mp = mk.load()
        for y in range(h):
            for x in range(w):
                if sp[x, y] and test(cp[x, y]):
                    mp[x, y] = 255
        new.paste(crop, b[:2], mk.filter(ImageFilter.MaxFilter(3)).filter(ImageFilter.GaussianBlur(0.5)))

    bright = lambda c: max(c) > 165 or (max(c) - min(c)) > 70
    white = lambda c: min(c) > 190
    pure = lambda c: min(c) > 235
    dark = (30, 30, 32, 205)
    glass((10, 25, 94, 71), 23, dark, bright)                       # format pill
    glass((8, 85, 592, 137), 26, (24, 24, 26, 200), lambda c: max(c) > 105 or (max(c) - min(c)) > 60)  # icon bar
    glass((136, 156, 470, 224), 33, (45, 45, 47, 225), bright)       # mode pill
    glass((0, 218, 58, 350), 8, (36, 36, 38, 210), bright)           # microphone meter
    glass((548, 22, 596, 62), 20, dark, white)                       # gear capsule
    # script panel: translucent band with its text and controls
    d.rectangle(box((0, 752, 600, 1070)), fill=(0, 0, 0, 120))
    for cxx, cyy, rr in ((30, 882, 30), (30, 942, 30), (570, 882, 30), (570, 942, 30), (163, 1035, 31), (370, 1035, 31), (565, 625, 31)):
        glass((cxx - rr, cyy - rr, cxx + rr, cyy + rr), rr, (36, 36, 38, 225), white)
    glass((228, 996, 308, 1076), 40, (30, 30, 32, 215), white)       # play
    glass((10, 1008, 52, 1062), 10, None, pure, "r")                # reset icon
    glass((480, 1010, 530, 1060), 10, None, pure, "r")              # script settings
    glass((548, 1010, 592, 1060), 10, None, pure, "r")              # edit
    glass((150, 1088, 450, 1120), 4, None, pure, "r")               # zoom numbers
    # bottom bar and shutter
    glass((10, 1178, 590, 1292), 55, (0, 0, 0, 165), lambda c: min(c) > 205)
    glass((240, 1164, 360, 1280), 58, None, lambda c: True, "ellipse")
    glass((500, 1188, 570, 1256), 34, (30, 30, 32, 225), white)
    glass((150, 1190, 215, 1250), 4, None, pure, "r")               # Multi Photo
    # horizon cross: re-drawn from the capture's blue horizontal and green vertical lines
    cross = orig.crop((0, 200, orig.width, 1640))
    cp = cross.load()
    bm, gm = {}, {}
    for y in range(cross.height):
        for x in range(cross.width):
            r, g, b = cp[x, y]
            if b > 200 and r < 70 and 90 < g < 175:
                bm.setdefault("y", {}).setdefault(y, []).append(x)
            elif g > 170 and r < 90 and b < 110:
                gm.setdefault("x", {}).setdefault(x, []).append(y)
    dd = ImageDraw.Draw(new)
    if bm:
        yy = max(bm["y"], key=lambda y: len(bm["y"][y]))
        xs = bm["y"][yy]
        dd.line([(min(xs), yy + 200), (max(xs), yy + 200)], fill=(10, 132, 255), width=3)
        dd.ellipse((660 - 17, yy + 200 - 17, 660 + 17, yy + 200 + 17), fill=(10, 132, 255))
    if gm:
        xx = max(gm["x"], key=lambda x: len(gm["x"][x]))
        ys = gm["x"][xx]
        dd.line([(xx, min(ys) + 200), (xx, max(ys) + 200)], fill=(48, 209, 88), width=3)
    def text(xy, string, size, colour, bold=False):
        f = ImageFont.truetype(SF, size)
        try:
            f.set_variation_by_name("Semibold" if bold else "Regular")
        except Exception:
            pass
        dd.text((round(xy[0] * k), round(xy[1] * k)), string, font=f, fill=colour, anchor="mm")

    text((300, 770), "1 / 2", 40, (235, 235, 235))
    text((300, 911), "BOKKI CAM", 56, (225, 225, 225), True)
    text((300, 945), "Prompt Editor", 54, (190, 190, 190))
    text((300, 1143), "3024 \u00d7 4032 \u00b7 30", 38, (245, 245, 245))
    for ccx in (30, 570):
        pts = [((ccx - 12) * k, 887 * k), (ccx * k, 875 * k), ((ccx + 12) * k, 887 * k)]
        dd.line(pts, fill=(150, 150, 152), width=6, joint="curve")
    tw = THUMB[2] - THUMB[0]
    th = Image.new("L", (tw, tw), 0)
    ImageDraw.Draw(th).ellipse((0, 0, tw - 1, tw - 1), fill=255)
    new.paste(cover(Image.open(scenery).convert("RGB"), (tw, tw), 0.5), THUMB[:2], th)
    dd.rounded_rectangle((517, 40, 803, 150), radius=57, fill=(0, 0, 0))  # Dynamic Island
    new.save(out)


def zoomed(photo, rel, cx, cy, size):
    """The photo seen at `rel`x of its widest frame, centred on (cx, cy), cover-fitted to size."""
    w, h = photo.width / rel, photo.height / rel
    x = min(max(cx * photo.width - w / 2, 0), photo.width - w)
    y = min(max(cy * photo.height - h / 2, 0), photo.height - h)
    crop = photo.crop((round(x), round(y), round(x + w), round(y + h)))
    out = cover(crop, size)
    return out.filter(ImageFilter.UnsharpMask(2, 50, 2)) if rel > 1 else out


def multiphoto(capture, scenery, out, cx=0.6, cy=0.3):
    """Multi Photo with three rear cameras: one photo is shown as the 0.5x, 1x and 4x views (like the three lenses would see it)."""
    cap = Image.open(capture).convert("RGB")
    photo = Image.open(scenery).convert("RGB")
    rects = {"tele": ((88, 550, 576, 1287), 8, (0.70, 0.29)), "wide": ((744, 550, 1232, 1287), 2, (0.62, 0.42)), "ultra": ((169, 1489, 1151, 2226), 1, (0.5, 0.5))}
    for (x0, y0, x1, y1), rel, (vx, vy) in rects.values():
        cap.paste(zoomed(photo, rel, vx, vy, (x1 - x0, y1 - y0)), (x0, y0))
    # horizon cross: only its green vertical stroke runs over the lower view; re-draw it
    d = ImageDraw.Draw(cap)
    orig = Image.open(capture).convert("RGB")
    ux0, uy0, ux1, uy1 = rects["ultra"][0]
    xs = {}
    for y in range(uy0, uy1):
        for x in range(ux0, ux1):
            r, g, b = orig.getpixel((x, y))
            if g > 170 and r < 90 and b < 110:
                xs.setdefault(x, []).append(y)
    if xs:
        xx = max(xs, key=lambda x: len(xs[x]))
        d.line([(xx, min(xs[xx])), (xx, max(xs[xx]))], fill=(48, 209, 88), width=3)
    tw = THUMB[2] - THUMB[0]
    th = Image.new("L", (tw, tw), 0)
    ImageDraw.Draw(th).ellipse((0, 0, tw - 1, tw - 1), fill=255)
    cap.paste(cover(photo, (tw, tw), 0.5), THUMB[:2], th)
    for b in BLANK[:2]:
        d.rectangle(b, fill=(0, 0, 0))
    g = orig.crop(TOPGEAR)
    cap.paste(g, TOPGEAR[:2], g.convert("L").point(lambda v: 255 if v > 200 else 0))
    cap.save(out)


def font(locale, size, bold):
    key = SCRIPT.get(locale)
    if key is None:
        f = ImageFont.truetype(SF, size, layout_engine=ImageFont.Layout.RAQM)
        try:
            f.set_variation_by_name("Heavy" if bold else "Regular")
        except Exception:
            pass
        return f
    path, extra = FONTS[key]
    if bold and isinstance(extra, int):
        return ImageFont.truetype(path, size, index=extra, layout_engine=ImageFont.Layout.RAQM)
    return ImageFont.truetype(path, size, layout_engine=ImageFont.Layout.RAQM)


def wrap(draw, text, fnt, width, locale):
    tokens = list(text) if (locale in CJK or locale == "th") else text.split(" ")
    glue = "" if (locale in CJK or locale == "th") else " "
    lines, line = [], ""
    for t in tokens:
        trial = (line + glue + t) if line else t
        if draw.textlength(trial, font=fnt, direction="rtl" if locale == "ar-SA" else None) <= width or not line:
            line = trial
        else:
            lines.append(line)
            line = t
    if line:
        lines.append(line)
    return lines


def background():
    img = Image.new("RGB", (W, H))
    px = img.load()
    top, bot = (22, 30, 52), (6, 8, 16)
    for y in range(H):
        c = tuple(int(top[i] + (bot[i] - top[i]) * y / (H - 1)) for i in range(3))
        for x in range(W):
            px[x, y] = c
    return img


def compose(locale, scene_path, caption, out):
    img = background()
    d = ImageDraw.Draw(img)
    rtl = locale == "ar-SA"
    head, sub = caption
    hf = font(locale, 100 if locale not in CJK else 106, True)
    sf = font(locale, 54 if locale not in CJK else 58, False)
    y = 150
    for text, fnt, colour, gap in ((head, hf, (255, 255, 255), 24), (sub, sf, (170, 182, 210), 0)):
        for line in wrap(d, text, fnt, W - 160, locale):
            kw = {"direction": "rtl"} if rtl else {}
            wdt = d.textlength(line, font=fnt, **kw)
            d.text(((W - wdt) / 2, y), line, font=fnt, fill=colour, **kw)
            y += int(fnt.size * 1.22)
        y += gap + 20
    shot = Image.open(scene_path).convert("RGB")
    top = max(y + 40, 600)
    width = min(1000, int((H - top - 90) * shot.width / shot.height))
    shot = shot.resize((width, int(shot.height * width / shot.width)), Image.LANCZOS)
    mask = Image.new("L", shot.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, shot.width, shot.height), radius=96, fill=255)
    img.paste(shot, ((W - width) // 2, top), mask)
    img.save(out, "PNG", optimize=True)


def main():
    if sys.argv[1] == "multiphoto":
        multiphoto(sys.argv[2], sys.argv[3], sys.argv[4])
        return
    if sys.argv[1] == "creator":
        creator(sys.argv[2], sys.argv[3], sys.argv[4])
        return
    if sys.argv[1] == "split":
        split(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5])
        return
    if sys.argv[1] == "sheet":
        sheet(sys.argv[2], sys.argv[3], sys.argv[4])
        return
    if sys.argv[1] == "scene":
        scene(sys.argv[2], sys.argv[3], sys.argv[4], float(sys.argv[5]) if len(sys.argv) > 5 else 0.5)
        return
    _, _, scene_path, key, out = sys.argv[:5]
    locales = sys.argv[5:] or sorted(f[9:-5] for f in os.listdir(os.path.join(HERE, "..", "store", "l10n")) if f.startswith("captions-"))
    for locale in locales:
        caps = json.load(open(os.path.join(HERE, "..", "store", "l10n", f"captions-{locale}.json"), encoding="utf-8"))
        os.makedirs(os.path.join(out, locale), exist_ok=True)
        compose(locale, scene_path, caps[key], os.path.join(out, locale, f"{key}.png"))


if __name__ == "__main__":
    main()
