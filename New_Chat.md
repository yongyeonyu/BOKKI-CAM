# BOKKI CAM 새 채팅 인계 — 2026-10-25 15:05 KST

이 파일을 새 채팅에 그대로 붙여넣으면 이어서 작업할 수 있습니다.
아래 상태를 확인하고 사용자가 요청하는 다음 작업을 진행하세요. **이미 끝난 업로드(빌드 104)·검증을 다시 실행하지 마세요.**

## 서브 채팅 완료 보고 — ALIAS1025 (15:05)

- **한 일**: `~/Documents/taption cam`은 실폴더가 아니라 `~/Documents/BOKKI Cam`을 가리키는 심볼릭 링크였습니다(2026-10-24 04:12 생성). 내용 병합은 MIGRATE1024A에서 이미 끝나 있었으므로 **추가 병합 대상은 없었고**, 남은 별칭만 `unlink`로 제거했습니다. 옛 경로는 이제 존재하지 않습니다.
- **함께 정정한 활성 문서**: `docs/shotguide-session-protocol.md`(경로·원격 `BOKKI-CAM.git`), `docs/development-validation.md`(앱 빌드·실기기 UI 테스트 명령), `docs/project-identity-migration.md`(롤백 절), 이 파일(아래 ALIAS1025 절).
- **무결성**: HEAD `ba235f4`, 추적 파일 732, `xcodebuild -list -project "BOKKI CAM.xcodeproj"` 정상. **코드 변경 0 → 빌드·실기기 검증 불필요**(기능 판정 아님, 경로 정리).
- **미커밋**: 워킹트리 modified 6개 = 이번 문서 4 + 직전 세션 승인분 2(`Scripts/testflight_release.sh`, `docs/testflight-automation.md`). 커밋·푸시는 대표님 요청 대기.
- **요청**: 다음 일감(우선순위·ID) 지정. 현재 열린 항목은 아래 「지금 결정 대기」2건과 「남은 리스크」6건입니다.

## 지금 결정 대기 — 대표님

1. **액션 모드 + LUT 정책** (가장 중요)
   ACTLAT1025로 액션의 *안정화 프리뷰 탭*은 끊었지만, 비 identity LUT·히스토그램·지브라·포커스 피킹·파형·벡터스코프·소프트웨어 조리개가 켜지면 `singlePreviewFrameDeliveryRequired`가 다시 참이 되어 **처리 경로(프레임당 6–23 ms)** 로 돌아갑니다. 실측 근거는 `build/validation/VERIFY1025/preview-latency.md`.
   - 선택지 A: 액션은 항상 네이티브(가볍다, 대신 LUT 미리보기 포기)
   - 선택지 B: 지금처럼 LUT 미리보기 유지(무겁다)
   - 선택지 C: 액션에서만 LUT 미리보기를 강등하고 토글에 사유 표시
   → 대표님 결정 없이 임의로 바꾸지 마세요.
2. **비율 선택 UI 복구**
   `loadSettings`가 매 실행 `settings.aspectRatio = .fourByThree`를 강제(`ShotGuide/CameraCaptureController+SettingsPersistence.swift:234`)하고, 비율을 바꾸는 유일한 UI인 `CameraFormatSettingsPanel`은 어디서도 생성되지 않는 dead code입니다. 그래서 **이 빌드에서는 16:9 미리보기를 만들 수 없습니다**. 16:9 요구가 계속되면 패널을 실제 화면에 붙이고 4:3 강제를 푸는 작업이 필요합니다(새 UI 추가이므로 `UIMIN1017A` 승인 대상).

## 프로젝트와 우선 원칙

