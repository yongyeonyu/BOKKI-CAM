# ShotGuide 개발 상태 — 2026-10-03 / MAINGT1003

## 현재 상태

- 최신 Git 반영 MAINGT1003: PRVCRS/PORFIX/PORMAT 수정·회귀 테스트 및 TestFlight13 배포 기록을 소스 커밋 `437d544b00b444b07dd95bac306e8898a6e78d7a`로 main push했습니다. 같은 시점 main=origin/main=remote·Git clean을 확인했고 별도 worktree/연결 artifact는 없습니다. 마무리 문서 커밋과 최종 HEAD·remote·clean 근거는 `/private/tmp/SG2801-devlogs/MAINGT1003/final-git-readback.json` 및 test.md를 따릅니다. 기능 실기기 pending ID는 유지합니다.
- 최신 배포 TFUPLD1003: PRVCRS/PORFIX/PORMAT 세 수정이 포함된1.0.2(13), build ID`09ffa9be-f9b3-4a36-83dd-49ac5facb48e`, VALID·IN_BETA_TESTING. ShotGuide Internal 그룹 API 관계·한/영 안내 및 웹 최신13 테스트 중/내부 테스터1명 접근 readback 완료. 사용자 로그인 후 TFINT82901 기준을 충족하여 TFUPLD1003만 완료 처리. 실제 설치 기록은12로13 다운로드/설치 완료와 구분. 배포 검증 소스19개/391개 SHA가 일치하며 후속 MAINGT1003에서 main에 반영했습니다. 배포 근거는 test.md 및 `/private/tmp/SG2801-devlogs/TFUPLD1003/verification-status.md`.
- 최신 PRVCRS1003: TestFlight12 iOS27.2 beta native preview attach SIGABRT의 일치 dSYM 호출이 CameraPreview.updateUIView로 확인됐습니다. direct main attach를 capture-service actor의 revision/current-session/ready protocol로 변경하고 retire 전 preview detach·queued cancel nil drain·stale generation을 처리했습니다.11 native24PASS/0FAIL/0SKIP(실제 preview 시작/retire4회 및 기존 인물12 포함), Debug/설치/정상 실행PID2126, 실제 앱 actor binding 및250/1000/3000ms previewing 로그 확인.18/원27.2 사건·장시간 경로 확인은 pending이며 TestFlight13에 포함됐습니다. test.md 및 `/private/tmp/SG2801-devlogs/PRVCRS1003/verification-status.md`.
- 최신 PORMAT1003: Natural/f1.4 인물 preview의 배경 섬/거친 경계 신고 후 인물 mask를 live balanced Vision·still matte→accurate Vision으로 선택하고 depth 단독 판정을 제외했습니다. 공통 background-only normalized blur·작은 feather/clamp·실패 표시를 수정했습니다. package79PASS·11 선택12PASS·Debug/설치/정상 실행PID2077 완료, 실제 인물 재촬영/장시간 확인은 남아 있습니다. 이 수정과 PORFIX는 main에 반영됐으며 TestFlight13에 포함됐습니다. 상세 test.md 및 `/private/tmp/SG2801-devlogs/PORMAT1003/verification-status.md`.
- 최신 PORFIX1003: 사용자 High-key Mono 인물 저장본의 검은 얼룩 신고 후 mask confidence contrast1.2의 범위 초과/외삽을 재현·수정했습니다. confidence [0,1] clamp 및 matte 직렬화 진단 정정, package72PASS·iPhone11 JPEG/HEIF/정렬/설정 격리8PASS·Debug 빌드/개발앱 설치(PID2017) 완료. 실제 재촬영 화질 판정 전 요청은 열려 있습니다. 이번 수정 및 검증/인계 문서는 main에 반영했으며 수정 소스는 TestFlight1.0.2(13)에 포함됐습니다. test.md PORFIX1003 및 `/private/tmp/SG2801-devlogs/PORFIX1003/verification-status.md`를 따릅니다.
- main 기준414080d 이후 누적 기능 변경·리뷰·추가 리팩토링4개를 소스 커밋 `a3b5725`로 main push했습니다. 그 소스의1.0.2(12) Release archive/export/upload와 TestFlight 내부 배포가 완료되었습니다. 최종 문서 커밋 및 main=origin/main=remote·clean 근거는 `/private/tmp/SG2801-devlogs/FINREV1003/final-git-readback.json`과 test.md FINREV1003을 따릅니다.
- 이전 FINREV1003의 TestFlight 빌드ID `64a0410a-a506-40aa-bc0d-2505baac4673`: VALID·IN_BETA_TESTING. ShotGuide Internal 웹 최신 목록 및 테스터1명 접근 가능·한국어/영어 안내 readback 완료. 테스터의 설치 기록은 아직1.0.2(11)이며12의 TestFlight 다운로드 완료와 구분합니다.
- 현재 심사 제출은1.0.2(11), 제출ID `ddbe7a1d-2908-455f-8bcd-626e7a56b4a8`, WAITING_FOR_REVIEW입니다. 이번 TestFlight 배포로 심사 취소·빌드 변경·메시지 전송하지 않았습니다.
- 파노라마·공간 카메라·심박수/Apple HealthKit은 제거 상태를 유지합니다. 최신 배포 IPA는 앱·확장1.0.2(13)·iPhone 전용·Watch 미포함·건강 API/권한/usage 부재, signed/profile GPU entitlement 및 dSYM UUID 검사 통과입니다. GPU 실제 실행은 지원 기기 별도 확인 대상입니다.
- 기존 사용자 삭제 `.kiro/settings/cli.json`, `docs/kiro-handoff-prompt.md`를 보존합니다. temp.md는 Git 제외 로컬 요청 목록, test.md는 추적 검증 근거입니다.

