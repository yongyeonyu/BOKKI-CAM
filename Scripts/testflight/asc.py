#!/usr/bin/env python3
"""App Store Connect REST helper for the TestFlight build-up flow (TFCFG1024A).

Why this exists instead of `altool`: altool is fine for upload, but build state,
beta-group membership and app records are REST-only. Two traps are handled here:

* The JWT must be signed with a **raw r||s** ES256 signature. `openssl` emits DER,
  and a DER signature is rejected with 401 NOT_AUTHORIZED even when every
  credential is correct.
* `xcrun altool --generate-jwt` produces a token the REST API rejects, so the
  token is signed locally here. No third-party packages are required.

Routes are app-scoped on purpose. A scoped API key can 404 on bare `/v1/builds`,
and `/v1/apps/<id>/builds` rejects `filter[version]`/`sort`, so filtering happens
client-side.

Usage:
  asc.py apps
  asc.py resolve-app --bundle com.example.app
  asc.py builds --app <app_id> [--version <n>]
  asc.py wait-valid --app <app_id> --version <n> [--timeout 1200]
  asc.py group --group <group_id>
  asc.py group-builds --group <group_id> [--limit 10]
  asc.py assign --group <group_id> --build <build_id>
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import http.client
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

API_ROOT = "https://api.appstoreconnect.apple.com"

EXIT_OK = 0
EXIT_FAIL = 1
EXIT_NOT_FOUND = 3
EXIT_BUILD_FAILED = 4
EXIT_TIMEOUT = 5


# ---------------------------------------------------------------- credentials


def _b64u(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def _der_to_raw(signature: bytes) -> bytes:
    """Convert DER SEQUENCE{INTEGER r, INTEGER s} to the JWT raw r||s form."""
    if not signature or signature[0] != 0x30:
        raise ValueError("signature is not a DER SEQUENCE")
    index = 2 if signature[1] < 0x80 else 2 + (signature[1] & 0x7F)
    r_length = signature[index + 1]
    r_bytes = signature[index + 2:index + 2 + r_length]
    s_offset = index + 2 + r_length
    s_length = signature[s_offset + 1]
    s_bytes = signature[s_offset + 2:s_offset + 2 + s_length]
    return (
        r_bytes.lstrip(b"\x00").rjust(32, b"\x00")
        + s_bytes.lstrip(b"\x00").rjust(32, b"\x00")
    )


def key_path() -> str:
    """Resolve AuthKey_<KEY_ID>.p8 from the standard App Store Connect locations."""
    key_id = os.environ["TF_KEY_ID"]
    name = f"AuthKey_{key_id}.p8"
    candidates = []
    if os.environ.get("TF_KEY_DIR"):
        candidates.append(os.environ["TF_KEY_DIR"])
    candidates += [
        os.path.expanduser("~/private_keys"),
        os.path.expanduser("~/.appstoreconnect/private_keys"),
    ]
    for directory in candidates:
        path = os.path.join(directory, name)
        if os.path.isfile(path):
            return path
    raise FileNotFoundError(
        f"{name} not found. Looked in: {', '.join(candidates)}"
    )


def make_token() -> str:
    issuer = os.environ["TF_ISSUER_ID"]
    key_id = os.environ["TF_KEY_ID"]
    path = key_path()
    now = int(time.time())
    header = _b64u(
        json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}, separators=(",", ":")).encode()
    )
    payload = _b64u(
        json.dumps(
            {"iss": issuer, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
            separators=(",", ":"),
        ).encode()
    )
    signing_input = f"{header}.{payload}".encode()
    with tempfile.TemporaryDirectory() as tmp:
        input_path = os.path.join(tmp, "si.bin")
        signature_path = os.path.join(tmp, "sig.der")
        with open(input_path, "wb") as handle:
            handle.write(signing_input)
        subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", path, "-out", signature_path, input_path],
            check=True,
            capture_output=True,
        )
        with open(signature_path, "rb") as handle:
            signature = handle.read()
    return f"{header}.{payload}.{_b64u(_der_to_raw(signature))}"


# ------------------------------------------------------------------- transport

# UI-S01: every request has a timeout so a stalled connection cannot hang the build-up forever.
API_TIMEOUT = 60
# Network failures worth retrying in a polling loop (DNS/connection drop/read timeout).
# socket.timeout is listed on its own: it is an alias of TimeoutError only from Python 3.10, and /usr/bin/python3
# on this Mac is 3.9, where a read timeout inside urlopen would otherwise escape the retry.
TRANSIENT_ERRORS = (urllib.error.URLError, TimeoutError, socket.timeout, ConnectionError,
                    http.client.HTTPException)
TRANSIENT_RETRIES = 5


def is_transient_status(status: int) -> bool:
    return status == 429 or status >= 500


def api(method: str, path: str, body: dict | None = None) -> tuple[int, dict]:
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(
        API_ROOT + path,
        data=data,
        method=method,
        headers={
            "Authorization": f"Bearer {make_token()}",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=API_TIMEOUT) as response:
            raw = response.read()
            return response.status, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as error:
        raw = error.read()
        try:
            payload = json.loads(raw)
        except Exception:
            payload = {"raw": raw.decode("utf-8", "replace")}
        return error.code, payload


def fail(message: str, code: int = EXIT_FAIL) -> "NoReturn":  # type: ignore[name-defined]
    print(message, file=sys.stderr)
    raise SystemExit(code)


def describe_error(payload: dict) -> str:
    errors = payload.get("errors") or []
    parts = []
    for item in errors:
        title = item.get("title", "")
        detail = item.get("detail", "")
        parts.append(f"{title}: {detail}".strip(": "))
    return " | ".join(parts) or json.dumps(payload)[:400]


# ------------------------------------------------------------------ operations


def all_apps() -> list[dict]:
    status, payload = api("GET", "/v1/apps?limit=200")
    if status != 200:
        fail(f"GET /v1/apps failed ({status}): {describe_error(payload)}")
    return payload.get("data", [])


def cmd_apps(_: argparse.Namespace) -> int:
    apps = all_apps()
    print(f"apps={len(apps)}")
    for app in apps:
        attributes = app.get("attributes", {})
        print(
            "\t".join(
                [
                    app["id"],
                    attributes.get("bundleId", "?"),
                    attributes.get("name", "?"),
                    attributes.get("sku", "?"),
                ]
            )
        )
    return EXIT_OK


def cmd_resolve_app(args: argparse.Namespace) -> int:
    for app in all_apps():
        if app.get("attributes", {}).get("bundleId") == args.bundle:
            print(app["id"])
            return EXIT_OK
    print(f"no app record for bundle id {args.bundle}", file=sys.stderr)
    return EXIT_NOT_FOUND


def bundle_id_resource(identifier: str) -> str:
    """Resolve a bundle identifier to its portal resource id (needed by POST /v1/apps)."""
    status, payload = api("GET", "/v1/bundleIds?limit=200")
    if status != 200:
        fail(f"GET /v1/bundleIds failed ({status}): {describe_error(payload)}")
    for item in payload.get("data", []):
        if item.get("attributes", {}).get("identifier") == identifier:
            return item["id"]
    fail(f"bundle id {identifier} is not registered in the developer portal", EXIT_NOT_FOUND)


def cmd_create_app(args: argparse.Namespace) -> int:
    existing = [
        app for app in all_apps()
        if app.get("attributes", {}).get("bundleId") == args.bundle
    ]
    if existing:
        print(existing[0]["id"])
        print(f"app record already exists for {args.bundle}", file=sys.stderr)
        return EXIT_OK
    resource = bundle_id_resource(args.bundle)
    status, payload = api(
        "POST",
        "/v1/apps",
        {
            "data": {
                "type": "apps",
                "attributes": {
                    "name": args.name,
                    "sku": args.sku,
                    "primaryLocale": args.locale,
                },
                "relationships": {
                    "bundleId": {"data": {"type": "bundleIds", "id": resource}}
                },
            }
        },
    )
    if status not in (200, 201):
        fail(f"POST /v1/apps failed ({status}): {describe_error(payload)}")
    app_id = payload.get("data", {}).get("id", "")
    print(app_id)
    print(f"created app record {app_id} for {args.bundle}", file=sys.stderr)
    return EXIT_OK


def cmd_create_group(args: argparse.Namespace) -> int:
    status, payload = api(
        "POST",
        "/v1/betaGroups",
        {
            "data": {
                "type": "betaGroups",
                "attributes": {"name": args.name},
                "relationships": {"app": {"data": {"type": "apps", "id": args.app}}},
            }
        },
    )
    if status not in (200, 201):
        fail(f"POST /v1/betaGroups failed ({status}): {describe_error(payload)}")
    group_id = payload.get("data", {}).get("id", "")
    print(group_id)
    print(f"created beta group {group_id} on app {args.app}", file=sys.stderr)
    return EXIT_OK


def cmd_groups(args: argparse.Namespace) -> int:
    """List the beta groups that belong to one app record."""
    status, payload = api("GET", f"/v1/betaGroups?filter[app]={args.app}&limit=50")
    if status != 200:
        status, payload = api("GET", "/v1/betaGroups?limit=200")
        if status != 200:
            fail(f"GET /v1/betaGroups failed ({status}): {describe_error(payload)}")
    rows = []
    for item in payload.get("data", []):
        attributes = item.get("attributes", {})
        related = (item.get("relationships", {}).get("app", {}).get("data") or {})
        if related.get("id") not in (None, args.app):
            continue
        rows.append((item["id"], attributes.get("name", ""), attributes.get("isInternalGroup")))
    print(f"groups={len(rows)}")
    for group_id, name, internal in rows:
        print(f"{group_id}\t{name}\tinternal={internal}")
    return EXIT_OK


def app_builds(app_id: str) -> list[dict]:
    path = f"/v1/apps/{app_id}/builds?limit=200"
    builds: list[dict] = []
    while path:
        status, payload = api("GET", path)
        if status != 200:
            fail(f"GET {path} failed ({status}): {describe_error(payload)}")
        builds.extend(payload.get("data", []))
        path = next_page_path(payload)
    return builds


def next_page_path(payload: dict) -> str | None:
    next_url = payload.get("links", {}).get("next")
    if not next_url:
        return None
    if not next_url.startswith(API_ROOT + "/v1/"):
        fail("unexpected App Store Connect pagination URL")
    return next_url[len(API_ROOT):]


def cmd_builds(args: argparse.Namespace) -> int:
    builds = app_builds(args.app)
    if args.version:
        builds = [b for b in builds if b.get("attributes", {}).get("version") == args.version]
    print(f"builds={len(builds)}")
    for build in builds:
        attributes = build.get("attributes", {})
        print(
            "\t".join(
                [
                    str(attributes.get("version", "?")),
                    str(attributes.get("processingState", "?")),
                    build["id"],
                    f"expired={attributes.get('expired')}",
                    str(attributes.get("uploadedDate", "?")),
                ]
            )
        )
    return EXIT_OK


def get_with_retry(path: str, deadline: float, what: str = "") -> dict:
    """GET for a polling loop (upload delivery waits): a transient network error, 429 or 5xx is retried up to
    TRANSIENT_RETRIES times with short backoff, never past the deadline; any other error fails at once.
    Only for idempotent GETs, never for writes."""
    what = what or f"GET {path}"
    for attempt in range(TRANSIENT_RETRIES + 1):
        try:
            status, payload = api("GET", path)
            if status == 200:
                return payload
            if not is_transient_status(status):
                fail(f"{what} failed ({status}): {describe_error(payload)}")
            problem = f"HTTP {status}"
        except TRANSIENT_ERRORS as error:
            problem = f"{type(error).__name__}: {error}"
        if attempt == TRANSIENT_RETRIES:
            fail(f"{what} still failing after {TRANSIENT_RETRIES} retries ({problem})")
        delay = min(5 * 2 ** attempt, 60)
        if time.time() + delay >= deadline:
            fail(f"{what} failing at the wait deadline ({problem})", EXIT_TIMEOUT)
        print(f"{what}: {problem}; retry {attempt + 1}/{TRANSIENT_RETRIES} in {delay}s", file=sys.stderr)
        time.sleep(delay)
    return {}  # unreachable


def poll_builds(app_id: str, deadline: float) -> list[dict]:
    """app_builds() for a polling loop: a transient network error, 429 or 5xx is retried
    up to TRANSIENT_RETRIES times with short backoff (never past the deadline) before giving up."""
    for attempt in range(TRANSIENT_RETRIES + 1):
        try:
            status, payload = api("GET", f"/v1/apps/{app_id}/builds?limit=200")
            if status == 200:
                builds = payload.get("data", [])
                path = next_page_path(payload)
                while path:
                    payload = get_with_retry(path, deadline, "builds next page")
                    builds.extend(payload.get("data", []))
                    path = next_page_path(payload)
                return builds
            if not is_transient_status(status):
                fail(f"GET /v1/apps/{app_id}/builds failed ({status}): {describe_error(payload)}")
            problem = f"HTTP {status}"
        except TRANSIENT_ERRORS as error:
            problem = f"{type(error).__name__}: {error}"
        if attempt == TRANSIENT_RETRIES:
            fail(f"GET /v1/apps/{app_id}/builds still failing after {TRANSIENT_RETRIES} retries ({problem})")
        delay = min(5 * 2 ** attempt, 60)
        if time.time() + delay >= deadline:
            fail(f"GET /v1/apps/{app_id}/builds failing at the wait deadline ({problem})", EXIT_TIMEOUT)
        print(f"builds poll: {problem}; retry {attempt + 1}/{TRANSIENT_RETRIES} in {delay}s", file=sys.stderr)
        time.sleep(delay)
    return []  # unreachable


def cmd_wait_valid(args: argparse.Namespace) -> int:
    deadline = time.time() + args.timeout
    last_state = None
    while True:
        builds = [
            b
            for b in poll_builds(args.app, deadline)
            if b.get("attributes", {}).get("version") == args.version
        ]
        if builds:
            build = builds[0]
            state = build.get("attributes", {}).get("processingState")
            if state != last_state:
                print(f"build {args.version}: processingState={state}", file=sys.stderr)
                last_state = state
            if state == "VALID":
                print(build["id"])
                return EXIT_OK
            if state in ("FAILED", "INVALID"):
                fail(f"build {args.version} finished as {state}", EXIT_BUILD_FAILED)
        if time.time() >= deadline:
            fail(
                f"build {args.version} not VALID after {args.timeout}s "
                f"(last state: {last_state or 'not listed yet'})",
                EXIT_TIMEOUT,
            )
        time.sleep(args.interval)


def cmd_group(args: argparse.Namespace) -> int:
    status, payload = api("GET", f"/v1/betaGroups/{args.group}")
    if status != 200:
        fail(f"GET /v1/betaGroups/{args.group} failed ({status}): {describe_error(payload)}")
    attributes = payload.get("data", {}).get("attributes", {})
    print(f"name={attributes.get('name')}")
    print(f"internal={attributes.get('isInternalGroup')}")
    print(f"hasAccessToAllBuilds={attributes.get('hasAccessToAllBuilds')}")
    # A beta group belongs to exactly one app. When the bundle id changes, the
    # old group cannot serve the new app record, so report the owning app here
    # and let the caller compare it with the resolved app id.
    app_status, app_payload = api("GET", f"/v1/betaGroups/{args.group}/app")
    if app_status == 200:
        print(f"app_id={app_payload.get('data', {}).get('id', '')}")
    else:
        print("app_id=")
    return EXIT_OK


def cmd_group_builds(args: argparse.Namespace) -> int:
    status, payload = api("GET", f"/v1/betaGroups/{args.group}/builds?limit={args.limit}")
    if status != 200:
        fail(
            f"GET /v1/betaGroups/{args.group}/builds failed ({status}): {describe_error(payload)}"
        )
    builds = payload.get("data", [])
    print(f"group_builds={len(builds)}")
    for build in builds:
        attributes = build.get("attributes", {})
        print(
            "\t".join(
                [
                    str(attributes.get("version", "?")),
                    str(attributes.get("processingState", "?")),
                    build["id"],
                ]
            )
        )
    return EXIT_OK


def cmd_assign(args: argparse.Namespace) -> int:
    status, payload = api("GET", f"/v1/betaGroups/{args.group}")
    if status != 200:
        fail(f"GET /v1/betaGroups/{args.group} failed ({status}): {describe_error(payload)}")
    attributes = payload.get("data", {}).get("attributes", {})
    # An internal group that already sees every build cannot be assigned one:
    # Apple answers 422. That is not a failure, so skip the POST and let the
    # caller verify from the group side.
    if attributes.get("hasAccessToAllBuilds"):
        print("already-all-builds")
        return EXIT_OK
    status, payload = api(
        "POST",
        f"/v1/betaGroups/{args.group}/relationships/builds",
        {"data": [{"type": "builds", "id": args.build}]},
    )
    if status not in (200, 204):
        fail(f"POST group relationship failed ({status}): {describe_error(payload)}")
    print("assigned")
    return EXIT_OK


# ------------------------------------------------------------------- signing
#
# `-exportArchive` is the one step that cannot authenticate with the API key: it
# wants an Apple ID signed into Xcode and fails with "No Accounts" when there is
# none. The way out is to stop asking Xcode to resolve signing, and give it
# explicit App Store profiles instead. Those profiles are ordinary portal
# resources, so the API key can create them. Everything here is idempotent:
# re-running reuses whatever already exists.

PROFILE_DIRS = (
    "~/Library/MobileDevice/Provisioning Profiles",
    "~/Library/Developer/Xcode/UserData/Provisioning Profiles",
)
TEST_BUNDLE_SUFFIXES = (".tests", ".uitests", ".test", ".uitest")


def bundle_ids_from_project(path: str) -> list[str]:
    import re

    text = open(path, encoding="utf-8").read()
    found = {value.strip().strip('"') for value in re.findall(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);", text)}
    return sorted(item for item in found if not item.lower().endswith(TEST_BUNDLE_SUFFIXES))


def bundle_ids_from_archive(archive: str) -> list[str]:
    """Read what the archive actually contains — never assume the target list."""
    import glob

    products = os.path.join(archive, "Products", "Applications")
    bundles = glob.glob(os.path.join(products, "*.app"))
    bundles += glob.glob(os.path.join(products, "*.app", "PlugIns", "*.appex"))
    bundles += glob.glob(os.path.join(products, "*.app", "Extensions", "*.appex"))
    bundles += glob.glob(os.path.join(products, "*.app", "Watch", "*.app"))
    found = []
    for bundle in sorted(bundles):
        info = os.path.join(bundle, "Info.plist")
        if not os.path.exists(info):
            continue
        result = subprocess.run(["plutil", "-extract", "CFBundleIdentifier", "raw", info],
                                capture_output=True, text=True)
        if result.returncode == 0:
            found.append(result.stdout.strip())
    return sorted(set(found))


def find_bundle_resource(identifier: str) -> str | None:
    status, payload = api("GET", f"/v1/bundleIds?filter[identifier]={identifier}")
    if status != 200:
        fail(f"GET /v1/bundleIds failed ({status}): {describe_error(payload)}")
    for item in payload.get("data", []):
        if item.get("attributes", {}).get("identifier") == identifier:
            return item["id"]
    return None


def ensure_bundle_resource(identifier: str) -> str:
    existing = find_bundle_resource(identifier)
    if existing:
        return existing
    name = identifier.replace("com.bokkiyaw.", "BOKKI CAM ").replace(".", " ").strip()
    body = {"data": {"type": "bundleIds",
                     "attributes": {"identifier": identifier, "name": name, "platform": "IOS"}}}
    status, payload = api("POST", "/v1/bundleIds", body)
    if status not in (200, 201):
        fail(f"could not register App ID {identifier} ({status}): {describe_error(payload)}")
    print(f"  registered App ID {identifier} -> {payload['data']['id']}", file=sys.stderr)
    return payload["data"]["id"]


def _certificate_expiry(item: dict):
    """expirationDate as an aware datetime, or None when missing or unreadable."""
    from datetime import datetime, timezone

    raw = (item.get("attributes") or {}).get("expirationDate") or ""
    text = raw.replace("Z", "+00:00")
    if re.search(r"[+-]\d{4}$", text):
        text = text[:-2] + ":" + text[-2:]
    try:
        value = datetime.fromisoformat(text)
    except ValueError:
        return None
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


def _certificate_sha1(item: dict) -> str:
    content = (item.get("attributes") or {}).get("certificateContent") or ""
    try:
        return hashlib.sha1(base64.b64decode(content)).hexdigest().upper() if content else ""
    except (ValueError, TypeError):
        return ""


def _local_signing_sha1s() -> set[str] | None:
    """SHA-1 of the valid code-signing identities (certificate + private key) in this Mac's keychains, or None
    when `security` cannot answer. Local only; nothing leaves the machine."""
    try:
        result = subprocess.run(["security", "find-identity", "-v", "-p", "codesigning"],
                                capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return None
    if result.returncode != 0:
        return None
    return {match.upper() for match in re.findall(r"\b([0-9A-Fa-f]{40})\b", result.stdout)}


def distribution_certificate(preferred: str = "") -> tuple[str, str]:
    """Pick the DISTRIBUTION certificate the App Store profiles are made with.

    REVIEW (review-ui-security suspicion 3): this used to return the first certificate in API order, and fell back
    to it silently when TF_SIGNING_CERT_ID named a certificate that no longer exists. With two or more distribution
    certificates (one expired, or one whose private key is on another Mac) the profiles were then made with a
    certificate this Mac cannot sign with, and export failed later with an unrelated-looking error. Now:
    TF_SIGNING_CERT_ID must exist and be unexpired, or the step fails; without it, expired certificates are
    skipped, ones whose private key is in this Mac's keychain win, and among those the latest expiry wins."""
    from datetime import datetime, timezone

    status, payload = api("GET", "/v1/certificates?limit=200")
    if status != 200:
        fail(f"GET /v1/certificates failed ({status}): {describe_error(payload)}")
    candidates = [item for item in payload.get("data", [])
                  if item.get("attributes", {}).get("certificateType") == "DISTRIBUTION"]
    now = datetime.now(timezone.utc)

    def name(item: dict) -> str:
        return item.get("attributes", {}).get("displayName", "")

    def expired(item: dict) -> bool:
        expiry = _certificate_expiry(item)
        return expiry is not None and expiry <= now

    if preferred:
        for item in candidates:
            if item["id"] == preferred:
                if expired(item):
                    fail(f"TF_SIGNING_CERT_ID {preferred} ({name(item)}) expired "
                         f"{item['attributes'].get('expirationDate')}; set a current DISTRIBUTION certificate ID")
                return item["id"], name(item)
        listed = ", ".join(f"{item['id']} ({name(item)})" for item in candidates) or "none"
        fail(f"TF_SIGNING_CERT_ID {preferred} is not a DISTRIBUTION certificate in the account "
             f"(revoked or wrong ID); account has: {listed}")
    if not candidates:
        fail("no DISTRIBUTION certificate in the account — create one before building for TestFlight")
    live = [item for item in candidates if not expired(item)]
    if not live:
        fail("every DISTRIBUTION certificate in the account has expired — create a new one")
    local = _local_signing_sha1s()
    if local is not None:
        usable = [item for item in live if _certificate_sha1(item) in local]
        if usable:
            live = usable
        else:
            print("  WARNING: no DISTRIBUTION certificate of the account has its private key in this Mac's "
                  "keychain; export will fail to sign", file=sys.stderr)
    far_past = datetime.min.replace(tzinfo=timezone.utc)
    live.sort(key=lambda item: _certificate_expiry(item) or far_past, reverse=True)
    chosen = live[0]
    if len(live) > 1:
        others = ", ".join(f"{item['id']} ({name(item)})" for item in live[1:])
        print(f"  note: {len(live)} usable DISTRIBUTION certificates; chose the latest-expiring {chosen['id']}. "
              f"Set TF_SIGNING_CERT_ID to pin one (others: {others})", file=sys.stderr)
    return chosen["id"], name(chosen)


