# S2-HWPATH — 하드웨어 핫패스 (ARCHHW1031 Wave 1 + Wave 3 일부)

- 세션: S2 (`claude/s2-hw-paths-b4b6be`), 2026-10-31 ~ 2026-11-01.
- 기준선: [BASELINE1101.md](BASELINE1101.md) (main `4e5b584`).
- 품질 규칙: CRITFL1005 — 해상도·FPS·HDR·비트레이트·기능은 바꾸지 않았다. 바꾼 것은 GPU 객체 공유, 컴파일 시점, 복사 방식, 요청 객체 재사용뿐이다.

## 1. 변경 요약 (코드 ID `HWPATH-*`)

| ID | 상태 | 내용 | 파일 |
|---|---|---|---|
| H3 | 적용 | `CIContext(`/`MTLCreateSystemDefaultDevice()`/텍스처 캐시를 S1의 `CameraGPUResources`(ENGV2GPU01, `240068a` cherry-pick)로. 장치 1개·역할별 컨텍스트(`.realtime/.background/.software/.unmanagedColor`)·공용 텍스처 캐시. 기능별 command queue는 유지 | `CameraPreview`, `CameraAnalysisPreview`, `CameraLUTPreview`(2), `MultiPhotoPreview`, `HorizonLockFrameProcessor`, `HorizonLockMetalRenderer`, `CameraPhotoCaptureDelegate`, `CameraPhotoLUTRenderer`, `PortraitLightingRenderer`(4), `CameraLUTVideoProcessor`, `CameraDenoisedVideoProcessor`, `RideHUDVideoProcessor`, `DualAspectVideoProcessor`, `DualCapturePiPVideoProcessor`(2) |
| H4 | 적용 | 커널 라이브러리를 장치당 1번만 컴파일(single-flight), 이미 만든 파이프라인은 다른 컴파일을 기다리지 않음. `CameraSensorDriver.init`에서 `warmUpKernelsInBackground`(utility 큐, 프로세스당 1회) | `CameraMetalImageKernels.swift`, `CameraPreview.swift` |
| H6 | 적용 | 라이브 LUT 미리보기가 자기 `CameraPersonSegmentationSession`을 갖고 설정(품질·CPU)별 요청 1개를 프레임마다 재사용. 사진·Cinematic 처리 등 다른 호출은 기존처럼 매번 새 요청(세션 미전달). 요청이 사용 중이면 새 요청 | `CameraPersonMaskRenderer.swift`, `CameraLUTPreview.swift` |
| H1 | 부분 | 센서 드라이버 복사를 줄 단위 루프 → bytesPerRow가 같으면 plane당 memcpy 1회. 복사 자체는 유지(소비자가 프레임을 콜백 밖에서 보유: latest/recent 버퍼, LUT 5장, 분석 2장, 멀티캠 표시). 멀티캠 녹화 FIFO는 이미 plane 단위 1회 복사였다 | `CameraPreview.swift`, `MultiCameraRecordingFrameQueue.swift`(주석) |
| H2 | 부분 | 스코프는 이미 원본을 읽기 전용 잠금으로 직접 샘플링하고 있었다(문서의 "전체 복사"는 H1 드라이버 복사). 샘플 열 위치를 행마다가 아니라 1번만 계산 | `CameraAnalysisPreview.swift` |
| H5 | 보류(결정 필요) | 아래 §4 |  |
| H10 | 보류(결정 필요) | 아래 §4 |  |
| H7 | 분석만 | 아래 §5 |  |

## 2. iPhone 11 Pro A/B (같은 장면, 연속 측정)
- 방법: 같은 위치·장면에서 기준 앱(`baseline-ShotGuide.app`, `4e5b584`) 설치 → 매트릭스 → 변경 앱(`after1-ShotGuide.app`, `59a4202`) 설치 → 매트릭스. 스크립트 `scratchpad/ab_ip11.sh`, 산출물 `/private/tmp/SG2801-devlogs/S2HW/ab-{A,B}-matrix/`.
- 명령: BASELINE1101 §1과 같은 `-ShotGuideUITestPerformance …` 인자.
- 요청=적용: 두 실행 모두 `requested_format`과 `format` 불일치 0, 저장 자산 17개(3024×4032 15개, 2304×3074 2개)로 같다.
- 열: A는 nominal(0)로 시작해 끝에 fair, **B는 A 직후라 처음부터 fair(1)**, 끝에 serious(2). B에 불리한 조건이다.

