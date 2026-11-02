# ADR ARCHHW1031: 코드 구조 정리와 하드웨어 자원 사용 최적화

**Status:** Accepted — **Option B (캡처 엔진 재작성)**, 2026-10-31 대표님 선택. 측정은 아이폰11 전후 비교.
**Date:** 2026-10-31
**Deciders:** 대표님

요청: "코드 구조 최적화, HW 리소스 최적화 사용으로 개조."

이 문서는 결정을 위한 근거와 선택지를 정리한다. 코드는 아직 바꾸지 않았다. 아래 수치는 2026-10-31 소스(`2bfd346` + 다른 세션의 미커밋 변경)를 읽어서 얻은 것이다. 실행 시간·발열·전력 측정값이 아니다.

## Context

### 지켜야 하는 규칙 (`docs/engineering-rules.md`)
- §4 성능 기준 기기는 **iPhone 11 Pro(A13)**. 성능 개선은 같은 장면·설정·발열 조건의 전후 측정으로만 보고한다.
- §4 `CRITFL1005`: nominal·fair·serious 발열, 저전력, 메모리 warning에서는 사용자가 고른 **해상도·FPS·HDR·화질·기능을 자동으로 낮추지 않는다**. 버퍼·캐시·동시 작업 수·CPU/GPU 경로·처리 순서만 조절한다. critical에서만 녹화 안전 종료를 적용한다.
- 따라서 이 ADR에서 "HW 최적화"는 **같은 품질로 복사·변환·재구성·중복 GPU 상태를 줄이는 것**이다. 품질을 낮춰 열을 줄이는 방법은 선택지에서 뺐다.
- §5 정책·순수 로직은 패키지에 둔다. 1만 줄 이상 파일에 기능을 늘리지 않는다.
- §11 한 요청의 구조 변경은 **책임 단위 최대 10개**.

### 코드 구조 현황
| 파일 | 줄 수 | 문제 |
|---|---|---|
| `ShotGuide/CameraCaptureController.swift` | 13,890 | `@MainActor` 클래스 하나에 세션·녹화·사진·멀티사진·호라이즌·마이크·Photos 저장·설정·방향·발열·위치·진단(236곳)이 모두 있다. `stopRecording`(9489–11019) 한 함수가 약 1,530줄이다. |
| `ShotGuide/CameraCaptureService.swift` | 9,069 | 단일 카메라 actor. 녹화 시작(2776–3221)·종료(3234–3638)·야간·안정화·호라이즌·오디오·Photos 저장 |
| `ShotGuide/ShotGuideCameraView.swift` | 4,576 | 뷰 하나에 `@State` 51개, `@AppStorage` 21개, 런치 인자 읽기 46곳 |
| `ShotGuide/CameraPreview.swift` | 3,680 | 서로 무관한 세 컴포넌트(센서 드라이버, DualAspect 미리보기, 멀티캠 미리보기) |
| `ShotGuide/MultiCamCaptureService.swift` | 3,663 | 단일 카메라 서비스와 같은 일을 다른 코드로 한다 |

- **단일/멀티캠 중복**:
  - 야간 감시(`CameraCaptureService` 5967–6082 ↔ `MultiCamCaptureService` 2370–2472): 이미 동작이 갈라졌다. 단일 카메라는 취소 시 노출 한도를 복원하지 않고, 멀티캠은 복원한다.
  - 녹화본 확인 함수: 이름은 같은데 알고리즘이 다르다.
  - 마이크 파형 설치
  - writer 구성
