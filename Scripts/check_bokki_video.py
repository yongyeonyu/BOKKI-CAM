"""Compare a single-source MOV and its cut-only export. Never print user metadata."""
import argparse
from fractions import Fraction
import json
import math
from pathlib import Path
import subprocess
import sys

QR = "com.bokki.look.applied"
REFERENCE = "com.bokki.colorreference"
CAPTURE = "com.taption.shotguide.capture"
FIELDS = ("codec_name", "width", "height", "pix_fmt", "color_primaries",
          "color_transfer", "color_space", "color_range", "sample_aspect_ratio")


def unique_object(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("중복 메타데이터 키")
    return result


def probe(path, whole_copy=False):
    if not path.is_file():
        raise ValueError("로컬 영상 파일이 필요합니다")
    entries = ("stream=" + ",".join(FIELDS) + ",avg_frame_rate,time_base:stream_side_data=rotation,displaymatrix:"
               + "format_tags=" + ",".join((QR, REFERENCE, CAPTURE)))
    extra = []
    if whole_copy:
        entries += ":packet=pts,dts,duration,data_hash"
        extra = ["-show_data_hash", "sha256"]
    result = subprocess.run([
        "ffprobe", "-v", "error", "-protocol_whitelist", "file", "-f", "mov",
        "-select_streams", "V", *extra, "-show_entries", entries,
        "-of", "json", str(path.resolve())
    ], capture_output=True, check=True, timeout=300 if whole_copy else 30)
    data = json.loads(result.stdout, object_pairs_hook=unique_object)
    if whole_copy:
        audio = subprocess.run([
            "ffprobe", "-v", "error", "-protocol_whitelist", "file", "-f", "mov",
            "-select_streams", "a", *extra, "-show_entries",
            "stream=index,codec_name,sample_rate,channels,channel_layout,time_base:"
            "packet=stream_index,pts,duration,data_hash:packet_side_data=skip_samples,discard_padding",
            "-of", "json", str(path.resolve())
        ], capture_output=True, check=True, timeout=300)
        data["audio"] = json.loads(audio.stdout, object_pairs_hook=unique_object)
    return data


def audio_tracks(data):
    """Keep each track relative to the first video PTS, independent of MOV interleaving."""
    audio = data.get("audio", {})
    if not audio.get("streams") and not audio.get("packets"):
        return []
    try:
        origin = data["packets"][0]["pts"] * Fraction(data["streams"][0]["time_base"])
        streams = {}
        for track in audio["streams"]:
            index = track["index"]
            tick = Fraction(track["time_base"])
            if tick <= 0 or index in streams:
                raise ValueError
            layout = tuple(track.get(key) for key in ("codec_name", "sample_rate", "channels", "channel_layout"))
            streams[index] = (tick, layout, [])
        for packet in audio["packets"]:
            tick, _, rows = streams[packet["stream_index"]]
            digest = packet["data_hash"]
            if not digest.startswith("SHA256:") or packet["duration"] <= 0:
                raise ValueError
            trim = tuple((side.get("skip_samples", 0), side.get("discard_padding", 0))
                         for side in packet.get("side_data_list", [])
                         if side.get("skip_samples") or side.get("discard_padding"))
            rows.append((packet["pts"] * tick - origin, packet["duration"] * tick, digest, trim))
        if any(not rows for _, _, rows in streams.values()):
            raise ValueError
        return [(layout, rows) for _, layout, rows in streams.values()]
    except (KeyError, IndexError, TypeError, AttributeError, ValueError, ZeroDivisionError):
        raise ValueError("오디오 트랙의 시간 또는 해시 확인 불가") from None


def samples(data):
    """Compare video packets in decode order, allowing a constant PTS offset and new timebase."""
    try:
        tick = Fraction(data["streams"][0]["time_base"])
        packets = data["packets"]
        start = packets[0]["pts"]
        if tick <= 0:
            raise ValueError
        for packet in packets:
            digest = packet["data_hash"]
            if not digest.startswith("SHA256:") or packet["duration"] <= 0:
                raise ValueError
            decode = (packet["dts"] - start) * tick if "dts" in packet else None
            yield (packet["pts"] - start) * tick, decode, packet["duration"] * tick, digest
    except (KeyError, IndexError, TypeError, AttributeError, ValueError, ZeroDivisionError):
        raise ValueError("영상 패킷의 시간 또는 해시 확인 불가") from None


def snapshot(data):
    tracks = data.get("streams", [])
    if len(tracks) != 1:
        raise ValueError("단일 영상 트랙만 비교할 수 있습니다")
    track = tracks[0]
    values = {key: track.get(key) for key in FIELDS}
    values["orientation"] = [(s.get("rotation"), s.get("displaymatrix"))
                             for s in track.get("side_data_list", []) if "displaymatrix" in s]
    tags = data.get("format", {}).get("tags", {})
    values[QR] = tags.get(QR)
    if values[QR] not in (None, "1"):
        raise ValueError("QR 처리 표시 형식 오류")
    for key in (REFERENCE, CAPTURE):
        if key not in tags:
            values[key] = None
            continue
        if key == CAPTURE and len(tags[key].encode()) > 65536:
            raise ValueError("촬영 정보 크기 초과")
        obj = json.loads(tags[key], object_pairs_hook=unique_object)
        if not isinstance(obj, dict):
            raise ValueError(f"{key} JSON 객체 필요")
        if key == REFERENCE and type(obj.get("appliedToPixels")) is not bool:
            raise ValueError("보정 적용 상태 형식 오류")
        if key == CAPTURE and not all(isinstance(value, str) for value in obj.values()):
            raise ValueError("촬영 정보의 문자열 필드 형식 오류")
        values[key] = obj
    return values


def compare(source, output, whole_copy=False):
    before, after = snapshot(source), snapshot(output)
    for label, data, values in (("입력", source, before), ("출력", output, after)):
        fps = data["streams"][0].get("avg_frame_rate", "unknown")
        print(label, "평균 FPS", fps, "QR", values[QR] or "미기록",
              "보정", (values[REFERENCE] or {}).get("appliedToPixels", "미기록"))
    changed = [k for k in before if before[k] != after[k]]
    if whole_copy:
        from itertools import zip_longest
        count = 0
        for left, right in zip_longest(samples(source), samples(output)):
            if left != right:
                changed.append("영상 패킷 수·표시 및 디코드 시각·길이·해시")
                break
            count += 1
        print("일치한 연속 영상 패킷", count)
        left_audio, right_audio = audio_tracks(source), audio_tracks(output)
        print("오디오 트랙 수", len(left_audio), "→", len(right_audio))
        if left_audio != right_audio:
            changed.append("오디오 트랙·영상 대비 시각·길이·해시")
    print("변경 항목", ", ".join(changed) or "없음")
    absent = [k for k in before if before[k] in (None, "unknown", "unspecified")]
    if absent:
        print("입력에서 확인 불가", ", ".join(absent))
    return int(bool(changed))


def verify_recording(report, mode, look, strength, require_hlg=False):
    """Validate the tagged, single-camera CRTSAV1005 readback. Do not print asset identifiers."""
    if (report.get("request_id") != "CRTSAV1005" or report.get("mode") != "video"
            or report.get("status") != "completed" or report.get("completed_cycles") != 1):
        raise ValueError("단일 영상 촬영 검증 미완료")
    assets = [row for row in report["measurements"] if row.get("metric") == "saved_asset"]
    expected = ["0", "1"] if mode == "horizon" else ["1"]
    if sorted(row.get("lutApplied", "") for row in assets) != expected:
        raise ValueError("저장본 수 또는 룩 적용 표시 불일치")
    for row in assets:
        if require_hlg and (row.get("color_primaries"), row.get("transfer_function"),
                            row.get("ycbcr_matrix")) != ("ITU_R_2020", "ITU_R_2100_HLG", "ITU_R_2020"):
            raise ValueError("MOV 트랙의 BT.2020 원색·HLG 전달 함수·BT.2020 행렬 확인 실패")
        if (row.get("capture_count") != "1" or row.get("lutRecipeVersion") != "1"
                or row.get("lutScope") != "full_frame" or row.get("lutIdentifier") != look
                or not 0 < strength <= 1 or not math.isclose(float(row["lutIntensity"]), strength)):
            raise ValueError("저장된 MOV의 룩 레시피 불일치")
        original = row["lutApplied"] == "0"
        if mode == "horizon" and row.get("capture_original") != ("true" if original else "false"):
            raise ValueError("Horizon 저장 역할과 룩 표시 충돌")
        if row.get("outputRole") not in (None, "original" if original else "processed"):
            raise ValueError("저장 역할 메타데이터 충돌")
        if (row.get("pts_regressions") != "0" or row.get("decoded_encoded_output_pts_match") != "true"
                or int(row.get("audio_samples", "0")) <= 0 or int(row.get("decoded_frames", "0")) <= 0):
            raise ValueError("MOV 디코딩·시각·오디오 확인 실패")
    print(mode, "MOV 룩·시간축·오디오 확인", len(assets))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--recording", choices=("live", "horizon"), help="CAM measurements.json 검증")
    parser.add_argument("--require-hlg", action="store_true", help="저장한 영상 트랙의 HLG 태그 확인")
    parser.add_argument("--look", default="shotguide-golden_years_film")
    parser.add_argument("--strength", type=float, default=0.8)
    parser.add_argument("--whole-copy", action="store_true", help="전체 무변환 복사의 영상·오디오 패킷과 동기 대조")
    args = parser.parse_args()
    try:
        if args.recording:
            if args.output or args.whole_copy:
                parser.error("촬영 검증은 보고서 한 개만 지정하세요")
            verify_recording(json.loads(args.source.read_text(), object_pairs_hook=unique_object),
                             args.recording, args.look, args.strength, args.require_hlg)
            sys.exit(0)
        if args.require_hlg:
            parser.error("--require-hlg는 --recording에만 사용하세요")
        if not args.output:
            parser.error("출력 영상 필요")
        sys.exit(compare(probe(args.source, args.whole_copy), probe(args.output, args.whole_copy), args.whole_copy))
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, AttributeError) as error:
        print("비교 불가", error if isinstance(error, ValueError) else type(error).__name__,
              file=sys.stderr)
        sys.exit(2)
