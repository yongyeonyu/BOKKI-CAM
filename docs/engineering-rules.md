# ShotGuide 엔지니어링 규칙 — DOCUPD2901

이 문서는 ShotGuide에서 코드를 바꾸는 모든 에이전트·사람이 따르는 규칙이다. 사용자의 현재 지시와 루트 `AGENTS.md`가 우선한다.

## 1. 요청 흐름
1. 요청마다 영숫자 10자리 ID(예: `APRFIN2801`)를 부여하고 `temp.md`에 `## ID — 제목` 섹션으로 요청·원인·해결·검증 기준을 먼저 적는다.
2. 원인은 코드와 로그로 확정한다. 추정이면 추정이라고 쓴다. 같은 접근이 두 번 실패하면 패치를 반복하지 않고 원인을 다시 분석한다.
3. 요청한 것만 바꾼다. 요청 밖의 UI/UX 변경은 먼저 알리고 승인받는다.
4. 빌드 → 설치 → (가능하면) 실기기 로그/저장본으로 확인 → 보고.
5. 실기기 통과 근거가 생긴 ID만 `temp.md`에서 지운다. `test.md`에서는 그 항목을 지우고, "현재 테스트 현황"에 날짜·기기·명령·산출물 경로를 한 줄로 남긴다.
6. 남은 일이 생기면 `test.md`의 맞는 절에 한 줄로 넣는다: 실기기·손 확인은 "실기기 테스트"(기기 태그 [11]·[18]·[손]), 기기 없이 시작할 수 있는 수정은 "코드 작업", 사용자가 정할 것은 "결정 대기", 재현 안 된 의심은 "불확실". 다른 문서에 할 일 목록을 만들지 않는다.
7. 커밋·push·브랜치·TestFlight는 사용자가 요청할 때만 한다.

