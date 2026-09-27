#!/usr/bin/env python3
"""Fail-closed offline analysis for the four-run ACTION2701 matched-motion capture.

Input is a directory tree containing one run directory per arm. Each run
directory must contain measurements.json, motion-samples.json, and the exact
PhotoKit original movie named by the saved_asset row in measurements.json.
"""

from __future__ import annotations

import argparse
import json
import math
import sys
from dataclasses import dataclass
from pathlib import Path
from statistics import median
from typing import Any

try:
    import cv2
    import numpy as np
except ImportError as error:  # pragma: no cover - depends on the selected host runtime
    print(
        "This analyzer needs numpy and OpenCV. Set PYTHONPATH to the supplied "
        "analysis-libs directory before running it.",
        file=sys.stderr,
    )
    raise SystemExit(2) from error


ARMS = ("high1", "action1", "action2", "high2")
PAIRS = (("high1", "action1"), ("high2", "action2"))
WINDOW_START = 10.0
WINDOW_END = 40.0
MIN_GYRO_RMS_RAD_S = 0.03
MIN_GYRO_PATH_RAD = 1.0
MIN_GYRO_SAMPLES = 2_400
MIN_FEATURES = 25
MIN_INLIER_RATIO = 0.20
MAX_AFFINE_RMSE_PX = 4.0
ANALYSIS_HZ = 30.0
MIN_INTERVAL_GYRO_PATH_RAD = 0.0005
MIN_NORMALIZED_INTERVALS = 450
MIN_GEOMETRY_INTERVALS = 600
BASELINE_TIMES = (3.0, 4.0, 5.0, 6.0, 7.0, 8.0)
NOMINAL_THERMAL_RAW_VALUE = "0"


class InvalidComparison(ValueError):
    pass


@dataclass
class Run:
    arm: str
    directory: Path
    report: dict[str, Any]
    environment: dict[str, Any]
    start_row: dict[str, str]
    motion_row: dict[str, str]
    asset_row: dict[str, str]
    samples: list[dict[str, Any]]
    video_path: Path
    start_uptime: float
    thermal_start: str
    thermal_end: str
    gyro_times: np.ndarray
    gyro_vectors: np.ndarray
    gyro_magnitudes: np.ndarray
    gyro_rms: float
    gyro_path: float
    samples_in_window: int
    motion_coverage_seconds: float
    motion_p95_gap_seconds: float
    video: dict[str, Any] | None = None
    zoom_scale_relative_to_high: float = 1.0


def _finite_number(value: Any, label: str) -> float:
    try:
        result = float(value)
    except (TypeError, ValueError):
        raise InvalidComparison(f"Missing or invalid {label}: {value!r}") from None
    if not math.isfinite(result):
        raise InvalidComparison(f"Non-finite {label}: {value!r}")
    return result


def _single_row(rows: list[dict[str, Any]], metric: str, where: Path) -> dict[str, str]:
    matches = [row for row in rows if row.get("metric") == metric]
    if len(matches) != 1:
        raise InvalidComparison(f"{where}: expected exactly one {metric} row, found {len(matches)}")
    return matches[0]


