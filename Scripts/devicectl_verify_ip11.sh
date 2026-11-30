#!/bin/bash
# DEVCTL1030: devicectl-only verification pass on one iPhone (install, screenshots, soaks).
#   [APP=<ShotGuide.app>] Scripts/devicectl_verify_ip11.sh <udid> <label>
set -u
U="$1"; L="$2"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# UI-S05: one phone lock for the whole pass; the soaks below run under it (see Scripts/device_lock.sh).
. "$ROOT/Scripts/device_lock.sh"
device_lock_acquire "$U" || exit 1
trap device_lock_release EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
OUT="$ROOT/build/validation/VERIFY1030-$L"; mkdir -p "$OUT"
APP="${APP:-/Volumes/BOKKICamWork/dd/Build/Products/Debug-iphoneos/ShotGuide.app}"
B=com.taption.shotguide
say() { echo "$(date '+%F %T') $*" | tee -a "$OUT/run.log"; }
launch() { xcrun devicectl device process launch --terminate-existing --device "$U" "$B" -- "$@" >>"$OUT/run.log" 2>&1; }
shot() { xcrun devicectl device capture screenshot --device "$U" --destination "$OUT/$1.png" >>"$OUT/run.log" 2>&1; say "shot $1"; }
say "install"; xcrun devicectl device install app --device "$U" "$APP" >>"$OUT/run.log" 2>&1 || { say "INSTALL_FAILED"; exit 1; }
COMMON=(-ShotGuideUITestNoPreferencePersistence)
launch "${COMMON[@]}" -camera.mode photo; sleep 10; shot 01_photo_default
launch "${COMMON[@]}" -camera.mode photo -ShotGuideDebugZebra; sleep 10; shot 02_photo_zebra
launch "${COMMON[@]}" -camera.mode photo -ShotGuideDebugZebra -camera.video.horizonLockMode 360_lock; sleep 10; shot 03_photo_zebra_level
launch "${COMMON[@]}" -camera.mode portrait -camera.position front; sleep 12; shot 04_portrait_front_outline
launch "${COMMON[@]}" -camera.mode portrait -camera.position back; sleep 10; shot 05_portrait_back
launch "${COMMON[@]}" -ShotGuidePortraitBench v3 -ShotGuidePortraitBenchMinutes 1 -camera.mode portrait -camera.position front -ShotGuideInitialMode portrait -ShotGuideUITestNoPreferencePersistence; sleep 90
rm -rf "$OUT/bench"; mkdir -p "$OUT/bench"
xcrun devicectl device copy from --device "$U" --domain-type appDataContainer --domain-identifier "$B" --source Documents/PORBENCH --destination "$OUT/bench" >>"$OUT/run.log" 2>&1
say "bench copied"
"$ROOT/Scripts/devicectl_soak.sh" "$U" "$L-4k30" uhd4K 300 video 120
"$ROOT/Scripts/devicectl_soak.sh" "$U" "$L-fhd30-10m" hd1080 600 video 120
say "VERIFY DONE"
