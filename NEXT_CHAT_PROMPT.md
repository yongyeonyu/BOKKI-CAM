# ShotGuide 다음 채팅 시작 프롬프트

ShotGuide 개발을 이 저장소에서 이어서 진행해줘.

작업 인계 ID: `REL29NEXT1`

## 작업 경로

`/Users/u_mo_c/Documents/taption cam`

## 시작 시 반드시 확인

1. 저장소 루트 `AGENTS.md`를 먼저 전체 읽는다.
2. `temp.md`에서 아직 완료되지 않은 항목과 최신 상태를 확인한다. 완료 근거가 없는 항목은 삭제하거나 성공으로 표시하지 않는다.
3. `git status --short --branch`, `git rev-parse HEAD`, `git rev-parse origin/main`으로 main과 원격 동기화 여부를 확인한다.
4. 임시 브랜치를 만들지 않는다. 기존 dirty 변경이 있으면 소유 범위를 확인하고 unrelated 변경은 보존한다.
5. 실기기·Simulator·소스·빌드·TestFlight 결과를 서로 대체하지 않는다.

## 최근 구현 · MCOPT82901

- `MultiCamProcessingMode`에 `HW only`와 `SW + HW`를 추가했다.
- 기본값은 `HW only`이며 선택값은 `camera.video.multiCamProcessingMode`로 저장된다.
- 선택 변경은 기존 MultiCam graph 재구성 경로를 사용한다.
- `HW only`는 `AVCaptureMultiCamSession`의 hardware preview 경로를 유지한다.
- `SW + HW`는 같은 hardware camera input 위에 bounded Metal 최신 프레임 preview surface를 추가한다. 이는 mixed hardware/software encoder topology를 의미하지 않는다.
- Metal device를 만들 수 없으면 자동으로 다른 모드로 바꾸지 않고 unsupported 오류와 진단 이벤트를 남긴다.
- 요청/적용 processing mode, 실패 원인은 `CameraDiagnostics`에 기록한다.
- 구형 `DualCaptureVideoConfiguration` JSON에서 `processingMode`가 없으면 `HW only`로 복구한다.
- 관련 구현 파일은 `ShotGuide/CameraFeatureModels.swift`, `ShotGuide/CameraControlsView.swift`, `ShotGuide/CameraCaptureController.swift`, `ShotGuide/CameraPreview.swift`, `ShotGuide/MultiCamCaptureService.swift`, `ShotGuide/ShotGuideCameraView.swift`, `ShotGuide/Localizable.xcstrings`다.

## 현재 검증 근거

- `swift test --package-path ShotGuideCameraKit`: 59/59 통과.
- generic iOS Debug app build와 `ShotGuideUITests` `build-for-testing` 통과.
- signed Debug build 통과: `/private/tmp/REL29NEXT1-signed/Build/Products/Debug-iphoneos/ShotGuide.app`.
- `git diff --check` 통과.
- 직접 `ShotGuideTests` target build는 기존 workspace package 산출물 경로의 `CameraContracts` module resolve 문제로 실패했으므로 앱 단위 테스트 통과로 대체하지 않는다.
- iOS Simulator는 available device가 없다.

## iPhone 14 Pro 설치 상태

- CoreDevice: `C44AF739-127D-572D-AD83-417C7E879045`
- Xcode destination: `00008120-00092C3E14F0201E`
- 설치 readback: `com.taption.shotguide`, `ShotGuide 1.0.0 (34)`
- launch readback: 성공, PID `6658`
- signing: Apple Development, team `4FWG8XXYM7`
- 증거: `/private/tmp/REL29NEXT1-iphone-install.json`, `/private/tmp/REL29NEXT1-iphone-launch.json`, `/private/tmp/REL29NEXT1-iphone-processes.json`, `/private/tmp/REL29NEXT1-iphone-apps.json`

## 다음 실기기 gate

iPhone 14 Pro에서 멀티카메라 설정 메뉴를 열어 `HW only`와 `SW + HW`를 각각 선택하고, 다음을 실제 화면·진단 로그로 readback한다.

- 두 옵션이 모두 표시되고 선택값이 재실행 후에도 유지되는지
- HW preview와 SW + HW Metal surface가 실제로 표시되는지
- frame PTS/FPS, repeated frame, empty texture, missed display deadline, surface age, memory, pressure, thermal, dropped frame
- SW + HW 미지원 시 오류 안내와 기존 선택 보존 여부
- 녹화 중에는 설정 변경이 차단되고 기존 capture/recovery 경로가 유지되는지

iPad 또는 Simulator 결과를 iPhone 센서·Metal·열·성능 결과로 대체하지 않는다. 기존 MultiPhoto 후면 3센서, AF/rotation, Photos, 장시간 녹화 및 thermal gate도 별도 상태로 유지한다.

## 계속 지킬 규칙

- 새 요청에는 영문+숫자 10자리 ID를 붙이고 먼저 `temp.md`에 원인·해결·검증안을 등록한다.
- 대표님이 `ㄱㄱ` 또는 `전체 진행`이라고 하기 전에는 구현하지 않는다. 애매하면 숫자 객관식 인터뷰를 먼저 한다.
- SOL·고속 모델을 사용하지 않고, 하위 작업이 필요하면 Luna만 사용한다.
- 요청 범위 밖 UI/UX·삭제·외부 배포는 임의로 진행하지 않는다.
- 완료 항목은 실제 증거가 있을 때만 `temp.md`에서 삭제한다.
- TestFlight는 업로드·processing·`ShotGuide Internal` 연결·그룹 빌드/테스터 화면 `테스트 중` readback까지 완료해야 한다.
