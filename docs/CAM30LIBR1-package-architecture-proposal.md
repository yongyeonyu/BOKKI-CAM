# CAM30LIBR1 — ShotGuide 카메라 라이브러리·패키지 재편 제안

> 2026-08-30 설계 제안의 이력 문서입니다. 현재 구현 소유권과 실기기 검증 상태는 [camera-package-architecture.md](camera-package-architecture.md), [development-validation.md](development-validation.md), `test.md`를 기준으로 확인합니다.

- 작성일: 2026-08-30
- 상태: 구조 감사와 목표 설계 완료; `PKGMOD2601`로 점진적 production 이전 시작 (2026-09-20 갱신)
- 원칙: 기존 기능·dirty 변경·실기기 gate를 보존하는 단계적 이전

## 결론

대표님이 제안한 네 영역의 라이브러리화는 필요하다. 다만 현재처럼 기능마다 독립 package root를 계속 만드는 방식보다 **기존 `ShotGuideCameraKit` 하나의 local Swift Package 안에 여러 target과 소수의 library product를 두는 구조**를 권장한다.

SwiftPM의 target은 각각 별도 module·namespace·접근 제어 경계다. 독립 버전 배포가 필요하지 않은 같은 저장소 코드라면 package root를 나누지 않아도 모듈 분리가 가능하다. 이 제안의 기준선이었던 6개 공통 package와 13개 개별 mode package는 현재 다섯 grouped policy target으로 정리되기 시작했다. 독립 product가 필요하지 않은 구현까지 package root로 나누면 manifest·Xcode product·compatibility bridge가 실제 코드보다 많아진다.

우선순위는 새 디렉터리를 만드는 일이 아니라 다음 두 가지다.

1. `CaptureSessionCoordinator`를 controller 요청의 generation·lease·readiness authority로 유지하고, graph lifecycle 호출이 해당 lease 안에서 이뤄지게 한다. Single-camera session identity·family 교체·start/stop과 family 교체/deinit teardown은 `SingleCameraModeRuntime`으로 이전됐다. `CameraCaptureService.reset()`은 app callback/processor 정리 뒤 runtime graph teardown을 호출한다. `SCTEAR2601` Simulator suite는 4/4 통과했다. MultiCam preview attach/detach가 coordinator lease 밖에서 호출되는 등 통합도 남아 있다.
2. 앱 내부에 남은 production 구현을 package target이 실제 소유하도록 단계적으로 이전한다.

## 현재 확인된 상태

현재 패키지 방향 자체는 맞지만 production migration은 완료되지 않았다.