## 1A. 작업 기본값 (에이전트가 매번 다시 정하지 않을 것)
- 시작: `git status -sb`, `git log --oneline -8`, `test.md`를 먼저 본다. 진행 중인 다른 세션의 변경·잠금을 건드리지 않는다.
- **세션 운영:** 여러 Claude 세션이 같은 체크아웃에서 일하고 세션별 브랜치는 없다. 다른 세션의 파일은 stage·커밋·되돌리기를 하지 않고, 자기가 바꾼 파일만 경로로 지정해 커밋한다(§12).
- 코드 리뷰 범위: 따로 정하지 않으면 마지막 `REVIEW…` 커밋 이후의 코드 커밋(빌드 번호·문서 커밋 제외). 재현·코드로 확정한 결함만 고치고, 의심은 `test.md` "불확실"로, 기기 확인이 필요한 것은 "실기기 테스트"로 보낸다.
- 수정 뒤 확인 순서: 앱 빌드(`build-for-testing`) → 바꾼 곳의 테스트 클래스만 iPhone 11 Pro에서(`run_device_unit_tests.sh … -only-testing:`) → 패키지 코드를 바꿨으면 그 패키지 `swift test`. 전체 실행은 출시 전이나 요청 때만.
- 한 기기만 연결돼 있으면 그 기기로 하고, 다른 기기는 `test.md` "실기기 테스트"에 남긴다.
- 문서: 새 날짜 문서·리뷰 문서를 만들지 않는다(§11). 명령은 `development-validation.md`, 규칙은 이 문서, 제품 결정은 `shotguide-session-protocol.md`, 남은 일은 `test.md`.
- 사용자 보고: 한국어, 결론 먼저, 실행 명령·산출물 경로·확인하지 못한 범위. 안전 검사·권한 때문에 못 한 일은 했다고 쓰지 않고 사용자가 실행할 명령을 준다.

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
- **제품 목표 — LGTIP1015A (2026-10-15): BOKKI CAM은 아이폰11에서 아주 가볍고 부드럽게 구동되는 카메라 앱을 목표로 한다.** 성능 판단의 기준 기기는 iPhone 11 Pro(A13)이며, iPhone 18 Pro Max에서는 지원 기능과 호환성을 함께 검증한다.
- 기능 추가와 구조 변경은 기본 미리보기의 연속성·터치 반응·모드 전환·녹화/저장 안정성을 우선한다. 단순한 코드 정리나 상위 기종의 실행 성공을 아이폰11 성능 개선으로 보고하지 않는다.
- 가능한 기본 촬영 경로는 native/하드웨어 경로를 유지한다. SW 심도·LUT·분석 오버레이·오디오 부가 처리 등은 선택한 기능에 필요한 연산만 실행하며, 사용하지 않는 기능의 분석·센서 구독·타이머·디코딩·렌더 작업은 중지한다. 기존 사용자 설정을 임의로 끄거나 초기화하지 않는다.
- 촬영 화면이 비활성화되면 화면용 미리보기·분석·위젯 갱신·폴링을 중지한다. 진행 중인 저장과 기존 처리 큐의 작업·자료는 보존하며 앱 생명주기 정책에 따라 안전하게 마무리하거나 재개 가능하게 대기시킨다.
- 성능 변경은 동일한 장면·설정·전원/발열 조건의 아이폰11 전후 비교로 확인한다. 선택 FPS의 프레임 간격/드롭, 미리보기·조작 지연(중앙값/p95), 모드 전환 시간, CPU/GPU 부하·메모리·발열 및 저장 완료 시간을 기록한다. 측정하지 않은 항목은 대기로 남긴다. 아래 CRITFL1005의 선택 품질/기능 보존 규칙은 그대로 적용한다.
- 프레임 콜백(30~60Hz)에서 `@Published` 값을 바꾸지 않는다. 필요한 값만 별도 `ObservableObject`로 분리하거나 10Hz 이하로 스로틀한다(FOCMNU2801 `CinematicSubjectStore` 참고).
- 메인 액터에서 `AVCaptureSession` 구성·`startRunning`·`stopRunning`·파일 IO를 하지 않는다.
- 곧 버릴 세션 그래프에 연결·출력을 추가하지 않는다. 모드 전환은 "필요한 변경만"(같은 그래프면 warm reconfigure, 다른 그래프면 먼저 stop).
- `beginConfiguration/commitConfiguration`은 전환 한 번에 한 번으로 묶는다.
- 진단 로그는 이벤트별 상태 변화 시점에만 남긴다. 프레임 단위 이벤트는 샘플링(초당 1회 이하)한다.
- 모드 전환(11 Pro, 요청→ready 중앙값): 회귀선은 같은 그래프 ≤ 0.82s, 그래프 교차 ≤ 1.39s(UXOPT09 실측 0.746·1.260 + 10%, 넘으면 회귀). 목표는 같은 그래프 ≤ 0.60s, 교차 ≤ 1.00s. 처음 정한 0.35/0.6s는 측정 없이 정한 값이라 쓰지 않는다. 측정은 진단 로그 `camera_mode_change_requested` → `camera_start_ready`/`*_warm_reconfiguration_ready`의 `log_host_seconds` 차이.
- 백그라운드 처리 큐는 촬영·녹화 중 양보(낮은 QoS 또는 일시 정지)하고, 진행률 기록은 디스크에 틱마다 쓰지 않는다.
- `PHSAVE1025`: 사진의 Photos 커밋(`performChanges` + ID 확인)은 셔터 임계 구역 밖에서 실행한다. 셔터는 인코딩된 payload가 디스크에 원자적으로 기록되고 저널이 남은 시점(=`stagePhotoToLibrary` 반환)까지만 기다린다. 커밋은 셔터 해제 후 백그라운드에서 수행하고, 실패는 사진 유실이 아니라 지연으로 다룬다(payload·저널이 남아 있으므로 `resumeAuthorizedPhotoLibraryRecovery`가 재개). `savedToPhotos=true`는 커밋 완료 시점에만 게시하여 "셔터 → 자산 확인" 지표의 의미를 유지한다. 썸네일은 full-resolution 디코드가 아니라 다운샘플로 만든다. 이 규칙은 해상도·코덱·`photoQualityPrioritization`을 낮추라는 뜻이 아니다(CRITFL1005).
- `RECSP1015A`: 녹화 시작·종료 입력을 일반 처리 busy gate로 버리지 않는다. 종료/시작 취소를 우선하고, 명시적인 다음 녹화 요청은 정상 파일 마감 뒤 한 번만 실행한다. 썸네일 생성·앨범 저장·선택 효과 처리 완료를 다음 촬영 가능 시점과 구분한다. 화면 비활성화 시 종료는 허용하되 새 촬영/재시작을 만들지 않으며, 파일 마감 실패는 원본/복구 데이터와 실제 오류를 보존하고 미리보기를 복구한다. 버튼 상태 변화·첫 기록 프레임·파일 마감·Photos 완료를 각각 측정한다.
- `CRITFL1005`: 발열 `nominal/fair/serious`, 저전력 모드, 메모리 `warning`, 높은 처리 부하에서는 사용자가 선택한 기능·해상도·FPS·HDR·화질을 자동 축소하거나 생략하지 않는다. 버퍼·캐시·동시 작업 수·CPU/GPU 경로·처리 순서만 조절하여 완료를 이어간다. 발열 또는 메모리 `critical`에서는 녹화 안전 종료와 처리 대기를 적용한다. 실제 하드웨어/API 미지원·권한 거부·파일 IO 오류는 별도 원인으로 기록하며 성공으로 처리하지 않는다.
- 듀얼 원본과 PIP의 기본 bitrate planner는 선택 품질의 요청률을 그대로 적용한다. 고정 aggregate 상한 또는 초기 write throughput 추정으로 선제 축소하지 않는다. 저장소 추정/불명확한 throughput/writer backpressure는 noncritical에서 관찰만 하고, 감소 단계는 fresh thermal/memory critical에서만 허용한다. critical 해제 시 다음 관찰에서 감소 상태를 복구한다. 요청·적용 bitrate와 원인을 각각 진단에 남긴다.

