# 카메라 패키지 구조

지금 유효한 소유 경계와 규칙만 적는다. 패키지 이동·검증의 날짜별 기록은 git에서 본다(`git log -- docs/camera-package-architecture.md`, 마지막 상세본 `git show 7b06dca:docs/camera-package-architecture.md`). 남은 구조 작업은 [test.md](../test.md).

## 소유 경계

앱 타깃 `ShotGuide/`는 화면·AVFoundation/Photos 어댑터·진단·저널·OS 작업 전달·조립만 맡는다. 정책과 순수 계산은 패키지에 두고 먼저 테스트한다.

| 위치 | 책임 |
|---|---|
| `Packages/CameraContracts` | 값 계약(캡처 설정, 센서 포맷, 듀얼 카메라 면·오디오 라우트, 영상 성능/품질 하한 등). 모드 패키지가 서로 참조하지 않게 하는 기준 |
| `Packages/CameraEngineKit` (`CameraEngineCore`) | 재사용 가능한 생명주기·기기 정책 |
| `Packages/CameraPreviewKit` (`CameraPreviewCore`) | 미리보기 풀·복사·처리 주기(`CameraPreviewProcessingCadence`, `CameraPreviewFrameCopyPolicy`), 표시 색 계획, Dual Aspect 방향 타임라인 |
| `Packages/CameraQualityKit` | `CameraQualityCore`(처리 품질 사다리·열/저전력 clamp·영상 색 프로파일), `CameraMediaProcessing`(메타데이터 무손실 복사, 사람 마스크·인물 조명, 지역 LUT, 오디오 writer 설정 `AudioWriterSettingsResolver`, 트랙 기하 검증 `MediaTrackGeometryValidator`, 포커스 스택 정합), `CameraQualityRender` |
| `Packages/CameraLUTKit` | `CameraLUTCore`·`CameraLUTRender`: LUT 레시피·마감·도시 목록. 원본은 이 저장소이고 BOKKI Filter는 받아 쓴다(`ENGSHARE1102`, [lut-recipe.md](lut-recipe.md)) |
| `Packages/CameraOverlayKit` (`CameraOverlayCore`) | 글자 속도·읽기 커서·취소 가능한 카운트다운 |
| `ShotGuideCameraKit/Sources/CameraModesKit` | 모드 설명자·능력 레지스트리, 단일 카메라 기기 선택·렌즈 띠·오디오·미리보기 경로·설정 정합 정책, `SingleCameraGraphPolicy`(모드→출력 계획). 정책 타깃을 조합한다 |
| `VideoModes` / `VideoModeRuntime` | 영상 포맷·해상도·FPS·손떨림 선호·인코딩 품질·줌 정책 / Time Lapse writer, 연결 회전·미러·손떨림 적용과 readback, 영상 데이터 출력 버퍼 |
| `StillModes` | 사진 포맷 선택·출력 품질 계획(`StillPhotoOutputQualityPlan`)·촬영 설정 계획·포커스 스택 계획과 실행 |
| `SingleCameraModeRuntime` / `CameraSessionRuntime` | 단일 카메라 세션 정체성·그래프 계열 교체·직렬 start/stop/reset·세 세대 보존 / 지연 시작 정책 |
| `MultiCameraModes` | 멀티카메라 지원/비용 판정, 기기 쌍 선택, Dual Aspect 소스 정책·오디오 라우트·스템 저장 계획 |
| `MultiCameraRecordingPolicy` | dual-capture writer의 저장 예산·압력·집계 비트레이트·세그먼트 프로파일 |
| `MultiCameraModeRuntime` | 센서 콜백·그래프(`MultiCameraCaptureGraphRuntime`, 비용 읽기 `resourceCostSnapshot()`), 포맷 후보 스캐너, 센서별 소유 픽셀 풀과 녹화 FIFO(`MultiCameraRecordingFrameQueue`), 실시간 합성용 하드웨어 인코더(`RealtimeHardwareVideoEncoder`) |
| `MultiCameraRuntime` | `DualCaptureRecordingCoordinator`(MultiCam·Dual Aspect 공용 writer: 동기화·오디오 스템·세그먼트·마감). `MultiCameraModes`를 import하지 않는다 |
| `DualAspectModeRuntime` | 독립 센서 Dual Aspect 그래프 |
| `MultiPhotoModeKit` / `MultiPhotoModeRuntime` | Multi Photo 기본값·예산 키·거절 캐시·시간차 정책 / 캡처 그래프·서비스·역할 결과 정책 |
| `CameraHardwareKit` | 기기 탐색(`CameraHardwareDiscovery`, 포맷 한 번 읽기), 센서 방향 레지스트리(`SensorOrientationRegistry`), 셔터음 억제 설정 |
| `SensorEngine` | Horizon Lock 모션 타임라인·롤 추정·Core Motion 소스 |
| `CameraInteractionKit` | 모드 전환 허용/지연/거절 정책 |
| `CameraUI` | PiP/HUD 기하, 가이드 배치, Creator 안내 표시, 디자인 시스템([design-system.md](design-system.md)) |
| `DeviceHealthKit` | CPU·메모리·열 스케줄링·자원 건강 판정과 기종 기능 표([device-feature-table.md](device-feature-table.md)). Apple HealthKit 아님 |
| `ImagePipeline` | 사진 후처리·QR 인식(`PhotoQRCodeScanner`)·와이드 확장 합성 등 |
| `CaptureEngine` | 캡처 엔진 재작성(ARCHHW1031). `-CaptureEngineV2`일 때만 쓰며 앱 쪽 훅은 `CaptureEngineV2Controller.swift` |
| `PanoramaModeKit`, `DualCameraEngine`, `LUTKit` 등 | 호환 목적 모듈. 파노라마 촬영 기능은 제거됐다(PANDEL1001) |

