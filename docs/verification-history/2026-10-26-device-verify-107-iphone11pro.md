# DEV107-11PRO: 아이폰 11 Pro 실기기 검증 (빌드 107)

- 날짜: 2026-10-26 20:00–20:22 KST
- 기기: 소설가유모씨의 iPhone 11 Pro — `iPhone12,3`, iOS 27.0.1 (24A446), UDID `00008030-001628201AD2802E`
- 빌드: `build/testflight/20261026T090616Z/BOKKI CAM-107.xcarchive` → `ShotGuide.app` (1.0.3, CFBundleVersion 107)
- 연결: **Wi-Fi 전용.** `devicectl`은 `connected`, `system_profiler SPUSBDataType`에 iPhone 없음.
  Developer Mode `Enabled (1)`, `passcodeRequired: false`, `unlockedSinceBoot: true`.

---

## 1. 검증됨 — 실기기에서 실제로 확인한 것

### 1-1. FSTALL1026A: 세션 시작 watchdog이 정상 경로를 방해하지 않는다

앱을 설치하고 `devicectl device process launch`로 실행한 뒤 진단 로그를 받아 확인했다.

| 이벤트 | `log_host_seconds` | 값 |
|---|---|---|
| `single_session_start_running_requested` | 144296.123968666 | — |
| `single_session_start_running_completed` | 144296.770679791 | `session_running=true`, `session_interrupted=false` |

**시작 지연 646.7ms.** 상한이 4000ms이므로 여유가 6배 이상이다.
`single_graph_phase_timing`은 `build_ms=19.2`, `resolve_and_pre_ms=0.5`, `commit_ms=1.8`로 평소와 같다.

**`camera_session_start_watchdog_fired` 발생 0건** (로그 전체 grep). 즉 정상 경로에서 오탐이 없다.
다만 이것은 **워치독이 실제로 발동하는 상황을 재현한 것이 아니다** — 10-26 프리즈 조건(25분 백그라운드 →
복귀 → 11초 내 모드 3회 전환)은 아직 재현하지 않았다. §3-2 참조.

### 1-2. UIMIN1017A: 표준 비율 필터가 실기기 래스터에서 의도대로 동작한다

`photo_resolution_inventory` (후면 광각, `AVCaptureDeviceTypeBuiltInWideAngleCamera`):

```
advertised (19): 192x144 352x288 480x360 640x480 960x540 1024x768 1280x720 1440x1080
                 1920x1080 2112x1188 1920x1440 2016x1512 2592x1944 3264x2448
                 3840x2160 4224x2376 4224x2384 3696x3024 4032x3024
kept       (17): 192x144 480x360 640x480 960x540 1024x768 1280x720 1440x1080
                 1920x1080 2112x1188 1920x1440 2016x1512 2592x1944 3264x2448
                 3840x2160 4224x2376 4224x2384 4032x3024
dropped     (2): 352x288 3696x3024
```

- 탈락한 두 개는 **둘 다 11:9**(352/288 = 1.222, 3696/3024 = 1.222)다. 사용자가 말한 "두자리 비율"의
  실체가 11:9임을 11 Pro에서도 확인했다(18 Pro Max와 동일한 두 래스터).
- 12MP `4032x3024`(4:3), 16:9 계열 `1920x1080` · `2112x1188` · `3840x2160` · `4224x2376`은 **전부 남았다.**
  `4224x2384`는 16:9에서 0.6% 벗어나지만 허용 오차 0.02 안이라 통과한다(의도된 동작).
- 센서가 광고하는 표준 비율 래스터를 지우지 않는다는 요구를 실기기 데이터로 만족한다.

### 1-3. UIMIN1017A: 종횡비 저장/복원이 실기기에서 통과한다

`ShotGuideTests/CameraModeSettingsStoreTests`를 **기기에서 실행**했다. 이 타깃은 시뮬레이터에서
실행할 수 없어(ScreenCaptureKit 부재) 지금까지 컴파일만 확인했던 것이다.

```
Executed 14 tests, with 0 failures     ** TEST SUCCEEDED **
```

신규 3개 포함:
- `testUIMIN1017AStillAspectSurvivesRelaunchPerMode` — 모드별로 16:9 · 1:1이 저장 후 복원된다.
- `testUIMIN1017AProfileWrittenBeforeTheStillAspectExistedDecodesAsFourByThree` — 필드가 없던 JSON이 4:3.
- `testUIMIN1017AStillAspectAndVideoAspectAreIndependent` — 두 비율이 서로를 바꾸지 않는다.

---

## 2. 검증 중 발견한 것 (수정 완료)

### 2-1. 한 번도 통과한 적 없는 테스트

첫 기기 실행에서 `testMissingNewFieldsUseDefaults`가 실패했다:

```
XCTAssertNil failed: "auto" - Legacy documents keep the nil migration sentinel
```

원인은 내 변경이 아니다. **같은 커밋 `b4e89b6`(2026-09-28)이 서로 모순되는 두 가지를 함께 넣었다.**
`CameraModeSettingsStore.mergingDefaults`가 없는 키를 최신 기본 문서로 채우는데, 같은 커밋의 테스트는
그 키가 `nil`로 남는다고 단언한다. 병합이 이기므로 테스트는 태어날 때부터 실패였고, 타깃이 실행된 적이
없어 아무도 몰랐다.

