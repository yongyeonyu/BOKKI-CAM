# 전체 코드 리뷰 (2026-11-11, REVIEW1111, 커밋 `c00087c` 기준)

- 방법: 영역 6개를 정적 읽기로 검토한 뒤, 수정한 항목은 코드를 직접 다시 읽어 확인함. 기기 재현은 하지 않음.
- 이 문서는 **남은 것**만 적음. 이번에 고친 것과 검증 결과는 `test.md`의 REVIEW1111.
- 표기: **확인** = 관련 코드를 모두 읽음. **가능** = 동작 원리는 읽었으나 발생 조건이 기기에 달림.
- 줄 번호는 `c00087c` 기준.

## A. 촬영 유실 (결정이 필요하거나 범위가 큼)

- [ ] **확인** 앱 writer로 쓰는 촬영은 강제 종료 시 복구 불가. `AVAssetWriter` 어디에도 `movieFragmentInterval`이 없어 `finishWriting` 전에는 재생할 수 없음. 대상: Horizon, 실시간 LUT, 간격 촬영, Multi Camera, Dual Aspect. 20분 촬영 중 jetsam이면 전부 유실. 고치려면 fragment 간격 지정 + 시작 시 "녹화 중" 표식 + 실행 시 임시 폴더 채택이 함께 필요. `HorizonLockRecorder.swift:~392`, `DualCaptureRecordingCoordinator.swift:646`
- [ ] **확인** 저널 없는 촬영 폴더는 한 시간 뒤 자동 정리 대상. 스테이징(이동) 뒤 저널 쓰기 전에 실패·종료되면 유일한 사본이 지워짐. 완료된 촬영도 저널을 지우므로 "저널 없음 + 영상 있음"만으로는 구분 못 함(이 방식 수정은 검증 중 기각). 이동 직후 최소 저널을 먼저 쓰는 쪽이 맞음. `CameraCaptureController+RecordingLifecycle.swift:219-393`, `DeferredCaptureProcessing.swift:47`
- [ ] **확인** 시스템이 녹화를 끝내도(저장 공간, 전화) 화면은 계속 녹화 중으로 표시. 파일은 이번에 저장되게 했으나, 컨트롤러가 끝난 사실을 모름. `CameraCaptureService.swift:9003`
- [ ] **확인** Horizon·공유 writer 정지에서 파일을 닫은 뒤 throw하는 경로 3개: 저장 검증 실패, 오디오 샘플 0개(`missingAudio`), 인코더 대기 12프레임 초과. 모두 파일이 임시 폴더에 남음. 일반 영상 경로는 REVTOP1027에서 "보존"으로 바뀌었음. `CameraCaptureService.swift:3644`, `HorizonLockRecorder.swift:~300, ~841`
- [ ] **확인** 1초 넘는 영상 공백이 촬영 전체를 실패 처리. `RegularVideoFramePacing.swift:33`
- [ ] **확인** Multi Camera: 한쪽 writer 실패가 정상인 반대쪽 파일도 버림. 녹화기가 시작하지 못했거나 중간에 실패해도 Stop 전까지 알 수 없음(타이머는 계속 감). `DualCaptureRecordingCoordinator.swift:366-496, 609-631`
- [ ] **확인** Multi Camera: 파일을 닫은 뒤의 보조 단계(WAV 정렬, 오디오 정렬) 실패가 촬영 전체 실패가 됨. `MultiCamCaptureService+Recording.swift:700-716`
- [ ] **확인** Multi Photo: 한 렌즈 실패가 이미 받은 다른 렌즈 사진까지 버림. `MultiPhotoCapturePhaseResult.swift:42`, `MultiPhotoCaptureService.swift:1526`
- [ ] **가능** 사진 원본·보정본 한 쌍이 같은 파일명을 받아, 재시도 때 한쪽을 "이미 저장됨"으로 보고 지움. `CameraPhotoLibraryImporter.swift:324, 423`
- [ ] **가능** 30초 시간 초과 뒤 도착한 사진은 버림. `CameraCaptureService.swift:9103`
- [ ] **가능** 응답 없는 사진 delegate가 Multi Photo를 모드 이탈 전까지 막음. `MultiPhotoCaptureService.swift:4850`

## B. 오디오 (AirPods, 기기 확인 필요)

