# S3-STRUCT — 구조 정리·정리·엣지 케이스 (STRUCT1101 / EDGE1101)

브랜치 `claude/s3-structure-2893d2` (기준 main `4e5b584`). 동작·UI 변경 없음이 원칙이며, 예외(의도된 변경)는 아래 "동작이 달라지는 곳"에 모두 적었다.

## 1. 책임 단위 (10개 이내)
| # | 단위 | 결과 |
|---|---|---|
| 1 | `stopRecording` 분해 | `CameraCaptureController+RecordingLifecycle.swift`(신규). finalize Task 본문(≈1,420줄)을 단계 메서드로 이동: `…StageDeferredSave`(PHSAVE1025) / `…StageIndependentDualAspect` / `…StageMultiCam` / `…StageSingleCamera` / `…StageAirPodsAudio` / `…StageCleanupStaging` / `…StagePublishResult` / `…StageRestorePreview` / `…StageHandleFailure` / `…StageComplete`. 본문은 그대로 옮기고 값 입력은 `RecordingStopContext`, 가변 상태는 같은 이름의 `inout` 인자로 넘긴다(RECSP1015A 순서 불변). 컨트롤러 13,892 → 12,462줄 |
| 2 | Photos 저장 분리(R6) | `CapturePhotoLibraryWriter.swift`(신규): `saveVideos`, `saveMediaArtifacts`, `existingIdentifiers`, `originalFilename`. 컨트롤러에는 같은 이름의 얇은 전달 메서드만 남김(호출부·테스트 불변). 멀티 사진 저장은 컨트롤러 상태를 많이 써서 이번에 옮기지 않음 |
| 3 | readback 하나로 | `RecordingReadbackVerifier.swift`(신규). 단일 카메라 `validateRecordingTrackReadback`과 멀티캠 `validateTrackReadback`이 같은 `verify`를 쓴다. **더 엄격한 쪽(멀티캠) 알고리즘을 택함**: 빈 파일 거부, 영상 프레임 디코드(10% 지점, 0초 폴백), 트랙 타임라인·기하 검증. 단일 카메라의 첫 프레임 `AVAssetReader` 디코드는 이미지 제너레이터 디코드로 대체. MCFRZ1015A 내부 영상 PTS 공백 한도(1초)는 인자로 두고 멀티캠만 1초, 단일 카메라는 한도 없음(분리 전과 동일)으로 둔다. 단일 카메라에 1초 한도를 걸면 더 엄격해지는데 기기 검증이 없고 time-lapse는 간격이 1초를 넘을 수 있어서다 |
| 4 | `MultiCamCaptureService` 분리(R7) | 3,663 → 1,504줄 + `+Recording`(941) / `+VideoConfiguration`(982) / `+WaveformOrientation`(198). 야간 노출 코드는 본 파일에 그대로(S1이 `SceneMonitor`로 교체) |
| 5 | 테스트 전용 런치 인자 게이트 | `LaunchArguments.swift`(신규): `LaunchFlag` 열거형(112개)과 `LaunchArguments.has/contains/index`. 인자 문자열은 `#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE` 안에만 있다 |
| 6 | 죽은 코드 | shim 타깃 4개(`CameraEngineKit`·`CameraLUTKit`·`CameraImageKit`·`CameraQualityKit`, import 0곳 확인)와 미사용 `CameraEngineStateMachine`(+그 테스트) 삭제. pbxproj의 미참조 product 항목 1개 삭제. `CameraControlsView`의 미사용 private 2개 삭제. 이름 1회만 나오는 함수 전수 검사에서 더 이상 증명된 것 없음 |
| 7 | 구조 리뷰 | `docs/review-2026-11-01/ARCH1101.md` |
| 8 | 엣지 감사 | `docs/review-2026-11-01/EDGE1101.md` + 아래 즉시 수정 2건 |

## 2. 동작이 달라지는 곳 (의도)
1. 단일 카메라 녹화 readback에 빈 파일 거부와 이미지 제너레이터 디코드가 더해졌다(공백 한도는 분리 전과 같이 없음). **기기 반복 녹화로 확인 전**이다.
2. EDGE1101 f1: 백그라운드 시간 만료 핸들러가 이제 `endBackgroundTask`를 호출한다(녹화 마무리, 멀티 사진). 이전에는 로그만 남겨 시스템이 앱을 종료할 수 있었다.
3. EDGE1101 e1: 단일 카메라 녹화에 2초 주기의 critical 점검(열·메모리 critical에서만 안전 종료, Photos 저장은 보류)을 추가했다. CRITFL1005 범위 안. 멀티캠은 기존 감시기를 그대로 쓴다.

