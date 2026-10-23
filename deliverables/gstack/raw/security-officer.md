# BOKKI CAM 보안·개인정보 감사 (build 42 / HEAD 4586029)

- 대상: `ShotGuide/`, `ShotGuideCameraKit/`, `ShotGuideCaptureExtension/`, `ShotGuideControls/`, `ShotGuideWatch/`, `ShotGuide.xcodeproj`, `PrivacyInfo.xcprivacy`, `docs/app-support-privacy.md`
- 범위 diff: `git diff 52e6d76..HEAD` (47개 파일)
- 방식: 정적 읽기만. 빌드·설치·기기 조작·소스 수정 없음. 모든 줄 번호는 HEAD(4586029) 워킹트리 기준.
- 참고: `AGENTS.md`, `docs/engineering-rules.md`, `docs/review-2026-10-19/release-readiness.md`, `docs/review-2026-10-19/mic-audio.md`를 읽고 **HEAD에서 다시 확인**했다. 이전 리뷰 결론을 그대로 옮기지 않고, 바뀐 것은 "이전 리뷰 대비 변경" 절에 분리했다.

---

## 1. 한 줄 결론

**🟡 조건부 출시 가능** — 비밀키 유출·외부 전송·심각한 취약점은 없고 진단 로그 새니타이저도 실제로 동작한다. 다만 **① 프로덕션에서 동작하는 전체 화면 녹화(ReplayKit)가 게시된 개인정보처리방침에 전혀 없고**, ② 그 방침의 시행일(2026-09-27)이 이후 추가된 데이터 처리(화면 녹화 2026-10-15, AirPods WAV 2026-10-19)를 반영하지 못한 상태다. 출시 전 방침 문안 갱신 1건이 필요하다.

---

## 2. STRIDE 요약

| 분류 | 해당 항목 | 상태 |
|---|---|---|
| **S**poofing | App Intent 인증 정책(`ShotGuideActionCaptureIntent.swift:10` `.requiresAuthentication`), 제어 위젯·잠금화면 `CameraCaptureIntent`(`ShotGuideCameraIntent.swift:11-21`), 워치 원격 명령(`CameraRemoteCoordinator.swift:90-108`) | 🟢 잠금화면 촬영은 Apple `CameraCaptureIntent` 설계상 허용되는 동작. 위조 가능한 외부 입력 경로(URL 스킴·App Group) 없음 |
| **T**ampering | 잠금화면 캡처 가져오기 하드닝(`LockedCaptureImporter.swift:41-99`), LUT·프롬프트 가져오기(`CameraLUTLibrary.swift:45-80`, `CameraCreatorPromptSettingsView.swift:196-224`) | 🟢 심볼릭 링크 거부·경로 traversal 거부·확장자 허용목록. 🟡 LUT 가져오기에 크기 상한 없음 |
| **R**epudiation | 진단 로그 시퀀스 번호·세션 ID(`CameraDiagnostics.swift:475-484`, REVCOD2901) | 🟢 파일 순서 = 시퀀스 순서 보장. 사용자 행위 감사 로그는 제품 요구사항 아님 |
| **I**nformation disclosure | 진단 새니타이저(`CameraDiagnostics.swift:87-190`), iCloud 내보내기 이중 새니타이즈(`:791-820`), Documents WAV(`DeferredCaptureProcessing.swift:1344-1369`), 블루투스 주소 저장(`AirPodsTrackRecorder.swift:53-59,550-554`), 화면 녹화(`MultiCameraScreenRecording.swift:45-125`) | 🟠~🟡 **이번 감사의 본체.** 아래 발견 목록 참조 |
| **D**oS | 진단 로그 32MB 상한·회전(`CameraDiagnostics.swift:383-384,822-831`), 처리 큐 게이트, LUT 파서 | 🟢 로그 폭주 상한 존재. 🟡 LUT 파일 크기 무제한 |
| **E**levation of privilege | 확장 3종에 entitlement·App Group 없음(`project.pbxproj` 내 `CODE_SIGN_ENTITLEMENTS`는 앱 타깃 2개 구성뿐), 공유 컨테이너 미사용 | 🟢 위젯/캡처 확장은 앱 데이터에 접근 불가. 시스템이 준 컨테이너(`session.sessionContentURL`)만 사용 |

---

## 3. 발견 목록

심각도: 🔴 즉시 차단 / 🟠 출시 전 수정 권고 / 🟡 개선 권고 / 🟢 확인됨(양호)

