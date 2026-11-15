#!/usr/bin/env python3
"""STOREIMG1114: App Store images from simulator captures of the app, in the style of the existing listing.

  python3 Scripts/store/compose_store_images.py <raw captures dir> <sample photo> <out dir>

Raw captures are iPhone Duo (folded) screenshots, 1398 x 2034, taken in the app's simulator demo mode. The simulator
has no camera, so the viewfinder is black; the sample photo is laid into it as a screen, which keeps every control
and label the app drew. <sample photo> may be a folder with one photo per camera scene (SCENE_PHOTOS). Output: one PNG per scene, language and size (6.5", Duo folded, Duo unfolded), no alpha.
"""
import sys
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

RAW, PHOTO, OUT = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
SIZES = {"iphone65": (1242, 2688), "duo-outer": (1398, 2034), "duo-inner": (2007, 2853)}
LATIN_BOLD = ("/System/Library/Fonts/HelveticaNeue.ttc", 1)
LATIN = ("/System/Library/Fonts/HelveticaNeue.ttc", 0)
KOREAN_BOLD = ("/System/Library/Fonts/AppleSDGothicNeo.ttc", 6)
KOREAN = ("/System/Library/Fonts/AppleSDGothicNeo.ttc", 2)
ACCENT = (255, 204, 0)

# name, raw capture, viewfinder rows that take the photo (None: the capture already shows a picture), texts
SCENES = [
    ("01-glow", "photo_glow", None, {
        "en-US": ("LIGHT EFFECT", "Turn lights\ninto trails.", "Glow draws light out of lamps, signs and tail lights."),
        "ko": ("라이트 효과", "불빛을\n빛줄기로.", "Glow가 조명·간판·후미등에서 빛을 끌어냅니다.")}),
    ("02-starlight", "photo_light", None, {
        "en-US": ("LIGHT EFFECT", "Give every light\na star.", "Starlight adds rays with 4, 6 or 8 points."),
        "ko": ("라이트 효과", "불빛마다\n별 하나씩.", "Starlight가 4·6·8갈래 빛살을 더합니다.")}),
    ("03-camera", "video", (300, 1700), {
        "en-US": ("CAMERA", "Your story.\nIn frame.", "Photo, Video, Multi Camera, Multi Photo and Creator in one camera."),
        "ko": ("카메라", "나의 이야기를\n한 화면에.", "사진·영상·멀티카메라·멀티 포토·Creator를 한 카메라에서.")}),
    ("04-multicam", "dual", (300, 1700), {
        "en-US": ("MULTI CAMERA", "Selfie and scenery.\nTwo separate videos.", "Record front and rear cameras together, with a ride HUD."),
        "ko": ("멀티카메라", "나와 풍경을\n따로, 함께.", "전면과 후면 카메라를 함께 녹화하고 HUD를 올립니다.")}),
    ("05-prompter", "creator", (300, 1700), {
        "en-US": ("TELEPROMPTER", "Film while reading\nyour script.", "Keep your own script in view while recording."),
        "ko": ("프롬프터", "대본을 보면서\n촬영하세요.", "녹화 중에도 내 스크립트가 화면에 보입니다.")}),
    ("06-settings", "settings", None, {
        "en-US": ("YOUR CAPTURE", "Decide what each\ncapture keeps.", "Saved outputs, photo stamps and location tagging in one panel."),
        "ko": ("저장 설정", "촬영물에 남길 것을\n직접 정하세요.", "저장 형식·사진 스탬프·위치 태그를 한 패널에서.")}),
]
# STOREFLOW1115: the photo of each camera scene when <sample photo> is a folder (generated in Google Flow).
SCENE_PHOTOS = {"03-camera": "travel.jpg", "04-multicam": "road.jpg", "05-prompter": "creator.jpg"}
FOOTER = {
    "en-US": ["iPhone · iOS 26+", "Actual app UI · Sample photo · Simulator sample values", "Feature availability varies by device and mode."],
    "ko": ["iPhone · iOS 26 이상", "실제 앱 화면 · 샘플 사진 · 시뮬레이터 예시 값", "기능 지원은 기기와 모드에 따라 다릅니다."],
}


def font(spec, size):
    return ImageFont.truetype(spec[0], int(size), index=spec[1])


def with_photo(capture, rows, photo):
    """The capture with the sample photo in its black viewfinder: screen keeps what the app drew on top."""
    if rows is None:
        return capture
    top, bottom = rows
    box = (0, top, capture.width, bottom)
    w, h = box[2] - box[0], box[3] - box[1]
    scale = max(w / photo.width, h / photo.height)
    fitted = photo.resize((round(photo.width * scale), round(photo.height * scale)), Image.LANCZOS)
    left = (fitted.width - w) // 2
    fitted = fitted.crop((left, 0, left + w, h))
    region = ImageChops.screen(capture.crop(box), fitted)
    result = capture.copy()
    result.paste(region, box)
    return result