## 4A. 카메라 방향·손전등·오디오 경로 규칙
- **회전 방향이 경로마다 다르다.** 미리보기는 Core Image로 돌려 캡처 각과 반대 방향이다. 파일은 트랙 변환이라 캡처 각 방향이다. 한 값을 두 곳에 같이 쓰면 안 된다(DALAND1108).
- **Dual Aspect 미리보기:** 모든 칸이 `360 − 세로일 때의 캡처 각`을 쓰고 폰을 돌려도 유지한다. 가로에서는 칸 모양만 바뀐다. **파일:** 들고 있는 방향의 캡처 각을 쓴다.
- **Multi Camera 수평 보정본:** 연결이 이미 돌린 버퍼를 그리므로 원본 writer와 같은 나머지 회전(`target − applied`)을 쓴다. 전체 캡처 각을 쓰면 연결 회전이 있는 iPhone 18 전면만 90° 어긋난다(MCHZROT1108).
- **방향 판정은 보는 사람 기준이다.** 스크린샷은 세로 래스터로 나오므로, 컨트롤 글자가 똑바로 서도록 돌린 뒤 판단한다. 저장본은 기기에서 받아 프레임을 뽑아 본다(`development-validation.md`). 세로 래스터 그대로 보고 맞다고 판단해 두 번 틀렸다.
- **손전등은 세션이 준비된 뒤에 켠다.** 세션 설정 도중에 켜면 commit에서 꺼지며 깜빡인다. 콜드 스타트는 미리보기 연결이 끝난 뒤 iOS가 앱 호출 없이 끄므로 700 ms 기다린다. 재구성·녹화 시작 뒤에는 저장값을 다시 적용한다(TORCHKEEP1108). 서비스 선택은 모드가 아니라 실행 중인 그래프 기준이다.
- **사진 계열 모드는 손전등 값으로 LED를 켜지 않는다.** 번개 아이콘이 플래시 상태만 보여 주기 때문이다. Multi Photo는 플래시 On일 때만 렌즈 묶음마다 세션이 뜬 뒤 LED를 켠다(MPTORCH1108).
- **메인 스레드에서 `AVAudioSession` 값을 읽지 않는다.** 경로 전환 중에는 전환이 끝날 때까지 동기 XPC로 기다린다. 진단 로그용 읽기도 포함되며, 경로 변경 알림은 메인 스레드로 올 수 있다(AIRSTALL1108).
- **쓰기 입력 채널 수와 원본 채널 수를 맞춘다.** AirPods 연결 시 3채널 입력이 2채널 AAC에 들어가 쓰기가 실패했다(-11800/-12780). 수평 보정본은 앞 채널만 남겨 기록한다(HZAUD1108).