## 3. 검증
| 항목 | 명령 | 결과 |
|---|---|---|
| 앱 Debug 빌드(기기용 generic, 서명 없음) | `xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO … -derivedDataPath /private/tmp/s3-derived build` | BUILD SUCCEEDED (각 단계 직후 반복) |
| 앱 테스트 빌드 | 같은 명령, `build-for-testing` | TEST BUILD SUCCEEDED (`RecordingStageTests` 3건 포함) |
| 패키지 호스트 테스트 | `cd ShotGuideCameraKit && swift test --jobs 4` | 176 XCTest 0 실패 + Swift Testing 전부 통과 |
| `Packages/CameraEngineKit` | `swift test` | 19 통과 (StateMachine 테스트 1건 제거 후) |
| Release 문자열 | `xcodebuild … -configuration Release … build` 후 `strings -a ShotGuide.app/ShotGuide \| grep -E '^-ShotGuide…$'` | 게이트 전 첫 Release 측정 55개(일부만 게이트된 중간 상태) → 최종 3개. main 원본 Release의 개수는 측정하지 않았다. 남은 3개(`-ShotGuideUITestPiPGestures`는 `CameraPreview.swift`, `-ShotGuideUITestNoPreferencePersistence`·`-ShotGuideUITestPerformanceStabilization`은 패키지 `VideoModeRuntime/VideoStabilizationRuntime.swift`)는 S2·S1 소유 영역이라 요청으로 넘김 |
| 기기 서명 빌드 | `-destination 'id=00008030-…' -allowProvisioningUpdates` | BUILD SUCCEEDED, iPhone 11 Pro 설치 성공 |

참고: 이 프로젝트의 Release 구성은 `-O`이지만 WMO가 아니라 `-incremental`로 컴파일된다(`SWIFT_COMPILATION_MODE` 미설정). 그래서 `@inline(__always)`/`@_transparent` 함수의 문자열 인자가 지워지지 않아 `StaticString` 방식이 실패했고, 문자열을 `#if` 안의 열거형으로 옮겼다. 릴리스 최적화를 위해 `SWIFT_COMPILATION_MODE = wholemodule` 검토를 제안한다(별도 결정).

## 4. 실기기 반복 녹화 — 결과와 한계
- iPhone 11 Pro에 S3 빌드를 설치하고 `-ShotGuideUITest -ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingCycles 2 -ShotGuideUITestRecordingSeconds 4`로 실행(`devicectl`).
- 산출물 `/private/tmp/s3-dev/after/rec/…/measurements.json`: 영상 take 저장 계획(`single_video_save_plan`, `video_originals_saved`)과 `recording_track_readback`(새 verifier 경유)까지 기록됨. 이어서 프로브가 `cycle_0_derived_saved`에서 `Missing or reused Photos assets`로 실패. **같은 시각에 다른 세션이 같은 기기·같은 번들 ID로 작업 중이었고(S2 소크를 내가 끊었을 가능성도 있음) 비교용 분리 전 빌드를 같은 기기에서 돌리지 못해서**, 이 실패가 분리 때문인지 환경 때문인지 판정하지 못했다. 통과로 보고하지 않는다.
- 마지막 기기 실행(video, 후속 dualCapture): 설치 단계가 서명 오류(`LibMISErrorNumber -402620388`)로 실패해 **기기에 있던 앱이 내 최신 빌드인지 확인하지 못했다**. 그 실행에서 video 프로브는 `recording_track_readback_failed`(`The Recording audio 1 sample PTS does not match the track range.`, `MediaTrackReadback` 오디오 검증; 이 검증은 분리 전과 같은 패키지 코드)로 job이 failed가 되었고 dualCapture는 `cycle_0_photos_resource_validation`에서 실패했다. 원인이 분리인지 기존 문제인지 **미확정**이며 통과 근거로 쓰지 않는다. 산출물 `/private/tmp/s3-dev/final2/`.
- 멀티캠 반복 녹화, iPhone 18 Pro Max 실행(서명 프로파일에 기기가 없어 설치 실패)과 분리 전 빌드 비교는 **미수행**. 디스크 여유가 4 GB 안팎이라 분리 전 빌드를 따로 만들지 못했다.
- 재현 절차(기기 잠금 해제·락 확보 후): `xcrun devicectl device process launch --terminate-existing --device 00008030-001628201AD2802E com.taption.shotguide -- <위 인자>` → 90초 후 `devicectl device copy from … --source Documents/REC11T1004`. 같은 명령을 분리 전 커밋 `4e5b584` 빌드로도 한 번 실행해 `measurements.json`의 `phase`/`failure`와 저장 개수를 비교해야 한다.

