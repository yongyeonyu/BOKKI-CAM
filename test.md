# ShotGuide physical-device validation ledger

Updated: 2026-09-03 16:10 KST
Source baseline: `main@00578c6` (`origin/main` matched; Creator editor focus stabilization included)
Release artifact: `ShotGuide 1.0.0 (62)` from app source `28bd9f36c40071d941780fa26224d47e98826570`

## Evidence rules

- Source/build/package tests, UI XCTest, device install/launch, actual touch, sensor output, saved artifacts, thermal/soak, and TestFlight processing/Internal readback are separate gates.
- A simulator result or semantic accessibility tree does not prove physical VoiceOver, camera sensor, Photos, MOV, iCloud, thermal, or battery behavior.
- A skipped test is recorded as capability-unavailable, not as a pass. A runner initialization failure has no test-body evidence.
- `PKG904X001` ran the seven local Swift packages from current `main@6912ac6`: CameraContracts 31/31, CameraEngineKit 19/19, CameraLUTKit 10/10, CameraOverlayKit 5/5, CameraPreviewKit 2/2, CameraQualityKit 12/12, and ShotGuideCameraKit 120/120; total 199/199 passed on 2026-09-03 14:36 KST. Package build emitted only existing Core Image kernel deprecation warnings.
- `CLN904X001` removed regenerable historical result bundles and attachments. Any row below marked historical/requires rerun is not current completion evidence; retained result bundles are the only live artifact references.
- `SIM904X003` ran 16 selected UI tests on a dedicated iPad Pro Simulator. The retained result `/private/tmp/SIM904X003-ui.xcresult` reports 11 passed and 5 failed; the simulator and its 6.7GB DerivedData were deleted after inspection. Failures remain open: mode rail swipe returned `pano` instead of `portrait` in two tests, portrait UI rotation was `299.1874` instead of `0`, top-control alignment was `28.4861` instead of `38`, and the 3×2 grid dimension control was not exposed.
- `SIMUI904X1` current-main focused UI rerun closed 4/5 isolated gates: top-control alignment `1/1` in `/private/tmp/SIMUI904X1-r2-ui.xcresult`, and mode drag, N×N grid persistence, and photo mode-picker separation `3/3` in `/private/tmp/SIMUI904X1-r3-ui.xcresult`. The portrait rotation gate remains open: `/private/tmp/SIMUI904X1-r6-orientation.xcresult` still reports XCTest frame `minX=299.1874` versus expected `0` after landscape readback; the accessibility hierarchy remains portrait-fixed. The simulator, task DerivedData, and duplicate export bundles were deleted after inspection.
- `SIMUI904X1` was revalidated after the portrait-canvas fix on `main@ad590c4`: `/private/tmp/SIMUI904X11-focused.xcresult` passed 4/4 (`testTopControlsShareOneAlignedRowOnSimulator`, `testModeDragStartsFromLeftShutterAndRightControlsOnSimulator`, `testOverlayGridSlotEditorPersistsPreviewOnlyDocument`, `testPhotoModePickerSwipeKeepsShutterSeparatedOnSimulatorPreview`) and `/private/tmp/SIMUI904X11-r10-orientation.xcresult` passed 1/1 (`testPortraitUIStaysFixedWhileModeTextTracksPhysicalOrientationOnSimulator`). Portrait-fixed relative geometry, both landscape orientation readbacks, control non-overlap, and mode text tracking passed; combined automated gate is 5/5. The dedicated simulator and DerivedData remain cleanup-only artifacts.
- `ADTXT82701` was validated on `main@0a34dba` with a dedicated iPhone 16 Pro Simulator. `/tmp/ADTXT904X003.xcresult` passed 1/1 and the screenshot attachment confirmed visible text labels for Histogram, Zebra, Focus peaking, Waveform, RGB parade, and Vectorscope in Advanced Settings.
- `CRE831TXT1` was validated on `main@eb084ce` with iPhone 16 Pro Simulator `CRE904X002-iPhone` (`1FFC8542-765E-4A8A-B62B-AF9CFB9DA9E8`, iOS 26.5). `/private/tmp/CRE904X002-r20.xcresult` passed 1/1: real editor tap showed the keyboard, the blue surface read back safe-area width `0…402`, and native `shotguide.creator.keyboardDismiss` removed the keyboard; screenshot attachment `CRE904X002-creator-editor-keyboard-dismiss` retained.
- `CRETXT8271` current-main iPad Simulator retry `/tmp/CRETXT90401-r1.xcresult` reached the test body but failed at the keyboard existence assertion after tapping `shotguide.creator.editor` (`1 failed / 0 passed`, 90.996s); no safe-area/dismiss pass is claimed from this run. The iPhone Simulator result above remains the valid keyboard/safe-area evidence; the iPad failure is retained for environment/app follow-up.
- `CRE904X003` current-main iPhone 17 Pro Simulator retry `/private/tmp/CRETXT90401-iphone.xcresult` reached the test body but failed at the same keyboard existence assertion after tapping `shotguide.creator.editor` (`1 failed / 0 passed`, 95.519s); no safe-area/dismiss pass is claimed from this run. The historical iPhone 16 Pro Simulator pass remains the valid keyboard/safe-area evidence, and both current-device retries remain open for environment/app follow-up.
- `CRE904X004` repeated the same current-main iPhone 17 Pro Simulator selector after a clean simulator boot at `/private/tmp/CRETXT90401-iphone-r2.xcresult`; it again failed at keyboard existence (`1 failed / 0 passed`, 91.545s), so the failure is reproducible and not a one-time boot state. The result bundle is retained and its DerivedData was removed.
- `CRE904X006` reran the Creator editor selector on current `main@00578c6` with iPhone 17 Pro Simulator `RUN0903G01` (iOS 26.5) at `/private/tmp/CRE904X006-iphone.xcresult`; it passed `1/1` in 154.986s. Actual `typeText` input, `shotguide.creator.keyboardDismiss` accessory discovery/tap, accessory dismissal, and editor safe-area width `0…402` all passed. The source fix is the tap-to-focus state synchronization in `CreatorTeleprompterOverlay`; the earlier keyboard-query failures remain retained as historical diagnosis evidence.
- `CRE904X007` reran the same current `main@00578c6` selector on iPad Pro 13-inch (M4) Simulator `DFNOUT0903` (iOS 26.5) at `/private/tmp/CRE904X007-ipad.xcresult`; it passed `1/1` in 157.969s. Actual text input, keyboard-dismiss accessory discovery/tap, dismissal, and safe-area editor width all passed. This closes the current Simulator Creator keyboard/safe-area gate; physical-device keyboard/readback remains separate.
- `IPD904X001` iPad physical UI automation was retried on current `main@34d27fc` three ways: fresh build/test (`/private/tmp/CAMUI90401.xcresult`), second fresh build/test (`/private/tmp/CAMUI90401-r2.xcresult`), and build-reuse test (`/private/tmp/CAMUI90401-r3.xcresult`). All three reached the iPad runner but failed before test body with `Timed out while enabling automation mode` (each 1 failed and 0 passed). Device was connected/unlocked with DDI and tunnel healthy before the attempts; a full device reboot at 14:07 was then requested, but the iPad stayed `unavailable` for the following 60 seconds and DDI became unavailable. No selector is counted as a pass.
- `RESCAP8271` was retried on `main@bb8e45d` with the connected iPad Pro 12.9-inch 6th generation. Capability catalog schema validation passed, but the single physical selector again failed before test body with `Timed out while enabling automation mode`; `/tmp/RESCAP904X001.xcresult` reports 1 failed and 0 passed. Device `available=true` over USB and iPhone remains unavailable; no physical runtime gate is counted as a pass.

