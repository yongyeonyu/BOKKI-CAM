#!/bin/bash
# OVNT1029: overnight reliability run on one physical iPhone.
#   Scripts/overnight_reliability.sh <device-udid> <label> <stage-list-file>
# Stage kinds: `stage <name> <mode> <layout> <cycles> <interval> <take>` (MCSOAK1029Tests),
# `combo <name> <mode> <take>` (COMBO1029Tests), `suite <name> <only-testing-spec>`.
# Hardening (OVNT1029B): unique result bundles per run, a watchdog that kills xcodebuild once the
# test itself has finished but the session hangs collecting diagnostics, a bounded device log copy,
# a settle wait before every stage, and one retry when the runner failed to initialize.
set -u
DEVICE="$1"; LABEL="$2"; STAGES="$3"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# UI-S05: hold the phone lock for the whole night (see Scripts/device_lock.sh).
. "$ROOT/Scripts/device_lock.sh"
device_lock_acquire "$DEVICE" || exit 1
trap device_lock_release EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
OUT="$ROOT/build/validation/OVNT1029-$LABEL"
XCTESTRUN="${XCTESTRUN:-/private/tmp/HZBLK92301-device-derived/Build/Products/BOKKI CAM_BOKKI CAM_iphoneos27.1-arm64.xctestrun}"
mkdir -p "$OUT"
SUMMARY="$OUT/summary.txt"
RUN=$(date +%m%d-%H%M%S)
echo "overnight start $(date '+%F %T') device=$DEVICE run=$RUN" >> "$SUMMARY"

with_timeout() {   # seconds command...
  local seconds="$1"; shift
  "$@" & local pid=$!
  ( sleep "$seconds"; kill "$pid" 2>/dev/null ) & local watchdog=$!
  wait "$pid" 2>/dev/null; local code=$?
  kill "$watchdog" 2>/dev/null; wait "$watchdog" 2>/dev/null
  return $code
}

copy_log() {
  with_timeout 180 xcrun devicectl device copy from --device "$DEVICE" --domain-type appDataContainer \
    --domain-identifier com.taption.shotguide \
    --source "Library/Application Support/ShotGuide/Diagnostics/camera-latest.jsonl" \
    --destination "$OUT/$1-camera-latest.jsonl" >/dev/null 2>&1
}

settle() {
  # Never start while another session is driving this device; then give it a moment.
  while pgrep -f "test-without-building.*$DEVICE" >/dev/null; do sleep 15; done
  sleep 20
}

# Runs xcodebuild for one test; once the log shows the test case ended, allow 240 s for the
# session to exit, then kill it (the runner can hang collecting devicectl diagnostics).
run_xcodebuild() {   # log result-bundle only-testing-spec   (env already exported)
  local log="$1" bundle="$2" spec="$3"
  xcodebuild test-without-building -xctestrun "$XCTESTRUN" -destination "platform=iOS,id=$DEVICE" \
    -resultBundlePath "$bundle" "-only-testing:$spec" > "$log" 2>&1 & local pid=$!
  local ended=0
  while kill -0 "$pid" 2>/dev/null; do
    sleep 10
    if [ "$ended" = 0 ] && grep -qE "^Test Case .*(passed|failed)|TEST EXECUTE FAILED|encountered an error" "$log" 2>/dev/null; then
      ended=$(date +%s)
    fi
    if [ "$ended" != 0 ] && [ $(( $(date +%s) - ended )) -gt 240 ]; then
      echo "watchdog: killing hung xcodebuild $pid" >> "$log"; kill "$pid" 2>/dev/null; sleep 5; kill -9 "$pid" 2>/dev/null
    fi
  done
  wait "$pid" 2>/dev/null; return $?
}

