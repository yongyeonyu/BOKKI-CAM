# ShotGuide 코드 리뷰 노트 (읽기 전용)

- 대상: `ShotGuide/` 앱 코드 139개 파일, 약 8.7만 줄 (테스트 `ShotGuideTests/`는 범위 제외)
- 방식: 8개 묶음으로 나눠 파일을 끝까지 읽고 의심 지점만 기록. 소스는 수정하지 않음.
- 확인 수준: 정적 읽기 기준. 실행·재현으로 검증한 항목이 아님. 신뢰도 "낮음"은 호출 측이나 실기기 동작을 추가로 확인해야 함.
- 주의: 그룹 8의 `ShotGuideCameraKit/Sources/...` 항목 1건은 `ShotGuide/` 범위 밖.

## 요약

| 묶음 | 건수 | 높음 | 중간 | 낮음 |
|---|---|---|---|---|
| 1 | 15 | 1 | 5 | 9 |
| 2 | 28 | 2 | 9 | 17 |
| 3 | 14 | 5 | 4 | 5 |
| 4 | 15 | 4 | 4 | 7 |
| 5 | 18 | 2 | 6 | 10 |
| 6 | 15 | 4 | 1 | 10 |
| 7 | 13 | 5 | 4 | 4 |
| 8 | 22 | 2 | 3 | 17 |
| 합계 | 140 | 25 | 36 | 79 |

※ 그룹 2·4·5·6·7·8 등 일부 묶음은 리뷰어 보고의 집계 값을 그대로 옮김.

## 우선 확인 권장 (높음 + 실제 동작 영향)

- 사진 라이브러리·저장 경로: `DeferredPhotoProcessing.swift` 264-317 (다건 enqueue 실패 시 job 디렉터리 고아화, 영구 pending)
- 오디오: `AirPodsTrackRecorder.swift` 610-617 (비치명 마이크 복구 실패 후 모든 쓰기 차단)
- 미리보기: `CameraPreview.swift` 1261-1306 (공유 센서 모드에서 가로 패널에 프레임이 전달되지 않음)
- 녹화 원본 삭제: `CameraCaptureController.swift` 9195-9198, 9631-9645 (saveToPhotos 꺼짐 시 원본 삭제 가능)
- 상태 복구: `MultiCamCaptureService.swift` 553-577, 872-936 (웜 재사용 실패 롤백 누락, 자원 압박 복구 중복·상태 불일치)
- 진단·I/O: `CameraDiagnostics.swift` 791-812 (락 안에서 대용량 I/O, 캡처 경로 shouldSample 지연)
- 사진 저장: `CameraPhotoLibraryImporter.swift` 124-141 (원본 저장 후 가공본 실패가 전체 실패로 보임)
- 죽은 코드 다수: `CameraControlsView.swift`, `CameraDualPreviewLayoutBar.swift`, `DeferredCaptureProcessing.swift` (autoRetryFailedJobs, processPending 호출처 없음), `CaptureResolutionModels.swift`, `ShotGuideCameraView.swift` (dualAspectLayoutOrderMenu, onOpenSettings 도달 불가)

---

<!-- group 1 -->

### 녹화 종료 시 saveToPhotos가 꺼져 있으면 녹화 원본이 삭제될 수 있음
- 파일: ShotGuide/CameraCaptureController.swift
- 줄: 9195-9198, 9631-9645 (멀티캠 경로 8827-8844)
- 사유: wantsPhotoLibrarySave가 false(saveToPhotos 꺼짐, creator 아님)인 단일 카메라 경로는 stagingFiles에 원본 sourceURL을 넣고 canDeleteStaging을 false로 바꾸지 않음. 그러면 canDeleteStaging && !wantsPhotoLibrarySave 조건으로 원본이 삭제되고 결과에서 경로가 제거됨. 멀티캠 경로도 takeDirectory 전체가 지워지는 같은 구조. 해당 토글이 UI에 노출되는지는 미확인.
- 신뢰도: 중간

### AirPods 라우트 옵저버가 해제되지 않음
- 파일: ShotGuide/CameraCaptureController.swift
- 줄: 784, 837-842 (deinit 1811-1849)
- 사유: airPodsRouteObserver는 등록만 되고 removeObserver가 없으며 deinit 정리 목록에도 없음. 컨트롤러 해제 후에도 routeChangeNotification마다 블록이 실행됨(weak self라 동작은 무해, 누수만).
- 신뢰도: 높음

### 빠른 촬영(QuickTake) 플래그가 시작 거부 시 해제되지 않음
- 파일: ShotGuide/CameraCaptureController.swift
- 줄: 5653-5666, 7918-7933
- 사유: startQuickTake가 isQuickTake = true를 세운 뒤 startRecording을 호출하는데, startRecording의 조기 반환(graph 미준비, 시작 대기 중, 전환 중)에서는 플래그를 되돌리지 않음. 이후 일반 녹화 stop이 restorePreviewSettings: isQuickTake를 잘못 true로 받아 프리뷰 재구성이 실행됨.
- 신뢰도: 중간

### 노출 보정 취소가 멀티 포토 취소 이벤트로 기록됨
- 파일: ShotGuide/CameraCaptureController.swift
- 줄: 3969-3971
- 사유: scheduleExposureBias의 catch is CancellationError가 "multi_photo_capture_cancelled"를 기록. 노출 보정 취소가 멀티 포토 촬영 취소로 집계되어 진단 로그를 오해하게 함.
- 신뢰도: 중간

### 일시정지 토글 연타 시 상태 확인 전 중복 실행
- 파일: ShotGuide/CameraCaptureController.swift
- 줄: 5462-5482
- 사유: toggleRecordingPause는 isBusy를 세우지 않고 Task 안에서 isRecordingPaused를 읽음. 연속 탭 시 첫 Task가 await 중인 동안 두 번째 Task도 같은 값을 읽어 pauseRecording()이 두 번 호출될 수 있음.
- 신뢰도: 낮음

### 컨트롤러 deinit에서 liveQR 수신 Task가 취소되지 않음
- 파일: ShotGuide/CameraCaptureController.swift
- 줄: 721, 1751-1768 (deinit 1811-1849)
- 사유: liveQRCodeTask는 생성만 되고 취소되지 않아 스트림이 값을 보낼 때까지 대기 상태로 남음. cinematicSubjectTask와 달리 deinit 취소 목록에서 빠져 있음.
- 신뢰도: 낮음

### 사진 PiP: 이미지 버퍼가 없는 idle/blank 프레임이 invalidFrame으로 실패
- 파일: ShotGuide/PiPScreenCaptureFallback.swift
- 줄: 386-406
- 사유: processScreen이 CMSampleBufferGetImageBuffer가 nil이면 바로 invalidFrame으로 실패. ScreenCaptureKit의 idle/blank/suspended 프레임은 보통 이미지 버퍼 없이 상태만 오므로 아래 unusableFrameStatus 분기와 .started 분기에 도달하지 못해, 정적 화면에서 녹화 전체가 실패할 수 있음.
- 신뢰도: 낮음

### 화면 프레임 공백 시 cadence 검사로 PiP 녹화 전체 실패
- 파일: ShotGuide/PiPScreenCaptureFallback.swift
- 줄: 536-539
- 사유: 메인 프레임과 가장 가까운 화면 프레임 간격이 1.5 / selectedFrameRate를 넘으면 즉시 cadenceMismatch로 실패. 화면이 잠시 정적이라 콜백이 끊기면 일시적 공백만으로 녹화가 폐기됨.
- 신뢰도: 낮음

### 오디오 샘플 버퍼의 비연속 블록 버퍼를 연속으로 간주
- 파일: ShotGuide/AudioWaveformMeter.swift
- 줄: 216-229
- 사유: CMBlockBufferGetDataPointer의 lengthAtOffset이 length보다 작을 수 있는 분할 버퍼에서, totalLength >= length만 확인하고 byteCount 전체를 연속 포인터로 읽음. lengthAtOffsetOut >= length 확인이 필요하며, 없으면 할당 범위를 벗어난 읽기가 생김.
- 신뢰도: 중간

### 노이즈 제거 writer/reader가 오류 경로에서 취소되지 않음
- 파일: ShotGuide/CameraDenoisedVideoProcessor.swift
- 줄: 276-335
- 사유: 프레임 루프에서 throw가 나면 writer.cancelWriting()과 reader.cancelReading()이 호출되지 않아 AVAssetWriter가 writing 상태로 해제됨. 임시 파일은 defer로 지워지지만 writer 정리는 안 됨.
- 신뢰도: 낮음

### LUT 썸네일: 키가 바뀐 뒤 렌더 실패 시 이전 LUT 이미지가 남음
- 파일: ShotGuide/CameraLUTPickerView.swift
- 줄: 178-208
- 사유: .task(id: renderKey)에서 새 렌더가 nil을 반환하면 renderedImage가 갱신되지 않아 이전 항목/강도의 썸네일이 계속 표시됨. 선택된 LUT와 미리보기가 어긋남.
- 신뢰도: 낮음

