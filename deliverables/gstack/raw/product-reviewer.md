# 빌드 42 출시 전 코드 리뷰 (product-reviewer)

- 범위: `git diff 52e6d76..HEAD` — 커밋 `c7a67b1`(시작 하드닝) · `d7be7d2`(4K 비율 크롭 writer) · `4586029`(빌드 42)
- 방법: 정적 읽기. 빌드·실기기·시뮬레이터 실행 없음. 소스 수정 없음.
- 기준 문서: `AGENTS.md`(UIMIN1017A·SIMRUL1003), `docs/engineering-rules.md` §2/§4/§5, `temp.md` SPDOPT1021·SENSINIT1021.

## 한 줄 결론

🟡 **정적 결함으로 출시를 막을 것은 없지만, 4K 4:3/1:1 영상의 저장 경로가 실기기 저장본 확인 없이 바뀌었고(규칙 §2 위반), 녹화 시작 시 세션이 불필요하게 재구성되는 신규 회귀가 있어 "조건부 출시 가능"** — 4K 4:3 녹화 1회 저장본 확인이 불가하면 `requestedLandscapeCropRatio` 인자만 빼고 내보내는 것을 권고.

## 발견 목록

| 심각도 | 분류 | 위치 | 문제 | 근거 | 권고 수정 |
|---|---|---|---|---|---|
| 🟠 높음 | 검증/저장경로 | `ShotGuide/CameraCaptureService.swift:4942-4954` → `:2914-2918` | 4K 4:3·1:1 영상이 `MovieFileOutput`에서 공유 writer(`HorizonLockRecorder`) 경로로 이동. 저장본(방향·해상도·FPS·오디오·픽셀)의 실기기 확인 기록이 없음 | `temp.md` SPDOPT1021 "위험(실기기 미확인)", "기기 확인 대기: 아이폰18·아이패드 이동 중". `docs/engineering-rules.md` §2는 저장 경로 변경에 "저장본 확인"을 완료 조건으로 요구. 크롭 자체를 쓰는 코드(`didApplyFinalAspectCrop`, `finalDisplayAspectRatio`)는 빌드 41에도 있던 경로(4K60)라 메커니즘 신규성은 낮음 | 아이폰11에서 4K 4:3 3초 녹화 → Photos 사본 방향/해상도(2880x2160)/FPS/오디오/색 확인. 시간이 없으면 `:4954`의 `requestedLandscapeCropRatio:` 인자를 빼서 빌드 41 경로 유지(1줄 되돌림) |
| 🟠 높음 | 회귀(성능) | `ShotGuide/CameraCaptureService.swift:2785` ↔ `:4566-4567` | `recordVideo`의 세션 재사용 판정이 `sharesMovieData`를 빼고 그래프를 만들어 항상 불일치 → 4K 4:3/1:1은 **녹화 버튼을 누를 때마다** `configureSession` 전체 재구성 | `:2785` `forSettings(requested)`(기본 false → `movieOutput=true`) vs `:4567` `forSettings(settings, sharesMovieData:)`(→ `movieOutput=false`). `:2790` `activeGraph == requestedGraph` 실패 → `:2805 configureSession`. 빌드 41의 4K 4:3은 두 그래프가 같아 warm 재사용이었음 | `:2785`도 `sharesMovieData: usesSharedHighRateMovieData(for: requested)`로 맞춘다. SPDOPT1021의 목표(녹화 시작 단축)와 정면으로 어긋나는 지점 |
| 🟠 높음 | UX/상태 | `ShotGuide/CameraCaptureController.swift:6927-6977`, `:6546`, `:6799-6826` | 시작 실패 시 재시도 3회 + 각 시도 유예 3초(서비스)/5초(프레임 대기) → **최대 15.5~23.5초 무화면·무오류** 후에야 Photo 대체/오류 표시 | `:6932` `delay(1)=0.5s, 2=1s, 3=2s`; `:6943-6946` 재시도 분기에서 `isBusy=false`, `accessState`·`lastError` 변경 없음, `resetAllCaptureResources`로 `activeCaptureGraph=.none`. 이전에는 즉시 Photo 대체 | 재시도 중 사용자 상태(예: "카메라 준비 중" + 재시도 표시) 노출, 또는 총 대기 상한(예: 6초)으로 축소. 모드 전환 실패에도 같은 경로가 적용됨(`:7448`, `:7583`) |
| 🟡 보통 | 성능 | `ShotGuide/CameraCaptureService.swift:4615-4624` | 4K 4:3 비디오 **미리보기 중에도** full-size 4K 데이터 탭이 상시 유지(preview-sized 아님) | `manualDimensions = horizon \|\| fastPreviewProxy \|\| sharedMovieData` → true, `deliversPreviewSizedOutputBuffers = fastPreviewProxy`(auto 설정에서 false). 이전에는 `automaticDimensions`로 preview-sized | 아이폰11에서 프리뷰 프레임 지연·CPU·발열 전후 측정. 문제 시 녹화 중에만 native 사이즈로 전환 |
| 🟡 보통 | 테스트 | `ShotGuideCameraKit/Tests/CameraModesKitTests/SingleCameraStartReadinessPolicyTests.swift:1-36` | 새 테스트는 순수 분류·상수만 검증. 실제 위험 분기(중복 시작 방지, 취소, 소진 후 대체, 세대 불일치)는 미커버 | 테스트 4개 모두 `classify`/상수 비교. 재시도 상태기계는 `CameraCaptureController` 안에 있어 테스트 불가 | 상태기계를 Kit 정책으로 분리해 시나리오 테스트(권장), 최소한 "재시도 중 취소"·"이미 시작됨" 분기 회귀 테스트 |
| 🟡 보통 | 안정성 | `ShotGuide/CameraCaptureService.swift:5017`, `:7068`, `:7118`, `:7344`, `:7459` | `session.commitConfiguration()` → `try? commitCatchingObjCException(session)`으로 예외를 삼키고 이후 "applied"로 기록 | `:5018` 바로 뒤 `preview_depth_output_update` outcome=applied. commit 실패 시 그래프가 반쪽인데 성공으로 남음 | 실패 시 별도 outcome/에러 분기로 기록. 최소한 `preview_depth_output_update`의 outcome을 실제 결과로 |
| 🟢 낮음 | 진단/로그 | `ShotGuide/CameraCaptureController.swift:3982` | 진단 이벤트명 `multi_photo_capture_cancelled` → `exposure_bias_cancelled`로 변경 | 로그 분석 스크립트가 옛 이름을 키로 쓰면 누락 | 기존 이름 유지 또는 두 이름 병기(로그 도구 확인 후) |
| 🟢 낮음 | 저장소 위생 | `Code_review.md` (루트, 911줄, 이번 범위에서 추가) | 리뷰 노트가 릴리스 커밋에 포함 | `git diff --stat`에 911줄 추가. 앱 번들 리소스는 아님 | 출시 태그 전 분리(선택) |
| 🟢 낮음 | UI 규칙 | `ShotGuide/CameraApertureSettingsPanel.swift:95` | 기존 소프트웨어 조리개 토글에 `.disabled(isRecording)` 추가 | 같은 패널 `:62`, `:109`에 이미 같은 패턴. **신규 컨트롤 아님** → UIMIN1017A 위반 아님 | 유지 |
| 🟢 낮음 | 개선(유지) | `ShotGuide/DualCaptureModels.swift:306-345` | `Dictionary(uniqueKeysWithValues:)` → `uniquingKeysWith`로 중복 routeID 크래시 제거 | 동일 routeID 중복 시 기존 코드는 런타임 크래시 | 유지 |

