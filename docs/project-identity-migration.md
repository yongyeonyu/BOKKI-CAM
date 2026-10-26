# 프로젝트 이름·번들 ID 이전 — MIGRATE1024A (2026-10-24)

> **부분 철회 (TFREV1026A, 2026-10-26).** 아래 표에서 **번들 ID 6종·iCloud 컨테이너·BGTask
> 식별자·컨트롤 kind**는 `com.taption.shotguide*` / `iCloud.com.taption.shotguide`로 되돌렸다.
> App Store Connect의 앱 레코드 `6804921457`이 그 번들로 고정돼 있고 레코드의 번들 ID는 바꿀 수
> 없어서(애플 90055), 새 번들로는 TestFlight에 올릴 수 없었다. **폴더·프로젝트·스킴 이름과
> GitHub 저장소명은 그대로**다. 근거: `docs/verification-history/2026-10-26-tfrev1026a-bundle-id-revert.md`.

## 요청과 결과 요약

사용자 요청: `taption cam` · `YYY CAM` · `YYY-CAM-support`를 `BOKKI Cam`으로 합치고, 애플 앱 ID(번들 ID)와 Xcode 프로젝트를 BOKKI CAM으로 바꾸고, GitHub 저장소를 BOKKI-CAM으로 변경한 뒤 main에 커밋·푸시.

| 항목 | 이전 | 이후 |
|---|---|---|
| 작업 폴더 | `~/Documents/taption cam` | `~/Documents/BOKKI Cam` |
| Xcode 프로젝트 | `ShotGuide.xcodeproj` | `BOKKI CAM.xcodeproj` |
| 앱 스킴 | `ShotGuide` | `BOKKI CAM` |
| 앱 번들 ID | `com.taption.shotguide` | `com.bokkiyaw.cam` |
| 캡처 확장 | `com.taption.shotguide.capture` | `com.bokkiyaw.cam.capture` |
| 컨트롤 확장 | `com.taption.shotguide.controls` | `com.bokkiyaw.cam.controls` |
| 워치 앱 | `com.taption.shotguide.watchkitapp` | `com.bokkiyaw.cam.watchkitapp` |
| 단위 테스트 | `com.taption.shotguide.tests` | `com.bokkiyaw.cam.tests` |
| UI 테스트 | `com.taption.shotguide.uitests` | `com.bokkiyaw.cam.uitests` |
| iCloud 컨테이너 | `iCloud.com.taption.shotguide` | `iCloud.com.bokkiyaw.cam` |
| 백그라운드 태스크 | `com.taption.shotguide.media-processing`, `…continued-composition.*` | `com.bokkiyaw.cam.media-processing`, `…continued-composition.*` |
| 컨트롤 kind | `com.taption.shotguide.camera-control` | `com.bokkiyaw.cam.camera-control` |
| GitHub | `yongyeonyu/ShotGuide` | `yongyeonyu/BOKKI-CAM` |

## 새 폴더 구조

```
~/Documents/BOKKI Cam/            # 현재 프로젝트(앱 소스, git 이력 유지)
├── BOKKI CAM.xcodeproj
├── ShotGuide/ …                  # 앱 타깃 소스 (폴더명은 유지)
├── ShotGuideCameraKit/ …         # 카메라 엔진 패키지
├── archive/YYY-CAM-legacy/       # 옛 YYY CAM 프로젝트(.git 제외, 코드 병합 안 함)
└── site/                         # 지원 사이트(자체 .git 유지)
```

## 실제로 바꾼 파일

- `BOKKI CAM.xcodeproj/project.pbxproj` — 번들 ID 6종, `WK_COMPANION_APP_BUNDLE_IDENTIFIER`
- `ShotGuide/Info.plist` — iCloud 컨테이너 키, BGTask 식별자 2종
- `ShotGuide/ShotGuide.entitlements` — iCloud 컨테이너 2곳
- `ShotGuide/CameraDiagnostics.swift` — `containerIdentifier`(iCloud 내보내기 경로). **entitlements와 반드시 일치해야 함**
- `ShotGuide/ShotGuideApp.swift`, `ShotGuide/BackgroundCompositionCoordinator.swift` — BGTask 식별자
- `ShotGuideControls/ShotGuideControls.swift` — 컨트롤 kind
- `ShotGuideWatch/Info.plist` — 컴패니언 앱 번들 ID
- `ci/ExportOptions-AppStore-Manual.plist` — 프로비저닝 매핑 4건
- `BOKKI CAM.xcodeproj/xcshareddata/xcschemes/*.xcscheme` — `ReferencedContainer` 5개
- `ShotGuideUITests/*.xctestplan` — `containerPath` 7개
- `Scripts/run_shotguide_ui_reliability.sh`, `Scripts/audit_camera_package_boundaries.sh` — 프로젝트 경로(공백 포함이라 따옴표 처리)

