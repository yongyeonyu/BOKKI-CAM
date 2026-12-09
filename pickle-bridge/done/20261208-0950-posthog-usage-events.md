---
id: 20261208-0950-posthog-usage-events
created_at: 2026-12-08T09:50+09:00
status: done
finished_at: 2026-12-09
commit: 27f0cb8
title: 이미 붙은 PostHog SDK를 「오류 로그만」에서 「촬영 사용 흐름까지」로 넓히기 — app_open·screen_view·feature_used·perf
from: 비야
basis: 대표 직접 지시 (2026-12-08 오전) — 「우리 복희 엔코더를 비롯한 모든 개발 중인 앱에 포스트혹을 다 연결을 해서 사용자 패턴이나 로그나 오류나 이런 거 다 받았으면 좋겠는데」 / 같은 지시 「전부 브릿지에 추가해 줘」
---

## 0. 한 줄 요약

BOKKI CAM은 **PostHog iOS SDK가 이미 붙어 있고**(`ShotGuide/ProductDiagnostics.swift` — 오류 로그·크래시·최근 이벤트), 그 파이프라인은 잘 만들어져 있습니다. 이번에는 그 **오류 파이프라인을 건드리지 않고**, 옆에 **사용 흐름** 문 하나를 더 엽니다: `app_open`·`screen_view`·`feature_used`·`perf`. SDK 초기화는 지금 것을 그대로 씁니다(두 번 켜지 않음).

이 저장소의 2026-11-16·11-26 대표 결정(「사용 이벤트·화면 이벤트 없음, 오류만」)은 **2026-12-08 대표 지시가 대체**합니다(부록 A). 코드 주석·`PrivacyInfo.xcprivacy`·`test.md`의 그 문구를 **같은 커밋에서** 고칩니다.

## 1. 근거와 경계

- 근거는 **2026-12-08 대표 직접 지시**입니다.
- `AGENTS.md` `UIMIN1017A`: **메뉴·설정 항목·컨트롤을 요청 없이 추가하지 않습니다.** 이번에는 **새 컨트롤을 하나도 만들지 않습니다**(수집은 토큰이 있으면 항상 켜짐, 고지는 문서로).
- 저장소가 **공개**입니다. 키·좌표·계정·기기 UDID를 문서·커밋에 쓰지 않습니다.
- 커밋·푸시·TestFlight는 요청 시에만 — 이 지시서가 요청하는 것은 **커밋·푸시까지**이고 업로드는 없습니다.

## 2. 지금 저장소에서 확인한 사실 (2026-12-08 09:45, `origin/main` `a42b035`)

