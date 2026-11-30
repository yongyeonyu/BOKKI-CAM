#!/bin/bash
# DEVCTL1030: one in-app recording soak on a physical iPhone, driven only by devicectl.
#   Scripts/devicectl_soak.sh <udid> <label> <hd720|hd1080|uhd4K> <seconds> [mode=video] [cooldown=300]
# Results: build/validation/DEVSOAK1030-<label>/{run.log,summary.json,measurements.json}
set -u
UDID="$1"; LABEL="$2"; RES="$3"; SECONDS_REC="$4"; MODE="${5:-video}"; COOLDOWN="${6:-300}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# UI-S05: hold the phone lock for the whole soak, cooldown included (see Scripts/device_lock.sh).
. "$ROOT/Scripts/device_lock.sh"
device_lock_acquire "$UDID" || exit 1
trap device_lock_release EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
OUT="$ROOT/build/validation/DEVSOAK1030-$LABEL"; mkdir -p "$OUT"
BUNDLE=com.taption.shotguide
say() { echo "$(date '+%F %T') $*" | tee -a "$OUT/run.log"; }
say "cooldown ${COOLDOWN}s before $LABEL ($MODE $RES ${SECONDS_REC}s)"; sleep "$COOLDOWN"
rm -rf "$OUT/raw"; mkdir -p "$OUT/raw"
before=$(date +%s)
xcrun devicectl device process launch --terminate-existing --device "$UDID" "$BUNDLE" -- \
  -ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun \
  -ShotGuideUITestPerformanceSoak -ShotGuideUITestNoPreferencePersistence ${SOAK_EXTRA_ARGS:-} \
  -ShotGuideUITestRecordingMode "$MODE" -ShotGuideUITestRecordingCycles 1 \
  -ShotGuideUITestRecordingSeconds "$SECONDS_REC" -ShotGuideUITestRecordingResolution "$RES" \
  -ShotGuideUITestMinimumFreeBytes 6000000000 >>"$OUT/run.log" 2>&1 || { say "launch failed"; exit 1; }
sleep $((SECONDS_REC + 60))
for attempt in 1 2 3 4 5 6 7 8; do
  rm -rf "$OUT/raw"; mkdir -p "$OUT/raw"
  xcrun devicectl device copy from --device "$UDID" --domain-type appDataContainer --domain-identifier "$BUNDLE" \
    --source Documents/PERF1011A1 --destination "$OUT/raw" >>"$OUT/run.log" 2>&1
  # Device mtimes skew against the Mac clock, so pick the run with the latest app launch instead.
  f=$(python3 -I - "$OUT/raw" <<'PYF'
import json,sys,glob
best=None
for p in glob.glob(sys.argv[1]+'/**/measurements.json',recursive=True):
    try: u=float(json.load(open(p)).get('environment',{}).get('app_launch_uptime','0'))
    except Exception: continue
    if best is None or u>best[0]: best=(u,p)
print(best[1] if best else '')
PYF
)
  if [ -n "$f" ] && python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get('status')=='completed' or d.get('phase')=='completed' or d.get('failure') not in (None,'none') else 1)" "$f"; then break; fi
  say "not finished (attempt $attempt)"; sleep 45; f=""
done
[ -z "$f" ] && { say "NO_RESULT"; echo '{"result":"NO_RESULT"}' > "$OUT/summary.json"; exit 2; }
cp "$f" "$OUT/measurements.json"
python3 -I - "$f" "$LABEL" "$RES" "$SECONDS_REC" > "$OUT/summary.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
ms=d.get('measurements',[])
therm=[m.get('thermal') for m in ms if m.get('thermal') is not None]
print(json.dumps({"label":sys.argv[2],"resolution":sys.argv[3],"seconds":sys.argv[4],
  "status":d.get('status'),"phase":d.get('phase'),"failure":d.get('failure'),
  "completed_cycles":d.get('completed_cycles'),"planned_cycles":d.get('planned_cycles'),
  "max_thermal":max(therm) if therm else None,
  "saved_assets":len(d.get('photo_library_identifiers') or []),
  "device_free_bytes":d.get('device_free_bytes'),"performance":d.get('performance')},indent=1))
PY
say "done $LABEL"; cat "$OUT/summary.json" | tee -a "$OUT/run.log" >/dev/null
