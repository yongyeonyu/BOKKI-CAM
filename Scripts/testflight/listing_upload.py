#!/usr/bin/env python3
"""LISTING1124: uploads store/l10n/<locale>.json (subtitle, promotionalText, description, keywords) to the App Store
Connect version that is being prepared, and the subtitle to the app-info localization. Same shape as the BOKKI Filter
script (reference only). Run from the repository root with Scripts/testflight.env loaded.

  python3 Scripts/testflight/listing_upload.py               # dry run (default): show what would change, write nothing
  python3 Scripts/testflight/listing_upload.py --apply       # create or update every locale in store/l10n (live listing)

UI-S02: writing to the live store listing needs an explicit --apply. --dry-run is still accepted (same as no flag).

The app name of a locale that already exists is not touched; a new locale gets the en-US name. URLs are copied from en-US.
Prices, the build, screenshots and review information are never touched.
"""
import argparse, json, os, sys

sys.path.insert(0, os.path.dirname(__file__))
import asc

ROOT = os.path.join(os.path.dirname(__file__), "..", "..")
APP = "6804921457"
LIMITS = {"subtitle": 30, "promotionalText": 170, "description": 4000, "keywords": 100}


def ok(code, data, what):
    if code >= 300:
        asc.fail(f"{what}: {code} {asc.describe_error(data)}")
    return data


def main():
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--apply", action="store_true", help="write to the live App Store listing")
    mode.add_argument("--dry-run", action="store_true", help="default; kept for old command lines")
    parser.add_argument("--only", help="comma-separated locales")
    args = parser.parse_args()
    args.dry_run = not args.apply
    only = set(args.only.split(",")) if args.only else None
    code, versions = asc.api("GET", f"/v1/apps/{APP}/appStoreVersions?limit=5")
    version = next(v for v in ok(code, versions, "versions")["data"]
                   if v["attributes"]["appStoreState"] == "PREPARE_FOR_SUBMISSION")
    vid = version["id"]
    code, locs = asc.api("GET", f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations?limit=50")
    existing = {l["attributes"]["locale"]: l for l in ok(code, locs, "version localizations")["data"]}
    base = existing["en-US"]["attributes"]
    code, infos = asc.api("GET", f"/v1/apps/{APP}/appInfos")
    info = ok(code, infos, "appInfos")["data"][0]

    def info_locs():
        c, d = asc.api("GET", f"/v1/appInfos/{info['id']}/appInfoLocalizations?limit=50")
        return {l["attributes"]["locale"]: l for l in ok(c, d, "info localizations")["data"]}

    iexisting = info_locs()
    ibase = iexisting["en-US"]["attributes"]
    folder = os.path.join(ROOT, "store", "l10n")
    for name in sorted(os.listdir(folder)):
        if not name.endswith(".json") or name.startswith("captions-"):   # captions are for the screenshots
            continue
        locale = name[:-5]
        if only and locale not in only:
            continue
        text = json.load(open(os.path.join(folder, name), encoding="utf-8"))
        for key, limit in LIMITS.items():
            assert len(text[key]) <= limit, f"{locale} {key} {len(text[key])} > {limit}"
        attrs = {"description": text["description"], "keywords": text["keywords"],
                 "promotionalText": text["promotionalText"],
                 "supportUrl": base.get("supportUrl"), "marketingUrl": base.get("marketingUrl")}
        iattrs = {"subtitle": text["subtitle"], "privacyPolicyUrl": ibase.get("privacyPolicyUrl")}
        print(("would " if args.dry_run else "") + ("update " if locale in existing else "create ") + locale)
        if args.dry_run:
            continue
        if locale in existing:
            code, d = asc.api("PATCH", f"/v1/appStoreVersionLocalizations/{existing[locale]['id']}", {"data": {
                "type": "appStoreVersionLocalizations", "id": existing[locale]["id"], "attributes": attrs}})
        else:
            code, d = asc.api("POST", "/v1/appStoreVersionLocalizations", {"data": {
                "type": "appStoreVersionLocalizations", "attributes": dict(attrs, locale=locale),
                "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
        ok(code, d, f"version {locale}")
        # Creating a version localization can make the matching app-info localization: look again before writing.
        iexisting = info_locs()
        if locale in iexisting:
            code, d = asc.api("PATCH", f"/v1/appInfoLocalizations/{iexisting[locale]['id']}", {"data": {
                "type": "appInfoLocalizations", "id": iexisting[locale]["id"], "attributes": iattrs}})
        else:
            code, d = asc.api("POST", "/v1/appInfoLocalizations", {"data": {
                "type": "appInfoLocalizations", "attributes": dict(iattrs, locale=locale, name=ibase["name"]),
                "relationships": {"appInfo": {"data": {"type": "appInfos", "id": info["id"]}}}}})
        ok(code, d, f"info {locale}")
    if args.dry_run:
        print("dry run: nothing written. Pass --apply to write to the live listing.")


if __name__ == "__main__":
    main()
