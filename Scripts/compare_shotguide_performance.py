#!/usr/bin/env python3
"""Compare complete IP11OPT001 bundles. Never infer success from missing samples."""
import argparse
import json
import math
from pathlib import Path
from statistics import median

REQUIRED = {"camera_start_to_native_preview": 11, "launch_to_lut_ready": 11, "mode_ready": 20, "lens_ready": 20,
            "preview_60s": 2, "photo_to_library": 10, "record_start": 5, "record_stop_to_library": 5}


def load(directory, launch_only=False):
    groups, environments = {}, set()
    required = {"camera_start_to_native_preview": 10, "launch_to_lut_ready": 10} if launch_only else REQUIRED
    counts = {name: 0 for name in required}
    for path in sorted(Path(directory).glob("*/measurements.json")):
        report = json.loads(path.read_text())
        if report["status"] != "completed":
            raise ValueError(f"Incomplete run: {path}")
        env = report["environment"]
        if env.get("build_configuration") not in {"Debug", "Release"} or "battery_state" not in env:
            raise ValueError(f"Missing verified build or power state: {path}")
        environments.add((env["device_model"], env["os"], env["low_power"],
                          env["build_configuration"], env["battery_state"]))
        for row in report["measurements"]:
            name = row["metric"]
            if name not in counts:
                continue
            counts[name] += 1
            if name == "preview_60s":
                if int(row["delivered_frames"]) == 0:
                    raise ValueError(f"Missing real preview frame measurements: {path}")
                for field in ["frame_gap_p95_ms", "cpu_seconds", "peak_rss_bytes"]:
                    key = (name, row["mode"], row["format"], row["horizon"], row["thermal"], field)
                    groups.setdefault(key, []).append(float(row[field]))
            else:
                key = (name, row["mode"], row["format"], row.get("target", row.get("lens", "")) + ":horizon=" + row.get("horizon", "unavailable"), row["thermal"], "milliseconds")
                groups.setdefault(key, []).append(float(row["milliseconds"]))
    if counts != required:
        raise ValueError(f"Expected sample counts {required}, got {counts}")
    if len(environments) != 1:
        raise ValueError(f"Mixed or missing device conditions: {environments}")
    return groups, environments


def compare(before, after, launch_only=False):
    left, left_env = load(before, launch_only)
    right, right_env = load(after, launch_only)
    if left_env != right_env or left.keys() != right.keys():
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
    parser.add_argument("--target", required=True, choices=REQUIRED,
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
