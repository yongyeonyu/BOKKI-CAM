# ShotGuide camera package architecture

Reviewed: 2026-08-29 (`MCOPT82901`)

## Production dependency graph

The iOS app target currently links six compatibility products from `ShotGuideCameraKit`:

- `CameraCore`
- `SensorEngine`
- `DualCameraEngine`
- `CameraOverlayKit`
- `ImagePipeline`
- `LUTKit`

Those products bridge the shared packages in `Packages/`. The app still owns the SwiftUI composition, Photos and Files integration, diagnostics, lifecycle orchestration, and the production single-camera and MultiCam services. `MultiPhotoCaptureService` is owned by the `DualCameraEngine` compatibility product.

The 13 capture-mode packages are independently compiled policy and state modules. Their bridge products exist in `ShotGuideCameraKit`, but the app target does not yet import those mode products and they do not own the production AVFoundation graphs. Therefore the current state must not be described as a completed mode-engine migration.

## Ownership target

`CameraContracts` is the intended source of truth for capture contracts. `CameraEngineKit` owns reusable lifecycle and device policy. `CameraPreviewKit`, `CameraOverlayKit`, `CameraQualityKit`, and `CameraLUTKit` are shared leaf libraries. A mode package may depend on shared libraries but not another mode package.

Migration is complete for a mode only when all of the following are true:

1. The app imports the package product in its composition root.
2. The package owns the mode state machine and production capture adapter.
3. App-local duplicate contracts have been removed or reduced to explicit adapters.
4. Package tests exercise the same implementation used by the app target.
5. A physical-device result proves preview, capture, orientation, and persistence.

Until then, the compatibility bridge remains the production path and must not be removed.

## Capture lifecycle invariants

- Session and connection mutations run on their owning actor or serial session queue.
- Every startup and reconfiguration has a generation. A stale generation cannot publish a ready or recording state.
- Recording start is a tracked task. Lifecycle stop cancels and awaits it before resetting capture resources.
- A backend that finishes starting after cancellation is stopped and its partial take is discarded before graph reset.
- Recording finalization is awaited before a clean launch journal is written.
- Multi-photo preview attachment fails when a configured camera lacks a live preview layer or video port; a partial black-tile graph is not reported as attached.
- Preview and photo connections receive the current rotation angle. Physical-device readback is still required to prove saved orientation.

## Capability and resource rules

The bundled device catalog is a conservative bootstrap hint. Camera formats, simultaneous device sets, encoder availability, memory, thermal state, storage, and microphone ports must be probed at runtime before enabling a control. Unknown devices use runtime probing only.

Four physical cameras are not assumed to be live simultaneously. If AVFoundation does not expose an exact supported device set, the UI must identify rotating or cached feeds and the capture manifest must preserve the actual phase and PTS deltas. A sequential or hybrid take must never be labeled simultaneous.

The resource governor may reduce analysis, preview complexity, bitrate, frame rate, or resolution according to the selected policy. iOS does not permit CPU-core pinning, forced memory reservation beyond process limits, or termination of other apps.

## MultiCam processing mode contract

`MultiCamProcessingMode` is an app-level preview-processing choice and is intentionally separate from `DualEncoderTopology`. It has two explicit values:

- `HW only` keeps the existing `AVCaptureMultiCamSession` hardware inputs and `AVCaptureVideoPreviewLayer` path. No software frame compositor is attached solely because MultiCam is active.
- `SW + HW` keeps the same hardware camera inputs and adds the bounded `CameraSensorDriver` to Metal preview surface path. The software surface consumes the newest available frame for each hardware input and may apply the selected LUT; it does not replace the capture graph or claim that the encoders are software-assigned.

The selected value is stored with the camera UI settings under `camera.video.multiCamProcessingMode`, included in the requested/applied configuration and diagnostic events, and causes the existing MultiCam graph reconfiguration path to run when changed while idle. If the device cannot create a Metal device for `SW + HW`, the service reports an explicit unsupported error and leaves the selection unchanged; it does not silently fall back to another processing mode. Older persisted video configurations without this field decode as `HW only`.

The processing choice is a preview-composition contract only. Encoder topology remains governed by the existing public-API capability policy, so a `SW + HW` preview selection must not be reported as a mixed hardware/software encoder result.

## Privacy and diagnostics

Diagnostics may contain device model, public camera role, applied format, timestamps, resource pressure, state transitions, error text, and app-generated diagnostic export names. Captured media bytes, media paths, user-selected filenames, location coordinates, and user content are excluded.

Diagnostic export is user initiated. Exporting a package to iCloud Drive is a separate action from collecting the local bounded JSONL log.

## Verification boundary

Simulator and package tests prove contracts, state, and policy only. Sensor availability, focus, depth, microphone routing, orientation, sustained frame rate, power, thermal behavior, and saved media require physical-device validation. App Store Connect processing and internal-group linkage do not prove installation, launch, or touch behavior.

For `MCOPT82901`, source/build/package evidence is complete, while selection touch, both preview paths, Metal surface stability, and device-specific thermal/performance behavior remain physical-device gates. The connected iPhone 14 Pro is the required target for those results; iPad or Simulator output must not be substituted.

## APPREF0908 — app integration boundaries

- CameraCaptureController owns user intent, graph lifecycle and capture task lifetime. Capture services remain actors owning AVFoundation session/writer resources; renderer callbacks must not mutate recording state. UI views retain presentation and interaction only.
- CameraPreviewPolicy.swift separates display cadence and pixel-budget policy from UIKit/Metal rendering, shared by LUT and analysis previews. The policy is tested independently of physical camera inputs. Preview allocation/backpressure changes must not throttle encoder buffers.
- GuideStore.saveDocument owns the throwing read-modify-write operation. A decode failure is not an empty library; the editor stays open and reports save errors. Public GuideStore requirements and serialized GuideDocument format remain unchanged.
- LockedCaptureImporter acknowledges a source session only after successful media discovery and copying. Session-relative destination paths make retries idempotent; staging/move avoids accepting a partial destination, and differing existing data is preserved as a conflict. Empty/unreadable sessions remain available for recovery.
- Existing Swift-package engine/contracts boundaries remain in place. Large integration files are not mechanically split across extensions that would weaken private state ownership; extracted policy and persistence operations follow their actual responsibilities.

- Preview submission is bounded per pane: one GPU command in flight and one coalesced latest-frame redraw. Sensor-owned pools enforce CoreVideo allocation thresholds including retained/warm frames; a saturated pool drops input rather than allocating outside the pool.
- Photo/Burst/MultiPhoto capture tasks use generation ownership. Completion clears only its own task so finished captures release rotation controls and cancelled older work cannot clear newer work.
- LUT video artifacts use the existing durable Photos journal before cleanup. Partial saves keep pending artifacts; native-photo save failures do not register a second copy of the same original. The MultiPhoto processed-only composition contract remains unchanged.