| # | 심각도 | 분류 | 위치 (file:line) | 문제 | 공격·유출 시나리오 | 권고 |
|---|---|---|---|---|---|---|
| 1 | 🟠 | 개인정보 공개·정책 불일치 | `ShotGuide/MultiCameraScreenRecording.swift:45-125`, `ShotGuide/CameraCaptureController.swift:8106-8110,8200-8203`, `ShotGuide/Info.plist:5-6`, `docs/app-support-privacy.md:55-71` | 듀얼캠 + PiP + 라이드 HUD 조합에서 **ReplayKit 전체 화면 녹화**가 프로덕션 경로로 실행된다(`AppScreenRecordingPolicy.usesSystemRecording`, 캡처 영역 `"whole_application"`). 그런데 게시 방침 1·3항은 촬영·지도·진단만 언급하고 **화면 기록을 전혀 다루지 않는다**. `NSScreenCaptureUsageDescription`("Save the camera preview and HUD together…")도 "전체 화면"이라는 사실을 말하지 않는다. | 녹화 중 알림 배너·수신 전화·제어센터, 사용자가 앱을 벗어날 때의 타 앱 화면이 그대로 mp4에 담겨 Photos에 저장된다. 사용자는 "내 카메라 화면이 녹화된다"고만 인지한다. 방침-실동작 불일치로 심사 반려·개인정보 민원 소지. | 방침 1항에 "PiP+HUD 모드에서는 화면 전체가 녹화되어 사진 보관함에 저장된다" 명시(한/영 동시), 시행일 갱신. Info.plist 문구도 "화면 전체"를 포함하도록 수정. 앱 내 고지(`:8200`)는 이미 정확하므로 유지. |
| 2 | 🟠 | 정책 최신성 | `docs/app-support-privacy.md:49,55,65,73,101,137` | 시행일 2026-09-27 이후 추가된 처리 2건이 방침에 없다: (a) 화면 녹화(2026-10-15 도입, `096f078`), (b) AirPods 원본 WAV를 앱 Documents에 저장(2026-10-19 도입, `e2189be`). 문서 스스로 "처리 내용 자체를 바꾸면 시행일을 갱신한다"(:116)고 규정. | 방침에 없는 데이터 처리 → App Store Connect 개인정보 답변과 실동작 불일치, EU/국내 개인정보 고지 의무 위반 소지. | 위 1·3번 항목 반영 후 시행일 갱신. |
| 3 | 🟡 | 개인정보 노출(Files/백업) | `ShotGuide/DeferredCaptureProcessing.swift:1344-1369`, `ShotGuide/Info.plist:72-75` | `UIFileSharingEnabled`+`LSSupportsOpeningDocumentsInPlace`로 Documents가 Files.app에 노출되는데, 그 안에 `AirPods Audio/BOKKI-<yyyyMMdd-HHmmss>.wav`(비압축, 분당 수 MB)가 **무제한 누적**된다. 보존·용량 상한·정리 정책 없음, `isExcludedFromBackup` 미설정(→ iCloud 백업에 중복 업로드), 파일 보호 등급도 명시 설정 없음(다른 스토어는 `completeUntilFirstUserAuthentication`을 명시). 파일명에 촬영 시각이 들어간다. | 기기를 잠시 만진 사람·Files 접근 권한을 가진 앱이 사용자 음성 사본을 열람. 백업 용량 2배. | 보존 개수/용량 상한 + 오래된 WAV 정리, 백업 제외 여부 결정(사용자 산출물이면 유지하되 방침에 명시), `applyFileProtection` 일관 적용, 방침 1항에 "AirPods 오디오는 Files 앱의 'AirPods Audio' 폴더에도 저장된다" 추가. |
| 4 | 🟡 | PII 잔존(로그) | `ShotGuide/AirPodsTrackRecorder.swift:793-803` (`productName(fromPortName:)`), `:776`, `:778`, `:784` | 새니타이저는 `port_uid`(블루투스 주소)를 로그에서 제거하도록 되어 있으나, **`port_model`은 이름에서 제품 토큰("AirPods") 이후 문자열을 그대로 반환**한다. 사용자가 기기 이름을 "AirPods - John" / "AirPods (John's)"처럼 제품명 뒤에 이름을 붙이면 소유자 이름이 남는다. `channels`의 `unknown: $0.channelName` 폴백과, 비(非)블루투스 출력의 `$0.portName` 폴백(`:784`)도 원문 노출 경로다(예: AirPlay 출력 기기 이름). | 사용자가 진단 로그를 지원팀에 첨부 → 소유자 이름·거실 기기 이름이 그대로 전달. 로그는 iCloud Drive(`ShotGuideLogs/`)에도 남는다. | `productName`을 제품 토큰까지만 자르고 이후는 버리도록 변경(예: 매칭된 제품명만 반환). `outputs`/`channels` 폴백도 `portType`만 남기기. 새니타이저 `isSensitiveKey`에 `portname`/`devicename`/`host` 계열 추가. |
| 5 | 🟡 | PII 저장(블루투스 주소) | `ShotGuide/AirPodsTrackRecorder.swift:53-59,550-554,679-700`, `ShotGuide/DeferredCaptureJournalStore.swift:43-62` | `AVAudioSession` 포트 UID(블루투스 HFP에서는 사실상 기기 블루투스 주소)가 `inputUID`로 테이크 저널 `airpods-audio-take.json`과 `deferred-processing.json`에 **평문 JSON으로 영속**된다. 로그에서는 제거했지만 디스크에는 남는다. | 앱 컨테이너를 읽을 수 있는 경로(백업 추출·탈옥·포렌식)에서 사용자 이어폰의 지속 식별자 획득 → 기기 간 추적 연결. | 저널 스키마에서 UID를 역할(`airpods`/`iphone`)로 치환하거나 해시. 최소한 재개에 필요한 동안만 보관하고 완료 시 삭제. |
| 6 | 🟡 | 입력 검증 | `ShotGuide/CameraLUTLibrary.swift:45-80` | `.cube` 가져오기에 **파일 크기 상한이 없다**(텔레프롬프터 가져오기는 1MB 상한, `CameraCreatorPromptSettingsView.swift:203-207`). 파서가 전체 문자열을 메모리에 올린 뒤 파싱. | 사용자가 큰 파일을 실수로/악의적으로 선택 → 메모리 급증·앱 종료(가용성). 촬영 중이면 진행 중 테이크에 영향. | 프롬프트 가져오기와 동일하게 1MB(또는 LUT 격자 크기 기준) 상한 추가. |
| 7 | 🟢 | 정보 노출(제한적) | `ShotGuide/CameraCaptureController.swift:10444-10480`, `:5041-5045`, `ShotGuide/CameraCaptureController+PerformanceProbe.swift:107,1146` | 전체 해상도 Photos 원본·보정본을 `Documents/MPHZN27001/...`, `Documents/IP11OPT001/...`로 내보내는 코드가 **Release에도 컴파일**되어 있다. 다만 `-ShotGuideUITestMultiPhotoHorizonPhotosExport` 등 실행 인자가 있어야만 도달한다(App Store 사용자는 인자 지정 불가). | 실사용자 도달 불가. UI 테스트 빌드를 기기에 설치한 개발 환경에서만 사용자 사진이 Files 노출 폴더에 남는다. | 여유가 있으면 `#if DEBUG`로 감싸 Release에서 제거. 급하지 않음. |
| 8 | 🟢 | 프라이버시 매니페스트 | `ShotGuide/PrivacyInfo.xcprivacy:1-39` | FileTimestamp C617.1 / DiskSpace E174.1 / SystemBootTime 35F9.1 / UserDefaults CA92.1 선언. 실제 사용과 일치: 파일 메타데이터는 전부 앱 컨테이너 내부(`CameraDiagnostics.swift:823,836,1011`, `DeferredCaptureProcessing.swift:2585-2589`), `systemUptime`은 프로덕션 다수, `systemFreeSize`는 `CameraDiagnostics.swift:220-221`, UserDefaults 광범위. `NSPrivacyTracking=false`, 수집 데이터 없음, 추적 도메인 없음. | — | 이전 리뷰의 "DiskSpace 누락" 지적은 **해결됨**(E174.1 추가). |
| 9 | 🟢 | 확장 매니페스트 | `ShotGuideCaptureExtension/*.swift`(85줄), `ShotGuideControls/*.swift`(21줄), `ShotGuideWatch/*.swift`(145줄) | 세 확장 모두 `PrivacyInfo.xcprivacy`가 없으나, 소스 전체에서 required-reason API(UserDefaults·systemUptime·파일 타임스탬프·디스크 공간) 사용이 **없다**. `FileManager.copyItem/write`는 해당 카테고리가 아니다. | — | 조치 불필요. 확장에 required-reason API를 추가할 때 매니페스트도 함께 넣어야 함을 규칙으로 남길 것. |
| 10 | 🟢 | 네트워크 | `ShotGuide/RacingHUDMapStyle.json:1-11`, `ShotGuide/CameraHUDMapView.swift:31`, `ShotGuide/RideHUDMapSnapshotProvider.swift:8` | 외부 통신은 MapLibre 6.29.0을 통한 `https://tiles.openfreemap.org`(타일·글리프)뿐. URL은 정적 리소스에 하드코딩, 사용자 입력으로 만들어지지 않음. API 키·토큰 없음. ATS 예외 없음(Info.plist에 `NSAppTransportSecurity` 부재 → 기본 HTTPS 강제). `URLSession` 직접 사용 없음. | 타일 서버가 IP·타일 좌표(대략적 위치)를 본다 → 방침 3항에 이미 공개. | 유지. 방침 3항 문구가 현행과 일치. |
| 11 | 🟢 | 비밀정보 | 저장소 전체(`*.swift`, `*.plist`, `*.pbxproj`, `*.json`, `*.sh`, diff) | API 키·토큰·인증서·개인키 없음. `ASC_API_KEY/ASC_API_ISSUER`는 `~/.zprofile`에 있고 저장소 밖(`docs/handoff-prompt-2026-10-21.md`에 값 없이 위치만 언급). 저장소는 private(`gh repo view` 확인). | — | 유지. |
| 12 | 🟢 | 주입·딥링크 | `ShotGuide/Info.plist`(CFBundleURLTypes 없음), `ShotGuideCameraKit/Sources/CameraCore/PhotoQRCodePayload.swift:23-35`, `ShotGuide/PhotoQRCodeView.swift:56-63`, `ShotGuide/CameraAdvancedSettingsViews.swift:134-148` | 커스텀 URL 스킴 없음 → 딥링크 공격면 없음. QR 링크는 http/https·자격증명 없음·제어문자 없음만 통과. 외부로 여는 URL은 정적 상수(`https://bokkiyaw.com/...`, `mailto:`, `openSettingsURLString`)뿐. `mailto:`/`file://`을 사용자 입력에서 조립하는 코드 없음. UserDefaults에 저장된 값을 파일 경로로 쓰는 코드 없음. | — | 유지. (참고: QR `host`를 로그에 남김 — `PhotoQRCodeView.swift:58`. 개인 도메인이면 식별자 소지가 있으나 위험 낮음) |
| 13 | 🟢 | 파일 보호·백업 | `DeferredCaptureJournalStore.swift:437-461,570-575`, `CaptureProcessingQueue.swift:118`, `DeferredPhotoJobStore.swift:455`, `SensorCapabilityCatalog.swift:167-171` | 저널·스테이징·사진 큐는 `completeUntilFirstUserAuthentication` 명시. 위치 정보를 담은 HUD 저널(`DeferredCaptureHUD` → `RideTelemetryTimeline`)은 해당 디렉터리·저널 파일을 iCloud 백업에서 제외. 센서 카탈로그도 백업 제외. | — | 🟡 HUD가 없는 일반 스테이징 원본은 백업에 포함된다(중복 업로드). 의도된 동작인지 확인 필요. |
| 14 | 🟢 | 잠금화면 캡처 가져오기 | `ShotGuide/LockedCaptureImporter.swift:41-99` | 심볼릭 링크 거부, `..`/`.` 컴포넌트 거부, `/var`↔`/private/var` 정규화 후 prefix 비교, 확장자 허용목록(heic/heif/jpg/jpeg/dng/mov/mp4), 스테이징 후 원자적 이동. | — | 유지. 이번 감사에서 가장 잘 방어된 지점. |
| 15 | 🟢 | 워치·위젯 원격 조작 | `ShotGuide/CameraRemoteCoordinator.swift:90-108`, `ShotGuideControls/ShotGuideControls.swift:11-21` | 액션은 capture/pause/flip/zoom 4개 화이트리스트, zoom은 `isFinite && > 0` 검증 후 `clampedHardwareZoomFactor`(`CameraCaptureService.swift:3972-3982`)로 기기 범위 클램프. WCSession은 페어링된 워치만 도달. | — | 유지. |
| 16 | 🟢 | HealthKit 부재 | 저장소 전체 | `HKHealthStore`/`HealthKit`/`NSHealth*UsageDescription`/심박 코드 **없음**. `DeviceHealthKit`은 자체 카메라 자원(열·메모리) 모듈로 Apple 건강 데이터와 무관. 레거시 `heartRateBPM`은 테스트에만 존재하며 제거를 검증하는 테스트(`DeferredCaptureProcessingTests.swift:203-214`, `RideHUDLayoutTests.swift:949-961`). | — | 방침에서 심박수 항목을 삭제한 POLICY1024A 조치는 코드와 일치. |
| 17 | 🟢 | 진단 로그 새니타이저 실효성 | `CameraDiagnostics.swift:87-190,465-494,791-820` | `record()`에서 1차, 패키지 생성 시 2차로 새니타이즈. 키 기반(path/filename/url/manifest/deviceid/uniqueid/cameraid/photolibraryidentifier/assetidentifier/localidentifier) + 값 기반(선행 `/`, `file://`, 내장 `/Users|/private|/var|/tmp|/Library|/Volumes` 경로, `com.apple.avfoundation.avcapturedevice.*`) 마스킹. `record(error:)`의 `error_description`·`underlying_*`도 같은 필터를 통과. GPS 좌표를 남기는 호출 없음(전수 확인). | — | 유지. 4번 항목의 잔여 구멍만 보완. |