## 4B. 잡을 수 없는 ObjC 예외 — 호출 전에 검증한다
Swift `try`/`catch`로 못 잡고 앱이 바로 죽는 예외는 호출 전에 입력을 검증한다.
- `AVAssetWriterInput(mediaType:outputSettings:)`: 먼저 `writer.canApply(outputSettings:forMediaType:)`로 확인하고 거절되면 그 트랙 없이 쓴다. 오디오는 `AudioWriterSettingsResolver`(`CameraMediaProcessing`)가 채널 수·`AVChannelLayoutKey`까지 맞춘다(AIRCRASH1018A). ProRes는 압축 속성 키를 받지 않으므로 넣지 않는다(PRORESINT1121).
- `AVCaptureDevice.temperatureAndTintValues(for:)`: 게인이 `1...device.maxWhiteBalanceGain` 안일 때만 호출한다. 캡처 그래프 사이에서 기기가 범위 밖 값을 보고할 수 있다(WBGAIN1121).
- 새 writer·변환 호출을 추가할 때 같은 종류의 검증이 있는지 먼저 본다.

## 5. 코드 구조
- 앱 타깃(`ShotGuide/`)은 화면과 조립만, 정책·계산·순수 로직은 `ShotGuideCameraKit/Sources/<Module>`에 둔다. 새 정책은 먼저 패키지에 만들고 테스트한다.
- 모드 목록의 기준은 `CameraCapability.availableModes`(CameraContracts) + `standardDescriptors`(CameraModePolicyRegistry). 모드를 빼거나 넣을 때 둘 다 바꾼다.
- 한 파일에 새 책임을 붙이기 전에 기존 모듈에 맞는 자리가 있는지 찾는다. 2,000줄 넘는 파일(2026-11-21 기준 `ShotGuideCameraKit/Sources/MultiCameraRuntime/DualCaptureRecordingCoordinator.swift` 2,004줄 하나이고 그다음은 1,900줄 안팎)에는 새 기능을 직접 늘리지 않고 확장 파일이나 패키지로 뺀다(LITE1103 목표는 가장 큰 파일 2,000줄 이하). 구조는 [camera-package-architecture.md](camera-package-architecture.md).
- `CameraCore` 패키지 target은 `sources:`를 파일별로 나열한다. 새 파일은 `Package.swift`에도 넣는다. 앱 타깃은 동기화 그룹이 아니라 새 파일마다 pbxproj를 고쳐야 하므로 새 코드는 패키지에 둔다.
- 주석에는 요청 ID를 남긴다(`// APRFIN2801: …`). 디버그용 임시 코드·AI 설명용 래퍼를 남기지 않는다.

