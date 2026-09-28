# ShotGuide / YYY CAM 개발 현황 — 2026-09-29

## 출시
- App Store 1.0.1(2): 2026-09-28 16:53 KST 심사 제출, 승인 후 자동 출시. 앱 6804921457. 상태는 ASC에서 다시 확인한다.
- 제출 소스는 `731f90f`(= origin/main). 이후 개발분은 제출본에 없다.
- TestFlight 1.0.1(3)은 대표님 지시로 보류("배포는 나중에").

## Git
- 2026-09-29 작업 전부를 로컬 main에 커밋. origin/main(`731f90f`)보다 3커밋 앞섬(`89d05dd` 동작 버튼·AirPods 트랙, `4b5e4f6` 빌드 번호 3, 이번 커밋). 원격 반영은 인계받은 쪽에서 한다.
- 과거 문서(검증표·리뷰)는 `git show 4b5e4f6:docs/<파일>`.

## 2026-09-28~29 작업 (빌드·설치 완료, 실기기 확인은 test.md 기준)
- 야간(저조도) 전 모드 + 적응형 노출 상한(NGHTHZ2801), 버블 햅틱(BUBHAP2801), 사진 부분 LUT(LUTPHT2801)
- 조리개: HW(iOS 27 가변 조리개)/SW(심도 흐림) 전 모드(APRALL2801), 렌즈 자동 정렬(APRLNS2801), 전 범위·연속·OFF=Auto(APRFIN2801), 상단 HW/SW 배지(APRBDG2801)
- 시네마틱 피사체 갱신 분리(FOCMNU2801), AirPods 마이크 카드(AIRWGT2801), 처리 큐 자동 재시도·삭제(QRETRY2801)
- 렌즈·배율·물리/디지털 표시 전 모드(ZMRDBK2801), 망원 물리 판정 수정(ZMPHYS2801, **실기기 확인 완료**)
- 사진 수평고정↔Live Photo 상호 배타(PHHZLV2801), 수평 출력 해상도 라벨(PHRES2801), 수평 Video 1:1(VID11R2801)
- 상단 메뉴 균등 간격·한 줄 맞춤(TOPBAR2801)
- 공간 비디오: 모드 목록에서 제거(SPTDEL2801 1단계). 소스 삭제는 중단된 상태
- 파노라마: 셔터 정지 상태 표시, 원인 진단 로그 추가(PANOFX2801). 엔진이 모든 프레임을 거부하는 원인은 미해결

## 다음 후보(미착수)
- 모드 전환 속도(11 Pro), 백그라운드 큐, 전 기능 실기기 검증. 상세는 [chatgpt-handoff-prompt.md](chatgpt-handoff-prompt.md).

## 대표님 결정 대기
- STBAPP2801 손떨림 "적용 · Off" 표시, HZRSP2801 반응 속도 옵션, 설정의 노출 메뉴 위치.

## 문서
- 시작점: [README.md](README.md). 규칙: [engineering-rules.md](engineering-rules.md). 명령: [development-validation.md](development-validation.md).
