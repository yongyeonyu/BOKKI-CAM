# Apple 카메라 API 조사

기준: Xcode SDK iPhoneOS27.2, 앱 배포 대상 iOS 26, 2026-11-05 작업 트리(미커밋 변경 포함).
문서는 조사 결과만 담습니다. 저장소, 기기, 시뮬레이터, 빌드는 사용하지 않았습니다.

## 요약

- 항목 156개: 사용 55, 부분 사용 16, 미사용 85. 표의 한 행은 함께 쓰는 심볼 묶음입니다.
- 권고: 유지 63, UI 없이 적용 19, 사용자 결정 30, 건너뜀 44.
- 새 UI가 필요한 행은 23개이며 `UIMIN1017A`에 따라 모두 사용자 결정 또는 건너뜀입니다.
- 가장 중요한 발견은 두 가지입니다. Camera Control 슬라이더를 delegate 없이 추가하고 있고, 일반 경로가 지연 시작을 끄고 있습니다. 둘 다 실기기 동작은 미확인입니다.

## 읽는 법

- 경로: 접두어 없으면 `ShotGuide/`, `K/`는 `ShotGuideCameraKit/Sources/`, `P/`는 `Packages/`입니다.
- 앱 상태: 사용은 제품 경로에서 적용, 부분 사용은 일부 경로·읽기만·기본값 의존, 미사용은 저장소에 심볼 없음입니다.
- 권고 "유지"는 이미 사용 중이어서 할 일이 없다는 뜻입니다.
- 기기 제한에서 WWDC로 표시하지 않은 내용은 헤더 기준입니다. 헤더가 기기 모델을 말하는 경우는 드뭅니다. 지원 여부는 앱이 런타임 속성으로 판정해야 합니다.
- 검색 범위: `ShotGuide`, `ShotGuideCameraKit/Sources`, `Packages/*/Sources`, `ShotGuideCaptureExtension`, `ShotGuideControls`, `ShotGuideWatch`.
- `AVCaptureMultiCamClientCompositingData`는 `AVFoundation.tbd`에만 있어 비공개로 봅니다. 표에 넣지 않았습니다.
- WWDC 참고: 2023-10105, 2024-10162, 2025-251, 2025-253, 2025-319, 2026-303, 2026-304, 2026-341.

## 세션과 멀티카메라

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `AVCaptureMultiCamSession, isMultiCamSupported, supportedMultiCamDeviceSets` | 13 | `isMultiCamSupported` 판정. 기기 조합은 discovery로 확인 | 사용 | `K/MultiCameraModeRuntime/MultiCameraCaptureGraphRuntime.swift:267, MultiCamCaptureService+VideoConfiguration.swift:42` | 없음 | 해상도·FPS 예산 결정 요소 | 유지 | Multi Cam의 기반 |
| `AVCaptureSession.hardwareCost, systemPressureCost` | 16 (systemPressureCost는 헤더에 개별 표기 없음) | 값이 1 초과면 구성 불가(헤더) | 사용 | `MultiCamCaptureService+VideoConfiguration.swift:425` | 없음 | 판정용. 값 자체는 무영향 | 유지 | 구성 판정에 이미 사용 |
| `AVCaptureDeviceInput.videoMinFrameDurationOverride` | 13 | MultiCam 전용 비용 절감 | 사용 | `K/MultiCameraModeRuntime/MultiCameraCaptureGraphRuntime.swift:91` | 없음 | FPS 상한을 정함. 자동 축소에 쓰면 CRITFL1005 위반 | 유지 | 선택 FPS로만 설정 중 |
| `addInputWithNoConnections, addOutputWithNoConnections, addConnection` | 8 | 없음 | 사용 | `K/DualAspectModeRuntime/DualAspectCaptureRuntime.swift:795` | 없음 | 없음 | 유지 | Dual Aspect, Multi Cam 그래프에 사용 |
| `AVCaptureDevice.systemPressureState` | 11.1 | 없음 | 부분 사용 | `K/CaptureEngine/CaptureEngine.swift:529 (관찰), CameraPerformanceProbe.swift:154 (읽기)` | 없음 | 관찰만. 반응으로 자동 축소하면 CRITFL1005 위반 | 유지 | `CaptureEngine`은 V2 경로에서만 관찰. 저장본에 손대지 않는 범위에서 유지 |
| `AVCaptureSession.isMultitaskingCameraAccessSupported, isMultitaskingCameraAccessEnabled` | 16 | iPad 멀티태스킹 용도(앱은 UIRequiresFullScreen) | 미사용 | - | 없음 | 없음 | 건너뜀 | 앱이 전체 화면 전용 |
| `AVCaptureSession.configuresApplicationAudioSessionToMixWithOthers` | 18 | 없음 | 미사용 | - | 없음 | 녹음 중 다른 앱 소리 동작이 바뀜 | 사용자 결정 | 음악 틀고 녹화 허용 여부는 제품 결정 |
| `AVCaptureDevice.RotationCoordinator` | 17 | 외부 카메라 제외 없음 | 사용 | `CameraNativePreview.swift:668, CameraPreview.swift:3531` | 없음 | 없음 | 유지 | 이미 표준 경로 |
| `RotationCoordinator.videoRotationAngleRelativeToDeviceOrientation(_:)` | 27 | 카메라마다 값이 다름. 외부 카메라는 0(헤더) | 미사용 | - | 없음 | 없음 | 건너뜀 | Horizon은 자체 센서 계산이 있고 이득이 불명확 |
| `AVCaptureDeviceDirectionCoordinator, AVCaptureDeviceDirectionMap (AVKit)` | 27.1 | 카메라가 향하는 방향 묶음(전방 카메라 목록 등)을 제공(헤더) | 미사용 | - | 없음 | 없음 | 건너뜀 | 앱은 렌즈 목록을 직접 구성. 필요 근거 없음 |

**Dual Capture (2026-11-05 확인):** 공개 API에 Dual Capture 전용 API는 없다. 공개 경로는 `AVCaptureMultiCamSession`이고 합성은 앱이 직접 한다(WWDC19 249, AVMultiCamPiP). `AVFoundation.tbd`의 `AVCaptureMultiCamClientCompositingData` 같은 심볼은 공개 헤더에 없어 비공개로 보고 쓰지 않는다(심사 거부 위험). "어떤 iPhone도 4K 멀티캠 포맷이 없다"는 외부 주장은 우리 측정과 다르다: iPhone 11 Pro와 18 Pro Max 모두 `AVCaptureMultiCamSession`으로 3840×2160 파일 두 개를 저장했다. 4K30 Dolby Vision 멀티캠 포맷은 iPhone 18에서 포맷 목록을 읽어 확인해야 한다.