`CameraCore` 패키지 target은 `sources:`를 파일별로 나열하므로 새 파일은 `Package.swift`에도 넣는다. 앱 타깃은 파일 시스템 동기화 그룹이 아니라 새 파일마다 pbxproj를 고쳐야 하므로 새 코드는 패키지에 둔다.

의존 규칙: 모드 패키지는 다른 모드 패키지가 아니라 공유 라이브러리에 의존한다. 순환·금지 import는 `Scripts/audit_camera_package_boundaries.sh`가 검사한다. 호환용 typealias·shim은 그것을 쓰는 소비자와 동작 검증이 남아 있는 동안 둔다.

## 캡처 생명주기 불변식

- `CaptureSessionCoordinator`가 컨트롤러가 낸 그래프 전환(start/reconfigure/stop/reset)을 세대별로 직렬화하고 lease를 검증하며 준비 상태를 게시한다. 시작·재구성마다 세대가 있고, 오래된 세대는 ready/recording을 게시하지 못한다. `CameraCaptureService`는 단조 증가하는 sink 세대로 오래된 미리보기 sink 쓰기를 거부한다. 정확한 `CaptureGraphPlan`을 준비 게시까지 넘기며, 오래된 게시는 새 그래프를 멈추지 않고 버린다(`RDMODE922A`).
- 세션·연결 변경은 소유 actor 또는 직렬 세션 큐에서 한다. 메인 스레드에서 `AVCaptureSession`을 구성·시작·정지하거나 `isRunning`/`inputs`/`connections`를 읽지 않는다(`CameraCaptureController.sessionStateSnapshot` 사용).
- 녹화 시작은 추적되는 task다. 생명주기 정지가 그 task를 취소하고 기다린 뒤 자원을 리셋한다. 취소 뒤 시작을 마친 백엔드는 멈추고 부분 촬영은 버린다. 녹화 마감은 깨끗한 실행 저널을 쓰기 전에 기다린다. `markRecordingStarted`는 호출 task의 취소를 커밋 전에 확인한다(`RECST92101`).
- `CameraCaptureService.reset()`은 앱 소유 콜백·프로세서·준비된 마이크 입력을 지우고 같은 계열의 새 세션을 게시한다. 미리보기는 준비 뒤 세션 정체성·세대 계약으로 다시 붙는다. 종료 시 `deinit`이 마지막 수단으로 마이크 writer·delegate·sink를 정리하고, 정상 백그라운드는 비동기 coordinator 리셋이 모든 그래프 계열을 멈춘다.
- 미리보기·사진 연결에는 현재 회전 각도를 준다. 센서마다 방향 목표를 `CameraSensorDriver`에 게시하고(활성 sink가 아니어도), 자동 미리보기는 서비스의 센서별 목표를 우선 쓰며 뷰의 `RotationCoordinator`는 목표가 오기 전의 대체다. 명시적 회전 override가 우선한다. Horizon Lock 영상 데이터 연결은 선택 센서의 캡처 각을 쓰고, 모션 잠금 기준은 센서 장착 보정과 분리한다. 방향 규칙은 [engineering-rules.md §4A](engineering-rules.md).
- Horizon Lock은 상단 아이콘에 기기의 물리 방향을 쓰고 360 잠금을 켤 때 기기 방향 기준을 래치한다. 처리된 미리보기가 렌더 자원 없음을 보고하면 컨트롤러의 기존 복구 경로가 Horizon Lock을 끄되 녹화 정지 정책을 따른다.
- 미리보기 제출은 패널마다 GPU 명령 하나·합쳐진 최신 프레임 재그리기 하나로 제한한다. 센서 풀은 CoreVideo 할당 한도를 지키고 가득 차면 풀 밖 할당 대신 입력을 버린다(인코더 버퍼는 늦추지 않는다). 풀 포화 시 녹화 품질·프레임 순서를 지키려고 순서 있는 동기 drain을 쓰므로, 무한 과부하에서 부드러운 미리보기를 보장하지 않는다.
- Multi Camera 비디오 출력의 `alwaysDiscardsLateVideoFrames`는 그래프를 구성할 때 `false`로 정하고 켜진 세션에서 바꾸지 않는다(iPhone 11 Pro에서 녹화 시작·정지 때의 전환이 3~6초 걸려 필수 마이크가 유예를 넘겼다, `MIC1129`). 필수 마이크 유예는 두 영상이 도착한 때부터 1.5초(`DualCaptureRecordingCoordinator`).
- Multi Photo 미리보기 연결은 설정된 카메라에 라이브 미리보기 레이어나 비디오 포트가 없으면 실패한다(부분 검은 타일 그래프를 "붙음"으로 보고하지 않는다).
- Photo/Burst/Multi Photo 촬영 task는 세대 소유다. 완료는 자기 task만 지운다.
- Photos 저장은 기존 내구성 저널을 거친다. 부분 저장은 대기 artifact를 남기고, 네이티브 사진 저장 실패가 같은 원본의 두 번째 사본을 등록하지 않는다. 저널 재개와 최근 커밋 정확 ID 캐시가 중복 재생을 막고, 배치 거절 뒤 개별 재시도는 유효한 원본을 보존한다.
- `GuideStore.saveDocument`는 throwing read-modify-write다. 디코드 실패는 빈 라이브러리가 아니며 편집기는 열린 채 저장 오류를 보고한다. `LockedCaptureImporter`는 미디어 탐색·복사가 성공한 뒤에만 소스 세션을 확인 처리하고 목적지 경로는 세션 상대라 재시도가 멱등이다. 다른 데이터가 이미 있으면 충돌로 보존한다.
- 큰 통합 파일은 비공개 상태 소유를 약화시키는 기계적 분할을 하지 않고, 책임 단위로 정책·영속 연산을 뺀다.

