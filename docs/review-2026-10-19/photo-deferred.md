# REVIEW1019A — Still capture and background processing (read-only review)

Branch main (clean). Nothing was built, run, or installed. Every item below comes from reading the code.
Paths are relative to `/Users/u_mo_c/Documents/taption cam`.
CONFIRMED means the code path is proven by reading. The failure's real-world frequency is not measured.
SUSPECTED means it needs a repro or a device log.
Nothing here is a claimed performance gain (docs/engineering-rules.md §4). Performance items are cost-structure findings that need an A13 before/after measurement.

## 1) Confirmed defects, ranked

### C1. Completed photo job directories are never retired (unbounded disk and a lifetime-linear Photos scan)
- `ShotGuide/DeferredPhotoProcessing.swift`: the only `removeItem` on a job directory is `deleteQueueJob` (L1586-1603), which is user initiated. Completion in `saveOutputs` (L1749-1754) only sets `stage = .completed`.
- The video side deletes its journal in `retireCompletedJob` (`DeferredCaptureProcessing.swift:1228`). The photo side has no equivalent.
- Each retained directory holds, for every photo:
  - `originals/` (HEIC, or a 25-75 MB ProRAW DNG);
  - `derivatives/`;
  - `auxiliary/native-input.*` (L408-412, a second full copy of the same bytes whenever `nativeResult.data` equals the payload);
  - depth, matte and calibration files;
  - `paired-video.*` and the processed paired video for Live Photo.
- Failure scenario: a user who shoots a few hundred LUT or Portrait stills accumulates many GB in Application Support. iOS counts this against app storage and does not purge it.
- Related cost: `hasPendingJobs()` (L528-541) handles each `.completed` job through `pendingOutputsAreComplete`. That runs `validPhotoIdentifier`, which does a `PHAsset.fetchAssets` plus `PHAssetResource.assetResources` for every derivative, original and composition of every job (`DeferredPhotoLibraryWriter.swift:159-174`).
- `CaptureIdleScheduler.schedule()` calls `hasPendingJobs()` after every capture and recovery pass (`ShotGuideApp.swift:170-190`, and `CameraCaptureController.swift:5726`).
- So a Photos readback per all-time photo job runs on every schedule, and the actor is occupied while it does.
- The BG-loop consequence is C2.

### C2. A completed job whose Photos asset the user later deletes keeps `hasPendingJobs() == true` forever, and the BGProcessingTask is re-registered in a loop
- `DeferredPhotoProcessing.swift:532-538`: a `.completed` job with a missing Photos asset gives `pendingOutputsAreComplete == false`, so `hasPendingJobs` is true.
- `queueSnapshot()` (L1548) hides completed jobs, and `runQueueJob` returns `true` immediately for completed jobs (L1440).
- Chain in `ShotGuide/ShotGuideApp.swift:89-94` and `:176-190`: `scheduleBackgroundTask` finds a pending job and submits a BGProcessingTask. The task runs `runPending(.background)`, which has nothing to do. It reports success and calls `schedule()` again, which submits again.
- Failure scenario: delete one processed photo from the Photos app. The app is then re-woken by BGProcessing indefinitely, with no work to perform and no way to clear the state short of the user deleting the queue entry, which the UI does not show.
- The same loop is caused by any directory that does not decode. `hasPendingJobs` returns `true` for `try? loadJob == nil` (L531), while `queueSnapshot` returns `[]` for generic errors (L1560-1562). See C3.
- Note: `processPending()` and `processPendingPriority()` for photos have no production callers (only tests). This is why the deleted-asset case does not re-save the photo, but the loop above still happens.

