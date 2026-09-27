#!/usr/bin/env python3
"""Compare complete IP11OPT001 bundles. Never infer success from missing samples."""
import argparse
import json
import math
from pathlib import Path
from statistics import median

REQUIRED = {"camera_start_to_valid_preview": 11, "launch_to_lut_ready": 11,
            "mode_graph_ready": 20, "lens_graph_ready": 20,
            "preview_60s": 2, "photo_to_library": 10, "record_start": 5,
            "record_stop_to_originals_saved": 5}
REQUIRED_ITERATIONS = {"mode_graph_ready": 20, "lens_graph_ready": 20, "photo_to_library": 10,
                       "record_start": 5, "record_stop_to_originals_saved": 5}
REQUIRED_FRESH_PREVIEW_MEASUREMENTS = (
    REQUIRED_ITERATIONS["mode_graph_ready"] + REQUIRED_ITERATIONS["lens_graph_ready"]
)
LAUNCH_METRICS = {"camera_start_to_valid_preview", "launch_to_lut_ready"}
COMPARABLE_TARGETS = {
    "camera_start_to_valid_preview", "launch_to_lut_ready", "mode_stable_preview",
    "lens_stable_preview", "preview_60s", "photo_to_library", "record_start",
    "record_stop_to_originals_saved",
}
SUPPLEMENTAL_REPORT_METRICS = {"saved_asset"}