## 6. 빌드·임시 파일·기기 잠금 (동시에 두 개 금지)
1. 임시 파일, 빌드 산출물(DerivedData, SPM `.build`·scratch), 시뮬레이터 파일은 외장 디스크 `/Volumes/외장형HDD/dev-scratch/<프로젝트>/`(이 저장소는 `BOKKI-Cam`)에 둔다. 내장 디스크(`/private/tmp`, `~/Library/Developer/Xcode/DerivedData`)에 새로 만들지 않는다. 대화용 메모·스크립트는 세션 scratchpad에 둔다.
2. 외장 디스크는 exFAT라 서명이 깨진다. 서명된 빌드(기기 설치·TestFlight)는 `/Volumes/외장형HDD/dev-scratch/BOKKI-Cam/BOKKICamWork.sparseimage`(HFS+)를 `hdiutil attach -nobrowse`로 `/Volumes/BOKKICamWork`에 마운트해 그 안에서 만든다: DerivedData `/Volumes/BOKKICamWork/dd`, SPM `/Volumes/BOKKICamWork/spm`, 로그 `/Volumes/BOKKICamWork/logs/<이름>.log`. 내릴 때는 `hdiutil detach /Volumes/BOKKICamWork`만 쓰고 `-force`는 쓰지 않는다. 안 내려가면 `lsof /Volumes/BOKKICamWork`로 잡고 있는 프로세스(CoreDeviceService, 남은 `log stream` 등)를 찾아 정리한 뒤 다시 한다.
3. 다 쓰면 지운다(이번 용도에 만든 것만). 다른 세션의 폴더·이미지, 실기기 산출물, 배포 archive·dSYM은 지우지 않는다.
   - `SCRATCHDIR1118`: 작업마다 `/Volumes/BOKKICamWork/tmp/<요청ID>/`(단위 테스트 DerivedData, 받은 로그·저장본 사본 등)를 만들고 끝나면 이 폴더만 지운다. `/Volumes/<볼륨>/<폴더>`처럼 볼륨 최상위 폴더는 Claude Code 안전 검사가 `rm -rf`를 막으므로 작업 폴더로 쓰지 않는다(11/18 `unit-dd`·`dd` 정리를 사용자가 직접 해야 했음).
   - 공용으로 다시 쓰는 것: `/Volumes/BOKKICamWork/dd`(앱 DerivedData), `/Volumes/BOKKICamWork/spm`(패키지 캐시), `/Volumes/BOKKICamWork/logs/`(빌드 로그, 이름에 요청 ID). 로그는 보고에 쓴 뒤 그 작업 것만 지운다.
4. 빌드는 `lockf -t 900 /tmp/bokki-build.lock xcodebuild …`로 한 번에 하나만 돌린다. 성공 판정은 로그의 `** BUILD SUCCEEDED **`.
5. 실기기 실행 전 기기 잠금 폴더 `/tmp/bokki-device-<UDID>.lock`을 `mkdir`로 잡고, 끝나면 자기 잠금만 지운다. 다른 세션의 잠금은 오래돼 보여도 지우지 않고 묻는다. 같은 경로를 `lockf`로 잡지 않는다(폴더라서 스크립트가 30분 기다리다 멈춘다).
6. Release·TestFlight 빌드는 커밋된 코드만 있는 깨끗한 git worktree에서 만든다. 다른 작업이 진행 중인 체크아웃에서 만들지 않는다.
7. 명령(빌드 명령 전체, UDID, 프로브 인자)은 [development-validation.md](development-validation.md). 이 절의 규칙이 잠금·스크래치의 유일한 기준이다. 호스트 메모리가 부족하면(≤4GB) 전체 테스트 대신 대상 테스트, 병렬 서브에이전트·빌드 축소.

## 7. 파일·문자열
- `Localizable.xcstrings`는 텍스트로만 편집한다. JSON 재직렬화 금지(파일 전체 포맷이 바뀜).
- 비밀키·토큰·기기 UDID 외 개인정보를 문서/Git에 넣지 않는다.

