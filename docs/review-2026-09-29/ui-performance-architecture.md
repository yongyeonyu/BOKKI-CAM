# ShotGuide UI Performance & Architecture Review (SG2801)

READ-ONLY review. No repo files edited, no git writes, no build. Line numbers are
from the files as read on 2026-09-28; treat them as anchors, not exact after edits.

Repo: `/Users/u_mo_c/Documents/taption cam` (iOS 26 SwiftUI camera app "ShotGuide").
Target-sensitive device: iPhone 11 / A13.

---

## Executive summary

The dominant UI-performance risk is **one monolithic `ObservableObject`**
(`CameraCaptureController`, **104 `@Published` properties**) held as the single
`@StateObject` behind an enormous `ShotGuideCameraView.body`, combined with a
**30 Hz device-motion publisher** (`CameraLevelMonitor`, ~9 `@Published` mutated per
sample) observed by that same view tree. On A13 this drives whole-screen body
re-evaluation at motion rate. Second: `CameraControlsView.body` is wrapped in a
top-level `GeometryReader`, so any observed change relays out the entire control
stack. Third: the diagnostics logger does **synchronous per-event open→seek→write→
close FileHandle I/O plus regex sanitization on the caller's thread**, and several
callers are frame/render threads — this is the ≈48k-events-in-2-days volume and it
runs on hot paths. The ~250ms MultiCam preview re-add on multi→single switch is a
real teardown/rebuild: the mode change bumps session/generation, which cancels and
re-runs `attachPreviewConnections` inside a serialized graph lease.

Architecture: the two package trees are **not duplicates**. `Packages/*` hold the
real implementations (`*Core`/`*Render` products); `ShotGuideCameraKit` is an
umbrella that depends on them and re-exports via one-line `@_exported import` shim
targets. The app links the umbrella products. Consolidation is low-risk cleanup
(collapse shims, remove unlinked leaf modules), not a rescue.

Recommendation order: (1) split the controller / narrow observation for the level
HUD; (2) move diagnostics writes off hot paths to an async serial writer; (3)
address preview teardown on mode switch; (4) do the packaging cleanup last.

---

## SCOPE A — UI performance

### CRITICAL

**A1. 104 `@Published` on one `ObservableObject` observed by the whole screen.**
`ShotGuide/CameraCaptureController.swift:529` — `final class CameraCaptureController:
ObservableObject` with **104** `@Published` properties (grep count). It is held at
`ShotGuide/ShotGuideCameraView.swift:47` as `@StateObject private var camera`, and
`ShotGuideCameraView.body` begins at `ShotGuide/ShotGuideCameraView.swift:172` and
spans thousands of lines. SwiftUI's `ObservableObject` invalidation is **object-
level, not property-level**: any one of the 104 `@Published` setters fires
`objectWillChange`, re-evaluating the entire `body`. Frame-rate publishers on this
same object (e.g. `recordingDuration` at :740, `videoRotationAngle` at :970,
`multiPhotoCompositionPreviewImage` at :1013, `panoramaPreviewImage` at :739) each
invalidate the whole surface. On A13 this is the primary cause of whole-screen
body re-eval at capture/recording time.
Fix direction: migrate to the `@Observable` macro (per-property dependency tracking,
so only views that actually read a changed property re-render), or split the god
object into focused observable slices (recording state, preview config, level,
multi-photo). `@Observable` is the higher-leverage change and matches iOS 26.

**A2. 30 Hz device-motion publisher feeding the main view tree.**
`ShotGuide/CameraCaptureController.swift:13694` — `CameraLevelMonitor:
ObservableObject`. `start()` sets `motionManager.deviceMotionUpdateInterval =
1.0/30.0` and delivers `to: .main` (:13781), mutating ~9 `@Published` per sample:
`levelGravity`, `angle`, `bubbleX`, `bubbleY`, `isBubbleCentered`, `yaw`,
`gravityRollRadians`, `userAccelerationG`, `alignment` (:13696–13723, :13786–13836).
Every sample fires `objectWillChange`. Wherever this monitor is observed with a
broad `@ObservedObject` (referenced at `ShotGuideCameraView.swift:5269`
`@ObservedObject var monitor: CameraLevelMonitor`), the owning subtree re-renders 30×/s.
If the monitor is reachable from the main body, the whole screen tilts at 30 Hz.
Fix direction: isolate the level HUD into a leaf view that is the ONLY observer of
the monitor; convert the monitor to `@Observable` so only the crosshair/bubble
reads re-render; coalesce the derived booleans (`alignment`, `isBubbleCentered`)
so they publish only on actual state change (they already guard, good) and avoid
publishing continuous `Double`s the HUD doesn't render every frame.

