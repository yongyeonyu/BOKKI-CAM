# REVIEW1019A — multicam correctness and app/package structure (read-only)

Repo: `/Users/u_mo_c/Documents/taption cam`, branch main, HEAD ca810b2 (clean). Nothing was edited, built, run, or installed. Line numbers are against HEAD.

Terms: CONFIRMED means I read the code path end to end. SUSPECTED means the code reads wrong but I could not prove the trigger or the platform behaviour by reading alone. Nothing here was reproduced on a device.

Abbreviations:
- COORD = `ShotGuideCameraKit/Sources/MultiCameraRuntime/DualCaptureRecordingCoordinator.swift`
- MCS = `ShotGuide/MultiCamCaptureService.swift`
- DALS = `ShotGuide/DualAspectLensCaptureService.swift`
- CTRL = `ShotGuide/CameraCaptureController.swift`
- CCS = `ShotGuide/CameraCaptureService.swift`

---

## 1) Confirmed defects (ranked by user impact)

### C1. A single rejected video append kills the whole take, and nothing tells the UI until stop. CONFIRMED
- COORD:1199-1213: any `.rejected(reason)` from `appendVideoSample` sets `startupError`. Rejection reasons include `input_not_ready` (COORD:1241), which is ordinary encoder back-pressure.
- After that, `appendVideo` returns false forever (COORD:213) and `appendAudio` returns `.ignored` forever (COORD:272).
- `finish()` then throws `startupError` (COORD:407-411) after cancelling the writers.
- The coordinator has no public failure accessor. `MultiCamCaptureService` never reads `startupError` or any equivalent, and the only recorder queries it makes are `backPressureRate()` and `audioBackPressureRate()` (MCS:1087, 2045-2057). So:
  - the recording UI keeps counting while the preview continues and the recorder drops every frame;
  - the user learns of the failure only on stop, after losing the whole take (see C6 for why the take is unrecoverable from the app flow).
- This conflicts with the stated policy that back-pressure is "observed only" at noncritical pressure (`engineering-rules.md` §4, CRITFL1005). COORD:1214 and 1593 observe a back-pressure rate, but the rate can never be non-zero past the first drop because the first drop is fatal. The `.dropVideoFrames` adaptation (COORD:1158) is also unreachable in practice.
- Only the writer's real error is lost: `appendVideoSample` records the string `sample_buffer_append_failed` and never reads `writer.error` or `writer.status` (COORD:1253-1259).
- Fix direction: tolerate `input_not_ready` as a counted drop. Treat only `writer.status == .failed` as fatal. Expose a `failure` accessor so the service can stop early and surface the real `AVAssetWriter.error`.

### C2. Segment rotation blocks the video path for up to 5 s while holding the writer lock. CONFIRMED
- `rotateSegmentIfNeeded` runs inside `appendVideoConcurrently` with `writerLock` held (COORD:1099-1114). It calls `finishWriting` and blocks on a `DispatchSemaphore` with a 5 s timeout (COORD:1362-1366).
- Audio for that side blocks on the same `writerLock` (`appendConcurrently`, COORD:2012).
- The caller is `MultiCameraRecordingFrameQueue`'s serial FIFO. When the FIFO is full or the pool is exhausted, it falls back to `queue.sync` on the camera callback thread (`MultiCameraRecordingFrameQueue.swift:57-59`). `alwaysDiscardsLateVideoFrames` is false while recording (MCS:1710-1711). So a slow rotation stalls capture callbacks, and the pool starves.
- That is the "video freezes while audio continues" shape: audio routes use separate queues and the other side's audio is not blocked.
- Interaction with `finish()`: the video drain timeout is also 5 s (COORD:396). A rotation that takes about 5 s causes `multicam_video_append_drain_timed_out` and the take is cancelled.
- Trigger is rare (storage-pressure segment adaptation only, COORD:1608), but the failure is severe.

