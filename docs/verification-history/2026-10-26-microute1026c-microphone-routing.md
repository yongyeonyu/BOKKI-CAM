# MICROUTE1026C — 마이크 라우팅을 하나의 결정으로 (2026-10-26)

사용자 요청:

> 비디오 모드에 진입하면 마이크가 시스템 - 리어 왔다 갔다 하는데 안정적으로 마이크 딱
> 잡아서 연결해야지. 시스템은 뭐냐?
> 마이크 모드를 전면 / 후면 / 시스템 (전면, 후면 제외한 마이크) / 아이팟 / AUX 이렇게
> 정의하고 각각의 마이크 입력 패스를 정확하게 구현해줘.
> 우선순위는 1. 에어팟 2. 외부마이크 3. 센서 방향에 따른 마이크(리어, 전면) 4. 시스템.
> 향상된 마이크는 … (aux/에어팟 조합표) …
> 시네마 - 향상된 마이크 불가, 단 aux, 에어팟 단일 입력 가능
> 멀티카메라 / 크리에이터 - 리어+프론트 조합 영상 제작 시 리어+프론트+(시스템 or aux or
> 에어팟), 개별영상은 개별 마이크

---

## 1. 왜 왔다 갔다 했나

마이크를 **고르는 곳이 없었다**. 매번 다시 물어봤다.

`CaptureMicrophoneConfiguration.apply`와 `refreshMicrophoneDirection`이 각각
`AVAudioSession.availableInputs` / `currentRoute` / `preferredInput`을 그 순간에 읽고
`setPreferredInput`을 호출했다. 호출 지점은 네 곳(그래프 구성 두 곳, 입력 추가, 라우트
옵저버)이고, 라우트 옵저버는 `setPreferredInput`이 만든 변화로 다시 깨어난다.

그 위에 라벨이 얹혀 있었다.

```swift
let orientation = actualInput?.selectedDataSource?.orientation
let actualLabel = directional ? (orientation == .front ? "Front Microphone" : "Rear Microphone")
                               : "System Microphone"
```

`selectedDataSource`는 라우트가 **정착하기 전까지 nil**이다. 그래서 같은 세션 안에서
"System Microphone"과 "Rear Microphone"이 번갈아 찍혔다. 사용자가 본 것이 이것이다.
`시스템`은 별도의 마이크가 아니라 **전면·후면 빌트인을 뺀 나머지**(외부 입력, 또는
방향 데이터 소스가 없는 기본 입력)라는 뜻이고, 그 "나머지"가 정착 중에 잠깐 잡힌 값이었다.

## 2. 구조

`ShotGuideCameraKit/Sources/VideoModes/MicrophoneRoutePolicy.swift` — 부작용 없는 순수
정책. 입력은 (요청 모드, 카메라 방향, 입력 인벤토리, 세션 종류), 출력은 라우트 하나와
그 근거다.

```swift
public static let fallbackPriority: [MicrophoneRouteKind] =
    [.airPods, .aux, .back, .front, .system]
```

- **명시 요청이 가능하면 그대로 존중**한다. 우선순위 사다리는 요청이 `auto`이거나
  기기가 그 요청을 제공하지 못할 때만 탄다. 그렇지 않으면 메뉴가 의미가 없어진다.
- `auto`는 센서 방향에서 시작한다: 에어팟 → aux → 카메라가 향한 빌트인 → 반대편 빌트인
  → 시스템.

향상된 마이크 조합표는 `enhancedInputs(for:inventory:sessionKind:)`에 그대로 옮겼다.

| 상황 | 전면 | 후면 |
|---|---|---|
| aux·에어팟 없음 | 후면 + 전면 | 후면 + 전면 |
| aux 연결 | 시스템 + aux | 시스템 + aux |
| 에어팟 | 에어팟 + 시스템 | 에어팟 + 시스템 |
| 시네마 | (없음) aux 또는 에어팟 단일만 | 같음 |
| 멀티카메라/크리에이터 조합 | 후면 + 전면 + (시스템 or aux or 에어팟) | 같음 |

## 3. 바꾼 것

| 파일 | 변경 |
|---|---|
| `VideoModes/MicrophoneRoutePolicy.swift` | 신규. 라우트 종류·인벤토리·해석·조합표 |
| `CaptureMicrophoneConfiguration.swift` | `apply`가 정책 결과를 적용. `inventory(from:)` 추가 |
| `CameraFeatureModels.swift` | `CaptureMicrophoneMode`에 `front/back/system/airPods/aux` 추가 |
| `CameraCaptureService.swift` | `appliedMicrophoneRoute` 래치, 라벨을 래치에서 유도 |
| `CameraControlsView.swift` | 2단 토글 → 6개 선택 메뉴 |

### 라벨이 흔들리지 않게