- **패키지**: 30개 타깃 중 7개가 1–5줄짜리 재export 껍데기다. 4개(`CameraEngineKit`·`CameraLUTKit`·`CameraImageKit`·`CameraQualityKit` shim)는 아무도 import하지 않는다. `CameraEngineStateMachine`은 제품 코드에서 쓰이지 않는다.
- **테스트 코드가 Release에 들어감**: 서로 다른 `-ShotGuide…` 런치 인자가 113개이고 대부분 `#if`로 막혀 있지 않다. 예: `CameraCaptureService.swift:4841` 그래프 실패 주입, `ShotGuideCameraView.swift:1324–1460` 테스트용 readback 오버레이.
- **동시성**: 앱 타깃은 `SWIFT_VERSION = 5.0`. 앱의 `@unchecked Sendable` 48개, `Task.detached` 42개. 세션이 actor 밖으로 노출된다(`CameraCaptureService.swift:168/171`의 `nonisolated` session).
- 이전 리뷰(`git show 1903d9a:docs/review-2026-10-19/multicam-structure.md`)의 R1·R2·R3·R5는 이미 끝났다. 남은 것은 R6(Photos 저장 분리)·R7(멀티캠 분리)·R8(녹화 수명주기 분해)이다.

### 하드웨어 자원 현황 (소스로 확인)
| # | 비효율 | 근거 | 영향 |
|---|---|---|---|
| H1 | 프레임 탭이 **매 프레임 전체 해상도를 CPU로 줄 단위 복사** | `CameraPreview.swift:845-890`. 멀티캠 녹화는 두 센서 모두 매 프레임 복사(`MultiCameraRecordingFrameQueue.swift:155-190`, 예산 최대 384MB). 타임랩스·공유 movie sink도 복사 | 메모리 대역폭·발열·배터리 |
| H2 | 스코프(히스토그램 등)가 **약 1.2만 점을 읽으려고 프레임 전체를 복사** | `CameraAnalysisPreview.swift:257, 523-600` | CPU |
| H3 | **GPU 상태가 기능마다 따로** 있다. `MTLCreateSystemDefaultDevice()` 12곳, `CIContext(` 60곳. 사진 경로는 호출마다 CIContext를 새로 만든다 | `CameraLUTPreview.swift:268`, `CameraAnalysisPreview.swift:99`, `CameraPreview.swift:1697`, `MultiPhotoPreview.swift:1112`, `HorizonLockMetalRenderer.swift:67`, `CameraPhotoCaptureDelegate.swift:213`, `PortraitLightingRenderer.swift:143` | 캐시 미공유, 첫 사진 지연, 메모리 |
| H4 | Metal 커널 라이브러리를 **첫 사용 시 소스에서 컴파일** | `CameraMetalImageKernels.swift:358` | 첫 사진/첫 프레임 지연 |
| H5 | 호라이즌 렌더가 **매 프레임 `waitUntilCompleted`로 캡처 큐를 막음**. frameQueue는 기본 QoS | `HorizonLockMetalRenderer.swift:185`, `CameraCaptureService.swift:192` | 프레임 드롭, CPU 대기 |
| H6 | 인물 분할 요청을 **매 프레임 새로 생성** | `CameraPersonMaskRenderer.swift:27-35` | ANE 준비 비용 반복, 시간적 안정성 손실(추정) |
| H7 | 녹화 후 LUT·HUD·DualAspect·디노이즈를 **다시 디코드·인코드** | `CameraLUTVideoProcessor.swift:175,193,347` 외 | 녹화 후에도 발열 지속 |
| H8 | `AVCaptureDevice.systemPressureState` **미관찰**(0곳). 발열 정책은 critical일 때만 켜고 끈다 | `DeviceHealthKit.swift:349-360` | 열 상승을 늦게 안다 |
| H9 | 호라이즌을 켜거나 끌 때(사진 모드 포함) **세션 stop/start** | `CameraCaptureService.swift:971-978` | 모드 전환 지연 |
| H10 | 멀티캠 PiP 녹화 중 **인코더 3개 동시**(writer 2 + VT 1), 테이크마다 새로 생성. 세그먼트 교체 시 sample 경로에서 lock을 잡고 `finishWriting`을 기다림 | `DualCaptureRecordingCoordinator.swift:645-646, 1125-1140`, `RealtimeHardwareVideoEncoder.swift:34` | 발열, 프레임 지연 |

## Decision

처음 권고는 A(단계적 정리)였다. **대표님은 B(캡처 엔진 재작성)를 선택했다.** 사용자 지시가 `engineering-rules.md` §11의 "한 요청 10단위" 제한보다 우선하므로 B로 진행한다. B의 위험(회귀, 긴 동결)을 줄이기 위해 다음 방식으로 한다.