### HIGH

**A3. `CameraControlsView.body` wrapped in a top-level `GeometryReader`.**
`ShotGuide/CameraControlsView.swift:543–544` — `var body: some View { GeometryReader
{ proxy in … } }`, with a second `GeometryReader` at :2100. A top-level
GeometryReader takes all proposed space and re-lays-out its entire child stack on
any invalidation; combined with the many `@Binding`s into `camera` state
(:344–385) and `@EnvironmentObject` customization, control-stack relayout is
coupled to camera-state churn. `CameraControlsView` also declares ~15 `@State`
mode-picker fields (:325–345) that animate during drag.
Fix direction: hoist the size read to a single measurement (e.g. an
`onGeometryChange`/preference at the container) and pass concrete sizes down, so
the controls body is not a GeometryReader; break the mode picker into its own view
so its drag `@State` doesn't re-eval the whole control bar.

**A4. MultiCam preview teardown/rebuild on mode switch (the ~250ms re-add).**
The preview surface is an `if/else if` chain on `camera.activeCaptureGraph` in
`ShotGuideCameraView.swift:429–520` (`.multiCam` → `MultiCamPreview(...)` at :457,
`.single` → `singleCameraPreview()` at :519). Switching multi→single removes the
`MultiCamPreview` node; SwiftUI tears down `MultiCamPreviewView`, invoking
`disconnect()` (`CameraPreview.swift:~7311`) which nulls the session and clears
`previewConnectionStates`.

Why a MultiCam connection is *re-added* (~250ms) mid-switch:
`MultiCamPreviewView.configure(...)` (`CameraPreview.swift:~6650`) re-adds preview
connections whenever `sessionChanged || previewConnectionGeneration != graphGeneration
|| previewConnectionCaptureGeneration != captureGeneration` (:6690–6700). During a
mode transition the controller bumps `dualPreviewGeneration` / swaps
`dualPreviewSession` / changes `dualPreviewCaptureGeneration` (published fields at
`CameraCaptureController.swift:956–958`), all of which flow into `configure` via the
`MultiCamPreview` initializer args (:457–500) BEFORE the `activeCaptureGraph` flips
to `.single` and the view is removed. That triggers the re-attach path:
`previousTask?.cancel()` → `detachPreviewAttachment` → `performGraphOperation(
expectedFamily: .multiCam, …)` → `previewService.attachPreviewConnections(front,back)`
(:6704–6730). The elapsed timer wraps exactly that lease acquisition + AVCaptureMultiCam
reconfigure (`startedUptime` at :6714, `elapsed` at :6748), then logs
`multicam_preview_connection_added` with `elapsed_milliseconds`
(`reportPreviewConnection` at :7358–7386, `.connected` → `"multicam_preview_connection_added"`).
So the ~250ms is the cost of tearing down and re-establishing MultiCam preview
connections through the serialized `CaptureSessionCoordinator` graph lease during a
transition that is on its way to single-cam — work that is thrown away when the node
is finally removed. Because `configure` is called from `updateUIView`
(`CameraPreview.swift:6523`), a benign SwiftUI re-eval during the transition can
re-enter this path.
Fix direction: gate the re-attach so it does not fire when the target graph is no
longer `.multiCam` (check `activeCaptureGraph`/expected family before scheduling the
attach task); or drive the MultiCam preview generation from the destination graph so
a multi→single switch does not bump the multicam generation at all; or keep the
MultiCam view identity stable and let `disconnect()` be the single teardown, rather
than re-attaching then tearing down.

**A5. `preview_frame_color_readback` does a pixel-buffer attachment readback on the frame path.**
`ShotGuide/CameraPreview.swift:1533–1543` — gated by
`CameraDiagnostics.shared.shouldSample("frame_color_" + label, interval: 1)`
(≈1/sec) and then calls `CameraDiagnostics.frameColorFields(sourceBuffer)`
(`CameraDiagnostics.swift:~544`) which reads width/height/format/plane count and
copies 4 `CVBufferCopyAttachment` values per driver. The 1s gate keeps this modest,
but it still runs on the frame-delivery thread and then hits the synchronous logger
(A7). Per-driver × multiple drivers = several/sec of synchronous file writes on
capture threads.
Fix direction: keep the sample gate but hand the field dictionary to an async writer
(see A7); consider raising the interval on the A13 tier.

### MEDIUM