## 포맷, HDR, Apple Log, ProRes

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `AVCaptureDevice.Format.isVideoHDRSupported, isVideoHDREnabled, automaticallyAdjustsVideoHDREnabled` | 8 | 포맷 판정 | 사용 | `CameraCaptureService.swift:6095` | 없음 | HDR 품질 핵심 | 유지 | 이미 적용 |
| `activeColorSpace, supportedColorSpaces (.HLG_BT2020, .P3_D65, .sRGB)` | 10 / 14.1 | 포맷별 | 사용 | `VideoCombinationFormatPolicy.swift:173, CameraCaptureService.swift:6141` | 없음 | 색 품질 | 유지 | 이미 적용 |
| `AVCaptureColorSpace_AppleLog` | 17 | `supportedColorSpaces`로 판정. Log에서는 사진 촬영 불가(헤더 AVCapturePhotoOutput.h:116) | 미사용 | - | **새 UI 필요** | 색 처리 전체(LUT 입력, 미리보기)가 달라짐 | 사용자 결정 | `idea.md` E4. 사진 불가·LUT 재검토 필요 |
| `AVCaptureColorSpace_AppleLog2` | 26 | Apple Gamut 사용. 사진 불가(같은 헤더) | 미사용 | - | **새 UI 필요** | 위와 같음 | 사용자 결정 | E4와 함께 결정 |
| `AVVideoCodecTypeAppleProRes422 (HQ, LT, Proxy, 4444, 4444XQ)` | 11 / 13 / 18 | `availableVideoCodecTypes`로 판정 | 부분 사용 | `CameraCaptureService.swift:817 (422만). Multi Cam은 HEVC로 전환 MultiCamCaptureService+VideoConfiguration.swift:343` | 없음 | 용량 큼. Multi Cam 전환은 fallback 사유 기록 있음 | 유지 | 422만 노출. HQ 등 추가는 메뉴 문제 |
| `AVVideoCodecTypeAppleProResRAW, AppleProResRAWHQ` | 26 | WB 고정 필요, RAW 버퍼 회전 불가(헤더 AVCaptureVideoDataOutput.h:196, AVCaptureSession.h:1089) | 미사용 | - | **새 UI 필요** | 용량, LUT·HUD 경로 불가 | 사용자 결정 | `idea.md` E5. 큰 작업 |
| `kVTCompressionPropertyKey_LogTransferFunction` | 27 | Log 인코딩 전용 | 미사용 | - | 없음 | 없음 | 건너뜀 | Apple Log를 정한 뒤에만 의미 |
| `kCVPixelFormatType_Lossless/Lossy 압축 포맷 (videoSettings)` | CoreVideo 헤더 참조 | 포맷별. 저장소 사용 없음 | 미사용 | - | 없음 | 처리 경로 파이프라인 변경. 메모리 이득 가능 | 사용자 결정 | Metal·VT 경로 호환을 먼저 측정해야 함. 효과 미측정 |
| `autoVideoFrameRateEnabled` | 18 | 포맷 판정 | 부분 사용 | `CameraCaptureService.swift:7290 (읽기만)` | 없음 | **FPS를 자동으로 낮춤** | 건너뜀 | CRITFL1005 위반 |
| `deliversPreviewSizedOutputBuffers` | 13 | 없음 | 사용 | `CameraCaptureService.swift:5323` | 없음 | 프록시 전용 | 유지 | 이미 적용 |
| `recommendedVideoSettings, recommendedAudioSettingsForAssetWriter` | 7 / 11 | 없음 | 사용 | `CameraCaptureService.swift:3142` | 없음 | 없음 | 유지 | 이미 적용 |
| `AVCaptureVideoDataOutput.recommendedMediaTimeScaleForAssetWriter` | 26 | 600 이상(헤더) | 미사용 | - | 없음 | 품질 무영향. 타임스탬프 정밀도 | **UI 없이 적용** | AVAssetWriter 생성 12곳 모두 시간 단위 지정 없음. 효과는 미측정 |
| `AVCaptureVideoDataOutput.recommendedMovieMetadata(forVideoCodecType:assetWriterOutputFileType:)` | 26 | 없음 | 미사용 | - | 없음 | 품질 무영향 | **UI 없이 적용** | writer 저장본의 메타데이터를 movie output과 일치시키는 근거 |
| `AVCaptureVideoDataOutput.preservesDynamicHDRMetadata + kVTCompressionPropertyKey_PreserveDynamicHDRMetadata` | 26 | 없음 | 미사용 | - | 없음 | 헤더: 인코더가 HDR 메타 계산을 건너뛰어 성능 향상. LUT로 픽셀이 바뀌면 메타데이터가 어긋날 수 있음 | **UI 없이 적용** | Horizon HDR writer(픽셀 톤 유지)만 대상. LUT 경로는 제외. 측정 필요 |
| `AVCaptureVideoDataOutput.preparesCellularRadioForNetworkConnection` | 26 | entitlement 필요(헤더) | 미사용 | - | 없음 | 없음 | 건너뜀 | QR 인식 후 네트워크 지연 개선은 범위 밖 |
| `VTCompressionSession (실시간 하드웨어 인코딩), kVTCompressionPropertyKey_RealTime, kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder` | 8 | 없음 | 사용 | `K/MultiCameraModeRuntime/RealtimeHardwareVideoEncoder.swift:34` | 없음 | 저장 속도 핵심 | 유지 | 실시간 Multi Cam 경로에 사용 |
| `kVTCompressionPropertyKey_MaximumRealTimeFrameRate` | 18 | 없음 | 미사용 | - | 없음 | 선택 FPS 그대로 줘도 인코더 내부 한계만 변경. 효과 불명 | 건너뜀 | 현재 실패 사례 없음 |
| `kVTCompressionPropertyKey_VariableBitRate, VBVMaxBitRate, VBVBufferDuration` | 26 | 없음 | 미사용 | - | 없음 | 비트레이트 관련. 낮추면 CRITFL1005 위반 | 사용자 결정 | HEVC 품질 정책과 연결되므로 측정 없이 변경 금지 |

## 손떨림 보정 (Action, Cinematic Extended 포함)

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `preferredVideoStabilizationMode, activeVideoStabilizationMode, isVideoStabilizationModeSupported` | 8 | 포맷별 | 사용 | `K/VideoModeRuntime/VideoStabilizationRuntime.swift:30` | 없음 | 지연·화각 변화 | 유지 | 이미 적용 |
| `.cinematicExtendedEnhanced` | 18 | 화각 감소(헤더). 프레임 간격 고정 권장 | 사용 | `K/VideoModes/VideoStabilizationPolicy.swift:279 (Action 사다리)` | 없음 | 화각 감소, 메모리, 지연 | 유지 | 공개 enum에 Action이 따로 없음. 앱 Action은 이 모드를 먼저 사용 |
| `.cinematicExtended` | 13 | 지연·메모리 큼(헤더) | 사용 | `VideoCombinationFormatPolicy.swift:33` | 없음 | 지연 | 유지 | 이미 적용 |
| `.previewOptimized` | 17 | 프리뷰 레이어 또는 프리뷰 크기 데이터 출력 연결에만(헤더) | 사용 | `K/VideoModeRuntime/VideoStabilizationRuntime.swift:101` | 없음 | 저장본 무영향 | 유지 | 이미 적용 |
| `.lowLatency` | 26 | 추가 지연 없음, 화각 감소(헤더) | 사용 | `K/VideoModeRuntime/VideoStabilizationRuntime.swift:105` | 없음 | 화각 | 유지 | Auto가 사용 |
| `.auto` | 8 | 앱은 프로브에서만 시스템 auto 사용 | 부분 사용 | `K/VideoModeRuntime/VideoStabilizationRuntime.swift:54` | 없음 | 1초 이상 지연 가능(STBAUT1011) | 유지 | 앱이 직접 해석하는 현행 유지 |
| `Action 전용 공개 API` | - | 헤더에 없음. Action Mode 문구 검색 결과 없음 | 미사용 | - | 없음 | 없음 | 건너뜀 | 공개 API가 없음 |