- `SIM904X012` began the full `ShotGuideUITests` class on current `main@dcc7320` with iPad Pro 13-inch (M4) Simulator `DFNOUT0903` and was interrupted at `testModeNavigationSmoke` while the system status-alert confirmation tap remained blocked. The partial result `/private/tmp/SIM904X012-ipad.xcresult` reports `8 passed / 16 skipped / 1 canceled` out of 25 started tests; no canceled test is counted as a pass and the remaining selectors require targeted reruns.

## Device inventory

| Device | CoreDevice | UDID | Live state | Scope |
| --- | --- | --- | --- | --- |
| iPad Pro 12.9-inch 6th generation | `4CEC6BE9-E528-52A1-AB94-654A6CDA7E5E` | `00008112-000964980E45401E` | unavailable | iPad physical gates; reconnect and unlock required after reboot |
| iPhone 14 Pro | `C44AF739-127D-572D-AD83-417C7E879045` | `00008120-00092C3E14F0201E` | unavailable | iPhone physical gates; reconnect and unlock required for the remaining sensor/mode matrix |

## Verified physical gates

| ID | Gate | Evidence | Result |
| --- | --- | --- | --- |
| `UIAUD90301` | iPad mode rail/PiP/Dynamic Type UI audit | `/private/tmp/UIAUD903-final-ui.xcresult`, 4/4; screenshots `/private/tmp/UIAUD903-final-attachments` | pass for inspected UI and semantic tree; actual VoiceOver runtime/read order separate |
| `CAM91BEN01` | iPad exposed-mode traversal and graph idle recovery | historical result removed by `CLN904X001` | rerun required; prior pass summary is not current evidence |
| `DUA831CFG1` | iPad Dual Aspect source controls and shared waveform | historical result removed by `CLN904X001` | rerun required; independent output save matrix remains separate |
| `BTNFIX8311` | iPad ordinary photo shutter and Photos original | `/private/tmp/IPADBTNFIX8311-photo-r1.xcresult`, 1/1 | pass |
| `BTNFIX8311` | iPad ordinary video shutter and MOV/audio/PTS | `/private/tmp/IPADBTNFIX8311-video-r1.xcresult`, 1/1 | pass |
| `GRDMX8311` | iPad overlay shape edit/delete/style/save | historical result removed by `CLN904X001` | rerun required; prior pass summary was for the exercised flow |
| `GRDPH8311` | iPad overlay photo fixture/drawing/save/remove/relaunch | historical result removed by `CLN904X001` | rerun required; Photos picker source remains separate |
| `CAMERR9041` | iPad MultiCam photo policy and background recovery | historical results removed by `CLN904X001` | rerun required |
| `TFREL90301` | build 62 iPad install and launch | `devicectl device info apps` readback `1.0.0 (62)`, launch PID `12963` | pass for install/launch only |
| `CAM28IP4K2` | iPad rear format capability probe | historical result and attachments removed by `CLN904X001` | rerun required; prior summary reported standalone rear 4K60 available and rear MultiCam 4K60 unavailable |
| `MODEUP8271` / `MOD29EDGE1` | iPad mode rail drag from left/capture/right and coordinate fallback | `/private/tmp/IPAD904-next-gates.xcresult`, 2/2 | pass on iPad; iPhone mode matrix remains separate |
| `RESCAP8271` / `DEVCAP8271` / `SENMEM8271` | iPad resource, device capability, sensor bootstrap | historical result and attachments removed by `CLN904X001` | rerun required; cross-device and long-run gates remain separate |
| `PWRPREV829` | iPad idle photo preview thermal baseline | `/private/tmp/IPAD904-next-gates.xcresult`, 1/1; 30-second idle snapshot | baseline pass; integrated duration/thermal governor remains separate |
| `LSTSCR8291` | Simulator video format picker scroll and last-option selection | `/private/tmp/LST904X007-video-format-scroll.xcresult`, 1/1; screenshots exported to `/private/tmp/LST904X007-attachments.eHmkmV` | simulator pass: after swipe, `2160 × 3840 · 9:16` row/checkmark and post-selection value readback; physical iPad last-item touch/readback remains open |