def background(size):
    w, h = size
    base = Image.new("RGB", size, (9, 13, 11))
    glow = Image.new("L", (w // 8, h // 8), 0)
    d = ImageDraw.Draw(glow)
    d.ellipse((w // 16, -h // 24, w // 6, h // 14), fill=150)
    glow = glow.filter(ImageFilter.GaussianBlur(w // 40)).resize(size, Image.BICUBIC)
    return Image.composite(Image.new("RGB", size, (30, 58, 40)), base, glow)


def rounded(image, radius):
    mask = Image.new("L", image.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, image.width - 1, image.height - 1), radius, fill=255)
    return mask


def compose(scene, lang, size_name, photo):
    name, raw, rows, texts = scene
    label, headline, sub = texts[lang]
    w, h = SIZES[size_name]
    unit = w / 1242 * (0.86 if size_name != "iphone65" else 1)
    bold, regular = (KOREAN_BOLD, KOREAN) if lang == "ko" else (LATIN_BOLD, LATIN)
    canvas = background((w, h))
    d = ImageDraw.Draw(canvas)
    margin = round(w * 0.07)
    y = round(h * 0.035)
    d.text((margin, y), "BOKKI CAM", font=font(LATIN_BOLD, 30 * unit), fill=(235, 238, 235))
    index = f"{name[:2]} / {len(SCENES):02d}"
    f = font(LATIN, 26 * unit)
    d.text((w - margin - d.textlength(index, font=f), y), index, font=f, fill=(150, 158, 152))
    y += round(110 * unit)
    d.text((margin, y), label, font=font(bold, 28 * unit), fill=ACCENT)
    y += round(56 * unit)
    hf = font(bold, 96 * unit)
    for line in headline.split("\n"):
        d.text((margin, y), line, font=hf, fill=(255, 255, 255))
        y += round(108 * unit)
    y += round(18 * unit)
    d.text((margin, y), sub, font=font(regular, 31 * unit), fill=(190, 198, 192))
    y += round(96 * unit)

    footer_height = round(150 * unit)
    capture = with_photo(Image.open(RAW / f"{raw}.png").convert("RGB"), rows, photo)
    available_h = h - y - footer_height - round(30 * unit)
    scale = min((w - 2 * margin) / capture.width, available_h / capture.height)
    shot = capture.resize((round(capture.width * scale), round(capture.height * scale)), Image.LANCZOS)
    radius = round(shot.width * 0.06)
    bezel = round(shot.width * 0.018)
    x = (w - shot.width) // 2
    frame = (x - bezel, y - bezel, x + shot.width + bezel, y + shot.height + bezel)
    shadow = Image.new("L", (w, h), 0)
    ImageDraw.Draw(shadow).rounded_rectangle((frame[0], frame[1] + bezel * 2, frame[2], frame[3] + bezel * 2), radius + bezel, fill=160)
    canvas = Image.composite(Image.new("RGB", (w, h), (0, 0, 0)), canvas, shadow.filter(ImageFilter.GaussianBlur(bezel * 2)))
    d = ImageDraw.Draw(canvas)
    d.rounded_rectangle(frame, radius + bezel, fill=(24, 26, 25), outline=(70, 76, 72), width=max(2, bezel // 6))
    canvas.paste(shot, (x, y), rounded(shot, radius))

    fy = h - footer_height + round(10 * unit)
    for i, line in enumerate(FOOTER[lang]):
        d.text((margin, fy), line, font=font(bold if i == 0 else regular, 22 * unit), fill=(215, 220, 216) if i == 0 else (140, 148, 142))
        fy += round(34 * unit)
    return canvas


def main():
    photos = {name: Image.open(PHOTO / SCENE_PHOTOS[name] if PHOTO.is_dir() else PHOTO).convert("RGB") for name in SCENE_PHOTOS}
    for lang in ("en-US", "ko"):
        for size_name in SIZES:
            folder = OUT / lang / size_name
            folder.mkdir(parents=True, exist_ok=True)
            for scene in SCENES:
                image = compose(scene, lang, size_name, photos.get(scene[0]))
                assert image.size == SIZES[size_name] and image.mode == "RGB"
                image.save(folder / f"bokki-cam-{lang}-{scene[0]}.png")
    print("written", sum(1 for _ in OUT.rglob("*.png")), "images to", OUT)


if __name__ == "__main__":
    main()
