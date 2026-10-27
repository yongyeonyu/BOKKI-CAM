# 리뷰 — 다방면 코드 리뷰 + 상위 5개 리팩토링 (REVTOP1027)

대상: 작업 트리 `main` @ `33e4c36` + 미커밋 변경. 앱 `ShotGuide/` 139파일·약 9만 줄, 패키지 `ShotGuideCameraKit/Sources` 183파일, `Packages/`.
규칙: `docs/engineering-rules.md` §11 — **확정**은 빌드·테스트·도구 실행 결과가 있는 것, **후보**는 코드를 읽어서만 나온 것이다. 후보는 고치지 않았고 실제 결함이라고 보고하지 않는다.

## 0. 실행한 것과 산출물

| 무엇 | 명령 | 결과 | 산출물 |
|---|---|---|---|
| 기준 빌드(전체 경고 수집) | `xcodebuild … -derivedDataPath /private/tmp/HZBLK92301-device-derived … build` | SUCCEEDED, 고유 경고 174줄 | `/private/tmp/SG2801-devlogs/REVTOP1027/build-baseline.log`, `warnings.txt` |
| 미사용 코드 | `periphery scan --skip-build --index-store-path …/Index.noindex/DataStore --retain-public …` | 477건 → 저장소 전체(테스트 포함) `rg -w` 교차 확인으로 참조 0인 선언 43개 확정 | `periphery.csv`, `unused-confirmed.txt` |
| 리뷰 에이전트 3개 | 읽기 전용(오류 처리·동시성·중복) | 아래 §3·§4·§5 | — |
| 변경 후 앱 빌드 | 같은 DerivedData, `build` | **BUILD SUCCEEDED** | `build-after.log` |
| 변경 후 테스트 타깃 빌드 | 같은 DerivedData, `build-for-testing` | **TEST BUILD SUCCEEDED** | `build-for-testing.log` |
| 호스트 테스트 | `cd ShotGuideCameraKit && swift test --disable-sandbox` | 실패 0 | `kit-tests.log` |
| 호스트 테스트 | `cd Packages/CameraQualityKit && swift test --disable-sandbox` | 수정 전 83건 중 2건 실패(§2.3) → 수정 후 `MediaTrackReadbackTests` 17건 통과 | `quality-tests.log` |
| 감사 | `Scripts/audit_design_tokens.sh`, `Scripts/audit_camera_package_boundaries.sh` | 둘 다 통과 | — |
| 미사용 재스캔 | 같은 periphery 명령 | 477 → 381건 | `periphery-after.csv` |

**실기기 검증은 하지 않았다**(사용자 회사 근무 중, 기기 미연결). 그래서 아래 리팩토링은 동작 보존을 컴파일과 기존 단위 테스트로만 확인했다. `ShotGuideTests`(기기 실행 대상)는 컴파일만 했고 실행하지 않았다.

diff: 36파일 `+300 / −1255`.

---

## 1. 상위 5개 리팩토링 — 완료

| # | 내용 | 위치 | 효과 | 검증 |
|---|---|---|---|---|
| R1 | **확정된 미사용 선언 43개 삭제** — 함수 26, 화면 struct 8, 프로퍼티 9 | 아래 표 | 약 −950줄 | 앱·테스트 타깃 빌드 |
| R2 | `processPending` / `processPendingPriority`의 똑같은 작업 루프를 `processPendingJobs(includeComposition:)` 하나로 | `ShotGuide/DeferredPhotoProcessing.swift` | −28줄 | 빌드. `DeferredPhotoProcessingTests`는 기기 대상이라 미실행 |
| R3 | 녹화 시작 취소·실패 경로에 복붙된 스냅샷 초기화 19줄을 `clearRecordingStartSnapshots()`로 | `ShotGuide/CameraCaptureController.swift` | −18줄, 두 경로가 갈라질 여지 제거 | 빌드 |
| R4 | **앱/패키지에 같은 알고리즘이 두 벌**이던 `maximumAspectCrop`을 앱 쪽이 패키지(`DualAspectCaptureResolution`)에 위임 — §5 "같은 로직의 앱/패키지 사본 금지" 위반 해소 | `ShotGuide/CaptureResolutionModels.swift` | −15줄 | 새 호스트 테스트 `DualAspectCaptureResolutionCropTests` 2건 통과(앱 테스트의 기대값 이식) |
| R5 | 세 곳(`recording_track_readback`·`dual_aspect_…`·`multicam_…`)에서 같은 11개 키를 따로 만들던 진단 필드를 `MovieTrackReadback.timelineDiagnosticFields`로 | `Packages/CameraQualityKit/Sources/CameraMediaProcessing/MediaTrackReadback.swift` + 앱 3곳 | −50줄, 키·포맷 드리프트 방지 | 새 테스트 `testTimelineDiagnosticFieldsFormatSharedKeys` 통과 |

