# SG2801 — Background Post-Processing Queue: Review & Design

READ-ONLY review. No repo files were modified. Repo: `/Users/u_mo_c/Documents/taption cam`.
SDK verified: `iPhoneOS27.0.sdk` (`xcrun --sdk iphoneos --show-sdk-path`); deployment target iOS 26.0.
Scope files: `ShotGuide/DeferredCaptureProcessing.swift`, `ShotGuide/DeferredPhotoProcessing.swift`,
`ShotGuide/CameraProcessing.swift`, `ShotGuide/ShotGuideApp.swift`, queue UI in
`ShotGuide/ShotGuideCameraView.swift`, `ShotGuide/Info.plist`, `ShotGuide/ShotGuide.entitlements`.

---

## 0. Executive summary / recommendation

The queue is architecturally sound (two disk-journaled actors + a `BGProcessingTask` idle
worker + foreground priority recovery) but has three high-impact problems against the product
goals:

1. **Background continuation is effectively "idle only."** The only background path is
   `BGProcessingTask` (`ShotGuideApp.swift:56`). Per the SDK header, *"Processing tasks run only
   when the device is idle. The system terminates any background processing tasks running when
   the user starts using the device."* So work does **not** reliably continue when the user
   backgrounds the app to do something else, and there is **no** `beginBackgroundTask` bridge to
   cover the app→suspend gap for an in-flight render. **Fix: adopt `BGContinuedProcessingTask`
   (iOS 26) for user-initiated queue work, keep `BGProcessingTask` as the idle fallback.**
2. **The queue sheet is O(disk) every second.** `CameraResourceStatusPanel` polls once per second
   (`ShotGuideCameraView.swift:6689`) and each poll does a full Application-Support tree walk +
   JSON-decode of every journal on **both** actors. **Fix: event-driven snapshot + cached index.**
3. **`journalURLs()` is an unindexed filesystem scan** used by the hot paths `queueSnapshot`,
   `hasPendingJobs`, `processPending`, `autoRetryFailedJobs` (`DeferredCaptureProcessing.swift:2606`).
   **Fix: in-memory job index, refreshed on mutation.**

Recommended order: (P1) background-continuation design; (P2) queue-UI polling; (P3) journal
index + write coalescing; (P4) foreground prioritization polish. Details and file:line below.

---

## 1. Current architecture

### Actors & singletons
- `DeferredCaptureProcessing` — **`actor`**, `static let shared` (`DeferredCaptureProcessing.swift:339`,
  declared `final`-style actor at the type). Handles **video** takes. Serializes heavy work behind a
  hand-rolled mutex: `isBusy` + `priorityWaiterCount`, polled every 25 ms in
  `acquireProcessingSlot(priority:)` (`:460`), released in `releaseProcessingSlot()` (`:472`).
  Priority jobs starve idle jobs by design (idle waits while `priorityWaiterCount > 0`).
- `DeferredPhotoProcessing` — **`actor`**, `static let shared` (`DeferredPhotoProcessing.swift:75`).
  Handles **photo / multi-photo** takes. Nested `private actor PhotoRenderer` (`:400`). Two
  `CIContext`s built eagerly at singleton init: GPU (`useSoftwareRenderer:false`) and software
  (`:75`–`:104`), plus GPU + software LUT/composition processors — chosen per foreground/background.
- `CaptureIdleScheduler` — `@MainActor enum` in `ShotGuideApp.swift:44`. Owns BG scheduling and the
  three foreground `Task`s (`processingTask`, `priorityRecoveryTask`, `autoRetryTask`).

### Journals (persistence)
- Video: one `deferred-processing.json` per take directory under
  `<AppSupport>/ShotGuide/**` (`journalURL(for:)` `:2631`; `writeJournal` `:2635`, `.atomic`,
  then `FileProtectionType.completeUntilFirstUserAuthentication` on file + parent dir `:2643`).
  Job model `DeferredCaptureJob: Codable, Sendable` (`:45`). Legacy `photo-library-pending.json`
  migrated lazily (`migrateLegacyJournal` `:2731`).