def _load_run(directory: Path, arm: str) -> Run:
    report_path = directory / "measurements.json"
    motion_path = directory / "motion-samples.json"
    if not report_path.is_file() or not motion_path.is_file():
        raise InvalidComparison(f"{directory}: requires measurements.json and motion-samples.json")
    report = json.loads(report_path.read_text())
    if report.get("status") != "completed":
        raise InvalidComparison(f"{report_path}: run status is {report.get('status')!r}, not completed")
    if report.get("request_id") != "ACTION2701-MATCHED" or report.get("arm") != arm:
        raise InvalidComparison(f"{report_path}: request/arm does not match required {arm}")
    rows = report.get("measurements")
    if not isinstance(rows, list):
        raise InvalidComparison(f"{report_path}: measurements must be an array")
    start = _single_row(rows, "matched_recording_start", report_path)
    motion = _single_row(rows, "matched_motion_window", report_path)
    end = _single_row(rows, "matched_recording_end", report_path)
    if motion.get("effective_action_crop_fov_readback") != "unavailable_from_AVFoundation":
        raise InvalidComparison(
            f"{report_path}: effective Action crop FOV readback must remain explicitly unavailable; "
            "the analyzer will estimate only a relative scale from static-scene imagery"
        )
    saved = [row for row in rows if row.get("metric") == "saved_asset"
             and row.get("source") == "PhotoKit_original_resource"]
    if len(saved) != 1:
        raise InvalidComparison(f"{report_path}: expected exactly one PhotoKit original resource row")
    asset = saved[0]

    expected_mode = "5" if arm.startswith("action") else "3"
    if start.get("choice") != ("action" if arm.startswith("action") else "high"):
        raise InvalidComparison(f"{report_path}: choice does not match {arm}")
    if start.get("movie_recording") != "true" or start.get("movie_supported") != "true":
        raise InvalidComparison(f"{report_path}: recording mode was not actively supported")
    if start.get("movie_active") != expected_mode or start.get("movie_preferred") != expected_mode:
        raise InvalidComparison(f"{report_path}: requested stabilization mode was not applied")
    if start.get("requested_active_mode") != expected_mode:
        raise InvalidComparison(f"{report_path}: wrong expected mode in start readback")
    actual_lens_type = start.get("device_lens", "")
    if actual_lens_type != "AVCaptureDeviceTypeBuiltInWideAngleCamera":
        raise InvalidComparison(
            f"{report_path}: active camera is not the physical built-in wide-angle type"
        )
    if asset.get("pts_regressions") != "0":
        raise InvalidComparison(f"{report_path}: saved movie has PTS regressions")
    if asset.get("decoded_frames") != asset.get("nonblack_frames_sampled_luma"):
        raise InvalidComparison(f"{report_path}: saved movie has missing/black decoded frames")
    if int(asset.get("audio_samples", "0")) <= 0:
        raise InvalidComparison(f"{report_path}: saved movie has no decoded audio samples")
    if _finite_number(asset.get("duration"), f"{arm} saved duration") < 59.0:
        raise InvalidComparison(f"{report_path}: saved movie is shorter than 59 seconds")

    movie_name = asset.get("file")
    if not movie_name:
        raise InvalidComparison(f"{report_path}: saved PhotoKit original has no exported filename")
    video_path = directory / movie_name
    if not video_path.is_file():
        raise InvalidComparison(f"{video_path}: PhotoKit original movie file is missing")

    sample_rows = json.loads(motion_path.read_text())
    if not isinstance(sample_rows, list) or not sample_rows:
        raise InvalidComparison(f"{motion_path}: motion sample array is empty")
    start_uptime = _finite_number(start.get("recording_start_observed_uptime"),
                                  f"{arm} recording start monotonic time")
    if motion.get("sample_file") != "motion-samples.json":
        raise InvalidComparison(f"{report_path}: motion row does not identify the captured sample file")
    thermal_start = start.get("recording_start_thermal_state", "")
    thermal_end = motion.get("recording_stop_thermal_state", "")
    if not thermal_start or not thermal_end or thermal_start != thermal_end:
        raise InvalidComparison(f"{report_path}: thermal state changed or is missing within {arm}")
    if end.get("recording_start_thermal_state") != thermal_start \
            or end.get("recording_stop_thermal_state") != thermal_end:
        raise InvalidComparison(f"{report_path}: thermal readbacks disagree")

    selected: list[tuple[float, np.ndarray, float]] = []
    for sample in sample_rows:
        uptime = _finite_number(sample.get("callbackUptime"), f"{arm} callback uptime")
        cm_timestamp = _finite_number(sample.get("coreMotionTimestamp"), f"{arm} CoreMotion timestamp")
        if not isinstance(sample.get("userAcceleration"), list) or len(sample["userAcceleration"]) != 3:
            raise InvalidComparison(f"{motion_path}: malformed userAcceleration vector")
        if not isinstance(sample.get("attitude"), list) or len(sample["attitude"]) != 3:
            raise InvalidComparison(f"{motion_path}: malformed attitude vector")
        relative_time = uptime - start_uptime
        if WINDOW_START <= relative_time <= WINDOW_END:
            gyro = sample.get("rotationRate")
            if not isinstance(gyro, list) or len(gyro) != 3:
                raise InvalidComparison(f"{motion_path}: malformed rotationRate vector")
            for component in sample["userAcceleration"] + sample["attitude"]:
                _finite_number(component, f"{arm} motion sample component")
            selected.append((relative_time, np.array(
                [_finite_number(x, f"{arm} gyro component") for x in gyro], dtype=np.float64),
                uptime - cm_timestamp))
    selected.sort(key=lambda item: item[0])
    if len(selected) < MIN_GYRO_SAMPLES:
        raise InvalidComparison(
            f"{arm}: only {len(selected)} gyro samples in {WINDOW_START:g}–{WINDOW_END:g}s; "
            f"need at least {MIN_GYRO_SAMPLES}"
        )
    if int(motion.get("sample_count", "-1")) != len(selected):
        raise InvalidComparison(
            f"{report_path}: motion-window count does not match captured samples "
            f"({motion.get('sample_count')} versus {len(selected)})"
        )
    declared_start = _finite_number(motion.get("window_start_uptime"), f"{arm} declared motion start")
    declared_end = _finite_number(motion.get("window_end_uptime"), f"{arm} declared motion end")
    if abs(declared_start - (start_uptime + WINDOW_START)) > 0.05 \
            or abs(declared_end - (start_uptime + WINDOW_END)) > 0.05:
        raise InvalidComparison(f"{report_path}: motion window does not match the common 10–40s interval")
    for key, actual in (
        ("core_motion_to_uptime_offset_start_s", selected[0][2]),
        ("core_motion_to_uptime_offset_end_s", selected[-1][2]),
    ):
        declared = _finite_number(motion.get(key), f"{arm} {key}")
        if abs(declared - actual) > 0.02:
            raise InvalidComparison(f"{report_path}: CoreMotion/uptime clock offset readback disagrees")
    times = np.array([item[0] for item in selected], dtype=np.float64)
    vectors = np.stack([item[1] for item in selected])
    gaps = np.diff(times)
    coverage = float(times[-1] - times[0])
    p95_gap = float(np.percentile(gaps, 95)) if len(gaps) else math.inf
    if coverage < 29.5 or p95_gap > 0.025 or np.any(gaps <= 0):
        raise InvalidComparison(
            f"{arm}: gyro timing insufficient (coverage={coverage:.3f}s, p95 gap={p95_gap:.4f}s)"
        )
    magnitudes = np.linalg.norm(vectors, axis=1)
    rms = float(np.sqrt(np.mean(np.square(magnitudes))))
    angular_path = float(np.sum(0.5 * (magnitudes[1:] + magnitudes[:-1]) * gaps))
    if rms < MIN_GYRO_RMS_RAD_S or angular_path < MIN_GYRO_PATH_RAD:
        raise InvalidComparison(
            f"{arm}: insufficient physical gyro excitation "
            f"(RMS={rms:.4f} rad/s, path={angular_path:.3f} rad)"
        )

    environment = report.get("environment")
    if not isinstance(environment, dict):
        raise InvalidComparison(f"{report_path}: missing environment readback")
    if environment.get("low_power") != "false":
        raise InvalidComparison(f"{report_path}: Low Power Mode must be off for a matched comparison")
    if start.get("effective_action_crop_fov_readback") not in (None, "unavailable_from_AVFoundation"):
        raise InvalidComparison(f"{report_path}: unexpected effective crop FOV assertion")
    return Run(
        arm=arm, directory=directory, report=report, environment=environment,
        start_row=start, motion_row=motion, asset_row=asset,
        samples=sample_rows, video_path=video_path, start_uptime=start_uptime,
        thermal_start=thermal_start, thermal_end=thermal_end,
        gyro_times=times, gyro_vectors=vectors, gyro_magnitudes=magnitudes,
        gyro_rms=rms, gyro_path=angular_path, samples_in_window=len(selected),
        motion_coverage_seconds=coverage, motion_p95_gap_seconds=p95_gap,
    )


