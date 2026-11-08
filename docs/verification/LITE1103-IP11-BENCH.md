# LITE1103 iPhone 11 Pro 벤치마크 (2026-11-04)

기기: iPhone 11 Pro, iOS 27.2. Release + 프로브 빌드, 충전 중, 책상 위, 카메라 앞 장면 고정. 야외 발열과 배터리는 반영하지 않습니다. 저장 측정은 1회씩이고, 미리보기는 표에 적은 횟수입니다. 2회차 저장 측정(`combo1104b`)은 수신기를 꽂은 Ext 오디오 경로, 측정 사이 냉각, 빌드 `ext1104`(수정 코드는 미커밋)입니다. 원본은 [`data/LITE1103-ip11/`](data/LITE1103-ip11/)에 있습니다.

## 상태

| 구분 | 내용 |
|---|---|
| 앱에 적용, 미커밋 | 오디오 미터 레이어 그리기, 모션 센서 조건부 실행, LUT 미리보기 Metal 경로 |
| 측정만, 기본값 꺼짐 | iPhone 11 실시간 LUT 저장 (`-camera.video.liveLUT YES`로 측정). 4K 4:3 Berlin·Hanoi, 16:9 Hanoi는 식은 상태 10분 통과. 기본값은 사용자 결정 전 |
| 미구현 | 앱 내부 복사본 자동 정리 |

## 저장: Stop→모든 저장 완료 (60초 촬영, 4K)

| 조합 | 개선 전 (Stop 후 렌더) | 개선 후 (실시간 LUT) | 실시간 적용 프레임 / 누락 | 최대 발열 |
|---|---|---|---|---|
| Video + Berlin | 41.0초 | 1.85초 | 1,808 / 0 | 0 |
| Video + Hanoi | 측정 안 함 | 5.63초 | 1,826 / 0 | 0 |
| Video + Miami | 측정 안 함 | 1.15초 | 1,810 / 0 | 1 |
| Video + Berlin (다음 실행) | 측정 안 함 | 1.74초 | 1,808 / 0 | 1 |
| Video + Hanoi (다음 실행) | 측정 안 함 | 3.07초 | 1,808 / 0 | 1 |
| Action + Berlin | 측정 안 함 | 1.89초 | 1,808 / 0 | 0 |
| Horizon + Berlin | 25.6초 | 2.19초 | 1,810 / 0 | 0 |

**정정:** "다음 실행" 두 줄은 처음에 16:9로 기록했지만 저장본이 2160×2880(4:3)입니다. 비율과 FPS 인자는 `-ShotGuideUITestSingleVideoSave`가 있을 때만 적용됩니다. `combo1104.queue.json`의 `video-169-*` 이름도 같은 이유로 실제 조건과 다릅니다.

실시간으로 못 하는 LUT, 현재 경로:

| 조합 | Stop→저장 | 이유 |
|---|---|---|
| Video + Seoul | 40.8초 | 얼굴 글로우에 블러 필요 |
| Video + Brussels | 362.8초 | 스타일이 주변 픽셀 사용 |

LUT 없는 기준과 원본 저장:

| 조합 | Stop→저장 | 비고 |
|---|---|---|
| Video | 0.88초 | |
| Action | 0.70초 | Action 실제 적용 여부 미확인 |
| Horizon | 0.77초 | 저장본 1514×2018, 원인 미확인 |
| Multi Camera 30분 Berlin 미리보기, 원본 저장 | 4.76초 (원본까지) | 파일 2개, 재생 검증 통과. 발열 2 |
| Video + HUD | 원본까지 0.63초 | 프로브 실패 기록. HUD 합성 여부 미확인 |
| 사진 + Berlin | 4.3초 | 셔터 해제 0.53초 |

참고:
- Video 계열 시작 부근에 100~133 ms 간격이 1회씩(누락 추정 2~4프레임) 나온 실행이 있습니다. LUT 없는 Action에도 있어 LUT만의 문제는 아닙니다. 원인 미확인.
- 지난 기록에서 iPhone 11 10분 실시간 LUT는 뜨거운 상태, Hanoi로 18,000프레임 중 6,158프레임이 밀렸습니다. 아래 10분 통과는 식은 상태 결과라 이 조건을 대신하지 못합니다.

## 저장: 2회차 (`combo1104b`, 표에 따로 적지 않으면 후면 4K 4:3 30 fps, 2026-11-04 21:30~23:45)

저장본을 앱에서 다시 읽어 해상도, 프레임 수, 재생을 확인한 항목입니다.

| 조합 | 길이 | Stop→전부 저장 | 저장본 프레임 | 추정 누락 | 최대 간격 | 콜백 p95 | 최대 발열 |
|---|---|---|---|---|---|---|---|
| Video | 10분 | 1.72초 | 18,010 | 6 | 133 ms | 4.4 ms | 0 |
| Video + Berlin | 10분 | 2.51초 | 18,008 | 3 | 133 ms | 16.9 ms | 0 |
| Video + Hanoi | 10분 | 2.59초 | 18,007 | 3 | 133 ms | 25.3 ms | 0 |
| Horizon + Berlin | 10분 | 1.96초 | 18,006 | 0 | 33 ms | 10.6 ms | 0 |
| Video + HUD + Berlin | 60초 | 1.63초 | 1,808 | 3 | 133 ms | 18.4 ms | 0 |
| 전면 + Berlin | 60초 | 1.66초 | 1,806 | 3 | 133 ms | 16.5 ms | 0 |
| FHD 30 fps + Berlin (1080×1440) | 60초 | 1.41초 | 1,805 | 2 | 100 ms | 8.5 ms | 0 |