---

## 4. 이전 리뷰(2026-10-19) 대비 변경 — HEAD에서 재확인

| 이전 지적 | 현재 상태 |
|---|---|
| 빌드 번호 미증가(36 업로드 시 충돌) | **해결.** 8개 구성 전부 `CURRENT_PROJECT_VERSION = 42`, `MARKETING_VERSION = 1.0.3` |
| 프라이버시 매니페스트에 DiskSpace 없음 | **해결.** `PrivacyInfo.xcprivacy:19-24`에 `NSPrivacyAccessedAPICategoryDiskSpace` / `E174.1` 추가. 실제 사용처(`CameraDiagnostics.swift:220-221`)와 일치 |
| 확장 3종 매니페스트 없음(소스 미감사) | **감사 완료, 문제 없음.** 251줄 전체에 required-reason API 없음(발견 9) |
| iCloud 내보내기 실패 시 스테이징 사본 잔존 | **해결.** `CameraDiagnostics.swift:997` `try? fileManager.removeItem(at: stagingURL)` 추가 |
| `makePackage`가 락을 잡고 새니타이즈 | **변경됨.** 락은 원본 읽기에만(`:804-809`), 새니타이즈·쓰기는 락 밖. 새니타이즈 자체는 그대로 유지(2중) |
| Documents 노출 항목 = AirPods WAV만 | **여전히 사실.** 일반 사용자 경로에서 Documents에 쓰는 것은 WAV 하나. 나머지는 실행 인자 게이트(발견 7) |
| 진단 로그 PII | **강화됨.** REVCOD2901(port_uid 제거), RVWAP1015A(Photos 식별자 키 추가) 반영 확인. 잔여 구멍은 발견 4·5 |
| (이전 리뷰에 없던 신규 발견) | **화면 녹화(ReplayKit 전체 화면)가 프로덕션 경로이며 방침에 없음** — 발견 1. 2026-10-15 도입으로 이전 리뷰 범위 밖이었다 |

