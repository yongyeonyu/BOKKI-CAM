#!/bin/zsh
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
destination="${DESTINATION:-}"
derived_data_path="${DERIVED_DATA_PATH:-${project_dir}/build/dd-device}"
run_performance="${SHOTGUIDE_RUN_PERFORMANCE:-0}"
# PHSAVE1025V: the Debug/Release contrast needs the same harness, lock and report layout.
configuration="${CONFIGURATION:-Debug}"
run_soak="${SHOTGUIDE_RUN_SOAK:-${SHOTGUIDE_RUN_20M_SOAK:-0}}"
run_worst_case="${SHOTGUIDE_RUN_WORST_CASE:-0}"
build_lock_dir="${TAPTION_BUILD_LOCK:-/tmp/.taption-build.lock}"
build_lock_acquired=0

release_build_lock() {
  if [[ "$build_lock_acquired" == "1" && -d "$build_lock_dir" ]]; then
    lock_owner="$(<"$build_lock_dir/owner.pid" 2>/dev/null || true)"
    if [[ "$lock_owner" == "$$" ]]; then
      # Sandboxed runners can create files in /tmp but are refused unlink/rmdir there
      # ("Operation not permitted"), so deletion is best effort. When it fails, leave a
      # sentinel owner that `kill -0` rejects so the next run can take the lock over
      # immediately instead of waiting for the staleness window.
      if ! { unlink "$build_lock_dir/owner.pid" 2>/dev/null && rmdir "$build_lock_dir" 2>/dev/null }; then
        print -r -- "-" > "$build_lock_dir/owner.pid" 2>/dev/null || true
      fi
    fi
  fi
  build_lock_acquired=0
}

# Take over a lock whose owner is gone by rewriting owner.pid in place. Avoids depending
# on unlink/rmdir, which a sandboxed runner may not be allowed to perform outside the
# workspace. Returns 0 only when this process verifiably owns the lock.
take_over_stale_lock() {
  print -r -- "$$" > "$build_lock_dir/owner.pid" 2>/dev/null || return 1
  [[ "$(<"$build_lock_dir/owner.pid" 2>/dev/null || true)" == "$$" ]]
}

acquire_build_lock() {
  local timeout="${TAPTION_BUILD_LOCK_TIMEOUT:-3600}"
  local waited=0
  local lock_owner
  local lock_age

  while ! mkdir "$build_lock_dir" 2>/dev/null; do
    lock_owner="$(<"$build_lock_dir/owner.pid" 2>/dev/null || true)"
    if [[ -n "$lock_owner" ]] && ! kill -0 "$lock_owner" 2>/dev/null; then
      unlink "$build_lock_dir/owner.pid" 2>/dev/null || true
      rmdir "$build_lock_dir" 2>/dev/null || true
      if take_over_stale_lock; then
        build_lock_acquired=1
        return 0
      fi
      sleep 5
      (( waited += 5 ))
      continue
    fi
    if [[ -z "$lock_owner" ]]; then
      lock_age=$(( $(date +%s) - $(stat -f %m "$build_lock_dir" 2>/dev/null || print 0) ))
      if (( lock_age > 120 )); then
        rmdir "$build_lock_dir" 2>/dev/null || true
        if take_over_stale_lock; then
          build_lock_acquired=1
          return 0
        fi
      fi
    fi
    if (( waited >= timeout )); then
      print -u2 "Timed out waiting for the Taption build lock after ${waited}s."
      return 1
    fi
    sleep 5
    (( waited += 5 ))
  done

  print -r -- "$$" > "$build_lock_dir/owner.pid"
  build_lock_acquired=1
}

wait_for_xcode_quiet_window() {
  local timeout="${SHOTGUIDE_XCODE_QUIET_TIMEOUT:-1800}"
  local waited=0
  while pgrep -x xcodebuild >/dev/null; do
    if (( waited >= timeout )); then
      print -u2 "Timed out waiting for active xcodebuild processes after ${waited}s."
      return 1
    fi
    sleep 5
    (( waited += 5 ))
  done
}

trap release_build_lock EXIT
trap 'release_build_lock; exit 130' INT
trap 'release_build_lock; exit 143' TERM

if [[ "$run_soak" != "1" && "$run_worst_case" != "1" && "$run_performance" != "1" ]]; then
  print -u2 'Set SHOTGUIDE_RUN_PERFORMANCE=1, SHOTGUIDE_RUN_SOAK=1 or SHOTGUIDE_RUN_WORST_CASE=1.'
  exit 2