## 배포에 포함된 누적 변경

| 기능 | 현재 구현 | 기능 통과와 분리할 실기기 확인 |
|---|---|---|
| Creator/프롬프터 | 자동 Photos 저장(PiP 포함),5줄 중앙 읽기, 글자당 시간·공백 반속도, 가사 진행, 양쪽 줄 이동, 녹화3/2/1 자동 시작, 처음/끝 이동 후 정지, 하단 키보드 숨김 | 실촬영·앨범 저장·타이밍·가로 방향 |
| 멀티캠/처리 큐 | 원본 보존 + 가능한 실시간PiP/HUD, fallback journal·백그라운드 합성/설정, 진행률·Start/Retry/Delete·영속 순서·작업 설명 | 실제 GPU task·만료/재시작·장시간·최종 HDR/오디오/Photos |
| HUD/지도 | 파란 네온 지도·전체 폭·늘어난 fade, 날짜/타이틀 좌우 정렬, 길게 눌러 편집·밖 터치 저장, 정지18.6→100km/h14.7 속도 줌·북쪽 고정·현재 위치/GPS 누락 반영 | 실제 이동·통신/GPS 단절·저장본 |
| PiP/레이아웃/설정 | 비율 유지 최대 확대, preview 모서리 버튼·MultiPhoto 체크 옆 배치, 목표 모드 geometry 즉시 적용, 설정 밖 터치 닫기, 해상도 하단 렌즈 설명 오른쪽 | 손조작 전환/회전·저장 크기 |
| 인물/버블/마이크 | 인물 전용 blur/lighting·face priority·설정 격리, 버블 중앙 진입0.5초만, 남는 마이크Aux 이름, 자원 CPU/core/memory 정책 | 실제 인물 경계·원본/보정본·녹음과 진동·기종별 자원 |

## 리뷰·구조 변경