- [`camera-package-architecture.md`](camera-package-architecture.md)는 2026-09-21 production package graph와 migration 진행 상황을 기록한다. 앱은 `CameraRuntimeKit`, `MultiCameraModes`, `MultiCameraRuntime`, `MultiCameraModeRuntime`, `DualAspectModeRuntime`, `VideoModes`, `StillModes`, `PanoramaModeKit`, `MultiPhotoModeKit` product를 직접 사용한다. `MultiCameraModeRuntime`은 sample-buffer delegate, telemetry, bounded format-plan cache type, deterministic format matching/ranking and fallback/pixel-format policies, shared-sensor format plans, independent-sensor candidate-pair ordering/result preference와 `MultiCameraIndependentFormatScanner`를 소유한다. Scanner는 ordered option groups와 native-format candidates를 순회하고 취소 checkpoint, app-supplied apply/cost callbacks, selection reapply/fallback을 담당한다. Format matching uses orientation-independent dimensions, finite inclusive frame-rate ranges, and orders matches by least maximum-rate excess, binned preference, then native device order. `MultiCameraModes.DualCaptureDevicePairSelector` now owns preferred front/back ID precedence, supported-set pair selection and ranked fallback; the app retains AVFoundation discovery, native-device lookup and actual support verification. Runtime은 session graph construction, input/output `canAdd` preflight와 partial-graph rollback, preview attach/detach 구현, active-format apply/restore primitive와 independent-pair apply rollback을 맡는다. `MultiCameraModes.MultiCameraResourceCostPolicy` owns the finite 1.0 hardware/system-pressure budget, and `MultiCameraIndependentFormatPreflight.accepted` is derived from it. App actor는 device discovery, native AVFoundation cost read, candidate format application/restore, shared-sensor sequencing/outer rollback, planned format ID의 AVFoundation mapping, cache use, direct session start/stop during configuration/recovery, frame/audio routing, recording orchestration을 계속 맡는다. A per-device inventory preserves the existing format IDs and maps policy descriptors to native AVFoundation formats for option enumeration, negotiation, cache access, scanner callbacks, and shared-sensor plans. Preview attach/detach는 package runtime API를 통해 호출되지만 coordinator lease 밖에서 이뤄진다. `StillModes.StillModeFormatSelectionPolicy` owns still-photo/portrait/panorama format eligibility and ranking plus active-format photo-output dimension fallback; `CameraCaptureService` maps the selected native order and retains AVFoundation reads/writes and graph configuration. `CameraCore.HorizonLeveling`은 MultiPhoto와 single-photo 저장의 공용 회전/crop/encoding 경로다. Single-camera active session identity, family replacement, start/stop, family-replacement/deinit teardown과 preview-held session 3세대 보존은 `CameraRuntimeKit`의 `SingleCameraModeRuntime`으로 이동했다. `CameraCaptureService.reset()`은 app callback/processor 정리 뒤 runtime graph teardown을 호출한다. `CameraCaptureService`에는 graph configuration과 앱 delegate/processor cleanup도 남아 있다. `SingleCameraSessionRuntimeTests`는 macOS host suite에서는 실행되지 않지만 `SCTEAR2601` iOS Simulator suite에서 4/4 통과했다. 실기기 동작은 아직 확인하지 않았다.
- `CameraModesKit`은 13개 모드 descriptor/capability registry와 graph-plan composition을 제공한다. Still·video·dual capture·MultiPhoto·Panorama 설정 정책은 `StillModes`, `VideoModes`, `MultiCameraModes`, `MultiPhotoModeKit`, `PanoramaModeKit` target에 나뉘어 있다. `StillModes`는 Photo/Portrait/Spatial Photo 선택 기본값과 still-photo/portrait/panorama 형식 eligibility·ranking 및 지원 사진 출력 크기 fallback을 소유한다. `MultiCameraModes`는 Dual Aspect source policy enum, 호환 카메라 페어 선택, 오디오 route assignment·stem 저장 계획을 소유한다. Writer의 dual-capture 저장 압력, aggregate bitrate와 segment profile은 `MultiCameraRecordingPolicy`가 소유하며, `MultiCameraRuntime`이 이를 사용하고 `MultiCameraModes`는 기존 공개 이름을 호환 alias로 제공한다. `VideoModes`는 Time Lapse connection-angle 잔차 회전, stabilization strength/configuration과 per-mode hardware preference 정책을 소유한다. `VideoModeRuntime`은 AVAssetWriter coordinator와 supported `AVCaptureConnection`에 대한 stabilization 적용/readback을 맡아 `VideoModes` product를 통해 노출한다. `PanoramaModeKit`은 panorama accumulation/stitch engine을, `MultiPhotoModeRuntime`은 MultiPhoto AVFoundation capture/preview service를, `DualAspectModeRuntime`은 independent-sensor Dual Aspect graph를 소유한다. Shared-source Dual Aspect crop과 single-camera graph configuration은 app single-sensor 경로에 남아 있다. Standard MultiCam candidate iteration/preflight ranking은 `MultiCameraModeRuntime`에 있고, paired `AVCaptureMultiCamSession.hardwareCost`/`systemPressureCost` readback은 `MultiCameraCaptureGraphRuntime.resourceCostSnapshot()`이 맡는다. App service는 관측 시점과 policy/diagnostic 소비, AVFoundation format application, start/reconfigure, recording orchestration을 맡는다.
- `CameraMediaProcessing`으로 Vision person-mask 생성, 깊이 mask 정규화와 합성, preview·photo·video 공통 regional LUT rendering을 옮겼고, region LUT snapshot 계약은 `CameraLUTCore`로 옮겼다. Background 및 regional photo LUT가 shared mask-selection helper를 사용한다. `CameraCore.HorizonLeveling`은 single-photo와 MultiPhoto 저장에서 공통 still-image rotation/crop/encoding을 수행한다. 앱은 still-photo depth/matte data decoding, Vision 품질 선택, LUT selection, remaining output adapters와 capture orchestration을 계속 맡는다. LUT/화질 pipeline 전체의 공통 color contract와 앱 어댑터 정리는 아직 완료되지 않았다.
- `CameraCore.HorizonLockGeometry` also owns the fixed-crop and even output-raster math used by the app's Horizon Lock frame processor and recorder; its bounding-scale calculation delegates to the shared `HorizonLeveling` geometry.
- [`CameraContracts.swift`](../Packages/CameraContracts/Sources/CameraContracts/CameraContracts.swift)의 `CameraMode/CaptureSettings` 계약은 앱이 import해 사용한다. 앱의 richer `ShotGuideCaptureSettings`와 `contractSettings` adapter는 별도로 남아 있어 모든 settings field와 persisted configuration의 단일 source-of-truth 이행은 완료되지 않았다.
- `ShotGuideCameraKit/Sources/*`의 compatibility target 대부분은 one-line `@_exported import`다.
- session lifecycle은 `CaptureSessionCoordinator`가 controller 요청의 generation·lease·readiness를 조정한다. Single-camera session identity/family replacement/start-stop/family replacement/deinit teardown과 reset graph teardown은 `SingleCameraModeRuntime`에 있다. `CameraModesKit.SingleCameraGraphPolicy`는 모드/기능별 photo·movie·video-data·metadata·audio output 결정을 소유하며, 앱은 richer settings를 경계에서 변환해 기존 graph에 적용한다. `CameraCaptureService` configures graphs and calls runtime teardown after app callback/processor cleanup. Independent-sensor Dual Aspect와 MultiPhoto graph는 각각 `DualAspectModeRuntime`과 `MultiPhotoModeRuntime`에 있다. Standard MultiCam의 graph construction/configuration primitives, preview attach/detach 구현, active-format apply/restore primitive, independent-pair rollback, paired resource-cost snapshot, deterministic format matcher, independent-candidate scanner, shared cost-budget verdict는 package에 있다. Native format inventory creation, cost sampling timing, format application, shared-sensor sequencing, session start/stop 및 recording orchestration은 앱 actor가 계속 수행한다. Controller cold start, warm reconfigure, stop, and preview attach/detach invoke the app actor from generation-lease closures. Recording start drains outstanding graph operations and reserves the ready generation before backend startup; cancellation or startup failure releases the reservation. `finishStartup` revalidates the ready-publication snapshot after awaits, and `CameraCaptureService` rejects preview-sink updates from older capture generations.