## 기기 능력·자원 규칙

번들된 기기 표는 보수적인 초기 힌트다. 포맷, 동시 기기 집합, 인코더, 메모리, 열, 저장소, 마이크 포트는 컨트롤을 켜기 전에 런타임에 확인한다. 알 수 없는 기기는 런타임 확인만 쓴다. 네 물리 카메라가 동시에 켜진다고 가정하지 않는다. AVFoundation이 정확한 지원 집합을 알려 주지 않으면 UI가 순환·캐시 피드를 표시하고 캡처 매니페스트가 실제 위상과 PTS 차이를 남기며, 순차·혼합 촬영을 동시라고 부르지 않는다. 자원 거버너가 분석·미리보기 복잡도를 줄일 수는 있지만 사용자가 고른 FPS·해상도·비트레이트·HDR·기능은 줄이지 않는다(`CRITFL1005`, [engineering-rules.md §4](engineering-rules.md)). iOS는 CPU 코어 고정·메모리 예약·다른 앱 종료를 허용하지 않는다.

## MultiCam 처리 모드 계약 (MCOPT82901)

`MultiCamProcessingMode`는 앱 수준 미리보기 처리 선택이며 `DualEncoderTopology`와 별개다.

- `HW only`(기본): 기존 `AVCaptureMultiCamSession` 하드웨어 입력과 `AVCaptureVideoPreviewLayer` 경로. MultiCam이 켜졌다는 이유만으로 소프트웨어 합성기를 붙이지 않는다.
- `SW + HW`: 같은 하드웨어 입력에 제한된 `CameraSensorDriver` → Metal 미리보기 면을 더한다. 입력마다 가장 새 프레임을 쓰고 선택한 LUT를 적용할 수 있지만 캡처 그래프를 대체하지 않으며 인코더가 소프트웨어 배정이라고 주장하지 않는다.

