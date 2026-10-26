# TFIX1026A — 사진 모드 LUT 우회 해상도 수정 (2026-10-26)

사용자 보고: **"사진모드에서 LUT를 거치지 않고 바로 출력되는 해상도 있음. 확인해서 모든
해상도 경로 수정."** 원인을 좁힌 결과 **24MP 한 경로**가 애플의 자동 지연 사진 전달(deferred
photo delivery)에 들어가고 있었고, 그 경로에서만 앱이 굽는 작업이 통째로 버려지고 있었다.
LUT 하나만의 문제가 아니라 **같은 창에 들어가는 모든 후처리**(크롭·수평·인물 조명)가 같이
무효화되는 구조라, 해상도가 아니라 **"굽는 캡처" 전체**를 기준으로 고쳤다.

---

## 1. 왜 특정 해상도만 LUT를 건너뛰었나

`configurePhotoQualityPipeline`이 `isAutoDeferredPhotoDeliveryEnabled`를 켜는 조건은
`StillPhotoOutputQualityPlan.resolve`에 있고, 픽셀 창이 있다.

| 요청 해상도 | 픽셀 | 지연 전달 | 결과 |
|---|---|---|---|
| 12MP (4032×3024) | 12,192,768 | **꺼짐** (< 20,000,000) | 정상 |
| **24MP (5712×4284)** | **24,470,208** | **켜짐** (20M ≤ x < 40M) | **LUT·크롭·수평·인물 조명 전부 무효** |
| 48MP (8064×6048) | 48,771,072 | 꺼짐 (≥ 40M) | 정상 |

창 안에서는 앱이 `AVCaptureDeferredPhotoProxy`를 받는다. 프록시는 **최종 이미지가 아니라
자리 표시자**이고, Photos가 나중에 시스템 렌더로 갈아끼운다. 그래서:

- `capturePhoto`는 프록시 바이트에 LUT를 입혀 발행하지만, Photos가 갈아끼우면 **원본(무보정)이
  남는다** — 사용자가 본 증상.
- `transformedPhotoResult`(종횡비 크롭), `horizonLevelledPhotoResult`(수평 잠금),
  `portraitLightingProcessedResult`(인물 조명)는 모두 `resourceType != "photoProxy"`로
  **가드에 걸려 조용히 건너뛴다**. 24MP에서 16:9를 고르면 크롭되지 않은 4:3이 저장되던 이유다.

## 2. 고친 방식 — "굽는 캡처"는 지연 전달을 쓰지 않는다

판단을 한 곳에 모으고(`StillPhotoBakedEffectPolicy`), 그 답을 세션 트랜잭션 **전에** 서비스에
넘긴다. 스위치는 세션 스코프라 캡처 도중에는 못 바꾸므로, 값이 달라지면 재구성이 필요하다.

| 파일 | 변경 |
|---|---|
| `ShotGuideCameraKit/Sources/StillModes/StillPhotoBakedEffectPolicy.swift` (신규) | LUT·지역 LUT·소프트웨어 조리개·인물 조명·사진 종횡비 크롭·인물 크롭·수평 잠금 중 하나라도 있으면 `true`. RAW는 항상 `false` |
| `StillPhotoOutputQualityPlan.swift` | `requiresBakedEffects` 팩트 추가, 지연 전달 조건에 `&& !requiresBakedEffects` |
| `CameraCaptureService.swift` | `capturePhoto` / `capturePhotoWhileRecording` / `captureBurst` / `startRecording`이 `bakesEffects` 파라미터를 받는다(액터 상태를 밖에서 못 건드리므로). `configureSession`이 커밋 직후 `configuredBakesPhotoEffects`를 래치. `needsConfiguration`과 `canReuseSession`에 그 비교를 넣어 스위치가 바뀌면 반드시 재구성 |
| `CameraCaptureController.swift` | `photoBakesEffects(...)` 헬퍼 하나로 셔터·녹화 중 사진·녹화 시작 세 경로가 같은 답을 쓴다. 버스트는 LUT을 굽지 않으므로 `false` 고정 |

**방어선 하나 더**: 그래도 프록시가 오면(예: 녹화 도중 LUT을 바꿔 세션을 재구성할 수 없는 경우)
`photo_deferred_proxy_despite_baked_effects` / `photo_proxy_during_recording_with_baked_effects`
진단을 남긴다. 조용히 무보정 사진을 내보내지 않기 위해서다.

## 3. 감사한 경로 (모든 사진 경로)

| 경로 | 지연 전달 여부 | 처리 |
|---|---|---|
| `capturePhoto` (12/24/48MP, 사진·인물·파노·공간 사진) | 창 안에서 켜짐 | `bakesEffects` 전달, 재구성 트리거 |
| `capturePhotoDuringRecording` | 테이크 세션이 결정 | `startRecording`에서 미리 결정, 중간 변경은 진단만 |
| `captureBurst` (+ RAW 버스트 병합) | 버스트는 LUT을 굽지 않음 | `false` 고정 |
| `captureMultiPhoto` (멀티캠) | `MultiCamCaptureService`는 이 스위치를 켜지 않음(기본 `false`) | 변경 없음 |
| 잠금 화면/액션 인텐트 | `capturePhoto`로 수렴 | 동일 |

## 4. 검증한 것

- 호스트 단위 테스트 **18개 통과** (`StillPhotoBakedEffectPolicyTests` 10 + `StillPhotoOutputQualityPlanTests` 8):
  - 24MP에서 `requiresBakedEffects`면 지연 전달이 꺼지고, 아니면 켜진다.
  - 12MP·48MP는 창 밖이라 어떤 경우에도 꺼진다.
  - RAW는 어떤 효과가 켜져 있어도 굽지 않는다.
  - 인물 비율 판정: 4032×3024 / 5712×4284 / 8064×6048은 크롭 없음, 1:1·16:9는 크롭.
- `xcodebuild ... -destination 'generic/platform=iOS'` → **BUILD SUCCEEDED**.

## 5. 검증하지 못한 것 (기기 실행 없음)

- **실기기 재현·확인 없음.** 18 Pro Max와 11 Pro 모두 이 세션에서 잠겨 있어(사용자 재실) 실행할
  수 없었다. 따라서 이 수정은 **소스·SDK 의미·단위 테스트로만** 뒷받침된다. 기기에서 확인해야
  할 것은 세 가지다:
  1. 18 Pro Max · 사진 모드 · 24MP · LUT 켬 → 저장된 사진에 LUT이 남는가.
  2. 같은 조건에서 `camera-latest.jsonl`의 `auto_deferred_delivery`가 `false`인가
     (`CameraCaptureService`의 상태 기록).
  3. 24MP · 16:9 → 저장 해상도가 크롭된 값인가(크롭 가드가 더 이상 걸리지 않는가).
- 24MP 셔터 지연이 얼마나 늘어나는지 측정하지 않았다. 지연 전달을 끄면 파이프라인이 한 번 더
  도는 대신, `maxPhotoQualityPrioritization = .quality`는 그대로 유지된다.
