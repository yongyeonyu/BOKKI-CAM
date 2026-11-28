#!/usr/bin/env python3
"""RELPREP1128: prepares the App Store Connect side of the paid release. Every step reads first and prints what it
would write; nothing is written without --apply. Submitting for review is not part of this script.

  set -a; . Scripts/testflight.env; set +a
  python3 Scripts/testflight/release_setup.py iap                     # the two non-consumables (store/iap/products.json)
  python3 Scripts/testflight/release_setup.py iap-screenshot          # store/iap/review-paywall.png on both
  python3 Scripts/testflight/release_setup.py price-free              # app price to Free
  python3 Scripts/testflight/release_setup.py build --number 154 --notes build/review-notes/review-notes-build154.txt
  add --apply to write
"""
import argparse, hashlib, json, os, sys, urllib.request

sys.path.insert(0, os.path.dirname(__file__))
import asc

ROOT = os.path.join(os.path.dirname(__file__), "..", "..")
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


def sales_territories():
    """RELPREP1128 (user): the products are offered everywhere the app can be sold, the EU included."""
    availability = call("GET", f"/v1/apps/{APP}/appAvailabilityV2")["data"]["id"]
    import base64
    codes = []
    for item in pages(f"/v2/appAvailabilities/{availability}/territoryAvailabilities?limit=200"):
        codes.append(json.loads(base64.b64decode(item["id"] + "=="))["t"])
    return codes


def usa_price(pid):
    """The price set for a product in the base territory, or None."""
    code, data = asc.api("GET", f"/v1/inAppPurchasePriceSchedules/{pid}/manualPrices?include=inAppPurchasePricePoint&limit=50")
    found = [float(i["attributes"]["customerPrice"]) for i in data.get("included", []) if i["type"] == "inAppPurchasePricePoints"]
    return found[0] if code == 200 and len(found) == 1 else None


def iap(apply):
    with open(os.path.join(ROOT, "store", "iap", "products.json"), encoding="utf-8") as handle:
        wanted = json.load(handle)["products"]
    existing = {i["attributes"]["productId"]: i["id"] for i in pages(f"/v1/apps/{APP}/inAppPurchasesV2?limit=200")}
    territories = sales_territories()
    for product in wanted:
        for locale, text in product["localizations"].items():
            if len(text["name"]) > 30 or len(text["description"]) > 45:
                asc.fail(f"{product['productId']} {locale}: name 30 / description 45 characters at most")
        pid = existing.get(product["productId"])
        print(f"{product['productId']}: {'exists' if pid else 'create'}, USD {product['price']}, "
              f"{len(product['localizations'])} locales, {len(territories)} territories"
              + (f", price now {usa_price(pid)}" if pid else ""))
        if not apply:
            continue
        if not pid:
            pid = call("POST", "/v2/inAppPurchases", {"data": {
                "type": "inAppPurchases",
                "attributes": {"name": product["referenceName"], "productId": product["productId"],
                               "inAppPurchaseType": "NON_CONSUMABLE", "reviewNote": product["reviewNote"]},
                "relationships": {"app": ref("apps", APP)}}})["data"]["id"]
        have = {i["attributes"]["locale"] for i in pages(f"/v2/inAppPurchases/{pid}/inAppPurchaseLocalizations?limit=50")}
        for locale, text in product["localizations"].items():
            if locale not in have:
                call("POST", "/v1/inAppPurchaseLocalizations", {"data": {
                    "type": "inAppPurchaseLocalizations", "attributes": {"locale": locale, **text},
                    "relationships": {"inAppPurchaseV2": ref("inAppPurchases", pid)}}})
        code, _ = asc.api("GET", f"/v2/inAppPurchases/{pid}/inAppPurchaseAvailability")
        if code == 404:
            call("POST", "/v1/inAppPurchaseAvailabilities", {"data": {
                "type": "inAppPurchaseAvailabilities", "attributes": {"availableInNewTerritories": False},
                "relationships": {"inAppPurchase": ref("inAppPurchases", pid), "availableTerritories": {
                    "data": [{"type": "territories", "id": code_} for code_ in territories]}}}})
        # A new product already answers with an empty schedule, so the prices themselves are what to look at.
        if usa_price(pid) != float(product["price"]):
            point = price_point(f"/v2/inAppPurchases/{pid}/pricePoints?filter[territory]=USA&limit=8000", product["price"])
            call("POST", "/v1/inAppPurchasePriceSchedules", {
                "data": {"type": "inAppPurchasePriceSchedules", "relationships": {
                    "inAppPurchase": ref("inAppPurchases", pid), "baseTerritory": ref("territories", "USA"),
                    "manualPrices": {"data": [{"type": "inAppPurchasePrices", "id": "${price}"}]}}},
                "included": [{"type": "inAppPurchasePrices", "id": "${price}", "attributes": {"startDate": None},
                              "relationships": {"inAppPurchaseV2": ref("inAppPurchases", pid),
                                                "inAppPurchasePricePoint": ref("inAppPurchasePricePoints", point)}}]})
    for item in pages(f"/v1/apps/{APP}/inAppPurchasesV2?limit=200"):
        print("  now:", item["attributes"]["productId"], item["attributes"]["state"])


