# ShotGuide Capture Services — Read-Only Review (SG2801)

Scope: `ShotGuide/CameraCaptureController.swift` (15075 L), `ShotGuide/CameraCaptureService.swift` (8400 L),
`ShotGuide/MultiCamCaptureService.swift` (4033 L), `ShotGuideCameraKit/Sources/{CameraSessionRuntime,
SingleCameraModeRuntime,MultiCameraRuntime,MultiCameraModeRuntime,VideoModeRuntime}`.
Method: static trace of `setMode` → `applySettings` → transition driver → session lifecycle. No build/edit run.

Measured medians (iPhone 11 Pro): single→single 0.51s, single→multi 0.87s, multi→single 0.91s, multi→multi 0.96s.

---

## FOCUS 1 — Mode-switch latency

### Path trace
`setMode` (`CameraCaptureController.swift:2741`) → mutates `updated`, calls the settings-diffing
`applySettings` (`:2854`) → returns to `setMode`'s caller path which computes `needsReconfiguration`
(`:3157`) and calls the **transition driver** `applySettings(_,requiresReconfiguration:)` (`:7266`).
That driver picks **warm** (`canWarmReconfigureCapture` `:7404`) or **cold** (`startCapture` `:7398`).
Warm-single → `captureService.reconfigure` (`CameraCaptureService.swift:4173-region`, def `~:4160`); cold →
`resetCaptureResources` (`:7007`) then `startCapture` (`:6064`). MultiCam bring-up →
`multiCamService.start` (`MultiCamCaptureService.swift:~1196`). Readiness publish happens at
`finishStartup` (`CameraCaptureController.swift:6720`) after the service returns.

### CRITICAL

- **C1. Every cross-family switch (multi↔single) is forced cold.**
  `canWarmReconfigureCapture` (`CameraCaptureController.swift:7404-7417`) returns true only when
  `source.family == .single && activeCaptureGraph == .single` OR both `.multiCam`. So multi→single and
  single→multi can **never** warm-reconfigure — they always fall to `resetCaptureResources`
  (`:7007`) + full `startCapture` (`:6064`). This is the dominant cost in the 0.87/0.91s numbers: a full
  stop → graph teardown → rebuild → startRunning → readiness. Fix: for single↔multi, keep the *outgoing*
  session's preview alive (`preservePresentationGraph: true` is already threaded, `:7003`/`:6329`) and
  build the incoming session *before* stopping the outgoing one (make-before-break), then swap. At
  minimum, start building the target graph concurrently with the source teardown instead of awaiting
  `previousShutdown?.value` first (`:7383-7392`).

- **C2. MultiCam `start()` can stop+reconfigure+start the session TWICE per bring-up.**
  `MultiCamCaptureService.swift`: `start()` applies the constrained config (`applyVideoConfiguration`
  `~:1231`), then re-reads `resourceDecision()` and if `postflight != constrained` (`:1237-1243`)
  **re-applies** — and `applyVideoConfiguration` itself does `session.stopRunning(); frontQueue.sync{};
  backQueue.sync{}` (`:2909-2913`) and a deferred `startRunning()` (`:2916`). So a single multi→multi or
  →multi switch can incur two `stopRunning/startRunning` cycles plus two pairs of queue-drain barriers.
  This is a direct contributor to multi→multi 0.96s. Fix: compute the final resource-constrained plan
  *before* touching the running session (dry-run the governor against a cost snapshot), apply once.

### HIGH

- **H1. `waitForHorizonLockReadiness` is a serial poll of up to 2.0s on the readiness path.**
  `CameraCaptureService.swift:1474-1517`: `for _ in 0..<200 { … try await Task.sleep(.milliseconds(10)) }`
  — 200 × 10ms. It is awaited inside both `start` (`:766-region`, call after `startRunning`) and
  `reconfigure` (tail, after `startRunning`), i.e. **before** the controller's `finishStartup` publishes
  readiness. When Horizon Lock is on, mode-switch readiness is gated on rendered-frame + audio-sample
  convergence up to 2s. Fix: publish preview-ready as soon as `session.isRunning`, and treat Horizon
  pipeline convergence as a *secondary* readiness signal (progressive readiness) instead of blocking the
  whole transition. Reduce poll to event-driven (`processor` continuation) rather than 10ms sleep spin.

