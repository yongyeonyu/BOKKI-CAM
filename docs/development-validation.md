# ShotGuide development validation

Updated: 2026-09-03
Requests: `REVIEW8271`, `MCOPT82901`, `REL29NEXT1`, `TFREL90301`, `CAMUI90301`, `UIAUD90301`, `IPADCAP904`, `IPADUI9041`, `GRDPH9042X`, `BTNFIX8311`, `CAMERR9041`, `TST904M001`

## Current release evidence

- Source was validated from `main`; the final pushed SHA must always be read back with `git rev-parse HEAD` and compared with `origin/main`.
- Current canonical source: app source `28bd9f36c40071d941780fa26224d47e98826570`; handoff/documentation commit `005bb7d123a938779917e65bbc8f6ee3487af715`; both were read back against `origin/main` after push.
- Current release: `ShotGuide 1.0.0 (62)`; archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build62-UIAUD90301.xcarchive`; Distribution IPA `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build62-UIAUD90301-IPA-Export/ShotGuide.ipa`.
- Build 62 IPA readback: arm64, Apple Distribution, `get-task-allow=false`, Production iCloud container `iCloud.com.taption.shotguide`, and `codesign --verify --deep --strict` passed.
- Build 62 ASC readback: Delivery UUID `c67eec82-3fda-4290-b69d-7e140d483722`, build `62`, `VALID`, `APP_STORE_ELIGIBLE`, and `is-on-app-store-connect=true`.
- Build 61 remains archived at `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build61-CAMUI90301.xcarchive`; its ASC delivery UUID was `d97fdfcd-b1b7-4e45-99e1-1054174c1eeb`.
- Build 62 `ShotGuide Internal` group association, group build list, and tester screen remain unconfirmed because the available ASC REST API credential returned `401 NOT_AUTHORIZED`; upload/processing success does not close those gates.
- iPad Pro 12.9-inch 6th generation received the archived build 62 app and `device info apps` read back `com.taption.shotguide 1.0.0 (62)`; launch PID `12963` was observed and then terminated. This is install/launch evidence only, not a new sensor or touch result.
- iPad physical XCTest: photo, video, LUT/orientation `3/3` pass with portrait `2048×2732` screenshot evidence. iPhone runner stopped before the test body with `Timed out while enabling automation mode`; no iPhone touch/sensor result is claimed.
- iPad capability/UI XCTest: capability/resource/sensor `3/3` and all available mode ready + Dual Aspect source controls + shutter mode label `3/3` pass on `main@c3fea40`; results are `/private/tmp/IPADCAP904-result-r1.xcresult` and `/private/tmp/IPADUI904-result-r1.xcresult`. Attachments read back iPad `state=ready`, physical 4/virtual 2, MultiCam set 7, single rear 4K60, rear MultiCam 4K60 unavailable, tier maximum, buffer 8, encoder 2; screenshots are 2048×2732.
- iPad overlay XCTest: `GRDMX8311` shape editor `1/1` (`/private/tmp/IPADGRDMX904-result-r1.xcresult`) and `GRDPH9042X` photo fixture/drawing/50% preview/save/photo removal/relaunch path readback `1/1` (`/private/tmp/IPADGRDPH904-result-r10.xcresult`). The iPad native Menu row is visible in the preserved screenshot but its hit-test frame is invalid at the parent clipping boundary; the equivalent in-app expanded menu action was touched at the visible row coordinate and read back as photo absent with one saved vector path.
- iPad shutter XCTest: `BTNFIX8311` photo `1/1` (`/private/tmp/IPADBTNFIX8311-photo-r1.xcresult`) verified a real center tap, `state=completed;kind=photo`, Photos original save, preview return, and `errorCount=0`; video `1/1` (`/private/tmp/IPADBTNFIX8311-video-r1.xcresult`) verified center-tap recording entry/exit and validated MOV/audio/PTS readback. iPhone touch/automation and long-duration thermal/quality gates remain separate.
- iPad recovery/policy/audio/UI XCTest: `CAMERR9041` MultiCam recording photo policy `1/1` (`/private/tmp/MERGE904-multicam-policy.xcresult`) verified the photo action is disabled with an explicit unsupported message; background recovery `1/1` (`/private/tmp/MERGE904-background-recovery.xcresult`) verified recording interruption, foreground recovery, a second recording, and idle return; general video waveform/finalization `1/1` (`/private/tmp/MERGE904-video-waveform.xcresult`), Dual Aspect shared audio lane `1/1` (`/private/tmp/MERGE904-dual-aspect-audio-lane.xcresult`), Dual Aspect recording/finalization `1/1` (`/private/tmp/MERGE904-dual-aspect-waveform.xcresult`), Dual Capture three audio lanes `1/1` (`/private/tmp/MERGE904-dual-audio-lanes-r2.xcresult`), Dual Capture recording/finalization `1/1` (`/private/tmp/MERGE904-dual-recording-r2.xcresult`), and Dual Capture per-camera format summary/menu `1/1` (`/private/tmp/MERGE904-dual-format-summary-r2.xcresult`) passed. Additional iPad UI smoke passed photo shutter-label `1/1` (`/private/tmp/MERGE904-photo-label.xcresult`), resource/Creator/album `3/3` (`/private/tmp/MERGE904-ui-smoke.xcresult`), and time-lapse layout `1/1` (`/private/tmp/MERGE904-timelapse-layout.xcresult`); relaunch crash-loop `1/1` (`/private/tmp/MERGE904-relaunch-smoke.xcresult`) also passed. iPhone, external audio, interruption matrix, and long-duration crash/soak gates remain separate.
- iPad mode stability XCTest: currently exposed camera modes were traversed sequentially with mode readback and graph idle recovery, `1/1` (`/private/tmp/MERGE904-all-modes.xcresult`). This does not close iPhone-only sensor/AF or unsupported iPad MultiPhoto 4-role gates.
- iPad follow-up capability XCTest on the current test build passed `3/3` in `/private/tmp/IPAD904-capability-next.xcresult`: standalone rear `3840×2160@60` is available, rear MultiCam `3840×2160@60` is unavailable, runtime tier is `maximum` with two encoders, and sensor bootstrap reports `generation=1`, `physical=4`, `virtual=2`, `state=ready`. The capability probe closes the iPad `CAM28IP4K2` condition check; writer/thermal duration and iPhone capability remain separate.
- iPad follow-up mode/idle-baseline XCTest passed the two mode-drag paths and the 30-second idle photo-preview baseline in `/private/tmp/IPAD904-next-gates.xcresult` (`3/3`). Long-duration thermal/power and iPhone mode/touch gates remain separate.
- iPad Dual Aspect source-controls XCTest: independent-sensor ↔ shared-sensor-crop policy, pane lens/resolution/FPS/mirror/orientation controls, top-action spacing, and shared waveform visibility passed with real touch/readback `1/1` (`/private/tmp/MERGE904-dual-source-controls.xcresult`, attachment `DUAUI90201 dual aspect source controls`). Independent rear/rear and front/rear recording PTS/orientation/mirror/Photos readback and unsupported-combination gates remain separate.
- iPad UI audit `UIAUD90301`: the initial three-test run (`/private/tmp/CAMUIAUDIT903.xcresult`) identified mode-rail and circular-PiP clipping. The fix hides only partially visible mode items, clamps the PiP frame including its circular presentation scale to the preview safe bounds, and caps compact audio/layout controls for Dynamic Type. The final iPad run passed `4/4` (`/private/tmp/UIAUD903-final-ui.xcresult`) with 2048×2732 portrait captures, accessibility XXXL semantic labels, portrait-to-landscape readback, Dual Aspect source controls, Dual Capture audio lanes, and Time-lapse preview; exported screenshots are under `/private/tmp/UIAUD903-final-attachments`. PiP/mode-rail clipping is resolved in the inspected captures. Actual VoiceOver runtime/read-order remains a separate manual gate.
- iPhone retry `IPH904XCT1`: the four selected physical-device UI tests were built for the paired iPhone 14 Pro but the runner stopped before the test body with `Timed out while enabling automation mode`; result `/tmp/BTNFIX8311-iphone-r1.xcresult`. No iPhone touch, sensor, or save pass is claimed.
- iPhone retry `IPH904XCT2`: the current iPhone 14 Pro remained paired with DDI and local-network tunnel connected, but the three selected sensor/photo/video tests again stopped before the test body with `Timed out while enabling automation mode`; result `/tmp/MRG904-iphone-r2.xcresult`. No iPhone touch, sensor, or save pass is claimed.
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

- `swift test --package-path ShotGuideCameraKit`: 59 tests, 0 failures.
- Generic iOS Debug app build with `CODE_SIGNING_ALLOWED=NO`.
- Generic iOS Debug UI `build-for-testing` with `CODE_SIGNING_ALLOWED=NO`.
- Signed Debug device build for the iPhone destination.
- `git diff --check`.

Separate target note:

- Direct `xcodebuild -target ShotGuideTests` was attempted. It failed before compiling the app tests because the default workspace package build path could not resolve `CameraContracts`; this is an existing target/package build-layout issue and is not evidence of a failure in the MCOPT change. The app and UI targets compiled successfully with isolated derived-data paths.

Unavailable or not run:

- `xcrun simctl list devices available` reports no available iOS Simulator device, so no Simulator execution result is claimed.
- The new `HW only`/`SW + HW` menu selection, both preview paths, Metal surface stability, thermal/performance behavior, and actual sensor output were not touched/read back on the iPhone in this pass.
- Existing physical-device MultiPhoto, AF/rotation, Photos persistence, long-recording, and thermal gates remain independent.

## Required commands

```sh
swift test --package-path ShotGuideCameraKit

xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide \
  -destination 'generic/platform=iOS' -configuration Debug \
  -derivedDataPath /private/tmp/MCOPT82901-dd \
  CODE_SIGNING_ALLOWED=NO build

xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuideUITests \
  -destination 'generic/platform=iOS' -configuration Debug \
  -derivedDataPath /private/tmp/MCOPT82901-tests \
  CODE_SIGNING_ALLOWED=NO build-for-testing

xcrun devicectl device install app --device C44AF739-127D-572D-AD83-417C7E879045 \
  /private/tmp/REL29NEXT1-signed/Build/Products/Debug-iphoneos/ShotGuide.app
xcrun devicectl device process launch --device C44AF739-127D-572D-AD83-417C7E879045 \
  com.taption.shotguide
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
