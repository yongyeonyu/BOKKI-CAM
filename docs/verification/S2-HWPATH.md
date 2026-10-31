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

## 2. iPhone 11 Pro A/B (같은 장면, 연속 측정, 순서 바꿔 2쌍)
- 방법: 같은 위치·장면에서 앱을 번갈아 설치하고 같은 매트릭스(BASELINE1101 §1 인자)를 연속 실행.
  - 1쌍(00:49–01:00): A 기준(`baseline-ShotGuide.app`, `4e5b584`) → B 변경(`after1`, `59a4202`).
  - 2쌍(02:10–02:22, 소크 뒤 10분 냉각): B2 변경(`after2`, `59936a0` = after1 + frameQueue QoS + 테스트 플래그 게이트) → A2 기준. 순서를 뒤집어 열 순서 편향을 상쇄.
  - 스크립트 `scratchpad/ab_ip11.sh`, `ab2_ip11.sh`; 산출물 `/private/tmp/SG2801-devlogs/S2HW/ab{,2}-{A,B}-matrix/run/*/measurements.json`, 진단 `…/camera-latest.jsonl`.
- 유효성: 네 실행 모두 `status=completed`, 실행 중 다른 앱 실행·장면 전환 없음, `requested_format`≠`format` 0건, 저장 자산 17개(쌍 안에서 해상도 구성 동일).
- 열: 1쌍 A는 nominal 위주, B는 처음부터 fair(B에 불리). 2쌍은 둘 다 fair, A2 끝에 serious.

| 항목 | 1쌍 A → B | 2쌍 A2 ← B2 | 두 쌍 모두 같은 방향? |
|---|---|---|---|
| 모드 전환 중앙값 | 668 → 602 ms | 675 → 638 ms | 예, −37~−66 ms |
| 모드 전환 p95 | 1,361 → 1,319 ms | 1,271 → 1,265 ms | 예(작음) |
| 첫 사진 셔터→보관함 | 2,365 → 2,200 ms | 1,426 → 1,383 ms | 예, −43~−165 ms |
| 사진 10장 중앙값 | 1,680 → 1,659 ms | 885 → 891 ms | 아니오(동일 수준) |
| Horizon on 콜백 처리 p95 | 9.75 → 8.38 ms | 10.13 → 8.75 ms | 예, −1.4 ms |
| 미리보기 60 s RSS off / on | 291/291 → 241/276 MB | 265/280 → 250/273 MB | 예, −7~−50 MB |
| 프로세스 peak RSS | 396.7 → 368.3 MB | 362.5 → 363.7 MB | **아니오** (1쌍만 −28 MB) |
| 렌즈 전환 중앙값 | 531 → 525 ms | 516 → 527 ms | 아니오(동일 수준) |
| 녹화 시작 중앙값 | 323 → 343 ms | 326 → 325 ms | 동일 수준 |
| 프레임 간격 p95 (off / on) | 33.4/33.3 → 33.4/33.3 | 33.4/33.3 → 33.4/33.3 | 동일 |
| 누락 프레임 (off / on) | 3/0 → 3/0 | 3/0 → 2/0 | 동일 |
| CPU 시간 / 60 s (off / on) | 25.0/31.0 → 25.0/30.6 s | 25.5/30.2 → 25.6/30.6 s | 동일 |

- H4 실행 근거: 변경 앱 진단 `gpu_kernel_warmup outcome=ready_5`(앱 시작 직후).
- 해석(보수적): 두 쌍에서 같은 방향으로 나온 것은 모드 전환 중앙값(−37~−66 ms), 첫 사진(−43~−165 ms), Horizon 콜백 p95(−1.4 ms), 미리보기 상주 메모리(−7~−50 MB)다. 프로세스 peak RSS 감소는 1쌍에서만 보여 효과로 주장하지 않는다. 각 항목 1회씩 측정이므로 수십 ms 차이는 잡음일 수 있다. 프레임 간격·드롭·CPU는 동일(품질·부하 회귀 없음).

## 3. 10분 녹화 소크 (변경 → 10분 냉각 → 기준)
- 명령: BASELINE1101 §2 인자(Video, 기본 포맷 4032×3024@30, 600 s, 1회). 산출물 `ab-B-soak/run/3EB57E54-…`, `ab-A-soak/run/33CE70B9-…`.
- 두 실행 모두 실행 중 다른 앱 실행·장면 전환·중단 이벤트 없음. 냉각 대기(01:25–01:47) 동안 다른 세션이 잠금을 지키며 같은 기기를 사용했다(그래서 A가 오히려 nominal에서 시작).
- 프로브 상태 `failed`는 둘 다 `Missing or reused Photos assets`(저장 자산 확인기의 기존 문제, ARCHHW1031 기준선과 같음). 녹화 자체는 둘 다 정상 마감·저장(`savedToPhotos=true`, `trackReadback=valid`).