## 8. 진단 로그 읽기
- `devicectl device copy from`은 약 9 MB를 넘는 파일에서 중간에 끊긴다(6 MB, 5 MB에서 멈춘 기록도 있음). 진단 로그 전체(`Diagnostics/camera-latest.jsonl`, 최대 32 MB)를 복사하지 말고, 앱을 `-ShotGuideUITestPerformance -ShotGuideUITestLogTail`로 따로 실행해 `Documents/SAVEHW1101/log-tail.jsonl`(마지막 4 MB)을 받는다. 프로브와 같이 주면 프로브가 돌지 않는다. 받은 파일은 외장 디스크 scratch에 둔다.
- 복사는 앱을 종료한 뒤 한다(실행 중이면 0바이트가 자주 나옴). 촬영 저장이 끝나기 전에는 종료하지 않는다.
- 줄마다 `json.loads`, 깨진 줄은 건너뛴다. `timestamp`는 UTC(KST=+9), 간격 측정은 `fields.log_host_seconds`.

## 9. 서브에이전트
- 독립·병렬로 이득이 있을 때만 쓴다. 읽기 전용 리뷰는 보고서 파일 하나만 쓰게 한다.
- 같은 파일 동시 편집·병렬 Xcode 빌드 금지. 멈춘/취소된 작업은 재시도하지 않고, 부작용(파일 변경)을 먼저 확인한다.

## 10. 실기기 기본·시뮬레이터 사전 확인과 폐기 — SIMRUL1003
- 앱 기능·UI·카메라·센서·녹음·저장·성능 검증은 **iPhone 11 Pro와 iPhone 18 Pro Max 두 실기기**를 기본으로 한다. 같은 변경의 지원 범위를 두 기기에서 확인하고 기기·OS·요청값/적용값·결과를 각각 기록한다. 호스트 순수 로직 테스트는 보조 근거이며 실기기 기능 통과를 대신하지 않는다.
- 한 기기가 연결되지 않거나 잠겨 있으면 가능한 다른 실기기 작업을 진행하고 미실행 범위는 대기로 기록한다. 이를 시뮬레이터 자동 생성의 사유로 쓰지 않는다. 사용자가 테스트를 중단한 동안에는 실기기·시뮬레이터 모두 다시 실행하지 않는다.
- 시뮬레이터가 꼭 필요하면 **생성하기 전에 사용자에게 확인을 요청하고 명시적 승인을 기다린다**. runtime 다운로드·설치에도 같은 기준을 적용한다. 용도, 기기/OS, 실기기로 확인하기 어려운 이유, 예상 추가 용량과 정리 범위를 함께 알린다. 현재 여유 공간을 확인하고 필요한 최소 기기/runtime만 준비한다. 기존 runtime을 사용하더라도 새 기기 생성은 사전 확인 대상이다.
- 승인 범위는 그 용도 한 번이다. 이전 테스트의 승인이나 일반적인 개발·테스트 지시를 다음 시뮬레이터 생성 승인으로 간주하지 않는다. 자동화 스크립트·서브에이전트·재시도도 이 기준을 따른다.
- **용도가 끝나면 다음 작업으로 넘어가기 전에 폐기한다.** 테스트 성공/실패와 무관하게 결과·실행 명령·기기/runtime ID·필요한 비교 수치와 실패 원인 요약을 `test.md`에 남기고, 사용한 임시 기기를 종료·삭제한다. 이번에 추가한 runtime/다운로드 파일과 해당 용도의 simulator build product·runner·cache·xcresult·export 첨부·스크린샷·로그도 정리한다. 실패 조사에 아직 필요한 산출물은 그 용도가 진행 중인 것으로 기록하고, 조사 종료 시 정리한다.
- 삭제는 생성 기록과 플랫폼/소유 범위를 대조한 정확한 경로·기기/runtime ID로 한다. 공용 환경에 `simctl delete all`이나 전체 DerivedData 삭제를 사용하지 않는다. Xcode 앱/SDK 도구체인, 다른 작업의 공유 runtime, 사용자 원본, 앱/테스트 소스, 실기기 검증 산출물, Release archive·IPA·dSYM은 보존한다. 공유 여부가 불명확하면 임의로 삭제하지 말고 정리 대상을 확인한다.
- 정리 후 해당 임시 기기/runtime·생성 파일이 사라졌는지와 확보 용량을 readback해 `test.md`에 기록한다. 다시 필요해지면 새로 사전 확인을 받는다. 시뮬레이터 용도는 폐기 확인까지 끝나야 완료로 보고한다.

