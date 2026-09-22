# CAM30LIBR1 Stage 0 baseline

- Captured: 2026-08-30
- Entry source: `main@2d010091fca64d848049d6b6bb673d7e25b19eb5`
- Purpose: preserve the pre-migration package, startup, audio, and physical-device boundary before Stage 1 changes domain ownership.

## Package boundary

The following records the audit script and package boundary as captured on 2026-08-30; it is historical baseline evidence, not a description of the current script.

At capture time, `Scripts/audit_camera_package_boundaries.sh` required every camera Swift package manifest and the complete `ShotGuideCameraKit` local dependency graph to resolve. It rejected these ownership violations:

- platform frameworks in `CameraContracts`;
- AVFoundation or UI frameworks and capture-session ownership in mode policy targets;
- AVFoundation, concrete capture services, or capture sessions in future `CameraUI` targets;
- session mutation in future `DeviceHealthKit` targets.

At that time, the script was intentionally valid before the new Stage 1–6 targets existed. Coverage used explicit source-root discovery and rule lists: adding a target directory alone did not add its ownership checks. Each new target required updating the discovery patterns and applicable rules.

## Retained package-boundary audit — 2026-09-20

The audit script has since gained source-root discovery and ownership/import checks for the current mode-policy, runtime, interaction, UI, hardware, and health targets, plus production app product-import checks. It still does not make the target dependency direction a complete architectural proof; review the manifest graph separately. The retained `PKGMOD2601` run resolved eight manifests (seven repository-owned package manifests plus `ShotGuideCameraKit/.build/checkouts/JustTheBinary/Package.swift`) and reported zero dependency cycles and zero prohibited ownership/import violations. This count depends on resolved worktree checkouts; it is not an eight-project-package count. See [`development-validation.md`](development-validation.md) and the ignored local evidence under `build/validation/PKGMOD2601/` for the current result. The baseline graph and test counts below remain unchanged historical measurements.

The entry graph contains 20 package manifests, 67 targets, and 42 products with no SwiftPM dependency cycle. Existing mode policy sources have no AVFoundation/session ownership violation, and `Packages/CameraContracts` imports Foundation only.

### Recorded migration debt

At the 2026-08-30 baseline, the app UI still imported AVFoundation in `ShotGuideCameraView.swift`, `CameraPreview.swift`, `MultiPhotoPreview.swift`, and `Editor/GuideEditorView.swift`; `CameraPreview.swift` also received concrete `AVCaptureSession` instances. `ShotGuideCameraKit/Sources/CameraCore/SensorOrientation.swift` was a platform adapter importing AVFoundation, CoreMedia, and QuartzCore, outside the platform-light `CameraContracts` boundary. These were Stage 3/6 migration inputs, not Stage 0 regressions. Current UI/package ownership is documented in [`camera-package-architecture.md`](camera-package-architecture.md).

## Temporary iPhone 14 Pro performance baseline

The baseline is derived from privacy-safe JSONL diagnostics already captured on `iPhone15,2`. Raw logs remain execution evidence outside the repository; only aggregate values and their hashes are recorded here.

### Baseline multi-mode source (2026-08-30 snapshot)

- Source: historical raw log removed during `CLN904X001` cleanup; aggregate values and hash are retained below, but the raw file is not retained.
- SHA-256: `eeed87e2f8abb43e7a40899bc1035c0251ce6de0a7f034885ea74407e08829ca`
- App/device: ShotGuide `1.0.0 (34)`, iOS `26.6.1 (23G83)`, iPhone 14 Pro
- Records: 18,293; 48 session-start records and 49 unique session IDs because the retained log begins with one earlier session tail
- Session-start thermal states: nominal 10, fair 9, serious 29

`camera_start_requested` to the next matching `camera_start_ready`:

