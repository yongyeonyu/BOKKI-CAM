#!/usr/bin/env python3
"""STOREVID1115: App Store preview video (6.5", 886 x 1920, 30 fps) from simulator screen recordings of the app.

  python3 Scripts/store/compose_preview_video.py <recordings dir> <sample photo> <out dir>

<recordings dir> holds take2.mov and take3.mov: `simctl io recordVideo` of the iPhone Duo outer display (1398 x 2034)
while the app was operated. The simulator has no camera, so on the camera screens the sample photo is laid into the
black viewfinder as a screen, which keeps every control the app drew (the same treatment as the store images).
Each scene is a list of cuts with one caption. Output: one MP4 per language with
a silent stereo track.
"""
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

REC, PHOTO, OUT = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
W, H, FPS = 886, 1920, 30
RAW_W, RAW_H = 1398, 2034
VIEWFINDER_ROWS = (300, 1700)
FADE = 7  # frames of cross-fade where the caption changes
LATIN_BOLD = ("/System/Library/Fonts/HelveticaNeue.ttc", 1)
LATIN = ("/System/Library/Fonts/HelveticaNeue.ttc", 0)
KOREAN_BOLD = ("/System/Library/Fonts/AppleSDGothicNeo.ttc", 6)
KOREAN = ("/System/Library/Fonts/AppleSDGothicNeo.ttc", 2)
ACCENT = (255, 204, 0)

# Scene order and cuts as decided on 2026-11-15: the camera first, no Multi Camera (simulator leftovers on screen),
# no Glow (hazy on the daytime sample), and the look list skips the rows where the provisional "Otaru" shows.
# A cut is (take, start, end, lay the photo in, fade in from the cut before it).
SCENES = [
    ({"en-US": ("CAMERA", "Your story.\nIn frame.", "Photo, Video, Multi Camera, Multi Photo and Creator in one camera."),
      "ko": ("카메라", "나의 이야기를\n한 화면에.", "사진·영상·멀티카메라·멀티 포토·Creator를 한 카메라에서.")},
     [("take2", 49.0, 50.9, True, False), ("take2", 51.2, 55.0, True, False)]),
    ({"en-US": ("COLOR LOOKS", "Pick a look.\nSee it first.", "Every look is shown on a sample photo before you shoot."),
      "ko": ("컬러 룩", "룩을 고르고\n미리 보세요.", "촬영 전에 샘플 사진으로 모든 룩을 확인합니다.")},
     [("take3", 3.55, 5.0, False, False), ("take3", 5.9, 7.15, False, False), ("take3", 10.4, 13.6, False, True)]),
    ({"en-US": ("LIGHT EFFECT", "Give every light\na star.", "Starlight with 4, 6 or 8 points. Set its length and intensity."),
      "ko": ("라이트 효과", "불빛마다\n별 하나씩.", "Starlight 4·6·8갈래, 길이와 세기를 조절합니다.")},
     [("take2", 35.0, 36.2, False, False), ("take2", 36.7, 41.3, False, False)]),
]
FOOTER = {
    "en-US": ["iPhone · iOS 26+", "Actual app UI · Sample photo · Simulator sample values", "Feature availability varies by device and mode."],
    "ko": ["iPhone · iOS 26 이상", "실제 앱 화면 · 샘플 사진 · 시뮬레이터 예시 값", "기능 지원은 기기와 모드에 따라 다릅니다."],
}


def font(spec, size):
    return ImageFont.truetype(spec[0], int(size), index=spec[1])


