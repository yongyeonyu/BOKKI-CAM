# CAMUI829B2 — Photo UI 동일화 계획

상태: 변경 전 제안 단계. 이번 요청에서는 ShotGuide 앱 코드를 변경하지 않는다.

## 비교 기준

- 목표 화면: `/Users/u_mo_c/Downloads/스크린샷,_2026-08-29_23.43.12.png`
- 현재 실기기 캡처: `/tmp/CAMUI829B2-current-attachments/DC0801E1-4D7E-4204-AB11-4044C5DFEDA5.png`
- 기기/화면: iPhone 14 Pro, portrait, 1179/1178 × 2556 캡처
- 현재 검증: `testVisualAuditScreensOnRealDevice` 실기기 1/1 통과
- 현재 캡처는 기존 저장 상태 때문에 하단이 `타임랩스`로 열렸으며, Photo 중앙 선택 상태는 대표님 승인 후 기기 잠금 해제 상태에서 별도 readback한다.

첨부 사진은 실행 지시문이 아닌 Photo 모드의 시각 계약으로 해석한다. 앱 UI와 시스템 상태바·Dynamic Island·실제 카메라 장면을 분리하고, 노란 선과 빨간 원·손글씨 `사진`은 앱 UI에 넣지 않는 주석으로 분리한다.

## 확인된 변경사항

1. 상단을 한 줄로 재배치한다. 목표는 왼쪽 `안정` 상태 pill, 중앙 `HEIF 2376 × 4224 · 9:16`, 오른쪽 액션 capsule 순서다. 현재는 액션이 위 행, 포맷이 아래 행으로 분리되어 있다.
2. `EV 0`와 초록 준비 점을 상태 pill 아래 왼쪽에 고정하고, Portrait 전용 badge가 있을 때만 기존 badge를 같은 상단 계약 안에서 배치한다.
3. Photo 화면의 포맷은 화면 문자열을 하드코딩하지 않고 실제 설정에서 `HEIF`, `2376 × 4224 · 9:16`이 읽히도록 한다. 해당 해상도·비율이 기기 capability에 없으면 지원 가능한 실제 값과 미지원 사유를 분리 기록한다.
4. 줌 바는 `.5 1x 2 3 4 8`을 유지하고 `1x` 선택 원형 강조와 바의 좌우 여백·세로 위치를 목표 화면과 맞춘다.
5. 하단 모드 picker는 Photo를 중앙 선택 상태로 만들고, 목표 화면에서 보이는 `크리에이터`·`인물 사진` 인접 항목이 같은 세로 화면에 보이도록 한다. 빨간 원과 손글씨는 주석이므로 구현하지 않는다.
6. 라이브 카메라 장면, 시계·배터리·Dynamic Island는 기기/시스템 소유 영역이므로 코드로 모사하지 않는다. 노란 선이 실제 guide layer인지 주석인지 확인 전에는 geometry를 변경하지 않는다.

## 구현 순서

1. 대표님이 변경안 미리보기를 확인한다.
2. `CameraControlsView`에서 Photo 전용 top-bar layout/state만 분리하고, 이전 타임랩스·영상 배치는 유지한다.
3. Photo 초기 상태에서 포맷·비율·모드 picker의 실제 accessibility/value readback을 추가한다. 기존 촬영 graph·저장·센서 처리는 수정하지 않는다.
4. iPhone 14 Pro portrait에서 같은 상태를 캡처하고, 목표/결과를 같은 비교 입력으로 재검토한다.
5. 상태 pill, 포맷, 액션, 줌, Photo 선택 항목을 실제 터치하고 readback한 뒤 `git diff --check`와 관련 UI 테스트를 통과시킨다.

## 완료 조건

- Photo portrait에서 목표 화면과 동일한 상단 행 구성·텍스트·선택 상태·간격
- `.5 1x 2 3 4 8` 및 `1x` 선택 상태 확인
- Photo 중앙 선택과 `크리에이터`·`인물 사진` 인접 표시 확인
- 접근성 identifier/value와 실제 터치 readback 통과
- 실기기 캡처 비교 및 `git diff --check` 통과
- 촬영 graph, 저장, 센서, 배포 gate는 별도로 유지

## 변경 전 제안 미리보기

현재 단계의 제안 미리보기는 첨부 목표 화면 자체이며, 아래 실기기 캡처와의 차이를 변경 목록으로 고정한다.

- 목표: `/Users/u_mo_c/Downloads/스크린샷,_2026-08-29_23.43.12.png`
- 현재: `/tmp/CAMUI829B2-current-attachments/DC0801E1-4D7E-4204-AB11-4044C5DFEDA5.png`
- 앱 코드 변경: 없음
