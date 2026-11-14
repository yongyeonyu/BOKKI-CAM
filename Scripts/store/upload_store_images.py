#!/usr/bin/env python3
"""STOREIMG1114: replaces the App Store screenshots of one version with the composed images.

  set -a; . Scripts/testflight.env; set +a
  python3 Scripts/store/upload_store_images.py <store dir> <backup dir> [--dry-run]

<store dir>/<locale>/{iphone65,duo-outer,duo-inner}/*.png. For each locale found: the 6.5" set takes iphone65, the
iPhone Duo set takes duo-outer then duo-inner (ten at most in a set, so five of each). What a set held before is
saved to <backup dir> first, then removed. Ends with a readback of every set it touched.
"""
import hashlib
import json
import sys
import time
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "testflight"))
import asc  # noqa: E402

BUNDLE = "com.taption.shotguide"
STORE, BACKUP = Path(sys.argv[1]), Path(sys.argv[2])
DRY = "--dry-run" in sys.argv
PLAN = {"APP_IPHONE_65": [("iphone65", 10)], "APP_IPHONE_DUO": [("duo-outer", 5), ("duo-inner", 5)]}


def call(method, path, body=None, ok=(200, 201, 204)):
    code, payload = asc.api(method, path, body)
    if code not in ok:
        raise SystemExit(f"{method} {path} -> {code} {asc.describe_error(payload)[:300]}")
    return payload


def upload(set_id, path):
    data = path.read_bytes()
    created = call("POST", "/v1/appScreenshots", {"data": {"type": "appScreenshots", "attributes": {"fileName": path.name, "fileSize": len(data)},
                   "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}}})["data"]
    for op in created["attributes"]["uploadOperations"]:
        request = urllib.request.Request(op["url"], data=data[op["offset"]:op["offset"] + op["length"]], method=op["method"])
        for header in op.get("requestHeaders", []):
            request.add_header(header["name"], header["value"])
        with urllib.request.urlopen(request, timeout=120) as response:
            assert response.status in (200, 201, 204), response.status
    call("PATCH", f"/v1/appScreenshots/{created['id']}", {"data": {"type": "appScreenshots", "id": created["id"],
         "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
    return created["id"]


def main():
    app = call("GET", f"/v1/apps?filter[bundleId]={BUNDLE}")["data"][0]["id"]
    versions = call("GET", f"/v1/apps/{app}/appStoreVersions?limit=10")["data"]
    editable = [v for v in versions if v["attributes"]["appStoreState"] in
                ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED")]
    if not editable:
        raise SystemExit("no editable version: " + ", ".join(v["attributes"]["appStoreState"] for v in versions))
    version = editable[0]
    print("version", version["attributes"]["versionString"], version["attributes"]["appStoreState"])
    localizations = call("GET", f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")["data"]
    touched = []
    for loc in localizations:
        locale = loc["attributes"]["locale"]
        if not (STORE / locale).is_dir():
            continue
        sets = call("GET", f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets?include=appScreenshots&limit=50")
        existing = {s["attributes"]["screenshotDisplayType"]: s for s in sets["data"]}
        included = {i["id"]: i for i in sets.get("included", [])}
        for display, sources in PLAN.items():
            files = []
            for folder, limit in sources:
                files += sorted((STORE / locale / folder).glob("*.png"))[:limit]
            if not files:
                continue
            current = existing.get(display)
            old = [included[r["id"]] for r in (current or {}).get("relationships", {}).get("appScreenshots", {}).get("data", []) if r["id"] in included]
            print(f"{locale} {display}: {len(old)} now -> {len(files)} new")
            if DRY:
                continue
            target = BACKUP / locale / display
            target.mkdir(parents=True, exist_ok=True)
            for shot in old:
                asset = shot["attributes"].get("imageAsset") or {}
                url = (asset.get("templateUrl") or "").replace("{w}", str(asset.get("width", 0))).replace("{h}", str(asset.get("height", 0))).replace("{f}", "png")
                if url:
                    urllib.request.urlretrieve(url, target / shot["attributes"]["fileName"])
            (target / "manifest.json").write_text(json.dumps([s["attributes"].get("fileName") for s in old], indent=1))
            set_id = current["id"] if current else call("POST", "/v1/appScreenshotSets", {"data": {"type": "appScreenshotSets",
                "attributes": {"screenshotDisplayType": display},
                "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": loc["id"]}}}}})["data"]["id"]
            for shot in old:
                call("DELETE", f"/v1/appScreenshots/{shot['id']}")
            for path in files:
                upload(set_id, path)
                print("   uploaded", path.parent.name, path.name)
            touched.append((locale, display, set_id, len(files)))
    if DRY:
        return
    # Readback: every image must reach COMPLETE.
    deadline = time.time() + 600
    pending = True
    while pending and time.time() < deadline:
        pending = False
        lines = []
        for locale, display, set_id, expected in touched:
            shots = call("GET", f"/v1/appScreenshotSets/{set_id}/appScreenshots?limit=50")["data"]
            states = [(s["attributes"].get("assetDeliveryState") or {}).get("state") for s in shots]
            lines.append(f"readback {locale} {display}: {len(shots)}/{expected} " + ",".join(sorted(set(map(str, states)))))
            if len(shots) != expected or any(state != "COMPLETE" for state in states):
                pending = True
            if any(state == "FAILED" for state in states):
                print("\n".join(lines))
                raise SystemExit("an image FAILED processing")
        if pending:
            time.sleep(15)
    print("\n".join(lines))
    print("ALL COMPLETE" if not pending else "NOT ALL COMPLETE within 10 minutes")


if __name__ == "__main__":
    main()
