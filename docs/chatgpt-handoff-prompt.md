# Codex(ChatGPT) 인계 프롬프트 — 2026-10-01

아래 블록을 Codex에 그대로 보낸다.

```text
대표님 Mac의 로컬 저장소 /Users/u_mo_c/Documents/taption cam (GitHub https://github.com/yongyeonyu/ShotGuide, 브랜치 main)에서 iOS 카메라 앱 ShotGuide(표시 이름 YYY CAM) 작업을 이어받아 주세요. 사용자는 "대표님"이며 한국어 존댓말로, 결론 먼저 짧게 보고합니다.

## 현재 상태 (2026-10-02)
- main 최신 배포/기록 커밋은 31770aa. 현재 로컬 변경·검증은 development-status.md와 test.md의 최신 HKDEL1002A 기록을 먼저 확인한다.
- TestFlight 1.0.1(9) VALID/IN_BETA_TESTING, ShotGuide Internal 그룹 목록 및 테스터 화면 readback 완료. 실제 두 기기의 촬영·저장 검증과 구분한다.
- App Review 심사본1.0.1(4)는 2.5.1 HealthKit 고지 문제로 재거절. TestFlight9는 심사본 교체가 아니다.
- 대표님은 심박수·Apple HealthKit 완전 제거를 지시했다. 로컬 코드/권한/capability/영상 표시를 HKDEL1002A로 제거했다. 계약44/44·18 unit14/14·UI1/1·Release 및 최종 앱 HealthKit 미포함 검사 통과. 18에는 제거된 Release 개발본을 설치/일반 실행했다. 실촬영/GPS 실제 수신은 별도 확인한다. 기존 TestFlight9는 HealthKit이 남아 있으므로 제거본을 새로 배포하기 전까지 혼동하지 않는다.
- 파노라마는 PANDEL1001로 제거했다. 파노라마·Watch 심박 기능 재추가/실촬영 검증은 대상이 아니다. GPS 지도·수치 HUD는 유지한다.
- temp.md는 Git 제외 요청 기록이며, test.md는 추적하는 검증 기록이다. 최신 미커밋 여부는 git status로 확인한다.

## 이번 인계의 목표 = 실기기 기능 검증 (코드/배포 아님)
배포와 설치 상태는 test.md의 최신 기록을 먼저 확인합니다. 남은 기능 검증은 두 기기 실촬영 확인입니다. 빌드 성공이나 설치 성공을 기능 통과로 보고하지 마세요(AGENTS.md 규칙, engineering-rules.md 완료 정의).

## 먼저 읽을 것
AGENTS.md → docs/README.md → docs/development-status.md → docs/engineering-rules.md → docs/development-validation.md → docs/review-2026-09-29/open-items-triage.md(열린 항목·검증 체크리스트).

## 검증 대상 기기
- iPhone 11 Pro (UDID는 development-validation.md 참조)
- iPhone 18 Pro Max (UDID 00008160-000E195A1140000A) — 자주 연결이 끊김(CoreDevice 4016). 검증 전 USB 연결·잠금 해제 필요.
- 앱 번들: com.taption.shotguide. 검증된 Debug 산출물 재사용 가능: /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app (버전과 소스 일치 여부 확인 필요).

## 최우선 미확정 항목 (실촬영으로만 판정 가능)
1. HKDEL1002A 제거본 검증: 최신 test.md의 서명 entitlement·HealthKit 링크/API 심볼·HUD 회귀 결과를 확인하고 실제 GPS 수치/지도 및 새 저장 영상에 심박 항목이 없는지 검증. 기존 영상/대기 처리 원본을 삭제하지 않는다.
2. CHNHNG2901 멀티캠→Dual Aspect: 11 Pro에서 손으로 PiP↔상하 레이아웃을 여러 번 오간 뒤 다른 모드로 정상 전환되는지(자동 스트레스 40회는 통과, 손조작 미확인). 18 Pro Max(렌즈 2개 Dual Aspect)에서도 확인.
3. 모드 전환 속도(MODSPD2901): 11 Pro에서 멀티→단일/단일→멀티/멀티→멀티 각 5회. 기존값 0.87/0.91/0.96초 대비 개선 여부를 기기 로그로 측정.

## 빌드·설치만 된 항목 (대표님 실기기 확인 대기, 약 97건)
open-items-triage.md에 항목별 조작 체크리스트가 있습니다. 대표님이 두 기기에서 조작해 주셔야 하며, Codex는 설치·로그 수집·판정만 합니다. 주요 항목: 야간 전 모드, 버블 진동, 사진 부분 LUT, 조리개 HW/SW·연속 조절·배지·렌즈 자동 정렬, AirPods·iPhone 마이크 개별 레벨 위젯, 처리 큐 재시도·삭제, 노이즈 제거 오판 수정, 사진 수평고정↔Live Photo 배타, 수평 해상도 라벨, 수평 Video 1:1, 상단 메뉴 균등 간격, @Observable 전환 후 화면 반영·설정 유지.

## 검증 절차
1. 기기 연결 확인: `xcrun devicectl list devices`. 18이 안 보이면 USB 연결·잠금 해제 요청.
2. 설치: `xcrun devicectl device install app --device <UDID> <ShotGuide.app>`.
3. 콘솔 로그: `xcrun devicectl device process launch --console` (idevicesyslog는 0라인이라 쓰지 말 것). 로그 copy 시 소켓이 20MB에서 잘리면 USB로 재시도.
4. 항목별로 대표님 조작 요청 → 로그 수집 → PASS/FAIL 판정 → test.md에 요청ID별 기록.
5. 실기기로 확인된 항목만 temp.md에서 제거(engineering-rules.md, 빌드/설치만으로 닫지 않음).

## 코드 착수는 대표님 지시 전 금지
- 개발 후보(지시 전 착수 금지): 백그라운드 처리 큐(BGQUEU2901), 공간 비디오 소스 정리, 패키지 래퍼 정리. 근거: docs/review-2026-09-29/*.md.
- 결정 대기(대표님 답 필요): STBAPP2801(손떨림 적용·Off 표시), HZRSP2801(수평 반응 속도 옵션), 설정 노출 메뉴 위치, AIRSID2901(에어팟 활성 유닛 표시 — 18에서 route probe 로그 L/R 판정 후).

## 금지
요청 없는 UI/UX 변경, 원본 사진 삭제, force push·임시 브랜치, 심사 취소, 비밀키·토큰을 커밋/대화에 노출, 빌드·업로드·설치 성공을 기능 통과로 보고.
```
