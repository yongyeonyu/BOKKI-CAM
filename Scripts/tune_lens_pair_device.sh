#!/bin/zsh
# DISTTABLE1112 (tuning): one run = one Multi Photo shot on the phone, pulled to the Mac and measured.
#
#   Scripts/tune_lens_pair_device.sh [UDID] [shots]
#
# Before running: the phone unlocked, on a stand or held still, pointing at something FAR (several
# metres or more) with plenty of detail: a street, buildings, a bookshelf across the room.
# Not a blank wall, not the sky, nothing close in the frame.
# Default phone is the iPhone 11 Pro. Each shot takes about 40 seconds. Nothing is changed in the app
# or the table: the script only prints the values and writes them under BOKKI_TUNE_OUT.
set -u
DEVICE=${1:-00008030-001628201AD2802E}
SHOTS=${2:-3}
BUNDLE=com.taption.shotguide
ROOT=${0:A:h:h}
OUT=${BOKKI_TUNE_OUT:-/private/tmp/bokki-lens-tune/$(date +%m%d-%H%M%S)}
LOCK=/tmp/bokki-device-$DEVICE.lock
TOOL=/private/tmp/bokki-lens-tune/tune_lens_pair

mkdir -p "$OUT" "${TOOL:h}" || exit 1
# Top-level code has to be in a file called main.swift.
cp "$ROOT/Scripts/tune_lens_pair.swift" "${TOOL:h}/main.swift" || exit 1
swiftc -O "${TOOL:h}/main.swift" \
    "$ROOT/Packages/CameraContracts/Sources/CameraContracts/LensPairDistortionFitter.swift" -o "$TOOL" || {
    echo "FAIL: could not build the measuring tool"; exit 1; }
if ! mkdir "$LOCK" 2>/dev/null; then
    echo "FAIL: another session is using this phone ($LOCK). Nothing was run."; exit 1
fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT INT TERM

container=(--device $DEVICE --domain-type appDataContainer --domain-identifier $BUNDLE)

# devicectl's file service sometimes stops answering (iPhone 11 Pro, 11/12: copies hung for minutes
# while launches still worked). Every device call is cut off after a time limit instead of hanging.
limited() {
    local seconds=$1; shift
    "$@" & local pid=$!
    ( sleep $seconds; pkill -P $pid 2>/dev/null; kill $pid 2>/dev/null ) & local watchdog=$!
    wait $pid 2>/dev/null; local code=$?
    kill $watchdog 2>/dev/null
    return $code
}

echo "== checking the phone"
if ! limited 30 xcrun devicectl device info files $container --subdirectory "Documents" >$OUT/preflight.txt 2>&1; then
    echo "FAIL: the phone does not answer file requests. Unlock it, unplug and replug the cable"
    echo "      (if that is not enough, restart the phone), then run this again. Nothing was shot."
    exit 1
