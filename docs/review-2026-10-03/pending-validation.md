# 이전 미완료 요청 원문 — FINREV1003 (2026-10-03)

`temp.md`의 오래된 미완료 요청은 삭제하지 않고 이 문서에 보존했습니다. 아래 원문은 각 요청 당시의 상태이며 현재 실행 지시가 아닙니다. 현재 우선순위·배포 상태는 [development-status.md](../development-status.md), 최근 검증은 [test.md](../../test.md)를 따릅니다.

파노라마·공간 카메라·심박수/Apple HealthKit은 사용자 지시로 제거되었습니다. 관련 이전 요청은 배경 자료이며 기능을 재추가하지 않습니다. 접근 주기 진동(BUBHAP1003)은 중앙 진동만 남기는 BUBCTR1003으로 대체되었습니다. 완료·폐지·미확인 상태를 과거 표현만 보고 바꾸지 마세요.

## ALLTMP0002 — 승인된 통합 실행 (2026-09-27)
- P0: SAVE270001/QUEUE27001 사진·영상 및 기존 대기분 원본 먼저 저장, Current Status 큐/실패 재시도.
- P1: BLUR27001 수평 Video 자동노출 선명도 우선, HZFAST2701 실제 회전 검증, 강화 마이크 포맷 충돌 선택, LVHAP27001 촬영 대기만 진동.
- P2: 전체 기능·두 기기 회귀/IP11OPT001 성능. 전 게이트 통과 후 Release/main push/TestFlight 그룹·테스터 readback.
- 원본·기존 사용자 변경 보존. 고정 build/dd-device, 직렬 기기 테스트. 시작시 상태표 docs/alltmp0002-validation-matrix.md 참조.
- 과거 기록 정정: Metal 완료 동기화는 이미 구현됨(누락 가설 폐기). Wide 고정은 초광각 기본 선택으로 대체됨. 앱타깃 CLI 빌드 가능. 해당 과거 문단은 당시 이력이며 현 수정 지시가 아님.
- 원본+보정본 저장 정책은 사진·영상 새 촬영과 기존 미완료 모두 적용. 큐는 Current Status 하단, 실패 재시도만 허용.

현재 코드·기기 결과는 `test.md`, 구조는 `docs/camera-package-architecture.md`, 실행 명령은 `docs/development-validation.md`를 기준으로 한다. 이 파일에는 통과 증거가 부족한 항목만 둔다. 완료된 구현·검증 기록은 `test.md`와 Git 이력에 남긴다. 새 요청은 ID와 원인·해결·검증 기준을 먼저 여기에 기록한다.

> **빌드 검증 정정(2026-09-26)**: ShotGuide 앱타깃 CLI 빌드는 매크로 결함으로 막혀 있다는 종전 기록은 **틀렸다**. TaptionPlan과 동일하게 `xcodebuild build -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath <고정경로> -skipPackagePluginValidation OTHER_SWIFT_FLAGS="-Xfrontend -disable-sandbox"`로 **이 세션에서 앱타깃 컴파일 검증 가능**(BUILD SUCCEEDED 확인). 이 발견으로 이번 세션 5커밋(WHTSCR926B·HZLROT926A·VIDBLK926C·DEVLOG926A·HZFMT926D)이 전부 함께 컴파일 검증됨. HZFMT926D(5b7f4c1)는 type-check timeout 실제 결함이 있어 f451005로 수정·재빌드 통과. **주의**: 컴파일 검증 ≠ 실기기 검증. 카메라 하드웨어 동작·저장 MOV luma·크래시 재현·방향은 여전히 실기기 GUI 설치 필요.

### VIDBLK926C — iPhone 11 Pro 수평고정 녹화 검은 화면 + 수평 반응 지연 (build 90940, A13)
- 증상(대표님): iPhone 11 Pro 가로모드에서 수평고정은 되지만 (1) 수평 유지 실시간 반응이 늦음, (2) 녹화 결과가 검은 화면만 나옴.
- 진단(11 Pro 로그 `camera-latest.jsonl`, device_model=iPhone12,3): **라이브 프리뷰는 정상**(`horizon_lock_frame_path` frames_rendered=31/31, metal_render≈1.5~2.9ms, nil_render_failed=0, metal_fallbacks=0). 그러나 녹화 종료 후 `video_denoise_started width=818 height=614`(horizon crop된 저해상도)에서 **`video_denoise_render_failed` 발생** → 검은 프레임 저장 의심. `horizon_lock_format_downgraded` 9회(A13 포맷 반복 다운그레이드) + `lut_preview_render_failure` 20회. `recording_track_readback`은 `video_decode=true`지만 실제 luma 미확인(디코드 가능≠유효 픽셀).
- 원인 **확정**(검은 MOV 판독 `ShotGuide-053c5c817199dac02c5f-video-0-denoise.MOV`): 818×614 HEVC 303프레임, 오디오 정상(pcm 501440샘플), 그러나 **비디오 픽셀 전부 0(meangray=0, 육안 순수 검정)**. 디코드는 되나(blackdetect 미검출) 렌더 출력이 비어 있음. 즉 수평고정 녹화 denoise 후처리 재인코딩이 A13에서 **검은 프레임 출력** → 이 파생본이 저장돼 검은 영상. `video_denoise_render_failed`와 일치. 흰 화면 시작 멈춤도 이 무거운 후처리 저장 실패/지연이 같은 뿌리(A13 렌더 리소스 부족).
- 해결방안: 후처리 렌더 실패 OR 출력이 검은 프레임일 때 **원본 native MOV로 폴백 저장**(파생본 폐기). 저사양 tier에선 수평고정 후처리 자체를 건너뛰고 native 저장 옵션도 검토. 원본 폴백이 최소침습.
- 구현(커밋 `38d8b4a`): `CameraDenoisedVideoProcessor`에 렌더 후 `isEffectivelyBlack`(AVAssetImageGenerator 3프레임 + CIAreaAverage luma) 검사 추가 → 검으면 throw(`video_denoise_black_output_rejected`). 즉시저장 경로는 기존 catch가 원본 유지, deferred 경로도 catch 추가해 source 유지(`video_denoise_stage_skipped_keeping_source`), CancellationError는 rethrow. swift parse 통과.
- **재확정(14:41 로그 + 첨부 MOV)**: VIDBLK926C 폴백은 실기기에서 작동함(`video_denoise_black_output_rejected`+`_skipped_keeping_source` 기록됨). 그러나 폴백된 **원본(HorizonLockRecorder native, `-denoise` 없음)도 검음**(818×614 h264 871프레임 전부 luma=0). recorder는 `written_video_frames=871 dropped=0`, frame_path는 `frames_rendered=31/31 nil_render_failed=0 metal_fallbacks=0`으로 **정상 보고**하는데 픽셀은 검정 → 당시 GPU-CPU 동기화 누락을 추정했으나 코드의 `commit()+waitUntilCompleted()+status==.completed` 확인으로 폐기했습니다. 검은 원본 판독 증거는 유효하되 동기화 누락이 원인이라는 결론은 아닙니다. 프리뷰는 별개 경로라 정상. VIDBLK926C 후처리 폴백으로는 못 잡음(recorder 원본이 검음).
- 현 검증 기준: 이미 존재하는 Metal 완료 대기를 중복 추가하지 않습니다. 최신 HZBLACK001 회전·크롭 경로와 실제 Photos 원본/보정본의 픽셀·PTS를 대조하며, 실패 시 필요한 입력/출력 픽셀 계측으로 재진단합니다.
- **구현(커밋 `ee69b58`, 대표님 승인: A13 native 저장)**: `HorizonLockFrameProcessor`에 `forcePassthrough` 플래그+setter 추가, `process()`가 set 시 raw 프레임 그대로 반환(leveling 렌더 생략). `configureHorizonLockProcessor`에서 resource plan이 `.expensiveProcessing` 불허(저사양)면 `setForcePassthrough(true)`+`horizon_lock_forced_passthrough_low_tier` 기록. A13은 검은 영상 대신 native(비-leveling) 유효 영상 저장, 고사양은 leveling 유지. Metal/그래프 재작성 없음. swift parse 통과. **실기기 검증 대기**(11 Pro 수평고정 녹화가 native 유효영상으로 저장되는지). 이 A13 폴백은 과거 구현 이력이며 현재는 실제 수평 보정 경로로 대체되었습니다. 당시 결과를 현재 구현의 통과로 사용하지 않습니다.

### HZFMT926D — 수평고정 시 지원 해상도만 표시 + 최대 해상도 고정 + Wide 카메라 전환 (요청 2026-09-26)
- 요청(대표님): 수평고정을 누르면 (1) 수평고정을 지원하는 해상도만 표시, (2) 그 중 최대 해상도로 고정, (3) Wide 카메라로 전환.
- 현황(14:41 로그): 이미 Wide 사용 중이나 렌즈가 Triple→Wide→UltraWide로 오락가락. 수평고정 preflight는 30fps만. `horizon_lock_format_downgraded` 다수 = 지원 안 되는 포맷 요청 후 다운그레이드.
- 현재 승인 정책: HZUWDF0001/HZ43LOCK01로 대체. 수평고정 ON 시 지원 초광각을 기본 선택하고, 4:3 및 최고 지원 해상도→그 해상도의 최대 FPS를 선택합니다. 이후 사용자의 렌즈·해상도·FPS 변경을 허용합니다.
- 검증 기준: 현재 승인 정책의 초광각 기본값·지원 해상도 목록·최대 포맷 선택과 이후 수동 변경을 실제 기기에서 확인합니다. 영구 Wide 고정은 검증 기준에서 제외합니다.
- 검증 기준: 11 Pro 가로 수평고정 녹화 시 저장 MOV가 검지 않고(실제 luma>0) 수평 유지, 후처리 실패 시 **원본(native) 반환 폴백**으로라도 유효 영상 저장. 반응 지연은 저사양 tier에서 수평 처리 cadence/포맷 안정화.
- 참고: VIDASPCROP925(녹화종후 후처리) 계열. blind 수정 금지(라이브/후처리 파이프라인). 검증가능 세션 착수.

### WHTSCR926B — iPhone 11 Pro 재시작 시 흰 화면 멈춤 (build 90940, A13)
- 증상(사용자): iPhone 11 Pro에서 앱 종료 후 재시작하면 흰 화면에서 진행 안 됨.
- 진단(11 Pro 로그 `camera-latest.jsonl`, PID 673 생존 = 크래시 아님 hang): cold launch가 이전 모드 **multiPhoto**(3카메라 합성, 무거움)로 복원됨. `lut_preview_render_failure {reason: render_resources_unavailable}` 반복 — A13 GPU/메모리 여유 부족으로 LUT/processed 프리뷰 렌더 리소스 할당 실패. 이후 `capture_resources_reset`/`single_session_recreated_after_reset` churn만 반복하며 라이브 프리뷰 프레임에 도달 못 함 → 흰 화면.
- 원인 가설: 단일카메라 경로엔 `lutPreviewRendererFailed → nativePreview` 폴백(`ShotGuideCameraView.swift:1122`)이 있으나 **multiPhoto 합성 프리뷰 경로엔 동등 폴백이 없어** 렌더 실패 시 영구 백지. 저사양(A13) 냉시작 + 무거운 모드 복원 조합.
- 해결방안(설계): (1) 렌더 리소스 실패 시 multiPhoto/processed 경로도 native 프리뷰로 폴백하거나, (2) 저사양 기기 냉시작 시 무거운 모드(multiPhoto/dualAspect) 대신 안전 모드(photo/video)로 복원 후 사용자가 재선택, (3) render_resources_unavailable 재시도 백오프. blind 수정 금지 — 라이브 그래프/프리뷰 경로라 회귀 위험. 검증 가능 세션에서 착수.
- 구현(커밋 `ff75d85`, `CameraCaptureController.swift`): (2)+(1) 채택. 냉시작 시 복원 모드가 multicam/multiPhoto인데 resource plan이 해당 feature 불허면 Photo로 다운그레이드(`camera_launch_heavy_mode_downgraded`). recovery 소진 시 blank 전 Photo 안전모드로 1회 폴백(`camera_graph_recovery_safe_mode_fallback`, one-shot guard). UI/그래프 재작성 없음, 기존 resource-plan/recovery 재사용. swift parse 통과. **실기기 검증 대기**(11 Pro multiPhoto 종료→재시작→Photo 폴백/다운그레이드 확인, GUI 빌드 필요).
- 검증 기준: 11 Pro에서 multiPhoto 상태로 종료 후 재시작해도 흰 화면 없이 프리뷰 표시(폴백이든 안전모드든). 저장·모드전환 정상.

### HZLROT926A — 가로에서 수평고정 켜면 프리뷰가 세로로 회전 (build 90940)
- 증상(사용자 확정): 폰을 **가로로 눕힌 상태**에서 수평고정(360 lock) 아이콘을 누르면, 서 있어야 할 프리뷰가 오히려 **세로 방향으로 회전**됨. 스크린샷: 수평고정 OFF(IMG_0001, 3024×4032)는 가로 물리방향대로 프리뷰가 기울어져 정상; ON(IMG_0002, 1080×1920, 360 lock 원+크로스헤어 활성)에서 방향이 틀어짐.
- 원인 **확정**(90940 로그 `ShotGuideLogs-20260926-140808.jsonl`): 기기 방향 감지는 정상(`camera_physical_orientation_changed landscapeLeft` 다수). 그러나 horizon ON(route=`processedFrames`)일 때 `single_preview_display_rotation`이 항상 `angle=0.0`(`videoPreviewDisplayRotation{0}` 하드코딩, `ShotGuideCameraView.swift:1130`). horizon OFF의 nativePreview 경로는 캡처 연결각이 물리방향을 처리하지만, horizon ON의 processed 경로는 그 보정이 없고 뷰 회전도 0이라, 중력 기준 leveling된 프레임이 **세로 방향 그대로** 그려짐 → 가로 물리방향과 불일치. HZVIEW9321에서 주려던 물리 회전이 PVFIX932A1/934A1의 `=0`과 상호작용하며 processed 경로에서 사라진 회귀.
- 부가 관측: Portrait 잠금 UI(LANDSC927A) 때문에 방향이 landscapeLeft↔portrait로 진동(240→262 등). display rotation은 물리 방향을 써야 하며 interface 잠금과 무관해야 함.
- 검증 기준: 폰을 가로(landscape left/right)로 눕힌 상태에서 수평고정 ON 시 프리뷰가 **가로 수평을 유지**(세로로 튀지 않음), OFF↔ON 왕복·portrait↔landscape 전환에서도 방향 일관. 저장 MOV 방향도 확인.
- 구현(커밋 `102c393`, `ShotGuideCameraView.swift`): `videoPreviewDisplayRotation`을 Video+수평고정ON+processedFrames 경로에서만 `cameraContentRotationDegrees`(물리 방향각) 반환하도록 변경. native 경로는 0 유지(연결각이 물리방향 처리, 934A1). 공유 displayRotation이 sourceSize swap·readback·tap-focus 역매핑까지 일관. swift parse 통과. **실기기 검증 대기**(가로에서 수평고정 ON 시 세로로 안 튀는지, GUI 빌드 필요).

### VIDCOL936A — Video 4224×3024의 회색·저대비 미리보기
- 원인(조사): 새 사진의 Video는 4224×3024에서 검은 부분이 회색으로 들뜨며 Cinematic은 3840×2160 폴백에서 정상에 가깝다. 기존 18:07 90934 로그에서도 4224×3024 적용 직후 SDR 색공간 적용 기록만 빠진다. `applyColorSpace`는 지원 목록이 비어 있지 않아도 sRGB/P3/HLG와 교집합이 없으면 아무 진단 없이 반환한다. Log 전용 포맷이 정상 Video 후보에 섞이는 가능성을 확인 중이다.
- 해결(90936 코드 적용): 일반 Video의 최대값을 표준 색공간으로 출력 가능한 포맷 안에서 선택하고, 실제 네이티브 포맷 선택·두 해상도 메뉴·1x 기본값이 같은 색 호환성 기준을 사용한다. 같은 해상도의 호환 포맷은 유지하며, 비호환 고해상도는 제외한다. 지원 색공간·픽셀 타입·실제 적용 색공간과 비호환 반환을 기록한다.
- 검증 결과(실기기 대기): 집중 시뮬레이터 테스트 3/3과 90936 Release 아카이브·업로드·ASC VALID·`ShotGuide Internal` 그룹 포함 및 테스터 1명 `INSTALLED` API 조회가 통과했다. ASC 웹은 로그인 실패 상태라 테스터 화면 노출을 확인하지 못했다. 일반 Video HDR off의 실제 선택 포맷과 같은 장면의 미리보기·저장 MOV 검은색·대비는 iPhone에서 확인해야 한다. 기존 90934 로그만으로 새 사진의 실제 Log 색공간을 확정하지 않는다. 증거는 `test.md`, `build/validation/VIDCOL936A/`, `build/validation/TF90936A01/`.

### VIDMAX935A — 90934 로그의 수평 고정 포맷 거절과 Video 기본값 (실기기 검증 대기)
- 원인: 18:07 iCloud 90934 로그에서 1x 고해상도 4224×3024/30·60 및 4032×3024/30 선택 뒤 Horizon Lock 사전 검사가 반복 거절됐다. 새 Video 진입값은 렌즈 automatic·해상도 automatic·FPS 0으로 남고, 첫 진입 후보는 해상도보다 FPS를 우선 선택한다.
- 해결(코드 적용): 첫 Video 진입 시 실제 1x 물리 Wide 렌즈에서 최고 픽셀 해상도와 그 포맷의 최고 FPS를 명시 선택한다. 수평 고정 활성화 때 해당 포맷이 하드웨어 예산상 불가능하면 지원되는 1080p/30으로 전환하고, 해제 시 원래 포맷을 복원한다. 해상도별 FPS 메뉴도 해당 조합만 제시한다.
- 검증 결과(일부 완료): 집중 시뮬레이터 테스트와 90935 Release 아카이브·ASC VALID·`ShotGuide Internal` 그룹 목록 포함·그룹 테스터 1명 `INSTALLED` API 조회가 통과했다. ASC 웹은 `authResult=FAILED` 로그인 화면이라 테스터 화면 노출은 확인하지 못했다. 실기기에서 첫 Video 1x 및 최고 지원 해상도/FPS 실제 포맷 readback과 Auto·0·`-` 부재, Horizon ON 1080p/30 녹화·MOV 재생과 OFF 원래 포맷 복원을 확인해야 한다. 빌드만으로 기능 통과 처리하지 않는다. 증거는 `test.md` 및 `build/validation/VIDMAX935A/`, `build/validation/TF90935A01/`.

### TF90926A01 — 녹화 복구·세션 크래시 수정 원격 검증 빌드
- 원인: 90925는 Horizon Lock 오류 복구 뒤 `busy=true`가 남아 일반 Video 셔터가 비활성화됐고, 반복 세션 교체 뒤 AVFoundation의 output detach 중 SIGABRT가 재발했다.
- 해결: 복구 완료 시 busy를 해제하고 관측된 고해상도 Horizon Lock 그래프 오류 조합을 사전 거절한다. iOS 27에서는 제거된 세션의 최종 dealloc을 프로세스 수명 동안 미뤄 detach 경합을 피한다. 90926 빌드를 아카이브·업로드·내부 그룹에 연결한다.
- 검증 기준(테스터 화면·실기기 대기): Release 서명 아카이브, ASC VALID, `ShotGuide Internal` 그룹 빌드 목록 90926 포함, 그룹 테스터 1명 `INSTALLED`까지 API readback했다. ASC Chrome이 `authResult=FAILED` 로그인 화면에 있어 테스터 화면 노출은 미확인이다. 사용자가 90926에서 Horizon Off 일반 Video 시작·종료·MOV 재생, 반복 전환 후 크래시 여부를 실기기로 확인한다. 빌드·업로드만으로 실기기 기능 통과 처리하지 않는다.

### TF90927A01 — Auto Horizon·첫 셔터 경합 수정 원격 검증 빌드
- 원인: 90926 Auto Video `frameRate=0`을 Horizon Lock이 잘못 거절했고, 백그라운드 복귀 중 그래프 준비 전에 셔터를 누르면 코디네이터 오류 5가 났다.
- 해결: Auto Horizon은 1080p/30 포맷을 선택하고 준비 전 셔터를 비활성화한다. 90927 아카이브·업로드·내부 그룹 연결을 진행한다.
- 검증 기준(테스터 화면·실기기 대기): ASC VALID, `ShotGuide Internal` 그룹 목록 90927 포함, 그룹 테스터 1명 `INSTALLED`까지 API readback했다. ASC Chrome 로그인 실패로 테스터 화면 노출은 미확인이다. 사용자 실기기에서 Auto Horizon 전환, 일반 녹화 첫 시도, MOV 재생을 확인한다.

### TF90928A01 — 세로 고정 UI 원격 검증 빌드
- 원인: 90927은 iPhone 창을 가로로 회전시켜 카메라 컨트롤 위치가 바뀌었다. 사용자는 Apple 기본 카메라처럼 세로 UI 배치를 유지하고 가로로 들 때 아이콘과 녹화 버튼 안의 모드 텍스트만 돌리도록 범위를 확정했다. 이전 회전 로그는 사용자의 기기 회전 잠금 상태에서 수집됐으므로 가로 동작 판정에서 제외한다.
- 해결: iPhone 창 지원 방향을 Portrait로 한정하고 기존 물리 방향 기반 아이콘·셔터 모드 텍스트 회전을 유지한다. 누락된 리소스 상태 아이콘 회전만 추가한다. 타이머·상태·포맷 텍스트는 회전시키지 않는다. Horizon 포맷 변경은 이번 빌드에서 제외한다.
- 검증 기준(일부 완료): 90928 ASC VALID와 `ShotGuide Internal` 그룹 빌드 목록 포함은 확인했다. 그룹 테스터 1명 `INSTALLED` 상태도 API로 읽었다. ASC 웹 로그인이 실패해 테스터 화면의 90928 노출은 미확인이다. 회전 잠금을 푼 실제 iPhone에서 세로→가로 양쪽→세로 복귀 시 컨트롤 위치는 고정되고 아이콘·셔터 모드 텍스트만 돌며, 미리보기 프레임 위치가 유지되어야 한다.

### PVROT929A1 — 고정 UI에서 일반 Video 미리보기 영상 방향
- 원인(90928 실기기 사진): 가로로 들면 아이콘과 셔터 모드 글자는 돌지만 미리보기 영상은 세로 기준 그대로다. 같은 피사체의 두 번째 세로 사진이 정상 방향이다. 일반 Video 미리보기는 물리 방향 대신 previewLayer 없는 센서 회전 코디네이터의 capture 각도를 우선 사용했다.
- 해결(코드 적용): 일반 Video·Horizon Lock Off·자동 방향에서만 미리보기 target 각도를 물리 기기 방향(세로 90°, 가로 양방향 0°/180°)으로 계산한다. UI 배치, 녹화 출력 회전, 수평고정 회전은 변경하지 않는다.
- 검증 결과(실패): 90929·90930 사용자 사진에서 가로 영상이 여전히 돌아가지 않았다. iCloud `ShotGuideLogs-20260925-163448.jsonl`의 90929 구간은 물리 방향 `landscapeLeft`, 미리보기 target/connection 모두 0°를 기록한다. 각도 명령은 도달했지만 실제 화면 영상 회전은 실패했다. 다음 `PVVIEW931A`에서 표시 뷰 변환을 별도 적용한다.

### TF90929A01 — 일반 Video 미리보기 방향 원격 검증 빌드
- 원인: 사용자가 밖에서 실기기를 직접 검사하고 있으며 90928 미리보기 방향 오류가 사진으로 확인됐다.
- 해결(진행 중): PVROT929A1만 포함한 90929를 아카이브·업로드하고 `ShotGuide Internal` 그룹에 연결한다.
- 검증 기준(일부 완료): ASC 90929 VALID, `ShotGuide Internal` 그룹 빌드 목록 포함 및 그룹 테스터 1명 `INSTALLED` API readback 완료. ASC 웹 로그인 실패로 테스터 화면 노출은 미확인이다. 사용자 실기기에서 세로·양쪽 가로 미리보기 방향과 탭 초점 위치를 확인한다.

### FLIPTX930A — 카메라 회전 버튼 뒤 모드 텍스트 겹침
- 원인: 모드 선택 줄의 오른쪽 항목이 하단 오른쪽 카메라 회전 버튼과 같은 좌표에 그려져 글자가 버튼 뒤로 보인다.
- 해결(진행 중): 모드 항목이 카메라 회전 버튼 영역에 겹치면 해당 항목 텍스트 전체를 숨긴다. 버튼·모드 줄 위치는 유지한다.
- 검증 기준: 회전 버튼 뒤 모드 글자가 보이지 않고, 옆의 겹치지 않는 모드 이름·셔터 버튼 글자는 표시된다. 모드 스와이프와 회전 버튼 탭은 유지된다.

### TF90930A01 — 하단 버튼 겹침 수정 원격 검증 빌드
- 원인: 사용자 실기기 사진에서 카메라 회전 버튼 뒤 글자 겹침이 확인됐다.
- 해결(진행 중): UI 표시 조건만 수정한 90930을 아카이브·업로드하고 `ShotGuide Internal` 그룹에 연결한다.
- 검증 기준(일부 완료): ASC 90930 VALID, 그룹 빌드 목록 포함, 그룹 테스터 1명 `INSTALLED` 상태 API readback 완료. ASC 웹 로그인 실패로 테스터 화면 노출은 미확인이다. 사용자 실기기에서 글자 숨김과 회전 버튼·모드 스와이프 조작을 확인한다.

### PVVIEW931A — 일반 Video 미리보기 표시 뷰 회전
- 원인(로그·사진 확정): 90929 가로 전환 때 `camera_physical_orientation_changed=landscapeLeft`, `camera_orientation_applied=landscapeRight/0°`, `single_preview_layer_readback`의 target·connection 모두 0°였지만 화면 영상은 세로 방향 그대로였다. AVFoundation 연결 각도 변경만으로 고정 Portrait 화면의 표시 방향을 바꿀 수 없었다.
- 해결(코드 적용): 일반 Video·Horizon Off·자동 회전에서 미리보기 표시 뷰를 아이콘과 같은 물리 방향으로 회전시킨다. 90°일 때 소스 뷰 가로·세로 크기를 바꿔 고정된 미리보기 영역을 채우고, 탭 초점 좌표는 역변환한다. 녹화 출력·UI 컨트롤·Horizon 경로는 건드리지 않는다.
- 검증 결과(실패): 사용자가 제공한 90931 화면 녹화에서 가로로 들었을 때 미리보기 피사체가 여전히 세로 화면 기준으로 서 있었다. 연결 각도와 표시 뷰 회전을 동시에 기기 방향에 맞춘 중복 경로가 원인 후보이며, 다음 `PVFIX932A1`에서 한 경로로 통일한다.

### TF90931A01 — 표시 뷰 회전 원격 검증 빌드
- 원인: 90929·90930의 연결 각도 조정은 실기기 미리보기 회전에 실패했다.
- 해결: PVVIEW931A만 추가한 90931 아카이브를 업로드하고 `ShotGuide Internal` 그룹에 연결했다.
- 검증 결과(실패): ASC VALID, 그룹 빌드 목록 포함, 테스터 1명 `INSTALLED` API readback 완료. ASC 웹 로그인 실패로 테스터 화면 노출은 미확인이다. 사용자 화면 녹화로 가로 미리보기 방향 오류가 계속 확인됐다.

### PVFIX932A1 — 일반 Video 중복 미리보기 회전 제거
- 원인: 90929부터 AVFoundation 연결 각도를 물리 방향으로 바꾸고 90931부터 표시 뷰에도 물리 방향 회전을 적용했다. 90929 단독은 실기기에서 실패했으며 90931 화면 녹화도 피사체 방향 오류를 보인다.
- 해결(코드 적용): iPhone의 세로 고정 미리보기 연결은 세로 기준 90°로 유지하고, 일반 Video 표시 뷰에서만 물리 방향 회전을 적용한다. 고정 UI 위치, 아이콘·셔터 글자 회전, 녹화 출력 회전은 유지한다.
- 검증 기준: 시뮬레이터 컴파일·초점 역변환 테스트와 정적 각도 경로 확인 후 실기기에서 세로→가로 양쪽→세로 미리보기 피사체·초점 위치를 확인한다. 사용자 실기기 확인 전에는 완료로 표시하지 않는다.

### TF90932A01 — 단일 미리보기 회전 원격 검증 빌드
- 원인: 90931 화면 녹화에서 가로 미리보기 방향 오류가 확인되어 `PVFIX932A1` 실기기 검증이 필요하다.
- 해결(적용): 90932를 아카이브·업로드하고 `ShotGuide Internal` 그룹에 연결했다.
- 검증 결과(일부 완료): ASC `VALID`, 그룹 빌드 목록 90932 포함, 그룹 테스터 1명 `INSTALLED`를 독립 API 조회로 확인했다. ASC Chrome 탭이 `authResult=FAILED` 로그인 화면으로 이동해 테스터 화면 노출은 확인하지 못했다. 사용자의 실기기 방향·초점 확인 전에는 기능 통과로 기록하지 않는다.