### C3. `finish()` snapshots writers and segment URLs before draining in-flight appends. A rotation in flight makes the snapshot stale. CONFIRMED by code path, rare trigger
- `finish()` captures `writers`, `frontVideoInput`, and `frontSegmentURLs` under the lock at COORD:365-391, then awaits the drain (COORD:396).
- `appendVideoConcurrently` decides `shouldRotate` at COORD:1102-1107. `rotateSegmentIfNeeded` never re-checks `didFinish` (COORD:1295-1425).
- If `finish()` runs between those two points, the rotation completes after the snapshot:
  - the old writer is already completed, but it is still in `writers` and is finished again;
  - the new segment writer and its URL are absent from the snapshot, so the tail segment is never finished or merged;
  - that writer is left in `.writing` with a partial file;
  - `markAsFinished` is called twice on the old inputs (COORD:413-414).
- Fix direction: re-check `didFinish` under the lock at the top of the rotation, and take the snapshot after the drain.

### C4. Unlocked reads of rotating audio inputs, so audio can be appended to a finished input. CONFIRMED race, consequence SUSPECTED
- `appendAudioSampleConcurrently` reads `frontAudioInput` and `backAudioInput` with no lock (COORD:1026, 1035). The lock is held only for `frontSegmentStart`, `backSegmentStart`, and `commonStart` (COORD:1023). Rotation reassigns these properties under `lock` (COORD:1385, 1394).
- `appendConcurrently` then waits for `writerLock`, which rotation holds. After rotation it appends to the stale, already `markAsFinished` input (COORD:2023).
- `isReadyForMoreMediaData` is evaluated first, so it probably short-circuits to false and the sample is dropped (counted as audio back-pressure). Whether AVFoundation raises an NSException here, I could not confirm by reading.
- Either way this is a Swift data race.
- Fix direction: resolve the input under `writerLock` inside the same critical section.

### C5. Literal `(side)` in user-visible error text. CONFIRMED
- COORD:1665, 1683, 1697, 1701, 1783, 1806, 1872, 1880 use `"(side) ..."` where `\(side)` was intended. The user sees "(side) 세그먼트 …". Compare COORD:1898+, which interpolate correctly.

### C6. A successfully finalized take is discarded on some paths. CONFIRMED in service. Caller impact SUSPECTED
- MCS:1012: `stop()` does `_ = try await stopRecording()`. A recording that finalizes cleanly during teardown is thrown away. Files stay in `ShotGuide/DualCaptures/Take-*`, but nothing returns them to the save flow. Whether the controller always calls `stopRecording` first, I did not trace.
- MCS:1973-1980: when the stabilization tail times out, the service builds `durableTake` and writes the manifest, then throws `CaptureError.captureFailed`. That error carries no take, so the files are orphaned from the Photos path while the message says "preserved".
- DALS:253-262: in the non-deferred path, if `videoProcessor.process` throws, the freshly recorded raw originals (`recording.frontVideoURL` and `backVideoURL`) are not returned. `recordingMetadataSnapshot` is also left set (only reset at DALS:242 and 262).
- COORD:1895-1994: `alignMovieAudioToVideo` is a polish step, but any failure in it throws out of `finish()` and fails a take whose movies are valid.

### C7. Korean user-visible strings (all user-facing text should be English). CONFIRMED
- `CaptureError.captureFailed` renders as `"Capture failed: \(message)"` (`CameraFeatureModels.swift:2416`), so the user sees mixed Korean and English.
- Counts of lines containing Korean string literals:

| File | Lines | Notes |
|---|---|---|
| COORD | 40 | All error text, via `captureErrorFactory`; lines 367, 375, 399, 418, 467, 475, 601, 820, 839, 855, 877, 891-898, 1212, 1301, 1324, 1343, 1365, 1369, 1496, 1509, 1515, 1644, 1665-1880, 1898-1992 |
| MCS | 29 | See below |
| DALS | 9 | `reason(for:)` at 379-388 and 405 |
| CCS | 47 | Not reviewed in detail |
| CTRL | 42 | Not reviewed in detail |
| `AudioCompanionMovieProcessor.swift` | 42 | Not reviewed in detail |
| `EnhancedMicrophoneRecorder.swift` | 33 | Not reviewed in detail |
| `MultiPhotoCaptureService.swift` | 28 | Not reviewed in detail |
| `MediaTrackReadback.swift` | 23 | Not reviewed in detail |