## 일부러 바꾸지 않은 것 (이유)

| 대상 | 이유 |
|---|---|
| 타깃·모듈 이름 `ShotGuide`, `PRODUCT_NAME` | 앱 모듈명이 바뀌면 `ShotGuideTests` 45개 파일의 `@testable import ShotGuide`와 `TEST_HOST`/`BUNDLE_LOADER` 경로가 전부 깨진다. 사용자에게 보이는 이름은 이미 `CFBundleDisplayName = BOKKI CAM`이라 이득이 없다 |
| `mdta/com.taption.shotguide.capture` 메타데이터 키 | 촬영 파일에 기록되는 메타데이터 식별자. 기존 파일·테스트와의 호환을 위해 유지 |
| GCD 큐 라벨, `Logger(subsystem:)` | 내부 식별자. 바꿔도 동작 이득 없음 |
| `UserDefaults` 키(`com.taption.shotguide.horizonlock.*` 등) | 키를 바꾸면 사용자가 저장한 설정이 초기화된다(설정 보존 규칙 위반) |
| `docs/`·`test.md`의 옛 경로 | 과거 실행 기록. 현재 값은 이 문서를 기준으로 한다 |

## 필수 후속 작업 (개발자 포털·App Store Connect)

로컬에서 끝낼 수 없는 항목이다. **이걸 하지 않으면 실기기 설치·배포가 안 된다.**

1. developer.apple.com → Identifiers에 App ID 6개 등록: `com.bokkiyaw.cam`, `.capture`, `.controls`, `.watchkitapp`(+ 테스트용은 자동)
2. iCloud 컨테이너 `iCloud.com.bokkiyaw.cam` 생성 후 앱 ID에 연결(CloudDocuments, ubiquity)
3. App Group·Background Modes 등 기존 Capability를 새 앱 ID에 동일하게 활성화
4. 프로비저닝 프로파일 재발급(자동 서명이면 Xcode가 처리, 팀 `4FWG8XXYM7`)
5. App Store Connect에 **새 앱 레코드** 생성 — 번들 ID가 바뀌면 기존 앱(App Store ID `6804921457`, 1.0.3(26) 심사)과 다른 앱이 된다. 기존 심사·빌드·평점·다운로드는 승계되지 않는다
6. TestFlight 그룹(`BOKKI CAM Internal`) 재구성 필요

## 검증 (2026-10-24 실행)

```
xcodebuild -list -project "BOKKI CAM.xcodeproj"
  → Information about project "BOKKI CAM", Schemes: BOKKI CAM …

xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox' \
  -derivedDataPath /private/tmp/bokki-cam-build build
  → ** BUILD SUCCEEDED ** (3m 50s, error 0, warning 172 — 이전과 동일)
```

산출물 `ShotGuide.app` 확인: `CFBundleIdentifier=com.bokkiyaw.cam`, `CFBundleDisplayName=BOKKI CAM`, `CFBundleShortVersionString=1.0.3`, `CFBundleVersion=42`.

**검증 범위 한계**: 서명 없는 컴파일 검증이다. 실기기 설치·실행·iCloud 내보내기는 새 프로비저닝과 iCloud 컨테이너가 포털에 생긴 뒤에만 확인할 수 있다. UI 테스트는 실행하지 않았다.

## 롤백

- 코드: 이 커밋을 `git revert`하면 프로젝트 파일명·번들 ID가 이전으로 돌아간다. 단 `git mv` 이력 때문에 프로젝트 파일명은 수동 확인이 필요하다.
- GitHub: `gh repo rename ShotGuide --repo yongyeonyu/BOKKI-CAM`으로 이름을 되돌리고 `git remote set-url`을 갱신한다.
- 폴더: 옛 `~/Documents/taption cam`은 이전 후 휴지통으로 이동했다. 복원이 필요하면 휴지통에서 되살린다(같은 이름의 새 폴더와 충돌 주의).
- 별칭(2026-10-25 정리): 이전 직후 옛 채팅·도구가 참조하도록 `~/Documents/taption cam`을 `~/Documents/BOKKI Cam`으로 향하는 심볼릭 링크로 남겨 두었다. ALIAS1025로 이 링크를 삭제했다. 따라서 옛 경로는 이제 존재하지 않으며, 남아 있던 활성 문서 2곳(`shotguide-session-protocol.md`, `development-validation.md`의 앱 빌드·실기기 UI 테스트 명령)의 경로·원격 URL을 새 값으로 고쳤다. `docs/`·`test.md`의 과거 실행 기록 속 옛 경로는 그대로 둔다. 되돌리려면 `ln -s "/Users/u_mo_c/Documents/BOKKI Cam" "/Users/u_mo_c/Documents/taption cam"`.
