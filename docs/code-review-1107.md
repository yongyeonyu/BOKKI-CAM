# Code_review.md 재검증 결과 (2026-11-07, 현재 코드 기준)

- 대상: `Code_review.md` 140건. 소스 수정·빌드·기기 실행 없음. 정적 읽기만 함.
- 신뢰도는 각 항목에 붙은 표기를 따름. 원 요약표(25/36/79)와 항목 표기 합(26/34/80)이 조금 다름.
- 항목 번호 `[G<묶음>-<n>]`의 n은 원 문서 묶음 안 순번(묶음 1·2는 1-43으로 이어서 매김). 원 제목을 함께 적어 찾을 수 있게 함.

## 집계

| 신뢰도 | REAL | FIXED/GONE | NOT A BUG | UNSURE | 계 |
|---|---|---|---|---|---|
| 높음 | 6 | 20 | 0 | 0 | 26 |
| 중간 | 9 | 21 | 4 | 0 | 34 |
| 낮음 | 24 | 29 | 19 | 8 | 80 |
| 계 | 39 | 70 | 23 | 8 | 140 |

## REAL (아직 남아 있는 결함)

- **높음** `CameraCaptureService.swift:4843-4852` — 주석은 프리뷰 브랜치 제외 후 1회 재시도를 약속하나 본문은 configureSessionGraph 단순 호출. 선택적 프리뷰 브랜치가 그래프 구성을 실패시키면 재시도 없이 녹화 준비 전체가 throw됨. (원 항목 [G2-16] configureSessionGraphPreservingRecording 주석과 구현 불일치 (재시도 로직 없음))
- **높음** `CameraCaptureService.swift:4269-4271 (호출 3875)` — 호출부가 .slowMotion일 때만 부름. multiplier = 1/15 분기는 죽은 코드. 정리 대상. (원 항목 [G2-17] retimedVideoResult의 도달 불가능한 else 분기)
- **높음** `ShotGuide/ShotGuideCameraView.swift:4549` — 호출 4곳 모두 onOpenSettings를 넘기지 않아 "Open Settings" 버튼 코드가 실행되지 않음(죽은 코드, 권한 거부 시 이 화면도 EmptyView). (원 항목 [G3-8] cameraStatusView의 onOpenSettings 분기 도달 불가)
- **높음** `ShotGuide/CameraPreview.swift:1327` — 두 패널에 같은 렌즈를 고르면(sharedSensorCrop) secondary driver가 nil이라 가로 핸들러가 등록되지 않고, showsContent=true인 16:9 패널이 검게 남음. 실기기로 한 번 확인 권장. (원 항목 [G4-1] 공유 센서 모드에서 가로 패널에 프레임 없음)
- **높음** `ShotGuide/CaptureResolutionModels.swift:192` — 여전히 테스트에서만 쓰이고 atLeastHD720(206)과 같은 조건인 죽은 코드. 동작 영향은 없음. (원 항목 [G5-8] 프로덕션에서 호출되지 않는 meetsMinimumVideoResolution)
- **높음** `ShotGuide/CameraDualPreviewLayoutBar.swift:193` — 체크가 여전히 abs(opacity - 1) < 0.01 하드코딩이고 현재 투명도 입력이 없어, 45%를 골라도 메뉴는 100%에 표시됨. (원 항목 [G7-2] 녹음 GPS HUD 투명도 메뉴가 항상 100%를 선택 상태로 표시)
- **중간** `CameraHUDMapView.swift:359-365` — 마지막 GPS 갱신이 직전 경로 갱신 후 1초 안에 오고 GPS가 멈추면, 다음 SwiftUI 업데이트 전까지 마지막 경로 구간이 지도에 그려지지 않음. (원 항목 [G2-35] 지도 경로 업데이트가 1초 스로틀에서 버려지고 재시도가 없음)
- **중간** `ShotGuide/ShotGuideCameraView.swift:1405` — launch argument 가드 없이 슬롯마다 "overlay photo state" 요소가 생겨 VoiceOver 사용자가 화면을 훑을 때 의미 없는 항목 3개를 듣게 됨. (원 항목 [G3-9] 접근성 readback Text가 항상 렌더링)
- **중간** `ShotGuide/Editor/GuideEditorControls.swift:77` — body 반복 읽기는 onAppear로 고쳐졌지만 `try?`는 남아, 저장 파일이 손상되면 "No Saved Guides"만 보여 사용자가 저장본이 사라졌다고 오해함. (원 항목 [G4-10] 가이드 로드 오류를 빈 목록으로 숨김)
- **중간** `ShotGuide/CameraPreview.swift:2723` — performGraphOperation이 graphNotReady 등으로 throw하면 조용히 return하는데 previewConnectionGeneration은 이미 갱신돼, 같은 세대로 다시 configure돼도 재연결하지 않고 진단도 남지 않음. (원 항목 [G4-2] MultiCam 미리보기 연결 실패 후 같은 세대 재시도 불가)
- **중간** `ShotGuide/MultiCamCaptureService.swift:893-913, 933-950` — 압박 알림이 2초 안에 여러 번 오면 복구 Task가 여러 개 돌고, applyVideoConfiguration await 중 reset()이 appliedVideoConfiguration을 nil로 비워도 복구 완료 시 다시 채워 상태가 어긋남. (원 항목 [G5-2] 자원 압박 복구 Task 중복 실행 및 await 이후 재검사 누락)
- **중간** `ShotGuide/CameraResourceStatusPanel.swift:227-235, 258-263` — 위/아래 버튼을 refreshQueue 전에 두 번 누르면 두 번째 reorder가 이동 전 queueItems 기준이라 첫 이동이 되돌아감. (원 항목 [G6-10] 연속 이동 시 큐 순서 저장이 오래된 스냅샷으로 덮어씀)
- **중간** `ShotGuide/SafeAudioWriterSettings.swift:42 (호출 HorizonLockRecorder.swift:437)` — 모든 후보가 canApply에서 거부되면 미검증 44.1k 모노 설정으로 AVAssetWriterInput을 만들어 ObjC 예외로 Horizon Lock 녹화 시작 시 앱이 중단됨. (원 항목 [G7-1] SafeAudioWriterSettings 최종 폴백이 검증 없이 반환됨)
- **중간** `ShotGuide/DeferredCaptureProcessing.swift:694 (ShotGuideApp.swift:268)` — 손상된 deferred-processing.json 하나가 남으면 hasPendingJobs가 계속 true라 앱 활성화마다 BG 처리 요청이 다시 제출되고 아무 일도 못 함. 자동 정리도 .unsaved로 분류해 지우지 않음. (원 항목 [G7-7] 읽기 실패한 저널이 있으면 백그라운드 작업이 무기한 재예약됨)
- **중간** `ShotGuide/AirPodsTrackRecorder.swift:513 (persistJournal 674)` — 탭 콜백 스레드가 writeLock을 잡은 채 약 1초마다 JSON 인코딩과 atomic 파일 교체를 해, 저장소가 느릴 때 오디오 버퍼가 밀리고 같은 락을 쓰는 메인 스레드(paused/take 접근)도 대기함. (원 항목 [G8-4] 오디오 탭 콜백에서 journal JSON 파일을 주기적으로 기록)
- **낮음** `PhotoLibraryVideoLoader.swift:93-94` — 로더는 .requestProgress만 설정하므로 .downloading 검사는 항상 거짓. iCloud 진행률 콜백이 순서가 뒤바뀌어 오면 진행 막대가 뒤로 갈 수 있음. (원 항목 [G1-13] 사진 라이브러리 진행률 단조 증가 검사가 실행되지 않음)
- **낮음** `CameraCaptureController.swift:6403-6422` — 연타하면 두 Task가 모두 isRecordingPaused=false를 읽음. 서비스 pause는 멱등이지만 AirPods 트랙 녹음 중이면 두 번째 AirPodsTrackRecorder.pause()가 notRecording을 던져 오류 배너가 뜸. (원 항목 [G1-5] 일시정지 토글 연타 시 상태 확인 전 중복 실행)
- **낮음** `CameraCaptureService.swift:2555, 2563-2565 (크롭 2868-2886, 렌더러 PortraitLightingRenderer.swift:202-207)` — auxiliaryGeometryMatches는 horizon 레벨링만 봄. Portrait 1:1/16:9로 찍으면 크롭된 이미지에 원본 4:3 깊이·매트를 가로세로 비균일 스케일로 늘려 붙여 배경 흐림 경계가 피사체와 어긋남. (원 항목 [G2-23] 포트레이트 aspect crop 후에도 깊이/매트를 원본 기하로 합성함)
- **낮음** `CameraCaptureService.swift:3620` — 정지 후 프로세서 재구성 실패가 기록 없이 삼켜짐. 다음 Horizon 녹화가 일반 오류로 실패해도 원인 진단이 남지 않음. (원 항목 [G2-27] configureHorizonLockProcessor 실패를 try?로 무시)
- **낮음** `CameraCaptureService.swift:9439-9442` — 콜드 런치에 장치 목록이 비면 액터 스레드를 최대 1초 잡음. 그동안 같은 액터의 프리뷰 바인딩 등 요청이 밀림(의도된 재시도라 영향은 작음). (원 항목 [G2-32] 액터 안에서 Thread.sleep으로 최대 1초 블로킹)
- **낮음** `ShotGuide/CameraDiagnostics.swift:937` — 녹화 중 로그가 32MB에 닿으면 writer 큐에서 32MB Data를 한 번에 올려 메모리 피크가 생김(iPhone 11급에서 압박 가중). (원 항목 [G3-13] 로그 회전 시 32MB 전체를 메모리로 읽음)
- **낮음** `ShotGuide/CameraDiagnostics.swift:282` — `CameraDiagnostics.shared` 첫 접근(init 473행) 시 1MB 쓰기와 synchronize를 기다려, 메인 스레드 첫 접근이면 앱 시작이 그만큼 늦어짐. (원 항목 [G3-14] 진단 초기화에서 1MB 동기 쓰기+fsync)
- **낮음** `ShotGuide/MultiPhotoStagingModels.swift:313` — 연속 저장 시 앞 요청이 늦게 끝나면 asset 확인 없이 publish해 이전 사진 썸네일이 다음 Photos 변경 전까지 표시됨. (원 항목 [G4-14] 최근 사진 썸네일 오래된 요청이 덮어씀)
- **낮음** `ShotGuide/CameraLUTPreview.swift:1486` — 그래프 준비 중이라 reportLUTPreviewFailure가 보고를 버려도 rendererFailureReported는 이미 true라, 그 뒤 실제 렌더러 고장은 항목이 바뀔 때까지 다시 보고되지 않음. (원 항목 [G4-5] 렌더러 실패 fallback 래치 유지)
- **낮음** `ShotGuide/CameraProcessing.swift:823` — 정렬 confidence·이동량 초과로 거부된 버스트도 메타데이터에 ghostingRejected=true로 남아 진단 원인이 틀림(진단 영향만). (원 항목 [G5-12] ghostingRejected가 고스팅과 무관한 실패에도 true)
- **낮음** `ShotGuide/VideoCombinationFormatPolicy.swift:42-47` — 1080p30을 고른 뒤 HDR을 켜면 shouldSelectMaximum이 true가 되어 해상도·fps가 최대값으로 바뀜(의도 여부는 사용자 확인 필요). (원 항목 [G5-15] HDR 토글이 EIS 주석 아래에 있음)
- **낮음** `ShotGuide/LockedCaptureImporter.swift:33, 62` — 미디어 없는 잠금 촬영 세션은 invalidate되지 않아 매 실행 .initial로 다시 들어옴(동작 영향 작음). (원 항목 [G5-16] 지원 미디어가 없는 세션이 영구히 확인되지 않음)
- **낮음** `ShotGuide/DualAspectVideoProcessor.swift:334` — nominalFrameRate가 0인 소스면 오류 없이 1fps 파생본이 만들어짐(드문 입력). (원 항목 [G5-18] 트랙 frame rate가 0이면 1fps로 내보내짐)
- **낮음** `ShotGuide/MultiCamCaptureService.swift:1264, 1269` — 고정 조리개 포맷이나 supportsExposureModeCustom 실패면 그냥 return해, 이전 custom 노출이 continuous auto로 돌아가지 않음(iOS 27 가변 조리개 기기 한정). (원 항목 [G5-5] 조리개 복원 주석-동작 불일치, 고정 조리개에서 노출 미복귀)
- **낮음** `ShotGuide/CameraResourceStatusPanel.swift:29, 44-47` — processedOnly·Photos 저장 꺼짐 항목도 "저장 대기" 수에 들어가 숫자가 줄지 않음. (원 항목 [G6-11] "Originals Awaiting Save"에 로컬 전용 항목 포함)
- **낮음** `ShotGuide/HorizonLockRecorder.swift:131-139` — origin 대기 중 프레임은 received만 늘어 received ≠ written + dropped로 readback 회계가 어긋남(진단 영향). (원 항목 [G6-8] 녹화 프레임 수신 카운터가 origin 대기 중에도 증가)
- **낮음** `ShotGuide/CameraLongRunAssetValidation.swift:186, 269` — 검은 화면 영상·사진이 저장돼도 validation_passed=true로 기록돼 프로브가 통과 처리함. (원 항목 [G6-9] 롱런 검증이 블랙 프레임과 무관하게 통과)
- **낮음** `ShotGuide/DeferredPhotoProcessing.swift:2199` — embeddingImageMetadata가 nil이면 진단 없이 GPS·촬영 시각·모드가 빠진 파일을 저장해, 누락 원인을 로그로 찾을 수 없음. (원 항목 [G8-12] 메타데이터 삽입 실패를 기록 없이 원본으로 대체)
- **낮음** `ShotGuide/HorizonLockFrameProcessor.swift:678, 759` — held 보정 프레임이 passthrough와 rendered 둘 다 올려 frames_total·fps 진단 값이 부풀려짐(영상에는 영향 없음). (원 항목 [G8-14] 보정 프레임이 passthrough와 rendered에 이중 집계됨)
- **낮음** `ShotGuide/HorizonLockFrameProcessor.swift:1118-1132` — 원본 포맷 풀 생성이 실패하면 BGRA 서명만 저장되어, 다음 프레임마다 원본 포맷 CVPixelBufferPoolCreate를 다시 시도함. (원 항목 [G8-15] 지원되지 않는 소스 포맷에서 매 프레임 풀 생성을 재시도)
- **낮음** `ShotGuide/DeferredPhotoProcessing.swift:946` — 사진 모드에서 LUT 없이 소프트웨어 조리개만 켜고 1:1 비율이나 수평 보정으로 찍으면, 크롭·레벨링된 nativeInput 대신 photoPayload 원본으로 블러를 걸어 비율·수평이 빠진 사진이 저장됨. (원 항목 [G8-6] 수평 보정 등 네이티브 입력이 있어도 비-LUT 파생물이 원본 바이트를 사용)
- **낮음** `ShotGuide/DeferredPhotoProcessing.swift:537` — 같은 take를 processPriority가 락을 잡고 await 중일 때 이 루프가 락 없이 stage를 .outputsPersisted로 써서, 이후 두 쓰기 중 늦은 쪽이 다른 쪽 단계·파생 기록을 덮을 수 있음. (원 항목 [G8-7] processPending/processPendingPriority가 take 락 없이 job 단계를 덮어씀)
- **낮음** `ShotGuide/DeferredPhotoProcessing.swift:493` — 읽을 수 없는 레거시 staging.json이 있으면 마이그레이션이 false를 반환하지만 버려져, 그 작업은 대기열에 안 보이고 hasPendingJobs도 false가 됨(구버전 데이터가 남은 기기만 해당). (원 항목 [G8-8] 레거시 마이그레이션 실패가 pending 판정에서 무시됨)
- **낮음** `ShotGuide/DeferredPhotoProcessing.swift:1267 (DeferredPhotoLibraryWriter.swift:96)` — 배치가 자산을 만든 뒤 validPhotoIdentifier 읽기 확인에서 빠진 항목은 개별 저장으로 다시 만들어 Photos에 같은 사진이 두 장 생김. (원 항목 [G8-9] 배치 원본 저장 실패 시 개별 저장 재시도로 사진이 중복될 수 있음)