현재 주요 production 소유자는 다음과 같다.

| 영역 | 현재 production 소유자 |
| --- | --- |
| 단일 센서·마이크·사진/영상 session | `SingleCameraModeRuntime` owns active session identity/family lifecycle; `CameraCaptureService` actor owns graph configuration and capture orchestration |
| Video stabilization selection and connection adapter; Time Lapse AVAssetWriter | `VideoModes` + `VideoModeRuntime` (`VideoModes` product); graph enumeration, angle readback, diagnostics, and frame routing stay in `CameraCaptureService` |
| Time Lapse connection-angle residual policy | `VideoModes`; active connection angle readback stays in `CameraCaptureService` |
| Still-photo/portrait/panorama format eligibility, ranking and photo output-dimension fallback | `StillModes.StillModeFormatSelectionPolicy`; the app maps AVFoundation facts and applies the selected native format/dimensions |
| 전·후면 MultiCam graph state·format apply/rollback·format matching/ranking·fallback/shared-source·independent-candidate iteration/preflight preference·cost budget·paired session cost read / start·frame·recording orchestration | `MultiCameraModeRuntime.MultiCameraCaptureGraphRuntime`, `MultiCameraVideoFormatPolicy`, `MultiCameraIndependentFormatPolicy`, `MultiCameraIndependentFormatScanner`, and `MultiCameraModes.MultiCameraResourceCostPolicy` / app `MultiCamCaptureService` actor (native per-device inventory, sampling timing, AVFoundation apply remain app-owned) |
| 세로·가로 동시촬영 graph | `DualAspectModeRuntime.DualAspectCaptureRuntime`; app `DualAspectLensCaptureService`는 preview·processing·manifest adapter |
| MultiPhoto phase graph and capture/preview session | `MultiPhotoModeRuntime.MultiPhotoCaptureService` |
| 모드 전환·전체 reset·발열 반응 | `CameraCaptureController` |
| regional person/background LUT 처리 (preview·photo·video) | `CameraMediaProcessing`의 `CameraRegionalLUTRenderer`; 앱은 입력을 공급하고 호출 |
| 공통 LUT 필터·cube 렌더링 | `CameraLUTRender`; 앱 `CameraLUTRenderer` adapter가 설정을 골라 호출 |
| LUT 선택·capture orchestration·media persistence | 앱 `CameraPreview.swift`·`CameraProcessing.swift` 및 capture service |

## 권장 package와 product

최종적으로 package root는 `ShotGuideCameraKit` 하나를 사용하고 아래 target을 library product로 노출한다. 이 구조가 안정된 뒤 독립 버전·독립 저장소 배포가 실제로 필요한 product만 분리한다.

