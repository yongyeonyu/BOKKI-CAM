# ShotGuide 개발 상태 — 2026-10-03 / FINREV1003

## 현재 상태

- 저장소 main 기준414080d 이후 누적 기능 변경을 함께 검토했습니다. 현재1.0.2(12) 검증·배포 중이며 완료 상태는 test.md FINREV1003과 최종 Git/API readback을 따릅니다.
- 현재 심사 제출은1.0.2(11), 제출ID `ddbe7a1d-2908-455f-8bcd-626e7a56b4a8`입니다. 이번 요청은 TestFlight 빌드업이며 진행 중인 심사 제출은 변경하지 않습니다.
- 파노라마·공간 카메라·심박수/Apple HealthKit은 제거 상태를 유지합니다. iPhone 전용 앱 archive에 Watch가 포함되지 않는지 검증합니다.
- 기존 사용자 삭제 `.kiro/settings/cli.json`, `docs/kiro-handoff-prompt.md`를 보존합니다. temp.md는 Git 제외 로컬 요청 목록, test.md는 추적 검증 근거입니다.

## 이번 배포에 포함할 누적 변경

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

- 이번 최종 자동 검증 결과는 test.md FINREV1003에 실행 명령·artifact와 함께 기록합니다. 과거 검사와 이번 실행을 합쳐 단일 suite 통과라고 표시하지 않습니다.
- iPhone11 Pro는 개발 빌드 설치·정상 실행 및 허용된 native 테스트에 사용합니다. 촬영 조작은 대표님이 합니다. UI Automation 허용이 막히면 본문0건으로 기록하며 simulator UI와 구분합니다.
- iPhone18 Pro Max는 사용자가 현재 연결 어렵다고 답했습니다. 다시 연결을 반복 요청하거나 설치/기능 통과로 보고하지 않고 pending으로 인계합니다.
- 모드 전환 성능 기준은 MODBEN1002의11 Pro42방향×3회입니다. 전체 중앙값892→836ms, MultiCamera→Creator1295→642ms였으며 모든 전환350/600ms 목표 달성은 미확인입니다. 이번 구조 추출을 별도 실기기 속도 개선으로 주장하지 않습니다.

## 다음 실기기 확인

1. 11/18에서 Creator 녹화→종료→원본/PiP/HUD 앨범 저장본 확인,3/2/1·가사·처음/끝 정지·가로/키보드 확인.
2. 멀티캠 실시간 후보와 백그라운드 fallback 빈도·최종 코덱/해상도/FPS/비트레이트/HDR·오디오 정렬 및 원본 보존 확인. 지원18에서 GPU delivery,11 CPU 및 expiration/relaunch 복구를 따로 판정.
3. 모드 전환/렌즈 판정/인물 효과·진동/마이크 및 실제 속도/GPS 지도 확인. UI 편집 위치·PiP 크기가 저장본과 일치하는지 확인.

오래된 미완료 요청의 원인·해결·검증 기준은 [pending-validation.md](review-2026-10-03/pending-validation.md)에 보존했고 temp.md에 모든 ID 색인을 남겼습니다. 기존 결정 대기는 STBAPP2801, HZRSP2801, 노출 메뉴 위치, AIRSID2901(18 L/R 로그 비교)입니다. 제거 기능이나 대체된 접근 진동은 과거 요청만 보고 재추가하지 않습니다.

## 문서

[README.md](README.md) → [engineering-rules.md](engineering-rules.md) / [development-validation.md](development-validation.md). 새 채팅 시작 프롬프트는 [chatgpt-handoff-prompt.md](chatgpt-handoff-prompt.md)입니다.
