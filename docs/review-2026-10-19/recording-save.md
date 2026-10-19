# REVIEW1019A — Recording start/stop/save path (read-only)

Scope: `ShotGuide/CameraCaptureService.swift` (startRecording ~2734, stopRecording 3251, applyVideoAspectCropIfNeeded 3734, validateRecordingTrackReadback 3859, finishRecording/timeouts 8189–8309, reset 924) and `ShotGuide/CameraCaptureController.swift` (startRecording 8711, discardStartedRecording 9085, stopRecording/finalize 9104–10618, scheduleDeferredAspectCrop 12005, saveVideosToPhotoLibrary 11962).
Repo: main, clean at review time. Nothing was built, run, or edited. "CONFIRMED" = code path proven by reading; it does not mean device-reproduced. No performance claim is made anywhere below.

Line numbers are for the clean `main` snapshot.

---

## 1. Confirmed defects (ranked)

### C1 — ASPCDEF1 deferral is inert on the default (save-to-Photos) path; the measured gain does not apply to what ships
- Controller `startRecording` forces `captureSettings.saveToPhotos = false` when it defers the save (8789–8790) but keeps `recordingWantsPhotoLibrarySave = true` (8757). Default `saveToPhotos` is `true` (CameraFeatureModels.swift:2109).
- In the finalize task the branch order is `screenCapture` -> `else if wantsPhotoLibrarySave` (9201) -> dualAspect/multicam -> final `else` (10006). A standard video with Photos save on takes the 9201 branch and calls `captureService.stopRecording(deferPostProcessing: true)` (9278) with `deferAspectCrop` left at `false`. So the full-length crop export still runs inline before staging/enqueue.
- The only call that passes `deferAspectCrop` is at 10016, inside the final `else`. That `else` is reached only when `wantsPhotoLibrarySave == false` (Photos save off, or the UI-test skip at 8756). In it `shouldSaveToPhotos` is always `false` (9162), so the "saves only the cropped file" code in `scheduleDeferredAspectCrop` (12040) is dead in production today.
- Consequence: stop-to-ready numbers measured with the deferral (CROPDEF3) describe the Photos-off / UI-test path. They must not be reported as shipping-path results. Also the new code is exercised in production only for users who turned Photos saving off.
- Verify: log `video_aspect_crop_deferred` on a default install with a 4:3 or 1:1 selection. Expect it absent.

### C2 — Take is deleted when AVFoundation reports an error but the file is valid (`AVErrorRecordingSuccessfullyFinishedKey` ignored)
- `MovieRecordingDelegate.didFinishRecordingTo` forwards `error` blindly (CameraMovieRecordingDelegate.swift:33–35); grep finds no use of `AVErrorRecordingSuccessfullyFinishedKey` anywhere.
- `finishRecording` (Service 8209–8210) turns any error into `.failure`; the stop catch then calls `removeFailedRecording(at: pendingURL)` (3514). Documented AVCaptureFileOutput behaviour: disk-full, max-size/duration, interruption and similar errors arrive together with a playable file and that flag set to true.
- Violates RECSP1015A ("preserve original/recovery data and the real error on finalize failure").
- Trigger frequency on device is unknown, so the severity is data loss on rare-but-real conditions.

### C3 — Unsolicited movie finish mid-recording deletes the file and the controller is never told
- `finishRecording` with no pending stop continuation (Service 8197–8207) calls `removeFailedRecording(recordingURL)`, clears settings, sets `lifecycle = .failed`, and returns. No callback or notification reaches the controller, so `isRecording` stays true and the timer keeps running.
- The user's later stop hits `guard movieOutput.isRecording else { throw notRecording }` (3467). The controller's generic catch sees `backendRecordingStopped == false` and force-stops the whole capture session (10517–10527), then rebuilds via `resumePreview()`.
- Scenario: storage fills at minute N of a long take, or the system ends the output. The whole take (including valid footage up to the stop) is deleted, and the user finds out only on stop with the message "No recording is in progress."