- 44 Swift files in total contain Korean string literals.
- MCS Korean sites: 375, 389-414, 482, 487, 498, 576, 604, 673, 681, 1188, 1296, 2019, 2114-2123, 2335, 2338, 2805, 3078, 3460-3466.
- MCS:487 is a mixed Korean/English string that tells the user to pick "HW only".

### C8. Other silent or lossy error handling. CONFIRMED
- COORD:2023: the audio append result is only counted. A failed writer (`status == .failed`, `writer.error`) is never recorded and never fatal. Video has fatal handling (C1) and audio has none, so the policy is inconsistent.
- COORD:962-967: the pre-start audio flush appends up to 6 s (1,024 buffers) in a burst with `isReadyForMoreMediaData` checks. Early audio can be silently dropped (`appendLocked`, COORD:1057-1069). This is SUSPECTED for real devices.

---

## 2) Suspected issues

- **S1. 4K frame-queue pool capacity on A13.** SUSPECTED. `MultiCameraRecordingFrameQueue` sizes its pool as `clamp(physicalMemory/32, 96..384MB) / frameBytes`, minimum 4 (`MultiCameraRecordingFrameQueue.swift:29-30, 107`). On a 4 GB iPhone 11 Pro the budget is about 128 MB. 4K 10-bit 4:2:0 is about 25 MB per frame, so about 5 buffers against `maximumQueuedFrames = 12`. Pool exhaustion then forces the blocking `queue.sync` fallback (C2 mechanism) on every overloaded frame. Per-frame full-frame memcpy of two 4K streams also costs CPU on A13 (the stated performance goal, `engineering-rules.md` §4). Needs an iPhone 11 Pro measurement: `ordered_pressure_drains` and `pool_capacity` in `videoProcessingReadback`.
- **S2. Merge fallback re-encodes at `AVAssetExportPresetHighestQuality`.** COORD:1868-1877 runs when segments differ in format or the passthrough export fails. It re-encodes minutes of video on-device, which can change bitrate, HDR, and colour (CRITFL1005). Trigger is limited to the segment-adaptation path.
- **S3. Blocking calls inside the `MultiCamCaptureService` actor.** SUSPECTED. `session.startRunning()` / `stopRunning()` and `frontQueue.sync {}` / `backQueue.sync {}` (MCS:610-612, 1021-1025) run on a cooperative-pool thread. `stopRecording` (MCS:1871-1873) also syncs three queues. That can stall other actor work and violates the "no `startRunning`/`stopRunning` off a dedicated queue" spirit of §4. Not measured.
- **S4. Stale state when `startRecording` is cancelled late.** SUSPECTED. MCS:1459-1460 assigns `horizonRecorders` and `horizonOutputStates` before the cancellation check at 1562-1566. The throw cancels the recorders but leaves the dictionaries populated. The take directory from `makeTakeDirectory` (MCS:1318) is also not removed. Low impact.
- **S5. `MultiCameraScreenRecording.finish` readback failure.** SUSPECTED. MultiCameraScreenRecording.swift:92-118: if the movie has no video track or the requested audio track is missing, it throws while the file is "preserved" with no result returned. The caller has no handle on the file. Same shape as C6. I did not trace the caller.
- **S6. MCOPT82901 selected vs applied reporting.** SUSPECTED. SW+HW is applied implicitly in two places:
  - CTRL:2348 (`dualPreviewProcessingMode` returns `.softwareAndHardware` when `recordingUsesScreenCapture`);
  - CTRL:3218-3228 (Horizon Lock forces SW+HW and restores the previous mode afterwards).
  - Both are commented as deliberate (PIPSC1015A). The service-side diagnostics (`multicam_start_requested` at MCS:479, `multicam_session_started` at MCS:696) log the `processingMode` the service received. Whether the screen-capture override reaches the service config, and whether "selected / applied / unsupported reason" are recorded separately as the rule requires, I did not verify.