---

## 5. App Store 심사 리스크 (개인정보·권한·매니페스트)

| 리스크 | 근거 | 판단 |
|---|---|---|
| **화면 기록 미고지** | `MultiCameraScreenRecording.swift:45-125`가 프로덕션에서 전체 화면을 녹화, 방침·사용 설명 문구에 미기재 | **가장 큰 리스크.** 심사자가 "왜 화면 녹화 권한 문구가 있는데 방침에 없나"를 물을 수 있다. 방침 1항 보강 권고 |
| 사용 설명 문구 정확성 | `NSScreenCaptureUsageDescription`은 카메라 미리보기+HUD만 언급. 실제로는 시스템 화면 기록 | 문구를 "화면 전체가 녹화된다"로 수정 권고 |
| App Privacy 설문 | 코드상 개발자 서버 전송 없음, 서드파티 SDK는 MapLibre(자체 매니페스트 포함)·JustTheBinary뿐, 분석/추적 SDK 없음 | "Data Not Collected"가 코드와 부합. 단 지도 타일 요청(IP·타일 좌표)은 방침 3항에만 공개되어 있으므로 설문 답변 시 일관성 유지 필요 |
| 프라이버시 매니페스트 | 앱 매니페스트 4개 카테고리 모두 실사용과 일치. MapLibre.framework가 자체 `PrivacyInfo.xcprivacy`(FileTimestamp/SystemBootTime/UserDefaults) 동봉 확인 | 🟢 ITMS-91053 계열 경고 소지 낮음. 단 **아카이브 산출물 미검사**(UNVERIFIED) |
| `LSSupportsOpeningDocumentsInPlace` | `CFBundleDocumentTypes`가 없어 실효 없음(문서 열기 미지원) | 기능상 무해. Documents 노출은 `UIFileSharingEnabled`만으로 충분하므로 제거 검토(심사 리스크 아님) |
| 권한 목록 | 카메라/마이크/위치(WhenInUse)/동작/사진(추가·읽기)/화면 기록 — 사용처 모두 존재. Bluetooth·로컬네트워크 키 불필요(확인) | 🟢 |
| 잠금화면 촬영 | `CameraCaptureIntent`는 잠금 상태 실행이 설계 의도. 촬영물은 시스템 컨테이너에 있다가 잠금 해제 후 가져옴 | 🟢 Apple 표준 동작. 심사 이슈 아님 |

