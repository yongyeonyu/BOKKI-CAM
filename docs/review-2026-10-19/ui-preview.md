# REVIEW1019A - UI / preview layer review (read-only)

Scope: ShotGuide/ShotGuideCameraView.swift (type `GuideEditorView`), CameraControlsView.swift, CameraPreview.swift, MultiPhotoPreview.swift, CameraFeatureModels.swift. Branch main @ ca810b2. Nothing was built, run, or measured. Every performance statement below is a code-reading inference, not a measurement (engineering-rules section 4). "CONFIRMED" = verified by reading the code path end to end; it does not mean reproduced on a device.

## 1. Confirmed defects (ranked)

### C1. `GuideEditorView.init()` does synchronous disk IO and image decode on the main thread, and can re-run on every scene-phase change
- ShotGuide/ShotGuideCameraView.swift:132-196 (init); ShotGuide/ShotGuideApp.swift:27-52 (construction site).
- `init()` calls `UserDefaultsGuideStore.load()`, `OverlayGridStore.load()` (CameraFeatureModels.swift:1247, JSON read), `OverlayGridPhotoStore.load()` (CameraFeatureModels.swift:1355, manifest read plus `CGImageSourceCreateThumbnailAtIndex` per slot via `isDecodableImage`, lines 1378-1383), and `RideHUDLayoutSnapshot.load()`.
- `ShotGuideApp.body` constructs `GuideEditorView()` inside `if presentsCamera` and also reads `scenePhase` (`.onChange(of: scenePhase, initial: true)`). The App body therefore re-evaluates on every active/inactive/background change. Each re-evaluation builds a new `GuideEditorView` value and runs `init()` again. The `State(initialValue:)` results are discarded after the first install, so the work is pure waste. Reading the code, the same applies to anything else that invalidates the App body.
- Failure scenario: pull Control Center or receive a banner (inactive/active flip) on an iPhone 11 Pro with all overlay photo slots filled. The main thread then decodes the thumbnails and re-reads three files at the moment the preview should resume. This breaks "no file IO on the main actor".
- Data-risk side effect: `OverlayGridPhotoStore.load()` DELETES slot files when the manifest is missing (1356-1360) or when a slot image fails a 16 px decode (1378-1381), then calls `persist(recovered)`. A transient read failure during one of these repeated inits removes the user's overlay photo permanently. I did not find a retry or quarantine.
- Fix direction (not applied): load once, off the main actor, in `.task`. Do not delete files on a decode failure; mark the entry invalid instead.

### C2. `isWaveformEditing` has a single mutation site and is never reset
- ShotGuide/ShotGuideCameraView.swift:88 (declaration), :2557 (the only write, `onEdit: { isWaveformEditing.toggle() }`). Grep over ShotGuide/ finds no other writer.
- The button is shown only while `settings.waveformEnabled` (CameraControlsView.swift:1534-1543). `modeSwitchOnly` covers only ride-HUD and preview-layout editing, so the mode picker stays live during waveform editing.
- Failure scenarios:
  1. Enter "Adjust microphone widget", then turn the waveform off in settings. The exit button disappears but `isWaveformEditing` stays true.
  2. Enter edit mode, then switch to Photo and back to Video. Editing is still on: `reservesDockedAudioWaveform` (:2412) is false, so the mode row is not reserved for the docked widget, and the overlay is hit-testable and drags during recording (:1043 zIndex 7, :2424).
- Also missing: no reset on `scenePhase` change or on record start.

### C3. Recording clock counts timer fires, not elapsed time
- ShotGuide/CameraCaptureController.swift:10672-10678 (outside the assigned files, but it feeds the on-screen duration at ShotGuideCameraView.swift:3524).
- `Timer.scheduledTimer(0.25)` (default run-loop mode) wraps each tick in `Task { @MainActor }` and does `recordingDuration += 0.25`.
- Ticks lost to a busy main thread (A13 under thermal/CPU load) or to run-loop tracking modes (UIKit scroll tracking, for example the settings panel scroll) are never made up.
- Failure scenario: a 10-minute take shows less than 10:00 whenever the main thread stalls.
- Not a file-metadata bug: the saved `recordingDurationSeconds` comes from asset readback (:9689), so only the HUD and `recording_elapsed_seconds` diagnostics drift (:9160, :10717).
- Fix direction: derive the value from `ProcessInfo.systemUptime` minus start, minus accumulated pause time.