| 곳 | 지금 있는 것 | 이번에 볼 점 |
|---|---|---|
| `ShotGuide/ProductDiagnostics.swift` | 머리 주석 「**No usage events, no screen or app-lifecycle events, no session replay, no person profiles**」. `start(bundle:)`가 XCTest·토큰 없음을 거르고 `sink.start`, 오류는 1초 묶음·5초 간격 flush, `ProductDiagnosticsRateLimiter`, `ProductDiagnosticsRecentEvents`, `ProductDiagnosticsCrashReporter`(MetricKit), `ProductDiagnosticsRedactor` | **오류 경로는 그대로 둔다.** 옆에 사용 흐름용 함수만 더한다 |
| 같은 파일 `PostHogDiagnosticsSink` | `PostHogConfig(projectToken:host:)` + `config.logs.serviceName/environment` + 로그 `setBeforeSend` | 여기에 `capture`를 더한다(설정은 유지) |
| `Config/PostHog.xcconfig` | `POSTHOG_API_KEY =`(빈 값) + `#include? "PostHog.local.xcconfig"` | **키를 새로 넣지 않는다** |
| `ShotGuide/Info.plist`·`CameraAboutView.swift` | `POSTHOG_API_KEY`를 Info.plist에서 읽음 / 앱 정보 화면에서 진단 고지 | 고지 문구가 바뀌어야 한다(8절) |
| `ShotGuide/PrivacyInfo.xcprivacy` | 수집: `CrashData`·`OtherDiagnosticData`, 목적 **앱 기능**, 주석에 「No videos, photos, file names」 | 8절대로 고친다 |
| `BOKKI CAM.xcodeproj/project.pbxproj` | SPM: `maplibre`, **`posthog-ios 3.59.3+`**. `IPHONEOS_DEPLOYMENT_TARGET = 26.0`, `PRODUCT_BUNDLE_IDENTIFIER = com.taption.shotguide`, `MARKETING_VERSION 1.0.3`/build 160 | 의존성 추가 없음 |
| `ShotGuide/CameraControlsView+ModePickerAndPanels.swift`·`CameraCaptureController+RecordingLifecycle.swift`·`CameraCaptureController+ModeAndSettings.swift`·`CameraCaptureController+PreviewAndLooks.swift` | 모드 선택·녹화 시작/종료·설정 변경·LUT 적용 | 5절 이벤트를 붙일 자리 |
| `ShotGuide/CameraCalibrationView.swift`·`CameraAdvancedSettingsViews.swift`·`CameraAboutView.swift` | 캘리브레이션, 고급 설정, 정보 | 화면 이름 목록의 근거 |
| `AGENTS.md` | 빌드는 공용 `/tmp/bokki-build.lock`, 실기기는 devicectl, `test.md` 한 곳에 남은 일·검증, 커밋 메시지에 요청 ID 접두어 | 문서 갱신 위치 |

## 3. 붙이는 방법

### 3.1 사용 흐름 문 열기

1. `ProductDiagnosticsSink` 프로토콜에 `capture(_ name: String, _ attributes: [String: Any])`를 더하고, `PostHogDiagnosticsSink`가 `PostHogSDK.shared.capture(name, properties: attributes)`를 부르게 합니다. **시험용 recorder sink에도 같은 메서드**를 넣습니다.
2. 새 파일 `ShotGuide/ProductUsage.swift`:
   ```swift
   /// 사용 흐름 이벤트(PHG1208A01). 오류 파이프라인(ProductDiagnostics)과 별개 문으로 나간다.
   /// SDK는 ProductDiagnostics가 한 번만 켠다 — 여기서 setup을 다시 부르지 않는다.
   enum ProductUsage {
       enum Screen: String { case camera, settings, advanced_settings, gallery,
                                  calibration, creator_prompt, about }
       static func start()                                  // app_open 1회
       static func screen(_ s: Screen, from: Screen?)
       static func feature(_ f: String, _ action: String, result: String, _ extra: [String: Any] = [:])
       static func perf(_ operation: String, ms: Int, _ extra: [String: Any] = [:])
   }
   ```
3. 모든 속성은 **`ProductDiagnosticsRedactor.sanitizedAttributes`를 그대로 통과**시킵니다(새 마스킹을 만들지 않음). 이벤트 이름은 **닫힌 목록**(4·5절)만 허용하고, 목록 밖이면 버립니다.
4. SDK 설정에서 **바꾸지 않는 것**: `captureScreenViews`·`captureApplicationLifecycleEvents`·`captureElementInteractions`·`sessionReplay`(모두 false 유지)·`personProfiles = .never`·`logs.*`·로그 `setBeforeSend`.
   **바꾸는 것**: `ProductDiagnostics.swift`(실측 447행 근처)의 **`config.setBeforeSend { _ in nil }`** — 이 한 줄이 모든 이벤트를 버리고 있습니다. 허용 목록 방식으로 바꿉니다:
   ```swift
   config.setBeforeSend { event in
       guard ProductUsage.allowsEvent(event.event) else { return nil }
       event.properties = ProductDiagnosticsRedactor.sanitizedAttributes(event.properties)
       return event
   }
   ```
   `allowsEvent`는 4·5절 이름만 참. 그 밖은 지금처럼 버림.

