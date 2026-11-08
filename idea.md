# 아이디어 목록 (LITE1103)

iPhone 11 Pro에서 검증한 뒤 남은 최적안 후보만 둡니다. 제외한 아이디어와 수치는 [`docs/verification/LITE1103-W0.md`](docs/verification/LITE1103-W0.md)의 "2026-11-04"에 있습니다. 저장본의 해상도, FPS, HDR, 비트레이트는 낮추지 않습니다(`CRITFL1005`). 메뉴 추가와 저장 규칙 변경은 사용자가 결정합니다(`UIMIN1017A`).

## 최적안 후보 (우선순위 순)

| 순위 | 후보 | 측정 근거 (iPhone 11) | 아직 모르는 것 |
|---|---|---|---|
| 1 | Dual Aspect에 실시간 LUT 쓰기 | 원본은 이미 먼저 저장됨(원본+처리본 1.16초). 남은 56~58초는 정지 뒤 LUT 약 27초 + 크롭 약 29초. 실시간 LUT는 `settings.mode == .video`에서만 켜짐 | 녹화 경로 변경. 구현 여부 사용자 결정 |
| 2 | Video+LUT의 LUT 설정을 Filter로 넘기기 | 원본 먼저 저장은 FINISH1105로 이미 동작(Brussels 4K30 0.95초, Seoul 4K60 1.29초 뒤 마무리 질문) | Filter가 설정을 읽는 기능이 없음 |

적용함(커밋 `9575242`, `e304de5`, `9642b0e`, 미커밋 PREPPH1106): Single Photo 설정 미리 준비(C7, 첫 장 1.49→1.33초), iPhone 11급 Multi Photo 합성 끄기, iPhone 11 실시간 LUT 4K30 전체(4K60은 정지 뒤 처리), iPhone 11 실시간 합성 끄기, 끝난 촬영 복사본 자동 정리(STORCLR1106), 오디오 미터 가볍게 그리기(A1, B6), 모션 센서 조건부 실행(B4), LUT 미리보기 Metal. 수치는 [`docs/verification/LITE1103-IP11-BENCH.md`](docs/verification/LITE1103-IP11-BENCH.md).

## 원할 때만 하는 후보

| 후보 | 측정 근거 | 판단 |
|---|---|---|
| Multi Camera 녹화 중 LUT 미리보기 끄기 | 10분 CPU: Berlin 395초, LUT 없음 138초 | 30분 저장은 켠 채로 통과. 뷰파인더가 바뀌므로 사용자 결정 |
| 얼굴 처리 마스크 작게 (A5) | GPU 28.8초/60초, 얼굴 없음 약 9초. 프레임 유지, CPU 차이 없음 | 가짜 얼굴 기준. 실제 얼굴 발열 확인 뒤 판단 |

## 사용자 결정

| # | 내용 |
|---|---|
| 신규 | Horizon 저장본이 4K 요청에도 1514×2018. 크롭 때문으로 보이나 원인 미확인 |
| A10, A11 | 표시 크기 상한, HDR 저장 중 SDR 뷰파인더 |
| D9, D11 | 합성본만 저장, 작은 창 카메라 낮은 해상도 |
| E4, E5, E6 | Apple Log, ProRes RAW, 렌즈 얼룩 감지 |

## iPhone 18 필요

| # | 내용 |
|---|---|
| 신규 | 최대 사양 30분 저장 |
| A9 | 수평계 디스플레이 링크 120 → 60 Hz. 수평계를 끈 차이는 60초당 CPU 0.2초뿐 |
| D2 | PiP 파일 원본 유지 |

D1(멀티카메라 실시간 합성)은 iPhone 18에서 10분 통과했습니다. 수치는 [`docs/verification/LITE1103-IP18-BENCH.md`](docs/verification/LITE1103-IP18-BENCH.md).

## 아직 검증 못 함 (iPhone 11)

| # | 내용 | 이유 |
|---|---|---|
| C4 | 작업 기록에 큐브 전체를 저장하지 않기 | 영상 작업 기록(`lutCube`)에 큐브 전체 포함 확인, Berlin 약 1.7 MB. 기록 쓰는 곳 31군데. 기기 기록 시간 미측정 |
| C5 | 시작 지연 | 시작 1.5~1.9초만 측정. C6은 APICAM1105에서 효과 없음(1553·2056·1908 ms 대 1574·1553·1555 ms)으로 끝남 |
| E2 | Bayer RAW 저장 | iPhone 11은 ProRAW 미지원이라 RAW 메뉴가 없음. Bayer RAW는 보정에서만 사용. 메뉴 추가라 사용자 결정 |
| E3, E7 | RAW 합성, `AVProVideoStorage` | 큰 작업 또는 ProRes 사용 시 |

## 쓰지 않는 것

- 비공개 API: App Store 거부 위험.
- 무압축 저장: 4K30 10분 약 224 GB.
- 렌더 그래프, 큰 필터 라이브러리: 고정된 흐름이라 오히려 무거워짐.
- 자동 해상도·FPS 낮춤: `CRITFL1005`.
- RAW Cam 방식 모방: 방법이 공개되지 않음.