R5의 키 이름과 포맷(`%.6f`, `%.3f`, `"none"`)은 세 곳 모두 이전과 같다. 각 호출처의 고유 키(geometry·fps·`video_decode` 등)는 `merging`으로 그대로 남긴다. 진단 로그 소비 스크립트는 바꿀 필요가 없다.

### R1 삭제 목록 (저장소 전체에서 선언 외 참조 0)

- **CameraCaptureController**: `loadPendingMultiPhotoJob`(117줄), `processPendingDualAspectProcessing`(129줄), `loadPendingDualCapturePhotoSaves`(40줄), `recordMultiPhotoRecoveryAttempt`, `toggleRecording`, `stopQuickTake`, `setQualityLabEnabled`, `qualityLabExportURL`, `deleteAllQualitySamples`, `dualBackSensorRole`
- **CameraCaptureService**: `setHorizonLockMode`, `setHorizonLockOrientation`, `setHorizonLockTransformObserver`, `requestAudioAuthorization`, `currentMicrophoneReadiness`, `currentGraph`, `saveRecoveredPhotoOriginal`, `selectCamera(position:)`, `setFlashMode`
- **화면 struct**:
  - `CameraAdvancedSettingsView`
  - `CameraStabilizationSettingsPanel`
  - `MultiCamAudioWaveformOverlay`
  - `DualAspectAudioWaveformOverlay`
  - `GuideOverlayView`
  - `ModePickerCenterPreferenceKey`
  - `MultiPhotoPreviewLayoutBar`
  - `SensorPreviewMenuOverlay`
- **기타**:
  - `DeferredPhotoProcessing.autoRetryFailedJobs` / `longRunCompletedPhotoIdentifiers`
  - `CameraQualityLab.isOptedIn` / `deleteRecord`
  - `CameraPreview.discardBufferPool` / `swapPanes`
  - `OverlayGridEditorView.bezierPoints`
  - `PendingDualCaptureModels.updatingRenderedAudio`
  - `MultiPhotoCaptureService.setSustainableFormat`(패키지)
  - `AppVersionInfo.displayString`
  - `CameraLevelMonitor.isLevel`
  - `AirPodsTrackRecorder.lastStatus`
  - `HorizonLockFrameProcessor.latestTransform`
  - `RideHUDMapSnapshotProvider.persistentCacheDirectory`
  - `ShotGuideCameraView.showingEditor` / `showingGuides`

**복구 경로 함수 3개(`loadPendingMultiPhotoJob` 등)는 호출처가 없는 옛 경로**다. 현재 복구는 다른 경로가 담당한다. 삭제로 동작은 바뀌지 않지만, 이 이름을 기억하는 사람이 있으면 알아야 하므로 따로 적는다.

### 함께 정리한 경고 6건 (모두 변경 후 빌드 로그에서 사라짐)

- `CameraCaptureController`: 사용하지 않는 `airPodsActive`. 부수효과가 있는 `prepareAirPodsRecording` 호출은 `_ =`로 유지했다.
- `CameraCaptureService`: `var horizonSupportResolution` → `let`
- `CameraNativePreview`: 쓰지 않는 바인딩 `let onBindingRequest` → `!= nil`
- `CameraCaptureController+PerformanceProbe`: 던지지 않는 함수 앞의 `try` 제거
- `SingleCameraSessionRuntime`(패키지): 결과를 버리는 `withLock` 2곳 → `_ =`
- `PortraitDepthMonitor`: `Timer.publish().autoconnect()`를 쓰면서 빠져 있던 `import Combine` 추가

---

## 2. 리뷰 중 확정해서 고친 것 (리팩토링 외)

