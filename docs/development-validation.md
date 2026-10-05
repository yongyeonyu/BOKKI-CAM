# ShotGuide 검증 명령 — 2026-10-05 기준

과거 날짜별 검증 기록은 `git show 4b5e4f6:docs/development-validation.md`로 본다. 과거 성공을 현재 소스의 성공으로 쓰지 않는다. 규칙은 [engineering-rules.md](engineering-rules.md).

## 실행 기본 — SIMRUL1003

- 앱 검증은 아래 iPhone 11 Pro·iPhone 18 Pro Max 두 실기기를 기본으로 하고 기기별 결과를 기록한다. 한 기기의 연결/잠금 문제는 미실행으로 남기며 자동으로 시뮬레이터를 만들지 않는다.
- simulator 기기 생성·runtime 다운로드/설치 **전에** 용도·대상·예상 추가 용량·정리 범위를 설명하고 사용자 확인을 받는다. 과거 승인이나 이 문서의 명령 예시 자체는 새 생성의 승인이 아니다.
- 사용한 용도가 끝나면 결과 요약을 보존하고 임시 기기·이번에 추가한 runtime/다운로드·그 용도의 simulator build/cache/runner/xcresult/첨부/로그를 폐기한다. 실기기 산출물·배포 파일·소스·사용자 원본·다른 작업의 공유 자원은 보존한다. 삭제 범위·종료 시점·정리 readback은 [engineering-rules.md §10](engineering-rules.md#10-실기기-기본시뮬레이터-사전-확인과-폐기--simrul1003)을 따른다.

## RELPKG1005 현재 검증 — 2026-10-05

명령·실패·최종 결과는 `/private/tmp/SG2801-devlogs/RELPKG1005/commands.txt`, `execution.jsonl`, `host-counts.json`, `validation-result.json`, `release-verification.json`, `testflight-api-readback.json`, `final-git-readback.json`으로 확인합니다. 파일 생성 전 상태를 완료로 간주하지 않습니다. 최신 버전/빌드 선택은 `chosen-build.json`, 이전 배포는 아래 역사 섹션을 따릅니다.

```sh
python3 /private/tmp/SG2801-devlogs/RELPKG1005/run-host.py
python3 /private/tmp/SG2801-devlogs/RELPKG1005/run-validation.py build
python3 /private/tmp/SG2801-devlogs/RELPKG1005/run-validation.py native18
# native11은 SOAK301005 exact244 삭제 완료 readback이 선행해야 합니다.
python3 /private/tmp/SG2801-devlogs/RELPKG1005/run-release.py
python3 /private/tmp/SG2801-devlogs/RELPKG1005/poll-processing.py
python3 /private/tmp/SG2801-devlogs/RELPKG1005/finish-internal-release.py
```

native 검사는 `CameraRestricted/NoPreferencePersistence/Performance/ManualStart` 인자로 격리하고 실행 전후 preference를 비교합니다. 파일 fixture 인코딩·CoreVideo/Metal 검사는 실제 촬영과 구분하며, 실제 MultiPhoto 시험은 메모리 원본만 사용해 Photos에 추가하지 않습니다. XCTest 결과와 별도 JSON readback을 함께 판정합니다. TFINT82901은 API relation·상태·설명뿐 아니라 내부 그룹/테스터 화면의 최신 빌드 노출 확인까지 필요합니다.

## FINREV1003 과거 회귀·배포 근거 — 2026-10-03

- 고정 DerivedData는 아래와 같이 하나만 사용하고 Xcode 작업은 직렬 실행합니다. 호스트 SwiftPM 테스트는 `--jobs 4`로 제한했습니다.
- 최근 명령·테스트·빌드·서명·ASC readback: `/private/tmp/SG2801-devlogs/FINREV1003/commands.txt`와 같은 디렉터리의 `verification-status.md`.
- 호스트: `swift test --package-path <Packages/CameraContracts | Packages/CameraOverlayKit | Packages/CameraQualityKit | ShotGuideCameraKit> --jobs 4`. macOS 제외 테스트와 iOS 실행을 구분합니다.
- 과거 Simulator 검증: 당시 ShotGuide scheme `build-for-testing` 뒤 생성된 `.xctestrun`으로 `test-without-building`했습니다. 2026-10-03 `SIMDEL1003` 정리로 과거 simulator xcresult·스크린샷·runner·로그는 삭제했으며, 결과·명령 요약은 `/private/tmp/SG2801-devlogs/SIMDEL1003/retained-verification-evidence.json`·`metadata-classification.json`·`additional-retained-evidence.json`에 보존했습니다. 새 source 목록을 추가할 때 Package.swift의 명시적 `sources`를 확인합니다. 이 과거 이력은 simulator 재생성/재실행 승인이 아닙니다.
- 기기: native 테스트는 synthetic media/queue/clock 범위입니다. 촬영 버튼 손조작·저장본의 실제 품질은 대표님 실기기 확인 게이트를 유지합니다.
- Release archive: `ci/ExportOptions-AppStore.plist`는 upload destination입니다. 검증용 IPA export가 필요하면 artifact 디렉터리에 export destination의 옵션 사본을 만들고, 서명된 앱·확장 HealthKit 부재/GPU entitlement/버전·iPhone family·Watch 제외와 dSYM UUID를 검사한 뒤 업로드합니다. 인증값은 실행 argv로만 전달하고 명령 기록에는 마스킹합니다.
- 처리 완료 빌드는 `ShotGuide Internal`에 연결하고 API 관계 + 웹 그룹 목록 + 테스터 화면 최신 빌드 노출을 모두 readback합니다. 진행 중인 심사 제출은 별도 사용자 요청 없이 변경하지 않습니다.
- ASC 빌드 선택은 build number만으로 확정하지 않습니다. altool Delivery UUID와 build ID, preReleaseVersion(앱 버전), uploadedDate를 함께 대조한 뒤 안내·그룹을 변경합니다. 같은 번호의 과거 버전이 조회될 수 있습니다. FINREV1003은1.0.2(12)/`64a0410a-a506-40aa-bc0d-2505baac4673`로 대조 완료했습니다.

## 기기
| 기기 | CoreDevice ID | 비고 |
|---|---|---|
| iPhone 11 Pro (A13, iPhone12,3) | `00008030-001628201AD2802E` | 성능 기준기 |
| iPhone 18 Pro Max | `00008160-000E195A1140000A` | 가변 조리개(f/1.48–4.0), iOS 27 |

ID가 바뀌었으면 `xcrun devicectl list devices`로 다시 확인한다.

## 앱 빌드 (Debug, 기기용)
```sh
cd "/Users/u_mo_c/Documents/taption cam"
pgrep -fl "xcodebuild.*HZBLK92301"   # 비어 있어야 함
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide \
  -destination 'generic/platform=iOS' -configuration Debug \
  -derivedDataPath /private/tmp/HZBLK92301-device-derived \
  -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates \
  'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' \
  build > /private/tmp/SG2801-devlogs/<name>.log 2>&1
grep -E "BUILD (SUCCEEDED|FAILED)| error:" /private/tmp/SG2801-devlogs/<name>.log | sort -u
```
Release 확인은 같은 명령에서 `-configuration Release`만 바꾼다.

## 설치·실행
```sh
APP=/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app
xcrun devicectl device install app --device <ID> "$APP"
xcrun devicectl device process launch --device <ID> com.taption.shotguide
```
`BSErrorCodeDescription = Locked`면 설치는 됐고 기기 잠금 때문에 실행만 실패한 것이다.

## 진단 로그
복사·파싱은 [engineering-rules.md §8](engineering-rules.md). 모드 전환 시간은 `camera_mode_change_requested`(fields `from`/`to`) → 다음 `camera_start_ready` 또는 `camera_warm_reconfiguration_ready`/`multicam_warm_reconfiguration_ready`의 `log_host_seconds` 차이.

## 호스트 테스트
```sh
swift test --package-path Packages/CameraContracts --jobs 4
swift test --package-path ShotGuideCameraKit --jobs 4 # iOS 전용 테스트는 macOS에서 제외됨
```
iOS 전용 로직은 기본적으로 앱의 실기기 native 테스트로 확인합니다. 아래 시뮬레이터 명령은 사전 승인된 용도가 있을 때만 쓰는 예시입니다. `SIMDEL1003` 정리 직후 simulator 기기·런타임은 0개였으며, 새 runtime/device 준비 전에 반드시 SIMRUL1003에 따라 사용자 확인을 받아야 합니다. 용도 종료 후 기기·추가 runtime·그 용도의 생성 산출물을 폐기합니다.
```sh
cd ShotGuideCameraKit
xcodebuild -scheme ShotGuideCameraKit-Package \
  -destination 'platform=iOS Simulator,name=<시뮬레이터>' \
  -derivedDataPath /private/tmp/HZBLK92301-device-derived -parallel-testing-enabled NO test
```

## 실기기 UI 테스트
기기 잠금 해제와 UI Automation 허용이 필요하다. 암호/허용 화면에서 멈추면 "테스트 본문 0건 실행"으로 기록한다.
```sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuideUITests \
  -destination "platform=iOS,id=<ID>" -derivedDataPath /private/tmp/HZBLK92301-device-derived \
  -allowProvisioningUpdates -skipPackagePluginValidation -skipMacroValidation \
  'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
```

## 저장본 판정
Photos 사본을 받아 방향·해상도·FPS·길이·오디오 트랙·검은 프레임을 확인한다(`ffprobe`/AVFoundation). 증거는 `/private/tmp/SG2801-devlogs/` 또는 `build/validation/<ID>/`에 두고 `test.md`에 경로를 남긴다.

## Hosted test class 소유 — RELPKG1005

ShotGuideTests는 앱과 같은 Swift package product를 정적으로 다시 링크하지 않습니다. Debug `BUNDLE_LOADER`는 실제 앱 구현이 있는 `$(BUILT_PRODUCTS_DIR)/ShotGuide.app/ShotGuide.debug.dylib`이며 `TEST_HOST`는 실행 파일입니다. Debug dylib를 끄거나 test target에 직접 package product를 되붙이면 이 계약을 다시 검증합니다. package 소스 테스트는 기존 호스트 명령으로, 앱 통합은 두 실기기의 native test로 검사합니다. 실제 로드 로그의 `implemented in both` 경고0과 앱/test symbol 소유를 함께 확인합니다.

CRTPVW1005는 UI 화면에서 미리보기 영상 자체가 상단 공간을 채우는지 확인합니다. 테두리·accessibility frame만 커진 결과를 완료로 판정하지 않습니다. UI의 injected landscape pose는 실제 손 회전의 증거가 아니며 저장 해상도/품질을 변경하지 않습니다. 최신 실행 명령·xcresult·스크린샷은 `/private/tmp/SG2801-devlogs/RELPKG1005/round8/`에 있습니다.
