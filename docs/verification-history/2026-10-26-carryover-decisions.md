# 인수인계 미결 항목 — 결정과 근거 (2026-10-26)

`build/handoff/2026-10-26-main-dev-handoff.md` §6이 넘긴 항목 중, **코드를 고치기 전에
"고칠 것이 있는지"를 먼저 확인해야 하는 것들**의 결론을 남긴다. 측정 보고서가 아니라
판정 기록이므로, 여기 적힌 근거 없이 같은 항목을 다시 열지 않는다.

---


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


---

## 6. Release 모드 전환 재현 — **수정 유지, 남은 초과 1건은 다른 원인**

Debug 표본만으로 판정하던 항목이다. Release로 두 번 돌렸다(18 Pro Max, 둘 다 `thermal=nominal`).

| 실행 | launch | 전이 median | 전이 max | 1.5 s 초과 | `superseded` |
|---|---|---|---|---|---|
| `settle8-18pm-release` | 1062 ms | 1015 ms | 1837 ms | 1/9 | **0** |
| `settle9-18pm-release` | 608 ms | 769 ms | 1962 ms | 1/9 | **0** |

- **`06d3833`은 Release에서도 동작한다.** `superseded` 0, 요청 5 → attached 5, 취소 0.
- **초과 1건은 #8이 아니다.** 두 실행 모두 6번째 전이(`creator`→`photo`)에서만 넘었고 그 전이는
  재바인딩이 없다. 무이벤트 구간은 `single_session_start_running_requested`→`_completed`
  1126.7 / 1199.7 ms로, 같은 실행 다른 `photo` 전이(546–555 ms)의 2.2배다. **AVFoundation
  `startRunning()` 비용**이다.
- **결론**: 되돌릴 코드가 없다. 이 전이를 줄이려면 시네마틱↔포토 사이에서 세션을 재사용하는
  구조 변경이 필요하고, 그것은 PSTART1025V 범위 밖이다.
- 상세·재현 명령: `build/validation/PSTART1025V/README.md` ⑧.

---