1. **경계 감사 오탐**: `audit_camera_package_boundaries.sh`가 doc 주석 안의 `AVCapturePhotoOutput` 문자열을 위반으로 셌다(`StillPhotoBakedEffectPolicy.swift:4`). `check_sources`가 `//`·`///` 주석 줄을 건너뛰게 고쳤고, 감사가 통과한다.
2. **디자인 토큰 회귀 +1**: `CameraControlsView.stabilizationTint`의 `.white.opacity(0.35)`를 `BokkiColors.textDisabled.color`(dark 0.38)로 바꿨다.
   - **화면 변화:** 액션 안정화 `unavailable` 아이콘 알파가 0.35 → 0.38로 바뀐다.
   - R1에서 화면 struct를 지우며 리터럴이 더 줄어, 감사 지시대로 기준선을 낮췄다(`white_opacity` 93→87, `black_opacity` 72→71, `system_font_size` 75→74, `corner_radius` 59→58).
3. **기존 테스트 실패 2건**: `MediaTrackReadbackTests`의 `testRejectsAudioVideoStartSkewFromGeneratedMovie`와 `testRejectsPTSRegressionFromGeneratedMovie`.
   - 원인: `cb26e7e`(2026-10-19)가 소스 라벨을 "audio"/"video"로 번역했는데, 테스트 기대값은 "오디오"/"영상"으로 남아 있었다.
   - 테스트 기대값만 맞췄다.

---

## 2b. 후속 수정 — E1·E2·C1·C2 (사용자 요청으로 고침, 실기기 미검증)

| ID | 바꾼 것 | 위치 |
|---|---|---|
| C1 | 시작 워치독 타임아웃 로그가 멈춘 세션의 `isRunning`을 읽지 않고 `"wedged"`를 기록한다 | `ShotGuide/CameraCaptureService.swift` `startSessionWithWatchdog` |
| C2 | 세션 교체가 `isWedged`를 **먼저** 검사한다. 멈춘 세션은 `outputs`를 읽지 않고 바로 격리한다(격리된 세션이 출력을 계속 붙잡고 있으므로 따로 보관할 필요가 없다) | `ShotGuideCameraKit/Sources/SingleCameraModeRuntime/SingleCameraSessionRuntime.swift` `replaceActiveSession` |
| E1 | 정지 후 트랙 검사가 실패해도 **테이크를 지우지 않고** 평소 저장 경로를 계속 탄다. 진단 `recording_readback_failed_footage_kept`(mode·expects_audio·reason)와 결과 메타데이터 `recordingReadbackFailure`를 남긴다. 이후 실패 경로는 원본을 지우지 않는다는 것도 확인했다 | `CameraCaptureService.stopRecording` |
| E2 | **대표님 결정(2026-10-27): 실패한 시작이 이미 쓴 클립은 사진첩에 저장한다.** 처음에는 삭제하도록 고쳤으나 이 결정에 따라 되돌렸다. 기존 코드가 이미 그렇게 동작한다(늦게 온 `didFinish` → unsolicited-finish 경로 → 정상 마감이면 Photos 저장). 이 동작이 의도라는 주석만 시작 catch에 남겼다. 결과적으로 동작 변경은 없다 | `CameraCaptureService` 시작 catch |
| C3 | 시작 상태 워치독(1.1초)이 메인에서 `isInterrupted`를 읽지 않는다. 0.25초 제한이 있는 off-main 읽기(`sessionStateSnapshot`)를 쓰고, 읽은 뒤 조건을 다시 확인한다 | `CameraCaptureController.startStatusWatchdog` |
| C4 | 시작 재시도와 알림 억제 경로도 같은 헬퍼를 쓴다. 진단의 `session_running`/`session_interrupted`는 읽기가 제한 시간을 넘기면 `"unknown"`이 된다 | `CameraCaptureController.recoverFromStartFailure` |
| C5 | 인터럽트 시작·종료 옵저버가 세션 상태를 메인에서 읽지 않는다. 녹화 마감·취소·프리뷰 재개는 기다리지 않고 바로 실행되고, `capture_session_interrupted`/`…_ended` 이벤트는 off-main 읽기가 끝나면 기록된다(이벤트 순서가 조치 로그보다 최대 0.25초 늦을 수 있음) | `CameraCaptureController` 알림 옵저버 |
| C11 | `stageSingleVideoForDeferredSave`(영상 원본 copy/move)를 `async`로 바꾸고 파일 작업을 `Task.detached`에서 실행한다. 호출 4곳은 `try await` | `CameraCaptureController` |

