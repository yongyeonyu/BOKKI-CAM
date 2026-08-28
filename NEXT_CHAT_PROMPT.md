# ShotGuide 다음 채팅 시작 프롬프트

ShotGuide 개발을 이 저장소에서 이어서 진행해줘.

## 작업 경로

`/Users/u_mo_c/Documents/taption cam`

## 시작 시 반드시 확인

1. 저장소 루트의 `AGENTS.md`가 있으면 먼저 전체를 읽는다. 현재 체크아웃에는 파일이 없으므로 아래 운영 규칙을 그대로 적용한다.
2. `temp.md`를 읽고 가장 위의 최우선 미완료 계약부터 처리한다.
3. `git status --short --branch`, `git rev-parse HEAD`, `git rev-parse origin/main`으로 live 상태를 다시 확인한다.
4. 기능 기준 최신 커밋은 `c5fadeb Stabilize camera transitions and dual recording`이다. 이 인수인계 문서만 추가된 후속 HEAD가 있을 수 있으므로 시작 시 실제 SHA를 우선한다.
5. 임시 브랜치를 만들지 말고 `main`에서만 작업한다.

## 현재 Git 상태

- `main`과 `origin/main`은 동기화된 상태로 인수인계한다.
- 기능 기준 최신 커밋: `c5fadeb`
- 해당 커밋의 핵심: 카메라 시작·종료·모드 전환 경합 복구, 듀얼 녹화 안정화, LUT 변경 시 방향 transform 중복 제거, 실기기 reliability harness 보강.
- `STAB3X8281`과 `CLNPUSH828`은 완료 항목이므로 `temp.md`에서 삭제했다. `REVIEW8271` 완료 작업도 다시 구현하지 않는다.

## 2026-08-28 완료 상태

- LUT 선택 자체와 카메라 방향은 무관해야 하는데 단일 카메라 LUT preview 경로에서 방향 transform을 다시 적용해 화면이 회전하던 결함을 수정했다.
- 실기기 iPhone 14 Pro에서 최신 소스 기준 FHD60 60초 strict soak를 통과했다.
- 같은 iPhone에서 모드 전환 100회, 전·후면 카메라 전환 100회, 회전 5회, LUT 변경 4회, background/foreground 2회와 마지막 실제 녹화·waveform·MOV readback·staging 삭제를 모두 통과했다.
- FHD30 60초·600초와 FHD60 60초·600초 strict 실기기 검증은 통과했다. 전·후면 4K30 HEVC 동시 저장은 iPhone 14 Pro에서 encoder back-pressure와 실측 FPS 부족으로 strict 지속 인코딩 미지원 판정이다. 자동 1080p 전환을 성공으로 취급하지 않는다.
- 검증 완료: `ShotGuideCameraKit` 55 tests, 독립 패키지 19 suites/41 tests, 앱 단위 테스트 74/74, Simulator Debug build, generic iOS arm64 Release build, static analyze.
- Simulator 결과는 센서·실기기 합격 근거가 아니다.

## iPhone 직접 설치 상태

- 대상: iPhone 14 Pro, CoreDevice `C44AF739-127D-572D-AD83-417C7E879045`, Xcode destination `00008120-00092C3E14F0201E`.
- 최신 `c5fadeb` 소스를 signed Debug로 빌드해 `ShotGuide 1.0.0 (27)`을 직접 설치했다.
- 설치 readback, launch, 실행 프로세스 readback까지 완료했다.
- 이번 직접 설치 후 수동 화면 터치 검증은 별도 게이트이며 완료로 간주하지 않는다.
- iPad 최신 소스 설치·launch·센서·터치 검증도 별도 미완료 게이트다.
- ShotGuide UI test runner는 정리 과정에서 iPhone에서 제거했다.

## TestFlight 상태와 주의

