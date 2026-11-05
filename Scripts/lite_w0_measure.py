#!/usr/bin/env python3
"""LITE1103: W0 preview measurement over devicectl (DEVCTL1030).

  python3 -I Scripts/lite_w0_measure.py <UDID> <out-dir> [rounds] [conditions,...] [app-to-install]

Runs every condition once per round, interleaved so heat does not fall on one condition, each as its own
launch of `-ShotGuideUITestLitePreview`. Holds /tmp/bokki-device-<UDID>.lock for the whole run and never
clears anyone else's. Each run's report lands in <out-dir>/<condition>-<round>.json; a later run of the
same command skips reports that already completed.
"""
import json
import os
import subprocess
import sys
import time
import uuid

BUNDLE = "com.taption.shotguide"
BASE = ["-ShotGuideUITestPerformance", "-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestIsolatePendingWork"]
CONDITIONS = {
    "photo-idle": ["-ShotGuideInitialMode", "photo"],
    "video-nolut": ["-ShotGuideInitialMode", "video"],
    "video-leveloff": ["-ShotGuideInitialMode", "video"],
    "video-hanoi": ["-ShotGuideInitialMode", "video", "-ShotGuideUITestVideoLUT", "shotguide-hong_kong_90s"],
    "video-berlin-ci": ["-ShotGuideInitialMode", "video", "-ShotGuideUITestVideoLUT", "shotguide-berlin_gray", "-camera.preview.metalLUT", "NO"],
    "video-hanoi-ci": ["-ShotGuideInitialMode", "video", "-ShotGuideUITestVideoLUT", "shotguide-hong_kong_90s", "-camera.preview.metalLUT", "NO"],
    "multicam-berlin": ["-ShotGuideInitialMode", "dualCapture", "-ShotGuideUITestVideoLUT", "shotguide-berlin_gray"],
    "multicam-berlin-ci": ["-ShotGuideInitialMode", "dualCapture", "-ShotGuideUITestVideoLUT", "shotguide-berlin_gray", "-camera.preview.metalLUT", "NO"],
    "horizon-berlin": ["-ShotGuideInitialMode", "video", "-ShotGuideUITestVideoLUT", "shotguide-berlin_gray"],
    "video-berlin": ["-ShotGuideInitialMode", "video", "-ShotGuideUITestVideoLUT", "shotguide-berlin_gray"],
    "video-seoul": ["-ShotGuideInitialMode", "video", "-ShotGuideUITestVideoLUT", "shotguide-summer_platform"],
    "video-seoul-face": ["-ShotGuideInitialMode", "video", "-ShotGuideUITestVideoLUT", "shotguide-summer_platform",
                         "-ShotGuideUITestFakeFace"],
    "video-horizon": ["-ShotGuideInitialMode", "video"],
    "multicam": ["-ShotGuideInitialMode", "dualCapture"],
    # Ten minutes of preview with nothing recorded: does the phone heat up on its own?
    "soak-video-nolut": ["-ShotGuideInitialMode", "video"],
    "soak-video-berlin": ["-ShotGuideInitialMode", "video", "-ShotGuideUITestVideoLUT", "shotguide-berlin_gray"],
    "soak-multicam-nolut": ["-ShotGuideInitialMode", "dualCapture"],
    "soak-multicam-berlin": ["-ShotGuideInitialMode", "dualCapture", "-ShotGuideUITestVideoLUT", "shotguide-berlin_gray"],
    "soak-multicam-hud": ["-ShotGuideInitialMode", "dualCapture"],
    "multicam-hud": ["-ShotGuideInitialMode", "dualCapture"],
    "dualaspect": ["-ShotGuideInitialMode", "dualAspect"],
    "dualaspect-berlin": ["-ShotGuideInitialMode", "dualAspect", "-ShotGuideUITestVideoLUT", "shotguide-berlin_gray"],
}
SHORT_NAMES = ["photo-idle", "video-nolut", "video-berlin", "video-seoul", "video-seoul-face", "video-horizon", "multicam"]
COOLDOWN = 30
SOAK_COOLDOWN = 600
HOT_RETRIES = 12
HOT_REST = 300


def devicectl(*args, timeout=180):
    try:
        done = subprocess.run(["xcrun", "devicectl", *args], capture_output=True, text=True, timeout=timeout)
        return done.returncode, done.stdout + done.stderr
    except subprocess.TimeoutExpired:
        return 124, "timeout"


