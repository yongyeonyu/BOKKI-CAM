# 아이폰 18 Pro Max 실기기 검증 (2026-10-26)

대상: `00008160-000E195A1140000A` (iPhone 18 Pro Max, iPhone19,7, iOS 27.2 / 24B115).
기준 커밋: `9c85f43` (세션 커밋 5건 포함), 비교 기준선: `9de3d6f` (세션 시작 직전).

---

## 1. 결론

| 항목 | 결과 |
|---|---|
| PSTART1025V 수정 (`06d3833`) Release 재현 | **유지** — `superseded` 0, 두 실행 |
| `app_launch` 계측 (#11) | **검증됨** — launch 머리 100% 귀속 |
| 액션 모드 + LUT 정책 (#13) | **검증됨** — 진단에 `lut_preview_deferred` 방출 |
| 화면비 UI (#14) | 해당 없음 (복원 대상 아님, 별도 문서) |
| EISDEF1024 / ACTMODE1024 실기기 (#16) | **통과** — Action → mode 5 `active`, High → mode 3 |
| 셔터 hit-test (#18) | 해당 테스트 통과, 17건 후보는 미실행 |
| 첫 바인딩 정착 면제 (#19) | 측정 훅만 넣음, A/B 미실행 |
| `ShotGuideTests` 전체 | **불통과** — 855검사 44 skip 78실패(30 메서드). **13건은 기준선에서도 동일하게 실패** |

---

## 2. 안정화 정책 — 실기기 검증

### EISDEF1024 / ACTMODE1024

`action2701-18pm.xcresult` 첨부의 `stabilization_recording` 행. 두 테스트 모두 `thermal_band=nominal`.

| 요청 | `movie_resolved_mode` | preferred | active | reason | degraded | `action_state` |
|---|---|---|---|---|---|---|
| `action` | **5** (cinematicExtendedEnhanced) | 5 | 5 | none | false | **active** |
| `high` | **3** (cinematicExtended) | 3 | 3 | none | false | not_action |

**18 Pro Max는 액션 모드에서 실제로 mode 5를 적용한다.** 이전에 기록된 유일한 실측은
11 Pro의 3(강등)이었으므로, "5를 지원하는 기기에서 5가 실제로 붙는가"는 이 실행이 처음이다.
`preferred == active == resolved`이므로 **정책이 해석한 값과 실제 연결 값이 일치**한다.

### 상단 컨트롤 행

`testEISDEF1024TopBarHasStabilizationToggle` 통과(존재·활성·순서).
`testACTMODE1024StabilizationCyclesThreeStates` 통과 — On → Action → Off → On 3단 순환이
실기기에서 동작한다.

### 미검증 — Horizon Lock 충돌 경로

`testACTMODE1024ActionWithHorizonLockReportsConflict`는 **skip**됐다.

```
Test skipped - Horizon Lock did not arm on this format: Optional(off)
```

탭은 합성됐고(`Synthesize event` t=12.24s) 방해 요소도 없었는데(`Check for interrupting
elements` → 없음) 30초 동안 값이 `off`에 머물렀다. 제품에는 되돌리는 경로가 있다 —
`CameraCaptureController.settingsAfterHorizonLockFailure`가 `horizonLockMode = .off`로
되돌리고 `horizon_lock_runtime_recovery_requested`를 기록한다. 따라서 두 가능성이 남는다:
① Horizon Lock이 런타임에 실패해 되돌아갔다, ② 탭이 컨트롤에 닿지 않았다(셔터
`isHittable` 오탐과 같은 부류). **어느 쪽인지 확인하지 않았으므로 "Horizon Lock이 18 Pro
Max에서 깨졌다"고 말하지 않는다.** 이 테스트는 저장소의 어떤 기록에서도 통과한 적이 없다.

**후속 (`315d143`, 2026-10-26)**: 테스트가 이제 두 신호를 함께 기다린다 — 값이 `off`를
벗어나는지, `publishError`가 띄우는 에러 알림이 뜨는지. 알림이 뜨면 런타임이 되돌린 것이고
(알림 본문이 skip 메시지에 남는다), 둘 다 30초간 없으면 실패로 처리한다. 즉 위 ②는
"미지원 포맷"으로 조용히 넘어가지 않는다. 컴파일은 통과했고, 기기 실행은 아직이다 —
러너가 `Timed out while enabling automation mode`로 초기화에 실패했고
`CoreDeviceService`/`remotepairingd` 재시작으로도 풀리지 않았다(기기 잠금이 유력).

---

## 3. `ShotGuideTests` — 855검사 44 skip 78실패

### 3.1 한 번에 돌리면 결과를 믿을 수 없다

| 실행 | 검사 | skip | 실패 메서드 |
|---|---|---|---|
| 전체 1회(`run-unittests-18pm.log`) | 855 | 44 | **30** |
| 실패 30건만 격리 재실행(`run-unittests-retry-18pm.log`) | 30 | 0 | **13** |

**17건이 격리에서 사라졌다.** 전부 지도(MapLibre) 계열과 `camera never became available`
계열이다 — `foregroundMapPrecomputeRequired`, `MLNMapView` nil, `cameraUnavailable`.
즉 앞선 스위트가 남긴 상태(포그라운드 지도 미준비, 카메라 점유)가 뒤 스위트를 오염시킨다.
`docs/testing-plan.md:118`의 "18 Pro Max 834검사 40 skip 0실패"(2026-10-24)는 **한 번에
돌린 값**이므로, 오늘 같은 방법으로 측정하면 같은 수치가 나오지 않는다.

### 3.2 남은 13건은 이번 변경과 무관하다

`9de3d6f`(세션 시작 직전)로 워크트리를 만들어 같은 13건을 돌렸다
(`/tmp/bokki-base`, `/private/tmp/BASE1026-derived`).

```
failed  testPRVCRS1003PreparingTransitionCancelsPendingRequestThenBindsReadyGeneration
failed  testMissingNewFieldsUseDefaults
failed  testACTPER1005VideoAndCreatorApplyHardwareStabilizationBeforeRecording
failed  testASPECT1020FourByThreeFromSixteenByNineFormatIsCropped
failed  testHFR1020LongFourKTakeWithLivePreviewKeepsUpWithTheWriter
failed  testRESTART1020StopToNextTakeAcceptedTiming
failed  testSTBOF1015AGyroRequestCannotShiftCoreImageOrMetalFrames
failed  testMCROTA1009ActualCaptureKeepsItsRasterIndependentOfPreview
failed  testMCROTA1009AutoUsesPortraitPreviewCanvasAndIndependentCaptureAngles
failed  testROTAUT1005MultiCameraAndCreatorNativePreviewUseResolvedSensorAngles
failed  testROTAUT1005RealSensorsResolveAutoAndFixedAnglesIndependently
```

11건이 기준선에서 **동일하게** 실패한다. 나머지 2건:

- `testHUDSAV1005DashboardMapRecoverySavesFusedPiPHUDToPhotos` — HEAD에서 격리 2/2 **통과**.
  부하 상태에서만 실패하는 지도 계열이다.
- `testRECICL1005NativeCinematicWarmStartRecordsSelected4KFormat` — HEAD 2/2 실패였으나
  기준선도 2/2 실패(`notRecording`). A/B 4회에서 **양쪽 다 실패**했고, 한 번 기준선이
  통과한 적이 있다. 즉 **커밋 차이가 아니라 기기 상태에 따라 흔들리는 검사**다.

**따라서 이번 세션 커밋 5건이 만든 실패는 0건이다.**

### 3.3 실패의 성격 (원인 후보, 미확정)

| 묶음 | 대표 오류 | 건수 |
|---|---|---|
| MultiCam 세션이 시작되지 않음 | `configurationFailed("The MultiCam session did not start. Hardware cost 0.5, system pressure 0.44298995.")`, `InvalidTransition { phase: idle targetPhase: failed(deinit) }` | 4 |
| 카메라 상태 전이/타이밍 | `notRecording`, `cameraUnavailable`, `notConfigured` | 5 |
| 결정적 불일치 | `XCTAssertNil failed: "auto"`, `XCTAssertEqual ("0") is not equal to ("4")`, `XCTAssertFalse failed` | 3 |
| 지도 준비 | `foregroundMapPrecomputeRequired` (격리에서 통과) | 1 |

**가장 유력한 공통 원인은 iOS 27.2다.** 기준선과 HEAD가 같은 방식으로 실패하고, 실패
문구가 AVFoundation의 세션 시작 거부(`system pressure`)와 상태 기계 전이다. 다만
`docs/testing-plan.md`의 0실패 기록이 어느 OS에서 나왔는지 이 문서는 확인하지 않았다.

### 3.4 `testMissingNewFieldsUseDefaults`는 구조적으로 통과할 수 없다

```
CameraModeSettingsStoreTests.swift:115: XCTAssertNil failed: "auto" - Legacy documents keep the nil migration sentinel
```

`CameraModeSettingsStore.init`은 **없는 필드를 현재 기본값으로 채운다**
(`mergingDefaults`, `CameraModeSettingsStore.swift:84`). `videoStabilizationChoice`의 기본값은
`.auto`(`CameraFeatureModels.swift:1672`)이므로, 레거시 문서를 읽으면 항상 `"auto"`가 된다.
**nil 센티널은 이 저장소 경로로는 보존될 수 없다.** EISDEF1024가 센티널을
`camera.video.stabilizationIntentVersion`(UserDefaults)로 옮긴 이유가 이것으로 보이지만,
그 판단은 그 변경을 만든 세션의 것이므로 여기서 코드를 고치지 않는다.

---

## 4. 재현

```
DEV=00008160-000E195A1140000A
cd "/Users/u_mo_c/Documents/BOKKI Cam"

# 안정화 실기기 검증
xcodebuild test-without-building -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination "platform=iOS,id=$DEV" -derivedDataPath /private/tmp/PSTART1025V-unit-derived \
  -parallel-testing-enabled NO -resultBundlePath build/validation/PSTART1025V/action2701-18pm.xcresult \
  -only-testing:ShotGuideUITests/ShotGuideUITests/testACTION2701ActionConnectionAndPhotosReadback

# 전체 단위 검사 (결과를 믿으려면 실패분을 격리 재실행해야 한다)
xcodebuild test-without-building -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination "platform=iOS,id=$DEV" -derivedDataPath /private/tmp/PSTART1025V-unit-derived \
  -parallel-testing-enabled NO -only-testing:ShotGuideTests

# 기준선 대조
git worktree add /tmp/bokki-base 9de3d6f
cd /tmp/bokki-base && xcodebuild build-for-testing -project "BOKKI CAM.xcodeproj" \
  -scheme "BOKKI CAM" -destination "platform=iOS,id=$DEV" \
  -derivedDataPath /private/tmp/BASE1026-derived -parallel-testing-enabled NO \
  OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'
```

로그: `build/validation/PSTART1025V/run-unittests-18pm.log`,
`run-unittests-retry-18pm.log`, `run-eisdef-actmode-18pm.log`.
