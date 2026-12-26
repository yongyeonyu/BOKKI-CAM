#!/usr/bin/env bash
#
# TestFlight 빌드업 자동화 (TFCFG1024A)
#
#   ./Scripts/testflight_release.sh --check      # 인증·앱 레코드·서명 자산만 점검
#   ./Scripts/testflight_release.sh              # 빌드번호 +1 → archive → export → upload → 검증
#   ./Scripts/testflight_release.sh --dry-run    # 실행할 명령만 출력
#
# 완료 판정은 업로드 성공이 아니라 **ASC processingState=VALID + 내부 그룹 빌드 목록 노출**까지다.
# 중간 단계(archive/export 성공)만으로 완료를 보고하지 않는다.
#
# 설정은 Scripts/testflight.env 한 곳에서 온다. 서명 키(.p8)는 저장소 밖에만 둔다.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

# ---------------------------------------------------------------- arguments
MODE="release"
DRY_RUN=0
REQUESTED_BUILD=""
KEEP_ARCHIVE=0
BUILD_ONLY=0

usage() {
    sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    cat <<'USAGE'

Options:
  --check        Preflight only. Verifies credentials, app record, key location, signing assets.
  --build-only   Run archive + export and stop before upload. Tolerates a missing app record.
  --dry-run      Print the commands without running them.
  --build N      Use build number N instead of current+1.
  --keep         Keep the .xcarchive after a successful upload.
  -h, --help     This text.
USAGE
}

while [ $# -gt 0 ]; do
    case "$1" in
        --check) MODE="check"; shift ;;
        --build-only) BUILD_ONLY=1; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        --build) REQUESTED_BUILD="${2:-}"; shift 2 ;;
        --keep) KEEP_ARCHIVE=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

# ------------------------------------------------------------------- config
ENV_FILE="$SCRIPT_DIR/testflight.env"
if [ ! -f "$ENV_FILE" ]; then
    echo "missing config: $ENV_FILE" >&2
    exit 2
fi
# UI-S07: an environment variable of the same name wins over testflight.env (docs/testflight-automation.md).
# Sourcing the file alone did the opposite, so the TF_* values set before the run are put back afterwards.
TF_ENV_OVERRIDES=""
for name in $(compgen -e | grep -E '^TF_[A-Za-z0-9_]*$' || true); do
    TF_ENV_OVERRIDES="$TF_ENV_OVERRIDES$(declare -p "$name")
"
done
# shellcheck disable=SC1090
set -a; . "$ENV_FILE"; set +a
eval "$TF_ENV_OVERRIDES"
unset TF_ENV_OVERRIDES

for required in TF_ISSUER_ID TF_KEY_ID TF_TEAM_ID TF_PROJECT TF_SCHEME TF_BUNDLE_ID \
                TF_BETA_GROUP_ID TF_VALID_TIMEOUT; do
    if [ -z "${!required:-}" ]; then
        echo "config value $required is empty in $ENV_FILE" >&2
        exit 2
    fi
done

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
RUN_DIR="$REPO_ROOT/build/testflight/$STAMP"
LOG="$RUN_DIR/run.log"
mkdir -p "$RUN_DIR"

if [ "$DRY_RUN" -eq 0 ]; then
    exec > >(tee -a "$LOG") 2>&1
fi

echo "== TestFlight build-up =========================================="
echo "mode      : $MODE"
echo "repo      : $REPO_ROOT"
echo "project   : $TF_PROJECT / $TF_SCHEME"
echo "bundle    : $TF_BUNDLE_ID"
echo "issuer    : $TF_ISSUER_ID"
echo "key id    : $TF_KEY_ID"
echo "team      : $TF_TEAM_ID"
echo "artifacts : $RUN_DIR"
echo "================================================================"

PREFLIGHT_FAILED=0
PASS_COUNT=0

pass() { printf '  [PASS] %s\n' "$1"; PASS_COUNT=$((PASS_COUNT + 1)); }
failc() { printf '  [FAIL] %s\n' "$1"; PREFLIGHT_FAILED=1; }
note() { printf '         %s\n' "$1"; }

run() {
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  $ %s\n' "$*"
        return 0
    fi
    printf '  $ %s\n' "$*"
    "$@"
}

# --------------------------------------------------------------- preflight
echo
echo "-- preflight ---------------------------------------------------"

