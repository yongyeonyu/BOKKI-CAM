# ShotGuide 다음 채팅 실행 프로토콜

`/Users/u_mo_c/Documents/taption cam`에서 ShotGuide 개발을 이어서 진행한다.

- 인계 ID: `REL91HOF01`
- 갱신일: 2026-09-01 KST
- 대표님을 “대표님”으로 부르고 보고는 짧고 결론 중심으로 작성한다.

## 시작 프로토콜

1. 루트 `AGENTS.md`, 이 문서, `temp.md`를 전체 읽는다.
2. `git status --short --branch`, `git rev-parse HEAD`, `git rev-parse origin/main`, 원격 `main`을 직접 대조한다.
3. 임시 브랜치를 만들지 않고 `main`에서 한 번에 하나의 원자 아이템만 처리한다.
4. dirty 변경은 사용자 소유로 보고 임의 폐기하거나 다른 아이템에 섞지 않는다.
5. 연결 iPhone/iPad, 설치 버전, App Store Connect 상태는 이 문서가 아니라 live readback으로 다시 확인한다.
6. 설치·launch·센서 frame·실제 touch·저장 파일·TestFlight processing·Internal 연결은 각각 별도 gate로 판정한다.

## 현재 기준선

- 직전 구현 기준: `main == origin/main == 5da6e033aa194f01be9c64971b51bdf8be5234c4`
- 직전 커밋: `CAM91SHT14 restore shutter tap through mode picker`
- release candidate: `1.0.0 (57)`; 앱·Capture Extension·Controls Extension·Watch의 build를 모두 57로 맞춘다.
- ASC 조회 시 build 56이 최신 `VALID`였으므로 57을 선택했다.
- 이 문서와 build 57을 포함한 release source SHA, archive, iPhone 및 TestFlight 증거는 아래 “build 57 배포 readback”에 최종 기록한다.

## 완료된 최신 실기기 증거

- iPhone 14 Pro CoreDevice: `C44AF739-127D-572D-AD83-417C7E879045`; 연결 상태는 매번 재확인한다.
- 전체 노출 11개 모드 순회 XCTest: 53.824초, 1/1 pass, 18회 전환에서 mode/graph/foreground 일치.
- single LUT portrait/landscape 방향: 30.468초, 1/1 pass; native/LUT TOP·framing·mirror 일치.
- MultiPhoto 3-role portrait TOP·AF 좌표: 14.955초, 1/1 pass; generation 1/2/3, black/fallback/stale/render failure 0.
- MultiPhoto focus/LOCK: 14.766초, 1/1 pass; 중앙 AF 약 369ms, stale/runtime error 0.
- `CAM91SHT14`: 셔터와 mode-picker gesture 충돌을 수정했다. MultiPhoto 실제 촬영 15.056초 1/1 pass로 3-role 저장과 idle 복귀를 확인했고, recent/shutter/flip 시작 모드 drag도 14.701초 1/1 pass였다.
- 핵심 증거: `/tmp/CAM91GAT05-modes.xcresult`, `/tmp/CAM91LUT09-lut.xcresult`, `/tmp/CAM91MUL12-multiphoto.xcresult`, `/tmp/CAM91AFF13-focus.xcresult`, `/tmp/CAM91SHT16-capture.xcresult`, `/tmp/CAM91SHT16-mode-drag.xcresult`.

## 다음 원자 아이템

`BTNFIX8311`의 남은 일반 사진·영상 셔터 gate 하나만 먼저 처리한다.

- 일반 사진: 실제 중앙 탭에서 `idle → busy → idle`, Photos/원본 저장, preview 복귀, 오류 0을 확인한다.
- 일반 영상: 실제 중앙 탭에서 `idle → recording → idle`, MOV duration/영상 decode/오디오 track/A·V PTS를 확인한다.
- mode drag 직후 셔터 탭이 누락되지 않는지 확인한다.
- MultiCam 녹화 중 사진이 미지원이면 무음 반환하지 말고 명시적 비활성 또는 안내 정책을 확정한다.
- 실패 시 같은 원자 아이템 안에서 로그 원인 → 최소 수정 → focused test → 동일 실기기 재검증 순서로 닫는다.

이 gate 뒤에는 `CAM91BEN01`의 망원 AF·화질, 나머지 모드별 저장 방향, 30분 영상 에이징을 성능 → 화질 → 발열 순으로 직렬 진행한다. 다른 `temp.md` 항목은 완료 근거 없이 삭제하거나 중복 구현하지 않는다.

## 계속 지킬 규칙

- 새 요청은 영문+숫자 10자리 ID와 원인·해결·검증안을 `temp.md`에 먼저 기록한다.
- 대표님의 `ㄱㄱ` 또는 전체 실행 승인 범위만 구현한다.
- SOL·고속 모델을 사용하지 않는다. 병렬 분석은 Luna 최대 2개이며 메인만 코드를 수정한다.
- 임시 브랜치와 범위 밖 UI/UX 변경을 금지한다.
- 소스 편집은 `apply_patch`를 사용하고 관련 없는 dirty hunk를 보존한다.
- 원자 아이템마다 focused test → 영향 target Debug/Release → `git diff --check` → commit → clean `main` push를 지킨다.
- TestFlight는 upload 성공으로 닫지 않는다. `VALID`, `ShotGuide Internal` 연결, 그룹 빌드 목록과 내부 테스터 화면 노출을 readback한다.
- `temp.md`는 문서의 구현·자동·실기기·배포 합격 기준을 모두 통과한 section만 삭제한다.

## build 57 배포 readback

- release source SHA: 배포 완료 후 기록
- archive 및 앱 실행 파일 해시: 배포 완료 후 기록
- iPhone 설치·launch·crash readback: 배포 완료 후 기록
- ASC build ID·processing·beta 상태: 배포 완료 후 기록
- `ShotGuide Internal` 그룹 빌드·테스터 노출: 배포 완료 후 기록
