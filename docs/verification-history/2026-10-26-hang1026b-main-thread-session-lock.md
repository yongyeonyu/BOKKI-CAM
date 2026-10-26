# HANG1026B — 메인 스레드가 세션 락에서 멈춘 문제 (2026-10-26, 빌드 107)

사용자 보고: **"아이폰18에서 실행 안되는 이슈 있음."** 무선으로 로컬 로그와 크래시
리포트를 받아 원인을 확정하고 고쳤다.

---

## 1. "실행이 안 된다"의 실체

앱은 죽어 있지 않았다. 실행 요청은 기존 프로세스를 포그라운드로 올릴 뿐이었고, 그
프로세스가 **종료 단계에서 시스템 워치독에 맞아 죽고 있었다.**

`systemCrashLogs`에서 확인한 리포트:

```
ShotGuide-2026-10-26-172924.ips      build 106
EXC_CRASH / SIGKILL                  termination 2343432205
FRONTBOARD  0x8BADF00D               "Failed to terminate gracefully after 5.0s"
WatchdogEvent: process-exit
```

즉 **메인 스레드가 5초 넘게 응답하지 못하면 iOS가 앱을 강제 종료한다.** 사용자에게는
"앱이 안 열린다"로 보인다.

## 2. 상징화(symbolication)

`.ips`의 프레임은 `imageIndex` + `imageOffset`이므로 `usedImages[i].base`를 더해 주소를
만들고, `slice_uuid`(`c7b06bea-…`)가 일치하는 빌드 106 dSYM으로 `atos`에 넘겼다.

```
4  CameraPreviewView.updateConnection()   CameraNativePreview.swift:449
5  @objc CameraPreviewView.layoutSubviews()
...
17 -[AVCaptureVideoPreviewLayer observeValueForKeyPath:ofObject:change:context:]
   → _NSSetBoolValueAndNotify
```

읽는 법: 프리뷰 레이어가 **세션의 `isRunning` KVO**를 받아 CA 트랜잭션을 커밋했고, 그
커밋이 `layoutSublayers` → `layoutSubviews`로 되돌아 들어왔다. 그 안에서
`updateConnection()`이 세션을 읽다가 멈췄다.

## 3. 기제 — 왜 멈추는가

`-[AVCaptureSession inputs]`는 세션의 `@synchronized` 락(`objc_sync_enter`)을 잡는다.
캡처 액터(`CameraCaptureService`)는 `AVCaptureSession.startRunning()` **전체 구간** 동안
그 락을 쥐고 있다.

| 스레드 | 하는 일 |
|---|---|
| 캡처 액터 | `startRunning()` — 세션 락 보유, 실측 0.6초(느리면 수 초) |
| 메인 스레드 | 레이아웃 패스 → `session.inputs` → `objc_sync_enter`에서 **대기** |

메인 스레드가 시작이 끝날 때까지 멈추고, 그 시간이 5초를 넘으면 §1의 워치독이 발동한다.
`AVCaptureDevice(uniqueID:)`는 레지스트리 조회라 세션을 건드리지 않으므로 이 경쟁에서
자유롭다 — 그래서 기기를 **데이터로** 넘기는 방향으로 고쳤다.

## 4. 고친 것

프리뷰 경로에서 메인 스레드가 세션 상태를 읽는 자리를 전부 없앴다. 진단 필드만 옮겼고
동작은 바꾸지 않았다.

| 파일 | 변경 |
|---|---|
| `CameraNativePreview.swift` | `CameraPreview`가 `videoDeviceID`를 **데이터로** 받는다. `CameraPreviewView`가 `AVCaptureDevice(uniqueID:)`로 캐시하고, `configureRotationCoordinator(for:)`가 더 이상 `session.inputs`를 읽지 않는다. 진단 읽기는 utility 큐로 이동: `beginBinding`의 `single_preview_binding_requested`, `scheduleReadbacks`의 `isRunning`/`isInterrupted`, `recordBinding`의 `single_preview_layer_bound` |
| `CameraCaptureController.swift` | `waitForRunningUninterruptedSession`이 `@MainActor`에서 50ms 폴링으로 `isRunning`을 읽던 것을 continuation 기반 off-main 읽기(`sessionReadiness`)로 교체 |
| `CameraPreview.swift` | 멀티캠 `reportPreviewConnection`의 `isRunning`/`inputs.count`/`connections.count`를 utility 큐로 이동 |
| `ShotGuideCameraView.swift` · `Editor/GuideEditorView.swift` | 두 `CameraPreview(...)` 호출부가 컨트롤러가 이미 발행하는 `capability.activeVideoDeviceID`를 넘긴다 |

`recordBinding`은 **바인드가 완료되는 순간** 불리는데, 그 시점이 정확히 `startRunning()`
구간과 겹칠 수 있어 별도로 손봤다. 이 이벤트는 크래시 상징화에서 기준점이 되므로 필드가
비면 안 된다 — §6에서 따로 검증했다.

## 5. 검증 (아이폰 18 Pro Max, 빌드 107, Wi-Fi)

`devicectl`로 설치·실행하고 앱 컨테이너의 `camera-latest.jsonl`을 받아 분석했다. 로그가
30MB를 넘으면 `devicectl device copy from`이 **정확히 30,000,000바이트에서 잘려** 최신
구간을 못 받는다. 그래서 측정 전에 빈 파일을 밀어 넣어 로그를 리셋했다(사용자 데이터는
건드리지 않는다).

