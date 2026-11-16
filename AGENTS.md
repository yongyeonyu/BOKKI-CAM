# BOKKI CAM 작업 규칙

- `TFINT82901`: TestFlight 빌드업 요청은 별도 재확인 없이 처리 완료된 빌드를 항상 `BOKKI CAM Internal` 그룹에 추가한다. BRNALL1008에서 기존 ShotGuide Internal의 이름만 변경했으며 동일한 그룹 ID `6a07ae25-4122-4f8d-b215-16874a39683b`를 사용한다. 그룹 빌드 목록과 테스터 화면 노출까지 readback한 뒤에만 완료로 보고한다.
- `TFCFG1024A`: "테스트플라이트 연결해서 빌드업해" 요청은 `./Scripts/testflight_release.sh`로 처리한다(스킬 `testflight-buildup`). 설정은 `Scripts/testflight.env` 한 곳이며 서명 키 `.p8`은 저장소 밖에만 둔다. 실행 전 `--check`가 인증·ASC 앱 레코드·서명 자산을 판정하고, FAIL이면 빌드를 시작하지 않는다. 서명은 API로 만든 App Store 프로파일을 고정 매핑하는 방식(`asc.py signing --ensure`)을 쓰며, Xcode 계정 로그인에 의존하지 않는다. 완료 판정은 `UPLOAD SUCCEEDED` + Delivery UUID + ASC `processingState=VALID` + 내부 그룹 빌드 목록 노출 네 가지가 모두 확인된 경우에만 한다. 절차·함정은 `docs/testflight-automation.md`.
- `MCOPT82901`: 멀티카메라 처리 모드는 `HW only`를 기본으로 하며, `SW + HW`는 동일한 하드웨어 입력 위에 소프트웨어 preview 합성을 명시적으로 선택한 경우에만 사용한다. 두 모드의 선택·실제 적용·미지원 사유와 실기기 결과를 분리 기록한다.
- 구현은 `ShotGuide/`, 테스트는 `ShotGuideTests/`, 검증 명령은 `docs/development-validation.md`, 남은 작업은 `docs/backlog.md`, 현재 테스트 현황은 `test.md`, 지운 이력은 git(`1903d9a`, `5a5ab11`, 문서 통합 직전 `e3ea6e4`)에서 찾는다.
- `UIMIN1017A`: 메뉴·설정 항목·컨트롤은 요청 없이 추가하지 않는다. 같은 기능을 두 곳에서 조작하는 중복 UI를 만들지 않으며, 새 컨트롤이 필요해 보이면 보고에서 제안하고 사용자가 결정한다. UI는 최소·단순을 기본으로 한다.
- `LUTNOCN1031`: LUT는 모두 도시 이름으로 짓되 중국 도시(홍콩, 마카오 포함)는 쓰지 않는다. 새 LUT를 추가하거나 이름을 바꿀 때 확인한다.
- `ENGSHARE1102`: 필터 엔진(`Packages/CameraLUTKit`, 큐브 `ShotGuide/LUTs`)의 원본은 이 저장소다. BOKKI Filter는 받아 쓰기만 하고 엔진을 수정하지 않는다. 엔진 변경은 Filter에도 바로 반영되므로 공개 API를 바꾸면 Filter 빌드도 함께 확인한다.
- `DOCUPD2901`: 코드 변경 규칙(완료 정의·성능·구조·빌드)은 `docs/engineering-rules.md`를 따른다. 문서 목록은 `docs/README.md`.
- 완료 보고에는 실행 명령과 artifact 경로를 함께 남기며, build/install만으로 실기기 기능을 통과 처리하지 않는다.
- `DEVCTL1030`: 실기기 테스트는 `xcrun devicectl device process launch`로 앱을 직접 실행하는 방식을 기본으로 한다(앱 내장 프로브와 런치 인자, 예: `-ShotGuideUITestRecordingRepeat`·`-ShotGuidePortraitBench`, 결과는 앱 `Documents`의 전용 폴더에서 `devicectl device copy from`으로 수집). XCUITest(`xcodebuild test`)는 기기 자동화 모드 활성화 시간 초과("Timed out while enabling automation mode")가 반복되므로 devicectl로 검증할 수 없는 UI 조작에만 사용하고, 그 경우 이유를 보고에 남긴다. 화면 확인은 `devicectl device capture screenshot`을 쓴다. 9MB가 넘는 진단 로그는 복사가 실패하므로 `-ShotGuideUITestLogTail`로 끝부분만 받는다.
- `SIMRUL1003`: 검증은 iPhone 11 Pro와 iPhone 18 Pro Max 두 실기기를 기본으로 한다. 시뮬레이터 기기 생성·runtime 다운로드/설치 전에는 용도·대상·예상 용량을 설명하고 사용자의 명시적 확인을 받는다. 실기기 연결 불가 또는 과거 승인만으로 새 시뮬레이터를 만들지 않는다. 승인은 해당 용도에만 적용하며, 용도가 끝나면 결과 요약을 남기고 임시 기기·이번에 추가한 runtime·해당 simulator 생성 산출물을 폐기한다. 사용자 원본·소스·실기기 산출물·배포 archive 및 다른 작업의 공유 자원은 보존한다. 상세 절차는 `docs/engineering-rules.md` §10을 따른다.

- `SEP0926A01`: 이 프로젝트 채팅은 ShotGuide 전용이다. TaptionPlan 구현·빌드·Git·배포·정리는 별도 채팅에서 수행한다. 상세 경계와 인계 기준은 `docs/shotguide-session-protocol.md`를 따른다.
- `SCRATCH1116`: 임시 파일·빌드 산출물(DerivedData, SPM scratch)·시뮬레이터 파일은 외장 디스크(`/Volumes/외장형HDD/dev-scratch/<프로젝트>/`, 서명 빌드는 HFS+ 이미지 `/Volumes/BOKKICamWork`)에 만들고 쓴 뒤 지운다. 실기기 실행은 `/tmp/bokki-device-<UDID>.lock` 잠금을 잡고 남의 잠금은 지우지 않는다. 출시 빌드는 깨끗한 git worktree에서 만든다. 상세는 `docs/engineering-rules.md` §6.