- **S7. Pre-start frame retention.** Only the last frame per side is kept before the writers start (`pendingVideoLimit = 1`, COORD:87), and start waits up to 0.75 s for audio (COORD:591). A slow audio route delays the first recorded frame. This is intended, but it should be measured on iPhone 11 Pro.

---

## 3) Structure

### Measurements

| File | Lines | Note |
|---|---|---|
| CTRL | 15,960 | One `@MainActor` class from line 561 to 14,080, about 13,520 lines. 213 `private` stored properties. About 380 functions. |
| CCS | 8,702 | One actor from line 52. |
| `MultiPhotoCaptureService.swift` (package) | 5,306 | |
| `ShotGuideCameraView.swift` | 4,386 | |
| `CameraPreview.swift` | 4,317 | |
| MCS | 3,492 | |
| COORD | 2,168 | |

- CTRL grew 15,821 -> 15,834 -> 15,843 -> 15,852 -> 15,960 across the last five commits that touched it. The latest, dcbf169, added 108 lines. This breaks the rule in `engineering-rules.md` §5 that a file over 10k lines must not grow.
- MCS grew 3,472 -> 3,480 -> 3,492 over the last three commits.
- CTRL already has only two extension blocks in its own file (14,589 and 15,648) and one extension file (`CameraMultiPhotoCapturePriority.swift`, 16 lines).
- About 1,370 lines of acceptance and probe harness (CTRL:14,589-15,960) ship inside the production controller.

### Duplication between app target and packages (verified by reading bodies)

| # | Duplicate | Where | Verdict |
|---|---|---|---|
| D1 | `maximumAspectCrop` | `CameraFeatureModels.swift:972-996` vs `DualAspectRuntimeContracts.swift:62-87` | Line-for-line identical logic on parallel types (`CaptureVideoResolution` vs `DualAspectCaptureResolution`). DALS:318-334 maps between them. |
| D2 | `captureContract` | `DualCaptureModels.swift:583-614` vs `MultiCameraModeRuntimeContracts.swift:284-315` | Identical bodies. The only production caller is the app copy (MCS:1343). The package copy has no caller. |
| D3 | `thermalStateName` | CTRL:3052, `CameraDiagnostics.swift:337` and 866, `MultiPhotoCaptureService.swift:4205` | 4 copies of the same 5-case switch. |
| D4 | `makeTakeDirectory` / `ShotGuide/DualCaptures` | MCS:3481, DALS:410, CTRL:11437, CTRL:13440 | Identical logic repeated 3 times, with the same path string repeated again at CTRL:13440. |
| D5 | `mapRuntimeError` | MCS:3453, DALS:392 | Same shape for two parallel runtime error enums. Korean text only in the unsupported-case mapping. |
| D6 | Parallel type hierarchies | `DualCaptureModels.swift` (614 lines) plus `DualCaptureConfigurationMapping.swift` (115 lines) mirror `MultiCameraModeRuntimeContracts.swift` (543 lines): `DualCaptureVideoConfiguration` vs `MultiCameraCaptureConfiguration`, `DualCaptureAppliedVideoConfiguration` vs `MultiCameraAppliedConfiguration`, `DualCaptureStreamCapability` vs `MultiCameraStreamCapability`, `DualCaptureCapabilityReport` vs `MultiCameraCapabilityReport`, `DualCaptureVideoOption(sSnapshot)` vs `MultiCameraVideoOption(sSnapshot)`. | Structural duplication bridged by `multiCameraRuntimeValue` converters. Too large for one request. |
| D7 | Movie readback validators | MCS:2105-2296 vs CCS:3859-3995 | Not identical, but both wrap `MediaTrackReadback` plus a frame-decode check with separate error text. |
| D8 | `shortestDegrees` | `HorizonLockFrameProcessor.swift:1096` vs `HorizonLockMotionRuntime.swift:225` | Two different implementations of the same function. Not a literal copy, but behaviour can diverge. |
| D9 | `normalizedMask` | `CameraProcessing.swift:1046`, `PortraitLightingRenderer.swift:291`, `CameraMaskCompositor.swift:71` | 3 differing implementations. Separate behaviours (cover vs fit, contrast), so merging needs care. |
| D10 | Thin pass-through wrappers | `DeferredPhotoJobStore.swift:390`, `DeferredPhotoProcessing.swift:2084`, `DeferredCaptureProcessing.swift:2913`, `DeferredCaptureJournalStore.swift:598` | Already forward to `DeferredPhotoFilePolicy` / `DeferredCaptureJournalPathPolicy`. Not a logic duplicate, just forwarding cruft. |

