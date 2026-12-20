"""Verify the PhotoKit readback from a single PAIR1215 probe, without reading any photos."""
import argparse
import json
import math
from pathlib import Path

LOOK_FIELDS = ("lutRecipeVersion", "lutIdentifier", "lutIntensity", "lutScope", "lutApplied")


def verify(report, kind, look, strength):
    if report.get("status") != "completed":
        raise ValueError("촬영·저장 프로브 미완료")
    if not 0 < strength <= 1 or not look.startswith("shotguide-"):
        raise ValueError("도시 룩 ID와 강도 확인 필요")
    rows = report["rows"]
    if not isinstance(rows, list) or not all(
        isinstance(row, dict) and all(isinstance(value, str) for value in row.values()) for row in rows
    ):
        raise ValueError("촬영 결과의 문자열 필드 형식 오류")
    by_role = {row["role"]: row for row in rows}
    natural = kind == "natural"
    expected = {"original", "processed", "dng"} if natural else {"original", "processed"}
    if len(rows) != len(expected) or by_role.keys() != expected:
        raise ValueError("원본·처리본 또는 DNG 누락/중복")
    for role in ("original", "processed"):
        row = by_role[role]
        if row["type"] not in ({"public.jpeg"} if kind == "jpeg" else {"public.heic", "public.heif"}):
            raise ValueError(f"{role} 실제 저장 형식 불일치")
        if natural and role == "original":
            if "lutIdentifier" in row or "lutIntensity" in row:
                raise ValueError("Natural 원본에 처리 룩이 기록됨")
            continue
        amount = float(row["lutIntensity"])
        if row["lutIdentifier"] != look or not 0 < amount <= 1 or not math.isclose(amount, strength):
            raise ValueError(f"{role} 도시 룩 또는 강도 불일치")
        if not natural:
            if row["lutRecipeVersion"] != "1" or row["lutScope"] != "full_frame":
                raise ValueError(f"{role} 버전 또는 적용 영역 불일치")
            if row["lutApplied"] != ("0" if role == "original" else "1") or row.get("outputRole", role) != role:
                raise ValueError(f"{role} 룩 적용 표시 불일치")
    if natural:
        if by_role["dng"].get("type") != "com.adobe.raw-image":
            raise ValueError("DNG 원본 파일 형식 불일치")
        if by_role["dng"]["matches"] != "true":
            raise ValueError("DNG와 두 현상본의 촬영 키 불일치")
        if by_role["dng"].get("sameCaptureTime") != "true":
            raise ValueError("사진 보관함의 촬영 시각 누락 또는 1초 이상 차이")
        raw = by_role["original"]
        if (raw["author"] != "cam" or not raw["engine"] or not raw["stack"]
                or not -8 <= float(raw["ev"]) <= 8 or not 1 <= int(raw["frames"]) <= 16):
            raise ValueError("RAW 현상값 오류")
        for key in ("author", "engine", "stack", "frames", "ev"):
            if raw[key] != by_role["processed"][key]:
                raise ValueError(f"RAW 현상값 불일치: {key}")
    return by_role


def handoff(heif, jpeg, natural, look, strength):
    """Require the complete CAM set before emitting only the fields used in Filter fixtures."""
    models = {report["environment"]["device_model"] for report in (heif, jpeg, natural)}
    if len(models) != 1 or not all(models):
        raise ValueError("서로 다른 기종의 보고서 또는 기종 누락")
    verify(natural, "natural", look, strength)
    pairs = []
    for kind, report in (("heif", heif), ("jpeg", jpeg)):
        rows = verify(report, kind, look, strength)
        if "outputRole" in rows["original"] or rows["processed"].get("outputRole") != "processed":
            raise ValueError(f"{kind} 원본 5필드·처리본 6필드 구성 불일치")
        pairs.append([{key: rows[role][key] for key in LOOK_FIELDS + extra}
                      for role, extra in (("original", ()), ("processed", ("outputRole",)))])
    if pairs[0] != pairs[1]:
        raise ValueError("HEIC·JPEG의 룩 필드 불일치")
    return pairs[0]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", choices=["heif", "jpeg", "natural", "handoff"])
    parser.add_argument("report", type=Path)
    parser.add_argument("additional", nargs="*", type=Path, help="handoff 순서: HEIC JPEG Natural")
    parser.add_argument("--look", default="shotguide-golden_years_film")
    parser.add_argument("--strength", type=float, default=0.8)
    args = parser.parse_args()
    try:
        if args.kind == "handoff":
            if len(args.additional) != 2:
                parser.error("handoff 순서: HEIC JPEG Natural")
            reports = [json.loads(path.read_text()) for path in [args.report, *args.additional]]
            print(json.dumps(handoff(*reports, args.look, args.strength)))
        else:
            if args.additional:
                parser.error("단일 형식에는 보고서 한 개만 지정하세요")
            verify(json.loads(args.report.read_text()), args.kind, args.look, args.strength)
            print(f"{args.kind} {args.look} {args.strength:g} 원본·처리본 확인")
    except (OSError, KeyError, TypeError, ValueError, AttributeError) as exc:
        parser.exit(1, f"{args.kind} 확인 실패: {exc}\n")
