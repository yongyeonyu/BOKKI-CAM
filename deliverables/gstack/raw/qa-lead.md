# QA / 출시 게이트 — BOKKI CAM 1.0.3 (빌드 42, HEAD `4586029`)

작성: qa-lead · 2026-10-24 · 코드 수정 없음 · 실기기 설치/조작 없음 · 커밋/배포 없음

## 한 줄 결론

🔴 **호스트 근거만으로 출시 불가.** 빌드 42는 iOS 기기 대상 Debug 빌드 성공(1.0.3(42), 오류 0)이고 신규 정책 테스트 10개가 전부 통과했지만, 이번 릴리스의 두 동작 변경(시작 유예·재시도, 4K 크롭을 writer 경로로 이동)은 **실기기에서 한 번도 발동·측정된 적이 없고**, 두 번째 변경은 4K 4:3/1:1 녹화를 기존 MovieFileOutput 경로에서 완전히 다른 writer 경로로 바꾼다. 프로젝트 규칙(build/install/unit test로 실기기 항목을 통과 처리하지 않음)에 따라 기기 확인 전에는 통과로 볼 수 없다.

---

## 1. 실행한 명령과 실제 결과

| # | 명령 | 결과 | 소요 |
|---|---|---|---|
| 1 | `cd ShotGuideCameraKit && swift test` | ❌ **실패(빌드 단계)** — `sandbox-exec: sandbox_apply: Operation not permitted` (SwiftPM 자체 샌드박스) | 11s |
| 2 | `swift test --disable-sandbox` (패키지 전체) | ❌ **실패(컴파일)** — macOS 호스트에서 `CameraHardwareKit`가 iOS 전용 API 사용 | 4m28s |
| 3 | 호스트 하네스 `/private/tmp/gstack-qa-host` (HEAD 소스 symlink) `swift test --disable-sandbox` | ✅ **10 PASS / 0 FAIL** (VideoModes 6 + CameraModesKit 4), 0.004s | 20s |
| 4 | `xcodebuild … -destination 'generic/platform=iOS Simulator' … build` | ❌ **실패** — 140건 전부 매크로 플러그인 오류(`Observable`/`ObservationIgnored`) | 3m49s |
| 5 | 같은 명령, 샌드박스 해제 후 재실행 | ❌ **실패** — 매크로 오류 소멸, 이후 `Clang dependency scanning failure` + `Unable to resolve module dependency: 'ScreenCaptureKit'` | 18s / 1m15s |
| 6 | `xcodebuild … -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox' build` | ✅ **BUILD SUCCEEDED** — 1.0.3(42), 오류 0, 경고 172 | 6m52s |
| 7 | 매크로 환경 재현 프로브 (저장소 무관 3줄 파일) | ❌ `sandbox-exec: sandbox_apply: Operation not permitted` → 모든 SDK에서 동일 | 즉시 |
| 8 | `ScreenCaptureKit` 모듈 확인 (clang) | 시뮬레이터 SDK: **모듈 없음** / 기기 SDK: **정상** | 즉시 |

빌드 산출물: `/private/tmp/gstack-qa-dd-dev/Build/Products/Debug-iphoneos/ShotGuide.app` (97MB, `CFBundleShortVersionString=1.0.3`, `CFBundleVersion=42`, `com.taption.shotguide`).
로그: `/private/tmp/gstack-qa-build-dev.log`(성공), `gstack-qa-build2/3/4.log`(실패), `/private/tmp/gstack-qa-host/`(하네스).

### 기기 상태 (사실 기록)
- `xcrun devicectl list devices`: iPhone 11 Pro `unavailable`, iPhone 18 Pro Max `available (paired)`·**미연결**, iPad Pro `available (paired)`, 그리고 **시뮬레이터 `BOKKI-verify`/`BOKKI-verify2`가 이미 Booted 상태**(내가 생성·부팅한 것 아님).
- 실기기 설치·실행·조작은 0건. 시뮬레이터 생성/런타임 다운로드 0건.

---

## 2. 실패·경고 상세