### 확인했으나 문제 없음 (근거 남김)

- **비율 계산 정밀도**: `VideoStabilizationPolicy.swift:154-162`의 `needsWriterAspectCrop`을 3840x2160에서 직접 계산. 16:9(`2160*(16/9)`=정확히 3840.0)과 4:3(2880x2160) 모두 의도대로 true/false가 나온다. 12MP(4032x3024)+4:3은 false. `even()` 내림으로 인한 오탐은 재현되지 않음.
- **크롭 누락 시 안전망**: writer가 실제로 크롭하지 못하면 `didApplyFinalAspectCrop=false` → `CameraCaptureService.swift:3234`에서 기존 후처리 크롭이 그대로 실행된다. 잘못된 비율로 조용히 저장되는 경로는 찾지 못함.
- **오디오 배선**: 공유 writer 경로에서도 `configureAudioWaveformDelegate()`(`:7520-7535`)가 `horizonLockRecorder`로 오디오를 넘긴다. `.all` 마이크도 스테레오(2ch)로 제한되어 있어(`CaptureMicrophoneConfiguration.swift:30-35`) 4ch writer 불일치는 없다.
- **안정화 요청값**: `movieOutputPreference`와 `videoDataOutputPreference`는 video 모드에서 같은 값을 낸다(`VideoStabilizationPolicy.swift:229-273`). 선택 가능한 값이 off/auto뿐이라 `previewDataPreference` 차이도 발생하지 않음.
- **재시도 태스크 누수**: `startupRetryTask`는 `stop`(`:2500`)·백그라운드 전환(`:2415`)·수동 재시도(`:7089`)에서 취소되고, 시작 성공(`:6734`)·활성화(`:2334`,`:2350`)에서 카운터가 초기화된다. 순환 참조는 태스크 종료 시 끊긴다.
- **UI 규칙(UIMIN1017A)**: 이번 diff는 컨트롤을 추가하지 않고 삭제·정리만 한다(`onAdvancedSettings`, `dualAspectLayoutOrderMenu`, `topFormatTrailingControl_OLD_UNUSED`, 미사용 헬퍼). 같은 기능의 중복 진입점도 새로 생기지 않음.

