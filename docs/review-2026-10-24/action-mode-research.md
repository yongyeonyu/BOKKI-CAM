# 액션모드급 손떨림 보정 조사 — Apple 기본 방식·논문·오픈소스·상용

- 요청 ID: `ACTMODE1024` / 관련 코드: `EISDEF1024`
- 작성일: 2026-10-24
- 대상 앱: BOKKI CAM (iOS, AVFoundation 캡처, 멀티캠 지원, Horizon Lock 자체 렌더러 보유)
- 신뢰도 라벨: **MEASURED**(이 저장소에서 실측) / **CODE**(저장소 코드 확인) / **DOC**(공식 문서 원문 확인) / **ESTIMATE**(추정) / **UNVERIFIED**(원문 미확보)

---

## 0. 결론 요약

1. 이 앱이 쓸 수 있는 "가장 강한 하드웨어 손떨림 보정"은 Apple이 공개한 `AVCaptureVideoStabilizationMode.cinematicExtendedEnhanced`(iOS 18+)다. **DOC** 다만 Apple은 이 케이스를 "enhanced extended cinematic stabilization algorithm"으로만 설명하며, 카메라 앱의 "Action 모드"가 이 케이스라는 공식 문장은 확인하지 못했다. **UNVERIFIED** (매핑은 추정)
2. 하드웨어 EIS는 **요청값이 곧 적용값이 아니다.** `preferredVideoStabilizationMode` 기본값은 `.off`이고, 모드를 지원하지 않으면 `activeVideoStabilizationMode`가 `.off`로 남는다. **DOC** → "기본 ON"은 요청이 아니라 **적용 확인(readback)** 으로 정의해야 한다.
3. 자체 자이로 보정(Horizon Lock 렌더러)과 하드웨어 EIS는 **동시에 켜면 롤 보정이 이중으로 걸린다.** Horizon 구간은 HW EIS를 끄고 자이로 translation만 쓰는 것이 현재 구조와 일치한다. **CODE + ESTIMATE**(기기 미검증)
4. 소프트웨어 후처리 계열(Gyroflow·OpenCV)은 품질이 가장 좋지만 **실시간 캡처 앱에는 부적합**하다(후처리·GPU 부하·발열). **DOC**(Gyroflow는 후처리 도구, 실시간은 미리보기만)
5. 따라서 이번 릴리스의 실행 가능한 최대치는 `EISDEF1024` Stage A~D, 즉 **①명시적 ON ②최대 모드 사다리(5→3→1) ③Horizon 구간 자이로 translation ④On/Off 토글**이다.

---

## 1. Apple 기본 방식 (공식 문서 확인분)

### 1.1 모드 목록과 의미 — **DOC**
출처: <https://developer.apple.com/documentation/avfoundation/avcapturevideostabilizationmode> (2026-10-24 접근)

| 케이스 | raw | Apple 설명 | 비고 |
|---|---|---|---|
| `.off` | 0 | 안정화하지 않음 | 연결 기본값 |
| `.standard` | 1 | 표준 알고리즘 | 최저 비용 |
| `.cinematic` | 2 | 시네마틱 알고리즘 | |
| `.cinematicExtended` | 3 | 확장 시네마틱 | |
| `.previewOptimized` | 4 | 프리뷰 최적화 | iOS 17+ |
| `.cinematicExtendedEnhanced` | 5 | 강화된 확장 시네마틱 | iOS 18+ |
| `.auto` | -1 | 시스템이 기기·포맷에 맞게 선택 | |
| `.lowLatency` | 6 | 지연 증가 없음, **화각(FOV) 감소** | iOS 26+ |

### 1.2 요청과 적용의 분리 — **DOC**
출처: <https://developer.apple.com/documentation/avfoundation/avcaptureconnection/preferredvideostabilizationmode>

- `preferredVideoStabilizationMode`는 **기본값이 `.off`**.
- 모드를 사용할 수 없으면 연결이 `activeVideoStabilizationMode`를 `.off`로 설정한다.
- 적용 여부는 `activeVideoStabilizationMode`를 KVO로 관찰해 판단하라고 명시.
- 안정화는 파이프라인 지연과 메모리를 추가로 소비하며, 기기에 따라 지원 소스 포맷이 제한된다.

