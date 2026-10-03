# 새 채팅 인계 프롬프트 — FINREV1003 / 2026-10-03

최종 TestFlight 완료 후 이 문서의 코드 블록을 그대로 새 Codex 채팅에 보냅니다. 배포 중간 커밋에서는 test.md FINREV1003의 완료 여부를 먼저 확인합니다.

```text
/Users/u_mo_c/Documents/taption cam의 ShotGuide(YYY CAM) 작업을 이어받아 주세요. 한국어 존댓말로 답하며 AGENTS.md → docs/README.md → docs/development-status.md → docs/engineering-rules.md → docs/development-validation.md 순서로 필요한 부분만 읽으세요.

FINREV1003은 누적 변경의 다방면 리뷰·추가 리팩토링4개·문서 정리·main commit/push·1.0.2(12) TestFlight 배포 요청입니다. 지금 배포가 완료되었는지는 test.md FINREV1003과 /private/tmp/SG2801-devlogs/FINREV1003/verification-status.md에서 확인하세요. Git main/원격/clean 및 archive source SHA는 최종 readback과 대조하세요.

자동 검증은 호스트603PASS, 앱 simulator317PASS/7SKIP, simulator UI5PASS/1fixtureSKIP, iPhone11 native26PASS와 별도HDR1PASS입니다. Debug 개발 앱1.0.2(12)를11에 설치·일반 실행했습니다.18은 사용자가 현재 연결 어렵다고 답했으므로 반복 연결 요청이나 설치/기능 통과 주장을 하지 마세요.

기존 심사 제출1.0.2(11), ddbe7a1d-2908-455f-8bcd-626e7a56b4a8는 WAITING_FOR_REVIEW입니다. 이번 TestFlight 배포와 기존 심사를 구분하고 새 지시 없이 회수/빌드 변경/메시지 전송하지 마세요. 파노라마·공간 카메라·심박수/Apple HealthKit은 제거 상태를 유지하세요.

남은 기능 검증은 temp.md의 열린 ID와 docs/review-2026-10-03/pending-validation.md를 요청ID로 찾으세요. 우선 실촬영 Creator/PIP/HUD 앨범 저장, 프롬프터3/2/1·처음/끝 정지·가로·키보드, background fallback/GPU delivery/만료/재시작 및 HDR/오디오 최종 저장본, 인물 효과·모드 전환·지도/GPS·중앙 진동을 확인합니다. 촬영 버튼은 대표님이 조작하고 Codex는 설치·로그·저장본 판정을 담당합니다. 빌드/설치/업로드로 기능 통과를 대신하지 마세요.

원본/Photos/대기 journal과 사용자 설정을 보존하세요. temp.md는 Git 제외 로컬 요청, test.md는 추적 검증 기록입니다. 새 요청은10자리 영숫자ID로 원인/해결/검증 기준을 적고 실제 완료된 ID만 닫으세요. 과거 기록은 docs/verification-history/through-2026-10-02.md에 원문 보존되어 있습니다. 재사용 가능한 유효한 검증을 다시 실행하지 마세요.

필요한 수정만 진행하고 새 기능·UI·Git/배포는 사용자가 승인한 범위로 진행합니다. Xcode는 한 번에 하나, DerivedData는 /private/tmp/HZBLK92301-device-derived만 사용합니다. 오래된 standalone Swift 모듈 shadowing은 source 목록·explicit map·mtime/API로 확정한 뒤 해당 산출물만 보존 이동하세요. force push/reset/원본 삭제/비밀키나 개인정보 Git 기록은 금지합니다. 이 채팅은 ShotGuide 전용이며 TaptionPlan 작업은 하지 않습니다.
```