**실측과 앱 규칙 (ACTMODE1024·ACTFMT1027, 2026-10-24·27):**
- `preferredVideoStabilizationMode`는 요청값이고 기본 `.off`다. 미지원이면 `activeVideoStabilizationMode`가 `.off`로 남으므로, 켜짐은 요청이 아니라 `active` readback으로 판정한다(`stabilization_resolved`/`stabilization_degraded`).
- Apple 문서에 "Action 모드 = `cinematicExtendedEnhanced`"라는 문장은 없다. 앱은 Apple 카메라와 같은 성능이라고 말하지 않는다.
- 모드 5 @1080p30: iPhone 11 Pro 미지원(→ 3, `formatUnsupported`), iPhone 18 Pro Max 적용(`preferred=5, active=5`). 4K 계열은 미측정.
- Video 기본 포맷 4032×3024/30은 두 기기 모두 안정화 자체가 불가(`connectionUnsupported`). 그래서 Action일 때만 사다리(5→3→1)를 지원하고 화면비·FPS가 같은 포맷으로 좁힌다(`ActionStabilizationFormatPolicy`). 사용자가 저장한 해상도는 바꾸지 않고 Action을 끄면 돌아간다.
- On = 3→1, Action = 5→3→1. `preference(for: .action)`은 일부러 `.automatic`이다(모드 5를 돌려주면 포맷이 좁혀져 고른 4K가 조용히 사라짐, CRITFL1005).
- Horizon과 HW 안정화를 같이 켜면 롤 보정이 이중으로 걸린다. Horizon 구간은 HW 안정화 `.off` + 자이로 이동 보정(HZSEIS1024), Action + Horizon은 충돌을 표시한다.
- 발열 가드: hot 3연속이면 강등, nominal 10초 연속이면 복귀, 녹화 중에는 단계를 바꾸지 않는다(`VideoStabilizationThermalGuard`).
- 크롭 배율은 AVFoundation이 알려 주지 않으므로 숫자로 표시하지 않는다.
- Gyroflow·OpenCV videostab·L1 경로 최적화·인페인팅은 후처리용이라 실시간 촬영에 쓰지 않는다. Gyroflow는 GPLv3라 코드도 가져오지 않는다.

## 시네마틱 비디오

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `AVCaptureDeviceInput.isCinematicVideoCaptureSupported/Enabled, simulatedAperture` | 26 | Dual Wide(후면), TrueDepth(전면), 1080p/4K 30fps(WWDC25-319) | 사용 | `CameraCaptureService.swift:6650, 4565` | 없음 | FPS 30 제한은 기능 범위 | 유지 | 이미 적용 |
| `setCinematicVideoTrackingFocus, setCinematicVideoFixedFocus` | 26 | Cinematic 전용 | 사용 | `CameraCaptureService.swift:4405, 4409` | 없음 | 없음 | 유지 | 이미 적용 |
| `requiredMetadataObjectTypesForCinematicVideoCapture, AVMetadataObject.cinematicVideoFocusMode` | 26 | Cinematic 중 필수(헤더) | 사용 | `CameraCaptureService.swift:6649, CameraCinematicMetadataMonitor.swift:50` | 없음 | 없음 | 유지 | 이미 적용 |
| `cinematicVideoCaptureSceneMonitoringStatuses` | 26 | `.notEnoughLight` (WWDC25-319) | 미사용 | - | **새 UI 필요** | 없음 | 사용자 결정 | 사용자에게 보여주려면 경고 UI가 필요 |
| `Format.cinematicVideoMetadataCaptureSupported, AVCaptureMovieFileOutput.automaticallyAdjustsCinematicVideoMetadataCaptureEnabled, isCinematicVideoMetadataCaptureEnabled` | 27 | 기본 자동. 켜도 보장되지 않음(헤더) | 미사용 | - | 없음 | 메타 트랙 추가로 용량 증가 가능 | 건너뜀 | 기본값으로 충분. 앱 안 후편집 기능을 만들 때 재검토 |
| `Cinematic framework: CNAssetInfo` | 17 | 없음 | 사용 | `CameraLUTVideoProcessor.swift:71` | 없음 | 없음 | 유지 | LUT 처리에 사용 |
| `CNRenderingSession, CNScript, CNObjectTracker, CNImageRenderingSession(27)` | 17 / 27 | 없음 | 미사용 | - | **새 UI 필요** | 없음 | 사용자 결정 | 촬영 후 초점 편집 기능. 저장 후 재생·편집 UI가 필요 |
| `CNAssetSpatialAudioInfo, CNSpatialAudioRenderingStyle` | 26 | 없음 | 미사용 | - | **새 UI 필요** | 없음 | 사용자 결정 | 오디오 믹스 스타일 선택 UI 필요(WWDC25-251) |

## Responsive capture

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `isZeroShutterLagSupported/Enabled` | 17 | WWDC23: 플래시·수동 노출·브라케팅 제외 | 사용 | `CameraCaptureService.swift:5687` | 없음 | 속도 개선 | 유지 | 이미 적용 |
| `isResponsiveCaptureSupported/Enabled` | 17 | A12 이상, ZSL 필요(WWDC23). 메모리 증가 | 사용 | `CameraCaptureService.swift:5690` | 없음 | 메모리 | 유지 | 이미 적용 |
| `isFastCapturePrioritizationSupported/Enabled` | 17 | A12 이상(WWDC23). 연사 중 품질을 balanced로 낮춤 | 부분 사용 | `K/MultiPhotoModeRuntime/MultiPhotoCaptureService.swift:4662 (켬), K/StillModes/StillPhotoOutputQualityPlan.swift:149 (Single 끔)` | 없음 | **연사 품질을 자동으로 낮춤** | 사용자 결정 | Multi Photo는 max가 이미 .balanced라 영향이 작을 수 있으나 CRITFL1005 재확인 필요 |
| `captureReadiness` | 17 | 없음 | 부분 사용 | `K/MultiPhotoModeRuntime/MultiPhotoCaptureGraphReadiness.swift:60, CameraCaptureService.swift:2419 (자체 카운트 사용 주석)` | 없음 | 없음 | 유지 | 셔터 UI를 바꾸지 않는 현행 유지 |
| `AVCapturePhotoOutputReadinessCoordinator` | 17 | 없음 | 미사용 | - | 없음 | 없음 | 건너뜀 | 앱이 자체 대기 계산을 씀. 중복 |
| `setPreparedPhotoSettingsArray(_:completionHandler:)` | 10 | prepared settings 재사용 불가(WWDC26-304) | 부분 사용 | `K/MultiPhotoModeRuntime/MultiPhotoCaptureService.swift:4687 (Multi Photo만)` | 없음 | 첫 촬영 지연 감소. 품질 무영향 | **UI 없이 적용** | Single Photo에 없음. `idea.md` C7. 저장 우선순위 1번과 일치 |
| `AVCaptureResolvedPhotoSettings.photoProcessingTimeRange` | 13 | 없음 | 미사용 | - | 없음 | 없음 | 건너뜀 | 셔터 표시에 쓰려면 UI 변경 |