> 시사점: 이 앱의 기존 `VideoStabilizationRuntime.swift:23-28`은 미지원 시 연결을 건드리지 않고 `nil`을 반환한다. Apple 문서와 일치하는 정직한 동작이지만, **사용자 입장에서는 "켜져 있다고 믿는데 꺼져 있는" 상태**가 된다. `EISDEF1024`가 `stabilization_resolved`/`stabilization_degraded`를 남기는 이유다.

### 1.3 Action 모드에 대한 확인 한계 — **UNVERIFIED**
Apple 지원 문서에서 "Action 모드"의 알고리즘·해상도·크롭을 직접 확인하려 했으나, 이번 조사에서 해당 문서 원문을 확보하지 못했다(검색 결과가 다른 문서로 유도됨). 따라서 **"`cinematicExtendedEnhanced` = Action 모드"라는 서술은 이 앱에서 쓰지 않는다.** `docs/shotguide-session-protocol.md:23`의 "Apple 카메라와 같은 성능이라고 선언하지 않는다" 규칙과도 일치한다.

---

## 2. 학술 문헌

### 2.1 확인된 문헌 — **DOC** (OpenCV 공식 문서의 참고문헌 목록으로 서지 확인)
출처: <https://docs.opencv.org/4.x/d5/d50/group__videostab.html> (2026-10-24 접근)

| 문헌 | 방법 | 캡처 앱 적용성 |
|---|---|---|
| Matsushita et al., *Full-Frame Video Stabilization with Motion Inpainting* | 모션 추정 + **프레임 인페인팅**으로 크롭 없이 안정화 | 인페인팅은 실시간 불가. **부적합** |
| Grundmann, Kwatra, Essa, *Auto-Directed Video Stabilization with Robust L1 Optimal Camera Paths* | 카메라 경로를 L1 최적화로 **미분 가능한 경로**(정지·등속·자유)로 근사 | 오프라인 2-pass. 크롭 예산·경로 평활화 아이디어만 참고 가능 |

### 2.2 이 앱에 실제로 쓸 수 있는 부분 — **ESTIMATE**
- L1 경로 최적화의 핵심은 "흔들림(고주파)은 죽이고 파닝(저주파)은 보존"이다. 이 앱의 `HorizonLockFrameProcessor` 자이로 경로는 이미 **causal(과거 샘플만 사용) 평활화 + 크롭 마진 내 보정** 구조이므로, 방향은 같고 최적화 수준만 낮다.
- 실시간 제약에서 L1 최적화는 lookahead가 필요해 **녹화 시작 지연**을 만든다. 이 앱의 성능 기준(`LGTIP1015A`, 아이폰 11 시작 지연 ≤ +150ms)과 충돌하므로 채택하지 않는다.

### 2.3 서지 미확인 — **UNVERIFIED**
mesh warp 계열(예: Bundled Camera Paths), MeshFlow, 자이로 기반 롤링셔터 보정, 딥러닝 안정화(DUT/StabNet 계열)은 이번 조사에서 **원문을 직접 열지 않았다.** 인용하지 않는다. 필요 시 다음 조사에서 원문 URL과 함께 추가한다.

---

## 3. 오픈소스

### 3.1 Gyroflow — **DOC**
출처: <https://github.com/gyroflow/gyroflow> (2026-10-24 접근)

| 항목 | 내용 |
|---|---|
| 입력 | 자이로(주), 가속도(보조), 자력계 표시, 렌즈 프로파일 DB |
| 알고리즘 | 자이로 **쿼터니언 적분**, 다중 평활화, **롤링셔터 보정**, 광학흐름 기반 자이로-영상 **동기화**, 적응형 줌(동적 크롭) |
| 실행 | 본질적으로 **후처리**. 실시간은 파라미터 조정용 미리보기 |
| 라이선스 | **GPLv3 + App Store 예외 조항** (mdk-sdk는 별도 라이선스) |