### 워치에서 온 zoom 값에 범위 검증이 없음
- 파일: ShotGuide/CameraRemoteCoordinator.swift
- 줄: 99-103
- 사유: 워치 메시지 value를 Double로만 캐스팅해 settings.zoomFactor에 넣고 applySettings를 호출. NaN이나 기기 범위 밖 값이 그대로 전달됨. 컨트롤러 쪽 클램프 여부는 미확인.
- 신뢰도: 낮음

### 사진 라이브러리 진행률 단조 증가 검사가 실행되지 않음
- 파일: ShotGuide/PhotoLibraryVideoLoader.swift
- 줄: 93-94
- 사유: if case .downloading(let previous) = self.state 분기는 이 로더가 설정하지 않는 상태(로더는 .requestProgress만 설정). 진행률이 뒤로 가는 것을 막는 조건이 적용되지 않음.
- 신뢰도: 낮음

### 우측 정렬 강조선 y 위치 삼항 연산자 양쪽이 같음
- 파일: ShotGuide/RideHUDVideoProcessor.swift
- 줄: 438
- 사유: let lineY = alignment == .left ? frame.minY : frame.minY 는 양쪽이 같아 정렬별 차이를 의도한 코드와 맞지 않음.
- 신뢰도: 낮음

### 대시보드 위젯 리사이즈에서 클램프 전 값이 먼저 적용됨
- 파일: ShotGuide/CameraRideHUDViews.swift
- 줄: 385-398
- 사유: resizeWidget이 클램프 전 updated로 updateWidget을 한 번 호출한 뒤 클램프하고 다시 호출. 첫 호출이 충돌 해소 레이아웃을 중간 상태로 기록해 리사이즈 중 위젯이 흔들릴 수 있음.
- 신뢰도: 낮음

---

<!-- group 2 -->

### configureSessionGraphPreservingRecording 주석과 구현 불일치 (재시도 로직 없음)
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 4379-4388
- 사유: 주석은 옵션 프리뷰 브랜치를 제외한 뒤 같은 설정으로 한 번 재시도한다고 하나, 본문은 configureSessionGraph를 그대로 호출하는 래퍼. 프리뷰 음성 분기가 실패하면 재시도 없이 throw되어 주석의 ACTLAT1006 동작이 없음.
- 신뢰도: 높음

### retimedVideoResult의 도달 불가능한 else 분기
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 3799-3801 (호출 3393)
- 사유: 호출부가 result.mode == .slowMotion일 때만 retimedVideoResult를 불러 else { multiplier = 1 / 15 } 분기는 실행될 수 없음.
- 신뢰도: 높음

### 가드 이전에 airPodsVideoOrigin을 초기화하여 진행 중 녹화의 오디오 기준점이 지워짐
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 2712-2725 (alreadyRecording 가드 2722)
- 사유: startRecording이 alreadyRecording 가드 이전에 airPodsVideoOrigin = nil을 실행. 녹화 중 중복 시작 요청이 오면 throw되지만 진행 중 녹화의 오디오 호스트 원점이 이미 지워져, 정지 시 오디오 보정이 누락될 수 있음.
- 신뢰도: 중간

### 시작 실패 경로에서 stop이 호출되어 실패로 보고된 녹화가 Photos에 저장될 수 있음
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 3090-3094 (finishRecording 7646-7669)
- 사유: startRecording catch에서 movieOutput.isRecording이면 stopRecording()을 호출하고 호출자에게 에러를 던짐. 이후 finishRecording은 movieContinuation == nil이라 unsolicited 경로로 빠지고 recordingSettings?.saveToPhotos ?? true에 따라 깨끗하게 끝난 파일을 Photos에 저장할 수 있음.
- 신뢰도: 중간

### 연속/버스트 촬영이 이전 촬영의 horizon roll을 재사용함
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 2559-2590
- 사유: pendingHorizonPhotoRoll은 capturePhoto 시작 시에만 설정되고 사용 후 지워지지 않음. captureBurst는 roll 없이 performPhotoCapture를 호출하므로 horizonLevelledPhotoResult가 직전 단발 촬영의 stale roll로 버스트 프레임을 회전·크롭할 수 있음.
- 신뢰도: 중간

### start() 실패/취소 시 lifecycle이 .configuring에 머묾
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 711-780 (checkpoint 719, 734, 752, 761, 768, 780)
- 사유: lifecycle = .configuring(711) 이후 checkpoint()가 throw해도 .failed로 바꾸지 않음. updatePreviewBinding은 .configuring을 notReady로 취급하므로 취소된 start 뒤 다음 start 전까지 프리뷰 바인딩이 계속 거부될 수 있음.
- 신뢰도: 중간

### 공유 고속 녹화 경로에서 HorizonLockRecorder가 실패 시 정리되지 않음
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 2854-2876
- 사유: HorizonLockRecorder를 2854행에서 만든 뒤 2874행 Task.sleep이 취소되거나 2876행 guard에서 throw되면 recorder.cancel()이 호출되지 않아 임시 mov 파일과 writer 리소스가 남음.
- 신뢰도: 중간

### 포트레이트 aspect crop 후에도 깊이/매트를 원본 기하로 합성함
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 2219-2229 (transformedPhotoResult 2506-2527)
- 사유: auxiliaryGeometryMatches는 horizon 레벨링 여부만 확인. transformedPhotoResult가 이미 센터 크롭한 이미지에 깊이/매트는 전체 해상도 그대로 PortraitLightingRenderer에 전달됨. 렌더러가 기하 차이를 보정하는지는 미확인.
- 신뢰도: 낮음

### 9:16 사진 크롭에서 세로/가로 방향이 반전될 수 있음
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 2637-2643
- 사유: .nineBySixteen의 requestedRatio는 이미 세로형(0.5625)인데 세로 원본일 때 1/requestedRatio를 적용해 1.78(가로)이 됨. 사진 모드에서 9:16이 실제 선택 가능한지는 미확인.
- 신뢰도: 낮음

### 액터 내 여러 곳에서 session.commitConfiguration()을 ObjC 예외 브리지 없이 직접 호출
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 4955-4957 (동일 패턴 7008, 7058, 7284, 7399)
- 사유: 4536/4757행은 commitCatchingObjCException으로 감싸며 SESCMT925 주석은 commit 예외가 프로세스를 중단시킨다고 명시. 그러나 updatePreviewDepthOutput(4957)은 직접 commit하며, 같은 문제가 7008, 7058, 7284, 7399행에도 있음.
- 신뢰도: 중간

### reconfigure가 stopRunning 후 실패하면 세션이 정지된 채 남을 수 있음
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 851-880 (stopRunning 851/863, startRunning 878)
- 사유: stopRunning 후 configureSession(872)이 throw하면 startRunning(878)에 도달하지 않음. defer가 .failed로 바꾸므로 완전 정지는 아니지만 호출자가 재시작하지 않으면 프리뷰가 정지된 채 남음.
- 신뢰도: 낮음

### configureHorizonLockProcessor 실패를 try?로 무시
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 3161-3172 (startRecording 2915)
- 사유: stopRecording defer의 try? configureHorizonLockProcessor(...)가 실패를 삼킴. 다음 Horizon 녹화 시작이 2915행에서 일반 오류로 실패하고 원인은 기록되지 않음.
- 신뢰도: 낮음

### 녹화 중 setVideoRotationAngle이 조용히 반환하여 방향 변경이 누락됨
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 4250-4251
- 사유: 녹화 가드에 걸리면 physicalOrientation, videoRotationAngle을 갱신하지 않고 return. restoreIdlePreviewConfiguration이 이 값을 다시 적용하지 않으면 녹화 중 회전이 종료 후에도 반영되지 않을 수 있음.
- 신뢰도: 낮음

### reset/stop이 horizonLowLightTask를 취소하지 않아 루프가 계속 돎
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 5249-5255 (reset 913-994, stop 902-908)
- 사유: 이 Task는 500ms마다 돌지만 reset/stop이 취소하지 않음. device 가드 덕분에 잘못 적용되지는 않으며 영향은 유휴 폴링 누수에 그침.
- 신뢰도: 낮음

### 사진 촬영의 카운트다운/AE·AF 대기 중 throw 시 lifecycle이 복구되지 않음
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 1802-1809 (do/catch 1814)
- 사유: .countdown(1803) 또는 .capturingPhoto(1808) 설정 후 Task.sleep(1805)이나 settleFocusAndExposure(1809)가 throw하면 do/catch 밖이라 lifecycle이 .failed로 바뀌지 않음. 외부에서 이 상태를 읽는 곳은 찾지 못함.
- 신뢰도: 낮음

### setExternalAudioSessionManaged(true)를 두 번 호출하면 저장된 오디오 모드가 덮어써짐
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 2668-2676
- 사유: 두 번째 호출 시 airPodsSavedAudioMode = currentAudioInput?.multichannelAudioMode가 이미 .none으로 바뀐 값을 저장. 해제 시 원래 모드를 복원하지 못함.
- 신뢰도: 낮음

