# ShotGuide 새 채팅 인계 프로토콜

- 인계 ID: `REL907TF01`
- 갱신일: 2026-09-07 KST
- 작업 위치: `/Users/u_mo_c/Documents/taption cam`
- 목적: 새 채팅이 오래된 문서 상태를 추정하지 않고 현재 `main`, 구현 큐, 실기기 gate, TestFlight 상태를 안전하게 이어받는다.

## 새 채팅 첫 지시문

> `/Users/u_mo_c/Documents/taption cam`에서 ShotGuide 작업을 이어가세요. 루트 `AGENTS.md`, `NEXT_CHAT_PROMPT.md`, `temp.md`, `test.md`, `docs/development-validation.md`를 먼저 읽고, Git·기기·App Store Connect 상태는 live readback으로 다시 확인하세요. 임시 브랜치나 기존 dirty 변경 폐기 없이 `temp.md`의 미완료 항목만 우선순위대로 처리하고, 각 build/test는 전역 빌드 잠금을 사용하세요.

## 1. 시작 절차

1. 루트 `AGENTS.md`와 위 다섯 문서를 읽는다.
2. `git fetch origin main` 후 아래 상태를 확인한다.

   ```zsh
   git status --short --branch
   git rev-parse HEAD
   git rev-parse origin/main
   git worktree list --porcelain
   ```

3. `HEAD != origin/main`, 예상하지 않은 worktree, tracked dirty 파일이 있으면 덮어쓰지 말고 원인과 소유권부터 확인한다.
4. 연결 기기·잠금·Developer Mode·DDI·transport와 설치 앱 버전은 `devicectl`로 다시 읽는다. 이 문서의 과거 장치 ID를 재사용하지 않는다.
5. App Store Connect 상태는 API와 브라우저에서 필요 시 다시 읽는다. 문서보다 live 결과가 우선한다.

## 2. 현재 기준선