### HZVIEW9321 — 가로 수평 고정 미리보기 방향·전환
- 원인(영상): 16:57 화면 녹화에서 가로로 든 일반 Video는 가로 보정된 미리보기를 보이지만 수평 고정을 켜자 처리 프리뷰로 전환되며 잠깐 검어지고 영상이 세로 화면 기준으로 재정렬된다. `normalVideoPreviewDisplayRotation`은 Horizon Lock ON에서 0°를 반환하여 화면 표시 회전을 제거한다. 처리 프리뷰 라우트 전환은 검은 프레임의 원인 후보이다.
- 해결(진행 중): Horizon ON에서도 세로 고정 UI의 미리보기 표시 방향을 물리 기기 방향과 맞춘다. 검은 전환과 화각 변화는 사용자 증상 우선순위를 확인한 뒤 해당 경로만 수정한다.
- 검증 기준: 같은 피사체·같은 기기 방향에서 Horizon OFF→ON 전환 시 피사체 방향이 유지되고, 양쪽 가로→세로 복귀 및 탭 초점 위치를 실기기로 확인한다. 검은 전환과 화각은 별도 판정한다.

### TF90933A01 — 수평 고정 미리보기 방향 원격 검증 빌드
- 원인: 90931 가로 화면 녹화에서 Horizon OFF→ON 전환 시 표시 회전이 0°로 바뀌어 피사체 방향이 90° 달라졌다.
- 해결(적용): 방향 조건 한 줄만 수정한 90933을 아카이브·업로드하고 내부 그룹에 연결했다.
- 검증 결과(일부 완료): ASC VALID, `ShotGuide Internal` 그룹 목록 90933 포함, 그룹 테스터 1명 `INSTALLED` API readback 완료. Chrome ASC 탭은 `authResult=FAILED` 로그인 화면이라 테스터 화면 노출은 확인하지 못했다. 사용자 기기에서 수평 고정 전후 영상 방향을 확인해야 한다. 검은 전환과 화각은 이 수정의 합격 판정과 분리한다.

### PVFIX934A1 — 90933 일반 Video 가로 미리보기 과회전
- 원인(실기기 영상·iCloud 로그 확정): 17:49 화면 녹화는 수평 고정이 꺼진 일반 Video다. 90933 세션 `009721A8-2ECA-4D05-85E4-0D194845C901`의 `single_preview_route_decision`은 `nativePreview`, `horizon_lock_enabled=false`다. 가로 전환 시 물리 방향 `landscapeLeft`, 표시 뷰 회전 90°지만 iPhone 미리보기 연결 목표는 90932 이후 90° 고정이었다. 화면에서는 계기판이 뒤집혀 보였다.
- 해결(코드 적용): 일반 Video·수평 고정 Off일 때 iPhone 미리보기 연결 목표를 물리 방향에 따라 세로 90°/가로 0°·180°로 되돌린다. 화면 뷰 회전과 UI 배치·녹화 출력 회전은 유지한다. 수평 고정 프레임 경로는 이번 수정에서 제외한다.
- 검증 기준: 시뮬레이터 각도 매핑 테스트와 Release 아카이브 뒤 실기기에서 같은 고정 피사체를 세로→가로 양쪽→세로로 보며 방향·초점 위치를 확인한다. 시뮬레이터 테스트만으로 통과 판정하지 않는다.

### TF90934A01 — 일반 Video 가로 방향 원격 검증 빌드
- 원인: 90933 일반 Video 영상에서 가로 피사체 과회전이 확인됐다.
- 해결(적용): `PVFIX934A1`만 포함한 90934 아카이브를 업로드하고 `ShotGuide Internal` 그룹에 연결했다.
- 검증 결과(일부 완료): ASC VALID, 그룹 빌드 목록 90934 포함 및 그룹 테스터 1명 `INSTALLED`를 독립 API 조회로 확인했다. ASC 웹은 `authResult=FAILED` 로그인 화면이라 테스터 화면 노출은 미확인이다. 사용자 iPhone에서 일반 Video 세로→양쪽 가로→세로 피사체 방향과 탭 초점을 확인해야 하며 수평 고정 동작은 별도 검증한다.

### VIDREC925A — iCloud 로그 기반 비디오 녹화 실패·회색빛 색감
- 원인(녹화 실패 확정): build 90923 첫 iCloud 세션에서는 Video 4224×2240/120fps Horizon Lock 활성화 직후 AVFoundation `-11872`(`AVErrorSessionHardwareCostOverage`)로 Photo에 복구됐다. 다음 세션의 실제 녹화 버튼 시도 2회는 각각 `Horizon Lock video rotation 90.0°`, `타임랩스 센서 회전 90.0°` 미지원 오류였다. 90924·90925의 Video 4032×3024/30 Horizon Lock 활성화 직후에는 AVFoundation `-11800`과 underlying OSStatus `-10868`이 발생했다. 90925는 Video로 복구됐지만 `camera_start_ready` 이후에도 화면 로그의 `busy=true`가 남았다. 녹화 버튼이 `.disabled(isCaptureDisabled)`로 비활성화되어 일반 Video 버튼 이벤트가 없는 현상을 설명한다. 회색빛은 별도 `PRECOL925A`로 분석한다.
- 해결(코드 적용): 관측된 4224×2240/120 및 4032×3024/30 Horizon Lock 불안정 포맷을 그래프 변경 전에 거절하고, 예상 밖 그래프 오류 시 Horizon Lock만 끄고 Video로 복구한다. 복구 준비 완료 시 `isBusy`도 해제한다. 일반 Video 인터벌 기본값·저장된 Off를 0으로 두고 구 기본값 0.5를 Off로 전환한다. 90° 센서 출력 회전이 불가능하면 0° 원본 버퍼와 MOV 트랙 회전으로 녹화를 계속한다.
- 검증 기준(실기기 대기): 90925 사용자 스크린샷에서 3024×4032/30 Horizon Lock이 여전히 그래프 오류를 냈지만 새 복구 문구와 Video 화면 유지가 확인됐다. 새 iCloud 로그로 underlying 오류와 시간순 이벤트를 확인해야 한다. 일반 Video(Horizon Off) 녹화 시작·종료·MOV 재생, Horizon Lock 저해상도 조합, 가로 방향은 별도 테스트한다. 4K120 Horizon Lock은 사전 거절하되 Video 모드를 유지해야 한다. 빌드·시뮬레이터 테스트만으로 실기기 통과 처리하지 않는다. 증거는 `build/validation/VIDREC925A/` 및 `test.md`.

### VIDREC926A — 90926 Auto Horizon 오류와 재개 직후 첫 녹화 오류
- 원인(로그 확정): 90926 iCloud 세션 `D6E5C0E8`에서 Auto Video 설정은 내부 `frameRate=0`인데 Horizon 사전 검사는 양수 FPS만 허용해 "selected frame rate unsupported"를 표시했다. 오류 직후 30fps로 재구성되어 실제 4032×3024/30 녹화는 이후 세 번 `recording_start_committed`와 MOV 트랙 readback을 남겼다. 첫 녹화 버튼 오류는 백그라운드 복귀 중 그래프가 아직 준비되지 않은 상태에서 UI가 `accessState=ready`, `busy=false`만 보고 버튼을 활성화해 코디네이터 오류 5를 낸 경합이다.
- 해결(코드 적용): Auto + Horizon은 1080p 포맷/30fps 기준으로 사전 검사하고 선택 결과를 실제 구성에 넘긴다. 그래프가 `.none`인 동안 셔터를 비활성화하고 컨트롤러도 녹화 시작을 거절한다.
- 검증 기준(진행 중): 새 빌드에서 Auto·30 Horizon Lock 토글이 오류 없이 적용되고 1080p 포맷 readback을 남겨야 한다. 백그라운드 복귀 직후 셔터가 그래프 ready 전에는 눌리지 않아야 하며, 일반 Video 시작·종료와 MOV 영상·오디오 readback을 반복 확인한다. 사용자 실기기 결과 전에는 완료 처리하지 않는다.

### VIDREC927A — 명시적 고해상도 Horizon 요청의 사전 거절 토스트 (UI 검증 뒤 진행)
- 원인(로그 확정): 90927에서 사용자가 4032×3024/30 비디오 포맷을 고른 뒤 Horizon Lock을 켰다. `ShotGuideLogs-20260925-155317.jsonl` sequence 198은 이 포맷의 하드웨어 예산 사전 거절을 기록한다. 이전 90925에서 같은 포맷이 AVFoundation 그래프 오류를 냈으므로 그대로 강행할 수 없다.
- 해결(보류): 사용자의 '하나씩' 지시에 따라 1080p/30 자동 전환 변경을 90928 소스에서 제외했다. UI 검증 후 별도 변경으로 진행한다.
- 검증 기준: 별도 빌드에서 4032×3024/30→Horizon Lock 시 1080p/30 전환, 녹화·MOV readback, Horizon 해제 시 원래 해상도/FPS 복원을 실기기로 확인한다.

### PRECOL925A — 비디오 해상도별 회색 미리보기
- 원인(조사 중): 사용자 스크린샷에서 3024×4224/30의 미리보기는 회색·저대비, 3024×4032/30은 정상에 가깝다. 과거 iCloud 로그에서 4224×3024는 자동 Triple Camera에서 물리 Wide Camera로 폴백하고 4032×3024는 Triple Camera를 유지한다. 최신 스크린샷의 빌드·실제 포맷·색공간 로그는 아직 미확인이다.
- 해결 기준: 해상도를 유지하면서 실제 원인인 카메라 선택 또는 색 처리 경로를 수정한다. 두 포맷의 미리보기와 저장 MOV 색을 분리 확인한다.
- 검증 기준: 같은 조명·피사체에서 두 해상도의 미리보기 색과 대비가 일관되고, 저장 MOV도 일치해야 한다. iCloud 진단의 적용 카메라·포맷·색공간·미리보기 경로와 사용자 실기기 결과를 함께 기록한다.

### LANDSC925A — iPhone 가로 화면 전환
- 원인(확정): `ShotGuide/Info.plist`가 iPhone 인터페이스 방향을 Portrait만 허용해, 물리 기기를 돌려도 앱 창은 가로가 되지 않았다. 90924 iCloud 로그에서도 UI viewport는 440×860 Portrait뿐이었다.
- 해결(코드 적용): iPhone에 Landscape Left/Right를 허용하고, 실제 창 방향에 맞춰 단일 카메라 미리보기 종횡비와 화면 콘텐츠 회전 기준을 갱신한다. iPad 허용 방향은 기존대로 둔다.
- 검증 기준(실기기 대기): iPhone Video에서 양쪽 가로 회전 시 앱 창·버튼·미리보기 비율이 맞고, 세로 복귀·저장 MOV 방향도 정상이어야 한다. 헤드리스 시뮬레이터에서는 `XCUIDevice` 회전 요청 후에도 기기 방향 읽기 자체가 Portrait에 머물러 UI 검증을 할 수 없었다. 실제 기기 로그·화면을 별도 확인한다.

### LANDSC927A — 가로 사용 시 UI 배치 고정
- 원인: 90927 iPhone 가로 인터페이스 허용으로 컨트롤이 넓은 화면에 재배치됐다. 사용자는 세로 UI 배치 고정과 아이콘·셔터 모드 텍스트만 회전을 요구했다. 회전 잠금 상태에서 얻은 종전 로그는 방향 문제 근거로 쓰지 않는다.
- 해결(코드 적용): iPhone 창을 Portrait로 고정하고 기존 물리 방향 기반 아이콘·셔터 텍스트 회전을 유지했다. 누락된 상태 아이콘을 같은 방식으로 회전시킨다.
- 검증 기준: 회전 잠금을 푼 실제 iPhone에서 세로/가로 양쪽을 오가며 UI 위치·아이콘·셔터 텍스트를 확인한다. MOV 저장 방향은 이번 UI 검증 뒤 별도 진단한다.

### TF90925A01 — 90924 재현 오류 수정 빌드
- 원인: 90924에서 Horizon Lock의 AVFoundation `-11800`이 Video를 Photo로 되돌렸고 iPhone 앱은 Portrait만 허용했다.
- 해결: 90925 아카이브·업로드·ShotGuide Internal 그룹 연결을 완료했다.
- 검증 기준(테스터 화면·실기기 대기): ASC `VALID`, 그룹 98개 빌드 목록의 90925 포함, 그룹 테스터 1명 `INSTALLED`를 API로 확인했다. ASC 웹 로그인 실패로 테스터 화면 노출은 미확인이다. 실기기 녹화·가로 화면은 각각 `VIDREC925A`, `LANDSC925A` 기준으로 별도 판정한다.

### TF90924A01 — 녹화 수정 원격 테스트 빌드
- 원인: 사용자가 밖에 있어 물리 iPhone은 직접 테스트하며, 수정 코드를 전달할 새 TestFlight 빌드가 필요하다.
- 해결: 90924 버전의 서명 아카이브를 만들고 export/업로드 후 ShotGuide Internal 그룹에 연결했다.
- 검증 기준(테스터 화면 대기): ASC `VALID`, 그룹 빌드 목록 포함, 그룹 테스터 1명까지 API로 확인했다. ASC 브라우저가 `authResult=FAILED` 로그인 화면에 있어 테스터 화면의 90924 노출은 아직 미확인이다. 사용자가 TestFlight 앱에서 90924 설치 가능 여부와 실제 녹화를 직접 확인한다. 실제 녹화는 `VIDREC925A` 기준으로 별도 판정한다.

### TF90923A01 — TestFlight 90923 배포
- 원인: 90922 이후 비디오 크롭·모드 통합·프리뷰·세션 경합 수정 11개 커밋이 로컬 main에만 있고, 새 빌드가 배포되지 않았다.
- 해결: 기존 워크트리 변경을 보존하며 90923 bump 및 컴파일 차단 중복 선언 한 줄을 별도 커밋해 main에 push했다. CLI 아카이브·API 키 export/업로드·ASC VALID·내부 그룹 연결을 완료했다.
- 검증 기준: origin/main 동기화, 90923 arm64 서명 아카이브·delivery UUID·ASC VALID·그룹 빌드 목록 포함을 `build/validation/TF90923A01/`에서 확인했다. ASC Chrome 재로그인이 필요해 테스터 화면 90923 노출은 아직 미확인이다. 그룹 소속 테스터 1명과 direct-build 관계 0건은 API로 확인했다.

## 크래시 (2026-09-25, iCloud .ips 확보·스택 확정)

.ips 위치: `~/Library/Mobile Documents/iCloud~com~taption~shotguide/Documents/ShotGuideLogs/`. 3건 모두 AVCaptureSession 생명주기(재구성/교체/dealloc). iOS 27.2 (24B5084k), iPhone19,7.

### SESCMT925 — commitConfiguration 예외 (build 90921, SIGABRT C++ throw)
- .ips: `ShotGuide-2026-09-24-065108.ips`. `AVCaptureSession commitConfiguration → objc_exception_throw`(user-initiated cooperative 큐).
- **근본원인 확정(심볼화 완료, dSYM UUID 5d7a0a31 = build 90921)**: 스택 = `commitConfiguration → CameraCaptureService.configureSessionGraph → configureSession(:3345) → reconfigure(settings:checkpoint:) → CaptureSessionCoordinator.reconfigure(:285) → warmReconfigureSingleCapture(:6592)`. jsonl(`ShotGuideLogs-20260924-065114`) 마지막 이벤트 = `camera_warm_reconfiguration_started mode=video from=cinematic`. 즉 **cinematic→video warm reconfigure**의 `configureSessionGraph` 내 `defer { session.commitConfiguration() }`에서 AVFoundation 그래프 검증(`_validateAudioConfiguration:`/connection) NSException 발생.
- **구조적 결함**: (1) `commitConfiguration`이 던지는 것은 ObjC `NSException`이라 Swift `try/catch`로 못 잡음 → C++ throw → `std::terminate` → SIGABRT. (2) `beginConfiguration()` 뒤 `defer { commitConfiguration() }`는 함수 중간의 Swift `throw`(configureOutput/configureModeSpecificCapture/configureDevice/enhanced-audio guard 등) 시에도 **절반만 변경된(불법) 그래프를 그대로 commit**함. cinematic(FOA/metadata/depth) → video(audio .none, 출력 제거) 전환에서 전이적 불법 상태를 검증이 거부.
- 검증한 비-원인: FOA 채널레이아웃 태그 `kAudioChannelLayoutTag_HOA_ACN_SN3D | 4`는 SDK 헤더(CoreAudioBaseTypes.h:1418 "ORed with actual number of channels", FOA=4ch)와 일치 → 태그 인코딩은 버그 아님.
- **해결방안(설계명세, 검증가능 세션에서 착수)**:
  1. ObjC 예외 브리지 shim(.m/.h + bridging header, `@try/@catch (NSException)` → Swift `throws`) 추가, `commitConfiguration` 호출을 그 안에서 실행. NSException을 Swift 에러로 승격해 abort 대신 정상 unwind.
  2. commit 실패/중간 throw 시 **rollback**: 절반 변경 그래프를 commit하지 않고 세션을 안전 상태로 재빌드(SESRACE925의 세션 교체/재생성 경로 재사용)하거나 이전 성공 그래프로 복구.
  3. `defer { commit }` → 성공 시에만 commit(명시적 성공 플래그) 패턴으로 전환.
- **위험/제약**: 라이브 캡처 그래프 재작성 = 회귀 위험 큼(lessons). 앱타깃 CLI 빌드는 고정 `build/dd-device`와 sandbox-disabled 플래그로 가능합니다. CLI 컴파일과 실기기 cinematic→video 반복 전환 스트레스를 각각 검증합니다. churn 테스트에 cinematic↔video 왕복은 이미 포함(SESRACE925/SPCRSH9231D 통과)됐으나 그 실행에서 이 크래시는 재현되지 않았음 → 특정 오디오/포맷 상태(FOA 라이브 후 전환)가 추가 조건일 수 있음.
- 검증 기준: cinematic(FOA 오디오 라이브)→video warm reconfigure를 반복해도 commit 예외로 abort하지 않고, 예외 발생 시 정상 복구.

## 비디오 모드 개편 요청 (2026-09-24, 인터뷰 후 착수)

### VIDTLAP924 — 타임랩스 모드 삭제 → 비디오 인터벌 메뉴
- 요청: `CameraMode.timeLapse` 제거, 인터벌(타임랩스) 기능을 비디오 모드 플로팅 메뉴 항목으로 이동.
- 영향: CameraMode enum(CameraContracts), requiresVideoRecording/supportsPhotoDuringRecording/resolvedAudioInclusion, CameraModePolicyRegistry, VideoModeSelectionPolicy, TimeLapsePolicy/TimeLapseRecordingCoordinator, SingleCameraGraphPolicy(usesDirectTimeLapseWriter), 관련 테스트 다수. 인터벌 캡처 파이프라인은 존치하고 진입점만 모드→비디오 메뉴 토글로 변경.
- 확정: 인터벌 값 = **자동(off, 일반 녹화) + 수동 1s·2s·5s·10s·30s**. 비디오 플로팅 메뉴에 인터벌 항목 추가, 자동이 기본.

### VIDSLOW924 — 슬로우모션 모드 삭제 → 비디오 240fps 옵션
- 요청: `CameraMode.slowMotion` 제거, 비디오 모드 fps 옵션에 240fps 추가.
- 영향: enum·정책·포맷선택(VideoModeFormatSelectionPolicy.selectSlowMotion), fps 옵션 UI, 테스트. 240fps 포맷 선택은 기존 slowMotion 포맷탐색 로직 재사용 가능.
- 확정: 240fps에서 **기기 지원 최대 해상도까지 허용**(1080p 강제 안 함, 미지원 시 지원 최대로 fallback). fps 옵션에 240 추가.

### VIDRES924 — 해상도/비율 독립 선택 분리
- 요청: 비디오 설정에서 해상도와 화면비율을 각각 독립 선택.
- 영향: CaptureVideoResolution(현재 해상도+비율 결합 여부 확인 필요), 설정 UI, 포맷선택·크롭 경로.
- 확정: 해상도 **4K·1080p·720p**, 비율 **16:9·4:3·1:1**, 모든 조합 허용. CaptureSettings는 이미 width/height와 aspectRatio 분리 보유 → 주로 UI 분리 + 포맷선택이 두 값을 독립 반영하도록.
- 진행: 해상도(W×H)·fps는 exactFormat(CS:119)에서 독립 동시 선택 완료(720p@240 등). 비율은 아래 VIDASPCROP925로 저장파일 크롭 구현.

### VIDASPCROP925 — 비디오 녹화 aspect 크롭 파이프라인 (수정 완료·실기기 검증 대기)
- 원인: 비디오 프리셋은 16:9(1280×720/1920×1080/3840×2160)로 녹화되고, movieOutput(AVCaptureMovieFileOutput)은 per-frame 크롭이 없어 4:3/1:1 선택이 저장 MOV에 미반영이었음(프리뷰 프레이밍에만 적용).
- 해결(적용, commit 예정): `CameraCaptureService.applyVideoAspectCropIfNeeded(at:aspect:)` — 녹화 종료 후 finished MOV를 AVMutableVideoComposition+AVAssetExportSession으로 선택 비율 중앙 크롭 재인코딩. 16:9(및 소스와 일치하는 비율)는 no-op. 세로 take는 비율 역수로 크롭(4:3→3:4). preferredTransform 보존해 방향 유지, renderSize 짝수 보정. 4개 녹화 종료 분기(horizon/enhanced/timeLapse/movieOutput) 전부 배선. 진단 video_aspect_crop_applied/failed.
- 검증 기준(대기): 실기기 video 4:3·1:1·16:9 각각 저장 MOV 실제 종횡비·방향(세로·가로)·재인코딩 품질 확인. movieOutput 크롭이 오디오·메타 보존하는지, 재인코딩 시간 허용범위인지.

### COLGRY9231 — 비디오 기본 미리보기 회색빛 (수정 완료·실기기 검증 대기)
- 원인(확정): 처리 프리뷰(LUT/수평고정 경로)에서 태그 없는 P3_D65 센서 버퍼를 CameraVideoColorProfile.sourceColorSpace가 Rec.709 기본값으로 해석 → P3로 재인코딩하며 채도·대비 손실. 이전 수정(device 색공간 P3 고정)은 프리뷰 버퍼 해석과 무관해 재발.
- 해결(commit d893901): sourceColorSpace(CameraProcessing.swift ~2757) — 태그·CVImageBuffer 색공간 모두 없을 때 709 대신 Display P3 기본값 사용.
- 검증(대기): HDR off/LUT identity 동일 피사체 프리뷰+저장 MOV 색감·태그 비교(세로·가로).

### VIDLANDS924 — 가로 회전 시 비디오 프리뷰 세로 (수정 완료·실기기 검증 대기)
- 원인(확정): updateConnection(CameraPreview.swift ~2171)이 usesHorizonLevelRotation==false면 라이브 센서각 무시하고 정적 rotationAngle(portrait 90°) 고정. 게이트는 orientationLock·센서회전 둘 다 .automatic일 때만 켜짐. codex ORTRAN9231/ORIMAP9231은 레이아웃 좌표계만 portrait로 한 것(회전 픽셀 경로와 별개, revert 아님).
- 해결(commit d893901): 비게이트 분기를 `sensorAngle ?? rotationAngle`로 변경 → 파일잠금 게이트와 무관하게 프리뷰가 센서각 우선 사용.
- 검증(대기): 실기기 video 세로→가로(L/R)→세로 프리뷰 방향, 저장 MOV 방향.

### HZBLK92301 — 비디오 수평 고정 켜면 프리뷰 검정 (수정 완료·실기기 검증 대기)
- 원인(확정): horizon ON이면 프리뷰 라우트가 processedFrames에 무조건 고정(렌더러 건강도 입력 없음), native 프리뷰 미생성. 4224×3024/60fps 풀해상도 강제로 GPU 첫 프레임 실패 시 MTKView 검정(clearColor) 영구. 93b59a4가 오배선 제거했으나 native 복귀 배선을 안 넣어 reportLUTPreviewFailure가 no-op였음.
- 해결(commit d893901, A안): reportLUTPreviewFailure가 lutPreviewRendererFailed 래치를 세우고, 라우트가 그 동안 native로 폴백(수평고정은 ON 유지, 녹화 무영향), 재구성 시 해제. renderer_failed 진단 필드 추가. (B안 프리뷰 다운스케일은 녹화 풀해상도 필요와 충돌해 미채택.)
- 검증(대기): 실기기 수평고정 ON 프리뷰 프레임 유무(세로·가로), 실패 시 native 폴백·저장 MOV.



### TF90922A01 — TestFlight 90922 배포
- 원인: Xcode 27 CLI 아카이브가 SwiftUI 매크로 플러그인 응답 오류로 실패했고, 90922 아카이브가 아직 확인되지 않았다.
- 해결: ShotGuide GUI 아카이브를 생성·검증했다. API 키를 사용한 export가 IPA를 직접 업로드했으며, ASC `VALID` 확인 후 `ShotGuide Internal`에 연결했다. 90922는 90921을 대체하며 VIDCRSH924/SPCRSH9231/ICNTXT924R/PTFLSH9231의 실기기 검증 빌드다.
- 검증 기준: 90922 arm64 아카이브·delivery UUID·ASC VALID·그룹 빌드 목록 포함·그룹 테스터 소속은 확인했다(`build/validation/TF90922A01/`). Chrome ASC 세션 로그인 후 테스터 화면에서 90922 노출을 직접 확인해야 완료한다. 실기기 기능 결과는 각 항목에 별도로 남긴다.

## 수정 완료 · 실기기 검증 대기 (build 90922+ 필요)

> 코드 수정·커밋 완료. build/install만으로 통과 처리 금지 규칙에 따라, 실기기 저장파일/로그 판독 전까지 여기 둔다. GUI 아카이브로 90922를 올리면 아래 3건이 한 번에 확인된다.

### VIDCRSH924 — 비디오 모드 진입 시 앱 크래시·강제종료
- 원인(확정): `.ips`(ShotGuide-2026-09-24-065108, build 90921, iOS 27.2) 스택으로 확정. `-[AVCaptureSession _validateAudioConfiguration:]`가 던진 ObjC NSException → `objc_exception_throw` → `commitConfiguration` → SIGABRT(catch 불가). 근본: `AVCaptureAudioDataOutput.spatialAudioChannelLayoutTag`가 입력의 multichannelAudioMode와 불일치. 이전 비-video 모드에서 입력이 FOA가 되며 output tag를 Stereo로 남겨둔 상태에서 video 진입 시 입력이 `.none`으로 바뀌는데 tag는 그대로라, "non-FOA 입력은 오직 kAudioChannelLayoutTag_Unknown만 허용"(AVCaptureAudioDataOutput.h)이라는 계약 위반으로 commit 검증이 예외를 던짐. handled 에러(Horizon Lock renderer unavailable 등)는 원인 아님(참고용).
- 해결(적용, commit 48abe0b): `CameraCaptureService.swift` 두 곳(reconfigure ~3533, addAudioInputIfNeeded ~5522)에서 tag를 입력 모드에 맞춰 설정 — FOA면 `kAudioChannelLayoutTag_HOA_ACN_SN3D | 4`, 그 외(.none 포함)는 `kAudioChannelLayoutTag_Unknown`. 상수·표현은 iOS27 SDK 헤더로 검증.
- 검증 기준(대기): 실기기(iPhone 18/iOS27.2, build 90922 이상)에서 video 모드 진입 반복(특히 다른 모드→video 왕복) 시 크래시 부재, 저장 MOV 정상, 새 `.ips` 미발생. CLI 빌드는 swift-plugin-server 매크로 결함으로 막혀 GUI 빌드 필요.

### SPCRSH9231 — Spatial Video 진입 시 앱 종료
- 원인(확정): 공간비디오 전용 `.ips`(ShotGuide-2026-09-24-072235, build 90921)로 확정. VIDCRSH924(오디오 NSException/SIGABRT)와 **별개**로, 이건 메인스레드 행(hang) → 워치독 SIGKILL(FRONTBOARD 0x8BADF00D, "Failed to terminate gracefully after 5.0s", Background). 락 인버전: (Thread0 main) `AVCaptureVideoPreviewLayer.setSession:` → `_commitConfigurationAndSkipWait:` → `isSpatialVideoCaptureEnabled` 조회가 세션 락 대기 / (Thread5 capture queue) `AVCaptureMovieFileOutput.setSpatialVideoCaptureEnabled:` → KVO → `_buildAndRunGraph:` → `sessionVideoCaptureDevices`가 같은 락 대기 → 상호 데드락. 유발: `CameraPreview.configure`가 rebind마다 `previewLayer.session = nil; = session`으로 메인스레드에서 그래프 전체 재빌드를 강제(commit)하고, 그 사이 movie output의 spatial 플래그 set이 capture queue에서 nested commit을 일으킴.
- 해결(적용, commit 5dc0e12 + readback 1d18a37): (1) `CameraPreview.configure`(~2085) — 같은 세션의 generation 변경일 때만 `= nil` 후 재바인드, 다른 세션이면 단일 대입(메인스레드 teardown 레이스 제거). (2) `VideoMovieOutputRuntime.configure`(~24) — `isSpatialVideoCaptureEnabled`가 실제로 바뀔 때만 대입해 no-op 쓰기가 nested KVO commit을 재진입하지 않게 함. 공간 트랙 실제 기록은 이미 구현되어 있었음(포맷 preferredSpatialVideoFormat, movieOutput 연결, FOA 오디오, cinematicExtended 안정화, isSpatialVideoCaptureEnabled) — 크래시만 진입을 막았을 뿐. 검증 보조로 recording start 시 `spatial_video_capture_readback`(requested/supported/enabled/stabilization) 진단 추가.
- 검증 기준(대기): 실기기(build 90922+)에서 Spatial Video 진입·미리보기·전환 반복 시 크래시(0x8BADF00D) 부재 + 위 로그 enabled=true + 저장영상 좌우뷰/공간 메타 확인.

