# 개발 검증 명령

빌드, 설치, 로그, 테스트 명령입니다. 잠금·스크래치·마운트·커밋 규칙은 [engineering-rules.md](engineering-rules.md)가 기준이고 여기서는 되풀이하지 않습니다. 남은 검증·실기기 테스트는 [test.md](../test.md)에 있습니다. 과거 이력은 `git show 1903d9a:docs/development-validation.md`.

## 기기
| 기기 | CoreDevice ID | 비고 |
|---|---|---|
| iPhone 11 Pro (A13, iPhone12,3) | `00008030-001628201AD2802E` | 성능 기준기 |
| iPhone 18 Pro Max | `00008160-000E195A1140000A` | 가변 조리개(f/1.48–4.0), iOS 27 |

ID가 바뀌었으면 `xcrun devicectl list devices`로 다시 확인한다. 실기기 실행 전 `/tmp/bokki-device-<UDID>.lock`(mkdir), 빌드는 `lockf -t 900 /tmp/bokki-build.lock`([engineering-rules.md §6](engineering-rules.md)).

## 앱 빌드 (Debug, 기기용)
빌드 산출물은 외장 디스크에 둔다([engineering-rules.md §6](engineering-rules.md)). 서명된 빌드는 HFS+ 이미지 안에서 만든다.
```sh
[ -d /Volumes/BOKKICamWork/dd ] || hdiutil attach -nobrowse "/Volumes/외장형HDD/dev-scratch/BOKKI-Cam/BOKKICamWork.sparseimage"
W=/Volumes/BOKKICamWork
cd "/Users/u_mo_c/Documents/BOKKI Cam"
lockf -t 900 /tmp/bokki-build.lock xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination 'generic/platform=iOS' -configuration Debug \
  -derivedDataPath "$W/dd" -clonedSourcePackagesDirPath "$W/spm" \
  -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates \
  'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' \
  build > "$W/logs/<name>.log" 2>&1
grep -E "BUILD (SUCCEEDED|FAILED)| error:" "$W/logs/<name>.log" | sort -u
```
Release 확인은 `-configuration Release`만 바꾼다. TestFlight·Release 배포 빌드는 깨끗한 git worktree에서 만든다. 다른 세션과 DerivedData를 같이 쓰면 빌드 뒤 `ShotGuide.app`을 scratch로 복사하고 `codesign -v`로 확인한 사본을 설치한다.

## 설치·실행
```sh
APP=/Volumes/BOKKICamWork/dd/Build/Products/Debug-iphoneos/ShotGuide.app
xcrun devicectl device install app --device <ID> "$APP"
xcrun devicectl device process launch --device <ID> com.taption.shotguide
```
`BSErrorCodeDescription = Locked`면 설치는 됐고 기기 잠금 때문에 실행만 실패한 것이다. 실행 전 기기 잠금 `/tmp/bokki-device-<ID>.lock`을 `mkdir`로 잡는다(남의 잠금은 지우지 않는다).

## 진단 로그
복사·파싱은 [engineering-rules.md §8](engineering-rules.md). 모드 전환 시간은 `camera_mode_change_requested`(fields `from`/`to`) → 다음 `camera_start_ready` 또는 `camera_warm_reconfiguration_ready`/`multicam_warm_reconfiguration_ready`의 `log_host_seconds` 차이.

## 호스트 테스트

