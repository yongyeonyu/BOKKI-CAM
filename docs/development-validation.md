# ShotGuide 검증 명령 — 2026-09-29 기준

과거 날짜별 검증 기록은 `git show 4b5e4f6:docs/development-validation.md`로 본다. 과거 성공을 현재 소스의 성공으로 쓰지 않는다. 규칙은 [engineering-rules.md](engineering-rules.md).

## 기기
| 기기 | CoreDevice ID | 비고 |
|---|---|---|
| iPhone 11 Pro (A13, iPhone12,3) | `00008030-001628201AD2802E` | 성능 기준기 |
| iPhone 18 Pro Max | `00008160-000E195A1140000A` | 가변 조리개(f/1.48–4.0), iOS 27 |

ID가 바뀌었으면 `xcrun devicectl list devices`로 다시 확인한다.

## 앱 빌드 (Debug, 기기용)
```sh
cd "/Users/u_mo_c/Documents/taption cam"
pgrep -fl "xcodebuild.*HZBLK92301"   # 비어 있어야 함
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide \
  -destination 'generic/platform=iOS' -configuration Debug \
  -derivedDataPath /private/tmp/HZBLK92301-device-derived \
  -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates \
  'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' \
  build > /private/tmp/SG2801-devlogs/<name>.log 2>&1
grep -E "BUILD (SUCCEEDED|FAILED)| error:" /private/tmp/SG2801-devlogs/<name>.log | sort -u
```
Release 확인은 같은 명령에서 `-configuration Release`만 바꾼다.

## 설치·실행
```sh
APP=/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app
xcrun devicectl device install app --device <ID> "$APP"
xcrun devicectl device process launch --device <ID> com.taption.shotguide
```
`BSErrorCodeDescription = Locked`면 설치는 됐고 기기 잠금 때문에 실행만 실패한 것이다.

## 진단 로그
복사·파싱은 [engineering-rules.md §8](engineering-rules.md). 모드 전환 시간은 `camera_mode_change_requested`(fields `from`/`to`) → 다음 `camera_start_ready` 또는 `camera_warm_reconfiguration_ready`/`multicam_warm_reconfiguration_ready`의 `log_host_seconds` 차이.

## 호스트 테스트
```sh
swift test --package-path Packages/CameraContracts
swift test --package-path ShotGuideCameraKit      # iOS 전용 테스트는 macOS에서 제외됨
```
iOS 전용 패키지 테스트는 시뮬레이터에서:
```sh
cd ShotGuideCameraKit
xcodebuild -scheme ShotGuideCameraKit-Package \
  -destination 'platform=iOS Simulator,name=<시뮬레이터>' \
  -derivedDataPath /private/tmp/HZBLK92301-device-derived -parallel-testing-enabled NO test
```

## 실기기 UI 테스트
기기 잠금 해제와 UI Automation 허용이 필요하다. 암호/허용 화면에서 멈추면 "테스트 본문 0건 실행"으로 기록한다.
```sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuideUITests \
  -destination "platform=iOS,id=<ID>" -derivedDataPath /private/tmp/HZBLK92301-device-derived \
  -allowProvisioningUpdates -skipPackagePluginValidation -skipMacroValidation \
  'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
```

## 저장본 판정
Photos 사본을 받아 방향·해상도·FPS·길이·오디오 트랙·검은 프레임을 확인한다(`ffprobe`/AVFoundation). 증거는 `/private/tmp/SG2801-devlogs/` 또는 `build/validation/<ID>/`에 두고 `test.md`에 경로를 남긴다.