### 2-1. 패키지 전체 `swift test`는 호스트에서 불가 (환경 제약, 코드 결함 아님)
`ShotGuideCameraKit`는 iOS 전용 패키지다. macOS 타깃으로 빌드하면 다음이 컴파일 오류가 된다.
```
CameraHardwareKit/CameraMacroFocusControl.swift:28: 'isAutoFocusRangeRestrictionSupported' is unavailable in macOS
CameraHardwareKit/CameraMacroFocusControl.swift:29: 'autoFocusRangeRestriction' is unavailable in macOS
CameraHardwareKit/CameraMacroFocusControl.swift:30: 'builtInUltraWideCamera' is unavailable in macOS
```
→ `docs/development-validation.md`의 과거 "host 6 PASS/8 PASS"는 **저장소 전체가 아니라 정책 파일만 복사한 별도 하네스** 결과다. 이번에도 같은 방식(HEAD 소스 symlink)으로 재현했고 그 결과가 10 PASS다. **패키지 전체 테스트 수는 이번 릴리스에서 확인되지 않았다.**

### 2-2. Xcode 툴체인 매크로 플러그인 장애 (환경)
저장소와 무관한 3줄 파일(`@Observable final class Probe {}`)로 재현:
```
sandbox-exec: sandbox_apply: Operation not permitted
error: external macro implementation type 'ObservationMacros.ObservableMacro' could not be found …
       swift-plugin-server produced malformed response
```
iOS 시뮬레이터/iOS 기기/macOS SDK **모두 동일**. 즉 현재 이 Mac에서는 샌드박스 없이 swiftc를 호출해야 매크로가 확장된다. 해결: `OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'`. 이 플래그 없이 얻은 빌드 실패는 **코드 근거로 쓰면 안 된다.**