def _format_key(run: Run) -> tuple[int, int, float, str]:
    try:
        width = int(run.start_row["common_requested_width"])
        height = int(run.start_row["common_requested_height"])
        fps = float(run.start_row["common_requested_fps"])
        lens = run.start_row["common_physical_lens_id"]
    except (KeyError, TypeError, ValueError):
        raise InvalidComparison(f"{run.arm}: missing common physical format/FPS/lens request") from None
    actual_size = run.start_row.get("device_format")
    if actual_size != f"{width}x{height}":
        raise InvalidComparison(f"{run.arm}: actual format {actual_size!r} differs from requested common size")
    actual_fps = _finite_number(run.start_row.get("device_fps"), f"{run.arm} active FPS")
    if abs(actual_fps - fps) > 0.5:
        raise InvalidComparison(f"{run.arm}: actual FPS {actual_fps:.3f} differs from common {fps:.3f}")
    if run.start_row.get("effective_action_crop_fov_readback") not in (
        None, "unavailable_from_AVFoundation"
    ):
        raise InvalidComparison(f"{run.arm}: cannot treat sensor-format FOV as stabilized output FOV")
    return width, height, fps, lens


def _validate_matched_runs(runs: dict[str, Run]) -> dict[str, Any]:
    keys = {arm: _format_key(run) for arm, run in runs.items()}
    if len(set(keys.values())) != 1:
        raise InvalidComparison(f"Capture formats, FPS, or physical lens differ: {keys}")
    environment_keys = {
        arm: tuple(run.environment.get(name) for name in ("device_model", "os", "low_power", "thermal"))
        for arm, run in runs.items()
    }
    if len(set(environment_keys.values())) != 1:
        raise InvalidComparison(f"Device/OS/power conditions differ: {environment_keys}")
    thermal = {arm: (run.thermal_start, run.thermal_end) for arm, run in runs.items()}
    if len({value[0] for value in thermal.values()}) != 1:
        raise InvalidComparison(f"Thermal states differ across arms: {thermal}")
    if any(values[3] != NOMINAL_THERMAL_RAW_VALUE for values in environment_keys.values()) \
            or any(start != NOMINAL_THERMAL_RAW_VALUE or end != NOMINAL_THERMAL_RAW_VALUE
                   for start, end in thermal.values()):
        raise InvalidComparison(
            f"All four recordings must be at nominal thermal raw value 0 "
            f"(environment={environment_keys}, recording={thermal})"
        )
    if len({run.report.get("run_id") for run in runs.values()}) != 4:
        raise InvalidComparison("Run IDs must be unique across the four arms")
    return {
        "device_model": next(iter(environment_keys.values()))[0],
        "os": next(iter(environment_keys.values()))[1],
        "low_power": next(iter(environment_keys.values()))[2],
        "environment_thermal_raw_value": next(iter(environment_keys.values()))[3],
        "thermal_state_by_arm": {arm: pair[0] for arm, pair in thermal.items()},
        "common_format": {
            "width": keys["high1"][0],
            "height": keys["high1"][1],
            "fps": keys["high1"][2],
            "physical_lens_id": keys["high1"][3],
        },
    }


def _read_video(path: Path, nominal_fps: float) -> dict[str, Any]:
    capture = cv2.VideoCapture(str(path))
    if not capture.isOpened():
        raise InvalidComparison(f"{path}: OpenCV could not open the PhotoKit original")
    width = int(capture.get(cv2.CAP_PROP_FRAME_WIDTH))
    height = int(capture.get(cv2.CAP_PROP_FRAME_HEIGHT))
    container_fps = float(capture.get(cv2.CAP_PROP_FPS))
    if width < 64 or height < 64 or not math.isfinite(container_fps) or container_fps <= 0:
        capture.release()
        raise InvalidComparison(f"{path}: invalid decoded video dimensions or frame rate")
    if abs(container_fps - nominal_fps) > max(1.0, nominal_fps * 0.02):
        capture.release()
        raise InvalidComparison(
            f"{path}: decoded FPS {container_fps:.3f} differs from PhotoKit nominal {nominal_fps:.3f}"
        )

    pts: list[float] = []
    sample_frames: dict[float, np.ndarray] = {}
    baseline_frames: dict[float, tuple[float, np.ndarray]] = {}
    baseline_index = 0
    next_analysis = WINDOW_START
    sample_period = 1.0 / ANALYSIS_HZ
    analysis_scale = min(1.0, 1_280.0 / max(width, height))
    decoded_in_window = 0
    decode_index = 0
    first_pts: float | None = None
    decode_errors = 0
    while True:
        ok, frame = capture.read()
        if not ok:
            break
        decode_index += 1
        pos_ms = float(capture.get(cv2.CAP_PROP_POS_MSEC))
        if not math.isfinite(pos_ms) or pos_ms < 0:
            decode_errors += 1
            continue
        timestamp = pos_ms / 1_000.0
        if first_pts is None:
            first_pts = timestamp
        timestamp -= first_pts
        pts.append(timestamp)
        if WINDOW_START <= timestamp <= WINDOW_END:
            decoded_in_window += 1
        if baseline_index < len(BASELINE_TIMES) and timestamp >= BASELINE_TIMES[baseline_index]:
            target = BASELINE_TIMES[baseline_index]
            if timestamp - target > 0.05:
                capture.release()
                raise InvalidComparison(
                    f"{path}: no decoded frame within 50ms after static baseline time {target:.1f}s"
                )
            baseline_gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
            if analysis_scale < 1.0:
                baseline_gray = cv2.resize(
                    baseline_gray, None, fx=analysis_scale, fy=analysis_scale,
                    interpolation=cv2.INTER_AREA
                )
            baseline_frames[target] = (timestamp, baseline_gray)
            baseline_index += 1
        if timestamp + 1e-6 >= next_analysis and WINDOW_START <= timestamp <= WINDOW_END:
            gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
            if analysis_scale < 1.0:
                gray = cv2.resize(gray, None, fx=analysis_scale, fy=analysis_scale,
                                  interpolation=cv2.INTER_AREA)
            sample_frames[timestamp] = gray
            while next_analysis <= timestamp:
                next_analysis += sample_period
    capture.release()
    if set(baseline_frames) != set(BASELINE_TIMES):
        missing = sorted(set(BASELINE_TIMES) - set(baseline_frames))
        raise InvalidComparison(f"{path}: missing static baseline frames at {missing}")
    if len(pts) < int(nominal_fps * 40):
        raise InvalidComparison(f"{path}: decoded only {len(pts)} frames from a nominal 60-second source")
    window_pts = np.array([time for time in pts if WINDOW_START <= time <= WINDOW_END], dtype=np.float64)
    if len(window_pts) < int(nominal_fps * 29):
        raise InvalidComparison(f"{path}: too few decoded frames in the 10–40 second motion window")
    if np.any(np.diff(window_pts) <= 0):
        raise InvalidComparison(f"{path}: movie PTS duplicates or regresses in the motion window")
    intervals = np.diff(window_pts)
    expected = 1.0 / nominal_fps
    missing_intervals = int(np.sum(np.maximum(0, np.rint(intervals / expected).astype(int) - 1)))
    dropped_intervals = int(np.sum(intervals > expected * 1.5))
    cadence_p95 = float(np.percentile(intervals, 95)) if len(intervals) else math.inf
    if not sample_frames:
        raise InvalidComparison(f"{path}: no analysis frames were sampled")
    sampled_times = np.array(sorted(sample_frames), dtype=np.float64)
    actual_analysis_rate = (
        1.0 / float(np.median(np.diff(sampled_times))) if len(sampled_times) > 1 else 0.0
    )
    if actual_analysis_rate < 29.5:
        raise InvalidComparison(
            f"{path}: actual PTS analysis cadence is {actual_analysis_rate:.2f}Hz; "
            "at least 29.5Hz is required to resolve the 1–12Hz band"
        )

    blur_values = [float(cv2.Laplacian(gray, cv2.CV_64F).var()) for gray in sample_frames.values()]
    return {
        "path": path,
        "width": width,
        "height": height,
        "nominal_fps": nominal_fps,
        "container_fps": container_fps,
        "pts": window_pts,
        "sample_frames": sample_frames,
        "baseline_frames": baseline_frames,
        "analysis_scale": analysis_scale,
        "decoded_frames_in_10_40s": decoded_in_window,
        "sampled_frames": len(sample_frames),
        "actual_analysis_pts_rate_hz": actual_analysis_rate,
        "pts_regressions": 0,
        "dropped_intervals_gt_1_5_expected": dropped_intervals,
        "estimated_missing_frames": missing_intervals,
        "cadence_interval_p95_seconds": cadence_p95,
        "decode_errors": decode_errors,
        "laplacian_variance_median": float(median(blur_values)),
    }