## Deferred start, deferred photo

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `AVCaptureOutput.isDeferredStartSupported/Enabled` | 26 | iOS 26 이상 빌드는 사진·파일 출력 기본 true(헤더) | 부분 사용 | `CameraCaptureService.swift:8832. **`DeferredStartPolicy`가 데이터 출력 없는 경로에서 사진·무비를 false로 덮어씀**` | 없음 | 시작 시간 감소. 품질 무영향 | **UI 없이 적용** | 일반 경로가 기본값 혜택을 끄고 있음. 응답성 캡처와 함께 재평가. `idea.md` C6 |
| `AVCaptureSession.automaticallyRunsDeferredStart, isManualDeferredStartSupported` | 26 | 없음 | 부분 사용 | `CameraCaptureService.swift:8816` | 없음 | 없음 | **UI 없이 적용** | 위와 함께 조정 |
| `AVCaptureSession.runDeferredStartWhenNeeded(), setDeferredStartDelegate(_:deferredStartDelegateCallbackQueue:)` | 26 | 메인 스레드에서 호출 금지(헤더) | 미사용 | - | 없음 | 없음 | **UI 없이 적용** | 첫 프레임 뒤 LUT 로드 등 시작 작업 배치에 사용 |
| `AVCaptureVideoPreviewLayer.isDeferredStartSupported/Enabled` | 26 | 없음 | 미사용 | - | 없음 | 첫 프리뷰 지연 가능 | 건너뜀 | 프리뷰는 지연 대상이 아님 |
| `isAutoDeferredPhotoDeliverySupported/Enabled, didFinishCapturingDeferredPhotoProxy` | 17 | iPhone 11 Pro 이상(WWDC23) | 사용 | `CameraCaptureService.swift:5699, CameraPhotoCaptureDelegate.swift:171` | 없음 | 저장 속도 개선 | 유지 | 이미 적용 |
| `AVCaptureDeferredPhotoProxy + PHAssetResourceType.photoProxy` | 17 | 사진 라이브러리 권한(WWDC23) | 사용 | `DeferredPhotoLibraryWriter.swift:137` | 없음 | 없음 | 유지 | 이미 적용 |
| `PHImageRequestOptions.allowSecondaryDegradedImage` | 17 | 없음 | 미사용 | - | 없음 | 표시 품질만 개선. 저장본 무영향 | **UI 없이 적용** | 앱 뷰어가 proxy 사진을 볼 때 중간 해상도 추가. 메뉴 없음 |
| `PHAssetResourceCreationOptions.shouldMoveFile` | 9 | 없음 | 부분 사용 | `CapturePhotoLibraryWriter.swift:29 (항상 false)` | 없음 | 복사 대신 이동으로 저장·공간 개선 가능. 내부 복사본 사라짐 | 사용자 결정 | `idea.md` D8과 저장 규칙 결정이 먼저 |

## Constant Color

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `AVCapturePhotoOutput.isConstantColorSupported/Enabled, AVCapturePhotoSettings.isConstantColorEnabled` | 18 | iPhone 14/15 계열, 2024 iPad Pro(WWDC24-10162). Wide 또는 Dual Wide, 플래시 필수, RAW 불가 | 미사용 | - | **새 UI 필요** | 사전 플래시로 촬영 지연 | 건너뜀 | 색 측정용 사진 기능. 앱 목적과 거리가 멂 |
| `constantColorConfidenceMap, constantColorCenterWeightedMeanConfidenceLevel, isConstantColorFallbackPhoto, isConstantColorFallbackPhotoDeliveryEnabled` | 18 | 같음 | 미사용 | - | **새 UI 필요** | 같음 | 건너뜀 | 같음 |

## 초점, 노출, 화이트밸런스

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `focusPointOfInterest, exposurePointOfInterest, focusMode, exposureMode` | 4 이전 | 없음 | 사용 | `CameraCaptureService.swift:4424, 4475` | 없음 | 없음 | 유지 | 이미 적용 |
| `isFocusRectOfInterestSupported, focusRectOfInterest, minFocusRectOfInterestSize, defaultRectForFocusPointOfInterest(_:)` | 26 | 최소 크기는 포맷별(헤더) | 미사용 | - | 없음 | 동작 변경. 품질 저하 없음 | **UI 없이 적용** | Horizon·Dual Aspect의 저장 영역 안에서만 측광 가능. 동작 측정 필요 |
| `isExposureRectOfInterestSupported, exposureRectOfInterest, minExposureRectOfInterestSize, defaultRectForExposurePointOfInterest(_:)` | 26 | 같음 | 미사용 | - | 없음 | 같음 | **UI 없이 적용** | 같음 |
| `setExposureModeCustom(duration:iso:), activeMaxExposureDuration` | 8 / 12 | 없음 | 사용 | `CameraCaptureService.swift:5905, 5773` | 없음 | FPS 유지 범위로 사용(NIGHTAUTO1027) | 유지 | 이미 적용 |
| `setExposureModeCustom(lensAperture:duration:iso:), supportsExposureModeCustom(lensAperture:duration:iso:), autoLensAperture` | 27 | 고정 조리개 기기는 Auto = Current(헤더) | 사용 | `CameraCaptureService.swift:5896, 6019, MultiCamCaptureService.swift:1274` | 없음 | 조리개 변경은 사용자 조작 | 유지 | 이미 적용 |
| `minLensAperture, maxLensAperture, defaultLensAperture, automaticallyAdjustsLensAperture` | 27 | 같음 | 사용 | `CameraCaptureService.swift:785, 1507` | 없음 | 없음 | 유지 | 이미 적용 |
| `recommendedLensApertureStops` | 27 | 항목 1개면 고정(헤더) | 미사용 | - | 없음 | 없음 | **UI 없이 적용** | 조리개 UI가 이미 있다면 권장 값에 맞춤. 값 표시 위치는 기존 그대로 |
| `automaticallyAdjustsExposureDuration, automaticallyAdjustsISO` | 27 | 없음 | 미사용 | - | 없음 | 없음 | 건너뜀 | 앱이 이미 값으로 판단 |
| `activeExposureSignals, enabledExposureSignals, supportedExposureSignals, automaticallyEnablesExposureSignals` | 27 | SubjectMotion, GroupPhoto, Document, Starburst, Flicker. 값은 기기별 | 미사용 | - | 없음 | AE가 조리개·셔터를 움직임. 동영상 수치 변화 가능 | **UI 없이 적용** | 먼저 readback만 기록. 기본값(자동)을 바꾸지 않음. iPhone 18에서 값 확인 |
| `autoExposureLensApertureRateLimit` | 27 | AE가 조리개를 제어할 때 프레임 간 변화 제한(헤더) | 미사용 | - | 없음 | 녹화 중 노출 변화 부드러움 | **UI 없이 적용** | AE 조리개 변화가 눈에 띄는지 iPhone 18에서 측정한 뒤 기본값 조정 |
| `setExposureTargetBias, exposureTargetBias, exposureTargetOffset` | 8 | 없음 | 사용 | `CameraCaptureService.swift:4517` | 없음 | 없음 | 유지 | 이미 적용 |
| `systemRecommendedExposureBiasRange` | 18 | 없음 | 미사용 | - | 없음 | 없음 | 건너뜀 | AVCaptureSystemExposureBiasSlider가 처리 |
| `faceDrivenAutoFocus, faceDrivenAutoExposure` | 15.4 | 없음 | 사용 | `CameraCaptureService.swift:5825, 5832` | 없음 | 없음 | 유지 | 이미 적용 |
| `smoothAutoFocus, autoFocusRangeRestriction, focus lens position` | 7 / 8 | 없음 | 사용 | `CameraCaptureService.swift:5855, 6408` | 없음 | 없음 | 유지 | 이미 적용 |
| `setWhiteBalanceModeLocked(with:) (gain)` | 8 | `isLockingWhiteBalanceWithCustomDeviceGainsSupported` 확인 | 사용 | `CameraCaptureService.swift:5955` | 없음 | 없음 | 유지 | 이미 적용 |
| `setWhiteBalanceModeLocked(with: WhiteBalanceTemperatureAndTintValues)` | 26 | 없음 | 부분 사용 | `CameraCaptureService.swift:5947 (값을 gain으로 직접 변환)` | 없음 | 없음 | 건너뜀 | 현행 변환과 동일 결과. 변경 이득 없음 |
| `AVCaptureDevice.globalToneMappingEnabled` | 13 | 포맷별 | 미사용 | - | 없음 | 프레임 간 밝기 균일. 대신 국소 톤 품질 변화 | 사용자 결정 | 톤 품질 변화. LUT 비교 필요 |
| `isSubjectAreaChangeMonitoringEnabled` | 4 | 없음 | 부분 사용 | `K/MultiPhotoModeRuntime/MultiPhotoCaptureService.swift:2793` | 없음 | 없음 | 유지 | 이미 해당 경로에서 사용 |
| `geometricDistortionCorrection` | 13 | 없음 | 미사용 | - | 없음 | 크롭 변화(기본은 켜짐) | 건너뜀 | 기본값으로 충분 |