### 액터 안에서 Thread.sleep으로 최대 1초 블로킹
- 파일: ShotGuide/CameraCaptureService.swift
- 줄: 8098-8115
- 사유: discoverDevices()가 액터 컨텍스트에서 Thread.sleep(0.25)를 최대 4회 호출. 디바이스 발견이 비었을 때만 실행되지만 그동안 액터의 다른 요청이 밀림.
- 신뢰도: 낮음

### MultiPhotoPreviewSurfaceCoordinator.service가 잠금 없이 여러 스레드에서 접근됨
- 파일: ShotGuide/MultiPhotoPreview.swift
- 줄: 1272-1281
- 사유: service는 메인 스레드(connect/disconnect)에서 쓰이지만 프레임 콜백 receive(_:for:)에서 stateLock 밖으로 읽음. 콜백 스레드에 따라 데이터 경합 가능.
- 신뢰도: 낮음

### 경로 삭제/undo/redo 후 selectedPointHandle이 갱신되지 않아 다른 경로의 점을 삭제할 수 있음
- 파일: ShotGuide/OverlayGridEditorView.swift
- 줄: 743-766 (deleteSelectedPoint 956-972)
- 사유: selectedPointHandle은 pathIndex 기준. deleteSelectedPath(761-766)나 undo/redo(743-759)로 경로 배열이 바뀌어도 핸들을 비우지 않음. deletePoint 버튼은 selectedPointHandle != nil일 때 활성화되므로, 같은 인덱스로 밀려 들어온 다른 경로의 점을 지울 수 있음.
- 신뢰도: 중간

### 지도 경로 업데이트가 1초 스로틀에서 버려지고 재시도가 없음
- 파일: ShotGuide/CameraHUDMapView.swift
- 줄: 358-365
- 사유: updateContent는 1초 미만이면 경로를 갱신하지 않고 끝냄. 카메라 갱신과 달리 pendingCameraUpdate에 해당하는 재시도가 없어 GPS가 멈추면 마지막 경로 구간이 다음 SwiftUI 업데이트 전까지 그려지지 않음.
- 신뢰도: 중간

### 쌍 저장에서 원본 저장 후 가공본이 실패하면 전체가 throw되어 캡처 실패로 보임
- 파일: ShotGuide/CameraPhotoLibraryImporter.swift
- 줄: 124-141
- 사유: 배치 실패 후 개별 재시도에서 원본은 저장되지만 가공본이 실패하면 throw firstError로 savePhotoPairToLibrary 전체가 실패. 호출자(capturePhoto)는 원본이 이미 라이브러리에 들어갔음을 알 수 없음.
- 신뢰도: 중간

### 촬영 시각이 없으면 전체 사진 라이브러리를 순회함
- 파일: ShotGuide/CameraPhotoLibraryImporter.swift
- 줄: 450-458
- 사유: capturedAt이 nil이면 날짜 predicate가 없어 enumerateObjects가 모든 asset에 PHAssetResource.assetResources(for:)를 호출. 액터 안에서 실행되므로 큰 라이브러리에서 저장이 크게 지연됨.
- 신뢰도: 낮음

### performChanges 블록의 return이 나머지 항목 처리를 건너뜀
- 파일: ShotGuide/CameraPhotoLibraryImporter.swift
- 줄: 364-367
- 사유: placeholderForCreatedAsset이 nil이면 return이 for 루프가 아니라 클로저 전체에서 빠져나가 나머지 항목의 creation request가 만들어지지 않음.
- 신뢰도: 낮음

### 백그라운드 작업 핸들러 등록이 런치 완료 이후에 일어날 수 있음
- 파일: ShotGuide/BackgroundCompositionCoordinator.swift
- 줄: 60-86 (start(jobID:enabled:) 89, 실패 시 112-120)
- 사유: start 경로에서 registerHandler가 BGTaskScheduler.register를 런치 완료 후에 호출할 수 있음. 등록 가능 시점은 이 그룹에서 미확인. 실패하면 foreground 실행으로 빠짐.
- 신뢰도: 낮음

### stop 시 recorder가 이미 멈춰 있으면 ownsSession이 영구히 true로 남을 수 있음
- 파일: ShotGuide/MultiCameraScreenRecording.swift
- 줄: 203-211 (start 176)
- 사유: stop(to:completion:)은 recorder.isRecording == false이면 restoreIfStopped() 없이 return. delegate가 오지 않으면 ownsSession이 true로 남아 이후 start가 계속 실패.
- 신뢰도: 낮음

### 임시 복사 파일에 확장자가 없어 영상 AVPlayer 로드가 실패할 수 있음
- 파일: ShotGuide/PhotoLibraryPickerSelection.swift
- 줄: 15-17 (AVPlayer(url:) 72)
- 사유: FileRepresentation이 shotguide-picker-<UUID>로 확장자 없이 복사하고 이 URL을 AVPlayer(url:)에 넘김. 콘텐츠 스니핑에 의존해 일부 영상에서 재생이 실패할 수 있음.
- 신뢰도: 낮음

### 만료된 Action 요청 id가 남아 새 요청을 막음
- 파일: ShotGuide/ShotGuideActionCaptureIntent.swift
- 줄: 37-46
- 사유: enqueue()는 id == nil만 확인하고 deadline은 보지 않음. 카메라 뷰가 마운트되지 않아 finish가 호출되지 않으면 id가 남아 두 번째 누름이 무시됨. 뷰가 나중에 마운트되면 .task가 만료된 요청을 정리해 자가 복구되지만 그 사이 누른 요청은 사라짐.
- 신뢰도: 낮음

### 녹화 시작 전 초기 지도 준비에 타임아웃이 없음
- 파일: ShotGuide/RecordingCompositionSession.swift
- 줄: 45-55
- 사유: prepareTelemetry는 publishMap을 타임아웃 없이 await. 지도 스냅샷이 끝나지 않으면 preparingInitialMap이 true로 남아 이후 updateTelemetry가 mapTask를 시작하지 못하고 캡처 admission도 이 await에서 멈출 수 있음.
- 신뢰도: 낮음

---

<!-- group 3 -->

### 진단 로그 내보내기(makePackage)가 lock을 잡은 채 대용량 I/O와 sanitize를 수행해 캡처 경로의 shouldSample이 막힘
- 파일: ShotGuide/CameraDiagnostics.swift
- 줄: 791-812 (shouldSample 524-532)
- 사유: makePackage가 lock을 잡은 채 로그 전체(최대 32MB)를 읽고 디코딩·sanitize·패키지 쓰기를 함. 같은 lock을 쓰는 shouldSample은 HorizonLockFrameProcessor.swift:427, CameraPreview.swift:496, CameraNativePreview.swift:358/365의 프레임·캡처 경로에서 호출되어 내보내기 중 수 초간 프레임 처리가 멈출 수 있음.
- 신뢰도: 높음

### iCloud 업로드 실패 시 staging 복사본이 정리되지 않고 남음
- 파일: ShotGuide/CameraDiagnostics.swift
- 줄: 967-991
- 사유: stagingURL로 copyItem 후 setUbiquitous가 throw하면 catch가 기록 후 rethrow만 하고 staging 파일을 지우지 않음. 정리 코드를 찾지 못해 실패마다 진단 패키지 복사본이 누적됨.
- 신뢰도: 높음

### 비디오 전달 지연 진단의 recording 필드가 항상 "0"
- 파일: ShotGuide/CameraVideoDataMultiplexer.swift
- 줄: 183-203
- 사유: let recording = false로 하드코딩되어 녹화 중에도 "recording" 필드가 항상 "0". 녹화 시점과 미리보기 시점 지연을 구분할 수 없음.
- 신뢰도: 높음

### Metal encoder가 nil이면 렌더가 성공(true)으로 반환되고 목적지 버퍼가 미정의 상태로 전달됨
- 파일: ShotGuide/HorizonLockMetalRenderer.swift
- 줄: 212-218 (반환 188-189)
- 사유: makeRenderCommandEncoder가 nil이면 encode가 아무 작업 없이 return하고, loadAction .dontCare라 목적지가 미정의인데 render()는 commandBuffer가 completed이면 true를 반환. 파일 상단의 "unsupported면 false 반환 후 Core Image fallback" 계약과 어긋나 잘못된 프레임이 미리보기와 writer로 갈 수 있음. 빈도 낮음.
- 신뢰도: 중간

### 크리에이터 스크립트 가져오기: UTF-8이 아닌 파일이 UTF-16으로 잘못 디코딩되어 깨진 텍스트가 조용히 들어올 수 있음
- 파일: ShotGuide/CameraCreatorPromptSettingsView.swift
- 줄: 233-245
- 사유: UTF-8 실패 후 BOM 없는 데이터를 UTF-16LE/BE로 시도해 non-nil이면 그대로 사용. CP949나 Windows-1252 파일의 바이트 쌍이 우연히 유효한 UTF-16이 되면 확인 대화 상자 이후 깨진 스크립트가 기존 본문을 교체함.
- 신뢰도: 중간