### ICNTXT924R — 모든 모드 가로 회전 시 하단 모드 텍스트 미회전
- 원인(확정): `CameraControlsView.modePickerItem`(~1922)이 `CameraModePill(...contentRotationDegrees: 0)`으로 회전값을 0 하드코딩 → 기기 회전과 무관하게 절대 안 돎. (CameraModePill.body는 `.rotationEffect(contentRotationDegrees * selectionProgress)`로 실제 회전 지원, 값만 0이 들어옴.) 상단 아이콘 — 바인딩·회전각 산출·`.rotationEffect` 적용이 코드상 모두 정상이고 기기 로그상 physicalDeviceOrientation이 landscape로 정상 갱신됨 → 상단은 이미 회전해야 함(변경 불필요).
- 해결(적용, commit cbd912a): modePickerItem이 라이브 `contentRotationDegrees`를 전달하도록 수정(하드코딩 0 제거).
- 검증 기준(대기): 실기기(build 90922+)에서 전 모드 세로→가로(L/R)→세로 시 하단 모드 텍스트가 제자리 회전 확인. 상단 아이콘이 여전히 안 돌면(현 코드상 정상) 이 수정 빌드에서 재확인 후 별도 판정.

## 이번 릴리스의 열린 항목

### HZBLK92301 — 수평고정 활성화 후 검은 미리보기
- 원인: iPhone 18 Pro Max의 4224×3024/60fps 입력에서 프레임은 들어왔으나 렌더 자원 실패로 미리보기 완료가 0건이었다. 자원 실패의 세부 원인은 미확정이다.
- 해결: 처리 미리보기 실패 시 수평고정 복구 경로로 들어가 녹화를 안전하게 종료한 뒤 native 미리보기로 복귀하도록 연결했다.
- 검증 기준: 같은 형식/기기에서 실패를 재현하거나 정상 프레임을 확인하고, 실패 시 자동 복귀·재실행·저장 MOV를 확인한다. iPad의 30/60fps 정상 경로는 `test.md`에 기록했다.

### HZHOLD9231 — 수평고정 전면 방향
- 원인: iPhone 18 Pro Max 세로 전면 센서의 capture angle은 0°인데 기존 수평고정 출력 연결은 공통 90°를 적용해 가로 버퍼가 세로 화면에 표시됐다.
- 해결: 출력 연결과 미리보기 목표를 센서별 capture angle로 맞추고 모션 수평 기준은 물리 방향으로 유지했다.
- 검증 기준: 세로·가로 전면/후면, 활성화 시점 전후 회전, 카메라 왕복 전환을 화면과 진단으로 확인하고 각각 저장 MOV의 수평·방향·검은 프레임·오디오를 재열어 확인한다. 부분 진단은 `test.md` 참조.

### ORTRAN9231 — 물리 회전 시 미리보기 방향·크기 지연
- 원인: 센서 목표가 바뀐 뒤 native preview 연결은 이전 각도에 머물렀다. 세로 고정 UI에서 센서 가로 각도로 뷰포트 비율까지 선택해 가로 진입 시 좁은 띠가 생겼다.
- 해결: 센서 목표 게시를 관찰해 연결과 레이아웃을 갱신하고, 단일 카메라 뷰포트는 세로 UI 좌표계 비율로 계산한다.
- 검증 기준: iPhone 18 Pro Max Photo/Video/Creator/MultiCam에서 세로→가로→세로와 재실행을 실제 장면으로 확인한다. 아이콘·뷰포트·연결 각도·저장 파일이 모두 맞아야 한다. 사용자 제공 12:34/12:35 사진과 12:37 화면 녹화가 실패 기준이다.

### ORIMAP9231 — 센서별 전·후면 방향과 PiP
- 원인: 공통 물리 각도를 전·후면에 적용해 전면 셀카와 후면 배경이 모드별로 ±90° 누웠다. PiP 비율 계산도 실제 연결 각도와 달랐다.
- 해결: capture service의 센서별 target을 단일·MultiCam native preview에 전달하고 PiP 비율을 연결과 동일한 회전값으로 계산한다. 명시적 사용자 회전은 우선한다.
- 검증 기준: iPhone 18 Pro Max에서 Video/Cinematic/Slow Motion/Time Lapse/Panorama 및 Creator/MultiCam PiP의 전·후면 장면을 세로·가로와 카메라 전환 후 확인한다. 각 모드 저장 사진/MOV와 PiP 결과를 재열어 확인한다.

### COLGRY9231 — 비디오 기본 미리보기 회색빛
- 원인: HDR/LUT가 꺼진 기본 preview가 저채도·저대비로 보였다. 세션 자동 광색역 설정과 기기 색 공간 수동 설정 충돌이 의심되며 픽셀 원인은 미확정이다.
- 해결: 세션 자동 광색역 설정을 끄고 형식의 지원 색 공간이 비어 있으면 현재 색 공간을 진단한다.
- 검증 기준: iPhone 18에서 같은 피사체를 HDR off/LUT identity로 미리보기와 저장 MOV에 촬영해 색감·태그를 비교한다.

### PTFLSH9231 — 인물사진 전·후면 전환 깜빡임 (계측 추가·기기 로그 판정 대기)
- 원인(부분): flipCamera→applySettings(requiresReconfiguration:true)→canWarmReconfigureCapture→warmReconfigureSingleCapture 경로. 전↔후면 입력 swap을 beginConfiguration/commit 안에서 removeInput/addInput하는 동안 입력 공백으로 프리뷰가 잠깐 검게→깜빡임 가능. 추가로 build 90921 로그에서 동일 generation(gen=3, gen=1)에 `single_preview_layer_bound`가 running=true/false 2회 연속 찍히는 중복 바인드 관측. 단 그 로그는 SPCRSH9231 수정(5dc0e12, `previewLayer.session = nil; = session` 무조건 실행 → 조건부) 이전 빌드라, 중복 상당수가 그 무조건 재대입에서 왔을 수 있음(수정으로 완화 가능성).
- 해결(적용, commit 5bb1278): 중복 실체 확정 전 blind 재작성 금지. `single_preview_layer_bound`에 `rebind_reason`(session_changed/generation_only)·`previous_generation` 계측 추가 — 1회 물리 flip이 same-session generation bump를 연속 유발하는지(중복) vs 단일 정당 session swap인지 데이터로 구분. 동작 변경 없음.
- 검증 기준(대기): 실기기(build 90922+, 이 계측 포함) portrait 전·후면 왕복 반복 후 로그에서 flip당 rebind 횟수·rebind_reason 확인. generation_only 연속 버스트면 그 중복 rebind만 제거하는 정밀 수정 착수. 화면 깜빡임·첫 유효 프레임·사진 저장도 확인.


## 후속 실기기·성능 게이트

| ID | 원인 / 남은 일 | 해결 및 완료 기준 |
| --- | --- | --- |
| IOS27CAM01 | 초기 iOS 27 검은 화면의 당시 로그가 없어 원인은 미확정. 현 iOS 27.2 빌드는 정상 장면 표시. | 동일 장애 재발 시 세션·layer 상태를 같은 시각에 모아 원인 분리. 현 빌드의 정상 확인은 `test.md` 참조. |
| DFSTART01A | native preview의 deferred start가 첫 화면에 영향을 줄 가능성. | 즉시 시작 정책 구현은 완료; 실제 첫 프레임과 비용을 실기기에서 readback. |
| DFPKG9221A | deferred 정책 패키지는 분리됐으나 기기 비용 검증 부족. | native/consumer 그래프 결과·첫 프레임/비용을 확인. |
| STQPLN9221 | 반복 photo-output setter 제거의 비용/촬영 영향 미검증. | 동일 설정 반복과 사진 저장, preview 중단/비용을 계측. |
| SPSET9221A | per-shot 설정 정책 분리 후 전 조합의 저장 확인 부족. | RAW/HEIF/JPEG, flash, portrait depth/matte 저장 결과 확인. |
| QPOL9221A1 | 품질 resolver 분리 후 thermal/low-power 실제 적용 미검증. | 기기 상태별 선택과 저장·렌더 결과 확인. |
| MCANCL9210 | 녹화 시작과 배경/취소 경합의 기기 시퀀스 부족. | 경합 재현 후 중복 writer/유휴 세션 부재 확인. |
| MSHFMT9221 | MultiCam 포맷 적용 실패 rollback의 실기기 증거 부족. | 실패 주입 후 포맷·FPS·HDR·input 복원 확인. |
| MEDVAL922A | 공용 A/V timeline 정책은 분리됐으나 모든 모드 저장 readback 부족. | Single/MultiCam/Dual Aspect 저장 영상의 PTS·A/V 검증. |
| MCFRAM9201 | `HW only` preview callback 생략 정책의 녹화 영향 미검증. | 기기 녹화 callback/드롭/저장 확인. |
| ENHMIC9201 | Enhanced Mic + HEVC codec guard 실패 제보. | 실패 조건 진단 후 지원 형식에서 녹화·저장 확인. |
| VIDSEL9202 | Slow Motion/Cinematic/Spatial 실제 형식/저장 결과 부족. | 선택·적용 readback 및 각 저장 영상 확인. |
| DVPREV2601 | 지속 preview의 thermal/resource 비교 부족. | 동일 조건 장시간 실행·열/메모리/드롭 비교. |
| PHZLOCK91E | 사진 계열 Horizon Lock 저장 결과 부족. | Photo/Portrait/Panorama/MultiPhoto의 수평·crop·EXIF 확인. |
| PVORI0919G | 첫 시작 방향/짧은 검은 프레임의 재발 여부 불명. | cold launch 첫 프레임·렌더 실패·방향 확인. |
| MCOPT82901 | `HW only`와 명시적 `SW + HW`의 구분된 실기기 결과 부족. | 선택/실제 적용/미지원 사유와 미리보기·비용 기록. |
| VIDBUF9201 | video-data callback raster/비용 미검증. | 해당 경로의 버퍼 크기·드롭·자원 측정. |
| FSSEQ92201 | Focus Stack 기기 촬영·비용 미검증. | 실제 연속 촬영 결과, 초점 복원과 비용 확인. |
| MOTENG9221 | 모션 runtime 실기기 종료/재시작 게이트 부족. | 시작→배경→재진입 중 센서 중복/잔류 이벤트 확인. |
| MCLEASE921 | MultiCam preview attach/detach 중 녹화 실기기 증거 부족. | 녹화 중 전환·저장·후속 preview 확인. |

## 다음 채팅 시작 문장

`docs/next-session-prompt.md`를 열어 현재 main/기기/ASC 상태를 확인하고, 이 파일의 열린 항목 중 우선순위를 이어서 처리한다. 통과 증거가 생긴 ID만 이 파일에서 지우고 `test.md`에 명령·artifact·기기·결과를 남긴다.

## CAMLOG937A — 상세 카메라 진단
- 요청: 색감/센서/미리보기 회전/수평 고정 실제값을 iCloud 로그로 추적.
- 원인: 색공간·노출·운동·연결 readback 상관관계 부족.
- 해결: 공통 host timestamp, 상세 장치/프레임 색상 메타데이터, 10Hz 운동 로그와 연결 readback.
- 검증: 진단 export/샘플링/개인정보 테스트3/3 및 iOS Simulator 컴파일 통과. 증거 build/validation/CAMLOG937A/final-tests.log. 실기기 성능/로그 검증 및 배포는 미완료.

## TF90937A01 — 상세 로그 TestFlight 배포
- 요청: CAMLOG937A 상세 진단을90937로 배포.
- 해결: main 커밋/push, archive/export/upload, VALID 및 Internal readback.
- 검증:90937 archive/upload 성공, VALID, Internal attach204 및 그룹 readback, IN_BETA_TESTING 확인. 실제 테스터 화면은 ASC 로그아웃으로 미확인; 실기기 로그 확인 대기.

## HZROT938A1 — 90937 로그 기반 회전/수평고정 수정
- 근거: 200306 로그 seq85/92 view90 뒤 connection0 적용; seq153 이전4032 프레임 유입, seq169 AVFoundation-11800/OSStatus-10868, 보정 metrics0.
- 해결: portrait preview 단일 고정기준, view 추가회전 제거, Horizon graph 중단 후 재구성 및 동시 시작, video 입력만 coordinator에 연결.
- 검증: 회전 정책/그래프 전환 회귀3/3 통과,90938 archive/upload 및VALID/Internal 그룹/API IN_BETA_TESTING 확인. 실제 테스터 화면/수평 유지/세션 오류 소멸은 사용자 테스트 필요.

## LOG938CHK1 — 20:24 iCloud 로그 확인
-90938 314개 이벤트 분석 완료. preview outer0/native90/residual0 유지; Horizon2회 모두-11800/-10868 후 일반Video복구.
-오류 직전 input_channels1→0, audio mode VideoRecording→Default; motion ready 확인되나 보정frame_metrics 없음.
-후속 오디오 세션 원인 수정/실기기 확인 필요. 증거 build/validation/LOG938CHK1/90938-events.json.

## HZAUD939A1 — Horizon 오디오 세션 소유권/준비 검증
- 원인 근거:90938 Horizon 전환마다 VideoRecording→Default,1→0채널 후-10868. 자동 오디오 설정에 의존하며 motion만으로 ready 보고.
- 해결: Horizon audio session 명시적 활성화/해제, 자동설정과 중복 소유 방지, 실제 보정프레임+오디오 gate.
- 검증:3/3 회귀통과,90939 archive/upload 성공, VALID/Internal 그룹112개 readback/IN_BETA_TESTING. 실제 테스터화면(ASC로그아웃), 오디오/수평고정은 사용자 로그 필요.

## WBCR940A01 —90939 진단 WB변환 크래시 긴급 수정
-근거: incident5A85C80C-F4FE-4114-B291-42D8B0189BC4, UUID616C0E6C-75FF-37F2-B768-8F0E2010DDD2 일치; atos CameraDiagnostics.swift487, preview delayed readback.
-해결: 진단에서 temperatureAndTintValues 호출 제거, raw WB gains 및 유효성만 기록.
-검증: invalid/NaN/out-of-range WB 로그 회귀, archive90940 및 TestFlight. 실기기 검증 대기.

## IP11OPT001 — iPhone 11 Pro 실기기 자동화·최적화 (진행 중)
- P0 원인: 11 Pro 앱 전반 반응 지연, 실제 병목 미확정.
- 해결: 기존 XCUITest에 실기기 성능 시나리오 추가 → 기준 측정 → 확인된 병목만 개선 → 동일 조건 전후 2묶음 비교. 현재 화질·기능·UI 유지.
- 검증: 시작 10회, 모드/렌즈 전환 각 20회, 일반/수평 영상 프리뷰 각 60초, 사진 10회, 10초 녹화 5회; 주요 중앙값/p95 20% 개선 목표, 다른 지표 10% 이상 악화 재진단. 실제 카메라롤 저장본 검증.
- 범위: ShotGuide만, 고정 build/dd-device, 직렬 실행, 검증된 변경만 main 커밋. push/TestFlight 제외. 18 Pro Max 연결 후 회귀 및 실제 물리 회전은 별도 미완료 게이트.
- 근거: build/validation/IP11OPT001/ 및 test.md.

- IP11OPT001 기준 측정: 20:13:18 iOS 26.7 실기기 mode 전환 중 SIGABRT 재현. OS .ips의 detachFromFigCaptureSession → AVCaptureSession dealloc → deferred closure 해제 스택 확인. 기존 quarantine은 iOS 27+ 한정이라 26.7은 0.25초 뒤 해제됨. 이미 적용된 세션 격리를 재현 OS 26.7까지 확장하고 메모리 및 반복 전환 회귀 검증 예정(속도 개선 완료 아님).

- IP11OPT001 추가 진단: optimized-full-a는 사진 10회 완료 뒤 첫 일반 영상 저장 후처리에서 정지. 11:42:24 video_denoise_started 이후 완료 이벤트 없이 thermal serious, JetsamEvent-204440 vm-pageshortage로 앱·러너 종료. 내보내기 단계가 아니라 기존 denoise 루프에서 발생. 프레임별 autoreleasepool 부재를 확인했으므로 입력·출력·알고리즘을 유지하고 프레임 임시 객체 수명만 제한하는 수정 후보를 검증한다. 세션 quarantine과 시스템 camera service 메모리 기여는 아직 분리 확정하지 않음.

- IP11OPT001 현재 게이트: final-focused-tests 2/2 및 session-retirement-host-tests 1/1 PASS. final-full-a는 iOS automation mode 활성화 시간 초과로 테스트 시작 전 실패(통과 아님). 11 Pro 재시동·잠금 해제 요청 중. 전체 저장본 검증·메모리 수정 효과·20% 개선 재현·18 Pro Max 회귀는 열어 둠.

- IP11OPT001 재개: 사용자 다시 진행 지시. 11 Pro physical connected 확인 후 final-full-b로 동일 자동화 재실행; 기존 결과와 변경 보존.

- IP11OPT001 재개 추가: final-full-b도 UI automation 초기화 실패. 동일 내부 시나리오를 devicectl 직접 실행하여 기능 검증 계속(XCUITest PASS 대체 아님). Debug에 DEBUG 조건이 정의되지 않아 신규 계측이 Release로 잘못 표시함을 발견. 번들 CONFIGURATION 치환값을 기록하도록 수정; 해당 직접 실행은 빌드 로그 Debug로 별도 확인하며 정식 전후 비교에서 제외.

- IP11OPT001 재개 결과: VideoOnly 진단은 PhotoKit 원본 4032×3024/30.0145fps/10.3283s, 310/310 프레임 nonblack 및 오디오 확인. 전체 직접 실행은 모드20·렌즈20·프리뷰2·사진10·영상2 저장 뒤 3번째 영상에서 serious 열 상태/ waiting_for_resources로 180초 timeout. peak RSS 375,308,288B, Jetsam 재발은 관측하지 않음. UI 러너 초기화, 연속5영상·모든저장본, 동일조건20% 개선2회 및 18PM 회귀는 미완료 유지. 기존 열·저전력 정책을 우회하지 않음.

## IP18VAL001 — 동일 코드 18 Pro 계열 실기기 검증
- 요청: 47d7bf5 동일 코드로 연결된 18 Pro 계열 검증; 실제 기종 확인.
- 원인: 공통 영상 처리·세션 수명 변경의 고사양 회귀 미검증.
- 해결: 기존 고정 DerivedData와 직렬 실기기 러너로 동일 시나리오 실행, 저장 원본 판독; 소스 변경·push·배포 없음.
- 검증: 앱 빌드, 집중 3건, 시작10회·전체 촬영 시나리오, 카메라롤 원본과 열 상태; 연결/러너 실패는 미통과.

- IP18VAL001 검증 결과: 집중3 PASS, 전체 UI 2 FAIL(initial_preview 처리형 경로 계측 불일치). 직접 진단 사진10·영상5 저장 후 실제 수평고정 원본305프레임 전체 검정으로 실패. 일반 영상2건은 nonblack. 프리뷰 두 행 horizon=true로 분리 검증 불충분. 근거 test.md 및 build/validation/IP18VAL001; 미완료 유지, 소스 변경 없음.

## HZ43LOCK01 — 수평고정 4:3 전용
- 원인: 비율과 무관하게 수평고정 버튼·설정 적용이 허용됨.
- 해결: 4:3 이외 버튼 비활성화, 설정 적용·복원에서 수평고정 해제. 4:3 복귀 시 자동 재활성화 없음.
- 검증: 모든 비율별 설정/HDR 회귀 테스트와 앱타깃 빌드. 검은 영상 문제 해결로 간주하지 않음.

- HZ43LOCK01 갱신: 켤 때 최대 지원 해상도·그 해상도의 최대 FPS·4:3 자동 선택. 활성 중 비율 선택지는 4:3만, 해상도·FPS 수동 변경은 유지(사용자 확정). 최초 비율 비활성화/자동해제 방안은 대체.

- HZ43LOCK01 구현·집중3건·최종 앱빌드 완료. 4:3 고정/해상도·FPS 변경 허용. 실기기 UI 선택·최대 포맷 실제 적용 readback은 미검증으로 유지. 검은영상은 별도 미해결.

## HZRESP0001 — 수평 센서 처리 지연 감소
- 원인: 이미120Hz 융합 센서를 사용하지만 motion 큐에서10Hz 문자열 진단·매샘플 readiness 전달, 최신값 경로에서도 과거 보간 계산.
- 해결: 센서 수집·중력/자이로/가속도 정보는 유지하고 중복 작업 제거. 체감 속도·부드러움은 실기기 회전 확인 필요.
- 검증: 수평 처리 회귀·앱 빌드; 근거 없이 센서 빈도·가속도 배율 상향하지 않음.
## HZLENS0001 — 수평고정 0.5× 복원
- 원인: Wide 실물 렌즈 활성 시 줌 프리셋에 초광각이 없음.
- 해결: 수평고정에서 실물 렌즈 배율을 표시하고 배율 선택 시 렌즈ID도 변경; 녹화 중 렌즈 교체 금지 유지.
- 검증: 빌드·실기기 선택 readback(미검증은 열어둠).

- HZRESP0001/HZLENS0001 구현·18 Pro Max 최종45건·11 Pro 센서회귀44건·앱빌드 통과. 실기기 체감·0.5× 포맷 readback 대기 유지.

## HZBLACK001 — 가로 수평고정 검은 저장 영상
- 증상: 사용자 확인 세로 정상·가로 전체 검정.
- 원인분석: 회전 렌더→writer→후처리 원본 luma 구간 추적, 기존 Metal 동기화 존재 재확인.
- 해결: 재현 원인에 한해 수정, 세로·가로 회귀 및 카메라롤 실제 저장본 확인. 빌드만으로 종료하지 않음.

- HZBLACK001: 원인=4:3 후처리의 회전 후 음수원점 미보정. 수정 전11 Pro +90/-90/180도 각12프레임 검정 재현→수정 후11건 통과. 18 Pro Max Locked로 실제 가로/세로 촬영 검증 대기, 항목 유지.

## IP11TXT001 — 11 Pro 녹화 버튼 오른쪽 모드명 표시
- 원인:375pt 폭에서 오른쪽 모드 중심275.5/flip중심327의 간격51.5를76pt 터치영역 충돌 기준64로 숨김 처리.
- 해결: 좁은 화면에서 텍스트 가로폭만 가용공간에 맞춤, 충돌 판정은 실제 텍스트폭 사용. 셔터·전환 버튼 위치·모드 순서 유지.
- 검증: 앱 빌드·375/440pt 경계 수치 확인; 실기기 화면 확인 미완료면 유지.


- HZLENS0001 재개(세로 수평고정): 사용자0.5선택불가. OFF 검증만으로 ON동작 완료 처리하지 않음. 세로→수평ON→0.5 UI재현 및 preflight/실물렌즈 readback 확인.

- HZLENS0001 기기별 단일초광각:11 Pro baseline 세로ON→0.5 UI PASS, UltraWide3840x2160@60 센서 확인(현재 원인미재현).18 Pro Max0.5/0.6중복은 시스템프리셋<1과물리FOV혼합; 실제초광각기준1개만표시로수정.

- HZLENS0001 최종 사용자 지시:시스템줌배율만 사용. FOV추정 nativeZoomFactor는 줌목록/선택에서 제외. AVCaptureDevice 최소배율×displayMultiplier로 산출된 minimumZoomFactor 사용, 전환후선택값도일치. 이전 물리FOV기준단일화방안대체.

- HZLENS0001 시스템 배율 변경 검증: 정책 테스트1건·11 Pro 세로 수평ON→0.5 UI1건 PASS. 최종11 Pro readback UltraWide3840x2160@60, sensor_zoom=1.0. 18 Pro Max0.5 단일표시는 확인했으나 isHittable 즉시/30초대기 모두 실패; 단순 지연으로 확정하지 않음. 클릭 가능성 원인분석·재검증 전에는 전체 항목 종료하지 않음.

## HZORNT0001 — 수평고정 활성화 시점의 세로·가로 유지
- 요청: 세로에서 켜면 기기를 가로로 돌려도 세로 유지, 가로에서 켜면 세로로 돌려도 가로 유지. 프리뷰·저장 영상 방향 기준을 활성화 시점에 고정.
- 원인분석: 현재 updatePhysicalDeviceOrientation이 물리 회전마다 updateVideoRotation을 호출하며, updateVideoRotation의 잠금 판정은 orientationLock에 의존. 처리형 수평 프리뷰의 videoPreviewDisplayRotation도 현재 cameraContentRotationDegrees를 사용. 수평고정 활성 시점의 방향을 별도로 유지하도록 두 경로를 함께 점검해야 함. 아직 실기기 재현·수정 없음.
- 해결방안: 수평고정을 켠 순간의 유효 방향을 세션 상태로 저장하고 프리뷰/녹화/저장 방향의 공통 기준으로 사용. 렌즈·해상도·FPS 변경에도 유지, 해제하면 자동 회전 복귀, 다시 켜면 그 순간 방향 재설정. 수평 보정 센서 수집은 계속 유지. 기존 사용자 설정/저장 포맷 구조 변경 없이 구현.
- 검증 기준: 11 Pro·18 Pro Max에서 세로ON→가로회전, 가로ON→세로회전, 해제→재활성화, 초광각 전환을 확인. 실제 카메라롤 저장본의 방향·크기·검은 프레임 여부 확인. 앱타깃 빌드만으로 종료하지 않음.
- 상태: 요청 수집·원인분석 완료, ㄱㄱ/전체진행 시 구현.

## PRTLAN0001 — 세로 파지 가로 촬영 플로팅 메뉴
- 요청: 휴대폰을 세로로 든 상태에서 가로 해상도로 촬영할 수 있도록 플로팅 메뉴에 옵션 추가.
- 원인분석: SensorPreviewMenuView 연결부에는 기존 Auto/0/90/180/270 센서 회전 옵션이 있으며 단일 카메라는 setSensorRotation으로 연결됨. 회전 각도 변경만으로 피사체가 똑바른 가로 구도 촬영을 보장하지 못하므로 결과 방향·크롭과 분리해 설계해야 함.
- 인터뷰 확정: 1번. 피사체는 똑바로 유지하고 가로 영상으로 저장. 센서출력90도 단순회전 방식은 제외. 세로 파지에서 실제 센서가 제공하는 시야 내에 가로 프레이밍 적용, 프리뷰에 저장 구도 일치.
- 해결방안: 답변에 맞는 가로 촬영 옵션을 기존 센서 플로팅 메뉴에 통합. 프리뷰와 저장 방향 일치, 실제 지원 해상도 표시; 센서 회전만 바꿔 물리 시야가 넓어진다고 주장하지 않음. HZORNT0001 활성화 시점 방향 고정과의 우선순위도 함께 정리.
- 검증 기준: 11 Pro/18 Pro Max 세로 파지 상태의 프리뷰 구도, 실제 카메라롤 파일 가로·세로 픽셀/트랜스폼/피사체 방향/검은 영상 여부 확인. 수평고정ON/OFF·초광각 전환 회귀. 요청 수집 단계이며 ㄱㄱ/전체진행 시 통합 구현.

## ALLTMP0001 — 전체 통합 실행 (승인됨)
- 우선순위: P0 촬영 안정성/자동화 → P1 방향고정·가로촬영 → P2 Video 인터벌·240fps → P3 전체 실기기·성능 → P4 전체 게이트 통과 후 push/TestFlight.
- 확정: 가로 촬영=Video만·정방향 크롭·확대 없음·선택 기억. 명시적 가로>수평고정 스냅샷>자동. 녹화 전 방향변경 가능, 변경 즉시 새 방향 고정. 240fps 정상 속도. 인터벌과 수평고정 동시 지원.
- 범위: MDM제한 항목 삭제. 과거 빌드의 중복 기능 검증은 최종 빌드로 통합. 전체 완료 전 최종 배포 보류.
- 상태표: docs/alltmp0001-validation-matrix.md. 현재 미검증 항목을 완료로 간주하지 않음.
- 원인 정정: Metal 완료대기는 이미 존재하여 동기화 누락 추정을 수정 근거로 사용하지 않음. HZFMT926D의 영구 Wide 고정은 후속 초광각 허용 요청으로 대체. CLI빌드 불가 기록도 상단 정정대로 폐기.
- 검증·산출물: build/validation/ALLTMP0001/ 및 각 요청별 결과, test.md에 명령·결과 기록.

- ALLTMP0001 중간 증거:11 Pro 집중52 PASS,TimeLapse 정책9 PASS,18 Pro Max 메뉴1 PASS/부분 구성 오류 주입 복구1 PASS. 실제 저장본11 Pro세로616프레임/18 Pro Max세로601프레임/가로611프레임 nonblack·오디오 확인. 물리 회전·전체 회귀·성능 목표 미완료로 관련 항목 유지. 18 Pro Max 초광각은 실제 터치 정상, AX isHittable 판정만 실패; UI가설 패치 되돌림.

- ALLTMP0001 추가:18 Pro Max 인터벌1초+수평+가로 실제 저장본1230×922/30fps/10프레임0.333초 확인.240fps 최초 인자 촬영은30fps로 적용되어 실패 분류, 실제 메뉴 선택 검증 중.

- ALLTMP0001/SESCMT925 원인 추가:18 Pro Max 초기 시작 중 모드전환이 startupTask를 취소한 뒤 accessState!=ready로 반환, 취소된 시작이 Photo 복구까지 실행해 unavailable 고착. 해결:초기 준비 중 제어 요청을 보류·완료 후 실행, 취소 작업은 오류 복구 제외. 검증:동일60회 스트레스에서 실제 세션 완료·cinematic→video·최종 촬영 준비 확인.

- ALLTMP0001 집중 회귀245건 중 기존 기대값2건 실패: c80079f2의 Photo 수평 프리뷰 videoDataOutput=true, de3e1ebd의 기본 locationTaggingEnabled=true를 옛 테스트가 false로 기대. 현행 정책과 nil 위치의 GPS 메타데이터 부재를 검증하도록 갱신, 제품 기본값은 변경하지 않음.