- 저장소: `/Users/u_mo_c/Documents/BOKKI Cam`, 앱 BOKKI CAM, bundle `com.bokkiyaw.cam`, Team `4FWG8XXYM7`, iCloud `iCloud.com.bokkiyaw.cam`. 타깃·모듈명은 아직 `ShotGuide`.
- 먼저 `AGENTS.md`, `docs/engineering-rules.md`를 읽으세요. 명령은 `docs/development-validation.md`, 열린 요청은 `temp.md`, 완료 근거는 `test.md`(최신이 맨 위)에서 해당 ID만 찾으세요.
- 새 작업에는 영숫자 10자리 ID를 붙이고 원인·해결·검증 기준을 `temp.md`에 먼저, 완료 근거를 `test.md`에 기록하세요.
- **"BUILD SUCCEEDED"는 통과가 아닙니다.** 실기기(아이폰 11 Pro + 아이폰 18 Pro Max)에서 기능을 확인해야 합니다.
- 새 컨트롤·메뉴·설정 항목은 요청 없이 추가하지 마세요(`UIMIN1017A`). 시뮬레이터 생성은 사전 승인(`SIMRUL1003`).
- 커밋·푸시·배포는 사용자 요청이 있을 때만.

## 지금 상태 (실측)

| 항목 | 값 |
|---|---|
| 브랜치 | `main`, HEAD `ba235f4`(문서 커밋), `origin/main`과 동일, 워킹트리 clean. 빌드 104의 **소스 SHA는 `502853b`** — HEAD와 다름 |
| 최근 커밋 | `502853b` LIDAR1025A(후면 초광각 깊이 술어) · `9cb7316` ACTLAT1025/LIDAR1025/WIDTHFIT1025 · `e791539` 세로 프레임 폭 |
| TestFlight | **104 VALID** `4a919f33-6305-4f57-9b48-ecbb645be6e6` (소스 `502853b`), `BOKKI CAM Internal` 배정. 103 VALID(소스 `9cb7316`) |
| 앱 버전 | 1.0.3, `CURRENT_PROJECT_VERSION`은 여전히 44 → 업로드 시 `--build N`을 **명시**해야 함 |
| 검증 근거 | `build/validation/VERIFY1025/`(report.md, preview-latency.md, attachments 10개) |

### 이번 세션에 끝난 것

- **ACTLAT1025**: 액션의 안정화 프리뷰 탭 제거. 액션 4세션 모두 `route=nativePreview`, `native_preview_only`, `stabilized requested=off`, LUT 하트비트·컬러 리드백 0건. 비액션은 27.8–30.0 fps, 프레임당 p95 ≤ 23.5 ms. 녹화 공급은 그대로(frame_index 12초에 330–360).
- **WIDTHFIT1025**: 미리보기 폭 맞춤 규칙 `cameraPreviewWidthFitRect`. 실기기 3조합 모두 뷰포트 폭 440.0 pt = 화면 폭, 4:3 높이 586.67, 세로 넘침 없음.
- **LIDAR1025 / LIDAR1025A**: 전면 TrueDepth 깊이 활성(`high 25fps`), 후면 광각 LiDAR `high 31fps`. 후면 초광각은 대체 가드가 거부하므로 이제 토글 `off, unavailable` + 오버레이 제거(이전에는 패널이 마지막 값으로 얼었다).
- **TF104** 업로드 + `test.md` 기록.

## 남은 리스크 / 미검증

- **액션 + LUT**: 위 결정 대기. 결정 전까지 "액션이 항상 가볍다"고 보고하지 마세요.
- **멀티캠(듀얼/크리에이터) 팬 가로 맞춤**: `fillsPreviewBounds`가 레이어 프레임 자체를 팬 rect로 쓰고 있어 `.resizeAspectFill`로 바꾸면 가로가 아니라 세로 기준 크롭이 됩니다. 팬 안에 width-fit 서브 rect + 클립이 필요해 별도 작업으로 남겼습니다(`CREMAX914A`의 "PiP만 fill" 결정도 함께 뒤집어야 함).
- **깊이 패널의 stale 표시**: `publishUnavailable`은 `unavailableReason`만 세우고 `snapshot`을 비우지 않습니다(`ShotGuide/PortraitDepthMonitor.swift:35`). 이번엔 술어를 닫아 우회했지만, 다른 경로(전면 렌즈 교체 등)에서 같은 얼어붙은 패널이 재현될 수 있습니다.
- **미리보기 시작 지연**: 진단 로그 타임스탬프가 1초 해상도라 측정하지 못했습니다. `log_host_seconds`로 다시 계산해야 합니다.
- 이전부터 남아 있던 것: `UXOPT06/07/08/10`(상단 크롬 토큰·프리뷰 가독성·터치 도달성·설정 감사), `multiPhoto` 종료 경로 약 2.0초, VoiceOver 실낭독·Dynamic Type 최대 크기 사유 줄바꿈.