**적용 판단**: 이 앱은 캡처와 동시에 저장하는 실시간 앱이라 Gyroflow 파이프라인을 그대로 넣을 수 없다. 다만 ①자이로-프레임 타임스탬프 정렬 ②롤링셔터 보정 ③동적 크롭 예산 산정 방식은 **개념 참고** 가치가 있다. GPL 코드 복사·링크는 하지 않는다.

### 3.2 OpenCV videostab — **DOC**
출처: <https://docs.opencv.org/4.x/d5/d50/group__videostab.html>

- 구성: 전역 모션 추정 → 경로 평활화(`OnePassStabilizer`/`TwoPassStabilizer`) → 경계 처리(인페인팅/디블러) → 흔들림 억제(wobble suppressor).
- 실시간 캡처용이 아니라 **파일 후처리용** API다.

**적용 판단**: 앱 내 "촬영 후 안정화" 부가 기능을 만든다면 후보가 되지만, 이번 요청(기본 ON)과는 무관하고 발열·시간 비용이 크다. 보류.

---

## 4. 상용 제품 — **UNVERIFIED**

GoPro HyperSmooth, DJI RockSteady, Insta360 FlowState, Samsung Super Steady는 **제조사 공개 자료 원문을 이번 조사에서 확보하지 못했다.** 따라서 수치·알고리즘을 인용하지 않는다.

일반적으로 알려진 구도만 **ESTIMATE**로 적으면 다음과 같다. (근거 없음, 가설)

| 계열 | 추정 구성 | 이 앱과의 차이 |
|---|---|---|
| 액션캠/짐벌형 | 강한 크롭 + 자이로 + 롤 보정 + 수평 고정 | 크롭 예산이 크고(10~20%+) 발열 여유가 큼 |
| 스마트폰 기본앱 | OIS + EIS + 장면 인식 | 센서·ISP·펌웨어 접근 권한이 앱보다 넓음 |

**중요**: 이 표는 인용 근거가 없으므로 문서·보고에서 "경쟁 제품 대비" 주장에 쓰지 않는다.

---

## 5. 이 앱 적용성 매트릭스

| 방식 | 실시간 | 추가 지연 | 크롭 | 발열 | A13(아이폰 11) | A18 Pro | 판정 |
|---|---|---|---|---|---|---|---|
| HW EIS `.standard`(1) | O | 낮음 | 중 | 낮음 | 지원 | 지원 | **채택(최후 안전판)** |
| HW EIS `.cinematicExtended`(3) | O | 중 | 중~높음 | 중 | 포맷별 상이 **ESTIMATE** | 지원 | **채택(2순위)** |
| HW EIS `.cinematicExtendedEnhanced`(5) | O | 중~높음 | 높음 | 높음 | 제한적 **ESTIMATE** | 상대적 여유 **ESTIMATE** | **채택(1순위, 실측 게이트)** |
| `.lowLatency`(6) | O | 없음 | **FOV 감소** | 낮음 | iOS 26 필요 | iOS 26 필요 | **프리뷰 전용 유지** |
| Horizon 자이로 translation | O | 낮음 | 기존 롤 마진 재사용 | 중(GPU) | 가능 | 가능 | **채택(Horizon 구간)** |
| 자이로 + 광학흐름 융합 (Gyroflow류) | △ | 중 | 중 | 높음 | 부담 **ESTIMATE** | 가능 | 보류 |
| L1 경로 최적화(2-pass) | X | 큼 | 큼 | - | - | - | **미채택** |
| 인페인팅 안정화 | X | 큼 | 없음 | - | - | - | **미채택** |

### 5.1 멀티캠 제약
- 두 스트림에 모드 5를 동시에 요구하면 하드웨어 비용이 급증한다. `MCOPT82901`(HW only 기본)과 `MultiCameraAutomaticStabilizationPolicy`(비용 초과 시 lowLatency→standard 강등)가 이미 이 문제를 다룬다.
- 따라서 **이번 구현에서 멀티캠은 기존 자동 해석을 유지**하고, 사다리는 단일 센서 Video 경로에 적용했다. 근거: 비용 초과 시 스트림 드롭 위험이 이득보다 크다.