- **H2. Wasted `startRunning()` on a graph about to be torn down (the ~250ms preview re-add).**
  `MultiCamCaptureService.swift:1200-1203` (`start` defer) and `:2916` (`applyVideoConfiguration` defer):
  `if resumesExistingPreview/resumesPreview, configured, !session.isRunning { session.startRunning() }`.
  On a cancelled/failed warm attempt during multi→single, the defer **restarts** the MultiCam session
  right before the controller's `resetCaptureResources` → `captureSessionCoordinator.stop(force:true)`
  (`CameraCaptureController.swift:7031`) stops it again. This matches the observed "MultiCam preview
  connection re-added ~250ms during teardown, then stopRunning ~180ms." Fix: gate the defer on a
  not-tearing-down flag / operation-still-current check so a session headed for teardown is never
  restarted.

- **H3. Serial `frontQueue.sync{}` + `backQueue.sync{}` barrier pairs (12 occurrences).**
  `MultiCamCaptureService.swift:1000-1001, 1216-1217, 1491-1492, 1993-1995, 2065-2067, 2911-2913`.
  Each pair drains two dispatch queues **sequentially** on the caller (the capture actor). During stop
  (`:1490-1492`) and each reconfigure they serialize. Fix: drain concurrently
  (`DispatchGroup`/`async let` over both queues, or a single shared serialization queue), and skip the
  drain entirely when no delegate frames are in flight.

- **H4. Cold teardown awaits the previous shutdown before starting new work.**
  `CameraCaptureController.swift:7383-7392`: `shutdownTask = Task { await previousShutdown?.value; await
  interruptedStartup?.value; … resetCaptureResources(...) }`, and `startCapture` also awaits
  `pendingShutdown?.value`. The teardown and the target-graph device discovery/format planning
  (`captureGraphPlan`, `prepareCaptureGraph` `:6010`) are fully serialized. Fix: hoist device discovery /
  format-plan computation (pure, no session mutation) to run concurrently with teardown; only the final
  `beginConfiguration…commitConfiguration` needs the session quiesced.

### MEDIUM

- **M1. Redundant `beginConfiguration/commitConfiguration` in single graph.**
  `CameraCaptureService.swift` has begin/commit blocks at `4271/4506`, `4547/4571`, `4655/4657`,
  `6517/6519`, `6567/6569`, `6740/6742`, `6752/6773`, `6936/6954`. Several run within one reconfigure
  (e.g. input swap then output/format then horizon). Each commit re-validates the whole graph. Fix:
  coalesce a reconfigure into a single begin/commit transaction where the AVFoundation ordering rules
  allow; audit `4538-4571` (front-photo restart) which does an extra stop/start around its own
  begin/commit.

- **M2. `replaceSessionIfNeeded` unconditional full stop even for compatible transitions.**
  `CameraCaptureService.swift:4180`+ : `if oldSession.isRunning { sessionRuntime.stopRunning() }` then
  tears down processors, delegates, audio routes and swaps the session object. Invoked from the enhanced-
  audio/fallback path (`:4155`, `:4171`). Confirm this is not hit on plain single→single format changes;
  if it is, it defeats warm reconfigure. (Static read suggests it fires only on multiCam-kind change,
  but the fallback branch at `4155` can trigger it mid-reconfigure.)

- **M3. `Task.sleep` timeouts on capture paths.** `CameraCaptureService.swift:1655-1656, 1944, 2217,
  2822, 3080, 3771 (25ms)`. These are timeout guards, not hot-path delays, but `:3771`'s fixed 25ms and
  the movie start/stop timeouts sit on record start/stop; verify none are awaited on the *mode-switch*
  path (they appear recording-scoped — acceptable, flagged for confirmation).

---

## FOCUS 2 — Correctness, races, actor/threading, leaks

### HIGH

- **H5. Generation/operation guards are checked but state can still be clobbered on the failure path.**
  `warmReconfigureSingleCapture` (`CameraCaptureController.swift:7409-7560`): the catch block does a full
  cold `captureService.start` fallback and on its *inner* failure sets `isModeTransitioning=false`,
  `activeCaptureGraph=.none` (`~:7540`). Each early-return re-checks `lifecycleGeneration == generation`,
  but the `defer` (`:7433-7441`) also resets `isModeTransitioning/isBusy/startupTask` when
  `lifecycleGeneration == generation`. If a newer transition bumped the generation between the guard and
  the defer, the defer no-ops (correct) — but the inner-catch direct assignments at `~:7540` are **not**
  all generation-guarded uniformly. Recommend routing every terminal state mutation through one
  generation-checked helper.