### 포커스 링 해제 타이머가 이전 탭의 타이머로 새 링을 조기에 지움
- 파일: ShotGuide/ShotGuideCameraView.swift
- 줄: 1595-1600
- 사유: 탭마다 Task를 만들어 1초 뒤 focusPoint를 nil로 함. 1초 안에 두 번 탭하면 첫 타이머가 두 번째 링을 일찍 지우고, 취소되지 않은 Task가 누적됨. 피드백만 불안정.
- 신뢰도: 높음

### dualAspectLayoutOrderMenu는 항상 EmptyView를 반환하는 죽은 코드
- 파일: ShotGuide/ShotGuideCameraView.swift
- 줄: 3187-3193 (호출 932)
- 사유: 본문이 EmptyView()뿐이고 매개변수 safeTop, cameraLayout을 쓰지 않음. 932행 호출은 효과 없음.
- 신뢰도: 높음

### cameraStatusView의 onOpenSettings 분기는 호출부에서 전달되지 않아 도달할 수 없음
- 파일: ShotGuide/ShotGuideCameraView.swift
- 줄: 3579-3602 (호출 3560, 3569)
- 사유: 기본값 nil이고 호출 두 곳 모두 전달하지 않아 "Open Settings" 버튼 분기(3598-3602)는 도달 불가. 권한 거부 시 cameraAccessOverlay는 EmptyView라 설정 경로도 없음.
- 신뢰도: 높음

### 접근성 readback용 Text가 DEBUG 조건 없이 항상 렌더링되어 VoiceOver에 노출됨
- 파일: ShotGuide/ShotGuideCameraView.swift
- 줄: 1156-1167
- 사유: CameraOverlayGridSlot마다 "overlay photo state" Text를 조건 없이 렌더링. 화면에는 안 보여도 접근성 트리에 남아 VoiceOver가 빈 항목을 읽을 수 있음. 같은 파일의 다른 readback은 launch argument로 가드되어 일관성도 없음.
- 신뢰도: 중간

### 화면이 inactive가 될 때마다 우선 처리 작업을 모두 취소함
- 파일: ShotGuide/ShotGuideCameraView.swift
- 줄: 283-285 (CameraCaptureController.swift 5302-5304)
- 사유: .inactive에서 cancelPriorityProcessing()을 호출해 priorityProcessingTasks를 모두 cancel. 제어 센터나 알림 센터를 잠깐 여는 것만으로 저장·후처리가 중단됨. 재개 여부는 이 범위에서 미확인.
- 신뢰도: 낮음

### render(imageData:)는 intensity의 유한성 검사가 없어 NaN이 그대로 전달됨
- 파일: ShotGuide/PortraitLightingRenderer.swift
- 줄: 78 (renderPortraitPhoto 24행은 isFinite 확인)
- 사유: min(max(intensity, 0), 1)에서 Swift max는 NaN을 통과시켜 amount가 NaN이 됨. 호출값이 슬라이더 값이라 발생 가능성 낮음.
- 신뢰도: 낮음

### 성능 프로브가 반복 촬영 시 이전 테이크의 processingJobID를 읽을 수 있음
- 파일: ShotGuide/CameraCaptureController+PerformanceProbe.swift
- 줄: 1026-1030
- 사유: 대기 조건이 recentResult의 processingJobID로 완료를 판정. 새 결과 전까지 이전 반복 값이 남으면 두 번째 이후 반복에서 조건이 즉시 참이 될 수 있음. recentResult가 정지 시점에 동기 갱신되는지는 미확인. 프로브 전용.
- 신뢰도: 낮음

### 진단 로그 회전 시 32MB 로그 전체를 메모리로 읽음
- 파일: ShotGuide/CameraDiagnostics.swift
- 줄: 815-824 (818행)
- 사유: 로그 전체를 Data로 읽은 뒤 마지막 16MB만 다시 씀. 임계치 도달 시에만 발생하지만 녹화 중 메모리 여유가 적으면 피크가 커짐.
- 신뢰도: 낮음

### CameraDiagnostics 초기화에서 1MB 동기 쓰기와 fsync를 수행함
- 파일: ShotGuide/CameraDiagnostics.swift
- 줄: 264-289 (fsync 281, 초기화 호출 411-418)
- 사유: shared는 첫 접근 시 초기화되고 UI 경로에서 접근이 많음. 초기화 중 measureStorageWrite가 디스크 동기화를 기다려 실행 초기 지연이 커질 수 있음.
- 신뢰도: 낮음

---

<!-- group 4 -->

### 공유 센서 모드에서 가로 패널에 프레임이 전달되지 않음
- 파일: ShotGuide/CameraPreview.swift
- 줄: 1261-1306 (주석 DualAspectPreviewModels.swift 116-118)
- 사유: DualAspectPreviewView.configure는 secondarySensorDriver가 있을 때만 가로 패널 live frame handler를 등록. 공유 센서 모드에서는 secondary driver가 nil(dualAspectIndependentGraphActive false)이라 display(in: .horizontal)이 호출되지 않음. showsContent = true(1306)라 가로 패널은 검은 배경만 보임. 주석은 단일 렌즈에서도 두 패널이 프레임을 받는다고 설명해 의도와 어긋남.
- 신뢰도: 높음

### MultiCam 미리보기 연결 실패 후 같은 세대에서 재시도 불가
- 파일: ShotGuide/CameraPreview.swift
- 줄: 2567-2602
- 사유: attachPreviewConnections가 throw하면 catch에서 조용히 return. 이때 previewConnectionGeneration이 이미 현재 값으로 설정돼 같은 graphGeneration으로 configure가 다시 와도 재연결 조건(2567-2569)이 성립하지 않음. 일시 실패 후 세대가 바뀔 때까지 미리보기가 연결되지 않고 cannotAdd 진단도 남지 않음.
- 신뢰도: 중간

### LUT 미리보기 processingCadence에 대한 락 불일치(데이터 레이스)
- 파일: ShotGuide/CameraLUTPreview.swift
- 줄: 620-621, 1024-1032 (draw 799)
- 사유: processingCadence는 receive()(캡처 큐)에서 renderLock으로 쓰이지만(620-621), resolvedCadence(at:)는 cadenceLock만 잡고 읽음(1027). draw(in:)(메인 스레드)도 resolvedCadence를 호출하므로 서로 다른 락으로 보호되어 동시 접근이 가능. 값 타입이라 찢어진 읽기 위험.
- 신뢰도: 중간

### LUT 미리보기 configure에서 renderLock을 쥔 채 LUT 큐브를 준비
- 파일: ShotGuide/CameraLUTPreview.swift
- 줄: 356-454 (399-401, 411-418)
- 사유: configure(메인 스레드)는 356행에서 renderLock을 잡고 454행까지 풀지 않으며, 그 사이 prepareCubeData를 두 번 호출. 같은 락을 캡처 큐 receive()가 매 프레임 요구하므로 큐브 준비 시간만큼 프레임 수신이 막힘. 준비를 락 밖으로 빼는 것이 안전.
- 신뢰도: 낮음

### LUT 렌더러 실패 fallback 래치가 프레임 회복 후에도 유지됨
- 파일: ShotGuide/CameraLUTPreview.swift
- 줄: 1292, 1307-1325, 1334-1342
- 사유: checkRendererLiveness는 입력이 1초 이상 끊기면 실패를 누적해 3회 이상이면 rendererFailureReported = true와 onRendererFailure를 한 번 호출. 플래그는 항목 변경이나 앱 활성 변경에서만 해제. 일시 정지 후 회복돼도 fallback 요청이 취소되지 않고 이후 실패도 보고되지 않음.
- 신뢰도: 낮음

### 검증 실패 시 최종 출력 MOV가 삭제되지 않음
- 파일: ShotGuide/AudioCompanionMovieProcessor.swift
- 줄: 328-331, 414-417 (didComplete 설정 792)
- 사유: render()의 defer 정리는 didComplete가 false일 때만 출력 파일을 지움. render()는 792행에서 didComplete = true로 설정한 뒤 반환하고, 이후 AudioCompanionMovieReadbackValidator.validate가 실패해도 검증 실패 MOV가 outputURL에 남음. 호출측 CameraCaptureController.swift 9972 부근은 기록만 하고 파일을 지우지 않음. 재사용 경로가 파일을 다시 쓰는지는 미확인.
- 신뢰도: 중간

### overflowRouteIDs가 항상 빈 배열이라 route_cap 분기가 죽은 코드
- 파일: ShotGuide/AudioCompanionMovieProcessor.swift
- 줄: 482, 522-525 (selectClearSceneSources 471)
- 사유: selectClearSceneSources는 (unique, selected)를 둘 다 uniqueSources로 반환하므로 uniqueSources.dropFirst(selectedSources.count)는 항상 빈 시퀀스. "route_cap_3_dropped" 기록(523-525)은 실행되지 않음. 제한 로직 제거 후 남은 잔여 코드.
- 신뢰도: 높음

