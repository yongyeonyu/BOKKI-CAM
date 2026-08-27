# ShotGuide development validation

Updated: 2026-08-27
Review request: `REVIEW8271`

## Current release evidence

- Current source: `7a61a37`
- App version uploaded: `1.0.0 (27)`
- App Store Connect processing: `VALID`, not expired
- Internal beta group: build 27 is linked to and visible in `ShotGuide Internal`
- iPhone direct install/readback: `1.0.0 (27)` installed successfully; launch was denied because the device was locked
- Live sensor, microphone, rotation, long-recording, and touch validation: pending

TestFlight processing, beta-group linkage, device installation, installed-build readback, launch, live sensor output, and touch interaction are separate gates.

## REVIEW8271 corrections

- Recording startup is now owned by a tracked lifecycle task. Backgrounding or stopping during asynchronous writer startup cancels and awaits that task, then stops a backend that completed after cancellation.
- Multi-photo preview attachment now rejects missing configured layers and video ports instead of silently succeeding with a black tile.
- Multi-photo preview and photo connections now receive the controller rotation angle.
- The explicit 20-minute dual-recording UI test now verifies entry into `recording`, keeps asserting that state for the full window, stops the writer, and waits for `idle`; foreground presence alone is no longer a pass.
- Media paths and captured-media filenames were removed from diagnostics readback and derivative failure events.

## Automated validation commands

```sh
swift test --package-path ShotGuideCameraKit

for package in Packages/*; do
  swift test --package-path "$package"
done

xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide \
  -sdk iphonesimulator -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build

xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide \
  -sdk iphoneos -configuration Release \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build

xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide \
  -sdk iphoneos -configuration Debug \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO analyze
```

The explicit real-device reliability test additionally requires `-ShotGuideUITestSoak`. It is intentionally skipped on Simulator.

## REVIEW8271 validation result

- `ShotGuideCameraKit`: 53 tests passed.
- Independent local packages: all 19 package suites passed, covering 41 tests.
- App unit-test scheme: 43 tests passed.
- Generic iOS Simulator Debug build: passed.
- Generic arm64 iOS Release build: passed.
- Generic arm64 iOS static analysis: passed.
- UI-test source compiled. Mode navigation, relaunch, and smoke cases passed; the 20-minute soak was correctly skipped without `-ShotGuideUITestSoak`.
- The album UI case could not be rerun to a product result because CoreSimulator's automation server terminated and the retry was rejected during test-runner preflight with `Busy`. This is an unresolved Simulator infrastructure gate, not evidence that the album flow passed or failed.

The Release build reports three iOS 26 deprecation warnings in `CameraProcessing.swift` for the mutable video-composition instruction APIs. They are recorded below as toolchain debt because replacing that path safely requires output-orientation and saved-raster readback.

## Remaining engineering gates

### Runtime package migration

The shared packages are active through compatibility products, but the 13 mode packages are policy/state modules and are not direct app-target imports. Moving AVFoundation graph ownership into those packages remains a structural migration, not a review-only patch. Duplicate app and `CameraContracts` models must be removed through explicit adapters before the compatibility products can be retired.

### Multi-photo preview truthfulness

An exact four-camera live view is available only when the physical device exposes a sustainable four-device MultiCam set. Other devices need an explicit cached-frame renderer for non-live roles. The current rotating plan reconfigures supported phases and must not be presented as four continuously live sensors.

### Reliability and synchronization

The automated soak now detects early recording termination, but final acceptance still requires physical-device inspection of both MOV files, all required audio stems, `sync.json`, first and last PTS drift, dropped-frame ratio, peak memory, power, and thermal state. A 750 ms missing-audio fallback and encoder-drop pass/fail thresholds require device-specific policy validation.

### Toolchain debt

The app target still builds in Swift 5 language mode while local packages use Swift 6. Strict-concurrency migration should be performed as a dedicated change because AVFoundation session exposure and existing `@unchecked Sendable` boundaries require ownership redesign. `CameraProcessing.swift` also uses video-composition APIs deprecated in iOS 26; replacing them must preserve render orientation and output readback.

### Distribution governance

No external AV1 runtime is bundled. Before adding libaom, SVT-AV1, or another encoder, pin its source revision and record its license, notices, patent terms, SBOM entry, App Store compatibility, and measured device performance. Public-API hardware codec support remains the preferred production path.