# 1. tools
missing_tools=""
for tool in xcodebuild xcrun python3 openssl plutil; do
    command -v "$tool" >/dev/null 2>&1 || missing_tools="$missing_tools $tool"
done
if [ -z "$missing_tools" ]; then
    pass "required tools present (xcodebuild, xcrun, python3, openssl, plutil)"
else
    failc "missing tools:$missing_tools"
fi

# 2. project + scheme
if [ -d "$REPO_ROOT/$TF_PROJECT" ]; then
    pass "project found: $TF_PROJECT"
else
    failc "project not found: $TF_PROJECT"
fi
SCHEME_FILE="$REPO_ROOT/$TF_PROJECT/xcshareddata/xcschemes/$TF_SCHEME.xcscheme"
if [ -f "$SCHEME_FILE" ]; then
    pass "shared scheme found: $TF_SCHEME"
else
    failc "shared scheme not found: $SCHEME_FILE"
fi

# 3. signing key — must exist, must NOT live inside the repository
KEY_PATH=""
for candidate in "${TF_KEY_DIR:-}" "$HOME/private_keys" \
                 "$HOME/.appstoreconnect/private_keys"; do
    [ -n "$candidate" ] || continue
    if [ -f "$candidate/AuthKey_${TF_KEY_ID}.p8" ]; then
        KEY_PATH="$candidate/AuthKey_${TF_KEY_ID}.p8"
        break
    fi