def load(directory, launch_only=False):
    groups, environments = {}, set()
    preview_coverage = set()
    required = {"camera_start_to_valid_preview": 10, "launch_to_lut_ready": 10} if launch_only else REQUIRED
    counts = {name: 0 for name in required}
    seen_iterations = {name: set() for name in REQUIRED_ITERATIONS if name in required}
    preview_horizons = set()
    paths = sorted(Path(directory).glob("*/measurements.json"))
    if not paths:
        raise ValueError(f"No measurements.json reports found in {directory}")
    scenario_counts = {"launch_only": 0, "full_camera_matrix": 0}
    launch_rows_by_report = {}
    full_reports = []
    for path in paths:
        report = json.loads(path.read_text())
        if report["status"] != "completed":
            raise ValueError(f"Incomplete run: {path}")
        env = report["environment"]
        if env.get("build_configuration") not in {"Debug", "Release"} or "battery_state" not in env:
            raise ValueError(f"Missing verified build or power state: {path}")
        environments.add((env["device_model"], env["os"], env["low_power"],
                          env["build_configuration"], env["battery_state"]))
        scenario = report.get("scenario")
        if launch_only:
            if scenario != "launch_only":
                raise ValueError(f"Launch-only comparison requires launch_only reports: {path}")
        elif scenario not in scenario_counts:
            raise ValueError(f"Unknown or missing report scenario: {path}")
        else:
            scenario_counts[scenario] += 1
            if scenario == "full_camera_matrix":
                full_reports.append((path, report))
        report_counts = {}
        for row in report["measurements"]:
            name = row["metric"]
            report_counts[name] = report_counts.get(name, 0) + 1
            if launch_only and name not in LAUNCH_METRICS:
                raise ValueError(f"Launch-only report contains non-launch measurement {name}: {path}")
            if not launch_only and name in {"mode_graph_ready", "lens_graph_ready"}:
                boundary = "mode" if name == "mode_graph_ready" else "lens"
                iteration = row.get("iteration")
                route = row.get("fresh_preview_route")
                actual_id = row.get("actual_active_video_device_id")
                if row.get("measurement_boundary") != "graph_ready":
                    raise ValueError(f"Invalid {boundary} measurement boundary: {path}")
                if not actual_id or actual_id == "unavailable":
                    raise ValueError(f"Missing actual active input for {boundary}: {path}")
                if (row.get("active_input_route") == "multicam"
                        and (row.get("actual_front_camera_id") in {None, "", "unavailable"}
                             or row.get("actual_back_camera_id") in {None, "", "unavailable"})):
                    raise ValueError(f"Missing actual MultiCam input IDs: {path}")
                if route not in {"existing_sensor_sample_route", "unavailable_no_existing_sensor_sample_route"}:
                    raise ValueError(f"Missing fresh-preview route accounting for {boundary}: {path}")
                if name == "mode_graph_ready":
                    if not row.get("target") or row.get("resolved_mode") != row.get("target"):
                        raise ValueError(f"Mode fallback or missing resolved mode: {path}")
                    selected = row.get("requested_lens_id")
                    if selected and selected != "automatic":
                        if row.get("active_input_route") == "multicam":
                            active_ids = {
                                row.get("actual_front_camera_id"),
                                row.get("actual_back_camera_id"),
                            }
                            if selected not in active_ids:
                                raise ValueError(
                                    f"Mode row requested lens {selected} absent from active MultiCam inputs: {path}"
                                )
                        elif selected != actual_id:
                            raise ValueError(f"Mode row used fallback lens {selected} -> {actual_id}: {path}")
                    preview_coverage.add(("mode", str(iteration), row["target"], route, actual_id))
                else:
                    requested_id = row.get("requested_lens_id")
                    if not requested_id or requested_id != actual_id:
                        raise ValueError(f"Lens fallback or missing actual lens ID: {path}")
                    preview_coverage.add(("lens", str(iteration), requested_id, route, actual_id))
            if not launch_only and name in {"mode_stable_preview", "lens_stable_preview"}:
                try:
                    frame_count = int(row["fresh_preview_frames_per_driver"])
                    driver_count = int(row["fresh_preview_driver_count"])
                    first_frame_ms = float(row["fresh_preview_first_frame_ms"])
                    stable_window_start_ms = float(row["fresh_preview_stable_window_start_ms"])
                    stable_frame_ms = float(row["fresh_preview_stable_window_ms"])
                    max_pts_gap = float(row["fresh_preview_max_pts_gap_seconds"])
                except (KeyError, TypeError, ValueError):
                    raise ValueError(f"Missing fresh stable-frame evidence: {path}") from None
                if (row.get("fresh_preview_evidence") != "measured_existing_route"
                        or row.get("fresh_preview_window_valid") != "true"
                        or frame_count < 3 or driver_count < 1
                        or not math.isfinite(first_frame_ms) or not math.isfinite(stable_window_start_ms)
                        or not math.isfinite(stable_frame_ms)
                        or not math.isfinite(max_pts_gap) or max_pts_gap <= 0
                        or stable_window_start_ms < first_frame_ms
                        or stable_frame_ms < stable_window_start_ms):
                    raise ValueError(f"Invalid three-frame fresh-preview evidence: {path}")
            if name not in counts and name not in {"mode_stable_preview", "lens_stable_preview"}:
                continue
            if name in counts:
                counts[name] += 1
            if name in seen_iterations:
                iteration = row.get("iteration")
                try:
                    iteration = int(iteration)
                except (TypeError, ValueError):
                    raise ValueError(f"Missing or invalid {name} iteration: {path}") from None
                if not 0 <= iteration < REQUIRED_ITERATIONS[name]:
                    raise ValueError(f"Out-of-range {name} iteration {iteration}: {path}")
                if iteration in seen_iterations[name]:
                    raise ValueError(f"Duplicate {name} iteration {iteration}: {path}")
                seen_iterations[name].add(iteration)
                if name == "mode_graph_ready" and not row.get("target"):
                    raise ValueError(f"Missing mode graph target: {path}")
                if name == "lens_graph_ready" and not row.get("lens"):
                    raise ValueError(f"Missing lens graph selection: {path}")
            if name == "preview_60s":
                horizon = row.get("horizon")
                if horizon not in {"false", "true"}:
                    raise ValueError(f"Missing or invalid preview horizon scenario: {path}")
                preview_horizons.add(horizon)
                if int(row["delivered_frames"]) == 0:
                    route_gap = ""
                    if not launch_only and scenario == "full_camera_matrix":
                        graph_rows = [
                            candidate for candidate in report["measurements"]
                            if candidate.get("metric") in {"mode_graph_ready", "lens_graph_ready"}
                        ]
                        unavailable_routes = [
                            candidate for candidate in graph_rows
                            if candidate.get("fresh_preview_route") != "existing_sensor_sample_route"
                        ]
                        if unavailable_routes:
                            unavailable_modes = sum(
                                candidate.get("metric") == "mode_graph_ready"
                                for candidate in unavailable_routes
                            )
                            unavailable_lenses = sum(
                                candidate.get("metric") == "lens_graph_ready"
                                for candidate in unavailable_routes
                            )
                            route_gap = (
                                f"; fresh-preview evidence is also unavailable for "
                                f"{len(unavailable_routes)}/{REQUIRED_FRESH_PREVIEW_MEASUREMENTS} "
                                f"mode/lens routes ({unavailable_modes} mode, {unavailable_lenses} lens)"
                            )
                    raise ValueError(f"Missing real preview frame measurements{route_gap}: {path}")
                for field in ["frame_gap_p95_ms", "cpu_seconds", "peak_rss_bytes"]:
                    key = (name, row["mode"], row["format"], row["horizon"], row["thermal"], field)
                    groups.setdefault(key, []).append(float(row[field]))
            elif name not in {"mode_graph_ready", "lens_graph_ready"}:
                key = (name, row["mode"], row["format"], row.get("target", row.get("lens", "")) + ":horizon=" + row.get("horizon", "unavailable") + ":active=" + row.get("actual_active_video_device_id", "unavailable") + ":storage=" + row.get("storage_policy", "unavailable"), row["thermal"], "milliseconds")
                groups.setdefault(key, []).append(float(row["milliseconds"]))
        if scenario == "launch_only" or launch_only:
            expected_launch_rows = {"camera_start_to_valid_preview": 1, "launch_to_lut_ready": 1}
            actual_launch_rows = {name: report_counts.get(name, 0) for name in LAUNCH_METRICS}
            if actual_launch_rows != expected_launch_rows or set(report_counts) != LAUNCH_METRICS:
                raise ValueError(f"Each launch_only report must contain exactly one of each launch metric: {path}")
            launch_rows_by_report[path] = actual_launch_rows
        elif scenario == "full_camera_matrix":
            expected_report_rows = dict(REQUIRED)
            expected_report_rows.update({name: 1 for name in LAUNCH_METRICS})
            expected_report_rows.update({"mode_stable_preview": 20, "lens_stable_preview": 20})
            # Stable-preview rows are validated against each graph-ready route
            # below, so a missing route reports the evidence gap directly.
            # Saved-asset rows are supplemental output readbacks, not comparable
            # performance samples.
            stable_metrics = {"mode_stable_preview", "lens_stable_preview"}
            required_counts = {
                name: count for name, count in expected_report_rows.items()
                if name not in stable_metrics
            }
            actual_report_rows = {name: report_counts.get(name, 0) for name in required_counts}
            unexpected_metrics = (
                set(report_counts) - set(expected_report_rows) - SUPPLEMENTAL_REPORT_METRICS
            )
            missing_metrics = set(required_counts) - set(report_counts)
            if (actual_report_rows != required_counts or unexpected_metrics or missing_metrics):
                raise ValueError(f"Full camera-matrix report has missing or extra metric rows: {path}")
    if launch_only:
        if len(paths) != 10:
            raise ValueError(f"Launch-only comparison requires exactly 10 launch_only reports, got {len(paths)}")
    else:
        if scenario_counts != {"launch_only": 10, "full_camera_matrix": 1}:
            raise ValueError(f"Full comparison requires 10 launch_only reports and 1 full_camera_matrix report, got {scenario_counts}")
    if counts != required:
        raise ValueError(f"Expected sample counts {required}, got {counts}")
    if not launch_only:
        # Validate every report independently; one complete run cannot make an
        # incomplete run in the same bundle comparable.
        for path, current in full_reports:
            validity = current.get("measurement_validity", {})
            if (validity.get("mode_graph_readiness_complete") is not True
                    or validity.get("lens_graph_readiness_complete") is not True
                    or validity.get("original_save_stage_complete") is not True
                    or validity.get("mode_lens_graph_metrics_are_stable_preview") is not False
                    or validity.get("fresh_preview_routes_accounted") is not True
                    or validity.get("fresh_preview_complete") is not True):
                raise ValueError(f"Measurement validity is incomplete or mislabels graph readiness: {path}")
            rows = current["measurements"]
            graph_rows = [r for r in rows if r.get("metric") in {"mode_graph_ready", "lens_graph_ready"}]
            if len(graph_rows) != REQUIRED_FRESH_PREVIEW_MEASUREMENTS:
                raise ValueError(f"Expected all {REQUIRED_FRESH_PREVIEW_MEASUREMENTS} mode/lens graph rows: {path}")
            unavailable_routes = [
                row for row in graph_rows
                if row.get("fresh_preview_route") != "existing_sensor_sample_route"
            ]
            if unavailable_routes:
                raise ValueError(
                    f"Full comparison requires fresh preview evidence for every mode/lens row; "
                    f"{len(unavailable_routes)} routes unavailable: {path}"
                )
            required_keys = set()
            for row in graph_rows:
                if row["metric"] == "mode_graph_ready":
                    required_keys.add(("mode_stable_preview", row.get("iteration"), row.get("target")))
                else:
                    required_keys.add(("lens_stable_preview", row.get("iteration"), row.get("requested_lens_id")))
            stable_rows = [r for r in rows if r.get("metric") in {"mode_stable_preview", "lens_stable_preview"}]
            actual_keys = {
                (r["metric"], r.get("iteration"), r.get("target") if r["metric"] == "mode_stable_preview" else r.get("requested_lens_id"))
                for r in stable_rows
            }
            if not required_keys.issubset(actual_keys):
                raise ValueError(f"Missing stable fresh-preview measurements required by an active route: {path}")
            if actual_keys != required_keys or len(actual_keys) != len(stable_rows):
                raise ValueError(f"Stable fresh-preview rows do not exactly match active routes: {path}")
            if (len(required_keys) != REQUIRED_FRESH_PREVIEW_MEASUREMENTS
                    or int(validity.get("fresh_preview_required_count", -1)) != REQUIRED_FRESH_PREVIEW_MEASUREMENTS
                    or int(validity.get("fresh_preview_measured_count", -1)) != REQUIRED_FRESH_PREVIEW_MEASUREMENTS):
                raise ValueError(f"Fresh-preview completeness counts do not match required routes: {path}")
    for name, iterations in seen_iterations.items():
        expected_iterations = set(range(REQUIRED_ITERATIONS[name]))
        if iterations != expected_iterations:
            raise ValueError(f"Incomplete {name} iterations: expected {sorted(expected_iterations)}, got {sorted(iterations)}")
    if not launch_only and preview_horizons != {"false", "true"}:
        raise ValueError(f"Expected general and horizon-locked preview scenarios, got {sorted(preview_horizons)}")
    if len(environments) != 1:
        raise ValueError(f"Mixed or missing device conditions: {environments}")
    return groups, environments, preview_coverage


