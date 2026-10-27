# NIGHTAUTO1027 — 야간 장면 자동 화질 개선

요청(2026-10-27):
- 야간으로 판단되면 화질 개선을 자동 적용한다.
- 대표님 결정:
  - **센서 설정 + 어두운 부분 살짝 끌어올리기**
  - **애플 기본 기능 최대 활용**
  - **노출값 + 여유 구간으로 판단**
  - **표시 없이 완전 자동**
  - **선택한 FPS 유지**

## 1. 무엇을 하나

단일 카메라 세션(사진·영상·미리보기)에서 0.5초마다 카메라의 자동 노출 결과를 읽어 장면 밝기를 추정한다. 야간이면 아래를 적용하고, 밝아지면 원래대로 되돌린다.

| 항목 | 야간 적용 | 근거 / 제약 |
|---|---|---|
| 노출 보정 | 사용자 보정값 **+0.3 EV** | "어두운 부분 살짝 끌어올리기". 장치 범위로 clamp |
| 자동 노출 시간 한도 (`activeMaxExposureDuration`) | 프레임 간격(1/fps)까지 **늘리기만** 한다 | FPS 유지(CRITFL1005). 기존 값이 이미 프레임 간격 이상이면 그대로 둔다 |
| 사진 화질 우선순위 | `balanced` → `quality`(애플 다중 프레임 융합) | `speed`(연사·퀵테이크)는 유지. 출력이 지원할 때만 |
| 저조도 부스트 | 이미 항상 자동(NGHTHZ2801) | 변경 없음 |
| iOS 27 영상 저조도 노이즈 감소 | 무비 파일 출력에서 기본값으로 자동 | 앱이 끄지 않는다는 것을 확인했다. 변경 없음 |

LUT나 프레임 단위 처리는 쓰지 않는다. 그래서 미리보기는 계속 네이티브 레이어이고, 아이폰11에서도 프레임당 추가 비용이 없다.

## 2. 야간 판단 — 알고리즘과 근거

- **장면 EV100**: `log2(N²/t) − log2(ISO/100) + 적용 중인 노출 보정`. 이는 APEX 관계식이다.
  - 우리가 준 +0.3 EV 때문에 카메라가 더 노출해도, 보정값을 다시 더하므로 장면이 더 어둡게 읽히지 않는다. 피드백 루프를 막기 위한 장치다.