검증:
- `build-for-testing` **TEST BUILD SUCCEEDED**(`build-fixes.log`, 새 경고 없음)
- `ShotGuideCameraKit` 호스트 테스트 실패 0(`kit-tests-fixes.log`)

**실기기에서 재현·확인하지 않았다.** 완료로 보려면 다음을 확인해야 한다.
- E1: 녹화 중 에어팟·마이크를 끊어 오디오 트랙 없는 테이크를 만들고, Photos 저장과 진단 이벤트를 확인
- E2: 시작 타임아웃을 유도해 Photos에 클립이 남지 않는지와 `recording_failed_staging_removed stage=start_abandoned`를 확인
- C1·C2: 멈춘 시작을 재현해(포트레이트 전환 반복) 복구되는지 확인

C3–C5·C11 검증: `build-for-testing` **TEST BUILD SUCCEEDED**(`build-fixes2.log`, 새 경고 없음).
실기기 확인 방법:
- C3–C5: 인물 모드 전환 반복이나 FaceTime 인터럽트 중에 메인 멈춤과 `0x8BADF00D`가 없는지
- C11: 4K 장시간 녹화 후 저장 중에 UI가 반응하는지

## 3. 오류·예외 경로 리뷰 — 후보 (E1·E2는 §2b에서 수정, 나머지는 미수정, 실기기 재현 필요)

전체적으로 continuation·begin/commit·잠금 해제는 모든 경로에서 잘 닫힌다.
- `try!` 2곳·`as!` 2곳·`fatalError` 7곳은 모두 안전하다(정적 정규식, `layerClass`, `init(coder:)`).
- 아래 후보는 단일 카메라 녹화 수명주기(`CameraCaptureService.swift`)에 모여 있다. **사용자 영상 유실과 관련된 후보라 우선순위가 높다.**

| 순위 | 위치 | 후보 | 확신 |
|---|---|---|---|
| E1 | `CameraCaptureService` readback 실패 catch | 정지 후 트랙 검사가 실패하면(오디오 트랙 없음 등) `removeFailedRecording`이 **테이크 전체를 지운다**. 멀티캠은 같은 상황에서 보존한다 | 높음 |
| E2 | 녹화 시작 타임아웃/취소 catch | `stopRecording()`만 하고 lifecycle generation을 올리지 않는다. 나중 `didFinish`가 "unsolicited finish"로 처리되어, 실패로 보고된 클립이 Photos에 저장될 수 있다 | 중상 |
| E3 | 정지 30초 타임아웃 | 시스템이 아직 쓰고 있을 수 있는 파일을 지운다 | 중 |
| E4 | 마이크 입력 추가 | `try? commit` 실패를 무시하고 `currentAudioInput`을 세팅한다. 이후 테이크가 계속 무음이 되고, E1과 결합하면 삭제로 이어진다 | 중 |
| E5 | 오디오 장치 교체 | commit 실패를 무시한 채 새 입력을 기록한다 | 중 |
| E6 | Horizon Lock / 타임랩스 출력 부착 | `defer { try? commit }`라서 실패해도 성공으로 반환된다 | 중 |
| E7 | 타임랩스 가로 크롭 실패 | 원본이 앱 저장소에만 남고 Photos 저장·복구 작업이 없다 | 중 |
| E8 | 시네마틱 파생본 저장 실패 | 원본은 저장됐는데 녹화 실패로 표시된다 | 중 |
| E9 | 초점 잠금 | 기존 continuation을 덮어쓰고, 이전 타임아웃을 취소하지 않는다 | 중하 |
| E10 | 프리뷰 depth commit 실패 | 실패해도 `applied`로 집계된다 | 낮음 |

## 4. 동시성 리뷰 — 후보 (C1–C5·C11은 §2b에서 수정, 나머지는 미수정)

프로젝트 규칙 1(메인 스레드에서 세션 상태 읽기 금지)과 4(전환당 commit 1회) 기준이다.