**A6. Per-frame published image properties.** `panoramaPreviewImage` (:739),
`multiPhotoCompositionPreviewImage` (:1013), `processedPreviewRaster` (:1193) are
`@Published UIImage?/CGSize` on the god controller. If updated per composed/preview
frame, each swaps a large value AND invalidates the whole body (A1). Fix: move these
behind their own `@Observable` preview model consumed by a single image view.

**A7 (also logging, see B4). Synchronous diagnostics write on the caller thread.**
`ShotGuide/CameraDiagnostics.swift:441` `func record(...)`: every call does
`console.info(...)`, takes a global `lock`, builds versioned fields, runs
`CameraPrivacySanitizer.sanitizedFields` (NSRegularExpression over every value,
patterns compiled at :532/:536), JSON-encodes, then `rotateIfNeededLocked()` and —
per event — `FileHandle(forWritingTo:)`, `seekToEnd()`, `write`, `close()` (:461–470).
This is synchronous file I/O on whatever thread called `record`, including frame and
render threads (`HorizonLockFrameProcessor.swift:786–787`,
`CameraPreview.swift:1543`, :3640). On A13 the open/seek/close per event is the
expensive part.
Fix direction: enqueue entries to a dedicated serial `DispatchQueue`/actor that holds
one open `FileHandle` and batches writes; keep only a cheap sample-gate check on the
hot path.

---

## SCOPE B — architecture / packaging

### Are the same-named modules duplicates? No.

Two trees exist but play different roles:

- `Packages/*` (6 packages) hold the **real code** and export `*Core`/`*Render`
  products, e.g. `Packages/CameraEngineKit` → product `CameraEngineCore`;
  `CameraPreviewKit` → `CameraPreviewCore`; `CameraLUTKit` → `CameraLUTCore` +
  `CameraLUTRender`; `CameraQualityKit` → `CameraQualityCore/Render/MediaProcessing`;
  `CameraOverlayKit` → `CameraOverlayCore`; `CameraContracts` → `CameraContracts`.
- `ShotGuideCameraKit/Package.swift` **depends on all six** `Packages/*`
  (`dependencies: [.package(path: "../Packages/…")]`) and defines umbrella targets
  whose sources are one-line re-export shims:
  - `ShotGuideCameraKit/Sources/CameraPreviewKit/CameraPreviewKit.swift` =
    `@_exported import CameraPreviewCore` (36 bytes)
  - `.../CameraEngineKit/CameraEngineKit.swift` = `@_exported import` (35 bytes)
  - `.../CameraQualityKit/CameraQualityKit.swift` = re-exports Core/Render/MediaProcessing
  - `.../CameraLUTKit`, `.../CameraOverlayKit`, `.../LUTKit` likewise (≤144 bytes each)

So the same-named `ShotGuideCameraKit/Sources/*Kit` directories are **thin
re-export wrappers, not duplicate implementations**. The app (`project.pbxproj`)
links the umbrella products in its Frameworks phase (e.g. `CameraPreviewKit`,
`CameraOverlayKit`, `CameraEngineKit`, `CameraCore`, `SensorEngine`,
`DualCameraEngine`, `ImagePipeline` at `project.pbxproj:232`), which transitively
pull in the `Packages/*Core` implementations. Confirmed linked build files at
`project.pbxproj:87` (CameraPreviewKit), `:92` (CameraOverlayKit), `:111`
(CameraEngineKit).

### MEDIUM

**B1. Re-export shim indirection (`Kit` → `Core`) adds a module layer with no behavior.**
Every `Packages/*` core is consumed only through an umbrella `*Kit` shim target.
This doubles the module graph (product `CameraEngineCore` + wrapper `CameraEngineKit`,
etc.) and makes "which module owns X" ambiguous. It is harmless at runtime but is
the main source of the "duplicate module" impression.
Consolidation: either (a) have the app depend on the `Packages/*` products directly
and delete the umbrella shim targets, or (b) keep the umbrella but drop the
`Packages/*` split and host the code as umbrella targets. (a) is less churn given the
app already links via the umbrella and the tests reference the umbrella target names.

**B2. Likely-dead / unlinked umbrella leaf products.** `ShotGuideCameraKit`
declares 24 products; the app's Frameworks phases (`project.pbxproj:232–233`) link a
subset. Products not present in any target's link phase (candidates to verify per
target membership before removal): `CameraModesKit`, `StillModes`, `PanoramaModeKit`,
`CameraInteractionKit`, `CameraUI`, `DualAspectModeRuntime`, `MultiCameraModeRuntime`,
`CameraRuntimeKit`, `LUTKit`, `PanoramaOpenCV`, plus the standalone
`SingleCameraModeRuntime` (target with no dependencies, `Package.swift`) and
`MultiCameraRecordingPolicy`. Some are used only by tests. Action: for each product,
grep the `.pbxproj` link phases and `import` sites; anything imported by neither app
targets nor other linked modules is dead and can be removed.
`Sources/LUTKit` vs `Sources/CameraLUTKit` are two wrappers over the same
`CameraLUTKit` package — collapse to one.