### C4 — Cancelling a pending start (tap while "Starting") surfaces an error and marks reliability "failed"
- Movie branch throws `CaptureError.cancelled` on start cancel (Service 3212, 3217, 3233; `cancelMovieStart` 8263). The controller only treats `CancellationError` as cancellation (9002). `CaptureError.cancelled` falls into the generic `catch` (9041): `publishError(error)` shows "Capture cancelled. Diagnostic ID…", `setCaptureReliabilityFailure`, soak `fail:recording_start` (9050–9059). `CaptureError.cancelled` is not referenced in the controller at all.
- This is the RECSP1015A "cancel start has priority" path, so a normal user action produces an error banner.

### C5 — Cancelled / discarded start leaks a finished (and post-processed) temp take
- `discardStartedRecording` (9085–9101) calls `captureService.stopRecording()` and throws the result away (`_ = try?`). If the camera had already begun recording (cancel arrives after `startRecording` returned, e.g. during the awaits at 8957–8969), the service performs a real stop: readback validation, the inline aspect crop (no `deferAspectCrop`), and for slow-motion `retimedVideoResult` — all on a take that is then discarded. The resulting `NSTemporaryDirectory()/ShotGuide-<uuid>.mov` is never removed, and there is no startup sweeper for these names (only `ShotGuide-Live-` and `ShotGuide-<mode>-` files exist elsewhere).
- Same race when the start-catch itself called `movieOutput.stopRecording()` (3226) and `discardStartedRecording` immediately calls `stopRecording()` while `movieOutput.isRecording` is still true: whichever of `finishRecording` (removes file) or the second stop (returns file, discarded) wins decides leak vs cleanup. SUSPECTED ordering, but the discard-after-real-start leak is CONFIRMED.

### C6 — Readback or crop failure deletes or orphans a finished take (inconsistent per branch)
- Movie branch: readback failure deletes the take (3557). Other branches (horizon-lock/shared video-data 3371–3374, enhanced mic 3406–3409, time-lapse 3452–3465) leave the finished raw file in temp and throw, with no reference kept.
- `applyVideoAspectCropIfNeeded` with `forceLandscape` throws "원본 파일은 유지됩니다" (3743), but the controller never receives the URL (`stagingFiles` is filled only after `stopRecording` returns, 10018), so the "preserved" original is unreachable.
- Controller side: `stageSingleVideoForDeferredSave(source, moveSource: true)` throwing (9283) also leaves the source in temp, unreferenced.
- Net effect against RECSP1015A: the user gets an error and loses access to the footage; behaviour differs by branch for no reason.

### C7 — Default-path crop failure silently saves the uncropped (wrong-aspect) file to Photos
- Non-strict `applyVideoAspectCropIfNeeded` returns the source URL on any export or track failure (3747, 3750, 3757, 3766, 3813, 3827) unless `forceLandscape`. Callers on the default path (movie 3578, horizon 3326, enhanced 3393, time-lapse 3426) use the default `strict: false`, so the take is staged and queued for Photos with only a `video_aspect_crop_failed` diagnostic. This is the exact failure ASPCDEF1's `strict` flag was introduced to prevent, but strict is only used by the dead deferral path (C1).
- Pre-existing behaviour, but it answers the review question "can an uncropped file reach Photos": yes, today, on the default path.

### C8 — Reset during start/stop leaks the partial or finished movie file
- `reset()` (924–969) bumps `recordingLifecycleGeneration` and completes continuations with `.cancelled`, but never removes `recordingURL`; `completeMovieRecording` then nils it (8306–8307). The start catch (3216) and stop catch (3504) both `throw CaptureError.cancelled` on generation mismatch *before* any `removeFailedRecording`. Late `didFinish` is ignored by `finishRecording`'s generation guard (8190). Result: temp file left behind in graph-recovery cases.
- Controller mostly serialises resets behind finalize (12421–12428, shutdown task awaits at 2806–2807), so the exposed window is graph recovery during a pending start (12588–12626). Treat impact as leak only, not footage loss.

---

## 2. Suspected issues (need repro or measurement)

