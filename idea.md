# 아이디어 목록 (LITE1103)

iPhone 11 Pro에서 검증한 뒤 남은 최적안 후보만 둡니다. 구현 여부는 사용자가 정하고(`test.md` 5절), 기기 확인·결정 대기는 `test.md`에 있습니다. 제외한 아이디어와 수치는 [`docs/verification/LITE1103-W0.md`](docs/verification/LITE1103-W0.md), 적용한 것의 수치는 [`docs/verification/LITE1103-IP11-BENCH.md`](docs/verification/LITE1103-IP11-BENCH.md)·[`LITE1103-IP18-BENCH.md`](docs/verification/LITE1103-IP18-BENCH.md). 저장본의 해상도, FPS, HDR, 비트레이트는 낮추지 않습니다(`CRITFL1005`). 메뉴 추가와 저장 규칙 변경은 사용자가 결정합니다(`UIMIN1017A`).

## 최적안 후보 (우선순위 순)

| 순위 | 후보 | 측정 근거 (iPhone 11) | 아직 모르는 것 |
|---|---|---|---|
| 1 | Dual Aspect에 실시간 LUT 쓰기 | 원본은 이미 먼저 저장됨(원본+처리본 1.16초). 남은 56~58초는 정지 뒤 LUT 약 27초 + 크롭 약 29초. 실시간 LUT는 `settings.mode == .video`에서만 켜짐 | 녹화 경로 변경 |
| 2 | Video+LUT의 LUT 설정을 Filter로 넘기기 | 원본 먼저 저장은 FINISH1105로 이미 동작(Brussels 4K30 0.95초, Seoul 4K60 1.29초 뒤 마무리 질문) | Filter가 설정을 읽는 기능이 없음 |

## 원할 때만 하는 후보

| 후보 | 측정 근거 | 판단 |
|---|---|---|
| 얼굴 처리 마스크 작게 (A5) | GPU 28.8초/60초, 얼굴 없음 약 9초. 프레임 유지, CPU 차이 없음 | 가짜 얼굴 기준. 실제 얼굴 발열 확인 뒤 판단 |

## 쓰지 않는 것

- 비공개 API: App Store 거부 위험.
- 무압축 저장: 4K30 10분 약 224 GB.
- 렌더 그래프, 큰 필터 라이브러리: 고정된 흐름이라 오히려 무거워짐.
- 자동 해상도·FPS 낮춤: `CRITFL1005`.
- RAW Cam 방식 모방: 방법이 공개되지 않음.
- ProRes RAW, HDR 저장 중 SDR 뷰파인더, Multi Camera 녹화 중 LUT 미리보기 끄기: 11/5 "하지 않음" 결정(`docs/shotguide-session-protocol.md`).
