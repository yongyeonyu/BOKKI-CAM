# ShotGuide 다음 채팅 실행 프로토콜

`/Users/u_mo_c/Documents/taption cam`에서 ShotGuide 개발을 이어서 진행한다.

- 인계 ID: `TFREL90412`
- 갱신일: 2026-09-03 23:31 KST
- 대표님을 “대표님”으로 부르고 보고는 짧고 결론 중심으로 작성한다.

## 시작 프로토콜

1. 루트 `AGENTS.md`, 이 문서, `temp.md`, `test.md`를 전체 읽는다.
2. `git status --short --branch`, `git rev-parse HEAD`, `git rev-parse origin/main`, 원격 `main`을 직접 대조한다.
3. 임시 브랜치를 만들지 않고 `main`에서 한 번에 하나의 원자 아이템만 처리한다.
4. dirty 변경은 사용자 소유로 보고 임의 폐기하거나 다른 아이템에 섞지 않는다.
5. 연결 iPhone/iPad, 설치 버전, App Store Connect 상태는 이 문서가 아니라 live readback으로 다시 확인한다.
6. 설치·launch·센서 frame·실제 touch·저장 파일·TestFlight processing·Internal 연결은 각각 별도 gate로 판정한다.

## 현재 기준선

- canonical `main`: 다음 채팅 시작 시 `git rev-parse HEAD`와 `git rev-parse origin/main`으로 live readback한다.
- current canonical main SHA before this release-doc commit: `8b3368f` (next chat must live-read `git rev-parse HEAD` and `origin/main`); source implementation baseline `2801a60` includes `ALB9041A14` PhotosPicker file transfer and video poster loading. Creator settings duplicate script editor 제거 commit은 `6912ac6`, editor tap-to-focus stabilization은 `00578c6`, MICFLK8311 simulator transition stabilization은 `247a8cd`, Dual Aspect global LUT preview 연결은 `f82177a`, SENMAX9041 independent sensor negotiation 연결은 `4eeaf67`, PIPAUD9041 circular PiP normalization/hit-testing은 `3a6b806`, RESCHK9041 per-mode video format memory는 `3afe4b3`, mode fling prediction guard와 Ride HUD accuracy readback은 `8fcfc77`, PhotoKit lazy indexed lookup은 `35ca107`, `ALB9041A14` PhotosPicker file transfer/video poster는 `2801a60`, photo capture cancellation/reset/timeout은 `7e45ae7`, recording interruption/runtime finalization은 `9d51c15`, recording start callback gate는 `13cc675`, focus lock callback timeout/cancellation/reset은 `0254455`, burst lifecycle recovery는 `5fcb065`이다.
- 앱·Capture Extension·Controls Extension·Watch는 build 65 release artifact 기준 `1.0.0 (65)`이다.
- build 65 archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build65-ALB9041A14.xcarchive`의 codesign 검증과 Xcode Distribution upload가 통과했다. IPA SHA-256은 `93a49788cc03e4afb16ed580a02b594ba3f32958ad18eddeaa931253475bcad4`, ASC delivery `56e1ad25-3263-4850-8892-858385711009`는 `VALID`/`APP_STORE_ELIGIBLE`이다. `ShotGuide Internal` 그룹 `GET 200`에서 59개 빌드·build 65와 beta tester 1명(`INSTALLED`)을 readback했다. ASC UI tester screen readback만 별도다.
- build 64 archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build64-CAMRV90406.xcarchive`의 codesign 검증과 Xcode Distribution upload가 통과했다. IPA SHA-256은 `1e7c2449657e44bb6367a3f2e089a2b18ba8249951e92fab5f8a2f00015a3f35`, ASC delivery `4f348e3c-39bc-4f54-84d9-173ae6f4a8ec`는 `VALID`/`APP_STORE_ELIGIBLE`이다. `ShotGuide Internal` 그룹 `GET 200`에서 58개 빌드·build 64와 beta tester 1명(`INSTALLED`)을 readback했다. ASC UI tester screen readback만 별도다.

## 완료된 최신 실기기 증거