### C3. Failed or interrupted enqueue leaves orphan job directories that are never cleaned and permanently report "pending"
- `enqueueSinglePhoto` (L374-479) and `enqueue(staged:)` (L309-372) create the directory and write `originals/`, `auxiliary/`, `lut/` first, and `manifest.json` last. There is no `do/catch` cleanup. Any throw leaves a directory without a manifest. Throw sources: `persistLUT` (L462), an invalid paired video (L429-440), disk full, or a crash mid-way.
- `loadJob` fails for such a directory. `processPending` (L549-552) and `hasPendingJobs` (L531) treat it as "not complete, pending" forever. `queueSnapshot` skips it, so it is invisible to the user and nothing deletes it. Each orphan can be tens of MB.
- The multi-photo case is partly self-healing, because the fallback `persistMultiPhotoStaging` reuses the same takeID. The single-photo UUID is fresh, so its orphan is never reclaimed.
- The same pattern exists in `PendingPhotoLibraryMediaStore` (`stagePendingPhoto`, Importer L204-246). A crash between the payload write and `pending.json` leaves a directory that `load()` cannot read. `retryPendingPhotoLibraryMedia` logs `photo_library_pending_invalid` on every pass and never removes it (Importer L412-417).

### C4. Single-photo deferred enqueue failure loses the capture (no fallback, unlike multi-photo)
- `ShotGuide/CameraCaptureController.swift:4896-4900`: when `defersPhotoEffects` is true, `request.saveToPhotos = false`, so the native capture is held only in memory.
- Failure path at L4926-4945: `catch { record(...); recentResult = nativeResult; throw error }`. Nothing is written to Photos or to a pending journal.
- The multi-photo path at L5227-5239 does call `persistMultiPhotoStaging` before rethrowing. The single-photo path has no equivalent.
- Failure scenario: low free space or a protection or IO error during `Self.write` (L405-441). The user sees an error and the shot (HEIC or ProRAW, plus Live Photo movie) is gone once `recentResult` is replaced.
- Fix direction (not applied): on enqueue failure call `savePhotoToLibrary` with the native bytes (the Importer already has durable staging).

### C5. Photo post-processing has no "yield while recording" gate; the video path does
- `grep isRecording|CameraProcessingActivity` in `DeferredPhotoProcessing.swift` returns nothing. The only deferral is `heavyWorkIsDeferred()` (L2509-2514), which covers thermal `.critical` and memory `.critical` and applies to composition only (L832).
- `CaptureProcessingQueue.runPending` checks `isRecording` only before dispatching an item (`CaptureProcessingQueue.swift:159`). Once a photo job is running, a record start does not interrupt it.
- Contrast with video: `checkPriorityResources` (`DeferredCaptureProcessing.swift:2605-2615`) and a 200 ms watchdog in the LUT export (L2174-2185) throw `resourceConstrained` when recording starts.
- `schedulePriorityPhotoProcessing` (`CameraCaptureController.swift:5720-5742`) runs `saveOriginals` and then `processPriority` as an inherited-priority `Task`. It uses the GPU `CIContext` whenever the app is active (L2516-2520, `software == false`).
- Failure scenario on an A13: shoot a LUT or Portrait still, then press record within a few seconds. A full-resolution CI render (LUT, portrait mask or blur) and the Photos transaction compete with the recorder for GPU, CPU and memory. This directly contradicts the rule "background queue yields during capture and recording" (§4, L41).
- Whether it causes dropped frames is unmeasured (SUSPECTED impact, CONFIRMED absence of the gate).

### C6. A stale native photo delegate can resolve a later capture's continuation
- `ShotGuide/CameraCaptureService.swift:8291-8298`, `completePhotoCapture`, checks only `photoContinuation != nil`. It does not check which delegate or request is calling.
- The 30 s timeout (`photoCaptureTimedOut`, L8275-8283) clears `photoContinuation` and `photoDelegate`. Because `photoDelegate == nil` at L2104 allows a new capture, the user can shoot again.
- When the old `AVCapturePhotoOutput` request finally finishes, its closure (L2142-2144, `Task { await self?.completePhotoCapture(result) }`) resumes the new capture's continuation with the old photo.
- Failure scenario: a capture stalls past 30 s (for example a deferred-proxy or thermal stall) and the user retries. The second shutter returns the first frame's data, `capturedAt`, and metadata, or returns a failure for a capture that actually succeeded.
- Frequency is low. The path is deterministic once the timeout is hit.
- Fix direction: tag the completion with `delegate === photoDelegate` or a request ID.

