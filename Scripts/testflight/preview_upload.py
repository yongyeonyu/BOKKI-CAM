#!/usr/bin/env python3
"""Adds the 886x1920 app preview mp4 as the iPhone 6.7" app preview of every locale that has none.

  python3 Scripts/testflight/preview_upload.py --file <the 886x1920 app preview mp4> [--replace]

--replace swaps the existing previews of that type for the new one. Like screenshots_upload.py (UI-S03), the new
preview is uploaded and confirmed (delivery COMPLETE) first; the old ones are deleted only after that, so a failed
upload leaves the old preview in the store instead of an empty set. An existing but empty preview set (left by an
earlier failed run) counts as "none" and is reused.
"""
import argparse, hashlib, os, sys, time, urllib.request
sys.path.insert(0, os.path.dirname(__file__))
import asc

APP = "6804921457"
SET_LIMIT = 3           # App Store Connect accepts at most 3 app previews per preview-type set
UPLOAD_TIMEOUT = 300    # UI-S01: one upload-operation PUT of a large video chunk; never wait forever
DELIVERY_TIMEOUT = 1800  # seconds to wait for App Store Connect to finish processing the new video
DELIVERY_POLL = 15


def ok(r, what):
    code, data = r
    if code >= 300:
        asc.fail(f"{what}: {code} {asc.describe_error(data)}")
    return data


def delete_preview(preview_id):
    code, data = asc.api("DELETE", f"/v1/appPreviews/{preview_id}")
    if code >= 300 and code != 404:   # 404: already gone
        asc.fail(f"delete preview {preview_id}: {code} {asc.describe_error(data)}")


def wait_delivered(preview_id, locale):
    """Completion check: the asset must reach COMPLETE, and the video too when the API reports its state.
    FAILED (wrong size or length, broken file) or a timeout stops the script before anything old is deleted."""
    deadline = time.time() + DELIVERY_TIMEOUT
    while True:
        # Transient network errors / 429 / 5xx are retried (GET only); see asc.get_with_retry.
        attrs = asc.get_with_retry(f"/v1/appPreviews/{preview_id}", deadline,
                                   "state " + preview_id)["data"]["attributes"]
        asset = (attrs.get("assetDeliveryState") or {}).get("state")
        video = (attrs.get("videoDeliveryState") or {}).get("state")
        if "FAILED" in (asset, video):
            asc.fail(f"{locale}: preview {preview_id} FAILED: asset={attrs.get('assetDeliveryState')} "
                     f"video={attrs.get('videoDeliveryState')}; old previews kept")
        if asset == "COMPLETE" and video in (None, "COMPLETE"):
            return
        if time.time() >= deadline:
            asc.fail(f"{locale}: preview {preview_id} not COMPLETE after {DELIVERY_TIMEOUT}s "
                     f"(asset={asset} video={video}); old previews kept")
        time.sleep(DELIVERY_POLL)


def upload(set_id, data):
    made = ok(asc.api("POST", "/v1/appPreviews", {"data": {"type": "appPreviews",
        "attributes": {"fileName": "preview.mp4", "fileSize": len(data), "mimeType": "video/mp4"},
        "relationships": {"appPreviewSet": {"data": {"type": "appPreviewSets", "id": set_id}}}}}), "create")["data"]
    for op in made["attributes"]["uploadOperations"]:
        chunk = data[op["offset"]: op["offset"] + op["length"]]
        req = urllib.request.Request(op["url"], data=chunk, method=op["method"],
                                     headers={h["name"]: h["value"] for h in op["requestHeaders"]})
        urllib.request.urlopen(req, timeout=UPLOAD_TIMEOUT).read()
    ok(asc.api("PATCH", f"/v1/appPreviews/{made['id']}", {"data": {"type": "appPreviews", "id": made["id"],
        "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}}), "commit")
    return made["id"]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--file", required=True)
    p.add_argument("--type", default="IPHONE_67")
    p.add_argument("--replace", action="store_true",
                   help="replace the existing previews of this type (the old ones are deleted only after the new "
                        "one is COMPLETE)")
    a = p.parse_args()

    # Check before touching the store.
    with open(a.file, "rb") as handle:
        data = handle.read()
    if not data:
        asc.fail(f"{a.file} is empty; nothing changed")
    versions = ok(asc.api("GET", f"/v1/apps/{APP}/appStoreVersions?limit=5"), "versions")["data"]
    editable = [v for v in versions if v["attributes"]["appStoreState"] == "PREPARE_FOR_SUBMISSION"]
    if not editable:
        asc.fail("no app version in PREPARE_FOR_SUBMISSION; nothing changed")
    vid = editable[0]["id"]
    for loc in ok(asc.api("GET", f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations?limit=50"), "locs")["data"]:
        name = loc["attributes"]["locale"]
        sets = ok(asc.api("GET", f"/v1/appStoreVersionLocalizations/{loc['id']}/appPreviewSets"), "sets")["data"]
        have = [s for s in sets if s["attributes"]["previewType"] == a.type]
        old = []
        if have:
            sid = have[0]["id"]
            old = [x["id"] for x in ok(asc.api("GET", f"/v1/appPreviewSets/{sid}/appPreviews?limit=50"),
                                       "previews")["data"]]
            if old and not a.replace:
                print(name, "has one, skipped")
                continue
        else:
            sid = ok(asc.api("POST", "/v1/appPreviewSets", {"data": {"type": "appPreviewSets",
                "attributes": {"previewType": a.type},
                "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations",
                                                                           "id": loc["id"]}}}}}), "set")["data"]["id"]
        # Set limit: old + new may exceed 3 while both are present. Only then delete one old preview from the end
        # of the current order (the first one is what the product page plays), just before the upload that needs
        # the room. When the set has fewer than 3, nothing old is deleted until the new one is COMPLETE.
        keep_old = list(old)
        while len(keep_old) + 1 > SET_LIMIT:
            victim = keep_old.pop()
            print(f"{name}: set full ({SET_LIMIT}): deleting old preview {victim} to make room")
            delete_preview(victim)
        new_id = upload(sid, data)
        wait_delivered(new_id, name)
        for preview in keep_old:
            delete_preview(preview)
        print(name, f"uploaded (replaced {len(old)})" if old else "uploaded")


if __name__ == "__main__":
    main()
