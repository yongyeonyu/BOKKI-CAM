# CAM30LIBR1 — ShotGuide 카메라 라이브러리·패키지 재편 제안

- 작성일: 2026-08-30
- 상태: 구조 감사와 목표 설계 완료, production 소스 이동 전
- 원칙: 기존 기능·dirty 변경·실기기 gate를 보존하는 단계적 이전

## 결론

대표님이 제안한 네 영역의 라이브러리화는 필요하다. 다만 현재처럼 기능마다 독립 package root를 계속 만드는 방식보다 **기존 `ShotGuideCameraKit` 하나의 local Swift Package 안에 여러 target과 소수의 library product를 두는 구조**를 권장한다.

SwiftPM의 target은 각각 별도 module·namespace·접근 제어 경계다. 독립 버전 배포가 필요하지 않은 같은 저장소 코드라면 package root를 나누지 않아도 모듈 분리가 가능하다. 현재 6개 공통 package, 13개 mode package와 umbrella package를 유지하면 manifest·Xcode product·compatibility bridge가 실제 코드보다 많아진다.

우선순위는 새 디렉터리를 만드는 일이 아니라 다음 두 가지다.

1. `CaptureSessionCoordinator`를 active capture graph의 단일 lifecycle authority로 만든다.
2. 앱 내부에 남은 production 구현을 package target이 실제 소유하도록 단계적으로 이전한다.

## 현재 확인된 상태

현재 패키지 방향 자체는 맞지만 production migration은 완료되지 않았다.

- [`camera-package-architecture.md`](camera-package-architecture.md)는 앱이 현재 6개 compatibility product를 사용하고, production single camera·MultiCam·UI orchestration은 앱이 소유한다고 명시한다.
- 앱 target이 실제 연결한 mode product는 `TimeLapseCameraModeBridge`뿐이다. 나머지 mode package는 정책·계산 코드가 있으나 production graph를 소유하지 않는다.
- [`CameraFeatureModels.swift`](../ShotGuide/CameraFeatureModels.swift)의 앱 `CameraMode/CaptureSettings`와 [`CameraContracts.swift`](../Packages/CameraContracts/Sources/CameraContracts/CameraContracts.swift)의 동명 계약이 별도 source of truth로 존재한다.
- `ShotGuideCameraKit/Sources/*`의 compatibility target 대부분은 one-line `@_exported import`다.
- session lifecycle은 single, MultiCam, DualAspect, MultiPhoto 서비스 네 곳에 분산돼 있고 `CameraCaptureController`가 이를 다시 전역 조정한다.
- LUT/화질 처리는 package core와 앱 `CameraProcessing.swift`, `CameraPreview.swift`에 중복돼 preview·사진·영상·MultiPhoto의 색공간과 renderer가 일치하지 않는다.

현재 주요 production 소유자는 다음과 같다.

| 영역 | 현재 production 소유자 |
| --- | --- |
| 단일 센서·마이크·사진/영상 session | `CameraCaptureService` actor |
| 전·후면 MultiCam·오디오·writer | `MultiCamCaptureService` actor |
| 세로·가로 동시촬영 | `DualAspectLensCaptureService` actor |
| MultiPhoto phase graph | `MultiPhotoCaptureService` |
| 모드 전환·전체 reset·발열 반응 | `CameraCaptureController` |
| 실제 LUT preview·사진·영상 처리 | 앱 `CameraPreview.swift`·`CameraProcessing.swift` |

## 권장 package와 product

최종적으로 package root는 `ShotGuideCameraKit` 하나를 사용하고 아래 target을 library product로 노출한다. 이 구조가 안정된 뒤 독립 버전·독립 저장소 배포가 실제로 필요한 product만 분리한다.

| Product | 주요 target | 소유 범위 |
| --- | --- | --- |
| `CameraHardwareKit` | `CameraHardwareDomain`, `SensorAudioRuntime` | 카메라·마이크 권한, sensor registry, 공개 mic route, capability snapshot, orientation source. session 생성은 금지 |
| `CameraImageKit` | `CameraLUTCore`, `CameraLUTRender`, `CameraQualityCore`, `CameraQualityRender`, `CameraMediaProcessing` | LUT parse/검증/compile, 공통 Metal·Core Image renderer, 품질 정책, 사진·영상 derivative adapter |
| `MultiCameraKit` | `MultiCameraDomain`, `MultiCameraRuntime` | MultiCam/MultiPhoto/DualAspect graph plan, synchronized stream, hardware/system-pressure cost. lifecycle 직접 시작·정지는 금지 |
| `DeviceHealthKit` | `DeviceHealthDomain`, `DeviceHealthRuntime` | thermal·camera pressure·memory·storage·encoder/back-pressure snapshot과 deterministic policy decision |
| `CameraModesKit` | `StillModes`, `VideoModes`, `MultiCameraModes`, `PanoramaMode` | 모드별 capability·setting 검증과 `CaptureGraphPlan` 생성 |
| `CameraInteractionKit` | `CameraInteraction` | mode tap/drag/snap/latest-only, orientation, control priority, navigation reducer. SwiftUI rendering 없음 |
| `CameraUI` | `CameraUIComponents`, `CameraPreviewUI` | SwiftUI control, preview adapter, overlay, 접근성, localization/resource |
| `CameraRuntimeKit` | `CameraSessionRuntime`, `CameraComposition` | active graph의 단일 lifecycle authority와 production facade. 앱 composition에서만 사용 |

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
- mode target은 AVFoundation·UIKit·SwiftUI를 import하지 않는다.
- `CameraUI`는 concrete capture service 또는 session을 알지 않는다.
- `DeviceHealthKit`은 session을 직접 변경하지 않고 decision만 반환한다.
- capture callback에서 Photos·iCloud·filesystem UI 작업을 실행하지 않는다.
- `CMSampleBuffer/CVPixelBuffer` 수명은 소유 queue/executor 안에 유지하고 일반 UI state로 넘기지 않는다.
- 앱은 underscored re-export에 의존하지 않고 필요한 product를 명시적으로 import한다.