참고: G2-17·G3-8·G5-8(높음)은 죽은 코드라 동작 영향은 없음. G4-1은 공유 센서(같은 렌즈) Dual Aspect에서 16:9 패널에 프레임 핸들러가 없는 것을 코드로 확인했으나 실기기 한 번 확인 권장.

## UNSURE (실기기 확인 필요)

- **낮음** `PiPScreenCaptureFallback.swift:387-407` — 코드는 그대로이며 idle/blank는 상태 분기에서도 실패 처리(의도된 fail-closed로 보임). iPhone 18 Pro Max(iOS 27)에서 PiP 화면 캡처 경로로 렌즈를 가린 정적 장면을 녹화해 screen_capture_invalid_frame / screen_capture_frame_idle 진단이 나오는지 확인 필요. (원 항목 [G1-7] 사진 PiP: 이미지 버퍼가 없는 idle/blank 프레임이 invalidFrame으로 실패)
- **낮음** `PiPScreenCaptureFallback.swift:536-539` — 1.5/fps 초과 시 즉시 실패는 그대로. 위와 같은 정적 장면 PiP 녹화에서 screen_capture_cadence_mismatch 발생 여부 확인 필요. (원 항목 [G1-8] 화면 프레임 공백 시 cadence 검사로 PiP 녹화 전체 실패)
- **낮음** `CameraCaptureService.swift:2994-3003` — 9:16은 사진 화면비 목록(allCases, ShotGuideCameraView.swift:2549)에 노출됨. raster 방향 기준 비율 반전이 맞는지는 기기 확인 필요. 세로로 들고 16:9·9:16 사진을 각각 찍어 저장된 픽셀 크기·EXIF 방향 비교. (원 항목 [G2-24] 9:16 사진 크롭에서 세로/가로 방향이 반전될 수 있음)
- **낮음** `MultiCameraScreenRecording.swift:203-211` — RVWAP1015A로 delegate 도착을 기다리는 의도된 구조. 실기기에서 멀티캠 화면녹화 중 제어 센터로 시스템 녹화를 끊은 뒤 정지·재시작해 다음 start가 "Another screen recording is in progress"로 막히는지 확인 필요. (원 항목 [G2-40] stop 시 recorder가 이미 멈춰 있으면 ownsSession이 영구히 true로 남을 수 있음)
- **낮음** `RecordingCompositionSession.swift:109-119, RideHUDMapSnapshotProvider.swift:666-704` — 여전히 타임아웃 없음(취소만 반영). 비행기 모드로 대시보드 HUD 멀티캠 녹화를 시작해 MLNMapSnapshotter가 끝나지 않고 시작이 멈추는지 확인 필요. (원 항목 [G2-43] 녹화 시작 전 초기 지도 준비에 타임아웃이 없음)
- **낮음** `ShotGuide/CameraCaptureController+PerformanceProbe.swift:1360` — recentResult를 녹화 시작 때 비우지 않음. `-ShotGuidePerformance...` 반복 녹화 프로브를 2회 이상 돌려 반복마다 processing_job_id가 다른지 결과 폴더에서 확인. (원 항목 [G3-12] 성능 프로브가 이전 테이크 processingJobID를 읽음)
- **낮음** `ShotGuide/MultiCamCaptureService.swift:633-636` — stopRunning/queue.sync 패턴 그대로. 멀티캠 렌즈 전환 반복 시 액터 지연(signpost) 측정 필요. (원 항목 [G5-3] 액터 안에서 AVCaptureSession 블로킹 호출)
- **낮음** `ShotGuide/MultiCamCaptureService+VideoConfiguration.swift:737-930` — 공유 경로는 여전히 videoSettings를 안 건드림(독립 경로 610-627만 설정). 독립 HDR → 공유 SDR 전환 후 multicam_video_output_pixel_format과 실제 버퍼 포맷 비교 필요. (원 항목 [G5-4] 공유 센서 경로가 출력 픽셀 포맷을 설정하지 않음)

## 부수 발견 (원 목록 밖)

- `CameraControlsView.swift:207-208`: 미사용 @State `isVideoFormatPopoverPresented`, `showLowPhotoResolutions`가 새로 남음.
- `CameraControlsView.swift:2413-2416`: 퀵테이크 해제가 isCaptureDisabled를 확인하므로, 비활성 중 손을 떼면 퀵테이크 녹화가 멈추지 않을 수 있음. 실기기 확인 권장.
- `DualAspectVideoProcessor.swift:161-226`: 두 소스 overload는 내보내기 실패 시 부분 출력 폴더가 남을 수 있음.
- `CameraCaptureService.swift:316-344`: 보정 전용 `prepareCalibrationRAW`만 ObjC 예외 래퍼 없이 commitConfiguration을 호출.

고쳐졌거나 버그가 아닌 93건의 근거는 git의 `Code_review.md`(이 문서를 만든 커밋 직전)에 원문이 있습니다.