### C4. Two sequential `applySettings` calls per tap for Horizon Lock and Live Photo
- ShotGuide/CameraControlsView.swift:985-993 (Live Photo) and :1026-1033 (Horizon Lock).
- `settings` is a `Binding<ShotGuideCaptureSettings>` whose setter calls `camera.applySettings` immediately (ShotGuideCameraView.swift:2704-2715). Each field assignment is a separate apply. In Photo mode, enabling Horizon Lock applies `{horizon on, livePhoto on}` first and `{horizon on, livePhoto off}` second. Live Photo on with Horizon Lock on does the reverse.
- Both fields are in the reconfiguration predicate (CameraCaptureController.swift:3535, 3538 and 3547). The first write commits an invalid transient combination to the capture graph. The second write then hits `(isBusy || isModeTransitioning) && needsReconfiguration` and is parked via `deferCameraControl` (:3556), so one tap costs up to two graph reconfigurations. That is the opposite of the "only the needed change, one beginConfiguration per transition" rule.
- Also: the first apply sets `photoResolution = largest` on horizon enable (:3253-3259) before Live Photo is cleared.
- I did not check whether `deferCameraControl` coalesces replays; that decides whether this is "one extra reconfig" or "one extra reconfig plus a delayed second apply".
- Fix direction: build one mutated settings value and assign once.

### C5. Leftover Korean user-visible strings
- ShotGuide/CameraFeatureModels.swift:1225, 1227 (`OverlayGridStoreError`) and 1332, 1334 (`OverlayGridPhotoStoreError`).
- They surface through `error.localizedDescription` into `overlayGridLoadError`, `overlayGridPhotoLoadError`, and the import `catch` (ShotGuideCameraView.swift:3078-3100), then into `camera.lastError` alerts.
- Project knownRegions is `en, Base`, and `cameraUIString` pins the en.lproj bundle. These are the only Korean literals in the five files (Hangul grep over ShotGuide/ finds more only in comments, which I filtered).
- Locale-gated text elsewhere: `RideMeasurementSystem.resolved()` (CameraFeatureModels.swift:1514) switches units to mph/ft/mi by device locale. That is not a language leak. Flagging only because "all text English" may be meant to include units; it is a policy call, not a bug.

### C6. Focus-tap indicator is cleared by the previous tap's timer
- ShotGuide/ShotGuideCameraView.swift:1609-1612.
- Each tap spawns an untracked `Task { sleep(1s); focusPoint = nil }`. A second tap within 1 s has its ring removed early by the first tap's task (only the first ring should clear), and the task is never cancelled.
- Failure scenario: tap-to-focus twice in quick succession (common when re-framing) shows no ring for the second focus.
- Cosmetic, but real. Fix direction: keep a token or Task handle and cancel it.

## 2. Suspected issues

### S1. Root-view invalidation by 4 Hz and 10 Hz observed state, during recording
- `GuideEditorView` is a ~4,400-line view whose body reads `camera.recordingDuration` (ShotGuideCameraView.swift:3524, via `captureStatusOverlay`, updated every 0.25 s while recording), `camera.displayedAudioWaveforms` (:2424, published at 10 Hz by `AudioWaveformMeter.publishInterval = 0.1`), and `camera.rideTelemetry/rideLocation/rideTrack` (:884-886).
- `CameraCaptureController` is `@Observable`, so each read is tracked per body evaluation. Reading these properties from helper computed views declared on the root struct attributes the dependency to the root body (inference; Observation granularity through `GeometryReader` closures was not verified).
- If so, the whole camera surface re-evaluates 4 to 10 times per second during any video recording, including the `Dictionary(uniqueKeysWithValues:)` and `AnyView(sensorMenu(for:))` construction in the multi-photo branch (:~480-500).
- Unmeasured. Needs a body-evaluation counter on iPhone 11 Pro before any claim.