def _features(image: np.ndarray) -> tuple[list[Any], np.ndarray | None]:
    detector = cv2.ORB_create(nfeatures=1_200, scaleFactor=1.2, nlevels=8, fastThreshold=7)
    keypoints, descriptors = detector.detectAndCompute(image, None)
    return keypoints, descriptors


def _fit_affine(source: np.ndarray, target: np.ndarray) -> dict[str, Any]:
    kp1, desc1 = _features(source)
    kp2, desc2 = _features(target)
    if desc1 is None or desc2 is None or len(kp1) < MIN_FEATURES or len(kp2) < MIN_FEATURES:
        raise InvalidComparison("Insufficient ORB texture features for robust affine image-motion fit")
    matcher = cv2.BFMatcher(cv2.NORM_HAMMING)
    pairs = matcher.knnMatch(desc1, desc2, k=2)
    matches = [first for first, second in pairs if first.distance < 0.72 * second.distance]
    if len(matches) < MIN_FEATURES:
        raise InvalidComparison(f"Only {len(matches)} ratio-tested feature matches; need {MIN_FEATURES}")
    points1 = np.float32([kp1[item.queryIdx].pt for item in matches])
    points2 = np.float32([kp2[item.trainIdx].pt for item in matches])
    affine, inliers = cv2.estimateAffinePartial2D(
        points1, points2, method=cv2.RANSAC, ransacReprojThreshold=3.0,
        maxIters=1_000, confidence=0.99, refineIters=10,
    )
    if affine is None or inliers is None:
        raise InvalidComparison("Robust affine estimator found no consistent scene transform")
    mask = inliers.ravel().astype(bool)
    inlier_count = int(np.sum(mask))
    inlier_ratio = inlier_count / len(matches)
    if inlier_count < MIN_FEATURES or inlier_ratio < MIN_INLIER_RATIO:
        raise InvalidComparison(
            f"Weak affine fit: {inlier_count}/{len(matches)} inliers ({inlier_ratio:.3f})"
        )
    predicted = cv2.transform(points1[mask][None, :, :], affine)[0]
    errors = np.linalg.norm(predicted - points2[mask], axis=1)
    rmse = float(np.sqrt(np.mean(errors ** 2)))
    if not math.isfinite(rmse) or rmse > MAX_AFFINE_RMSE_PX:
        raise InvalidComparison(f"Affine reprojection RMSE {rmse:.2f}px exceeds limit")
    a, b, tx = affine[0]
    c, d, ty = affine[1]
    scale = math.sqrt(a * a + c * c)
    angle = math.atan2(c, a)
    return {
        "affine": affine,
        "match_count": len(matches),
        "inlier_count": inlier_count,
        "outlier_count": len(matches) - inlier_count,
        "inlier_ratio": inlier_ratio,
        "rmse_px": rmse,
        "scale": scale,
        "angle_rad": angle,
        "translation_x": float(tx),
        "translation_y": float(ty),
    }