| ID | Where | Scenario | Needed |
|---|---|---|---|
| S1 | Controller 12005–12090 | Deferred crop is a bare unstructured `Task` with no background-task lease (the finalize `defer` at 10175 ends it) and no yield to the next recording. On A13 the next take can start (restart queued, 10611–10614) while a full-length HEVC crop export runs. Conflicts with engineering-rules §4 "background queues yield during recording". If the app is suspended mid-export, nothing resumes it on relaunch (no journal), so the uncropped file stays in temp forever. | Instrument concurrent crop + record on iPhone 11 Pro; no gain claim before measuring |
| S2 | Service 3333–3350, 3525–3598 | Deferral order change: track readback and metadata (`recordingEncoded*`, `recordingPresentation*`, measured fps) describe the **uncropped** file; the cropped output is never decoded/validated (strict only checks export status + file existence). Before deferral the horizon branch validated after the crop. `scheduleDeferredAspectCrop` copies the stale metadata into the final result. | Compare metadata vs cropped file on a 4:3 take |
| S3 | Controller 10307–10311 vs 10476 | With a LUT and a deferred crop, the LUT derivative is rendered from the uncropped 16:9 take (more pixels), then the crop re-encodes the derivative; the native uncropped file is in `nativeVideoURL` but not in `files` of the scheduler, so it is not cleaned. Pipeline order differs from baseline (crop then LUT). | LUT + 4:3 + Photos-off run, inspect temp |
| S4 | Controller 10474–10475 | `recentResult` and the recent thumbnail are published for the uncropped file before the crop completes; any UI affordance reading `recentResult.fileURL` in that window sees the wrong aspect. | UI read of consumers of `recentResult` |
| S5 | Controller 12040–12043 | `saveVideosToPhotoLibrary` has no durable pending journal, unlike `PhotoLibraryImporter.saveVideoToLibrary` (Importer 71–92). If the deferral is ever pointed at the Photos path, auth denial or a failed readback fetch (11995, asset already created) loses or duplicates the take. Currently unreachable (C1). | Only relevant if C1 is fixed by routing Photos through it |
| S6 | Service 3830–3834 | Crop deletes the original before moving the cropped file in; kill between the two calls leaves only `cropped-…` with no reference. Low likelihood. | — |
| S7 | Service 3810–3818 | `export.export()` has no cancellation bridge (`cancelExport()`); a cancelled caller still burns the full export. Also `*HighestQuality` presets choose their own bitrate, which may be below the selected recording bitrate (CRITFL1005 "never reduce user-selected quality"). | Compare source vs cropped bitrate on 4K/high-bitrate takes |
| S8 | Service 3488–3502 | 30 s stop timeout fails the continuation and the catch deletes `pendingURL` (3514) although AVFoundation may still finish a valid file for a long/hot 4K take (same family as C2). | Long take on a hot A13 |
| S9 | Service 3195–3207, 3488–3490 | `movieStartContinuation` / `movieContinuation` are assigned without checking for an existing one. Not reachable through the controller (finalize/start are gated), but a second concurrent service call would orphan the first continuation (hang). Hardening only. | — |
| S10 | Controller 10595–10614 | A queued restart is dropped silently when finalize fails or lifecycle goes inactive (only `soakResult == "pass"` restarts). Acceptable by design but invisible to the user. | UX decision, not a bug fix |

Lifecycle-stuck check: I found no path where the controller's `recordingFinalizeTask`/`recordingStartTask` can stay non-nil forever, since writer finish has a 30 s timeout (HorizonLockRecorder.swift:306), the movie stop has a 30 s timeout, and start has a 10 s timeout. The service `lifecycle` can be left `.failed` or `.processing` after errors but nothing in `startRecording` reads it.

---

## 3. Top 3 refactor candidates