- [ ] **확인** AirPods 정지·일시정지·재개가 메인 스레드에서 `AVAudioSession`을 기다림. 메인 액터의 직접 읽기도 3곳 남음(4A 규칙 위반). `AirPodsTrackRecorder.swift:332-374`, `CameraCaptureController.swift:1008, 9345-9435`
- [ ] **확인** 3채널 입력에서 "AirPods 양쪽 채널" 변환이 동작하지 않고, 앞 두 채널만 남김. `AudioChannelRemap.swift:13`
- [ ] **가능** 촬영 중 오디오 형식 변경(AirPods 연결·해제)이 writer를 실패시킴. `HorizonLockRecorder.swift:578`
- [ ] **가능** 경로 변경 뒤 엔진 재시작이 한 번 실패하면 그 촬영의 AirPods 오디오가 끝까지 무음. `AirPodsTrackRecorder.swift:643`
- [ ] **가능** `openTracks`를 잠금 없이 두 스레드에서 접근, `installTap` ObjC 예외 미처리. `AirPodsTrackRecorder.swift:460-490`

## C. 화질·정확도

- [ ] **확인** Custom·가져온 LUT를 편집해도 뷰파인더가 이전 bake를 계속 그림(저장본은 정상). 키에 레시피·보정 프로파일이 없음. 고치면 슬라이더 틱마다 재bake가 생기므로 iPhone 11 측정과 함께 진행. `CameraLUTPreview.swift:204, 1074`
- [ ] **확인** 히스토그램·파형·벡터스코프가 10비트(HDR) 프레임을 8비트로 읽음. `CameraAnalysisPreview.swift:576`
- [ ] **확인** 세로로 든 Multi Photo 합성이 가로 캔버스에 만들어짐(기기 미확인). `RearUltraWideDetailFusion.swift:801`, `TelephotoPanoramaExpansion.swift:631`
- [ ] **확인** 재인코딩 경로가 Display P3를 sRGB로 자름. `CinematicBackgroundLUTRenderer.swift:11`, `HorizonLeveling.swift:100`, `MultiPhotoCaptureService.swift:402`
- [ ] **확인** Multi Photo 축소 저장이 HDR gain map을 버림. `MultiPhotoCaptureService.swift:371`
- [ ] **확인** 배경 LUT 사진이 원본 EXIF를 잃음. `CinematicBackgroundLUTRenderer.swift:102`
- [ ] **확인** 발열·메모리 critical 때의 해상도 축소가 축소가 아니라 좌하단 1/4 자르기. `DualCaptureRecordingCoordinator.swift:1603`
- [ ] **확인** 노이즈 제거 영상은 0초부터, 오디오는 원본 시각 그대로 넣어 어긋날 수 있음. `CameraDenoisedVideoProcessor.swift:314`
- [ ] **확인** 동작 센서가 0.75초 넘게 끊기면 Horizon 영상이 오류 없이 멈춤(오디오만 계속). `HorizonLockFrameProcessor.swift:976`
- [ ] **가능** 간격 촬영 풀 복사가 버퍼 attachment를 옮기지 않음. `TimeLapseRecordingCoordinator.swift:398`
- [ ] **확인** `.cube` 가져오기: 크기 128 초과와 0…1이 아닌 DOMAIN을 받아들이지만 그리지 못함. 파서 변경은 BOKKI Filter에도 적용됨(ENGSHARE1102). `CameraLUTCore.swift:407-472`

## D. 성능 (iPhone 11 측정과 함께)

- [ ] **확인** "HW only" Multi Camera 녹화가 모든 프레임을 평면 단위로 복사(4K30 양쪽 약 0.75 GB/s, 계산값). 4K60 불가의 후보 원인. `MultiCameraRecordingFrameQueue.swift:44-156`
- [ ] **확인** Core Image 경로가 프레임마다 `CIColorCubeWithColorSpace` 필터를 새로 만듦(Mac 측정: 65³ 0.85 ms). `CameraLUTRecipe.swift:715`, `CameraLUTRender.swift:141`
- [ ] **확인** LUT·강도 변경마다 쓰이지 않는 CPU 테이블 bake가 전 코어에서 실행. `CameraLUTPreview.swift:905`
- [ ] **확인** Multi Camera 실시간 LUT가 첫 프레임에서 bake(단일 카메라는 시작 전에 함). `MultiCamCaptureService+Recording.swift:417`
- [ ] **확인** 센서 상태 폴링(2 Hz)이 LUT가 꺼져도, 화면이 비활성이어도 계속 돎. `CameraCaptureService.swift:389`
- [ ] **확인** 뷰파인더 grader 재생성 때 얼굴 보정이 잠깐 빠지고 센서와 무관한 작업을 다시 함. `CameraLUTPreview.swift:1069`
- [ ] **확인** HUD 지도 스냅샷에 시간 제한이 없어 통신이 약하면 녹화 시작이 지연. `RideHUDMapSnapshotProvider.swift:666-790`
- [ ] **확인** 세그먼트 교체가 캡처 콜백을 최대 5초 막음(critical 때만). `DualCaptureRecordingCoordinator.swift:1434`
- [ ] **확인** 로그 회전이 32 MB 파일 전체를 메모리로 읽음. `CameraDiagnostics.swift:934`
- [ ] **확인** 파노라마가 OpenCV 실패 때만 쓰는 프레임 사본을 한 벌 더 유지(약 100 MB, 계산값). `PanoramaCaptureEngine.swift:207`
- [ ] **확인** 사진마다 `CIContext` 생성. `HorizonLeveling.swift:100`
- [ ] **가능** 고른 사진을 메인 스레드에서 원본 크기로 디코드. `PhotoLibraryPickerSelection.swift:66`
- [ ] 프레임당 소액 할당(문자열 서명, attachment 사전)과 `CVMetalTextureCache` 미정리. `CameraPreview.swift:517-827`, `CameraGPUResources.swift:109`