### S2. UserDefaults write plus root invalidation on every drag tick
- `@AppStorage` for ride HUD (ShotGuideCameraView.swift:123-130, drag handler :3374-3392) and depth monitor (:2349-2351, drag :2355-2366) is mutated inside `DragGesture.onChanged` / `MagnificationGesture.onChanged`.
- Each tick performs a UserDefaults set on the main thread and invalidates the root struct that owns them.
- The depth-monitor gesture has no editing-mode guard (the ride HUD one is gated by `isRideHUDEditing`).
- Rule 4 names frame callbacks; this is a gesture, so it is the same hazard class, not a literal violation.

### S3. Stale roll-based crop estimate
- `photoCaptureCropSize` (ShotGuideCameraView.swift:2730-2745) and the multi-photo "Estimated leveled output" string (:1947-1957) read `camera.levelMonitor.gravityRollRadians`.
- That property is a plain stored property on `CameraLevelMonitor`, an `ObservableObject` whose `objectWillChange` fires only for subscribers. The root view reads it as a plain value, so the displayed size updates only when something else invalidates the body. In Photo mode with Horizon Lock there is no 10 Hz source, so the estimate can lag the real roll.
- Display only; the capture path uses the shutter-time roll.

### S4. `MultiPhotoPreviewSurfaceCoordinator.disconnect` can leave a CADisplayLink alive
- ShotGuide/MultiPhotoPreview.swift:1177-1183.
- `CADisplayLink(target: self, ...)` (:1143) retains the coordinator until `invalidate()`. `disconnect` starts with `guard self.service != nil else { return }`, but `service` is `weak` (:1087).
- If the service is released before `onDisappear` runs (the view holds the service strongly, so I could not construct this from reading alone), `disconnect` returns early. The 15 Hz link then runs on the main run loop forever and the coordinator, its Metal textures, and its caches leak. There is no `deinit` backstop; a deinit cannot fire while the link retains self.
- Fix direction: invalidate the link unconditionally and use a weak proxy as the target.

### S5. `scenePhase == .active` always calls `resumePreview()`, even under a presented cover
- ShotGuide/ShotGuideCameraView.swift:~298-307 (`onChange(of: scenePhase)`), with `openPhotoLibrary()` at :3430-3435 and the covers at :~311-345.
- `openPhotoLibrary()` and the RAW-review / screen-recording-recovery covers call `camera.stop()`. `resumePreview()` guards only `screenRecordingRecovery == nil` (CameraCaptureController.swift:2718). Background then foreground while the library or RAW review is open restarts capture under the full-screen cover, which is contrary to "stop screen-only preview work when the capture screen is inactive".
- On cover dismissal `resumePreview` runs again, so this is waste rather than a stuck state.

### S6. Any keyboard hide collapses the settings panel
- ShotGuide/ShotGuideCameraView.swift:~231-238 and :2455-2460 (`keyboardWillHide` sets `controlsExpanded = false` regardless of which field owned the keyboard).
- Probably intended for the Creator prompt. If a text field inside the settings panel ever takes focus, dismissing its keyboard closes the panel. I did not find such a field; flagging for the future.

### S7. Always-on frame handler plus per-frame allocation in the sensor driver
- ShotGuide/CameraCaptureController.swift:2102 registers a live-frame handler on the sensor driver at init that is never removed. It is cheap (dimension compare, hop only on change), but it counts as an unconditional consumer for the pool budget.
- ShotGuide/CameraPreview.swift:~475: `captureOutput` builds the `sourceSignature` String every frame (`"\(w)x\(h):\(fmt)"`) and takes the lock three times per frame on the capture queue. Not main thread, but cheap to avoid on A13. Unmeasured.
- Positive finding: I found no `@Published` or `@Observable` mutation in `CameraSensorDriver.captureOutput`; `DepthMonitorStore.publish` hops with `Task { @MainActor }` at 4 Hz (CameraPreview.swift:~640, PortraitDepthMonitor.swift:38).