- 10분 측정은 로그가 잘려 LUT 적용·누락 프레임 수를 읽지 못했습니다. 60초 Video + HUD + Berlin은 적용 1,809, 누락 0입니다.
- Horizon + Berlin 저장본은 1514×2018입니다. 콜백 p95가 Video + Berlin보다 짧아 LUT가 입혀졌는지 저장본에서 확인해야 합니다.
- HUD 합성 여부는 저장본 화면으로 확인하지 않았습니다.

Stop 후 오래 걸리는 조합:

| 조합 | 원본 저장 | 전부 저장 | 최대 발열 |
|---|---|---|---|
| Dual Aspect | 0.53초 | 29.0초 | 0 |
| Dual Aspect + Berlin | 26.1초 | 56.0초 | 0 |

Multi Camera 4K+4K 60초, 실시간 합성 꺼짐 (원본만 저장, 저장본 판독은 미룸):

| 조합 | Stop→원본 저장 | 결과 |
|---|---|---|
| LUT 없음 | 1.33초 | 사진 앱 ID 2개 |
| Berlin 미리보기 | 1.54초 | 사진 앱 ID 2개 |
| Horizon | 1.67초 | 사진 앱에 2개 들어갔지만 ID 목록이 비어 프로브 실패. 원인 미확인 |

무효 항목:

| 항목 | 이유 |
|---|---|
| `video-4k60-169-*`, `video-fhd60-berlin-live`, `soak-video-169-hanoi-live-10m` | 비율·FPS 미적용. 저장본이 4:3 30 fps라 60 fps, 16:9 결과가 아닙니다. Hanoi 10분은 위 표에 4:3으로 기록 |
| `mc-berlin-realtime`, `mc-hud-realtime`, `creator-plain` | `-camera.video.liveLUT YES` 누락으로 실시간 합성이 꺼져 원본만 저장. 프로브의 `Requested PIP was absent`는 합성 요청이 없을 때 나는 판정이며 저장 실패가 아닙니다. Multi Camera 두 건의 원본 저장은 로그로 확인 |
| `slowmotion-plain` | 프로브가 `unsupported`로 끝남. 앱 문제인지 기기 한계인지 미확인 |

## 저장: 재측정 (`combo1104c`, 2026-11-04 23:48 ~ 11-05 01:02)

인자를 고쳐 비율과 FPS가 저장본에서 확인된 결과입니다. 16:9 두 항목은 수신기 경로(`aux`)이고, FHD 16:9 30 fps부터는 수신기를 뺀 내장 마이크 경로입니다. 4K60 두 항목의 경로는 로그에 남지 않았습니다.

| 조합 | 길이 | 저장본 | Stop→전부 저장 | 저장본 프레임 | 추정 누락 | 최대 간격 | 최대 발열 |
|---|---|---|---|---|---|---|---|
| 16:9 + Berlin | 60초 | 2160×3840 30 fps | 1.96초 | 1,808 | 3 | 133 ms | 0 |
| 16:9 + Hanoi | 60초 | 2160×3840 30 fps | 2.00초 | 1,809 | 10 | 233 ms | 0 |
| 16:9 + Hanoi | 10분 | 2160×3840 30 fps | 2.78초 | 18,010 | 3 | 133 ms | 0 |
| 4K60 | 60초 | 2160×3840 60 fps | 0.88초 | 3,620 | 11 | 83 ms | 0 |
| 4K60 + Berlin | 60초 | 2160×3840 60 fps | 1.89초 | 3,613 | 4 | 83 ms | 0 |
| FHD 30 fps + Berlin | 60초 | 1080×1920 30 fps | 1.57초 | 1,807 | 3 | 133 ms | 0 |
| FHD 60 fps + Berlin | 60초 | 1080×1920 60 fps | 1.41초 | 3,611 | 5 | 100 ms | 0 |

LUT 적용/누락 프레임은 16:9 Berlin 1,809/0, 16:9 Hanoi 60초 1,809/0, FHD 30 fps 1,808/0을 확인했습니다. 4K60, FHD 60 fps, 10분은 로그에 없어 미확인입니다.

Multi Camera·Creator 4K+4K (실시간 합성 요청):

| 조합 | 길이 | 실시간 합성 | 원본 | 최대 발열 |
|---|---|---|---|---|
| Multi Camera + Berlin | 60초 | 실패 `writer_backpressure`, 렌더 0 | 2개 저장, 저장 0.73초 | 1 |
| Multi Camera + HUD | 60초 | 실패 `writer_backpressure` | 2개 저장, 저장 0.68초 | 1 |
| Creator | 60초 | 실패 `writer_backpressure` | 2개 저장, 저장 0.66초 | 0 |
| Creator 원본만 | 60초 | 요청 안 함 | 사진 앱 ID 2개, Stop→원본 1.37초 | 0 |
| Multi Camera + Berlin | 10분 | 실패 `writer_backpressure`, 렌더 0 | 18,016 / 18,020프레임, 누락 0. **사진 앱 저장은 미확인** | 2 |