## 연속 AF 추적

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `Format.isContinuousAutoFocusTrackingSupported, device.isContinuousAutoFocusTrackingEnabled` | 27 | Cinematic 중 켜면 예외(헤더) | 미사용 | - | 없음 | 품질 저하 없음. AVCaptureMetadataOutput 추가 비용 미측정 | **UI 없이 적용** | 기존 탭 초점이 피사체를 따라가도록 변경 가능. 메뉴 추가 없음 |
| `AVMetadataObjectTypeFocusTrackedObject` | 27 | 구독하지 않으면 추적 업데이트가 없고 SubjectAcquired는 false(헤더) | 미사용 | - | 없음 | 같음 | **UI 없이 적용** | 같음 |
| `continuousAutoFocusTrackingLensPositionBias` | 27 | -1~1. 값 변경마다 focusMode 재설정(헤더) | 미사용 | - | **새 UI 필요** | 없음 | 건너뜀 | 값을 조정할 컨트롤이 필요 |
| `isContinuousAutoFocusTrackingSubjectAcquired` | 27 | 없음 | 미사용 | - | 없음 | 없음 | **UI 없이 적용** | 진단 readback으로 기록 |

## Center Stage, 스마트 프레이밍

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `Format.isCenterStageSupported, centerStageControlMode, isCenterStageEnabled, isCenterStageActive, videoFrameRateRangeForCenterStage` | 14.5 | 제어 모드 설정 후 활성화. 활성 시 FPS 제한(헤더) | 미사용 | - | **새 UI 필요** | **FPS 범위 제한** | 사용자 결정 | 앱은 영상 통화가 아님. 쓰려면 토글 UI가 필요 |
| `centerStageRectOfInterest` | 16.4 | iOS 지원(헤더). `centerStageRectOfInterestSupported`는 iOS에서 사용 불가 표기 | 미사용 | - | 없음 | 없음 | 건너뜀 | Center Stage를 쓸 때만 의미 |
| `AVCaptureDevice.setDynamicAspectRatio(_:), dynamicAspectRatio, Format.supportedDynamicAspectRatios` | 26 | 전면 ultrawide, 정사각 포맷 1280~4032. 4032 포맷은 3:4, 4:3만(WWDC26-341). iPhone 17, Air, 17 Pro 언급 | 미사용 | - | **새 UI 필요** | 녹화 중 변경 시 movie output 자동 종료(WWDC26-341) | 사용자 결정 | 전면 Center Stage 카메라 지원. 포맷·비율 UI 설계 필요 |
| `AVCaptureDevice.smartFramingMonitor, AVCaptureSmartFramingMonitor, Format.isSmartFramingSupported, AVCaptureFraming` | 26 | 4032 사진 포맷에서만 추천(WWDC26-341) | 미사용 | - | **새 UI 필요** | 프레이밍 자동 변경 | 사용자 결정 | 추천 표시 또는 자동 변경 결정이 필요 |
| `cameraSensorOrientationCompensationEnabled` | 26 | HEIC, JPEG, 비압축만(WWDC26-341) | 미사용 | - | 없음 | WWDC26: 끄면 성능 좋아질 수 있음. 픽셀 회전이 EXIF로 바뀜 | **UI 없이 적용** | iPhone 17 이상 전면 사진 저장 시간을 먼저 측정 후 결정 |

## 렌즈 얼룩 감지

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `Format.isCameraLensSmudgeDetectionSupported, device.setCameraLensSmudgeDetectionEnabled(_:detectionInterval:), cameraLensSmudgeDetectionStatus` | 26 | 포맷별. 켜면 긴 재구성 필요(헤더) | 미사용 | - | **새 UI 필요** | 재구성 비용. 저장본 무영향 | 사용자 결정 | `idea.md` E6. 알림 표시 방식 결정 필요 |

## 저조도 영상 노이즈 감소

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `Format.isLowLightVideoNoiseReductionSupported, Connection.isLowLightVideoNoiseReductionSupported` | 27 | 연결·출력별(헤더) | 부분 사용 | `MultiCamCaptureService.swift:1412` | 없음 | 없음 | 유지 | readback 사용 |
| `Connection.automaticallyEnablesLowLightVideoNoiseReduction` | 27 | movie file 연결은 기본 true. MultiCam 다중 movie는 자동 억제. 전력 증가(헤더) | 부분 사용 | `K/MultiCameraModeRuntime/MultiCameraCaptureGraphRuntime.swift:376 (Multi Cam만). Single 무비는 기본값` | 없음 | 품질 개선, 전력 비용. FPS 저하 언급 없음 | **UI 없이 적용** | Horizon·Live LUT의 VideoDataOutput 연결은 기본 대상이 아님. 켜고 지원 여부 readback |
| `Connection.isLowLightVideoNoiseReductionEnabled` | 27 | 직접 설정 시 자동 설정을 먼저 끔(헤더) | 부분 사용 | `MultiCamCaptureService.swift:1413 (읽기만)` | 없음 | 없음 | 유지 | 자동 설정 경로로 충분 |
| `automaticallyEnablesLowLightBoostWhenAvailable` | 6 | 부스트 포맷 제한(헤더) | 사용 | `CameraCaptureService.swift:5746` | 없음 | 동작 시 FPS 변화 여부는 헤더에 명시 없음 | 유지 | FPS readback 유지 |

**야간 자동 (NIGHTAUTO1027):** 0.5초마다 EV100(`log2(N²/t) − log2(ISO/100) + 적용 중인 보정`)을 계산해 EV100 ≤ 2(약 10 lux) 3회 연속이면 야간, ≥ 3(약 20 lux) 3회 연속이면 해제한다. 야간이면 +0.3 EV, 자동 노출 시간 한도를 프레임 간격까지 늘리고(FPS 유지), 사진 우선순위 `balanced`→`quality`. 수동 노출·노출 잠금·녹화 중에는 바꾸지 않는다. Multi Camera는 앞·뒤 장치별로 같은 정책, 저조도 노이즈 감소는 뒤 카메라 데이터 출력에만 켠다. 일부러 쓰지 않은 것: `globalToneMappingEnabled`(앞뒤 밝기 맞춤이 아니고, 켜면 같은 세션 사진의 still fusion이 모두 꺼짐), 영상의 `AVVideoQualityKey`(JPEG·HEIC·ProRAW 전용)와 `kVTCompressionPropertyKey_Quality`(고정 양자화로 바뀌어 비트레이트 제어가 깨짐). 10비트 HDR은 이미 `HLG_BT2020` + HEVC Main10이다.

## Depth

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `AVCaptureDepthDataOutput, activeDepthDataFormat, supportedDepthDataFormats` | 11 | Cinematic과 동시 불가(헤더) | 사용 | `CameraCaptureService.swift:4842` | 없음 | Portrait 전용 | 유지 | 이미 적용 |
| `isDepthDataDeliveryEnabled, embedsDepthDataInPhoto` | 11 | 없음 | 사용 | `CameraCaptureService.swift:5189, 8241` | 없음 | 없음 | 유지 | 이미 적용 |
| `isPortraitEffectsMatteDeliveryEnabled, embedsPortraitEffectsMatteInPhoto` | 12 | 없음 | 사용 | `CameraCaptureService.swift:5191, 8242` | 없음 | 없음 | 유지 | 이미 적용 |
| `.builtInLiDARDepthCamera, .builtInTrueDepthCamera` | 15.4 / 11 | 하드웨어별 | 사용 | `CameraCaptureService.swift:824, 9016` | 없음 | 없음 | 유지 | 이미 적용 |
| `AVCaptureDataOutputSynchronizer` | 11 | 없음 | 미사용 | - | 없음 | 없음 | 건너뜀 | 현재 경로는 개별 delegate 처리. 지연 위험 |
| `enabledSemanticSegmentationMatteTypes` | 13 | 없음 | 미사용 | - | 없음 | 처리 시간 증가 | 건너뜀 | Vision 마스크를 이미 사용 중. 중복 |
| `supportedVideoZoomRangesForDepthDataDelivery` | 17.2 | 없음 | 미사용 | - | 없음 | 없음 | 건너뜀 | 현재 범위 문제 보고 없음 |

