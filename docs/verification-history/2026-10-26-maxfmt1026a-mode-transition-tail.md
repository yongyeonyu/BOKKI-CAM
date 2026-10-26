# MAXFMT1026A · TRANSBAR1026B · OUTPUTKEEP1026B — 초기값 고정과 모드 전환 (2026-10-26)

사용자 요청:

> 모든 카메라의 초기값은 최대해상도에 최대 프레임으로 고정
>
> 모드별 전환시 녹화 버튼 뒤에 로딩바 삭제. 그리고 모드 전환이 너무 느림. 근본원인 개선

---

## 1. MAXFMT1026A — 모든 카메라의 초기값을 최대 포맷으로

### 이미 있던 것과 없던 것

`ShotGuideCaptureSettings.applyLaunchDefaults`는 이미 "최대 해상도·최대 프레임"을
의도하고 있었다. 센티널 두 개가 그 장치다.

- `videoResolution = .automatic` → `CameraCaptureService`가 그 센서가 광고하는
  **픽셀 수 최대 포맷**으로 확장한다.
- `frameRate = 0` → 그 포맷이 노출하는 **최대 프레임**으로 확장한다.

문제는 호출 조건이었다.

```swift
if !restoresModeJSON || (CameraModeSettingsStore.shared.lastProfile == nil
    && UserDefaults.standard.object(forKey: "camera.mode") == nil) {
    settings.applyLaunchDefaults { capability.supports($0) }
}
```

즉 **첫 실행에서만** 돌았다. 두 번째 실행부터는 `loadSettings`가 저장된 값을 그대로
올리고, `loadSettings`는 `.automatic`을 **1080p로 접는다**
(`CameraCaptureController+SettingsPersistence.swift`). 결과적으로 두 번째 실행은
1080p30으로 돌아왔다.

### 바꾼 것

`applyLaunchDefaults`에서 포맷 부분을 `applyMaximumFormatDefaults()`로 분리하고,
게이트 **밖에서 무조건** 부른다. 모드는 복원된 값을 유지하고 포맷 센티널만 다시 박는다.

```swift
mutating func applyMaximumFormatDefaults() {
    videoResolution = .automatic
    frameRate = 0
    dualFrontVideoResolution = .automatic
    dualFrontFrameRate = 0
    dualBackVideoResolution = .automatic
    dualBackFrameRate = 0
    videoPerformancePolicy = .resolutionAndFrameRatePriority
}
```

`photoResolution`은 **건드리지 않는다**. 그 값은 센서별로 다르고(후면 48MP, 전면
12MP), 뒤집기 경로가 새 센서의 최대값으로 직접 맞춘다.

카메라를 뒤집을 때도 같은 원칙을 적용했다. 새로 활성화되는 센서는 이 세션에서
한 번도 설정된 적이 없으므로, 그 센서의 초기값이 곧 최대값이다.

```swift
updated.photoResolution = .megapixels48
updated.applyMaximumFormatDefaults()
```

`.megapixels48`은 앱이 아는 가장 큰 래스터이고,
`SingleCameraSettingsReconciliationPolicy`가 새 센서가 실제로 광고하는 가장 큰
래스터로 치유한다. 이게 없으면 전면의 12MP 선택이 뒤집기 후에도 살아남아 후면이
48MP 대신 12MP로 남았다.

### 검증

- 단위 테스트 3개 추가 (`CameraFeatureModelsTests`): 모드를 바꾸지 않는지, 사진
  래스터를 건드리지 않는지, 멱등인지.
- 기기: 18 Pro Max에서 연속 3회 재실행. 세 번 모두 복원된 모드의 최고 품질 포맷이
  선택됐다(`photo_format_aperture_selection.selected_highest_quality=true`,
  `applied_fps=30.0`). **정직하게**: 이 3회는 인물 모드로 복원되어 "예전에는 1080p로
  돌아왔다"를 직접 재현하지는 못했다. 회귀 방지는 단위 테스트가 담당한다.

---

## 2. TRANSBAR1026B — 녹화 버튼 뒤 로딩바 삭제

`ModeTransitionIndicator` 하나뿐이었다. 모드 레일 아래에 붙던 72×2pt 캡슐로,
150ms 뒤에 나타나 200ms 뒤에 사라졌다. 테스트 참조는 없었다. 사용과 구조체를 모두
지웠다. `isModeTransitioning` 상태 자체는 그대로다(다른 컨트롤이 계속 쓴다).

---

## 3. OUTPUTKEEP1026B — 모드 전환이 느린 근본 원인

### 측정 (build 107, 18 Pro Max, `-ShotGuideUITestSessionChurn`)

`camera_mode_change_requested` → `camera_start_ready` 짝 22개:

| 대상 모드 | n | median | min | max |
|---|---|---|---|---|
| portrait | 5 | 1140ms | 1026 | 1850 |
| dualAspect | 8 | 780ms | 650 | 1055 |
| photo | 2 | 865ms | 850 | 880 |
| video | 4 | 404ms | 380 | 1155 |
| cinematic | 3 | 266ms | 260 | 336 |

인물 모드만 유독 길었다. 한 전환을 분해하면:

