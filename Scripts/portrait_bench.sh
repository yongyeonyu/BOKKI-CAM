#!/bin/bash
# PORBENCH1030: overnight portrait-preview benchmark on one physical iPhone.
#   Scripts/portrait_bench.sh <device-udid> <label> [minutes=10] [cooldown_minutes=12] [variants="v0 v1 v2 v3 v4"] [positions="front back"]
# Per (variant, position): launch the debug build with -ShotGuidePortraitBench, wait, copy
# Documents/PORBENCH back, terminate, cool down. Results: build/validation/PORBENCH1030-<label>/.
set -u
UDID="${1:?device udid}"; LABEL="${2:?label}"
MINUTES="${3:-10}"; COOL="${4:-12}"
VARIANTS="${5:-v0 v1 v2 v3 v4}"; POSITIONS="${6:-front back}"
BUNDLE="com.taption.shotguide"
APP="${APP:-/private/tmp/HZBLK92301-device-derived-b/Build/Products/Debug-iphoneos/ShotGuide.app}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# UI-S05: hold the phone lock for the whole bench, cooldowns included (see Scripts/device_lock.sh).
. "$ROOT/Scripts/device_lock.sh"
device_lock_acquire "$UDID" || exit 1
trap device_lock_release EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
OUT="$ROOT/build/validation/PORBENCH1030-$LABEL"; mkdir -p "$OUT"
LOG="$OUT/run.log"; TSV="$OUT/results.tsv"
say() { echo "$(date '+%F %T') $*" | tee -a "$LOG"; }

retry() { local n=0; until "$@"; do n=$((n+1)); [ $n -ge 3 ] && return 1; sleep 15; done; }
terminate() { xcrun devicectl device process terminate --device "$UDID" --bundle-id "$BUNDLE" >/dev/null 2>&1; }

say "start label=$LABEL udid=$UDID minutes=$MINUTES cooldown=$COOL variants=[$VARIANTS] positions=[$POSITIONS]"
terminate
if ! retry xcrun devicectl device install app --device "$UDID" "$APP" >>"$LOG" 2>&1; then say "INSTALL FAILED"; exit 1; fi
say "installed; initial cooldown 15 min"; sleep 900

# shuffle (deterministic per label) so no variant always starts on the coolest phone
ORDER="$(python3 -I - "$LABEL" $VARIANTS <<'PY'
import random,sys
random.seed(sys.argv[1]); v=sys.argv[2:]; random.shuffle(v); print(" ".join(v))
PY
)"
say "order: $ORDER"
[ -s "$TSV" ] || printf 'variant\tposition\tstatus\tseconds\tstart_thermal\tmean_fps\tmean_cpu\tmean_gpu_ms\tmean_e2e_ms\tfirst_fair_s\tfirst_serious_s\tinterruptions\tfolder\n' > "$TSV"

for position in $POSITIONS; do
  for variant in $ORDER; do
    run="$OUT/$variant-$position"; rm -rf "$run"; mkdir -p "$run"
    say "RUN $variant $position"
    ok=""
    for attempt in 1 2 3; do
      terminate; sleep 3
      if xcrun devicectl device process launch --terminate-existing --device "$UDID" "$BUNDLE" -- \
           -ShotGuideInitialMode portrait -camera.position "$position" -ShotGuideUITestNoPreferencePersistence \
           -ShotGuidePortraitBench "$variant" -ShotGuidePortraitBenchMinutes "$MINUTES" -ShotGuidePortraitPreviewDump >>"$LOG" 2>&1; then ok=1; break; fi
      say "launch failed (attempt $attempt)"; sleep 20
    done
    if [ -z "$ok" ]; then printf '%s\t%s\tLAUNCH_FAILED\n' "$variant" "$position" >> "$TSV"; continue; fi
    sleep $(( MINUTES * 60 + 45 ))
    got=""
    for attempt in 1 2 3; do
      rm -rf "$run/PORBENCH"
      xcrun devicectl device copy from --device "$UDID" --domain-type appDataContainer --domain-identifier "$BUNDLE" \
        --source "Documents/PORBENCH" --destination "$run" >>"$LOG" 2>&1
      summary="$(ls -t "$run"/PORBENCH/*/summary.json 2>/dev/null | head -1)"
      if [ -n "$summary" ] && python3 -I -c "import json,sys; sys.exit(0 if json.load(open(sys.argv[1])).get('complete') else 1)" "$summary" 2>/dev/null; then got=1; break; fi
      say "copy incomplete (attempt $attempt)"; sleep 30
    done
    xcrun devicectl device copy from --device "$UDID" --domain-type appDataContainer --domain-identifier "$BUNDLE" \
      --source "Library/Application Support/ShotGuide/Diagnostics/portrait-dump" --destination "$run/dump" >>"$LOG" 2>&1
    terminate
    if [ -z "$got" ]; then printf '%s\t%s\tNO_SUMMARY\n' "$variant" "$position" >> "$TSV"
    else
      python3 -I - "$summary" "$variant" "$position" >> "$TSV" <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); f=d.get('first_thermal_seconds',{})
print("\t".join(str(x) for x in [sys.argv[2],sys.argv[3],"OK",d.get('seconds'),d.get('start_thermal'),d.get('mean_fps'),d.get('mean_cpu_pct'),d.get('mean_gpu_ms'),d.get('mean_e2e_ms'),f.get('fair','-'),f.get('serious','-'),d.get('interruptions'),sys.argv[1].rsplit('/',1)[0].rsplit('/',1)[-1]]))
PY
    fi
    say "done $variant $position; cooling $COOL min"; sleep $(( COOL * 60 ))
  done
done
say "ALL DONE"; cat "$TSV" | tee -a "$LOG"