def iap_screenshot(apply, path):
    """The App Review screenshot both products need (the purchase screen)."""
    with open(path, "rb") as handle:
        blob = handle.read()
    for item in pages(f"/v1/apps/{APP}/inAppPurchasesV2?limit=200"):
        pid, name = item["id"], item["attributes"]["productId"]
        code, current = asc.api("GET", f"/v2/inAppPurchases/{pid}/appStoreReviewScreenshot")
        has = code == 200 and bool(current.get("data"))
        print(f"{name}: {'has a screenshot' if has else 'upload ' + path}")
        if has or not apply:
            continue
        made = call("POST", "/v1/inAppPurchaseAppStoreReviewScreenshots", {"data": {
            "type": "inAppPurchaseAppStoreReviewScreenshots",
            "attributes": {"fileName": os.path.basename(path), "fileSize": len(blob)},
            "relationships": {"inAppPurchaseV2": ref("inAppPurchases", pid)}}})["data"]
        for op in made["attributes"]["uploadOperations"]:
            request = urllib.request.Request(op["url"], method=op["method"],
                                             data=blob[op["offset"]:op["offset"] + op["length"]],
                                             headers={h["name"]: h["value"] for h in op["requestHeaders"]})
            urllib.request.urlopen(request).read()
        call("PATCH", f"/v1/inAppPurchaseAppStoreReviewScreenshots/{made['id']}", {"data": {
            "type": "inAppPurchaseAppStoreReviewScreenshots", "id": made["id"],
            "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(blob).hexdigest()}}})
    for item in pages(f"/v1/apps/{APP}/inAppPurchasesV2?limit=200"):
        code, shot = asc.api("GET", f"/v2/inAppPurchases/{item['id']}/appStoreReviewScreenshot")
        state = (shot.get("data") or {}).get("attributes", {}).get("assetDeliveryState")
        print("  now:", item["attributes"]["productId"], item["attributes"]["state"], state)


def app_prices():
    data = call("GET", f"/v1/appPriceSchedules/{APP}/manualPrices?include=appPricePoint&limit=50")
    return [i["attributes"]["customerPrice"] for i in data.get("included", []) if i["type"] == "appPricePoints"]


def price_free(apply):
    print("app price now:", app_prices())
    point = price_point(f"/v1/apps/{APP}/appPricePoints?filter[territory]=USA&limit=200", "0")
    print("would set: Free (base territory USA)")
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
    parser.add_argument("step", choices=["iap", "iap-screenshot", "price-free", "build"])
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--number")
    parser.add_argument("--notes")
    args = parser.parse_args()
    if args.step == "iap":
        iap(args.apply)
    elif args.step == "iap-screenshot":
        iap_screenshot(args.apply, os.path.join(ROOT, "store", "iap", "review-paywall.png"))
    elif args.step == "price-free":
        price_free(args.apply)
    elif args.number and args.notes:
        build(args.apply, args.number, args.notes)
    else:
        parser.error("build needs --number and --notes")
    if not args.apply:
        print("dry run: nothing written")


if __name__ == "__main__":
    main()