- 실시간 합성은 iPhone 11 4K+4K에서 시작 직후 실패로 끝납니다. 2026-11-05 시작 구간 측정(코드는 측정 뒤 되돌림): 파일 기록기 준비 전 약 300 ms에 카메라 프레임이 쌓여 예산 64 MiB, 149 MB, 299 MB 모두 렌더 0으로 실패. 시작 프레임을 버리게 바꾸면 렌더가 시작되지만 4프레임 뒤 `stale_subframe_timestamp`로 실패, 인코딩 0. 첫 렌더 약 96 ms, 다음 3프레임 평균 약 35 ms로 프레임 예산 33 ms를 넘어 표본은 적지만 계속 유지는 어려워 보입니다. 장시간 유지는 측정하지 못했습니다.
- 10분 Multi Camera는 로그 복사가 두 번 실패(6,414,228바이트 중 6,000,000에서 끊김)해 원본 저장 이벤트를 읽지 못했습니다. 측정 시점의 작업은 `Saving Original`이었습니다.
- 수신기 없는 Multi Camera·Creator: 내장 포트(`front-0`, `back-0`, `unspecified-0`, `external=false`)로 5번 시작·녹화했고 오디오 쓰기 실패 0입니다. 저장본 소리는 확인하지 않았습니다.

## 미리보기: 60초 CPU 초

| 조건 | 개선 전 | 미터·모션 후 (3회) | Metal 후 |
|---|---|---|---|
| Video, LUT 없음 | 11.7 | 9.3 | |
| Video, 수평계·HUD 끔 | | 8.3 | |
| Multi Camera, LUT 없음 | 13.8 | 10.9 | |
| Video + Berlin | 33.4 | 33.2 | 27.1 (2회) |
| Video + Hanoi | | | 28.5 (2회) |
| Multi Camera + Berlin | 39.5 (10분 환산) | | 32.0 (1회) |
| Dual Aspect + Berlin | 30.8 | | 30.0 (1회) |
| Horizon + Berlin | | | 30.6 (1회) |

Metal 측정은 끊겨 횟수가 적습니다. Metal 후 Video + Berlin의 메인 스레드는 10.1 → 5.2초로 줄었고, 나머지 약 22초는 이름 없는 스레드에 남아 있습니다. 주사율 p95는 전 조건 16.7 ms입니다.

**무효 처리:** `-ci` 조건은 스위치 버그(`"NO"` 문자열을 Bool로 읽어 항상 Metal)로 비교가 되지 않아 원본에서 뺐습니다. 스위치와 Metal 색 공간은 고쳤습니다. 고정 장면에서 평균 차이 Berlin 약 3/255, Hanoi·Paris 1/255 미만이 나왔지만 그때 설치 빌드를 확정하지 못했으므로 CPU와 색 모두 다시 재야 합니다.

## 측정 안 한 조합 (iPhone 11)

| 묶음 | 조합 | 이유 |
|---|---|---|
| Multi Camera | 10분 원본의 사진 앱 저장, 원본 저장본 판독, 실시간 합성이 되는 조건 | 로그 복사 실패, 실시간 합성 실패 |
| 미리보기 | Metal 대 Core Image CPU, 색 | 스위치 수정 뒤 재측정 필요 |
| 장시간 | 뜨거운 상태에서 시작하는 실시간 LUT 10분 | 큐에 없음 |
| Multi Camera 레이아웃 | PiP 외 speaker, equalSplit | 큐에 없음 |
| Dual Aspect 레이아웃 | portraitOnTop, landscapeOnTop 구분 | 큐에 없음 |
| Video 형식 | 10비트, HDR | 큐에 없음 |
| Video 렌즈·방향 | 초광각, 망원, 가로 촬영 | 큐에 없음 |
| LUT | 강도 50%, 실제 얼굴, 그 외 스타일 LUT | 큐에 없음 |
| 오디오 | AirPods, Enhanced Mic, 수신기 없는 경로 | 장치 또는 수동 연결 필요 |
| 다른 모드 | Slow Motion(`unsupported` 원인 미확인), Time-lapse, Multi Photo, Portrait | 큐에 없음 |
| 사진 | LUT 없음, 스탬프, RAW, 연속 촬영, 수평 사진 | 이번 큐에 없음 |
| 조합 | Horizon + Action, HUD + Horizon, LUT + HUD + Horizon | 큐에 없음 |

Cinematic 영상의 iPhone 11 지원 여부는 이번에 확인하지 않았습니다.

## 재현

```bash
./build/validation/LITE1103/combo.sh combo1104c
```

```bash
python3 -I Scripts/lite_w0_measure.py 00008030-001628201AD2802E <out> 3 video-nolut,video-leveloff,video-berlin,multicam
```

`build/validation/`은 커밋되지 않으므로 큐 정의는 `data/LITE1103-ip11/`의 `*.queue.json`에 함께 둡니다.

## 뜨거운 상태 재측정 (2026-11-05, 미커밋 빌드 `app-dahang`)

충전 중, 책상 위, 10분 항목을 쉬지 않고 이어서 실행했습니다. 발열은 2(`serious`)까지 올랐고 3은 없었습니다.