## 사진 품질, RAW

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `supportedMaxPhotoDimensions, maxPhotoDimensions` | 16 | 24/48MP 조건(WWDC26-304) | 사용 | `CameraCaptureService.swift:6686, 1326` | 없음 | 없음 | 유지 | 이미 적용 |
| `photoQualityPrioritization, maxPhotoQualityPrioritization` | 13 | 없음 | 사용 | `CameraCaptureService.swift:5682, 8254` | 없음 | 없음 | 유지 | 이미 적용 |
| `isHighestPhotoQualitySupported` | 13 | 없음 | 사용 | `K/StillModes/StillModeFormatSelectionPolicy.swift:234` | 없음 | 없음 | 유지 | 이미 적용 |
| `isAppleProRAWSupported/Enabled, isAppleProRAWPixelFormat, availableRawPhotoPixelFormatTypes` | 14.3 | 없음 | 사용 | `CameraCaptureService.swift:5175, 8220` | 없음 | 없음 | 유지 | 이미 적용 |
| `availableRawPhotoCodecTypes, supportedRawPhotoCodecTypes(for:fileType:), AVCapturePhotoSettings.rawFileFormat` | 18 | 없음 | 미사용 | - | 없음 | RAW 코덱·용량 변경 가능 | 사용자 결정 | `idea.md` E2와 함께 결정 |
| `isVirtualDeviceFusionSupported, isAutoVirtualDeviceFusionEnabled, isContentAwareDistortionCorrection` | 13 / 14.1 | 없음 | 사용 | `CameraCaptureService.swift:8256, 5702` | 없음 | 없음 | 유지 | 이미 적용 |
| `isShutterSoundSuppressionSupported/Enabled` | 18 | 없음 | 사용 | `K/CameraHardwareKit/PhotoShutterSoundConfiguration.swift:16` | 없음 | 없음 | 유지 | 이미 적용 |
| `isLivePhotoCaptureSupported/Enabled` | 10 | 없음 | 사용 | `CameraCaptureService.swift:5183` | 없음 | 없음 | 유지 | 이미 적용 |
| `isLivePhotoAutoTrimmingEnabled, livePhotoVideoCodecType, isLivePhotoCaptureSuspended, preservesLivePhotoCaptureSuspendedOnSessionStop` | 11 / 16 | 없음 | 미사용 | - | 없음 | Live Photo 내용 변경 | 건너뜀 | 현재 기본값으로 동작. 요청 없음 |
| `AVCapturePhotoBracketSettings, maxBracketedCapturePhotoCount` | 10 | ZSL 제외(WWDC23) | 미사용 | - | **새 UI 필요** | 촬영 시간 증가 | 사용자 결정 | 브라케팅 모드는 메뉴 결정 필요 |
| `isVirtualDeviceConstituentPhotoDeliverySupported/Enabled` | 13 | ZSL 제외(WWDC23) | 미사용 | - | **새 UI 필요** | 촬영 지연 | 건너뜀 | Multi Photo는 다른 구조 |
| `previewPhotoFormat, embeddedThumbnailPhotoFormat` | 10 / 11 | 없음 | 미사용 | - | 없음 | 처리 비용 | 건너뜀 | `PHSAVE1025`가 다운샘플 썸네일을 씀 |
| `cameraCalibrationDataDeliverySupported / cameraIntrinsicMatrixDeliverySupported` | 11 | 없음 | 미사용 | - | 없음 | 메타 전달 비용 | 건너뜀 | Horizon이 보정을 요구하기 전까지 불필요 |
| `isAutoRedEyeReductionSupported` | 12 | 없음 | 미사용 | - | 없음 | 없음 | 건너뜀 | 기본 처리로 충분 |
| `Vision: VNGeneratePersonSegmentationRequest, VNDetectFaceRectanglesRequest, VNGenerateForegroundInstanceMaskRequest, VNDetectBarcodesRequest` | 15 / 11 / 17 / 11 | 없음 | 사용 | `P/CameraQualityKit/Sources/CameraMediaProcessing/CameraPersonMaskRenderer.swift:86, P/CameraLUTKit/Sources/CameraLUTRender/CameraFaceRegionDetector.swift:12, P/CameraQualityKit/Sources/CameraMediaProcessing/CameraSubjectMaskRenderer.swift:19, K/ImagePipeline/PhotoQRCodeScanner.swift:60` | 없음 | 처리 시간 | 유지 | 이미 사용 |

## 공간 촬영, 리액션 효과

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `AVCaptureMovieFileOutput.isSpatialVideoCaptureSupported/Enabled` | 18 | 포맷별 | 사용 | `K/VideoModeRuntime/VideoMovieOutputRuntime.swift:40` | 없음 | 없음 | 유지 | 이미 적용 |
| `Format.isSpatialVideoCaptureSupported` | 18 | 없음 | 사용 | `K/CameraHardwareKit/CameraDeviceFormatSnapshot.swift:328` | 없음 | 없음 | 유지 | 이미 적용 |
| `spatialCaptureDiscomfortReasons` | 18 | 없음 | 미사용 | - | **새 UI 필요** | 없음 | 사용자 결정 | 거리·조도 경고를 보이려면 UI 필요 |
| `reactionEffectsEnabled, availableReactionTypes, canPerformReactionEffects, performEffect(for:)` | 17 | A14 이상, plist `NSCameraReactionEffectsEnabled` 또는 VoIP(WWDC23) | 미사용 | - | **새 UI 필요** | **효과 중 FPS 하락 가능(WWDC23)** | 건너뜀 | CRITFL1005 충돌. 앱 목적과 거리가 멂 |
| `portraitEffectEnabled, studioLightEnabled, backgroundReplacementEnabled` | 15 / 16 / 18 | plist 또는 VoIP. FPS 범위 제한 항목 있음(헤더) | 미사용 | - | **새 UI 필요** | **FPS 제한 가능** | 건너뜀 | 시스템 효과. 앱에 맞지 않음 |

## 오디오 (공간 음향, 바람 소음, 고품질 Bluetooth)

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `isMultichannelAudioModeSupported, multichannelAudioMode (.stereo, .firstOrderAmbisonics)` | 18 | 내장 마이크에서만(헤더) | 사용 | `CaptureMicrophoneConfiguration.swift:80, CameraCaptureService.swift:8519` | 없음 | 없음 | 유지 | 이미 적용 |
| `isWindNoiseRemovalSupported/Enabled` | 18 | multichannel 모드가 None이 아닐 때만(헤더) | 사용 | `CaptureMicrophoneConfiguration.swift:81` | 없음 | 없음 | 유지 | Enhanced에서 적용 |
| `isAudioZoomSupported/Enabled` | 26.4 | 지원 시 기본 true(헤더) | 사용 | `CaptureMicrophoneConfiguration.swift:84` | 없음 | 없음 | 유지 | 이미 적용 |
| `configuresApplicationAudioSessionForBluetoothHighQualityRecording` | 26 | 없음 | 사용 | `CameraCaptureService.swift:3036, 8305` | 없음 | 없음 | 유지 | 이미 적용 |
| `AVCaptureAudioDataOutput.spatialAudioChannelLayoutTag` | 26 | FOA에서 Stereo/FOA 출력 최대 2개(헤더) | 사용 | `CameraCaptureService.swift:3033, 8504` | 없음 | 없음 | 유지 | 이미 적용 |
| `AVCaptureSpatialAudioMetadataSampleGenerator` | 26 | AVAssetWriter FOA 저장에 필요(WWDC25-251) | 미사용 | - | 없음 | APAC 트랙 추가, 용량 증가 | 사용자 결정 | writer 경로(Horizon, Live LUT)의 공간 음향 지원 범위 결정이 먼저 |
| `AVInputPickerInteraction (AVKit)` | 26 | 없음 | 미사용 | - | **새 UI 필요** | 없음 | 사용자 결정 | 마이크 선택 UI 추가. 현재 앱 UI와 중복 위험 |
| `preferredMicrophoneMode, activeMicrophoneMode` | 15 | 사용자가 시스템에서 선택 | 미사용 | - | 없음 | 없음 | 건너뜀 | 읽기 값만 필요할 때 추가 |
| `AVCaptureAudioFileOutput` | iOS 미지원 | `API_UNAVAILABLE(ios)` (헤더) | 미사용 | - | 없음 | 없음 | 건너뜀 | iOS에서 쓸 수 없음 |