1. **병행 구축(strangler)**: 새 엔진은 새 패키지 타깃 `ShotGuideCameraKit/Sources/CaptureEngine`에 만든다. 기존 `CameraCaptureService`·`MultiCamCaptureService`는 엔진이 같은 모드를 대체할 때까지 그대로 둔다. 그동안 TestFlight를 계속 낼 수 있다.
2. **같은 바이너리 A/B**: 런치 인자 `-CaptureEngineV2`가 있을 때만 새 엔진을 쓴다. 아이폰11 전후 측정은 같은 빌드에서 이 인자를 끄고 켜서 비교한다. 다른 세션의 변경이 수치에 섞이지 않는다.
3. **모드 단위 전환**: 사진·영상(단일 카메라) → 멀티캠·Dual Aspect·멀티사진 순으로 옮긴다. 한 모드가 아이폰11에서 기존 이상으로 측정되면 그 모드의 기본값을 새 엔진으로 바꾼다. 모든 모드가 옮겨지면 기존 서비스와 컨트롤러의 해당 부분을 지운다.
4. **품질 불변**: CRITFL1005를 그대로 지킨다. 엔진은 해상도·FPS·HDR·비트레이트를 스스로 낮추지 않는다.

## 엔진 설계 (B)

| 구성 요소 | 책임 | 대체하는 현재 코드 | 해결하는 문제 |
|---|---|---|---|
| `CaptureEngine` (actor) | 세션 하나(단일/멀티캠)의 유일한 소유자. 그래프 계획 → 차이 계산 → `beginConfiguration`/`commitConfiguration` 한 번. 세션을 actor 밖으로 내보내지 않는다(미리보기는 연결 핸들만 받음) | `CameraCaptureService` 세션·포맷·장치 구성, `MultiCamCaptureService` 그래프 | 중복, H9, `nonisolated` session 노출 |
| `GPUResources` | MTLDevice·CIContext·texture cache·미리 컴파일된 커널 라이브러리 각 1개. 기능별 command queue만 따로 | 12개 MTLDevice, 60개 CIContext 생성 지점 | H3, H4 |
| `FrameBus` | 프레임을 **복사 없이 참조로** 소비자에게 전달. 콜백 밖으로 프레임을 오래 들고 있는 소비자(녹화 FIFO 등)만 IOSurface 풀에 평면 단위로 복사. 소비자마다 필요한 샘플링 주기를 선언 | `CameraSensorDriver` 줄 단위 복사, 스코프 전체 복사 | H1, H2 |
| `RecordingPipeline` | writer 구성, 시작, 이름 있는 종료 단계(마감 → 확인 → 저장 → 썸네일), 녹화본 확인을 단일·멀티캠 공통으로 | `stopRecording` 1,530줄, 두 개의 readback 함수, 5개 앱 파일의 `AVAssetWriter` | 구조, H10 |
| `SceneMonitor` | 야간 EV 감시와 노출 한도 적용/복원을 장치 하나 단위로 한 번만 구현 | 단일/멀티캠 야간 코드 2벌(동작 차이 있음) | 결함, 중복 |
| `ResourceGovernor` | 발열·`systemPressureState`·저전력을 관찰하고 **버퍼 수·처리 순서·미리보기 분석 주기만** 조절 | `DeviceHealthKit` 이진 결정, 미관찰 압력 상태 | H8 |
| `EngineDiagnostics` (프로토콜) | 진단 이벤트를 앱의 `CameraDiagnostics`로 넘김. 엔진은 앱 타입을 import하지 않음 | 엔진 곳곳의 `CameraDiagnostics.shared` 직접 호출 | 패키지 경계 |
| `EngineTestHooks` | 실패 주입 등 테스트 전용 기능. `#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE`에서만 존재 | Release에 들어가는 113개 런치 인자 일부 | Release 정리 |