```swift
let latched = appliedMicrophoneRoute
switch latched?.kind { case .front: route = ("single.front", "Front Microphone", false) … }
```

웨이브폼 위젯과 방향 진단이 모두 이 래치를 읽는다. `AVAudioSession`에게 다시 묻지
않으므로 정착 타이밍이 화면을 바꾸지 못한다. 향상된 조합이 걸리면 라벨에 `(Enhanced)`가
붙는다.

### 플랫폼이 못 하는 것은 못 한다고 적는다

`AVCaptureSession`은 오디오 입력을 **하나만** 받는다. 빌트인 쌍(전면+후면)은
`multichannelAudioMode = .stereo`로 실제로 결합되지만, `에어팟 + 시스템`이나
`시스템 + aux`는 한 입력으로 결합할 수 없다. 그래서 진단에 둘을 나눠 적는다.

```
enhanced_requested=true  enhanced_applied=false  enhanced_inputs=airpods+system
```

정책은 사용자가 정의한 조합을 그대로 반환하고, 적용 계층이 실제로 가능한 것만 적용한 뒤
차이를 남긴다. 조용히 다른 소리를 내지 않는다.

### 시네마

`MicrophoneSessionKind.cinematic`이면 `enhancedInputs`는 항상 비어 있다. 대신 라우트
자체는 aux·에어팟 단일 입력을 허용한다. 컨트롤도 시네마에서 열리도록
`enhancedMicrophoneModeSupported`를 `video || cinematic`으로 넓혔다.

## 4. 검증

- **정책 단위 테스트 18개** (`VideoModesTests/MicrophoneRoutePolicyTests.swift`):
  사다리 순서, 명시 요청 우선, 불가능한 요청의 폴백, 센서 방향, 시스템 최후순위,
  입력이 하나도 없을 때도 결정을 내는지, 조합표 4행, 시네마 금지, 멀티카메라 조합.
  패키지 전체 166 → 184 테스트, 0 실패.
- **모델 단위 테스트 3개**: `selectable`이 5개 + auto인지, 저장된 `all`이 여전히
  디코드되는지, 각 모드가 정책 라우트로 매핑되는지.
- 앱 타깃 `BUILD SUCCEEDED`, 테스트 타깃 `TEST BUILD SUCCEEDED`.

### 기기 (iPhone 18 Pro Max, build 107 + MICROUTE1026C, `-ShotGuideUITestSessionChurn`)

**결정이 하나로 유지된다.** `microphone_mode_applied` 9건이 전부 동일하다.

```
requested=auto camera_position=back route=back reason=automatic
enhanced_requested=true enhanced_applied=true enhanced_inputs=back+front
session_kind=single multichannel_mode=1
inventory=airpods=false;aux=false;front=true;back=true;system=true
```

`multichannel_mode=1`은 `.stereo`다. 사용자가 정의한 "전면 마이크 + 후면 마이크" 조합이
실제로 스테레오 입력으로 걸렸다.

**라벨이 흔들리지 않는다.** `video_microphone_direction_applied` 4건 모두 `route=back`
인데, 그 사이 `actual_source`는 `뒷면 → 뒷면 → 뒷면 → system`으로 흔들렸다. 예전에는 이
`actual_source`가 곧 라벨이었으므로 화면이 시스템/후면을 오갔다. 지금은 라벨이
래치(`route=back`)에서 나오므로 흔들리지 않는다. 웨이브폼 라우트 변경도
`microphone_waveform_route_changed`가 `single.back` 하나뿐이다 — 세션 내내 같은 라우트.

부수 확인: `camera_start_ready` 24, 첫 프레임 타임아웃 0, 준비도 타임아웃 0, 준비도 발행
실패 0. 이 실행의 열 상태는 `serious`였으므로 전환 시간 수치는 인용하지 않는다.

## 5. 하지 않은 것 (정직하게)

- **멀티카메라/크리에이터 조합의 실제 적용 경로는 연결하지 않았다.** 그 그래프의 오디오
  입력은 `MultiCamCaptureService`가 소유하고, 이 파일의 `currentAudioInput`은 단일
  세션 것이다. 조합 규칙은 정책에 구현·테스트되어 있지만, 멀티캠 세션에 물리는 일은
  별도 작업이다. 그래서 컨트롤은 video·cinematic에서만 열린다.
- **AirPods·aux를 실제로 연결한 실행은 없다.** 이 기기 실행의 인벤토리는
  `airpods=false;aux=false`였다. 그 경로는 정책 단위 테스트로만 덮여 있다.
- 화면에서 메뉴를 직접 눌러 본 검증은 없다. UI 자동화는 두 기기 모두
  `system_profiler SPUSBDataType`에 아이폰이 잡히지 않아 실행할 수 없다.