def profiles_for_bundle(bundle_resource: str, profile_type: str, certificate: str) -> dict | None:
    # `include` is required: without it the response omits the bundleId and
    # certificates relationships, and every profile looks unrelated.
    query = "limit=200&include=bundleId,certificates"
    status, payload = api("GET", f"/v1/profiles?{query}&filter[profileType]={profile_type}")
    if status != 200:
        status, payload = api("GET", f"/v1/profiles?{query}")
        if status != 200:
            fail(f"GET /v1/profiles failed ({status}): {describe_error(payload)}")
    for item in payload.get("data", []):
        attributes = item.get("attributes", {})
        if attributes.get("profileType") != profile_type:
            continue
        if attributes.get("profileState") != "ACTIVE":
            continue
        related = item.get("relationships", {})
        bundle_ref = related.get("bundleId", {}).get("data") or {}
        if bundle_ref.get("id") != bundle_resource:
            continue
        cert_refs = (related.get("certificates", {}).get("data") or [])
        if certificate and cert_refs and certificate not in [ref.get("id") for ref in cert_refs]:
            continue
        return item
    return None


def install_profile(content_b64: str, uuid: str) -> None:
    import base64

    raw = base64.b64decode(content_b64)
    for directory in PROFILE_DIRS:
        target_dir = os.path.expanduser(directory)
        os.makedirs(target_dir, exist_ok=True)
        target = os.path.join(target_dir, f"{uuid}.mobileprovision")
        with open(target, "wb") as handle:
            handle.write(raw)
        os.chmod(target, 0o644)