### 3.2 언제 보내나

- `app_open`: 콜드 스타트 1회. `launch_ms`·`is_first_open`·`entry`(direct·deep_link·widget). 카메라 세션이 다시 뜨는 것은 세지 않습니다.
- `screen_view`: 카메라(첫 프리뷰), 설정, 고급 설정, 사진 보관함, 캘리브레이션, 크리에이터 프롬프트, 정보.
- `feature_used`: 5절 표.
- `perf`: 첫 프리뷰까지, 녹화 시작 지연, 저장(사진 보관함 쓰기) 시간.

## 4. 공통 스키마 (다른 BOKKI 앱과 같은 이름·같은 속성)

| 이벤트 | 언제 | 필수 속성 |
|---|---|---|
| `app_open` | 콜드 스타트로 처음 전면 | `launch_ms`, `is_first_open`, `build_channel`, `entry` |
| `screen_view` | 화면이 처음 보임 | `screen`, `from_screen`, `stay_ms` |
| `feature_used` | 기능이 끝남 | `feature`, `action`, `result`(ok·fail·cancel), `value_bucket`, `mode`·`codec`·`resolution`·`fps` 중 해당 것 |
| `perf` | 오래 걸리는 작업이 끝남 | `operation`, `duration_ms`, `size_bucket`, `result` |

모든 이벤트: `app: "bokki-cam"`, `schema: 1`, `app_version`, `build`, `build_channel`, `locale`, `$process_person_profile: false`. (SDK가 `$os`·`$device_model`을 자동으로 붙입니다 — 그대로.)
- `mode`·`codec`·`resolution`·`fps`는 **이미 앱이 쓰는 값 체계**(`CameraCore.CameraMode`·`CaptureResolutionModels`)를 그대로 이름으로 옮깁니다. 새 이름을 만들지 않습니다.
- **오류 로그(`ProductDiagnostics.log`)·크래시 보고는 이름·형식 그대로** 둡니다. 이벤트로 옮기지 않습니다.

## 5. 이 앱에서 보낼 이벤트 (닫힌 목록)

### `screen_view.screen`
`camera` · `settings` · `advanced_settings` · `gallery` · `calibration` · `creator_prompt` · `about`

### `feature_used.feature` / `action`
| feature | action | 붙일 것 |
|---|---|---|
| `mode` | `select` | `mode`(photo·video·slow_motion·…) |
| `record` | `start`·`stop`·`cancel` | `mode`, `codec`, `resolution`, `fps`, `duration_bucket`, `dropped_frames_bucket` |
| `photo` | `capture` | `mode`, `resolution`, `result` |
| `lut` | `select`·`clear` | `lut_kind`=닫힌 목록(도시 이름 금지 — `city_lut`·`base`·`custom` 등 종류만), `result` |
| `quality` | `resolution_change`·`fps_change`·`codec_change` | 바뀐 값 |
| `camera_setting` | `aperture_change`·`wb_change`·`stabilization_change`·`grid_toggle`·`horizon_lock_toggle` | `value_bucket` |
| `calibration` | `start`·`grid_received`·`result_shown` | `grid_kind`, `result` |
| `save` | `photos`·`files`·`share` | `size_bucket`, `result` |
| `timer` | `set`·`clear` | `value_bucket` |

- **BOKKI Filter와의 연동**(차트 요청 수신 등)은 `feature: calibration`으로 묶어 셉니다.

### 성능(`perf.operation`)
`first_preview` · `record_start` · `save_photo` · `save_video`

## 6. 오류 — 지금 그대로, 한 곳만 더