## Pro Video Storage

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `AVProVideoStorage (shared, isSupported, remainingCapacity, busyReasons, openSettings(), replenishCapacity)` | 27 | 고대역 전용 사전 할당 저장소. 기기 범위는 `isSupported` 판정 | 미사용 | - | **새 UI 필요** | 용량 사전 할당. Settings 연결 필요 | 사용자 결정 | `idea.md` E7. ProRes 사용 시만 의미 |
| `AVCaptureMovieFileOutput.isProVideoStorageSupported, usesProVideoStorage` | 27 | busy면 녹화 실패(헤더) | 미사용 | - | 없음 | I/O 결정성 개선 | 사용자 결정 | 위와 묶음. 파일 위치 처리도 변경 |
| `AVAssetWriter.isProVideoStorageSupported, usesProVideoStorage` | 27 | 같음 | 미사용 | - | 없음 | 같음 | 사용자 결정 | 같음 |

## 외부 동기, 타임코드, 방송 출력

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `AVCaptureDeviceInput.activeLockedVideoFrameDuration, isLockedVideoFrameDurationSupported` | 26 | MultiCam은 1입력만. 재구성 비용(헤더) | 미사용 | - | 없음 | 프레임 간격 고정 시 FPS 일치 개선 가능 | 사용자 결정 | Spatial 등과 상호 제약. 효과 측정 전 |
| `followExternalSyncDevice(_:videoFrameDuration:delegate:), AVExternalSyncDevice` | 26 | 외부 하드웨어 필요 | 미사용 | - | 없음 | 없음 | 건너뜀 | 전용 하드웨어 사용 사례 없음 |
| `AVCaptureTimecodeGenerator, AVCaptureTimecode` | 26 | 소스 필요(프레임 카운트 또는 외부) | 미사용 | - | 없음 | 타임코드 트랙 추가 | 건너뜀 | 요청 없음 |
| `AVCaptureBroadcastVideoOutput, AVCaptureAncillaryDataEncoder` | 27 | 없음 | 미사용 | - | 없음 | 없음 | 건너뜀 | 방송 워크플로 대상 |

## Edge Light

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `Format.isEdgeLightSupported, AVCaptureDevice.isEdgeLightEnabled, isEdgeLightActive, plist `NSCameraEdgeLightEnabled`` | 26.2 | 기본은 VoIP 앱만, 그 외 plist 필요(헤더) | 미사용 | - | 없음 | 화면이 조명이 됨. UI 충돌 확인 필요 | 사용자 결정 | plist만 추가하면 사용자가 제어센터에서 켜는 기능. 메뉴 추가 없음. 뷰파인더 가림은 결정 사항 |

## Camera Control, AVCaptureEventInteraction

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `AVCaptureEventInteraction (SwiftUI `onCameraCaptureEvent`)` | 17.2 / 18 | 세션 실행 중에만 이벤트(WWDC25-253) | 사용 | `ShotGuideCameraView.swift:780` | 없음 | 없음 | 유지 | 셔터에 사용. UIKit 판은 불필요 |
| `AVCaptureEvent.shouldPlaySound, AVCaptureEvent.play(_:), AVCaptureEventSound, AVCaptureEventInteraction.defaultCaptureSoundDisabled` | 26 | AirPods 효과음(WWDC25-253) | 미사용 | - | 없음 | 없음 | 건너뜀 | `defaultSoundDisabled: false`로 시스템이 처리 |
| `secondaryAction (볼륨 업)` | 17.2 | 설정 안 하면 볼륨 업도 기본 액션(WWDC25-253) | 미사용 | - | 없음 | 동작 변경 | 건너뜀 | 현재 볼륨 업도 셔터로 동작. 추가 이득 없음 |
| `AVCaptureSession.supportsControls, canAddControl, addControl, removeControl, AVCaptureSystemZoomSlider, AVCaptureSystemExposureBiasSlider` | 18 | Camera Control 기기만(iPhone 16 이상) | 부분 사용 | `CameraCaptureService.swift:7272~7273` | 없음 | 없음 | 유지 | 추가는 했으나 delegate가 없음(다음 줄) |
| `AVCaptureSession.setControlsDelegate(_:queue:), AVCaptureSessionControlsDelegate` | 18 | **헤더: "A controls delegate must be specified for controls to become active."** (AVCaptureSession.h:393 주석) | 미사용 | 저장소 전체에 없음 | 없음 | 품질 무영향. 설정한 슬라이더가 동작하지 않을 가능성 | **UI 없이 적용** | `configureCaptureControls`가 delegate 없이 추가함. 메뉴 추가 없음. iPhone 18에서 확인 필요 |
| `AVCaptureSlider, AVCaptureIndexPicker (앱 정의 컨트롤)` | 18 | `maxControlsCount` 제한 | 미사용 | - | **새 UI 필요** | 없음 | 사용자 결정 | 렌즈·LUT 선택 등을 Camera Control에 넣는 것은 UI 결정(UIMIN1017A) |

## Locked Camera Capture

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `LockedCameraCaptureExtension, LockedCameraCaptureUIScene, LockedCameraCaptureSession` | 18 | 확장 프로그램 필요 | 사용 | `ShotGuideCaptureExtension/ShotGuideCaptureExtension.swift:6, ShotGuideCaptureExtension/LockedCameraViewFinder.swift:7` | 없음 | 없음 | 유지 | 이미 구성 |
| `LockedCameraCaptureManager.sessionContentUpdates, invalidateSessionContent(at:)` | 18 | 없음 | 사용 | `LockedCaptureImporter.swift:14, 34` | 없음 | 없음 | 유지 | 이미 구성 |
| `LockedCameraCaptureSession.openApplication(for:)` | 18 | 없음 | 미사용 | - | **새 UI 필요** | 없음 | 사용자 결정 | 잠금 화면에서 앱으로 넘어가는 버튼은 UI 결정 |
| `LockedCameraCaptureManager.beginDelayingAppearance, endDelayingAppearance` | 18 | 없음 | 미사용 | - | 없음 | 가져오기 중 첫 화면 지연 처리 | 건너뜀 | 임포트 완료 전 빈 화면 문제 보고가 없음 |

## 외부 카메라, 기타

