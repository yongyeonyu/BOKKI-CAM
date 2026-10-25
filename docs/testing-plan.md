# BOKKI CAM 테스트 계획 — TEST1024A

기준 HEAD `8c0c425` · 작성 2026-10-24 · 관련: [ux-optimization-plan.md](ux-optimization-plan.md) · [design-system.md](design-system.md) · [engineering-rules.md](engineering-rules.md) §2

## 요약

테스트 자산은 적지 않다(단위 834, UI 239, 패키지 22타깃). 문제는 **자산이 아니라 실행 가능성**이다. 세 개의 구조적 공백이 있고, 이번에 그중 하나를 메웠다.

| 공백 | 상태 | 영향 | 이 계획의 조치 |
|---|---|---|---|
| 패키지 전체를 macOS에서 빌드할 수 없다 | 🔴 그대로 | 정책 테스트 22타깃이 기기 없이는 못 돈다 | Phase 1에서 플랫폼 분리 |
| 아이폰 11 UI 자동화 비활성 | 🔴 그대로 | 화면 검증이 수동 의존 | Phase 3(대표님 설정 변경 필요) |
| 시뮬레이터 생성에 사전 승인 필요 | 🟡 규칙 | 대체 검증 경로 없음 | 승인 시에만, 용도 종료 후 폐기 |
| 디자인 토큰 검사를 돌릴 방법이 없었다 | 🟢 **해결** | — | `Scripts/run_design_system_tests.sh` (24검사, macOS) |

원칙: **증거 등급을 섞지 않는다.** 빌드 성공, 로그 확인, 저장본 확인, 사용자 확인은 서로 다른 등급이며, 상위 등급 없이 하위 등급으로 기능을 통과시키지 않는다(`docs/engineering-rules.md` §2).

---

## 1. 인벤토리 (실측)

| 계층 | 자산 | 수량 | 실행 조건 | 현재 |
|---|---|---|---|---|
| L0 정적 | `Scripts/audit_design_tokens.sh` (신규), `Scripts/audit_camera_package_boundaries.sh` | 2 | 없음 | 토큰 ratchet 통과(93/72/75/59/27), 경계 감사는 소스 검사만 통과(매니페스트 검증 건너뜀) |
| L1 토큰 | `BokkiDesignSystemTests` + `RecordingElapsedClockTests` | 24 + 10 검사 | macOS | **34/34 통과** |
| L2 앱 단위 | `ShotGuideTests/*.swift` | 45파일 / 834 메서드 | iOS 기기 | **834검사 0실패** (11: 44 skip / 18: 40 skip) |
| L3 패키지 정책 | `ShotGuideCameraKit` testTarget | 22 타깃 | **macOS 가능(2026-10-24~)** | **749검사 0실패** |
| L4 실기기 | native 검사·로그·저장본 | — | iPhone 11 / 18 | D1~D19 미검증 |
| L5 UI 자동화 | `ShotGuideUITests` | 3파일 / 239 메서드 / 7 플랜 | iPhone 11 UI 자동화 On | **실행 가능(옵트인 env 필요)** |
| L6 사용자 수락 | 화면 확인 | — | 대표님 | 일부 대기 |

수량은 `grep -c "func test"` 기준 호출 지점 수다.

## 2. 계층별 역할과 게이트

| 계층 | 무엇을 증명하나 | 통과 표기 |
|---|---|---|
| L0 정적 | 리터럴이 늘지 않았다, 패키지 경계가 무너지지 않았다 | CI 게이트(빌드 전) |
| L1 토큰 | 대비·스케일·상태 규칙이 지켜진다 | 커밋 전 필수 |
| L2 단위 | 순수 로직·정책·상태 전이가 맞다 | 기능 로직 통과(화면 아님) |
| L3 패키지 | 모드·포맷·타임라인 정책이 맞다 | 기능 로직 통과(기기 아님) |
| L4 실기기 | 요청값=적용값, 저장본이 맞다 | **기능 완료**(§2 표의 로그/저장본) |
| L5 UI | 화면 배치·상태·입력이 실제로 동작한다 | **화면 완료** |
| L6 사용자 | 대표님이 의도대로 동작함을 확인 | 최종 |

L2·L3 통과를 L4·L5 대신 쓰지 않는다. 반대로 L4만으로 L5를 대신하지 않는다(레이아웃 회귀는 로그에 안 남는다).

## 3. 기기 매트릭스

| 목적 | iPhone 11 Pro (A13) | iPhone 18 Pro Max |
|---|---|---|
| 성능 기준 | **필수** — 모든 성능 판정의 기준기 | 참고 |
| 기능·호환 | 필수 | **필수** — 신형 렌즈·포맷 |
| 2026-10-24 실측 | 834검사 0실패(44 skip) | 834검사 0실패(40 skip) |
| 저장본 확인 | 필수 | 필수 |
| UI 자동화 | 가능(2026-10-24 활성 확인) | 가능하나 **초기화 timeout 빈발** — 잠금 해제·화면 켜짐 필요 |

