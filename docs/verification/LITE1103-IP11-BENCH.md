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

- 실시간 합성은 iPhone 11 4K+4K에서 한 프레임도 렌더하지 못하고 시작 직후 실패로 끝납니다. 콜백 예산 64 MiB에 최대 62.3 MB가 잡혀, 첫 렌더 전에 예산이 찬 것으로 추정합니다. 원인은 코드 변경으로 확인하지 않았습니다.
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