지도 방향 검사(MAPDIR1005): `swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'RideHUDMapDirectionPolicyTests|RideHUDMapCameraPolicyTests'`. 실제 compass 센서 검사는 기존 위치 권한일 때만 실행하고 새 권한을 요청하지 않는다. 위치/course fixture, 센서 readback, UI 터치, Photos 저장 영상을 각각 분리 판정한다.
```sh
swift test --package-path Packages/CameraContracts --jobs 4
swift test --package-path ShotGuideCameraKit --jobs 4 # iOS 전용 테스트는 macOS에서 제외됨
```
iOS 전용 로직은 기본적으로 앱의 실기기 native 테스트로 확인합니다. 아래 시뮬레이터 명령은 사전 승인된 용도가 있을 때만 쓰는 예시입니다(SIMRUL1003, [engineering-rules.md §10](engineering-rules.md#10-실기기-기본시뮬레이터-사전-확인과-폐기--simrul1003): 이 예시는 승인이 아니다).
```sh
cd ShotGuideCameraKit
xcodebuild -scheme ShotGuideCameraKit-Package \
  -destination 'platform=iOS Simulator,name=<시뮬레이터>' \
  -derivedDataPath "/Volumes/외장형HDD/dev-scratch/BOKKI-Cam/sim-dd" -parallel-testing-enabled NO test   # 용도가 끝나면 이 폴더를 지운다
```

## Mac Catalyst 빌드 (IPADMAC1206)
```sh
xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" -destination 'generic/platform=macOS,variant=Mac Catalyst' \
  -configuration Debug -derivedDataPath /Volumes/BOKKICamWork/tmp/<요청ID>/dd -clonedSourcePackagesDirPath /Volumes/BOKKICamWork/spm \
  -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
```
Mac에서 `ShotGuideTests`를 실행하면 일부 테스트가 이 Mac의 사진 보관함에 테스트 영상을 저장하므로, 실행은 사용자가 정할 때만 한다. Mac에서 빠지는 테스트: 지도(MapLibre) 테스트, `MultiCamRotationTests`, `ShotGuideUITests.swift`(pinch·하드웨어 버튼).

## 실기기 단위 테스트 (ShotGuideTests)
```sh
Scripts/run_device_unit_tests.sh <기기 UDID>                       # 전체
Scripts/run_device_unit_tests.sh <기기 UDID> -only-testing:ShotGuideTests/<Class>/<test>
```
호스트 앱을 카메라 제한 인자로 띄운다(GRIDNIGHT1112). 그냥 `xcodebuild test`로 돌리면 앱이 카메라를 잡아 하드웨어 테스트가 실패하고 대기 촬영 작업이 돈다. 테스트 중 폰의 BOKKI CAM에는 "Camera restricted by policy"가 보이는 것이 정상이며, 다른 카메라 앱을 켜면 테스트가 실패한다. 일부 테스트는 사진 앱에 테스트 영상을 저장한다. 메뉴 화면 확인: `-ShotGuideUITestMenuProbe "<메뉴 제목>"`(예: `"White Balance"`), 실행 6초 뒤 그 메뉴가 열린다.

- DerivedData: `/Volumes/BOKKICamWork`가 마운트돼 있으면 스크립트 기본값이 `/Volumes/BOKKICamWork/tmp/unit-dd`다(SCRATCHDIR1118, 끝나면 `rm -rf /Volumes/BOKKICamWork/tmp/unit-dd`). 요청별로 나누려면 `BOKKI_TEST_DERIVED=/Volumes/BOKKICamWork/tmp/<요청ID>/unit-dd`.
- 결과: 끝에 `passed N / failed M / restarts R`, 실패한 테스트 이름, `log: build/validation/UNIT-<시각>/unit.log`를 출력한다. 보고·커밋의 `Tests:` 줄은 이 숫자를 쓴다. 실기기 전에 앱 빌드만 확인하려면 위 앱 빌드 명령의 `build`를 `build-for-testing`으로 바꾼다.
- 시작 직후 폰 화면을 본다. XCTest 암호 입력 창이 앱을 가리면 그동안의 테스트가 모두 실패한다.
- 배치 한 번의 실패 수를 회귀 지표로 쓰지 않는다. 지도 타일·카메라 점유·암호 창 같은 앞 테스트의 영향이 섞이므로, 실패한 것만 격리 재실행해 확인한다. 한 번에 전체가 통과한 기록이 있어야 "전체 통과"라고 쓴다.
- 앱 단위 테스트는 시뮬레이터에서 돌지 않는다(앱이 `ScreenCaptureKit`을 import하고 시뮬레이터 SDK에 없다).

## 실기기 UI 테스트
기기 잠금 해제와 UI Automation 허용이 필요하다. 암호/허용 화면에서 멈추면 "테스트 본문 0건 실행"으로 기록한다.
```sh
xcodebuild -project "BOKKI CAM.xcodeproj" -scheme ShotGuideUITests \
  -destination "platform=iOS,id=<ID>" -derivedDataPath /Volumes/BOKKICamWork/dd \
  -allowProvisioningUpdates -skipPackagePluginValidation -skipMacroValidation \
  'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
```
- 옵트인 UI 테스트의 환경 변수는 `TEST_RUNNER_` 접두사가 있어야 앱에 전달된다(예: `TEST_RUNNER_SHOTGUIDE_TEST_ALLVAL_PHYSICAL=1`). 없으면 0.1초 만에 skip되고 `TEST SUCCEEDED`로 보인다. 실제 실행은 `Test Case ... passed (N초)`의 N으로 확인한다.
- `-allowProvisioningUpdates`를 빼면 서명에서, `-disable-sandbox`를 빼면 매크로 확장에서 실패한다.
- XCUITest는 devicectl로 못 하는 UI 조작에만 쓴다(DEVCTL1030). 초기화 시간 초과가 나면 재시도하지 말고 원인을 기록한다. 자동화가 막힌 동안의 수동 확인은 "UI 테스트 통과"로 적지 않는다.
- 장시간 테이크 중 `capture_session_interrupted(reason=3)`가 나면 프레임이 끊겨 오디오·영상 길이가 어긋난다. 같은 테스트가 통과·실패를 오가면 이 인터럽트부터 본다.

## 메뉴 스윕 (MENUSWEEP1121)

모든 모드·레이아웃에서 컨트롤이 연결돼 있고 터치가 닿는지 실기기에서 한 번에 확인합니다. XCUITest 없이 앱 안에서 돕니다(Debug·acceptance 빌드 전용, `ShotGuide/CameraMenuSweep.swift`).

```bash
Scripts/menu_sweep_ip11.sh                       # iPhone 11 Pro, 전체(약 15~20분), 빌드 포함
Scripts/menu_sweep_ip11.sh "" creator,photo      # 시나리오 접두어만
Scripts/menu_sweep_ip11.sh <UDID> "" --no-build  # 이미 빌드한 앱으로
```

- 하는 일: 시나리오(Photo, Portrait, Video, Multi Photo, Multi Camera 3배치, Dual Aspect 2배치, Creator의 PiP/Single × Overlay/Separate × 빈 대본/대본)마다 접근성 트리에서 식별자(`shotguide.*`)가 있는 버튼을 모두 찾아 ① 위 레이어가 그 자리의 터치를 가져가는지 판정하고(`UISweepOcclusion`, 레이어는 화면이 `recordSweepLayers`로 등록) ② `accessibilityActivate()`로 눌러 화면·설정이 바뀌는지 본 뒤 ③ 연 것을 모두 닫습니다.
- 결과: `build/validation/MENUSWEEP1121/<시각>/summary.txt`·`sweep.json`·`*.jpg`. `blocked`는 가려진 컨트롤, `no_change`는 눌러도 변화가 없는 컨트롤(캡처를 보고 판정: 이미 선택된 값 다시 누르기는 정상), `disabled`는 꺼진 컨트롤과 그 힌트, `not_pressed`는 일부러 안 누르는 것(셔터, 모드 레일, 삭제·구매·앱 밖으로 나가는 것).
- 직접 실행: `-ShotGuideUITestPerformance -ShotGuideUITestMenuSweep [-ShotGuideUITestMenuSweepScenarios <접두어,…>] [-ShotGuideUITestRunToken <이름>]` → `Documents/MENUSWEEP1121/<이름>/sweep.json`, 로그 `menu_sweep_started`·`menu_sweep_step`·`menu_sweep_finished`.
- 못 보는 것: 실제 손가락 제스처(드래그·핀치·길게 누르기), 시스템 메뉴 안쪽 항목, 등록하지 않은 레이어(깊이 모니터·스코프·HUD 위젯을 끌어다 놓은 위치), 녹화 중 상태. 이들은 `test.md`의 [손] 항목으로 확인합니다.
- 새 화면 레이어가 터치를 받게 만들면 `recordSweepLayers`에 등록하고, 새 컨트롤에는 `accessibilityIdentifier("shotguide.…")`를 붙여야 스윕에 잡힙니다.

## 테스트 계층과 출시 게이트
증거 등급을 섞지 않는다. 아래 등급 없이 위 등급으로 기능을 통과시키지 않는다([engineering-rules.md §2](engineering-rules.md)).

| 게이트 | 증거 | 수단 |
|---|---|---|
| G1 컴파일 | `** BUILD SUCCEEDED **`(기기 대상) | xcodebuild |
| G2 정적 | `Scripts/audit_design_tokens.sh` exit 0, `Scripts/audit_camera_package_boundaries.sh` | Mac. 경계 점검이 "partially passed (source checks only)"로 끝나면 매니페스트 검증은 빠진 것이다 |
| G3 로직 | 패키지·앱 단위 테스트 | Mac `swift test`, 실기기 `run_device_unit_tests.sh` |
| G4 기기 동작 | 요청값→적용값 로그, 시작·전환 시간 | devicectl 프로브 |
| G5 저장본 | 방향·해상도·FPS·오디오·색 | 사진 앱 사본 |
| G6 화면 | 배치·상태·입력, 스크린샷 | `devicectl device capture screenshot` 또는 UI 테스트 |
| G7 사용자 | 대표님 확인 | 손 확인 |

출시 판정은 기능마다 필요한 게이트가 모두 충족될 때만 한다. 성능 판정은 iPhone 11 Pro, 기능·호환은 두 기기 모두. 측정에는 발열·저전력·전원·장면을 함께 적고, 조건 없는 수치는 비교에 쓰지 않는다. 기기 데이터(설정·앨범·큐·원본)를 지우는 테스트는 사전 승인 없이 돌리지 않는다.

## 저장본 판정
Photos 사본을 받아 방향·해상도·FPS·길이·오디오 트랙·검은 프레임을 확인한다(`ffprobe`/AVFoundation). 증거는 `build/validation/<ID>/`(큰 파일은 외장 디스크 scratch)에 두고 `test.md`에 경로를 남긴다.

## devicectl 프로브

실기기 테스트 기본 방식입니다(DEVCTL1030). 기기 잠금은 스크립트가 `mkdir`로 만드는 **폴더**라서 같은 경로를 `lockf`로 바깥에서 잡으면 스크립트가 30분 기다리다 멈춥니다([engineering-rules.md §6](engineering-rules.md)). 셸 스크립트(`devicectl_soak.sh`, `devicectl_verify_ip11.sh`, `menu_sweep_ip11.sh`, `portrait_bench.sh`, `overnight_reliability.sh`, `tune_lens_pair_device.sh`, `run_shotguide_ui_reliability.sh`)는 `Scripts/device_lock.sh`로 같은 잠금을 잡고(`BOKKI_DEVICE_LOCK`로 경로 변경), 남이 잡았으면 바로 끝나며, 자기가 만든 잠금만 종료 때 지웁니다. `run_shotguide_ui_reliability.sh`는 DESTINATION에 `id=<UDID>`가 있어야 합니다(REVIEW1130).

```bash
python3 -I Scripts/devicectl_night_ip11.py <batch> [app-to-install]
```

`build/validation/IP11NIGHT1101/<batch>.json` 큐를 iPhone 11에서 실행하고 `<batch>.results.jsonl`과 항목별 폴더를 남깁니다. 보통은 `build/validation/LITE1103/combo.sh <batch> [app]`로 돌립니다(잠자기 방지, 로그 `LITE1103/<batch>.log`). iPhone 18은 `BOKKI_DEVICE=<ID>`를 앞에 붙입니다(잠금은 기본값 `/tmp/bokki-device-<ID>.lock`).

- 측정 빌드: `build/validation/LITE1103/build.sh <tag>` → `/private/tmp/lite-w0-dd/Build/Products/Release-iphoneos/ShotGuide.app`(내장 디스크 경로라 SCRATCH1116에 어긋남: 쓸 때 스크립트의 DerivedData를 `/Volumes/BOKKICamWork/tmp/<요청ID>/`로 바꾼다). 측정에 쓴 앱은 `LITE1103/app-<tag>/`에 복사해 둡니다.
- 직접 실행할 때는 앱 인자 앞에 `--`가 필요합니다: `xcrun devicectl device process launch --device <ID> --terminate-existing com.taption.shotguide -- -ShotGuideUITestPerformance …`. 없으면 devicectl이 `-t`를 자기 옵션으로 읽어 실패합니다.
- `-ShotGuideUITestPerformance`만 주면 기본 프로브가 실제로 촬영해 사진 앱에 저장합니다. 단독 실행은 하지 않습니다.

자주 쓰는 인자는 모두 `-ShotGuideUITestPerformance`와 함께 씁니다.

- 반복 녹화: `-ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestPerformanceSoak -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode <mode> -ShotGuideUITestRecordingCycles N -ShotGuideUITestRecordingSeconds S -ShotGuideUITestRecordingResolution uhd4K|hd1080 -ShotGuideUITestRecordingFPS F -ShotGuideUITestRecordingAspect 16:9|4:3|1:1|9:16`(화면비를 주지 않으면 기본 4:3으로 잘려 저장됨). 설정을 저장하지 않는 실행에서 해상도·FPS 인자가 있으면 첫 Video 진입의 최대 포맷 기본 선택을 건너뛴다(FMTARG1110).
- 짧은 안정화 원본 검증: 위 반복 녹화에 `-ShotGuideUITestRecordingCycles 1 -ShotGuideUITestRecordingSeconds 12 -ShotGuideUITestRecordingStabilization auto|off -ShotGuideUITestExportOriginal`을 더한다. 15초 이하에서만 해당 촬영의 PhotoKit 원본 MOV와 `motion-samples-0.json`을 `Documents/SOAK301005/<run>/`에 남기며 모든 프레임을 디코딩한다. 두 조건을 한 기기에서 순서대로 찍고 회전 센서 경로와 화면 이동을 함께 비교한다. 손 이동 경로가 다르면 안정화 효과를 확정하지 않는다. 원본·센서 파일에는 시험 장면과 시각 정보가 있으므로 외부 공개하지 않는다. 명시 인자가 없는 일반 긴 녹화는 기존 제한된 검사다.
- 룩 지정: `-ShotGuideUITestRecordingColorEffect -ShotGuideUITestRecordingLook <id>`
- 저장 설정: `-camera.output.storagePolicy originalAndProcessed|processedOnly -camera.output.originalFirst2701 YES`
- 실시간 LUT 강제: `-camera.video.liveLUT YES|NO`
- 사진: `-ShotGuideUITestLUTShots <id,…|all> [-ShotGuideUITestShutterBurst N]`
- CREATOR1215 기기 잠금을 잡고 `BOKKI_TEST_OUT="$out/CreatorDevice" Scripts/run_device_unit_tests.sh "$device" -only-testing:ShotGuideTests/CameraFeatureModelsTests/testCreatorLocalFolderAndBookmark -only-testing:ShotGuideTests/CameraFeatureModelsTests/testCreatorConflictDoesNotBlockOtherProjects -only-testing:ShotGuideTests/CameraFeatureModelsTests/testCreatorCompanionDetection -only-testing:ShotGuideTests/CameraFeatureModelsTests/testCreatorActualPhotoSaveKeys -only-testing:ShotGuideTests/DeferredPhotoLibraryWriterTests -only-testing:ShotGuideTests/DeferredPhotoJobStoreTests`로 임시 폴더 생성·이름 변경·북마크 복구·파일 충돌 격리와 사진 저장을 확인한다. unit.log의 `Creator route`는 해당 기기의 URL 스킴 지원 여부다. 설치 여부나 앱 전환 성공을 보장하지 않는다. 실제 Files 권한과 Photos 접근은 별도 확인한다. `BokkiCreatorTests`는 순수 모델의 기간·선택·중복·파일 필드 검사다.
- CREATOR1215C 전용 시뮬레이터에서만, 새 CAM 컨테이너와 Creator를 지원하는 Editor가 있을 때 `TEST_RUNNER_SHOTGUIDE_CREATOR_LINK=1`과 `-only-testing:ShotGuideUITests/ShotGuideUITests/testCreatorProjectMenuAndEditorLink`로 메뉴부터 Editor 첫 폴더 연결 화면까지 확인한다. 기존 프로젝트에 영향을 주지 않는 환경을 사용한다. 첫 연결은 폴더 권한을 부여하지 않는다.
- CREATOR1215E CAM→Editor 연속 검사는 기존 합성 자료 전용 시뮬레이터와 빈 CAM 컨테이너, 폴더 연결이 없는 Editor 개발판에서만 한다. Editor 기존 편집본의 해시를 확인한다. 시뮬레이터 Photos의 bk7-portrait.mov(3초), cam-still.jpg, bk7-landscape.mov(4초)만 쓴다. 테스트 앱에 Photos 접근이 필요하다.
  1. CAM 호스트에 `-ShotGuideUITestNoPreferencePersistence -ShotGuideUITestIsolatePendingWork -ShotGuideUITestCameraRestricted -ShotGuideUITestPerformanceManualStart`를 주고 `TEST_RUNNER_SHOTGUIDE_CREATOR_TIMELINE=1`로 `ShotGuideTests/CameraFeatureModelsTests/testCreatorPrepareSharedTimeline`을 단독 실행한다. CAM 프로젝트 시각은 1초, 3초, 10초로 합성한다.
  2. 같은 CAM 컨테이너를 유지하고 같은 환경 변수로 `ShotGuideUITests/ShotGuideUITests/testCreatorSharedTimeline`을 실행한다. 플로팅 메뉴에서 Editor로 전환하고 파일 앱에서 CAM 폴더를 선택해야 하므로 XCUITest를 사용한다. 총 7초·3초 다음 4초·2초 위치의 사진 1초, 사진 제외와 실행 취소를 확인한다.
  3. `TEST_RUNNER_SHOTGUIDE_CREATOR_REOPEN=1`로 `ShotGuideUITests/ShotGuideUITests/testCreatorTimelineReopenAndDisconnect`를 실행한다. 선택기를 다시 띄우지 않고 같은 편집을 열 수 있는지 확인한 뒤 시험 폴더 연결을 해제한다. Editor 원래 편집본의 해시와 연결 해제 여부를 대조한다. 세 단계 모두 실행 이름과 passed를 확인한다.
- 실기기 CAM→Filter는 새 테스트 촬영과 앱 전환이 허용된 기기에서만 진행한다. 두 앱의 Debug 설치본을 확인하고 Filter 담당과 기기 사용 순서를 맞춘다. CAM의 PAIR1215 HEIF 설정에 `-ShotGuideUITestCreatorFilter`를 추가한다. 보관함 전체 조회와 시각 범위 검색을 끄고 해당 촬영에서 얻은 원본·처리본만 검사한다. 별도 `BOKKI CAM/Creator Test/BOKKI Creator` 폴더에 참조 파일을 쓰고 Filter로 연다. 테스트 사진과 참조 파일은 기기에 남는다. 기기에서 `Documents/CreatorFilterStatus.txt`의 고정 코드만 확인하고, 화면·미디어·식별자·프로젝트 파일은 가져오지 않는다. `verified-and-opened`는 동일 밀리초 원본·처리본 검증, 파일 재열기와 URL 열기 수락까지다. 수신·폴더 연결과 편집은 Filter에서 별도 확인한다. 같은 프로젝트 재전환은 촬영 인자를 빼고 `-ShotGuideUITestCreatorFilter -ShotGuideUITestCreatorReopen -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestIsolatePendingWork -ShotGuideUITestCameraRestricted -ShotGuideUITestPerformanceManualStart`만 전달한다. 격리 폴더 안의 단일 시험 파일만 허용하며 `Documents/CreatorReopenStatus.txt`의 고정 상태만 확인한다.
- PAIR1215 단일 룩 저장본 대조는 Debug에서 `-ShotGuideUITestPerformance -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestIsolatePendingWork -ShotGuideUITestLUTShots shotguide-golden_years_film -ShotGuideUITestRecordingLUTIntensity 0.8 -ShotGuideUITestPhotoCodec heif -ShotGuideUITestNaturalPhoto NO`로 실행한다. JPEG는 `heif`를 `jpeg`로 바꾼다. Natural은 `heif`와 `-ShotGuideUITestNaturalPhoto DNG`를 사용한다. 한 번 실행할 때 한 장 촬영하며 사진 앱에 원본과 처리본(Natural은 DNG 추가)이 남는다. 이 조합은 일반 LUTShots와 달리 앱 임시 폴더에서 PhotoKit 저장본을 읽고 복사본만 지운다. 기기 잠금과 devicectl 실행 방식은 위와 같다.
- 새 `Documents/LUTSHOT1101/<run>/shots.json`만 외장 작업 폴더로 복사한다. `completed`는 추출 종료다. `python3 -B Scripts/check_bokki_pair.py heif <shots.json>`의 종료 코드 0으로 실제 대조를 확인한다. 첫 인자는 `heif`, `jpeg`, `natural` 중 하나다. Natural은 원본 DNG 형식, 두 현상본과의 촬영 키 일치, 세 자산의 PhotoKit 촬영 시각 차이 1초 미만(`sameCaptureTime`)도 검사한다. 시각은 짝 판정에 쓰지 않는다. 다른 룩과 강도는 `--look <id> --strength <0…1>`로 지정한다. 보고서 전체에는 환경 정보가 있으므로 앱 간 전달 시 일반 사진의 룩 5개 필드와 선택적 `outputRole`만 추린다.
- 같은 기기에서 이번에 생성한 세 보고서를 순서대로 지정한다. `python3 -B Scripts/check_bokki_pair.py handoff <HEIC의 shots.json> <JPEG의 shots.json> <Natural의 shots.json>`은 기종과 세 형식의 검사 결과, 일반 사진 두 형식 간 문자열 일치를 확인하고 Filter용 원본 5필드·처리본 6필드 JSON 배열만 출력한다. 기종이 같아도 동일 기기·동일 실행 묶음인지는 파일을 수집할 때 확인한다.
- FIVE1215 단일 영상은 Debug에서 `-ShotGuideUITestPerformance -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestIsolatePendingWork -ShotGuideUITestRecordingRepeat -ShotGuideUITestSingleVideoSave -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingCycles 1 -ShotGuideUITestRecordingSeconds 3 -ShotGuideUITestRecordingFPS 30 -ShotGuideUITestRecordingAspect 16:9 -ShotGuideUITestRecordingWithoutHUD -ShotGuideUITestRecordingColorEffect -ShotGuideUITestRecordingLook shotguide-golden_years_film -ShotGuideUITestRecordingLUTIntensity 0.8 -ShotGuideUITestRecordingLookReadback -camera.output.storagePolicy originalAndProcessed -camera.metadata.locationTagging NO`로 실행한다. Horizon은 `-ShotGuideDebugHorizon`을 더한다. HDR은 `-ShotGuideUITestRecordingHDR`와 강도 1을 쓰고 실제 트랙의 색공간을 확인한다.
- 사진 보관함에 3초 영상과 오디오가 남는다. 읽기용 복사본은 기기 임시 폴더에서 검사 후 삭제한다. 새 `Documents/CRTSAV1005/<run>/measurements.json`만 외장 폴더로 복사한다. `python3 -B Scripts/check_bokki_video.py --recording live <measurements.json>`으로 단일 처리본을, `--recording horizon`으로 원본·처리본을 대조한다. 강도 1은 `--strength 1`을 추가한다. HLG 검사는 촬영 시 `-ShotGuideUITestRecordingHDR`, 검사 시 `--require-hlg`를 추가하고 2020/HLG/2020을 확인한다. 센서 EDR만으로 통과시키지 않는다. 보고서에는 자산 식별자와 환경 정보가 있으므로 공유하지 않는다.
- 녹화 뒤 첫 사진(PHOTO48FIRST1126): `-ShotGuideUITestLUTShots identity -ShotGuideUITestShotAfterTake <룩>` → 녹화 전·후 한 장씩, 로그 `photo_shutter_configuration`의 `rebuild`·`bakes`
- 첫 사진 해상도 비교(PHOTO24FIRST1128): 장시간 사진 프로브에 `-ShotGuideUITestFirstShutterDelayMs N`(첫 셔터만 지연), `-ShotGuideUITestNoZeroShutterLag`(제로 셔터 랙·반응형 촬영 끔); 결과는 `photo_native_capture_telemetry`의 `resolved_width`·`capture_ms`·`requested_dimensions`·`output_max_dimensions`·`prepared_dimensions`·`ms_since_prepare_started`·`ms_since_prepare_finished`(끝나지 않았으면 `pending`)
- 모드 전환: `-ShotGuideUITestModeBenchmark`, `-ShotGuideUITestSessionChurn -ShotGuideUITestSessionChurnIterations N`
- 레시피 속도: `-ShotGuideUITestRecipeBench` → `Documents/LUTRECIPE1102/bench.json`
- 얼굴 처리 속도: 위 벤치의 `cube_face_glow` 행(`CameraLUTFaceGuard.softGlow`).
- Chart 측정: `-ShotGuideUITestRecipeChart` → `Documents/LUTRECIPE1102/chart.json` ([lut-recipe.md](lut-recipe.md))
- 렌즈 왜곡 값(DISTTABLE1112, 촬영 저장 없음): `-ShotGuideUITestPerformance -ShotGuideUITestDistortionProbe -ShotGuideUITestNoPreferencePersistence` → `Documents/DISTTABLE1112/distortion.json`. Multi Photo로 바꿔 렌즈별 지원 여부를 읽고(촬영 없음), 앱 카메라를 멈춘 뒤 후면 가상 카메라로 측정 촬영 한 번을 해서 렌즈별 intrinsic·기준 크기·왜곡 중심·lookup table·맞춘 계수와 오차를 적는다. 약 35초 뒤 `state`가 `done`이면 끝(`unavailable`·`capture_failed`면 `notes`와 렌즈별 `missing`에 이유). 표에 넣을 값은 `LensDistortionProbeReport.tableEntries`.
- Multi Photo Merge(합성)는 숨김이다(MERGEOFF1120, `MultiPhotoMergeMode.isOffered = false`). 코드는 남아 있고 `true`로 되돌리면 아래 프로브가 다시 의미를 가진다(꺼진 동안 `-camera.multiPhoto.mergeMode`는 `none` 외 값이 무시된다). 시차·포맷(MERGESYNC1113): `multi_photo_service_capture_format_applied`, `multi_photo_service_photo_request_begin`/`multi_photo_service_photo_delegate_complete`의 `capture_timestamp_ns` 비교, `wide_extended_composition_completed.skew_ms`. 수동 정렬(MERGEADJ1113): `-camera.mode multiPhoto -camera.multiPhoto.mergeMode wideExtended -ShotGuideUITestMergeAdjustPanel`, 값 주입 `-camera.multiPhoto.mergeAdjustment '{offsetX="0.004";offsetY="-0.002";scale="1.004";ultraWideK1Delta="0.02";}'`. 자동 정렬(MERGEAUTO1119): `-ShotGuideUITestRecordingMode multiPhoto -ShotGuideUITestLongRunPhotoCount 1 -ShotGuideSelectAllMultiPhotoRoles -camera.multiPhoto.mergeMode wideExtended -camera.validation.thumbnailSide 4096` 뒤 `-ShotGuideUITestLogTail`로 `wide_extended_composition_completed`의 `auto_model`·`auto_reason`·`auto_rms_px`·`seam_error_before`·`seam_error`를 본다(합성본은 `Documents/PERF1011A1/<run>/<take>/…-asset-N-photo.jpg` 중 3024×4032가 아닌 한 장). 호스트: `swift test --package-path Packages/CameraContracts --filter LensPairAlignmentTests`, `swift test --package-path ShotGuideCameraKit --filter WideExtendedComposition`.
- 왜곡 표 튜닝(DISTTABLE1112, Mac에서 실행): Multi Photo로 찍은 1배·광각 한 쌍에서 광각의 남은 왜곡을 잰다. 한 번에(촬영·받기·측정, 기본 iPhone 11 Pro 3회): `Scripts/tune_lens_pair_device.sh [UDID] [횟수]` → 결과 `/private/tmp/bokki-lens-tune/<시각>/shotN/{wide,ultra,merged}.jpg, fit.json`. 도구만 빌드: `mkdir -p /tmp/tune && cp Scripts/tune_lens_pair.swift /tmp/tune/main.swift && swiftc -O /tmp/tune/main.swift Packages/CameraContracts/Sources/CameraContracts/LensPairDistortionFitter.swift -o /tmp/tune/tune_lens_pair`, 측정 `tune_lens_pair --wide <1배> --ultra <광각> --zoom <합성 로그 zoom_ratio> --json out.json`, 자가 점검 `--synth out.png --k1 -0.08`(값을 아는 광각 그림을 만들어 다시 재면 k1이 0.001 안으로 나와야 함). 사진은 `-camera.validation.thumbnailSide 4096`으로 받아 온다. 스크립트는 끝에 `VERDICT:` 줄로 쓸 수 있는 측정인지 판정하고, 기기 로그는 읽지 않는다(20MB 넘는 로그를 반복 복사하면 devicectl 파일 서비스가 멈춤). 배율은 `BOKKI_TUNE_ZOOM`(기본 2.0651, iPhone 11 Pro 실측 1.93). 장면은 화면 전체가 10m 이상 먼 곳이어야 한다(가까우면 시차가 왜곡으로 읽힘: 책상 근접 쌍은 121칸 중 5칸만 맞아 거부됨).
- 색 일치: `-ShotGuideUITestLiveLUTParity` → `Documents/SAVEHW1101/parity.json`
- 실시간 LUT 측정: `-ShotGuideUITestPerformanceVideoOnly -ShotGuideUITestPerformanceWaitForProcessing -ShotGuideUITestVideoLUT <look> -ShotGuideUITestVideoFormat 3840x2160@30 -ShotGuideUITestVideoSeconds N` → `Documents/IP11OPT001/<run>/measurements.json`
- 멀티카메라 실시간 합성: `-ShotGuideUITestRecordingRealtimePiP -ShotGuideUITestRecordingMode dualCapture -ShotGuideUITestRecordingLook <look>` → 기록 `realtime_pip_result`(`queue_listed` 포함), `multicam_live_lut_finished`, `multicam_realtime_pip_finished`. 큐 정의 예: `build/validation/IP11NIGHT1101/m18d.json`
- 로그 끝부분: `-ShotGuideUITestPerformance -ShotGuideUITestLogTail` → `Documents/SAVEHW1101/log-tail.jsonl`(실행 시점의 마지막 4 MB를 한 번 저장). 진단 로그 전체는 9 MB 넘으면 복사가 끊길 수 있어 이 방법을 쓴다. 사용자가 직접 찍은 테이크처럼 프로브를 다시 돌리면 끝부분이 밀려나는 경우에는 `Library/Application Support/ShotGuide/Diagnostics/camera-latest.jsonl` 전체 복사를 먼저 시도한다(17.5 MB가 한 번에 복사된 적이 있다). 다른 프로브와 같이 주면 프로브가 돌지 않으니 프로브가 끝난 뒤 따로 실행한다. 세션 반복 결과는 파일이 없고 이 로그의 `session_churn_stress_finished`로만 확인합니다.
- Multi Photo 렌즈 선택: `-camera.multiPhoto.selectedRoles '(backWide)'`. 결과는 `Documents/PERF1011A1/<run>/measurements.json`.
- 실시간 LUT 표 손상 재현: `-ShotGuideUITestLiveLUTBakeStress`(합성 어두운 프레임, NaN·흰 픽셀 수).
- Slow Motion·Time-lapse는 독립 모드가 아니다(`8eb3ba5`). 고프레임은 `-ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingFPS 120|240`, 간격 촬영은 `-ShotGuideUITestRecordingTimeLapseInterval <초>`로 Video에서 돌린다. `slowMotion`·`timeLapse` 모드 인자는 `unsupported_mode`로 끝난다.
- 시작값 고정(NoPreferencePersistence일 때만): `-ShotGuideUITestInitialFlashMode off|auto|on`, `-ShotGuideUITestInitialHistogram`. 화면 확인용(`devicectl device capture screenshot --destination x.png`).
- 그리드 화면 확인(GRIDNIGHT1112, `-ShotGuideUITestPerformance` 없이 씀, 촬영 없음): `-ShotGuideUITestNoPreferencePersistence -camera.mode <mode> -camera.gridPreset <preset>`, N×N은 `-camera.grid.dimension '<integer>7</integer>'`, 오버레이는 `-camera.overlayGridSlot '<integer>1</integer>'`(끄기 `0`). 멀티카메라 레이아웃은 `-ShotGuideUITestMultiCameraLayout pictureInPicture|speaker|equalSplit`(모드 `dualCapture`) 또는 `portraitOnTop|landscapeOnTop`(모드 `dualAspect`), 실행 4초 뒤 바뀌므로 12초 이상 기다려 찍는다. 방향 강제: `-ShotGuideUITestOrientation -ShotGuideUITestPhysicalOrientation portrait|landscapeLeft|landscapeRight`(앱 판단만 바뀌고 카메라 영상은 실제 폰 방향을 따른다). `-camera.multicam.layout`만 주면 레이아웃 이름만 바뀌고 미리보기는 그대로다.
- 마무리 질문 응답: `-ShotGuideUITestFinishChoice finish|keep`(합성 대기 촬영에서 Finish Now 또는 Keep Originals).
- 수평 각도(NoPreferencePersistence일 때도 적용, HZFULL1117): `-camera.horizon.fixedCropAngle 10|15|20|30|180`(180 = Full). 적용 확인은 `horizon_lock_frame_metrics.crop_scale`(1080×1920 기준 15° 1.426, Full 2.040).
- 수평 싱크 진단(HZSYNC1117): `horizon_sync_frame_attachments`(노출 읽힘), `horizon_sync_estimate`(2초마다), `horizon_sync_report`(정지 때, `camera` 필드 = 저장 키의 카메라). 세게 흔든 테이크의 실제 잔차는 이 값보다 저장본으로 잰다: 원본(`_Original`)과 수평본에서 프레임마다 곧은 모서리(문틀 등)의 기울기를 재 비교한다(프레임 사이 Vision 정합 이어 붙이기는 세게 흔들면 오값이 나와 쓰지 않는다). 사용자가 보낸 파일은 전송 중 다시 인코딩될 수 있다.
- 수동 노출: `-camera.pro.exposureMode manual -camera.pro.iso '<real>3074</real>' -camera.pro.shutter '<real>0.0333</real>'`. 숫자를 그냥 넘기면 문자열로 읽혀 무시되고 ISO 100, 1/60로 찍힙니다. 실제 값은 `measurements.json`의 `manualISO`로 확인합니다.
- 4K30 LUT는 iPhone 11에서도 실시간이라 정지 뒤 내보내기가 생기지 않습니다. `-ShotGuideUITestRecordDuringExport`(내보내기 중 촬영)는 이 조건에서 `cycle_0_export_running` 시간 초과로 끝납니다.

`devicectl device copy from`은 약 9 MB 넘는 파일을 중간에 실패합니다. `--username`을 받지 않습니다. `devicectl device capture screenshot`은 `--destination <파일>.png`를 씁니다(`--output` 아님). `device info files`는 `--username mobile`과 `--subdirectory`를 받으며, Wi-Fi 연결에서는 앱 전체 목록에 몇 분 걸리므로 폴더를 지정합니다.

## Light 효과 (GLOW1114·STAR1114)

Photo·Portrait에서 효과가 켜져 있으면 뷰파인더에도 그립니다(LIGHTPREV1127). 설정은 `camera.photo.light.*` 기본값이라 실행 인자로 바로 켭니다(숫자는 글자로 넘겨도 읽음). 모드는 `off|glow|starlight`.

```bash
# Glow 켜고 촬영 프로브 (각도 270 = 아래로)
xcrun devicectl device process launch --device <ID> --terminate-existing com.taption.shotguide -- \
  -camera.mode photo -camera.photo.light.mode glow \
  -camera.photo.light.glow.angle 270 -camera.photo.light.glow.length 0.5 -camera.photo.light.glow.intensity 0.6
# Starlight
... -camera.photo.light.mode starlight -camera.photo.light.star.points 6 \
  -camera.photo.light.star.length 0.18 -camera.photo.light.star.intensity 0.6
# 패널 화면 확인(디버그 빌드, 촬영 없음) 뒤 devicectl device capture screenshot
... -ShotGuideUITestNoPreferencePersistence -camera.mode photo -camera.photo.light.mode glow -ShotGuideUITestLightPanel
```

- 로그: 저장된 사진마다 `light_effect_applied`(`light_mode`, `angle`/`points`, `length`, `intensity`, `render_ms`, `pixel_width`/`pixel_height`, `orientation`, `output`=`single`|`lens_<role>`|`merge_<fov>`, `with_look`). 실패는 `light_effect_failed`(사진은 효과 없이 저장). 패널은 `light_panel_still_ready`(`origin` preview|reference, `frame_requested`).
- 저장본: 메타데이터에 `lightEffect*` 필드. 효과를 끈 사진에는 없어야 합니다. 방향은 "저장본 받아서 방향 확인"처럼 받아서 똑바로 세워 봅니다.
- 호스트: `cd Packages/CameraQualityKit && swift test --filter CameraLightEffectTests`, `cd Packages/CameraLUTKit && swift test --filter 'CameraLightStreakTests|CameraStarlightTests'`. 앱 테스트는 `ShotGuideTests/PhotoLightEffectTests`.

### 영상 Light (LIGHTVID1114)

같은 설정(`camera.photo.light.*`)을 Video 모드의 일반 촬영에 건다. 대상: Video 모드, Horizon Lock 끔, 타임랩스 아님, ProRes 아님,
기종별 상한 이하(기본 30fps, iPhone 14 Pro 이후 60fps: `DeviceFeatures.videoEffectMaxFrameRate`, `-camera.video.light.maxFrameRate <fps>`로 측정용 변경), LUT가 없거나 촬영 중 적용되는 LUT. 이 조건이면 촬영이
데이터 출력 writer 경로(`shared_video_data_movie_started`)로 가고 `LiveLightTrailRenderer`(Metal, 짧은 변 360px 작업본)가 프레임마다 그린다.
화면(뷰파인더)도 같은 렌더러로 그린다: Light가 켜지면 프레임 경로(`preview_source`=`data_output`)로 바뀌고, 그려진 화면 위에
빛줄기를 덧그린다(SDR 화면만; HDR 화면은 그리지 않음).

```bash
xcrun devicectl device process launch --device <ID> --terminate-existing com.taption.shotguide -- \
  -ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestNoPreferencePersistence \
  -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingSeconds 8 -camera.photo.light.mode glow
```

- 로그: `light_video_take_started`(`drawn`=true, `width`/`height`, `rotation`, `with_look`), `light_video_take_finished`(`lit`, `unlit`).
  통과: `unlit`=0, `recording_track_readback`의 `measured_frame_rate`가 설정값, `video_sample_count`가 길이×fps와 맞음.
- 기기 테스트: `Scripts/run_device_unit_tests.sh <ID> -only-testing:ShotGuideTests/PhotoLightEffectTests` — 방향(오른쪽·위·돌린 화면)과
  프레임당 시간(`LIGHTVIDEOCOST metal …`, 비교용 Core Image 경로는 `LIGHTVIDEOCOST …`)을 출력한다.
- 화면 확인: `-ShotGuideUITestNoPreferencePersistence -camera.mode video -camera.photo.light.mode glow` 실행 뒤 `xcrun devicectl device capture screenshot --device <ID> --destination x.png`.

## HUD·Dual Aspect 비트레이트 확인

프로브에는 이 촬영이 없어 최신 빌드로 직접 찍은 뒤 `-ShotGuideUITestLogTail`로 로그를 가져옵니다.

- 통과: `hud_export_source_quality`, `dual_aspect_export_source_quality`가 있고 같은 촬영에 `*_export_source_quality_failed`가 없습니다. 저장본이 원본 해상도를 유지하고 비트레이트가 target 근처이며 방향, 오디오, 메타데이터가 이전과 같습니다.
- 이벤트가 없으면 통과가 아닙니다.

## 저장본 받아서 방향 확인
Dual Aspect 촬영본은 앱 안에 남고, Multi Camera 촬영본(`DualCaptures/Take-*`)은 저장이 끝나면 곧 지워진다.
```sh
xcrun devicectl device info files --device <ID> --domain-type appDataContainer --domain-identifier com.taption.shotguide --subdirectory "Library/Application Support/ShotGuide/DualAspect" | grep "\.mov"
xcrun devicectl device copy from --device <ID> --domain-type appDataContainer --domain-identifier com.taption.shotguide --source "Library/Application Support/ShotGuide/DualAspect/<Take>/vertical-9x16.mov" --destination v.mov
ffmpeg -v error -y -ss 1 -i v.mov -frames:v 1 -vf scale=360:-1 v.jpg
```

## 손전등 자동 테스트 (TORCHPROBE1108)
앱이 모드를 스스로 오가며 5 ms 간격으로 LED 상태를 `torch_probe_state`에, 앱 호출을 `torch_call`에 남긴다. 끝에 Multi Photo를 플래시 On으로 한 번 찍는다(사진 앱에 저장됨). 약 75초 걸린다.
```sh
xcrun devicectl device process launch --device <ID> --terminate-existing com.taption.shotguide -- -ShotGuideUITestPerformance -ShotGuideUITestTorchProbe -ShotGuideUITestNoPreferencePersistence -ShotGuideInitialMode video -ShotGuideSelectAllMultiPhotoRoles
```
공유 센서 Dual Aspect는 `-ShotGuideUITestPerformance -ShotGuideUITestTorchProbeDualAspect -ShotGuideUITestNoPreferencePersistence -ShotGuideInitialMode dualAspect`(약 35초, 저장 없음). `torch_probe_step`의 `reentered`, `restarted` 앞에 `torch_reasserted`와 LED 켜짐이 있어야 한다.

판정: 전환마다 `torch_probe_state`가 `1/true/1.00`이 된 뒤 다음 전환 전까지 꺼지지 않아야 한다.

## 패키지 테스트 전체

```bash
for p in ShotGuideCameraKit Packages/CameraContracts Packages/CameraLUTKit Packages/CameraOverlayKit Packages/CameraQualityKit Packages/CameraEngineKit Packages/CameraPreviewKit; do (cd "$p" && swift test); done
```
```bash
Scripts/run_host_tests.sh
```

- 디스크: ShotGuideCameraKit은 인덱스 저장을 켜면 약 37 GB, 끄면 약 7 GB를 쓴다. `--jobs 4 --disable-index-store --scratch-path /Volumes/BOKKICamWork/tmp/<요청ID>/swift-<n>`을 붙인다.
- `--filter`는 테스트 메서드 이름으로 건다. 모듈 이름을 붙인 클래스 필터는 0개를 실행한 적이 있다. 실행 수를 꼭 본다.
- 빛 효과 속도(ENGFILTER1202): `BOKKI_BENCH=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/CameraLUTKit --filter CameraLightBenchmarkTests`.
- 엔진 공개 API를 바꾼 뒤 Filter 빌드: `~/Documents/BOKKI Filter`에서 `BOKKIFilter` 스킴을 `-destination generic/platform=iOS CODE_SIGNING_ALLOWED=NO`, `-derivedDataPath /Volumes/BOKKICamWork/tmp/<요청ID>/filter-dd`로 빌드한다. Filter는 이 체크아웃의 엔진 폴더를 경로로 참조한다. Filter 파일은 고치지 않는다.

## 함정

- **측정 프로브는 Debug에만 들어 있다**(`SHOTGUIDE_RECORDING_ACCEPTANCE`). TestFlight 빌드로는 측정할 수 없다. Release 성능을 재려면 `SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) SHOTGUIDE_RECORDING_ACCEPTANCE'`를 더해 빌드한다. `CODE_SIGN_*`을 명령줄에서 덮어쓰면 패키지 서명이 깨진다.
- **진단 로그 복사는 앱 종료 뒤에, 촬영 저장이 끝난 뒤에 한다**(저장 중 종료나 재설치로 촬영을 두 번 잃었다). 실행 중이면 0바이트이거나 끊긴다. 0바이트면 잠시 뒤 다시 복사한다. 상세는 [engineering-rules.md §8](engineering-rules.md). 로그가 크면 앱 종료 뒤 빈 파일을 `copy to`로 덮어써 비우고 시작한다.
- **`-camera.orientation.lock` 같은 실행 인자는 모드별 저장 설정(`mode-settings.json`)이 덮어쓴다.** 값이 문자열로 들어오는 점도 주의한다(`as? NSNumber`는 실패한다).
- **heartbeat의 프레임 간격·누락 수치는 프로브 탭 기준이다.** 네이티브 16:9 녹화에는 탭이 없어 `delivered_frames=0`이고, 4:3 크롭 경로의 간격도 저장 파일에는 없었다(BATCH1110). 저장본 완전성은 `recording_track_readback`의 `video_sample_count`와 `video_start/end_seconds`로 본다.
- **반복 녹화 프로브는 처리본이 계획된 촬영에서만 두 번째 Photos 자산을 요구한다(PROBEDRV1110).** LUT·Voice Clear·HUD·수평·심도가 없는 촬영은 원본 1개가 정상이며, 결과 메타데이터 `derivedOutputPlanned=false`와 `single_video_save_plan derived_output_planned=false`로 구분한다.
- **AirPods 경로는 자동 테스트에서 간헐적으로만 탄다.** 연결만 된 상태(A2DP)에서는 입력이 안 잡힌다(`no_bluetooth_route_evidence`). 착용 여부와 `airpods_recording_start_timing` 유무를 먼저 본다.
- **번들 ID는 `com.taption.shotguide` 고정**이다(ASC 레코드 `6804921457`).
- **마무리 질문이 뜨는 촬영(Seoul 같은 사후 처리 LUT, FINISH1105)은 `-ShotGuideUITestFinishChoice finish`를 줘야 내보내기가 돈다.** 주지 않으면 프로브가 "아니오"로 답해 `lut_export_source_quality`가 없다.
- **iPhone 18 저장 설정은 Dual Aspect 세로 칸이 전면이다.** 공유 센서 손전등 프로브는 이제 후면 광각으로 바꾼 뒤 시작한다(전면은 손전등 없음).
- **BUILD SUCCEEDED는 통과가 아니다.** 실기기 로그와 저장본이 근거다.
- **UI 자동화는 USB로만 된다.** Wi-Fi로 연결하면 설치·실행·단위 테스트까지만 된다.
- **`beginConfiguration`은 중첩된다.** 가장 바깥 commit에서만 적용된다(SDK 헤더). 그래서 안쪽 commit의 실패 처리는 동작하지 않는다.
- **periphery가 알려 준 줄 번호로 코드를 지우지 말 것.** 스캔한 뒤 파일이 바뀌면 다른 줄이 지워진다. 이 세션에서 실제로 일어난 일이다. **이름 기준 + 저장소 전체 `rg -w` 참조 0**인 경우에만 지운다.
- `xcodebuild test`는 실패한 테스트를 자동 재시도한다. 열 상태가 없는 성능 수치는 인용하지 말 것.
- AVAudioEngine 오프라인 렌더링에서는 `scheduleBuffer`의 async 버전을 쓰면 안 된다(영원히 반환하지 않는다).

패키지 테스트가 설명 없이 실패하면 `.build`를 지우고 다시 돌립니다(낡은 산출물 때문에 맞는 코드가 실패한 적이 있다).
- 시네마 사진 런치 인자(CINEMACOLOR1123): `-camera.photo.cinema`의 JSON 값은 기기에서 plist로 해석돼 무시되고 옛 프리셋이 남을 수 있으니 `'<string>{...}</string>'`로 준다. 실제로 적용된 단계는 로그 `cinema_still_report`(`steps`, `skipped`, `cinema_*` 값)로 확인한다.

## BYOA 관리 앱 연결 확인 (BYOA-RC6)

- Xcode 프로젝트의 BOKKI BYOA와 bokki-encoder-kit은 원격 커밋으로 고정한다. `Package.resolved`의 실제 revision과 프로젝트 참조를 대조하고, 외장 `-derivedDataPath`·`-clonedSourcePackagesDirPath`, 공용 `lockf -k /tmp/bokki-build.lock`, `-jobs 1`로 앱을 빌드한다.
- ShotGuide Debug·Release는 공용 운영 호스트를 사용한다. 의도적으로 `CAM_BYOA_HOST`를 비운 개발본은 연결을 비활성으로 표시한다. TestFlight에서는 누락을 허용하지 않는다. 호스트가 설정된 실기기에서는 AI Agents → Connect this app → 사용자 직접 승인 → 관리 앱 등록 상태 → 격자 후보 미리보기 → CAM 안에서 최종 Apply Grid 순으로 확인한다. 설치·서명·화면 열기만으로 실계정 인증이나 격자 적용을 통과 처리하지 않는다. PIN과 Face ID는 BOKKI BYOA 관리 앱에서만 입력한다.
- `bokki-byoa-cam://connect`는 CAM의 기존 AI Agents 설정 화면만 열며 티켓 발급·권한 승인·격자 적용을 자동 수행하면 실패다. 다른 호스트·경로·쿼리·프래그먼트 URL은 무시한다. 기존 기기 Keychain 기록은 검사 중 삭제하지 않는다.