| Product | 주요 target | 소유 범위 |
| --- | --- | --- |
| `SensorEngine` | `SensorEngine` | Horizon Lock motion sample/readiness, timestamped gravity/gyroscope roll estimator, iOS-only Core Motion source/prefetch/stop. App retains frame processing, preview, recording, and UI |
| `CameraHardwareKit` | `CameraHardwareDomain`, `SensorAudioRuntime` | 카메라·마이크 권한, sensor registry, 공개 mic route, capability snapshot, orientation source. `AVCaptureSession` graph 생성은 금지 |
| `CameraImageKit` | `CameraLUTCore`, `CameraLUTRender`, `CameraQualityCore`, `CameraQualityRender`, `CameraMediaProcessing` | LUT parse/검증/compile, 공통 Metal·Core Image renderer, 품질 정책, 사진·영상 derivative adapter |
| `MultiCameraKit` | `MultiCameraDomain`, `MultiCameraRuntime` | MultiCam/DualAspect graph backend, synchronized stream, hardware/system-pressure cost. session 구현은 backend가 소유하고 lifecycle operation은 coordinator가 승인·직렬화 |
| `DeviceHealthKit` | `DeviceHealthDomain`, `DeviceHealthRuntime` | thermal·camera pressure·memory·storage·encoder/back-pressure snapshot과 deterministic policy decision |
| `CameraModesKit` | `StillModes`, `VideoModes`, `MultiCameraModes`, `MultiPhotoModeKit`, `PanoramaModeKit` | 모드별 capability·setting 검증과 `CaptureGraphPlan` 생성 |
| `CameraInteractionKit` | `CameraInteraction` | mode tap/drag/snap/latest-only, orientation, control priority, navigation reducer. SwiftUI rendering 없음 |
| `CameraUI` | `CameraUIComponents`, `CameraPreviewUI` | SwiftUI control, preview adapter, overlay, 접근성, localization/resource |
| `CameraRuntimeKit` | `CameraSessionRuntime`, `SingleCameraModeRuntime`, `CameraComposition` | active graph의 단일 lifecycle authority와 production facade. 앱 composition에서만 사용 |

`CameraContracts`는 계속 기반이지만 한 개의 거대한 파일 집합으로 두지 않는다. 같은 package 안의 다음 순수 target으로 나눈다.

- `CaptureDomain`: mode ID, capture request/result, graph signature, generation, readiness
- `PreviewDomain`: surface identity, crop, orientation, frame continuity
- `ResourceDomain`: resource snapshot, budget, decision
- `MediaDomain`: output profile, timeline, metadata, storage policy

이 target에는 SwiftUI·UIKit·AVFoundation·Core Image·Metal의 concrete object를 넣지 않는다.

## 의존성 방향

아래에서 `A → B`는 A가 B를 import한다는 뜻이다.

```text
CameraHardwareKit      → CameraContracts
DeviceHealthKit        → CameraContracts
CameraImageKit         → CameraContracts
CameraModesKit         → CameraContracts
CameraInteractionKit   → CameraContracts
MultiCameraKit         → CameraContracts + CameraHardwareKit
CameraRuntimeKit       → Hardware + Health + Image + MultiCamera + Modes
CameraUI               → Contracts + Interaction + Image(preview API only)
ShotGuide App          → CameraRuntimeKit + CameraUI
```

금지 규칙은 다음과 같다.

- mode target끼리 서로 import하지 않는다.
- 순수 mode-policy target은 AVFoundation·UIKit·SwiftUI를 import하지 않고 `CaptureGraphPlan`만 만든다. mode runtime/backend target은 필요한 AVFoundation session·device·output을 캡슐화하고 graph operation을 구현할 수 있다. 실제 start/stop/reconfigure는 `CaptureSessionCoordinator`가 발급한 operation lease 안에서만 수행한다. session 구현 소유와 lifecycle authority는 별도 책임이다.
- 현재 manifest는 dependency 목표에 일부 도달했다. `MultiCameraModeRuntime`의 `DualCameraEngine` 직접 의존과 `MultiCameraRuntime`의 `MultiCameraModes` 의존을 제거했다. 공유 비디오 계약 `SensorFrameRateRange`, `SensorVideoFormat`, `VideoPerformancePolicy`, `VideoEncodingQualityFloor`, `DualEncoderTopology`, dual-capture side/audio-route 계약은 `CameraContracts`에 있다. Writer 저장량·pressure·bitrate·segment 결정은 `MultiCameraRecordingPolicy`가 소유하고 `MultiCameraRuntime`에서 사용한다. `MultiCameraModes`는 기존 공개 이름의 typealias를 유지하며 모드 선택·지원·audio-storage plan을 소유한다. 모드별 `MultiCameraCaptureResolution`, `MultiCameraCaptureCodec`, `MultiCameraCaptureConfiguration`, `MultiCameraVideoOption`, `MultiCameraVideoOptionsSnapshot`은 `MultiCameraModeRuntime`에 남아 있다. `AudioInputPort`·`AudioRoutingDecision`·`AudioRoutingPlanner`는 `MultiCameraModes`에 두었다. 기존 소비자를 위해 `DualCameraEngine`은 public typealias를 유지한다. `MultiCameraModeRuntime`과 `DualAspectModeRuntime`은 계속 `MultiCameraModes`와 `MultiCameraRuntime`을 함께 사용하므로, graph lifecycle과 앱 orchestration 경계를 계속 검토한다.
- `CameraUI`는 concrete capture service 또는 session을 알지 않는다.
- `DeviceHealthKit`은 session을 직접 변경하지 않고 decision만 반환한다.
- capture callback에서 Photos·iCloud·filesystem UI 작업을 실행하지 않는다.
- `CMSampleBuffer/CVPixelBuffer` 수명은 소유 queue/executor 안에 유지하고 일반 UI state로 넘기지 않는다.
- 앱은 underscored re-export에 의존하지 않고 필요한 product를 명시적으로 import한다.