def log(text):
    print(time.strftime("%H:%M:%S ") + text, flush=True)


def launch(udid, args):
    while True:
        code, text = devicectl("device", "process", "launch", "--device", udid, "--terminate-existing", BUNDLE, "--", *args)
        if code == 0:
            return True
        if "ocked" not in text:
            log("launch failed: " + text[-300:])
            return False
        log("phone locked, waiting")
        time.sleep(60)


def fetch(udid, local):
    code, _ = devicectl("device", "copy", "from", "--device", udid, "--domain-type", "appDataContainer",
                        "--domain-identifier", BUNDLE, "--source", "Documents/LITE1103/preview.json",
                        "--destination", local, timeout=120)
    if code != 0 or not os.path.exists(local):
        return None
    try:
        return json.load(open(local))
    except ValueError:
        return None


def other_apps(udid):
    """User apps running beside ours, so a report can say whether another app could have skewed it."""
    code, text = devicectl("device", "info", "processes", "--device", udid, timeout=60)
    if code != 0:
        return ["unavailable"]
    apps = {line.split("/")[-1].strip() for line in text.splitlines() if ".app/" in line and "/var/containers/Bundle/" in line}
    return sorted(apps - {"ShotGuide"})


def main():
    udid, out = sys.argv[1], sys.argv[2]
    rounds = int(sys.argv[3]) if len(sys.argv) > 3 else 3
    names = sys.argv[4].split(",") if len(sys.argv) > 4 and sys.argv[4] else SHORT_NAMES
    app = sys.argv[5] if len(sys.argv) > 5 else None
    os.makedirs(out, exist_ok=True)
    lock = os.environ.get("BOKKI_DEVICE_LOCK", f"/tmp/bokki-device-{udid}.lock")
    while True:
        try:
            os.mkdir(lock)
            break
        except FileExistsError:
            time.sleep(20)
    log("device lock taken")
    awake = subprocess.Popen(["caffeinate", "-ims", "-w", str(os.getpid())])
    try:
        if app:
            code, text = devicectl("device", "install", "app", "--device", udid, app, timeout=400)
            log(f"install: {code} {text[-80:] if code else ''}")
            if code:
                return 4
        for round_index in range(1, rounds + 1):
            for name in names:
                path = os.path.join(out, f"{name}-{round_index}.json")
                if os.path.exists(path) and json.load(open(path)).get("status") == "completed":
                    continue
                soak = name.startswith("soak-")
                seconds = 600 if soak else 60
                # A run started warm is not comparable: keep it aside, rest, and run it again.
                for attempt in range(1, HOT_RETRIES + 1):
                    if run_once(udid, name, round_index, seconds, path, attempt):
                        break
                    log(f"{name}-{round_index}: started above nominal, resting {HOT_REST}s")
                    time.sleep(HOT_REST)
                else:
                    log(f"{name}-{round_index}: never reached nominal")
                time.sleep(SOAK_COOLDOWN if soak else COOLDOWN)
    finally:
        awake.terminate()
        os.rmdir(lock)
        log("device lock released")
    return 0


def run_once(udid, name, round_index, seconds, path, attempt):
    """False only when the run started above nominal."""
    token = str(uuid.uuid4())
    args = BASE + CONDITIONS[name] + ["-ShotGuideUITestLitePreview", name,
                                      "-ShotGuideUITestVideoSeconds", str(seconds),
                                      "-ShotGuideUITestRunToken", token]
    log(f"{name}-{round_index}: launch (attempt {attempt})")
    if not launch(udid, args):
        return True
    deadline, status = time.time() + seconds + 120, "timeout"
    scratch = path + ".part"
    while time.time() < deadline:
        time.sleep(15)
        report = fetch(udid, scratch)
        if report and report.get("token") == token and report.get("status") != "running":
            status = report["status"]
            report["other_apps"] = other_apps(udid)
            json.dump(report, open(scratch, "w"), indent=1, sort_keys=True)
            if status == "warm_start":
                os.replace(scratch, f"{path}.warm{attempt}")
                return False
            os.replace(scratch, path)
            break
    log(f"{name}-{round_index}: {status}")
    return True


if __name__ == "__main__":
    sys.exit(main())