## E. 보안·개인정보 (사용자 결정)

- [ ] **확인** 위치 태그가 실행 때마다 강제로 켜지는데, 권한 문구는 "Location Tagging이 켜져 있을 때"라고 안내함. 문구를 실제 동작에 맞추거나 동작을 바꿔야 함. `CameraCaptureController+SettingsPersistence.swift:269`, `Info.plist:38`
- [ ] **확인** 화면에 보인 보정 QR이 확인 없이 보정 실행을 시작하고, 상대 기기는 QR에 인쇄된 토큰만으로 신뢰. 패치 수 상한 없음. `CameraCaptureController.swift:2123`, `CameraCalibrationLink.swift:211`
- [ ] **가능** HUD 지도 타일 요청으로 위치(타일 좌표)와 IP가 `tiles.openfreemap.org`에 전달됨. 개인정보 표시에 수집 항목 없음. App Store 개인정보 답변 확인 필요.
- [ ] **확인** TestFlight 빌드가 `/private/tmp`의 고정 경로에서, Swift 샌드박스를 끄고 만들어짐. `Scripts/testflight_release.sh:336`
- [ ] **확인** `asc.py`가 저장소 안 `./private_keys`의 키를 조용히 사용(스크립트 본체는 거부). `.gitignore`는 이번에 추가함. `Scripts/testflight/asc.py:80`

## F. 기존 미해결 항목의 원인 단서

- **48MP 사진 크기 불일치(PHOTODIM1111):** 앱이 줄이는 단계는 없음. 48MP는 지연 전달(proxy)로 저장되고, 검증이 proxy 시점의 `PHAsset` 크기와 최종 원본 데이터를 비교하는 것으로 보임. proxy delegate에서 `photoDimensions`와 `deferredPhotoProxyDimensions`를 기록하면 판정 가능. `CameraPhotoCaptureDelegate.swift:169`, `CameraLongRunAssetValidation.swift:40, 256`
- **3초 영상 -11832:** 실패는 검증 도구의 썸네일 6장 추출에서 남. 시각을 영상 트랙이 아니라 자산 전체 길이(오디오 포함)로 잡아, 마지막 요청(길이 − 0.15초)이 마지막 프레임 밖에 걸릴 수 있음(85프레임 = 2.83초, 오디오 약 3.0초). 가설이며, 요청별 실패 시각과 트랙 범위를 로그로 남기면 확정됨. `CameraLongRunAssetValidation.swift:453-478`
- **Horizon 4K가 1230×922:** 세로로 회전된 2160×3840 버퍼에 30° 고정 crop(1230×2188) 뒤 가로 4:3 crop을 한 번 더 적용한 값과 정확히 일치. 회전 전 버퍼에서 자르면 1640×1230. `horizon_lock_frame_metrics`로 확인 필요. `HorizonLockRecorder.swift:476`
- **dualCapture 후면 앞 100 ms 검정:** 두 writer의 시작 시각을 늦은 쪽 첫 프레임에 맞추고, 시작 직후 `input_not_ready`로 버린 프레임이 트랙 앞의 빈 구간이 됨. `DualCaptureRecordingCoordinator.swift:912-986`
- **Multi Camera 4K60 → 30:** 원인 미확정. 포맷 탐색의 하드웨어 비용 예산에서 탈락. `MultiCamCaptureService+VideoConfiguration.swift:467-589`

## 검토하지 못한 범위

`BackgroundCompositionCoordinator.swift`, `DeferredPhotoProcessing.swift` 560줄 이후, `CameraControlsView.swift`·`OverlayGridEditorView.swift`(패턴 검색만), `SensorEngine/`, `MultiPhotoModeKit/`, Multi Photo 미리보기 순환부, `PiPScreenCaptureFallback.swift`.