- iPhone 14 Pro CoreDevice: `C44AF739-127D-572D-AD83-417C7E879045`; 연결 상태는 매번 재확인한다.
- 전체 노출 11개 모드 순회 XCTest: 53.824초, 1/1 pass, 18회 전환에서 mode/graph/foreground 일치.
- single LUT portrait/landscape 방향: 30.468초, 1/1 pass; native/LUT TOP·framing·mirror 일치.
- MultiPhoto 3-role portrait TOP·AF 좌표: 14.955초, 1/1 pass; generation 1/2/3, black/fallback/stale/render failure 0.
- MultiPhoto focus/LOCK: 14.766초, 1/1 pass; 중앙 AF 약 369ms, stale/runtime error 0.
- `CAM91SHT14`: 셔터와 mode-picker gesture 충돌을 수정했다. MultiPhoto 실제 촬영 15.056초 1/1 pass로 3-role 저장과 idle 복귀를 확인했고, recent/shutter/flip 시작 모드 drag도 14.701초 1/1 pass였다.
- 이전 iPhone raw result bundle은 `CLN904X001` 정리로 삭제되어 현재 live completion 근거로 사용하지 않는다. 해당 모드·LUT·MultiPhoto·AF·셔터 gate는 필요 시 동일 signed main에서 재실행해야 하며, 현재 iPhone 재검증의 보존된 최신 결과는 `/tmp/MRG904-iphone-r2.xcresult`이고 runner automation timeout으로 테스트 본문은 실행되지 않았다.
- build 58 직접 설치·launch: iPhone `C44AF739-127D-572D-AD83-417C7E879045`와 iPad `4CEC6BE9-E528-52A1-AB94-654A6CDA7E5E`에 `com.taption.shotguide 1.0.0 (58)` 설치를 readback했고, launch PID `19594`·`10753`을 확인한 뒤 발열 방지를 위해 프로세스만 종료했다. 실제 touch·sensor frame·사진/영상 저장 gate는 별도 미완료다.
- iPad build 61 capability/UI 추가 검증 요약은 `CLN904X001`에서 raw result/attachment가 삭제되어 현재 증거로 사용하지 않는다. 이전 readback은 `state=ready`, physical 4/virtual 2, MultiCam set 7, single rear 4K60, rear MultiCam 4K60 미지원, tier maximum·buffer 8·encoder 2, 2048×2732 캡처였으며 동일 current-main에서 재실행해야 한다.
- `GRDCHK9041` current iPad Simulator overlay shape/grid editor와 overlay-photo fixture flow를 `2/2` 통과시켰다(`/tmp/GRDCHK9041-overlay-ipad.xcresult`). native Menu row hit-test clipping 관찰은 유지하며 physical Photos picker input·orientation bounds·burn-in exclusion·iPhone matrix는 별도 gate다.
- `BTNFIX8311` iPad 실기기 셔터는 사진 `1/1`(`/private/tmp/IPADBTNFIX8311-photo-r1.xcresult`)으로 실제 중앙 탭·Photos 원본 저장·preview 복귀·오류 0, 영상 `1/1`(`/private/tmp/IPADBTNFIX8311-video-r1.xcresult`)으로 `idle → recording → idle`·validated MOV/audio/PTS readback을 확인했다.
- `CAMERR9041` iPad MultiCam 사진 비활성·백그라운드 복구 및 Dual Aspect 공유 audio lane/waveform 과거 raw result는 `CLN904X001`에서 삭제되어 현재 증거로 사용하지 않는다. 동일 current-main에서 재실행해야 한다.
- `MICWF82701` iPad 일반 비디오 waveform/finalization도 `1/1`(`/private/tmp/MERGE904-video-waveform.xcresult`) 통과했다.
- `MICWF82701`·`DRECQ827A1` iPad Dual Capture도 전·후면·미사용 3개 audio lane 표시 `1/1`(`/private/tmp/MERGE904-dual-audio-lanes-r2.xcresult`) 및 실제 녹화 waveform 유지·finalization `1/1`(`/private/tmp/MERGE904-dual-recording-r2.xcresult`)을 통과했다. 독립 front/back 결과·각 route 동기·외장 route와 장시간 저장물은 별도다.
- `DRECQ827A1` iPad 전·후면별 format summary와 메뉴 노출 과거 raw result는 `CLN904X001`에서 삭제되어 현재 증거로 사용하지 않는다. 독립 front/back 결과·각 route 동기·외장 route와 장시간 저장물은 별도다.
- `CAMUI82905` iPad photo shutter-label/resource·Creator·album/relaunch UI smoke 과거 raw result는 `CLN904X001`에서 삭제되어 현재 증거로 사용하지 않는다. latest iPad UI/capability automation retries also stopped before the test body with `Timed out while enabling automation mode`; time-lapse layout result는 보존되어 있다.
- `CAM91BEN01` iPad 현재 노출 모드 순차 전환·mode readback·graph idle 복귀 과거 raw result는 `CLN904X001`에서 삭제되어 현재 증거로 사용하지 않는다. iPhone 센서/AF와 capability가 없는 MultiPhoto 4-role은 별도 미완료다.
- `DUA831CFG1` iPad Dual Aspect source-controls 과거 raw result는 `CLN904X001`에서 삭제되어 현재 증거로 사용하지 않는다. 독립 output save와 미지원 조합은 별도 검증한다.
- `UIAUD90301` 후속 iPad UI audit은 접근성 XXXL portrait, landscape readback, Dual Aspect source controls, Dual Capture audio lanes, Time-lapse preview를 `4/4`(`/private/tmp/UIAUD903-final-ui.xcresult`) 통과했다. mode rail 부분 라벨과 원형 PiP 확대 경계 이탈을 수정했고 compact audio/layout UI의 Dynamic Type 줄임표·겹침도 해소했다. 최종 2048×2732 캡처는 `/private/tmp/UIAUD903-final-attachments`에 export했다. mode/capture 접근성 semantic tree는 readback했지만 실제 VoiceOver 실행·읽기 순서는 별도 수동 gate다.
- iPhone retry `IPH904XCT2` again reached the paired iPhone 14 Pro runner but failed before test-body execution with `Timed out while enabling automation mode`; result `/tmp/MRG904-iphone-r2.xcresult`. The device still reports paired, DDI available, and local-network tunnel connected; no iPhone touch/sensor/save pass is claimed.
- `MUL904X002` current-main iPhone retry `/private/tmp/MUL904X002-iphone.xcresult` reached the UI runner but failed before test-body execution with `LocalAuthentication`/AutoUnlock timeout (`1 failed / 0 passed`). Follow-up `IPH904XCT3` photo and `IPH904XCT4` video each passed `1/1` on the iPhone 14 Pro (`/private/tmp/IPH904XCT3-photo.xcresult`, `/private/tmp/IPH904XCT4-video.xcresult`) with Photos-original/dataBytes and MOV/audio/PTS readback; sensor/whole-mode/LUT/orientation gates remain.
- `IPH904XCT5` sensor-preview, single-camera, LUT-orientation, and mode-drag retry was interrupted before test-body execution because preflight reported `Unlock ... iPhone to Continue`; `/private/tmp/IPH904XCT5-sensor-ui.xcresult` is retained as an interruption record, not a pass. Unlock the iPhone before resuming the sensor/whole-mode/LUT/orientation matrix.
- `MUL831ORI1` current-main iPad retries `MUL904X005` and post-cleanup `MUL904X006` at `/private/tmp/MUL904X005-multi-orientation.xcresult` and `/private/tmp/MUL904X006-multi-orientation.xcresult` both reached the iPad runner but failed before test-body execution with `Timed out while enabling automation mode` (`1 failed / 0 passed` each). The iPad reported `passcodeRequired=false`, `unlockedSinceBoot=true`, and usable DDI; no orientation/sensor/focus/save pass is claimed. Reconnect/recover device automation mode before another run.
- `SIM904X003` dedicated iPad Pro Simulator run `/private/tmp/SIM904X003-ui.xcresult` executed 16 selected UI tests with 11 passes and 5 failures. The failures are two mode rail `pano`/`portrait` mismatches, portrait UI rotation `299.1874`/`0`, top-control alignment `28.4861`/`38`, and missing 3×2 grid dimension control. The 6.7GB DerivedData and temporary simulator were removed after inspection; keep the result bundle as failure evidence.
- Historical iPad follow-up capability plan was `3/3` with standalone rear 4K60 available and rear MultiCam 4K60 unavailable; its raw result was removed by `CLN904X001`, so `CAM28IP4K2` is reopened for rerun. Writer/thermal and iPhone gates remain separate.
- iPad follow-up mode/idle plan `/private/tmp/IPAD904-next-gates.xcresult` passed `3/3`: two mode-drag paths and the 30-second idle photo-preview baseline passed. Long-duration thermal/power and iPhone mode/touch gates remain separate.
- `LSTSCR8291` simulator verification passed `1/1` on `LST904X001-iPhone16Pro` (iOS 26.5) at `/private/tmp/LST904X007-video-format-scroll.xcresult`; the retained menu screenshot shows the scrolled `2160 × 3840 · 9:16` last row with checkmark, and the post-selection control readback shows the requested value with simulator fallback. Physical iPad last-item scroll/select remains open.
- `CRETXT8271` current-main iPad Simulator retry `/tmp/CRETXT90401-r1.xcresult` reached the test body but failed because the software keyboard did not appear after tapping `shotguide.creator.editor`; do not count it as a pass. The retained iPhone Simulator run remains the safe-area/keyboard-dismiss evidence.
- `CRE904X003` current-main iPhone 17 Pro Simulator retry `/private/tmp/CRETXT90401-iphone.xcresult` reached the test body but also failed because the software keyboard did not appear after tapping `shotguide.creator.editor` (`1 failed / 0 passed`); do not count it as a pass. The historical iPhone 16 Pro Simulator run remains the safe-area/keyboard-dismiss evidence.
- `CRE904X004` repeated the same current-main iPhone 17 Pro Simulator selector after a clean simulator boot at `/private/tmp/CRETXT90401-iphone-r2.xcresult` and reproduced the keyboard-not-appearing failure (`1 failed / 0 passed`); do not count it as a pass.
- `CRE904X006` current-main iPhone 17 Pro Simulator Creator rerun `/private/tmp/CRE904X006-iphone.xcresult` passed `1/1`: actual text input, keyboard-dismiss accessory discovery/tap/dismissal, and safe-area editor width `0…402`.
- `CRE904X007` current-main iPad Pro 13-inch (M4) Simulator Creator rerun `/private/tmp/CRE904X007-ipad.xcresult` passed `1/1` with the same checks. Simulator Creator keyboard/safe-area gate is closed; physical-device keyboard and touch evidence remain separate.

