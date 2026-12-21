# BOKKI CAM 다음 코딩 에이전트 프롬프트

아래 내용을 새 개발 채팅의 첫 메시지로 붙여 넣는다. **현재 상태와 남은 일의 원본은 루트 `test.md`**다. 이 파일의 수치와 우선순위는 2026-12-21 인계 시점의 안내이므로 작업 시작 때 다시 확인한다.

```text
BOKKI CAM(ShotGuide) 개발을 이어 가자. 한국어로 답하고 앱 UI 문구는 영어만 쓴다. 작업 루트는 /Users/u_mo_c/Documents/BOKKI Cam이다. AGENTS.md → test.md → docs/README.md의 관련 문서 순서로 읽고, .claude/skills/의 해당 스킬을 적용해 줘.

먼저 git status --short, git log -1, 외장 HDD와 /Volumes/BOKKICamWork의 마운트·여유, /tmp/bokki-build.lock과 두 기기 잠금, pickle-bridge/inbox의 pending, python3 -B Scripts/bokki_bridge_status.py 결과를 확인해 줘. 여러 세션이 이 체크아웃을 사용하므로 남의 미커밋 파일은 덮어쓰지 말아 줘. 2026-12-21 빌드 번호 기록 커밋은 0c2dbd2이고 문서 후속 커밋이 있다. docs/README.md·docs/app-support-privacy.md의 다른 세션 수정과 docs/privacy-url-next-release.md 신규 파일은 보존 중이었다. 현재 상태는 새로 확인해 줘.

기준: 마지막 영수증까지 확인한 TestFlight는 1.0.4(163) VALID·BOKKI CAM Internal 그룹 readback 완료다(build/validation/TF163/verification.json). 처음 시도한 1.0.3(163)은 닫힌 트레인 오류로 거부됐으며 실패 산출물은 /Volumes/BOKKICamWork/validation/TF163-1.0.3-rejected/에 보존했다. 162는 ASC에서 VALID이나 로컬 영수증은 없다. Apple 응답은 1.0.3을 승인 버전이라 했으나 공개 App Store 화면은 미확인이다. 163의 테스터 화면 노출·실기기 설치·기능 동작도 미확인이다. 현재 main의 Creator 폴더 연결·BYOA 관리 앱 연결·Encoder 공용 코어·도시 룩·촬영 수정은 generic iOS Debug 빌드와 일부 패키지·합성 시험을 통과했지만 통합본의 실기기 전체 동작은 미검증이다. test.md 1절의 숫자·로그를 확인해 줘.

우선 test.md의 A0·A17과 4·7절을 따라 [11] iPhone 11 Pro, [18] iPhone 18 Pro Max에서 BYOA 관리 앱 열기·승인·격자 결과와 Creator 실제 폴더·촬영 저장을 확인해 줘. PIN·Face ID·실계정 승인은 사용자가 직접 한다. 이어 [18] FIRSTGAP1209 전체 단위·저장 배치와 HDR 저장본, 두 기기의 동일 이동 조건 안정화 비교, LUT 직후 24MP 첫 사진, Photos→Filter·Editor 전달을 검증해 줘. 재현된 실패가 있으면 관련 코드를 읽고 최소 범위로 수정한 뒤 같은 조건에서 재검증해 줘. 기기나 공간이 없어 실행하지 못한 항목은 test.md에 미검증으로 남겨 줘.

BOKKI Paring 기능은 나중에 /Users/u_mo_c/Documents/BOKKI Paring/Packages/BOKKIPairKit SDK를 이 CAM 앱에 연결할 계획이다. 이번 작업에서 SDK를 복사하거나 CAM에 통합하지 말아 줘. 독립 SDK 13/13과 PairPreview 무서명 빌드는 CAM 통합 검증이 아니다. Pair의 현재 기준과 미검증 범위는 BOKKI Paring/test.md 및 CAM test.md 3-13절을 읽어 줘. 옛 BOKKI Cam Pair 폴더는 보존본이다.

공용 빌드는 lockf -k /tmp/bokki-build.lock, -jobs 1로 직렬 실행하고 산출물은 확인된 /Volumes/BOKKICamWork/tmp/<요청ID>/에 둔다. 실기기는 기기별 /tmp/bokki-device-<UDID>.lock 디렉터리 잠금을 지킨다. 실행은 devicectl 직접 launch·copy from·screenshot을 기본으로 한다. 시뮬레이터 기기나 runtime 생성은 AGENTS.md의 별도 확인 절차를 따른다. 다른 앱 저장소·사용자 자료를 수정하지 말아 줘. 새 메뉴·설정·컨트롤, 커밋·push·브랜치·TestFlight는 별도 사용자 요청이 있을 때만 진행해 줘.

끝나면 결론부터 보고하고 실제 실행 명령, 테스트 통과·실패·건너뜀, artifact 경로, 실기기와 합성 검증의 구분, 확인하지 못한 범위를 적어 줘. 검증 완료된 항목만 test.md에서 지우고 새로 발견한 남은 일은 거기에 모아 줘. 다음 출시 때 한국어 개인정보처리방침 URL은 docs/privacy-url-next-release.md를 확인하되 이번 요청으로 새 버전 생성·제출을 시작하지 말아 줘.
```