### 호출처가 없는 Array insert(_:after:) 확장
- 파일: ShotGuide/MultiPhotoStagingModels.swift
- 줄: 254-262
- 사유: private extension의 insert(_:after:)는 ShotGuide 전체에서 호출되지 않음(grep 확인). 죽은 코드.
- 신뢰도: 높음

### 항상 false인 disabled 프로퍼티
- 파일: ShotGuide/CameraExposureStatusControl.swift
- 줄: 37, 51
- 사유: private var disabled: Bool { false }를 .disabled(disabled)에 넘겨 비활성화 분기가 동작하지 않음. 비활성화 조건이 빠졌거나 죽은 코드.
- 신뢰도: 높음

### 저장된 가이드 로드 오류를 빈 목록으로 숨기고 body에서 매번 디스크를 읽음
- 파일: ShotGuide/Editor/GuideEditorControls.swift
- 줄: 65
- 사유: GuidePickerView.body 안에서 (try? store.load()) ?? []를 호출. 손상·읽기 실패 시 "No Saved Guides"로 표시되어 사용자가 저장본이 없다고 오해. body가 다시 그려질 때마다 디스크 읽기·디코딩 반복.
- 신뢰도: 중간

### GuideColor 변환이 RGB가 아닌 색에서 검정으로 떨어질 수 있음
- 파일: ShotGuide/Editor/GuideEditorControls.swift
- 줄: 88-95
- 사유: UIColor.getRed는 RGB 색 공간이 아닌 색에 false를 반환하고 출력 변수는 0으로 남음. 다른 색 공간 색을 고르면 가이드 색이 조용히 검정(알파 1)으로 저장됨. 반환값을 확인하지 않음.
- 신뢰도: 낮음

### 대상 작업이 없을 때 start가 성공처럼 반환
- 파일: ShotGuide/CaptureProcessingQueue.swift
- 줄: 130
- 사유: start(_:)는 inventory()에서 대상을 찾지 못하면 에러 없이 return. 호출측은 실행된 것으로 보이지만 아무 일도 없음.
- 신뢰도: 낮음

### 기록 중 opt-out 또는 deleteAll과의 경쟁
- 파일: ShotGuide/CameraQualityLab.swift
- 줄: 68-79, 84-127, 139-149
- 사유: record(...)는 락을 푼 뒤 디스크에 쓰므로 쓰기 도중 setOptIn(false)가 와도 시작된 기록은 저장됨(opt-out 후 데이터 생성). deleteAll()과 겹치면 방금 쓴 레코드가 남거나 recordCount가 어긋남. record의 defer는 deleting 상태를 enabled로 덮어쓸 수 있음.
- 신뢰도: 낮음

### 최근 사진 썸네일의 오래된 요청 결과가 최신 결과를 덮어쓸 수 있음
- 파일: ShotGuide/MultiPhotoStagingModels.swift
- 줄: 290-296, 346-368
- 사유: refresh()는 이전 refreshTask만 취소하고 이미 시작된 PHImageManager 요청은 취소하지 않음. 콜백은 요청 asset을 검사하지 않고 publish에서 썸네일을 덮어씀. 최신이 먼저 도착한 뒤 오래된 요청이 늦게 끝나면 이전 사진 썸네일이 표시되고 다음 Photos 변경 전까지 복구되지 않음.
- 신뢰도: 낮음

### 기본 Ride HUD 값이 강제 적용 전의 위치 설정값에서 유도됨
- 파일: ShotGuide/CameraCaptureController+SettingsPersistence.swift
- 줄: 195-202, 239
- 사유: 195-197행에서 locationTaggingEnabled를 저장값에서 읽고(없으면 false), 저장된 Ride HUD 값이 없으면 그 값을 rideHUDEnabled 기본값으로 씀(201행). 239행에서 위치 태그는 항상 true로 강제되므로 새 설치 사용자는 위치가 켜져 있어도 Ride HUD가 꺼진 상태로 시작. 의도된 기본값일 수 있어 확정 못함.
- 신뢰도: 낮음

---

<!-- group 5 -->

### 웜 재사용 실패 시 requested/applied 구성 롤백 누락
- 파일: ShotGuide/MultiCamCaptureService.swift
- 줄: 553-577 (defer 515-520)
- 사유: 웜 재사용 경로에서 requestedVideoConfiguration(554)과 appliedVideoConfiguration(564)을 먼저 갱신한 뒤 stabilizedReport.isSupported 가드(575)가 throw하면 defer는 requestedStabilization만 되돌림. 실패했지만 그래프는 이전 구성으로 돌고, 거부된 구성이 applied/requested로 남아 이후 복구가 거부된 구성을 다시 적용할 수 있음.
- 신뢰도: 중간

### 자원 압박 복구 Task의 중복 실행 및 await 이후 상태 재검사 누락
- 파일: ShotGuide/MultiCamCaptureService.swift
- 줄: 872-936 (appliedVideoConfiguration 904)
- 사유: handleResourcePressure는 호출마다 2초 뒤 실행되는 무추적 Task를 만들고 in-flight 가드가 없음. restore 함수들은 진입 시점에만 isRecording/pendingGraphTeardownCount/configured를 검사해, applyVideoConfiguration의 여러 await 중 stop/reset이나 startRecording이 끼어들 수 있음. 복구 완료 시 reset이 비운 appliedVideoConfiguration을 다시 채워 상태가 어긋남.
- 신뢰도: 중간

### 액터 안에서 AVCaptureSession 블로킹 호출 수행
- 파일: ShotGuide/MultiCamCaptureService.swift
- 줄: 609-613 (동일 패턴 596, 676, 762, 998)
- 사유: session.stopRunning()과 frontQueue.sync/backQueue.sync가 액터 메서드 안에서 블로킹 호출됨. 협력형 스레드 풀 스레드를 점유할 수 있음. 실제 지연은 실측 확인 필요.
- 신뢰도: 낮음

### 공유 센서 경로가 출력 픽셀 포맷을 설정하지 않음
- 파일: ShotGuide/MultiCamCaptureService.swift
- 줄: 3296-3343 (독립 경로 3108-3126 비교)
- 사유: 공유 센서 경로는 hdrApplied를 applied.hdrEnabled로 보고하면서 출력 pixel format(videoSettings)은 설정하지 않음. 이전 videoSettings가 남으면 HDR 보고와 실제 포맷이 어긋날 수 있음. graph.applySharedFormat 내부 처리는 미확인.
- 신뢰도: 낮음

### 조리개 복원 경로의 주석-동작 불일치와 고정 조리개에서 노출 미복귀
- 파일: ShotGuide/MultiCamCaptureService.swift
- 줄: 1203-1228 (supportsExposureModeCustom 1232-1236)
- 사유: 주석(1206-1208)은 고정 조리개면 연속 자동 노출로 되돌린다고 하나, 1227 guard에서 아무 처리 없이 return. 이전 포맷에서 custom 노출 상태로 고정 조리개 포맷으로 바뀌면 수동 노출이 풀리지 않을 수 있음.
- 신뢰도: 낮음

### 크로스헤어 롤 주석이 실제 사용 값과 다름
- 파일: ShotGuide/CameraLevelMonitor.swift
- 줄: 172-177, 199-200
- 사유: 주석은 크로스헤어·수평 판정·사진 수평 보정이 같은 값을 쓴다고 하나, angle은 atan2(gx,-gy)(177), 사진 수평은 atan2(-gx,-gy)(199)로 부호가 반대. 수평 판정은 절댓값 기반이라 결과는 같지만 주석을 믿고 통일하면 사진 수평 보정이 깨질 수 있음.
- 신뢰도: 중간

### 도달 불가능한 mode == .video 분기
- 파일: ShotGuide/CameraFormatSettingsPanel.swift
- 줄: 125-138
- 사유: 같은 클로저 125-128에서 mode == .video면 이미 return하므로 130-138의 if mode == .video 분기는 도달 불가 죽은 코드.
- 신뢰도: 높음

### 프로덕션에서 호출되지 않는 meetsMinimumVideoResolution
- 파일: ShotGuide/CaptureResolutionModels.swift
- 줄: 196-199
- 사유: 테스트(CameraFeatureModelsTests)에서만 참조. 같은 조건의 atLeastHD720(210-213)이 있어 중복 죽은 코드.
- 신뢰도: 높음

### AV1 요청이 조용히 HEVC로 대체됨
- 파일: ShotGuide/CaptureResolutionModels.swift
- 줄: 116
- 사유: av1Experimental.avCodec이 .hevc를 반환하고 writer도 HEVC로 쓰지만 applied 구성과 진단에는 av1Experimental이 남음. UI에 노출되지 않는 경로라 영향 낮음.
- 신뢰도: 낮음