동작 자체는 무해했다. `nil`과 `.auto` 모두 `effectiveVideoStabilizationIntent`가 `.on`이라 안정화가
꺼지지 않는다. 잘못된 것은 단언뿐이었다. 테스트를 병합의 실제 계약으로 고치고, 센티널이 실제로 필요한
경우(문서에 **명시적 null**이 저장된 경우)를 `testExplicitNullKeepsTheStabilizationMigrationSentinel`로
새로 덮었다.

### 2-2. 버스트는 UI에서 도달할 수 없다 (미수정 — 판단 필요)

TFIX1026B로 `captureBurst`를 고쳤지만, **그 함수를 호출하는 UI 경로가 없다.**

- `CameraControlsView`는 `let onBurst: () -> Void`를 선언·저장만 하고 **호출하지 않는다**(322, 417, 475행).
- `captureBurst()`의 유일한 호출자는 `ShotGuideCameraView:2596`의 `onBurst: { camera.captureBurst() }`다.
- 셔터의 long press는 QuickTake(동영상)로 연결되어 있다(2309행 `LongPressGesture(minimumDuration: 0.35)`).
- `capability.supportsBurst`는 설정되지만 읽는 곳이 없다.

결과적으로 TFIX1026B는 **사용자가 실행할 수 없는 코드**를 고쳤고, 이를 검증하는 테스트도 없다
(`CameraProcessingTests`는 버스트 병합기 픽셀만 본다). 선택지는 셋이다:
① 셔터 제스처에 버스트를 배선한다(QuickTake와 충돌 설계 필요), ② 전용 컨트롤을 만든다,
③ 죽은 경로를 제거한다. 대표 결정이 필요해 손대지 않았다.

---

## 3. 검증하지 못한 것

### 3-1. UI 자동화 — 기기가 Wi-Fi 전용이라 불가

`testUIMIN1017APhotoAspectSelectionSurvivesRelaunch`를 추가해 두 번 실행했고, 둘 다 빌드는 성공했지만
러너가 시작하지 못했다:

```
The test runner failed to initialize for UI testing.
(Underlying Error: Timed out while enabling automation mode.)
```

`pkill -x CoreDeviceService; pkill -x remotepairingd` 후 재시도해도 같았다. 기기는 `connected`,
Developer Mode는 켜져 있고 잠금도 풀려 있으므로, 남은 차이는 **USB 미연결**이다.
`system_profiler SPUSBDataType`에 iPhone이 잡히지 않는다.

**케이블을 꽂으면 이 테스트가 그대로 실행된다.** 그때 확인되는 것:
1. 사진 모드 센서 메뉴에 `Aspect Ratio` 행이 있고, 값이 4:3으로 시작하는가.
2. 4:3 · 16:9 · 1:1 · 9:16 네 선택지가 모두 있는가.
3. 16:9를 고르면 센서 버튼 요약이 16:9로 바뀌는가.
4. 앱을 종료·재실행(초기 모드 인자 없이)해도 16:9인가 — **이번 수정의 핵심.**
5. 해상도 목록에 `3696x3024` · `352x288`이 없고 `4032x3024`는 있는가.
6. video 모드에서는 `Aspect Ratio` 행이 **없는가.**

### 3-2. 나머지 기기 항목

| 항목 | 왜 못 했나 |
|---|---|
| 10-26 프리즈 재현(백그라운드 25분 → 복귀 → 모드 3회 전환) → `watchdog_fired` → 콜드 폴백 복귀 | 25분 대기 + 손 조작이 필요. 자동화 불가 |
| TFIX1026A 24MP 검증(24MP+LUT에서 LUT 유지, `auto_deferred_delivery=false`, 16:9 크롭) | **11 Pro는 24MP가 없다.** 최대가 12MP `4032x3024`이므로 18 Pro Max에서만 가능 |
| TFIX1026B 버스트 보정 | §2-2 — UI 경로 자체가 없음 |
| #16 Horizon 충돌, #19 settle-window A/B, #18 확장 패널 셔터 후보 | UI 자동화 필요(§3-1) |
| iCloud 컨테이너 경로 | 이번에 확인하지 않음 |

---

## 4. 재현 명령

```bash
# 설치
xcrun devicectl device install app --device 00008030-001628201AD2802E \
  "build/testflight/20261026T090616Z/BOKKI CAM-107.xcarchive/Products/Applications/ShotGuide.app"

# 진단 로그
xcrun devicectl device copy from --device 00008030-001628201AD2802E \
  --domain-type appDataContainer --domain-identifier com.taption.shotguide \
  --source "Library/Application Support/ShotGuide/Diagnostics/camera-latest.jsonl" \
  --destination build/device-verify/107-11pro/camera-latest.jsonl

# 기기 단위 테스트 (자동화 모드 불필요 — Wi-Fi로도 된다)
xcodebuild test -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination 'platform=iOS,id=00008030-001628201AD2802E' -derivedDataPath build/dd-device \
  -only-testing:ShotGuideTests/CameraModeSettingsStoreTests \
  -skipPackagePluginValidation -skipMacroValidation \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'

# UI 테스트 (USB 연결 필요)
xcodebuild test -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination 'platform=iOS,id=00008030-001628201AD2802E' -derivedDataPath build/dd-device \
  -only-testing:ShotGuideUITests/ShotGuideUITests/testUIMIN1017APhotoAspectSelectionSurvivesRelaunch \
  -skipPackagePluginValidation -skipMacroValidation \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'
```

로그 사본: `build/device-verify/107-11pro/` (`camera-latest.jsonl`, `store-tests.log`,
`store-tests-2.log`, `aspect-ui-test.log`).
