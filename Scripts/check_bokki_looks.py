"""Read-only source check for sibling app catalogs. No Swift build required."""
import json
import re
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def unique(label, values):
    counts = Counter(values)
    duplicates = sorted(key for key, n in counts.items() if n > 1)
    if not counts or duplicates:
        raise ValueError(f"{label} 목록이 비었거나 ID 중복 {duplicates}")
    return set(counts)


def catalog_ids(label, rows, names):
    ids = unique(label, (row["id"] for row in rows))
    for row in rows:
        key = row["id"]
        if key in names and row.get("name") != names[key]:
            raise ValueError(f"{label} {key} 표시명 {row.get('name')!r}, CAM {names[key]!r}")
    return ids


def check_palette(rows):
    baseline = None
    for row in rows:
        key, levels = row["id"], row.get("levels")
        if not isinstance(levels, list) or len(levels) != 11:
            raise ValueError(f"Color {key} 강도 0…10 필요")
        for strength, patches in enumerate(levels):
            if not isinstance(patches, list) or len(patches) != 24:
                raise ValueError(f"Color {key} 강도 {strength} 패치 24개 필요")
            for index, rgb in enumerate(patches):
                if type(rgb) is not int or not 0 <= rgb <= 0xFFFFFF:
                    raise ValueError(f"Color {key} 강도 {strength} 패치 {index} RGB 오류")
        # With no look applied, every row starts from the same reference chart.
        if baseline is None:
            baseline = levels[0]
        elif levels[0] != baseline:
            raise ValueError(f"Color {key} 강도 0이 첫 룩의 기준 패치와 다름")


def catalogs(root):
    source = root / "Packages/CameraLUTKit/Sources/CameraLUTRender"
    presets = (source / "CameraLUTPresets.swift").read_text()
    recipes = (source / "CameraLUTRecipe.swift").read_text()
    # Include formula-only cities, even when there is no .cube on disk.
    def entries(field):
        match = re.search(r"static let " + field + r"\s*:[^=]+=\s*\[([^\]]*)\]", presets)
        if not match:
            raise ValueError(f"CAM {field} 선언 확인 필요")
        return re.sub(r"//[^\n]*", "", match[1])

    cities = entries("cities")
    files = re.findall(r'\(\s*"([^"]+)"\s*,\s*"([^"]+)"\s*\)', cities)
    if len(files) != cities.count("("):
        raise ValueError("도시 목록 형식 확인 필요")
    all_ids = unique("CAM", ("shotguide-" + file for file, _ in files))
    names = {"shotguide-" + file: name for file, name in files}
    photos = set(re.findall(r'"([^"]+)"', entries("photoOnly")))
    # Current stepped presets use the dedicated stepped: initializer.
    recipes = re.sub(r"//[^\n]*", "", recipes)
    high = set(re.findall(r'"(shotguide-[^"]+)"\s*:\s*CameraLUTRecipe\(\s*stepped:', recipes))
    if len(high) != len(re.findall(r"CameraLUTRecipe\(\s*stepped:", recipes)):
        raise ValueError("고성능 레시피 선언 확인 필요")
    if (high | photos) - all_ids:
        raise ValueError("CAM 제외 목록에 알 수 없는 ID가 있음")
    filters = json.loads((root.parent / "BOKKI Filter/Shared/base-looks.json").read_text())
    colors = json.loads((root.parent / "BOKKI Color/BOKKIColor/Resources/LookPalette.json").read_text())
    filter_ids = catalog_ids("Filter", filters["looks"], names)
    color_ids = catalog_ids("Color", colors, names)
    check_palette(colors)
    return all_ids, photos, high, filter_ids, color_ids


def check(all_ids, photos, high, filters, colors):
    video = all_ids - photos - high
    print(f"CAM {len(all_ids)} / 기본 영상 {len(video)} / Filter {len(filters)} / Color {len(colors)}")
    print("사진 전용", sorted(photos))
    print("고성능 전용", sorted(high))
    failed = False
    for label, expected, actual in (("Filter 전체", all_ids, filters),
                                    ("Filter 기본 영상 후보", video, filters - photos - high),
                                    ("Color 기본 영상", video, colors)):
        print(label, "누락", sorted(expected - actual), "추가", sorted(actual - expected))
        failed |= expected != actual
    return int(failed)


if __name__ == "__main__":
    try:
        sys.exit(check(*catalogs(ROOT)))
    except (OSError, ValueError, KeyError, TypeError) as error:
        sys.exit(f"조회 실패: {error}")