### 신뢰도 미확인 시 readback(q0/1프레임)과 실제 처리 계획(다중 프레임)이 어긋남
- 파일: ShotGuide/CameraProcessing.swift
- 줄: 114-135, 138-153 (렌더러 CameraFrameProcessor 1165)
- 사유: missingConfidence일 때 qualityPlan은 다중 프레임 originalPlan이고 frameWindow도 원래 묶음(121-131). 그런데 correctedDecision은 appliedLevel .q0, selectedFrameCount 1로 기록(143-152), 렌더러에는 다중 프레임 계획이 전달됨. 렌더러가 0 신뢰도에서 단계를 건너뛰는지 미확인.
- 신뢰도: 중간

### 품질 승격 게이트가 측정값 없이도 통과
- 파일: ShotGuide/CameraProcessing.swift
- 줄: 910-931
- 사유: checkHigher/checkLower는 값이 nil이거나 baseline 0 이하이면 조용히 return, blindPreference도 nil이면 미검사. 빈 CameraQualityMetrics끼리 비교하면 passed: true가 나와 측정이 전혀 없어도 채택 게이트 통과.
- 신뢰도: 중간

### ghostingRejected가 고스팅과 무관한 실패에도 true
- 파일: ShotGuide/CameraProcessing.swift
- 줄: 818-824
- 사유: ghostingRejected: aligned.count < 2는 등록 실패, 이동량·잔차 초과 등 모든 거부에서 true. isReliable과 결합되어 다른 원인이 "고스팅 거부"로 기록될 수 있음.
- 신뢰도: 낮음

### 알 수 없는 열 상태에서 폴백 판단이 열 매핑과 무관
- 파일: ShotGuide/CameraProcessing.swift
- 줄: 463-486
- 사유: thermalNameOverride가 있으면 패키지 결정은 .serious로 계산되지만 requiresNativeFallback은 memoryPressure로 대체(483-485). .serious 취급과 폴백 판단이 불일치, 의도 불명확.
- 신뢰도: 낮음

### 렌즈 지원 리포트 갱신이 세대 검사 없이 덮어씀
- 파일: ShotGuide/CameraCaptureController+DualAspect.swift
- 줄: 370-381 (비교: setDualSensor 517-533의 dualSensorSelectionGeneration)
- 사유: refreshDualAspectLensSupport는 호출마다 Task를 만들고 완료 순서를 확인 없이 대입. 렌즈를 빠르게 바꾸면 느린 이전 요청이 나중에 끝나 최신 구성과 다른 지원 리포트를 보일 수 있음. setDualSensor는 세대 값으로 막고 있어 불일치.
- 신뢰도: 중간

### 주석과 조건 불일치: HDR 토글이 EIS 주석 아래에 있음
- 파일: ShotGuide/VideoCombinationFormatPolicy.swift
- 줄: 47-53
- 사유: 주석(STBAUT1011)은 EIS 토글이 해상도·fps를 리셋하면 안 된다고 하나, 같은 주석 아래 previous.hdrEnabled != updated.hdrEnabled가 HDR 토글에 최대 해상도/fps 재선택을 일으킴. 의도 여부는 주석만으로 판단 불가.
- 신뢰도: 낮음

### 지원 미디어가 없는 세션이 영구히 확인되지 않음
- 파일: ShotGuide/LockedCaptureImporter.swift
- 줄: 33-34, 62
- 사유: copySessionMedia는 지원 파일이 없으면 false(62) → invalidateSessionContent 미호출(33-34). 세션이 확인되지 않은 채 매 실행마다 .initial로 재진입. 같은 이름 파일 내용이 다르면 throw되어 역시 미확인.
- 신뢰도: 낮음

### 실패 시 DualAspectVideoProcessor 임시 디렉터리 정리 누락
- 파일: ShotGuide/DualAspectVideoProcessor.swift
- 줄: 78-128
- 사유: 원본을 master.mov로 복사(80)한 뒤 두 내보내기 중 하나라도 throw하면 디렉터리와 복사본을 지우지 않음. 실패마다 원본 크기만큼 저장 공간이 남을 수 있음. 호출 측 정리 여부 미확인.
- 신뢰도: 낮음

### 트랙 frame rate가 0이면 1fps로 내보내짐
- 파일: ShotGuide/DualAspectVideoProcessor.swift
- 줄: 296-297 (frameDuration 373)
- 사유: sourceFPS = max(1, nominalFrameRate)라 nominal frame rate가 0이면 출력이 오류 없이 1fps로 생성됨.
- 신뢰도: 낮음

---

<!-- group 6 -->

### 미사용 CameraAdvancedSettingsView가 제거된 Quality/Color Style 설정을 그대로 보유
- 파일: ShotGuide/CameraAdvancedSettingsViews.swift
- 줄: 95-166 (보조: 168-184 settingBinding/processingBinding)
- 사유: 생성처가 없는 죽은 코드. CameraControlsView.swift 1205-1208행 주석은 Quality/Color Style이 제거되었고 Color Style은 탭 시 크래시한다고 명시. 다시 연결하면 제거된 기능이 되살아남.
- 신뢰도: 높음

### CameraControlsView의 OLD_UNUSED 빈 뷰 잔존
- 파일: ShotGuide/CameraControlsView.swift
- 줄: 723-726
- 사유: topFormatTrailingControl_OLD_UNUSED는 EmptyView만 반환하고 호출처 없음.
- 신뢰도: 높음

### 호출되지 않는 private 멤버 다수
- 파일: ShotGuide/CameraControlsView.swift
- 줄: 1353, 2305, 2593, 2602, 2641, 2785, 2814, 2821, 2953, 2978
- 사유: 정의 1회뿐이라 호출되지 않음. processingQualityTitle/processingStyleTitle은 제거된 설정의 잔재.
- 신뢰도: 높음

### onAdvancedSettings 파라미터가 저장만 되고 호출되지 않음
- 파일: ShotGuide/CameraControlsView.swift
- 줄: 260, 349, 406
- 사유: Advanced Settings 버튼이 제거되었는데(1205행 주석) 콜백 파라미터만 남음.
- 신뢰도: 높음

### 파일 끝의 고아 문서 주석(화면 밝기 기능 설명)
- 파일: ShotGuide/CameraControlsView.swift
- 줄: 3141-3148
- 사유: 구현 없이 밝기 캡처/복원 동작을 설명해 실제 코드와 모순되는 stale 주석.
- 신뢰도: 낮음

### 퀵테이크 해제 시 촬영 비활성 상태를 확인하지 않음
- 파일: ShotGuide/CameraControlsView.swift
- 줄: 2037-2054
- 사유: 롱프레스 onChanged는 isCaptureDisabled를 확인하지만 onEnded는 quickTakeGestureStarted만 보고 onCapture()를 호출. 홀드 중 busy가 되면 비활성 상태에서 촬영될 수 있음.
- 신뢰도: 낮음

### DispatchQueue 클로저 안의 Task.isCancelled는 항상 false
- 파일: ShotGuide/RideHUDMapSnapshotProvider.swift
- 줄: 724-733
- 사유: DispatchQueue.main.async 블록에는 Task 컨텍스트가 없어 guard !Task.isCancelled가 취소를 반영하지 못함. 아래 cancellation.isCancelled 검사가 실제 처리하므로 동작 문제는 없고 잘못된 검사만 남음.
- 신뢰도: 낮음

### 녹화 프레임 수신 카운터가 origin 대기 중에도 증가
- 파일: ShotGuide/HorizonLockRecorder.swift
- 줄: 128-136
- 사유: receivedVideoFrames 증가 후 sourceTimelineOriginProvider가 nil이면 조용히 return. 이 프레임은 written도 dropped도 아니어서 received = written + dropped 회계가 안 맞음.
- 신뢰도: 낮음

### 롱런 검증이 블랙 프레임과 무관하게 validation_passed를 true로 기록
- 파일: ShotGuide/CameraLongRunAssetValidation.swift
- 줄: 165-168 (비디오, 흑백 프레임은 계산하나 통과 판정에 미포함), 248-250 (사진, "true" 하드코딩)
- 사유: 검은 화면이 저장돼도 acceptance 통과로 기록될 수 있음. 의도된 설계인지 확인 필요.
- 신뢰도: 낮음

### 연속 이동 시 큐 순서 저장이 오래된 스냅샷으로 덮어씀
- 파일: ShotGuide/CameraResourceStatusPanel.swift
- 줄: 213-221 (moveButton), 244-250 (saveOrder)
- 사유: moveButton은 현재 @State queueItems로 ids를 만들고 saveOrder의 Task는 reorder 후에야 refreshQueue. 1초 갱신 전 위/아래 버튼을 빠르게 두 번 누르면 두 번째 요청이 첫 이동 전 순서 기준이라 첫 이동이 되돌아갈 수 있음.
- 신뢰도: 중간

### "Originals Awaiting Save" 집계에 로컬 전용 항목이 포함됨
- 파일: ShotGuide/CameraResourceStatusPanel.swift
- 줄: 29, 44-47
- 사유: !originalsSaved && !completed만 보므로 "원본 로컬 보관" 표시 항목도 "Photos 저장 대기" 수치에 포함됨.
- 신뢰도: 낮음

