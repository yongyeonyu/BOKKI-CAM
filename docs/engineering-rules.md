# ShotGuide 엔지니어링 규칙 — DOCUPD2901

이 문서는 ShotGuide에서 코드를 바꾸는 모든 에이전트·사람이 따르는 규칙이다. 사용자의 현재 지시와 루트 `AGENTS.md`가 우선한다.

## 1. 요청 흐름
1. 요청마다 영숫자 10자리 ID(예: `APRFIN2801`)를 부여하고 `temp.md`에 `## ID — 제목` 섹션으로 요청·원인·해결·검증 기준을 먼저 적는다.
2. 원인은 코드와 로그로 확정한다. 추정이면 추정이라고 쓴다. 같은 접근이 두 번 실패하면 패치를 반복하지 않고 원인을 다시 분석한다.
3. 요청한 것만 바꾼다. 요청 밖의 UI/UX 변경은 먼저 알리고 승인받는다.
4. 빌드 → 설치 → (가능하면) 실기기 로그/저장본으로 확인 → 보고.
5. 실기기 통과 근거가 생긴 ID만 `temp.md`에서 지우고 `test.md`에 날짜·기기·근거·명령·산출물 경로를 남긴다.
6. 커밋·push·브랜치·TestFlight는 사용자가 요청할 때만 한다.

## 2. 완료의 정의
| 단계 | 의미 | 완료로 부를 수 있나 |
|---|---|---|
| BUILD SUCCEEDED | 컴파일됨 | 아니오 |
| 설치·실행 | 기기에서 뜸 | 아니오 |
| 진단 로그 확인 | 요청값→적용값이 기기에서 기록됨 | 동작 근거 (UI/화질은 별도) |
| 저장본 확인 | Photos 사본의 방향·해상도·FPS·오디오·픽셀 | 저장 기능 완료 |
| 사용자 확인 | 대표님이 화면에서 확인 | 화면 기능 완료 |

설치 성공, 화면 녹화, 프리뷰 연결 각도만으로 저장 기능을 통과시키지 않는다.

## 3. SDK 계약
- 새 API·파라미터는 SDK 헤더에서 확인한다: `$(xcrun --sdk iphoneos --show-sdk-path)/System/Library/Frameworks/<FW>.framework/Headers`. 추측으로 쓰지 않는다.
- 배포 타깃은 iOS 26.0. iOS 27 API는 `#available(iOS 27, *)` 안에서만 쓴다.
- 기기 능력(렌즈 배율, 조리개 범위, 포맷)은 하드코딩하지 않고 `AVCaptureDevice`/`activeFormat`에서 읽는다. 예: 물리 렌즈 배율 = `minAvailableVideoZoomFactor × displayVideoZoomFactorMultiplier`(ZMPHYS2801).

## 4. 성능 규칙 (A13 / iPhone 11 Pro 기준)
- 프레임 콜백(30~60Hz)에서 `@Published` 값을 바꾸지 않는다. 필요한 값만 별도 `ObservableObject`로 분리하거나 10Hz 이하로 스로틀한다(FOCMNU2801 `CinematicSubjectStore` 참고).
- 메인 액터에서 `AVCaptureSession` 구성·`startRunning`·`stopRunning`·파일 IO를 하지 않는다.
- 곧 버릴 세션 그래프에 연결·출력을 추가하지 않는다. 모드 전환은 "필요한 변경만"(같은 그래프면 warm reconfigure, 다른 그래프면 먼저 stop).
- `beginConfiguration/commitConfiguration`은 전환 한 번에 한 번으로 묶는다.
- 진단 로그는 이벤트별 상태 변화 시점에만 남긴다. 프레임 단위 이벤트는 샘플링(초당 1회 이하)한다.
- 모드 전환 목표(11 Pro, 요청→ready 중앙값): 같은 그래프 ≤ 0.35s, 그래프 교차 ≤ 0.6s. 측정은 진단 로그 `camera_mode_change_requested` → `camera_start_ready`/`*_warm_reconfiguration_ready`의 `log_host_seconds` 차이.
- 백그라운드 처리 큐는 촬영·녹화 중 양보(낮은 QoS 또는 일시 정지)하고, 진행률 기록은 디스크에 틱마다 쓰지 않는다.

## 5. 코드 구조
- 앱 타깃(`ShotGuide/`)은 화면과 조립만, 정책·계산·순수 로직은 `ShotGuideCameraKit/Sources/<Module>`에 둔다. 새 정책은 먼저 패키지에 만들고 테스트한다.
- 모드 목록의 기준은 `CameraCapability.availableModes`(CameraContracts) + `standardDescriptors`(CameraModePolicyRegistry). 모드를 빼거나 넣을 때 둘 다 바꾼다.
- 한 파일에 새 책임을 붙이기 전에 기존 모듈에 맞는 자리가 있는지 찾는다. 1만 줄 이상 파일(CameraCaptureController)에는 새 기능을 직접 늘리지 않고 확장 파일이나 패키지로 뺀다.
- 주석에는 요청 ID를 남긴다(`// APRFIN2801: …`). 디버그용 임시 코드·AI 설명용 래퍼를 남기지 않는다.

## 6. 빌드·설치 (동시에 두 개 금지)
- DerivedData는 하나만 재사용: `/private/tmp/HZBLK92301-device-derived`. 새 경로를 만들지 않는다(전체 재빌드·디스크 낭비).
- 빌드 전에 `pgrep -fl "xcodebuild.*HZBLK92301"`로 실행 중인 빌드가 없는지 확인한다.
- 로그는 `/private/tmp/SG2801-devlogs/<이름>.log`. 성공 판정은 로그의 `** BUILD SUCCEEDED **`.
- 명령은 [development-validation.md](development-validation.md).
- 호스트 메모리가 부족하면(≤4GB) 전체 테스트 대신 대상 테스트, 병렬 서브에이전트·빌드 축소.

## 7. 파일·문자열
- `Localizable.xcstrings`는 텍스트로만 편집한다. JSON 재직렬화 금지(파일 전체 포맷이 바뀜).
- 비밀키·토큰·기기 UDID 외 개인정보를 문서/Git에 넣지 않는다.

## 8. 진단 로그 읽기
- 복사: `xcrun devicectl device copy from --device <UDID> --domain-type appDataContainer --domain-identifier com.taption.shotguide --source "Library/Application Support/ShotGuide/Diagnostics/camera-latest.jsonl" --destination /private/tmp/SG2801-devlogs/<name>.jsonl`. 20,000,000바이트면 잘린 것이므로 다시 복사.
- 줄마다 `json.loads`, 깨진 줄은 건너뛴다. `timestamp`는 UTC(KST=+9), 간격 측정은 `fields.log_host_seconds`.

## 9. 서브에이전트
- 독립·병렬로 이득이 있을 때만 쓴다. 읽기 전용 리뷰는 보고서 파일 하나만 쓰게 한다.
- 같은 파일 동시 편집·병렬 Xcode 빌드 금지. 멈춘/취소된 작업은 재시도하지 않고, 부작용(파일 변경)을 먼저 확인한다.