- 기기 UDID는 `New_Chat.md` 기준. 연결 불가를 시뮬레이터로 대체하지 않는다(`SIMRUL1003`).
- 시뮬레이터가 필요하면 용도·대상·예상 용량을 먼저 설명하고 승인을 받은 뒤, 용도 종료 시 생성 산출물을 폐기한다.
- 모든 측정에 발열·저전력·전원·장면 조건을 기록한다. 조건 없는 수치는 비교 불가로 표시한다.

## 4. 릴리스 게이트

| 게이트 | 요구 증거 | 이번 계획에서 담당 |
|---|---|---|
| G1 컴파일 | `** BUILD SUCCEEDED **` (기기 목적지) | L0 이후 상시 |
| G2 토큰·정적 | `audit_design_tokens.sh` exit 0, 24검사 통과 | L0·L1 |
| G3 로직 | 대상 단위·정책 테스트 통과 | L2·L3 |
| G4 기기 동작 | 요청값→적용값 로그, 시작/전환 시간 | L4 |
| G5 저장본 | 방향·해상도·FPS·오디오·색 | L4 |
| G6 화면 | 배치·상태·입력, 스크린샷/녹화 | L5 또는 수동 |
| G7 사용자 | 대표님 확인 | L6 |

출시 판정은 **G1~G7 중 해당 기능에 필요한 등급이 모두 충족**될 때만 내린다. 4K 4:3 저장은 G5, 시작 실패 표시는 G4+G6, 디자인 토큰은 G2다.

## 5. UX 항목별 검증 방법

| 항목 | 검증 계층 | 방법 | 합격선 |
|---|---|---|---|
| UXOPT01 시작 체감 | L4 + 계측 | 콜드 스타트 3회, `camera_start_ready`까지 | 중앙값 ≤ 1.2s, 초기화 중 메인 IO 0 |
| UXOPT02 시작 실패 | L4 + L6 | 실패 주입 후 첫 상태 표시·총 대기 | ≤1.5s / ≤6s |
| UXOPT03 녹화 시간 | **L3 신규** | `RecordingElapsedClock`을 패키지 순수 타입으로 분리해 틱 유실·일시정지·재개 시나리오 검사 | 10분 오차 ≤ 0.5s |
| UXOPT04 편집 모드 | L5 또는 수동 | 4개 경로 각각 진입→해제 | 4/4 해제 |
| UXOPT05 상태 어휘 | L1 + 감사 | `BokkiControlState` 검사 + 표본 20개 감사 | 사유 누락 0 |
| UXOPT06 크롬 토큰 | L0 + L6 | ratchet 감소 + 전후 스크린샷 | white_opacity 감소, 시각 회귀 0 |
| UXOPT07 가독성 | L0 + L6 | 스크림 없는 프리뷰 텍스트 감사 | 0건, 최소 10pt |
| UXOPT08 터치 | L0 + 수동 | 레이아웃 감사 + 한 손 5회 | 44pt, 8pt 간격 |
| UXOPT09 모드 전환 | L4 | 10회 반복 로그 | ≤0.35s / ≤0.6s |
| UXOPT10 설정 탐색 | 감사 | 2탭 초과 목록·중복 조작 표 | 중복 0 |

**UXOPT03이 이 계획의 핵심 설계 포인트다.** 시간 계산을 뷰·컨트롤러에서 떼어 패키지의 순수 타입으로 만들면, 기기 없이도 틱 유실·백그라운드·일시정지 시나리오를 검증할 수 있다. 지금은 이 계산이 컨트롤러 안에 있어 기기에서만 확인 가능하다.

## 6. 실행 절차

### Phase 0 — 지금 바로 (기기 불필요)

```bash
cd "/Users/u_mo_c/Documents/BOKKI Cam"
Scripts/audit_design_tokens.sh            # 리터럴 ratchet
Scripts/run_host_tests.sh                 # 디자인 토큰 24 + 녹화 경과 시계 10 = 34검사
Scripts/audit_camera_package_boundaries.sh
```

결과(2026-10-24 실행): ratchet 통과, 호스트 34/34 통과.

경계 감사는 이 Mac에서 매니페스트 검증만 건너뛴다. `swift package describe`가 SwiftPM 샌드박스를 쓰는데 이 환경에서 `sandbox_apply: Operation not permitted`로 실패하고, 해당 서브커맨드는 `--disable-sandbox`를 받지 않는다(exit 64). 스크립트는 이 상황을 감지해 경고를 출력하고 소스 검사만 수행한 뒤 "partially passed (source checks only)"로 끝난다. **매니페스트 검증을 포함한 "통과"로 표기하지 않는다.**