fi
soak_duration="${SHOTGUIDE_SOAK_DURATION_SECONDS-600}"
if [[ "$run_soak" == "1" ]] \
  && { [[ "$soak_duration" != <-> ]] || (( soak_duration < 60 || soak_duration > 7200 )); }; then
  print -u2 'SHOTGUIDE_SOAK_DURATION_SECONDS must be an integer from 60 through 7200.'
  exit 2
fi
default_cooldown_seconds=0
if [[ "$run_soak" == "1" ]] && (( soak_duration >= 600 )); then
  default_cooldown_seconds=600
fi
soak_cooldown_seconds="${SHOTGUIDE_SOAK_COOLDOWN_SECONDS-$default_cooldown_seconds}"
if [[ "$run_soak" == "1" ]] \
  && { [[ "$soak_cooldown_seconds" != <-> ]] || (( soak_cooldown_seconds < 0 || soak_cooldown_seconds > 3600 )); }; then
  print -u2 'SHOTGUIDE_SOAK_COOLDOWN_SECONDS must be an integer from 0 through 3600.'
  exit 2
fi
soak_profiles_csv="${SHOTGUIDE_SOAK_PROFILES-${SHOTGUIDE_SOAK_PROFILE-fhd30,fhd60,4k30}}"
soak_profiles=(${(s:,:)soak_profiles_csv})
if [[ "$run_soak" == "1" ]]; then
  if [[ "$soak_profiles_csv" == ,* || "$soak_profiles_csv" == *, || "$soak_profiles_csv" == *,,* ]]; then
    print -u2 'SHOTGUIDE_SOAK_PROFILES must not contain empty profile entries.'
    exit 2
  fi
  if (( ${#soak_profiles[@]} == 0 )); then
    print -u2 'SHOTGUIDE_SOAK_PROFILES must contain at least one profile.'
    exit 2
  fi
  typeset -A seen_soak_profiles
  for soak_profile in "${soak_profiles[@]}"; do
    if [[ -z "$soak_profile" || "$soak_profile" != "fhd30" && "$soak_profile" != "fhd60" && "$soak_profile" != "4k30" ]]; then
      print -u2 'SHOTGUIDE_SOAK_PROFILES accepts only fhd30,fhd60,4k30.'
      exit 2
    fi
    if (( ${+seen_soak_profiles[$soak_profile]} )); then
      print -u2 "SHOTGUIDE_SOAK_PROFILES contains duplicate profile: $soak_profile."
      exit 2
    fi
    seen_soak_profiles[$soak_profile]=1
  done
fi
soak_result_bundle_dir="${SHOTGUIDE_SOAK_RESULT_BUNDLE_DIR-${derived_data_path}/soak-results}"
if [[ "$run_soak" == "1" && -z "$soak_result_bundle_dir" ]]; then
  print -u2 'SHOTGUIDE_SOAK_RESULT_BUNDLE_DIR must not be empty.'
  exit 2
fi
worst_case_iterations="${SHOTGUIDE_WORST_CASE_ITERATIONS:-100}"
if [[ "$run_worst_case" == "1" ]] \
  && { [[ "$worst_case_iterations" != <-> ]] || (( worst_case_iterations < 1 || worst_case_iterations > 500 )); }; then
  print -u2 'SHOTGUIDE_WORST_CASE_ITERATIONS must be an integer from 1 through 500.'
  exit 2
fi
worst_case_result_bundle="${SHOTGUIDE_WORST_CASE_RESULT_BUNDLE-${derived_data_path}/worst-case.xcresult}"
if [[ "$run_worst_case" == "1" && -z "$worst_case_result_bundle" ]]; then
  print -u2 'SHOTGUIDE_WORST_CASE_RESULT_BUNDLE must not be empty.'
  exit 2
fi
if [[ -z "$destination" ]]; then
  print -u2 'Set DESTINATION to an attached iPhone or iPad destination.'
  exit 2
fi
if [[ "$destination" == *"iOS Simulator"* || "$destination" == *"platform=iOS Simulator"* ]]; then
  print -u2 'The dual-camera soak requires a real iPhone/iPad; Simulator is not accepted.'
  exit 2
fi
if [[ "$run_performance" == "1" ]]; then
  if [[ "$run_soak" == "1" || "$run_worst_case" == "1" ]]; then
    print -u2 'Run performance separately from soak/worst-case to preserve measurement conditions.'
    exit 2
  fi
  performance_result="${SHOTGUIDE_PERFORMANCE_RESULT_BUNDLE:?Set a unique result bundle path}"
  if [[ "$destination" != platform=iOS,id=* ]]; then
    print -u2 'Performance runs require DESTINATION=platform=iOS,id=<physical-device-UDID>.'
    exit 2
  fi
  performance_device="${destination#*id=}"
  performance_device="${performance_device%%,*}"
  if [[ -e "$performance_result" ]]; then
    print -u2 "Refusing to overwrite: $performance_result"
    exit 2
  fi
fi
acquire_build_lock
wait_for_xcode_quiet_window

cd "$project_dir"
typeset -a performance_build_options
performance_build_options=()
if [[ "$run_performance" == "1" ]]; then
  performance_build_options=(-testPlan ShotGuideUITestsPerformance)
fi
xcodebuild \
  -project "BOKKI CAM.xcodeproj" \
  -scheme ShotGuideUITests \
  "${performance_build_options[@]}" \
  -destination "$destination" \
  -derivedDataPath "$derived_data_path" \
  -skipPackagePluginValidation -parallel-testing-enabled NO \
  -configuration "$configuration" \
  COMPILER_INDEX_STORE_ENABLE=NO OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' \
  SHOTGUIDE_SOAK_DURATION_SECONDS="$soak_duration" \
  SHOTGUIDE_SOAK_PROFILE="${soak_profiles[1]:-fhd30}" \
  SHOTGUIDE_WORST_CASE_ITERATIONS="$worst_case_iterations" \
  build-for-testing

if [[ "$run_soak" == "1" ]]; then
  mkdir -p "$soak_result_bundle_dir"
  for soak_profile in "${soak_profiles[@]}"; do
    if (( soak_cooldown_seconds > 0 )); then
      release_build_lock
      remaining_cooldown=$soak_cooldown_seconds
      print "Cooling the device before $soak_profile for ${soak_cooldown_seconds}s."
      while (( remaining_cooldown > 0 )); do
        cooldown_step=$(( remaining_cooldown < 30 ? remaining_cooldown : 30 ))
        sleep "$cooldown_step"
        remaining_cooldown=$(( remaining_cooldown - cooldown_step ))
        print "Device cooldown before $soak_profile: ${remaining_cooldown}s remaining."
      done
      acquire_build_lock
      wait_for_xcode_quiet_window
    fi
    if pgrep -x xcodebuild >/dev/null; then
      print 'Another xcodebuild became active; waiting for a quiet window before the next real-device profile.'
      wait_for_xcode_quiet_window
    fi
    profile_result_bundle="$soak_result_bundle_dir/$soak_profile.xcresult"
    if [[ -e "$profile_result_bundle" ]]; then
      print -u2 "Refusing to reuse existing result bundle: $profile_result_bundle"
      exit 2
    fi
    xcodebuild \
      -project "BOKKI CAM.xcodeproj" \
      -scheme ShotGuideUITests \
      -testPlan ShotGuideUITestsSoak \
      -destination "$destination" \
      -derivedDataPath "$derived_data_path" \
      -resultBundlePath "$profile_result_bundle" \
      SHOTGUIDE_SOAK_DURATION_SECONDS="$soak_duration" \
      SHOTGUIDE_SOAK_PROFILE="$soak_profile" \
      test-without-building

    if [[ ! -d "$profile_result_bundle" ]]; then
      print -u2 "Missing result bundle for profile $soak_profile: $profile_result_bundle"
      exit 2
    fi
    # Swift currently keeps diagnostics and media readback in the app container;
    # the per-profile xcresult is the only host artifact this runner can require.
    if ! xcrun xcresulttool get test-results summary --path "$profile_result_bundle" --format json \
      | rg -q '"result"[[:space:]]*:[[:space:]]*"Passed"'; then
      print -u2 "Result bundle did not report Passed for profile $soak_profile: $profile_result_bundle"
      exit 2
    fi
  done
fi

if [[ "$run_worst_case" == "1" ]]; then
  if pgrep -x xcodebuild >/dev/null; then
    print 'Another xcodebuild became active; waiting for a quiet window before the worst-case run.'
    wait_for_xcode_quiet_window
  fi
  if [[ -e "$worst_case_result_bundle" ]]; then
    print -u2 "Refusing to reuse existing worst-case result bundle: $worst_case_result_bundle"
    exit 2
  fi
  mkdir -p "${worst_case_result_bundle:h}"
  xcodebuild \
    -project "BOKKI CAM.xcodeproj" \
    -scheme ShotGuideUITests \
    -testPlan ShotGuideUITestsWorstCase \
    -destination "$destination" \
    -derivedDataPath "$derived_data_path" \
    -resultBundlePath "$worst_case_result_bundle" \
    SHOTGUIDE_WORST_CASE_ITERATIONS="$worst_case_iterations" \
    test-without-building

  if [[ ! -d "$worst_case_result_bundle" ]]; then
    print -u2 "Missing worst-case result bundle: $worst_case_result_bundle"
    exit 2
  fi
  if ! xcrun xcresulttool get test-results summary --path "$worst_case_result_bundle" --format json \
    | rg -q '"result"[[:space:]]*:[[:space:]]*"Passed"'; then
    print -u2 "Worst-case result bundle did not report Passed: $worst_case_result_bundle"
    exit 2
  fi
fi

if [[ "$run_performance" == "1" ]]; then
  mkdir -p "${performance_result:h}"
  git rev-parse HEAD > "${performance_result}.revision.txt"
  git status --short >> "${performance_result}.revision.txt"
  git diff -- ShotGuide ShotGuideTests ShotGuideUITests ShotGuideCameraKit Packages/CameraLUTKit "BOKKI CAM.xcodeproj" Scripts > "${performance_result}.patch"
  python3 - "${performance_result}.patch" <<'PYCODE'
import subprocess,sys
paths = subprocess.check_output(['git','ls-files','--others','--exclude-standard','-z','--',
    'ShotGuide','ShotGuideTests','ShotGuideUITests','ShotGuideCameraKit','Packages/CameraLUTKit','BOKKI CAM.xcodeproj','Scripts']).split(b'\0')
with open(sys.argv[1], 'ab') as output:
    for path in filter(None, paths):
        diff = subprocess.run(['git','diff','--no-index','--','/dev/null',path.decode()], stdout=output)
        if diff.returncode not in (0, 1):
            raise SystemExit(diff.returncode)
PYCODE
  print -r -- "scheme=ShotGuideUITests configuration=$configuration destination=$destination derivedData=$derived_data_path parallel=NO swiftFlags=-Xfrontend,-disable-sandbox" >> "${performance_result}.revision.txt"
  performance_status=0
  xcodebuild -project "BOKKI CAM.xcodeproj" -scheme ShotGuideUITests \
    -testPlan ShotGuideUITestsPerformance -destination "$destination" \
    -derivedDataPath "$derived_data_path" -resultBundlePath "$performance_result" \
    -configuration "$configuration" \
    -parallel-testing-enabled NO -maximum-concurrent-test-device-destinations 1 \
    test-without-building || performance_status=$?
  if [[ -d "$performance_result" ]]; then
    xcrun xcresulttool get test-results summary --path "$performance_result" --format json > "${performance_result}.summary.json"
    xcrun xcresulttool export attachments --path "$performance_result" --output-path "${performance_result}.attachments"
    python3 - "$performance_result" "$performance_device" <<'PYCODE'
import pathlib,re,subprocess,sys
result,device=sys.argv[1:]
run_ids=set()
for path in pathlib.Path(result+'.attachments').iterdir():
    if path.suffix.lower() in {'.txt','.json'}:
        run_ids.update(re.findall(r'run=([A-Fa-f0-9-]{36})(?:;|$)',path.read_text(errors='replace')))
root=pathlib.Path(result+'.reports');root.mkdir(exist_ok=True)
for run_id in sorted(run_ids):
    subprocess.run(['xcrun','devicectl','device','copy','from','--device',device,
        '--domain-type','appDataContainer','--domain-identifier','com.taption.shotguide',
        '--source','Documents/IP11OPT001/'+run_id,'--destination',str(root/run_id),'--timeout','60'],check=True)
if not run_ids:
    raise SystemExit('No performance attachments: device execution is not verified')
PYCODE
  fi
  if (( performance_status != 0 )); then
    exit "$performance_status"
  fi
  python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s["result"] == "Passed" and s["passedTests"] == 2 and s.get("skippedTests",0) == 0, s' "${performance_result}.summary.json"
fi