- 기존 TestFlight `1.0.0 (27)`은 `VALID`이며 `ShotGuide Internal`에 연결·노출된 기록이 있다.
- 현재 직접 설치한 build 27은 최신 로컬 소스로 다시 빌드한 Debug이고, 기존 TestFlight build 27과 동일 바이너리라고 간주하면 안 된다.
- 다음 TestFlight 배포는 App Store Connect의 실제 다음 사용 가능 build 번호를 확인해 증가시킨다.
- 업로드 성공으로 끝내지 말고 처리 완료, `ShotGuide Internal` 그룹 연결, 그룹 빌드 및 테스터 화면의 `테스트 중` 노출까지 readback한다.
- TestFlight 설치, 앱 launch, 실제 터치는 각각 별도 검증 게이트다.

## 정리 완료

- ShotGuide 전용 `ShotGuide-RESUI` Simulator 기기와 데이터 삭제.
- 모든 로컬 패키지 `.build/.swiftpm`, 생성된 Xcode `project.xcworkspace/xcuserdata`, 직접 설치용 DerivedData 삭제.
- iPhone의 `ShotGuideUITests-Runner` 삭제.
- 소스, `temp.md` 미완료 큐와 필요한 검증 기록은 보존했다.
- 다른 프로젝트의 booted Simulator와 파일은 건드리지 않았다.
- 다음 빌드·테스트 시 삭제한 캐시는 정상적으로 재생성된다.

## 다음 최우선 작업

- `temp.md` 맨 위의 `TMPCL828C1`이 단일 0순위 구현 계약이다.
- 이 계약은 출력·실제 포맷 목록·MultiPhoto graph·PiP 후처리·AV1/HEVC 폴백·처리 전 원본·오디오 결과 정책의 최신 통합 기준이다.
- 오래된 개별 항목과 문구가 충돌하면 `TMPCL828C1`의 폐기·경계 문구를 우선한다.
- `RESCH82801`의 해상도 1회 적용/source-of-truth 문제, `SOAK30M828`·`SOAK10M801` 장시간 실기기 검증은 아직 미완료다.
- 구현 전에 객관식 인터뷰가 필요한 애매한 부분을 먼저 정리하고 대표님의 숫자 답변을 받은 뒤 진행한다.

## 운영 규칙

1. 모든 새 요청에 영문+숫자 10자리 고유 ID를 붙인다.
2. 요청은 바로 구현하지 말고 먼저 `temp.md`에 원인·해결·검증안을 등록한다.
3. 대표님이 `ㄱㄱ` 또는 `전체 진행`을 승인하면 우선순위를 계획하고 통합 가능한 항목을 묶어 실행한다.
4. 하위 에이전트가 필요하면 Luna만 사용하고 SOL·고속 모델은 사용하지 않는다.
5. 임시 브랜치는 금지하며 필요하면 먼저 대표님에게 묻는다.
6. 질문은 쉬운 객관식으로 만들고 답변은 숫자로 받는다.
7. 완료 항목은 `temp.md`에서 삭제한다.
8. 요청 범위만 수정하고 임의 UI/UX 변경은 사전 승인 없이 하지 않는다.
9. 관련 파일만 커밋하며 unrelated dirty work를 보존한다.
10. 불필요·임시·재생성 가능 파일은 정확한 소유 범위를 확인한 뒤 삭제하되 소스·학습 데이터·사용자 결과·릴리스/검증 증거와 진행 중 작업은 보존한다.
11. 실기기 결과와 Simulator 결과를 반드시 구분한다.
12. 최종 보고는 짧게 결론 중심으로 작성한다.

## 첫 실행

```sh
cd '/Users/u_mo_c/Documents/taption cam'
git status --short --branch
git rev-parse HEAD
git rev-parse origin/main
sed -n '1,120p' temp.md
```

그다음 `TMPCL828C1`의 현재 계약과 겹치는 하위 항목을 읽고, 미확정 사항만 숫자 객관식으로 인터뷰해줘.