| 조합 (모두 4K60 16:9, 10분) | Stop→저장 | 콜백 p95 | 전달 프레임 / 누락 추정 | LUT 적용 / 파일 프레임 |
|---|---|---|---|---|
| Berlin, 5회 | 3.52~5.38초 | 15.5~16.0 ms | 36,132~36,177 / 5~10 | 36,013 / 36,013 (로그 있는 1회) |
| Hanoi, 5회 | 5.17~5.81초 | 23.25~23.875 ms | 30,531~31,426 / 4,769~5,671 | 30,852~31,250 / 약 36,013 (로그 있는 3회) |

Multi Camera 실시간 합성은 Berlin, HUD 모두 렌더 0, `writer_backpressure`로 다시 실패했습니다. 원본 저장 수는 이번 실패에서 프로브가 읽지 못했습니다.

- **파일 프레임 수로 판정하면 안 됩니다.** 저장 단계가 빠진 자리를 앞 프레임으로 채워(`held_video_frames`) 파일은 약 36,010프레임이 됩니다. 4K60 Hanoi의 약 5,000프레임은 반복 프레임으로 추정합니다. 반복 수를 직접 읽지는 못했습니다.
- **열보다 프레임당 비용 문제로 보입니다.** Hanoi 콜백 p95는 식은 4K30에서 24.5~25.25 ms, 발열 2의 4K60에서 23.25~23.875 ms로 비슷합니다. 4K60 예산 16.7 ms를 넘고 4K30 예산 33 ms 안입니다.
- **4K30 뜨거운 상태:** 아래 별도 표. 위 시도에서는 프로브가 자동 설정 기기에서 4K60을 찍었고, 프로브를 고쳐 다시 쟀습니다.
- **결과 버림:** `hot30-hanoi-2`, `hot30b-hanoi-1`은 스크립트가 00:24의 이전 보고서를 새 결과로 읽었습니다. 큐 항목 사이 약 4분 지연 뒤 발생.

### 4K30 실시간 LUT, 앱 정책 기본값 (`app-hwgate`, override 없음)

4K60 10분으로 달군 뒤 쉬지 않고 실행했습니다. 발열은 2로 시작해 1 이하로 내려갔습니다. 4K30 자체로는 발열 2를 유지하지 않았습니다.

| 조합 (16:9, 10분) | Stop→저장 | 콜백 p95 | 전달 / 누락 추정 | LUT 적용 / 파일 프레임 | 발열 시작→끝 |
|---|---|---|---|---|---|
| Hanoi 1회차 | 2.70초 | 22.375 ms | 18,054 / 5 | 로그 없음 / 18,007 | 2→1 |
| Hanoi 2회차 | 2.62초 | 23.0 ms | 18,055 / 3 | 18,011 / 18,007 | 1→1 |
| Berlin | 2.88초 | 16.125 ms | 18,058 / 3 | 로그 없음 / 18,006 | 1→0 |

4K60 Berlin은 정책상 Stop 뒤 렌더가 되어 60초 촬영에 86.74초입니다(3,611프레임). 실시간일 때는 10분에 3.98초입니다.

### 미리보기 재측정 (`app-apicam`, 3회 평균, 60초당 CPU)

| 조건 | Metal | Core Image | 줄어든 양 | 최대 메모리 (Metal / CI) |
|---|---|---|---|---|
| Video, LUT 없음 | 9.2초 | - | - | 200 MB |
| Video + Berlin | 27.4초 | 33.3초 | 18% | 약 410 MB / 387 MB |
| Video + Hanoi | 28.5초 | 35.4초 | 19% | 약 426 MB / 371 MB |
| Multi Camera + Berlin | 31.9초 | 40.7초 | 22% | 약 406 MB / 342 MB |

iPhone 18은 같은 조건에서 약 50% 줄었습니다. 화면 간격은 모두 p95 16.7 ms입니다. 색 차이는 이번에 재지 않았습니다.

### Multi Camera + Horizon (프로브 수정 후, 60초)

저장 1.80초, 두 파일 모두 1514×2692. **파일 프레임 1,431과 1,432로 23.7 fps입니다. 요청은 30 fps라 약 20% 부족합니다.** 1회 측정입니다.


## 실시간 LUT 영상 손상 (CORRUPT1105, 2026-11-05)