| 순위 | 위치 | 후보 | 확신 |
|---|---|---|---|
| C1 | `CameraCaptureService.swift:819` `startSessionWithWatchdog` | 타임아웃 로그가 **멈춘 세션의 `isRunning`을 읽어** 액터가 영구히 막힌다. 4초 워치독이 무력화된다 | 높음 |
| C2 | `SingleCameraSessionRuntime.swift:97-99` | 세션 교체가 `isWedged` 검사 전에 `oldSession.outputs`를 읽는다 | 높음 |
| C3–C5 | `CameraCaptureController.swift:7677`·`7467`·`12212` 부근 | 시작 상태 워치독·재시도·인터럽트 옵저버가 **메인에서** `isInterrupted`/`isRunning`을 읽는다. 느린 시작과 겹치면 `0x8BADF00D` | 높음 |
| C6–C8 | 멀티캠 준비 확인, SwiftUI body 리드백, 멀티포토 옵저버 | 같은 종류(메인 또는 임의 스레드에서 읽음) | 중 |
| C9 | 싱크 세대 변경 | `updateVideoDataDelegate` + `updatePreviewDepthOutput`이 commit을 2회 한다(인물 모드 depth commit은 약 1.25초) | 높음 |
| C10 | 녹화 시작 | 그래프 변경이 commit 최대 4회로 흩어져 있다 | 높음 |
| C11 | `CameraCaptureController.swift` `stageSingleVideoForDeferredSave` | 메인 액터에서 영상 파일 전체를 `copyItem`한다(4K 수 GB) | 높음 |
| C12 | `CameraCaptureService.swift:4518` | 세션 교체가 wedge 검사 없이 `isRunning`을 읽는다 | 중 |

확인 결과 문제없음: `main.sync` 0곳, Timer·NotificationCenter·KVO는 모두 `[weak self]`로 등록하고 해제한다. `@unchecked Sendable` 클래스는 모두 잠금으로 보호한다. 프레임 콜백의 `@Published` 갱신은 4–10 Hz로 스로틀되어 있다.

## 5. 다음 리팩토링 후보 (이번에 안 함)

| 후보 | 위치 | 예상 | 위험 |
|---|---|---|---|
| `CaptureResult` "필드만 바꾼 사본" 15곳 → `replacing(...)` | `CameraCaptureService.swift` 외 | −90줄 | 중하. 모든 사본이 `pendingSave`를 nil로 떨어뜨리는 현재 동작을 보존해야 함 |
| `makeUIView`/`updateUIView` 중복 configure → `apply(to:)` | `CameraPreview.swift` 2곳, `CameraLUTPreview.swift`, `CameraNativePreview.swift` | −75줄 | 낮음(UI라 컴파일만 검증 가능) |
| `processVideoStages` 4단계 골격 → `runVideoStage(...)` | `DeferredCaptureProcessing.swift:1826-2049` | −50줄 | 중 |
| `reusableCheckpoint`/`reusableVideoOutput` 후보 선택 루프 | `DeferredCaptureProcessing.swift` | −18줄 | 중하(저널 쓰기 차이 보존) |
| 슬로모션 retime 구성 2곳, `max(fps/30, 2)` 3곳 | `CameraCaptureService`·`DeferredCaptureProcessing` | −20줄 | 낮음 |

**남은 경고**(이번 범위 밖):
- iOS 26 `AVVideoComposition` 계열 deprecated 15건, CIKernel 8건
- Swift 6 모드에서 오류가 될 명시적 `self`·Sendable 캡처 약 15건
- periphery 잔여 381건: 대부분 미사용 import(module) 196건과 쓰기만 하는 프로퍼티 93건이며, 테스트 전용 사용까지 확인하지 않았다

## 6. 작업 중 실수와 복구 (기록)

periphery 줄 번호로 선언을 지우는 스크립트에 결함이 두 개 있었다. 둘 다 이 리포트 작성 전에 복구했다.

1. **속성 줄 인식 오류**: 역방향 스캔이 위쪽의 `@State …` 선언 줄을 속성으로 보고 함께 지웠다(`ShotGuideCameraView` 19줄, `CameraLevelMonitor.alignment`). 지워진 줄을 복원했다.
2. **줄 번호 어긋남**: periphery 줄 번호는 기준 빌드 시점 기준인데, `CameraCaptureController`·`CameraCaptureService`·`DeferredPhotoProcessing`은 그 뒤 R2·R3·R5로 줄 수가 바뀌어 있었다. 그래서 다른 위치가 지워졌다.
   - 복구: 세 파일을 HEAD로 되돌리고, 앞선 의도된 변경(액션 네이티브, R2, R3, R5)을 다시 적용했다.
   - 그다음 **이름 기준**(선언 줄 정규식, 파일당 정확히 1개 일치 단언)으로 다시 지웠다.
   - 잘못 지워졌던 사본은 `/private/tmp/SG2801-devlogs/REVTOP1027/broken/`에 보관했다.