### 5-1. 콜드 스타트 6회 (photo ↔ portrait 교대) + 세션 처닝 60회

| 항목 | 값 |
|---|---|
| 세션 수 | 7 (콜드 스타트 6 + 처닝 1) |
| `camera_start_ready` | **32** |
| `camera_session_start_watchdog_fired` | **0** |
| `camera_native_preview_readiness_timeout` | **0** |
| `capture_session_runtime_error` | **0** |
| `camera_error_presented` | **0** |
| `session_churn_stress_finished` | 1 (60회 완주) |
| 새 크래시 리포트 | **없음** (`systemCrashLogs`에 17:29 건만 남아 있음) |

처닝은 `-ShotGuideUITestSessionChurn -ShotGuideUITestSessionChurnIterations 60`으로
실제 공개 API(`setMode`, `flipCamera`)만 호출한다. 19초에 60회를 완주했고, 그 안에
`camera_start_ready` 26회와 세션 재생성 8회가 들어 있다.

### 5-2. 네이티브 프리뷰 바인드 경로 (아이폰 11 Pro, 빌드 107)

18 Pro Max는 새로 설치한 상태에서 photo·portrait이 `processedFrames` 경로로 가서
네이티브 레이어를 쓰지 않는다(§6-1). 그래서 이 경로는 11 Pro에서 확인했다.

| 세션 | route | `layer_bound` | readbacks |
|---|---|---|---|
| photo | nativePreview | 1 | 3 (`previewing` ×3) |
| portrait | processedFrames | 0 | 0 |
| photo | nativePreview | 1 | 3 (`previewing` ×3) |

`single_preview_layer_bound`의 필드가 정확히 채워졌다 —
`rebind_reason=session_changed`, `session_bound=true`, `session_running=true`,
`session_interrupted=false`. 즉 off-main으로 옮긴 `recordBinding`이 값을 잃지 않는다.

### 5-3. 수정 전 빌드와의 비교 (같은 시나리오, 18 Pro Max)

수정 전 아카이브에서도 같은 6회 콜드 스타트를 돌려 `layer_bound` 6회 /
readbacks 17회(전부 `previewing`), 워치독 0회를 확인했다. 처닝 60회도
`camera_start_ready` 23회·세션 재생성 8회·워치독 0회였다. 두 빌드 모두 정상 경로에서
같은 결과이므로, 수정이 프리뷰 동작을 바꾸지 않았다고 말할 수 있다.

## 6. 검증하지 못한 것 / 남은 위험

1. **원래 재현 시퀀스를 그대로 재생하지 못했다.** 빌드 106 프리즈는 "25분 백그라운드 →
   복귀 → 11초 안에 세션 3회 교체 → 인물 전환"이었다. 이 시퀀스는 UI 제스처가 필요한데
   두 기기 모두 **Wi-Fi 전용**이라 `ShotGuideUITests`가 `Timed out while enabling
   automation mode`로 죽는다(§기기 규칙: UI 자동화는 USB 필수). 런치 인자로 모드를
   바꾸는 것까지만 했다.
2. **경쟁은 확률적이다.** 통과한 런은 경쟁의 부재를 증명하지 않는다. 다만 이번 수정은
   타이밍을 좁힌 것이 아니라 **기제를 제거**했다 — 프리뷰 경로에 메인 스레드가 세션 락을
   기다리는 자리가 없다(`CameraNativePreview.swift`에 `session.inputs`/`isRunning` 읽기
   0건). 그 사실이 통과 로그보다 강한 근거다.
3. **남은 메인 스레드 세션 읽기** — 빈도가 낮거나 실패 경로라 이번에 손대지 않았다.
   - `CameraCaptureController.startupTask` 재시도 로그(7445) — 시작 실패 시에만
   - `startFailureReason()`(7656) — 실패 배너 문구 결정
   - `cameraUIOnlyReadbackValue`(440) — `-ShotGuideUITestCameraUIOnly` 리더백 전용
   - 12190~12226 진단 행
4. **`MultiCamCaptureService`의 `session.startRunning()` 직접 호출**은 그대로다.
   FSTALL1026A와 같은 계열의 위험이므로 후속 작업으로 남긴다.
5. **빌드 번호.** 검증한 아카이브는 107로 표기되지만, TestFlight의 107은 FSTALL1026A까지만
   담긴 다른 코드다. 이 수정을 배포하려면 **108**로 올려야 한다.

## 7. 이 런에서 새로 알게 된 것

- **새로 설치한 앱은 photo·portrait을 `processedFrames`로 보낸다.** 소프트웨어 조리개
  (`activeSoftwareApertureFNumber != nil`)나 LUT가 켜져 있으면 `SingleCameraPreviewRoutePolicy`
  가 처리 프레임 경로를 고르고, 그러면 네이티브 레이어를 쓰지 않는다. 기존 설치본은 저장된
  설정 때문에 `nativePreview`였다. **프리뷰 경로를 검증할 때는 어느 route인지 먼저 확인해야
  한다** — route가 다르면 같은 빌드도 다른 코드를 탄다.
- route가 `nativePreview` ↔ `processedFrames`로 오가면 진행 중인 바인드가 `superseded`로
  끝나 `single_preview_layer_bound`가 남지 않는다. 이 이벤트가 0이라고 해서 바인드가
  실패한 것은 아니다 — `single_preview_binding_round_trip`의 `outcome`을 함께 봐야 한다.