- **증상:** iPhone 11, 4K60, 어두운 방(ISO 3074). Los Angeles와 Oslo 60초 영상이 흑백 노이즈로 기록됐습니다. Los Angeles는 6.28 GB(896 Mbps)로 확인했고, 사진 앱이 둘 다 `PHPhotosError 3302`로 거부했습니다. LUT 전 원본은 없습니다.
- **원인:** 긴 색 공식(`shaped`)이 순수 검은색에서 `atan(0, 0)`을 계산합니다. iPhone 11 GPU에서 이 값이 NaN이 되어 색 변환 표의 검은색 칸(0,0,0)에 들어가고, 어두운 픽셀이 이 칸을 거치며 깨집니다. NaN이 나온 15개 LUT와 긴 공식을 쓰는 15개 LUT가 정확히 일치합니다. Mac GPU에서는 재현되지 않습니다.
- **대상:** amsterdam_cross, budapest_bleach, copenhagen_blossom, dubai_cyber, hero_cinema, kyoto_film, las_vegas_flip, marrakech_desert, miami_neon, oslo_fjord, porto_film, prague_dusk, singapore_neon, vienna_duotone, zurich_gold.
- **재현 (합성 어두운 프레임, `-ShotGuideUITestLiveLUTBakeStress`, `build/validation/LITE1103/bake-stress5.json`):** NaN을 두면 Los Angeles와 Oslo에서 표본 픽셀의 18%(41,219 / 230,400)가 흰색이 됩니다. 걸러 내면 0개입니다. NaN이 없는 Hanoi는 두 경우 모두 0개입니다.
- **수정:** `CameraLUTRecipe.swift` 공식의 `atan` 입력에 0.000001을 더했습니다(`CameraLUTStylize`와 같은 방식). 표를 만들 때 NaN을 걸러 내는 처리도 안전장치로 남겼습니다.
- **수정 후 (`app-nanfix`, iPhone 11):** 표 생성 3,000회에서 NaN 0건(수정 전 932건), 걸러 내기를 끈 합성 어두운 프레임의 흰 픽셀 0(`bake-stress-nanfix.json`).
- **색 비교 (`parity-nanfix.json`, 수정 전 `parity-hwgate3.json`, 같은 합성 프레임, 860건):** 수정 전에는 15개 LUT에서 p99 ΔE 50 초과가 238건, 수정 후 0건입니다. 긴 공식을 쓰지 않는 LUT 중 스타일 LUT를 뺀 380건은 전후 차이가 평균 0.002 이하로, 셰이더 속도 개선과 표 형식 변경은 색을 바꾸지 않았습니다.
- **미확인:** 실제 카메라의 어두운 장면 촬영, iPhone 18. Core Image 후처리 경로와 BOKKI Filter는 같은 공식을 쓰므로 같이 고쳐지지만, 수정 전에 실제로 깨졌는지 따로 재지 않았습니다. 빌드 121에는 이 문제가 있고, 빌드 122에서 공식 수정만 배포했습니다.

- **배포 (빌드 122):** `9697b1f` + `build/validation/HOTFIX122/hotfix122.patch`. 올리기 전 같은 코드의 측정 빌드로 색 비교를 돌려 iPhone 11, 18 모두 p99 ΔE 50 초과 0건(`parity-ip11.json`, `parity-ip18.json`). UPLOAD SUCCEEDED, Delivery `38bb0bc5-83ba-4c4c-ba27-a9c7884fd931`, VALID, BOKKI CAM Internal 목록 확인(`verification.json`). 테스터 화면 노출은 확인하지 못했습니다. 이 수정은 커밋되어 있지 않습니다.

## 실시간과 후처리의 색 차이 (LIVECOLOR1105, 2026-11-06)

- **원인:** 공식 LUT는 색 범위를 넘는 값(0 미만, 1 초과)을 남깁니다. Core Image는 번짐을 합칠 때 이 값을 0과 1로 맞추는 것으로 측정과 맞고, 실시간 셰이더는 그대로 계산했습니다. 음수가 번짐을 삼켜 강한 색이 원색으로 포화됐고, HDR에서는 1 초과가 그대로 남아 차이가 컸습니다.
- **수정:** `HorizonLockShaders.metal`의 `liveLUTLight`에서 번짐 합성 전에 범위를 맞춥니다.
- **결과 (iPhone 11, 합성 프레임, 평균 ΔE, 전 → 후):** Singapore P3 2.52 → 0.22, Dubai P3 2.38 → 0.23, Prague P3 1.41 → 0.22, Porto P3 2.00 → 1.00, Prague HLG 4.86 → 0.27. 전체 중앙값은 나빠지지 않았습니다.
- **기각한 가설:** RGB를 자르지 않고 YUV로 쓰는 변경은 차이를 키워 되돌렸습니다.
- **주의:** 번짐이 있는 공식 LUT는 HDR에서도 1(SDR 흰색)에서 잘립니다. 후처리가 원래 그렇게 동작하며, 실시간을 거기에 맞췄습니다.
- **iPhone 18 (`parity-livecolor3-ip18.json`, 860건 완료):** HLG 평균 ΔE 최대 0.55(Porto), P3 최대 1.01(Porto), p99 50 초과 0건.
- **iPhone 18 실제 촬영 (`IP11NIGHT1101/ip18real`, 4K60 60초, ISO 877~1032 확인분):** Los Angeles, Oslo, Dubai, Singapore, Miami, Kyoto, Hanoi, Zurich 모두 저장 완료. 프레임 3,625~3,630, 누락 3~4, GPU p95 3.75~6.25 ms, 표 NaN 기록 없음, 정지 후 저장 약 1초. 저장본 화면은 눈으로 확인하지 못했습니다.
- **미확인:** iPhone 11 HLG는 발열로 일부만 끝났습니다(`parity-livecolor3.json`). 손상이 난 ISO 3074 수준의 어두운 촬영과 실시간·후처리 실제 촬영 색 비교는 하지 않았습니다.

## iPhone 18 회귀 측정 (2026-11-06, `IP11NIGHT1101/ip18reg`, `ip18fix`)

60초 촬영, 4K 요청. 측정 빌드는 Release + 프로브입니다.