### C7. A Live Photo movie error discards the successfully captured still
- `ShotGuide/CameraPhotoCaptureDelegate.swift:144-149` records any movie error in `processingError`.
- `didFinishCaptureFor` (L173-178) then returns `.failure(captureFailed(...))` even though `photoData` is present.
- Failure scenario: the Live movie fails (audio session interruption or a storage hiccup) while the still itself is fine. The user loses the photo.
- The comment on L174 ("error ?? processingError") treats both as fatal. A still-only fallback is the usual expectation.
- Policy decision (this would degrade the Live movie, not image quality), so it needs the owner's call.

### C8. Multi-photo capture discards already-captured sensors when a later phase fails
- `MultiPhotoCaptureService.swift:1602-1637`: the catch block throws `captureError` when `!canFallback`, when `remainingRoles.isEmpty`, or when the delegates failed to drain, so `capturedPhotos` from completed phases is dropped.
- `captureOriginals` never returns a partial `MultiPhotoStagedResult`.
- Failure scenario: a 2+1 plan captures phase 1 and phase 2 throws a non-fallback error such as `captureTimedOut` or `memoryLimitExceeded`. The phase-1 photos exist in memory and are lost.
- The caller then discards them (`CameraCaptureController.swift:5306-5316`). It may be deliberate ("production only accepts exact sets"), but nothing saves the partial data.
- Related: `CapturePhaseCoordinator.receive` completes on the first failed delegate (`MultiPhotoCapturePhaseResult.swift:38-40`). Photos from sensors that already succeeded in the same phase are dropped too.

### C9. Burst gives every frame the same Photos creationDate
- `CameraCaptureService.swift:1976-2004`: one `metadataSnapshot` is built before the loop and passed to all 2-20 saves.
- The Importer uses `metadataSnapshot.capturedAt` as `request.creationDate` (Importer L339).
- All frames therefore get an identical creationDate, so ordering in the Photos library is ambiguous.
- Each frame's dedupe lookup also scans the previous frames in the ±1 s window (see S1).

### C10. Live Photo temp movie is never deleted
- `CameraCaptureService.swift:2110-2112` creates `tmp/ShotGuide-Live-<UUID>.mov`. No code in `ShotGuide/` removes that URL after the importer or deferred queue copies it. The Importer uses `copyItem` (L235) and the deferred path reads it with `Data(contentsOf:)` (L437).
- Result: a copy lives in tmp for the whole app run. At 5-10 MB per Live shot, the rest of the lifetime of the process holds it until iOS purges tmp.

### C11. GPU-vs-software renderer is decided once per job, before the job runs
- `runQueueJob` evaluates `usesSoftwareRendererForPriority()` once (L1453) and passes it down. `processPriority` and the Capture-side priority path do the same (L645).
- If the app is backgrounded mid-job, GPU `CIContext` work is submitted from the background and can fail. The error lands in `processPendingJob`'s catch (L1365-1370), which blocks the job and sets `failures["processing"]`. Auto-retry then consumes its attempts.
- If the app was backgrounded when the job started and returns to the foreground, the whole job stays on the slow software path.
- The block is recoverable (retry), but the first attempt is wasted.

## 2) Suspected issues (need repro or a device log)

S1. Fresh-save dedupe lookup is wasted work.
- `CameraPhotoLibraryImporter.savePendingPhotoLibraryMediaBatch` (L317-324) runs `existingPhotoLibraryIdentifier` on every save, but the file name contains a brand-new UUID (`ShotGuide-Pending-<UUID>`), so it can never match on the first save.
- It enumerates all assets in the ±1 s window and loads each one's resources. If `capturedAt` is nil (not the case after enrichment, but the type allows it), the predicate is nil and it scans the entire library.
- It runs on the Importer actor in the shutter-to-saved path. Only meaningful for retries and relaunch recovery.