## 최신 부분 검증

- `SIM904X012` full iPad Simulator UI-class run on `main@dcc7320` was interrupted at `testModeNavigationSmoke` during the system status-alert confirmation tap; partial `/private/tmp/SIM904X012-ipad.xcresult` recorded `8 passed / 16 skipped / 1 canceled` of 25 started tests. Treat as partial evidence only.
- `SIM904X016` iPad Simulator UI smoke batch was interrupted after 13 individual selectors passed during result finalization; `/private/tmp/SIM904X016-ipad.xcresult` records 13 passes and 1 canceled selector. The canceled video-format picker passed separately in `/private/tmp/SIM904X017-ipad.xcresult` (`1/1`), and the two selectors not reached by the interruption passed in `/private/tmp/SIM904X018-ipad.xcresult` (`2/2`), closing all 16 selected Simulator smoke selectors individually. Treat the interrupted batch as partial evidence, and keep physical touch/sensor/VoiceOver/thermal/TestFlight gates separate.
- `SIM904X020` passed the iPad Simulator overlay-photo editor selector `1/1`; `SIM904X021` passed the photo mode-picker geometry/swipe selector `1/1`. The `SIM904X019` group retry stalled during repeated mode-drag launch waits and was interrupted without a valid result bundle; do not count it as a pass.
- `SIM904X023` passed `testModeNavigationSmoke` `1/1` and `SIM904X024` passed `testResourceStatusPanelShowsCurrentStateAndTrend` `1/1` on iPad Simulator `DFNOUT0903`; retain `/private/tmp/SIM904X023-ipad.xcresult` and `/private/tmp/SIM904X024-ipad.xcresult`. These do not close physical gates.
- `DALUT90401` connected the global LUT item/intensity to both Dual Aspect live preview panes and was pushed in source commit `f82177a`; the shared LUT unit selector passed `1/1` in `/private/tmp/DALUT90401-unit.xcresult`. The Simulator did not publish `dualAspect` for the dedicated UI probe, so physical dual-pane LUT/color/saved-output/thermal readback remains next.
- `SENMAX9041` connected `DualSensorVideoNegotiator` to `MultiCamCaptureService` and was pushed in source commit `4eeaf6713c9be77095d752f6b2286d95028e33be`; front/back format IDs and frame durations are applied independently, with existing cost-aware fallback retained. `DualCameraEngineTests` passed `20/20`, `CameraFeatureModelsTests` passed `113/113` in `/private/tmp/SENMAX90401-tests-r2.xcresult`, and full `ShotGuideTests` passed `153/153` in `/private/tmp/SENMAX90401-full-app.xcresult`. Physical active-format, encoded output, writer PTS/bitrate, cost, thermal, and Photos readback remains next.
- `SIMUI90425` ran nine remaining iPad Simulator selectors from `main@4eeaf67` and passed `9/9` in `/private/tmp/SIMUI90425-r2-ipad.xcresult`, covering launch/HUD, bottom controls, audio-setting omission, Advanced Analysis labels, Creator editor keyboard/safe-area, compact Dual Capture labels, and vertical audio meters. Physical touch, VoiceOver runtime, sensor, recording, Photos, thermal, and TestFlight readback remains next.
- `SIMUI90426` ran the complete default `ShotGuideUITests` plan on iPad Simulator `DFNOUT0903` from `main@4eeaf67`: `59` executed, `38` physical-device/explicit-plan skips, `0` failures in `/private/tmp/SIMUI90425-full-ipad.xcresult`. All Simulator-eligible UI selectors passed; physical touch, VoiceOver runtime, sensor, recording, Photos, thermal, and TestFlight readback remains next.

