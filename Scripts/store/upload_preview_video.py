#!/usr/bin/env python3
"""STOREVID1115: puts the 6.5" app preview of each language on the editable App Store version.

  set -a; . Scripts/testflight.env; set +a
  python3 Scripts/store/upload_preview_video.py <video dir> [--dry-run]

<video dir>/bokki-cam-<locale>-preview-886x1920.mp4. For each locale with a file: previews already in the IPHONE_65
set are listed and removed, the file is uploaded, and the script waits until App Store Connect finishes processing it.
"""
import hashlib
import sys
import time
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "testflight"))
import asc  # noqa: E402

BUNDLE = "com.taption.shotguide"
VIDEOS = Path(sys.argv[1])
DRY = "--dry-run" in sys.argv
PREVIEW_TYPE = "IPHONE_65"


def call(method, path, body=None, ok=(200, 201, 204)):
    code, payload = asc.api(method, path, body)
    if code not in ok:
        raise SystemExit(f"{method} {path} -> {code} {asc.describe_error(payload)[:400]}")
    return payload


def upload(set_id, path):
    data = path.read_bytes()
    created = call("POST", "/v1/appPreviews", {"data": {"type": "appPreviews",
                   "attributes": {"fileName": path.name, "fileSize": len(data), "mimeType": "video/mp4"},
                   "relationships": {"appPreviewSet": {"data": {"type": "appPreviewSets", "id": set_id}}}}})["data"]
    for op in created["attributes"]["uploadOperations"]:
        request = urllib.request.Request(op["url"], data=data[op["offset"]:op["offset"] + op["length"]], method=op["method"])
        for header in op.get("requestHeaders", []):
            request.add_header(header["name"], header["value"])
        with urllib.request.urlopen(request, timeout=300) as response:
            assert response.status in (200, 201, 204), response.status
    call("PATCH", f"/v1/appPreviews/{created['id']}", {"data": {"type": "appPreviews", "id": created["id"],
         "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
    return created["id"]


def main():
    app = call("GET", f"/v1/apps?filter[bundleId]={BUNDLE}")["data"][0]["id"]
    versions = call("GET", f"/v1/apps/{app}/appStoreVersions?limit=10")["data"]
    editable = [v for v in versions if v["attributes"]["appStoreState"] in
                ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED")]
    if not editable:
        raise SystemExit("no editable version")
    version = editable[0]
    print("version", version["attributes"]["versionString"], version["attributes"]["appStoreState"])
    touched = []
    for loc in call("GET", f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")["data"]:
        locale = loc["attributes"]["locale"]
        path = VIDEOS / f"bokki-cam-{locale}-preview-886x1920.mp4"
        if not path.is_file():
            continue
        sets = call("GET", f"/v1/appStoreVersionLocalizations/{loc['id']}/appPreviewSets?include=appPreviews&limit=50")
        current = next((s for s in sets["data"] if s["attributes"]["previewType"] == PREVIEW_TYPE), None)
        old = [r["id"] for r in (current or {}).get("relationships", {}).get("appPreviews", {}).get("data", [])]
        names = {i["id"]: i["attributes"].get("fileName") for i in sets.get("included", [])}
        print(f"{locale} {PREVIEW_TYPE}: {len(old)} now {[names.get(i) for i in old]} -> {path.name}")
        if DRY:
            continue
        set_id = current["id"] if current else call("POST", "/v1/appPreviewSets", {"data": {"type": "appPreviewSets",
            "attributes": {"previewType": PREVIEW_TYPE},
            "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": loc["id"]}}}}})["data"]["id"]
        for preview in old:
            call("DELETE", f"/v1/appPreviews/{preview}")
        touched.append((locale, upload(set_id, path)))
        print("   uploaded")
    if DRY:
        return
    deadline = time.time() + 1500
    while True:
        lines, pending = [], False
        for locale, preview in touched:
            a = call("GET", f"/v1/appPreviews/{preview}")["data"]["attributes"]
            asset, video = a.get("assetDeliveryState") or {}, a.get("videoDeliveryState") or {}
            errors = (asset.get("errors") or []) + (video.get("errors") or [])
            lines.append(f"readback {locale}: asset {asset.get('state')} video {video.get('state')} {errors or ''}")
            if "FAILED" in (asset.get("state"), video.get("state")):
                print("\n".join(lines))
                raise SystemExit("a preview FAILED processing")
            if asset.get("state") != "COMPLETE" or video.get("state") not in ("COMPLETE", None):
                pending = True
        if not pending or time.time() > deadline:
            break
        time.sleep(20)
    print("\n".join(lines))
    print("ALL COMPLETE" if not pending else "NOT ALL COMPLETE within 25 minutes")


if __name__ == "__main__":
    main()