S2. Photos duplicate when the commit succeeds but readback fails.
- `DeferredPhotoProcessing.saveOriginals` swallows the batch error (L1268-1272, `catch { batchIdentifiers = [:] }`) and then calls `savePhoto` per item (L1285).
- `DeferredPhotoLibraryWriter.savePhotosBatch` returns an identifier only if `validPhotoIdentifier` reads back the file name (L82-90).
- The scenario: the Photos transaction commits, but the file-name readback fails (limited access, or `originalFilename` rewritten by Photos for some resource types). The identifier is dropped, so the per-item fallback runs `existingPhotoIdentifier`, which is the same file-name check and fails again, and so it creates a second asset.
- Not reproduced. Check on `.photoProxy` and ProRAW resources.

S3. `saveOutputs` returns silently without Photos authorization.
- L1656-1660 sets `stage = .outputsPersisted` and returns without throwing or recording a failure.
- `queueItem.reason` is then nil, so the UI shows "Queued" with Start enabled, and nothing explains why. `processPriority` does throw `photosAuthorizationRequired` (L672-674), so the two paths disagree.

S4. Cancel before the continuation is stored.
- `performNativePhotoCapture` stores `photoContinuation` inside the continuation body (CameraCaptureService.swift:2133). `onCancel` hops to the actor (`Task { await self?.cancelPhotoCapture() }`, L2174-2176), which returns early if `photoContinuation == nil` (L8286).
- If cancellation lands first, the shutter still fires and the caller waits for the 30 s timeout. Timing-dependent.

S5. Pair save reports failure although one asset was saved.
- `CameraPhotoLibraryImporter.savePhotoPairToLibrary` L125-141: the fallback saves the original, then the processed item fails. It throws the second error, the controller surfaces "save failed", and the original is already in Photos. The processed item stays in the pending store and is saved later by recovery, so the user sees an error for something that eventually succeeds.

S6. Pending-media poison pill and non-quarantine.
- `retryPendingPhotoLibraryMedia` (Importer L405-436) retries every pending directory each pass and never marks a permanently failing one as dead. There is no attempt count and no quarantine, so a corrupt payload stays forever, retried on every recovery.

S7. Video journal cost structure.
- `DeferredCaptureJournalStore.writeJournal` (L448-461) rewrites the full job with `.prettyPrinted` JSON. The journal embeds `lutCube` (L346) and `hud.timeline`. It is called from about 40 sites.
- `loadNewJob(withID:)` (`DeferredCaptureProcessing.swift:2919-2922`) decodes every journal under `ShotGuide/` (two directory levels, `journalURLs`) to find one job, and is called many times per stage and by `queueSnapshot`.
- `loadJob` for a relocated journal runs Photos scans (`existingPhotoIdentifier`, L2903-2909) on every load. The relocated copy is never persisted by `loadJob`, so it repeats until some other `writeJournal` happens.
- Unmeasured. On an A13 with several queued jobs this is the likely place for CPU spikes on queue open. Needs a timing log.

S8. Processing slot is non-preemptive and polled.
- `acquireProcessingSlot` (L161-171) busy-waits with 25 ms sleeps. A priority request (post-recording LUT) waits for the entire idle composition that holds `isBusy`. Only `priorityWaiterCount` blocks new idle starts; nothing cancels running idle work.
- The 25 ms poll also wakes the process during recording.

S9. Backoff sleeps inside the serialized queue slot.
- `DeferredPhotoProcessing.runQueueJob` (L1445) and `DeferredCaptureProcessing.runQueueJob` (L2774) sleep for the retry delay while `CaptureProcessingQueue` holds `busy`. A user pressing Start waits out the backoff (`acquire` polls every 50 ms).

S10. Auto-retry counters reset every launch.
- `autoRetryAttempts` is in memory only (comment at `DeferredCaptureProcessing.swift:2808`). A permanently failing job is retried 3 times on every app launch. Each attempt burns the backoff plus a full pipeline run.