### 2-3. 시뮬레이터 목적지 빌드는 이 앱에서 원래 불가 (릴리스 무관)
`ShotGuide/PiPScreenCaptureFallback.swift:9`의 `import ScreenCaptureKit`. 시뮬레이터 SDK에는 이 모듈이 없고 기기 SDK에는 있다(위 표 #8). 따라서 팀리드가 제안한 `generic/platform=iOS Simulator` 빌드는 **빌드 42 이전부터 성립하지 않는 목적지**이며, 릴리스 판정 근거로 쓸 수 없다. 기기 목적지 빌드(#6)로 대체했다.

### 2-4. 빌드 경고 172건 — 차단 아님, 다만 미래 위험
- 대부분 deprecation: Core Image `init(source:)` 32, `AVMutableVideoComposition*` 계열 30, `AVAssetExportSession.status/error` 16, `usesCPUOnly` 4.
- **Swift 6 언어 모드에서 오류가 되는 경고**가 14건: `AVAssetWriter` non-Sendable 캡처 8, `captured var 'horizonOutputs'` 4, `NSValue` Sendable 4 등. 현재 앱 타깃은 Swift 5 모드로 컴파일되어 통과하지만, 모드 전환 시 컴파일이 깨진다.
- 이번 두 커밋이 건드린 파일에서 **새로 생긴 경고는 없다**. `CameraCaptureService`의 경고는 기존 `applyVideoAspectCropIfNeeded`의 export API deprecation이고, `CameraCaptureController:8174`의 `airPodsActive` 미사용 경고도 기존 코드다.

### 2-5. 저장소 상태
내가 만든 변경: `deliverables/`(이 문서)뿐. `ShotGuideCameraKit/.build/`(6.3GB)는 `swift test`가 만든 산출물이며 `.gitignore`에 포함되어 추적되지 않는다(삭제하지 않음). 기존 수정 `New_Chat.md`, `docs/README.md`, 신규 `docs/app-support-privacy.md`는 내 작업 이전부터 있던 것이다.

---

## 3. 기기 필요 수락 항목 (전부 UNVERIFIED)

판정 원칙: 시뮬레이터·호스트 결과는 근거가 아니다. 실기기(iPhone 11 Pro / iPhone 18 Pro Max)에서 아래를 실제로 수행해야 통과다.

| # | 시나리오 | 절차 | 판정 기준 | 현재 상태 |
|---|---|---|---|---|
| D1 | 잠금 상태에서 앱 실행 | 기기 잠금 → 아이콘 실행 → 잠금 해제 | 잠금 중 크래시·`No camera is available` 노출 없음. 해제 후 3초 내 `previewing` | UNVERIFIED |
| D2 | 비활성/백그라운드 시작 | 앱을 백그라운드로 보낸 뒤 scene 재활성, 직후 카메라 진입 | 검은 미리보기 없이 복구. 로그에 `single_session_start_readiness_wait` 또는 `camera_start_retry_*` 기록 | UNVERIFIED (문서상 유예·재시도 경로는 **기기 발동 사례 0**) |
| D3 | 다른 클라이언트가 카메라 점유 중 실행 | Apple 카메라 실행 상태에서 BOKKI CAM 전환 | 오류 문구 없이 세션 인계 후 정상 미리보기 | UNVERIFIED |
| D4 | 재시도 소진 경로 | 카메라를 계속 점유한 채 실행 유지 | 3회(0.5/1/2s) 후 Photo 대체. `camera_start_retry_exhausted` 기록. **체감 대기 시간 ≤ ~15s** | UNVERIFIED |
| D5 | 재시도 대기 중 조작 | 재시도 지연 구간에 셔터·모드 버튼 연타 | 중복 시작·이중 세션 없음(`camera_start_retry_skipped`), 크래시 없음 | UNVERIFIED |
| D6 | **4K 4:3 영상(가로)** | Video, 4K, 4:3, 30fps, 5초 녹화 | 저장 파일 2880×2160, 종횡비 4:3, 오디오 트랙 1개, 길이 5.0±0.35s | UNVERIFIED |
| D7 | **4K 4:3 영상(세로)** | 기기 세로 고정, 4K, 4:3, 5초 | 저장 파일 2160×2880, 회전 메타데이터 정상 | UNVERIFIED |
| D8 | **4K 1:1 영상** | Video, 4K, 1:1, 5초 | 2160×2160 저장 | UNVERIFIED |
| D9 | Stop→저장 시간 | D6를 3회 반복, 정지 후 앱 저장 완료까지 계측 | 이전 빌드 대비 4K 4:3 후처리(1.3~2.0s)가 **사라져야** 함. `stop_seconds`/`video_aspect_crop_applied` 로그가 **나오지 않아야** 정상 | UNVERIFIED (개선 주장 근거 없음) |
| D10 | 이중 크롭 없음 | D6 저장본 픽셀 확인 | 가장자리가 한 번만 잘림(2회 크롭 시 화각이 좁아짐). `writer_final_aspect_crop_applied=true` | UNVERIFIED |
| D11 | 오디오 (writer 경로) | D6에서 말소리 녹음 | 오디오 트랙 존재, 영상 대비 립싱크 오차 ≤100ms, 무음/깨짐 없음 | UNVERIFIED (경로가 MovieFileOutput → 공유 writer로 변경됨) |
| D12 | 안정화 | D6을 손으로 흔들며 촬영 | 하드웨어 EIS 적용(이전 MovieFileOutput 촬영과 흔들림 보정 체감 동일) | UNVERIFIED |
| D13 | A13 실시간 인코딩 여유 | **iPhone 11 Pro**에서 4K30 4:3 60초 연속 | 프레임 드롭 없음, 발열 serious 미도달, Stop 지연 없음 | UNVERIFIED (A13 여유 측정 전이라고 커밋에 명시) |
| D14 | 4K60 회귀 | 4K60 5초 (기존 writer 경로) | 기존과 동일하게 저장·재생 | UNVERIFIED |
| D15 | 비율 전환 비용 | 4K에서 16:9 ↔ 4:3 ↔ 1:1 전환 시간 측정 | 그래프 교체가 새로 발생(공유 writer 경로 진입). 목표(교차 ≤600ms) 유지 여부 확인 | UNVERIFIED (**신규 회귀 위험**) |
| D16 | 제외 경로 유지 | 4K 4:3 + 호라이즌 락 / 타임랩스 / 시네마틱 | 기존 MovieFileOutput 경로 유지, 저장 정상 | UNVERIFIED |
| D17 | 4K 미만 회귀 | 1080p 4:3, 1080p 1:1 5초 | 후처리 크롭 유지, 결과 동일 | UNVERIFIED |
| D18 | 다중 입력 오디오 | AirPods + 내장 마이크 동시, 합성/ClearScene 저장 | 3개 초과 라우트도 믹스됨, `dropped_route_ids` 비어 있음, 클리핑·위상 문제 없음 | UNVERIFIED (**코드 리뷰 수정으로 라우트 상한 제거됨**) |
| D19 | 사진·모드 전환 회귀 | Photo↔Video↔Creator 3회씩 | 크래시 없음, 미리보기 검음 없음 | UNVERIFIED |

### 코드 정적 검토에서 확인한 위험 (기기에서 반드시 볼 것)

1. **D15 — 비율 전환 그래프 교체**: `usesSharedHighRateMovieData`가 이제 `aspectRatio`에 의존한다(`CameraCaptureService.swift:4942-4956`). 이 값이 `CaptureGraphDescriptor.movieOutput`을 바꾸므로(`CameraModePolicyRegistry.swift:96-115`), 4K에서 16:9 ↔ 4:3 전환은 `requiresStoppedAudioTransition=true`가 되어 세션 정지→재시작이 필요하다. SPDOPT1021의 목적이 전환 단축인데, 비율 전환은 오히려 무거워졌을 수 있다.
2. **D4 — 최악 대기 시간**: 시작 실패 시 유예 3s × (최초 1회 + 재시도 3회) + 백오프 0.5/1/2s ≈ **최대 15.5초** 동안 미리보기 없이 대기한 뒤 Photo로 대체된다(`CameraCaptureService.waitForRunningSession`, `CameraCaptureController.recoverFromStartFailure`). 이전에는 즉시 실패였다. 잠금 상태 실행에서 체감 악화 여부를 봐야 한다.
3. **D5 — 재시도 중 UI 상태**: 재시도 예약 시 `isBusy=false`, `isModeTransitioning=false`, `startupTask=nil`로 되돌린다. 세션이 없는데 UI는 유휴로 보이므로 그 사이 셔터·모드 입력이 들어올 수 있다. 중복 시작 가드(`camera_start_retry_skipped`)가 실제로 막는지 확인 필요.
4. **D11/D12 — writer 경로 차이**: 4K 4:3은 이제 `HorizonLockRecorder` 계열 writer로 인코딩된다. 오디오 설정은 `recommendedAudioSettingsForAssetWriter`로, 안정화·프레임 페이싱은 MovieFileOutput과 다르다. 커밋 메시지도 "이 경로의 오디오·안정화 동작이 MovieFileOutput과 다를 수 있다"고 명시한다.
5. **D18 — 오디오 라우트 상한 제거**: `AudioCompanionMovieProcessor`에서 3개 초과 라우트를 버리던 로직(`route_cap_3_dropped`)과 `droppedRouteIDs` 계산이 삭제되어 모든 고유 입력이 믹스된다. 입력이 많을 때 레벨·클리핑이 달라진다.

---

## 4. 테스트 커버리지 갭

### `SingleCameraStartReadinessPolicyTests` (4 테스트, 전부 PASS)
커버: `classify()` 진리표 4조합(interrupted 우선), 상수(유예 3s·폴링 50ms·최대 3회·0.5/1/2s·0/4회는 nil).
**미커버(전부 앱 타깃, 테스트 없음)**
- `CameraCaptureService.waitForRunningSession`의 실제 폴링 루프·deadline·`checkpoint()` 취소 전파·타임아웃 시 `lifecycle=.failed`·`single_session_start_readiness_wait`/`_running_timeout` 진단.
- `CameraCaptureController.waitForRunningUninterruptedSession`의 `Task.isCancelled` 분기와 `camera_native_preview_readiness_timeout`.
- `recoverFromStartFailure`의 재시도 분기: 시도 카운터 증가, `lifecycleGeneration` 가드, `startupTask == nil && !hasActiveCaptureSession` 스킵 조건, 소진 후 Photo 대체.
- `CaptureLifecycleTaskCoordinator.cancelStartupRetry` / scene 활성화 시 카운터 리셋.
- **경합**: 재시도 타이머와 scene 활성화 재시작이 동시에 일어날 때의 이중 시작 방지.
- 재시도 중 사용자 stop/모드 전환 시 타이머 정리.

### `SharedMovieDataAspectCropPolicyTests` (6 테스트, 전부 PASS)
커버: 3840×2160→4:3·1:1 = true, 4032×3024 4:3 = false, nil/16:9 = false, 4K 미만 = false, 잘못된 입력(0, 0비율, NaN) = false, `requiresSharedHighRateMovieData`의 기존 60fps/12MP 경로와 horizon·interval·cinematic 제외.
**미커버**
- **유일한 프로덕션 호출부** `CameraCaptureService.usesSharedHighRateMovieData`의 매핑(`forcesLandscapeVideoOutput ? landscapeRatio : aspectCropRatio`) — 여기서 비율이 recorder의 `finalDisplayAspectRatio`와 어긋나면 이중 크롭 또는 미크롭이 된다. 단위 테스트 0.
- `VideoFramingGeometry.landscapeRatio`의 9:16/16:9/4:3/1:1 값(forceLandscape 경로).
- `.automatic` 해상도(width=height=0) → 항상 false. 자동 해상도가 4K로 해석되는 기기에서 크롭 경로를 못 타는지 미확인.
- 짝수 반올림 경계(홀수 픽셀 비율) 케이스.
- writer가 실제로 크롭을 적용했다는 readback(`didApplyFinalAspectCrop=true`)과 **후처리 크롭 생략**의 연결. `ShotGuideTests/HorizonLockRecorderTests.testCROPBOX001`이 1920×1080 소스로 writer 크롭 자체는 검증하지만, 이번 4K 라우팅·후처리 생략 조합은 아니다(그 테스트도 이번에 실행하지 않음).
- 저장 파일 종횡비/오디오/안정화 — 기기 전용, 자동화 없음.

### 실행하지 않은 테스트 (UNVERIFIED)
`ShotGuideTests` 전체, `ShotGuideUITests` 전체, `HorizonLockRecorderTests` 포함 앱 타깃 테스트 일체. 이유: 기기 미연결 + 시뮬레이터 목적지 빌드 불가(ScreenCaptureKit) + 카메라 의존 테스트는 시뮬레이터에서 무의미. 커밋 메시지가 인용한 "iPad 834 PASS"는 **이번 HEAD의 내 실행 결과가 아니다**(과거 근거 인용).

---

## 5. 출시 게이트 판정

**판정: 🔴 호스트 근거만으로 출시 불가 (기기 확인 후 재판정)**

지금 호스트로 **검증된 것**
- 빌드 42가 iOS 기기 대상으로 컴파일된다: Debug, 1.0.3(42), 오류 0. (Release archive/서명/업로드는 이번 범위 아님 — 미검증)
- 신규/변경 정책 2종의 순수 로직: 10 테스트 PASS. 4K 4:3·1:1에서 writer 경로 선택, 4K 미만·16:9·호라이즌·타임랩스·시네마틱 제외, 재시도 백오프 상수.
- 변경 파일에서 새 경고 없음, 저장소 무변경.

**검증되지 않은 것 (출시 판단에 직접 걸리는 것)**
- 4K 4:3/1:1 녹화의 **실제 저장 결과**: 해상도·종횡비·오디오 트랙·립싱크·안정화·프레임 드롭 (D6~D13). 이 경로는 이번 릴리스에서 처음 writer로 옮겨졌고 기기 측정 기록이 없다.
- Stop→저장 단축 효과의 실측(D9). 개선은 **주장일 뿐 근거 없음**.
- 시작 유예·재시도의 실제 발동(D1~D5). 문서에도 "기기 발동 사례 없음"으로 적혀 있다.
- 비율 전환 시간 회귀(D15), 다중 입력 오디오 믹스 변경(D18).

**결론**
- 빌드 42를 **지금 TestFlight/심사에 올리는 것은 권고하지 않는다.** 두 동작 변경 중 하나라도 실기기에서 어긋나면 4K 4:3 영상(제품의 주요 촬영 조합)이 통째로 깨지거나, 잠금 상태 시작이 최대 15초 지연될 수 있다. 되돌리기 수단은 있으나(`requestedLandscapeCropRatio` 인자 제거 / 재시도 정책 비활성) 배포 후에는 사용자 기기에서만 드러난다.
- **최소 출시 조건**: D6·D7·D8·D9·D11·D12·D13 (4K 크롭 경로) + D1·D2·D4 (시작 경로)를 iPhone 11 Pro와 iPhone 18 Pro Max에서 수행하고 로그(`writer_final_aspect_crop_applied`, `video_aspect_crop_applied`, `camera_start_retry_*`)로 확인. D15·D18은 회귀 감시 항목.
- 호스트 증거만으로 통과 처리한 항목: **없음**. 위 표의 모든 기기 항목은 UNVERIFIED로 남긴다.