### multiPhoto 작업에서 LUT 설정이 없으면 processedOnly 결과를 기대하지 않음
- 파일: ShotGuide/DeferredPhotoJobStore.swift
- 줄: 251-256
- 사유: lutConfiguration이 nil이면 storagePolicy와 무관하게 []를 반환. processedOnly인데 LUT가 없는 작업이 완료 검증을 통과할 수 있음. 의도 확인 필요.
- 신뢰도: 낮음

### ShotGuideCameraCaptureIntent.perform()가 아무 동작도 하지 않음
- 파일: ShotGuide/ShotGuideCameraIntent.swift
- 줄: 11-20
- 사유: 설명은 촬영 화면을 바로 연다고 하나 perform()은 .result()만 반환하고 mode/position을 쓰지 않음. 다른 곳에서 라우팅하지 않으면 화면이 열리지 않음.
- 신뢰도: 낮음

### 프롬프트 프레임 문자열 파싱이 잘못된 토큰을 건너뛰어 개수를 맞춤
- 파일: ShotGuide/CreatorPromptFrameEditor.swift
- 줄: 12-17
- 사유: compactMap { Double($0) }가 숫자가 아닌 토큰을 조용히 버려 "0.1,0.2,x,0.3,0.4"가 엉뚱한 사각형으로 복원될 수 있음.
- 신뢰도: 낮음

### Color(storedHex:)가 알파를 버리고, storedHex는 RGB가 아닌 색을 흰색으로 바꿈
- 파일: ShotGuide/CameraCreatorPromptViews.swift
- 줄: 251-278
- 사유: 8자리 입력을 허용하면서 알파를 해석하지 않음. storedHex는 getRed 실패 시 "#FFFFFF"를 반환해 색이 조용히 흰색으로 저장됨.
- 신뢰도: 낮음

요약: 15건 (높음 4 / 중간 1 / 낮음 10). 점검 결과 문제가 없던 파일: RideHUDLayoutModel, PhotoDepthMapNormalizer, PortraitModeControls, DualCaptureConfigurationMapping, PhotoQRCodeView, CameraCinematicMetadataMonitor, AudioChannelRemap.

---

<!-- group 7 -->

### SafeAudioWriterSettings 최종 폴백이 검증 없이 반환됨
- 파일: ShotGuide/SafeAudioWriterSettings.swift
- 줄: 41-42
- 사유: 주석은 canApply로 검증하지 않은 설정이 ObjC 예외로 앱을 중단시킨다고 설명. 그런데 모든 후보가 거부되면 aac(rate: 44_100, channels: 1)를 검증 없이 반환해 같은 크래시가 재발할 수 있음.
- 신뢰도: 중간

### 녹음 GPS HUD 투명도 메뉴가 항상 100%를 선택 상태로 표시
- 파일: ShotGuide/CameraDualPreviewLayoutBar.swift
- 줄: 230-243
- 사유: 체크 표시가 abs(opacity - 1) < 0.01로 하드코딩. 현재 투명도를 받는 프로퍼티가 없어 45%/65%를 골라도 체크가 갱신되지 않음.
- 신뢰도: 높음

### 사용되지 않는 symbol(for:) 오버로드 (MultiCamPreviewLayoutMode)
- 파일: ShotGuide/CameraDualPreviewLayoutBar.swift
- 줄: 167-173
- 사유: 정의만 있고 호출처 없음.
- 신뢰도: 높음

### 사용되지 않는 label(for:) (MultiCamPreviewLayoutMode)
- 파일: ShotGuide/CameraDualPreviewLayoutBar.swift
- 줄: 257-263
- 사유: 전체에서 호출되지 않음.
- 신뢰도: 높음

### 캡처 큐 autoRetryFailedJobs()의 호출처 없음
- 파일: ShotGuide/DeferredCaptureProcessing.swift
- 줄: 2861-2878
- 사유: 프로덕션·테스트 어디에서도 호출되지 않음. 실제 자동 재시도는 runPending(mode: .automaticRetry)로 처리되어 재시도 로직이 두 벌이 됨.
- 신뢰도: 높음

### 캡처 큐 processPending()의 호출처 없음
- 파일: ShotGuide/DeferredCaptureProcessing.swift
- 줄: 503-559
- 사유: 호출처 없음. 테스트가 실행하는 경로와 프로덕션 경로가 달라질 수 있음.
- 신뢰도: 높음

### 읽기 실패한 저널이 있으면 백그라운드 작업이 무기한 재예약됨
- 파일: ShotGuide/DeferredCaptureProcessing.swift
- 줄: 561-570
- 사유: loadJob이 실패한 저널에 대해 hasPendingJobs()가 true. 손상 저널이 삭제·격리되지 않아 scheduleBackgroundTask()가 매번 BG 처리를 재제출하고 processPending은 success: false로 끝남.
- 신뢰도: 중간

### 취소가 "지도 캐시 손상"으로 변환되어 .failed 상태가 저장됨
- 파일: ShotGuide/DeferredCaptureProcessing.swift
- 줄: 987-1010 (runIdleStage 780-785)
- 사유: loadMapSnapshots의 catch가 CancellationError를 포함한 모든 non-ProcessingError를 mapCacheCorrupted로 감싸 mapCacheState = .failed로 저장. 백그라운드 전환으로 취소된 정상 작업이 실패로 기록될 수 있음.
- 신뢰도: 중간

### 수동 실행/재시도에서 scheduledCompositionJobs가 해제되지 않으면 작업이 고정됨
- 파일: ShotGuide/DeferredCaptureProcessing.swift
- 줄: 2822-2824 (동일 패턴 2904-2906)
- 사유: insert 후 startAndWait/start가 processComposition을 실행하지 않고 끝나면 ID가 해제되지 않음. queueItem(for:)가 active로 보아 canStart/canDelete/canRetry가 모두 false가 되어 재실행 전까지 재시도·삭제 불가.
- 신뢰도: 낮음

### 활성 작업의 원본 저장이 일부 ID만으로 완료 처리될 수 있음
- 파일: ShotGuide/DeferredCaptureProcessing.swift
- 줄: 394-396
- 사유: saveOriginalJob이 compactMap으로 얻은 일부 ID만 반환하고 오류를 던지지 않아, 일부 원본이 Photos에 없는데도 호출자가 완료 처리할 수 있음.
- 신뢰도: 낮음

### 드래그 제스처가 렌더 시점의 initial 값을 누적 이동량에 더해 위치가 이탈함
- 파일: ShotGuide/Editor/GuideEditorView.swift
- 줄: 123-146
- 사유: moveGesture/resizeGesture가 body 렌더 시점의 initial에 translation을 더함. 드래그 중 replace로 body가 다시 그려지면 initial이 이미 이동된 값이 되어 이동량이 중복 적용됨. 드래그 시작 시점 값을 고정해야 함.
- 신뢰도: 중간

### cancelPendingBinding의 nil 해제 명령이 새 바인딩보다 늦게 실행될 수 있음
- 파일: ShotGuide/CameraNativePreview.swift
- 줄: 274-276
- 사유: Task { _ = await onBindingRequest(reference) }는 순서 보장이 없음. 지연된 nil 해제가 새 바인딩 뒤에 실행되면 방금 붙인 세션이 분리되어 미리보기가 검게 될 수 있음. 액터의 요청 토큰 최신성 검사 여부 확인 필요.
- 신뢰도: 낮음

### 실패한 녹음 시작 시 빈 Take 디렉터리가 남음
- 파일: ShotGuide/DualAspectLensCaptureService.swift
- 줄: 173-205
- 사유: makeTakeDirectory() 후 runtime.startRecording이 실패하면 정리 없이 throw. 실패마다 빈 Take-<UUID> 디렉터리가 쌓임.
- 신뢰도: 낮음

---

<!-- group 8 -->
# 주의: 항목 중 ShotGuideCameraKit/ 경로는 그룹 범위(ShotGuide/) 밖이므로 별도 확인 필요.

### 다건 enqueue 실패 시 빈 job 디렉터리 고아화
- 파일: ShotGuide/DeferredPhotoProcessing.swift
- 줄: 264-317
- 사유: enqueueSinglePhoto는 실패 시 디렉터리를 제거하지만, enqueue(multi-photo)는 268행에서 디렉터리를 만든 뒤 275/279/315행에서 throw하면 manifest 없는 디렉터리가 남음. hasPendingJobs/processPending이 loadJob 실패를 pending으로 간주해 영구 pending이 됨.
- 신뢰도: 높음

### 비치명 내장 마이크 복구 실패가 이후 take의 모든 쓰기를 차단
- 파일: ShotGuide/AirPodsTrackRecorder.swift
- 줄: 610-617 (write 489, handleRouteChange 594)
- 사유: setPreferredInput 실패 시 take.failure를 설정하고, write()는 failure가 있으면 즉시 return하며 handleRouteChange도 무시. 엔진은 돌지만 남은 오디오가 버려지고 복구도 멈춤.
- 신뢰도: 높음