다방면 검토 및 추가 리팩토링4개를 진행했습니다. 재사용 패키지에 녹화 countdown·두 카메라 timestamp pairing을 옮기고 media writer를 라이브러리화, 좌우 프롬프터 버튼 중복을 제거했습니다. 소스 목록 누락과 과거 지도 zoom 테스트 기대값을 수정했습니다. 상세는 [multidimensional-review.md](review-2026-10-03/multidimensional-review.md), 경계는 [camera-package-architecture.md](camera-package-architecture.md)입니다.

## 검증과 기기

- 최종 자동 검증: 호스트603 PASS, 앱 simulator317 PASS/7SKIP, simulator UI5PASS/1fixtureSKIP, iPhone11 native26PASS 및 별도 Main10 HLG1PASS. 실패0·제외 사유·실행 명령·artifact는 test.md FINREV1003과 `verification-status.md`에 기록했습니다. 서로 다른 suite를 한 번의 전체 기능 통과로 표시하지 않습니다.
- iPhone11 Pro의 최신 개발 앱1.0.2(12)는 PRVCRS1003/PORMAT1003/PORFIX1003 수정 포함·버전 확인·테스트 인자 없는 정상 실행PID2126입니다. 이전 FINREV1003의 설치/실행PID1954 및 native27건은 당시 배포 소스 검증입니다. 최신 portrait12건은 synthetic/제공 화면 fixture이며 실제 인물 재촬영/Photos 화질 통과와 구분합니다. 촬영 조작은 대표님이 합니다.
- iPhone18 Pro Max는 사용자가 현재 연결 어렵다고 답했습니다. 다시 연결을 반복 요청하거나 설치/기능 통과로 보고하지 않고 pending으로 인계합니다.
- 모드 전환 성능 기준은 MODBEN1002의11 Pro42방향×3회입니다. 전체 중앙값892→836ms, MultiCamera→Creator1295→642ms였으며 모든 전환350/600ms 목표 달성은 미확인입니다. 이번 구조 추출을 별도 실기기 속도 개선으로 주장하지 않습니다.

## 다음 실기기 확인

최우선은 PRVCRS1003의18/iOS27.2 원 crash 반복·장시간 mode/route/lifecycle 확인입니다.11 native preview4회 및 실제 일반 앱 로그가 원beta 재현을 대신하지 않습니다. 이어서 PORMAT1003 Natural/f1.4 실제 인물 preview/재촬영 저장본과 PORFIX1003 High-key Mono입니다. 수정 전 실패 화면과 새 저장본의 피부·헤어·의복 암부·배경 섬·경계를 대조하며 기존 원본/Photos를 보존합니다. 화면 재처리 참고 이미지는 새 촬영으로 보지 않습니다.

1. 11/18에서 Creator 녹화→종료→원본/PiP/HUD 앨범 저장본 확인,3/2/1·가사·처음/끝 정지·가로/키보드 확인.
2. 멀티캠 실시간 후보와 백그라운드 fallback 빈도·최종 코덱/해상도/FPS/비트레이트/HDR·오디오 정렬 및 원본 보존 확인. 지원18에서 GPU delivery,11 CPU 및 expiration/relaunch 복구를 따로 판정.
3. 모드 전환/렌즈 판정/인물 효과·진동/마이크 및 실제 속도/GPS 지도 확인. UI 편집 위치·PiP 크기가 저장본과 일치하는지 확인.

오래된 미완료 요청의 원인·해결·검증 기준은 [pending-validation.md](review-2026-10-03/pending-validation.md)에 보존했고 temp.md에 모든 ID 색인을 남겼습니다. 기존 결정 대기는 STBAPP2801, HZRSP2801, 노출 메뉴 위치, AIRSID2901(18 L/R 로그 비교)입니다. 제거 기능이나 대체된 접근 진동은 과거 요청만 보고 재추가하지 않습니다.

## 문서

[README.md](README.md) → [engineering-rules.md](engineering-rules.md) / [development-validation.md](development-validation.md). 새 채팅 시작 프롬프트는 [chatgpt-handoff-prompt.md](chatgpt-handoff-prompt.md)입니다.
