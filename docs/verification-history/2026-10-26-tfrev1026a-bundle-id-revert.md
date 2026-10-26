# TFREV1026A — 번들 ID를 기존 앱 레코드로 되돌리고 1.0.3(105) 업로드 (2026-10-26)

TestFlight 업로드가 `com.bokkiyaw.cam` 레코드 부재로 막혀 있었다. 레코드를 새로 만드는 대신
**번들 ID를 기존 레코드에 맞추는 쪽**을 택했고, 그 결과를 남긴다.

---

## 1. 막힌 지점 — 레코드는 하나뿐이고 번들 ID는 못 바꾼다

| 확인 | 값 / 근거 |
|---|---|
| 계정의 앱 레코드 | 7개. BOKKI CAM 관련은 `6804921457` 하나 |
| 그 레코드의 번들 ID | `com.taption.shotguide` (이름은 이미 `BOKKI CAM`, SKU `COM_TAPTION_SHOTGUIDE_2026`) |
| `com.bokkiyaw.cam` 레코드 | 없음 (`asc.py resolve-app` → exit 3) |
| 레코드 번들 ID 변경 | 불가 — `apps`에 `bundleId` 관계 없음, 업로드 검증 시 애플 **90055** |
| 레코드 생성 API | 불가 — `403 The resource 'apps' does not allow 'CREATE'` |
| 현재 빌드 산출물 | `com.bokkiyaw.cam` 1.0.3(45) → 그 레코드에 붙지 않는다 |

즉 선택지는 두 개뿐이었다: ① 번들 ID를 `com.taption.shotguide`로 되돌린다 ② 웹 UI에서 새
레코드를 만든다. **①을 택했다** — ②는 TestFlight 빌드 168개, 테스터 그룹, 1.0.3 심사 트레인을
버리는 대가가 따른다.

## 2. 왜 컨테이너까지 함께 되돌려야 했나

프로파일은 **구 App ID**(`H3RTVV23VQ`)로 발급된다. 그 App ID는 `ICLOUD` capability는 갖고 있지만
컨테이너는 `iCloud.com.taption.shotguide`이고, `iCloud.com.bokkiyaw.cam`은 붙어 있지 않다.
컨테이너 연결은 공개 API로 바꿀 수 없다(`bundleIdCapabilities`는 컬렉션 GET이 막혀 있고
settings에도 컨테이너가 없다). entitlements가 새 컨테이너를 요구하면 export 서명이 성립하지
않으므로, 번들 ID와 컨테이너를 한 묶음으로 되돌렸다.

## 3. 바꾼 것 (커밋 `3571e01`)

| 파일 | 변경 |
|---|---|
| `BOKKI CAM.xcodeproj/project.pbxproj` | `PRODUCT_BUNDLE_IDENTIFIER` 6종 + `WK_COMPANION_APP_BUNDLE_IDENTIFIER` → `com.taption.shotguide*` |
| `ShotGuide/ShotGuide.entitlements` | iCloud·ubiquity 컨테이너 → `iCloud.com.taption.shotguide` |
| `ShotGuide/Info.plist` | `NSUbiquitousContainers` 키, BGTask 식별자 2개 |
| `ShotGuide/CameraDiagnostics.swift` | `containerIdentifier` |
| `ShotGuide/ShotGuideApp.swift`, `BackgroundCompositionCoordinator.swift` | BGTask 식별자 |
| `ShotGuideControls/ShotGuideControls.swift` | 컨트롤 kind |
| `ShotGuideWatch/Info.plist` | companion 번들 참조 |
| `ci/ExportOptions-AppStore-Manual.plist` | 프로파일 매핑 키 4개 |
| `Scripts/run_shotguide_ui_reliability.sh` | `appDataContainer` 도메인 |
| `Scripts/testflight.env` | `TF_BUNDLE_ID`, 주석 |

## 4. 업로드 결과 — 네 가지 판정 모두 충족

| # | 판정 | 결과 |
|---|---|---|
| 1 | `UPLOAD SUCCEEDED` + Delivery UUID | `88b027b8-cd7f-4183-80fc-9d9359543a68` (21 MB, 4.7 s) |
| 2 | `processingState == VALID` | VALID |
| 3 | 내부 그룹 노출 | `105`가 `BOKKI CAM Internal` 목록에 존재 (`assign: assigned`, readback present) |
| 4 | 영수증 | `build/testflight/20261026T020306Z/verification.json` |

빌드 산출물 readback: `com.taption.shotguide` · 1.0.3 · **105** · entitlements
`application-identifier = 4FWG8XXYM7.com.taption.shotguide`, `beta-reports-active = true`,
iCloud 컨테이너 `iCloud.com.taption.shotguide`(Production).

**빌드 번호를 105로 잡은 이유**: 같은 레코드의 1.0.3 트레인에 이미 104까지 올라가 있다
(`asc.py builds`). 같은 트레인에 낮은 번호는 거부된다. 저장소의 `CURRENT_PROJECT_VERSION`은
45였으므로 `--build 105`로 명시했다.

## 5. 검증하지 않은 것

- **기기 설치·실행 없음.** 이 빌드는 ASC에서 VALID 판정과 그룹 노출까지만 확인했다. 아이폰에
  설치해 카메라·진단을 다시 본 것은 아니다.
- **진단 컨테이너 경로 변경의 실기기 확인 없음.** `containerIdentifier`가
  `iCloud.com.taption.shotguide`로 돌아갔으므로 새 빌드의 로그는
  `~/Library/Mobile Documents/iCloud~com~taption~shotguide/Documents/ShotGuideLogs/`에 쌓인다
  (MIGRATE1024A 이후 빌드가 쓰던 `iCloud~com~bokkiyaw~cam` 경로가 아니다). 코드·entitlements
  일치만 확인했고, 실기기에서 파일이 실제로 생성되는 것은 보지 않았다.
- **App Store 심사 상태.** 이 레코드에는 1.0.3 `WAITING_FOR_REVIEW` 버전이 2026-08-24부터 있다.
  이번 업로드가 그 심사에 어떤 영향을 주는지는 확인하지 않았다.