`PIPAUD9041` ran the iPad Simulator circular PiP geometry selectors `2/2` on `DFNOUT0903` in `/private/tmp/PIPAUD9041-ipad.xcresult`; square persistence and safe bounds passed, while common export/compositor and physical circular touch/pixel/save gates remain next.

`RESCHK9041` ran `CameraFeatureModelsTests` on booted iPad Pro 13-inch (M4) Simulator `RUN0903G02`: the pre-change baseline was `114/114` in `/private/tmp/RESCHK9041-ipad.xcresult`, and the post-change full plan was `116/116 passed`, `0 failed` in `/private/tmp/RESMEM9041-full-ipad.xcresult`. This closes the current model/contract regression rerun only; physical active-format, first-frame, encoded raster/FPS, thermal recovery, and Photos readback remain next.

`RESCHK9041` also ran four current iPad Simulator UI selectors: launch `1/1` in `/private/tmp/RESUI9041-smoke-ipad.xcresult`, and mode navigation, last video-format selection, and compact dual-format summary `3/3` in `/private/tmp/RESCHK9041-ui-ipad.xcresult`. Physical touch/sensor/recording/Photos/thermal gates remain separate.

`ALBCHK9041` reran the current iPad Simulator photo-library paging model selectors `2/2` in `/tmp/ALBCHK9041-model-ipad.xcresult` and album open/close UI smoke `1/1` in `/tmp/ALBCHK9041-ui-ipad.xcresult`. Physical asset-volume, iCloud, latency, memory, PhotosPicker selection/cancel, and camera-resume gates remain separate.