- ENHMIC9201/ALLTMP0001 재현:18 Pro Max의3개 마이크 경로는 live지만 MultiCam 비디오 출력 availableVideoCodecTypes가 빈 배열이어서 HEVC를 writer 생성 전에 거절. 해결:빈 목록+MultiCam+SDR HEVC/H264에서 실제 센서 크기와 기존 품질 정책으로 writer 설정 생성 후 AVAssetWriter.canApply와 canAdd/startWriting으로 지원 검증; HDR/명시 미지원 코덱의 거절은 유지. 검증:동일 Enhanced Mic 실제 녹화/저장 readback·오디오 확인.

- ALLTMP0001/VIDASPCROP925 신규 확인:full18 일반 녹화 원본607프레임/약10.1초(센서60fps)인데4:3 크롭 후304프레임30fps 저장. 수평 저장은60fps 유지. 원본과 크롭을 비교하는60fps 회귀를 추가해 원인 확인 후 수정하며,4K60 원본 UI 통과를 최종 저장본60fps 통과로 대체하지 않음.

- ALLTMP0001 FPS 크롭 수정 실증:최신 집중254 PASS/1 SKIP,18 Pro Max PhotoKit 저장본607프레임/60fps 유지 확인(crop60-saved18-r2).240fps 최종 저장본 후속 확인 중. 물리 회전·11 Pro 최신 빌드·전 성능 게이트는 계속 미완료.

- ALLTMP0001 재개: 사용자 기기 조작 중지 확인 후11 Pro 전체 자동 시나리오13443AC2로 재시작.18 Pro Max dual18-retry는 Dual Aspect thermal_fair SKIP 및 Dual waveform AX 개수 FAIL; 실제3 오디오 route 갱신 로그와 별도 대조하며 미완료 유지.

- ALLTMP0001 Dual 파형 실패 원인 확정:실패 UI hierarchy에서 GPS HUD=On,Dashboard 확인. 현행 dashboard는 파형을 숨기는 명시 정책이고 기존 테스트도 이를 검증함. 파형 테스트에서만 기존 HUD 메뉴로 Off 설정 후3개 표시·갱신·녹화종료 단언을 그대로 재실행(사용자 설정 저장 금지 옵션 유지).

- IP11OPT001/ALLTMP0001 재개13443AC2:사진10·영상1 저장 뒤 thermal_serious에서 다음 수평ON이off로 남아 recording_ready timeout. 첫 영상 종료→저장68.8초가 현재 병목,peak RSS209.5MB; 전체5영상·PhotoKit 재판독·성능20% 미완료. 수평 프리뷰3607 frames/p95 16.69ms 확인.

- ALLTMP0001 11 Pro 오류 식별:로컬 SDK AVError.h에서 -11872=AVErrorSessionHardwareCostOverage 확인. 수평 재구성 시 하드웨어 비용 초과이며 thermal_serious 동시 관측. 화질/FPS 하향 우회 없이 입력·출력 그래프 및 누적 세션 비용 재진단 필요. Dual 파형은 dashboard HUD 테스트 조건 교정 후1 PASS,PhotoKit 저장 검증은 별도.

- ALLTMP0001 시작10회:11 Pro XCUITest는 iOS automation mode 초기화 실패. 직접LaunchOnly10/10완료,median1.598초/p95 2.146초,thermal fair. 비교개선율 미확정. 자동조작 종료 후11 Pro 물리회전 사용자 확인 대기.

- HZORNT0001 사용자 실기기 확인:11 Pro 세로 수평ON→가로 회전 시 세로 구도 유지됨. 반대 방향·저장본 방향 검증은 별도 유지. HZUWDF0001 초광각 기본선택은 양기기 검증 완료,근거 test.md 및 build/validation/HZUWDF0001/.


## IC11LOG001 — 11 Pro 업로드 로그 판독·수정
- 원인:사용자 최신 iCloud 로그 업로드 후 수정 요청. Mac iCloud에는9/26 14:41이최신이지만11 Pro에9/27 01:12:59 내보내기원본확인.
- 해결:해당동일내보내기파일을기기에서읽어오류/설정/녹화와세션을대조하고확정원인만수정.
- 검증:수정전후관련실기기회귀및실제저장본,앱타깃빌드;동기화지연과앱오류구분.

- IC11LOG001 최신session28BD56A7:01:12:53 고정초점UltraWide에서focus(at:)가unsupported를throw하여이어지는expose도중단. focus미지원은진단후no-op하고노출지원은별도기존검사로처리. Enhanced Mic 사용시4032×3024→3840×2160/3840×2160@60→1920×1440@60 포맷fallback도관측,별도미완료로남김.
- IC11LOG001 초점오류수정실증완료:focus11.xcresult1 PASS,실제11 ProUltraWide터치에서focus미지원진단후오류0·셔터준비유지. Enhanced Mic 포맷fallback 항목은원인분리필요하므로본로그요청전체는아직삭제하지않음.


## HZREC27001 — 11 Pro 수평고정 녹화 실패 재발
- 사용자:수평고정 녹화 불가. 일반실행설정과이전테스트설정차이를포함해셔터→시작→종료→저장단계별최신실패확인.
- 해결:실패로그에근거해원인경로수정,현재설정/저장자료보존.
- 검증:실제사용설정으로11 Pro수평녹화·원본저장판독및관련회귀. 이전성공을이번실패통과로대체하지않음.

- HZREC27001 현재 증거: 일반 마이크 OFF 설정에서 녹화 파일 생성은 확인했으나 serious 발열로 후처리·Photos 저장 대기 및 180초 timeout. 10초 시나리오 중 5.65초 종료/Portrait 전환이 있어 비조작 재검증 필요. 최신 로그 무선 전송 실패로 USB 연결 요청 중; 수정 완료 아님.

## PHROT27001 — 사진 방향: 저장본 확인만 대기
- 사진 미리보기 재회전 효과는11 Pro 사용자해소확인. 후속확대·축소와가로버블도r10에서사용자“둘다정상”확인. PHJIT27001/BUBROT2701 완료증거는test.md로이관.
- r10 11 Pro3/3·18ProMax2/2자동회귀PASS. 실제손회전확인은11Pro이며18ProMax손회전통과로확장하지않음.
- 기존저장사진방향/구도원본판독은이번preview수정범위에서미실시. 이저장본확인게이트만유지. 명령·artifact: build/validation/PHROT27001/stutter-report.md.

## RECUI27001 — 녹화 중 하단 아이콘 중복 및 정렬
- 원인: shutterBar의 일시정지/녹화 중 사진 버튼과 bottomBar의 앨범/전환 버튼이 서로 다른 inset·offset으로 동시에 표시됨.
- 해결: 녹화 중에는 같은 bottomBar 위치에서 앨범을 일시정지로, 비활성 전환 버튼을 녹화 중 사진 버튼으로 교체. 대기 상태의 앨범/전환 기능은 유지.
- 검증: 앱타깃 빌드, 11 Pro 설치, 녹화 전/중/일시정지/종료 후 중복 없는 하단 확인. 실화면 검증 전 미완료 유지.

## SAVE270001 — 촬영 후 사진 보관함 저장 지연 개선
- 요청: 촬영 후 최대한 즉시 저장. 기존 촬영 자료 보존.
- 원인 확인: 일반 마이크 Video는 프레임별 denoise와 LUT를 우선 처리한 뒤 Photos 저장. 강화 마이크 경로는 denoise를 제외하고 있어 저장 시간 차이 발생. serious/critical 발열은 보정을 journal 대기로 보내 Photos 저장 지연(HZREC27001).
- 해결 방안 인터뷰: 원본 즉시 저장+보정본 추가 저장 또는 보정본 하나 유지+처리 최적화. 화질 저하/보정 생략으로 임의 우회하지 않음. 기존 originalAndProcessed 경로 및 순차 처리 슬롯 대기 검토.
- 검증: 동일 설정 실제 촬영 종료→원본/보정본 Photos 완료 시간을 각각 기록, 영상·오디오·해상도·FPS 판독. 후처리 대기를 즉시 저장 통과로 계산하지 않음.

## HZLIB27001 — 수평고정 알고리즘 라이브러리 통합·최적화
- 원인: 기하/계약은 CameraCore, 센서는 SensorEngine에 있으나 transform·angle filter·gyro stabilizer는 앱 HorizonLock.swift에 남아 있음. 고정 크롭이 매 프레임 동일 해상도에서도 삼각함수·임시 배열로 재계산됨.
- 해결: 순수 알고리즘을 기존 CameraCore 라이브러리로 이동하고 앱은 AVFoundation 프레임·녹화 연결과 표시 문구 유지. filter에 해상도별 단일 크롭 캐시(모드 reset 시 무효화), affineTransform 출력 치수 중복 계산 제거. 보정 감도·타임스탬프·크롭 정책·GPU 동기화 유지.
- 검증: 기존/최적화 계산 동일성(해상도 변경·reset·360도 경계), CPU 계산 비교, 앱타깃 빌드와 Horizon 회귀, 기기 설치. 실제 저장·체감 개선은 별도 실기기 증거 전 완료로 닫지 않음.

- HZLIB27001 진행: CameraCore 이동·캐시 최적화 구현, 동일성 25,938건·라이브러리 2건·11 Pro 회귀 62건 통과. Mac 계산 구간 74~78% 단축; 실제 영상/18 Pro Max/전체 성능 확인은 대기. 근거 test.md 및 build/validation/HZLIB27001/.

## ICLOG27001 — 최신 iCloud 업로드 로그 진단·수정
- 요청: iCloud 로그 확인 후 확인된 오류 수정.
- 원인분석: Mac iCloud ShotGuideLogs는 9/26 14:41이 최신으로 보이며, 11 Pro 로컬 업로드용 export는 9/27 01:58:35 존재. 최신 export 직접 확보 후 세션·오류·처리시간 교차검증.
- 해결: 로그로 확인된 미해결 원인만 수정. 과거 로그로 최신 HZLIB27001 오류를 추정하지 않음.
- 검증: 관련 집중 회귀 및 앱빌드, 필요시 실제 촬영 원본 판독. 빌드/설치만으로 완료 처리하지 않음.

- ICLOG27001 확인: 최신 세션 4E7E7B9C... 녹화 시작 약50ms, denoise 9637ms(render7872/audio1554/mux123). source만 없는 transient draw 4건은 첫 프레임/방향전환 대기. source guard를 GPU drawable/command 생성 이전으로 이동하고 대기 이벤트 분리; 3회·0.5초 stall 복구 임계값은 유지.

## LVHAP27001 — 격자 버블 중앙 도달 진동
- 요청: 격자 버블이 정중앙에 맞으면 진동.
- 원인: 기존 alignment는 좌우 roll만 판정하며 버블의 앞뒤 pitch 중심 판정·햅틱 없음.
- 해결: 실제 bubbleX/Y 두 축 모두 기존 정밀 밴드 0.5도 안에 진입할 때 한 번 alignment 햅틱. 0.9도 밖으로 이탈해야 재진입 진동 허용. 센서 초기 0값·비활성 화면·숨겨진 수평계는 진동 제외.
- 검증: 두 축/경계 떨림/재진입/비정상 센서값 정책 회귀와 앱빌드·11 Pro 설치. 실제 진동은 기기 확인 전 완료 처리하지 않음.

## HZFAST2701 — 수평고정 화면 보정 반응 개선
- 요청: 현재보다 훨씬 빠른 화면 보정.
- 분석: 센서는 이미120Hz/userInteractive, 프레임은 최신 roll을 사용. 최근11 Pro 로그상 보정render 약2.5ms/프리뷰 완료 약9ms/30fps. activation 전 prefetch는 있으나 start가 stop+estimator.reset을 호출해 예열을 버리는 결함 확인.
- 해결: 동일한 motion stream을 예열/실사용에서 공유하고 첫 인계 시 stop/reset 없이 handler만 연결. 일반재시작/실패는 기존 reset 복구 유지. 지속 반응과 활성화 지연 중 사용자 체감 구간 인터뷰 및 실측 후 추가 판단.
- 검증: 실제 CoreMotion 예열→인계 동작, Horizon 회귀·앱빌드. 큰 체감 개선/전체 지연 단축은 측정 전 주장하지 않음.

- HZFAST2701 현재: 센서 예열 인계 수정 및11 Pro 실제 CoreMotion 포함45건 통과·설치. 활성화 지연 경로 개선이며 지속 보정의 체감/전후 측정은 미완료. 사용자 느린 구간 인터뷰 대기.

- HZFAST2701 인터뷰 확정: 켜진 뒤 회전 중 수평이 유지되지 않고 흔들림. 이전 로그37프레임 motion-frame 차이 min37.02/median54.82/max65.07ms. 프레임보다 미래 roll을 사용하는 경로를 이력 내 frame-time 보간으로 교체(추가대기 없음), 시계차이>250ms/이력없음은 기존 latest fallback 유지.

## QUEUE27001 — 원본 저장·보정 처리 큐
- 원인: 보정 슬롯 대기와 원본 Photos 완료가 구분되지 않아 저장 지연·실패 상태를 확인하기 어려움. 같은 작업의 재시도와 복구가 오래된 journal을 재사용할 위험.
- 해결: 영상 원본 저장 coalescing을 보정 슬롯 앞에 분리, 사진 기존 take lock 유지, 복구 시 원본 먼저 저장. Current Status에 원본 상태·처리/대기 수 및 단계·실패 사유·실패 재시도, 완료 작업은 QUEUE27002 정책에 따라 목록에서 자동 제외. 기존 journal field/경로 유지.
- 검증: 신규/대기/연속/열/권한/종료재실행/재시도에서 원본 누락·중복·checkpoint 손실 없음. 자동 백분율 없음. 원본≤3초와 보정 완료를 별도 판정.

## BLUR27001 — 수평 Video 자동노출 회전 선명도
- 원인: 저장본의 모션블러·잔상·frame/motion 시각차·보정실패 폴백을 분리할 비교가 필요. 최신 roll 강제사용으로 해결하지 않음.
- 해결: 자동노출만 min(1/240,1/(2×실제FPS))를 포맷 범위로 clamp; 자동ISO·수동노출·해상도/FPS 유지. 렌즈/포맷별 baseline 복원, 적용1초후 실제 노출/ISO readback.
- 검증: 양쪽회전/빠른왕복/정지복귀/초광각/밝은장면/저조도 실제 Photos 원본과 보정본 비교. 수평OFF·수동노출 정책 복귀 확인.

- QUEUE27001 추가 진단: 11 Pro 기존 대기journal에서 이전 앱 데이터 컨테이너의 절대URL과 processedOnly 정책이 남아 있음(`pending11-sample.json`). 실제journal 위치의 동일상대take경로를 기준으로 read시 컨테이너prefix만 복원하고 Photos식별자 key·checkpoint URL도 함께 유지하도록 보완. App Group경로·journal schema 변경 없음. 다른take·외부URL은 재작성하지 않음. 실제기존대기분 원본복구와 중복없음 검증 필요.
- HZFAST2701/BLUR27001 실제회전: 2026-09-27 03:06 사용자11 Pro 세로→양쪽가로 왕복에서 수평유지·흔들림감소 확인. 30초원본0.942초 저장, 보정본28.493초, 두Photos사본각903프레임nonblack/PTS역행0/오디오확인. 원본·보정본 시각비교 및18물리회전은 대기.

- QUEUE27001 복구 확인: 기존11 Pro job EF497346의 현재컨테이너·원본Photos ID 확인 후 정상재실행에서 보정파일 생성 및journal종료. recovery11 집중21/21통과. 같은작업동시원본저장/Photos성공직후checkpoint유실의 중복방지 실거래 테스트 추가 검증중(합성fixture, 실제촬영화질 증거와 구분).

- QUEUE27001 중복방지 추가: Photos 파일명은 이전 절대경로 해시를 사용하므로 컨테이너 이동과 식별자checkpoint 유실이 겹치면 새경로 이름으로 중복 저장할 수 있음. 재배치된 원본의 실제 촬영시각과 이전 파일명을 Photos에서 먼저 조회하여 기존 ID를 복원하도록 보완. 저장형식·작업schema 추가 없음. 실제Photos 거래 회귀 예정.

## RECOV27002 — 18 Pro Max 녹화 중 미디어 서비스 재설정 복구
- 원인/근거: ALLTMP0002 실제회전 run9C1FCEBE에서 약25초에 AVFoundation -11819(mediaServicesWereReset), 원본745프레임/24.833초 조기저장. 녹화중 runtimeError 분기는 stopRecording 후 return해 기존 그래프 재구성이 누락됐으며, 자동화의 무조건 capture() 종료토글이 새녹화를 시도함. OS 서비스 재설정 자체 원인은 미확정, 앱 하드크래시로 분류하지 않음.
- 해결: finalization중 오류를 보존하고 원본마무리 후 기존복구경로로 새세션 구성. mediaServicesWereReset은 현재포맷·수평설정을 유지하며 preview만복구. 자동화는 녹화epoch/상태가달라지면 조기종료 실패로 기록하고 재녹화하지 않음.
- 검증: 앱타깃/집중회귀, 실제카메라에서 runtimeError알림주입 후 원본저장·preview복구·재녹화없음. 실제18회전30초 정상저장 별도 재검증. 실패본과diagnostics 보존.

- RECOV27002 현재:18집중200실행199PASS/1skip. 양기기 실제카메라 오류알림주입에서 원본저장후 새세션복구(18 0.955초/11 1.061초), 포맷·수평설정유지 및재녹화없음 확인.18정상30초회전재촬영 준비답변대기.11추가짧은영상은22/63프레임nonblack이므로 렌즈가려짐/밝은장면여부 확인대기; earlier903/903밝은회전증거와분리.

- ALLTMP0002/ENHMIC9201:18 Pro Max 충돌 메뉴 세 선택 모두 실제UI PASS(`microphone18-r3`), 지원1080p30 강화마이크 MOV·오디오·Photos PASS(`microphone18-r2`의 해당테스트).11 UI자동화 초기화실패는 유지.18 회전재촬영 및11 장면확인 답변대기, 전체완료/배포보류.

## STAB270001 — 손떨림 방지 실제 적용 검증
- 요청: 손떨림 방지 알고리즘이 제대로 동작하는지 검증.
- 초기 발견: 손 모양 메뉴는 소프트웨어 자이로 이동보정 대신 AVFoundation 안정화로 연결되어 있음. 수평고정 중에는 HW 안정화 정책이 off이고 SW translationEnabled도 false. Off는 별도 stabilization 설정(auto 기본값)으로 돌아감. 5/10/15% 표시와 실제 크롭 비율 일치 여부는 미검증.
- 현재 상태: 사용자 답변으로 18 Pro Max만 준비됨. 11 Pro 실제 촬영은 대기. 정책 테스트 4/4 및 Debug 앱타깃 빌드 통과. 명시적 `-ShotGuideUITestPerformanceStabilization` 옵션에서만 연결 상태를 읽고 8회 실제 녹화하는 진단 추가; 기능 정책은 변경하지 않음.
- 검증 계획: UI→설정→출력별 preferred/active 상태 및 실제 녹화 경로 확인. Off/Low/Medium/High × 수평고정Off/On을 정책 회귀와 두 기기 진단으로 대조. 실제 Photos 사본과 물리 움직임으로 체감/영상 흔들림 감소를 별도 판정.
- 기준: 지원·요청·실제 활성 값을 구분하고, 미지원/비활성/장면미준비는 통과로 계산하지 않음. 진단 추가가 필요하면 명시적 테스트 옵션에 제한. 검증 요청이므로 기능/화질/UI 정책은 임의 변경하지 않음.

- STAB270001 18 Pro Max 실제 결과: 일반 Video 녹화시 4강도 active=5/1/2/3, 수평고정은 전 강도 active=0 및 translation=false. 강도 변경은 대기 중 이전 service 값 유지, 녹화 시작 후 반영. Photos 사본 15개 1,414프레임 판독(검은 표본/PTS역행 없음, 오디오 있음). 기능 정상 판정 불가. `build/validation/STAB270001/report.md` 참조.
- 남은 게이트(재개 결과 반영): 양쪽 기기 비교 촬영은 실행 완료했으나 효율 입증은 보류. 확인된 설정 반영/Off 의미/수평고정 병용 문제 처리 및 재검증 필요. 이번 변경은 테스트 옵션 계측만.



- STAB270001 재개: 사용자가 남은 실제 흔들림 감소/11 Pro 검증 진행 승인. 18 Pro Max 선행 적용 상태 증거는 재사용하고, 11 Pro는 준비 확인 후 같은 8조합 실행. 물리 비교는 별도 명시적 테스트 옵션에서 일반 Video·동일 렌즈/1080p30·완전 Off(stabilization=off)/High를 비교. 손 아이콘 Off(auto)를 비교군으로 오인하지 않음. 수동 움직임은 반복 입력이 동일하지 않으므로 활성 상태/영상 증거와 정량 효율 판정을 구분.
- 재개 준비 확인: 두 기기 모두 준비됨. Physical 옵션은 완전 Off/High 두 경우에 각 15초 준비·15초 녹화를 수행하며 실제 active 값이 0/3인지 확인. 기능 설정 저장은 기존 NoPreferencePersistence로 억제. `resume/build.log` 앱 빌드 통과, 11 Pro 8조합 검증 실행 중.
- 재개 결과: 11 Pro 8조합, 두 기기 완전Off/High 각각15초 물리 녹화 완료. 실제 active0/3 확인, Photos14사본3,170프레임 유효 판독. RMS11=4.84/5.50,18=2.04/2.05로 이번 관측에서 뚜렷한 감소 입증 못함(입력/화각 불일치,11발열,약1/40노출). 18 첫 촬영 카메라버튼이벤트 선행으로 실패 제외하고 r2완료. 근거 `build/validation/STAB270001/resume/report.md`. 제품 정책 변경 없이 정상 판정 보류.

## STABPAIR01 — 동일 거치대 두 기기 동시 교차 비교
- 요청:11 Pro/18 Pro Max를같은거치대에고정하고Off/High를바꿔두번동시촬영. 사용자거치대/잠금해제/장면준비확인.
- 원인:이전개별손촬영은입력움직임·화각이달라효과입증불가. Off(auto)와진짜비활성을분리해야함.
- 해결:명시적테스트실행에서만일반Video/물리Wide/1080p30/fallbackOff/HorizonOff;1차11Off18High,2차11High18Off. 공통UTC시작예약과실제시작시각기록. 원본Photos사본추출,active0/3및동일조건확인후시차/화각차이를고려해비교.
- 검증:두회차각20초(첫5초정지/10초작은좌우흔들림/마지막5초정지),두기기전체저장·비검정·FPS·오디오·PTS확인. 반복입력의완전동일성/기기별OIS차이는한계로기록하고통계적효율확정과구분. 근거build/validation/STABPAIR01/및test.md.

- STABPAIR01 예비20초촬영은두기기active0/3및저장성공,관측시작시차0.654초. 호스트안내기록이시작18초/정지38초로20초녹화공통움직임구간부족; 효율분석제외. 최종교차각60초로확대해텍스트안내지연허용. 원본예비파일보존.

- STABPAIR01 유효A/B2 양기기각60초저장완료;사용자같은거치대/양회차00:10~00:40유사움직임실행확인. A관측시작차0.660초,B2차0.420초. active0/3교차확인.11Pro열A=fair/B2=serious로열동일비교게이트미충족. 실제파일분석중.

- STABPAIR01 최종:동시교차A/B2실행·원본판독완료,active0/3확인.4개7,267프레임유효. 화각차보정후뚜렷감소입증못함(교차보조비율약1.01),11열fair→serious/입력주파수1.3~1.7Hz로효율판정은보류. 정상열상태에서입력모션계측/더빠른미세움직임반복비교가남음. STAB270001기존설정반영·Off/Auto·Horizon병용문제는미수정. 근거build/validation/STABPAIR01/report.md.앱테스트프로세스종료완료.

## FMTMIC2701 — 선택 조합별 해상도·FPS와 실제 센서 표시
- 요청: Video 수평고정·Enhanced Mic·손떨림 조합과 현재 센서에 맞는 해상도만 표시. 조합 변경 시 최고 해상도와 해당 해상도의 최대 FPS 자동 선택. 이후 수동 선택은 메뉴 재열기에도 유지. 실제 센서 이름 표시.
- 원인: 자동 Video 메뉴가 다른 렌즈 포맷까지 합산하고 MultiCam/안정화 포맷 조건을 누락. 물리 센서 목록에 가상 센서 ID를 전달해 '-' 표시.
- 해결: 메뉴·기본 포맷·실제 포맷 선택에 공통 조합 필터 적용, 최고 해상도 우선 정책, 실제 constituent readback 표시. 기존 Horizon 중 HW 손떨림 off 정책은 효과 검증과 구분해 기록.
- 검증: 조합별 포맷/최대 FPS/수동 유지/센서 매핑 집중 회귀, 앱타깃 빌드, 양 기기 실제 메뉴 및 Enhanced Mic+Horizon 적용 상태 확인. 미실행 기기 게이트는 남김. 근거 build/validation/FMTMIC2701/ 및 test.md.

- FMTMIC2701 현재: 최종 Debug 앱타깃 빌드 통과, 11 Pro 집중 6 PASS. Enhanced/Horizon·수동 유지·손떨림 3단계 목록/실제 입력 3840×2160@30 확인. r3/r4 전체 UI는 critical thermal 경고로 실패(마지막은 세 기능 조합 메뉴 중단). 18 Pro Max는 passcodeRequired=true로 테스트 시작 전 중단. 정상 열 상태/잠금 해제 후 전체 재검증, 가로 안내와 HW off 안내 동시 표시, 새 카메라롤 검증 남음. 근거 build/validation/FMTMIC2701/report.md. 완료 삭제/배포하지 않음.

## FMTMX27001 — 조합 메뉴 최고 해상도 우선과 센서 readback 보강
- 요청/확정: 조합 변경 시 현재 FPS를 유지하지 못해도 최고 해상도를 우선 선택하고, 그 해상도에서 지원하는 최대 FPS로 맞춤. 수동 해상도 선택 후에는 선택값을 유지.
- 원인: Video 상단 해상도 팝오버는 활성 렌즈의 일반 포맷만 노출해 Enhanced Mic·수평고정·손떨림 조건과 메뉴 목록이 달라질 수 있음. 센서 식별자 readback이 없거나 매핑되지 않으면 현재 실제 센서가 표시되지 않을 수 있음.
- 해결: 상단 Video 포맷 팝오버를 조합 공통 정책으로 필터하고 선택 해상도의 허용 FPS 중 최댓값으로 설정. 물리 센서 ID가 불일치할 때 readback 이름, 유일한 센서 종류를 순서대로 매핑.
- 검증: 조합 교집합·최고 해상도/FPS·센서 매핑 회귀, 고정 DerivedData 앱 빌드 및 메뉴 UI. 실기기 빌드 실행/카메라 readback은 별도 완료 증거가 필요.

## FULLV27001 — ShotGuide 전체 리뷰·패키지·실기기 검증·배포
- 요청: 현재 main 대비 미커밋 ShotGuide 변경과 미완료 기능을 다방면 검토·수정하고, 수평고정 알고리즘을 라이브러리로 정리하며 package boundary에서 분리 가능한 순수 함수를 이동. 모든 기능을 증거 기반 검증하고, 검증된 변경을 main에 커밋·push한 뒤 TestFlight 업로드·Internal 그룹 및 테스터 화면 readback까지 수행.
- 원인/현재상태: main은 origin/main보다 7커밋 앞서며 31개 추적 변경 및 5개 비추적 파일 존재. 기존 test.md/temp.md에는 실제 기기·저장본·ASC 화면 검증 대기 항목이 다수 포함됨. 11 Pro의 직전 자동 UI 런은 critical thermal 경고, 18 Pro Max는 XCTest 준비 시 잠금 상태였음. 코드/증거 재검토 전에는 clean·push·배포 게이트를 충족했다고 볼 수 없음.
- 해결: 작업 범위와 과거 요청 ID를 보존해 현재 코드·diff·패키지 의존·검증 로그 전수분류. 수평 알고리즘/함수 이동·추가 최적화는 API/단위/경계 회귀와 full Debug/Release 앱 빌드로 확인. 불명확한 완료 기록은 실기기 재검증. 유효 증거가 있는 미커밋 요청을 함께 검토·커밋하고 main push readback. TestFlight 업로드 후 처리완료·Internal 그룹 빌드와 테스터 UI/API readback 확인.
- 검증: 변경된 정책 단위테스트, host package suite·boundary audit, 전체 XCUITest 가능한 경우 모두 실행, 고정 `build/dd-device` 앱타깃 Debug/Release BUILD SUCCEEDED, 11 Pro·18 Pro Max 기능·카메라롤 원본 검증, diff/secret/signing/version/ASC preflight. 미지원·잠금·열·권한 등 외부 게이트 실패는 미통과 상태로 남기며 그 상태로 전체검증 완료·push·TestFlight 완료라 보고하지 않음.
- 범위: ShotGuide만. 기존 변경·실패 로그·기기 사진/영상·보정 journal 보존. 임시 브랜치·worktree 미사용. 앱/서버/배포는 사용자 승인 범위에 포함되나, 외부 절차는 검증된 앱 빌드와 완료 조건이 충족될 때 실행.
- 실행 상태 (2026-09-27, 후속): main `835a0c2`/`ce069c4` push 및 TestFlight 90941 VALID/Internal API 그룹 연결 완료. ASC UI 재로그인 후 Testers 화면에서 그룹·테스터를 readback했으나 기존 90940 설치 상태만 보이며 새 90941 설치는 미확인; UI의 그룹 Build 탭 전환도 확인되지 않음. 18 Pro Max 실제 영상 저장 및 회전 캡처 XCTest 1/1, 11 Pro 조합 메뉴 1/1 및 10초 원본 저장 readback 통과. 11 Pro thermal serious로 나머지 고부하 검증은 냉각 전 보류. 모든 카메라 기능의 기기 회귀, 실기기 물리 회전 응답/수평 안정화 효율, 전체 IP11OPT001 및 최신 TF client 설치는 미완료. 회전 테스트 계획은 셸 변수 누락으로 skip되던 문제를 `.xctestplan`으로 수정해 다음 시행 가능. 상세 `test.md` 및 `build/validation/FULLV27001/report.md`; 완료로 닫지 않음.