- Photo: per-take directory keyed by `takeID`, loaded via `Self.loadJob(at:)`; discovered via
  `jobDirectories()`.
- Discovery: `journalURLs(named:)` (`:2606`) enumerates root + 2 nested directory levels with
  `contentsOfDirectory`, filters to dirs, appends the name, keeps existing files, sorts by path.
  **No caching** — re-scanned on every call.

### Scheduling / lifecycle (`ShotGuideApp.swift`)
- `init()` calls `CaptureIdleScheduler.register()` (`:13`) → `BGTaskScheduler.register(forTaskWithIdentifier:
  "com.taption.shotguide.media-processing", using: .main)` (`:52`). Matches `Info.plist`
  `BGTaskSchedulerPermittedIdentifiers` + `UIBackgroundModes = [processing]`.
- `scenePhase` handler (`:29`):
  - `.active` → `cancelCurrentWork()`, `resumePriorityWhenActive()`, show camera.
  - `.background` → `cancelPriorityRecovery()`, `schedule()` (submits a `BGProcessingTaskRequest`).
  - `.inactive` → `cancelPriorityRecovery()`.
- BG launch handler (`:52`–`:82`): guards `processingTask == nil` **and**
  `applicationState == .background`; sets `expirationHandler` → `cancelCurrentWork()`; runs, at
  `.utility`, `savePendingOriginals()` (both actors) then `processPending()` (both), then
  `setTaskCompleted(success:)` and re-`schedule()`.
- Foreground recovery `resumePriorityWhenActive()` (`:88`): awaits the interrupted task, then runs
  `savePendingOriginals` + `processPendingPriority` on both actors, then `startAutoRetry()`.
- Enqueue happens at capture time — photos: `DeferredPhotoProcessing.shared.enqueue(...)`
  (`CameraCaptureController.swift:4755`) then `CaptureIdleScheduler.schedule()` (`:4778`); video via
  `DeferredCaptureProcessing.enqueue` (`:480`).

### Retry
- `QRETRY2801`: per-process auto-retry up to `maximumAutoRetryAttempts = 3`
  (`DeferredCaptureProcessing.swift:2534`). `autoRetryFailedJobs()` (`:2542`) loops eligible jobs
  with backoff `2*attempt` seconds. Manual retry via `retryQueueJob` (`:2581`) / UI `Retry` button.

### What happens on…
- **Background:** `schedule()` submits `BGProcessingTaskRequest`; OS runs it only when idle;
  interrupted the moment the user picks the phone back up (header-confirmed, §3).
- **Foreground:** in-flight BG task cancelled; priority recovery re-runs the user-visible pass on
  GPU (`usesSoftwareRendererForPriority` returns `false` only when `.active`, `:444`).
- **Termination:** in-flight `Task`s die; journals on disk are the recovery point. On next launch,
  nothing runs until `.active` (recovery) or the next `.background` BG task — **no relaunch-on-
  completion mechanism** because `BGProcessingTask` can't self-perpetuate a long job.

---

## 2. Bugs & performance issues (ranked)

### P1 — Background work is idle-only; no bridge for the suspend gap
`BGProcessingTask` is terminated when the user resumes the device (SDK header, §3), and there is
**no** `UIApplication.beginBackgroundTask` wrapping the render pipeline when the app is sent to the
background mid-job. The two existing `beginBackgroundTask` calls
(`CameraCaptureController.swift:2288`, `:2321`) cover recording finalization / sensor shutdown only,
not queue rendering. Net: a job in progress when the user swipes away is cancelled and deferred to
"device idle," directly conflicting with goal (b). *Design in §3.*