def _estimate_relative_output_scale(high: Run, action: Run) -> dict[str, Any]:
    high_frames = high.video["baseline_frames"]
    action_frames = action.video["baseline_frames"]
    required = set(BASELINE_TIMES)
    if set(high_frames) != required or set(action_frames) != required:
        raise InvalidComparison(
            f"{high.arm}/{action.arm}: all six static baseline times are required"
        )
    scales: list[float] = []
    fits: list[dict[str, Any]] = []
    used_high_times: set[float] = set()
    used_action_times: set[float] = set()
    for target_time in BASELINE_TIMES:
        high_time, high_image = high_frames[target_time]
        action_time, action_image = action_frames[target_time]
        if abs(high_time - target_time) > 0.05 or abs(action_time - target_time) > 0.05:
            raise InvalidComparison(
                f"{high.arm}/{action.arm}: baseline frame for {target_time:.1f}s is not within 50ms"
            )
        if abs(high_time - action_time) > 0.05 \
                or high_time in used_high_times or action_time in used_action_times:
            raise InvalidComparison(
                f"{high.arm}/{action.arm}: baseline frames are not distinct and synchronized"
            )
        used_high_times.add(high_time)
        used_action_times.add(action_time)
        fit = _fit_affine(high_image, action_image)
        scales.append(fit["scale"])
        fits.append({
            "target_time_s": target_time,
            "high_time_s": high_time,
            "action_time_s": action_time,
            "scale_action_relative_to_high": fit["scale"],
            "match_count": fit["match_count"],
            "inlier_count": fit["inlier_count"],
            "inlier_ratio": fit["inlier_ratio"],
            "outlier_count": fit["outlier_count"],
            "rmse_px": fit["rmse_px"],
        })
    if len(scales) != len(BASELINE_TIMES):
        raise InvalidComparison(f"{high.arm}/{action.arm}: all six baseline scale fits are required")
    center = float(median(scales))
    relative_deviation = max(abs(scale / center - 1) for scale in scales)
    if not 0.5 <= center <= 2.5 or relative_deviation > 0.12:
        raise InvalidComparison(
            f"{high.arm}/{action.arm}: relative output crop scale is inconsistent "
            f"(median={center:.4f}, max deviation={relative_deviation:.1%})"
        )
    return {
        "scale_action_pixels_per_high_pixel": center,
        "normalized_scene_span_ratio_action_over_high": 1.0 / center,
        "scale_fit_max_relative_deviation": relative_deviation,
        "scale_fits": fits,
        "scale_fit_count": len(fits),
    }


def _integrated_gyro_between(run: Run, start: float, end: float) -> float:
    if end <= start:
        return 0.0
    inside = (run.gyro_times > start) & (run.gyro_times < end)
    times = np.concatenate(([start], run.gyro_times[inside], [end]))
    vectors = np.stack([
        np.interp(times, run.gyro_times, run.gyro_vectors[:, axis])
        for axis in range(3)
    ], axis=1)
    magnitudes = np.linalg.norm(vectors, axis=1)
    return float(np.sum(0.5 * (magnitudes[1:] + magnitudes[:-1]) * np.diff(times)))


def _band_stats(
    times: np.ndarray,
    values: np.ndarray,
    sample_rate: float,
    lower_hz: float,
    upper_hz: float,
    integrate_rate: bool = False,
) -> dict[str, float]:
    if len(times) < 64 or np.any(np.diff(times) <= 0):
        raise InvalidComparison("Insufficient or invalid timestamps for motion spectrum")
    if values.ndim == 1:
        values = values[:, None]
    uniform = np.arange(times[0], times[-1] + 1e-9, 1.0 / sample_rate)
    if len(uniform) < 64:
        raise InvalidComparison("Motion spectrum window is too short")
    resampled = np.stack([
        np.interp(uniform, times, values[:, axis]) for axis in range(values.shape[1])
    ], axis=1)
    window = np.hanning(len(uniform))
    window_power = float(np.mean(window ** 2))
    frequencies = np.fft.rfftfreq(len(uniform), d=1.0 / sample_rate)
    band = (frequencies >= lower_hz) & (frequencies <= upper_hz)
    band[0] = False
    if not np.any(band):
        raise InvalidComparison("Requested motion band has no FFT bins")
    spectrum = np.fft.rfft(
        (resampled - np.mean(resampled, axis=0)) * window[:, None], axis=0
    )
    power = np.sum(np.abs(spectrum) ** 2, axis=1)
    weights = np.full(len(frequencies), 2.0)
    weights[0] = 1.0
    if len(uniform) % 2 == 0:
        weights[-1] = 1.0
    band_power = power[band] * weights[band]
    if integrate_rate:
        band_power = band_power / np.square(2.0 * math.pi * frequencies[band])
    # numpy's default forward FFT is unnormalized. Parseval gives mean-square
    # as sum(|X|^2) / N^2; divide by mean(window^2) to undo Hann attenuation.
    rms = math.sqrt(float(np.sum(band_power)) / (len(uniform) ** 2) / window_power)
    peak = float(frequencies[np.flatnonzero(band)[int(np.argmax(band_power))]])
    return {
        "rms": rms,
        "dominant_frequency_hz": peak,
        "sample_count": float(len(uniform)),
        "sample_rate_hz": sample_rate,
    }


