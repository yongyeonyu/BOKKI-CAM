# 인수인계 미결 항목 — 결정과 근거 (2026-10-26)

`build/handoff/2026-10-26-main-dev-handoff.md` §6이 넘긴 항목 중, **코드를 고치기 전에
"고칠 것이 있는지"를 먼저 확인해야 하는 것들**의 결론을 남긴다. 측정 보고서가 아니라
판정 기록이므로, 여기 적힌 근거 없이 같은 항목을 다시 열지 않는다.

---

## 1. 화면비 선택 UI — **복원 대상 아님 (의도적 고정)**

### 확인한 사실

| 확인 | 근거 |
|---|---|
| 비율은 실행마다 4:3으로 **강제**된다 | `CameraCaptureController+SettingsPersistence.swift:234` `settings.aspectRatio = .fourByThree` |
| 비율은 **저장하지 않는다** | 같은 파일 `:335` `defaults.removeObject(forKey: "camera.aspectRatio")` |
| 유일한 비율 선택 UI는 **dead code** | `CameraFormatSettingsPanel`을 생성하는 곳이 저장소에 0건 |
| 그 UI가 사라진 시점 | `c7a67b1`(2026-10-21)이 `CameraControlsView.topLeftFormatPopover`를 삭제 |
| 남은 형식 컨트롤은 코덱뿐 | `CameraControlsView.swift:1620` `videoFormatControls` |

즉 "비율 UI가 실수로 빠졌다"가 아니라 **저장·로드 양쪽에서 4:3이 계약으로 박혀 있고**,
그 결정과 함께 UI가 제거됐다. `defaults.removeObject`가 남아 있는 것이 그 증거다 —
누가 UI만 되살리면 값을 저장해도 다음 실행에서 다시 지워진다.

### 판정

- **복원은 회귀 수리가 아니라 제품 변경이다.** `UIMIN1017A`(메뉴·설정 항목은 요청 없이
  추가하지 않는다)에 따라 대표 승인 없이 진행하지 않는다.
- 되살린다면 필요한 변경은 UI 하나가 아니다. ① `CameraFormatSettingsPanel`을 다시
  마운트하고 ② `:234`의 강제 대입을 지우고 ③ `:335`의 `removeObject`를 실제 저장으로
  바꾸고 ④ `loadSettings`가 저장값을 읽도록 해야 한다. **네 곳이 한 묶음**이다.
- 비율이 4:3으로 고정된 상태를 전제로 쓰인 검증이 이미 있다
  (`ShotGuideUITests.swift:1575` VERIFY1025, 16:9 래스터를 고를 수 없어 4:3 래스터 두 개로
  대체). UI를 되살리면 이 테스트의 전제도 함께 바뀐다.

**결론: 보류 유지.** 승인 시 위 ①–④를 한 커밋으로 처리하고 VERIFY1025를 다시 쓴다.

---

## 2. PHSAVE1025 — **유지 (개선 주장 없음)**

게이트는 불통과지만 되돌리지 않는다. 세 근거로만 성립한다.

1. **게이트가 이 변경에 맞지 않았다.** Photos 커밋 구간은 촬영 간격의 5–10%이므로
   "median·p95 20% 개선"은 구조적으로 도달 불가능했다. 불통과는 가치 부재의 증거가 아니다.
2. **회귀가 측정되지 않았다.** median +7.3%는 `8c0c425..9b4298d`의 18개 커밋과 열 상태를
   분리하지 못한 값이다. 콜드 첫 발을 빼면 전 1567 ms / 후 1695 ms로 같은 대역이다.
3. **되돌리면 계약이 깨진다.** PHSAVE1025는 지연 최적화가 아니라 내구성 구조다 —
   디스크 stage + 저널(`CameraCaptureService.swift:7879`,`:7893`), `outstanding`
   (`CameraCaptureController.swift:493`), `saved` 판정(`:4453`), 크래시 복구 리플레이.
   되돌리면 네 가지가 함께 사라진다.

`docs/engineering-rules.md:34`에 따라 **개선 폭은 주장하지 않는다.** 상세 계산은
`build/validation/PHSAVE1025V/README.md` ⑥(로컬 산출물, gitignore 대상).

---

## 3. 액션 모드 + LUT — **LUT가 lookahead 뷰파인더에 양보한다 (LUTSTYLE1026)**

`ACTLAT1025`가 액션 모드의 미리보기 프레임 탭을 이미 껐기 때문에, 액션 모드 60fps의
뷰파인더 지연에는 **소프트웨어 전송로가 남아 있지 않다**. 남은 후보는 공유 라이터를
떼는 것(`IP11V1013A` 되돌리기)뿐이고, 그쪽은 `SPDOPT1021`·`OISAU1014A`·오디오 라우팅·
Stop 드레인을 함께 다시 여는 변경이라 실기기 A/B 없이 넣을 수 없다.

반면 **LUT가 켜진 경우**는 성격이 다르다. `lutRequiresFrames`가 참이면 정책이 탭을 다시
열고, 공유 라이터 테이크에서는 그 탭이 곧 lookahead 프레임이라 뷰파인더가 약 1초 늦어진다.
이 충돌은 측정 부족이 아니라 **규칙 부재**였다 — 두 요구(`LAT6025`의 탭 억제,
LUT의 프레임 요구)를 비교하는 코드가 없었고, LUT가 항상 이겼다.

### 결정