`ICLCHK9041` reran the iPad Simulator iCloud exporter status/path selectors `2/2` in `/tmp/ICLCHK9041-ipad.xcresult`; actual iCloud Drive file, ubiquitous state, sync completion, and error-event readback remains a physical-device gate.

`ALLCHK9041` ran the complete `ShotGuideTests` app target on iPad Simulator `RUN0903G02` and passed `156/156` with `0` failures in `/tmp/ALLCHK9041-app-ipad.xcresult`.

`PKG904X001` ran all seven local Swift packages from source `main@5d8310a` and passed `199/199`: CameraContracts 31, CameraEngineKit 19, CameraLUTKit 10, CameraOverlayKit 5, CameraPreviewKit 2, CameraQualityKit 12, and ShotGuideCameraKit 120. Only existing Core Image kernel deprecation warnings were emitted.

`FIN9041R21` current `main@8fcfc77` targeted `CameraInteractionKitTests` passed `9/9`; iPad Simulator mode-rail and Ride dashboard selectors passed `2/2` in `/private/tmp/FIN9041-ui-ipad-r2.xcresult`. The first post-audit run is retained at `/tmp/FIN9041-ui-ipad.xcresult` as a predicted fast-fling overshoot diagnosis. The full `ShotGuideUITests` plan remains `59` executed, `38` skipped, `0` failures in `/private/tmp/CAMUI9042-all-ipad.xcresult` from the pre-change baseline `main@eee8415`.