def _analyze_image_motion(run: Run) -> dict[str, Any]:
    video = run.video
    samples = video["sample_frames"]
    ordered = sorted(samples.items())
    normalized_pairs: list[dict[str, float]] = []
    fit_stats: list[dict[str, float]] = []
    translation_samples: list[tuple[float, float, float, float]] = []
    candidate_intervals = 0
    h, w = next(iter(samples.values())).shape
    center_x, center_y = w / 2.0, h / 2.0
    corners = np.array([
        [0.0, 0.0], [w - 1.0, 0.0],
        [0.0, h - 1.0], [w - 1.0, h - 1.0],
    ], dtype=np.float32)
    for (time1, image1), (time2, image2) in zip(ordered, ordered[1:]):
        dt = time2 - time1
        if time1 < WINDOW_START or time2 > WINDOW_END:
            continue
        if not (1.0 / ANALYSIS_HZ - 0.0033) <= dt <= (1.0 / ANALYSIS_HZ + 0.0033):
            continue
        candidate_intervals += 1
        # Movie PTS is relative to its first frame. Align it to the app's
        # observed recording-start uptime; the boundary uncertainty is reported.
        gyro_start = time1
        gyro_end = time2
        gyro_path = _integrated_gyro_between(run, gyro_start, gyro_end)
        fit = _fit_affine(image1, image2)
        affine = fit["affine"]
        mapped = cv2.transform(corners[None, :, :], affine)[0]
        corner_displacements = np.linalg.norm(mapped - corners, axis=1)
        frame_rms = float(np.sqrt(np.mean(np.square(corner_displacements))))
        center = np.array([center_x, center_y], dtype=np.float32)
        mapped_center = cv2.transform(center[None, None, :], affine)[0, 0]
        translation = mapped_center - center
        # Convert downsampled flow to High-output scene-scale pixels. This is
        # not an angular FOV conversion.
        zoom = run.zoom_scale_relative_to_high
        pixel_scale = 1.0 / video["analysis_scale"] / zoom
        high_equivalent_rms = frame_rms * pixel_scale
        high_translation = translation * pixel_scale
        mid_time = 0.5 * (time1 + time2)
        translation_samples.append((
            mid_time, float(high_translation[0]), float(high_translation[1]),
            float(fit["angle_rad"]),
        ))
        fit_stats.append({
            "match_count": float(fit["match_count"]),
            "outlier_count": float(fit["outlier_count"]),
            "inlier_ratio": fit["inlier_ratio"],
            "rmse_px": fit["rmse_px"],
            "scale": fit["scale"],
            "angle_rad": fit["angle_rad"],
            "frame_rms_px_high_equivalent": high_equivalent_rms,
            "frame_rate_px_s_high_equivalent": high_equivalent_rms / dt,
        })
        if gyro_path > MIN_INTERVAL_GYRO_PATH_RAD:
            normalized_pairs.append({
                "time_mid_s": mid_time,
                "dt_s": dt,
                "frame_rms_px_high_equivalent": high_equivalent_rms,
                "input_gyro_path_rad": gyro_path,
                "residual_px_per_input_gyro_rad": high_equivalent_rms / gyro_path,
            })
    if len(fit_stats) < MIN_GEOMETRY_INTERVALS:
        raise InvalidComparison(f"{run.arm}: only {len(fit_stats)} valid >=30Hz geometry fits")
    geometry_fraction = len(fit_stats) / max(1, candidate_intervals)
    normalized_fraction = len(normalized_pairs) / max(1, len(fit_stats))
    if geometry_fraction < 0.75 or len(normalized_pairs) < MIN_NORMALIZED_INTERVALS \
            or normalized_fraction < 0.50:
        raise InvalidComparison(
            f"{run.arm}: inadequate high-rate geometry/gyro coverage "
            f"(geometry={geometry_fraction:.1%}, normalized={normalized_fraction:.1%})"
        )
    residuals = np.array([pair["residual_px_per_input_gyro_rad"] for pair in normalized_pairs])
    frame_rates = np.array([stat["frame_rate_px_s_high_equivalent"] for stat in fit_stats])
    if np.any(~np.isfinite(residuals)) or np.any(~np.isfinite(frame_rates)):
        raise InvalidComparison(f"{run.arm}: non-finite image motion metric")
    translation_data = np.array(translation_samples, dtype=np.float64)
    translation_times = translation_data[:, 0]
    cumulative_translation = np.cumsum(translation_data[:, 1:3], axis=0)
    cumulative_rotation = np.cumsum(translation_data[:, 3], axis=0)
    pan_band = _band_stats(translation_times, cumulative_translation, ANALYSIS_HZ, 0.1, 0.9)
    tremor_band = _band_stats(translation_times, cumulative_translation, ANALYSIS_HZ, 1.0, 12.0)
    rotation_band = _band_stats(
        translation_times, cumulative_rotation, ANALYSIS_HZ, 1.0, 12.0
    )
    gyro_band_rate = _band_stats(
        run.gyro_times, run.gyro_vectors, ANALYSIS_HZ, 1.0, 12.0
    )
    gyro_band_angle = _band_stats(
        run.gyro_times, run.gyro_vectors, ANALYSIS_HZ, 1.0, 12.0, integrate_rate=True
    )
    if gyro_band_angle["rms"] < 1e-5:
        raise InvalidComparison(f"{run.arm}: insufficient 1–12Hz gyro energy to normalize tremor motion")
    high_equivalent_radius = 0.5 * math.hypot(w / video["analysis_scale"], h / video["analysis_scale"]) / run.zoom_scale_relative_to_high
    residual_band_pixels = math.hypot(
        tremor_band["rms"], rotation_band["rms"] * high_equivalent_radius
    )
    return {
        "valid_geometry_interval_count": len(fit_stats),
        "valid_geometry_fraction": geometry_fraction,
        "normalized_interval_count": len(normalized_pairs),
        "normalized_interval_fraction": normalized_fraction,
        "median_matches": float(median(stat["match_count"] for stat in fit_stats)),
        "median_inlier_ratio": float(median(stat["inlier_ratio"] for stat in fit_stats)),
        "median_outlier_count": float(median(stat["outlier_count"] for stat in fit_stats)),
        "p95_affine_rmse_px": float(np.percentile([stat["rmse_px"] for stat in fit_stats], 95)),
        "affine_scale_median": float(median(stat["scale"] for stat in fit_stats)),
        "affine_angle_abs_p95_rad": float(np.percentile(
            [abs(stat["angle_rad"]) for stat in fit_stats], 95)),
        "full_adjacent_visual_motion_rate_rms_high_equivalent_px_s": float(np.sqrt(np.mean(frame_rates ** 2))),
        "full_adjacent_motion_normalized_median_high_equivalent_px_per_gyro_rad": float(median(residuals)),
        "full_adjacent_motion_normalized_p95_high_equivalent_px_per_gyro_rad": float(np.percentile(residuals, 95)),
        "sub_1hz_deliberate_pan_translation_rms_high_equivalent_px": pan_band["rms"],
        "one_to_twelve_hz_residual_translation_rms_high_equivalent_px": tremor_band["rms"],
        "one_to_twelve_hz_residual_translation_dominant_frequency_hz": tremor_band["dominant_frequency_hz"],
        "one_to_twelve_hz_residual_rotation_rms_rad": rotation_band["rms"],
        "one_to_twelve_hz_residual_combined_rms_high_equivalent_px": residual_band_pixels,
        "one_to_twelve_hz_input_gyro_angle_rms_rad": gyro_band_angle["rms"],
        "one_to_twelve_hz_normalized_residual_px_per_gyro_rad": residual_band_pixels / gyro_band_angle["rms"],
        "one_to_twelve_hz_input_gyro_rate_rms_rad_s": gyro_band_rate["rms"],
        "blur_laplacian_variance_median": video["laplacian_variance_median"],
        "geometry_samples": normalized_pairs,
        "analysis_sampling_hz": ANALYSIS_HZ,
        "actual_analysis_pts_rate_hz": video["actual_analysis_pts_rate_hz"],
        "analysis_frequency_limit_hz": 12.0,
        "low_gyro_intervals_excluded": len(fit_stats) - len(normalized_pairs),
    }


