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
TOOL=/private/tmp/bokki-lens-tune/tune_lens_pair
# Wide to ultra-wide zoom ratio the merge reports for this phone (iPhone 11 Pro: 2.0651). A small error
# only changes the fitted scale, not the distortion.
zoom=${BOKKI_TUNE_ZOOM:-2.0651}

mkdir -p "$OUT" "${TOOL:h}" || exit 1
# Top-level code has to be in a file called main.swift.
cp "$ROOT/Scripts/tune_lens_pair.swift" "${TOOL:h}/main.swift" || exit 1
swiftc -O "${TOOL:h}/main.swift" \
    "$ROOT/Packages/CameraContracts/Sources/CameraContracts/LensPairDistortionFitter.swift" -o "$TOOL" || {
    echo "FAIL: could not build the measuring tool"; exit 1; }
# UI-S05: shared phone lock. The old `trap ... EXIT INT TERM` released the lock on Ctrl-C and then kept
# driving the phone without it; now INT/TERM exit and the EXIT trap releases (see Scripts/device_lock.sh).
. "$ROOT/Scripts/device_lock.sh"
device_lock_acquire "$DEVICE" || exit 1
trap device_lock_release EXIT; trap 'exit 130' INT; trap 'exit 143' TERM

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
    # Takes already on the phone, so the new one can be told apart.
    limited 60 xcrun devicectl device info files $container --subdirectory "Documents/PERF1011A1" 2>/dev/null \
        | grep -o "^[^ ]*-asset-[0-9]*-photo\.jpg" | sed "s/-asset-[0-9]*-photo\.jpg//" | sort -u > $dir/before.txt
    if ! limited 60 xcrun devicectl device process launch --device $DEVICE --terminate-existing $BUNDLE -- \
        -ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun \
        -ShotGuideUITestPerformanceSoak -ShotGuideUITestNoPreferencePersistence \
        -ShotGuideUITestMinimumFreeBytes 20000000000 -camera.output.storagePolicy processedOnly \
        -ShotGuideUITestRecordingMode multiPhoto -ShotGuideUITestLongRunPhotoCount 1 \
        -ShotGuideSelectAllMultiPhotoRoles -camera.multiPhoto.mergeMode wideExtended \
        -camera.validation.thumbnailSide 4096 >$dir/launch.txt 2>&1; then
        echo "   FAIL: the app did not start (phone locked or not connected?). See $dir/launch.txt"; continue
    fi
    # Wait for the new take's four photos (the merged one is written last). The app's log is not read:
    # it is over 20 MB, and copying it every few seconds made the phone's file service stop answering
    # twice on 11/12.
    take=""
    sleep 50
    for _ in $(seq 1 8); do
        sleep 15
        limited 60 xcrun devicectl device info files $container --subdirectory "Documents/PERF1011A1" 2>/dev/null \
            | grep -o "^[^ ]*-asset-[0-9]*-photo\.jpg" > $dir/files.txt
        take=$(sed "s/-asset-[0-9]*-photo\.jpg//" $dir/files.txt | sort | uniq -c | awk '$1 >= 4 {print $2}' \
            | grep -vxF -f $dir/before.txt | tail -1)
        [[ -n $take ]] && break
    done
    pid=$(limited 30 xcrun devicectl device info processes --device $DEVICE 2>/dev/null | grep ShotGuide.app/ShotGuide | awk '{print $1}')
    [[ -n $pid ]] && limited 30 xcrun devicectl device process terminate --device $DEVICE --pid $pid >/dev/null 2>&1
    if [[ -z $take ]]; then
        echo "   FAIL: no new set of four photos within about 3 minutes (merge blocked, or the phone stopped answering)"; continue
    fi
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
    report = json.load(open(path))
    fit = report.get('fit')
    if fit: fits.append((fit, report.get('matched', 0), report.get('patches', 1)))
if fits:
    values = sorted(f['coefficients'][0] for f, _, _ in fits)
    spread = values[-1] - values[0]
    print('k1 per shot:', ', '.join('%.4f' % v for v in values), ' median %.4f  spread %.4f' % (values[len(values) // 2], spread))
    print('error after fit (px rms):', ', '.join('%.2f' % f['rms_px'] for f, _, _ in fits),
          ' before:', ', '.join('%.2f' % f['rms_px_without_distortion'] for f, _, _ in fits))
    print('matched squares:', ', '.join('%d/%d' % (m, n) for _, m, n in fits))
    # A far scene with detail matches most squares to within a pixel or two. Near things (11/12: a floor
    # 1.5 m away with a stick in front) match a fifth of them, 10 px off, and give a k1 near -1.
    problems = []
    if any(m < 0.6 * n for _, m, n in fits): problems.append('fewer than 60% of the squares matched')
    if any(f['rms_px'] > 2.0 for f, _, _ in fits): problems.append('error after the fit is above 2 px')
    if any(abs(v) > 0.3 for v in values): problems.append('k1 is beyond anything a corrected lens has left (0.3)')
    if len(fits) >= 2 and spread > 0.01: problems.append('the shots disagree (spread above 0.01)')
    if len(fits) < 2: problems.append('fewer than two shots measured')
    if problems:
        print('VERDICT: NOT USABLE - ' + '; '.join(problems) + '.')
        print('Most often something near is in the frame. Everything in view must be several metres away.')
    else:
        print('VERDICT: usable.')
else:
    print('VERDICT: NOT USABLE - no shot could be measured. The scene is too close or too plain: point the phone at something far with detail.')
PY