### 단계
| 단계 | 내용 | 완료 조건 |
|---|---|---|
| P0 | 아이폰11 기준 측정(현재 엔진), `-CaptureEngineV2` 플래그 | 기준 수치 `test.md` 기록 |
| P1 | 패키지 골격 + `GPUResources`·`FrameBus`·`ResourceGovernor`·`SceneMonitor`(순수 로직·테스트). 기존 앱이 `GPUResources`를 먼저 사용 | 호스트 테스트 통과, 아이폰11 첫 사진·미리보기 측정 |
| P2 | `CaptureEngine`로 단일 카메라 사진·영상 미리보기 | 플래그 on/off A/B: 시작 시간, 모드 전환, 프레임 간격 |
| P3 | `RecordingPipeline`(단일 카메라) | 5분·10분 녹화 A/B: 드롭, 발열, 저장 완료 시간, Photos 저장본 확인 |
| P4 | 멀티캠·Dual Aspect·멀티사진 | 모드별 A/B |
| P5 | 기본값을 새 엔진으로, 기존 서비스·컨트롤러 해당 부분 삭제 | 양 기기 전체 수락 |

## Options Considered

### Option A: 단계적 정리 + 공용 HW 계층 (권고)
| 항목 | 평가 |
|---|---|
| 복잡도 | 중 |
| 위험 | 낮음~중(wave마다 되돌릴 수 있음) |
| HW 효과 | 높음(H1·H3·H5·H6이 매 프레임 경로) |
| 기간 | wave당 1회 요청 + 기기 측정 |

**Wave 1 — HW, 같은 품질 (책임 7)**
1. 공용 GPU 컨텍스트 `CameraGPUContext`(MTLDevice·command queue·CIContext·texture cache 각 1개)를 `CameraQualityRender` 패키지에 두고, 5개 미리보기 스택과 사진 경로의 호출당 CIContext를 이것으로 바꾼다(H3).
2. Metal 커널을 빌드 시 `.metallib`로 만들거나 앱 시작 직후 백그라운드에서 미리 컴파일한다(H4).
3. 호라이즌 렌더의 `waitUntilCompleted`를 completion handler로 바꾸고, 캡처 frameQueue QoS를 `userInitiated`로 올린다(H5).
4. 인물 분할 요청을 세션당 1개로 재사용한다(H6).
5. 센서 탭 복사: 소비자가 소유권이 필요할 때만 복사한다. 복사가 필요하면 줄 단위 루프 대신 평면 단위 한 번 복사(rowBytes가 같을 때)나 vImage를 쓴다(H1).
6. 스코프는 원본 버퍼에서 직접 샘플링하고 전체 복사를 없앤다(H2).
7. `systemPressureState`를 관찰해 진단에 남기고, 처리 큐 양보·버퍼 수만 조절한다. 품질은 그대로 둔다(H8, CRITFL1005).

**Wave 2 — 구조 (책임 8)**
1. `stopRecording` 1,530줄을 이름 있는 단계(마감·저장·썸네일·듀얼 산출물)로 나누고 `+RecordingLifecycle.swift`로 옮긴다(R8).
2. Photos 저장을 `MultiPhotoLibraryWriter`·듀얼 저장 타입으로 분리한다(R6).
3. 단일/멀티캠 야간 감시를 패키지 정책 하나로 합치고 동작 차이(노출 한도 복원)를 바로잡는다.
4. 녹화본 확인(readback) 함수를 하나로 합친다.
5. `MultiCamCaptureService`를 영상 구성·readback 확장 파일로 나눈다(R7).
6. `CameraPreview.swift`를 세 파일로 나눈다.
7. 테스트 전용 런치 인자를 `#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE`로 막아 Release에서 빼낸다.
8. 쓰이지 않는 shim 패키지 4개와 미사용 `CameraEngineStateMachine`을 지우고, 패키지 경계 감사에 파일 크기 규칙을 추가한다.