## VIDENT2701 — 18 Pro 비디오 모드 진입 불가
- 요청: 업로드한 iCloud 로그를 분석하고 비디오 모드 진입 실패 수정.
- 원인: 미확정. Mac iCloud 최신 파일은 2026-09-27 02:51로 현재 제보 로그와 일치 여부 확인 필요; 연결 기기 진단도 수집.
- 해결: 실패 시점의 모드 선택·지원 포맷·세션 전환 경로를 대조해 확인된 원인만 수정.
- 검증: 앱타깃 컴파일, 해당 전환 회귀, 18 Pro 실제 Video 진입/유효 프리뷰 확인. 증거 test.md 및 build/validation/VIDENT2701/.
- 진단 경과: 18 Pro 직접 로그에서 14:32~14:34 Video 요청 19회 미반영 및 iCloud 업로드 진행 확인. 초광각→Spatial/Pano→Multi Camera→Video 자동 왕복은 각각 통과하여 실제 조작 차이 확인 필요. 실패 시 센서·포맷 진단을 추가한 빌드를 일반 실행하고 사용자 재현 응답 대기. 계측/자동화만 변경했으며 원인 수정 완료 아님. 상세 test.md VIDENT2701.

## MPHZN27001 — 멀티 포토 공통 수평고정
- 요청: 일반 사진과 같은 수평고정을 각 센서 미리보기와 저장 사진 모두에 적용.
- 원인: 저장 경로는 CameraCore.HorizonLeveling을 사용하지만 멀티 포토 타일에는 PhotoHorizonPreviewLevel이 연결되지 않음.
- 해결: 사진 프리뷰 보정기를 공유하고 센서 영상·초점 터치·초점 표시를 함께 변환, 타일 조작 UI는 유지. 기존 저장 라이브러리 경로 재검증.
- 검증: 공통 알고리즘 회귀와 앱타깃 빌드, 실기기 각 센서 회전 및 저장 사진 판독.
- MPHZN27001 상태: 공통 테스트 42건/앱 빌드 통과. 18 Pro XCTest 2회 모두 iOS automation mode timeout(테스트 미실행). 직접 설치 후 실제 회전·초점·저장 확인 필요.

## MPROT27001 — 멀티 포토 세로→가로 프리뷰 재회전
- 요청: 첨부 화면 녹화의 전환 시 뒤집힘 수정. MPHZN27001 후속.
- 원인: 15:21:10/18 기기 로그에서 세 센서 preview target/residual 90→0 확인. 고정 phone 캔버스인데 멀티 포토가 물리 방향 회전을 픽셀에 다시 적용. 일반 사진의 고정 캔버스 정책 누락.
- 해결: 멀티 포토 preview 전용 고정 캔버스 각도를 전달. 사용자 센서 회전 override 우선, iPad/명시적 방향 잠금은 기존 동작 유지. capture 각도는 변경하지 않음.
- 검증: 앱타깃 빌드 및 저장/회전 라이브러리 집중 회귀, 설치 후 양쪽 가로 실제 회전 확인. 증거 build/validation/MPROT27001/.
- MPROT27001 상태: 18 Pro 집중 회귀 3/3 및 앱 빌드 통과. 수정 앱 멀티 포토 실행, 실제 좌/우 가로 전환 응답 대기.


## HZBAND2701 — 사진·멀티 포토 45도 전환 폭 절반
- 요청: 45도 기준 수직↔수평 전환 중 보정이 약해지는 구간 폭을 절반으로 축소.
- 원인: 공통 PhotoHorizonPreviewPolicy는 30~60도에서 보정을 감쇠(45도 양쪽15도).
- 해결: 45도 양쪽7.5도인 37.5~52.5도로 축소. 변경된 실제 보정각에 맞춰 프리뷰 crop도 계산. 사진/멀티 포토 공통 적용, 저장 회전 및 Video 정책은 유지.
- 검증: 경계·양방향·연속성 공통 회귀, 앱 빌드, 18 Pro 설치. 체감 전환 검증은 사용자 확인.
- HZBAND2701 상태: 공통 회귀5/5, 앱 빌드 및18 Pro 설치/실행 성공. 실제45도 근처 전환 확인 대기.


## MCHZN27001 — 멀티카메라 Video 공통 수평고정
- 요청: 일반 Video의 공통 수평고정을 Multi Camera에도 적용.
- 원인: UI horizonSupported 및 single graph processor/지원판정/방향잠금이 Video에 한정. MultiCamCaptureService는 별도 전후면 recorder/delegate로 출력하며 수평 프레임 처리 연결이 없음.
- 해결안: 기존 HorizonLockFrameProcessor를 전후면 입력별로 연결하고 미리보기와 저장에 같은 보정 프레임 사용. 타임스탬프/오디오 동기/전면 미러링·방향잠금·취소/자원해제·HDR 및 포맷 교집합 검증. 개별/합성 출력 범위 질문 응답 대기. HW only/SW+HW 계약 유지.
- 검증: 정책/방향/미러/PTS 집중 회귀, 앱 빌드, 11/18 지원 조합 실제 저장 영상 판독. build/install만으로 완료 처리 금지.

## CNHZN27001 — 시네마틱 Video 공통 수평고정
- 요청: 일반 Video의 수평고정을 Cinematic에도 적용.
- 원인: 현재 Cinematic은 native movie output 및 cinematic focus/심도 정보 경로, Horizon은 별도 rendered-frame writer. 단순 mode==video 조건 확장은 기존 cinematic 원본 계약을 보존하지 못함.
- 해결안: 사용자 확정 — 편집 가능한 시네마틱 원본 + 수평 보정본 별도 저장. 공통 센서/보정 알고리즘 재사용 및 저장 큐·실패 원본 보존 경로 통합.
- 검증: cinematic 실제 지원 포맷·초점/심도 정보와 영상 수평/해상도/FPS/오디오를 각각 검사. UI 토글만 활성화하여 지원으로 표시하지 않음.

## MODEJSON01 — 모드별 JSON 설정 저장·복원
- 요청: 센서 및 촬영 설정을 모드별 JSON에 저장하고 재실행 시 복원.
- 원인: 기존 UserDefaults는 모드 공용 필드가 많고 시작 시 applyLaunchDefaults/identity LUT가 저장값을 덮음. modeFormats는 일부 포맷만 기억.
- 해결: 앱 내부 Application Support/ShotGuide/Settings/mode-settings.json에 버전·마지막 모드·모드별 명시적 프로필 원자 저장. 기존값 최초 이관, 모드 전환 전 저장/대상 모드 복원, 변경 debounce 및 백그라운드 flush. 손상 파일 보존 및 구버전 누락 필드 기본값 보완. 센서 회전/개별 해상도/레이아웃/LUT 포함. 시작시 수평OFF 기존 정책 유지.
- 검증: 재생성/모드 격리/누락 필드/손상·미지원 스키마 회귀, 앱타깃 빌드, 기기 JSON 산출/재시작 판독. 촬영 세션 상태는 영구 설정과 분리.

- MODEJSON01 검증 진행: 앱 빌드 PASS, 18 Pro Max JSON 집중 회귀 4/4 PASS, 일반 실행 JSON 생성·재실행 전후 동등 확인. 전체 모드 UI 변경 후 센서 실적용 및 11 Pro 회귀는 미확인으로 유지. 근거 test.md 및 build/validation/MODEJSON01/.

## PHOTOUI001 — 사진 플로팅 메뉴 글자 대비 복구
- 원인: 공유 SensorPreviewMenuView의 popover가 카메라 화면의 흰색 foregroundStyle을 상속하며 밝은 regularMaterial 배경에서 글자 대비가 사라짐.
- 해결: popover 콘텐츠에서 Color.primary를 명시해 시스템 밝기 모드에 맞는 글자색 사용. 카메라 위 플로팅 버튼과 레이아웃은 유지.
- 검증: 앱타깃 빌드, 사진 메뉴 실화면 대비 확인. 공유 메뉴의 센서·해상도·회전 하위 페이지에도 동일 적용.

## MPSENS0001 — 멀티포토 센서 변경 후 미리보기 불일치
- 원인: roleOrder 변경으로 SwiftUI가 기존 MTKView를 재사용할 때 register()는 targetAspectRatio만 갱신하고 WeakMetalView.role은 최초 센서로 고정. 메뉴/포커스는 새 역할, Metal 영상은 이전 역할을 참조.
- 해결: stateLock 내 기존 뷰 등록의 role도 새 선택값으로 갱신. 새 role의 보존 프레임에 needsDraw를 설정하는 기존 경로 유지; 캡처 그래프/레이아웃 재생성 없이 연결 수정.
- 검증: 앱타깃 build, 설치 후 멀티포토 후면 센서 교환 시 타일 영상·메뉴·포커스 일치 확인. 실기기 화면 확인 전 완료 처리하지 않음.

## MPRES00001 — 멀티포토 해상도 변경 효과 없음
- 요청: 선택 해상도가 실제 결과에 적용되는지 진단·수정.
- 현재 확인: 해상도 선택은 사진 저장 크기 경로에 전달되며 미리보기 포맷은 별도 최저 비용 고정. 숫자/저장본/프리뷰 중 재현 범위 확인 중.
- 검증: 요청·적용 해상도 로그와 저장 사진 원본 크기 비교; 미리보기와 저장 해상도를 혼동해 완료하지 않음.

## MPTELE0001 — 멀티포토 3× 초점·저화질
- 요청: 망원 센서 초점과 화질 진단·수정.
- 현재 확인: preview 시작 시 모든 센서의 가장 작은 MultiCam 포맷 사용; 연속 AF 설정은 이미 존재. 기기 로그로 포맷·초점·가용 센서 확인 후 수정.
- 검증: 실제 망원 영상의 선명도 및 초점 수렴 확인, 하드웨어 비용·기존 센서 미리보기 회귀 확인.
- MPRES00001/MPTELE0001 진행: 미리보기 최저 포맷 강제 선택 수정·선택/실제 포맷 계측 추가, 앱 build PASS 및 해상도 인코딩 회귀 3/3 PASS. 18 Pro Max 설치·실행 성공. 이후 로그 회수 소켓 오류로 실제 적용 포맷 판독 불가. 저장본 크기와 망원 실제 초점 확인 대기.
- MPTELE0001 추가 재현: 사용자 IMG_1586.PNG/IMG_1587.PNG — 18 Pro 일반 Photo 4× 흐림, 비교 앱 4× 상대적으로 선명. 11 Pro 설치본 정상. 코드상 하단 줌 프리셋은 물리 센서를 고정하여 최소초점거리/저조도 시 시스템 constituent fallback 경로를 차단. 원거리 재현 여부 질문 중.
- 사용자 후속 확인: 현재 18 Pro 설치본에서 가까운 곳/먼 곳 모두 정상. 검토하던 줌 버튼 가상 카메라 전환 변경은 설치 전 철회하고 기존 코드 복원. 일반 Photo 초점 정상 확인만 기록; 멀티포토 초점·해상도 게이트는 유지.
- MPTELE0001 멀티포토 재현 지속(16:36 첨부): 일반 Photo 정상과 별개. 터치 시 continuousAutoFocus 재설정만 수행하고, 렌즈 조정 관측 없이 350ms만 지나도 converged 처리하는 경로 확인. 터치는 one-shot AF로 새 스캔 시작, 멀티포토에서 동영상용 smooth AF 해제·초점 범위 초기화. one-shot 완료의 OS locked 상태를 확인한 뒤 연속 AF 복귀. 렌즈 위치/최소 초점거리/조정 관측 로그 추가; 이미지 선명도는 실기기 확인 대기.
- MPTELE0001 제공 HEIC 판독: 일반 4×는 6.93mm F1.8 광각 확대, 멀티포토는16.891mm F2.8 실제망원. 양쪽1/60, ISO100/200, 4032×3024/4224×2376. 멀티포토 저장본 흐림 확인. AF 수정 완료로 닫지 않음. 원본/수평보정본 동일촬영 비교 및 촬영 전 AF 게이트 확인 필요. 근접 시 물리망원 유지/광각 대체 명시 허용 정책 질문 대기.
- MPTELE0001 확정: 물리 망원 유지, 광각 확대 대체 금지. AF 스캔 완료여도 망원 렌즈가 근접 끝단(기존 0.05 기준)에 도달했으면 성공/잠금으로 표시하지 않고 거리 안내. 렌즈 위치는 거리 측정값이 아니므로 안내는 확정적인 Too close 대신 Near focus limit · Move farther away. 실제 근접/원거리 검증은 대기.

## PHYSTEL001 — 일반 Photo도 물리 망원 유지
- 확정 요청: 일반 사진 망원 배율에서도 실제 망원을 사용, 광각 확대 폴백 금지.
- 원인: 하단 4×는 물리 센서 지정하지만 자동/가상 센서 저장값 복원은 TripleCamera를 선택하며, 8× 같은 배율은 기존 렌즈를 유지.
- 해결: Photo 후면 자동/가상 센서는 시스템 표시 배율에 맞는 물리 센서로 해석. Photo 줌 프리셋도 해당 배율 이하 최대 기본배율 물리 센서 지정. 명시 센서 선택 유지. 망원 근접 끝단이면 탭 후 기존 상태 안내 사용. 멀티포토도 실제망원 유지.
- 검증: 앱타깃 build 및 실제 선택 센서/근접·원거리 초점 확인. build만으로 실제망원 저장 검증 완료하지 않음.

## ZOOMLABEL1 — 기기별 실제 센서 배율 표시 통합
- 요청: ShotGuide 모든 모드의 센서 배율 표시를 기기 실제 배율로 통일. 초광각 0.5/0.6, 광각 1, 망원 2/3/4/5 등 기기 값 사용.
- 원인: 멀티포토 MultiCameraRole.zoomTitle은 초광각0.5/망원3 고정. 다른 센서 메뉴 CameraLens.title은 FOV 추정 배율로 표기하여 시스템 하단 줌 배율과 불일치.
- 해결: 공용 CameraLens.title을 시스템 최소 표시 배율(minAvailableVideoZoomFactor×displayVideoZoomFactorMultiplier) 기반으로 변경. 멀티포토 타일/위치 메뉴/접근성도 실제 capability 물리센서 title 공유. 정보 없으면 임의 배율 대신 — 표시. 촬영 줌/렌즈 전환 로직 변경 없음.
- 검증: 서로 다른 시스템 배율/추정배율 회귀, 앱 build, 18 Pro 설치 후 망원4× 표시 확인. 11 Pro 설치본 변경 전 실제 확인 별도.
- CNHZN27001 추가 요청: 17:36 영상(8.716초)에서 시네마틱 기기 회전 시 영상이 다시 세로로 도는 현상. 프리뷰만 고정 portrait canvas를 사용하는 일반 Video와 달리 cinematic은 동적 sensor orientation을 사용해 이중 회전 가능. view/controller/service 프리뷰 방향 기준을 Video와 동일하게 수정. native cinematic 저장 방향은 독립 유지. 사용자 답변에 따라 native 원본과 별도 수평 보정본 저장으로 확정.

- CNHZN27001: 원본+보정본 분리 구현 및 정책 테스트/앱 빌드 통과. 18 Pro Max 잠금으로 녹화 자동화 미실행. 실제 저장 두 파일/심도 편집/오디오/회전 검증 전 완료 처리하지 않음. test.md 및 build/validation/CNHZN27001/ 참조.

- CNHZN27001 / 11 Pro 검증 요청(2026-09-27): 사용자 승인으로 최신 빌드 설치·실기기 회귀 실행. native Cinematic 지원 여부와 일반 Video/사진 수평 경로를 구분하고 미지원은 통과로 계산하지 않음. 검증 산출물 build/validation/CNHZN27001/iphone11/.

- CNHZN27001 11 Pro 회귀: 초광각 수평ON 선택/사진 방향 전환/일반Video Photos 저장 3/3 PASS. native Cinematic supported=false 로그 확인. 지원 기기의 시네마틱 원본+보정본 실제 판독은 미완료로 유지.

## CODERV2701 — 전체 코드 다방면 에이전트 리뷰·수정
- 요청: 전체 ShotGuide 코드 리뷰, 에이전트 독립 리뷰, 필요 라이브러리/패키지/리팩터링 및 검증.
- 원인/조사: 최근 촬영·센서·시네마틱·설정 저장 변경과 기존 모듈 간 회귀 가능성. 기존 미커밋 변경 보존, ShotGuide만 진행.
- 해결: 4개 독립 리뷰(촬영/동시성, 저장/복구, 멀티카메라/UI, 패키지/나머지 코드)와 통합 검토. 근거 있는 결함 우선 수정, 실제 중복 정책만 공통 패키지로 통합. 추측·미지원·실기기 대기는 별도 기록.
- 검증: 변경 정책 회귀·패키지 경계 감사·앱타깃 빌드, 가용 기기 집중 테스트. 기존 미완료 실기기 게이트를 빌드만으로 닫지 않음. 산출물 build/validation/CODERV2701/, 근거 test.md.
- CODERV2701 확인 결함/수정: (1) cinematic HDR 정책 앱/패키지 중복 및 preview 테스트 기대값 불일치 → VideoModes 공통 정책과 Video/Cinematic 회귀 갱신. (2) 중첩 모드 JSON 누락 필드에서 전체 복원 실패 → 기본값 병합 회귀. (3) 미래 사진 작업 schema를 재기록 → 지원 버전 검증과 파일 보존. (4) 긴 GPS 샘플 공백에서 오래된 상태 반환 → 10초 유효기간 일관 적용. (5) Cinematic 녹화 실패/지원·복구 경계 조사 중. 성능 비교 스크립트의 누락 시나리오 통과 여부는 최소 반례로 확인 중.
- CODERV2701 검증: 호스트패키지555건/Python6건 PASS, 앱타깃 BUILD SUCCEEDED, 11 Pro XCTest217PASS+Simulator전용1skip. 상세 docs/code-review-CODERV2701.md 및 test.md. 18 Pro Max 외출 중(사용자 확인)으로 시네마틱 실제원본/보정본·오디오·회전은 대기. Stop 마지막callback 경합 후보와 동적지원 mode/lens 실행계획 없는 성능완전성 한계도 후속검증 대상으로 유지.

## CROPBOX001 — 전체 모드의 실제 크롭 영역·해상도 표시
- 요청: 첨부 Video 화면에서 가로 촬영 시 저장 제외 영역을 어둡게 표시하고 저장 영역만 박스로 표시. 확대 없이 실제 크롭 픽셀 크기를 해상도로 표시.
- 원인: 가로 촬영 시 프리뷰 viewport 자체를 가로로 잘라 제외 영역이 사라짐. 상단 해상도와 exporter 크롭 계산이 분산되어 있으며 수평 보정 후 실제 raster와 출력 회전 해석을 일치시켜야 함.
- 해결: 기존 Video 촬영 방향(자동/가로) 정책을 유지하고 전체 프리뷰 위에 중앙 저장 박스·제외 영역 마스크 표시. 공통 픽셀 크롭 사각형을 프리뷰·해상도·저장 변환에서 재사용, 추가 확대/업스케일 금지.
- 검증: 세로/가로 원본·4:3/16:9·홀수 픽셀·회전별 크롭 및 표시 사각형 회귀, 앱타깃 빌드, 가능한 기기 UI·실제 Photos 저장본 대조. 실제 기기 불가 시 완료 처리하지 않음. 산출물 build/validation/CROPBOX001/.
- CROPBOX001 이전 증거: Video 가로 박스/마스크·실제 픽셀 표시 구현, 호스트 계산8건+11 Pro 생성영상 XCTest4건 PASS, 당시 앱타깃 BUILD SUCCEEDED. ALLTMP0003 승인으로 전체 모드 확장 중이며 새 통합 앱 빌드·실제 Photos 대조는 별도 게이트입니다.

## ACTION2701 — 액션 모드 수준의 강한 흔들림 방지 요청
- 요청: iPhone 액션 모드처럼 강한 안정화 사용, 현재 ShotGuide 손떨림 보정의 체감 부족 개선. STAB270001/STABPAIR01 기존 적용·효율 검증의 후속 대표 항목; 기존 ID와 증거 유지.
- 확인 원인: 일반 Video High는 cinematicExtended(3)에 고정, cinematicExtendedEnhanced(5) 선택·지원목록 부재. 손 메뉴 Off는 설정 fallback(auto)로 돌아가며 이전 18 실측에서 Off=5/High=3이었다. 수평고정 중 data 안정화 off 및 translationEnabled=false라 기울기 보정 외의 이동 보정이 비활성. 강도 5/10/15% 표시는 실제 크롭 수치를 보장하지 않음. 이전 대기 중 설정 미반영은 현재 controller 재구성 조건에 shakeStrength가 포함되어 있으므로 최신 빌드 재현 없이 현재 결함으로 단정하지 않음.
- 해결 방향: 기기/포맷의 실제 지원 API를 조사해 강화 안정화 전용 선택과 정확한 지원 포맷/최종 크롭 크기/실제 active 표시를 연결. 수평고정 병용은 HW 지연·프레임 PTS/센서 시각·중복 크롭을 검증하고 정책 수정. 단순히 false를 true로 바꾸거나 Apple 액션 모드와 동일하다고 표시하지 않음.
- 정책 확정: ALLTMP0003 사용자 승인으로 Action 옵션에서만 추가 크롭·필요한 해상도/FPS 제한을 허용. Off/Auto/Low/Medium/High/Action 메뉴와 구버전 동작 호환을 구현하며, 병용 미검증 Action+Horizon은 이유를 표시하고 설정을 보존합니다.
- 검증: 현재 선택/실제 적용/Photos 파일/화각을 분리. 동일 18 기기·동일 장면·동일 출력FPS·정상 발열에서 Off/현재High/강화 방식 비교, Apple Camera 액션은 별도 비교군. 수평고정 조합은 시각 정합·검은 프레임·PTS·오디오 및 실제 이동 감소 확인. 현재 정상 판정 보류.

## ALLTMP0003 — 승인된 전체 미완료 통합 실행
- 요청/우선순위: 저장·세션 → ACTION2701 → CROPBOX001 전체 모드/MCHZN27001 → 기존 기능·성능·리뷰 → 배포.
- 확정: 손 아이콘 Off/Auto/Low/Medium/High/Action 통합; Action만 추가 크롭·지원 해상도/FPS 제한 허용. 병용 검증된 Action+Horizon만 허용, 불가 시 기존 설정 유지.
- 확정: 크롭 박스는 모든 사진·영상 및 각 멀티 화면, 보정본 기준 실제 픽셀·추가 확대 없음. 시스템 내부 미공개 크롭은 임의 추정 금지.
- 확정: 멀티 수평고정은 선택된 개별/합성 출력 모두; 원본 보존; 사용자 ON 시 SW+HW 전환 표시, 별도 처리방식 변경이 없으면 OFF 때 이전값 복원.
- 해결/검증: 현재 코드·증거별 재분류 및 독립 구현/리뷰, 고정 build/dd-device 직렬 검증. Action 흔들림20% 및 IP11 성능20%/타지표10% 악화 기준과 기존 저장3초 목표 유지. Photos 실파일·방향·오디오·PTS·열 상태 확인. 미지원/skip/빌드만으로 완료 처리하지 않음.
- 배포: 모든 게이트 후 main push/TestFlight 처리완료/Internal 그룹·테스터 readback. 기존 사용자 변경 보존, 임시브랜치 없음. 근거 test.md, build/validation/ALLTMP0003/.
- 구현 반영: Action 선택/구버전 마이그레이션/포맷 지원/readback, 전체 크롭 공통 기하, MultiCam 센서별 원본·보정 분리/공통 PTS 합성, 콜백 drain·세대 보호, HUD/지도 촬영 시각 정렬. Action+Horizon은 병용 미검증 사유를 표시하며 현재 설정을 유지합니다.
- 초기 검증: 호스트 ShotGuideCameraKit XCTest 415건 PASS. 초기 컴파일 오류 수정 뒤 Debug r3/Release 앱 빌드와 11 Pro 집중 XCTest 47건 PASS. 이후 리뷰에서 종료 중 재진입·HW only 재실행 복원·크롭 확대 경로를 추가 수정 중이므로 최종 소스는 다시 빌드합니다. 양 기기 passcodeRequired=false 확인. 실제 촬영 준비 답변 및 사진/영상·성능 게이트 대기. 원본·실패 증거 및 시작 시 미커밋 diff는 build/validation/ALLTMP0003/ 보존.

- 후속 유효 검증: 11 Pro 집중 앱 XCTest334PASS/0FAIL/1Simulator전용SKIP, package418PASS 및 정책7PASS, 최종 Debug BUILD SUCCEEDED. 테스트 초기 컴파일 오류·오디오 시각 단언 실패와 수정 과정을 test.md에 보존했습니다. 실제 Photos·물리 회전·Action/IP11 두 묶음 비교 및 배포 게이트는 완료하지 않았습니다.
- 당시 빌드: Debug(debug-verified.log)/Release(release-verified.log) 모두 BUILD SUCCEEDED; 이후 r5~r18 수정 전 증거입니다. 두 기기 잠금 해제 상태 readback, 실제 촬영 준비 응답 대기. 실제 기능/성능 게이트 전 main 커밋·push·TestFlight는 보류하며 변경·자료를 그대로 보존합니다.

- 실기기 재개: 사용자 “준비됨” 확인. 18 Pro Max의 Action/Photos readback → 크롭/멀티/시네마틱 → 11 Pro 순서로 직렬 검증하며 물리 조작은 별도 안내합니다. 기존 실패 증거는 보존합니다.

- SAVE270001 최신 병목: 11 Pro 실제10초수평영상 원본Photos6153/6119ms로3초목표FAIL. recorder후1972×2630→1972×2628 재인코딩5281ms, Photos422ms. 기존writer에서최종center crop하는경로로중복인코딩제거중. 원본/보정실파일은유효하나저장속도항목유지. 증거 ALLTMP0003/original-queue11*.

- IP11OPT001 최신진단: 전체시나리오원본저장시간에priority보정대기가혼입(158306ms), mode/lens지표는graphready일뿐freshframe아님. 11Pro thermal2에서기준측정중단·실패증거보존. 지표경계수정 및동일열상태새기준필요;20%완료아님.

- SAVE270001 일반 Video 수평고정/일반마이크 저장3초게이트 추가통과: 11 Pro815/812ms(이전6153/6119),18 Pro347/369ms(이전4191/4196); 같은1972×2628/30fps 카메라롤 원본·오디오·PTS·검은프레임 및 완료큐제외PASS. Enhanced/다른모드/권한·종료·중복·전체성능은미완료로유지.

- ACTION2701 추가 리뷰: 적용 모드 표시에서 SDK raw4(Preview Optimized)를 Enhanced로 오표시하고 raw5(Action 실제값)/-1(Auto)를 Unknown으로 표시함. SDK 정의에 맞춰 표시를 수정하고 조합 UI 테스트를 새 Off/Auto/Low/Medium/High 선택 메뉴로 갱신; 실제 조합 재검증 필요.

- FMTMIC2701 cold-start 재현: Enhanced Mic ON 초기 자동 포맷이 조합 지원을 확인하지 않고 4032×3024를 골라 시작 전 충돌 경로에서 Camera unavailable이 됨. 자동 최초 선택에 기존 VideoCombinationFormatPolicy의 최고 지원 조합을 재사용하고 충돌 요청/대안을 진단에 기록하도록 수정. 수동 복원값은 변경하지 않으며 실제 재실행·촬영으로 검증 예정.

- ALLTMP0003/FMTMIC2701 최신: 11 Pro Enhanced Mic 최초 진입·실제 녹화저장 PASS 및 조합 정책9PASS. FMTMIC 최고 포맷/수동유지/Low까지 부분 확인했으나 thermal serious에서 Medium 메뉴 Not hittable·XCTest animation 대기로 취소(미통과). `test.md` 및 startup-combination11-r5 증거 유지, 냉각 후 남은 조합 재검증 필요.

- ALLTMP0003/CROPBOX001 r7: 18 일반가로Video3024×2268/수평가로Video1972×1478 표시·Photos사본일치2PASS. 사진/타모드게이트유지. CNHZN27001은자동SpatialCapture오디오준비오판정으로HZ해제·원본만저장FAIL,수정중. MCHZN27001은5자산생성후raw back 초기16.7ms공백/AVReader검정1프레임분석중. MPHZN27001은18이nearFlat로보정각도없음; 세워진실기기검증대기.

- ALLTMP0003 r8: 멀티포토Wide HZ OFF 두선택해상도실파일일치PASS, 전체센서/수평효과게이트유지. NativePhoto초기Pending수정후r9재검증중. Cine준비판정복구했으나보정writer실패로원본만저장, MCHZN보정영상오디오시작134/304ms지연으로미완료.