Photos/iCloud/Files, ShotGuide 전용 diagnostic export, 사용자 LUT importer, 앱 화면 composition과 release 기능은 앱에 남긴다.

## 핵심 runtime 계약

목표 계약에서 `CaptureSessionCoordinator` actor는 graph operation을 세대별로 직렬화하고 lease/checkpoint, readiness, recording gate, stop callback을 관리한다. Backend target은 실제 `AVCaptureSession`, device, output, delegate, callback queue를 캡슐화하며 lifecycle session mutation은 coordinator operation closure 안에서만 수행한다. 현재 standard MultiCam preview attach/detach 구현은 package runtime에 있지만 app actor가 lease 없이 호출한다. App actor는 shared session을 직접 start/stop하기도 하므로, 모든 session mutation을 lease 안에서 실행한다는 lifecycle target은 아직 달성되지 않았다.

```swift
protocol CaptureSessionCoordinating: Actor {
    func prepare(_ plan: CaptureGraphPlan, stop: @escaping CaptureSessionStopOperation) async throws
    func start<Result: Sendable>(
        generation: CaptureGeneration,
        operation: @escaping @Sendable (CaptureOperationLease) async throws -> Result
    ) async throws -> Result
    func reconfigure<Result: Sendable>(
        _ plan: CaptureGraphPlan,
        operation: @escaping @Sendable (CaptureOperationLease) async throws -> Result
    ) async throws -> Result
    func publish(_ readiness: CaptureReadiness) async throws
    func stop(force: Bool) async throws
}
```

순수 mode-policy package는 `CaptureGraphPlan`을 만들고 session을 만들지 않는다. runtime/backend package만 session 구현을 가질 수 있으며 coordinator가 실행하는 lease-bound operation으로만 변경한다. 발열 package는 `ResourceDecision`을 만들고 graph를 바꾸지 않는다. UI는 `CameraIntent`를 보내고 `CameraViewState`를 받는다.

graph 교체는 아래 순서를 지킨다.

```text
이전 generation 입력 종료
→ delegate 제거
→ callback queue drain
→ 이전 graph 정리
→ 새 graph 원자 구성
→ 새 generation publish
→ 첫 advancing PTS 확인
→ 새 preview surface 표시
```

## 모드 패키지 의견

원래 제안의 13개 개별 mode package는 순수 policy를 분리한 점은 좋지만 대부분 단일 소스·소수 테스트로 구성돼 package root 단위가 지나치게 작았다. 현재 production 구조에서는 이를 다섯 grouped policy target으로 옮겼다.

권장 grouping은 다음과 같다.

- `StillModes`: Photo, Portrait, Spatial Photo defaults; still-photo/portrait/panorama format selection and photo output-dimension fallback
- `VideoModes`: Video, Cinematic, Slow Motion, Time Lapse cadence/selection policy, Spatial Video. `VideoModeRuntime`은 Time Lapse writer adapter를 소유하며 같은 `VideoModes` product가 두 모듈을 노출한다.
- `MultiCameraModes`: Dual Video, Creator, Dual Aspect
- `MultiPhotoModeKit`: 복잡한 phase/state/storage 때문에 독립 target 유지
- `PanoramaModeKit`: motion/stitch runtime 때문에 독립 target 유지