### S8. Per-render UserDefaults read inside a view body
- ShotGuide/CameraAudioWaveformOverlay.swift:~365-368 (`maximumDisplayedScale`) reads `UserDefaults.standard.object` per snapshot per body evaluation (10 Hz while recording). Small; listed because it is main-thread work in `body`.

### S9. Orphaned `onOpenSettings` path
- ShotGuide/ShotGuideCameraView.swift:3611-3617 builds a second "Open Settings" button with identifier `shotguide.camera.access.openSettings`, which `CameraUIOnlyPreview.swift:130` also defines. No caller passes `onOpenSettings` and the `.denied` case renders `EmptyView()` (:3578-3580), so there is no duplicate on screen. It is dead code with a colliding identifier; remove it to avoid a future duplicate control (UIMIN1017A).

### Checked and not a defect
- Disabled-control trap states: Depth monitor explicitly stays enabled when persisted "on" (CameraControlsView.swift:1055). Focus and White Balance menus are disabled when unsupported and their manual sliders are hidden by the same capability check (:442-449), so no orphan slider. Timer is photo-only and the controller ignores it elsewhere (CameraCaptureController.swift:4901, 5110). Live Photo / Mic / Horizon / Flash disabled states are capability-gated and have no persisted-on trap that I could find, but I did not read `enforcingAudioPolicy` or the capability producers.
- Duplicated accessibility identifiers (all `.swift` in ShotGuide/): repeated strings are mode-exclusive container variants (`shotguide.audio.waveform` x4, `shotguide.ride.hud` x2) or the dead-code case in S9. Nothing is visible twice at once on a screen that I could confirm.
- `@AppStorage` key collisions: `camera.depthMonitor` (Bool, controller) vs `camera.depthMonitor.x/.y/.scale` (view) do not collide. The ride HUD uses both legacy `@AppStorage` keys and `RideHUDLayoutSnapshot.persistenceKey`; the legacy position keys only drive the speedometer style, the snapshot drives the dashboard. Two stores for one HUD concept, but not a collision.
- The `CADisplayLink` in the normal path is invalidated in `onDisappear`; `MTKView` drawing is guarded by `renderInFlight` and `needsDraw` gates; display-tick `@Published` writes are change-guarded (MultiPhotoPreview.swift:1572-1576).
- Mode-picker `asyncAfter` closures (CameraControlsView.swift:1843, 1890) capture a struct view and guard on gesture ID; they cannot extend a view's lifetime.

## 3. Top 3 refactor candidates

### R1. Move `GuideEditorView` startup loading out of `init()`
- Extract: a `@MainActor` `GuideEditorStartupModel` (or an `@Observable` store held in `@StateObject`) in `ShotGuide/GuideEditorView+Startup.swift` that loads guide document, overlay library, photo library and HUD layout once, asynchronously, in `.task`. The pure store logic stays; deletion-on-decode-failure moves to a "mark invalid" result.
- Why safe: `init()` only seeds `@State` values that are overwritten by the first load, and the UITest launch arguments (`-ShotGuideUITestReset*`) can be handled by the same model. No capture-graph code is touched.
- Risk: first-frame content differs (placeholder until load); the overlay-grid UITests that rely on the synchronous fixture (:166-185) need the same ordering.
- Verify without UI automation: (a) a host unit test that drives the loader with a temp directory containing a corrupt slot image and asserts the file is not deleted; (b) add a one-line diagnostics event (`guide_editor_init`) during the verification build and count it across two scene-phase flips in the device log. Expected after the change: zero IO on re-init.