`ALB827A002` current `main@35ca107` passed `ShotGuideTests` `156/156` and album open/close UI `1/1` on iPad Simulator. `PhotoLibraryMediaStore` retains the `PHFetchResult` and resolves current/adjacent `PHAsset` values lazily; physical 0/1/686/5,000 asset, iCloud/PhotosPicker, poster, memory, and touch gates remain.

`ALB9041A14` current `main@2801a60` replaced PhotosPicker raw `Data` loading with `FileRepresentation` temporary-file transfer and added a fast PhotoKit video poster while AVAsset loading is bounded. iPad Simulator `ShotGuideTests` passed `156/156`; generic Debug and Release builds passed. Physical large-library, iCloud/PhotosPicker cancellation, poster latency, touch, and save gates remain.

`CAMRV90402` current `main@7e45ae7` passed `ShotGuideTests` `156/156` on iPad Pro 13-inch (M4) Simulator in `/private/tmp/CAMRV90402-tests.xcresult`. Photo capture continuation now completes once on cancellation, graph reset, or 30-second timeout; physical interruption, save, and camera-session recovery remain.

`CAMRV90403` current `main@9d51c15` passed `ShotGuideTests` `156/156` on iPad Pro 13-inch (M4) Simulator in `/private/tmp/CAMRV90403-tests.xcresult`. Current-session recording interruption/runtime errors now request durable-priority finalization; pending recording starts are cancelled before graph recovery. Physical interruption/runtime/MOV save recovery remains.

`CAMRV90404` current `main@13cc675` passed `ShotGuideTests` `156/156` on iPad Pro 13-inch (M4) Simulator in `/private/tmp/CAMRV90404-tests.xcresult`. Single-camera recording state now waits for `didStartRecording`, with 10-second timeout/cancellation and early-finish cleanup; physical failed-start/interruption/MOV save recovery remains.

`CAMRV90405` current `main@0254455` passed `ShotGuideTests` `156/156` on iPad Pro 13-inch (M4) Simulator in `/private/tmp/CAMRV90405-r3.xcresult`. Focus-lock callbacks now complete through one-shot success, cancellation, graph reset, or a 3-second timeout; late callbacks are ignored. Physical focus response, photo save, and camera recovery remain.

`CAMRV90406` current `main@5fcb065` passed `ShotGuideTests` `156/156` on iPad Pro 13-inch (M4) Simulator in `/private/tmp/CAMRV90406-tests.xcresult`. Burst capture now returns the single-camera service to `ready` after ordinary cancellation or delegate failure while preserving `idle`/reset state and any completed partial saves. Physical burst capture/save and recovery remain.

`CAMUI90407` current-main iPad Simulator full `ShotGuideUITests` invocation was interrupted after `457.689s` at runner launch because Xcode repeatedly reported `IDELaunchParametersSnapshot ... no debugger version`; no test-body selector pass is claimed. The incomplete diagnostic bundle is `/private/tmp/CAMUI9047-full-ipad.xcresult`; its task-owned DerivedData was removed.

`CAMBLD9048` current `main@3bc4c8e` generic iOS `ShotGuide` app build passed with code signing disabled; only existing deprecation warnings were emitted. Its task-owned DerivedData was removed after readback.

## 다음 원자 아이템