def _gyro_trace_correlation(first: Run, second: Run) -> float:
    shared = np.arange(WINDOW_START, WINDOW_END + 0.001, 0.1)
    a = np.interp(shared, first.gyro_times, first.gyro_magnitudes)
    b = np.interp(shared, second.gyro_times, second.gyro_magnitudes)
    if np.std(a) < 1e-8 or np.std(b) < 1e-8:
        return float("nan")
    return float(np.corrcoef(a, b)[0, 1])


def _percent_degradation(action_value: float, high_value: float, lower_is_worse: bool = False) -> float:
    if high_value <= 1e-12:
        if lower_is_worse:
            return 0.0 if action_value >= high_value else 100.0
        return 0.0 if action_value <= high_value else 100.0
    return ((high_value - action_value) if lower_is_worse
            else (action_value - high_value)) / high_value * 100.0


def _quality_review(high_video: dict[str, Any], action_video: dict[str, Any],
                    high_image: dict[str, Any], action_image: dict[str, Any]) -> tuple[dict[str, float], list[str]]:
    changes = {
        "affine_p95_rmse_degradation_percent": _percent_degradation(
            action_image["p95_affine_rmse_px"], high_image["p95_affine_rmse_px"]
        ),
        "blur_laplacian_degradation_percent": _percent_degradation(
            action_image["blur_laplacian_variance_median"],
            high_image["blur_laplacian_variance_median"],
            lower_is_worse=True,
        ),
        "drop_rate_degradation_percent": _percent_degradation(
            action_video["estimated_missing_frames"] /
            max(1, action_video["decoded_frames_in_10_40s"]),
            high_video["estimated_missing_frames"] /
            max(1, high_video["decoded_frames_in_10_40s"]),
        ),
        "affine_inlier_ratio_degradation_percent": _percent_degradation(
            action_image["median_inlier_ratio"], high_image["median_inlier_ratio"],
            lower_is_worse=True,
        ),
    }
    return changes, [name for name, value in changes.items() if value > 10.0]