- **H6. `previewConnectionAttachments` dictionary mutated from the capture actor without a clear single-
  writer contract.** `MultiCamCaptureService.swift:835` (storage), `1011-1022` (replace scan + insert),
  `1032-1035` (detach), `1508-1511` (reset). `attachPreviewConnections` compacts replaced IDs then
  inserts a new UUID; if two preview layers attach in the same actor hop the `replacedIDs` scan is O(n)
  and correct, but the connections themselves are AVFoundation objects retained in the map — on `stop()`
  (not `reset()`) they are **not** cleared (`stop()` `:1475-1497` omits the detach that `reset()` `:1508`
  does), so a stop-without-reset path leaks preview connections until the next reset. Fix: detach in
  `stop()` too, or document that `stop` always precedes `reset`.

- **H7. `defer { … session.startRunning() }` re-entrancy vs cancellation (see H2) is also a
  correctness race:** the deferred restart runs even after `try await checkpoint()` throws
  `CancellationError`, briefly resurrecting a session the caller believes is stopping. Same lines as H2.

### MEDIUM

- **M4. `frontQueue.sync{}`/`backQueue.sync{}` from the actor risks priority inversion / deadlock** if
  either queue ever dispatches back to the actor. No evidence of a cycle in-scope, but the synchronous
  cross-queue wait (`:1000-1001`, `:1993-1995`) is fragile; prefer async draining.

- **M5. Horizon preflight task lifetime.** `CameraCaptureController.swift:2909-2960`
  (`horizonLockPreflightTask`) captures `[weak self]` and guards `horizonLockPreflightGeneration`, good;
  but it also reads/writes `UserDefaults` off the generation guard (`~:2955`). Low risk, flagged.

---

## FOCUS 3 — Modularization of the 15k-line controller

Dependency direction must stay **app → ShotGuideCameraKit** (kit never imports the app). Existing kit
modules already hold the pure policies; the controller still owns orchestration that is mechanical, not
UI. Candidates, best-first:

1. **Transition orchestration → `CameraSessionRuntime` (or new `CameraTransitionRuntime`).**
   `applySettings(requiresReconfiguration:)` (`:7266`), `canWarmReconfigureCapture` (`:7404`),
   `warmReconfigureSingleCapture` (`:7409`), `warmReconfigureMultiCamCapture` (`:7561`),
   `startCapture` (`:6064`), `resetCaptureResources` (`:7007`), `finishStartup` (`:6720`). These depend
   only on the two services + `transitionCoordinator` + signatures — no SwiftUI. Moving them isolates the
   latency-critical code (C1/H1/H4) behind a testable seam and removes ~1500 L from the controller.
   Direction: app injects the two services; runtime returns a readiness event. Clean.

2. **Preview-frame-delivery policy application → `CameraModesKit`.**
   `applyPreviewFrameDeliveryPolicy` (`:2044`), `singlePreviewFrameDeliveryRequired` (`:2003`),
   `multiCamPreviewFrameDeliveryRequired` (`:2037`), `PreviewFrameDeliveryPolicySignature`. The *policy*
   predicates already live in `CameraModesKit`/`MultiCameraModes`; the controller just assembles a
   signature. Move the assembly into a `PreviewFrameDeliveryPlanner` value type in `CameraModesKit`.

3. **Capture-graph signature + warm-eligibility → `CameraSessionRuntime`.**
   `captureGraphSignature`, `CaptureGraphSignature.canReconfigureInPlace`, `captureGraphPlan`. Pure
   functions of settings+capability; they belong beside `CaptureSessionCoordinator`
   (`CameraSessionRuntime/CaptureSessionCoordinator.swift`). Enables unit-testing C1's make-before-break.

4. **Mode-format memory → `CameraModesKit`.** `modeVideoFormatMemory`, `modeCameraMemoryKey`,
   `saveModeVideoFormatMemory` (`:2820`+, `:7280`+). Persistence keyed by (mode,camera); no UI. Small,
   cohesive, easy first extraction.

New package only if 1+3 grow: a `CameraOrchestration` target depending on
`CameraSessionRuntime`, `MultiCameraModeRuntime`, `CameraModesKit` — app depends on it. Keep the
`@MainActor @Published` state (`isModeTransitioning`, `capability`, `settings`) in the app-side controller
and have the runtime emit plain events, so the kit stays UI-framework-free.

---

## Top fixes by expected latency win
1. **C1** make-before-break for multi↔single (biggest: attacks 0.87/0.91s).
2. **C2** single-apply MultiCam config (attacks 0.96s multi→multi double stop/start).
3. **H1** progressive readiness — stop gating the whole switch on ≤2s Horizon convergence.
4. **H2/H7** don't restart a session headed for teardown (removes the ~250ms re-add).
5. **H4/H3** overlap teardown with target device discovery; drain queues concurrently.
