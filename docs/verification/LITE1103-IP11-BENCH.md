# LITE1103 iPhone 11 Pro 벤치마크 (2026-11-04)

기기: iPhone 11 Pro, iOS 27.2. Release + 프로브 빌드, 충전 중, 책상 위, 카메라 앞 장면 고정. 야외 발열과 배터리는 반영하지 않습니다. 저장 측정은 1회씩이고, 미리보기는 표에 적은 횟수입니다. 원본은 [`data/LITE1103-ip11/`](data/LITE1103-ip11/)에 있습니다.

## 상태

| 구분 | 내용 |
|---|---|
| 앱에 적용, 미커밋 | 오디오 미터 레이어 그리기, 모션 센서 조건부 실행, LUT 미리보기 Metal 경로 |
| 측정만, 기본값 꺼짐 | iPhone 11 실시간 LUT 저장 (`-camera.video.liveLUT YES`로 측정). 10분 측정 전 |
| 미구현 | 앱 내부 복사본 자동 정리 |

## 저장: Stop→모든 저장 완료 (60초 촬영, 4K)

| 조합 | 개선 전 (Stop 후 렌더) | 개선 후 (실시간 LUT) | 실시간 적용 프레임 / 누락 | 최대 발열 |
|---|---|---|---|---|
| Video + Berlin | 41.0초 | 1.85초 | 1,808 / 0 | 0 |
| Video + Hanoi | 측정 안 함 | 5.63초 | 1,826 / 0 | 0 |
| Video + Miami | 측정 안 함 | 1.15초 | 1,810 / 0 | 1 |
| 16:9 + Berlin | 측정 안 함 | 1.74초 | 1,808 / 0 | 1 |
| 16:9 + Hanoi | 측정 안 함 | 3.07초 | 1,808 / 0 | 1 |
| Action + Berlin | 측정 안 함 | 1.89초 | 1,808 / 0 | 0 |
| Horizon + Berlin | 25.6초 | 2.19초 | 1,810 / 0 | 0 |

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
- 지난 기록에서 iPhone 11 10분 실시간 LUT는 뜨거운 상태, Hanoi로 18,000프레임 중 6,158프레임이 밀렸습니다. 60초 결과로 장시간 안전을 말할 수 없습니다.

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

**무효 처리:** `-ci` 조건은 스위치 버그(`"NO"` 문자열을 Bool로 읽어 항상 Metal)로 비교가 되지 않아 원본에서 뺐습니다. 같은 이유로 Metal과 Core Image의 색 비교는 아직 안 됐습니다.

## 측정 안 한 조합 (iPhone 11)

| 묶음 | 조합 | 이유 |
|---|---|---|
| Multi Camera | 60초 LUT 없음, Berlin 원본, Berlin 실시간 합성, HUD 실시간 합성, Horizon | 여유 공간 부족으로 건너뜀 |
| Dual Aspect | 저장 LUT 없음, 저장 Berlin | 여유 공간 부족 |
| Video | HUD + Berlin | 여유 공간 부족 |
| 장시간 | 실시간 LUT 10분 (Berlin, Hanoi, 식은 상태) | 여유 공간 필요 |
| Multi Camera 레이아웃 | PiP 외 speaker, equalSplit | 큐에 없음 |
| Dual Aspect 레이아웃 | portraitOnTop, landscapeOnTop 구분 | 큐에 없음 |
| Video 형식 | 4K60, FHD30·60, 10비트, HDR | 큐에 없음 |
| Video 렌즈·방향 | 전면, 초광각, 망원, 가로 촬영 | 큐에 없음 |
| LUT | 강도 50%, 실제 얼굴, 그 외 스타일 LUT | 큐에 없음 |
| 오디오 | AirPods, Enhanced Mic, 외부 마이크 | 장치 또는 수동 연결 필요 |
| 다른 모드 | Slow Motion, Time-lapse, Creator, Multi Photo, Portrait | 큐에 없음 |
| 사진 | LUT 없음, 스탬프, RAW, 연속 촬영, 수평 사진 | 이번 큐에 없음 |
| 조합 | Horizon + Action, HUD + Horizon, LUT + HUD + Horizon | 큐에 없음 |

Cinematic 영상의 iPhone 11 지원 여부는 이번에 확인하지 않았습니다.

## 재현

```bash
./build/validation/LITE1103/combo.sh combo1104
```

```bash
python3 -I Scripts/lite_w0_measure.py 00008030-001628201AD2802E <out> 3 video-nolut,video-leveloff,video-berlin,multicam
```

`build/validation/`은 커밋되지 않으므로 큐 정의는 `data/LITE1103-ip11/combo1104.queue.json`에 함께 둡니다.