- 지금 오류·크래시 파이프라인(1초 묶음, 5초 간격, rate limit, `recent_log`, MetricKit)은 **손대지 않습니다.**
- **녹화가 중간에 끊기거나 실패**해 사용자가 알게 되는 경우는 이미 오류로 잡힙니다. 여기에 **`feature_used`의 `record`/`stop`에 `result: fail`과 `dropped_frames_bucket`**을 함께 남겨 「사용 흐름에서도」 보이게 합니다(오류 로그를 대체하지 않음).

## 7. 개인정보 경계

**절대 넣지 않는 것**: 사진·영상 내용, 파일 이름·경로·URL, 위치·좌표, Wi-Fi 이름, 사용자가 쓴 글, 연락처, 기기 이름·UDID, LUT의 실제 도시 이름.
- 지금 `ProductDiagnosticsRedactor`가 이 규칙을 이미 강제합니다. **사용 흐름 속성도 같은 함수를 통과**시키십시오.
- 세션 리플레이·자동 화면 이름·요소 상호작용 **금지**(카메라 프리뷰가 그대로 담김).
- 화면 이름은 `Screen` enum으로만.

## 8. 문서·라벨 (같은 커밋)

1. **`ShotGuide/ProductDiagnostics.swift` 머리 주석**: 「No usage events, no screen or app-lifecycle events…」를 **2026-12-08 대표 지시로 바뀐 규칙**으로 다시 씁니다(부록 A). 자동 수집·리플레이·프로필은 여전히 끔이라는 점을 남깁니다.
2. **`ShotGuide/PrivacyInfo.xcprivacy`**: ① `OtherDiagnosticData`·`CrashData` 목적에 `NSPrivacyCollectedDataTypePurposeAnalytics` 추가 ② **`ProductInteraction` 신고 추가**(신원 비연결·추적 아님·목적 앱 기능 + 분석) ③ 주석의 「No … usage」 문구 수정.
3. **`CameraAboutView.swift` 등 앱 안 고지 문구**: 「오류 정보만 보냅니다」로 읽히는 줄이 있으면 「오류 정보와 익명 사용 기록(화면 진입·촬영 설정 사용·걸린 시간)」으로. **새 화면·새 컨트롤은 만들지 않고 기존 문구만** 고칩니다.
4. **`test.md`**: 남은 일·실기기 확인 목록에 이 작업의 확인 항목(1절 확인 기준) 한 줄, 끝나면 지우는 이 저장소 규칙대로.
5. **`docs/`**(`engineering-rules.md` 또는 별도 한 장): 이벤트 목록과 「무엇을 보내지 않는지」. 문구는 한 곳에만.
6. **App Store 개인정보 라벨**: 지금 라벨과 새 항목(제품 상호작용)이 어긋나는 부분을 **읽어서 초안만** 회신에 적습니다. **ASC는 고치지 않습니다**(대표가 입력).
7. **`bokkiyaw-site`의 `/privacy/cam/`**: 지금 「오류 보고만, 분석 없음」으로 적혀 있어 **틀리게 됩니다**. 다른 저장소이므로 이 세션에서 고치지 말고 회신에 「사이트 문구 갱신 필요」를 한 줄.

## 9. 비용·샘플링

- 같은 PostHog 프로젝트(미국)를 BOKKI 앱들이 같이 씁니다. `app: "bokki-cam"`이 반드시 붙어야 합니다.
- **Logs와 Events는 다른 제품**입니다. 이벤트가 늘어나므로 제품별 월 한도 안에서만 쓰고 **유료 전환·한도 상향 금지**.
- 샘플링: 이벤트 100%, 세션 리플레이 0%. `screen_view`가 월 20만 건을 넘으면 그때만 50%.

## 10. 하지 말 것