### P2 — Queue sheet polls the disk every 1 s (main-actor state churn)
`CameraResourceStatusPanel.body.task` loops `refreshQueue()` + `Task.sleep(for: .seconds(1))`
(`ShotGuideCameraView.swift:6688`–`6692`). Each `refreshQueue()` (`:6706`) awaits
`queueSnapshot()` on **both** actors, concatenates, filters `!completed`, and **sorts** the whole
array, then assigns `queueItems` (`@State`). Problems:
- Full disk scan + N JSON decodes **every second** while the sheet is visible, even when idle.
- `queueItems` reassigned wholesale each tick → SwiftUI diffs the `List`; rows are keyed by `id`
  (`CaptureProcessingQueueItem: Identifiable`, `:2833`) so cell identity is stable, but the array
  rebuild + sort + `LabeledContent` recomputation (3 `.filter` passes at `:6630`–`6632`) runs
  unconditionally.
- No equality gate: identical snapshots still trigger a state write and re-render.

### P3 — `journalURLs()` unindexed FS scan on every hot call
`journalURLs(named:)` (`:2606`) does up to 3 levels of `contentsOfDirectory` + `resourceValues`
per call. Callers: `queueSnapshot` (`:2515`), `hasPendingJobs` (`:736`), `processPending` (`:681`,
twice — video + legacy), `autoRetryFailedJobs` (`:2542`), `savePendingOriginals`. During BG runs and
1 Hz UI polling this is O(directories) syscalls repeatedly. `queueSnapshot` additionally
`loadJob(at:)`-decodes **every** journal each call.

### P4 — `queueSnapshot` decodes full job JSON just to render a row
`queueItem(for:)` (`:2520`) needs ~6 fields (capturedAt, originalsSaved flag, stage, reason,
canRetry). It decodes the entire `DeferredCaptureJob` (which embeds the LUT cube and HUD timeline —
potentially large) from disk for each row, each poll. Photo side is the same
(`DeferredPhotoProcessing.swift:1540`).

### P5 — Busy-wait mutex burns CPU under contention
`acquireProcessingSlot` (`:460`) polls `Task.sleep(nanoseconds: 25_000_000)` (25 ms) while busy.
Under a multi-take backlog this wakes 40×/s per waiter. Prefer a continuation/`AsyncSemaphore`-style
wait (the photo actor already models waiters with `waitingTakeIDs` continuations, `:112`).

