#!/usr/bin/env python3
"""IP11NIGHT1101: runs a queue of in-app probes on iPhone 11 Pro, driven only by devicectl (DEVCTL1030).

  python3 -I Scripts/devicectl_night_ip11.py <batch-name> [app-to-install]

Reads build/validation/IP11NIGHT1101/<batch-name>.json, a list of items:
  {"label": "...", "report": "PERF1011A1|LUTSHOT1101|IP11OPT001|none", "timeout": 900, "cooldown": 300,
   "args": ["-ShotGuideUITest...", ...]}
Each item is launched once and the next one never starts before it finishes or times out, so a slow
save is not killed by the next launch. Appends one line per item to <batch-name>.results.jsonl and
keeps failed runs' diagnostics and any new crash logs beside it.
"""
import json
import os
import re
import subprocess
import sys
import time

UDID = os.environ.get("BOKKI_DEVICE", "00008030-001628201AD2802E")   # iPhone 11 Pro by default
BUNDLE = "com.taption.shotguide"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "build/validation/IP11NIGHT1101")
LOCK = os.environ.get("BOKKI_DEVICE_LOCK", f"/tmp/bokki-device-{UDID}.lock")
MIN_FREE = int(os.environ.get("BOKKI_MIN_FREE", "20000000000"))   # NIGHT1123: per device
REPORT_FILE = {"PERF1011A1": "measurements.json", "IP11OPT001": "measurements.json", "LUTSHOT1101": "shots.json",
               "REC11T1004": "measurements.json", "SOAK301005": "measurements.json"}   # NIGHT1123: recording probes
CONTAINER = ["--domain-type", "appDataContainer", "--domain-identifier", BUNDLE]


def run(*args, timeout=180):
    # A Mac at its process limit refuses fork for a while; that is not a test result.
    for _ in range(20):
        try:
            done = subprocess.run(["xcrun", "devicectl", *args], capture_output=True, text=True, timeout=timeout)
            return done.returncode, done.stdout + done.stderr
        except subprocess.TimeoutExpired:
            return 124, "timeout"
        except OSError as error:
            log(f"fork failed, retrying: {error}")
            time.sleep(30)
    return 125, "fork failed"


def log(text):
    line = time.strftime("%H:%M:%S ") + text
    print(line, flush=True)


def app_files(pattern):
    # A listing that timed out read as "no files", and an old report then looked new.
    # Over Wi-Fi the whole container can take minutes; a report folder takes seconds. Its listing is
    # relative to that folder, so the prefix goes back on before matching.
    scope = re.match(r"Documents/[^/]+", pattern)
    where = ["--subdirectory", scope.group(0)] if scope else []
    prefix = scope.group(0) + "/" if scope else ""
    for attempt in range(3):
        code, text = run("device", "info", "files", "--device", UDID, *CONTAINER, "--username", "mobile", *where,
                         timeout=420)
        if code == 0:
            return {m.group(0) for line in text.splitlines() for m in re.finditer(pattern, prefix + line)}
        # STORCLR1106: the app removes report folders when the user opens it; a missing folder has no files.
        if scope:
            pcode, parent = run("device", "info", "files", "--device", UDID, *CONTAINER, "--username", "mobile",
                                "--subdirectory", "Documents", timeout=420)
            name = scope.group(0).split("/", 1)[1]
            if pcode == 0 and not re.search(r"(?m)^" + re.escape(name) + r"(\s|/)", parent):
                return set()
        time.sleep(20)
    raise RuntimeError("the app's files could not be listed")


def crash_logs():
    _, text = run("device", "info", "files", "--device", UDID, "--domain-type", "systemCrashLogs", timeout=120)
    return set(re.findall(r"^(ShotGuide[^\s]*\.ips)", text, re.M))


def copy_app(source, destination):
    os.makedirs(os.path.dirname(destination), exist_ok=True)
    code, text = run("device", "copy", "from", "--device", UDID, *CONTAINER, "--source", source,
                     "--destination", destination, timeout=300)
    return code == 0 and os.path.exists(destination), text


def report_pattern(report):
    return rf"Documents/{report}/[0-9A-F-]{{36}}/{REPORT_FILE[report]}"


def wait_for_report(item, before, directory):
    """Returns (status, report dict or None) when the run ends or the time limit passes."""
    deadline = time.time() + item.get("timeout", 900)
    report = item.get("report", "none")
    if report == "none":
        while time.time() < deadline:
            time.sleep(20)
        return "waited", None, None
    path, latest = None, None
    while time.time() < deadline:
        time.sleep(30)
        if path is None:
            fresh = app_files(report_pattern(report)) - before
            if not fresh:
                continue
            path = sorted(fresh)[0]
        local = os.path.join(directory, REPORT_FILE[report])
        ok, _ = copy_app(path, local)
        if not ok:
            continue
        try:
            latest = json.load(open(local))
        except ValueError:
            continue
        status = latest.get("status")
        if status in ("completed", "failed", "unsupported") or latest.get("phase") == "completed":
            return status or "completed", latest, path
    return "timeout", latest, path