- **조도 환산**: `lux ≈ 2.5 × 2^EV100`(ISO 2720 입사광 보정 상수 C = 250). 출처: [colour-hdri](https://colour-hdri.readthedocs.io/en/v0.1.8/generated/colour_hdri.illuminance_to_exposure_value.html), [analog.cafe](https://www.analog.cafe/app/exposure-values-stops-lux-seconds-calculators-definitions)
- **히스테리시스**:
  - 진입은 EV100 ≤ 2(약 10 lux), 해제는 EV100 ≥ 3(약 20 lux)이다. 각각 **3회 연속(1.5초)** 이어야 바뀐다.
  - 가로등 아래 이동이나 패닝 때문에 깜빡이지 않게 하기 위함이다.
- **참고 문헌**:
  - Liba et al., *Handheld Mobile Photography in Very Low Light*, ACM TOG 38(6), 2019. Night Sight는 0.3 lux까지를 대상으로 한다. [PDF](https://people.csail.mit.edu/hasinoff/pubs/LibaEtAl19-nightsight.pdf), [프로젝트](https://google.github.io/night-sight/)
  - 이번에는 다중 프레임 정렬·병합을 직접 구현하지 않았다. 대신 애플의 `.quality` 다중 프레임 융합을 쓴다(대표님 선택).
  - 임계값 10/20 lux는 Night Sight 대상(0.3 lux)보다 훨씬 밝은 "어두운 실내·밤거리" 수준이다. **실기기에서 조정이 필요할 수 있다.**

## 3. 적용하지 않는 경우

- **수동 노출, 노출 잠금**: 야간으로 판단해도 아무것도 바꾸지 않는다. 이미 야간 상태였다면 해제한다.
- **Horizon Lock 선명도 우선 모드(영상)**: 자체 저조도 로직(NGHTHZ2801)이 노출 한도를 가지고 있으므로, 노출 시간 한도는 건드리지 않는다. 노출 보정은 적용한다.
- **녹화 중**: 야간/주간 전환을 보류한다. 영상 중간에 밝기가 계단처럼 바뀌는 것을 막기 위해서다. 녹화 전에 정해진 상태는 그대로 유지된다.
- **멀티캠·듀얼·멀티포토 세션**: 이번 범위가 아니다(단일 카메라만).

## 4. 코드

- 정책(순수, 호스트 테스트): `ShotGuideCameraKit/Sources/CameraModesKit/NightScenePolicy.swift`, `StillPhotoOutputQualityPrioritization.upgradedForNight`(`StillModes`)
- 테스트: `NightScenePolicyTests` 9건, `StillPhotoOutputQualityPlanTests` +1건. 모두 통과
- 적용: `ShotGuide/CameraCaptureService.swift`
  - `configureDevice`: 노출 보정, 노출 시간 한도
  - `evaluateNightScene`: 0.5초마다 판단하고 전환을 적용
  - 사진 설정 구성 부분: 화질 우선순위
  - `stop`/`reset`: 모니터를 취소하고 상태를 초기화
- 진단 이벤트 `night_scene_mode_changed`:
  - 필드: `is_night`, `scene_ev100`, `approx_lux`, `iso`, `exposure_seconds`, `lens_aperture`, `target_bias`, `max_exposure_seconds`, `low_light_boost_enabled`
  - 전환할 때만 기록한다(규칙 §4: 상태 변화 시점에만).

## 5. 검증 상태

- `build-for-testing` **TEST BUILD SUCCEEDED**, 새 경고 없음(`/private/tmp/SG2801-devlogs/REVTOP1027/build-night.log`)
- `ShotGuideCameraKit` 호스트 테스트 실패 0
- **실기기 미검증.** 완료로 보려면 다음을 확인해야 한다.
  1. 어두운 방(약 5 lux)에서 사진·영상 모드로 1.5초 이상 두면 `night_scene_mode_changed is_night=true`가 기록되고, 밝은 곳으로 가면 `false`가 기록되는지
  2. 같은 장면에서 야간 적용 전후 저장본의 밝기와 노이즈를 비교(아이폰11 Pro, 18 Pro Max)
  3. 가로등 아래에서 패닝할 때 전환이 반복되지 않는지
  4. 야간 사진의 셔터 지연이 늘어나는 정도(`.quality`)
  5. 30/60fps 영상에서 FPS가 유지되는지

## 6. 후속 — 멀티캠 확장과 화질 아이디어 검토 (같은 날)

대표님 선택: 1·2(밤 멀티캠), 3(앞뒤 밝기 일치), 4(10비트 HLG), 5(움직임 뭉개짐), 6(렌즈 전환)은 "안 바꾼다".

| # | 결과 | 근거 |
|---|---|---|
| 1 | **구현**. 멀티캠 앞·뒤 장치마다 독립적으로 야간 판단(같은 `NightScenePolicy`)을 하고, +0.3 EV와 프레임 간격까지의 노출 한도를 적용한다. 녹화 중에는 전환을 보류하고, `stop` 때 원래대로 되돌린다. 진단 이벤트는 `multicam_night_scene_mode_changed` | `ShotGuide/MultiCamCaptureService.swift` |
| 2 | **구현**. iOS 27 `automaticallyEnablesLowLightVideoNoiseReduction`을 뒷카메라 데이터 출력 연결에만 `true`, 앞카메라에는 `false`로 둔다. 그래프 구성 안에서 설정하므로 커밋은 늘어나지 않는다. 지원 여부와 활성 여부는 `multicam_low_light_video_noise_reduction`으로 기록한다 | `MultiCameraCaptureGraphRuntime.swift`. **SDK 문서상 자동 활성은 무비 파일 출력 기준이라, 데이터 출력에서 실제로 지원되는지는 기기 기록으로 확인해야 한다** |
| 3 | **구현 안 함. 앞서 드린 설명이 틀렸다.** | SDK 헤더 확인 결과, `globalToneMappingEnabled`는 두 카메라의 밝기를 맞추는 기능이 아니다. 한 이미지 안의 지역 톤 커브를 끄고 하나의 곡선을 쓰는 기능이다. 또 켜면 같은 세션의 사진 출력에서 **모든 still fusion이 꺼진다**. 그래서 화질이 오히려 떨어진다 |
| 4 | **이미 구현돼 있었다. 앞서 드린 설명이 틀렸다.** | `CameraCaptureColorSpacePolicy.preferred`가 HDR이 켜지면 `HLG_BT2020`을 우선 선택하고, `VideoEncodingQualityPolicy`가 HEVC Main10을 적용한다 |
| 5 | **구현 안 함.** | `AVVideoQualityKey`는 SDK 헤더상 JPEG·HEIC·ProRAW 전용이다. VideoToolbox `kVTCompressionPropertyKey_Quality`는 "일부 포맷에서 고정 양자화로 바뀐다"고 되어 있어, 비트레이트 제어가 깨지고 파일 크기와 writer 부하가 예측 불가능해진다. B-프레임 허용은 PTS 검증과 실시간 지연에 영향을 준다. 속도를 유지하면서 안전하게 쓸 수 있는 수단을 찾지 못했다 |

검증:
- `build-for-testing` **TEST BUILD SUCCEEDED**(`build-night2.log`). 새 경고는 없다(남은 4건은 기존 목록).
- `ShotGuideCameraKit` 호스트 테스트 817건 통과, 실패 0
- **실기기 미검증.** 확인할 것:
  - 밤 멀티캠에서 `multicam_night_scene_mode_changed`가 앞·뒤 각각 기록되는지
  - `multicam_low_light_video_noise_reduction`의 `back_supported`/`back_enabled` 값(지원되지 않으면 2번은 효과가 없다)
  - 하드웨어 비용 증가로 `AVCaptureSessionRuntimeErrorNotification`이 생기지 않는지