### 5.2 Horizon 제약
- HW EIS는 롤까지 왜곡하므로 중력 기준 롤 렌더러와 이중 보정이 된다. **CODE + ESTIMATE**
- 따라서 Horizon 구간은 `preferred = .off` 유지 + 자이로 translation 재활성(`HZSEIS1024`)으로 설계했다.
- 기존 감사 문서도 이 근거를 "그럴듯하나 기기 미검증"으로 남겨두었다: `docs/review-2026-10-16/horizon-lock-audit.md:147-148`.

---

## 6. 단계별 제안 (구현 매핑)

| 단계 | 내용 | 상태 | 근거 |
|---|---|---|---|
| A | 명시적 ON, 무음 Off 금지, 사유 기록 | **구현 완료** | `VideoStabilizationPolicy.resolution` + `stabilization_resolved`/`stabilization_degraded` |
| B | On/Off 토글 1개 | **구현 완료** | `shotguide.camera.stabilization` |
| C | 최대 모드 사다리 5→3→1, 액션 `throw` 제거 | **구현 완료** | `CameraCaptureService.settleVideoStabilization` |
| D | Horizon 자이로 translation | **구현 완료(기본 ON)** | `HZSEIS1024` |
| E | 자이로+광학흐름 융합, 롤링셔터 보정 | **제안(장기)** | Gyroflow 개념 참고, 실시간 비용 재검토 필요 |
| F | 촬영 후 오프라인 안정화 옵션 | **제안(보류)** | OpenCV videostab, 발열·시간 비용 |

### 6.1 기기 검증이 필요한 항목 (미완)
1. 모드 5가 아이폰 11 Pro의 4K30/4K60 HDR/4K120에서 실제로 지원되는지 — **1080p30은 MEASURED(11 Pro 미지원, 18 Pro Max 적용, §9.1). 4K 계열은 여전히 ESTIMATE.**
2. 사다리 강등이 시작 지연을 얼마나 늘리는지 (`LGTIP1015A` ≤ +150ms)
3. Horizon translation의 수평 유지(±0.3°), 크롭 모서리 검은 영역, 지터 RMS
4. 멀티캠에서 `hardwareCost` 초과 여부

---

## 7. 이번 조사에서 확보하지 못한 것 (다음 조사 목록)

| 항목 | 이유 | 다음 조치 |
|---|---|---|
| Apple "Action 모드" 지원 문서 원문 | 검색 결과가 다른 문서로 유도 | support.apple.com에서 직접 재검색 |
| `cinematicExtendedEnhanced` 케이스 상세 페이지 본문 | 페이지가 스크립트 기반으로 렌더링되어 본문 미수신 | 브라우저 렌더링으로 재확인 |
| GoPro/DJI/Insta360/Samsung 공개 자료 | 원문 미확보 | 제조사 기술 페이지 직접 확인 |
| mesh warp·딥러닝 안정화 논문 | 원문 미열람 | CVPR/ICCV Open Access에서 확인 |

> 이 문서는 위 항목을 **인용하지 않는다.** 추가 조사 시 §2.3·§4를 갱신하고 라벨을 `UNVERIFIED → DOC`로 올린다.

---

## 8. 적용 결과 (ACTMODE1024 구현, 2026-10-24)

대표님 승인 4건을 그대로 반영했습니다. **한 개 버튼의 3상태 순환**(Off→On→Action→Off), **Action = 모드 5 요청·미지원 시 3으로 강등·강등 사실 표시**, **동시 적용 4종 전부**(Horizon 충돌 고지·크롭 표시·발열 가드·죽은 코드 정리), **세기 분리**(On = 3→1, Action = 5→3→1).