- **실기기 테스트 실행 방식 — DEVCTL1030**: 기본은 `xcrun devicectl device process launch --terminate-existing --device <UDID> com.taption.shotguide -- <런치 인자>`로 앱 내장 프로브(Debug `SHOTGUIDE_RECORDING_ACCEPTANCE`)를 직접 실행하고 결과는 앱 `Documents`에서 `devicectl device copy from`으로 받는 것이다. 화면은 `devicectl device capture screenshot --device <UDID> --destination <파일>.png`(`--output`이 아니다). 런치 인자·결과 폴더·예시는 [development-validation.md](development-validation.md). XCUITest는 "Timed out while enabling automation mode"가 반복되므로 devicectl로 할 수 없는 UI 조작에만 쓰고 그 이유를 보고에 적는다.

## 11. 리뷰·패키지·비용 관리 — RELPKG1005
- 독립 범위를 나눠 리뷰하되 확정 결함은 재현으로 확인한다. 리뷰의 추정·오탐·실행 대기를 기록하고, 후보를 실제 성능 개선으로 보고하지 않는다.
- 순수 정책은 기존 platform-neutral 패키지로 분리한다. 같은 로직의 앱/패키지 사본이나 새 의존 계층을 만들지 않는다. 한 요청의 구조 변경은 책임 단위 최대10개로 제한한다.
- 비용 최적화는 취소된 작업 중지·한정 버퍼 재사용·정확한 실패 cache·불필요한 복사/디스크 기록·빌드 중복 제거로 진행한다. 포맷·해상도·FPS·HDR·비트레이트·기능 축소로 대신하지 않는다.
- source hash가 같은 유효한 검증은 재사용하고 변경/실패 범위만 다시 검사한다. 테스트 전체 성공은 별도 Photos/UI 수락의 성공을 뜻하지 않는다.
- 완료·통과한 기록은 문서에서 지우고 남은 항목만 `test.md`에 둔다(DOCCUT1102, DOCTEST1118). 이력은 git으로 본다. 완료 ID만 temp에서 제거한다.
- 날짜 붙은 리뷰·점검·결정 문서를 따로 만들지 않는다. 남은 항목은 `test.md`에 한 줄씩(줄 앞에 출처 ID), 사용자가 정한 제품 규칙은 그 주제 문서(`shotguide-session-protocol.md`, `device-feature-table.md`, 이 문서)에 넣는다.

## 12. 커밋
- 제목: `<요청ID>: <무엇이 어떻게 바뀌었나>` 한 줄(영어, 현재형, 예: `HZSYNC1117: Horizon Lock rotates each frame by the roll at its capture time`). 여러 ID면 `A/B: …`. TestFlight 빌드 번호 올림은 `Build N (TestFlight)` 단독 커밋.
- 본문: 원인과 바뀐 동작을 `-` 목록으로, 마지막에 `Tests: <기기> <범위> <통과>/<실패>`(예: `Tests: iPhone 11 Pro HorizonLockTests 56/0, package 187/187`). 돌리지 않은 테스트는 적지 않는다.
- 코드와 그 코드의 문서 갱신은 같은 커밋에 넣어도 된다. 다른 요청의 변경을 섞지 않는다.
- 커밋 전 `git status --short`로 다른 세션의 미커밋 파일이 섞이지 않았는지 본다. 같은 체크아웃을 여러 세션이 쓰므로 `git add -A`·`git commit -a`를 쓰지 않고 자기 파일만 경로로 지정한다(`git commit <경로…>`). `build/`는 git에서 빠져 있다.
- 이전 Photos 삭제/녹화가 진행 중인 기기는 종료·재설치·중복 요청하지 않는다. 기존 작업의 완료 readback 후에만 후속 검증을 시작한다.