| 항목 | 결과 | 정지→저장 |
|---|---|---|
| Video | 완료, 누락 2 | 0.96초 |
| Video + Hanoi | 완료, 누락 14 | 0.89초 |
| Horizon | 완료, 누락 36, 1640×1230 | 0.82초 |
| Multi Camera | 완료 | 1.16초 |
| Multi Camera + Horizon | 수정 후 완료, 파일 2개, 1230×2188 | 1.02초 |
| Dual Aspect + Berlin | 완료 | 56.6초 |
| Creator | 완료 | 1.11초 |

- **FINISH1105 회귀 (수정함):** 승인 흐름이 Multi Camera + Horizon 촬영도 붙잡아, 원본 저장 대상이 없는 채로 사진 앱에 아무것도 저장되지 않았습니다(`ip18reg`의 시간 초과). Horizon 촬영은 승인 흐름에서 제외했습니다. 이 조합에서 PiP 합성 제안은 나오지 않습니다. 빌드 122에는 이 문제가 없습니다.
- **기기에 남은 것:** 실패한 측정 촬영의 작업 파일이 iPhone 18 처리 대기열에 "Waiting for Approval"로 남아 있을 수 있습니다. 지우지 않았습니다.
- **Dual Aspect + Berlin 56.6초:** 빌드 비교 측정이 없어 이번 변경의 영향인지 판단하지 못했습니다.
- **BOKKI Filter:** 엔진 공개 API에 `CameraLUTRecipeTable` 추가. Filter Release 빌드 성공(서명 없이).

## iPhone 11 남은 LUT 4K60 (2026-11-06, `IP11NIGHT1101/lut60e`, 실시간 강제, 60초)

| LUT | 누락 프레임 | GPU p95 (ms) | ISO |
|---|---|---|---|
| Oslo | 5 | 10.4 | 749 |
| Berlin | 16 | 9.6 | 727 |
| Dublin | 4 | 9.6 | 746 |
| Vienna | 4 | 10.3 | 1277 |
| Istanbul | 8 | 11.1 | 3074 |
| Reykjavik | 4 | 11.0 | 3074 |
| Amsterdam | 12 | 9.6 | 355 |
| Las Vegas | 8 | 9.3 | 345 |
| Los Angeles (번짐) | 117 | 13.8 | 미기록 |
| Singapore (번짐) | 143 | 13.9 | 미기록 |
| Dubai (번짐) | 194 | 14.0 | 351 |

- 번짐 없는 LUT는 모두 통과, 번짐 있는 LUT는 모두 부족합니다. 지금의 기기 표(번짐 LUT는 30 fps)와 맞습니다.
- 11개 모두 저장 완료, 표 NaN 기록 0건. 손상이 났던 ISO 3074에서 찍힌 것은 Istanbul과 Reykjavik이며, 둘은 원래 NaN이 없던 LUT입니다. NaN이 있던 LUT의 ISO 3074 촬영은 아직 없습니다.

## 승인 후 합성 실기기 확인 (FINISH1105, iPhone 11, 2026-11-06)

Multi Camera PiP + Berlin, 4K 30 fps, 20초. 프로브가 질문을 띄우고 `-ShotGuideUITestFinishChoice`로 답합니다(`IP11NIGHT1101/finish2`, `finish3`).

| 답 | 결과 | 사진 앱 |
|---|---|---|
| Finish Now | 합성 완료, 질문부터 끝까지 51.9초 | 원본 2 + 합성본 1 |
| Keep Originals | 완료 | 원본 2 |

- 원본은 두 경우 모두 정지 후 2.1~4.6초에 저장됐습니다.
- 고친 것: Finish Now가 카메라를 멈출 때 측정 작업까지 취소했습니다(앱 동작에는 영향 없음). 측정 도구는 합성 대기를 실패로 봤습니다.
- 미확인: 합성본 화면을 눈으로 보지 않았습니다. 질문 창과 진행 화면은 직접 조작으로 확인하지 않았습니다. 합성 중 다른 촬영이 막히는지는 확인하지 않았습니다.

## 앱 내부 파일 자동 삭제 (STORCLR1106, iPhone 11, 2026-11-06)

앱을 직접 연 지 3분 뒤 파일 목록을 비교했습니다: 5.83 GB → 0.08 GB. 측정 결과 폴더(Documents), 끝난 촬영 작업 폴더가 지워졌고, 남은 것은 iOS 캐시 40 MB와 로그 27 MB입니다. 사진 작업 폴더, Dual Aspect, AirPods 녹음은 이 기기에 없어 확인하지 못했습니다(iPhone 18에 있음).

## 번짐 LUT 4K30, 기기 표가 실시간 여부 결정 (iPhone 11, `IP11NIGHT1101/glow30`, 60초)

| LUT | 누락 프레임 | GPU p95 (ms) | 정지→저장 |
|---|---|---|---|
| Los Angeles | 4 | 14.1 | 1.9초 |
| Singapore | 3 | 13.9 | 1.9초 |
| Dubai | 5 | 13.9 | 1.8초 |
| Miami | 3 | 15.5 | 1.0초 |
| Kyoto | 2 | 12.4 | 0.9초 |
| Hanoi | 2 | 15.5 | 1.7초 |

