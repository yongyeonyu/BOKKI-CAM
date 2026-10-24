# BOKKI CAM 새 채팅 인계 — 2026-10-25

아래 상태를 확인하고 사용자가 요청하는 다음 ShotGuide 작업을 이어가 주세요. 완료된 업로드·심사 제출·촬영 스크립트를 다시 실행하지 마세요.

## 지금 할 일 — 머지

- 브랜치: **`feat/uxopt-and-lidar-depth-2026-10-25`** (origin에 푸시 완료, `main` 기준 2커밋 앞섬)
- PR 열기: https://github.com/yongyeonyu/BOKKI-CAM/pull/new/feat/uxopt-and-lidar-depth-2026-10-25
- 커밋:
  1. `84fdea7 feat(ux): UXOPT05/UXOPT09 control-state unification and design-system delivery` (58 파일)
  2. `d679fb3 fix(lidar): depth monitor starts without a lens change` (7 파일)
- main에 머지한 뒤에는 브랜치를 삭제하고 `temp.md`·`test.md`의 열린 항목을 이어가세요.

## 프로젝트와 우선 원칙

- 저장소: `/Users/u_mo_c/Documents/BOKKI Cam`, 앱 BOKKI CAM, bundle `com.bokkiyaw.cam`, Team `4FWG8XXYM7`, iCloud 컨테이너 `iCloud.com.bokkiyaw.cam`. 타깃·모듈명은 아직 `ShotGuide`.
- 먼저 `AGENTS.md`, `docs/engineering-rules.md`를 읽으세요. 명령은 `docs/development-validation.md`, 열린 요청은 `temp.md`, 결과는 `test.md`에서 해당 ID 부분만 찾으세요.
- 새 작업에는 영숫자 10자리 ID와 원인·해결·검증 기준을 temp.md에 먼저 남기고 완료 근거는 test.md에 기록하세요.
- **"BUILD SUCCEEDED"는 통과가 아닙니다.** 실기기(아이폰 11 Pro + 아이폰 18 Pro Max)에서 기능을 확인해야 합니다.
- 새 컨트롤·메뉴·설정 항목은 요청 없이 추가하지 마세요(`UIMIN1017A`). 시뮬레이터 생성은 사전 승인 필요(`SIMRUL1003`).
- 커밋·푸시·배포는 사용자 요청이 있을 때만 합니다. 이번에는 사용자가 명시적으로 요청했습니다.

## 이번에 수정한 것 — LIDAR1024T (대표님 신고)

- 신고: "라이다 화면 미리보기는 센서를 한 번 변경을 해 줘야 그때부터 나오는 버그가 있음."
- **원인**: 깊이 모니터가 켜져 있으면 이 앱은 세션을 **후면 LiDAR 깊이 카메라**로 만든다(`depthMonitorDeviceSubstitute`). 그런데 `depthMonitorEnabled`는 재구성 대상이 아니라서 런타임 토글은 그래프를 다시 만들지 않았다 → 세션은 일반 후면 카메라에 남고, 그 활성 포토 포맷(4032×3024)의 깊이 포맷은 **0개** → 프레임이 올 수 없다. 렌즈를 바꿔야 그때 재구성이 되어 기기가 LiDAR로 교체된다 = 증상과 정확히 일치.
- **해결**: `needsReconfiguration`에 `previous.depthMonitorEnabled != updated.depthMonitorEnabled` 추가. 토글은 오버레이 스위치가 아니라 **기기 선택**이다.
- 함께 고친 것: 녹화 중 토글 잠금, `hasRearLiDARDepthDevice` capability 추가(아이폰 11 Pro는 `supportsDepth`가 참인데 깊이 카메라가 없어 거짓 약속을 했다), 사유 문구 교정("No depth in the 4032×3024 format" vs "... has no depth sensor"), `previewDepthFacts` 진단 필드.
- **검증**: 18 Pro Max 토글만 켜면 `high 27fps`(수정 전 `none`), 영상 모드 토글도 LiDAR 깊이 카메라에 4개 깊이 포맷으로 연결, 녹화 중 `on, unavailable`, 런치 경로 회귀 없음. 11 Pro는 `off, unavailable` + 테스트 skip. 호스트 39개 0 실패. 근거: `test.md`의 `LIDARVFY1024T`, `/tmp/lidar_fix2.jsonl`(수정 전), `/tmp/lidar_ok2.jsonl`(수정 후).