기존 13개 개별 product 구상은 grouped targets로 대체했다. 남은 adapter는 production consumer와 package/app parity가 확인되면 제거하며, physical-device behavior와 persistence validation은 별도 gate로 남긴다.

## UI와 UX 패키지 의견

`UX`라는 이름의 범용 package는 책임이 모호하므로 만들지 않는다. 동작 정책은 `CameraInteractionKit`으로 정의한다.

`CameraInteractionKit`이 소유할 항목:

- mode picker tap/drag/fling/snap/latest-only state machine
- 녹화버튼과 주변 영역의 gesture 우선순위
- orientation에 따른 control 회전 정책
- mode별 control visibility·enabled policy
- 화면 전환·sheet/popover navigation intent

`CameraUI`가 소유할 항목:

- reusable SwiftUI controls와 style
- preview host와 overlay renderer
- accessibility identifier·label·focus order
- localization, symbol, color와 package resource

`ShotGuideCameraView` 전체를 처음부터 옮기지 않는다. Photos·상태 경고·진단·앱 lifecycle composition을 걷어낸 뒤 재사용 가능한 component부터 이동한다.

## LUT·화질 엔진 의견

현재 LUT parser/core는 재사용할 수 있으나 renderer가 여러 경로에 중복돼 있다. 다음 순서로 하나의 결과 계약을 만든다.

1. `CameraLUTCore`: LUT 모델·parser·validation·catalog. platform object 없음.
2. `CameraLUTRender`: prepared cube cache, shared `CIContext/MTLDevice/MTLCommandQueue`, color conversion.
3. `CameraQualityCore`: thermal/memory/motion에 따른 stage plan과 adoption gate.
4. `CameraQualityRender`: tone/low-light/depth/burst renderer. LUT renderer를 주입받음.
5. `CameraMediaProcessing`: preview와 같은 color policy를 사진·영상·MultiPhoto derivative에 적용하고 metadata를 보존.

Preview, 단일 사진, 영상과 MultiPhoto는 같은 `LUTSelection`, input/output color descriptor와 compiled LUT generation을 사용한다. RAW 원본에는 LUT를 burn-in하지 않는다.

## 단계별 이행

### Stage 0 — 기준선과 보호막

- 현재 dirty UI 변경을 별도 소유로 보존한다.
- package/app Debug·Release와 기존 unit/UI 결과를 기준선으로 고정한다.
- iPhone 14 Pro에서 cold launch, first frame, first mic sample, 주요 graph의 실제 동작을 기록한다.
- 금지 import와 dependency cycle 검사를 추가한다.

### Stage 1 — Domain 단일화

- `CameraMode/CaptureSettings` canonical contract는 `CameraContracts`에 있고 app에서 사용한다. 앱 전용 항목이 많은 `ShotGuideCaptureSettings`와 `contractSettings` adapter가 남아 있어 설정 필드와 persistence의 완전한 단일화는 미완료다.
- `CaptureGraphPlan`, `CaptureGraphSignature`, `CaptureGeneration`, `CaptureReadiness`와 coordinator lease가 도입됐다. 모든 view-state/intent 경로로의 전환은 미완료다.
- 남은 저장 설정 변경은 versioned Codable migration으로 유지한다.

### Stage 2 — Hardware와 health 추출

- `CameraHardwareKit`과 `DeviceHealthKit`은 앱에서 사용 중이며 public camera discovery/authorization helper, microphone readiness 계약, `DeviceHealthPolicy`가 package에 있다. `CameraHardwareDiscovery.formatSnapshot(for:)`는 기기별 native format 배열을 한 번 읽어 value-only format/range facts, `SensorRegistryDescriptor`, photo-dimension aggregates를 만든다. `CameraCaptureService.discoverCapabilities`는 그 snapshot을 capability와 registry에 함께 투영하고 supported photo dimensions만 ID별로 캐시해 active-input 사진 해상도 readback에도 재사용한다. `CameraHardwareDiscovery`가 shared discovery-session constructor와 ordered multi-camera device-type list를 제공하며, `MultiPhotoModeRuntime`은 이를 사용하고 role filtering/supported-set interpretation은 계속 소유한다. Selection/configuration에 필요한 다른 AVFoundation format reads는 앱에 남아 discovery와 capability aggregation의 전면 통합은 미완료다. 중복 enumeration 제거의 live startup/cost 효과는 측정하지 않았다.
- `VDFMT9210A` reuses the selected Video device's native-format/value-facts inventory from automatic exact-format fallback probing through Horizon Lock preflight and final format application. The snapshot stays scoped to one graph configuration; no persistent cache or measured runtime claim was added.
- `DADISC921A` reuses one Dual Aspect hardware discovery session across support checks, physical-device lookup, and start readbacks. The successful start source path drops from seven discovery-session creations to one; standalone support reporting drops from two to one. Runtime latency/resource impact and physical graph behavior remain unmeasured.
- `DualCaptureResourceGovernor`는 `DeviceHealthPolicy` compatibility typealias다. 실제 resource snapshot 수집과 모든 mode 소비 경로를 단일 package contract에 맞추는 작업은 남아 있다.
- 기존 session owner는 유지한다.