- IP11OPT001 r15현재묶음: 시작11회(전용재시작10+전체1),모드20/렌즈20,프리뷰60초×2,사진10/영상5실행완료. 원본Photos613~1026ms(열상태2),전체실행중thermal0→1→2. freshpreview실측2/40(나머지native경로미계측),동일조건2묶음없어20%게이트미완료. main push/TF보류유지. CNHZN r14원본+보정Photos자산2/metadata/전체프레임PASS,후속중복aspect재인코딩제거검증필요;CROP Photo r15표시+실파일+갱신PHAsset PASS. MCHZN은4개저장후PiP선두emptyedit실패수정중.

## YYY927ST01 — YYY CAM 유료 App Store 페이지 및 아이콘 (2026-09-27)
- 원인: 사용자가 앱 이름 YYY CAM, 미화 10달러 유료 판매 및 아이콘 변경 요청. App Store 상세 페이지와 미니멀 YYY 모노그램+렌즈 방향 확정.
- 해결: 현 ASC 메타데이터/가격을 확인하고 이름·설명·가격을 설정, 앱 표시 이름과 신규 아이콘 반영. 기존 기능 변경 보존.
- 검증: ASC 저장 후 readback, 아이콘 규격/앱 번들 표시 이름 확인, 앱타깃 빌드. 실제 판매/새 아이콘 스토어 노출은 제출·심사·출시와 구분.

- ALLTMP0003 r17: 앱·테스트 컴파일 성공, 집중92건중91PASS/1FAIL(기존품질순서검사). PiP leading-empty-edit 회귀와 HorizonRecorder14건PASS, 실제18시네마틱/멀티카메라재촬영중. IP11full은0프레임프리뷰+38/40실프레임전환누락으로비교REJECTED유지. 명령/증거test.md참조.

## YYY927TF01 — YYY CAM 새 로컬·비공개 GitHub·TestFlight (2026-09-27)
- 원인: 사용자 요청으로 새 로컬 YYY CAM, private GitHub YYY-CAM, 새 버전 TestFlight 배포.
- 해결: 원본 작업 보존, 소스 복사 후 신규 private 저장소 생성, 버전/빌드 증가, archive/upload, ShotGuide Internal 연결.
- 검증: 로컬·원격 snapshot 일치, signed archive 및 upload 성공, ASC VALID, 그룹 빌드와 테스터 화면 readback.

## RELCOORD01 — 배포 채팅과 승인된 양방향 조율
- 요청: 사용자가 현재 미검증 항목·필수 수정 파일 공유와 지속 조율을 직접 승인했습니다.
- 원인: 별도 YYY CAM 배포 폴더가 원본 미커밋 상태를 이전 시점에 복사했고 버전1.0.1/92701·iOS27+·iPhone전용 브랜딩/설정 변경을 수행 중입니다. 최신 기능 수정 누락이나 공유 DerivedData 동시 빌드 위험이 있습니다.
- 해결: 최신 코드/테스트 파일 목록·SHA256·증거·열린 게이트 전달, 브랜딩/프로젝트설정 보존, 원본의11Pro/iOS26.7 회귀와 배포본지원범위 분리. 현재 main push/TestFlight 조건은 모든게이트통과이며 임의완화하지 않습니다.
- 검증: 배포채팅의 파일 병합/해시 확인 및 빌드시간 인계 readback. 배포채팅은 원본검증 종료까지archive대기/실기기설치안함을 회신했습니다. 최종소스인계대기.

- MCHZN27001 최신r23: 실제Photos원본2+보정2+PiP1 독립재판독UI PASS, 각298실프레임/검정0/PTS회귀0/첫A/V최대29.8ms,thermal0. 내부edit누락거부회귀도r21PASS. 물리회전·미러링·다른포맷전체게이트는열림. 기록test.md 및multicam18-r23* 참조.

- ALLTMP0003 r24추가: 18 EnhancedMic저장PASS, RAW리뷰부모AX식별자전파결함수정중(원본DNG저장/실제이미지는정상), DualAspect원본우선비동기단계/단일소스메타데이터에맞지않는검증을실제Photos파생본판독으로보강중. 타임아웃증가없이기존180초예산유지.

## DUASAV0001 — Dual Aspect 센서 원본 보존 및 중복 크롭 수정
- 원인: ALLTMP0003 r26 검증에서 DualAspectLensCaptureService.stopRecording이 센서 원본을 크롭하고 원본을 정리한 뒤 결과를 반환하여, 원본 우선 저장 큐도 크롭본을 원본으로 취급했습니다. 원본 저장 전에 약2초의 크롭·판독이 추가되며 이후 큐의 독립 Dual Aspect 처리와 중복됩니다.
- 해결: Photos 저장 경로에서는 센서 원본을 즉시 반환·보존하고, 원본 저장 후 큐에서 최종 세로·가로 출력을 한 번만 생성합니다. 기존 작업 복구 및 다른 모드 경로는 보존합니다.
- 검증: 집중 생성영상/정책 회귀, Debug/Release 앱 빌드, 실제Photos 센서 원본2+크롭2의 픽셀/방향/프레임/오디오 대조 및 재촬영 가능 상태 확인. 완료 증거 전 항목 유지.


- DUASAV0001 최신r28/r29: native선저장→crop1회구현,집중19PASS 및Debug/Release앱타깃컴파일PASS. r28/r30실촬영은18 thermal_fair로SKIP,실파일4개및DUAUI00001 liveguard원인확인은남겨둡니다. 11r31개발서비스RPC도10초timeout으로재시작후회귀대기. 현재기능소스인계는RELCOORD01 release-handoff-r31.md,최종배포완료아님.

## REVIEW2801 — 현재 미커밋 코드 다방면 리뷰 및 수정
- 요청: 사용자 코드 리뷰 및 수정 지시. 촬영·동시성, 저장·복구, 설정·UI/기하를 독립 검토합니다.
- 원인: ALLTMP0003 구현과 r31 인계까지 변경 범위가 커졌고 Dual Aspect 등 새 경로에 실기기 미검증 조건이 남아 있습니다.
- 해결: 현재 파일/호출 경로를 대조해 재현 가능한 결함만 수정하고 기존 변경·브랜딩·원본 자료를 보존합니다. 배포 채팅과 빌드 시간 및 추가 패치 해시를 조율합니다.
- 검증: 발견별 실패→수정 회귀, 영향 패키지 검사 및 앱타깃 컴파일. 장치 조건 때문에 못 한 실기기 항목은 분리 유지하고 전체 통과로 보고하지 않습니다.
- 확정 결함: 완료된 Dual Aspect/멀티카메라의 선택적 sync.json 저장 오류가 원본 전달을 중단하는 경로, 사진/멀티포토 크롭 박스가 수평 보정과 함께 회전해 실제 저장 경계와 어긋나는 뷰 순서. 각각 오류 격리 및 크롭 오버레이를 영상 수평 회전 뒤에 적용하도록 수정합니다.
- REVIEW2801 검증: Debug 앱·테스트 컴파일, 집중 회귀 최신22건PASS, Release BUILD SUCCEEDED/exit0. 4파일 최종patch/해시는 build/validation/REVIEW2801/ 참조. 원본 Photos 전체 오류복구와 사진/멀티포토 물리 회전 크롭 일치 검증은 남겨둡니다. Debug 클래스 중복 로드 경고는 배포 바이너리와 분리 확인 중이며 MDB_MAP_FULL 원인은 미확정으로 로그만 보존합니다.
- REVIEW2801 인계: 최종4파일 패치/해시를 배포 채팅에 전달했고 공유DD 슬롯 반환. Debug 테스트 중복 링크 경고는 Release 번들에는 없음을 확인했으나 테스트 구성의 해소는 미완료. 실기기/실저장 판독 및 배포채팅 병합 readback 전까지 항목 유지.

## PREVUI2801 — 앨범 뒤 모드 숨김과 보정 미리보기 단일 표시
- 요청: 앨범 버튼 뒤 모드 글자 노출 제거, 수평고정 시 보정 화면만 표시.
- 원인: 모드 항목 가림 판정에 앨범 영역 누락. 멀티카메라 보정 레이어가 원본 레이어 위 작은 크롭창으로 배치돼 중첩 표시됨.
- 해결: 앨범 영역의 모드 텍스트/터치 제외, 보정 중 원본 숨김 및 보정 프리뷰 한 개 표시. 모든 모드/멀티카메라 한정 범위 인터뷰 병행.
- 검증: 앱타깃 빌드 및 해당 표시/가림 회귀. 저장 픽셀·포맷·파일 경로는 변경하지 않음. 실제 기기 표시 확인은 별도 기록.
- 인터뷰 확정: 보정 화면 단일 표시는 첨부 멀티카메라 모드에만 적용. 사진/일반 비디오의 크롭 박스/표시 정책은 유지합니다. 수평고정 중 native layer 숨김, 보정 view를 pane 전체 bounds에 fit, 해제 시 native 복원. 앨범에 겹치는 모드 항목은 opacity/터치 판정에서 제외합니다.

- 현재 18 Pro Max 화면에서 앨범 뒤 텍스트 제거 확인, hosted 레이아웃 회귀4건 통과. UI 앨범 hittable 검증은3회 실패해 미완료로 보존; 별도 MultiCam 수평고정 화면 검증 진행.
- PREVUI2801: 별도 수평고정 ON/OFF UI1건 통과, 전면 단일 보정 화면 시각 확인. 후면은 OFF부터 어두워 밝은 장면 확인 대기; 앨범 자동화 hittable 실패도 미완료로 유지.


- CROPINIT28 완료 증거로 최신 표시 정책 갱신: 멀티카메라는 단일 보정 화면 위 저장경계 노란 테두리를 표시. 첫 촬영 전 MultiPhoto/MultiCam 박스와 전후면 밝은 화면은 실기기 확인 완료(test.md CROPINIT28). 남은 PREVUI 게이트는 앨범 자동화 hittable 실패입니다.


## LAND432801 — Video 가로4:3 정방향 프리뷰·저장
- 요청: 가로 프레임 안 피사체90도 회전 수정, 세로 파지에서도 upright 가로4:3 영상 촬영. 기존 PRTLAN0001 승인(크롭, 업스케일 없음) 기준.
- 원인분석: 수평처리 프레임은 고정90도 프리뷰 캔버스에 전달되는데 SwiftUI가 활성화 방향으로 다시90도 회전. 저장 transform과 source dimension도 활성화 방향을 사용해 보정 좌표와 혼동.
- 해결: 일반Video 수평보정 프레임의 표시/저장 픽셀 방향은 고정 캔버스 기준, 활성화 방향은 최종 크롭 비율에만 적용. 명시적 Landscape 선택은4:3로 설정하고 센서회전override보다 우선. 자동촬영의 수평고정 활성화 방향 정책은 유지.
- 검증: 방향/크롭 집중회귀와 앱타깃 빌드, 18ProMax Photos 원본의 크기/PTS/밝기 및 세로·가로 실물피사체방향 확인. 물리 확인 미완료는 열린상태 유지.

## LANDCHK281 — 실제 가로 파지 전 모드 프리뷰·저장 대조
- 요청: 11 Pro 세로·18 Pro Max 가로 파지에서 각각 비디오/멀티/사진의 프리뷰·녹화 중 화면·실제 저장본을 대조. XCTest 방향 강제 없이 기기가 보고한 물리 방향을 기록하고 Photos 원본 사본을 판독.
- 분석/해결: LAND432801 좌표 수정 최종앱빌드 후 일반Video 수평OFF/ON, MultiCam, Photo, MultiPhoto 직렬 검증. 실제 방향/해상도/프레임 또는 사진파일 판독. 문제 재현 시 해당 경로만 수정.
- 완료조건: 각 모드에서 미리보기와 실제 저장의 피사체방향/출력크기가 일치함을 입증; 미지원/skip/가림/연결실패는 통과 제외.

- LANDCHK281 18r1: 시네마틱/MultiCam/MultiPhoto 저장 자동검사3PASS지만 실프레임 판독에서 시네마틱·MultiCam후면 보정본이 원본대비90도회전 확인→방향은미통과. MultiCam은 start()후 setOrientation()으로초기base0이이미래치됨. 시작전에센서별base설정. 시네마틱은원본capture각과보정writer각분리. 일반Video/Photo검증의Action잔존·기기좌표전치·초기임의탭도수정하며실파일검증재시도. 11r2는약4분동안테스트메서드미진입→연결상태질문및대기실행중단(기능통과아님).

## APTOP28001 — 조리개 메뉴 상단 이동 (2026-09-28)
- 요청: 설정의 조리개 메뉴를 상단 메뉴로 이동.
- 원인: 시네마틱 조리개 adjustmentTile이 expandedPanel 안에 있어 설정을 열어야 조절할 수 있음.
- 해결: 시네마틱에서 비활성인 Live Photo 위치에 조리개 popover를 배치하고 기존 설정 타일 제거. 기존 바인딩·지원 범위·0.1 단계·기본값 복원·녹화 중 차단 유지. 다른 모드 및 촬영 파이프라인 변경 없음.
- 검증 기준: Debug 앱타깃 BUILD SUCCEEDED, 상단 조리개 접근·조절·복원 및 기존 설정 중복 제거 확인. 실기기 조절 확인은 빌드 성공과 별도 기록.
- 상태: 구현·Debug 앱타깃 빌드·18 Pro Max 설치 완료. 실제 상단 메뉴 터치·조절·기본값 복원 확인은 대기. 증거: build/validation/APTOP28001/, test.md. LANDCHK281 방향/저장 검증 게이트는 별도 유지.


## ALLTMP0004 — 전체 미완료 실행 (2026-09-28, 승인됨)
- 원인: 구현/회귀와 실제 기기 완료 상태가 혼재. main 2e0fcc2·clean 기준으로 모든 기존 ID와 실패 증거를 재대조.
- 해결 순서: 11 통신·LANDCHK281 방향·DualAspect 저장/재촬영·큐 → 전체 기능/조합/UI → 물리회전/Action/IP11 성능 → 최종 Debug/Release·main 반영·배포 채팅 인계.
- 인터뷰: 두 기기 모두 수동 조작 가능. YYY CAM 판매·계약·가격·TestFlight는 기존 배포 채팅 담당, 이 채팅은 ShotGuide 수정/검증/main 담당.
- 검증: 각 요청 기존 기준 유지. PhotoKit 실제 리소스 사본, 두 비교 묶음 성능20%/악화10%, 정상조건10초영상 원본저장3초. 새출력 추가/지원skip/빌드로 실기기 통과 대체 금지.
- 상태: 실행 시작. 11 프로세스조회·물리 방향 확인, 독립 촬영/저장/UI리뷰 진행. 산출물 build/validation/ALLTMP0004/ 및 test.md.

- ALLTMP0004 r1: 11재시동으로통신복구.18가로Cine/멀티기술검사2PASS지만PiP전면90도회전불일치확인하여MCHZN27001열림. Cine/멀티후면저장방향수정효과확인.11세로3PASS/HZPhoto AX표시축1FAIL. MultiPhoto표시축과공통geometry/AX수정, PiP합성회전추적진행. 세부test.md및ALLTMP0004폴더.

- ALLTMP0004 r2: Photo 표시geometry13/13 PASS(초기테스트타입컴파일오류수정). DualAspect 원본밝음/보정첫검정1frame 재현, 4Photos리소스와PTS/luma를실패전보존하여원인확인. PiP회전identity우회는원시픽셀확인으로반증하여적용안함. 모두실기기재검증대기.

- ALLTMP0004 r5/r6: 앱·러너빌드 성공/처리집중9PASS, 실제DualAspect보정2개 첫검정제거확인. 원본2에66.667ms내부framegap이남아전체FAIL유지; 재촬영검증진행. MultiCam전면원본의입력buffer회전잔여각추적중.11자동화승인/18물리방향응답대기, 전체게이트·배포보류.

- DUAUI00001은 ALLTMP0004 r4 실제18연속두촬영·Photos4+4·셔터idle 재진입 증거로 완료하여 요청절을제거했습니다. 과거실패기록은보존, DUASAV의r3간헐적입력누락은미해결유지.

- MCHZN27001/ALLTMP0004 r7: source connection applied회전을 native writer target에서차감; corrected writer불변. 앱러너빌드/방향집중4PASS. 18실기기현재portrait로가로사전조건실패하여실촬영판독미완료. source-r7.sha256.json 및test.md참조.

- VIDRES924/FMTMIC2701 ALLTMP0004: combo18-r1에서지원readback720p와실제메뉴1080/4K불일치확인. 일반Video의기존확정720/1080/4K허용과9/24추가atLeastHD720을9/20UI1080필터가가리고있음. Video조합정책은720이상(기존Action실지원예외유지), Video메뉴는그정책목록을중복필터없이사용. 타모드/멀티포토1080정책유지. XCTest초기choice를명시적Off로고정하고기존저해상도페이지까지순회해실제지원목록동등성과센서적용을검증.

- FMTMIC2701 ALLTMP0004 r2: 720/1080실제선택·FPS·재오픈유지, Low/Medium/High조합지원목록까지통과. High+수평고정상태문구가구형shakeStrength만보고새stabilizationChoice를무시해표시단언FAIL. 실제적용정책과같은effectiveVideoStabilizationChoice를사용하도록수정후동일시나리오재검증.

- FMTMIC2701 ALLTMP0004 r3: 18 Pro Max 전체 조합 메뉴·실제 해상도/FPS·수동720/1080 유지·센서명·High+수평고정 HW off 안내 1/1 PASS(221초). 11 Pro 전체 조합과 실제 저장/방향 기준은 미완료로 유지합니다. test.md 및 combination18-r3.xcresult/attachments 참조.

- LANDCHK281 11 r4: 잠금해제 readback 정상이나 UI automation enable timeout 재현, Photo 테스트 본문 0건. 일반 XCTest10PASS와 구분하며 기기 측 UI 자동화 승인/서비스 확인 필요. 실패 xcresult는 photo11-r4.xcresult에 보존, 기능 미통과 유지.

- ALLTMP0004 최신: Debug r11/Release r1 앱타깃 빌드·Release 서명검증 PASS, Swift 소스 해시 일치. 18 조합 메뉴 r3 PASS. 11 UI 자동화와 18 실제 가로 촬영·물리 Action/성능 및 나머지 게이트 미완료로 main commit/push/배포 보류. 18 Multi Camera 프리뷰 실행 상태, 자동 녹화 없음.

## VIDFIT2801 — 가로 Video 미리보기 화면 맞춤
- 요청: 가로 Video에서 중앙에 작게 표시되는 미리보기를 화면에 맞춰 크게 표시. 첨부 1-사진-1.jpg 기준.
- 원인 분석: 가로 저장 크롭이 아닌 전체 원본 비율로 viewport를 fit해, 노란 저장 영역이 화면 중앙에 작게 표시됨. 기존 미커밋 변경 보존.
- 해결: 전체 저장 구도를 최대화하는 fit 방식으로 진행(인터뷰 답변 대기 중 기본 가정 고지). 일반 Video의 가로 출력에서 최종 크롭 비율을 viewport에 적용, 기존 aspect-fill로 저장 제외 원본 여백만 잘라 표시. 노란 박스는 viewport와 일치. 기존 렌더러의 터치 역변환을 함께 재사용하며 저장 픽셀/방향/다른 모드 정책은 유지.
- 검증: Debug 앱·러너 build-for-testing PASS(build/validation/VIDFIT2801/build-r1.log). 기존 CROPBOX 실제 가로 수평 Video 테스트로 저장 경계·Photos 크기·스크린샷 검증 중. 빌드로 실기기 통과 처리하지 않음.

- VIDFIT2801 현재: Debug 앱 빌드·18 Pro Max 설치 통과. 가로 실기기 검사는 물리 방향 readback portrait로 사전조건 실패, 실제 UI/저장 PASS 아님. 가로 Video 수평고정 상태에서 저장 화면이 노란 경계까지 크게 보이는지 확인 필요. 전체 저장 구도 fit 가정이며 fill 선호 답변은 대기.

## CINFRT2801 — 시네마틱 전면 미리보기 90도 회전
- 요청: 시네마틱 전면 카메라가 반시계 방향 90도 돌아가는 현상 수정. 첨부 1-붙여넣은-이미지-1.jpg 기준.
- 원인 확인: 18 Pro Max 전면 UltraWide 시네마틱 센서는 capture/preview 기준0도인데 앱의 portrait canvas는90도 고정. 실제 로그에서 native connection/processed buffer 모두90도로 적용됨(B8C7986D 세션). 후면 센서는90도이므로 전후면 공통 상수가 결함.
- 해결: iOS27 RotationCoordinator의 기기 방향별 정적 센서 회전각을 세션 구성 때 조회·캐시하고 Cinematic preview/HZ 원본 방향 잠금/프레임 기준/별도 보정 writer에 동일 적용. 이전 OS·다른 모드 정책은 유지. 기존 미커밋 변경 보존.
- 검증: 관련 방향 회귀, Debug 앱타깃 빌드, 지원 기기 전면 시네마틱의 프리뷰·실제 저장 방향 대조. 미지원/skip/기기 미연결은 기능 통과 아님.
- 현재 증거: Debug 앱·러너 빌드 PASS, 방향/LUT 회귀2/2 PASS, 18 Pro Max 전면 Cinematic Photos 실제 촬영1/1 PASS. 수정 후 buffer/target/remaining=0/0/0 확인. 원본·보정본 오디오/PTS/밝기 통과. 단 천장을 향한 face-up 상태라 실제 세로 얼굴/가로 회전 육안 확인 대기; 완료로 닫지 않음. 상세 명령·산출물 `test.md`, `build/validation/CINFRT2801/`.
- 후속: 전면 공통 수정·최신 Debug/Release 및 사진/Video 검증은 FRMIR28001로 통합. 물리 회전·방향 게이트 공유. 좌우 움직임은 MIRACK2801 사용자 기대 동작 승인으로 검증 제외.

## FRMIR28001 — 전면 전 모드 회전·미러링 재검증 및 수정
- DEV1128001 실행 제한: 사용자가 18 Pro Max를 회사에 가져가므로 이후 실기기 실행은 11 Pro만 사용. 18 재연결·사용 가능 통지 전까지 18 조회/설치/실행/자동촬영 금지. 18 전용·물리 검증은 대기 유지.
- 요청: 첨부 영상처럼 전면 시네마틱뿐 아니라 Video도 돌아가고 좌우 동작이 반대인 현상 수정. CINFRT2801 육안 게이트를 포함하며 기존 검증과 실패 증거 보존.
- 원인 분석: 기기별 전면 센서의 정적 장착각, native/data preview 적용각과 mirror 여부, UI 잔여 회전 및 저장 transform을 모드별로 대조. 화면 녹화는 증상 증거로만 사용.
- 해결: 하드코딩된 전면 방향과 미러 중복·누락 경로를 공통 센서 정책으로 교정. 사용자 후면·기존 저장 설정 보존, 임의 배율·화질 변경 없음.
- 검증: 비대칭 표식 기반 방향·미러 회귀, 앱타깃 빌드, 18 Pro Max 전면 사진/Video/Cinematic 미리보기와 실제 Photos 사본 대조. 11 Pro에서도 지원 경로 회귀. 육안 미확인/실행 실패를 통과로 처리하지 않음.
- 추가 확인: 전면 Video HZ 활성화 시 후면 UltraWide를 고르는 결함 수정. 전면 Photo HZ의 live video-output 추가에서 -12780 발생 후 후면으로 복구됨을 r2 로그로 확인하여 해당 출력 전환만 세션 정지 후 재시작하도록 수정. r4 실제 전면 유지·오류 재발 없음 확인.
- 최신 증거: Debug/Release 앱타깃 PASS, 18 전면 Video OFF/ON 실제 Photos 2/2 PASS, Photo OFF 1 PASS/Photo HZ 전면 유지·실파일1 PASS, Cinematic 원본+보정1 PASS, 11 방향·미러·모드복원6/6 PASS. Photo HZ 촬영 순간 roll=nil이라 실제 회전 보정은 미검증. 물리 기기 회전·실제 수평 보정과 멀티카메라 합성(발열 resourceConstrained 실패) 게이트 유지. 손 좌우 움직임은 MIRACK2801 사용자 기대 동작 승인으로 추가 검증 불필요·출시 blocker 제외(실측 통과와 구분). 셀카 기본값 SELFMIR281은 ON·누락 필드 복원 검증 완료로 test.md에 이관.

## CRTONE2801 — Creator 센서 1개 + 스크립트 레이아웃
- 요청: 크리에이터 모드에 센서 1개와 스크립트를 함께 표시하는 레이아웃 추가.
- 원인 분석: 기존 스크립트 배치는 Prompt Top/Bottom/Side로 분리되어 있으나 Creator 카메라 영역은 멀티카메라 프리뷰 경로 사용. 단일 화면 표시와 실제 단일 센서 촬영 정책을 함께 확인해야 함.
- 해결 계획: 기존 스크립트 편집·스크롤과 배치 설정을 재사용하여 단일 센서 레이아웃 추가. 선택 센서의 미리보기·녹화 일치, 설정 복원 및 기존 복수 센서 레이아웃 보존. 사용자 1번 확정: 센서 선택 가능, 기존 상단/하단/옆 배치 유지, 스크립트는 저장 제외. 단일 센서 실제 촬영 그래프로 전환하고 모드 JSON 복원.
- 검증 기준: 단일 센서 선택과 프리뷰/실제 저장 일치, 스크립트 동작·배치·재실행 복원, 앱타깃 빌드. 11 Pro만 실기기 검증하며 18 접근 금지 유지.

- CRTONE2801 현재: 단일 센서+스크립트 구현, 모드 JSON 및 실제 그래프 집중9PASS, 후면11 Pro UI·녹화·Photos저장1PASS. 이후 크롭 구도와 수평고정 버튼 지원조건 보완. 전면/최신UI 검증은11 Pro자동화초기화 timeout 반복으로 재시동확인대기; 완전검증완료로닫지않음. 실패와성공근거 test.md 및 build/validation/CRTONE2801/.

## ALLTMP0005 — 11 Pro 전체 미완료 실행·내부 배포 (승인됨)
- 원인: 중복된 과거 검증과 최신 미완료 경로 혼재. Creator 최종 전면/UI 검증 및 저장·방향·성능 증거 부족.
- 해결: 기존 ID/실패 보존 후 증거별 재분류; Creator→저장/세션→방향/크롭/PiP→설정/성능 순으로 구현·검증. 가로 Video 전체 구도 fit, PiP 작은 창 내부만 대상.
- 검증: 11 Pro만 사용, 18 접근 금지. 고정 build/dd-device 직렬 실행, Photos 실리소스·물리회전 별도 판정. 성능20%/악화10% 및 원본저장3초 목표 유지.
- 배포: 11 핵심 기능 게이트 통과 후 main commit/push 및 TestFlight Internal 그룹·테스터 readback. 18 전용/성능 목표 미완료는 공개 제한으로 유지; 자동화 장애로 11 핵심 검증 불가 시 배포 보류. 자료 삭제/임시 브랜치 금지.

- ALLTMP0005 실행: 11 Pro 잠금 해제 확인, Creator UI 러너 automation-mode timeout으로 본문0건 FAIL. 재시동/USB 사용자 응답 대기. 설정·큐37PASS 및 실제Photos거래/생성영상 PiP·회전6PASS. 작은PiP범위확정+기존UI+최신회귀로 PIPBLK2801 완료 이관. 핵심UI/촬영/성능 미완료로 commit/push/배포 보류.

## TFREL28002 — 사용자 직접 요청 TestFlight 90943
- 원인/범위: 사용자 홀딩 이후 내부TestFlight 빌드업 직접 지시. Creator 단일 센서 현재 변경 포함.
- 해결: 기존43PASS/Debug·Release 증거 재사용,90943 archive/서명/upload/VALID/Internal 그룹·테스터 readback.
- 제한: 11 UI초기화·Creator전면/최종UI·물리회전 등 미완료 유지. 이번 직접 배포 지시로 내부배포만 진행하며 기기조작/전체검증은 재개하지 않음.

- TFREL28002 현재:90943 VALID·Internal attach204/그룹116개 currentBuild=true·테스터1명API확인. 소스bbb0468 main push. 웹authResult=FAILED로최신그룹/테스터화면readback대기(배포완전확인아님). 로그인복구후웹확인만재개,중복업로드금지.

## ACTBTN2801 — iPhone 동작 버튼 연결
- 요청: iPhone18 동작버튼으로 앱연결. 원인분석: CameraCaptureIntent/ControlWidget는존재,사용자연결발견성·실행/촬영이벤트경로확인필요.
- 해결: 확정: 앱을 열자마자 마지막 모드로 사진 촬영/영상 녹화 시작. 명시적인 foreground App Shortcut에 일회성 요청을 연결하고 실제 카메라 준비 후 실행한다. 일반 앱 실행과 기존 잠금화면 카메라 Intent는 유지하며 시스템버튼할당은 사용자 설정으로 안내한다.
- 구현: 앱 전용 `ShotGuideOpenAndCaptureIntent`/App Shortcut, foreground 인증, 마지막 모드 준비 후 1회 촬영/녹화. 중복 요청 병합, 기존 녹화 중 start-only, background 취소, 30초 만료, 동일 버튼 release 중복 방지.
- 검증: Debug 앱 BUILD SUCCEEDED, TEST BUILD SUCCEEDED(실행 아님), AppIntent/Shortcut 메타데이터 readback, 실제 요청 객체의 Mac 실행 8개 불변조건 PASS. 설치·18 물리 동작 버튼/차가운 시작/잠금 해제 후 촬영은 홀딩. `build/validation/ACTBTN2801/`.