## 실기기·실행 주의 (환경 함정 포함)

- iPhone 11 Pro: `00008030-001628201AD2802E` (iOS 27.0.1, iPhone12,3, **LiDAR 없음**)
- iPhone 18 Pro Max: `00008160-000E195A1140000A` (iOS 27.2, **LiDAR 있음**), 이번엔 무선(localNetwork) 연결로 동작
- 이 Mac은 매크로 플러그인 때문에 **`-disable-sandbox` 필수**: `OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'`
- 패키지 테스트는 **`swift test --disable-sandbox`** (그냥 `swift test`는 `sandbox_apply: Operation not permitted`)
- **기기 UI 테스트**: `build-for-testing`에 `CODE_SIGNING_ALLOWED=NO`를 주면 러너 설치가 `0xe8008018`로 실패합니다. 기기 테스트는 서명을 켜고 `-destination "platform=iOS,id=<UDID>"` + `-allowProvisioningUpdates`로 빌드한 뒤 `test-without-building`으로 실행하세요.
- 진단 로그: `xcrun devicectl device copy from --device <UDID> --domain-type=appDataContainer --domain-identifier=com.bokkiyaw.cam --source "Library/Application Support/ShotGuide/Diagnostics/camera-latest.jsonl" --destination <path>`
- 카메라 검사는 Device Hub 사용. iPhone 미러링으로 화면을 잠그면 카메라가 막힌 이력이 있습니다.
- TestFlight 업로드는 `./Scripts/testflight_release.sh --check` → `--build N`. **구 ASC 레코드 경로가 필요**합니다: pbxproj `com.bokkiyaw.cam` 16곳 → `com.taption.shotguide`, `ShotGuide.entitlements` 2줄 → `iCloud.com.taption.shotguide`, `Scripts/testflight.env`의 `TF_BUNDLE_ID`·`TF_APP_ID=6804921457`. **환경변수 오버라이드는 먹지 않습니다**(스크립트가 env 파일을 source). 업로드 후 3파일 복원 + `git status` clean 확인이 필수입니다.
- 진단 이벤트 읽는 법: `lut_preview_heartbeat`(1초 표본, `last_input_to_completion_ms`·`render_completion_age_ms`)와 `video_delivery_lag`(30프레임마다, 절대값은 시계 오프셋이라 중앙값 기준 편차만 사용).

## 경로 정리 — ALIAS1025 (2026-10-25)

- `~/Documents/taption cam`은 **별도 폴더가 아니라 `~/Documents/BOKKI Cam`을 가리키는 심볼릭 링크**였습니다(2026-10-24 04:12 생성). 즉 옛 폴더의 내용은 MIGRATE1024A에서 이미 전부 이 저장소로 합쳐졌고, 남은 병합 대상은 없었습니다.
- 이번에 링크를 삭제했습니다. **옛 경로 `~/Documents/taption cam`은 이제 존재하지 않습니다.** 모든 명령·문서는 `/Users/u_mo_c/Documents/BOKKI Cam`만 사용하세요.
- 함께 고친 활성 문서: `docs/shotguide-session-protocol.md`(저장소 경로·원격 `BOKKI-CAM.git`), `docs/development-validation.md`(앱 빌드·실기기 UI 테스트 명령의 `BOKKI CAM.xcodeproj`/`BOKKI CAM` 스킴). 과거 실행 기록 속 옛 경로는 증거 보존을 위해 그대로 두었습니다.
- 되돌리기: `ln -s "/Users/u_mo_c/Documents/BOKKI Cam" "/Users/u_mo_c/Documents/taption cam"`. 옛 경로로 열려 있던 이전 채팅의 세션 데이터(`~/.workbuddy-ai/projects/Users-u_mo_c-Documents-taption cam`, 43 MB)는 삭제하지 않고 보존했습니다.