fi
good=0
for shot in $(seq 1 $SHOTS); do
    dir=$OUT/shot$shot; mkdir -p $dir
    echo "== shot $shot/$SHOTS: keep the phone still"
    if ! limited 60 xcrun devicectl device process launch --device $DEVICE --terminate-existing $BUNDLE -- \
        -ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun \
        -ShotGuideUITestPerformanceSoak -ShotGuideUITestNoPreferencePersistence \
        -ShotGuideUITestMinimumFreeBytes 20000000000 -camera.output.storagePolicy processedOnly \
        -ShotGuideUITestRecordingMode multiPhoto -ShotGuideUITestLongRunPhotoCount 1 \
        -ShotGuideSelectAllMultiPhotoRoles -camera.multiPhoto.mergeMode wideExtended \
        -camera.validation.thumbnailSide 4096 >$dir/launch.txt 2>&1; then
        echo "   FAIL: the app did not start (phone locked or not connected?). See $dir/launch.txt"; continue
    fi
    # The merged photo is the last thing written; wait for the log to say so (about 3 minutes at most).
    zoom=""
    sleep 45
    for _ in $(seq 1 9); do
        sleep 15
        # The log is several MB: copy to a fresh file each time so a slow copy is never read half-written.
        rm -f $dir/log.jsonl
        limited 60 xcrun devicectl device copy from $container \
            --source "Library/Application Support/ShotGuide/Diagnostics/camera-latest.jsonl" \
            --destination $dir/log.jsonl >/dev/null 2>&1
        zoom=$(python3 -I - $dir/log.jsonl <<'PY'
import json, sys
rows = []
try:
    for line in open(sys.argv[1]):
        try: rows.append(json.loads(line))
        except Exception: pass
except Exception: pass
if rows:
    last = rows[-1]['sessionID']
    for row in rows:
        if row['sessionID'] == last and row['event'] == 'wide_extended_composition_completed':
            print(row['fields'].get('zoom_ratio', ''))
            break
        if row['sessionID'] == last and row['event'] == 'wide_extended_composition_blocked':
            print('blocked:' + row['fields'].get('reason', '?'))
            break
PY
)
        [[ -n $zoom ]] && break
    done
    if [[ -z $zoom || $zoom == blocked:* ]]; then
        echo "   FAIL: no merged photo (${zoom:-no result in 3 minutes}). Log: $dir/log.jsonl"; continue
    fi
    sleep 20   # the export of the saved photos follows the merge
    pid=$(limited 30 xcrun devicectl device info processes --device $DEVICE 2>/dev/null | grep ShotGuide.app/ShotGuide | awk '{print $1}')
    [[ -n $pid ]] && limited 30 xcrun devicectl device process terminate --device $DEVICE --pid $pid >/dev/null 2>&1
    sleep 3
    limited 60 xcrun devicectl device info files $container --subdirectory "Documents/PERF1011A1" 2>/dev/null \
        | grep "photo.jpg" > $dir/files.txt
    # The newest take's files. Which one is which lens changes from take to take (11/12), so all are
    # pulled and the tool works it out from the pictures.
    take=$(python3 -I - $dir/files.txt <<'PY'
import sys, re, datetime
rows = []
for line in open(sys.argv[1]):
    m = re.search(r'^(\S+)-asset-\d+-photo\.jpg\s.*?(\d+/\d+/\d+), (\d+:\d+)\s*(AM|PM)', line.replace('\u202f', ' '))
    if m:
        rows.append((datetime.datetime.strptime(' '.join(m.group(2, 3, 4)), '%m/%d/%y %I:%M %p'), m.group(1)))
rows.sort()
if rows: print(rows[-1][1])
PY
)
    if [[ -z $take ]]; then echo "   FAIL: the photos were not exported. See $dir/files.txt"; continue; fi
    pulled=()
    for index in 0 1 2 3; do
        limited 120 xcrun devicectl device copy from $container --source "Documents/PERF1011A1/$take-asset-$index-photo.jpg" \
            --destination $dir/asset$index.jpg >/dev/null 2>&1
        [[ -s $dir/asset$index.jpg ]] && pulled+=($dir/asset$index.jpg)
    done
    if (( ${#pulled} < 3 )); then echo "   FAIL: could not copy the photos from the phone (${#pulled} of 4)"; continue; fi
    roles=$("$TOOL" --identify ${(j:,:)pulled} --zoom $zoom 2>$dir/identify.txt)
    if [[ -z $roles ]]; then echo "   FAIL: $(tail -1 $dir/identify.txt)"; continue; fi
    for role in wide ultra merged; do
        cp "$(print -r -- $roles | sed -n "s/^$role=//p")" $dir/$role.jpg
    done
    echo "   photos $(sips -g pixelWidth -g pixelHeight $dir/wide.jpg | tail -2 | awk '{print $2}' | tr '\n' ' ') zoom $zoom"
    "$TOOL" --wide $dir/wide.jpg --ultra $dir/ultra.jpg --zoom $zoom --json $dir/fit.json | sed 's/^/   /' | tee $dir/fit.txt
    grep -q "^   coefficients" $dir/fit.txt && good=$((good + 1))
done

echo
echo "== summary: $good of $SHOTS shots measured. Files: $OUT"
python3 -I - $OUT <<'PY'
import glob, json, sys
fits = []
for path in sorted(glob.glob(sys.argv[1] + '/shot*/fit.json')):
    fit = json.load(open(path)).get('fit')
    if fit: fits.append(fit)
if fits:
    values = sorted(f['coefficients'][0] for f in fits)
    print('k1 per shot:', ', '.join('%.4f' % v for v in values), ' median %.4f  spread %.4f' % (values[len(values) // 2], values[-1] - values[0]))
    print('error after fit (px rms):', ', '.join('%.2f' % f['rms_px'] for f in fits),
          ' before:', ', '.join('%.2f' % f['rms_px_without_distortion'] for f in fits))
    print('Usable when the shots agree (spread under about 0.01) and the error after the fit is clearly smaller than before.')
else:
    print('No shot could be measured. Most often the scene is too close or too plain: point the phone at something far with detail.')
PY