`UIAUD90301` iPad mode rail/PiP clipping 수정·재캡처와 Dynamic Type/landscape semantic 검증은 완료했다. `LSTSCR8291` simulator menu scroll/last-option readback과 `ALBCHK9041` simulator 앨범 paging/open-close readback은 완료했지만 physical iPad last-item scroll/select, 실제 VoiceOver 실행·읽기 순서, iPhone sensor/whole-mode/LUT/orientation, iPad MultiPhoto orientation/save, build 63 `ShotGuide Internal` UI tester screen readback은 별도다. `MUL831ORI1`은 현재 iPad XCTest 자동화 모드 초기화 timeout으로 본문 미실행이며, 다음 작업은 기기 자동화 모드 복구 후 동일 matrix 재실행이다.

- iPhone 일반 사진: 실제 중앙 탭에서 `idle → busy → idle`, Photos/원본 저장, preview 복귀, 오류 0을 확인한다.
- iPhone 일반 영상: 실제 중앙 탭에서 `idle → recording → idle`, MOV duration/영상 decode/오디오 track/A·V PTS를 확인한다.
- mode drag 직후 셔터 탭이 누락되지 않는지 확인한다.
- MultiCam 녹화 중 사진이 미지원이면 무음 반환하지 말고 명시적 비활성 또는 안내 정책을 확정한다.
- iPad MultiCam 정책과 백그라운드 복구는 통과했으므로 동일 gate를 완료로 취급하고, iPhone에서만 남은 실제 touch/저장·장시간 안정성 결과를 별도로 닫는다.
- 실패 시 같은 원자 아이템 안에서 로그 원인 → 최소 수정 → focused test → 동일 실기기 재검증 순서로 닫는다.

이 gate 뒤에는 `CAM91BEN01`의 망원 AF·화질, 나머지 모드별 저장 방향, 30분 영상 에이징을 성능 → 화질 → 발열 순으로 직렬 진행한다. 다른 `temp.md` 항목은 완료 근거 없이 삭제하거나 중복 구현하지 않는다.

## 계속 지킬 규칙

- 새 요청은 영문+숫자 10자리 ID와 원인·해결·검증안을 `temp.md`에 먼저 기록한다.
- 대표님의 `ㄱㄱ` 또는 전체 실행 승인 범위만 구현한다.
- SOL·고속 모델을 사용하지 않는다. 병렬 분석은 Luna 최대 2개이며 메인만 코드를 수정한다.
- 임시 브랜치와 범위 밖 UI/UX 변경을 금지한다.
- 소스 편집은 `apply_patch`를 사용하고 관련 없는 dirty hunk를 보존한다.
- 원자 아이템마다 focused test → 영향 target Debug/Release → `git diff --check` → commit → clean `main` push를 지킨다.
- TestFlight는 upload 성공으로 닫지 않는다. `VALID`, `ShotGuide Internal` 연결, 그룹 빌드 목록과 내부 테스터 화면 노출을 readback한다.
- `temp.md`는 문서의 구현·자동·실기기·배포 합격 기준을 모두 통과한 section만 삭제한다.

## build 58 배포·기기 readback

