#!/usr/bin/env python3
"""RELPREP1128 / RELPAID1128: prepares the App Store Connect side of the paid release. Every step reads first and
prints what it would write; nothing is written without --apply. Submitting for review is not part of this script.

  set -a; . Scripts/testflight.env; set +a
  python3 Scripts/testflight/release_setup.py price --usd 4.99
  python3 Scripts/testflight/release_setup.py build --number <n> --notes build/review-notes/review-notes-build<n>.txt
  add --apply to write
"""
import argparse, os, sys

sys.path.insert(0, os.path.dirname(__file__))
import asc

APP = "6804921457"


def call(method, path, body=None):
    code, data = asc.api(method, path, body)
    if code >= 300:
        asc.fail(f"{method} {path.split('?')[0]}: {code} {asc.describe_error(data)}")
    return data


def ref(kind, identifier):
    return {"data": {"type": kind, "id": identifier}}


def pages(path):
    while path:
        data = call("GET", path)
        yield from data.get("data", [])
        path = data.get("links", {}).get("next", "").replace(asc.API_ROOT, "")


def price_point(path, price):
    for point in pages(path):
        if float(point["attributes"]["customerPrice"]) == float(price):
            return point["id"]
    asc.fail(f"no USA price point for {price}")


def app_prices():
    data = call("GET", f"/v1/appPriceSchedules/{APP}/manualPrices?include=appPricePoint&limit=50")
    return [i["attributes"]["customerPrice"] for i in data.get("included", []) if i["type"] == "appPricePoints"]


def price(apply, usd):
    """The app's own price (paid download, RELPAID1128); the App Store derives the other territories from it."""
    print("app price now:", app_prices())
    point = price_point(f"/v1/apps/{APP}/appPricePoints?filter[territory]=USA&limit=200", usd)
    print(f"would set: USD {usd} (base territory USA)")
    if apply:
        call("POST", "/v1/appPriceSchedules", {
            "data": {"type": "appPriceSchedules", "relationships": {
                "app": ref("apps", APP), "baseTerritory": ref("territories", "USA"),
                "manualPrices": {"data": [{"type": "appPrices", "id": "${price}"}]}}},
            "included": [{"type": "appPrices", "id": "${price}", "attributes": {"startDate": None},
                          "relationships": {"appPricePoint": ref("appPricePoints", point)}}]})
        print("app price after:", app_prices())


def build(apply, number, notes_path):
    versions = [v for v in pages(f"/v1/apps/{APP}/appStoreVersions?limit=10")
                if v["attributes"]["appVersionState"] == "PREPARE_FOR_SUBMISSION"]
    if len(versions) != 1:
        asc.fail("expected exactly one version in PREPARE_FOR_SUBMISSION")
    version = versions[0]["id"]
    found = [b for b in pages(f"/v1/builds?filter[app]={APP}&filter[version]={number}")
             if b["attributes"]["processingState"] == "VALID" and not b["attributes"]["expired"]]
    if len(found) != 1:
        asc.fail(f"build {number}: not exactly one VALID build")
    attached = call("GET", f"/v1/appStoreVersions/{version}/build").get("data")
    detail = call("GET", f"/v1/appStoreVersions/{version}/appStoreReviewDetail")["data"]
    with open(notes_path, encoding="utf-8") as handle:
        notes = handle.read().strip()
    if f"Build {number}" not in notes or len(notes) > 4000:
        asc.fail(f"notes must mention Build {number} and be at most 4000 characters ({len(notes)})")
    print("attached now:", attached and attached["attributes"]["version"], "-> would attach", number)
    print("review notes:", len(detail["attributes"]["notes"] or ""), "->", len(notes), "characters")
    if apply:
        call("PATCH", f"/v1/appStoreVersions/{version}/relationships/build", ref("builds", found[0]["id"]))
        call("PATCH", f"/v1/appStoreReviewDetails/{detail['id']}", {"data": {
            "type": "appStoreReviewDetails", "id": detail["id"], "attributes": {"notes": notes}}})
        after = call("GET", f"/v1/appStoreVersions/{version}/build")["data"]["attributes"]["version"]
        saved = call("GET", f"/v1/appStoreVersions/{version}/appStoreReviewDetail")["data"]["attributes"]["notes"]
        print("attached after:", after, "notes match:", saved.strip() == notes)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("step", choices=["price", "build"])
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--usd")
    parser.add_argument("--number")
    parser.add_argument("--notes")
    args = parser.parse_args()
    if args.step == "price" and args.usd:
        price(args.apply, args.usd)
    elif args.step == "build" and args.number and args.notes:
        build(args.apply, args.number, args.notes)
    else:
        parser.error("price needs --usd; build needs --number and --notes")
    if not args.apply:
        print("dry run: nothing written")


if __name__ == "__main__":
    main()