## 빌드 42 출시 가능 여부 판단

**조건부 가능(🟡).** 근거:

1. 정적 결함 중 크래시·데이터 손실·컴파일 오류로 이어질 항목은 없다. 오히려 `Dictionary(uniqueKeysWithValues:)` 크래시, NaN 전파, 임시 파일 잔존, 커밋 예외 크래시 등 여러 건이 이번 범위에서 제거됐다.
2. 가장 큰 위험은 **4K 4:3/1:1 영상 저장 경로 변경의 실기기 미검증**이다. 이 앱의 완료 정의(§2)는 저장 경로 변경에 "저장본 확인"을 요구하고, `temp.md` 스스로 "위험(실기기 미확인)·기기 확인 대기"로 남겨 두었다. 즉 코드 품질 문제가 아니라 **검증 증거 부재**가 출시 판단의 걸림돌이다.
3. 되돌림 비용이 매우 낮다. `CameraCaptureService.swift:4954`의 인자 하나를 빼면 4K 4:3은 빌드 41과 동일 동작(정지 후 재인코딩, 1.3~2.0초)으로 돌아간다. 4K60은 계속 writer 경로를 쓴다. 즉 "검증 못 하면 기능만 보류"가 가능하다.
4. 🟠 회귀 2건(녹화 시작 재구성, 시작 실패 시 15~24초 무표시)은 출시를 막는 수준은 아니지만, 사용자가 체감하는 "느려짐"이라 42에 그대로 나가면 SPDOPT1021의 목표와 반대로 보고될 수 있다.

권고 순서: ① 아이폰11 4K 4:3 저장본 1회 확인 → ② 불가하면 `requestedLandscapeCropRatio` 인자 제거 후 재빌드 → ③ `:2785` 그래프 인자 수정은 43에서 처리(빌드 42를 막지는 않음).

## 확인하지 못한 것 (UNVERIFIED)

1. **A13(아이폰11) 4K30 실시간 인코딩 여유**: 4K30 4:3 writer 경로에서 프레임 드롭·발열·Stop 지연이 실제로 개선되는지. 확인 방법: `testASPECT1020FourByThreeFromSixteenByNineFormatIsCropped`의 `stop_seconds`를 빌드 41/42로 비교 + `shared_video_data_movie_stop_drain`/`horizon_lock_recording_finished`(dropped_video_frames) 로그.
2. **저장본의 방향·색·HDR 태그**: writer 경로가 `MovieFileOutput`과 동일한 트랙 변환·컬러 메타데이터를 남기는지. HDR on + 4K 4:3 조합은 코드상 10-bit 픽셀 포맷(`:4713-4721`)과 HEVC Main10 프로파일(`:5688`)을 요청하지만, 파일에 실제로 HLG/BT2020 태그가 붙는지는 Photos 사본으로만 확인 가능.
3. **녹화 시작 재구성의 실제 비용**: `configureSession` 재실행이 몇 ms인지, 프리뷰가 끊기는지. 확인 방법: `camera_start_requested`→`camera_start_ready` 및 `recording_session_configuration_reused` 유무를 빌드 41/42 로그로 비교.
4. **재시도 경로의 실제 체감 시간**: 위 계산은 코드상 최악값(3~5초 × 4 + 3.5초). 실기기에서 `camera_start_retry_scheduled/started/skipped/exhausted` 타임스탬프로 확인 필요.
5. **호스트 테스트 통과 여부**: `swift test`를 실행하지 않았다(빌드 금지 지시). `temp.md`의 "6 PASS" 기록은 재확인하지 않았다. 확인 방법: `ShotGuideCameraKit`에서 `swift test --filter SharedMovieDataAspectCropPolicyTests` 및 `SingleCameraStartReadinessPolicyTests`.
6. **`try?` commit 실패가 실제로 발생하는지**: 5개 지점에서 commit이 실패하는 조건이 실기기에서 나타나는지 로그로 확인하지 못했다.
7. **4K60 4:3이 빌드 41에서 실제로 writer 크롭 경로를 탔는지**: 코드상 `finalDisplayAspectRatio`가 이번 diff 이전에도 전달되고 있었다는 것까지만 확인(라인 2914는 diff에 없음). 실기기 로그 `writer_final_aspect_crop_applied=true`로 확인 필요.