done
if [ -n "$KEY_PATH" ]; then
    pass "API key found: $KEY_PATH"
    key_real="$(cd "$(dirname "$KEY_PATH")" && pwd)/$(basename "$KEY_PATH")"
    case "$key_real" in
        "$REPO_ROOT"/*) failc "API key is INSIDE the repository — move it out ($key_real)" ;;
        *) pass "API key is outside the repository" ;;
    esac
    key_mode="$(stat -f '%Lp' "$KEY_PATH" 2>/dev/null || echo '?')"
    if [ "$key_mode" = "600" ]; then
        pass "API key permissions are 600"
    else
        note "warning: API key permissions are $key_mode (expected 600)"
    fi
else
    failc "AuthKey_${TF_KEY_ID}.p8 not found in ~/private_keys, ~/.appstoreconnect/private_keys (or TF_KEY_DIR)"
fi

# 4. credentials actually work (this is the Issuer ID check)
APPS_JSON="$RUN_DIR/apps.json"
if [ "$DRY_RUN" -eq 1 ]; then
    note "dry-run: skipping credential call"
elif xcrun altool --list-apps --apiKey "$TF_KEY_ID" --apiIssuer "$TF_ISSUER_ID" \
        --output-format json >"$APPS_JSON" 2>"$RUN_DIR/altool-list-apps.err"; then
    pass "Issuer ID + Key ID accepted by App Store Connect ($(grep -c '"bundleId"' "$APPS_JSON" 2>/dev/null || echo '?') app records)"
else
    failc "App Store Connect rejected the credentials — see $RUN_DIR/altool-list-apps.err"
    note "$(head -3 "$RUN_DIR/altool-list-apps.err" 2>/dev/null | tr '\n' ' ')"
fi

# 5. app record for this bundle id — an upload cannot land without one
APP_ID="${TF_APP_ID:-}"
if [ "$DRY_RUN" -eq 1 ]; then
    note "dry-run: skipping app record lookup"
elif [ -z "$APP_ID" ]; then
    if APP_ID="$(python3 "$SCRIPT_DIR/testflight/asc.py" resolve-app --bundle "$TF_BUNDLE_ID" 2>"$RUN_DIR/resolve-app.err")"; then
        pass "app record for $TF_BUNDLE_ID is $APP_ID"
    else
        APP_ID=""
        if [ "$BUILD_ONLY" -eq 1 ]; then
            note "no app record for $TF_BUNDLE_ID (tolerated: --build-only does not upload)"
        else
            failc "no App Store Connect app record for $TF_BUNDLE_ID"
            note "The App ID exists in the developer portal, but an ASC app record is separate."
            note "Create it once in App Store Connect ▸ Apps ▸ + ▸ New App (bundle id $TF_BUNDLE_ID),"
            note "or point TF_APP_ID at an existing record in Scripts/testflight.env."
        fi
    fi
else
    pass "app record from config: $APP_ID"
fi

# 5b. signing assets
#
# `-exportArchive` cannot authenticate with the API key: it wants an Apple ID
# signed into Xcode and fails with "No Accounts" otherwise. So signing is
# resolved explicitly here — App Store profiles are ordinary portal resources
# the API key can create, which makes the export step independent of Xcode's
# account list. A missing profile is therefore a note, not a failure; only a
# missing distribution certificate is fatal.
SIGNING_STATUS=0
if [ "$DRY_RUN" -eq 1 ]; then
    note "dry-run: skipping signing asset check"
else
    python3 "$SCRIPT_DIR/testflight/asc.py" signing \
        --project "$REPO_ROOT/$TF_PROJECT/project.pbxproj" \
        --out "$RUN_DIR/signing-status.json" \
        >"$RUN_DIR/signing-report.json" 2>"$RUN_DIR/signing.err" || SIGNING_STATUS=$?
    if [ "$SIGNING_STATUS" -eq 0 ]; then
        pass "App Store profiles present for every bundle in the project"
    elif [ "$SIGNING_STATUS" -eq 3 ]; then
        pass "DISTRIBUTION certificate available; missing profiles are created during export"
        sed -n 's/^  MISSING /         pending: /p' "$RUN_DIR/signing.err"
    else
        failc "signing assets unavailable — see $RUN_DIR/signing.err"
        note "$(head -2 "$RUN_DIR/signing.err" 2>/dev/null | tr '\n' ' ')"
    fi
fi

# 6. beta group (TFINT82901 requires every finished build to land here)
if [ "$DRY_RUN" -eq 1 ]; then
    note "dry-run: skipping beta group lookup"
elif python3 "$SCRIPT_DIR/testflight/asc.py" group --group "$TF_BETA_GROUP_ID" \
        >"$RUN_DIR/beta-group.txt" 2>"$RUN_DIR/beta-group.err"; then
    group_name="$(sed -n 's/^name=//p' "$RUN_DIR/beta-group.txt")"
    group_app="$(sed -n 's/^app_id=//p' "$RUN_DIR/beta-group.txt")"
    pass "beta group reachable: $group_name"
    # A beta group belongs to one app. After a bundle id change the old group
    # cannot carry builds for the new record.
    if [ -n "$APP_ID" ] && [ -n "$group_app" ] && [ "$group_app" != "$APP_ID" ]; then
        failc "beta group $TF_BETA_GROUP_ID belongs to app $group_app, not $APP_ID"
        note "Create an internal group on the $TF_BUNDLE_ID record and update TF_BETA_GROUP_ID."
    elif [ -n "$group_app" ] && [ "$group_app" != "$APP_ID" ]; then
        note "warning: group belongs to app $group_app; it must be recreated on the $TF_BUNDLE_ID record"
    fi
else
    failc "beta group $TF_BETA_GROUP_ID not reachable — see $RUN_DIR/beta-group.err"
fi

# 7. build number
PBXPROJ="$REPO_ROOT/$TF_PROJECT/project.pbxproj"
python3 "$SCRIPT_DIR/testflight/check_byoa.py" "$PBXPROJ" || failc "BYOA Release configuration"
CURRENT_BUILD="$(grep -o 'CURRENT_PROJECT_VERSION = [0-9]*' "$PBXPROJ" | head -1 | grep -o '[0-9]*$' || true)"
BUILD_COUNT="$(grep -c "CURRENT_PROJECT_VERSION = $CURRENT_BUILD" "$PBXPROJ" || true)"
if [ -n "$CURRENT_BUILD" ] && [ "$BUILD_COUNT" -gt 0 ]; then
    pass "current build number $CURRENT_BUILD (in $BUILD_COUNT configurations)"
else
    failc "could not read CURRENT_PROJECT_VERSION from $TF_PROJECT/project.pbxproj"
    CURRENT_BUILD=""
fi
MARKETING_VERSION="$(grep -o 'MARKETING_VERSION = [0-9.]*' "$PBXPROJ" | head -1 | grep -o '[0-9.]*$' || true)"
[ -n "$MARKETING_VERSION" ] && note "marketing version $MARKETING_VERSION"

# 8. no competing build on the shared DerivedData
if pgrep -fl "xcodebuild.*HZBLK92301" >/dev/null 2>&1; then
    failc "another xcodebuild is already using the shared DerivedData"
    note "$(pgrep -fl 'xcodebuild.*HZBLK92301' | head -2 | tr '\n' ' ')"
else
    pass "no competing xcodebuild on the shared DerivedData"
fi

# 9. working tree state (informational)
if git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    dirty="$(git -C "$REPO_ROOT" status --porcelain | wc -l | tr -d ' ')"
    if [ "$dirty" -eq 0 ]; then
        pass "git working tree is clean"
    else
        note "note: $dirty uncommitted path(s); the uploaded build will not match any commit"
        git -C "$REPO_ROOT" rev-parse --short HEAD | sed 's/^/         HEAD /'
    fi
fi

# 10. error reports (POSTHOG1116 / PAIDQA1120). The PostHog project token lives only in the gitignored
#     Config/PostHog.local.xcconfig, so a clean release worktree has none and the build would ship with
#     error reporting off, silently. Take it from the main checkout (or TF_POSTHOG_XCCONFIG) and fail without one.
POSTHOG_LOCAL="$REPO_ROOT/Config/PostHog.local.xcconfig"
posthog_has_token() { grep -Eq '^[[:space:]]*POSTHOG_API_KEY[[:space:]]*=[[:space:]]*phc_[A-Za-z0-9]+' "$1" 2>/dev/null; }
if posthog_has_token "$POSTHOG_LOCAL"; then
    pass "PostHog project token present (error reports on)"
else
    main_root="$(git -C "$REPO_ROOT" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')"
    posthog_source="${TF_POSTHOG_XCCONFIG:-$main_root/Config/PostHog.local.xcconfig}"
    if [ "$posthog_source" != "$POSTHOG_LOCAL" ] && posthog_has_token "$posthog_source"; then
        if [ "$MODE" = "check" ] || [ "$DRY_RUN" -eq 1 ]; then
            pass "PostHog project token found in the main checkout (copied into this worktree at build time)"
        else
            cp "$posthog_source" "$POSTHOG_LOCAL"
            pass "PostHog project token copied from the main checkout (gitignored file)"
        fi
    elif [ "${TF_ALLOW_NO_ERROR_REPORTS:-0}" = "1" ]; then
        note "note: no PostHog project token; this build sends no error reports (TF_ALLOW_NO_ERROR_REPORTS=1)"
    else
        failc "no PostHog project token: the build would ship with error reports off"
        note "put POSTHOG_API_KEY = phc_... in Config/PostHog.local.xcconfig (gitignored),"
        note "or set TF_POSTHOG_XCCONFIG to that file, or TF_ALLOW_NO_ERROR_REPORTS=1 to ship without."
    fi
fi

echo
if [ "$PREFLIGHT_FAILED" -ne 0 ]; then
    echo "PREFLIGHT FAILED — nothing was built or uploaded."
    echo "artifacts: $RUN_DIR"
    if [ "$MODE" = "check" ]; then
        exit 1
    fi
    exit 1
fi
echo "PREFLIGHT PASSED ($PASS_COUNT checks)"
echo

if [ "$MODE" = "check" ]; then
    echo "check complete. No build was produced."
    exit 0
fi

# ------------------------------------------------------------ build number
if [ -n "$REQUESTED_BUILD" ]; then
    NEXT_BUILD="$REQUESTED_BUILD"
else
    NEXT_BUILD=$((CURRENT_BUILD + 1))
fi
if [ "$NEXT_BUILD" -le "$CURRENT_BUILD" ]; then
    echo "refusing: build $NEXT_BUILD is not greater than the current $CURRENT_BUILD" >&2
    echo "TestFlight rejects duplicate build numbers." >&2
    exit 2
fi

echo "-- build number: $CURRENT_BUILD -> $NEXT_BUILD -----------------"
if [ "$DRY_RUN" -eq 1 ]; then
    printf '  $ python3 - %s %s %s <<< "replace CURRENT_PROJECT_VERSION"\n' \
        "$TF_PROJECT/project.pbxproj" "$CURRENT_BUILD" "$NEXT_BUILD"
else
    # Not `sed -i`: the sed on PATH in this environment is toybox, whose -i does
    # not take an extension argument, so `-i ""` swallows the script. python3 is
    # already a hard dependency of this pipeline.
    python3 - "$PBXPROJ" "$CURRENT_BUILD" "$NEXT_BUILD" <<'PY'
import re
import sys

path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path, encoding="utf-8").read()
pattern = re.compile(r"CURRENT_PROJECT_VERSION = " + re.escape(old) + r"(?![0-9])")
text, count = pattern.subn("CURRENT_PROJECT_VERSION = " + new, text)
if count == 0:
    sys.exit(f"no CURRENT_PROJECT_VERSION = {old} found in {path}")
open(path, "w", encoding="utf-8").write(text)
print(f"  replaced {count} occurrence(s)")
PY
    new_count="$(grep -c "CURRENT_PROJECT_VERSION = $NEXT_BUILD" "$PBXPROJ")"
    old_count="$(grep -c "CURRENT_PROJECT_VERSION = $CURRENT_BUILD" "$PBXPROJ" || true)"
    echo "  configurations now at $NEXT_BUILD: $new_count (was $BUILD_COUNT), stale $CURRENT_BUILD: $old_count"
    if [ "$new_count" -ne "$BUILD_COUNT" ] || [ "$old_count" -ne 0 ]; then
        echo "build number replacement did not apply evenly — stopping" >&2
        exit 1
    fi
fi
echo

# ----------------------------------------------------------------- archive
ARCHIVE_PATH="$RUN_DIR/$TF_SCHEME-$NEXT_BUILD.xcarchive"
# Build scratch lives on the external work disk when it is mounted (engineering-rules §6).
if [ -d /Volumes/BOKKICamWork ]; then DEFAULT_DERIVED=/Volumes/BOKKICamWork/tf-derived; else DEFAULT_DERIVED=/private/tmp/HZBLK92301-device-derived; fi
DERIVED_DATA="${TF_DERIVED_DATA:-$DEFAULT_DERIVED}"

echo "-- archive -----------------------------------------------------"
run xcodebuild archive \
    -project "$TF_PROJECT" \
    -scheme "$TF_SCHEME" \
    -configuration Release \
    -jobs 1 \
    -destination 'generic/platform=iOS' \
    -archivePath "$ARCHIVE_PATH" \
    -derivedDataPath "$DERIVED_DATA" \
    -allowProvisioningUpdates \
    OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'

if [ "$DRY_RUN" -eq 0 ]; then
    if [ ! -d "$ARCHIVE_PATH" ]; then
        echo "archive missing after xcodebuild — stopping" >&2
        exit 1
    fi
    archived_bundle="$(plutil -extract ApplicationProperties.CFBundleIdentifier raw "$ARCHIVE_PATH/Info.plist" 2>/dev/null || echo '?')"
    archived_version="$(plutil -extract ApplicationProperties.CFBundleShortVersionString raw "$ARCHIVE_PATH/Info.plist" 2>/dev/null || echo '?')"
    python3 "$SCRIPT_DIR/testflight/check_byoa.py" "$ARCHIVE_PATH"
    archived_build="$(plutil -extract ApplicationProperties.CFBundleVersion raw "$ARCHIVE_PATH/Info.plist" 2>/dev/null || echo '?')"
    echo "  archive bundle=$archived_bundle version=$archived_version build=$archived_build"
    if [ "$archived_bundle" != "$TF_BUNDLE_ID" ]; then
        echo "archive bundle id does not match TF_BUNDLE_ID ($TF_BUNDLE_ID) — stopping" >&2
        exit 1
    fi
    if [ "${TF_ALLOW_NO_ERROR_REPORTS:-0}" != "1" ]; then
        archived_app="$(find "$ARCHIVE_PATH/Products/Applications" -maxdepth 1 -name '*.app' | head -1)"
        archived_token="$(plutil -extract POSTHOG_API_KEY raw "$archived_app/Info.plist" 2>/dev/null || true)"
        case "$archived_token" in
            phc_*) echo "  archive carries a PostHog project token (error reports on)" ;;
            *) echo "archive has no PostHog project token — stopping (PAIDQA1120)" >&2; exit 1 ;;
        esac
    fi
    if [ "$archived_build" != "$NEXT_BUILD" ]; then
        echo "archive build number $archived_build != $NEXT_BUILD — stopping" >&2
        exit 1
    fi
fi
echo

# ------------------------------------------------------------------ export
EXPORT_DIR="$RUN_DIR/export"
EXPORT_PLIST="$RUN_DIR/ExportOptions.plist"
PROFILES_JSON="$RUN_DIR/profiles.json"

echo "-- signing: resolve App Store profiles -------------------------"
echo "  (export re-signs with explicit profiles, so no Xcode account is needed)"
if [ "$DRY_RUN" -eq 1 ]; then
    printf '  $ python3 Scripts/testflight/asc.py signing --archive %s --ensure --out %s\n' \
        "$ARCHIVE_PATH" "$PROFILES_JSON"
else
    if ! python3 "$SCRIPT_DIR/testflight/asc.py" signing --archive "$ARCHIVE_PATH" --ensure \
            --out "$PROFILES_JSON" >"$RUN_DIR/profiles-map.json" 2>"$RUN_DIR/signing-ensure.log"; then
        echo "could not resolve App Store profiles for the archive — stopping" >&2
        cat "$RUN_DIR/signing-ensure.log" >&2
        exit 1
    fi
    sed 's/^/  /' "$RUN_DIR/signing-ensure.log"
fi

python3 - "$PROFILES_JSON" "$EXPORT_PLIST" "$TF_TEAM_ID" <<'PY'
import json
import sys

profiles_path, out_path, team_id = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    payload = json.load(open(profiles_path, encoding="utf-8"))
except FileNotFoundError:
    payload = {"profiles": {"com.taption.shotguide": "PLACEHOLDER"}}
profiles = payload.get("profiles", {})
entries = "\n".join(
    f"\t\t<key>{bundle}</key>\n\t\t<string>{name}</string>" for bundle, name in sorted(profiles.items())
)
plist = f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>method</key>
\t<string>app-store-connect</string>
\t<key>destination</key>
\t<string>export</string>
\t<key>teamID</key>
\t<string>{team_id}</string>
\t<key>signingStyle</key>
\t<string>manual</string>
\t<key>signingCertificate</key>
\t<string>Apple Distribution</string>
\t<key>uploadSymbols</key>
\t<true/>
\t<key>manageAppVersionAndBuildNumber</key>
\t<false/>
\t<key>provisioningProfiles</key>
\t<dict>
{entries}
\t</dict>
</dict>
</plist>
"""
open(out_path, "w", encoding="utf-8").write(plist)
print(f"  ExportOptions: {len(profiles)} profile mapping(s), signingStyle=manual")
PY

echo "-- export ------------------------------------------------------"
echo "  destination=export (not upload: -exportArchive's upload path needs an Xcode XPC service that is not running headless)"
run xcodebuild -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$EXPORT_PLIST"

IPA_PATH=""
if [ "$DRY_RUN" -eq 0 ]; then
    IPA_PATH="$(find "$EXPORT_DIR" -maxdepth 1 -name '*.ipa' -print -quit)"
    if [ -z "$IPA_PATH" ]; then
        echo "no .ipa produced — stopping" >&2
        exit 1
    fi
    python3 "$SCRIPT_DIR/testflight/check_byoa.py" "$IPA_PATH"
    echo "  ipa: $IPA_PATH ($(du -h "$IPA_PATH" | cut -f1))"
fi
echo

if [ "$BUILD_ONLY" -eq 1 ]; then
    echo "== build-only complete: archive + export verified, nothing uploaded =="
    echo "ipa: ${IPA_PATH:-<none>}"
    echo "artifacts: $RUN_DIR"
    exit 0
fi

# ------------------------------------------------------------------ upload
echo "-- upload ------------------------------------------------------"
run xcrun altool --upload-app --verbose \
    -f "${IPA_PATH:-$EXPORT_DIR/$TF_SCHEME.ipa}" \
    -t ios \
    --apiKey "$TF_KEY_ID" \
    --apiIssuer "$TF_ISSUER_ID" \
    2>&1 | tee "$RUN_DIR/upload.log" || true

if [ "$DRY_RUN" -eq 1 ]; then
    echo
    echo "dry-run complete. Nothing was built or uploaded."
    exit 0
fi

if ! grep -q "UPLOAD SUCCEEDED" "$RUN_DIR/upload.log"; then
    echo "upload did not report UPLOAD SUCCEEDED — see $RUN_DIR/upload.log" >&2
    exit 1
fi
# `-m1`, not `| head -1`: with `set -o pipefail`, head exits after one line,
# grep dies of SIGPIPE and the pipeline status kills the script. That is exactly
# how the first real upload lost its post-upload verification steps.
#
# Anchor on the label. A bare UUID regex matches line 1 of the log, which is the
# altool command itself and carries `--apiIssuer <uuid>`; that is the API issuer
# ID, not the delivery identifier. Builds 101-104 were recorded wrong that way.
DELIVERY_UUID="$(grep -m1 -oE 'Delivery UUID: *[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}' "$RUN_DIR/upload.log" || true)"
DELIVERY_UUID="${DELIVERY_UUID##*: }"
echo "  UPLOAD SUCCEEDED delivery=${DELIVERY_UUID:-unknown}"
echo

# ---------------------------------------------------------------- verify
echo "-- verify: wait for processingState=VALID ----------------------"
BUILD_ID="$(python3 "$SCRIPT_DIR/testflight/asc.py" wait-valid \
    --app "$APP_ID" --version "$NEXT_BUILD" --timeout "$TF_VALID_TIMEOUT" 2>&1 | tee "$RUN_DIR/wait-valid.log" | tail -1)" || true
# UI-S07: `|| true` - under set -e + pipefail a failed wait-valid used to end the script here, before the message
# below; the ID check is what decides.
if [ -z "$BUILD_ID" ] || ! printf '%s' "$BUILD_ID" | grep -qE '^[0-9a-f-]{36}$'; then
    echo "build $NEXT_BUILD never reached VALID — see $RUN_DIR/wait-valid.log" >&2
    exit 1
fi
echo "  ASC build id: $BUILD_ID"
echo

echo "-- verify: internal beta group --------------------------------"
ASSIGN_RESULT="$(python3 "$SCRIPT_DIR/testflight/asc.py" assign \
    --group "$TF_BETA_GROUP_ID" --build "$BUILD_ID" 2>&1 | tail -1)" || true
# UI-S07: an assign error no longer ends the script before the readback; the group build list below decides.
echo "  assign: $ASSIGN_RESULT"

python3 "$SCRIPT_DIR/testflight/asc.py" group-builds --group "$TF_BETA_GROUP_ID" --limit 10 \
    >"$RUN_DIR/group-builds.txt" 2>&1 || true
cat "$RUN_DIR/group-builds.txt" | sed 's/^/  /'

if ! awk -v v="$NEXT_BUILD" '$1 == v { found = 1 } END { exit !found }' "$RUN_DIR/group-builds.txt"; then
    echo "build $NEXT_BUILD is NOT in the internal group build list — not reporting success" >&2
    exit 1
fi
echo "  build $NEXT_BUILD is present in $TF_BETA_GROUP_NAME"
echo

# ------------------------------------------------------------- receipt
# UI-S07: written with json.dumps, so a quote or backslash in a value (the assign message is free text) cannot
# break the receipt.
GIT_HEAD="$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
GIT_DIRTY="$(git -C "$REPO_ROOT" status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
python3 -I - "$RUN_DIR/verification.json" \
    "$STAMP" "$TF_BUNDLE_ID" "${MARKETING_VERSION:-unknown}" "$CURRENT_BUILD" "$NEXT_BUILD" "$APP_ID" \
    "$BUILD_ID" "${DELIVERY_UUID:-unknown}" "${IPA_PATH:-}" "$ARCHIVE_PATH" "$TF_BETA_GROUP_ID" \
    "$TF_BETA_GROUP_NAME" "$ASSIGN_RESULT" "$GIT_HEAD" "$GIT_DIRTY" <<'RECEIPT'
import json, sys
(out, stamp, bundle, marketing, previous, build, app_id, asc_build, delivery, ipa, archive, group_id, group_name,
 assign, head, dirty) = sys.argv[1:]
receipt = {
    "request": "TFCFG1024A",
    "timestamp_utc": stamp,
    "bundle_id": bundle,
    "marketing_version": marketing,
    "previous_build": int(previous),
    "build": int(build),
    "app_store_connect_app_id": app_id,
    "asc_build_id": asc_build,
    "delivery_uuid": delivery,
    "ipa": ipa,
    "archive": archive,
    "beta_group_id": group_id,
    "beta_group_name": group_name,
    "group_assign": assign,
    "processing_state": "VALID",
    "group_readback": "present",
    "git_head": head,
    "git_dirty_paths": int(dirty or 0),
}
with open(out, "w", encoding="utf-8") as handle:
    json.dump(receipt, handle, indent=2, ensure_ascii=False)
    handle.write("\n")
RECEIPT

if [ "$KEEP_ARCHIVE" -eq 0 ]; then
    rm -rf "$ARCHIVE_PATH"
    echo "archive removed (pass --keep to retain it)"
fi

echo
echo "== DONE: $TF_BUNDLE_ID $MARKETING_VERSION($NEXT_BUILD) is VALID and in $TF_BETA_GROUP_NAME =="
echo "receipt: $RUN_DIR/verification.json"