값은 `camera.video.multiCamProcessingMode`에 저장되고 요청/적용 구성·진단 이벤트에 들어가며, 유휴 중 바꾸면 기존 MultiCam 그래프 재구성 경로가 돈다. `SW + HW`에서 Metal 기기를 못 만들면 명시적 미지원 오류를 내고 선택을 그대로 둔다(조용한 대체 금지). 이 필드가 없는 옛 저장 구성은 `HW only`로 읽는다. 인코더 토폴로지는 공개 API 능력 정책이 정하므로 `SW + HW` 미리보기 선택을 혼합 인코더 결과로 보고하지 않는다.

## 멀티카메라 실시간 합성

- 실시간 PiP/HUD 녹화는 공개 MultiCam 캡처 그래프·Metal/Core Image 합성·검증된 VideoToolbox 하드웨어 인코더를 쓴다(`RealtimeHardwareVideoEncoder`). 압축된 영상이 MOV writer로 바로 들어가 정지 때 두 번째 영상 인코드가 없다. 거절되면 원본 전·후면 녹화와 기존 내구성 지연 합성 계획이 남는다. 선택한 코덱·해상도·FPS·비트레이트·필요한 효과는 승인 조건이지 자동 축소 대상이 아니다.
- 실시간 LUT 합성은 `PiPRecordingPolicy`가 기종별로 켠다. 면마다 자기 worker의 `LiveLUTFrameGrader`가 그레이딩해 두 센서 파일과 합성본이 모두 룩을 받고 뷰파인더는 센서 프레임을 유지한다. 쌍 맞춤 허용은 2.5프레임(카메라 클럭이 다름). 블러·이웃 픽셀 마감이 필요한 룩, Horizon, 지역 LUT, 소프트웨어 조리개, AirPods 오디오, HDR, PiP 아닌 레이아웃, 미허용 기종, 촬영 중 합성 실패는 sidecar에서 정지 후 합성한다. 기종별 규칙은 [device-feature-table.md](device-feature-table.md).
- 원본 녹화기의 공통 소스 에포크가 실시간 영상과 대기 중인 마이크 preroll을 맞춘다. 영상 버퍼마다 실제 바이트 예약 하나가 콜백 승인·쌍 큐·대기 쌍을 거쳐 한 번 해제된다. 입력 예산은 물리 메모리 기준 64–192 MiB, 면당 12프레임 안전 한도이고 NV12는 실제 크기로 잰다. 지도·텔레메트리는 같은 호스트 시각에 게시한다. 필수 지도·미지원 색/효과/레이아웃은 명시적 지연 사유를 남긴다.
- `PiPScreenCaptureFallback`은 GPU 녹화기 사전 검사가 거절한 뒤에 쓰는 iOS 27 전용 현재 앱 ScreenCaptureKit 어댑터다. OS 선택기가 동의를 받는다. 화면 크롭의 픽셀·화면비·SDR 색·간격·전체 촬영 커버리지·선택 마이크 타임라인이 녹화 계약과 맞아야 하며, 작은 미리보기를 올려 전체 해상도 녹화라고 주장하지 않는다.