---

## 6. UNVERIFIED (확인하지 못한 항목과 이유)

1. **아카이브/Release 바이너리 내 매니페스트 병합 결과** — 규칙상 빌드 금지. 소스·설정 근거로만 판단했다. MapLibre 매니페스트는 DerivedData의 체크아웃 산출물에서 확인했으나, 최종 `.app`에 실제 포함되는지는 미확인.
2. **배포된 개인정보처리방침 웹페이지의 현재 게시 문구** — `docs/app-support-privacy.md:3`은 "이 문서가 유일한 문안 사본"이라고 하나, 실제 운영 페이지(`https://bokkiyaw.com/privacy/cam/`)의 게시 내용은 네트워크로 열어보지 않았다(감사 범위·URL 추측 금지 원칙). 저장소 문안과 게시본이 다르면 발견 1·2의 심각도가 달라진다.
3. **App Store Connect의 App Privacy 설문 실제 입력값** — 저장소에 없음.
4. **ReplayKit 전체 화면 녹화 시 실제로 타 앱/알림이 파일에 담기는지** — 실기기 검증 필요(기기 조작 금지). 코드상 `"whole_application"`으로 요청하는 것까지만 확인.
5. **AirPlay 등 비블루투스 출력의 `portName`이 실제로 로그에 들어가는지** — 해당 라우트를 만든 실기기 재현 필요. 코드 경로만 확인(발견 4).
6. **앱의 데이터 보호 등급(Data Protection entitlement)** — 배포 프로비저닝/서명 정보 필요. 파일 보호는 "기본값 + 일부 명시 설정"으로만 서술했다.
7. **"health-sample backup path"** — 지시에 언급된 이전 리뷰 항목을 `docs/review-2026-10-19/*.md`, `docs/review-2026-10-16/*.md`에서 찾지 못했다. 현 상태는 "HUD(위치) 포함 저널만 백업 제외, 센서 카탈로그 제외, 일반 스테이징은 백업 포함"(발견 13)이다. 다른 문서를 가리킨 것이라면 원문 위치를 알려주면 재확인하겠다.
8. **JustTheBinary 패키지의 required-reason API 사용 여부** — 체크아웃 산출물을 열람하지 않았다. Apple 필수 서드파티 SDK 목록에는 없고, LUT 파서로만 쓰인다(위험 낮음).

---

## 7. 우선순위 권고 (수정은 하지 않음, 보고만)

1. (출시 전) 방침 1항에 화면 녹화·AirPods WAV 저장 경로 추가 + 시행일 갱신, `NSScreenCaptureUsageDescription` 문구 보정. — 발견 1·2
2. (출시 전, 저비용) `productName(fromPortName:)`이 제품 토큰 이후를 버리도록 수정, `outputs`/`channels` 폴백에서 원문 이름 제거. — 발견 4
3. (출시 후 가능) AirPods 저널의 `inputUID`를 역할명/해시로 치환. — 발견 5
4. (출시 후 가능) Documents WAV 보존 상한·백업 제외·파일 보호 명시. — 발견 3
5. (선택) LUT 가져오기 크기 상한, Release에서 프로브 내보내기 코드 제거. — 발견 6·7
