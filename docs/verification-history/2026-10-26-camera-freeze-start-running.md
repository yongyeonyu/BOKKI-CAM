# 카메라 프리즈 진단 — `startRunning()` 미반환 (2026-10-26, 빌드 106)

사용자 보고: **"멈췄는데 왜 멈췄지"**. iCloud로 올라온 진단 로그
`ShotGuideLogs-20261026-172934.jsonl`(29MB, 세션 87개 누적)에서 빌드 106 세션
`E2EFECC1-BC65-4A93-97E3-CBCF0BBD20DD`(08:01:46Z–08:28:54Z, 이벤트 678개)를 분석했다.

**결론: 인물 모드로 전환하는 warm reconfiguration의 `AVCaptureSession.startRunning()`이
반환되지 않아 멈췄다.** 앱은 그 호출을 타임아웃 없이 락 안에서 동기 호출하므로 스스로 빠져나올 수 없다.

---

## 1. 로그가 끊긴 지점

마지막 이벤트는 seq 678 `camera_preview_buffer_policy` @08:28:54. 같은 세션에서 **성공한**
인물 모드 전환(gen=6)과 이벤트 단위로 비교하면 정확히 어디서 끊겼는지 보인다.

| 순서 | 성공한 gen=6 (08:03:11) | 멈춘 gen=15 (08:28:54) |
|---|---|---|
| 1 | `camera_warm_reconfiguration_started` | `camera_warm_reconfiguration_started` |
| 2 | `mode_gesture_commit` / `camera_ui_mode_changed` | 동일 |
| 3 | `preview_frame_delivery_policy` / `video_frame_sink_rebind` | 동일 |
| 4 | `live_qr_metadata_configured` / `single_session_deferred_start_policy` | 동일 |
| 5 | `photo_format_aperture_selection` / `portrait_face_priority_applied` | 동일 |
| 6 | `camera_frame_rate_policy_applied` / `camera_macro_focus_applied`(TrueDepth) | 동일 |
| 7 | `camera_color_space_applied` / `camera_device_configuration_readback` | 동일 |
| 8 | `sensor_orientation_registered`(front) / `preview_depth_output_configured` | 동일 |
| 9 | `single_preview_stabilization_applied` / `camera_preview_buffer_policy` | 동일 |
| 10 | `camera_ui_mode_transition_indicator_shown` | **없음** |
| 11 | `single_graph_phase_timing` → `single_reconfigure_phase_timing`(total_ms=610.9) | **없음** |
| 12 | `camera_start_ready` → `camera_warm_reconfiguration_ready` | **없음** |

즉 **구성(configuration)은 끝까지 갔고, 그 다음 단계인 세션 시작에서 멈췄다.**

## 2. 코드상 그 지점

`CameraCaptureService.reconfigure(settings:)` (ShotGuide/CameraCaptureService.swift):

```swift
try configureSession(for: settings, horizonSupportResolution: horizonSupportResolution)  // 933
markPhase("configure_session")                                                          // 937
try await checkpoint()                                                                  // 938
if !session.isRunning { sessionRuntime.startRunning() }                                 // 939  ← 여기서 멈춤
markPhase("start_running")                                                              // 940
try await waitForRunningSession(phase: "reconfigure", ...)                              // 942
```

`SingleCameraSessionRuntime.startRunning()`은

```swift
public func startRunning() {
    lifecycleLock.withLock { _ in
        let active = session
        if !active.isRunning { active.startRunning() }   // 반환되지 않음
    }
}
```

**문제의 핵심 두 가지**:

1. `AVCaptureSession.startRunning()`은 동기·무기한 호출이다. AVFoundation이 wedge되면 그대로 멈춘다.
2. 그 호출이 `lifecycleLock`을 **잡은 채** 실행된다. 그래서 다른 스레드의 watchdog이 세션을
   교체(`recreateSessionPreservingFamily`)하려 해도 같은 락에서 대기한다 — **구조적으로 탈출 불가**.
   `waitForRunningSession`(폴링 데드라인)은 939행 **다음**이라 도달조차 못 한다.

그 결과 캡처 서비스 액터가 락을 쥔 채 멈추고, 이후 모든 카메라 조작이 큐에 갇힌다. 화면은
전환 인디케이터가 뜬 채(busy) 굳는다. 사용자는 08:29:23에 앱을 재실행했다(새 세션 3964DE78,
88 이벤트, 마지막이 `diagnostics_export_requested`).