## 촬영 경로별 규칙

- Multi Photo: 미리보기 입력의 최대 15fps 스트림 예약을 still-only 입력에도 적용한다(입력 추가 시 AVFoundation이 override를 지움). 녹화 FPS·네이티브 still 해상도·품질은 낮추지 않는다. 묶음 요청은 렌즈별 준비 예약을 건너뛰고, 예산 미지원 묶음은 3 → 2+1 → 개별 역할로 센서 매핑을 완전히 유지하며 유한 재시도한다. `threeSimultaneous`/`twoPlusOne` 전략이 있고 노출 동기화는 별도로 측정한 플래그다. Multi Photo Merge(합성)는 숨김(MERGEOFF1120)이지만 코드는 남아 있어 `MultiPhotoMergeMode.isOffered`를 `true`로 되돌리면 다시 열린다.
- 사진 저장: `EncodedPhotoMetadataWriter`가 압축 픽셀을 재압축 없이 복사하며 카메라·GPS·보조 XMP/데이터를 검증하고, 지원하지 않는 메타데이터는 nil을 돌려 앱 writer가 보존하게 한다. 갱신 필드와 실제 디코드 픽셀은 엄격하다. RAW는 앱 소유, 내구성 staging·저널·file-URL Photos import·원본/처리본 배치 트랜잭션은 `CameraCaptureService`가 유지한다.
- Creator 안내: `CreatorPromptPresentation`이 단일/듀얼 기본, 명시적 배치 선택, 보완 카메라 기하, 유효 색조·어둡기를 맡는다. 테스트 포맷 복원은 Debug 전용 `SHOTGUIDE_RECORDING_ACCEPTANCE` 또는 `DEBUG`, NoPreferencePersistence, 인자 필드가 있을 때만 켜지고 일반 앱·Release 선택은 바뀌지 않는다.
- Action 미리보기 프록시(`ACTLAT1006`): 강한 녹화 손떨림 보정과 표시 지연을 분리한다. 독립 미리보기는 미리보기 크기 모드 4, 6, 레거시 1 순서를 선호하고 녹화 3/5는 유지한다(`VideoModes`의 손떨림 정책). 선택적 프록시 출력이 하드웨어에서 거절되면 프록시 없이 같은 계열로 재시도한다. 인코딩·비트레이트 정책은 바꾸지 않는다.
- 사진 QR 인식: `PhotoQRCodePayload`(웹 URL 적격·정규화·중복 제거, `CameraCore`)와 `PhotoQRCodeScanner`(Vision QR 전용, EXIF 방향, 안정된 읽기 순서, 직렬 worker, `VNRequest.cancel()` 전파, `ImagePipeline`). 앱의 `PhotoQRCodeModel`이 선택 사진 생명주기를, `PhotoQRCodeImageView`가 사용자 트리거 URL 열기/복사를 맡는다. 비활성 선행 로드 페이지는 분석하지 않는다.

## 호스트 테스트 소유

`ShotGuideTests`는 앱과 같은 Swift package product를 정적으로 다시 링크하지 않는다. Debug `BUNDLE_LOADER`는 실제 구현이 있는 `$(BUILT_PRODUCTS_DIR)/ShotGuide.app/ShotGuide.debug.dylib`, `TEST_HOST`는 실행 파일이다. Debug dylib를 끄거나 test target에 package product를 직접 되붙이면 이 계약이 깨지므로 다시 검증한다(로그의 `implemented in both` 경고 0). 독립 package 테스트 target은 그대로 둔다.

## 개인정보·진단

진단 로그에는 기기 모델, 공개 카메라 역할, 적용 포맷, 타임스탬프, 자원 압력, 상태 전환, 오류 문구, 앱이 만든 진단 내보내기 이름이 들어갈 수 있다. 촬영 미디어 바이트·경로·사용자 지정 파일명·위치 좌표·사용자 콘텐츠는 제외한다. 진단 내보내기는 사용자가 시작하며, iCloud Drive로 내보내는 것은 로컬 유한 JSONL 로그 수집과 별개다.

