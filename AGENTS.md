# BOKKI CAM 작업 규칙

읽는 순서: 이 파일(꼭 지킬 규칙) → 루트 `test.md`(남은 작업·실기기 테스트·현재 테스트 현황) → 필요한 주제 문서(목록 `docs/README.md`).

## 어디에 무엇이 있나
- 구현 `ShotGuide/`(화면·조립), 정책·순수 로직 `ShotGuideCameraKit/`·`Packages/`, 테스트 `ShotGuideTests/`.
- `DOCTEST1118`: 남은 작업·실기기 테스트·결정 대기·테스트 현황은 **`test.md` 한 곳**에 둔다. 끝나고 검증된 항목은 지우고 이력은 git으로 본다(`1903d9a`, `5a5ab11`, 문서 통합 직전 `e3ea6e4`, 옛 `docs/backlog.md`는 `357e420`).
- `DOCUPD2901`: 코드 변경 규칙(요청 흐름·완료 정의·성능·구조·빌드·커밋)은 `docs/engineering-rules.md`, 명령은 `docs/development-validation.md`, 제품 결정은 `docs/shotguide-session-protocol.md`, 기종별 기능은 `docs/device-feature-table.md`.

## 꼭 지킬 규칙
- `SEP0926A01`: 이 프로젝트 채팅은 ShotGuide(BOKKI CAM) 전용이다. TaptionPlan의 구현·빌드·Git·배포·정리는 그 채팅에서 한다. 경계와 인계 기준은 `docs/shotguide-session-protocol.md`.
- `UIMIN1017A`: 메뉴·설정 항목·컨트롤을 요청 없이 추가하지 않는다. 같은 기능을 두 곳에서 조작하는 중복 UI를 만들지 않는다. 새 컨트롤이 필요해 보이면 보고에서 제안하고 사용자가 정한다. UI는 최소·단순이 기본이다.
- `MCOPT82901`: 멀티카메라 처리 모드는 `HW only`가 기본이다. `SW + HW`는 같은 하드웨어 입력 위에 소프트웨어 미리보기 합성을 명시적으로 고른 경우에만 쓴다. 두 모드의 선택·실제 적용·미지원 사유·실기기 결과를 따로 기록한다.
- `LUTNOCN1031`: LUT 이름은 모두 도시 이름이고, 중국 도시(홍콩·마카오 포함)는 쓰지 않는다. LUT를 추가하거나 이름을 바꿀 때 확인한다.
- `ENGSHARE1102`: 필터 엔진(`Packages/CameraLUTKit`, 큐브 `ShotGuide/LUTs`)의 원본은 이 저장소다. BOKKI Filter는 받아 쓰기만 한다. 엔진의 공개 API를 바꾸면 Filter 빌드도 함께 확인한다.
- 완료 판정: build/install만으로 실기기 기능을 통과시키지 않는다(단계는 `docs/engineering-rules.md` §2). 완료 보고에는 실행 명령과 artifact 경로, 확인하지 못한 범위를 함께 적는다.
- `DEVCTL1030`: 실기기 테스트는 `xcrun devicectl device process launch`로 앱을 직접 실행하는 것이 기본이다(앱 내장 프로브와 런치 인자, 예: `-ShotGuideUITestRecordingRepeat`·`-ShotGuidePortraitBench`, 결과는 앱 `Documents`의 전용 폴더에서 `devicectl device copy from`). 단위 테스트는 `Scripts/run_device_unit_tests.sh`. XCUITest(`xcodebuild test`)는 "Timed out while enabling automation mode"가 반복되므로 devicectl로 할 수 없는 UI 조작에만 쓰고 그 이유를 보고에 남긴다. 화면 확인은 `devicectl device capture screenshot`. 9 MB가 넘는 진단 로그는 복사가 끊기므로 `-ShotGuideUITestLogTail`로 끝부분만 받는다.
- `SIMRUL1003`: 검증은 iPhone 11 Pro와 iPhone 18 Pro Max 두 실기기가 기본이다. 시뮬레이터 기기 생성·runtime 다운로드/설치 전에는 용도·대상·예상 용량을 설명하고 사용자의 명시적 확인을 받는다. 실기기 연결 불가나 과거 승인만으로 만들지 않는다. 용도가 끝나면 결과를 `test.md`에 남기고 그 용도의 임시 기기·추가 runtime·생성 산출물을 지운다. 상세는 `docs/engineering-rules.md` §10.
- `SCRATCH1116`: 임시 파일·빌드 산출물·시뮬레이터 파일은 외장 디스크(`/Volumes/외장형HDD/dev-scratch/BOKKI-Cam/`, 서명 빌드는 HFS+ 이미지 `/Volumes/BOKKICamWork`)에 만들고, 쓴 뒤 지운다. 실기기 실행은 `/tmp/bokki-device-<UDID>.lock` 잠금(mkdir)을 잡고 남의 잠금은 지우지 않는다. 출시 빌드는 깨끗한 git worktree에서 만든다. 상세는 `docs/engineering-rules.md` §6.
- `SCRATCHDIR1118`: 한 작업의 임시 폴더는 볼륨 최상위가 아니라 한 단계 아래 `/Volumes/BOKKICamWork/tmp/<요청ID>/`에 만들고, 끝나면 그 폴더만 지운다. 볼륨 최상위 폴더(`/Volumes/<볼륨>/<폴더>`)는 Claude Code 안전 검사가 삭제를 막아 사용자가 직접 지워야 한다. 공용 캐시 `/Volumes/BOKKICamWork/dd`·`spm`은 지우지 않는다(없으면 빌드가 다시 만든다).
- `TFCFG1024A`: "테스트플라이트 연결해서 빌드업해"는 `./Scripts/testflight_release.sh`로 처리한다(스킬 `testflight-buildup`). 설정은 `Scripts/testflight.env` 한 곳, 서명 키 `.p8`은 저장소 밖에만 둔다. 실행 전 `--check`가 인증·ASC 앱 레코드·서명 자산을 판정하고 FAIL이면 빌드하지 않는다. 서명은 API로 만든 App Store 프로파일을 고정 매핑한다(`asc.py signing --ensure`, Xcode 계정 로그인에 의존하지 않음). 완료는 `UPLOAD SUCCEEDED` + Delivery UUID + ASC `processingState=VALID` + 내부 그룹 빌드 목록 노출 네 가지가 모두 확인될 때만이다. 절차·함정은 `docs/testflight-automation.md`.
- `TFINT82901`: TestFlight 빌드업 요청이면 다시 묻지 않고 처리 완료된 빌드를 항상 `BOKKI CAM Internal` 그룹(ID `6a07ae25-4122-4f8d-b215-16874a39683b`, BRNALL1008에서 ShotGuide Internal의 이름만 바꿈)에 추가한다. 그룹 빌드 목록과 테스터 화면 노출까지 readback한 뒤에만 완료로 보고한다.
- 커밋·push·브랜치·TestFlight는 사용자가 요청할 때만 한다. 커밋 메시지 형식은 `docs/engineering-rules.md` §12.
