#!/usr/bin/env python3
"""Adds the 886x1920 app preview mp4 as the iPhone 6.7" app preview of every locale that has none.

  python3 Scripts/testflight/preview_upload.py [--file the 886x1920 app preview mp4]
"""
import argparse, hashlib, os, sys, urllib.request
sys.path.insert(0, os.path.dirname(__file__))
import asc

APP = "6804921457"
UPLOAD_TIMEOUT = 300  # UI-S01: one upload-operation PUT of a large video chunk; never wait forever


def ok(r, what):
    code, data = r
    if code >= 300:
        asc.fail(f"{what}: {code} {asc.describe_error(data)}")
    return data


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--file", required=True)
    p.add_argument("--type", default="IPHONE_67")
    p.add_argument("--replace", action="store_true", help="delete an existing preview set of this type first")
    a = p.parse_args()
    
    data = open(a.file, "rb").read()
    versions = ok(asc.api("GET", f"/v1/apps/{APP}/appStoreVersions?limit=5"), "versions")["data"]
    vid = next(v for v in versions if v["attributes"]["appStoreState"] == "PREPARE_FOR_SUBMISSION")["id"]
    for loc in ok(asc.api("GET", f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations?limit=50"), "locs")["data"]:
        name = loc["attributes"]["locale"]
        sets = ok(asc.api("GET", f"/v1/appStoreVersionLocalizations/{loc['id']}/appPreviewSets"), "sets")["data"]
        have = [s for s in sets if s["attributes"]["previewType"] == a.type]
        if have and not a.replace:
            print(name, "has one, skipped")
            continue
        for s in have:
            asc.api("DELETE", f"/v1/appPreviewSets/{s['id']}")
        sid = ok(asc.api("POST", "/v1/appPreviewSets", {"data": {"type": "appPreviewSets",
            "attributes": {"previewType": a.type},
            "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": loc["id"]}}}}}), "set")["data"]["id"]
        made = ok(asc.api("POST", "/v1/appPreviews", {"data": {"type": "appPreviews",
            "attributes": {"fileName": "preview.mp4", "fileSize": len(data), "mimeType": "video/mp4"},
            "relationships": {"appPreviewSet": {"data": {"type": "appPreviewSets", "id": sid}}}}}), "create")["data"]
        for op in made["attributes"]["uploadOperations"]:
            chunk = data[op["offset"]: op["offset"] + op["length"]]
            req = urllib.request.Request(op["url"], data=chunk, method=op["method"],
                                         headers={h["name"]: h["value"] for h in op["requestHeaders"]})
            urllib.request.urlopen(req, timeout=UPLOAD_TIMEOUT).read()
        ok(asc.api("PATCH", f"/v1/appPreviews/{made['id']}", {"data": {"type": "appPreviews", "id": made["id"],
            "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}}), "commit")
        print(name, "uploaded")


main()