| API | 최소 iOS | 기기 제한 | 앱 상태 | 파일:줄 | 새 UI | 품질·FPS·해상도·저장 영향 | 권고 | 이유 |
|---|---|---|---|---|---|---|---|---|
| `AVCaptureDevice.DeviceType.external, wasConnected/wasDisconnected` | 17 | USB-C 외부 카메라 | 미사용 | - | **새 UI 필요** | 선택 UI, 포맷 다양 | 사용자 결정 | 렌즈 목록에 표시 방식 결정 필요 |
| `AVCaptureExternalDisplayConfigurator` | 26 | 외부 디스플레이 | 미사용 | - | 없음 | 없음 | 건너뜀 | 수요 없음 |
| `AVCaptureDeskViewApplication, continuityCamera` | 16 | Mac·tvOS 중심 | 미사용 | - | 없음 | 없음 | 건너뜀 | iPhone 앱 범위 밖 |
| `userPreferredCamera, systemPreferredCamera` | 17 | 없음 | 미사용 | - | 없음 | 없음 | 건너뜀 | 앱이 카메라 선택을 저장 |
| `activePrimaryConstituentDevice, primaryConstituentDeviceSwitchingBehaviorForRecording` | 15 | 가상 기기 | 미사용 | - | 없음 | 녹화 중 렌즈 전환 동작 | 건너뜀 | 현재 macro 제어만 사용 K/CameraHardwareKit/CameraMacroFocusControl.swift:21 |
| `setPrimaryConstituentDeviceSwitchingBehaviorLocked(with:)` | 27 | 지원 여부 확인(헤더) | 미사용 | - | 없음 | 렌즈 고정. 줌 범위 변화 | 사용자 결정 | 사용자 렌즈 선택 정책과 연결 |
| `nominalFocalLengthIn35mmFilm` | 26 | 가상 기기·외부 카메라는 0(헤더) | 미사용 | - | 없음 | 없음 | 건너뜀 | 화각 표시는 기존 계산 유지 |
| `displayVideoZoomFactorMultiplier` | 18 | 없음 | 사용 | `CameraCaptureService.swift:670` | 없음 | 없음 | 유지 | 이미 적용 |
| `rampToVideoZoomFactor(_:withRate:), secondaryNativeResolutionZoomFactors, systemRecommendedVideoZoomRange` | 7 / 16 / 18 | 없음 | 미사용 | - | 없음 | 줌 동작 변경 | 건너뜀 | Zoom은 앱이 직접 관리. 필요 시 별도 제안 |

## UI 없이 적용할 만한 항목 (순서대로)

모두 `CRITFL1005`의 저장본 해상도·FPS·HDR·비트레이트를 낮추지 않습니다. 실기기 확인 전에는 완료로 보지 않습니다.

| 순위 | API | 내용 | 최소 iOS | 영향 |
|---|---|---|---|---|
| 1 | `AVCaptureSession.setControlsDelegate(_:queue:)` | Camera Control 시스템 슬라이더가 실제로 켜지도록 delegate 등록. 헤더가 필수라고 명시하며 앱에는 호출이 없음. iPhone 18 Pro Max에서 확인 | iOS 18 | 품질 무영향 |
| 2 | `isDeferredStartEnabled + setDeferredStartDelegate + runDeferredStartWhenNeeded` | 일반(데이터 출력 없는) 경로가 사진·무비 지연 시작을 끄고 있음. 응답성 캡처를 유지한 채 켜고 첫 프레임 뒤 작업을 배치. WWDC26-303 데모는 시작 시간이 약 절반으로 줄었다고 함(기기 미공개) | iOS 26 | 품질 무영향. 첫 셔터 확인 |
| 3 | `setPreparedPhotoSettingsArray` | Single Photo에도 적용해 첫 사진 지연 감소(`idea.md` C7, 저장 우선순위 1번) | iOS 10 | 품질 무영향 |
| 4 | `automaticallyEnablesLowLightVideoNoiseReduction` | Horizon·Live LUT 데이터 출력 연결에서 켜고 readback. Single 무비와 Multi Cam만 받는 혜택을 맞춤 | iOS 27 | 품질 개선, 전력 증가 |
| 5 | `recommendedMediaTimeScaleForAssetWriter` | AVAssetWriter 생성 12곳에 권장 시간 단위 적용 | iOS 26 | 품질 무영향 |
| 6 | `recommendedMovieMetadata(forVideoCodecType:assetWriterOutputFileType:)` | writer 저장본 메타데이터를 movie output 수준으로 맞춤 | iOS 26 | 품질 무영향 |
| 7 | `preservesDynamicHDRMetadata + PreserveDynamicHDRMetadata` | Horizon HDR writer만. 인코더 부담 감소(헤더). LUT 경로 제외 | iOS 26 | 측정 필요 |
| 8 | `allowSecondaryDegradedImage` | 앱 뷰어의 proxy 사진 중간 화질 개선 | iOS 17 | 저장본 무영향 |
| 9 | `isContinuousAutoFocusTrackingEnabled + FocusTrackedObject` | 기존 탭 초점에 피사체 추적 연결. Cinematic 제외 | iOS 27 | metadata output 비용 측정 필요 |
| 10 | `focusRectOfInterest, exposureRectOfInterest` | Horizon·Dual Aspect의 저장 영역으로 AF/AE를 제한 | iOS 26 | 동작 측정 필요 |
| 11 | `supportedExposureSignals readback + autoExposureLensApertureRateLimit` | iPhone 18 조리개 동작을 먼저 기록하고, 필요할 때 조리개 변화 속도만 조정 | iOS 27 | 측정 필요 |
| 12 | `cameraSensorOrientationCompensationEnabled` | 전면 Center Stage 카메라 사진 저장 시간 측정 후 결정(iPhone 17 이상) | iOS 26 | EXIF 회전으로 바뀜 |

## 결정이 필요한 항목

- `idea.md` 대기: E4 Apple Log, E5 ProRes RAW, E6 렌즈 얼룩 감지, E7 Pro Video Storage, E2 RAW 코덱, D8과 연결되는 `shouldMoveFile`.
- `CRITFL1005` 재확인: Multi Photo의 `isFastCapturePrioritizationEnabled = true` (`K/MultiPhotoModeRuntime/MultiPhotoCaptureService.swift:4662`). WWDC23은 연사 중 품질을 낮춘다고 설명합니다. 같은 함수에서 max를 `.balanced`로 둬서 차이는 작을 수 있으나 측정 전입니다.
- 새 UI 후보: Center Stage와 스마트 프레이밍, 앱 정의 Camera Control 컨트롤, 시네마틱 장면 경고, 외부 카메라 선택, 브라케팅.

## 확인하지 못한 것

- 실기기 동작 전부. 특히 controls delegate 없이 슬라이더가 정말 동작하지 않는지, 일반 경로에서 지연 시작을 켰을 때 첫 셔터가 어떻게 되는지는 미확인입니다.
- `developer.apple.com/documentation` 페이지는 조회하지 않았습니다. 기기 모델 제한은 헤더와 WWDC 영상 요약에 있는 것만 적었고, WebFetch 요약이므로 전사와 대조하지 않았습니다.
- 2024-10166(공간 촬영), 2024-10204(Lock Screen), 2024-10177(HDR), 2025-300(ML 비디오 효과), 2026-305(RAW Core Image), 2026-8018(Group Lab)은 영상 페이지를 조회하지 않고 헤더만 봤습니다.
- iPhone 18 Pro Max의 가변 조리개 범위와 노출 신호 지원 값. 헤더에 기기 정보가 없습니다.
- Vision은 앱이 쓰는 요청을 중심으로만 봤습니다. swiftinterface 전체를 검토하지 않았습니다.
- 심볼 검색은 이름 일치 방식입니다. 같은 이름의 다른 타입은 사용 위치를 개별 확인했지만 표에 없는 드문 심볼까지 전수 검증하지는 않았습니다.
- 줄 번호는 미커밋 작업 트리 기준입니다. 커밋 전 변경으로 바뀔 수 있습니다.
