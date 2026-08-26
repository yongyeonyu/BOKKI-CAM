#!/bin/zsh
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
destination="${DESTINATION:-}"
derived_data_path="${DERIVED_DATA_PATH:-/tmp/shotguide-ui-reliability}"

if [[ "${SHOTGUIDE_RUN_20M_SOAK:-0}" != "1" ]]; then
  print -u2 "Set SHOTGUIDE_RUN_20M_SOAK=1 to opt in to the 20-minute dual-camera soak."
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

cd "$project_dir"
xcodebuild \
  -project ShotGuide.xcodeproj \
  -scheme ShotGuideUITests \
  -destination "$destination" \
  -derivedDataPath "$derived_data_path" \
  build-for-testing

xcodebuild \
  -project ShotGuide.xcodeproj \
  -scheme ShotGuideUITests \
  -testPlan ShotGuideUITestsSoak \
  -destination "$destination" \
  -derivedDataPath "$derived_data_path" \
  test-without-building