### R1 — One post-stop finalize helper in the service, with a single failure policy
- Extract: `finalizeRecordedFile(rawURL:, settings:, snapshot:, deferAspectCrop:) async throws -> CaptureResult` (new `CameraCaptureService+RecordingFinalize.swift`). It would own: crop (strict/deferred decision), `validateRecordingTrackReadback`, `CaptureResult` construction (replace the five hand-copied initialisers at 3354, 3397, 3437, 3534, 3584–3615 with one builder), optional Photos save, generation guards, and one failure policy that **preserves** the file (move it to a path the controller is told about) instead of deleting some branches (3557, 3514) and leaking others.
- Why safe: the four branches already perform the same sequence (crop, validate, build, save, set lifecycle); differences are only the recorder `finish()` call and two flags (`didApplyFinalAspectCrop`, enhanced `expectsAudio: true`).
- Risk: medium. It touches ordering (validate-before vs after-crop differs between branches today, see S2) and must keep Cinematic's dual-file handling out of the helper.
- Verify: existing `CameraProcessingTests` ASPCDEF1/CRTSAV1005 tests plus new unit tests for each failure injection (readback fail, crop fail, cancel mid-stop) asserting the file survives and is returned in the error; then one device pass per branch on both devices per SIMRUL1003.

### R2 — Controller start-failure cleanup: one reset function plus file-owning discard
- Extract: `resetRecordingSnapshotsAfterStartFailure()` from the two near-identical 20-line blocks (9016–9035 and 9060–9079); make `discardStartedRecording` call a service `discardRecording()` that stops and **deletes** the file without crop/readback/retime (fixes C5), and map `CaptureError.cancelled` to the cancellation branch (fixes C4).
- Why safe: the blocks are textually the same apart from the `isBusy`/error publishing lines that stay in the catch bodies; the new service call is a strict subset of the current stop.
- Risk: low. Service change is additive (new method); controller change replaces duplicated statements.
- Verify: unit/UI test for tap-during-Starting (no `lastError`, no leaked `ShotGuide-*.mov` in temp); log pair `recording_start_cancelled` with absent `camera_error_presented`; device check of restart-queued + cancel.

### R3 — Fold the deferred crop into the existing durable processing job (and decide C1)
- Extract: replace `scheduleDeferredAspectCrop` (12005–12090) with a `cropAspect`/`cropForceLandscape` stage in `DeferredCaptureJob` so the crop runs inside `DeferredCaptureProcessing` (journaled, resumable, already responsible for Photos save, denoise copy, and yielding during recording), and have the `wantsPhotoLibrarySave` branch (9278) pass `deferAspectCrop` through. Keeps `strict: true` semantics (fail = no Photos copy, original preserved with an error).
- Why safe: removes a second, journal-less implementation of crop + Photos save + denoise + cleanup; the queue already persists jobs across suspension (S1).
- Risk: high for behaviour (changes when the crop runs for the shipping path; must prove no uncropped file reaches Photos under queue retry, and that the stop-to-ready gain is real on the default path). Not recommended before C1 is measured.
- Verify: unit tests on the job stage ordering (crop before any `PHAssetCreationRequest`), strict-failure test (no asset created, original retained), iPhone 11 Pro default-path before/after stop-to-ready and next-take start latency, with crop running during a second recording as the worst case.

---

## 4. What I did not read
- `DeferredCaptureProcessing`, `DeferredCaptureJob` and the Photos retry/recovery code behind `saveDualCaptureArtifacts` (11531+), `PendingPhotoLibraryMediaStore`, and `retryPendingDualCapturePhotoSavesIfNeeded`; I did not verify where staged directories are deleted after a successful queue run.
- `MediaTrackReadback.validateMovie` / `MediaTrackGeometryValidator` thresholds (so I do not know which readback failures are likely in practice for C6).
- `BufferedMovieMediaSink`, `HorizonLockEnhancedRecorder`, `EnhancedMicrophoneRecorder`, `TimeLapseRecordingCoordinator` internals beyond the `finish()` of `HorizonLockRecorder` (240–327), and the multi-camera / dual-aspect services (`stopRecording` of `MultiCamCaptureService`, `dualAspectLensService`).
- The screen-recording (PIP+HUD) path, AirPods recording finalisation, Cinematic derivative internals beyond what the stop path shows, and `restoreIdlePreviewConfiguration`.
- Scheduling of `scheduleRecentVideoThumbnail`, UI consumers of `recentResult`, and the unit tests other than ASPCDEF1's (CameraProcessingTests.swift:396).
- `docs/` verification history and the CROPDEF3 device logs; C1 is inferred from code, I did not confirm which path CROPDEF3 exercised.
- No device, build, or test run was performed (read-only review).