## Open gates

| ID | Gate | Current evidence | Required next evidence |
| --- | --- | --- | --- |
| `IPH904XCT2` | iPhone UI/touch/sensor/save XCTest | `/tmp/MRG904-iphone-r2.xcresult`; the three-selector retry failed before body with `LocalAuthentication`/AutoUnlock timeout (1 failed, 0 passed). Follow-up `/private/tmp/IPH904XCT3-photo.xcresult` and `/private/tmp/IPH904XCT4-video.xcresult` each passed `1/1` on iPhone 14 Pro, including photo Photos-original/dataBytes and video MOV/audio/PTS readback. `IPH904XCT5` was interrupted in preflight while the iPhone was locked; `/private/tmp/IPH904XCT5-sensor-ui.xcresult` has no test-body evidence | Unlock iPhone, then rerun sensor/whole-mode/LUT/orientation matrix and longer aging evidence |
| `CAMUI90301` | iPhone LUT, orientation, mode rail and shutter interaction | iPhone automation timeout; no body result | iPhone physical screenshots, touch, orientation and no-overlap readback |
| `CAM91BEN01` | iPhone all-mode, AF, lens, quality, thermal/aging | earlier selected tests pass, full current matrix and long soak incomplete | iPhone current build sensor/AF/FOV, saved raster, writer, thermal and duration evidence |
| `MIC29ALL03` | three microphone widget independent touch transforms | source/package tests pass; no physical gesture readback | iPad/iPhone long-press, drag, pinch, rotation and bounds evidence |
| `MCOPT82901` | `HW only` and `SW + HW` selection and Metal path | source/package/UI build evidence only | device menu selection, applied mode, preview surface, pressure/thermal/memory readback |
| `ICL903FIX1` / `ICLOUDLOG1` | iCloud Drive log file and sync completion | exporter tests and entitlement pass; actual container file readback absent | device button touch, `ShotGuide/ShotGuideLogs` file existence, ubiquitous state, completion/error events |
| `IPD904X001` / `RESCAP8271` | iPad physical UI/accessibility/photo and capability smoke retry | `/private/tmp/IPAD904X007-ui.xcresult` and `/tmp/RESCAP904X001.xcresult`; both runner initializations failed before test body with automation-mode timeout | recover iPad XCTest automation mode, then rerun UI/accessibility/touch/sensor/capability selectors |
| `TFREL90301` | build 62 `ShotGuide Internal` group and tester readback | ASC build `VALID`; REST GET `200`, association POST `204`, group list `56` with build 62, beta-testers list `1` | ASC UI tester screen readback remains separate |
| `UIAUD90301` | physical VoiceOver runtime/read order | semantic accessibility tree only | VoiceOver enabled runtime focus/order capture |
| `MUL831ORI1` | iPad MultiPhoto four-orientation preview/focus/save matrix | Current-main signed iPad `build-for-testing` succeeded at `MUL904X005`; `/private/tmp/MUL904X005-multi-orientation.xcresult` and the post-cleanup retry `/private/tmp/MUL904X006-multi-orientation.xcresult` both reached the iPad runner but failed before test body with `Timed out while enabling automation mode` (each 1 failed, 0 passed). After the retry, iPad lockState was `passcodeRequired=false`, `unlockedSinceBoot=true`; DDI `isUsable=true`; no test-body evidence | iPad XCTest body with all four orientations, sensor preview, focus, and save readback after device automation mode recovery |
| `MPREAR8291` | iPhone rear-three MultiPhoto orientation, capture and save | iPhone body unavailable | iPhone rear-three sensor frames, orientation, Photos assets and manifest |
| `DUA831CFG1` | independent front/rear and rear/rear output save matrix | source-control touch pass only | per-pane MOV/Photos orientation, mirror, PTS and unsupported-combination readback |
| `STAB3X8281` / `THRPRV8291` | long recording and preview-only thermal/power | no current duration/thermal measurement | device duration, pressure, thermal, memory, battery and recovery evidence |
| `MODROT8311` / `CAM8290D01` / `TLCAL82801` | current orientation logs, cinematic depth/lens and calibration | current source tests pass; physical source payload unavailable | iPhone live logs, x1/x2 lens/depth/calibration payload, photo/video result and fallback reason |

## Release status

- Build 62 archive/export/upload and ASC processing are complete: Delivery UUID `c67eec82-3fda-4290-b69d-7e140d483722`, `VALID`, `APP_STORE_ELIGIBLE`.
- `ShotGuide Internal` association, group build list, and beta-tester API readback are complete for build 62; ASC UI tester screen readback remains separate.
- `test.md` is the physical validation ledger; implementation/design queue remains in `temp.md`.