run_stage() {   # name mode layout cycles interval take [back-res front-res]
  local name="$1" mode="$2" layout="$3" cycles="$4" interval="$5" take="$6" backres="${7:-}" frontres="${8:-}"
  local attempt=1 started code summary fails runner
  while :; do
    settle
    started=$(date '+%F %T')
    local log="$OUT/$name-$RUN-$attempt.log" bundle="$OUT/$name-$RUN-$attempt.xcresult"
    TEST_RUNNER_MC_MODE="$mode" TEST_RUNNER_MC_LAYOUT="$layout" TEST_RUNNER_MC_CYCLES="$cycles" \
    TEST_RUNNER_MC_INTERVAL_SECONDS="$interval" TEST_RUNNER_MC_TAKE_SECONDS="$take" \
    TEST_RUNNER_MC_BACK_RES="$backres" TEST_RUNNER_MC_FRONT_RES="$frontres" \
      run_xcodebuild "$log" "$bundle" "ShotGuideUITests/MCSOAK1029Tests/testMultiCamIntervalTakes"; code=$?
    summary=$(grep -oE "MCSOAK1029 summary: [0-9]+/[0-9]+ passed" "$log" | tail -1)
    fails=$(grep -cE "MCSOAK1029 cycle [0-9]+: FAIL" "$log")
    runner=$(grep -oE "encountered an error \([^)]*\)" "$log" | head -1)
    copy_log "$name-$RUN-$attempt"
    echo "$started → $(date '+%T') | $name (try $attempt) | mode=$mode layout=$layout${backres:+ back=$backres front=$frontres} | exit=$code | ${summary:-no summary} | fails=$fails ${runner:+| runner: $runner}" >> "$SUMMARY"
    if [ -z "$summary" ] && [ -n "$runner" ] && [ "$attempt" -lt 4 ]; then attempt=$((attempt+1)); continue; fi
    break
  done
}

run_combo() {   # name mode take
  local name="$1" mode="$2" take="$3"
  local attempt=1 started code summary fails runner
  while :; do
    settle
    started=$(date '+%F %T')
    local log="$OUT/$name-$RUN-$attempt.log" bundle="$OUT/$name-$RUN-$attempt.xcresult"
    TEST_RUNNER_CB_MODE="$mode" TEST_RUNNER_CB_TAKE_SECONDS="$take" \
      run_xcodebuild "$log" "$bundle" "ShotGuideUITests/COMBO1029Tests/testCombinationSweep"; code=$?
    summary=$(grep -oE "COMBO1029 summary: [0-9]+/[0-9]+ passed" "$log" | tail -1)
    fails=$(grep -cE "COMBO1029 [^:]*: FAIL" "$log")
    runner=$(grep -oE "encountered an error \([^)]*\)" "$log" | head -1)
    copy_log "$name-$RUN-$attempt"
    echo "$started → $(date '+%T') | $name (try $attempt) | combo mode=$mode | exit=$code | ${summary:-no summary} | fails=$fails ${runner:+| runner: $runner}" >> "$SUMMARY"
    if [ -z "$summary" ] && [ -n "$runner" ] && [ "$attempt" -lt 4 ]; then attempt=$((attempt+1)); continue; fi
    break
  done
}

run_suite() {   # name only-testing-spec
  local name="$1" spec="$2"
  settle
  local started; started=$(date '+%F %T')
  local log="$OUT/$name-$RUN.log" bundle="$OUT/$name-$RUN.xcresult"
  run_xcodebuild "$log" "$bundle" "$spec"; local code=$?
  local passed; passed=$(grep -cE "^Test Case .* passed" "$log")
  local failed; failed=$(grep -cE "^Test Case .* failed" "$log")
  copy_log "$name-$RUN"
  echo "$started → $(date '+%T') | $name | exit=$code | passed=$passed failed=$failed" >> "$SUMMARY"
}

while read -r kind a b c d e f g h; do
  [ -z "$kind" ] && continue
  case "$kind" in
    stage) run_stage "$a" "$b" "$c" "$d" "$e" "$f" "$g" "$h" ;;
    combo) run_combo "$a" "$b" "$c" ;;
    suite) run_suite "$a" "$b" ;;
  esac
done < "$STAGES"
echo "overnight end $(date '+%F %T') run=$RUN" >> "$SUMMARY"