### P6 — `schedule()` fires two detached `Task`s and can double-submit
`schedule()` (`ShotGuideApp.swift`) spawns one `Task { … startAutoRetry }` and another
`Task { … submit(BGProcessingTaskRequest) }` with no dedup. It's called from many sites
(`:32/:36`, `CameraCaptureController.swift:4487/4778`, both actors' `retryQueueJob`
`:2585`/`:1610`). `submit` replaces a pending request of the same id (header: *"replaces the
previous task request"*), so it's not fatal, but the repeated `hasPendingJobs()` disk scans and
racing auto-retry starts are wasteful and can interleave.

### P7 — Deprecated submit API + swallowed errors
`ShotGuideApp` uses `try BGTaskScheduler.shared.submit(request)`. In `iPhoneOS27.0.sdk`,
`submitTaskRequest:error:` is `API_DEPRECATED(..., ios(13.0, 27.0))` (BGTaskScheduler.h:106) in
favor of `submitTaskRequest:completionHandler:` (`:142`, `NS_SWIFT_ASYNC_NAME(submitTaskRequest(_:))`,
`API_AVAILABLE(ios(27.0))`). Also, the failure is only diagnostics-logged
(`capture_idle_schedule_failed`), so `BGTaskSchedulerErrorCodeNotPermitted` /
`…Unavailable` never surface to the user.

### P8 — Cancellation gaps
- Idle `processPending` re-checks `Task.isCancelled` between jobs (`:685`) but a single long render
  inside `runIdleStage`/`processVideoStages` (`:1817`) is only interrupted at AVFoundation await
  points; there is no explicit cancel propagation into the export writer sessions.
- The BG `expirationHandler` calls `cancelCurrentWork()` which cancels the umbrella `processingTask`,
  but there's no guarantee the AVAssetWriter is torn down before the OS clock runs out.

### P9 — Write amplification risk on checkpoints
`writeJournal` is `.atomic` (temp-file + rename) and re-applies file protection to the **directory**
each write (`:2643`). Checkpoint calls (`saveInputStage` `:2121`, `checkpointGeneratedStage` `:2210`,
`persistPhotoUpdates` `:2373`) each rewrite the whole job JSON (LUT cube included). No per-progress
tick write was found (good), but per-stage full-journal rewrites are heavy given embedded payloads.

---

## 3. Background execution design (SDK-verified)

### API contracts quoted from `iPhoneOS27.0.sdk`

**`BGContinuedProcessingTask` — iOS 26** (`BackgroundTasks.framework/Headers/BGTask.h`):
> `API_AVAILABLE(ios(26.0)) … @interface BGContinuedProcessingTask : BGTask<NSProgressReporting>`
> *"Continued processing tasks will present UI while in progress… **must** report progress via the
> `NSProgressReporting` protocol conformance during runtime and are subject to expiration based on
> changing system conditions and user input. Tasks that appear stalled may be forcibly expired…"*
> Exposes `title`, `subtitle`, and `-updateTitle:subtitle:`.

**`BGContinuedProcessingTaskRequest` — iOS 26** (`BGTaskRequest.h`):
> `- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title subtitle:(NSString *)subtitle;`
> Identifier **must use wildcard notation**: *"the prefix … must at least contain the bundle ID …
> followed by optional semantic context … ending with `.*` … e.g. `com.foo.MyApplication.continuedProcessingTask.*`
> … a submitted identifier would be of the form `com.foo.MyApplication.continuedProcessingTask.HD830D`."*
> `earliestBeginDate` is *"outright ignored … in favor of `NSDate.now`."*
> `@property SubmissionStrategy strategy;` — `…StrategyQueue` (default) queues behind load and is
> *"cancelled when the user removes your app from the app switcher"*; `…StrategyFail` fails fast.
> `@property Resources requiredResources;` — `…ResourcesDefault = 0` (background CPU + network) or
> `…ResourcesGPU (1 << 0)`.

**GPU in background is gated** (`BGTaskRequest.h`, `…ResourcesGPU` doc):
> *"Indicate to the scheduler that the workload will require background GPU utilization. Task
> submissions will be rejected if the submitting app does not have the correct entitlement. Background
> GPU execution is not supported on all devices… if a device is experiencing heavy GPU contention
> backgrounded workloads are not guaranteed runtime."*
> *"Applications must have the `com.apple.developer.background-tasks.continued-processing.gpu`
> entitlement to submit a task request with this resource."*
> Query support at runtime: `BGTaskScheduler.supportedResources` (`BGTaskScheduler.h`,
> `API_AVAILABLE(ios(26.0))`).

**`BGProcessingTask` (existing) is idle-only** (`BGTask.h`):
> *"Processing tasks run only when the device is idle. The system terminates any background
> processing tasks running when the user starts using the device."*

**`beginBackgroundTask` (UIKit)** (`UIApplication.h`):
> `- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithName:(nullable NSString *)taskName
> expirationHandler:(void(^ __nullable NS_SWIFT_UI_ACTOR)(void))handler API_AVAILABLE(ios(7.0));`
> plus `backgroundTimeRemaining` and `- endBackgroundTask:`. This is the short (~30 s) suspend-gap
> assertion — **not** a minutes-long path; use only to finish the current write when going to
> background, then hand off.

**`submit` error codes** (`BGTaskScheduler.h`): `…Unavailable` (BG refresh off / simulator),
`…TooManyPendingTaskRequests` (max 1 refresh + 10 processing), `…NotPermitted` (missing
`UIBackgroundModes` / id not in `BGTaskSchedulerPermittedIdentifiers` / unsupported resources /
user denied), `…ImmediateRunIneligible` (only with `StrategyFail`).

### AVAssetWriter / Metal in background — verdict
- There is **no** general "AVAssetWriter works while suspended" guarantee. Encoding runs only while
  the app has execution time. The supported ways to keep executing are: (1) a
  `BGContinuedProcessingTask` window (CPU by default; GPU only with the entitlement above), or
  (2) a short `beginBackgroundTask` assertion for the suspend gap.
- **Metal/GPU** in the background requires `…ResourcesGPU` + the
  `com.apple.developer.background-tasks.continued-processing.gpu` entitlement, is device-dependent,
  and is not guaranteed under contention. The current app has **neither** the entitlement
  (`ShotGuide.entitlements` holds only iCloud keys) nor any `BGContinuedProcessingTask` usage.
- Practical consequence for this codebase: the **idle** composition processors are already
  software-rendered (`DeferredCaptureProcessing.swift:392`–`398`), and
  `usesSoftwareRendererForPriority()` returns `true` off-`.active` (`:444`). So a continued-processing
  path can run on **CPU/software** without the GPU entitlement — the cheapest route to shipping
  goal (b). Add the GPU entitlement + `.gpu` resource later only if profiling shows the software
  path is too slow.

### Concrete integration (insertion points)

1. **Info.plist** (`ShotGuide/Info.plist`):
   - Add the continued-processing wildcard id to `BGTaskSchedulerPermittedIdentifiers`, e.g.
     `com.taption.shotguide.continued-processing.*` (keep the existing
     `com.taption.shotguide.media-processing`).
   - Add `UIBackgroundModes` entry `continued-processing` alongside `processing` (verify the exact
     string against Apple docs for the shipping Xcode; the header requires the `processing`
     capability for `BGProcessingTask` and a continued-processing capability for the new task).

2. **Entitlements** (`ShotGuide/ShotGuide.entitlements`): only if GPU-in-background is needed —
   add `com.apple.developer.background-tasks.continued-processing.gpu`. Otherwise omit and run CPU.

3. **Register** — `CaptureIdleScheduler.register()` (`ShotGuideApp.swift:52`). Per header,
   `BGContinuedProcessingTask` registrations are **exempt** from the "before launch finishes" rule,
   but registering here alongside the existing id is fine. Register a handler for the wildcard
   prefix that casts to `BGContinuedProcessingTask`, wires `task.expirationHandler`, and drives the
   render while calling `task.updateTitle(_:subtitle:)` + feeding an `NSProgress` (the task
   **requires** `NSProgressReporting`).

4. **Submit at capture time (foreground)** — right where jobs are enqueued and
   `CaptureIdleScheduler.schedule()` is called today: `CameraCaptureController.swift:4778` (photos),
   the video enqueue site, and `DeferredCaptureProcessing.swift:2585` / `DeferredPhotoProcessing.swift:1610`.
   Add a sibling `submitContinuedProcessing(jobID:)` that builds a
   `BGContinuedProcessingTaskRequest(identifier: "com.taption.shotguide.continued-processing.<jobID>",
   title:…, subtitle:…)`, sets `strategy = .queue`, `requiredResources = .default` (or `.gpu` if
   entitled *and* `BGTaskScheduler.supportedResources.contains(.gpu)`), and submits via the new
   `try await BGTaskScheduler.shared.submitTaskRequest(_:)` (§P7). This is the path that satisfies
   *"continue running even if the app is backgrounded"* for **user-initiated** work.

5. **Suspend-gap bridge** — in the `.background`/`.inactive` handling
   (`ShotGuideApp.swift:33`–`36`) or in the actor's `willResignActive` observer
   (`DeferredCaptureProcessing.swift:419`), wrap the *current* in-flight render in
   `UIApplication.beginBackgroundTask(withName:)` and `endBackgroundTask` on completion/expiration,
   so the active AVAssetWriter finalizes instead of being cut at suspension. Keep it short; hand the
   remaining backlog to the continued-processing task.

6. **Progress reporting** — the queue already tracks `activeQueueStage` (`:405`) and per-stage
   checkpoints; bind an `NSProgress` (fraction from stage index / total) to the
   `BGContinuedProcessingTask` and call `updateTitle:subtitle:` at stage boundaries
   (`runPriorityStage` `:757`, `runIdleStage` `:883`). Avoid "stalled" expiry (header warning) by
   advancing progress at every checkpoint.

7. **Expiration handling** — in the continued-task `expirationHandler`, cancel the umbrella task
   (reuse `cancelCurrentWork` semantics), ensure the writer is finalized to a resumable checkpoint
   (`checkpointGeneratedStage` `:2210`), then `setTaskCompletedWithSuccess:` honestly.

8. **Resume on relaunch** — journals already drive recovery, but nothing runs at launch until
   `.active`. Add a launch-time `savePendingOriginals` + resubmit of continued/processing requests
   in `register()`/first `.active` so a terminated mid-job take resubmits itself. The stage
   checkpoints (`reusableCheckpoint` `:2177`, `reusableVideoOutput` `:2224`) already allow resuming
   without redoing completed stages — surface that in the resubmission path.

Keep `BGProcessingTask` as the **idle/opportunistic** fallback for takes the user never returns to.

---

## 4. Foreground prioritization without hurting capture

Goal (c): finish jobs while the app is in use, without degrading capture.

1. **Never render heavy on GPU during active recording.** The capture session owns the GPU. Gate
   the priority (GPU) pass on "not recording": today `usesSoftwareRendererForPriority` keys only on
   `applicationState == .active` (`:444`) — extend it to also force software (or fully pause) while
   `isRecording`. Insertion: the `while` in `acquireProcessingSlot` (`:466`) plus a recording flag
   sourced from `CameraCaptureController`.
2. **QoS.** The idle umbrella runs at `.utility` (`ShotGuideApp.swift`, `processingTask` /
   `autoRetryTask`). Keep idle/composition at `.utility`; run the **foreground priority** pass that
   the user is waiting on at `.userInitiated` in `resumePriorityWhenActive` (`:88`) so the "save my
   last shot" path is snappy, while composition stays low.
3. **Concurrency = 1 heavy op, always.** The `isBusy` mutex (`:460`) already serializes; keep it,
   but replace the 25 ms busy-wait with continuations (§P5) to stop burning cycles that compete with
   capture.
4. **Pause during recording, resume on stop.** Subscribe the actor to recording start/stop (there's
   already a `willResignActive`/`didEnterBackground` observer install at `:419`) and set a
   `renderingPaused` flag that `acquireProcessingSlot` respects, so a queued render yields the GPU
   the instant recording starts and resumes when it ends.
5. **Thermal/memory backoff.** `checkPriorityResources` (`:2405`) and `checkIdleResources` (`:2417`)
   already exist and the UI shows thermal/memory (`:6622`–`6624`); ensure the foreground priority
   pass downshifts to the software renderer (not full stop) under `.serious`+ thermal so capture
   stays smooth while jobs still make progress.

---

## 5. Quick-win checklist (ranked, all read-only proposals)

1. P1/§3: adopt `BGContinuedProcessingTask` for user-initiated queue work (CPU first, GPU later).
2. P2: replace 1 Hz `refreshQueue` poll with an async notification stream + equality gate
   (`ShotGuideCameraView.swift:6688`).
3. P3/P4: build an in-memory job index; render rows from a lightweight `QueueItem` cache, not full
   `loadJob` decodes (`DeferredCaptureProcessing.swift:2606`, `:2515`).
4. P5: continuation-based slot instead of 25 ms busy-wait (`:460`).
5. P7: migrate to `submitTaskRequest(_:)` async API and surface `BGTaskScheduler` errors.
6. §4: gate GPU passes off during active recording; `.userInitiated` for the foreground priority
   pass; pause/resume on record start/stop.
7. P9: coalesce per-stage full-journal rewrites; avoid re-protecting the directory each write.