### Stage 3 — 중앙 session authority

- `CaptureSessionCoordinator`와 generation lease가 추가됐고 single graph start/reconfigure, MultiCam·Dual Aspect·MultiPhoto startup에 연결되었다. Dual Aspect와 MultiPhoto graph는 package runtime 소유다. Standard MultiCam graph construction/configuration primitives와 independent candidate iteration은 `MultiCameraModeRuntime`에 있다. Controller는 MultiCam cold start, warm reconfigure와 stop을 generation lease로 감싸며, app actor가 lease closure 안에서 native session과 graph를 직접 구성·시작·중지한다. Coordinator generation-lease tests and iOS-gated `SingleCameraModeRuntimeTests` exist, but they do not exercise configured app graphs; dedicated MultiCam/Dual Aspect graph-lifecycle tests are missing. The macOS package command omits these iOS-gated tests; the `SCTEAR2601` Simulator run passed 4/4. Physical app-graph behavior remains unverified.
- warm reconfigure와 deferred output start를 유지한다.
- `MultiPhotoCaptureService`는 `MultiPhotoModeRuntime`으로 이전했고, independent-sensor Dual Aspect graph actor는 `DualAspectModeRuntime`으로 이전했다. App façade는 preview, metadata/localized error adapters, shared-source Dual Aspect, video processing, sanitized manifest persistence를 유지한다. Standard MultiCam graph construction and apply primitives plus paired resource-cost readback are in `MultiCameraModeRuntime`; independent candidate iteration is in `MultiCameraIndependentFormatScanner`, while app callbacks retain sampling timing and format application. The controller wraps MultiCam cold start, warm reconfigure, and stop in generation leases, but the app actor invokes native start/stop and graph APIs within those lease closures. The `DASTART921` iOS Simulator test covers Dual Aspect start reentrancy and stop cancellation; configured graph setup/rollback/recovery, MultiCam graph lifecycle, and physical capture/persistence/resource-cost validation remain open.
- `DACONF921A` commits the Dual Aspect applied readback only after `configureGraph` succeeds, so a canceled or failed attempt does not report a configuration as active. Package host tests and generic iOS compilation passed; `DASTART921` now tests start reentrancy/stop cancellation on iOS Simulator; configured graph cancellation/rollback and physical validation remain open.

### Stage 4 — LUT·화질 단일화

- `CameraLUTCore`, `CameraLUTRender`, `CameraMediaProcessing` target이 있고 preview/photo/video에서 regional LUT와 공통 mask renderer/compositor를 사용한다. Depth/matte/Vision 우선순위 selector는 background-LUT photo/video에서 사용되며 preview의 depth-vs-Vision frame routing은 app에 남아 있다.
- `CameraQualityCore.CameraVideoColorProfilePolicy` now resolves normalized video-color facts into the shared color contract, and `CameraPreviewCore.CameraPreviewDisplayColorPlan` owns the SDR preview contract and EDR/tone-map decision. Still-photo depth/matte decoding, LUT selection, native color-tag reads, rendering, and media output adapters remain in app code; person-mask workload-to-quality mapping is owned by `CameraMediaProcessing.CameraPersonMaskQualityPolicy`. End-to-end color/output parity across preview, photo, video, and MultiPhoto is unfinished.
- Keep app code as an adapter until those paths have parity evidence.

### Stage 5 — Mode policy와 interaction