## AIRREC2801 — AirPods 녹음
- 요청: AirPods착용시동시녹음. 원인분석: 기존단일Video외부입력우선·CaptureSessionBluetoothHQ설정존재. 수동AVAudioSession은allowBluetoothHFP만설정,모드별경로차이확인필요.
- 해결: 확정: 아이폰 내장 마이크 + AirPods를 별도 트랙으로 동시 녹음. 모델은 Pro 2/3 미확정이므로 실제 경로로 지원을 판정한다. iOS 26.2 dualRoute/multiRoute/allowBluetoothHFP 공개 API와 입력 채널 매핑 확인. 적용 모드/연결 해제 정책 인터뷰 진행. 착용 감지와 입력 가용 상태를 혼동하지 않음. 실기기 작업은 사용자 외출에 따른 홀딩 유지.
- 검증: 입력선택/전환/해제회귀,앱타깃빌드,실제AirPods저장본오디오·동기 readback. 미지원조합은묵시대체하지않음.


## ALLTMP0006 — 승인된 통합 구현 (2026-09-28)
- 원인: 중복된 과거 실기기 게이트와 신규 ACTBTN2801/AIRREC2801, Watch 포함 심사 차단 혼재.
- 순서: Watch 제외 기존 Release 후보 분리 → 저장/세션 → 모든 영상 AirPods 녹음·동작 버튼 → 기존 기능 회귀/리뷰.
- 확정: 실기기 홀딩 유지. 모든 오디오 영상 모드 내장+AirPods 독립 MOV 트랙; AirPods 우선, 동시 입력 미지원시 AirPods 단독 표시. 충돌 Enhanced/Spatial 일시중지, 설정보존. 연결끊김은 영상/내장 계속, 중간 새연결/재연결은 다음 촬영부터. 시네마틱 편집원본 보존+결과본 분리.
- 출시: Watch 소스 보존하고 임베딩/의존성 제외, 기존 Release 기능만 새 1.0.1 빌드로 upload. 신규 기능 제외. 배포 채팅과 기존 초안/메타데이터 유지.
- 검증: 고정 build/dd-device 직렬 Debug/Release·정책/타임라인/복구 회귀, 실제 기기/Photos/성능 게이트는 미완료 유지. 산출물 build/validation/ALLTMP0006 및 요청별 폴더, test.md. 기존 사용자 변경/자료 보존, 임시브랜치 금지.

## STORE28002 — 실제 시뮬레이터 UI 기반 스토어 이미지 수정
- 원인: 기존 HTML 재현 UI가 실제 위젯과 다르고 핵심 사용 장면 전달 부족.
- 해결: 실제 시뮬레이터 UI 캡처를 보존하고 예시 카메라 사진만 제작·삽입. 수평고정은 기울어진 폰/수평 영상, 그리드는 직접 그린 가이드로 반복 구도, HUD는 자전거 속도·고도. AirPods 녹음 문구는 출시 후보 지원 근거 확인 후 반영.
- 검증: 후보 일치 확인, 실제 UI 원본 및 합성 영역 증거, 한영 이미지 크기·가독성·ASC 교체 readback. 메인에 기존 이미지 최종 제출 보류 전달. 실기기 접근 금지 유지.

- ALLTMP0006 출시 분리 결과: `731f90f` push 및 기존 기능 1.0.1(2) 심사 제출 완료(WAITING_FOR_REVIEW, AFTER_APPROVAL). Privacy 게시 완료. Internal 그룹 빌드 화면 확인, 별도 테스터 화면 readback은 남음. 신규 기능 미포함·실기기 HOLD 유지. 최신 기준은 docs/development-status.md.
- AIRREC2801 리뷰 수정 완료(실기기 검증 별도): 이전 take 시각 초기화, 활성 그래프만 오디오 소유권 변경, 실제 Enhanced 적용값 분리, 실패 계획 보존, 시네마틱 원본 유지, 두 출력 독립 트랙, durable job 내부 CAF 사본. 앱타깃/실미디어 자동 테스트 통과, 실기기 통과 아님.

- ALLTMP0006 전체 인벤토리: `docs/alltmp0006-validation-matrix.md` 및 `build/validation/ALLTMP0006/backlog-inventory.json`. ALLTMP0004/5 증거 재사용, 과거 TF 항목은 APPREV2801에 연결, 기존 실패 이력 보존. 실기기 홀딩으로 미확인 기능을 완료 처리하지 않음.

- AIRREC2801 자동 검증: CameraContracts 41 + 실제 생성 미디어 7 PASS, 최종 Debug 테스트 빌드 PASS(실행 아님). MOV 트랙 이름 보존 실패를 QuickTime 전용 키로 수정 후 디코딩한 두 신호/이름/회전 readback PASS. 실제 iPhone/AirPods 채널·연결해제·pause 동기·Photos 검증은 HOLD 유지.

- ALLTMP0006 최종 오프라인 검증: 같은 소스의 Debug TEST BUILD/Release BUILD 및 Release 서명 PASS, 정책41+실미디어7 PASS. ACTBTN/AIRREC 실기기 확인과 기존 전체 실기기 게이트는 계속 HOLD.

- ALLTMP0006 신규 구현 로컬 main 커밋 `89d05dd`(원격 미전송). 기존 출시 패키징 `731f90f`는 push 완료. 현재 TestFlight/심사 제출본은 기존 기능 1.0.1(2), 새 동작 버튼/AirPods 기능 미포함.

## NGHTHZ2801 — 야간(저조도) 모드가 수평고정 시 비활성화 (Video·Photo·Multi 전부 활성화)
- 요청(2026-09-28): 야간 모드 비디오에서 수평고정을 켜면 야간 모드가 동작하지 않음. iCloud `Test` 폴더에 비교 사진, 방금 로그 업로드. 야간(저조도) 모드를 Video·Photo·Multi 전부에서 활성화.
- 증거 상태: iCloud 동기화 지연으로 Mac에 `Test` 비교 사진·최신 로그 미도착(최신 로그 9/27 14:30). 동기화 후 실제 device 상태·포맷·저조도 부스트 값으로 원인 확정.
- 원인분석(코드 1차): `CameraCaptureService.swift:4792` `device.automaticallyEnablesLowLightBoostWhenAvailable = settings.mode == .timeLapse` — 저조도 부스트가 `.timeLapse` 모드에서만 켜지고 일반 Video/Photo/Multi에서는 코드상 꺼져 있음. 수평고정 활성 시 최대 지원 해상도·초광각 등 강제 포맷 전환(HZ43LOCK01/HZUWDF0001)이 저조도 부스트 미지원 포맷을 선택하면 야간 처리가 더 확실히 무력화될 수 있음. `device.iso > maxISO*0.45` 기반 lowLight 판정은 진단·타임랩스 스냅샷 용도로만 사용됨(:1958,:6024). 실제 저조도 부스트가 수평고정 포맷/그래프에서 꺼지는지 로그로 확정 필요.
- 해결방안(설계, 증거 확정 후 착수): (1) 저조도 부스트 활성 조건을 timeLapse 한정에서 Video/Photo/Multi로 확장하되 사용자 야간 옵션/지원 여부에 따라 적용. (2) 수평고정이 강제하는 포맷 선택이 저조도 부스트 지원 포맷을 유지하도록(가능 시) 하거나 미지원 시 사유 표시. (3) Multi/Photo 경로에도 동일 저조도 정책 연결. 화질·기존 UI 임의 변경 금지, 요청 범위만.
- 검증 기준: 동기화된 로그로 수평 ON/OFF 시 실제 선택 포맷·`isLowLightBoostSupported/Enabled`·ISO 대조. 수정 후 Video·Photo·Multi 각각 저조도 장면에서 수평 ON에서도 야간 처리 적용, 실제 Photos 저장본의 밝기/노이즈 비교. 빌드만으로 실기기 통과 처리하지 않음. 실기기 HOLD 규칙 준수(사용자 재개 지시 전 기기 조작 금지).
- 구현(2026-09-28): (1) `CameraCaptureService.configureDevice`에서 `automaticallyEnablesLowLightBoostWhenAvailable`를 `settings.mode == .timeLapse` → 모드 무관 `true`로 변경(지원 시). 수평고정은 같은 device를 유지하므로 Video/Photo에서 수평 ON에도 야간 부스트 유지. (2) `MultiCamCaptureService.configureIfNeeded` graph 구성 후 front/back 두 device에 저조도 부스트 활성화. 시스템이 실제 어두운 장면에서만 부스트를 켜므로 밝은 곳 영향 없음. Debug 앱타깃 BUILD SUCCEEDED, 11 Pro/18 Pro Max 설치 완료.
- 실기기 검증 대기: 어두운 실제 장면에서 Video·Photo·Multi 각각 수평 ON/OFF로 촬영해 카메라롤 저장본 밝기/노이즈 비교(대표님 물리 촬영 필요). iCloud 비교 사진·로그 동기화 후 실제 포맷·부스트 값 판독. 증거: build/validation/NGHTHZ2801/.
- 실기기 1차(2026-09-28 22:44, 18 Pro Max, 프리뷰 스크린샷 6장 IMG_1845~1850): 후면 Video 수평 OFF(3024×4032·30)=어둡지만 장면 보임, 수평 ON(1972×2628·30)=거의 검정. 전면 Photo 수평 ON/OFF 모두 검정. 기본 카메라=후면 비디오 4K60 1/60 장면 보임, 전면 사진 야간모드(달 3초·1/8s·EV1.0) 얼굴 선명.
- 원인 재분석: ① 후면 Video 수평 ON 암전의 주원인은 BLUR27001(CameraCaptureService.swift:4812~4832) — Video+수평고정+자동노출이면 activeMaxExposureDuration을 1/240s로 제한(모션블러 억제 의도 설계). 기본 카메라 1/60 대비 약 2스톱 어두움 + ISO 한계. ② 1차 수정(automaticallyEnablesLowLightBoost)은 최신 iPhone에서 isLowLightBoostSupported=false일 가능성이 높아 사실상 효과 없음(로그로 확인 필요). ③ 전면 Photo 암전은 수평 무관 — 별도 원인(프리뷰 노출 상한/포맷), 저장본 확인 필요. ④ 기본 카메라 사진 야간모드(다중프레임 합성)는 서드파티 공개 API 없음 — 동일 효과 불가, 긴 노출+고ISO 허용으로 근접만 가능.
- 해결안(결정 필요): BLUR27001을 되돌리지 않고 '적응형'으로 — 장면이 어두울 때(ISO가 format.maxISO 근처 도달 시) 노출 상한을 1/240→프레임 길이(1/30)까지 풀고, 밝을 때만 1/240 유지. 전면 Photo는 저장본·로그로 원인 확정 후 착수.
- 구현(2026-09-28 22:5x): 적응형 셔터 상한 — adaptHorizonLowLightExposure(0.5s 주기). 1/240 상한에서 ISO≥maxISO×0.95면 프레임 길이(1/30)로 완화, 완화 중 1/240 환산 ISO<maxISO×0.6이면 복귀(히스테리시스). 진단 이벤트 horizon_low_light_exposure_limit. Debug BUILD SUCCEEDED, 18 Pro Max 설치·실행. 실기기 저장본 판독 대기.

## BUBHAP2801 — 수평계 버블이 가운데 오면 진동
- 요청(2026-09-28): 버블이 중앙에 오면 진동.
- 원인분석: 진동 코드는 이미 있음(ShotGuideCameraView.swift `.sensoryFeedback(... trigger: monitor.isBubbleCentered)`, 진입 시 1회, 녹화 중 제외). 체감 안 되는 원인 후보 ① `.alignment` 피드백이 매우 약함 ② Video/Multi는 캡처 오디오 세션이 마이크를 잡아 시스템이 햅틱을 음소거(setAllowHapticsAndSystemSoundsDuringRecording 미설정).
- 구현: `.alignment`→`.impact(weight: .medium)`, 앱 시작 시 AVAudioSession.setAllowHapticsAndSystemSoundsDuringRecording(true). 녹화 중 미진동 정책은 유지. Debug BUILD SUCCEEDED, 18 Pro Max 설치·실행. 실기기 체감 확인 대기(Photo/Video/Multi 각각).

## APRALL2801 — 조리개 조절을 모든 모드에서(카메라 선택 시)
- 요청(2026-09-28): 조리개 조절을 선택된 카메라가 있으면 모든 모드에서 가능하게.
- 원인분석: 현재 조리개는 Cinematic 전용 simulatedAperture(AVFoundation Cinematic 캡처 API, format.min/maxSimulatedAperture). iPhone 물리 조리개는 렌즈별 고정이라 다른 모드엔 하드웨어 조절 API가 없음.
- 해결방안(결정 필요): (1) Photo/Portrait — 깊이/인물 매트 기반 소프트웨어 배경 흐림(사진 후처리) (2) Video/Multi — 실시간 소프트웨어 흐림은 성능·품질 부담 큼. UI만 노출하고 동작이 없으면 안 되므로 모드별 적용 범위 인터뷰 필요.

## LUTPHT2801 — 사진 모드에서도 LUT 분리(인물/배경) 촬영
- 요청(2026-09-28): 사진 모드에도 LUT 분리 촬영.
- 원인분석: supportsRegionalLUT가 `.portrait || .cinematic`만 허용(CameraCaptureController.swift:777). 분리에는 인물 매트가 필요한데 사진 모드는 portraitEffectsMatte/세그멘테이션 매트 전달이 꺼져 있을 가능성.
- 해결방안: 사진 모드에서 인물 매트 전달 활성화(지원 기기) → 저장 시 DeferredPhotoProcessing 경로로 인물/배경 LUT 적용, 프리뷰는 Portrait와 동일 경로 재사용. 매트 미지원 카메라(일부 전면/망원 조합)는 전체 LUT로 폴백.
- LUTPHT2801 구현(2026-09-28 23:0x): supportsRegionalLUT에 `.photo` 추가(CameraCaptureController.swift:778). 사진 저장 경로(enqueueSinglePhoto regionalLUT)·마스크(깊이→인물매트→Vision 폴백)는 모드 무관이라 재사용. Debug BUILD SUCCEEDED, 18 Pro Max 설치. 실기기 저장본 판독 대기.
- APRALL2801 결정(대표님, 2026-09-28): 2번 — Photo·Portrait·Video·Multi 전부 소프트웨어 배경흐림 조리개. Cinematic은 기존 하드웨어 경로 유지. 구현 위임 세션 진행 중.
- APRALL2801 추가결정(2026-09-28 23:07): 하드웨어 가변조리개 지원 기기(18 Pro Max)는 실제 렌즈 조리개 우선. iOS 27 SDK 헤더 확인: Format.minLensAperture/maxLensAperture·recommendedLensApertureStops·supportsExposureModeCustom(lensAperture:duration:iso:), device.setExposureModeCustom(lensAperture:duration:iso:), autoLensAperture/currentLensAperture, lensAperture readback. 배포타깃 26.0이라 #available(iOS 27) 가드. 미지원 기기는 소프트웨어 흐림 폴백. 이전 위임(e3b181e5)은 변경 없이 소실돼 재위임(5f048c0e).
- APRALL2801 구현(2026-09-28 23:34, 위임 5f048c0e): 하드웨어 경로 — HardwareApertureCapabilityStatus(CameraFeatureModels), 판별·configureDevice 조리개우선 setExposureModeCustom(lensAperture:duration:iso:)·라이브 setHardwareAperture(CameraCaptureService), MultiCam per-side 적용, UI 범위 min~maxLensAperture·권장 stop 스냅·"f/req → f/applied". 소프트웨어 폴백 — SoftwareApertureRenderer(f/16≈0, f/1.4=24px), 프리뷰·사진 저장 적용, 하드웨어 활성 시 자동 억제. Debug BUILD SUCCEEDED, 18 Pro Max 설치(바이너리가 모든 수정 소스보다 최신 확인).
- 갭 정정(2026-09-28 23:4x): 세 번째 위임(43513867, e3b181e5 재시도분)이 동영상·멀티 저장본 흐림을 배선함 — 녹화 종료 시 activeSoftwareApertureFNumber 전달(CameraCaptureController.swift:8500), 녹화 후 LUT export 패스에서 적용(DeferredCaptureProcessing.swift:1829/1964, LUT 없으면 identity LUT). 직접 grep 확인. 최종 트리 재빌드 BUILD SUCCEEDED, 18 Pro Max 재설치(로그 $KIROCREW_SCRATCH/apr-final-build.log).
- 실기기 검증 대기: 18 Pro Max 각 모드 조리개 이동 시 lensAperture readback·심도 변화 저장본 확인.

## STBAPP2801 — 흔들림방지 팝오버 'Selected · High / Applied · Off'
- 문의(2026-09-28): Applied가 뭔지, 선택도 안 되고 상태도 안 바뀜.
- 원인: Applied는 녹화 연결의 실제 적용값(activeVideoStabilizationMode) 표시(선택 불가한 상태 텍스트). Video+수평고정이면 VideoStabilizationPolicy.videoDataOutputPreference가 하드웨어 흔들림방지를 강제 .off(수평고정 회전 렌더러와 충돌 방지 설계) → 선택값(High)은 저장만 되고 적용은 Off. UI가 이 사유를 안 보여줘 혼란.
- 해결안(결정 필요): (1) 수평고정 ON일 때 목록 비활성+"수평고정 중에는 적용되지 않음" 사유 표시 (2) 수평고정과 하드웨어 흔들림방지 동시 적용 허용 — 회전 보정과 이중 처리/크롭 증가 위험, 실기기 검증 필요.

## HZRSP2801 — 설정의 수평고정 반응속도 Slow/Medium/Fast 미동작
- 문의(2026-09-28): 느림·중간·빠름이 되는지.
- 원인: 값은 HorizonLockFrameProcessor 생성 시 stabilizer.apply로만 들어가는데, 이 stabilizer는 흔들림 이동보정 전용이고 CameraCaptureService.configureHorizonLockProcessor에서 shakeOn=false(translationEnabled=false)라 사용 안 됨. 회전(롤) 보정에는 영향 없음. 게다가 기존 processor 재사용 조건에 responsiveness가 없어 값 변경 시 재생성도 안 됨 → 현재 사실상 무효 설정.
- 해결안(결정 필요): (1) 반응속도를 롤 보정 스무딩에 연결 + 변경 시 즉시 반영 (2) 무효 설정이므로 메뉴에서 제거.

## CINHZF2801 — 시네마틱 전면(셀카)에서 수평고정 안 됨
- 요청(2026-09-28 23:57): 시네마틱에는 셀카 수평고정이 안 됨.
- 로그(18 Pro Max 기기 직접 추출 camera-latest.jsonl, 14:49:03~14:49:24Z): 전면 전환 시 cinematic_format_selected=BuiltInUltraWideCamera(전면 18MP) 3840x2160, horizon_lock_pipeline_ready 360_lock, frame_path frames_rendered 30/30·passthrough 0·metal fallback 0 → 파이프라인 자체는 동작. frame_metrics: 후면 시네마틱 roll -14.7°→회전 -15.4°(같은 부호), 전면 시네마틱 roll +3.0°→회전 -2.0°(반대 부호). 후면 Video는 roll -11.5°→회전 +14.0°(반대 부호). 전면 시네마틱은 센서 방향이 다른 전면 초광각을 쓰는데, 회전 부호가 후면 시네마틱과 반대로 계산됨 → 보정이 반대로 걸리거나(더 기울어짐) 약하게 보일 가능성. 전면 샘플 4개·각도 3°로 작아 확정 불가.
- HorizonLockFrameOrientation.isMirrored는 로그 필드로만 쓰이고 회전 부호에 반영 안 됨(HorizonLockFrameProcessor.swift:283).
- 다음: 증상 확인(반대로 더 기울어짐 / 전혀 안 돌아감 / 저장본만 안 됨) 후 전면 시네마틱 센서 방향·미러 기준 부호 수정.
- 정정(2026-09-29 00:0x, 로그 전체 비교): 회전 부호는 버퍼 미러 여부로 일관 — buffer_mirrored=false면 roll과 같은 부호(후면 video 101샘플), true면 반대 부호(전면 시네마틱 포함). 미러된 영상은 회전 방향이 뒤집혀 보이므로 반대 부호가 수학적으로 맞음 → '부호 반전 버그' 가설 기각. 전면 시네마틱 켜짐 구간(14:13:01~08Z, 14:14:20~22Z)은 롤 ±6~12°에 보정 ±2.5~8.8°로 추종 중. 켜짐 후 2~7초 만에 꺼진 건 자동 해제 로그(runtime_recovery/failure) 없음 → 사용자 토글로 추정. 대표님 스크린샷(23:14, 시네마틱 전면)에는 화이트밸런스 메뉴(Auto/Locked/Manual)가 열려 있고 미리보기 위에 흰 사각형 두 개가 겹쳐 보임 — 증상 특정을 위해 대표님께 확인 요청.

## FOCMNU2801 — 시네마틱에서 초점·화이트밸런스 메뉴 선택이 잘 안 됨
- 요청(2026-09-29 00:06): 초점 메뉴(Auto/Manual)·화이트밸런스 메뉴(Auto/Locked/Manual)가 시네마틱 셀카에서 잘 안 눌림. 스크린샷 23:14/23:15.
- 원인(코드): 시네마틱 인물 박스(cinematicSubjects)가 CameraCaptureController의 @Published라 얼굴 추적 메타데이터가 올 때마다(프레임 단위) 컨트롤러 전체 objectWillChange → 카메라 화면 전체 body 재계산 → 상단 Menu가 열린 채 계속 재구성되며 탭이 씹힘. 시네마틱에서만(인물 박스 표시 모드) 발생하는 것과 일치. 로그엔 메뉴 탭 이벤트가 기록되지 않아 직접 증거는 없음.
- 구현: 인물 박스를 별도 CinematicSubjectStore(ObservableObject)로 분리해 오버레이만 갱신, 동일 배열이면 게시 생략. UI 변화 없음. Debug BUILD SUCCEEDED, 18 Pro Max 설치·실행. 실기기 확인 대기.
- CINHZF2801 스크린샷의 흰 사각형(얼굴 쪽)은 시네마틱 인물 초점 박스(정상 표시).

## AIRWGT2801 — 에어팟 연결 시 왼쪽에 에어팟 마이크 위젯
- 요청(2026-09-29 00:13): 에어팟을 끼면 왼쪽에 에어팟용 마이크 위젯 추가.
- 구현: AirPodsTrackRecorder에 hasBluetoothMicrophone(HFP/LE 입력 존재)·levelHandler(AirPods 채널 RMS/peak dB, 기존 녹음 탭에서 ~10Hz) 추가. CameraCaptureController가 오디오 경로 변경 알림으로 연결을 감지해 "AirPods" 카드(주황 미터)를 displayedAudioWaveforms 끝에 추가 → 기존 왼쪽 마이크 위젯 아래에 도킹(3개 제한과 별도). 녹화 전 "Ready", 녹화 중 실시간 dB, 종료 후 Ready 복귀, 에어팟 빼면 사라짐. 비디오 계열 모드에서만 표시(기존 위젯과 동일 조건).
- 제약: 녹화 전 실시간 레벨은 표시 안 함 — 미리 에어팟 마이크를 열면 오디오가 통화 모드(HFP)로 전환돼 에어팟 재생 음질 저하·캡처 오디오와 충돌.
- Debug BUILD SUCCEEDED, 18 Pro Max 설치·실행. 실기기 확인 대기.

## QRETRY2801 — 처리 큐 실패 자동 재시도 3회 + 삭제/전체 삭제
- 요청(2026-09-29 00:23): 실패는 최소 3번 자동 retry 후에도 안 되면 Failed. 삭제·전체 삭제 메뉴 추가.
- 구현: DeferredCaptureProcessing/DeferredPhotoProcessing에 autoRetryFailedJobs(작업별 최대 3회, 2·4·6초 간격, 프로세스 단위 카운트) — 앱 활성 복귀(resumePriorityWhenActive)와 CaptureIdleScheduler.schedule()(새 촬영 후) 시 실행. 재시도 중엔 "Retrying (n/3)", 3회 소진 후 "Failed". 수동 Retry 유지. deleteQueueJob(처리 중 작업은 삭제 거부, 해당 작업 폴더만 삭제·루트 보호). 기기 상태 패널 Processing Queue에 항목 스와이프 Delete + Delete All, 확인 대화상자(원본 미저장 항목 포함 시 영구 손실 경고). 진단 이벤트 processing_queue_auto_retry / processing_queue_job_deleted.
- Debug BUILD SUCCEEDED, 18 Pro Max 설치·실행. 실기기 확인 대기.

## PANOFX2801 — 파노라마: 폰을 움직여도 연속 촬영 안 됨, 셔터 변화 없음
- 후속 결정(2026-10-01): PANDEL1001 파노라마 기능 삭제 완료로 이 수리 요청은 대체되었습니다. 과거 근거만 보존하며 이후 파노라마 실촬영 검증을 수행하거나 통과로 보고하지 않습니다.
- 문의(2026-09-29 00:36): 파노라마가 연속으로 찍히지 않고 촬영 버튼을 눌러도 버튼 변화 없음.
- 로그(18 Pro Max, 23:23): panorama_started → 8~10초 뒤 두 번째 탭 → panorama_cancelled_no_travel("이동하지 않았습니다") 3회. panorama_frame_accepted 0건 = 첫 프레임조차 엔진에 안 들어감(엔진은 첫 프레임을 무조건 받음). 23:23:23엔 1초 안에 3번 탭(버튼 변화가 없어 반복 탭 → 시작 직후 종료).
- 원인①(확정): 셔터 표시가 isRecording만 봐서 파노라마 진행 중에도 사진 셔터 그대로 → CameraControlsView에 isPanoramaCapturing 전달, 진행 중엔 정지(빨간 사각) 표시.
- 원인②(미확정): 프레임 0장. 타이머→sensorDriver.currentFrameSnapshot→engine.append(copiedStrip + OpenCV sgPanoramaAppend) 중 어디서 막히는지 코드로 특정 불가 → panorama_sweep_summary 진단(ticks/busy/no_frame/same_frame/appends/append_nil/accepted_frames/travel/timer_started/level_monitor_available) 추가. 재촬영 1회 후 로그로 확정 뒤 수정.
- Debug BUILD SUCCEEDED, 18 Pro Max 설치.

## SPTVID2801 — 공간 비디오가 일반 비디오와 무엇이 다른지
- 로그(23:23:41~51): spatial_video_capture_readback requested/supported/enabled=true, 흔들림방지 cinematicExtended → 공간 비디오 녹화 자체는 켜짐. 공간 비디오는 두 렌즈(광각+초광각)로 좌·우 눈 영상을 함께 담는 MV-HEVC 입체 영상 — 촬영 화면은 일반 비디오와 똑같이 보이고, 입체감은 Vision Pro·사진 앱 공간 재생에서만 보임. 저장본이 실제 공간 비디오인지(사진 앱 '공간' 배지) 확인 필요.
- 해결안(결정 필요): 촬영 화면에 공간 비디오임을 알리는 표시·가로 파지 안내 추가 여부.

## PHHZLV2801 — 사진 모드 수평고정 안 됨 / 수평 crop 미리보기 사라짐
- 요청(2026-09-29 00:46): 사진 모드 수평고정 안 됨, 수평 모드면 crop 미리보기가 기본.
- 원인(로그+코드): 사진 촬영 로그 photo_horizon_level_attempt에 has_paired_video=true(Live Photo 켜짐). 미리보기 수평 보정(PhotoHorizonPreviewLevel)·crop 박스(photoHorizonCropOverlay)·저장 수평 보정(horizonLevelledPhotoResult) 모두 Live Photo 켜짐이면 꺼지도록 설계(짝 동영상과 스틸이 어긋남) → Live Photo가 켜져 있으면 수평고정을 켜도 아무것도 안 됨.
- 구현: 사진 계열 모드에서 수평고정을 켜면 Live Photo 자동 끔, Live Photo를 켜면 수평고정 자동 끔(상호 배타). Debug BUILD SUCCEEDED, 18 Pro Max 설치. 실기기 확인 대기.

## PANOFX2801 추가(00:48 재촬영 로그)
- 후속 결정(2026-10-01): PANDEL1001 파노라마 기능 삭제 완료로 이 수리 요청은 대체되었습니다. 과거 근거만 보존하며 이후 파노라마 실촬영 검증을 수행하거나 통과로 보고하지 않습니다.
- panorama_sweep_summary: ticks 411·appends 411·append_nil 0·accepted_frames 0·travel 0, level monitor 정상 → 프레임은 매번 엔진에 들어가지만 엔진이 전부 거부(첫 프레임 포함). 후보: copiedStrip nil 또는 OpenCV sgPanoramaAppend false(취소 플래그/픽셀 변환).
- 엔진 거부 사유 카운터(strip_nil/native_cancelled/native_rejected) → panorama_engine_rejections 이벤트 추가. 재촬영 1회로 확정 후 수정.
- 추가 수정(2026-09-29 16:40, 테스트 불가 상황 코드 검토): OpenCV 브리지 sgPanoramaAppend는 32BGRA·8bit NV12(420f/420v)만 받고 그 외 포맷은 조용히 false → 첫 프레임부터 전부 거부되는 경로와 일치. 세션 포맷이 10bit(x420)·무손실 압축 등이면 해당. PanoramaCaptureEngine.nativeCompatibleBuffer로 그 외 포맷은 CIContext로 BGRA 변환 후 전달, 사유 카운터에 converted_format_<코드>/conversion_failed 기록. 호스트 테스트 testPanoramaAcceptsCameraBiPlanarFormats(420f·x420) 포함 PanoramaModeKitTests 9/9 통과, Debug BUILD SUCCEEDED(/private/tmp/SG2801-devlogs/panofmt-build.log), 11 Pro 설치, 18 Pro Max 4016 미설치. 18 기기 포맷이 실제 원인인지는 미확정 — 재촬영 시 panorama_engine_rejections로 판정.