### Phase 1 — 호스트 단위 (기기 연결 후)

```bash
xcodebuild test -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination "platform=iOS,id=<iPhone11-UDID>" \
  -only-testing:ShotGuideTests -derivedDataPath /private/tmp/HZBLK92301-device-derived \
  -parallel-testing-enabled NO -allowProvisioningUpdates \
  OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'
```

- 실측(2026-10-24): 아이폰 11 Pro `834검사 44 skip 0실패`(370.8초), 아이폰 18 Pro Max `834검사 40 skip 0실패`(380.9초).
- **이 수치는 2026-10-26에 재현되지 않았다.** 같은 18 Pro Max에서 `855검사 44 skip 78실패`(30 메서드)가 나왔고, 실패분만 격리 재실행하면 13건으로 줄었다(17건은 앞선 스위트가 남긴 지도 미준비·카메라 점유 때문). 남은 13건은 세션 시작 직전 커밋 `9de3d6f`에서도 동일하게 실패한다 → **배치 1회의 실패 수를 회귀 지표로 쓰지 않는다.** 실패가 나오면 반드시 격리 재실행으로 확인한다. 상세: `docs/verification-history/2026-10-26-device-suite-18pm.md`.
- skip은 실패가 아니라 launch argument·권한 조건부 옵트인 검사다(`CameraProcessingTests` 22, `PhotoLibraryPlaybackTests` 5, `ApertureControlRenderTests` 4, `PhysicalAlbumReadbackTests` 3, `DeferredPhotoProcessingTests` 3, `CameraRecordingRepeatProbeTests` 3, `CameraFeatureModelsTests` 3, `MultiPhotoCaptureTimingTests` 2, `BubbleLevelHapticsTests` 1). 기기별 차이는 카메라 권한 승인 상태와 하드웨어 지원(예: 4K100+ 미지원 11) 때문이다.

- 빌드 잠금 확인 후 실행(`pgrep -fl "xcodebuild.*HZBLK92301"`).
- 834개 전체는 시간이 길다. UX 항목 관련 스위트부터: `CameraFeatureModelsTests`, `EnhancedMicrophoneRecorderTests`, 신규 `RecordingElapsedClockTests`.
- **서명 차단은 해소됐다(2026-10-24).** 원인은 Xcode에 Apple ID가 로그인되어 있지 않았던 것(`IDE.Identifiers.Prod` 빈 배열)이었고, `axony99@gmail.com` 로그인 후 자동 서명이 `com.bokkiyaw.cam` 전용 프로파일을 만들었다. 이제 `-allowProvisioningUpdates`가 동작한다. entitlement를 임의로 제거해 우회하지 않는다.
- **장시간 테이크 중 세션 인터럽트에 주의한다.** `capture_session_interrupted(reason=3)`가 테이크 도중 발생하면 프레임이 끊기고 오디오/비디오 길이가 어긋난다(서비스 레벨 테스트는 인터럽트 처리가 없어 이 형태로 실패한다). 앱은 `CameraCaptureController`가 녹화를 정상 종료한다. 같은 테스트가 어떤 실행에서는 통과하고 어떤 실행에서는 실패하면 코드가 아니라 이 인터럽트를 먼저 확인한다.
- **시뮬레이터로 대체할 수 없다.** 앱 타깃이 `ShotGuide/PiPScreenCaptureFallback.swift:9`에서 `import ScreenCaptureKit`을 무조건 수행하고, 이 프레임워크는 iPhoneSimulator SDK에 없다. 따라서 앱 단위 테스트는 실기기 전용이다.
- 패키지는 **2026-10-24부로 macOS에서 빌드·테스트된다**. `CameraMacroFocusControl.swift`를 `#if os(iOS)` + macOS 스텁으로 분리한 뒤 `swift build --disable-sandbox` → `Build complete!`, `swift test --disable-sandbox` → XCTest 689 + Swift Testing 60 = **749검사 0실패**(22개 테스트 번들). 이 실행으로 드러난 오래된 기대값 2건은 소스 변경 이력(UIPAN1018A 패널 300→460/100→160, QRLIVE1018A 사진 모드 메타데이터 출력)을 근거로 테스트를 갱신했다.
- 앱 단위 테스트(`ShotGuideTests`)는 기기 서명이 풀리기 전까지 **기존 부팅된 시뮬레이터**에서 돌린다. 새 시뮬레이터 생성은 SIMRUL1003에 따라 사전 확인이 필요하다.

### Phase 2 — 실기기 native·저장본 (두 기기)