```
   0.0ms  camera_mode_change_requested      dualAspect -> portrait
 248.1ms  single_session_start_begin
 254.6ms  single_session_configuration_completed
 564.4ms  single_session_start_running_completed   (startRunning 310ms)
 580.6ms  depth_frame_first                        ← 프레임은 이미 흐른다
1836.4ms  video_data_output_attachment_changed     ← 1.25초 침묵
1837.5ms  camera_readiness_publication_attempt
1850.2ms  camera_start_ready
```

세션은 0.58초에 이미 돌고 프레임을 내보내고 있었다. 나머지 1.27초는 **준비도 발행
게이트 앞에서** 사라졌다. 같은 구간의 video 전환은 꼬리가 19ms, photo는 17ms였다.
즉 그래프/세션 비용이 아니라 인물 모드에만 있는 무언가다.

### 원인

`finishStartup`의 `.single` 분기는 세션 시작 **후** 프리뷰 프레임 정책을 다시 계산한다.

```swift
let framesRequired = singlePreviewFrameDeliveryRequired(for: settings)
applyPreviewFrameDeliveryPolicy(for: settings)
await captureService.setVideoFrameSink(framesRequired ? sensorDriver : nil, ...)
```

인물 모드에서 `framesRequired`는 `capability.hardwareApertureStatus.isSupported`에
달려 있다. 그래프를 만들 때(248ms) 그 능력은 **직전 dualAspect 그래프의 낡은 값**이라
"소프트웨어 조리개"로 판정 → 프레임 필요 → `video data output`을 붙인다. 세션이 시작된
뒤(584ms) 능력이 갱신되며 하드웨어 조리개(1.48–4.0)가 확인되고, 정책이 뒤집힌다.

그 뒤처리가 `updateVideoDataDelegate()`다. 소비자가 없어졌으니 출력을 **떼어낸다**.
그런데 세션은 이미 돌고 있다. `beginConfiguration()` → `removeOutput()` →
`commitConfiguration()`은 살아 있는 그래프를 다시 커밋하는 일이고, 인물 모드에서는
LiDAR depth 연결과 하드웨어 조리개 때문에 **1.25초**가 걸린다. video 전환은 같은
지점에서 이미 sink가 nil이라 뗄 것이 없어 커밋 자체가 없다(꼬리 19ms).

### 고친 방법

돌고 있는 세션에서 출력을 떼지 않는다. 대신 delegate를 즉시 비워 전달을 멈추고
( delegate 없는 `AVCaptureVideoDataOutput`은 프레임을 만들지 않는다 ), 분리는
**다음 그래프 트랜잭션**으로 미룬다. 그 트랜잭션은 어차피 그래프를 다시 짓기 때문에
출력 하나 떼는 비용이 0이다.

```swift
let defersRemoval = isConfigured && !hasVideoDataConsumer
    && outputAttached && session.isRunning
```

소비되었을 때의 기록은 `video_data_output_removal_deferred` /
`video_data_output_removal_deferred_applied`로 남는다.

### 검증 (build 107 + 패치, 같은 기기, 같은 하니스)

- 인물 전환 꼬리: **1273ms → 23ms**. `single_session_start_running_completed`(1453.3)
  → `camera_start_ready`(1476.2).
- 이 실행에서 `video_data_output_removal_deferred`는 **0건**이었다. 정책이 그래프
  구성 시점(3.3ms)에 이미 `native_preview_only`로 맞았기 때문이다. 즉 이 실행은
  "꼬리가 사라진 상태"를 보여 주지만, 지연 분기 자체를 태운 것은 아니다. 그 분기는
  능력이 낡은 채로 그래프가 만들어지는 경우를 위한 방어선이다.
- 24개 전환 전체 median 816ms → 852ms. **개선이 아니다.** 꼬리를 없앤 만큼
  `AVCaptureSession.startRunning()`이 그만큼 흔들렸기 때문이다.

### 남은 것 — 진짜 병목

`single_session_start_running_requested` → `_completed`, 같은 빌드·같은 열 상태
(`thermal_state=fair`)에서:

| 실행 | n | median | min | max |
|---|---|---|---|---|
| 기준선 | 5 | 754ms | 310 | 767 |
| 패치 후 | 3 | 681ms | 229 | 1140 |

`startRunning()` 자체가 229–1140ms로 3~5배 흔들린다. 이건 AVFoundation이 하드웨어
파이프라인을 올리는 시간이라 앱 코드로 줄일 수 없다. 전환 시간을 더 줄이려면
`single`↔`dualAspect` 가족 교체에서 그래프를 아예 갈아엎지 않는 쪽(현재 cinematic이
타는 warm 재구성 경로, 266–414ms)으로 옮겨야 한다. 이번 커밋은 그 작업을 하지 않았다.

### 정직한 한계

- 이 하니스는 모드를 초당 3~4회 연사한다. 연사 중 `camera_control_deferred`가 여러 번
  찍히므로 위 수치는 **사용자가 한 번 전환할 때의 체감**보다 길다.
- UI 자동화는 이번에도 돌리지 않았다. 두 기기 모두 `devicectl`에는 잡히지만
  `system_profiler SPUSBDataType`에 아이폰이 없다.