## SPTVID2801 추가(00:49 로그)
- 공간 비디오 녹화 시작 10초 후 AVFoundation -11819(미디어 서비스 리셋) → 녹화 실패. 23:23 공간 비디오 녹화는 성공했고 차이는 그 뒤 들어간 하드웨어 조리개(APRALL2801). 15:27Z 동영상 모드에서도 hardware_aperture_applied(applied=0.0) 직후 같은 -11819 발생 → 조리개 우선 커스텀 노출이 미디어 서비스 리셋을 유발하는 것으로 추정(단정 불가).
- 조치: 공간 비디오·파노라마에서 하드웨어 조리개·소프트웨어 흐림 적용 제외, 조리개 버튼 숨김. 공간 비디오 촬영 화면 상단 안내 문구(세로: "폰을 가로로 들고 촬영하세요", 가로: "Vision Pro·사진 앱에서 입체로 재생") 추가(대표님 승인).
- 남은 위험: 동영상 모드에서도 조리개 변경 중 -11819가 1회 발생 — 재현 조건 추가 확인 필요.

## PHRES2801 — 사진/인물 수평고정 시 줄어든 해상도 표시, 플로팅 라벨을 미리보기 상단으로
- 요청(2026-09-29 01:07): 수평고정하면 줄어드는 해상도를 가운데 플로팅 라벨에 표시, 격자와 겹치니 미리보기 상단(마진)으로 이동.
- 구현(ShotGuideCameraView.swift crop 라벨 블록): 사진 모드 수평고정 ON이면 "Leveled output · W × H"(기울기 따라 갱신) 추가, 인물 라벨·사진 RAW/Live 라벨을 가운데 → 미리보기 상단 12pt로 이동. Debug BUILD SUCCEEDED, 18 Pro Max 설치.

## VID11R2801 — 비디오에서도 1:1
- 요청(2026-09-29 01:10): 비디오도 1:1 지원되면 목록에 추가.
- 확인: 비디오 목록은 원래 4:3/16:9/1:1/9:16 전부인데, 수평고정 ON이면 4:3만 표시·강제(settingsByEnforcingHorizonLockHDRCompatibility). 수평고정 비디오 녹화기는 이미 aspectCropRatio(.oneByOne)로 녹화 중 1:1 crop 지원.
- 구현: 수평고정 ON + Video 모드에서 4:3·1:1 선택 가능, 1:1 유지. Debug BUILD SUCCEEDED, 18 Pro Max 설치. 저장본 1:1·수평 유지 실기기 확인 대기.

## APRLNS2801 — 조리개 ON 시 지원 센서·배율로 자동 전환
- 요청(2026-09-29 01:16): 조리개를 켜면 지원되는 센서, 배율로 자동 조정.
- 근거(로그): 트리플 카메라에서 0.5x 등 다른 센서가 잡히면 조리개 적용값이 1.48↔4.0으로 튀거나 반영 안 됨 → 가변조리개는 특정 센서(광각)에만 있음.
- 구현: CameraLens.supportsVariableAperture(iOS 27 formats의 min/maxLensAperture 범위로 판별, CameraCaptureService 렌즈 탐색 시). 조리개 토글 ON 또는 슬라이더로 처음 켤 때(alignLensForHardwareAperture): 현재가 가상 멀티렌즈면 렌즈 유지하고 해당 센서 배율(광각 1x)로 줌, 고정조리개 물리 렌즈면 지원 물리 렌즈로 전환+배율. 지원 렌즈가 없는 기기(11 Pro)·시네마틱은 변화 없음. 켠 뒤 사용자가 다른 배율을 누르면 그대로 따름.
- Debug BUILD SUCCEEDED, 18 Pro Max 설치. 실기기 확인 대기.

## APRFIN2801 — 조리개 전 범위·촘촘한 조절, OFF면 Auto
- 요청(2026-09-29 01:21): 조리개 min/max 최대로, 해상도 촘촘하게, off면 auto.
- 원인: 슬라이더 범위는 이미 렌즈 min~max(18 Pro Max 광각 f/1.48~4.0)였지만 권장 stop(로그상 1.48/1.8/2.8/4.0)으로 스냅 → 4단계만 선택됨(UI·단일·멀티캠 서비스 3곳).
- 구현: 스냅 제거(연속 값, 렌즈 범위 내 clamp), 슬라이더 step 0.1→0.02. OFF: 자동 노출은 기존대로 continuousAutoExposure(=조리개 자동), 수동 셔터/ISO일 때는 duration/ISO 호출이 조리개를 현재값에 고정하므로 autoLensAperture로 호출. 권장 stop 값은 readback용으로만 유지.
- Debug BUILD SUCCEEDED, 18 Pro Max 설치. 실기기 확인 대기.

## APRBDG2801 — 상단 조리개 아이콘에 HW/SW 표시
- 요청(2026-09-29 01:25): 조리개가 HW(실제 렌즈)인지 SW(배경 흐림)인지 상단 아이콘에 텍스트로 표시.
- 구현: 조리개 켜짐일 때 아이콘 우하단에 노란 배지 "HW"(현재 센서가 가변조리개 지원, capability.hardwareApertureStatus.isSupported) / "SW"(소프트웨어 흐림). 꺼짐이면 배지 없음. 시네마틱은 기존 표시 유지. 접근성 힌트 추가. Debug BUILD SUCCEEDED, 18 Pro Max 설치.

## TOPBAR2801 — 상단 메뉴 간격 균등 + iPhone 11 기준 한 줄
- 요청(2026-09-29 01:28): 상단 메뉴 줄간격 균등, 아이폰 11 기준 한 줄에 다 들어가게 크기 조정.
- 구현: 상단 아이콘 줄을 EvenlySpacedFittingRow(Layout)로 교체 — EV 옆 남은 폭 전체에 아이콘을 같은 간격으로 배치, 폭이 모자라면(375pt급) 아이콘마다 같은 폭을 나눠 한 줄 유지. 기존 고정 간격 12pt·fixedSize·Spacer 제거. Debug BUILD SUCCEEDED, 18 Pro Max·11 Pro 설치(11 Pro는 잠김이라 자동 실행 실패). 실기기 화면 확인 대기.


## MODSPD2901 / REVALL2901 / BGQUEU2901 / VERALL2901 — 전체 리뷰·모드 전환 속도·백그라운드 큐·전 기능 검증
- 요청(2026-09-29 01:47~01:50): 아이폰 11 모드 전환·동작 속도 최적화 / 모든 코드 다방면 리뷰, 필요시 라이브러리·패키지로 묶어 리팩토링 / 백그라운드 큐 테이블 최적화, 앱 백그라운드에서도 처리, 되도록 앱 사용 중 완료 / 11·18 전 기능 검증.
- 안전: 착수 전 미커밋 작업 전체를 /private/tmp/SG2801-devlogs/backup/wip-20260929-0150.patch 로 백업(git 변경 없음).
- 기준 측정(11 Pro, 기존 빌드 90940 로그, 모드 요청→ready 중앙값): 단일→단일 0.51s, 단일→멀티 0.87s, 멀티→단일 0.91s, 멀티→멀티 0.96s. 멀티→단일에서 멀티캠 세션 정지 전 약 0.4s 소요(사라지는 멀티캠 프리뷰 연결 재추가 250ms + stopRunning 약 180ms), 멀티→멀티는 세션 전체 재구성.
- 진행: 읽기 전용 리뷰 3건 병렬(서비스/컨트롤러, 백그라운드 큐, UI·패키지 구조) → /private/tmp/SG2801-devlogs/review/*.md. 결과 받은 뒤 수정·빌드·양 기기 설치.
- MODSPD2901 1차 구현(2026-09-29 07:40, 근거 docs/review-2026-09-29/ui-performance-architecture.md A4, capture-services.md H2/H7):
  - 멀티→단일/다른 그래프로 가는 전환이면 MultiCamPreview가 사라질 멀티캠 세션에 프리뷰 연결을 다시 붙이지 않음(controller `multiCamPreviewAttachAllowed` = 전환 목표가 multiCam일 때만 true, finishStartup(.multiCam)에서 복원). 로그상 250ms 구간 제거 목표.
  - MultiCam `start()`/`applyVideoConfiguration()` defer가 취소된(대체된) 전환에서 곧 끌 세션을 startRunning 하지 않음. 실패(비취소) 시 기존 그래프 복구 동작은 유지.
  - 보류: C1 make-before-break(멀티캠·단일 세션이 같은 카메라를 동시에 못 씀 → 불가), C2 이중 적용(start 중 세션이 이미 정지 상태라 stop/start 중복 아님, 재계산 필요 시만 재적용), H1 수평고정 준비 대기(녹화 품질 게이트라 progressive 전환은 별도 결정 필요).
  - 검증 대기: 11 Pro 멀티→단일·단일→멀티·멀티→멀티 각 5회 전환 후 로그로 중앙값 재측정(기준 0.91/0.87/0.96s).
- MODSPD2901 2차(2026-09-29 08:30, 대표님 승인 "수평고정 준비 전에 화면 먼저"):
  - H1: 단일 start/reconfigure가 수평고정 파이프라인 준비(최대 2s)를 기다리지 않고 세션 running 즉시 ready. 준비는 백그라운드 감시(`beginHorizonLockReadinessWatch`)로 진행, 녹화 시작은 기존대로 `waitForHorizonLockReadiness` 선행. 끝내 준비 실패 시 `horizon_lock_readiness_failed_after_preview` 기록 후 기존 런타임 실패 경로(수평고정 해제+오류 표시).
  - 로그 쓰기: CameraDiagnostics.record가 호출 스레드에서 open/seek/write/close+정규식 정리+ISO8601 포매터 생성을 하던 것을 전용 직렬 큐(열어둔 FileHandle, 포매터 1개)로 이동. `flush()` 추가, makePackage·성능 프로브 내보내기는 flush 후 읽음. 앱 강제종료 시 마지막 수 ms 로그는 유실 가능.
  - 화면 재계산: CameraLevelMonitor 연속값(각도·버블·중력·가속도 등 7개)을 @Published에서 일반 속성으로, 샘플당 objectWillChange 1회(0.02° 미만 떨림은 생략). 정렬 상태·버블 중앙·사용 가능은 @Published 유지.
  - 보류: 컨트롤러 @Published 104개 → @Observable 전환(대규모, 별도 단계).
- MODSPD2901 3차 @Observable 전환(2026-09-29 09:35, 대표님 지시):
  - CameraCaptureController: ObservableObject+@Published 98개 → @Observable. deinit이 읽는 내부 Task/타이머 22개와 lazy captureService는 @ObservationIgnored(원래도 UI 비관찰).
  - 화면: @StateObject는 `CameraControllerOwner`(컨트롤러 1회 생성 유지)로, 하위 뷰 @ObservedObject camera 3곳·GuideCanvasEditorView는 일반 참조로, `$camera.processingOptions`는 `Bindable(camera)`로.
  - 컨트롤러 내부 `$property` Combine 13개(모드 설정 저장)와 CameraRemoteCoordinator(워치 상태)는 withObservationTracking 재무장 + 같은 디바운스(200ms)/스로틀(500ms)로 교체.
  - objectWillChange.send() 2곳(회전 적용 후 화면 갱신)은 `orientationApplicationRevision` 증가 + 메인 body에서 읽기로 대체.
  - 효과 범위: 메인 body가 읽지 않는 속성 변경은 더 이상 카메라 화면 전체를 다시 그리지 않음. 메인 body가 직접 읽는 값(녹화 시간 등)은 여전히 메인 body 재계산 → 추가 분리는 측정 후 결정.
  - 검증: Debug BUILD SUCCEEDED(obs2-build.log), 11 Pro 설치·실행 후 로그에서 camera_start_ready 확인. 18 Pro Max는 설치 실패(CoreDevice 4016, 기기 연결 상태). 단위테스트 미실행(메모리). 전환 전 상태 백업 /private/tmp/SG2801-devlogs/backup/pre-observable-0925.patch.
  - 검증: Debug BUILD SUCCEEDED(modspd3-build.log), 11 Pro·18 Pro Max 설치·실행. 단위테스트(CameraFeatureModelsTests 진단 2건 flush 추가)는 메모리 부족으로 미실행.

## DOCUPD2901 — 개발 문서 정리·규칙 제정 / TMPRUN2901 — temp.md·test.md 전체 실행
- 요청(2026-09-29 01:53): 기존 문서 검토 후 삭제·수정, 최적 개발 규칙 제정, temp.md/test.md 전부 실행.
- 문서(완료): docs/README.md(목록), docs/engineering-rules.md(신규 규칙), docs/development-validation.md(현재 명령만, 607줄 이력은 archive로), development-status·session-protocol·kiro-handoff-prompt 현재 상태로 재작성(과거 실기기 HOLD 해제 반영). 과거 검증표 alltmp0001~0006·코드리뷰 2건·next-session-prompt·completed·iphone-performance·stage0는 docs/archive/로 이동(삭제 아님). AGENTS.md에 규칙 문서 연결.
- 실행: temp.md 전 ID를 test.md·코드와 대조해 완료/실기기 필요/폐기/결정 대기로 분류 중(읽기 전용 분류 → /private/tmp/SG2801-devlogs/review/temp-triage.md). 결과로 폐기·완료 항목 정리, 자동 실행 가능한 검증 실행, 코드 필요 항목 구현, 실기기 조작 필요 항목은 목록으로 대표님께 요청.

## DNZBLK2901 — 처리 큐 동영상 노이즈 제거 반복 실패
- 요청(2026-09-29 09:40): 노이즈 제거 반복 실패 원인.
- 원인(11 Pro 로그): 검은 화면 거부 199회가 전부 1972x2630 한 종류, 같은 작업(job 8A4DF3B9 등)이 앱 실행마다 3회씩 재시도. 같은 크기 7건은 성공 → 렌더 고장보다 원본 자체가 어두운(야간 테스트) 클립을 '검은 결과'로 오판한 것으로 추정. 기존 검사는 결과 밝기만 보고 원본은 안 봄.
- 수정: 결과가 검을 때 원본 밝기도 측정해 원본이 밝을 때(>8)만 거부, 원본도 어두우면 정상 결과로 저장(`video_denoise_dark_source_accepted`). 거부 로그에 rendered_luma/source_luma 추가. CameraDenoisedVideoProcessor.swift.
- 검증 대기: 11 Pro 다음 실행 로그에서 해당 작업이 dark_source_accepted로 끝나는지(가설 확인), 아니면 source_luma가 높게 찍혀 실제 렌더 고장인지.

## MICWGT2901 — 마이크 위젯: 합성에 쓰는 마이크 전부 개별 레벨
- 요청(2026-09-29 09:40, 18 Pro Max 야외 에어팟 테스트): Front/Rear는 N/A, 에어팟은 Ready, Omni만 움직임. 합성에 쓰는 마이크 위젯을 다 띄우고 개별 음량, Omni(통합), 에어팟 음량이 움직여야 함.
- 원인: (1) Front/Rear 개별 마이크 포트는 AVCaptureMultiCamSession 전용(SDK AVCaptureInput.h 확인). 동영상 모드는 단일 세션이라 iOS가 Omni 하나만 주므로 Front/Rear는 영구 N/A 자리표시였음. (2) 에어팟 레벨은 녹화 중 AirPods 트랙 녹음기에서만 나오고, iPhone 트랙 레벨은 아예 보고하지 않았음.
- 수정: 단일 세션에서는 Front/Rear 카드 숨김(멀티캠에서는 유지). 녹화 중 dual-route 녹음기가 입력별(iPhone·AirPods) 레벨을 보고 → 'iPhone' 카드 추가, AirPods 카드 실시간. 첫 레벨 도착 시 `take_input_level_live`(role) 로그.
- 녹화 전 에어팟 레벨은 여전히 Ready: 미리 켜면 에어팟이 통화 모드로 바뀌고 카메라 녹음 경로와 충돌 위험(현재 잘 되는 녹음을 깨지 않기 위해 보류).
- 검증: Debug BUILD SUCCEEDED(mic-build.log), 11 Pro 설치·실행. 18 Pro Max는 연결 안 됨(unavailable) → 미설치.

## AIRSTR2901 — 에어팟 양쪽 마이크·좌우 위젯·스테레오 녹음
- 요청(2026-09-29 09:49): 에어팟 마이크가 오른쪽만 됨 → 양쪽 다, 위젯 좌우 분리, 스테레오 녹음.
- 판단: 불가(하드웨어·OS 제약). 에어팟은 한 번에 한쪽 유닛 마이크만 쓰고(설정 > Bluetooth > AirPods > 마이크: 자동/항상 왼쪽/항상 오른쪽), 앱에 오는 블루투스 마이크 입력은 1채널. iOS 27 SDK AVAudioSession에도 유닛 선택·양쪽 동시 입력 API 없음(고품질 녹음 옵션도 대역폭만 넓힘).
- 좌우 위젯은 같은 1채널을 두 번 보여주는 가짜가 되고, 에어팟 스테레오는 같은 소리를 좌우에 복사하는 것뿐.
- 대안 후보(대표님 결정 대기): ① iPhone 내장 마이크 트랙을 스테레오로 녹음(가능 여부는 dual-route 입력 채널 확인 필요) ② 에어팟 마이크 쪽을 설정에서 '항상 왼쪽/오른쪽'으로 고정 ③ 현행 유지.

## AIRSID2901 -- 마이크 위젯 아래 에어팟 아이콘으로 활성 유닛(L/R) 표시
- 요청(2026-09-29 11:12): AIRSTR2901은 현 상태 유지. 마이크 위젯 아래 에어팟 아이콘을 추가해 어느 유닛 마이크가 활성인지 표시.
- 원인 분석: iOS 27 SDK `AVAudioSessionRoute.h` 확인 결과, 블루투스 입력 포트가 주는 정보는 portType/portName/UID/channels(channelLabel·channelName)/dataSources/bluetoothMicrophoneExtension(highQualityRecording·farFieldCapture)뿐. 왼쪽/오른쪽 유닛을 알려주는 속성은 없음. 에어팟 마이크 L/R 선택(자동/항상 왼쪽/항상 오른쪽)은 iOS 설정 전용이고 앱에 노출되지 않음.
- 해결안 후보: (1) 유닛 표시 없이 "에어팟 마이크 활성/대기" 아이콘만 표시, (2) 1회 실기기 probe로 channels/dataSources 값을 로그해 L/R 정보가 실제로 오는지 확인 후 오면 표시, 안 오면 (1). (3) 에어팟 아이콘 탭 시 설정 > Bluetooth 안내 문구.
- 상태: 코드 미착수, 대표님 방향 결정 대기.
- 진행(2026-09-29 11:25): 2번 선택. 진단 probe 추가 -- 에어팟 녹음 시작 시 `airpods_route_probe` 이벤트로 BT 입력 port_name/uid/channels(번호·이름·label)/data_sources(이름·location·orientation)/selected_source/outputs/hq_recording/far_field 기록 (`AirPodsTrackRecorder.bluetoothRouteProbeFields`). Debug BUILD SUCCEEDED, 11 Pro 설치, 18 Pro Max는 CoreDevice 4016(미연결)로 설치 실패. 다음: 18에 설치 -> 에어팟 끼고 녹화 1회(설정 마이크 '항상 왼쪽'/'항상 오른쪽' 각 1회) -> 로그에서 두 경우 값이 달라지는지 비교.

## REVCOD2901 -- 44632e7 이후 미커밋 변경 코드 리뷰 (11파일 +480/-266)
- 중간1: MultiCamCaptureService defer `!Task.isCancelled` -- 취소된 전환이 그래프를 건드리지 않고 끝나면(세대 불일치 return 등) 멀티캠 세션이 멈춘 채 남아 미리보기 검정 가능. 제안: 취소 시 재시작 생략은 "다음 작업이 실제로 세션을 인수했을 때"로 한정하거나 재시작 책임을 transition 쪽 복구 경로에 둠.
- 중간2: airpods_route_probe가 port_name(사용자 이름 포함 "OO의 AirPods")·port_uid(BT 주소 형태)를 로그에 남김. CameraPrivacySanitizer.isSensitiveKey는 port_uid/port_name을 가리지 않음(확인). 제안: uid 제거, 이름은 모델명만.
- 중간3: 진단 로그 비동기화로 강제 종료 시 큐에 남은 마지막 로그 유실. 제안: willResignActive/didEnterBackground에서 flush().
- 낮음: 로그 줄 순서가 sequence 순서와 어긋날 수 있음(번호 채번 후 lock 해제->dispatch). 채번을 writer 큐 안으로 이동하면 해결.
- 낮음: horizonLockReadinessWatch가 stop/teardown에서 cancel 안 됨(최대 2초 폴링, processor 동일성 가드로 오보고는 없음).
- 낮음: 노이즈 제거 원본 밝기 측정 실패(nil)면 검은 결과를 통과시킴(이전엔 거부).
- 낮음: 워치 상태 전송이 설정 변경 시 즉시->최대 500ms 지연.
- 확인됨: @Observable 전환(자동저장 200ms 디바운스 동등, onChange 재무장 누락 없음), multiCamPreviewAttachAllowed 복구 경로(finishStartup .multiCam에서 true), 수평계 delta 게이트(yaw는 명령형 읽기라 영향 없음), 녹화 전 수평 준비 대기(:2612) 유지.
- 미실행: 단위 테스트(호스트 메모리 부족).
- 수정(2026-09-29 12:30): 7건 전부 반영. ①MultiCam 취소 시 300ms 유예 후 stop/reset/start/applyVideoConfiguration이 인수 안 하면 재시작(`multicam_cancelled_operation_graph_resumed`) ②probe port_uid 삭제·port_name->port_model(제품명만), 채널·출력 이름도 동일 처리(L/R 채널명은 원문 유지) ③scenePhase background에서 CameraDiagnostics.flush() ④sequence 채번을 writer 큐로 이동 ⑤horizonLockReadinessWatch stop()/reset()에서 취소 ⑥원본 밝기 측정 실패 시 거부(이전 동작) ⑦워치: settings 변경은 중복 제거 후 즉시 전송, 녹화 상태만 500ms 스로틀. Debug BUILD SUCCEEDED(`/private/tmp/SG2801-devlogs/revfix-build.log`), 11 Pro 설치, 18 Pro Max 4016 미연결. 단위 테스트 미실행(메모리).

## CHNHNG2901 -- 11 Pro 세션 교체 스트레스에서 multiCam(dualCapture)->dualAspect 전환 멈춤 (기존 버그)
- 발견(2026-09-29 13:30, 11 Pro 무인 테스트): 앱 내장 `-ShotGuideUITestSessionChurn` 실행 5회 모두 dualCapture->dualAspect 전환에서 `camera_readiness_publication_attempt` 뒤 `camera_start_ready`가 끝내 안 옴. 이후 모드 변경은 transitioning=true로 전부 거부/보류. 미리보기 프레임은 계속 흐름(세션은 살아 있음), 크래시 없음.
- 회귀 여부: 기준 커밋 44632e7(오늘 MODSPD/Observable/마이크 변경 전) 빌드로 같은 테스트 2회 -> 동일하게 멈춤. 오늘 변경의 회귀 아님, 기존 버그.
- 원인 후보(미확정): finishStartup(.dualAspect)의 publish 이후 await(setVideoFrameSink 등)에서 대기 또는 CancellationError가 조용히 삼켜져 isModeTransitioning이 안 풀림. 다음: finishStartup 각 await 전후 진단 이벤트 추가 후 재현.
- 참고: 사람이 천천히 전환하면 9/27 로그상 정상(87EA6933 dualCapture->video 등). 스트레스(220ms 간격) 조건 전용일 수 있음.
- 원인 확정(2026-09-29 15:05): 11 Pro 같은 공유 렌즈 dualAspect는 그래프 family가 `.single`인데 finishStartup은 graph `.dualAspect`로 호출됨. publish 후 가드 `activeGraph(for: signature) == graph`(.single != .dualAspect)가 실패 -> CancellationError -> startCapture catch가 조용히 return -> isModeTransitioning 영구 true. 멈춘 로그 전부 graph=dualAspect/family=single(churn-11pro-4, churn-base). 속도와 무관: 멀티캠 레이아웃(PiP 등)->위/아래 레이아웃처럼 cold start로 dualAspect에 들어가는 모든 경로. photo/video->dualAspect는 warm 재구성이라 정상이었음.
- 수정: `signature(_:backs:)` 추가(dualAspect는 family single도 허용), finishStartup 가드 2곳 교체. 현재 세대인데 CancellationError로 끝나면 `camera_startup_cancelled_while_current` 기록.
- 검증: Debug BUILD SUCCEEDED(`/private/tmp/SG2801-devlogs/chnhng-build.log`). 11 Pro churn 40회(`-camera.multicam.layout pictureInPicture`) dualCapture->dualAspect 3/3 ready(0.79~0.94초), 끝까지 40회 완주, cancelled_while_current 0. 로그 `/private/tmp/SG2801-devlogs/chnhng-11pro-b.jsonl`. 단위 테스트 미실행(메모리). 남은 것: 사람 손으로 멀티 레이아웃 전환 확인, 18 Pro Max(독립 렌즈라 family dualAspect, 원래 영향 없음 추정).

## DOCCDX2901 -- 미커밋 코드 리뷰·개발문서 갱신·Codex 인계(커밋·push·TestFlight)
- 요청(2026-09-29 16:51). 리뷰: 미커밋 3파일 차단 사유 없음, 낮음 2건(CHNHNG 워치독 미구현, 파노라마 10bit sRGB 톤) docs/development-status.md에 기록. 문서: development-status.md·chatgpt-handoff-prompt.md·README.md 갱신. 커밋·push·TestFlight는 Codex 담당(Kiro는 main push 정책상 불가).

## DEVCHK2901 — 11/18 실기기 인계 변경 검증
- 요청: 두 기기 테스트 가능하다는 사용자 지시에 따라 a936e80 빌드 설치·실행 및 모드 전환 회귀 확인.
- 원인/대상: CHNHNG2901 공유 렌즈 Dual Aspect 시작 취소, PANOFX2801 파노라마 픽셀 포맷 거부의 실기기 확인 잔여.
- 해결: 검증된 Debug 산출물 재사용, 기기별 설치/실행 → 기존 세션 전환 자동 테스트 → 로그에서 ready/취소/완주 판정. 촬영 조작은 사용자에게 요청.
- 기준: 기기별 적용 빌드·그래프·전환 ready·완주 분리 기록. 설치만으로 기능 PASS 금지. 18 첫 조회 unavailable, 11 available. 사용자 변경 .kiro/settings/cli.json 보존.
- 진행: 사용자 18 우선 요청. 두 기기 모두 앱 1.0.1(3) 설치 목록 확인. 18 Wi-Fi 진단 로그 재전송 성공, 40회 churn 완료(12 applied). 11 80회 완료(30 applied; video→dualAspect→photo 각10, ready61, startup cancellation0). capability 미지원·전환중 거부 포함, 모든 모드 기능통과 아님. 전체 mode UI swipe 테스트는 XCTest 자동화 허용 대기시간 초과로 본문0. 기기에서 UI Automation 허용 후 재실행 필요. PANOFX 실촬영과 수동 모드 UI 검증 미완료.

## PERF2901A0 — iPhone 11 Pro 모드 전환·앱 시작 벤치마크와 최적화
- 기준: iPhone 11 Pro, iOS 26.7, Debug, photo 시작 10회에서 camera preview ready p50 1,165.3ms/p95 1,494.4ms, LUT ready p50 1,497.9ms/p95 1,738.1ms. Full-matrix의 mode graph-ready 20회 p50 568.7ms/p95 1,112.1ms. diagnostics runtime graph 기준 same-graph p50 479.5ms, cross-graph p50 713.7ms. Fresh stable preview 경로 40개 중 2개만 수집되어 전체 안정 프리뷰 기준으로는 무효.
- 시도/결과: LUT load를 독립 observer 설치 5회 await와 병행하도록 변경하고 Debug BUILD SUCCEEDED 및 11 Pro 설치. photo 동일 조건 시작 10회 후 camera ready p50 1,168.4ms/p95 1,423.7ms, LUT ready p50 1,506.4ms/p95 1,627.3ms. 중앙값 개선이 없어(각 +0.3%, +0.6%) 변경을 되돌림; p95의 작은 하락은 개선 근거로 보지 않음.
- 남은 일: 정상 photo↔video는 일부 전환이 0.35초 목표 근처이나 DualAspect·Creator·그래프 교차/멀티포토는 목표를 넘는다. 세션 교체와 프레임 준비가 완료 경로에 필요해 현재 증거만으로 안전한 추가 단축 변경을 확정하지 않음. 디버그 빌드 재원복 후 설치 상태를 원복하고 실제 전환 측정 설계를 좁혀 후속한다.
- 검증 기준: XCTest 전체 모드 ready 회귀 및 동일 기기 실행시간 10회. full-camera XCUITest의 runner SIGKILL과 launch-only XCUITest의 UI automation 초기화 timeout은 제품 테스트 실패/통과와 구분 기록. 변경 커밋/push는 요청 범위 밖.

## CRASH1001A — 사용자 iCloud 크래시 로그 진단·수정
- 요청: iCloud 업로드 로그의 앱 크래시 원인 확인 및 수정.
- 현재: 13:30:55 iCloud 새 로그 확보. 빌드7 18 Pro Max, Photo→Creator warm 및 Video startRunning 뒤 재시작 구간 확인. 멀티포토 -11872는 hardware cost overage. 사용자 IPS로 Video 재시작 시 detach assertion 확인, dSYM 일치. 세션별 출력 객체 재생성·retired output 유지 수정 및 회귀 테스트 PASS. 18 실기기 재현 검증 대기.
- 기준: 실제 크래시 build/발생 경로 근거로 원인 확정 후 수정·회귀 검증. 기존 정상 빌드/로그를 이번 크래시로 추정하지 않음.
