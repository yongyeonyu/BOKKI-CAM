#!/usr/bin/env python3
"""STORESHOT1124: replaces the iPhone 6.7" screenshots of one locale with <dir>/<locale>/*.png (sorted by name).
Run from the repository root with Scripts/testflight.env loaded (set -a; source Scripts/testflight.env).

  python3 Scripts/testflight/screenshots_upload.py en-US --dir /Volumes/BOKKICamWork/tmp/STORESHOT1124/out

UI-S03: new screenshots are uploaded and confirmed first; the old ones are deleted only after that, so a failed
upload leaves the old screenshots in the store instead of an empty set.
"""
import argparse, hashlib, os, sys, time, urllib.request
sys.path.insert(0, os.path.dirname(__file__))
import asc

APP = "6804921457"
SET_LIMIT = 10         # App Store Connect accepts at most 10 screenshots per display-type set
UPLOAD_TIMEOUT = 300   # UI-S01: one upload-operation PUT; never wait forever
DELIVERY_TIMEOUT = 600  # seconds to wait for App Store Connect to finish processing the new screenshots
DELIVERY_POLL = 10


def ok(r, what):
    code, data = r
    if code >= 300:
        asc.fail(f"{what}: {code} {asc.describe_error(data)}")
    return data


def delete_shot(shot_id):
    code, data = asc.api("DELETE", f"/v1/appScreenshots/{shot_id}")
    if code >= 300 and code != 404:   # 404: already gone
        asc.fail(f"delete {shot_id}: {code} {asc.describe_error(data)}")


def wait_delivered(ids):
    """Completion check: every new screenshot must reach assetDeliveryState COMPLETE. FAILED (wrong size, broken
    file) or a timeout stops the script before anything old is deleted."""
    deadline = time.time() + DELIVERY_TIMEOUT
    pending = list(ids)
    while pending:
        still = []
        for i in pending:
            # Transient network errors / 429 / 5xx are retried (GET only); see asc.get_with_retry.
            attrs = asc.get_with_retry(f"/v1/appScreenshots/{i}", deadline, "state " + i)["data"]["attributes"]
            state = (attrs.get("assetDeliveryState") or {}).get("state")
            if state == "FAILED":
                asc.fail(f"screenshot {attrs.get('fileName')} ({i}) FAILED: {attrs.get('assetDeliveryState')}; "
                         "old screenshots kept")
            if state != "COMPLETE":
                still.append(i)
        pending = still
        if pending:
            if time.time() >= deadline:
                asc.fail(f"{len(pending)} screenshot(s) not COMPLETE after {DELIVERY_TIMEOUT}s: {pending}; "
                         "old screenshots kept")
            time.sleep(DELIVERY_POLL)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("locale")
    p.add_argument("--dir", required=True)
    p.add_argument("--type", default="APP_IPHONE_67")
    a = p.parse_args()
    files = sorted(f for f in os.listdir(os.path.join(a.dir, a.locale)) if f.endswith(".png"))
    # Check before touching the store: an empty folder would only delete, and more than the limit cannot fit.
    if not files:
        asc.fail(f"no .png in {os.path.join(a.dir, a.locale)}; nothing changed")
    if len(files) > SET_LIMIT:
        asc.fail(f"{len(files)} screenshots > {SET_LIMIT} allowed per set; nothing changed")
    versions = ok(asc.api("GET", f"/v1/apps/{APP}/appStoreVersions?limit=5"), "versions")["data"]
    vid = next(v for v in versions if v["attributes"]["appStoreState"] == "PREPARE_FOR_SUBMISSION")["id"]
    locs = ok(asc.api("GET", f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations?limit=50"), "locs")["data"]
    loc = next(x for x in locs if x["attributes"]["locale"] == a.locale)["id"]
    sets = ok(asc.api("GET", f"/v1/appStoreVersionLocalizations/{loc}/appScreenshotSets"), "sets")["data"]
    found = [s for s in sets if s["attributes"]["screenshotDisplayType"] == a.type]
    if found:
        sid = found[0]["id"]
        old = [x["id"] for x in ok(asc.api("GET", f"/v1/appScreenshotSets/{sid}/appScreenshots?limit=50"),
                                   "shots")["data"]]
    else:
        sid = ok(asc.api("POST", "/v1/appScreenshotSets", {"data": {"type": "appScreenshotSets",
            "attributes": {"screenshotDisplayType": a.type},
            "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": loc}}}}}), "set")["data"]["id"]
        old = []
    # Set limit: old + new may exceed 10 while both are present. Only then, and only just before the upload that
    # needs the room, delete one old screenshot from the end of the current order (the first ones are the ones
    # shown in search results, so they stay longest). The store therefore never drops below len(old) - 1 shots
    # because of this, and when old + new <= 10 nothing old is deleted until every new one is COMPLETE.
    keep_old = list(old)
    ids = []
    for name in files:
        while len(keep_old) + len(ids) >= SET_LIMIT:
            victim = keep_old.pop()
            print(f"set full ({SET_LIMIT}): deleting old screenshot {victim} to make room")
            delete_shot(victim)
        data = open(os.path.join(a.dir, a.locale, name), "rb").read()
        made = ok(asc.api("POST", "/v1/appScreenshots", {"data": {"type": "appScreenshots",
            "attributes": {"fileName": name, "fileSize": len(data)},
            "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": sid}}}}}), "create " + name)["data"]
        ids.append(made["id"])   # counted against the limit from creation on, even if the upload below fails
        for op in made["attributes"]["uploadOperations"]:
            chunk = data[op["offset"]: op["offset"] + op["length"]]
            req = urllib.request.Request(op["url"], data=chunk, method=op["method"],
                                         headers={h["name"]: h["value"] for h in op["requestHeaders"]})
            urllib.request.urlopen(req, timeout=UPLOAD_TIMEOUT).read()
        ok(asc.api("PATCH", f"/v1/appScreenshots/{made['id']}", {"data": {"type": "appScreenshots", "id": made["id"],
            "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}}), "commit " + name)
    wait_delivered(ids)
    for shot in keep_old:
        delete_shot(shot)
    ok(asc.api("PATCH", f"/v1/appScreenshotSets/{sid}/relationships/appScreenshots",
               {"data": [{"type": "appScreenshots", "id": i} for i in ids]}), "order")
    print(f"{a.locale}: {len(ids)} screenshots (replaced {len(old)})")


if __name__ == "__main__":
    main()