S11. `queue.sync` on the cooperative pool.
- `MultiPhotoCaptureService.swift:1545` calls `queue.sync { userFocusedRoles }` from async code. It blocks a Swift-concurrency thread whenever the serial queue is busy, for example during `startRunning`.

S12. Synchronous decode/resize/level work before `captureOriginals` returns.
- L1692-1720 runs `resizedPhotoData` (full decode plus CGContext) and `horizonLevelled` (re-encode) for each sensor before returning to the caller, so the "preview restore" time includes them.
- `retainedBytes` counts the originals only. The resized copy is uncounted, so the 128 MB budget (L425) is not the true peak.

S13. `processStagedOriginals` uses `Task.detached` (L1773) so cancellation of the caller does not stop derivative processing.

S14. LUT renderer decodes twice when a quality context is present.
- `CameraPhotoLUTRenderer.swift:76-82` builds a `CIImage` from the data for `resolve`, then `CameraEncodedImageProcessor.process` decodes the same bytes again. A `CIContext` is also created per call in `SensorRAWReviewRenderer.render` (L34) and per matte in the delegate (`auxiliaryImageData`, L213).

## 3) Top 3 refactor candidates in this scope

### R1. Photo job lifecycle and retention policy (fixes C1, C2, C3)
- What: add a platform-neutral policy type next to the existing `Packages/CameraContracts/Sources/CameraContracts/DeferredPhotoFailurePolicy.swift` and `DeferredPhotoFilePolicy.swift`. Name it `DeferredPhotoJobLifecyclePolicy`. It decides, from a manifest summary plus a Photos readback result:
  - `retire` (completed and verified);
  - `keepUnresolvedWithoutPending` (completed but the asset is gone, so do not report pending);
  - `quarantineOrphan` (no manifest and older than N minutes).
- `DeferredPhotoJobStore` gets one `retire(_:)` and one `sweepOrphans()` call. `hasPendingJobs` stops using Photos readback for completed jobs.
- Why safe: the policy is pure and testable. Retirement only runs after the same completeness checks that mark `.completed` today (`localArtifactsAreComplete && photoLibraryOutputsAreComplete && originalsAreComplete`, L1743-1754), so no live job is touched. Keep `deleteQueueJob` as is.
- Risk: medium. Deleting originals is irreversible. For processed-only publication the retained local original may be the only copy, so a retention rule (for example keep N days or until Photos readback is stable) must be an owner decision, and may require a UI-neutral setting default.
- Verify: extend `ShotGuideTests/DeferredPhotoJobStoreTests.swift` and `DeferredPhotoProcessingTests.swift` (temp-dir store): completed job retired, asset-deleted job not pending, orphan swept after threshold, in-flight job untouched. Then an A13 device check: storage delta over a 50-shot run, and `hasPendingJobs` duration before and after.

### R2. Extract the "yield while recording / resource gate" into one shared gate used by photo and video (fixes C5, C11, part of S8)
- What: the video side already has `checkPriorityResources` plus the 200 ms watchdog. Move the pure decision into `ShotGuideCameraKit/Sources/DeviceHealthKit` (it already holds `MediaProcessingResourcePlan`, `DeviceHealthPolicy`). The app target wraps `CameraProcessingActivity.isRecording`, thermal, memory pressure and app state into one `ProcessingGate` value. `DeferredPhotoProcessing.process(...)` checks it at stage boundaries (before `renderer.processSinglePhoto`, before each asset in `processMultiPhoto`, before `saveOutputs`) and re-reads the renderer choice (GPU vs software) per stage instead of per job.
- Why safe: it only pauses or reorders work. It does not change output format, resolution or quality, which fits CRITFL1005. Jobs are already checkpointed per stage, so a pause is resumable by the existing `.priorityRecovery` run on `recordingDidFinish`.
- Risk: medium. A new throw path (`resourceConstrained`) must not mark the job `.blocked`. Photo `processPendingJob` currently blocks on any error (L1365-1370), so it needs the same "waiting" classification the video queue has (`DeferredCaptureProcessing.swift:2729`).
- Verify: unit tests with an injected gate (recording on mid-job, job stops at the next boundary, stage is not `.blocked`, resumes after the gate opens). Then A13 recording with one LUT still queued, comparing dropped frames and p95 preview latency before and after (rules §4, L34). Do not report this as a performance gain without those numbers.