## 검증 경계

시뮬레이터와 패키지 테스트는 계약·상태·정책만 증명한다. 센서 가용성·초점·깊이·마이크 라우팅·방향·지속 프레임율·전력·열·저장본은 실기기 검증이 필요하다(두 실기기가 기본, `SIMRUL1003`). ASC 처리와 내부 그룹 연결은 설치·실행·터치 동작을 증명하지 않는다. 한 모드의 마이그레이션 완료 조건: (1) 앱이 조립 루트에서 패키지 product를 import, (2) 패키지가 상태 기계와 운영 캡처 어댑터를 소유, (3) 앱 로컬 중복 계약이 제거되거나 명시적 어댑터로 축소, (4) 패키지 테스트가 앱과 같은 구현을 실행, (5) 실기기에서 미리보기·촬영·방향·저장 확인.

## 목표 구조 (LITE1103, 2026-11-03)

한 번에 다시 쓰지 않고 모드별로 옮긴다. 단계마다 앱이 동작하고, 측정으로 통과한 단계만 다음으로 간다. 남은 단계(W0~W4)는 [test.md](../test.md). `CaptureEngine`은 P2(단일 카메라 사진·영상 미리보기)까지 병행 구축돼 있고 W3에서 쓸지 지울지 정한다.

```
CameraScreen (SwiftUI, 작은 뷰들)      값이 바뀌는 뷰만 다시 계산
  │  명령 ↓   ↑ 드문 상태
CameraStore (@MainActor, 화면 상태만)
  │
CaptureSession (actor 1개)            입력·출력을 선언하고 차이만 적용, 세션을 actor 밖에 내보내지 않음
  ├─ PhotoOutput / MovieOutput / MultiCamOutput / FrameOutput
FramePipeline
  ├─ 버려도 되는 경로: 미리보기, 분석   늦으면 버림, 미리보기 크기
  └─ 버리면 안 되는 경로: 녹화          복사 없음, 멈추지 않는 제한
GPUContext 1개                        큐, 텍스처 캐시, 풀 공유(기능별 command queue만 따로)
MovieWriter 1개                       모든 녹화기가 사용
JobQueue                              저장, 내보내기 (기존 저널 유지)
```

- 참고한 구조: VisionCamera, Apple AVCam(`CaptureService` actor), MetalPetal·GPUImage3(GPU 자원 공유), HaishinKit(바뀐 HUD 요소만 다시 그림). 코드는 복사하지 않는다.
- 가져오지 않는 것: 렌더 그래프·큰 라이브러리(LUT → HUD → 저장은 고정 흐름이라 함수로 충분), AVMultiCamPiP의 자동 해상도·FPS 낮춤(CRITFL1005), OBS·Open Camera(GPL이라 개념만), NextLevel·SCRecorder(큰 파일 하나 구조).
- 어떤 단계도 다음을 나쁘게 만들면 통과가 아니다: 저장본 해상도·FPS·HDR·비트레이트·품질, 원본 보존과 큐 저널 호환, 미리보기와 저장본 색 일치, 패키지 테스트와 두 실기기 저장 매트릭스.
- 잠정 목표(Release, W0 뒤 확정): 콜드 스타트→미리보기 1초 미만, LUT 준비는 미리보기와 동시, 모드 전환 중앙값 300 ms 미만, 미리보기 CPU는 Debug 기준(60초당 24.8초)의 절반 이하, iPhone 11 얼굴 LUT 미리보기 프레임 누락 없음, 가장 큰 파일 2,000줄 이하.
- 세션 운영: 여러 Claude 세션이 같은 체크아웃에서 일하고 세션별 브랜치는 없다([engineering-rules.md §1A](engineering-rules.md)). 폰 2대와 빌드 잠금은 하나씩이라 측정은 순서대로. 기능은 빼지 않고, 무게의 원인이면 보고해 사용자가 정한다.
