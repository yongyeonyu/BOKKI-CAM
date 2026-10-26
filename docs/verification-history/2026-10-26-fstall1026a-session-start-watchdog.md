# FSTALL1026A — 세션 시작 watchdog (2026-10-26)

빌드 106 프리즈(`2026-10-26-camera-freeze-start-running.md`)에 대한 수정. 진단에서 확정한
정지 지점은 **`AVCaptureSession.startRunning()`이 반환되지 않은 것**이었고, 앱이 스스로 빠져나올
수 없었던 이유는 그 호출이 세션 런타임의 `lifecycleLock`을 **잡은 채** 동기 실행됐기 때문이다.

---

## 1. 고친 것

### 1-1. 시작 호출을 락 밖으로, 그리고 시간 제한

`SingleCameraSessionRuntime`:

```swift
public func startRunning(timeout: Duration) -> SessionStartOutcome   // .running / .alreadyRunning / .timedOut
public static let startTimeout: Duration = .seconds(4)
```

- 차단 호출을 **전용 큐**에서 실행하고 `DispatchSemaphore`로 기다린다. `lifecycleLock`은 더 이상
  이 호출 동안 잡히지 않는다 → wedge되어도 세션 교체가 락에서 막히지 않는다.
- 시도마다 **새 큐**를 만든다. wedge된 시도는 스레드를 영구히 붙잡으므로, 공유 큐를 쓰면 이후 모든
  시작이 그 뒤에서 기다리게 된다.
- 4초는 정상 시작(실측 0.6초, 08:28:50→08:28:51)보다 넉넉하고, UI가 얼어붙기 전에 실패로 끝날 수
  있는 상한이다.

### 1-2. wedge된 세션은 절대 건드리지 않는다

`startRunning()`이 반환되지 않은 세션에는 **스레드가 아직 그 안에 있다**. 그래서:

| 동작 | wedge된 세션 |
|---|---|
| `stopRunning()` | 호출하지 않음(가드 추가) |
| `teardown()`의 `beginConfiguration`/`commitConfiguration`/출력·입력 제거 | 호출하지 않음(가드 추가) |
| `replaceActiveSession` | `processLifetimeQuarantine`에 보관만 하고 교체 세션을 발행. 해제하지 않음 |

해제하면 그 스레드 아래에서 dealloc되는 위험이 있고(CRASH1001A 계열), `stopRunning()`은 같은
media service에서 다시 기다린다. 프로세스 수명 동안 붙잡아 두는 편이 맞다.

### 1-3. 실패를 복구 경로로 넘긴다

`CameraCaptureService.startSessionWithWatchdog(phase:mode:)`가 네 곳의 시작 지점을 감싼다:

| 위치 | 경로 |
|---|---|
| `start` (콜드 스타트) | `phase: "start"` |
| `reconfigure` | `phase: "reconfigure"` |
| `configureSession` 내부 재시작 | `phase: "configure"` — **10-26에 실제로 멈춘 지점** |
| `updateVideoDataDelegate`의 defer | 기존 래퍼 유지(defer라 throw 불가) |

타임아웃이면 `camera_session_start_watchdog_fired` 진단을 남기고 `lifecycle = .failed` +
`CaptureError.sessionStartTimedOut`을 던진다. 그러면 컨트롤러의 **이미 있는 복구 경로**가 이어받는다:

- warm 재구성 실패 → `camera_warm_reconfiguration_cold_fallback`(8029행~) → `prepareCaptureGraph`가
  `resetCaptureResources`로 세션을 **새로 발행**(wedge 세션은 격리) + 출력 재생성 → 콜드 스타트 재시도.
- 즉 얼어붙는 대신 "다시 시작"으로 넘어간다. 사용자에게는 `The camera stopped responding and was
  restarted.`가 보인다.

`CaptureError.sessionStartTimedOut`을 추가했다(기존 `.cameraUnavailable`은 "No camera is
available."이라 원인을 잘못 전달한다).

## 2. 진단에서 뒤집힌 가설 하나

당초 B안으로 잡았던 **"런타임 에러 후 세션이 재사용돼서 wedge됐다"는 틀렸다.** 로그에는
08:28:50에 `single_session_recreated_after_reset`(seq 609)이 찍혀 있었고, `retired_quarantine_count=0`
으로 **이미 새 세션이 발행된 뒤**였다. 그 새 세션에서 시작한 인물 전환이 멈춘 것이다.

그래서 "에러 후 세션 강제 교체"는 **추가 구현하지 않았다**(이미 동작 중). 대신 남은 구멍인
watchdog만 채웠다. 근거 없이 지연(backoff)을 넣는 것도 하지 않았다 — 세션이 이미 새것이었으므로
지연이 도움이 된다는 증거가 없다.

## 3. 검증

- `xcodebuild ... -destination 'generic/platform=iOS'` → **BUILD SUCCEEDED**
- `xcodebuild build-for-testing ...` → **TEST BUILD SUCCEEDED**
- `SingleCameraModeRuntimeTests`에 1개 추가(기기 실행 전용):
  `testStartAttemptIsBoundedByItsWatchdogAndWedgedSessionIsNotTornDown`
  - 500ms 타임아웃으로 시작 시도가 2초 안에 **반드시** 돌아온다(멈춤 없음).
  - `timedOut`이면 `hasWedgedSession == true`.
  - 교체 후 세션 정체성이 바뀌고, 격리 수가 늘고, wedge 세션의 그래프는 그대로다.
- 호스트 StillModes 64개 유지 확인.

## 4. 검증하지 못한 것

- **기기 실행 없음.** 폰이 이 Mac에 없어(§TFIX1026A §6) 아래는 소스·빌드로만 뒷받침된다.
  1. 정상 시작이 여전히 ~0.6초인가(4초 상한이 정상 경로를 늦추지 않는가).
  2. 재현 조건(백그라운드 25분 → 복귀 → 빠른 모드 전환 반복)에서 멈추지 않고
     `camera_session_start_watchdog_fired` → 콜드 폴백 → 프리뷰 복귀까지 가는가.
  3. 프리즈가 재발하지 않을 때: 정상 로그에 `watchdog_fired`가 **없어야** 한다(오탐 없음).
- 4초는 실측 1회(0.6초)에 여유를 둔 값이다. 느린 기기(11 Pro)에서 첫 시작이 4초를 넘는 사례가
  있는지 확인하지 않았다. 있으면 상한을 올려야 한다.
- `MultiCamCaptureService`의 `session.startRunning()` 호출은 **손대지 않았다**. 같은 위험이 있으므로
  후속 작업으로 남긴다.