| 항목 | A 기준 | B 변경 |
|---|---|---|
| 기록 길이 / 비디오 샘플 | 600.38 s / 18,008 | 600.30 s / 18,006 |
| 측정 FPS / 인코딩 크기 | 30.000 / 3024×4032 | 30.000 / 3024×4032 |
| 전달 프레임 / PTS 기준 누락 / PTS 역행 | 18,023 / 6 / 0 | 18,021 / 6 / 0 |
| 프레임 간격 p95 / 최대 | 33.4 / 133.3 ms | 33.4 / 133.3 ms |
| 콜백 처리 p95 | 3.5 ms | 3.5 ms |
| CPU 시간 (600 s) | 260.1 s | 259.1 s |
| peak RSS | 241.5 MB | 240.5 MB |
| 열 상태 | nominal → fair(약 90 s 후), serious 없음 | 시작부터 fair, serious 없음 |
| 녹화 시작 / 정지→idle / 정지→원본 저장 | 616 / 5,222 / 5,809 ms | 588 / 5,217 / 5,811 ms |
| 배터리 | 측정 불가(USB 충전) | 측정 불가 |

- 해석: 기본 Video 녹화는 네이티브 movie 경로라 S2 변경이 지나가지 않는다. 그래서 같은 값이 나온 것이 맞고, 회귀가 없다는 근거로만 쓴다.

## 4. 보류한 항목과 이유
### H5 — 호라이즌 `waitUntilCompleted`
- 기준선에서 Horizon on 4K30은 드롭 0, 콜백 p95 9.75 ms(33 ms 예산의 30%)다.
- 비동기화(완료 핸들러 + 최대 2프레임 in-flight)는 호출부 `CameraVideoDataMultiplexer.swift`(S3 소유)와 writer append 스레드까지 바꿔야 효과가 난다. S2 파일만 바꾸면 쓰이지 않는 코드가 된다.
- 초안 패치는 보관: `scratchpad/H5-async-draft.patch`. 4K60 Horizon에서 드롭이 확인되면 S3와 함께 적용하는 것을 제안한다.
- frameQueue QoS(`.userInitiated`)는 메인 세션의 소유권 예외 허가로 S2 브랜치 `59936a0`에 넣었다. S3도 같은 줄을 `4ea528c`에 넣었다(글자 그대로 같아 병합 시 동일 변경). 2쌍 B2에 포함되어 측정됨.
- `-ShotGuideUITestPiPGestures`는 `#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE`로 막았다(S3 요청). `-ShotGuideDebugPeaking`(`CameraAnalysisPreview.swift`)과 두 플래그의 `LaunchArguments.has(...)` 교체는 S3 브랜치의 `LaunchArguments.swift`가 필요해 병합 후 메인 세션 몫.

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
- 앱 단위 테스트(iPhone 18 Pro Max, `xcodebuild test -only-testing:` HorizonLockMetalRendererTests·HorizonLockTests·CameraProcessingTests·DeferredPhotoProcessingTests·RealtimePiPRecordingTests·RegionLUTTests): 249개 실행, 22개 skip, 실패 14개 테스트(22 failures, 8 unexpected) — **모두 CameraProcessingTests이며 기준 코드(`4e5b584`로 S2 파일만 되돌려 같은 기기에서 실행)에서도 똑같은 14개가 실패**한다(ACTPER1005 ×3, APPREF0908, ASPECT1020, HFR1020 ×3, MICRES1020, PORMAT1003 ×2, PhotoDepthNormalizer, RECICL1005, RESTART1020). S2 변경으로 새로 실패한 테스트는 없다. 나머지 5개 클래스는 전부 통과. 로그 `/private/tmp/SG2801-devlogs/S2HW/app-tests-18.log`, 기준 `app-tests-18-baseline.log`.

## 7. iPhone 18 Pro Max 스모크
- 변경 앱 설치 후 매트릭스: 모드 20/20, 렌즈 20/20, 미리보기 60 s ×2(off 1,796프레임·누락 4, on 1,801·누락 0), 사진 10장(8064×6048, 중앙값 3,333 ms) 통과. 녹화 단계에서 프로브 Task가 `CancellationError`로 끝남(원인 미확정, 같은 시간대 기기 파일 서비스가 멈춰 진단 로그를 못 가져옴). 산출물 `after-18-matrix/run/measurements.json`.
- 녹화 재확인(`-ShotGuideUITestPerformanceVideoOnly`): `completed`, 요청 4032×3024@30 = 적용, 저장본 3024×4032 10.08 s, 시작 180 ms, 정지→원본 저장 558 ms. 산출물 `after-18-video/run/42746FC2-…/measurements.json`.
- 18 Pro Max 기준선은 재지 않았으므로 18의 전후 비교는 없다(스모크만).

## 8. 검증하지 못한 것
- 배터리 감소(USB 충전 중).
- 멀티캠 PiP 녹화에서 H1/H3 효과(매트릭스는 단일 카메라 녹화만).
- Release(-O) 빌드 수치.
- 기존 실패 14개 테스트의 원인(S2 범위 밖, 기준 코드에서도 실패).