| 항목 | A 기준 | B 변경 | 차이 |
|---|---|---|---|
| 프로세스 peak RSS | 396.7 MB | **368.3 MB** | −28.4 MB (−7.2%) |
| 미리보기 60 s RSS (Horizon off / on) | 291 / 291 MB | **241 / 276 MB** | −50 / −15 MB |
| 앱 시작 → 유효 미리보기 | 2,192 ms | 2,078 ms | −114 ms |
| 모드 전환 중앙값 / p95 / 최대 | 668 / 1,361 / 1,370 ms | 602 / 1,319 / 1,819 ms | 중앙값 −66 ms, 최대는 1회 튐 |
| 렌즈 전환 중앙값 | 531 ms | 525 ms | 동일 수준 |
| 첫 사진 셔터 → 보관함 | 2,365 ms | 2,200 ms | −165 ms |
| 사진 10장 중앙값 | 1,680 ms | 1,659 ms | 동일 수준 |
| 녹화 시작 중앙값 | 323 ms | 343 ms | 동일 수준 |
| 미리보기 프레임 간격 p95 (off / on) | 33.4 / 33.3 ms | 33.4 / 33.3 ms | 동일 |
| 누락 프레임 (off / on) | 3 / 0 | 3 / 0 | 동일 |
| Horizon on 콜백 처리 p95 | 9.75 ms | 8.38 ms | −1.4 ms |
| CPU 시간 / 60 s (off / on) | 25.0 / 31.0 s | 25.0 / 30.6 s | 동일 수준 |

- H4 실행 근거: 변경 앱 진단 `gpu_kernel_warmup outcome=ready_5`(앱 시작 직후, `ab-B-matrix/camera-latest.jsonl`).
- 해석: 확실한 효과는 메모리(공유 CIContext·텍스처 캐시)다. 시간 항목은 한 번씩만 잰 값이라 ±수십 ms는 잡음 범위로 본다. 프레임 간격·드롭·CPU는 변하지 않았다(품질 동일).

## 3. 10분 녹화 소크 (변경 → 냉각 → 기준)
(측정 중)

## 4. 보류한 항목과 이유
### H5 — 호라이즌 `waitUntilCompleted`
- 기준선에서 Horizon on 4K30은 드롭 0, 콜백 p95 9.75 ms(33 ms 예산의 30%)다.
- 비동기화(완료 핸들러 + 최대 2프레임 in-flight)는 호출부 `CameraVideoDataMultiplexer.swift`(S3 소유)와 writer append 스레드까지 바꿔야 효과가 난다. S2 파일만 바꾸면 쓰이지 않는 코드가 된다.
- 초안 패치는 보관: `scratchpad/H5-async-draft.patch`. 4K60 Horizon에서 드롭이 확인되면 S3와 함께 적용하는 것을 제안한다.
- frameQueue QoS(`.userInitiated`)는 S3에 정확한 줄과 함께 요청했다(S3 브랜치에서 적용).

### H10 — 멀티캠 세그먼트 교체
- 세그먼트 교체는 저장 압력 상태가 바뀔 때만 일어나고, CRITFL1005에 따라 비트레이트 축소는 fresh thermal/memory **critical**에서만 일어난다. 즉 이 경로는 기기가 가장 뜨거울 때만 탄다.
- "새 writer를 먼저 열고 옛 writer는 큐에서 마감"하는 방식은 그 순간 그 쪽에 인코더 세션을 하나 더 띄운다(A13은 `maximum_concurrent_encoders=2`, PiP 녹화는 이미 writer 2 + VT 1). 가장 뜨거운 순간에 인코더를 늘리는 것은 위험이 이득보다 크다고 판단해 되돌렸다.
- 강제 테스트 훅도 없어 기기 검증이 불가능하다. 초안: `scratchpad/H10-reorder-draft.swift`.
- 대안 제안(결정 필요): 옛 writer 마감 동안 해당 쪽 샘플을 작은 큐에 잠시 쌓아 두는 방식(인코더 추가 없음), 또는 현 방식 유지(지연은 `multicam_segment_rotation_wait`로 이미 기록됨).