- release source는 `main == origin/main == a927ecf94c871030f9c344d132b172d797eb0d9f`, 단일 worktree였다. 이 문서 evidence commit은 live readback으로 확인한다.
- 이 문서의 최종 커밋 SHA는 문서 안에 자기 자신을 기록할 수 없으므로 새 채팅에서 반드시 live readback한다.
- build 90701의 archive source와 통합 구현 commit은 `a927ecf94c871030f9c344d132b172d797eb0d9f`이다.
- 현재 릴리스는 `ShotGuide 1.0.0 (90701)`이다.
- archive: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-07/ShotGuide-build90701-REL907TF01.xcarchive`
- ASC build ID: `b2dc5d80-291e-4d1c-9cd0-b6e232af426b`; 처리 상태 `VALID`.
- `ShotGuide Internal`: association POST `204`; API·브라우저에서 build 90701 `테스트 중`, 그룹 빌드 `71`, 내부 테스터 `1` 확인.
- 테스터 화면과 iPhone readback 모두 설치본 `1.0.0 (90701)`을 확인했고 앱 PID 3880 실행까지 통과했다. Photos 권한과 카메라 실물 검증은 별도 gate다.
- MapLibre/OpenCV dSYM 경고가 있었지만 Xcode upload와 export는 성공했고 ASC processing은 `VALID`이다.

## 3. 진실의 원본

- `temp.md`: 아직 끝나지 않은 요청만 둔다. 원인·해결·완료 기준을 유지한다.
- `test.md`: 실행된 테스트, 실기기, 저장물, 발열, 로그, 배포 gate의 근거 원본이다.
- `docs/development-validation.md`: 개발·검증 요약과 역사적 근거다.
- `NEXT_CHAT_PROMPT.md`: 작업 재개 절차다. 구체적인 pass/fail 수치가 충돌하면 `test.md`와 live readback을 우선한다.

## 4. 현재 구현 큐

`temp.md`의 live queue에는 `CAMSHIP971`, `SENMENU971`, `SENUPR0971`, `VIEWMAX971`, `COLMATCH71`, `UIENGL0971`의 실기기 방향·색상·저장·성능·600초 녹화 gate가 남아 있다. 아래 iPad·UI Automation gate도 그대로 보존한다.

### `DUSET90501`

- 부모 접근성 identifier가 자식 듀얼 설정 버튼 identifier를 덮어쓰던 문제는 소스에서 제거됐다.
- 남은 일은 잠금 해제된 iPad 실기기에서 동일 selector를 재실행해 preview 비중첩, 독립/공통 센서 정책, 세로·가로 10개 pane control을 확인하는 것이다.
- 직전 `r12`는 앱 실행 직전 iPad가 다시 잠겨 test body 전에 중단됐다. 앱 실패로 계산하지 않는다.

### `XCURE90501`

- iPad는 UI Automation 승인 후 test body 진입 이력이 있다.
- iPhone은 `localNetwork` transport에서 automation-mode 활성화 timeout이 반복됐다.
- iPhone을 유선 연결하고 잠금 해제·승인 상태에서 smoke부터 실행한 뒤 sensor, whole-mode, LUT, orientation, save matrix를 순서대로 재실행한다.
- 기기 암호는 원격으로 요청하거나 대신 입력하지 않는다.

우선순위는 iPhone 유선 UI Automation 복구, 실제 방향·색상·저장·600초 검증, `DUSET90501` iPad 재검증 순이다. 대표님의 새 요청이 들어오면 같은 규칙으로 `temp.md`에 새 10자리 ID를 먼저 추가한다.

## 5. 최근 구현 범위

- 센서 미리보기별 Resolution/FPS/Rotation 메뉴, HD 이하 펼치기, 저장 출력과 동일한 센서 회전·색공간, 선택 비율 최대 내접 미리보기.
- MultiPhoto 역할 기반 위치 교환·포맷 저장, Dual Aspect 실제 pane 메뉴, Time-lapse 잔여 회전과 중단 녹화 Photos journal 복구.

- 전체화면 preview·영문 mode rail·셔터 내부 선택 모드 표시와 time-lapse/slow-motion ruler 분리.
- Creator 편집 포커스·키보드 복귀, 마이크 준비·waveform, 앱 버전·빌드 번호 로그.
- cinematic graph crash·preview 교착·렌즈/FPS, LUT preview/still/video/dual 방향 처리.
- Dual Capture 방향·pane preview·설정 이동, PiP 합성·Creator 결과 허브.
- MultiPhoto 2+1 전체영역 layout, 15fps preview·background pause, rear-three sensor 유지.
- temporal video/audio denoise, RAW burst 계산사진, time-lapse 저조도·안정화 metadata.

정확한 commit과 테스트 경로는 `test.md`를 사용하고 이 목록만으로 완료를 재판정하지 않는다.

## 6. 실행 규칙

- 모든 새 요청에 영문+숫자 10자리 ID를 부여하고 `temp.md`에 원인·해결·완료 기준을 먼저 적는다.
- 대표님의 `ㄱㄱ` 또는 전체 진행 승인 뒤에만 큐를 실행한다.
- 임시 브랜치를 만들지 않는다. 범위 밖 UI/UX 변경과 기존 dirty 변경 폐기를 금지한다.
- 편집은 `apply_patch`를 사용하고 불필요한 래퍼·중복 확인 코드를 추가하지 않는다.
- build/test 전에는 다음 잠금을 사용하며 기존 소유 작업을 중단하지 않는다.

  ```zsh
  source '/Users/u_mo_c/Documents/taption studio/ios/Scripts/build_lock.sh'
  export TAPTION_BUILD_LOCK_TIMEOUT=3600
  taption_build_lock_acquire
  trap 'taption_build_lock_release' EXIT INT TERM
  ```

- 검증 순서는 원인 재현 또는 source audit → 최소 수정 → focused test → 영향 target 검증 → 실기기 readback 순이다.
- 완료한 `temp.md` section만 삭제한다. 환경·잠금·권한 때문에 test body 전에 멈춘 결과는 pass가 아니다.
- 문서 변경만 있는 작업은 `git diff --check`와 링크·기준선 대조를 수행하고 불필요한 앱 rebuild는 만들지 않는다.

## 7. 판정 분리

- source/build
- archive/signature
- upload/processing
- Internal group API
- ASC browser build/tester 화면
- developer-signed install/readback
- TestFlight-client install/readback
- launch
- XCTest 본문
- 실제 touch/render
- sensor frame·Photos/MOV·audio/PTS
- thermal/soak

한 항목의 pass를 다른 항목의 pass로 합치지 않는다. 특히 TestFlight는 upload 성공만으로 닫지 않고 `VALID`, `ShotGuide Internal` 연결, 그룹 빌드 목록과 테스터 화면 노출까지 확인한다.

## 8. 종료 절차

1. 요청 범위의 테스트와 readback을 기록한다.
2. 완료 항목만 `temp.md`에서 제거한다.
3. `git diff --check` 후 요청 ID가 포함된 원자 커밋을 만든다.
4. `main`을 푸시하고 local/remote SHA 일치와 clean worktree를 확인한다.
5. source/build/배포/기기 gate를 분리해 한 줄로 보고한다.