## 5. 다른 세션 파일에 대한 요청
- S2 → `CameraPreview.swift`(`-ShotGuideUITestPiPGestures`), `CameraAnalysisPreview.swift`(`-ShotGuideDebugPeaking`): `LaunchArguments.has(.uiTestPiPGestures)` 등으로 교체(메시지 전달 완료).
- S1(또는 패키지 소유자) → `ShotGuideCameraKit/Sources/VideoModeRuntime/VideoStabilizationRuntime.swift`의 `-ShotGuideUITestPerformanceStabilization`·`-ShotGuideUITestNoPreferencePersistence`: 앱 타깃 헬퍼는 패키지에서 쓸 수 없으므로 패키지 쪽에 같은 `#if` 게이트가 필요.
- S1: 컨트롤러 엔진 진입점, S2: `CameraCaptureService.swift` frameQueue QoS — 이 브랜치에는 아직 도착하지 않아 적용하지 않았다(병합 시 줄 단위 충돌은 없을 것으로 본다).

## 6. 열린 결정
- 디스크 여유 부족(전체 4 GB 안팎)이 빌드·실기기 검증을 막는다. 다른 세션의 DerivedData 정리 필요.
- 단일 카메라 readback 강화(공백 1초 한도)를 기기에서 확인한 뒤 유지할지.
- EDGE1101의 H 항목 중 저장공간 점검 정책값, 녹화 중 크래시 복구(S2의 writer `movieFragmentInterval` 선행)는 별도 요청.

## 7. 기기 비교 (iPhone 18 Pro Max, 서명 빌드) — 추가 검증
서명 빌드: `xcodebuild … -destination 'id=00008160-000E195A1140000A' -configuration Debug -allowProvisioningUpdates … build`(서명 덮어쓰기 없음). 프로브: `-ShotGuideUITest -ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode {video|dualCapture} -ShotGuideUITestRecordingCycles 2 -ShotGuideUITestRecordingSeconds 4 -ShotGuideUITestMinimumFreeBytes 1500000000`(`/private/tmp/s3-dev/probe18.sh`). 산출물 `/private/tmp/s3-dev/{base18,tip18,tip18b}/`.

| 빌드 | video | dualCapture |
|---|---|---|
| 분리 전 `4e5b584` (base18) | failed @ `cycle_0_derived_saved` "Missing or reused Photos assets" | failed @ `cycle_0_photos_resource_validation` "Missing front/back originals or PIP Photos role" |
| 분리 후 tip `4ea528c` (tip18b) | 동일 (같은 단계, 같은 메시지) | 동일 |
| 분리 후 tip (tip18, 첫 실행) | `cycle_0_thermal_cooldown` 타임아웃(기기 열 상태 2) — 환경 요인, tip18b에서 재실행 | 동일 |

- 결론: 두 프로브는 **분리 전에도 같은 단계에서 같은 이유로 실패**한다. 분리가 만든 회귀는 이 프로브로는 관찰되지 않았다. 단 프로브가 Photos 자원 검증 앞에서 막혀 있어 "저장본이 분리 전과 같다"를 끝까지 확인한 것은 아니다. 이 프로브 실패의 원인(기기의 Photos 상태/권한 등)은 이 작업 범위 밖이며 미조사.
- `recording_track_readback_failed`("audio 1 sample PTS does not match the track range")는 18 Pro Max의 분리 전·후 어느 쪽에서도 나타나지 않았다(tip18b 진단 확인, base18은 녹화 단계 진단 기준). 앞서 iPhone 11 Pro에서 본 한 번은 분리 전 비교를 못 했으므로 원인 미확정으로 남긴다.
- 단위 테스트 기기 실행: `xcodebuild test … -destination 'id=00008160-…' -only-testing:ShotGuideTests/RecordingStageTests` → 3건 0 실패(`/private/tmp/…/dtest2.log`). 첫 실행에서 `testLaunchArgumentsAreReadOnlyInGatedBuilds`가 실패했는데, 테스트 타깃에는 `SHOTGUIDE_RECORDING_ACCEPTANCE`가 없어 `#if`가 다른 가지로 갔기 때문이었다. 앱의 `LaunchArguments.isEnabled`를 기준으로 하도록 테스트를 고쳤다.