## 함께 커밋된 승인 작업 — UXOPT05 / UXOPT09

- UXOPT05: 컨트롤 상태 어휘 통일. `BokkiControlStatus`(상태 + 사유), 21개 컨트롤·8개 패널 섹션에 영어 사유 문장. 빈 사유의 `unsupported`는 `disabled`로 강등되어 구조적으로 사유 누락이 없다.
- UXOPT09: 모드 전환 인디케이터. 스크린샷 증거 `docs/evidence/`.
- CameraUI 디자인 시스템 + macOS 호스트 테스트 하네스(`Scripts/run_host_tests.sh`) — 패키지는 iOS 전용이라 전체를 맥에서 돌릴 수 없다.
- TestFlight 빌드업 자동화(`Scripts/testflight_release.sh`, `asc.py`, `Scripts/testflight.env`). **비밀값은 저장소에 없다**(.p8는 저장소 밖).

## 대표님 수락 대기 (임의로 진행하지 말 것)

1. **UXOPT05 녹화 중 상단 행 어두워짐**(0.38) — 이번 항목의 유일한 시각 변화. 화면 확인 필요.
2. **UXOPT09 인디케이터 위치·모양**.
3. **LIDAR1024T 토글 시 프리뷰가 한 번 끊기는지** — 토글이 이제 재구성을 타므로 센서 변경과 같은 비용이 든다. 화면으로 보지 않았다.
4. 영어 사유 문장 12개 문안 검수.
5. 모드 레일·줌 스트립은 의도적으로 불투명도를 주지 않았다(녹화 중 하단 전체가 어두워진다).

## 남은 작업

- UXOPT06(상단 크롬 토큰), UXOPT07(프리뷰 가독성), UXOPT08(터치 도달성 — `UIMIN1017A` 필요), UXOPT10(설정 감사) — 미착수.
- `multiPhoto` 종료 경로 약 2.0초 최적화 — 별도 승인 항목으로 보류.
- VoiceOver 실제 낭독, Dynamic Type 최대 크기에서 사유 줄 줄바꿈 — 미검증.
- 초광각 경유 왕복(0.5x → 1.0x)은 로그에 렌즈 변경 이벤트가 없어 실제로 검증되지 않았다. 1x 복귀 후 프레임 유지만 확인.

## 실기기 및 실행 주의

- iPhone 11 Pro: UDID `00008030-001628201AD2802E` (iOS 27.0.1, iPhone12,3, **LiDAR 없음**)
- iPhone 18 Pro Max: UDID `00008160-000E195A1140000A` (iOS 27.2, **LiDAR 있음**)
- 실기기 XCUITest: `TEST_RUNNER_SHOTGUIDE_TEST_ALLVAL_PHYSICAL=1`, `-parallel-testing-enabled NO -allowProvisioningUpdates OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'`, 공유 DerivedData `/private/tmp/HZBLK92301-device-derived`.
- 이 Mac은 매크로 플러그인 때문에 `-disable-sandbox`가 필수입니다.
- 진단 로그: `xcrun devicectl device copy from --domain-type appDataContainer --domain-identifier com.bokkiyaw.cam --source "Library/Application Support/ShotGuide/Diagnostics/camera-latest.jsonl"`.
- 카메라 검사는 Device Hub를 사용하세요. iPhone 미러링으로 화면을 잠그면 카메라 사용이 막혔던 이력이 있습니다.
- 재시작/설치 직전 현재 작업 유무를 확인하고 설정·모드·기존 큐/파일을 보존하세요.