| Mode | Samples | p50 | p95 | Maximum |
| --- | ---: | ---: | ---: | ---: |
| Photo | 29 | 1 s | 2 s | 2 s |
| Portrait | 3 | 1 s | 1 s | 1 s |
| Video | 8 | 1 s | 2 s | 2 s |
| Time Lapse | 2 | 1 s | 2 s | 2 s |
| Dual Capture | 10 | 5 s | 6 s | 6 s |
| Creator | 7 | 5 s | 6 s | 6 s |
| Dual Aspect | 7 | 1 s | 1 s | 1 s |
| MultiPhoto | 7 | 2 s | 2 s | 2 s |
| Panorama | 1 | 0 s | 0 s | 0 s |

Cold `diagnostics_session_started` to first `camera_start_ready` was photo p50 1 s/p95 2 s (26 samples), video 2 s/2 s (6), Dual Capture 4 s/6 s (6), Dual Aspect 0 s/1 s (2), and MultiPhoto 2 s/2 s (2).

### First microphone-sample source

- Source: historical raw log removed during `CLN904X001` cleanup; aggregate values and hash are retained below, but the raw file is not retained.
- SHA-256: `22aef09559551420605bdcb7da4bc26c03737ba633ae1139a272d006eb8412be`
- App/device: ShotGuide `1.0.0 (27)`, iOS `26.6.1 (23G83)`, iPhone 14 Pro
- Records: 13,080; 9 session-start records and 10 unique session IDs because the retained log begins with one earlier session tail
- Nominal MultiCam evidence: recording commit and the first front, back, and unspecified microphone samples share the same one-second timestamp bucket. The first front/back video samples follow in that bucket.

## Interpretation limits

- Existing timestamps have one-second precision, so `0 s` means less than one timestamp bucket, not zero latency.
- `camera_start_ready` proves the readiness rule used by that build. A hardware preview path with `single_preview_frames=false` can report a running session without a measured advancing frame.
- The microphone sample is from build 27 and is retained only because the newer build 34 log has no first-audio event. It is a temporary comparison point, not current-build acceptance evidence.
- Thermal distributions are observation context, not proof that the camera caused the thermal state.
- Simulator/package results cannot replace sensor, microphone, saved-media, orientation, power, or thermal measurements.

Stage 1 and later comparisons must add monotonic authorization, configuration commit, first advancing frame, and first audio-sample durations to current-build iPhone diagnostics. Final acceptance requires fresh p50/p95 runs on the iPhone 14 Pro; these historical aggregates are not release thresholds.

## Stage 0 automated result

The entry source was verified on an isolated iPhone 16 Pro simulator running iOS 26.5. The package-boundary audit resolved all 20 manifests and reported zero dependency cycles and zero prohibited ownership/import violations. CameraContracts passed 18/18 tests, CameraEngineKit passed 6/6, ShotGuideCameraKit passed 59/59, the ShotGuide app test target passed 95/95, and the focused camera-surface UI launch smoke passed 1/1. Fresh generic iOS Simulator Debug and Release builds both succeeded. Existing AVFoundation and SwiftUI deprecation warnings are recorded migration debt; Stage 0 introduced no production-code warning.

## Stage 0 verification commands

```sh
Scripts/audit_camera_package_boundaries.sh
swift test --package-path Packages/CameraContracts
swift test --package-path Packages/CameraEngineKit
swift test --package-path ShotGuideCameraKit
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide \
  -destination 'generic/platform=iOS Simulator' -configuration Debug \
  CODE_SIGNING_ALLOWED=NO build
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide \
  -destination 'generic/platform=iOS Simulator' -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide \
  -destination 'platform=iOS Simulator,id=<isolated-simulator-uuid>' \
  test -only-testing:ShotGuideTests
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuideUITests \
  -testPlan ShotGuideUITests \
  -destination 'platform=iOS Simulator,id=<isolated-simulator-uuid>' \
  test -only-testing:ShotGuideUITests/ShotGuideUITests/testSmokeLaunchShowsCameraSurface
git diff --check
```

The Stage 0 TestFlight checkpoint proves archive, upload, internal-group association, and tester exposure only. Installation, launch, touch, camera output, microphone samples, and thermal behavior remain separate physical-device gates.