**Wave 3 — 무거운 HW 경로 (책임 4, 각자 기기 A/B 필수)**
1. 호라이즌 on/off 전환을 stop/start 없이 출력 교체로 처리할 수 있는지 확인하고, 되면 적용한다(H9).
2. 녹화 후 LUT 재인코딩을 녹화 중 GPU 적용으로 옮길 수 있는지 검토한다(H7). 실시간 경로가 아이폰11에서 프레임을 놓치면 지금 방식을 유지한다.
3. 멀티캠 세그먼트 교체를 sample 경로 밖으로 뺀다(H10 lock).
4. 앱 타깃 Swift 6 언어 모드 전환 준비: `nonisolated` session 노출 제거부터.

**장점:** 매 프레임 경로(H1·H3·H5·H6)를 먼저 고쳐 효과가 가장 크다. wave마다 측정하고 되돌릴 수 있다. 규칙(§11 10단위)에 맞다.
**단점:** 끝까지 가는 데 세 번의 요청과 기기 측정이 필요하다. 컨트롤러는 wave 2 뒤에도 수천 줄로 남는다.

### Option B: 캡처 엔진 재작성
단일·멀티캠을 하나의 `CaptureEngine` 패키지 actor로 다시 쓰고, 앱은 UI와 조립만 남긴다.

| 항목 | 평가 |
|---|---|
| 복잡도 | 높음 |
| 위험 | 높음(녹화·저장·복구 저널 회귀) |
| HW 효과 | 높음, 단 엔진 완성 뒤에야 나타남 |
| 기간 | 여러 주. 그동안 기능 동결이 필요 |

**장점:** 중복을 근본적으로 없애고, 구조가 가장 깔끔하다.
**단점:**
- §11의 "한 요청 10단위" 규칙을 어긴다.
- RECSP1015A·PHSAVE1025 같은 실기기로 다져진 동작을 처음부터 다시 검증해야 한다.
- 재작성 중에는 TestFlight를 낼 수 없다.

### Option C: HW만 먼저, 구조는 그대로
Wave 1만 하고 구조 정리는 미룬다.

| 항목 | 평가 |
|---|---|
| 복잡도 | 낮음 |
| 위험 | 낮음 |
| HW 효과 | 중~높음 |
| 기간 | 1회 요청 |

**장점:** 가장 빨리 체감 효과(발열·첫 사진 지연)를 볼 수 있다.
**단점:** 구조 부채가 그대로 남는다. 단일/멀티캠 중복 때문에 HW 수정을 두 군데에 해야 하는 경우가 생긴다(야간·readback).

## Trade-off Analysis
- **효과 대비 위험**: 매 프레임 비용(H1·H3·H5·H6)은 품질을 바꾸지 않고 줄일 수 있다. 위험이 낮고 아이폰11 목표(LGTIP1015A)에 직접 닿는다. 그래서 A와 C 모두 Wave 1을 먼저 한다.
- **구조 정리의 가치**: 동작 차이가 이미 생긴 중복(야간 노출 한도)은 결함이다. 그래서 A는 Wave 2를 미루지 않는다. 반면 B의 전면 재작성은 얻는 구조 이득에 비해 검증 비용이 너무 크다.
- **품질 축소 배제**: 열을 줄이려고 FPS·해상도를 낮추는 방법은 CRITFL1005 때문에 제외했다. systemPressureState도 관찰·순서 조절에만 쓴다.

## Consequences
- **쉬워지는 것**: 새 GPU 기능은 공용 컨텍스트를 쓴다. 녹화 종료 버그는 단계 단위로 찾을 수 있다. Release 바이너리에서 테스트 분기가 빠진다.
- **어려워지는 것**: 공용 GPU 컨텍스트는 한 기능의 잘못된 사용이 다른 기능에 영향을 줄 수 있다(command buffer 순서). 기능별 queue는 유지하고 device·CIContext·cache만 공유하는 것으로 완화한다.
- **다시 볼 것**: H7(녹화 후 재인코딩)과 H9(호라이즌 재시작)은 기기 A/B 결과로 유지/적용을 다시 결정한다.