def cmd_signing(args: argparse.Namespace) -> int:
    if args.archive:
        identifiers = bundle_ids_from_archive(args.archive)
    elif args.project:
        identifiers = bundle_ids_from_project(args.project)
    else:
        fail("signing needs --project or --archive")
    if not identifiers:
        fail("no bundle identifiers found to sign")

    certificate, cert_name = distribution_certificate(os.environ.get("TF_SIGNING_CERT_ID", ""))
    print(f"  certificate: {certificate} ({cert_name})", file=sys.stderr)

    mapping: dict[str, str] = {}
    missing: list[str] = []
    for identifier in identifiers:
        bundle_resource = (ensure_bundle_resource(identifier) if args.ensure
                           else find_bundle_resource(identifier))
        if not bundle_resource:
            missing.append(f"{identifier} (App ID not registered)")
            continue
        profile = profiles_for_bundle(bundle_resource, args.profile_type, certificate)
        if not profile and args.ensure:
            name = f"{os.environ.get('TF_APP_NAME', 'App')} {identifier.split('.')[-1]} App Store"
            body = {"data": {"type": "profiles",
                             "attributes": {"name": name, "profileType": args.profile_type},
                             "relationships": {
                                 "bundleId": {"data": {"type": "bundleIds", "id": bundle_resource}},
                                 "certificates": {"data": [{"type": "certificates", "id": certificate}]}}}}
            status, payload = api("POST", "/v1/profiles", body)
            if status not in (200, 201):
                missing.append(f"{identifier} (profile create failed: {describe_error(payload)})")
                continue
            profile = payload["data"]
            print(f"  created profile {profile['attributes']['name']} for {identifier}", file=sys.stderr)
        if not profile:
            missing.append(f"{identifier} (no ACTIVE {args.profile_type} profile)")
            continue
        attributes = profile["attributes"]
        if args.ensure:
            install_profile(attributes["profileContent"], attributes["uuid"])
        mapping[identifier] = attributes["name"]
        print(f"  {identifier} -> {attributes['name']} [{attributes['uuid']}]", file=sys.stderr)

    payload_out = {"certificate_id": certificate, "certificate_name": cert_name,
                   "profile_type": args.profile_type, "profiles": mapping, "missing": missing}
    if args.out:
        with open(args.out, "w", encoding="utf-8") as handle:
            json.dump(payload_out, handle, indent=2)
    if missing:
        for item in missing:
            print(f"  MISSING {item}", file=sys.stderr)
        return EXIT_NOT_FOUND
    print(json.dumps(mapping, indent=2))
    return EXIT_OK


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    signing = subparsers.add_parser("signing")
    signing.add_argument("--project")
    signing.add_argument("--archive")
    signing.add_argument("--profile-type", default="IOS_APP_STORE")
    signing.add_argument("--ensure", action="store_true",
                         help="create missing App IDs and profiles, then install them")
    signing.add_argument("--out", help="write the bundle -> profile mapping here")
    signing.set_defaults(func=cmd_signing)

    subparsers.add_parser("apps").set_defaults(func=cmd_apps)

    resolve = subparsers.add_parser("resolve-app")
    resolve.add_argument("--bundle", required=True)
    resolve.set_defaults(func=cmd_resolve_app)

    create_app = subparsers.add_parser("create-app")
    create_app.add_argument("--name", required=True)
    create_app.add_argument("--sku", required=True)
    create_app.add_argument("--bundle", required=True)
    create_app.add_argument("--locale", default="en-US")
    create_app.set_defaults(func=cmd_create_app)

    create_group = subparsers.add_parser("create-group")
    create_group.add_argument("--app", required=True)
    create_group.add_argument("--name", required=True)
    create_group.set_defaults(func=cmd_create_group)

    builds = subparsers.add_parser("builds")
    builds.add_argument("--app", required=True)
    builds.add_argument("--version")
    builds.set_defaults(func=cmd_builds)

    wait = subparsers.add_parser("wait-valid")
    wait.add_argument("--app", required=True)
    wait.add_argument("--version", required=True)
    wait.add_argument("--timeout", type=int, default=1200)
    wait.add_argument("--interval", type=int, default=30)
    wait.set_defaults(func=cmd_wait_valid)

    group = subparsers.add_parser("group")
    group.add_argument("--group", required=True)
    group.set_defaults(func=cmd_group)

    group_builds = subparsers.add_parser("group-builds")
    group_builds.add_argument("--group", required=True)
    group_builds.add_argument("--limit", type=int, default=10)
    group_builds.set_defaults(func=cmd_group_builds)

    groups = subparsers.add_parser("groups")
    groups.add_argument("--app", required=True)
    groups.set_defaults(func=cmd_groups)

    assign = subparsers.add_parser("assign")
    assign.add_argument("--group", required=True)
    assign.add_argument("--build", required=True)
    assign.set_defaults(func=cmd_assign)

    args = parser.parse_args()
    for name in ("TF_ISSUER_ID", "TF_KEY_ID"):
        if not os.environ.get(name):
            fail(f"{name} is not set (source Scripts/testflight.env)")
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