- release source SHA: `80be30312ade42daabb6698cb0f065d0e15cdaaf`
- archive: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-01/ShotGuide-build58-TFRFIX8311.xcarchive`
- archive 앱 실행 파일 SHA-256: `938124c5a2206c3ebbf58fd24e2386e592b712a6ee52d33c23a22b67e64d1165`; Apple Development 서명과 `codesign --deep --strict` 통과.
- App Store export: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-01/ShotGuide-build58-TFRFIX8311-IPA-Export/ShotGuide.ipa`; SHA-256 `eafd7bb99b8f9dccfee91ad6a57362255a6fef57828127afafedcc84b23a3d03`; Apple Distribution 서명과 deep strict 통과.
- ASC build ID/Delivery UUID: `d9704633-2b78-4787-882b-56b13db680e6`; `VALID`, `expired=false`, `usesNonExemptEncryption=false`, `is-on-app-store-connect=true`, 내부 상태 `IN_BETA_TESTING`.
- `ShotGuide Internal` 그룹 ID `6a07ae25-4122-4f8d-b215-16874a39683b`; API에서 build 58 연결·53개 빌드·테스터 1명 `INSTALLED`를 readback했다. build 58 UI 직접 readback은 다음 채팅에서 필요 시 별도 확인한다.
- iPhone 14 Pro: CoreDevice `C44AF739-127D-572D-AD83-417C7E879045`, UDID `00008120-00092C3E14F0201E`, iOS `26.6.1`, Developer Mode/DDI/tunnel connected. `com.taption.shotguide 1.0.0 (58)` 설치와 launch PID `19594`을 확인 후 프로세스 종료.
- iPad Pro 12.9-inch 6th generation: CoreDevice `4CEC6BE9-E528-52A1-AB94-654A6CDA7E5E`, UDID `00008112-000964980E45401E`, iOS `26.6.1`, Developer Mode/DDI/tunnel connected. `com.taption.shotguide 1.0.0 (58)` 설치와 launch PID `10753`을 확인 후 프로세스 종료.
- 설치·launch는 통과했지만 센서 frame·실제 touch·Photos 원본·MOV decode/audio/A·V PTS는 이 작업에서 수행하지 않았다.
- 업로드 시 `MapLibre.framework` dSYM 누락 경고가 있었으나 ASC processing은 `VALID`로 완료됐다.

## build 61 현재 배포 readback

- source SHA: `33c201b08a9d41785e0ff48f5f219e67ad065176` (canonical main은 다음 채팅에서 live readback); archive: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build61-CAMUI90301.xcarchive`.
- IPA: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build61-CAMUI90301-IPA-Export/ShotGuide.ipa`; Apple Distribution, `get-task-allow=false`, Production iCloud entitlement, deep strict pass.
- ASC Delivery UUID: `d97fdfcd-b1b7-4e45-99e1-1054174c1eeb`; build `1.0.0 (61)`, `VALID`, `expired=false`, `usesNonExemptEncryption=false`, `is-on-app-store-connect=true`, `APP_STORE_ELIGIBLE`.
- `ShotGuide Internal` build 62 association POST `204`, group build list GET `200` with 56 builds including build 62, beta-tester GET `200` with 1 tester. ASC UI tester screen remains a separate visual gate.
- 자동 회귀 요약: `ShotGuideTests 152/152`, 핵심 UI `4/4`, iPad 촬영/방향 `3/3`, photo/video/LUT `3/3` 및 일부 iPad capability/UI/overlay 결과는 `CLN904X001`에서 raw bundle이 삭제되어 현재 evidence path로 사용할 수 없다. 패키지·소스 build 결과와 아직 보존된 최신 bundle만 live evidence로 사용하고 삭제된 gate는 재실행한다.

## build 62 현재 배포 readback

- source SHA: `28bd9f36c40071d941780fa26224d47e98826570`; archive: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build62-UIAUD90301.xcarchive`.
- IPA: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build62-UIAUD90301-IPA-Export/ShotGuide.ipa`; Apple Distribution, `get-task-allow=false`, Production iCloud entitlement, deep strict pass.
- ASC Delivery UUID: `c67eec82-3fda-4290-b69d-7e140d483722`; build `1.0.0 (62)`, `VALID`, `expired=false`, `usesNonExemptEncryption=false`, `is-on-app-store-connect=true`, `APP_STORE_ELIGIBLE`.
- `ShotGuide Internal` build 62 association POST `204`, group build list GET `200` with 56 builds including build 62, beta-tester GET `200` with 1 tester. ASC UI tester screen remains a separate visual gate.
- iPad Pro 12.9-inch 6th generation에 build 62 archive 앱을 설치하고 `com.taption.shotguide 1.0.0 (62)` 및 launch PID `12963`을 readback 후 종료했다. 설치·launch는 통과했지만 새 센서 frame·실제 touch·저장 합격은 주장하지 않는다.
- iPhone 14 Pro XCTest retry `IPH904XCT1` raw bundle은 `CLN904X001` 정리로 삭제됐다. runner initialization 단계 `Timed out while enabling automation mode`로 테스트 본문 전에 종료됐다는 요약만 유지하며, iPhone touch·sensor·save pass는 주장하지 않는다. 보존된 최신 retry는 `/tmp/MRG904-iphone-r2.xcresult`이다.