def background():
    base = Image.new("RGB", (W, H), (9, 13, 11))
    glow = Image.new("L", (W // 8, H // 8), 0)
    ImageDraw.Draw(glow).ellipse((W // 16, -H // 24, W // 6, H // 14), fill=150)
    glow = glow.filter(ImageFilter.GaussianBlur(W // 40)).resize((W, H), Image.BICUBIC)
    return Image.composite(Image.new("RGB", (W, H), (30, 58, 40)), base, glow)


def template(texts, lang):
    """The still part of a scene and where the app's screen goes on it: (canvas, x, y, width, height, mask)."""
    label, headline, sub = texts
    unit = W / 1242
    bold, regular = (KOREAN_BOLD, KOREAN) if lang == "ko" else (LATIN_BOLD, LATIN)
    canvas = background()
    d = ImageDraw.Draw(canvas)
    margin = round(W * 0.07)
    y = round(H * 0.035)
    d.text((margin, y), "BOKKI CAM", font=font(LATIN_BOLD, 30 * unit), fill=(235, 238, 235))
    y += round(110 * unit)
    d.text((margin, y), label, font=font(bold, 28 * unit), fill=ACCENT)
    y += round(56 * unit)
    for line in headline.split("\n"):
        d.text((margin, y), line, font=font(bold, 96 * unit), fill=(255, 255, 255))
        y += round(108 * unit)
    y += round(18 * unit)
    d.text((margin, y), sub, font=font(regular, 31 * unit), fill=(190, 198, 192))
    y += round(96 * unit)
    footer_height = round(150 * unit)
    available = H - y - footer_height - round(30 * unit)
    scale = min((W - 2 * round(W * 0.045)) / RAW_W, available / RAW_H)
    sw, sh = round(RAW_W * scale) // 2 * 2, round(RAW_H * scale) // 2 * 2
    y += (available - sh) // 2  # the screen sits in the middle of the space under the caption
    radius, bezel = round(sw * 0.06), round(sw * 0.018)
    x = (W - sw) // 2
    frame = (x - bezel, y - bezel, x + sw + bezel, y + sh + bezel)
    shadow = Image.new("L", (W, H), 0)
    ImageDraw.Draw(shadow).rounded_rectangle((frame[0], frame[1] + bezel * 2, frame[2], frame[3] + bezel * 2), radius + bezel, fill=160)
    canvas = Image.composite(Image.new("RGB", (W, H), (0, 0, 0)), canvas, shadow.filter(ImageFilter.GaussianBlur(bezel * 2)))
    d = ImageDraw.Draw(canvas)
    d.rounded_rectangle(frame, radius + bezel, fill=(24, 26, 25), outline=(70, 76, 72), width=max(2, bezel // 6))
    fy = H - footer_height + round(10 * unit)
    for i, line in enumerate(FOOTER[lang]):
        d.text((margin, fy), line, font=font(bold if i == 0 else regular, 22 * unit), fill=(215, 220, 216) if i == 0 else (140, 148, 142))
        fy += round(34 * unit)
    mask = Image.new("L", (sw, sh), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, sw - 1, sh - 1), radius, fill=255)
    return canvas, x, y, sw, sh, mask


def frames(take, start, end, sw, sh):
    """The cut as constant-rate RGB frames, already at the size they are shown."""
    command = ["ffmpeg", "-v", "error", "-i", str(REC / f"{take}.mov"), "-ss", f"{start}", "-to", f"{end}",
               "-vf", f"fps={FPS},scale={sw}:{sh}:flags=lanczos", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"]
    data = subprocess.run(command, check=True, capture_output=True).stdout
    return np.frombuffer(data, np.uint8).reshape(-1, sh, sw, 3)


def viewfinder_photo(sw, sh):
    top, bottom = (round(r * sh / RAW_H) for r in VIEWFINDER_ROWS)
    photo = Image.open(PHOTO).convert("RGB")
    h = bottom - top
    scale = max(sw / photo.width, h / photo.height)
    fitted = photo.resize((round(photo.width * scale), round(photo.height * scale)), Image.LANCZOS)
    left = (fitted.width - sw) // 2
    return top, bottom, np.asarray(fitted.crop((left, 0, left + sw, h)), np.float32) / 255


def render(lang):
    OUT.mkdir(parents=True, exist_ok=True)
    target = OUT / f"bokki-cam-{lang}-preview-886x1920.mp4"
    encoder = subprocess.Popen(
        ["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
         "-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=44100", "-shortest",
         "-c:v", "libx264", "-profile:v", "high", "-level", "4.0", "-pix_fmt", "yuv420p", "-crf", "17", "-preset", "slow",
         "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart", str(target)], stdin=subprocess.PIPE)
    previous = None
    total = 0
    for index, (texts, cuts) in enumerate(SCENES):
        canvas, x, y, sw, sh, mask = template(texts[lang], lang)
        top, bottom, photo = viewfinder_photo(sw, sh)
        scene = []
        for take, start, end, lay_photo, fade_in in cuts:
            shots = frames(take, start, end, sw, sh)
            if lay_photo:
                shots = shots.astype(np.float32) / 255
                shots[:, top:bottom] = 1 - (1 - shots[:, top:bottom]) * (1 - photo)
                shots = (shots * 255 + 0.5).astype(np.uint8)
            shots = list(shots)
            if fade_in and scene:
                last = scene[-1].astype(np.float32)
                for n in range(min(FADE, len(shots))):
                    k = (n + 1) / (FADE + 1)
                    shots[n] = (last * (1 - k) + shots[n].astype(np.float32) * k + 0.5).astype(np.uint8)
            scene.extend(shots)
        if index == len(SCENES) - 1:
            scene.extend([scene[-1]] * round(FPS * 1.5))  # hold the last picture
        for n, shot in enumerate(scene):
            page = canvas.copy()
            page.paste(Image.fromarray(shot), (x, y), mask)
            if previous is not None and n < FADE:
                page = Image.blend(previous, page, (n + 1) / (FADE + 1))
            encoder.stdin.write(page.tobytes())
            total += 1
        previous = page
    encoder.stdin.close()
    if encoder.wait() != 0:
        raise SystemExit("encoding failed")
    print(target, f"{total / FPS:.2f} s")


if __name__ == "__main__":
    for language in ("en-US", "ko"):
        render(language)