**B3. Two independent SPM resolutions.** `ShotGuideCameraKit/Package.resolved`
pins `JustTheBinary`; the app resolves the umbrella. Keeping `Packages/*` as separate
path packages means SPM resolves a deeper graph than necessary. Merging (B1a)
shrinks resolution and build-graph time.

### Consolidation plan (ordered, lowest risk first)

1. **Inventory (no change):** for each of the 24 umbrella products, list link-phase
   membership from `project.pbxproj` and `import` sites via grep. Output a keep/dead
   table. (Reversible, read-only.)
2. **Delete confirmed-dead leaf products/targets** (B2) that are imported nowhere
   (app or other linked modules). Risk: low; a mistaken deletion fails at link, not
   at runtime. Do one target per commit so bisect is trivial.
3. **Collapse duplicate wrappers** (`Sources/LUTKit` into `Sources/CameraLUTKit`, or
   vice-versa). Risk: low; update the handful of import sites.
4. **Remove the shim layer** (B1a): point app targets and dependent umbrella targets
   at the `Packages/*Core` products directly; delete the `@_exported import` wrapper
   targets. Risk: medium — touches `project.pbxproj` package-product refs and many
   `import CameraEngineKit` → `import CameraEngineCore` sites; do behind a branch and
   rely on the existing test targets. Reversible via VCS.
5. **Re-run SPM resolve + full test suite** after each step. (Out of scope here —
   review is read-only.)

### Logging volume (cross-cuts A7)

**B4. ≈48k events / 2 days, with per-frame-family emitters.** Aggregate emitters are
windowed (good): `horizon_lock_frame_metrics` / `horizon_lock_frame_path` emit once
per pipeline window (`HorizonLockFrameProcessor.swift:786–787`, guarded by
`guard let emission`); `preview_role_frame_metrics` emits when `now - lastReported >=
1s` (`MultiPhotoModeRuntime/MultiPhotoCaptureService.swift:1202`);
`lut_preview_heartbeat` emits per render window (`CameraPreview.swift:3640`);
`preview_frame_color_readback` is `shouldSample(interval: 1)`
(`CameraPreview.swift:1533`). So cadence per emitter is ~1/sec, but the counts
multiply across roles × drivers × concurrent graphs, and **ungated state-change
events** call `record` directly (the doc-comment at `CameraDiagnostics.swift:476`
says "state changes still use record directly"). The problem is not the count alone;
it is that **every** one of those events pays the synchronous open/seek/write/close +
regex sanitize on the emitting thread (A7), and several emitters are on frame/render
threads.
Fix direction (same as A7): async serial writer with a persistent handle; add a
per-tier global rate cap; verify no ungated `record` call sits inside a
`captureOutput`/render callback. `shouldSample` already exists (:477) — extend its
use to the state-change emitters that fire in bursts.

---

## Quick reference (file:line)

- Controller god object: `CameraCaptureController.swift:529` (class), `:739–1194` &
  `:13696–13723` (@Published incl. frame-rate + level).
- View binding: `ShotGuideCameraView.swift:47` (`@StateObject camera`), `:172` (body),
  `:429–520` (mode-conditional preview), `:457` (MultiCamPreview), `:5269`
  (`@ObservedObject monitor`).
- Level monitor 30 Hz: `CameraCaptureController.swift:13781` (interval),
  `:13782–13836` (per-sample publishes).
- Controls GeometryReader: `CameraControlsView.swift:544`, `:2100`.
- MultiCam re-add: `CameraPreview.swift:6523` (updateUIView→configure), `:6650`
  (configure), `:6690–6730` (re-attach condition + task), `:6748` (elapsed),
  `:7358–7386` (`reportPreviewConnection` → `multicam_preview_connection_added`),
  `:7311` (disconnect).
- Logger: `CameraDiagnostics.swift:441` (`record`), `:461–470` (per-event FileHandle
  I/O), `:477` (`shouldSample`), `:544` (`frameColorFields` readback).
- Packages: `ShotGuideCameraKit/Package.swift` (umbrella, depends on `Packages/*`),
  `Sources/CameraPreviewKit/CameraPreviewKit.swift` (`@_exported import`),
  `project.pbxproj:87/92/111/232–233` (linked products).