### R2. Extract the high-rate readers out of the root body
- Extract into small child views, each owning its own `@Observable` reads: `RecordingStatusOverlay` (reads `recordingDuration`, `airPodsRecordingStatus`, countdown, multi-photo progress), `AudioWaveformHost` (reads `displayedAudioWaveforms`, readiness), `RideHUDHost` (owns the `camera.ride*` reads and the `@AppStorage` HUD keys and gestures), and `DepthMonitorHost` (owns the depth `@AppStorage` keys and gestures). Candidate home: ShotGuideCameraKit/Sources/CameraUI for view-model-free pieces, otherwise `ShotGuide/GuideEditorView+Overlays.swift`.
- Why safe: these are leaf overlays with explicit input parameters; the controller API is unchanged. It also removes the C2 state (`isWaveformEditing` can live in `AudioWaveformHost` and reset on disappear).
- Risk: zIndex/hit-testing ordering is subtle (:1043, :1046-1057); the extracted views must keep their identity position in the ZStack. Accessibility identifiers must be preserved.
- Verify without UI automation: temporarily count body evaluations with `Self._printChanges()` or an `os_signpost` counter in the root and in the new children on the iPhone 11 Pro during a 30 s video recording; compare root evaluations per second before and after. Record scene, thermal state and power state per engineering-rules section 4. Do not claim an improvement without that comparison.

### R3. Split the multi-photo Metal surface coordinator into its own file with a weak display-link proxy
- Extract `MultiPhotoPreviewSurfaceCoordinator` and `MultiPhotoMetalView` (MultiPhotoPreview.swift:~1075-1700) to `ShotGuide/MultiPhotoPreviewSurface.swift`; give `CADisplayLink` a tiny weak-target proxy; make `disconnect` invalidate the link unconditionally (S4).
- Why safe: the coordinator's only inputs are `connect(to:)`, `setLUT`, `register/unregister` and `setDisplayActive`; the view file is already 1,938 lines and the coordinator has no SwiftUI dependencies besides `ObservableObject`.
- Risk: moving the type requires touching `private` access (`SurfaceSlot`, `WeakMetalView`) and the `@StateObject` declaration at :65; Metal behavior is untouched.
- Verify without UI automation: host unit test that creates the proxy with a fake link source, drops the last strong reference, and asserts the target deinit runs; plus a device log check of `multi_photo_display_metrics` ticks stopping after leaving Multi Photo mode.

## 4. What I did not read
- All 16,310 lines were not read line by line. Read in full or in large part: CameraPreview.swift sensor-driver frame path (`captureOutput`, depth output, display/draw path of the dual-aspect pane, multi-cam preview connection tasks and bind/disconnect) and MultiPhotoPreview.swift coordinator (connect/disconnect/displayTick/draw start). Read in part: ShotGuideCameraView.swift (init, body lifecycle, HUD and depth gestures, status overlays, focus tap, settings binding, mode-change and scene handling) and CameraControlsView.swift (top actions row, bottom/mode picker timers, helper functions). CameraFeatureModels.swift: stores, error strings, locale helper, models header only.
- Not read: the Cinematic, Creator prompt, LUT picker, Overlay grid editor, PIP/dual layout menu, Aperture/Format settings panels and sensor-menu code; most of CameraControlsView's settings-panel content (:1140-1600, :2200-3248); most of CameraPreview.swift (single-camera native preview, LUT preview, pano/spatial, `CameraSensorDriver` pool and copy-policy internals, overlay/grid layers); the SwiftUI body of MultiPhotoPreview tiles (:260-1070); ShotGuideCameraView.swift :520-840, :1060-1500 and :1640-2340, :2860-3300, :3640-4386 (Creator geometry, dual-aspect menu, multi-camera layout menus).
- Outside the assigned set but consulted: CameraCaptureController.swift (resumePreview/suspend/stop, applySettings reconfiguration predicate, recording timer, level monitor), AudioWaveformMeter, PortraitDepthMonitor, CameraAudioWaveformOverlay, ShotGuideApp.
- `ShotGuideCameraKit/Sources/CameraUI` was not opened, so I did not check whether equivalents of the proposed extractions already exist there.
- No device logs, no `test.md`/`temp.md`, no diagnostics, no tests were consulted, so no finding is backed by a device run or a measurement.