Photos/iCloud/Files, ShotGuide 전용 diagnostic export, 사용자 LUT importer, 앱 화면 composition과 release 기능은 앱에 남긴다.

## 핵심 runtime 계약

`CaptureSessionCoordinator` actor만 active graph의 lifecycle을 변경한다. Single, MultiCam, DualAspect, MultiPhoto backend는 각 session·delegate·callback queue 구현을 캡슐화하지만 coordinator 승인 없이 독립 start/stop/reconfigure하지 않는다.

```swift
protocol CaptureSessionCoordinating: Actor {
    func prepare(_ plan: CaptureGraphPlan) async throws
    func start() async throws -> CaptureReadiness
    func reconfigure(_ plan: CaptureGraphPlan) async throws
    func stop() async
}
```

모드 package는 `CaptureGraphPlan`을 만들고 session을 만들지 않는다. 발열 package는 `ResourceDecision`을 만들고 graph를 바꾸지 않는다. UI는 `CameraIntent`를 보내고 `CameraViewState`를 받는다.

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

현재 13개 mode package는 순수 policy를 분리한 점은 좋지만 대부분 단일 소스·소수 테스트로 구성돼 package root 단위가 지나치게 작다.

권장 grouping은 다음과 같다.

- `StillModes`: Photo, Portrait, Spatial Photo
- `VideoModes`: Video, Cinematic, Slow Motion, Time Lapse, Spatial Video
- `MultiCameraModes`: Dual Video, Creator, Dual Aspect
- `MultiPhoto`: 복잡한 phase/state/storage 때문에 독립 target 유지
- `PanoramaMode`: motion/stitch runtime 때문에 독립 target 유지

기존 13개 product는 migration 중 adapter로 유지한다. 새 grouped target을 production app이 실제 사용하고 package/app/실기기 parity가 확인된 뒤 제거한다.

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

- 앱과 package의 중복 `CameraMode/CaptureSettings`를 adapter 뒤 하나의 domain으로 통합한다.
- `CaptureGraphSignature`, `CaptureGeneration`, `CaptureReadiness`, `CameraIntent/ViewState`를 정의한다.
- 저장 설정은 versioned Codable migration으로 유지한다.

### Stage 2 — Hardware와 health 추출

- sensor discovery·permission·mic route를 `CameraHardwareKit`으로 옮긴다.
- `ResourceFeatureGate`와 `DualCaptureResourceGovernor`를 하나의 `DeviceHealthKit` policy로 통합한다.
- 이 단계에서는 기존 session owner를 유지해 동작 차이를 줄인다.

### Stage 3 — 중앙 session authority

- `CaptureSessionCoordinator`를 추가하고 single graph를 먼저 adapter로 연결한다.
- warm reconfigure와 deferred output start를 유지한다.
- MultiCam·DualAspect를 다음으로, phase rebuild가 복잡한 MultiPhoto를 마지막으로 이전한다.

### Stage 4 — LUT·화질 단일화

- LUT core를 정리하고 preview/thumbnail을 공통 renderer로 교체한다.
- 단일 사진, 영상, MultiPhoto 순으로 같은 renderer와 color contract를 사용한다.
- parity가 확인될 때까지 앱 구현은 compatibility adapter로 남긴다.

### Stage 5 — Mode policy와 interaction

- 모드별 switch를 grouped mode policy registry로 이동한다.
- mode picker와 UI gesture를 `CameraInteractionKit` reducer로 이동한다.
- UI는 `CameraViewState/CameraIntent`에만 연결한다.

### Stage 6 — UI component와 정리

- reusable control·preview·overlay부터 `CameraUI`로 이동한다.
- production app이 새 target을 실제 import하고 실기기 gate를 통과한 뒤 one-line bridge·중복 타입·구 package root를 제거한다.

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

- Swift Package Manager에서 target은 module 단위이고 product는 외부에 제공하는 build artifact다: [Introducing Packages](https://docs.swift.org/swiftpm/documentation/packagemanagerdocs/introducingpackages/), [PackageDescription](https://docs.swift.org/package-manager/PackageDescription/PackageDescription.html)
- Apple AVCam은 blocking capture configuration을 main thread 밖 actor가 소유하도록 구성하고 session 변경을 한 번의 configuration transaction으로 적용한다: [AVCam: Building a camera app](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app)
- preview에 불필요한 output 초기화는 지연하고 first preview 이후 비핵심 작업을 수행한다: [Building a responsive camera app that launches quickly](https://developer.apple.com/documentation/avfoundation/building-a-responsive-camera-app-that-launches-quickly)
- camera pressure는 device state와 MultiCam hardware/system-pressure cost로 관찰하고 지속 불가능한 graph를 낮춰야 한다: [SystemPressureState](https://developer.apple.com/documentation/avfoundation/avcapturedevice/systempressurestate-swift.class), [systemPressureCost](https://developer.apple.com/documentation/avfoundation/avcapturemulticamsession/systempressurecost)

## 최종 추천

**한 package root, 명확한 target 경계, 중앙 session authority, grouped mode policy, interaction/UI 분리**로 진행한다. 첫 구현 단계는 UI 파일 이동이 아니라 `Domain 단일화 → CameraHardwareKit/DeviceHealthKit → CaptureSessionCoordinator` 순서가 가장 안전하다.
