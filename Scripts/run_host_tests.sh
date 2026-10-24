#!/bin/zsh
# TEST1024A — 기기 없이 돌릴 수 있는 호스트 검사를 격리 하네스에서 실행한다.
#
# 왜 하네스인가:
#   ShotGuideCameraKit 전체는 macOS에서 빌드되지 않는다(CameraHardwareKit 등 iOS 전용 API).
#   그래서 패키지 테스트 타깃을 macOS에서 통째로 돌릴 수 없다.
#   아래 파일들은 Foundation/SwiftUI만 쓰므로, 그것만 심볼릭 링크한 최소 패키지를 만들어 검사한다.
#   링크이므로 사본 드리프트가 없다.
#
# 대상:
#   - 디자인 시스템 토큰 (CameraUI/DesignSystem, BokkiDesignSystemTests)
#   - 녹화 경과 시계 정책 (CameraCore/RecordingElapsedClock, RecordingElapsedClockTests)
#
# 사용:
#   Scripts/run_host_tests.sh
#   SWIFT_TEST_FLAGS="--filter RecordingElapsedClockTests" Scripts/run_host_tests.sh
#
# 종료 코드: swift test 결과를 그대로 전달한다(0 = 통과).

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
ds_dir="$root/ShotGuideCameraKit/Sources/CameraUI/DesignSystem"
core_dir="$root/ShotGuideCameraKit/Sources/CameraCore"
ds_test="$root/ShotGuideCameraKit/Tests/CameraUITests/BokkiDesignSystemTests.swift"
core_test="$root/ShotGuideCameraKit/Tests/CameraCoreTests/RecordingElapsedClockTests.swift"
core_files=("$core_dir/RecordingElapsedClock.swift")

fail() { echo "오류: $1" >&2; exit 2; }

[[ -d "$ds_dir" ]] || fail "디자인 시스템 소스가 없습니다: $ds_dir"
[[ -f "$ds_test" ]] || fail "디자인 시스템 검사가 없습니다: $ds_test"
for f in "${core_files[@]}"; do
  [[ -f "$f" ]] || fail "정책 소스가 없습니다: $f"
done
[[ -f "$core_test" ]] || fail "정책 검사가 없습니다: $core_test"

harness="$(mktemp -d "${TMPDIR:-/tmp}/bokki-host-harness.XXXXXX")"
cleanup() { rm -rf "$harness"; }
trap cleanup EXIT

mkdir -p "$harness/Sources/CameraUI" "$harness/Sources/CameraCore" \
         "$harness/Tests/CameraUITests" "$harness/Tests/CameraCoreTests"

for f in "$ds_dir"/*.swift; do
  ln -s "$f" "$harness/Sources/CameraUI/$(basename "$f")"
done
for f in "${core_files[@]}"; do
  ln -s "$f" "$harness/Sources/CameraCore/$(basename "$f")"
done
ln -s "$ds_test" "$harness/Tests/CameraUITests/$(basename "$ds_test")"
ln -s "$core_test" "$harness/Tests/CameraCoreTests/$(basename "$core_test")"

cat > "$harness/Package.swift" <<'PACKAGE'
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "BokkiHostHarness",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "CameraUI"),
        .target(name: "CameraCore"),
        .testTarget(name: "CameraUITests", dependencies: ["CameraUI"]),
        .testTarget(name: "CameraCoreTests", dependencies: ["CameraCore"])
    ]
)
PACKAGE

cd "$harness"
# 이 Mac은 swift test 기본 샌드박스가 막혀 있다(sandbox_apply: Operation not permitted).
flags=(--disable-sandbox)
if [[ -n "${SWIFT_TEST_FLAGS:-}" ]]; then
  # shellcheck disable=SC2206
  flags+=(${=SWIFT_TEST_FLAGS})
fi

echo "하네스: $harness"
echo "대상: CameraUI(디자인 토큰) + CameraCore(녹화 경과 시계)"
echo ""
swift test "${flags[@]}"
