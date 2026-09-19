# ShotGuide development validation

## ACTCAM919A — action-cam stabilization redesign + top-bar UI (2026-09-19)

Branch `feat/horizon-lock-actioncam`, commit `3bfe492` (PR #1). Physical device
validation deferred (device was unavailable this session); build verified with
`xcodebuild ... -destination generic/platform=iOS` → BUILD SUCCEEDED.

### Shake stabilization redesigned as accelerometer translation EIS
- Root cause of "no effect": the stabilizer integrated the gyroscope
  `rotationRate` (an angular signal), which cannot cancel the up/down/left/right
  translational bounce of walking. Replaced with a `userAcceleration`-based
  translation EIS in `HorizonLockStabilizer` (`ShotGuide/HorizonLock.swift`):
  accel (G→m/s²) → integrate to velocity → high-pass (keep only the ~1–2 Hz
  walking-shake band, drop DC/drift and sustained translation) → integrate to a
  shake displacement with a leak (`displacementLeakTau = 0.6 s`) that bounds
  double-integration drift and re-centres between shakes → shift the frame in
  the OPPOSITE screen direction, damped into the crop margin.
- `HorizonLockMotionSample` now carries `userAcceleration`; captured from
  `CMDeviceMotion.userAcceleration` in the motion callback.
- Drift-safety: the raw velocity integrators (`velX/velY`) also get a slow leak
  (8× the displacement tau) so they cannot grow without bound over a long
  session — far slower than the high-pass, so it does not eat the shake band.

### Rotation lock (roll) and shake stabilization stay independent
- `horizonPipelineEnabled = horizonLockMode.isEnabled || shakeStabilizationEnabled`;
  the frame processor carries independent `rollEnabled` / `translationEnabled`
  flags (roll-only, shake-only, both, or neither).
- Crop sourcing reworked: roll supplies its own crop via its lock mode; shake
  supplies its own crop via `shakeCropScale`. When only shake is on the mode is
  `.off` (no roll crop) and the shake crop is the only one; when both are on the
  larger crop wins (composed once in `HorizonLockFrameProcessor`). Previously
  shake-only borrowed lock360's wide 30° margin regardless of strength.

### Shake strength: 3 levels with crop + colour
- New `ShakeStabilizationStrength` enum (off / low 5% / medium 10% / high 15%),
  each mapping to a crop scale `1/(1-f)`. The top-bar button cycles
  Off → 5% → 10% → 15% → Off and colours the icon white/green/yellow/red.
- `shakeStabilizationEnabled` retained as a compatibility accessor over the enum
  so existing call sites (pipeline gate, capture service) are unchanged.

### Top-bar UI reconfiguration (`ShotGuide/CameraControlsView.swift`)
- Unified icon order across ALL modes: every icon always renders in the same
  position; icons not applicable to the current mode are disabled and dimmed
  (opacity 0.3) instead of hidden, so the layout never shifts between modes.
- Removed the fixed-width capsule (`.frame(width: mode == .video ? 168 : 136)`)
  that clipped the trailing settings gear in video mode (which made the settings
  menu appear unreachable/empty); the capsule is now content-sized.
- Resolution/format readout moved out of the crowded capsule to the leading
  status group (left of the Dynamic Island).
- System status bar (the clock left of the Dynamic Island) hidden app-wide via
  `.statusBarHidden(true)` / `.persistentSystemOverlays(.hidden)` in
  `ShotGuide/ShotGuideApp.swift`.

### Deferred / not yet done
- Physical-device validation of the new translation EIS (walking test), and
  tuning of the device→screen axis mapping sign and `displacementGain` (6.0)
  from on-device `stab_offset` logs.
- Shake stabilization for photo-family modes (photo/portrait/pano/multiPhoto),
  and the creator-mode top-menu consolidation (both discussed, not implemented).

Updated: 2026-09-19 KST

## ALLRUN0908 — integrated implementation, physical gates pending (2026-09-08)

- Current main preserves the existing 90705 development changes. No temporary branch/worktree or TestFlight upload is part of this run.
- Same-sensor portrait/landscape source is automatic by physical orientation; source and output raster are frozen at recording start. During recording, upright content must fit the fixed raster with black bars as needed. Preview framing is preserved.
- Re-entry restores the saved unified layout/engine; shared-input cost negotiation must retain hardware limits and reduce FPS before resolution.
- Edge/zebra overlay uses the real single-camera viewport and the same residual rotation/mirroring as LUT preview; old orientation epochs are discarded.
- Automatic Video format menus use exact frame-rate ranges across eligible sensors; automatic capture falls back to a physical sensor only when it supports the exact requested resolution/FPS. Current iPhone 14 Pro 4K60 source readback passes.
- MultiCam concurrent frames before the writer-ready epoch are discarded, matching the audio cutoff. Failed recording staging is preserved. Foreground same-source dual outputs remain required under thermal pressure; background source journaling remains available.
- Denoise output reuses the writer pixel-buffer pool and reports render/audio/mux durations. Encoder/reader terminal failures exit the backpressure wait; no effect, tolerance, or arbitrary timeout change.
- Final model/processing result: 213 total, 211 passed, zero failed, two physical-only skips. All ten targeted UI cases have passing latest results (ui-r1 9/10; ui-r2 3/3 after fixing HUD visibility for both unified engines).
- Device 4K60 file and five-run timing/readback pass. The 600-second run was interrupted by another foreground app after 54 seconds and remains incomplete. Physical re-entry after the final thermal correction, rotation/color/ProRAW/GPS and iPad gates remain in temp.md; exact counts and evidence are in test.md.

- Source `b7d88ea` was pushed, signed as development 1.0.0 (90801), installed and read back on iPhone 14 Pro. Normal launch and MultiPhoto graph readiness were observed; uninterrupted device validation remains pending. Final delivery evidence is recorded in test.md.


Updated: 2026-09-07 KST
Requests: `ALLRUN9072`, `CAMSHIP971`, `SENMENU971`, `SENUPR0971`, `VIEWMAX971`, `COLMATCH71`, `UIENGL0971`, `REL907TF02`, `REL907TF01`, `DUSET90501`, `XCURE90501`

## ALLRUN9072 integration — 2026-09-07

- One visible **Multi Camera** mode preserves the legacy dual capture / dual aspect engines and settings. Layout selects PiP, Speaker, Equal Split, Portrait on Top or Landscape on Top; requests during transitions are deferred atomically. Creator retains its existing engine.
- Logical panes store independent physical sensor IDs and output rotation. Duplicate IDs share one hardware input. Format negotiation prefers resolution, then FPS; manual valid output settings survive restoration. Shared aspect inputs account for both crop capacities, and derivatives apply each output's requested FPS without exceeding the source.
- LUT preview uses the existing Metal/Core Image path over hardware inputs even when HW only is selected. Critical resource pressure reports a paused LUT preview. Native orientation and explicit output rotation are distinct; PiP geometry follows output aspect rather than an old freely stretched rectangle.
- Sensor menu popovers open toward available screen space and remain above the HUD map. Creator preserves its UITextView identity across editing layouts so keyboard focus survives. Bottom control bounds stay inside the safe area.
- Queued audio drains after capture acceptance stops; the 0.35 second audio tolerance is unchanged and no silence is injected. Recorder output dimensions/downscale and independent transforms are covered with real AVAssetWriter fixtures. MultiPhoto tap focus waits for long-press failure.
- Model/processing XCTest: `models-r8.xcresult`, 206 executed / 206 passed / 0 failed / 0 skipped, xcodebuild exit 0. All 16 targeted UI regressions have passing latest observations across ui-r3/r4/r5; final rerun 3/3 passed, exit 0. No physical capture, thermal, long-recording or TestFlight-client installation claim is made here. Full counts are recorded below.
- Evidence directory: `build/validation/ALLRUN9072/`. Failed attempts, xcresults, logs and archives are retained. Physical gates: all sensors/orientations/LUT parity/focus/crop, maximum simultaneous formats, ProRAW DNG/review, five comparable performance runs, 600 second audio/sync/Photos, Creator and iPad `DUSET90501` / `XCURE90501`.

## Previous release snapshot — REL907TF02

- Release source `main@5f79a4b6d234e2a09d0619b7c0719f8d2b53aa47` contains the integrated per-preview sensor controls and was pushed to `origin/main` before archiving.
- Fresh release-candidate Simulator regressions passed with xcodebuild exit 0: `models-r1.xcresult` executed 8 tests with 8 passed, 0 failed and 0 skipped; `ui-r1.xcresult` executed 12 tests with 12 passed, 0 failed and 0 skipped.
- The Release archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-07/ShotGuide-build90702-REL907TF02.xcarchive` reads back `ShotGuide 1.0.0 (90702)` and passed `codesign --verify --deep --strict`. Xcode export/upload succeeded. MapLibre/OpenCV dSYM upload warnings remain non-blocking for this processed build.
- ASC build `c1260dbf-54fc-4f37-b5ad-21813b6f23d9` reached `VALID`; association with `ShotGuide Internal` returned HTTP 204. API readback shows 72 group builds and one tester.
- ASC browser readback shows build 90702 as `제출 준비 완료` in the iOS build list and `1.0.0 (90702)` as `테스트 중` in the Internal group build tab. The tester page shows one tester, while that tester's installed client remains `1.0.0 (90701)` on iPhone 14 Pro; 90702 TestFlight-client installation, launch, touch and physical sensor/save validation are not claimed.

## Current integration snapshot — REL907TF01

- The only extra local branch, `codex/91`, is an ancestor of `main`; it has no unmerged commit. All three Luna parallel-chat results are present in the shared main worktree.
- Per-sensor Resolution, video-only FPS, and Auto/0/90/180/270 Rotation menus now sit at the bottom-right of each actual preview. The common duplicate controls were removed, and photo/video output connections use the same selected sensor rotation as preview.
- Preview panes maximize the selected output aspect without extra crop. MultiPhoto preserves role-aware sensor exchange, focus and selected format. Preview/output color-space handling and recording interruption recovery use the saved-output path as the contract.
- `models-r4.xcresult`: 141 passed, 0 failed, 0 skipped, exit 0. `ui-r7.xcresult`: 9 passed, 0 failed, 0 skipped, exit 0.
- iPhone XCTest `iphone-r1.xcresult` stopped at device preflight because the iPhone 14 Pro was locked: 0 passed, 1 runner failure, 0 skipped, test body 0, exit 73. This does not establish physical orientation, color, focus, 600-second recording, or TestFlight-client installation.
- Release source `main@a927ecf94c871030f9c344d132b172d797eb0d9f` produced `ShotGuide 1.0.0 (90701)` at `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-07/ShotGuide-build90701-REL907TF01.xcarchive`. Archive and deep strict code signing passed; Xcode reported upload and export success. MapLibre/OpenCV dSYM upload warnings remain non-blocking for this processed build.
- ASC build `b2dc5d80-291e-4d1c-9cd0-b6e232af426b` is `VALID`. `ShotGuide Internal` association returned 204; API and browser readback show 71 group builds, build 90701 in testing, and one tester installed on 90701.
- The iPhone 14 Pro TestFlight client installed `ShotGuide 1.0.0 (90701)` and launched PID 3880 to the Photos access screen. Privacy access was not granted automatically. The separate physical XCTest retry failed before all test bodies because ScreenSharingKit could not approve UI-test authentication: 0 passed, 1 runner failure, 0 skipped, exit 65.

## Canonical handoff snapshot — HAND905A01

- The repository was a single clean `main` worktree at `0e2543a5e7286f400bc2ecf6c1e87434800b24fd`, matching `origin/main`, before this documentation update. A new chat must live-read both SHAs because this document cannot contain its own final commit SHA.
- The release source is `main@7369932d448debec7a3099505041546b72f26d36`; the consolidated implementation commit beneath it is `a16aa07`.
- Current release artifact: `ShotGuide 1.0.0 (72)`, archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-05/ShotGuide-build72-TFREL90514.xcarchive`. Archive and deep strict code-sign verification passed; Xcode upload/export completed.
- ASC build/delivery ID `a939050d-6a0b-4768-838c-271d0df8539c` read back `VALID`, `APP_STORE_ELIGIBLE`, and `READY_FOR_BETA_TESTING`.
- `ShotGuide Internal` association returned `204`; API and ASC browser readback showed build 72 `테스트 중` among `66` builds and one internal tester in state `INSTALLED`. The tester screen showed build 70 installed, so build 72 TestFlight-client installation, launch, touch, and rendering are not claimed.
- The active implementation queue contains only `DUSET90501` and `XCURE90501`. Their current causes, fixes, and acceptance criteria live in [`temp.md`](../temp.md); detailed retained evidence and all broader open gates live in [`test.md`](../test.md).
- Source/build, upload/processing, Internal group API, ASC browser UI, developer install, TestFlight-client install, launch, XCTest, sensor/save, and touch/render are separate verdicts.
- The canonical continuation procedure is [`NEXT_CHAT_PROMPT.md`](../NEXT_CHAT_PROMPT.md). Historical evidence below remains useful, but this snapshot and live readback supersede older “current” labels.

## Current release evidence

- Source was validated from `main`; the final pushed SHA must always be read back with `git rev-parse HEAD` and compared with `origin/main`.
- `SIM904X012` full iPad Simulator UI-class run on `main@dcc7320` was interrupted at `testModeNavigationSmoke` during the system status-alert confirmation tap; partial `/private/tmp/SIM904X012-ipad.xcresult` recorded `8 passed / 16 skipped / 1 canceled` of 25 started tests. This is partial evidence only; the canceled selector and tests after it remain open.
- `MIC904X014` current-main iPad Simulator rerun `/private/tmp/MIC904X014-r8-ipad.xcresult` passed `1/1` in 36.135s. Route-specific front/back/unused waveform containers remained present immediately after cinematic tap and through the 2-second transition, and the retained screenshots show all three cards with cinematic mode selected. The production fix also forces Simulator camera-demo mode changes through cold demo startup and preserves active video presentation during stale empty callbacks; physical slow-motion flicker validation remains open.
- `SIM904X016` iPad Simulator UI smoke batch records 13 individual passes before an intentional interruption during result finalization; `/private/tmp/SIM904X017-ipad.xcresult` then passed the canceled video-format picker `1/1`, and `/private/tmp/SIM904X018-ipad.xcresult` passed the two selectors not reached by the batch `2/2`. All 16 selected selectors therefore passed individually on iPad Simulator `DFNOUT0903`; the interrupted batch itself remains partial evidence and physical-device gates are unchanged.
- `SIM904X020` passed the iPad Simulator overlay-photo editor selector `1/1`, including half-opacity fixture, drawing, preview/relaunch persistence, per-slot removal, and cancel readback. `SIM904X021` passed the photo mode-picker geometry/swipe selector `1/1`. The `SIM904X019` retry of resource/mode-navigation/mode-drag/photo-picker was interrupted during repeated mode-drag launch waits before a valid result bundle was produced; no pass is claimed for that retry.
- `DALUT90401` iPad Simulator app build succeeded and the shared LUT renderer unit selector passed `1/1` in `/private/tmp/DALUT90401-unit.xcresult`. The dedicated Dual Aspect UI probe reached the LUT picker but the Simulator did not publish the requested `dualAspect` graph and remained on photo fallback, so `/private/tmp/DALUT90401-ui.xcresult` is retained as an environment limitation and no live color/pane pass is claimed. Physical LUT preview and saved-output readback remain separate.
- `SENMAX9041` on `main@4eeaf6713c9be77095d752f6b2286d95028e33be` connects `DualSensorVideoNegotiator` to `MultiCamCaptureService`: front/back sensor capabilities are negotiated independently, the preferred format IDs and frame durations are applied per input, and the existing hardware/system cost fallback scan remains available. The iPad Simulator app build succeeded; `DualCameraEngineTests` passed `20/20`, and `CameraFeatureModelsTests` passed `113/113` in `/private/tmp/SENMAX90401-tests-r2.xcresult`. Physical active-format, encoded output, writer PTS/bitrate, cost, thermal, and Photos gates remain open.
- `SIMUI90425` ran nine remaining iPad Simulator UI selectors on `DFNOUT0903` from `main@4eeaf67` and passed `9/9` in `/private/tmp/SIMUI90425-r2-ipad.xcresult`: launch surface, ride HUD, fullscreen bottom controls, video audio-setting omission, Advanced Analysis labels, Creator keyboard/safe-area editor, compact Dual Capture labels, and both vertical audio-meter checks. These are Simulator-only results; physical touch, VoiceOver runtime, sensor, recording, Photos, thermal, and TestFlight gates remain separate.
- `SIMUI90426` ran the complete default `ShotGuideUITests` plan on iPad Simulator `DFNOUT0903` from `main@4eeaf67`: `59` tests executed, `38` skipped by physical-device/explicit-plan gates, and `0` failures in `/private/tmp/SIMUI90425-full-ipad.xcresult`. All Simulator-eligible selectors passed; physical touch, VoiceOver runtime, sensor, recording, Photos, thermal, and soak gates remain separate.
- `PIPAUD9041` on iPad Simulator `DFNOUT0903` passed the circular PiP normalization and safe-bound selectors `2/2` in `/private/tmp/PIPAUD9041-ipad.xcresult`. Circular `pipRect` is now persisted square, and pan/pinch/focus recognition excludes the circular mask exterior; common crop-transform/compositor/export and physical black-pixel/touch/save evidence remain open.
- `RESCHK9041` first reran the pre-memory `CameraFeatureModelsTests` plan on booted iPad Pro 13-inch (M4) Simulator `RUN0903G02`: `114/114` passed with `0` failures in `/private/tmp/RESCHK9041-ipad.xcresult`. The post-change full plan then passed `116/116` in `/private/tmp/RESMEM9041-full-ipad.xcresult`; physical active-format, first-frame, encoded raster/FPS, and thermal recovery readback remain separate.
- `RESCHK9041` then ran the current iPad Simulator UI selectors for launch, mode navigation, last video-format selection, and compact dual-format summary: `3/3` passed with `0` failures in `/private/tmp/RESCHK9041-ui-ipad.xcresult`. An initial selector-plan invocation produced no test-body evidence and its exact DerivedData was removed; it is not counted.
- `GRDCHK9041` reran the current iPad Simulator overlay shape/grid and overlay-photo fixture selectors: `2/2` passed with `0` failures in `/tmp/GRDCHK9041-overlay-ipad.xcresult`. This restores Simulator evidence after cleanup; physical Photos picker input, orientation bounds, burn-in exclusion, and iPhone matrix remain separate.
- `ALBCHK9041` reran the current iPad Simulator photo-library paging model selectors `2/2` in `/tmp/ALBCHK9041-model-ipad.xcresult` and the album open/close UI smoke `1/1` in `/tmp/ALBCHK9041-ui-ipad.xcresult`; physical asset-volume, iCloud, latency, memory, PhotosPicker, and camera-resume gates remain separate.
- `ICLCHK9041` reran the iPad Simulator iCloud exporter status-classification and public Documents/collision-avoidance selectors `2/2` in `/tmp/ICLCHK9041-ipad.xcresult`; the actual iCloud Drive file/ubiquity/sync readback remains a physical-device gate.
- `ALLCHK9041` ran the complete `ShotGuideTests` app target on iPad Simulator `RUN0903G02`: `156/156` passed with `0` failures in `/tmp/ALLCHK9041-app-ipad.xcresult`, covering the current model and processing regression set.
- `PKG904X001` ran all seven local Swift packages from source `main@5d8310a`: CameraContracts `31/31`, CameraEngineKit `19/19`, CameraLUTKit `10/10`, CameraOverlayKit `5/5`, CameraPreviewKit `2/2`, CameraQualityKit `12/12`, and ShotGuideCameraKit `120/120`; total `199/199` passed at 20:51 KST. Only the existing Core Image kernel deprecation warnings were emitted.
- `FIN9041R21` on current pushed `main@8fcfc77` passed the focused `CameraInteractionKitTests` `9/9`. The iPad Simulator mode-rail and Ride dashboard selectors passed `2/2` with `0` failures in `/private/tmp/FIN9041-ui-ipad-r2.xcresult`; the earlier one-failure overshoot run is retained at `/tmp/FIN9041-ui-ipad.xcresult` as diagnostic evidence. The mode resolver now preserves adjacent-mode behavior for substantial short drags while honoring predicted endpoints for shorter fling input, and Ride speedometer accuracy is sourced from the location snapshot.
- `CAMUI9042` ran the complete default `ShotGuideUITests` plan on iPad Simulator `RUN0903G02` from `main@eee8415`: `59` executed, `38` capability/device-gated skips, and `0` failures in `/private/tmp/CAMUI9042-all-ipad.xcresult`. The full run predates the two small `FIN9041R21` source changes; their affected selectors were rerun afterward above.
- `ALB827A002` on current pushed `main@35ca107` ran the complete `ShotGuideTests` app target on iPad Simulator `RUN0903G02`: `156/156` passed in `/private/tmp/ALB827A002-tests.xcresult`; the album open/close UI smoke passed `1/1` in `/private/tmp/ALB827A002-ui.xcresult`. `PhotoLibraryMediaStore` now holds `PHFetchResult` and count, resolving only requested page indices instead of materializing every `PHAsset`. Physical large-library, iCloud/PhotosPicker, poster, and RAM gates remain open.
- `ALB9041A14` on `main@2801a60` replaced PhotosPicker raw `Data` loading with `FileRepresentation` temporary-file transfer and added a fast PhotoKit video poster while AVAsset loading is bounded. Current iPad Simulator `ShotGuideTests` passed `156/156` in `/private/tmp/ALBSPN90414-tests.xcresult`; generic Debug and Release builds passed in task-owned DerivedData, with only existing deprecation warnings. Physical large-library, iCloud/PhotosPicker cancellation, poster latency, touch, and save gates remain open.
- `CAMRV90402` on current pushed `main@7e45ae7` completes the photo capture continuation exactly once on graph reset, task cancellation, or a 30-second timeout, with late delegate callbacks ignored. The iPad Pro 13-inch (M4) Simulator `DFNOUT0903` app test plan passed `156/156` in `/private/tmp/CAMRV90402-tests.xcresult`; physical interruption, save, and camera-session recovery remain open.
- `CAMRV90403` on current pushed `main@9d51c15` sends current-session recording interruptions and runtime errors through durable-priority finalization, and cancels a pending recording start before graph recovery. The iPad Pro 13-inch (M4) Simulator `DFNOUT0903` app test plan passed `156/156` in `/private/tmp/CAMRV90403-tests.xcresult`; physical interruption, runtime-error, MOV save, and recovery readback remain open.
- `CAMRV90404` on current pushed `main@13cc675` gates single-camera recording state on `didStartRecording`, adds a 10-second start timeout and cancellation path, and removes early-finish staging before the controller marks recording active. The iPad Pro 13-inch (M4) Simulator `DFNOUT0903` app test plan passed `156/156` in `/private/tmp/CAMRV90404-tests.xcresult`; physical failed-start, interruption, MOV save, and recovery readback remain open.
- `CAMRV90405` on current pushed `main@0254455` bounds custom focus-lock completion with a one-shot callback, cancellation, graph-reset cleanup, and a 3-second timeout; late callbacks are ignored. The iPad Pro 13-inch (M4) Simulator `DFNOUT0903` app test plan passed `156/156` in `/private/tmp/CAMRV90405-r3.xcresult`; physical focus response, photo save, and camera recovery readback remain open.
- `CAMRV90406` on current pushed `main@5fcb065` restores the single-camera service lifecycle to `ready` after ordinary burst cancellation or delegate failure while preserving graph-reset `idle` state and completed partial saves. The iPad Pro 13-inch (M4) Simulator `DFNOUT0903` app test plan passed `156/156` in `/private/tmp/CAMRV90406-tests.xcresult`; physical burst capture/save and recovery readback remain open.
- `CAMUI90407` current-main iPad Simulator full `ShotGuideUITests` invocation was interrupted after `457.689s` during runner launch because Xcode repeatedly reported `IDELaunchParametersSnapshot ... no debugger version`; no test-body selector pass is claimed. The incomplete diagnostic bundle is `/private/tmp/CAMUI9047-full-ipad.xcresult`; task-owned DerivedData was removed.
- `CAMBLD9048` current `main@3bc4c8e` generic iOS `ShotGuide` app build passed with code signing disabled; only existing deprecation warnings were emitted. Its task-owned DerivedData was removed after readback.
- `TFREL90410` archived and uploaded `ShotGuide 1.0.0 (63)` from current `main@4676c82`; archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build63-RESCHK9041.xcarchive` is codesign-valid, and the export log reports `** EXPORT SUCCEEDED **` / upload succeeded. ASC build `c62e7acb-4884-4d7e-8631-4ae539163555` is `VALID` and `APP_STORE_ELIGIBLE`; MapLibre/OpenCV dSYM upload warnings remain non-blocking.
- `TFREL90410` `ShotGuide Internal` group readback includes build 63 (`57` group builds) and beta-tester readback returns `1` tester with state `INSTALLED`; ASC UI tester-screen readback remains a separate visual gate.
- `TFREL90411` archived/exported/uploaded `ShotGuide 1.0.0 (64)` from source `main@5fcb065`; archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build64-CAMRV90406.xcarchive` passed strict code-sign verification, IPA SHA-256 is `1e7c2449657e44bb6367a3f2e089a2b18ba8249951e92fab5f8a2f00015a3f35`, and delivery `4f348e3c-39bc-4f54-84d9-173ae6f4a8ec` is `VALID`/`APP_STORE_ELIGIBLE` with `PROCESSINGSTATE=VALID`.
- `TFREL90411` live ASC REST readback (`GET 200`) shows `ShotGuide Internal` with `58` group builds including build 64; the related beta-tester endpoint returns `1` tester in state `INSTALLED`. ASC UI tester-screen readback and physical install/touch remain separate.
- `TFREL90412` archived/exported/uploaded `ShotGuide 1.0.0 (65)` from source `main@2801a60`; archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build65-ALB9041A14.xcarchive` passed strict code-sign verification, IPA SHA-256 is `93a49788cc03e4afb16ed580a02b594ba3f32958ad18eddeaa931253475bcad4`, and delivery `56e1ad25-3263-4850-8892-858385711009` is `VALID`/`APP_STORE_ELIGIBLE` with `PROCESSINGSTATE=VALID`.
- `TFREL90412` live ASC REST readback (`GET 200`) shows `ShotGuide Internal` with `59` group builds including build 65; the related beta-tester endpoint returns `1` tester in state `INSTALLED`. ASC UI tester-screen readback and physical install/touch remain separate.
- `TFREL90514` archived/exported/uploaded `ShotGuide 1.0.0 (72)` from source `main@7369932`; archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-05/ShotGuide-build72-TFREL90514.xcarchive` passed deep strict code-sign verification, and delivery `a939050d-6a0b-4768-838c-271d0df8539c` is `VALID`/`APP_STORE_ELIGIBLE` with internal state `READY_FOR_BETA_TESTING`.
- `TFREL90514` associated build 72 with `ShotGuide Internal` by POST `204`; API and ASC browser readback showed `66` group builds including build 72 `테스트 중` and one tester `INSTALLED`. The tester's installed client remained build 70, so build 72 client install/touch remains separate.
- `SIM904X023` passed `testModeNavigationSmoke` `1/1` on `DFNOUT0903` in `/private/tmp/SIM904X023-ipad.xcresult`; `SIM904X024` passed `testResourceStatusPanelShowsCurrentStateAndTrend` `1/1` in `/private/tmp/SIM904X024-ipad.xcresult`. These are Simulator-only UI results and do not close physical sensor, VoiceOver, thermal, or deployment gates.
- Current canonical main before this documentation commit: `main@0e2543a`; the next chat must live-read `HEAD` and `origin/main`. Release source `main@7369932` includes the consolidated implementation at `a16aa07`; exact implementation and physical-device evidence is maintained in `test.md` rather than duplicated here.
- Current release: `ShotGuide 1.0.0 (72)`; archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-05/ShotGuide-build72-TFREL90514.xcarchive`; export/upload, ASC processing, `ShotGuide Internal` API linkage, and browser build/tester readback completed.
- Build 62 IPA readback: arm64, Apple Distribution, `get-task-allow=false`, Production iCloud container `iCloud.com.taption.shotguide`, and `codesign --verify --deep --strict` passed.
- Build 62 ASC readback: Delivery UUID `c67eec82-3fda-4290-b69d-7e140d483722`, build `62`, `VALID`, `APP_STORE_ELIGIBLE`, and `is-on-app-store-connect=true`.
- Build 61 remains archived at `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build61-CAMUI90301.xcarchive`; its ASC delivery UUID was `d97fdfcd-b1b7-4e45-99e1-1054174c1eeb`.
- Build 63 `ShotGuide Internal` association was already present on the follow-up group readback; the `200` response shows build 63 in the group list (`57` builds total) and one beta tester in state `INSTALLED`. The ASC UI tester screen was not available for this command-line run and remains a separate visual gate.
- iPad Pro 12.9-inch 6th generation received the archived build 62 app and `device info apps` read back `com.taption.shotguide 1.0.0 (62)`; launch PID `12963` was observed and then terminated. This is install/launch evidence only, not a new sensor or touch result.
- iPad physical XCTest: ordinary photo and video shutter selectors each passed `1/1` with Photos/MOV readback in the retained bundles recorded by `test.md`; the latest iPad UI/capability automation retries stopped before the test body with `Timed out while enabling automation mode`, so no current iPad LUT/orientation/accessibility pass is claimed from those retries. iPhone follow-up `IPH904XCT3` photo and `IPH904XCT4` video each passed `1/1`; `IPH904XCT5` sensor/mode/LUT retry stopped before the test body because the iPhone was locked (`Unlock ... iPhone to Continue`), so no sensor/mode/LUT pass is claimed from it.
- `CRETXT8271` current-main iPad Simulator retry `/tmp/CRETXT90401-r1.xcresult` reached the test body but failed when the software keyboard did not appear after tapping the native editor (`1 failed / 0 passed`); the retained iPhone Simulator run remains the valid safe-area and keyboard-dismiss evidence, and the iPad result is not counted as a pass.
- `CRE904X003` current-main iPhone 17 Pro Simulator retry `/private/tmp/CRETXT90401-iphone.xcresult` also reached the test body but failed when the software keyboard did not appear after tapping the native editor (`1 failed / 0 passed`, 95.519s); no safe-area or keyboard-dismiss pass is claimed from this retry. The historical iPhone 16 Pro Simulator result remains valid evidence, while current iPhone/iPad retries remain open for environment/app follow-up.
- `CRE904X004` repeated the same current-main iPhone 17 Pro Simulator selector after a clean simulator boot at `/private/tmp/CRETXT90401-iphone-r2.xcresult`; it again failed at keyboard existence (`1 failed / 0 passed`, 91.545s). The reproducible failure is retained as follow-up evidence, not a pass.
- `CRE904X006` current-main iPhone 17 Pro Simulator Creator rerun `/private/tmp/CRE904X006-iphone.xcresult` passed `1/1` in 154.986s after the tap-to-focus synchronization fix. It verified actual text input, `shotguide.creator.keyboardDismiss` discovery/tap/dismissal, and safe-area editor width `0…402`.
- `CRE904X007` current-main iPad Pro 13-inch (M4) Simulator Creator rerun `/private/tmp/CRE904X007-ipad.xcresult` passed `1/1` in 157.969s with the same input, keyboard-dismiss, and safe-area checks. Current Simulator Creator keyboard/safe-area validation is closed; physical-device validation remains separate.
- Historical iPad capability/UI XCTest summary: capability/resource/sensor and available-mode/source-control/shutter-label checks were previously reported as `3/3` on `main@c3fea40`; their raw result bundles were removed by cleanup `CLN904X001`, so the summary is not current evidence and must be rerun. The recorded readback was iPad `state=ready`, physical 4/virtual 2, MultiCam set 7, single rear 4K60, rear MultiCam 4K60 unavailable, tier maximum, buffer 8, encoder 2.
- `GRDMX8311` and `GRDPH8311` current iPad Simulator overlay selectors passed `2/2` in `/tmp/GRDCHK9041-overlay-ipad.xcresult`; the prior native Menu row hit-test clipping remains an OS accessibility observation, while physical Photos picker input, orientation bounds, burn-in exclusion, and iPhone matrix remain open.
- iPad shutter XCTest: photo `1/1` (`/private/tmp/IPADBTNFIX8311-photo-r1.xcresult`) verified a real center tap, `state=completed;kind=photo`, Photos original save, preview return, and `errorCount=0`; video `1/1` (`/private/tmp/IPADBTNFIX8311-video-r1.xcresult`) verified center-tap recording entry/exit and validated MOV/audio/PTS readback. Current iPhone follow-ups `IPH904XCT3` photo and `IPH904XCT4` video also passed `1/1` each in `/private/tmp/IPH904XCT3-photo.xcresult` and `/private/tmp/IPH904XCT4-video.xcresult`, with Photos-original/dataBytes and MOV/audio/PTS readback. iPhone sensor/whole-mode/LUT/orientation and long-duration thermal/quality gates remain separate.
- Historical iPad recovery/policy/audio/UI summary: the listed `CAMERR9041`, Dual Aspect, Dual Capture, format-summary, photo-label, resource/Creator/album, and relaunch checks were previously reported as passing, but the raw bundles for those checks were removed by `CLN904X001`; only the still-retained result bundles remain current evidence. The deleted checks require rerun before being used as completion proof.
- Historical iPad mode-stability summary: exposed camera modes were previously reported as traversed with mode readback and graph-idle recovery; its raw result bundle was removed by `CLN904X001`, so the mode gate requires rerun. This does not close iPhone-only sensor/AF or unsupported iPad MultiPhoto 4-role gates.
- Historical iPad capability summary: standalone rear `3840×2160@60` was previously reported available while rear MultiCam `3840×2160@60` was unavailable, with runtime tier `maximum`, two encoders, and sensor bootstrap `generation=1`, `physical=4`, `virtual=2`, `state=ready`; the raw capability bundle was removed by `CLN904X001`, so `CAM28IP4K2` requires rerun.
- iPad follow-up mode/idle-baseline XCTest passed the two mode-drag paths and the 30-second idle photo-preview baseline in `/private/tmp/IPAD904-next-gates.xcresult` (`3/3`). Long-duration thermal/power and iPhone mode/touch gates remain separate.
- Current iPad MultiPhoto orientation retry `MUL831ORI1` used current main `ddb4d494c1df321bdaa0ff9006f3cc9b4c0a28ab`; signed `build-for-testing` succeeded, but `/private/tmp/MUL904X005-multi-orientation.xcresult` and the post-cleanup retry `/private/tmp/MUL904X006-multi-orientation.xcresult` each failed before the test body with `Timed out while enabling automation mode` (`1 failed / 0 passed`). Device lockState and DDI services were usable in both checks, so no orientation, sensor, focus, or save pass is claimed.
- `SIM904X003` dedicated iPad Pro Simulator UI smoke executed 16 selected tests at `/private/tmp/SIM904X003-ui.xcresult`: 11 passed and 5 failed. The retained failures are mode rail swipe `pano`/`portrait` mismatch in `testModeDragStartsFromLeftShutterAndRightControlsOnSimulator` and `testPhotoModePickerSwipeKeepsShutterSeparatedOnSimulatorPreview`, portrait UI rotation `299.1874`/`0` mismatch, top-control alignment `28.4861`/`38` mismatch, and missing `shotguide.camera.grid.dimension.32`. This is simulator evidence only; no physical sensor, Photos, MOV, VoiceOver, or thermal gate is closed.
- Historical iPad Dual Aspect source-controls summary: independent-sensor/shared-sensor-crop policy, pane controls, top-action spacing, and shared waveform visibility were previously reported as a real-touch `1/1`; the raw result and attachment were removed by `CLN904X001`, so this gate requires rerun. Independent output save and unsupported-combination gates remain separate.
- iPad UI audit `UIAUD90301`: the initial raw audit bundle was removed by `CLN904X001`; the retained final run still passed `4/4` with 2048×2732 captures, accessibility XXXL semantic labels, portrait-to-landscape readback, Dual Aspect source controls, Dual Capture audio lanes, and Time-lapse preview. PiP/mode-rail clipping is resolved in the inspected retained captures. Actual VoiceOver runtime/read-order remains a separate manual gate.
- Historical iPhone retry `IPH904XCT1` ended before the test body with `Timed out while enabling automation mode`; its raw result bundle was removed by cleanup `CLN904X001`. No iPhone touch, sensor, or save pass is claimed from that run; the preserved current retry is `IPH904XCT2` at `/tmp/MRG904-iphone-r2.xcresult`.
- iPhone retry `IPH904XCT2`: the current iPhone 14 Pro remained paired with DDI and local-network tunnel connected, but the three selected sensor/photo/video tests again stopped before the test body with `Timed out while enabling automation mode`; result `/tmp/MRG904-iphone-r2.xcresult`. No iPhone touch, sensor, or save pass is claimed.
- iPhone follow-up `IPH904XCT5`: preflight stopped before the test body with `Unlock ... iPhone to Continue`; `/private/tmp/IPH904XCT5-sensor-ui.xcresult` records the interruption and is not completion evidence. Unlock is required before rerunning sensor preview, camera transitions, LUT orientation, and mode-drag selectors.
- Signing readback: Apple Development identity, team `4FWG8XXYM7`, bundle identifier `com.taption.shotguide`.

TestFlight processing, beta-group linkage, device installation, installed-build readback, launch, live sensor output, and touch interaction remain separate gates.

Physical-device gate ledger: [`test.md`](../test.md) records device state, actual touch/sensor/save evidence, thermal/soak, VoiceOver, and TestFlight Internal readback separately from implementation queue state.

## MCOPT82901 result

- Added `MultiCamProcessingMode` with `HW only` as the default and `SW + HW` as an explicit choice in the MultiCam settings menu.
- Persisted the selection at `camera.video.multiCamProcessingMode` and carried it through requested/applied video configuration and diagnostics.
- `HW only` retains the hardware preview path. `SW + HW` retains the hardware MultiCam graph and adds the bounded Metal latest-frame preview surface; it does not imply a mixed hardware/software encoder topology.
- Metal unavailability produces an explicit unsupported error and diagnostic event; the service does not silently change the selected mode.
- Legacy `DualCaptureVideoConfiguration` data without `processingMode` decodes as `HW only`.

## Automated validation result

Passed:

- `swift test --package-path ShotGuideCameraKit`: 120 tests, 0 failures in the current `PKG904X001` run.
- `swift test --package-path ShotGuideCameraKit --filter DualCameraEngineTests`: 20 tests, 0 failures after `SENMAX9041`.
- `CameraFeatureModelsTests`: 113 tests, 0 failures in `/private/tmp/SENMAX90401-tests-r2.xcresult` after `SENMAX9041`.
- `ShotGuideTests`: 153 tests, 0 failures in `/private/tmp/SENMAX90401-full-app.xcresult` after `SENMAX9041`.
- `ShotGuideUITests`: 9 selected iPad Simulator tests, 0 failures in `/private/tmp/SIMUI90425-r2-ipad.xcresult` after `SIMUI90425`.
- `ShotGuideUITests`: complete default iPad Simulator plan, 59 executed, 38 skipped, 0 failures in `/private/tmp/SIMUI90425-full-ipad.xcresult` after `SIMUI90426`.
- `CameraFeatureModelsTests`: circular PiP safe-bound and square-normalization selectors, 2/2 passed with 0 failures in `/private/tmp/PIPAUD9041-ipad.xcresult` after `PIPAUD9041`.
- `CameraFeatureModelsTests`: pre-change 114 tests and post-change 116 tests, 0 failures on iPad Simulator `RUN0903G02` in `/private/tmp/RESCHK9041-ipad.xcresult` and `/private/tmp/RESMEM9041-full-ipad.xcresult` after `RESCHK9041`.
- `ShotGuideUITests`: four current iPad Simulator smoke/format selectors, 4/4 total across `/private/tmp/RESUI9041-smoke-ipad.xcresult` and `/private/tmp/RESCHK9041-ui-ipad.xcresult`, 0 failures after `RESCHK9041`.
- Generic iOS Debug app build with `CODE_SIGNING_ALLOWED=NO`.
- Generic iOS Debug UI `build-for-testing` with `CODE_SIGNING_ALLOWED=NO`.
- Signed Debug device build for the iPhone destination.
- `git diff --check`.
- Seven local Swift packages passed `199/199` from `main@5d8310a` (`PKG904X001`): CameraContracts 31, CameraEngineKit 19, CameraLUTKit 10, CameraOverlayKit 5, CameraPreviewKit 2, CameraQualityKit 12, and ShotGuideCameraKit 120.

Separate target note:

- Direct `xcodebuild -target ShotGuideTests` was attempted. It failed before compiling the app tests because the default workspace package build path could not resolve `CameraContracts`; this is an existing target/package build-layout issue and is not evidence of a failure in the MCOPT change. The app and UI targets compiled successfully with isolated derived-data paths.

Additional verified simulator evidence:

- The iPhone 16 Pro iOS 26.5 Simulator `LST904X001-iPhone16Pro` executed the `LSTSCR8291` picker test `1/1`; the retained result is `/private/tmp/LST904X007-video-format-scroll.xcresult` and its two screenshots are exported under `/private/tmp/LST904X007-attachments.eHmkmV`.

Unavailable or not run:

- The new `HW only`/`SW + HW` menu selection, both preview paths, Metal surface stability, thermal/performance behavior, and actual sensor output were not touched/read back on the iPhone in this pass.
- Existing physical-device MultiPhoto, AF/rotation, Photos persistence, long-recording, and thermal gates remain independent.

## Required commands

```zsh
source '/Users/u_mo_c/Documents/taption studio/ios/Scripts/build_lock.sh'
export TAPTION_BUILD_LOCK_TIMEOUT=3600
taption_build_lock_acquire
trap 'taption_build_lock_release' EXIT INT TERM

request_id='REPLACE10ID'
task_derived="/private/tmp/${request_id}-derived"

swift test --package-path ShotGuideCameraKit

xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide \
  -destination 'generic/platform=iOS' -configuration Debug \
  -derivedDataPath "$task_derived" \
  CODE_SIGNING_ALLOWED=NO build

# Resolve the current CoreDevice identifier live; do not reuse a historical ID.
xcrun devicectl list devices
```

## Remaining engineering gates

### Runtime package migration

The shared packages are active through compatibility products, but the 13 mode packages are policy/state modules and are not direct app-target imports. Moving AVFoundation graph ownership into those packages remains a structural migration, not a review-only patch. Duplicate app and `CameraContracts` models must be removed through explicit adapters before the compatibility products can be retired.

### Multi-camera physical validation

The iPhone 14 Pro must be used to select each processing mode, confirm the visible setting and diagnostic readback, verify the two preview paths, and measure frame delivery, Metal surface age, dropped frames, pressure, thermal state, and memory. A connected iPad or Simulator cannot substitute for the iPhone result.

### Multi-photo preview truthfulness

An exact four-camera live view is available only when the physical device exposes a sustainable four-device MultiCam set. Other devices need an explicit cached-frame renderer for non-live roles. The current rotating plan reconfigures supported phases and must not be presented as four continuously live sensors.

### Reliability and synchronization

The automated soak detects early recording termination, but final acceptance still requires physical-device inspection of both MOV files, all required audio stems, `sync.json`, first and last PTS drift, dropped-frame ratio, peak memory, power, and thermal state. A 750 ms missing-audio fallback and encoder-drop pass/fail thresholds require device-specific policy validation.

### Toolchain debt

The app target still builds in Swift 5 language mode while local packages use Swift 6. Strict-concurrency migration should be performed as a dedicated change because AVFoundation session exposure and existing `@unchecked Sendable` boundaries require ownership redesign. `CameraProcessing.swift` also uses video-composition APIs deprecated in iOS 26; replacing them must preserve render orientation and output readback.

### Distribution governance

No external AV1 runtime is bundled. Before adding libaom, SVT-AV1, or another encoder, pin its source revision and record its license, notices, patent terms, SBOM entry, App Store compatibility, and measured device performance. Public-API hardware codec support remains the preferred production path.

### ALLRUN9072 final automated validation — 2026-09-07

- Models: models-r8.xcresult, executed 206 / passed 206 / failed 0 / skipped 0, exit 0.
- UI: all 16 selected unique regression cases have passing latest observations. ui-r3: 16/12/4/0, exit 65; ui-r4: 6/5/1/0, exit 65; final ui-r5: 3/3/0/0, exit 0. Failed cases were corrected and rerun; intermediate suites are not reported as wholly passing.
- Final rerun covers five unified layouts/shared sensor menus, complete overlay document edit/save/restore/remove, and independent pane rotation. Creator keyboard/input and photo-overlay persistence passed ui-r4.
- Evidence: build/validation/ALLRUN9072/{models-r8,ui-r3,ui-r4,ui-r5}.xcresult and corresponding summary JSON/exit logs.
- Simulator results do not establish physical sensor capability, color, orientation, focus, saved framing, ProRAW DNG, 5-run performance or 600-second audio/Photos acceptance. The 0.35-second tolerance remains unchanged; no silence insertion. Physical and iPad gates remain in temp.md.

## ALLRUN9072 TestFlight 90703 readback — 2026-09-07 KST

- Source: c3eeed68751e12a8491f3d7ccf13b0880e6e331f, pushed main before archive.
- Signed archive: ShotGuide 1.0.0 (90703), com.taption.shotguide. Archive, strict/deep codesign, export/upload each exit 0.
- ASC build: 1600dbb4-ccb7-44f7-9b9d-8adf50b7fd97, VALID / READY_FOR_BETA_TESTING.
- ShotGuide Internal association HTTP 204; API 73 builds including 90703, one tester.
- Browser group /groups/6a07ae25-4122-4f8d-b215-16874a39683b/builds visibly shows 1.0.0 (90703), 테스트 중, iOS.
- Browser group tester page visibly shows one tester and installed 1.0.0 (90702), iPhone 14 Pro and one other device. This is not evidence of 90703 TestFlight-client installation or launch.
- Group URL: https://appstoreconnect.apple.com/teams/229c124e-7477-462c-b3f0-3180eb81ff25/apps/6804921457/testflight/groups/6a07ae25-4122-4f8d-b215-16874a39683b
- Known MapLibre/OpenCV missing dSYM warnings are retained in upload.log; upload and ASC processing succeeded.
- Removed only this run's unused 8.5 GiB DerivedData after no active build/lock/open files. xcresults, logs, release archive, export/distribution evidence and failed recordings retained.
- Physical sensor/crop/color/focus/max-format/ProRAW, five-run performance, 600-second audio/sync/Photos and iPad gates remain in temp.md.

## PHLUT9071A — Photo LUT orientation and blocked controls, 2026-09-07

- iCloud evidence: ShotGuideLogs-20260907-194642.jsonl, build 90702, session 1C0864FB-DB71-4A53-81F2-3B30E3C6112E. Source checked against current main; this is not a new 90703 device trace. Relevant events preserved under build/validation/PHLUT9071A/.
- Rotation: Photo LUT selected portrait 90 degrees while video-data target/buffer/residual were 0/0/0. The sensor registry has no preview layer; its layer-preview compensation angle must not be used for pixels. Single-camera pixel-buffer connection and target now use the capture angle for automatic horizon rotation. Explicit rotation/lock and residual subtraction/mirroring remain intact.
- Blocked controls: an earlier creator-to-photo transition was cancelled by background/stop. The lifecycle generation changed, so the cancelled startup defer could not clear busy. Later ready frames still reported busy=true; received mode gestures were perpetually deferred. Stop/suspend now release only transition-owned busy state, preserving capture/finalization busy ownership. Initial LUT GPU resource warnings recovered and were not a persistent GPU hang.
- Regression harness: Simulator demo startup now waits for pending shutdown, matching the real startup path. The first regression exposed a coordinator race in that harness; it was corrected without bypassing the assertion.
- XCTest models-r1: executed 4 / passed 3 / failed 1 / skipped 0, exit 65. Final models-r2: executed 4 / passed 4 / failed 0 / skipped 0, exit 0. Final ui-r1: executed 1 / passed 1 / failed 0 / skipped 0, exit 0.
- Model coverage: immediate transition stop and background cancellation, restart, LUT selection, zoom and mode acceptance; actual service angle selection with nil/0/90/180/270 overrides and locked orientation; residual transforms, mirrored buffers, asymmetric LUT pixels and focus mapping. Controller lifecycle test runs with -ShotGuideCameraDemo in generated xctestrun TestTargets.CommandLineArguments; without that argument it explicitly skips. No production test hook added.
- UI coverage: warm LUT and identity, home/resume, capture idle, 1x/2x selected state, Photo/Portrait mode readback. Simulator UI does not validate physical sensor pixels or actual lens switching.
- Device follow-up: verify Photo LUT on/off with blue object above/yellow below, portrait/both landscapes, manual rotation, focus and saved photo; background during mode transition then mode/zoom taps. Separate Photos permission failures in the log remain outside this defect. No new TestFlight upload or device installation was performed for this fix.
## PHLUT9071A iPhone developer install — 2026-09-07

- `main@a2c4c2046454a0c18e4abe20f600c991f784e3c1` was signed and installed directly on the paired iPhone 14 Pro as `ShotGuide 1.0.0 (90704)`.
- Code signing, install and launch exited 0. CoreDevice readback returned `builtByDeveloper=true`; the running ShotGuide process was PID `7097`.
- This is a developer install, not a TestFlight-client install. Physical LUT orientation and touch behavior remain separate user checks.

## MENPOS0908 — stacked sensor menu placement (2026-09-08)
- Top stacked preview: bottom-right; lower preview: top-right, 4 pt inside visible bounds. MultiCam menu overlay uses the same safe-area extent as its UIKit preview. PiP and overlapping crop menu collision handling are preserved.
- Layout popover opens below its trigger. No capture, format, color, or recording behavior changed.
- Simulator UI r1: executed 2, passed 2, failed 0, skipped 0, exit 0. r2: executed 2, passed 2, failed 0, skipped 0, exit 0; includes five layout selections, downward option positions, and top/bottom menu containment. Results: build/validation/MENPOS0908/ui-r1.xcresult and ui-r2.xcresult. Demo frames do not establish physical camera rendering correctness.
- Delivery: main 3c6ddca pushed; final signed device build exit 0, codesign verification passed, iPhone developer install and launch succeeded. Installed 1.0.0 (90801); evidence: build/validation/MENPOS0908/{device-build-final.log,install.json,apps.json,launch.json}. Physical preview alignment/touch remains user confirmation, not simulator PASS.

## MPHRES0908 — Multi Photo intermediate output resolutions (2026-09-08)
- Native-only resolution menus omitted intermediate output sizes. Added aspect-preserving 1280/1920/2560 long-edge sizes bounded by native dimensions; native maxima remain. Sensor format aspect is preserved (4:3 or 16:9 depending on active format).
- Capture chooses a native size at least as large as the requested output, then ImageIO creates the smaller JPEG/HEIF with orientation and metadata preserved. Native-size output remains byte-identical; no upscale/RAW re-encoding. Existing hardware cost fallback remains and actual output dimensions are recorded. Encoding failure preserves captured data and records an adjustment/error.
- Final model-r4 xcresult: executed 2, passed 2, failed 0, skipped 0, exit 0. Covers native/intermediate list, JPEG+HEIF encoded dimensions, orientation 6, native byte preservation and no upscaling. Earlier model-r1/r2 compile failures were test import errors, corrected in r3/r4.
- Device r1/r2 menu test failed because it expected 4:3 IDs; device actually offered 1280x720,1920x1080,2560x1440,4224x2376. Test updated to verify actual aspect-preserving supported values rather than forcing a ratio. Evidence retained under build/validation/MPHRES0908.
- Final iPhone 14 Pro UI device-r3: executed 1, passed 1, failed 0, skipped 0, exit 0. HD/FHD/2560/native max visible, HD selection readback, photo FPS hidden. This is menu verification; resized file correctness is covered by synthetic JPEG/HEIF processing tests, not a physical photo capture claim.
- Delivery: source main 1862e5b pushed. Normal signed Debug build exit 0 and codesign deep/strict exit 0, developer installation and launch succeeded; installed version 1.0.0 (90801) read back. TestFlight not uploaded. final-build.log/install.json/final-launch.json/final-apps.json retained.

## GPSPOP0908 — GPS HUD popover opens downward
- Changed only GPS HUD popover arrowEdge to top, matching Layout dropdown. Focused simulator UI test checks first GPS option below trigger: executed1/passed1/failed0/skipped0, exit0 (ui-r2.xcresult). Device Debug build and strict codesign passed.
- Existing HUD double-tap fixture regression failed before opening this menu: executed1/passed0/failed1/skipped0, exit65 (ui-r1.xcresult). Tracked HUDREG0908 for separate investigation; not counted as pass. Evidence: build/validation/GPSPOP0908.


## ALLNEW0908 — integrated camera refinements (2026-09-08)

- FREEPV0908: normalized, persisted preview-only Custom geometry for Multi Camera and Multi Photo; drag/pinch in Edit Layout, Done persistence, Reset and preset restoration, aspect/bounds and frontmost ordering. Captured composition is unchanged by Custom geometry. Narrow filmstrip sensor controls stack to preserve touch targets.
- ASPRES0908: old same-sensor preferences migrate to Full View. Both outputs aspect-fit the complete source, with a fixed requested file canvas and black bars. Landscape Source first obtains a 16:9 region and crops portrait from that region. Landscape Source output never upscales native crop pixels. Sensor menu distinguishes file raster and actual image area; policy changes are blocked during recording/start/finalization. Existing sensor/crop/rotation preferences remain.
- MPHGEN0908: composition inputs use per-role generation floors plus current plan/graph/lifecycle validity, instead of requiring distinct rotating camera windows to have identical generation numbers. Invalidation clears pending composition work and prevents obsolete completion publication.
- PHMORE0908/TIMINT0908: photo sizes with long edge <=1280 and short edge <=720 are under More…; video choices are orientation-normalized to avoid duplicate displayed sizes. Timelapse Interval reuses persisted capture cadence.
- CREKEY0908/CREPRM0908: circular keyboard dismissal accessory at upper right of keyboard; prompt editor settings button and TXT/Markdown import use existing settings and editor commit/cancel flow.
- CRELUT0908: controller log audit found Creator frame delivery enabled; recorded fallback was a stalled sensor, not evidence of an HDR configuration bug. Existing LUT and color-contract paths retained. Actual Creator live/stored color matching is a physical gate.
- FSTOPS0908/CINEFX0908: simulated aperture updates bypass graph rebuild, coalesce obsolete readback, and expose the format's aperture/FPS range. Existing auto/tracking/fixed/tap-subject controls remain, with capability status. Public API scope checked against https://developer.apple.com/videos/play/wwdc2025/319/ ; no post-capture focus editor added.
- PORLIT0908: six app-defined lighting looks plus intensity; depth/matte/person-mask processing shared between preview/save. Preview reuses cadence-controlled segmentation rather than launching Vision every frame. Missing mask is shown; RAW remains native; encoded SDR image preserves orientation-normalized properties and Display P3. These are not claimed to reproduce Apple's proprietary Portrait Lighting.
- PANFIX0908: only successfully appended panorama frames enter retained stitching state; the single-frame fallback is rejected. Real sweep/stitch quality remains a physical gate.
- Bottom capture bar and zoom strip moved down 6 pt; Layout/GPS bar positions retained. HUD single/double tap recognition uses exclusive ordering so double tap enters edit mode.
- Validation and delivery evidence are recorded in test.md under ALLNEW0908. Long-duration recording/performance, iPad and TestFlight are excluded from this delivery.

### ALLNEW0908 developer delivery
- Source main ca8c2ec9dd92508e3a440160428b04e6bbda31a2 pushed before final Debug build; final-build.exit=0, strict/deep codesign exit 0.
- iPhone 14 Pro developer install exit 0; installed-app readback com.taption.shotguide, 1.0.0 (90802), builtByDeveloper=true. Normal launch with no test arguments succeeded, PID 11431. Evidence: build/validation/ALLNEW0908/{install-source.txt,final-build.log,codesign.log,built-app.json,install.json,apps.json,launch.json}.
- Delivery record is a documentation-only follow-up commit; installed executable source remains ca8c2ec. TestFlight not uploaded. Simulator model skips are physical 4K60 capability and a lifecycle test requiring a separate demo-host argument; neither is reported as passed in this run.
- Failed captures, logs, xcresult and validation media preserved. Shared DerivedData retained because it is used by the common build/test workflow; no unrelated files or user Trash removed.

## MPFIX0909A — MultiPhoto resolution and preview

Released through TestFlight Internal as 1.0.0 (90901), source main 2e995be. Archive/signature/upload succeeded; ASC VALID and ShotGuide Internal API plus browser build/tester readback completed. Client installed version observed on the tester page remains 90703. Detailed evidence and residual physical color gate are in test.md (TFREL0909A).

MultiPhoto capability choices come from eligible MultiCam formats, rather than the currently active preview format. Capture selects an original photo size with enough pixels and a matching aspect ratio; a warmed capture graph is reused only when its active format can satisfy the new request. Unsupported saved selections are reconciled and persisted. Composition output uses its reference sensor's selection.

The preview receives each sensor's selected photo aspect ratio; its Metal content, framing grid and focus coordinates share the same fitted bounds. Pixel-count changes within one aspect ratio do not change the field of view. Core Image imports the original pixel buffer using its attachments, then applies the sensor display transform once. LUT processing retains the Display-P3 SDR output contract. Physical photo/preview color comparison remains distinct from synthetic pixel regression.

## TMPRUN0908 queue reconciliation
The September 8 full-queue run treats previous implementation drafts as history and tracks only remaining verification. Full View/Landscape Source and preview-only Custom remain authoritative. Long recording and repeated thermal/performance measurements were explicitly deferred by the user. Simulator menu checks cover interaction state, not physical sensor/color/Photos recovery quality. Evidence and final test counts are in test.md under TMPRUN0908.

Preview callbacks carry their driver generation and reject stale delivery or queued analysis publication after replacement. MultiPhoto processing separates durable background work from UI ownership: lifecycle invalidation leaves saving active while preventing an old completion from clearing a newer capture. Recovery rechecks lifecycle and task ownership after journal suspension. Simulator model/processing: 232 executed, 230 passed, 0 failed, 2 skipped, exit 0.

TMPRUN0908 delivery: source 411d424 pushed; signed Debug 1.0.0 (90809) installed and version read back on iPhone 14 Pro. Normal launch was denied specifically by the device lock. Maximum photo menu and shared-sensor recording/Photos/reentry passed; visible ProRAW review and final normal launch require unlock. Host disk-full interruption was resolved by cleaning inactive simulator build/package caches, preserving validation evidence.