- 새 컨트롤·새 설정 항목·새 화면을 만들지 않습니다(`UIMIN1017A`). 기존 문구만 고칩니다.
- 오류·크래시 파이프라인의 묶음·간격·rate limit·`recent_log`를 바꾸지 않습니다.
- `PostHogSDK.shared.setup`을 두 번 부르지 않습니다(초기화는 `ProductDiagnostics.start` 하나).
- 세션 리플레이·자동 화면 수집을 켜지 않습니다.
- LUT 도시 이름·사진·파일 이름·좌표를 속성에 넣지 않습니다.
- `Packages/CameraLUTKit` 엔진(원본은 이 저장소)의 공개 API를 바꾸지 않습니다 — 사용 흐름 이벤트 때문에 엔진을 고칠 이유가 없습니다.
- TestFlight 업로드·ASC를 건드리지 않습니다.

## 11. 확인 기준 (이것이 되면 끝)

1. 키가 있는 빌드에서 앱을 켜면 `app_open` 1건이 **Events**에 도착한다(Logs 화면 아님).
2. 카메라 → 설정 → 사진 보관함 이동이 `screen_view` 3건(`camera`→`settings`→`gallery`)으로 도착한다.
3. 녹화 1건을 시작·종료하면 `feature_used`(`record`/`start`·`stop`)에 `mode`·`codec`·`resolution`·`fps`·`duration_bucket`이 붙어 도착하고, **파일 이름·위치가 없다**.
4. 사진 1장을 찍으면 `feature_used`(`photo`/`capture`)와 `perf`(`save_photo`)가 도착한다.
5. LUT를 바꾸면 `feature_used`(`lut`/`select`)에 **도시 이름이 아니라 종류**만 온다.
6. 일부러 오류를 만들면 **기존 오류 로그가 예전과 똑같이** 도착하고(필드 불변), 사용 흐름 이벤트도 따로 도착한다.
7. 키가 없는 빌드에서 SDK가 켜지지 않고 앱이 정상 동작한다(지금과 같음).
8. `ShotGuideTests`의 기존 시험 통과 + 새 시험 최소 4건(허용 목록, 리다크터 통과, recorder sink, 목록 밖 이벤트 폐기). 실행 수는 xcresult로 확인(0건이면 실패).
9. `PrivacyInfo.xcprivacy`·`ProductDiagnostics.swift` 주석·`test.md`·앱 고지 문구가 8절대로 바뀌었다.
10. 실기기(아이폰 11 Pro) 1회 확인 결과를 시뮬레이터와 나눠 적었다.

---

## 부록 A. 바뀌는 결정 문구 (그대로 옮겨 적으십시오)

지금 이 저장소의 결정(2026-11-16 `POSTHOG1116`, 2026-11-26 `ERRSEND1126`): **오류·잃은 테이크·중단된 촬영만 보내고, 사용 이벤트·화면·생명주기 이벤트는 보내지 않는다.**

바뀐 결정(2026-12-08, 대표 지시):

> **Owner decision 2026-12-08 (PHG1208A01)**: usage events are collected too — app launch, screen entry, capture settings and outcome of a take (mode, codec, resolution, frame rate, duration bucket, dropped-frame bucket), and save durations — alongside the existing error and crash pipeline. Automatic capture stays off: no session replay, no automatic screen or lifecycle events, no element interactions, no person profile, and never a video, photo, file name, path or location. Always on when a token is present; disclosed in the privacy policy, the in-app notice and the App Store privacy label.

## 부록 B. 참고

- `AGENTS.md`(`UIMIN1017A`·`ENGSHARE1102`·`SCRATCH1116`·`TFCFG1024A`), `docs/engineering-rules.md`
- `ShotGuide/ProductDiagnostics.swift` — 오류·크래시 파이프라인(손대지 않음), `CameraAboutView.swift`(고지), `ShotGuide/PrivacyInfo.xcprivacy`
- 같은 패턴의 자매 앱: `taption-encoder`의 `ProductAnalytics.swift` (SDK 설정·리다크터·recorder sink)

## 클로드 코드 회신