## Action Items
1. [ ] 선택지 결정(A/B/C)
2. [ ] 결정한 wave의 기준 측정: iPhone 11 Pro에서 같은 장면·설정으로 미리보기 프레임 간격(중앙값/p95), 모드 전환 시간, 첫 사진 시간, 10분 녹화 중 발열 상태 변화와 배터리 감소, 메모리 피크. 실행은 `xcrun devicectl device process launch` + 앱 내장 프로브(DEVCTL1030)
3. [ ] wave 구현 → 같은 측정 반복 → `test.md`에 전후 수치 기록
4. [ ] 다른 세션이 작업 중인 파일(현재 미커밋: `CameraCaptureController.swift`, `CameraCaptureService.swift`, `CameraControlsView.swift` 등)과 겹치므로 착수 전에 그 작업이 커밋됐는지 확인

## 진행 기록 — S1 엔진 (2026-11-01, 브랜치 `claude/s1-capture-engine-8cd4e1`)
P1·P2 구현 상태. 측정 결과와 명령은 `git show 1903d9a:docs/verification/S1-ENGV2.md`.

| 구성 요소 | 파일 | 상태 |
|---|---|---|
| `GPUResources` (ENGV2GPU01) | `Packages/CameraQualityKit/Sources/CameraQualityRender/CameraGPUResources.swift` | 공개 API 고정·S2 전달. 역할별 CIContext 4개(realtime/background/software/unmanagedColor), 공용 texture cache와 `makeTexture`, 백그라운드 1회 커널 예열. 앱 사용처 이주는 S2 |
| `FrameBus` (ENGV2BUS01/02) | `CaptureEngine/FrameBus*.swift`, `FrameIntervalWindow.swift` | 참조 전달, 보관 소비자만 프레임당 1회 IOSurface 풀 복사(평면 단위 memcpy), 풀 상한 초과 시 증가 대신 미리보기 쪽 전달만 생략, 소비자별 샘플링 주기 |
| `ResourceGovernor` (ENGV2GOV01) | `ResourceGovernor*.swift` | `ProcessInfo` 열·저전력 + 엔진의 `systemPressureState` KVO → 계획이 바뀔 때만 구독자 통지·진단. 계획에 품질 필드 없음(CRITFL1005) |
| `SceneMonitor` (ENGV2SCN01) | `SceneMonitor.swift` | 장치 1개당 1개. EV 히스테리시스·바이어스 상승·노출 상한을 한 곳에서. 정지·렌즈 변경·야간 해제·취소 모두 상한과 사용자 바이어스를 복원(단일 카메라 서비스 결함 수정은 엔진 경로에서만) |
| `EngineDiagnostics` / `EngineTestHooks` | `CaptureEngineSelection.swift`, `EngineTestHooks.swift` | 훅은 `#if DEBUG \|\| SHOTGUIDE_RECORDING_ACCEPTANCE`에서만 존재 |
| `CaptureEngine` actor (ENGV2ACT01) | `CaptureEngine.swift`, `CaptureEngineRequest.swift` | 전용 직렬 큐 executor. 계획→차이→`begin/commitConfiguration` 1회. 세션은 actor 밖으로 나가지 않고 미리보기 레이어만 붙임. 사진(AVCapturePhotoOutput)·영상(AVCaptureMovieFileOutput) 캡처 |
| 앱 연결 (ENGV2HOOK01) | `ShotGuide/CaptureEngineV2Controller.swift`, `CaptureEngineV2Probe.swift` | `-CaptureEngineV2`일 때만. 컨트롤러 훅 5줄 + 상태 게시 함수 1개는 S3 소유 파일이라 S3에 요청 |

P2 범위 밖(엔진이 아직 적용하지 않음): 안정화·코덱 선택·줌·수동 노출/초점/WB(요청값을 `engine_v2_unapplied_settings`로 기록), Horizon·LUT·Live Photo·HDR 영상·RAW·멀티캠(요청 시 기존 서비스로 넘김, `engine_v2_ineligible`). UI의 셔터·녹화 버튼은 P2에서 아직 기존 서비스로 간다 — V2 경로의 사진·영상 저장은 프로브로만 확인한다(P3 `RecordingPipeline`에서 연결).