### Refactor candidates (ranked: value over risk; at most 8)

Common rules for CTRL extension moves: stored properties cannot live in extensions, so they stay in the class. Because the class's members are `private` (213 stored), each move needs the used `private` members widened to internal (or `private(set)` setters opened). The compiler lists exactly which. Do one move per commit.

**R1. Move the acceptance/probe harness out of CTRL.** Lowest risk, largest line count.
- Move CTRL:14,589-15,647 (`extension CameraCaptureController { startPerformanceProbeIfRequested }`, one ~1,000-line function) and CTRL:15,648-15,960 (`runActionHighMotionComparisonProbe`), including the `private final class ActionHighMotionSampleCapture` at 15,588-15,646.
- Destination: new `ShotGuide/CameraCaptureController+PerformanceProbe.swift` (both extensions plus the helper class). Net effect on CTRL: -1,372 lines.
- Why safe: all of it is already in `extension CameraCaptureController`, so no class-body change. It is opt-in only (`CameraPerformanceProbe.enabled`). External callers are `ShotGuideCameraView.swift:1211, 2491` and `CTRL:14956`.
- Access changes (I counted by matching names against the probe body, so confirm with the compiler): `performanceTask` (private var, CTRL:1256), `recordingEpoch` (private var, CTRL:1377), `performanceReadbackValue` (`private(set)`, CTRL:1255; assigned from the probe), `dualAspectLensService` (1268), `multiCamService` (1267), `horizonLockPreflightTask` (1291), `appliedPreviewFrameDeliveryPolicy` (1373). The `private(set)` reads (`isRecording`, `capability`, `recentResult`, `accessState`, etc.) are already readable.
- Risk: low.
- Verify: a device-target compile with and without `SHOTGUIDE_RECORDING_ACCEPTANCE` (the #if block at CTRL:14,593-14,605), plus `ShotGuideTests/CameraRecordingRepeatProbeTests.swift`.

**R2. Move top-level types out of CTRL.** Zero behavioural change.
- CTRL:70-559 (the types before the class, notably `CameraLaunchJournal` 176-276 and `PendingDualCapturePhotoSave` 277-549) -> `CameraLaunchRecovery.swift` and `PendingDualCaptureModels.swift`.
- CTRL:14,081-14,411 (`StoredMultiPhotoStagingManifest`, the `private` `RecoveredMultiPhotoJob`, `MultiPhotoLibrarySaveSummary`, `RecentPhotoLibrarySync`, `RideCoordinate`, `RideLocationSnapshot`) -> `MultiPhotoStagingModels.swift` and `RideLocationModels.swift`.
- CTRL:14,412-14,588 (`CameraLevelMonitor`, independent `ObservableObject`) -> `CameraLevelMonitor.swift`.
- About 1,000 lines. Private types become internal (`fileprivate` is no longer enough once split).
- Risk: very low.
- Verify: build, then `ShotGuideTests/DeferredCaptureJournalStoreTests` and `ProcessingStateRefactorTests`.

**R3. Move static settings persistence out of CTRL.**
- Ranges: CTRL:13,488-13,516 (default-key helpers and `loadSensorRotations`/`loadMultiPhotoResolutions`), 13,617-13,886 (`loadSettings`, `saveSettings`) and 13,888-14,018 (mode/format memory, dual preview configuration load and save). About 420 lines, all `static` with an injected `defaults` parameter, already unit-tested.
- Destination: `ShotGuide/CameraCaptureController+SettingsPersistence.swift` as `extension CameraCaptureController { static ... }`. These types (`ShotGuideCaptureSettings`, etc.) live in app files, so they cannot go to a package today.
- Access changes: remove `private` on the statics called from the class initializer and `applySettings`. `shouldPersistCapturePreferences` (CTRL:562) stays and is already internal-visible to tests.
- Risk: low.
- Verify: `ShotGuideTests/SoakPreferenceIsolationTests`, `CameraModeSettingsStoreTests`, `CameraFeatureModelsTests`.

**R4. Consolidate small duplicates (D1-D5, D10), 5 responsibility units.**
- D1: make the app `CaptureVideoResolution.maximumAspectCrop` forward to the package, or collapse the two resolution types. Package side is `DualAspectRuntimeContracts.swift:62-87`.
- D2: delete one of the two `captureContract` copies. The package copy is unused; keep one in `MultiCameraModeRuntime` and have `DualCaptureModels.swift:583` forward.
- D3: put one `ProcessInfo.ThermalState` name helper in `CameraCore` (or `DeviceHealthKit`) and delete 3 copies.
- D4: add one `DualCaptureTakeStorage.makeTakeDirectory()` in `MultiCameraRuntime` for MCS:3481, DALS:410, CTRL:11437 and CTRL:13440.
- D10: delete the forwarding wrappers.
- Risk: low.
- Verify: `ShotGuideTests/CameraFeatureModelsTests` (it calls `captureContract` at line 3390), `DualAspectModeRuntimeTests`, `MultiCameraModeRuntimeTests`, `DeferredPhotoFailurePolicyTests` (per `development-validation.md:473`).

**R5. Move Dual Aspect handling out of CTRL.**
- Ranges: CTRL:4,275-4,625 (`updateDualAspectPreviewConfiguration` through `setDualActivePane`, about 350 lines) plus 13,090-13,210 (`dualAspectPaneRotation`, `setDualAspectPaneRotation`, `dualAspectAppliedStatus`, `dualAspectSensorRole`).
- Destination: `CameraCaptureController+DualAspect.swift`. `nonisolated static func sharedDualAspectSourceResolution` (CTRL:~4,490) and `dualAspectVideoOptions` are pure, so they can go to `DualAspectModeRuntime` once D1 is done.
- Access changes: the members touched are `dualAspectLensService`, `dualAspectPreviewConfiguration`, `dualAspectLensSupport` and the setters used by these functions.
- Risk: medium. These paths are on the hot path of mode switching.
- Verify: `ShotGuideTests/MultiCamRotationTests`, `CameraFeatureModelsTests` and the `DualAspectModeRuntimeTests` package tests. A device UI check of Dual Aspect lens, orientation and resolution changes is also needed.

**R6. Move Photos-library persistence out of CTRL.**
- (a) CTRL:10,871-11,436: `saveMultiPhotoToPhotoLibrary` (about 215 lines) through `persistMultiPhotoManifest` / `makeMultiPhotoThumbnails`. Mostly `PHPhotoLibrary` and file IO. Destination: `CameraCaptureController+MultiPhotoLibrary.swift`, or better a `MultiPhotoLibraryWriter` type beside `DeferredPhotoLibraryWriter.swift` (which already has a similar `existingPhotoIdentifier(filename:capturedAt:pairedFilename:)`).
- (b) CTRL:11,437-12,195: `dualCaptureStagingRoot`, pending-save persist/load, `saveDualCaptureArtifacts`, `processPendingDualAspectProcessing`, `savePendingDualCaptureArtifacts`, `saveMediaArtifactsToPhotoLibrary`, `scheduleDeferredAspectCrop`, `removeCaptureStaging`. About 760 lines. This pairs with the R2 types. `scheduleDeferredAspectCrop` was just changed in dcbf169 (crop-deferral), so do it after that area settles.
- Both are separate units. Most functions are `private` and several are `static` or `nonisolated`, so access widening is straightforward. Several touch controller state (`isBusy`, `recentResult`, journal arrays).
- Risk: medium (Photos side effects and recovery journals).
- Verify: `ShotGuideTests/DeferredPhotoLibraryWriterTests`, `DeferredCaptureProcessingTests`, `DeferredCaptureJournalStoreTests`, `MultiPhotoCaptureOwnershipTests`, and a device Photos readback.

**R7. Split MCS into extension files.**
- MCS:2,735-3,428 (`applyVideoConfiguration` about 490 lines and `applySharedDeviceVideoConfiguration` about 200 lines) -> `MultiCamCaptureService+VideoConfiguration.swift`.
- MCS:2,105-2,296 (`validateTrackReadback`, `validateVideoFrameDecode`, `trackReadbackFailureFields`) -> `MultiCamCaptureService+Readback.swift`, as a step toward one shared validator with CCS:3859-3995 (D7).
- Requires widening `private` members of the actor (`graph`, `requestedVideoConfiguration`, `formatPlanCache`, and similar).
- Risk: medium (actor-isolated state).
- Verify: `ShotGuideTests/MultiCamRotationTests`, `ShotGuideCameraKit/Tests/MultiCameraModeRuntimeTests/*`, `MultiCameraRuntimeTests/MultiCamCaptureRecorderTests`, then both devices.

**R8. Split the recording lifecycle in CTRL (highest risk, last).**
- CTRL:8,711-9,085 (`startRecording`) and 9,104-10,620 (`stopRecording`, one function of about 1,516 lines). No functional boundary can be moved until `stopRecording` is cut into named steps (finalize, save, thumbnail, dual artifacts).
- Do the decomposition inside the class first, then move to `CameraCaptureController+RecordingLifecycle.swift`.
- This touches RECSP1015A behaviour (start and stop gating), so measure button state, first frame, file finalization and Photos completion before and after.
- Risk: high.
- Verify: `RecordingStartTaskCoordinatorTests`, `RecordingFinalizationTaskCoordinatorTests`, `CaptureLifecycleTaskCoordinatorTests`, and a device recording on iPhone 11 Pro and iPhone 18 Pro Max.

Next wave (not in the 8): CCS photo-capture pipeline (CCS:1779-2690, about 910 lines), CCS horizon-lock support (CCS:1356-1725 and 7253-7440), CCS format/zoom math (CCS:6375-6880, about 500 lines, mostly pure functions of `AVCaptureDevice` facts; some already forward to `VideoModeFormatSelectionPolicy`). D6 (parallel type hierarchies) should be its own request.

---

## 4) What I did not read

- CTRL: only the structure (function list, ranges, declarations) and the specific ranges quoted above. The bodies of `startRecording` / `stopRecording`, the probe function, and most of the file were not read.
- CCS: structure and the validation helpers at 3859-3995 and 95-110 only.
- `DualAspectCaptureRuntime.swift` (1,434 lines): not read. It also constructs a `DualCaptureRecordingCoordinator` (line 582) and likely shares C1-C4.
- `MultiCameraCaptureGraphRuntime.swift`, `RealtimeHardwareVideoEncoder.swift`, `RealtimeMultiCameraPiPRecorder.swift`, `HorizonLockRecorder.swift`: not read.
- MCS lines 125-452 (horizon setup, preview connections, capability report), 1078-1254, 2297-2735, and the bodies of 2735-3428 were skimmed or skipped.
- COORD lines 2065-2168 (`videoSettings`, `videoTransform`, audio settings) were not read.
- Tests were not read or run. I confirmed only that coordinator tests exist (`MultiCamCaptureRecorderTests`, 7 test functions, plus the app-side `CameraProcessingTests`, `RealtimePiPRecordingTests` and `EnhancedMicrophoneRecorderTests` constructing the coordinator). I did not check whether any covers rotation-versus-finish (C3) or `input_not_ready` handling (C1).
- No device logs were read, so nothing here is a measured runtime result. The defects are code-reading findings.
- Only a name-based duplicate scan (function names of 14+ characters, ~52 collisions) was done. Near-duplicates under different names were not searched.