최종 상태는 §0의 빌드·테스트 결과로 확인했다.

## 7. 정리

- iPhone Duo 시뮬레이터 산출물은 대표님 결정으로 폐기했다. 기록은 `test.md` DUOSIM1027.
- 같은 앞부분에서 기본 DerivedData로 기기 빌드를 몇 번 했다(§6 "DerivedData 하나만" 위반). 이번 리뷰부터는 고정 경로만 사용했다.

## 8. 2차 수정 (같은 날, 대표님 요청 "2·3·4 실행")

- **E3–E10 수정**:
  - E3: 정지 타임아웃이 나도 파일을 보존하고, 늦게 오는 `didFinish`가 저장한다.
  - E4·E5: 마이크 추가·교체가 commit 실패를 존중한다.
  - E6: Horizon·타임랩스 출력 부착에서 commit 실패를 던진다.
  - E7: 가로 프레이밍이 실패하면 원본을 저장한다(`video_framing_failed_original_kept`).
  - E8: 시네마틱 파생본 저장 실패를 녹화 실패와 분리한다.
  - E9: 앞선 초점 대기를 취소한다.
  - E10: depth commit이 실패하면 `commit_failed`로 기록한다.
- **C6–C9, C12 수정**:
  - C6: 멀티캠 ready를 off-main에서 제한 시간을 두고 읽는다.
  - C7: UI 리드백이 세션을 읽지 않는다.
  - C8: 멀티포토 옵저버가 `queue`에서 읽는다.
  - C9: commit 중첩으로 2회를 1회로 줄였다.
  - C12: wedge 상태를 먼저 확인한다.
  - **C10은 미수정**: 녹화 시작 commit 사이에 await(안정화 정착, Horizon 준비)가 있어서 합칠 수 없다. 합치면 E4의 실패 감지도 깨진다.
- **리팩토링**: `CaptureResult.replacing`(15곳 변환, 필드 전부를 바꾸는 2곳은 원래 형태 유지), 프리뷰 make/update 4쌍을 `apply(to:)`로 통합(−58줄).
- **경고**: 전체 재빌드 기준 고유 경고 174 → **3**.
  - 남은 3건:
    - CI 필터 합성 2건: LUT와 DualAspect의 CI 경로. iOS 26용 `Configuration` 대체가 없고, 대체 initializer는 iOS 27 전용이다.
    - `BubbleLevelHaptics`의 async 제안 1건: 시작 대기 구조를 바꿔야 해서 그대로 두었다.
  - CIKernel 8곳은 Metal로 교체했다(`CameraMetalImageKernels`, 기존 결과와 최대 차이 0.66/255). `VTSessionCopyProperty`가 매번 참조 하나씩 새던 문제도 고쳤다.
- **미사용 코드**: 미사용 import 200개와 연쇄로 생긴 미사용 선언 3개를 지웠다. 빌드 오류 없이 한 번에 통과했다.
- **검증**: `build-for-testing` 성공, ShotGuideCameraKit 822 / CameraQualityKit 127 통과·실패 0, 감사 통과. **실기기 미검증.**

## 9. C10 일부 수정 (TestFlight 110 이후, 미커밋)

- 타임랩스 녹화 시작에서 출력 부착과 델리게이트 갱신을 바깥 configuration 블록 하나로 묶어, live-graph commit 2회를 1회로 줄였다(`CameraCaptureService.startRecording`).
- 바깥 commit이 실패하면 예외를 던지므로 E6 규칙("실패한 부착을 성공으로 보고하지 않음")은 그대로 유지된다.
- **묶지 않은 것**:
  - `configureSession` + 마이크 추가: `configureSession`이 세션을 다시 시작할 수 있는데, 열린 configuration 블록 안에서 `startRunning`을 호출하면 예외가 난다.
  - Horizon 경로: 출력 부착 뒤에 await가 이어진다.
- 검증: `build-for-testing` 성공. **실기기 미검증**(모드 전환·녹화 시작 지연 측정 필요).