모두 저장 완료, 표 NaN 기록 0건. 번짐 LUT를 4K30까지 실시간으로 두는 지금의 기기 표가 맞습니다. Los Angeles와 Kyoto는 로그에 실시간 준비 기록이 없었으나 저장 시간으로 보아 실시간으로 처리됐습니다(로그 누락으로 추정, 미확인).

## HDR 색 비교 (iPhone 11, `parity-hlg-ip11.json`, 219건 완료)

평균 ΔE 중앙값 0.24, 가장 큰 값 0.54(Porto), p99 50 초과 0건.

## 10분 연속 촬영 (iPhone 11, `IP11NIGHT1101/long11`, 쉬는 시간 없이 이어서)

| 촬영 | 결과 | 누락 프레임 | 정지→원본 저장 | 최대 발열 |
|---|---|---|---|---|
| Multi Camera 4K+4K, 원본만 | 파일 2개, 600.3초, 사진 앱 검증 통과 | 측정 안 됨 | 1.4초 | fair |
| Video 4K30 Hanoi 실시간 (뜨거운 상태) | 파일 1개, 600.2초, 검증 통과 | 3 / 18,052 | 2.1초 | serious |
| Video 4K30 Los Angeles 실시간 (뜨거운 상태) | 파일 1개, 600.1초, 검증 통과 | 3 / 18,051 | 2.1초 | serious |

표 NaN 기록 0건. 뜨거운 상태(serious)에서도 번짐 LUT 4K30 실시간이 10분 유지됐습니다.


## 식힌 상태 재측정 (iPhone 11, `IP11NIGHT1101/rerun11`, 2026-11-06, 항목 사이 3분 냉각)

`final11` 21개 + 촬영 중 내보내기 1개. 앱 `app-storclr2`(= `e304de5`).

| 항목 | 결과 | 누락 프레임 | 정지→원본 저장 | 최대 발열 |
|---|---|---|---|---|
| 4K30 60초 Copenhagen, Berlin, Seoul 각 3회 | 9/9 통과 | 0~4 | 1.5~1.7초 | 1 |
| 4K30 60초 Seoul + 가짜 얼굴 3회 | 3/3 통과, 요청 시간 전 정지 0회 | 2~3 | 1.4~1.7초 | 1 |
| 10분 Oslo 실시간 LUT | 통과 | 4 / 18,058 | 2.2초(전체 2.7초) | 1 |
| 10분 LUT 없음 | 통과 | 5 / 18,056 | 1.9초 | 0 |
| Dual Aspect 원본+처리본 | 통과(이전에는 녹화 안 됨) | 0 | 0.7초(전체 10.0초) | 0 |
| Multi Camera 처리본, LUT 원본+처리본 | 통과 | 측정 안 됨 | 1.6초, 2.0초 | 0 |
| 사진 100장 | 100/100 | - | - | 2 |
| 모드 전환 벤치(이전 `source_video` 실패) | 통과. 90회 그래프 준비 중앙값 0.80초, 최대 2.46초. 안정 미리보기 15회 중앙값 0.92초 | - | - | 2 |
| 세션 반복 200회 | 통과(앱 로그 `session_churn_stress_finished`: 200회, 렌즈 전환 66, 크래시 없음) | - | - | - |
| Multi Photo 2장 | 뜨거울 때(serious) 1장 찍고 시간 초과, 식힌 뒤 재실행 2/2 통과 | - | - | 0 |
| 촬영 중 내보내기 일시정지 | **측정 불가.** 4K30 LUT가 실시간으로 처리돼 일시정지할 내보내기가 생기지 않음. 4K60 16:9를 줘도 3024×4032 30 fps로 촬영됨(프로브 인자 문제로 추정, 미확인) | 3 | - | 1 |

- 얼굴 미리보기: Seoul 미리보기 인코딩 p95가 얼굴 있음 2.75 ms, 없음 0.63 ms. 프레임 누락은 늘지 않았습니다. 다른 얼굴 LUT는 측정하지 않았습니다.
- 세션 반복 결과는 화면 표시로만 나오므로 `-ShotGuideUITestLogTail`로 앱 로그 끝을 받아 확인했습니다(`fixchurn11/logtail/log-tail.jsonl`).

## 어두운 장면 ISO 3074 (iPhone 11, `IP11NIGHT1101/dark11b`, 4K30 16:9 30초, 실시간 LUT)

수동 노출 `-camera.pro.exposureMode manual -camera.pro.iso '<real>3074</real>' -camera.pro.shutter '<real>0.0333</real>'`. 숫자를 그냥 넘기면 문자열로 읽혀 ISO 100, 1/60로 찍힙니다(`dark11`, 이것도 5/5 통과).

| LUT (수정 전 NaN) | 결과 | 누락 프레임 | 정지→원본 저장 |
|---|---|---|---|
| Las Vegas | 통과 | 3 | 0.8초 |
| Oslo | 통과 | 3 | 1.2초 |
| Singapore | 통과 | 3 | 1.2초 |
| Zurich | 통과 | 3 | 0.7초 |
| Miami | 통과 | 3 | 0.7초 |

사진 앱 저장과 파일 검증 모두 통과, 거부(3302) 0건. 앱 설정에는 ISO 3074가 들어갔지만 기기가 포맷 최대 ISO로 잘랐는지는 로그로 확인하지 못했습니다. 저장본을 눈으로 보지 않았습니다.