| 항목 | 구현 | 위치 |
|---|---|---|
| 3상태 의도 | `VideoStabilizationIntent { off, on, action }` + `next` + `persistedChoice` | `ShotGuideCameraKit/Sources/VideoModes/VideoStabilizationPolicy.swift` |
| 사다리 분리 | `hardwareStabilizationLadder = [3, 1]`, `actionStabilizationLadder = [5, 3, 1]` | 동일 |
| Action 실상태 | `VideoActionStabilizationState { active, reduced, blocked, unavailable }` | 동일 |
| 컨트롤 | 1버튼 3상태, 아이콘 `figure.walk`/`figure.walk.motion`/`figure.run`, 색 노랑/주황/흐림 | `ShotGuide/CameraControlsView.swift` |
| 칩 표기 | `· ACT`(적용) / `· ACT↓`(강등·차단) | 동일 |
| 크롭 고지 | "Action stabilization · Cropped field of view" | `ShotGuide/ShotGuideCameraView.swift` |
| Horizon 충돌 | HW EIS off 유지 + `blocked(.horizonRollConflict)` 표시, 자이로 translation은 계속 | `VideoStabilizationPolicy.resolution` + `HZSEIS1024` |
| 발열 가드 | `VideoStabilizationThermalGuard`(hot 3연속 → 강등, nominal 10초 연속 → 복귀), 옵저버 1개, 녹화 중 band 변경 보류 | `Sources/VideoModes/VideoStabilizationThermalGuard.swift`, `CameraCaptureController`, `CameraCaptureService.setStabilizationThermalBand` |
| 죽은 코드 | `collectOptions`의 `#unavailable(iOS 18.0)` 조기 반환·`isAction` 720p/240fps 완화 삭제, `applyResolved`(호출부 0) 삭제 | `VideoCombinationFormatPolicy.swift`, `VideoStabilizationRuntime.swift` |

**설계상 지킨 선 (중요)**
- `preference(for: .action)`은 **일부러 `.automatic`** 입니다. 여기서 모드 5를 돌려주면 포맷 선택이 "모드 5를 지원하는 포맷"으로 좁혀져 사용자가 고른 4K가 조용히 사라집니다(`CRITFL1005`). Action의 실제 요청은 런타임 사다리이고, 강등은 해상도·fps·HDR이 아니라 안정화 단계에서만 일어납니다.
- Action + Horizon에서 모드 5를 억지로 켜지 않습니다. HW EIS가 롤까지 비틀면 중력 기반 Horizon 렌더러와 이중 보정이 되므로, 충돌을 **표시**하고 자이로 이동 보정으로 대체합니다.
- 크롭 배율 수치는 인쇄하지 않습니다. AVFoundation이 크롭 계수를 노출하지 않아 Apple Action mode와의 수치 동등성을 주장할 근거가 없습니다.

**검증(2026-10-24, 실측)**
- 패키지 테스트 **166 PASS / 0 FAIL**. 신규 `VideoStabilizationResolutionTests` **22건**, `VideoStabilizationThermalGuardTests` **3건** 포함.
- 앱 Debug `** BUILD SUCCEEDED **`, `** TEST BUILD SUCCEEDED **`(단위·UI 테스트 타깃 컴파일, 오류 0). 별도 DerivedData `/private/tmp/ACTMODE1024-derived` 사용 — 표준 경로는 다른 세션 빌드가 점유.

**미검증(실기기 대기)** — §6.1의 1~4 전부 아직입니다. 추가로 확인할 것:
1. 아이폰 11 Pro / 아이폰 18 Pro Max에서 `stabilization_resolved`의 `resolved`/`reason`이 기대대로 나오는지(모드 5 지원 여부 포함).
2. `· ACT↓`가 뜨는 조건이 실제 강등과 일치하는지(요청≠적용 구분).
3. Horizon + Action에서 화면이 흔들리지 않고 롤이 유지되는지(육안 + 지터 RMS).
4. 발열 가드가 3연속 hot에서만 강등하고 녹화 중에는 band를 바꾸지 않는지.
5. `LGTIP1015A` 시작 지연 ≤ +150ms, 드롭 0.

---

## 9. 실기기 검증 결과 (ACTMODE1024-V, 2026-10-24, 정지 상태)

