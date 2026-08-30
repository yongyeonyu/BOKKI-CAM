# ShotGuide 다음 채팅 시작 프롬프트

`/Users/u_mo_c/Documents/taption cam`에서 ShotGuide 개발을 이어서 진행해줘.

- 작업 인계 ID: `NXT31PRM01`
- 기준 시각: 2026-08-31 KST
- 대표님을 “대표님”으로 부르고 답변은 짧고 결론 중심으로 작성한다.

## 시작 즉시 재확인

1. 저장소 루트 `AGENTS.md`와 이 파일을 전체 읽고, `temp.md`의 최신 상태와 남은 항목을 확인한다.
2. `git status --short --branch`, `git rev-parse HEAD`, `git rev-parse origin/main`, 원격 `main`을 직접 대조한다.
3. 연결된 iPhone/iPad, 설치 앱 버전, App Store Connect 상태는 아래 기록을 그대로 믿지 말고 값이 변할 수 있으면 다시 조회한다.
4. 임시 브랜치를 만들지 않고 `main`에서 한 번에 하나의 원자 아이템만 처리한다.
5. 문서 기준선 커밋 후 예상 worktree는 clean이다. 새 dirty 변경이 있으면 사용자 소유로 보고 임의 폐기하거나 다음 기능 커밋에 섞지 않는다.
6. `test.md`는 현재 저장소에 없으므로 존재한다고 가정하거나 임의 생성하지 않는다. 미완료 실기기 gate는 `temp.md`에서 유지한다.

## 현재 Git 기준선

- 구현 기준 SHA: `67aab790507fd7925aa5ef598a6f10dd58d16b6c`
- 커밋: `67aab79 REL31TF048 bump build 48`
- 인계 문서 갱신 전 `main == origin/main == 원격 main`, worktree clean을 확인했다.
- 앱·Capture Extension·Controls Extension·Watch의 `CURRENT_PROJECT_VERSION`은 모두 `48`, 마케팅 버전은 `1.0.0`이다.
- 빌드번호 48 적용 후 iOS generic Debug/Release 빌드와 `git diff --check`가 통과했다.

## 최신 TestFlight·iPhone 상태

- App Store Connect build ID: `7adc6241-fab2-4257-9c88-238b722f9329`
- build 48: `VALID`, 만료 아님, 내부 상태 `IN_BETA_TESTING`
- `ShotGuide Internal` 그룹 ID: `6a07ae25-4122-4f8d-b215-16874a39683b`
- 그룹 빌드 44개 중 build 48 노출, 내부 테스터 `axony99@gmail.com`은 `INSTALLED`로 readback했다.
- clean SHA archive: `/tmp/REL31TF048-archive.AxHOhb/ShotGuide-build48.xcarchive`
- archive 앱 실행 파일 SHA-256: `8c177bbf914ae2749bd43e2b4948d7183c18381de58f30504515da20bf6900c0`
- 위 `/tmp` 경로는 임시 증거이므로 없어졌다면 결과를 추정하지 말고 다시 생성한다.
- iPhone 14 Pro CoreDevice: `C44AF739-127D-572D-AD83-417C7E879045`
- iPhone UDID: `00008120-00092C3E14F0201E`
- 동일 archive 앱 설치 readback: `com.taption.shotguide 1.0.0 (48)`
- release launch 세션 `31A7A042-E81F-4B2A-966C-7DA47B1B2522`에서 4032×3024 preview frame, single graph ready, front/back/omnidirectional 마이크 `ready`를 확인했다.
- 설치·실행 뒤 신규 ShotGuide crash log는 0건이었고, 검증 종료 후 앱을 종료했다.
- 사용자 preferences는 원본 SHA-256 `fa935bc908eb7ddea2dd0aed8c7d5e856c62f291db9c357aac37a39217024e88`로 byte-identical 복원했다.
- iPhone Mirroring에서는 Apple 제한으로 카메라 픽셀이 검게 보일 수 있다. 미러링 연결과 실제 센서 프레임·터치 증거를 서로 대체하지 않는다.

## 완료된 핵심 묶음

- `CAM30LIBR1` Stage 0~6: CameraContracts·CameraHardwareKit·DeviceHealthKit·CaptureSessionCoordinator·공통 LUT renderer·CameraInteractionKit·CameraUI의 production 연결까지 완료했다.
- Stage 6 구현 SHA는 `96e32cb`, 배포 bump SHA는 `0866d0a`이며 build 46 TestFlight/iPhone 검증까지 완료했다.
- `CAM30LBL01`: 상단 라벨을 `전면`·`후면`으로 축약했다(`f41b994`).
- `CAM30SELB1`: 선택 모드가 녹화버튼 안에 들어가면 외부 알약 배경을 제거하는 계약이 현재 구현에 충족된다.
- `CAM30ZOOM1`: 줌 배율 UI 배경을 제거했다(`4270278`).
- build 47 실기기에서 모드 텍스트 탭과 하단 왼쪽·녹화버튼·오른쪽 시작 drag가 모두 commit됐고, 중앙 drag 중 오촬영·오녹화는 0건이었다.
- `CAM30FST01`, `CAM30DIEV1`, `CAM30GRID1`, `CAM30STAT1`, `CAM30AUD01`, `CAM30PRE01`은 소스·자동 검증·해당 TestFlight 체크포인트가 완료됐지만 `temp.md`에 적힌 최종 실기기 gate가 남아 있다. 중복 구현하거나 완료 근거 없이 삭제하지 않는다.

