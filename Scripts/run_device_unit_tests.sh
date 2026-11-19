#!/bin/zsh
# GRIDNIGHT1112 — ShotGuideTests를 실기기에서 "카메라 제한" 호스트로 돌린다.
#
# 왜: 앱이 호스트로 뜨면서 자기 카메라를 잡으면 하드웨어 테스트가 카메라를 못 얻고, 대기 중인 촬영 작업도 건드린다.
#     아래 네 인자를 호스트에 주면 앱은 카메라를 시작하지 않고(화면에 "Camera restricted by policy" 표시) 대기 작업도 두지 않는다.
# 주의: 일부 테스트는 실제 사진 앱에 테스트 영상을 저장한다. 테스트 중에는 폰에서 다른 카메라 앱을 켜지 않는다.
#
# 사용:
#   Scripts/run_device_unit_tests.sh <기기 UDID> [-only-testing:ShotGuideTests/<Class>/<test> ...]
#   결과: <출력 폴더>/unit.log, unit.xcresult (기본 build/validation/UNIT-<시각>)
set -euo pipefail
device="${1:?기기 UDID가 필요합니다}"; shift
root="$(cd "$(dirname "$0")/.." && pwd)"
# SCRATCHDIR1118: 외장 작업 이미지가 있으면 그 안의 tmp/ 아래(볼륨 최상위가 아니라 지울 수 있는 곳)에 만든다.
if [[ -n "${BOKKI_TEST_DERIVED:-}" ]]; then derived="$BOKKI_TEST_DERIVED"
elif [[ -d /Volumes/BOKKICamWork ]]; then derived=/Volumes/BOKKICamWork/tmp/unit-dd
else derived=/private/tmp/BOKKI-unit-derived; echo "경고: /Volumes/BOKKICamWork가 없어 내장 디스크($derived)에 빌드합니다." >&2
fi
out="${BOKKI_TEST_OUT:-$root/build/validation/UNIT-$(date +%Y%m%dT%H%M%S)}"
mkdir -p "$out" "$derived"
cd "$root"
lockf -t 900 /tmp/bokki-build.lock xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination 'generic/platform=iOS' -configuration Debug -derivedDataPath "$derived" \
  -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates \
  'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing > "$out/build.log" 2>&1 \
  || { grep -E " error:|TEST BUILD FAILED" "$out/build.log" | sort -u | tail -20; exit 1; }
source_run="$(ls "$derived"/Build/Products/*.xctestrun | grep -v restricted | head -1)"
run="$derived/Build/Products/restricted.xctestrun"
cp "$source_run" "$run"
for argument in -ShotGuideUITestCameraRestricted -ShotGuideUITestNoPreferencePersistence \
                -ShotGuideUITestIsolatePendingWork -ShotGuideUITestPerformanceManualStart \
                -ShotGuideAccess unlocked; do
  /usr/libexec/PlistBuddy -c "Add :TestConfigurations:0:TestTargets:0:CommandLineArguments: string $argument" "$run"
done
only=("$@"); [[ ${#only[@]} -eq 0 ]] && only=(-only-testing:ShotGuideTests)
set +e
caffeinate -dims xcodebuild test-without-building -xctestrun "$run" -destination "platform=iOS,id=$device" \
  "${only[@]}" -resultBundlePath "$out/unit.xcresult" > "$out/unit.log" 2>&1
code=$?
set -e
echo "passed $(grep -cE "Test Case '.*' passed" "$out/unit.log") / failed $(grep -E "Test Case '.*' failed" "$out/unit.log" | sort -u | wc -l | tr -d ' ') / restarts $(grep -c 'Restarting after' "$out/unit.log")"
grep -E "Test Case '.*' failed" "$out/unit.log" | sed -E "s/.*ShotGuideTests\.([A-Za-z]+) ([A-Za-z0-9_]+)\].*/\1.\2/" | sort -u || true   # no failed test is not an error (grep exits 1 under pipefail)
echo "log: $out/unit.log"
exit $code