- 기존 `Scripts/run_shotguide_ui_reliability.sh`를 `DESTINATION` 지정으로 사용.
- 성능/소크/최악 케이스는 환경변수(`SHOTGUIDE_RUN_PERFORMANCE`, `SHOTGUIDE_RUN_SOAK`, `SHOTGUIDE_RUN_WORST_CASE`)로 선택 실행.
- 각 실행 전 기기 현재 작업·잠금 확인, 실행 후 설정·앨범·큐 보존 확인.

### Phase 3 — UI 자동화 (조건 충족 시)

```bash
TEST_RUNNER_SHOTGUIDE_TEST_ALLVAL_PHYSICAL=1 xcodebuild test \
  -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination "platform=iOS,id=<iPhone11-UDID>" \
  -only-testing:ShotGuideUITests/ShotGuideUITests/<테스트명> \
  -derivedDataPath /private/tmp/HZBLK92301-device-derived \
  -parallel-testing-enabled NO -allowProvisioningUpdates \
  OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'
```

- 아이폰 11 UI 자동화는 2026-10-24 활성화 확인(초기화 timeout 없음).
- **환경변수 접두사 `TEST_RUNNER_`가 필수다.** 없으면 옵트인 게이트에서 0.1초 만에 skip되고 `TEST SUCCEEDED`로 보인다. 실제 실행 여부는 `Test Case ... passed (N초)`의 N으로 확인한다.
- `-allowProvisioningUpdates`를 빼면 서명 단계에서 실패한다. `-disable-sandbox`를 빼면 매크로 확장이 깨져 수백 개 오류가 난다.
- 활성화 후 `ShotGuideUITests` 플랜별 실행. 초기화 timeout이 반복되면 재시도하지 말고 원인을 기록한다.
- 자동화가 막혀 있는 동안은 **수동 체크리스트 + 스크린샷/화면 녹화**를 증거로 쓴다. 이를 "UI 테스트 통과"로 표기하지 않는다.

## 7. 증거 규약

| 항목 | 형식 |
|---|---|
| 기록 위치 | `test.md`에 `## <ID> — 제목`, 날짜·기기/OS/빌드·조건·명령·결과·artifact 경로 |
| artifact | `/private/tmp/SG2801-devlogs/<ID>/` (commands.txt, 결과 JSON, xcresult) |
| 화면 | `deliverables/ux/<ID>/before.png`, `after.png` (동일 장면·설정) |
| 실패 | 실패도 기록한다. 성공만 남기면 다음 사람이 같은 실패를 반복한다 |
| 수치 | 조건(발열·저전력·전원·장면) 없는 수치는 "비교 불가"로 표기 |

## 8. 중단 기준

- 같은 실패가 두 번 반복되면 패치를 반복하지 않고 원인을 다시 분석한다(§1-2).
- 다른 프로세스가 빌드 잠금을 소유하면 대기한다. 강제 해제하지 않는다.
- 패키지 전체 `swift test`는 2026-10-24부터 macOS에서 실행된다. 실패가 나오면 `--disable-sandbox` 누락인지 먼저 확인하고, 그다음 소스 변경 이력과 테스트 기대값을 대조한다. 기대값이 낡았으면 근거 커밋을 주석으로 남기고 갱신하며, 근거 없이 숫자를 맞추지 않는다.
- 기기 데이터(설정·앨범·큐·원본)를 초기화하는 테스트는 사전 승인 없이 실행하지 않는다.

## 9. 이번 사이클 체크리스트

- [x] L0 토큰 ratchet 기준선 수립·통과
- [x] L0 패키지 경계 감사 실행(소스 검사만 — 매니페스트 검증은 샌드박스로 건너뜀)
- [x] L1 호스트 34검사 실행 경로 확보(`run_host_tests.sh`)
- [x] G1 앱 전체 빌드 SUCCEEDED(2026-10-24, 2m55s)
- [x] UXOPT03용 `RecordingElapsedClock` 패키지 타입 + 호스트 테스트(10/10)
- [x] 패키지 macOS 빌드·테스트 가능(749검사 0실패, 22번들) — `CameraMacroFocusControl` 플랫폼 분리
- [x] 낡은 패키지 테스트 기대값 2건 정정(UIPAN1018A·QRLIVE1018A 근거)
- [x] Phase 1 앱 단위 테스트 실기기 실행(834검사 0실패)
- [x] UI 자동화 실행 확인 — 단, `TEST_RUNNER_SHOTGUIDE_TEST_ALLVAL_PHYSICAL=1`을 넘겨야 본문이 실행된다(없으면 0.1초 skip).
- [x] P0 UXOPT03 기기 측정(600초, 드리프트 0)
- [ ] P0 UXOPT01·02 측정(첫 프레임 예산·시작 실패 유도)
- [ ] UXOPT04 4경로 로그 실측