def compare(before, after, launch_only=False):
    left, left_env, left_preview = load(before, launch_only)
    right, right_env, right_preview = load(after, launch_only)
    if left_env != right_env or left.keys() != right.keys() or left_preview != right_preview:
        raise ValueError("Device, OS, thermal, selected modes/lenses or formats differ; repeat matched runs")
    rows = []
    for key in sorted(left):
        a, b = sorted(left[key]), sorted(right[key])
        if len(a) != len(b):
            raise ValueError(f"Mismatched sample count: {key}")
        for statistic, old, new in [("median", median(a), median(b)),
                                    ("p95", a[math.ceil(len(a) * .95) - 1], b[math.ceil(len(b) * .95) - 1])]:
            change = (new / old - 1) * 100 if old > 0 else (0 if new == 0 else math.inf)
            rows.append({"metric": key, "statistic": statistic, "n": len(a),
                         "before": old, "after": new, "change_percent": change})
    return {"comparisons": rows, "regressions": [r for r in rows if r["change_percent"] > 10],
            "improvements": [r for r in rows if r["change_percent"] <= -20]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before")
    parser.add_argument("after")
    parser.add_argument("--launch-only", action="store_true", help="Compare 10 launches only; cannot pass the full camera matrix")
    parser.add_argument("--target", required=True, choices=sorted(COMPARABLE_TARGETS),
                        help="Primary bottleneck selected from baseline evidence")
    args = parser.parse_args()
    try:
        result = compare(args.before, args.after, args.launch_only)
        result["scope"] = "launch_only" if args.launch_only else "full_camera_matrix"
        result["passed"] = not result["regressions"] and any(r["metric"][0] == args.target for r in result["improvements"])
        print(json.dumps(result, indent=2, allow_nan=False))
        raise SystemExit(0 if result["passed"] else 1)
    except (ValueError, KeyError, OSError) as error:
        print(json.dumps({"passed": False, "error": str(error)}))
        raise SystemExit(2)