## 5. H7 — 녹화 후 재인코딩 분석 (코드 변경 없음)
- 멀티캠 LUT + HUD: HUD가 켜지면 LUT 적용된 뒷카메라 파일을 다시 인코딩(2세대)하고, LUT 적용된 앞카메라 파일은 저장되지 않는다(메타데이터에 경로만). LUT와 HUD를 한 번에 처리하고 HUD일 때 앞카메라 LUT를 건너뛰면 테이크당 전체 해상도 디코드/인코드 2회를 줄일 수 있다(컨트롤러 = S3 소유).
- Dual Aspect: 크롭 2회 + LUT 2회 = 인코딩 4회 → 크롭 패스에 LUT를 넣으면 2회.
- 녹화 중 실시간 LUT: 현재 경로 없음. A13 4K30 SDR 전체 LUT는 위험 낮음~중간(추정), 4K60·HDR·지역 LUT·소프트웨어 조리개·멀티캠은 높음. 규칙대로 아이폰11에서 드롭이 나면 현 방식 유지.
- 측정 공백: LUT·HUD·Dual Aspect 내보내기는 시작/끝 진단 이벤트가 없다. 측정하려면 `*_export_completed`(duration_ms, 열 상태) 이벤트 추가가 먼저다.
- 확인 필요(CRITFL1005 의심, 미검증): 디노이즈 사본 writer에 비트레이트 키가 없고 32BGRA(8비트)로 읽는다 → HDR 원본이면 사본이 HDR을 잃을 수 있다.

## 6. 테스트
- `swift test --disable-sandbox` (`Packages/CameraQualityKit`): XCTest 89개 + Swift Testing 12개, 실패 0 (`/private/tmp/SG2801-devlogs/S2HW/pkg-quality-tests-full2.log`). 추가 테스트: `testConcurrentPipelineRequestsShareOneState`(H4), `testSegmentationSessionReusesItsRequestPerConfiguration`(H6). S1 `CameraGPUResourcesTests` 6개 통과.
- 앱 빌드: Debug, iPhone 11 Pro 대상 `** BUILD SUCCEEDED **` (`/private/tmp/SG2801-devlogs/S2-after-build.log`).
- 앱 단위 테스트(ShotGuideTests): (미실행 — §8)

## 7. iPhone 18 Pro Max 스모크
- 변경 앱 설치 후 매트릭스: 모드 20/20, 렌즈 20/20, 미리보기 60 s ×2(off 1,796프레임·누락 4, on 1,801·누락 0), 사진 10장(8064×6048, 중앙값 3,333 ms) 통과. 녹화 단계에서 프로브 Task가 `CancellationError`로 끝남(원인 미확정, 같은 시간대 기기 파일 서비스가 멈춰 진단 로그를 못 가져옴). 산출물 `after-18-matrix/run/measurements.json`.
- 녹화 재확인(`-ShotGuideUITestPerformanceVideoOnly`): `completed`, 요청 4032×3024@30 = 적용, 저장본 3024×4032 10.08 s, 시작 180 ms, 정지→원본 저장 558 ms. 산출물 `after-18-video/run/42746FC2-…/measurements.json`.
- 18 Pro Max 기준선은 재지 않았으므로 18의 전후 비교는 없다(스모크만).

## 8. 검증하지 못한 것
- 배터리 감소(USB 충전 중).
- 멀티캠 PiP 녹화에서 H1/H3 효과(매트릭스는 단일 카메라 녹화만).
- Release(-O) 빌드 수치.
- 앱 단위 테스트(ShotGuideTests) 기기 실행.