def analyze(root: Path) -> dict[str, Any]:
    if not root.is_dir():
        raise InvalidComparison(f"Input root does not exist or is not a directory: {root}")
    runs: dict[str, Run] = {}
    for arm in ARMS:
        candidates = sorted(root.glob(f"**/{arm}-*/measurements.json"))
        if not candidates:
            candidates = sorted(root.glob(f"**/{arm}/measurements.json"))
        if len(candidates) != 1:
            raise InvalidComparison(
                f"Expected exactly one {arm} measurements.json below {root}, found {len(candidates)}"
            )
        runs[arm] = _load_run(candidates[0].parent, arm)

    common = _validate_matched_runs(runs)
    for arm, run in runs.items():
        fps = _finite_number(run.asset_row.get("fps"), f"{arm} saved video FPS")
        run.video = _read_video(run.video_path, fps)
        expected_dimensions = {
            (common["common_format"]["width"], common["common_format"]["height"]),
            (common["common_format"]["height"], common["common_format"]["width"]),
        }
        if (run.video["width"], run.video["height"]) not in expected_dimensions:
            raise InvalidComparison(
                f"{arm}: PhotoKit movie dimensions {run.video['width']}x{run.video['height']} "
                f"do not match the selected sensor format"
            )
    for high_arm, action_arm in PAIRS:
        scale = _estimate_relative_output_scale(runs[high_arm], runs[action_arm])
        runs[high_arm].zoom_scale_relative_to_high = 1.0
        runs[action_arm].zoom_scale_relative_to_high = scale["scale_action_pixels_per_high_pixel"]
        runs[action_arm].video["relative_output_scale"] = scale

    run_results: dict[str, Any] = {}
    for arm, run in runs.items():
        run_results[arm] = {
            "requested_choice": run.start_row["choice"],
            "applied_mode_raw_value": run.start_row["movie_active"],
            "device_format": run.start_row["device_format"],
            "actual_fps": float(run.start_row["device_fps"]),
            "thermal_state_start_end": [run.thermal_start, run.thermal_end],
            "core_motion": {
                "samples_in_10_40s": run.samples_in_window,
                "coverage_seconds": run.motion_coverage_seconds,
                "p95_sample_gap_seconds": run.motion_p95_gap_seconds,
                "gyro_magnitude_rms_rad_s": run.gyro_rms,
                "gyro_angular_path_rad": run.gyro_path,
                "source_file": "motion-samples.json",
                "time_alignment": "callback uptime relative to recording_start_observed_uptime; boundary uncertainty <= observed start delay",
            },
            "video": {
                key: value for key, value in run.video.items()
                if key not in {"path", "sample_frames", "baseline_frames", "pts"}
            },
            "image_motion": _analyze_image_motion(run),
        }

    comparisons = []
    for high_arm, action_arm in PAIRS:
        high = runs[high_arm]
        action = runs[action_arm]
        gyro_rms_ratio = action.gyro_rms / high.gyro_rms
        gyro_path_ratio = action.gyro_path / high.gyro_path
        correlation = _gyro_trace_correlation(high, action)
        if not 0.67 <= gyro_rms_ratio <= 1.50:
            raise InvalidComparison(
                f"{high_arm}/{action_arm}: gyro RMS differs too much for matched movement "
                f"(ratio={gyro_rms_ratio:.3f})"
            )
        if not 0.67 <= gyro_path_ratio <= 1.50:
            raise InvalidComparison(
                f"{high_arm}/{action_arm}: integrated gyro path differs too much "
                f"(ratio={gyro_path_ratio:.3f})"
            )
        if not math.isfinite(correlation) or correlation < 0.50:
            raise InvalidComparison(
                f"{high_arm}/{action_arm}: gyro movement shape is not sufficiently matched "
                f"(correlation={correlation:.3f})"
            )
        high_image = run_results[high_arm]["image_motion"]
        action_image = run_results[action_arm]["image_motion"]
        high_metric = high_image["one_to_twelve_hz_normalized_residual_px_per_gyro_rad"]
        action_metric = action_image["one_to_twelve_hz_normalized_residual_px_per_gyro_rad"]
        if high_metric <= 1e-9 or not math.isfinite(high_metric) \
                or action_metric <= 1e-9 or not math.isfinite(action_metric):
            raise InvalidComparison(f"{high_arm}/{action_arm}: near-zero 1–12Hz image/gyro motion metric")
        ratio = action_metric / high_metric
        gyro_band_ratio = (
            action_image["one_to_twelve_hz_input_gyro_angle_rms_rad"]
            / high_image["one_to_twelve_hz_input_gyro_angle_rms_rad"]
        )
        if not 0.67 <= gyro_band_ratio <= 1.50:
            raise InvalidComparison(
                f"{high_arm}/{action_arm}: 1–12Hz gyro excitation differs too much "
                f"(ratio={gyro_band_ratio:.3f})"
            )

        high_video = run_results[high_arm]["video"]
        action_video = run_results[action_arm]["video"]
        quality_changes, review_reasons = _quality_review(
            high_video, action_video, high_image, action_image
        )
        comparisons.append({
            "pair": [high_arm, action_arm],
            "gyro_rms_action_over_high": gyro_rms_ratio,
            "gyro_path_action_over_high": gyro_path_ratio,
            "gyro_1_12hz_angular_excursion_action_over_high": gyro_band_ratio,
            "gyro_magnitude_trace_correlation": correlation,
            "relative_output_scale_action_over_high": action.zoom_scale_relative_to_high,
            "normalized_scene_span_ratio_action_over_high": 1.0 / action.zoom_scale_relative_to_high,
            "high_1_12hz_normalized_residual_px_per_gyro_rad": high_metric,
            "action_1_12hz_normalized_residual_px_per_gyro_rad": action_metric,
            "action_over_high_1_12hz_residual_ratio": ratio,
            "normalized_1_12hz_residual_motion_change_percent": (ratio - 1.0) * 100.0,
            "quality_degradation_percent": quality_changes,
            "quality_review_required": bool(review_reasons),
            "quality_review_reasons_over_10_percent": review_reasons,
        })
    combined_ratio = float(np.exp(np.mean([
        math.log(max(item["action_over_high_1_12hz_residual_ratio"], 1e-12))
        for item in comparisons
    ])))
    quality_review_reasons = sorted({
        reason for item in comparisons for reason in item["quality_review_reasons_over_10_percent"]
    })
    return {
        "request_id": "ACTION2701-MATCHED",
        "status": "valid_measurements_for_review",
        "efficacy_claim": "none; this is an application-level image-motion proxy, not an Apple stabilization-equivalence test",
        "quality_review_required": bool(quality_review_reasons),
        "quality_review_reasons_over_10_percent": quality_review_reasons,
        "conditions": common,
        "analysis": {
            "window_seconds_relative_to_recording_start": [WINDOW_START, WINDOW_END],
            "image_analysis_rate_hz": ANALYSIS_HZ,
            "image_motion_band_hz": [1.0, 12.0],
            "relative_output_scale_method": "robust static-scene ORB correspondences and RANSAC partial-affine scale; sensor videoFieldOfView is not treated as output FOV",
            "absolute_effective_output_fov": "unavailable; no numeric absolute FOV is inferred from sensor-format metadata",
            "normalized_scene_scale_note": "scene span ratio is the inverse estimated pixel magnification; it is not an angular FOV ratio",
            "normalized_metric": "30Hz robust affine image motion; combined 1–12Hz translation/rotation band normalized by 1–12Hz gyro angular excursion and corrected into matched High-output pixel scale",
            "metric_scope": "full-rate adjacent motion and 1–12Hz band-limited translation/rotation proxies are reported; no automatic efficacy/pass label is produced",
            "gyro_excitation_minimums": {
                "rms_rad_s": MIN_GYRO_RMS_RAD_S,
                "integrated_path_rad": MIN_GYRO_PATH_RAD,
                "samples": MIN_GYRO_SAMPLES,
            },
            "pair_results": comparisons,
            "combined_geometric_mean_1_12hz_action_over_high_ratio": combined_ratio,
            "manual_interpretation_required": True,
        },
        "runs": run_results,
        "limitations": [
            "Device gyroscope does not capture translation or scene parallax; translation can dominate the fitted image motion.",
            "The static-scene affine scale estimates relative crop/zoom only and can be biased by viewpoint translation, parallax, moving subjects, or an insufficiently static first-eight-second scene.",
            "The movie timeline is aligned to the controller's observed recording-start uptime; exact camera exposure start and encoder latency are not exposed by this probe.",
            "Electronic stabilization may lag or use nonlinear local warps that a single global affine transform cannot represent.",
            "Blur proxy depends on scene texture, focus, exposure, sharpening, and codec; it is descriptive and can only trigger a >10% quality review.",
            "An image-motion reduction is not evidence of Apple Action Mode equivalence or a universal stabilization result.",
        ],
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input_root", type=Path,
                        help="Directory containing high1/action1/action2/high2 run directories")
    parser.add_argument("--output", type=Path,
                        help="Optional JSON destination; defaults to stdout")
    args = parser.parse_args(argv)
    try:
        result = analyze(args.input_root)
        exit_code = 0
    except (InvalidComparison, OSError, json.JSONDecodeError, cv2.error,
            KeyError, TypeError, ValueError, OverflowError) as error:
        result = {
            "request_id": "ACTION2701-MATCHED",
            "status": "invalid",
            "efficacy_claim": "none; required matched evidence is incomplete or invalid",
            "error": str(error),
        }
        exit_code = 2
    rendered = json.dumps(result, indent=2, sort_keys=True, allow_nan=False)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered + "\n")
    else:
        print(rendered)
    return exit_code


if __name__ == "__main__":
    raise SystemExit(main())