def summarize(report):
    if not report:
        return {}
    keep = ("status", "phase", "failure", "error", "completed_cycles", "planned_cycles", "device_free_bytes",
            "completed_photo_captures", "requested_photo_captures")
    summary = {k: report[k] for k in keep if k in report}
    performance = report.get("performance") or {}
    for key in ("delivered_frames", "estimated_missing_frames_from_pts", "frame_gap_max_ms", "callbackWork_p95_ms",
                "captureRenderWait_p95_ms", "captureRenderGPU_p95_ms", "previewEncode_p95_ms"):
        if key in performance:
            summary[key] = performance[key]
    rows = report.get("measurements") or []
    thermal = [int(r["thermal"]) for r in rows if str(r.get("thermal", "")).isdigit()]
    if thermal:
        summary["max_thermal"] = max(thermal)
    for row in rows:
        metric = row.get("metric")
        if metric and "milliseconds" in row and metric.startswith(("record_stop", "photo")):
            summary.setdefault("timings", {}).setdefault(metric, []).append(row["milliseconds"])
    return summary


def main():
    batch = sys.argv[1]
    items = json.load(open(os.path.join(OUT, batch + ".json")))
    results = os.path.join(OUT, batch + ".results.jsonl")
    waited = 0
    while True:
        try:
            os.mkdir(LOCK)
            break
        except FileExistsError:
            waited += 1
            if waited > 180:
                log("lock busy for 30 min; stopping")
                return 3
            time.sleep(10)
    keep_awake = None
    try:
        keep_awake = subprocess.Popen(["caffeinate", "-ims", "-w", str(os.getpid())])
    except OSError as error:
        log(f"no caffeinate: {error}")
    try:
        if len(sys.argv) > 2:
            code, text = run("device", "install", "app", "--device", UDID, sys.argv[2], timeout=400)
            while code != 0 and "ocked" in text:   # wait for the phone instead of ending the run
                log("install: phone locked, waiting")
                time.sleep(60)
                code, text = run("device", "install", "app", "--device", UDID, sys.argv[2], timeout=400)
            log(f"install: {code} {text[-80:] if code else ''}")
            if code:
                return 4
        known_crashes = crash_logs()
        last_free = None
        for index, item in enumerate(items):
            label = item["label"]
            writes_media = item.get("writes_media", True)
            if writes_media and last_free is not None and last_free < MIN_FREE:
                log(f"{label}: skipped, free space {last_free}")
                with open(results, "a") as f:
                    f.write(json.dumps({"label": label, "status": "skipped_low_space"}) + "\n")
                continue
            if index:
                time.sleep(item.get("cooldown", 300))
            directory = os.path.join(OUT, batch, label)
            os.makedirs(directory, exist_ok=True)
            report = item.get("report", "none")
            before = app_files(report_pattern(report)) if report != "none" else set()
            started = time.time()
            log(f"{label}: launch")
            code, text = run("device", "process", "launch", "--device", UDID, "--terminate-existing", BUNDLE, "--",
                             *item["args"])
            # A locked phone is not a result: wait for it, or the whole queue burns through unrun.
            while code != 0 and "ocked" in text:
                log(f"{label}: phone locked, waiting")
                time.sleep(60)
                code, text = run("device", "process", "launch", "--device", UDID, "--terminate-existing", BUNDLE, "--",
                                 *item["args"])
            if code != 0:
                # The previous run's process may still be going away.
                time.sleep(20)
                code, text = run("device", "process", "launch", "--device", UDID, "--terminate-existing", BUNDLE, "--",
                                 *item["args"])
            if code != 0:
                reason = "locked" if "ocked" in text else text[-300:]
                log(f"{label}: launch failed: {reason}")
                with open(results, "a") as f:
                    f.write(json.dumps({"label": label, "status": "launch_failed", "reason": reason}) + "\n")
                time.sleep(60)
                continue
            status, data, report_path = wait_for_report(item, before, directory)
            if item.get("terminate_after"):
                # Leaves no composite running through the next item's cooldown.
                _, listing = run("device", "info", "processes", "--device", UDID)
                for line in listing.splitlines():
                    if "ShotGuide.app/ShotGuide" in line:
                        run("device", "process", "terminate", "--device", UDID, "--pid", line.split()[0])
            summary = summarize(data)
            summary.update(label=label, status=status, seconds=int(time.time() - started),
                           finished=time.strftime("%H:%M:%S"))
            if isinstance(summary.get("device_free_bytes"), (int, float)):
                last_free = summary["device_free_bytes"]
            crashes = crash_logs()
            fresh = sorted(crashes - known_crashes)
            known_crashes = crashes
            for name in fresh:
                run("device", "copy", "from", "--device", UDID, "--domain-type", "systemCrashLogs", "--source", name,
                    "--destination", os.path.join(directory, name))
            if fresh:
                summary["crash_logs"] = fresh
            if status != "completed" and report_path:
                run_folder = re.escape(os.path.dirname(report_path))
                for path in sorted(app_files(run_folder + r"/diagnostics[^\s]*")):
                    copy_app(path, os.path.join(directory, os.path.basename(path)))
            copy_app("Documents/SAVEHW1101/save-path.jsonl", os.path.join(directory, "save-path.jsonl"))
            with open(results, "a") as f:
                f.write(json.dumps(summary, ensure_ascii=False) + "\n")
            log(f"{label}: {status} {str(summary.get('failure') or summary.get('error') or '')[:160]}")
        copy_app("Documents/SAVEHW1101/save-path.jsonl", os.path.join(OUT, batch, "save-path.jsonl"))
    finally:
        if keep_awake:
            keep_awake.terminate()
        os.rmdir(LOCK)
    log("finished")
    return 0


if __name__ == "__main__":
    sys.exit(main())