### R3. Split the 5300-line `MultiPhotoCaptureService` capture/staging half into `MultiPhotoModeRuntime` files (supports C8, S11, S12)
- What: `MultiPhotoCaptureService.swift` already has sibling files for `CapturePhaseCoordinator`, `SubmissionGate`, `OperationState` and `GraphReadiness`. Extract, in this order:
  - (a) `captureOriginals` (L1458-1760) plus `capturePhase` (L4802-4955) into `MultiPhotoCaptureService+Originals.swift`;
  - (b) the byte-level staging (`resizedPhotoData`, `horizonLevelled`, L506-561) into a pure `MultiPhotoStagedPhotoEncoder` that can run off the async path;
  - (c) the fallback/replan logic (L1602-1678 and `planWithCompletedPhases`) into `MultiPhotoModeKit` next to `MultiPhotoHardwareBudgetPolicy` and `MultiPhotoCapturePriorityPolicy`, as a function from (error, plan, captured roles) to `retry(plan)` or `fail(keeping: partial)`.
- Why safe: it is a move with no behavior change when done as separate commits. The extracted policy becomes unit-testable on the host with no camera.
- Risk: low to medium. The queue-confined mutable state (`activeDelegates`, `configuredOutputs`) must stay in the class, so extensions in the same module are safer than new types. Do not touch preview-cycling code in the same change (rules cap structural changes at 10 responsibilities per request, §11).
- Verify: existing `MultiPhotoModeRuntime` tests; add a host test for the fallback decision table, including the partial-result case; one A13 multi-photo capture log comparison (`capture_originals_complete` bytes and `phase_prepare_ready` timings unchanged).

Smaller cleanup worth doing with R1: `DeferredPhotoProcessing.processPending`, `processPendingPriority`, `savePendingOriginals()`, `autoRetryFailedJobs` and `retryQueueJob` have no production callers. Only tests call them, so the tests exercise a path production does not use. Production runs `runQueueJob` to `processPendingJob`. Remove or fold them so tests cover the real path.

## 4) What I did not read
- `MultiPhotoCaptureService.swift` lines not covered below, about 3,800 of 5,306. Read: L1-165, 425-560, 640-960, 1105-1210, 1425-1830, 2040-2280, 3400-3440, 3535-3560, 3845-3900, 4700-5306. Not read: preview cycling (L2279-4300), focus/exposure state machines, orientation/rotation resolution, input/output configuration (`configure*`), hardware budget avoidance, composition inside `processStagedOriginals` (L1830-2040), `finishMultiPhotoProcessing`'s non-Photos path. Continuations in the unread region were only grep-checked (`resume` counts), not traced.
- `DeferredPhotoProcessing.swift` L1479-1543 (acceptance-only long-run readback), L1900-2035 (legacy migration body), L2175-2430 (Live Photo remux/metadata helpers), and the `savePhoto` wrappers beyond the writer.
- `DeferredCaptureProcessing.swift` video render stages L1403-2060 and L2230-2440 (audio, PiP, dual-aspect, HUD, LUT stages, `reusableCheckpoint`). Only the queue, slot, journal, save and resource-gate parts were read.
- `CameraCaptureController.swift` outside L4890-5330 and L5720-5760 (the rest of `schedulePriorityPhotoProcessing`, `finishMultiPhotoProcessing`, `persistMultiPhotoStaging`).
- `CameraCaptureService.swift` outside L1780-2200 and L8050-8300.
- `BackgroundCompositionCoordinator.swift`, `CaptureIdleScheduler` internals beyond `ShotGuideApp.swift:40-192`, `DeviceHealthKit`, and `CameraProcessingActivity` beyond its definition.
- All tests (`ShotGuideTests/`); nothing was run, and no device or artifact was read.