`VideoModeStabilizationPolicy.lutPreviewFramesRequired(lutRequiresFrames:sharesHighRateMovieData:intent:recordingPreference:)`
를 추가하고 `singlePreviewFrameDeliveryRequired`가 그 값을 쓰도록 바꿨다.

- 공유 라이터 + lookahead rung → **LUT는 프리뷰 프레임을 요구하지 못한다**(탭 억제 유지).
- 그 밖(비공유 라우트, `.standard`/`.off`로 떨어진 rung, 안정화 Off) → LUT 프리뷰 유지.

### 왜 뷰파인더 쪽을 택했나

두 손실의 크기가 다르다.

| | lookahead 뷰파인더 | 스타일 없는 뷰파인더 |
|---|---|---|
| 측정 근거 | `−1051 ms` @60fps, `−34 ms` @30fps (LAT6025) | 없음(출력 불변) |
| 촬영 영향 | 구도·타이밍을 잡을 수 없다 | 구도·타이밍 정상 |
| 결과물 영향 | 없음 | **없음** — LUT은 기록 파일에 그대로 적용된다 |

즉 뷰파인더가 진 쪽의 비용이 훨씬 크고, 진 쪽의 손실은 미리보기 한정이다.

### 기록

`preview_frame_delivery_policy`에 `lut_preview_deferred` 필드를 추가했다. 이제 "LUT을 켰는데
프리뷰가 스타일 없이 나온다"는 상태를 "LUT이 꺼져 있다"와 구분할 수 있다. 사용자 설정은
`LUT identity`이므로 현재 출시 경로의 동작은 바뀌지 않는다.

테스트: `ShotGuideCameraKit/Tests/VideoModesTests/LUTPreviewLookaheadPolicyTests.swift` (7건).

---

## 4. 셔터 hit-test — **오탐 단정은 고쳤고, 나머지는 실기기 확인 전이다**

### 고친 것

`testPhotoCameraModeLabelIsCenteredInCaptureButtonOnRealDevice`가 `capture.isHittable`을
단정했다. 이건 "셔터가 눌린다"가 아니라 "hit-test가 셔터로 귀결된다"는 대리 지표이고,
모드 라벨이 셔터 안에 그려져 rail의 선택 항목이 셔터 중심을 덮는다
(iPhone 11 Pro에서 mode.photo `172.3,743.3 30.8x15.7` vs 셔터 중심 `187.6,751`).
이제 `isEnabled`를 단정하고 hit-test 값은 출력만 하며, 탭은 중심 좌표로 한다.

### 남은 것 — **17건은 아직 "깨졌다"고 말할 수 없다**

`-ShotGuideControlsExpanded`로 띄운 뒤 셔터를 누르는 테스트가 다수 있다. `SETCLS1003`
이후 확장 패널은 카드 밖을 스크림으로 덮고 `촬영` 영역을 명시적 닫기 영역으로 쓰므로,
**패널이 열려 있는 동안의 셔터 탭은 녹화가 아니라 닫기**다. PHSAVE1025V는 이 이유로
`testPhotoShutterCapturesAndSavesOriginalOnRealDevice`에서 `-ShotGuideControlsExpanded`를
제거했다.

그러나 다음 테스트들이 실제로 패널을 연 상태에서 셔터를 누르는지는 **아직 확인하지
않았다.** 센서 메뉴에서 해상도를 고르는 동작이 패널을 닫을 수도 있어, 소스만 보고
"17건이 깨졌다"고 단정하면 PHSAVE1025V가 이미 지적한 오진을 반복한다.

후보(확장 실행 + 셔터 탭, 소스 스캔 기준):

```
verifyRECICL1005RecordingSequence
testHZICN9221ALandscapeHorizonLockRecordsOnRealDevice
testCAPMAX0908NormalVideoRecords4K60
testVID4K60RecordsActual4K60MovieWhenExplicitlyRequested
verifyPhotoCropPhotos
testCNHZN27001CinematicHorizonPhotosKeepEditableOriginalAndCorrectedCopy
testDualAspectShutterCapturesAndSavesBothVideosOnRealDevice
testPHOTOS907ADeniedLibraryOffersSettingsRecovery
testMPHZN27001MultiPhotoHorizonCaptureOnRealDevice
testMultiPhotoCaptureReturnsToReadyOnRealDevice
testDualCaptureFiveRunPerformanceWhenExplicitlyRequested
```

**다음 단계**: 각 테스트를 실기기에서 1회씩 돌려 셔터 탭 시점의 `isHittable`과
`state=recording` 전이를 확인한다. 실패하는 것만 패널을 먼저 닫도록 고친다. 11건을 한 번에
"같은 문제"로 묶어 일괄 수정하지 않는다.

---

## 5. 첫 바인딩 정착 면제 — **측정 도구만 넣었다 (기본값 불변)**

`CameraNativePreview.bindingSettleDelay`(150 ms)가 콜드 스타트에서 `+158 ms`를 쓴다는
근거는 **두 실행의 차이**뿐이다. 정착 창을 면제하려면 그 비용을 직접 재야 한다.

`-camera.previewBindingSettleDelayMs 0`을 추가했다. 한 바이너리에서 두 팔을 돌릴 수 있어야
열 상태와 창을 분리할 수 있기 때문에 빌드 변형이 아니라 실행 인자다. **기본값은 150 ms
그대로**이고, launch 바인딩이 전이와 겹치는 사례가 전 실행에 있었으므로 A/B 없이는
면제하지 않는다.

UI 테스트 쪽은 `SHOTGUIDE_EXTRA_LAUNCH_ARGS`로 추가 인자를 받는다.