## 3. 그 상태로 몰고 간 선행 사건

| 시각(Z) | 사건 |
|---|---|
| 08:03:42 | `capture_session_interrupted`(reason=1) → 즉시 종료 |
| 08:03:42–08:28:43 | **1501초(25분) 공백** — 백그라운드/잠금. 정상 |
| 08:28:43 | 복귀. `single_session_start_begin mode=photo` → 08:28:44 running |
| 08:28:45 | warm reconfiguration **gen=12 mode=creator** → 08:28:46 ready |
| 08:28:50 | **`capture_session_runtime_error` -11800 / 내부 OSStatus -10868** (single 세션) |
| 08:28:50 | `camera_error_presented` mode=creator **position=front** → 에러 UI 표시 |
| 08:28:50 | 재시도: `single_session_start_begin mode=photo`(session_running=false) → 08:28:51 완료 |
| 08:28:54 | 사용자가 인물 모드로 드래그 → gen=15 → **939행에서 정지** |

읽는 법: 25분 백그라운드에서 돌아온 뒤 **11초 안에 세션을 세 번 갈아엎었고**(start → creator →
start), 그 중간에 AVFoundation이 `-11800`(내부 `-10868`)으로 깨졌다. 에러 직후의 재시작은
성공했지만 미디어 서비스 상태가 이미 어긋난 상태에서 곧바로 전면 TrueDepth로 재구성하자
`startRunning()`이 돌아오지 않았다.

`-11800`은 `AVErrorUnknown`이고, 그 안의 `-10868`은 AVFoundation 내부(Fig) 상태 오류다. 즉
앱이 잘못된 파라미터를 넘긴 것이 아니라, **카메라 스택이 복귀 직후의 연속 재구성을 견디지 못한**
경우다. 다만 앱이 그 상태에서 복구 수단을 갖고 있지 않은 것이 진짜 결함이다.

## 4. 고치는 방향 (미구현 — 승인 대기)

| 안 | 내용 | 위험 |
|---|---|---|
| A. 시작 watchdog + 세션 교체 | `startRunning()`을 전용 큐로 옮기고 락을 놓은 뒤, N초(예: 3–5초) 안에 반환·`isRunning`이 안 되면 `recreateSessionPreservingFamily()`로 세션을 버리고 새로 구성 | 세션 교체 경로가 이미 존재(백그라운드 복귀용)하므로 재사용 가능. 락 사용 방식 변경이라 기기 검증 필수 |
| B. 런타임 에러 후 강제 재생성 | `-11800`/`-10868` 수신 시 다음 구성 전에 세션을 **반드시** 교체하고, 연속 재구성에 짧은 백오프를 둔다 | 좁고 안전. 다만 이미 wedge된 `startRunning`은 못 살림(A와 병행 필요) |
| C. 복귀 직후 재구성 합치기 | 백그라운드 복귀 후 일정 시간(예: 1초) 모드 전환을 합쳐 세션 재시작 횟수를 줄임 | 트리거 빈도만 낮춤. 근본 탈출구는 아님 |

권장: **A + B**. A가 탈출구, B가 재발 방지다.

## 5. 이 로그에서 함께 확인된 것 (UIMIN1017A 관련 정정)

`photo_resolution_inventory` 진단이 정상 동작했다. **18 Pro Max(iPhone19,7) 후면**이 실제로
광고하는 사진 래스터는 17개이고, 필터가 지운 것은 2개다.

```
advertised(17): 192x144 352x288 480x360 640x480 1024x768 1280x720 1440x1080 1920x1080
                2112x1188 1920x1440 2016x1512 3840x2160 4224x2376 3696x3024
                4032x3024 5712x4284 8064x6048
dropped(2):     352x288 (11:9), 3696x3024 (11:9)
```

- 즉 18 Pro Max는 16:9 래스터(1920x1080 · 2112x1188 · 3840x2160 · 4224x2376)도 광고한다.
  **앞서 "12/24/48MP 세 개뿐이고 16:9는 크롭으로만 나온다"고 답한 것은 틀렸다 — 이 표로 정정한다.**
- 사용자가 말한 "두자리 비율"의 실체는 **11:9(3696×3024, 352×288)**였다. 이 둘만 목록에서 빠진다.
- 전면 카메라는 별도 목록이다(08:29:23 인벤토리: 4032x2268 · 2016x1136 포함, 48MP 없음).