## 전체 기능 점검 (ALL11BENCH1106, iPhone 11, 2026-11-06~07)

큐 `IP11NIGHT1101/all11a`(앱 `app-mpcomp`), `all11b`·`all11c`(앱 `app-all11b`, 프로브 인자 추가). 4K30 60초, Processed, 항목 사이 2분 냉각. 발열은 대부분 serious(2)였습니다.

| 항목 | 결과 | 누락 / 최대 간격 | 정지→원본 | 정지→전부 |
|---|---|---|---|---|
| Horizon + Action | 통과 | 5 / 200 ms | 1.00초 | 1.03초 |
| Horizon + Action + Berlin | 통과 | 7 / 267 ms | 1.31초 | 1.33초 |
| HUD + Horizon | 통과 | 1 / 67 ms | 0.93초 | 0.96초 |
| HUD + Horizon + Berlin | 통과 | 8 / 267 ms | 1.46초 | 1.97초 |
| Dual Aspect + Berlin, Processed | 통과 | 0 | 26.41초(첫 크롭) | 56.36초 |
| Dual Aspect + Berlin, 원본+처리본 | 통과 | 0 | 1.16초 | 57.82초 |
| HDR 요청, LUT 없음 | 저장 통과, 1,806프레임. **HDR 실제 적용은 미확인** | 5 / 133 ms | 0.99초 | 1.05초 |
| HDR 요청 + Berlin | 통과 | 1 / 67 ms | 1.76초 | 2.27초 |
| 초광각 + Berlin | 통과 | 2 / 100 ms | 1.45초 | 1.93초 |
| 망원 + Berlin | 통과 | 3 / 100 ms | 1.41초 | 1.89초 |
| 가로 + Berlin | 통과 | 1 / 67 ms | 1.47초 | 1.95초 |
| Berlin 강도 50% | 통과 | 4 / 133 ms | 1.46초 | 1.94초 |
| FHD 60 + Berlin | 통과 | 5 / 100 ms | 1.01초 | 1.60초 |
| 1080p 120 fps (Slow Motion) | 통과, 7,219프레임 | 19 / 100 ms | 0.66초 | 0.73초 |
| 1080p 240 fps (Slow Motion) | 통과, 14,434프레임 | 40 / 79 ms | 0.70초 | 0.76초 |
| 1초 간격 (Time-lapse) | 저장 0.59초. 프로브가 오디오를 기대해 실패 처리(간격 촬영은 오디오 없음) | 7 / 267 ms | 0.59초 | - |
| Brussels 4K30 | 원본 저장 후 마무리 질문, `keep_originals` | 0 | 0.95초 | - |
| Seoul 4K60 | 원본 저장 후 마무리 질문, `keep_originals` | 4 / 83 ms | 1.29초 | - |
| Horizon 사진 10장 | 10/10 | - | 첫 장 1.33초, 이후 0.77~0.82초 | - |
| Portrait 사진 10장 | 10/10 | - | 1.43~1.91초 | - |

- Slow Motion, Time-lapse는 별도 모드가 아니라 Video의 120/240 fps와 간격 촬영입니다(VIDSLOW924, VIDTLAP924). 11/4의 `unsupported`는 이 때문입니다. Portrait는 Photo의 인물 효과 토글이라 프로브가 `portraitEffectsAvailable`일 때 허용하게 고쳤습니다. Cinematic은 iPhone 11에 없습니다(`unsupported_mode`).
- LUT 없는 일반 촬영은 Processed에서도 원본 하나가 최종본이라 `-ShotGuideUITestRecordingNativeOutputOnly`로 판정합니다(`all11b`의 4건 실패는 프로브 기준 문제, `all11c`에서 재측정).
- Horizon + Action과 HUD + Horizon + Berlin에서 최대 간격 200~267 ms가 나왔습니다. 1회 측정이며 원인은 보지 않았습니다.
- 추가한 프로브 인자: `-ShotGuideUITestRecordingHDR`, `-ShotGuideUITestRecordingLens ultraWide|telephoto`, `-ShotGuideUITestRecordingLUTIntensity <0~1>`, `-ShotGuideUITestRecordingTimeLapseInterval <초>`. 가로 촬영은 `-ShotGuideUITestOrientation -ShotGuideUITestPhysicalOrientation landscapeLeft`.
- 아직 못 잰 것: Multi Camera·Dual Aspect 레이아웃(설정이 JSON 데이터라 인자로 못 넘김), 10비트, 실제 얼굴, AirPods·Enhanced Mic, RAW 사진, 저장본 육안 확인.

### C7 사진 설정 미리 준비 (PREPPH1106, `prep11-before`·`prep11-after`, 사진 10장 × 2회, 발열 serious)

| 앱 | 첫 장 정지→저장 | 2~10장 |
|---|---|---|
| 전 (`app-all11b`) | 1.53초, 1.45초 | 0.70~0.79초 |
| 후 (`app-prepph`) | 1.39초, 1.27초 | 0.69~0.84초 |

첫 장이 평균 0.16초(약 11%) 빨라졌고 나머지는 같습니다. 후 빌드에서만 `photo_settings_prepared prepared=true`가 2번 남았습니다(준비 1.8, 3.3 ms). 2회씩이라 표본이 적습니다.