## 승인된 전체 실행 · TMP31ALL01

- `temp.md` 75개 section을 최신 계약으로 `구현/재감사/실기기 gate/대체/외부 gate` 재판정하고 한 번에 하나만 처리한다.
- 앱 전체는 일반 세로 방향으로 고정한다. 물리 기기가 가로일 때 녹화버튼 내부 모드 텍스트만 ±90° 회전하며 앨범·카메라 전환·설정 바를 포함한 나머지 UI는 회전하지 않는다.
- 미리보기·저장 방향은 UI 고정과 분리해 `CameraOrientationResolution`, 센서별 RotationCoordinator, pane canvas와 front mirror로 계산한다.
- Creator cold/warm 전환은 build 48 기준 각 20회 p95보다 최소 50% 단축한다.
- 최신 계약에서 `CAM30LAND1`, 전면 포함 MultiPhoto 4-role, 별도 비율 선택, 자동 PiP 합성, WAV 상시 저장, 녹화 중 포맷 변경, AV1 timeline 편집은 제외한다.
- 기존 완료 항목은 중복 구현하지 않고 현재 소스·로그·기기 gate만 재감사한다.

## 다음 원자 아이템

`MUL31FLK01` 전·후 비디오→멀티사진 전환 경쟁을 먼저 수정한다.

- build 48 session `FCC943D0-B65D-4A8E-9E26-14F0139E9656`에서 operation 4 warm reconfigure 도중 stale operation 5가 cold start되고 최신 operation 6 multiPhoto와 graph를 경쟁했다.
- `CaptureOperationLease`와 generation checkpoint를 coordinator와 format scan·fallback·reset·start/stop·surface publish에 연결해 최신 operation만 side effect를 수행하게 한다.
- 전환 중 마지막 정상 surface를 유지하고 multiPhoto 첫 advancing frame 이후 graph와 mode-specific surface를 한 번만 publish한다.
- 전후 비디오→멀티사진 50회, Creator→전후 비디오→멀티사진 rapid 100회에서 stale start/reset/publish·깜박임·fallback·runtime error 0건을 확인한다.
- 고위험 항목이므로 focused test·Debug/Release·commit·clean push 후 다음 TestFlight build를 `ShotGuide Internal`과 테스터 화면까지 readback하고 동일 archive를 iPhone에 설치한다.

## 이후 순서

1. `CRE31MIC01` Creator format plan cache와 입력 준비 최적화
2. `MOD31ANM01` 선택 모드 알약의 녹화버튼 진입 애니메이션
3. `ORI31TXT01 + CAM30ORI01 + ORDRV82801` 앱 전체 portrait 고정·센서 방향 통합
4. `CAM30MIC01` 세로형 마이크 레벨 미터
5. `CAM30FULL1` 하단 회색 영역 제거 및 전체 미리보기
6. 구현 완료지만 실기기 gate가 남은 상단 항목 재감사
7. `GRPOL → GRREL → GRSYS → GRFMT → GRUIX → GRAUD → GRIMG → GRMOD → GRDUA → GRHUD → GRMUL`
8. `MCRUN82801` 마지막 구현 후 `CRV29ALL01 → REL29ALL01`

## 계속 지킬 규칙

- 새 요청마다 영문+숫자 10자리 ID를 부여하고 `temp.md`에 원인·해결·검증안을 먼저 기록한다.
- 대표님이 `ㄱㄱ` 또는 `전체 진행`이라고 한 범위만 실행한다. 애매한 선택이 실제 결과를 바꾸면 숫자 객관식 인터뷰를 먼저 한다.
- SOL·고속 모델은 사용하지 않는다. 보조 분석이 필요하면 Luna 최대 2개만 사용하고 메인만 코드를 수정한다.
- 요청 범위 밖 UI/UX·기능·삭제·외부 배포를 임의로 진행하지 않는다.
- 임시 브랜치를 만들지 않는다. 사용자 변경을 보존하고 소스 수정에는 `apply_patch`를 사용한다.
- 한 아이템마다 focused test → 영향 target Debug/Release → 커밋 → worktree clean → `main` push 순서를 지킨다.
- TestFlight는 upload 성공으로 닫지 않는다. processing `VALID`, `ShotGuide Internal` 연결, 그룹 빌드와 테스터 노출을 readback한다.
- archive, TestFlight, iPhone 설치, launch, 로그, 실제 터치, 촬영 결과는 각각 별도 gate다.
- `temp.md` 항목은 구현만 끝났다고 삭제하지 않고 문서의 실기기·배포 합격 기준까지 통과한 경우에만 삭제한다.

위 기준선을 먼저 재확인한 뒤 `MUL31FLK01` 한 아이템만 구현·검증·배포하고, 완료 증거가 충족되면 `temp.md` 상태를 갱신한 뒤 다음 원자 아이템으로 이동해줘.