- 처리: 완료(코드·문서). 남은 확인: PostHog Events 서버 도착, 녹화·사진·LUT 이벤트 실기기 내용, App Store 개인정보 라벨·사이트 갱신(대표 손 작업) — test.md 4절
- 시작·끝: 2026-12-09 (KST)
- 커밋: `27f0cb8` (PHG1208A01)
- 바꾼 파일: `ShotGuide/ProductUsage.swift`(새 파일, 닫힌 목록·버킷·LUT 종류), `ShotGuide/ProductDiagnostics.swift`(머리 주석 부록 A 문구, `capture`, 싱크 `capture`, `setBeforeSend` 허용 목록), `ShotGuide/ShotGuideApp.swift`(app_open), 화면·기능 연결 `GuideEditorView+Handlers.swift`·`ShotGuideCameraView.swift`·`GuideEditorView+Previews.swift`·`CameraAboutView.swift`·`CameraCalibrationView.swift`·`CameraCaptureController+{StartRecoveryAndReconfigure,RecordingLifecycle,MultiCameraAndMultiPhoto,PreviewAndLooks,Startup}.swift`·`CameraPhotoLibraryImporter.swift`·`DeferredCaptureProcessing+Queue.swift`, `ShotGuide/PrivacyInfo.xcprivacy`, `ShotGuideTests/ProductDiagnosticsTests.swift`(새 시험 8건), `BOKKI CAM.xcodeproj/project.pbxproj`, `docs/app-support-privacy.md`(4·5절, 시행일 2026-12-09), `docs/shotguide-session-protocol.md`(결정·이벤트 목록), `test.md`
- 지시서와 다른 점: 앱에 `advanced_settings` 화면이 없어(설정 패널에 합쳐짐) 보내지 않음. Files 저장·공유 동작이 앱에 없어 `save files·share`는 나가지 않음(목록에는 둠). 분할(Split) 룩은 엔진이 표를 올린 뒤에만 알 수 있어 `lut_kind`는 `city_lut·recipe·custom·none`, 영역 적용은 `lut_scope`(all·region). `$session_id`·`$timezone`·`$device_name`은 버리고 `$geoip_disable=true`를 붙임(위치 금지). `dropped_frames_bucket`은 런타임 스냅샷의 누적 드롭 수를 녹화 시작·끝에서 뺀 값.
- 검증: 아이폰 11 Pro Debug(`/Volumes/BOKKICamWork/tmp/PHG1208A01/`, 끝나면 삭제) — `ShotGuideTests` 1001개 실행, 실패는 화면 꺼짐 환경(지도 5·PiP 1)과 기존 MultiCam 첫 프레임 1, 내 화면 시험 1(수정 후 통과). 해당 클래스 재실행 52개 통과, `ProductDiagnosticsTests` 20개 실패 0. 앱 큐 파일에서 `app_open`·`screen_view camera`·`perf first_preview`·`perf save_video`·`feature_used save photos` 확인(필드에 파일 이름·위치·기기 이름 없음). 시뮬레이터는 쓰지 않음.
- 확인하지 못한 것: PostHog **Events** 서버 도착(PostHog MCP 토큰 만료), 녹화·사진·LUT 이벤트의 기기 큐 확인(이미 전송돼 큐가 비어 있었음), 키 없는 빌드 실행, Release build_channel, 오류 로그 필드 불변은 기존 시험 통과로만 봄.
- App Store 개인정보 라벨 초안(대표 입력): 지금 "진단(충돌 데이터·기타 진단 데이터) — 앱 기능, 신원 비연결" → 두 항목 목적에 **분석** 추가, **사용 데이터 > 제품 상호작용** 추가(분석·앱 기능, 신원 비연결, 추적 아님). 새 빌드 제출 전에 바꿔야 함.
- 사이트: `bokkiyaw-site`의 `/privacy/cam/`이 "오류 보고만"이라 틀리게 됨 — 그 저장소에서 `docs/app-support-privacy.md` 4·5절 문구로 갱신 필요.