- `CameraModesKit` registry composes the five grouped policy targets; `CameraInteractionKit` owns the mode-picker reducer and capture-transition policy used by app aliases.
- `VideoModes` now owns pure single-camera video-format ranking over `CameraHardwareKit` facts; native device discovery and selected-format application remain in the app. `SCPFR92101` moves the pure single-camera mode/effect decision for software frame callbacks into `CameraModesKit.SingleCameraPreviewFrameDeliveryPolicy`; the controller supplies live app facts and applies the result. `MODEG9210A` moves the pure mode-change accept/defer/reject/no-op decision into `CameraInteractionKit`; app layout normalization, availability projection, diagnostics, deferred dispatch, and settings/session effects remain app-owned; availability is computed once for this decision path. Other mode-specific settings switches and controller orchestration are still in app code. Moving every UI interaction to `CameraViewState/CameraIntent` is unfinished.
- `DASOPT921A` moves Dual Aspect frame-rate candidate filtering, output-resolution pairing, deduplication, and sorting into `MultiCameraModeRuntime`; the controller still supplies camera capability facts and orientation-dependent output crops and applies the existing app-facing option values.
- `DASRES921A` moves Dual Aspect shared-sensor source-resolution crop/FPS eligibility, manual/automatic ranking, and fallback into `MultiCameraModeRuntime`; the app retains native format discovery, lens filtering, orientation-dependent crop calculation, and native/application adapters.
- `MPROLE921A` moves the MultiPhoto production role allowlist and result-role completeness decision into `MultiPhotoModeRuntime`; app presentation/capture orchestration and exact-simultaneous media requirements remain in their current owners.
- `AUDPOL921A` moves the shared requested/required audio inclusion rule into `CameraContracts.CameraMode`; contract and app capture settings both use the same mode policy.

### Stage 6 — UI component와 정리

- `CameraUI` is linked and app views already use its reusable controls, metrics, accessibility identifiers and framing overlay. Full view composition and session-aware preview adapters remain app-owned; the preview host and renderers remain in `CameraPreview.swift`, while `CameraPreviewKit` provides shared preview-layout and transform contracts.
- Continue moving only components whose package API preserves app behavior. Remove one-line bridges and duplicate types only after each production consumer and device gate passes.

각 단계는 기존 경로를 adapter로 유지하는 strangler migration으로 진행하며 big-bang 이동을 금지한다.

## 검증 기준

- package target dependency cycle 0건, 금지 framework import 0건
- active/configuring session lifecycle authority 1개
- stale generation publish·중복 mic input/output·delegate 잔존 0건
- 모든 mode transition pair와 빠른 연속 입력에서 마지막 요청 일치
- cold launch의 authorization→commit→first advancing frame/first audio sample p50·p95 비교
- MultiCam hardwareCost·systemPressureCost 1 이하 또는 명시적 거부/폴백
- LUT intensity 0/0.5/1, sRGB·Display P3·Rec.709, full/video range, 8/10-bit SDR/HDR parity
- preview/사진/영상/MultiPhoto의 color·crop·orientation·metadata 비교
- A/V first PTS·duration·route와 writer back-pressure 검증
- nominal/fair/serious/critical, memory warning, low-power와 background/foreground 전환
- iPhone 14 Pro에서 사진·영상·MultiCam·MultiPhoto·DualAspect와 1/5/20분 preview/recording soak

Simulator와 package test는 contract·layout만 판정하며 센서·마이크·열·저장 결과를 대신하지 않는다.

## 공식 근거

- Swift Package Manager에서 target은 module 단위이고 product는 외부에 제공하는 build artifact다: [Introducing Packages](https://docs.swift.org/latest/documentation/packagemanagerdocs/introducingpackages/), [PackageDescription](https://docs.swift.org/package-manager/PackageDescription/PackageDescription.html)
- Apple AVCam은 blocking capture configuration을 main thread 밖 actor가 소유하도록 구성하고 session 변경을 한 번의 configuration transaction으로 적용한다: [AVCam: Building a camera app](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app)
- preview에 불필요한 output 초기화는 지연하고 first preview 이후 비핵심 작업을 수행한다: [Building a responsive camera app that launches quickly](https://developer.apple.com/documentation/avfoundation/building-a-responsive-camera-app-that-launches-quickly)
- camera pressure는 device state와 MultiCam hardware/system-pressure cost로 관찰하고 지속 불가능한 graph를 낮춰야 한다: [SystemPressureState](https://developer.apple.com/documentation/avfoundation/avcapturedevice/systempressurestate-swift.class), [systemPressureCost](https://developer.apple.com/documentation/avfoundation/avcapturemulticamsession/systempressurecost)

## 최종 추천

**한 package root, 명확한 target 경계, 중앙 session authority, grouped mode policy, interaction/UI 분리** 방향을 유지한다. 이미 이전된 policy·runtime·UI targets는 계속 production consumer에 연결한다. 다음 package 단계는 `ShotGuideCaptureSettings`와 contract adapter 정리, 현재 generation lease 안에서 동작하는 MultiCam graph의 cancellation/rollback/start/stop contract를 검증하는 lifecycle tests, 남은 single-camera/mode-specific capture adapters 이전이다. 각 단계에서 saved-media·device resource evidence가 통과하기 전에는 compatibility contracts와 bridges를 제거하지 않는다.