계측 결손(경로 필드 마스킹, 데이터 경로 미기록, 발열 보류 무로그, 발열 가드 발동 불가)을 먼저 고친 뒤 정지 상태에서 측정했습니다. **손떨림 비교·지터 RMS·시작 지연은 이번 범위 밖**입니다.

### 9.1 확정된 사실 — **MEASURED**

| 항목 | 아이폰 11 Pro (iPhone12,3) | 아이폰 18 Pro Max (iPhone19,7) |
|---|---|---|
| 모드 5 (`cinematicExtendedEnhanced`) @1080p30 | **미지원** → `resolved=cinematicExtended(3)`, `reason=formatUnsupported`, `degraded=true` | **적용** → `resolved=cinematicExtendedEnhanced`, `reason=none`, `settled{preferred=5, active=5}` |
| `intent=on` @1080p30 | 3, `reason=none`, `preferred==active` | 3, `reason=none`, `preferred==active` |
| 4032×3024/30 (Video 기본 포맷) | `resolved=off`, `reason=connectionUnsupported`, `terminal_off=true` | 동일 |
| 3상태 순환 UI | PASS (On→Action→Off→On 실제 탭 3회, 23.05초) | PASS (15.88초) |

**§6.1-1의 `ESTIMATE`가 `MEASURED`로 확정되었습니다.** 모드 5는 A18 Pro(18 Pro Max)의 1080p/30에서 실제로 적용되고, A13(11 Pro)에서는 같은 포맷에서 지원되지 않아 사다리가 3으로 강등되며 그 사실이 로그와 UI에 남습니다.

부수 확인: `stabilization_resolved`가 `output=movieOutput`과 `output=videoDataOutput` 양쪽으로 기록되어, 이전에 `[redacted]`로 사라지던 경로 구분이 복구되었습니다(11 Pro 로그 44행).

### 9.2 새로 드러난 제약

- **두 기기 모두 4032×3024/30에서 영상 안정화 자체가 불가**합니다(`connection.isVideoStabilizationSupported == false`). 이 포맷이 Video 모드 기본값이므로, 기본 상태에서 "On"은 `terminal_off`로 남습니다. `CRITFL1005`에 따라 해상도를 낮춰 회피하지 않았습니다 — 기본 포맷을 바꾸려면 별도 승인이 필요합니다.
- 상단 컨트롤 행에서 `isHittable`이 **모든 버튼에 false**입니다. 전체화면 `shotguide.camera.overlayGrid.preview`가 `shotguide.camera.controls`보다 접근성 트리에서 위에 있어 AX 중심 히트테스트가 실패하고, 실제 탭은 정상 동작합니다. 자동화 계약은 `isHittable` 대신 존재·활성·순서로 검증해야 합니다.

### 9.3 남은 미검증

| 항목 | 사유 | 다음 조치 |
|---|---|---|
| 발열 가드 강등/복귀·녹화 중 보류 | `stabilization_thermal_band*` 이벤트 0건. `.serious` 도달에 10~20분 연속 촬영이 필요하고 그런 장기 실행 테스트가 없음 | 장기 정지 촬영 테스트 신설 후 4K60 Action으로 측정 |
| Horizon + Action 충돌 표시 | Horizon Lock이 탭 후에도 `off` 유지(2회 시도: 4:3/HDR on, 1080p/HDR off). 같은 행의 stabilization 탭은 동작하므로 Horizon 컨트롤 접근성 프레임(23.7×11.7 vs 이웃 ~24×21) 의심 | Horizon 컨트롤 히트 영역 조사 |
| 손떨림 화질 비교, 지터 RMS, 롤 유지 | 손으로 흔들어야 성립 | matched 60초 암 |
| `LGTIP1015A` 시작 지연 ≤ +150ms | 조건 통제 필요 | 전후 비교 런 |

증거: `/private/tmp/SG2801-devlogs/ACTMODE1024/` — `camera-11b.jsonl`, `camera-18.jsonl`, `ui-cycle.log`, `ui-rest2.log`, `ui-horizon2.log`, `ui-18.log`.