### dualRoute 실패 후 bluetoothOnly fallback에서 stale airPodsChannelIndex 잔존
- 파일: ShotGuide/AirPodsTrackRecorder.swift
- 줄: 268-294 (HorizonLockRecorder 702)
- 사유: 268행에서 설정한 채널 인덱스가 configureEngine 실패 후 지워지지 않음. fallback 동안 HorizonLockRecorder가 이전 dualRoute 채널로 오디오를 복제해 잘못된 채널을 기록할 수 있음.
- 신뢰도: 중간

### 오디오 탭 콜백에서 journal JSON 파일을 주기적으로 기록
- 파일: ShotGuide/AirPodsTrackRecorder.swift
- 줄: 517-523 (persistJournal 677-698)
- 사유: 실시간 오디오 탭에서 writeLock을 잡은 채 약 1초마다 atomic 파일 교체를 함. 파일 I/O가 오디오 콜백을 막아 드롭아웃을 일으킬 수 있고, 메인 스레드의 mutateTake도 같은 락에서 대기.
- 신뢰도: 중간

### 스타일만 바꾼 편집에서 짧은 선분의 기하가 0.03으로 늘어남
- 파일: ShotGuide/Editor/GuideEditorTypes.swift
- 줄: 21-77 (GuideEditorView 154)
- 사유: editorTransform이 선분 폭을 max(0.03, 실제 길이)로 강제하고 replacing(style:)이 이 값으로 끝점을 다시 계산. 길이 0.03 미만 선분은 스타일만 바꿔도 길어짐.
- 신뢰도: 중간

### 수평 보정 등 네이티브 입력이 있어도 비-LUT 파생물이 원본 바이트를 사용
- 파일: ShotGuide/DeferredPhotoProcessing.swift
- 줄: 921-924
- 사유: output = job.hasPortraitEffectsConfiguration ? processingInput : original 이므로 LUT·포트레이트·조리개가 없는 processedOnly 작업이 nativeInput을 무시하고 원본을 저장할 수 있음. nativeInput 내용은 호출부 미확인.
- 신뢰도: 낮음

### processPending/processPendingPriority가 take 락 없이 job 단계를 덮어씀
- 파일: ShotGuide/DeferredPhotoProcessing.swift
- 줄: 504-512 (542-549 동일)
- 사유: 완료 job을 .outputsPersisted로 되돌려 persist할 때 acquireTakeLock을 잡지 않음. 같은 take를 processPriority가 처리 중이면 단계 되돌림이나 파생 항목 유실 가능.
- 신뢰도: 낮음

### 레거시 마이그레이션 실패가 pending 판정에서 무시됨
- 파일: ShotGuide/DeferredPhotoProcessing.swift
- 줄: 494-497 (hasPendingJobs 479, processPending 495, processPendingPriority 531)
- 사유: migrateLegacyJobsIfNeeded() 실패를 버림. 실패한 레거시 작업이 pending으로 집계되지 않아 큐가 완료된 것처럼 보임.
- 신뢰도: 낮음

### 배치 원본 저장 실패 시 개별 저장 재시도로 사진이 중복될 수 있음
- 파일: ShotGuide/DeferredPhotoProcessing.swift
- 줄: 1217-1223
- 사유: savePhotosBatch 오류를 버리고 개별 저장. 배치가 자산을 만든 뒤 식별자 확인에서 실패했다면 Photos에 중복 생성. savePhotosBatch 원자성은 미확인.
- 신뢰도: 낮음

### Live Photo still-image-time 탐색에서 AVAssetReader를 취소하지 않고 반환
- 파일: ShotGuide/DeferredPhotoProcessing.swift
- 줄: 2190-2220 (반환 2212)
- 사유: return 경로에서 reader에 cancelReading을 하지 않아 트랙마다 리더가 남음. 호출 빈도 낮음.
- 신뢰도: 낮음

### 실패 경로에서 LUT 중간 .mov가 삭제되지 않고 남음
- 파일: ShotGuide/DeferredPhotoProcessing.swift
- 줄: 1063-1119 (삭제 1117-1119)
- 사유: LUT 결과 파일은 1117-1119에서만 삭제. 그 이전 throw 경로에서는 남아 실패가 반복되면 큰 .mov가 누적.
- 신뢰도: 낮음

### 메타데이터 삽입 실패를 기록 없이 원본으로 대체
- 파일: ShotGuide/DeferredPhotoProcessing.swift
- 줄: 2137-2142
- 사유: ?? data로 진단 없이 GPS·촬영 시각·모드 필드가 빠진 결과를 저장.
- 신뢰도: 낮음

### pause 중 호스트 시각이 nil이면 이전 일시정지 구간의 종료 시각이 바뀜
- 파일: ShotGuide/AirPodsTrackRecorder.swift
- 줄: 330-338 (resume 356-361)
- 사유: pause()는 시각이 nil이면 구간을 추가하지 않는데 resume()은 마지막 구간의 끝을 갱신해 이전 완료 구간이 잘못 수정됨. 드문 경우.
- 신뢰도: 낮음

### 보정 프레임이 passthrough와 rendered에 이중 집계됨
- 파일: ShotGuide/HorizonLockFrameProcessor.swift
- 줄: 615-616 (rendered 708)
- 사유: held 보정 경로가 passthrough를 늘리고 708행에서 rendered도 늘려 fps·frames_total 진단이 부풀려짐. 보정 동작에는 영향 없음.
- 신뢰도: 낮음

### 지원되지 않는 소스 포맷에서 매 프레임 풀 생성을 재시도
- 파일: ShotGuide/HorizonLockFrameProcessor.swift
- 줄: 974-999
- 사유: 원본 포맷 풀 생성이 실패해도 poolSignature가 갱신되지 않아 매 프레임 CVPixelBufferPoolCreate를 다시 호출.
- 신뢰도: 낮음

### 렌더 경로의 공유 상태가 락 밖에서 변경됨
- 파일: ShotGuide/HorizonLockFrameProcessor.swift
- 줄: 1104-1113
- 사유: propagatedAttachments와 pixelBufferPool을 락 없이 갱신. @unchecked Sendable이므로 process()가 직렬 큐에서만 불린다는 전제가 깨지면 레이스. 호출 지점 미확인.
- 신뢰도: 낮음

### 중복 routeID에서 Dictionary(uniqueKeysWithValues:)가 트랩
- 파일: ShotGuideCameraKit/Sources/MultiCameraModes/DualCaptureModels.swift (ShotGuide/ 범위 밖)
- 줄: 339-351
- 사유: exportedPerRouteWAVs가 finalMixRouteIDs 중복을 거르지 않고 uniqueKeysWithValues에 넣음. 중복이 들어오면 런타임 트랩. 상위 필터 여부 미확인.
- 신뢰도: 낮음

### 취소된 작업이 coordinator 완료를 호출하지 않아 새로고침이 멈출 수 있음
- 파일: ShotGuide/PhotoLibraryMediaStore.swift
- 줄: 134
- 사유: 취소 시 complete 없이 반환해 coordinator가 running으로 남음. 현재 취소는 deinit에서만 일어나 영향 제한적.
- 신뢰도: 낮음

### 프레임레이트 매칭이 반올림으로 23.976과 24 등을 같은 값으로 취급
- 파일: ShotGuide/VideoFormatTable.swift
- 줄: 37-42 (선택 112)
- 사유: sameRate가 Int(rounded())로 비교해 23.976/29.97/59.94가 24/30/60과 섞임. 선택 프레임레이트가 조용히 바뀔 수 있음. 같은 센서 목록 공존 여부 미확인.
- 신뢰도: 낮음

### Cinematic 디스패리티 리더가 실패·취소 시 cancelReading 없이 남을 수 있음
- 파일: ShotGuide/CameraLUTVideoProcessor.swift
- 줄: 61-88
- 사유: init에서 startReading한 리더를 내보내기 실패 시 취소하지 않음. provider는 클로저가 해제될 때만 사라짐.
- 신뢰도: 낮음

### 녹화 중 소프트웨어 조리개 토글이 비활성화되지 않음
- 파일: ShotGuide/CameraApertureSettingsPanel.swift
- 줄: 72-82 (편집기 isRecording 108)
- 사유: isRecording은 편집기에만 걸리고 토글은 막히지 않아 녹화 중 설정이 바뀌고 alignLensForHardwareAperture()가 호출될 수 있음. 상위 뷰 차단 여부 미확인.
- 신뢰도: 낮음

### 원본 미저장 상태의 대기열 항목도 경고 없이 디렉터리 전체가 삭제됨
- 파일: ShotGuide/DeferredPhotoProcessing.swift
- 줄: 1537-1554
- 사유: Photos 저장 여부는 로그에만 쓰이고 job 디렉터리 전체를 removeItem. 실수 삭제 시 원본 복구 경로가 사라짐. UI 확인 단계 미확인.
- 신뢰도: 낮음

---

