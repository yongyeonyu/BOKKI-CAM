# Multi-camera recording + HUD audit (NIGHT1016A) — READ-ONLY

Repo: `/Users/u_mo_c/Documents/taption cam` @ main `dfcd345` (+ uncommitted edits in `CameraCaptureController.swift` / `CameraCaptureService.swift`, neither touched by this audit).
Scope: dual capture, PiP, dual aspect, multi photo, ride/dashboard HUD burn-in. Target: iPhone 11 Pro (A13, 3.95 GB RAM), cross-check iPhone 18 Pro Max.
Rules applied: AGENTS.md, `docs/engineering-rules.md` §3/§4 (CRITFL1005, dual/PiP bitrate-planner rule, RECSP1015A), `docs/shotguide-session-protocol.md`, MCOPT82901 (HW only default; SW+HW only if explicitly chosen).
Method: static read of code + SDK headers (`iPhoneOS27.0.sdk`) + JSONL logs. No build, no device, no repo edit. This is the only file written.

Legend: **CONFIRMED** = code and/or log evidence read directly. **INFERRED** = reasoned from evidence, not proven. **UNVERIFIED** = Apple-API or runtime fact I could not verify from the SDK headers/logs. "Looks right in code" is never treated as "works on device".

---------------------------------------------------------------------------------------------------

## 0. Evidence base (logs actually read)

Logs: `/private/tmp/SG2801-devlogs/PRVNO1015A/camera-r6.jsonl` (iPhone12,3 = 11 Pro, 2026-10-13 20:01Z → 10-15 13:15Z, builds 22–27, 30,572 rows) and `.../iphone18/camera18.jsonl` (iPhone19,7, 10-11 → 10-15, builds 20–26, 31,263 rows). Older per-bug copies (`MCFRZ1015A/11-camera-r1.jsonl`) used only for the b22 take. Rows are de-duplicated across the cumulative r2..r6 copies. Only technical fields were read.

### 0.1 Thermal / pressure distribution (`runtime_resource_state_refreshed`)
| Device | n | nominal | fair | serious | critical | low-power | memory pressure |
|---|---|---|---|---|---|---|---|
| 11 Pro (r6) | 260 | 33 (12.7%) | 74 (28.5%) | **153 (58.8%)** | 0 | never | always normal |
| 18 Pro Max | 41 | 37 | 2 | 2 | 0 | never | always normal |

`multicam_resource_decision` (governor output): 102 on 11 Pro + 3 on 18, **every one** `tier=maximum, reasons="", safe_finish=false`, including while the 11 Pro was `serious`. That is what CRITFL1005 asks for (no non-critical reduction) but it also means the governor gave zero signal during the broken take in §0.3. No critical thermal, no memory warning, no `AVCaptureSession` interruption reason 5 (system pressure) exists anywhere in the logs. Interruption reasons seen: 11 Pro reason 1 (background) ×7, reason 3 (device in use by another client) ×24; 18: 1 ×12, 3 ×16. **Behaviour at critical/shutdown has never been observed on a device.**

### 0.2 Multi-camera session cost on 11 Pro (r6, `multicam_session_started`, 91 starts)
| front/back res @fps | stabilization (requested, active mode) | hardwareCost | systemPressureCost | starts |
|---|---|---|---|---|
| 3840x2160 @30 both | automatic, 1 | **1.0** | 0.696 | **85 (93%)** |
| 3840x2160 @30 both | off, 0 | 0.5408 | 0.5906 | 2 |
| 1920x1080 @30 both | cinematicExtended, 3 | 0.5 | 0.283 | 4 |

The default `requested_resolution: automatic` on the 11 Pro resolves to 4K+4K at hardwareCost exactly 1.0 in 85/91 starts. Same sensor format ids (`format-38/42-3840x2160-30.0`) cost 0.5408 with stabilization off and 1.0 with automatic stabilization. A value of exactly `1.0` in 85/85 sessions is suspicious (possible saturation/clamp) — UNVERIFIED; treat it as "at or above the ceiling".

### 0.3 Every multi-camera recording found in the logs (de-duplicated)
| UTC | device/build | res | sink | frames F/B | key evidence |
|---|---|---|---|---|---|
| 10-09 03:09 ×2 | 11 Pro b18 | 1080p | direct | 60/60, 59/60 | clean |
| 10-11 11:55 | **18** b20 | 4K+4K | direct | 353/352 | clean, cb max 8.8 ms (only 4K dual take on 18) |
| 10-13 14:05 | 11 Pro b22 | 1080p | direct | 92/93 | clean |
| 10-13 14:09 ×4 | 11 Pro b22 | 1080p | direct | 40–42 | `ordered_pressure_drains` 42–45 == `copy_failures` 42–45 == nearly all callbacks (owned-copy path failed for every frame, cb max 44–49 ms) — not seen in b25 |
| **10-13 16:16** | 11 Pro b22 | **4K+4K** | direct+realtime PiP | **6/5 over ~7 s** | thermal **nominal**; video delivery stopped after 6 frames; `multicam_stabilization_tail_drained boundary_reached=false drain=6.10 s` → `multicam_stabilization_tail_timeout` → stop threw; PiP `rendered_frames=0` |
| **10-14 15:47** | 11 Pro b23 | **4K+4K** | direct+realtime PiP | 357/356 over **29.6 s** | thermal **serious**; see C1 |
| 10-15 07:07 | 11 Pro b25 | 1080p | direct | 61/62 | `before_segment_start=60` (pre-MCTIM1015A epoch bug; take 2.03 s of 3 s) |
| 10-15 09:44 | 11 Pro b25 | 1080p | direct | 92/91 | clean, 3.07 s (MCTIM1015A fix visible); audio first PTS 1.036 s after video epoch |

Result: on the 11 Pro, **2 of 2 recordings at 4K+4K / hardwareCost 1.0 failed** (one stalled after 6 frames, one lost ~14.6 s), **0 of 9** 1080p recordings failed. No successful realtime PiP take exists in any log (§C4). No ReplayKit PiP+HUD take (`multicam_screen_recording_*`) exists in any log. Single `multicam_session_start_failed` (b27, 11 Pro, 10-15 12:51Z) analysed in M1.

---------------------------------------------------------------------------------------------------

## 1. CRITICAL

### C1 — Writer start runs inside the capture-callback chain under the coordinator-wide lock; a 15.4 s stall dropped video and audio and still saved as success  (CONFIRMED log + code; blocking call INFERRED)
**Code**
- `ShotGuideCameraKit/Sources/MultiCameraRuntime/DualCaptureRecordingCoordinator.swift:211-256` `appendVideo` takes `lock` and, while `!didStart`, calls `startIfReadyLocked()` at :253 **before unlocking**. Audio does the same at :267-320 (call at :317).
- `startIfReadyLocked` :584-982 (all under `lock`): `AVAssetWriter` ×2 (:621-622), `AVAssetWriterInput` creation, up to 3 WAV writers (:864-882), `startWriting()` ×5 (:890-900), `startSession` (:913-915), then flush of pending samples.
- Callers: front/back video run on `.userInteractive` queues through `MultiCameraRecordingFrameQueue.queue` (`MultiCameraSampleBufferDelegate.swift:248`, `processVideo` :298); audio runs on 3 default-QoS queues (`MultiCameraCaptureGraphRuntime.swift:541`) and calls `recorder.appendAudio` directly (`MultiCameraSampleBufferDelegate.swift:270`) which blocks on the same `lock`.
- `MultiCameraRecordingFrameQueue.swift:33-60`: when the FIFO (12 frames) or pool (9 × 4K frames on A13) is exhausted, `submit` falls back to `queue.sync { process(source) }` (:56-59) — i.e. the **AVCapture callback thread itself blocks** until the stuck consumer returns. `alwaysDiscardsLateVideoFrames = false` during recording (`ShotGuide/MultiCamCaptureService.swift:1710-1711`), so AVFoundation queues frames and then drops them with out-of-buffers.

**Evidence (11 Pro b23, 2026-10-14 15:47Z, 4K+4K HEVC 27.37 Mbps/stream, thermal serious, PiP requested)**
- `multicam_encoding_bitrate_plan` logged at host 1022280.8927 (inside `startIfReadyLocked`); `multicam_writer_ready_epoch` logged at **1022296.1815**: `initialization_seconds = 15.356`. All five writer start calls sit between those two log lines.
- `multicam_recording_owned_queue_drained`: `front_arrival_gap_max_ms=15062.98`, `back_arrival_gap_max_ms=15086.17`, `front_callback_max_ms=15061.59`, `back_ordered_pressure_drains=84`, `back_copy_failures=84`, `front_ordered_pressure_drains=47`, `front_pts_gap_max_ms=14600.77`.
- `multicam_audio_input_gap` ×3 routes: `gap_seconds` 13.11 / 13.09 / 13.06 s right after writer ready; `multicam_audio_stem_boundary_aligned`: unused-route WAV `original_duration_seconds=16.491` vs `expected_video_end_seconds=29.628` → ~13.1 s of audio never captured.
- `multicam_recording_finished`: `video_append_attempts=901`, `video_append_failures=input_not_ready=188`, frames 357/356 for a 29.6 s take (≈ 12 s of video). `multicam_recording_readback_deferred`: `delivered_frames=903 dropped_frames=200`.
- The take was then saved normally (`video_originals_saved`) with no user-visible warning.
- Matches the user report logged as MCFRZ1015A ("mid-take freeze"); that entry marked the cause unconfirmed — this is the first log-backed cause.

**Consequence (paid product):** a ~13–15 s hole in both camera tracks and in all three microphone routes at the start of a take, silently saved as a successful recording, on the headline device, in the default 4K configuration. This also breaks CRITFL1005's "do not process failures as success".

**Which call blocks is INFERRED**: most likely `AVAssetWriter.startWriting()` creating the HEVC hardware-encoder sessions while the app already holds the realtime PiP VT session (`RealtimeMultiCameraPiPRecorder.swift:193-195`, created *before* the coordinator starts its writers) — three concurrent hardware HEVC sessions on A13. The 15 s figure itself is proven; the culprit call is not.

**Minimal fix**
1. Never hold `lock` across writer construction. Move start to a dedicated serial `writerStartQueue`; the callbacks only enqueue (bounded) and return.
2. Pre-warm: create writers + inputs + `startWriting()` when the user taps record (format is known from the active format; `sourceFormatHint` accepts the format description) and only `startSession(atSourceTime:)` when the first aligned samples exist.
3. Keep a rolling audio pre-roll ring (≥ 3 s, per route) from the always-on waveform delegate so an unavoidable start latency loses nothing.
4. Remove `queue.sync` from the AVCapture callback (replace with bounded drop-with-counter + `degraded` flag in the manifest) — see C2 for the policy.
5. Gate: if a take had gap > 100 ms in any track, set `take.quality = degraded`, show a user-visible banner, and record it in `sync.json`.

**Verify (11 Pro):** §6 procedure A. Pass = `multicam_writer_ready_epoch.initialization_seconds < 0.5`, `*_arrival_gap_max_ms < 100`, `*_ordered_pressure_drains = 0`, 0 `multicam_audio_input_gap` after writer start, saved-file PTS continuity (AVAssetReader frame scan) with no gap > 2 frame periods, at nominal **and** after a 10-minute heat soak to `serious`.

---

### C2 — One transient `isReadyForMoreMediaData == false` aborts the whole take at stop and leaves an unplayable movie; no failure surfaced during recording  (CONFIRMED code; device consequence INFERRED — change is newer than every log with this regime)
**Code**
- `DualCaptureRecordingCoordinator.swift:1241` `guard input.isReadyForMoreMediaData else { return .rejected("input_not_ready") }`.
- :1199-1213 (added by commit `096f078`, build 24, "RVWAP1015A"): any `.rejected` sets `startupError`.
- :213-216: once `startupError != nil` every later `appendVideo` returns false (silent).
- :407-411 `finish()`: `appendError` → `RecordingWriterFinishOwner.cancelPreservingOutput` on all writers → `throw`. `cancelPreservingOutput` (`CameraHardwareKit/RecordingWriterFinishOwner.swift:13-18`, `CameraCore/CaptureCallbackDeadline.swift:25-30`) only **hard-links** the unfinished file to `*.unfinished-<UUID>.mov`, then `cancelWriting()`.
- No public API exposes `startupError` during recording (public surface: `appendVideo/appendAudio/stopAcceptingSamples/requestCaptureStop/finish/backPressureRate`); grep shows no consumer. The UI timer keeps counting.
- A QuickTime file written without `movieFragmentInterval` has its `moov` atom only at `finishWriting` (see H1/SDK `AVAssetWriter.h:279-286`), so the "preserved" hard link is not openable by AVFoundation (not tested; UNVERIFIED that no tool can salvage it).

**Evidence:** on the 4K 11 Pro take (b23, pre-`096f078`) `input_not_ready` occurred **188 times in 901 appends** (20.9%). The SDK header (`AVAssetWriterInput.h:151`) says `readyForMoreMediaData` goes NO "only when the input cannot process media samples as quickly as they are being provided" and "the client may need to drop samples" — i.e. it is an expected transient under A13 load, not a fatal error. With HEAD code that same take would have been rejected at the first not-ready frame and lost entirely, whereas b23 saved 12 s of video + partial audio.

**Consequence:** on any thermally stressed or storage-stalled take, the user records for minutes, taps stop, gets an error, and has no playable file. For a paid camera this is the worst outcome (worse than a dropped frame).

**Minimal fix:** treat not-ready as back-pressure, not failure: bounded per-input pending queue (reuse the owned-frame FIFO) + 2 ms retry (as `RealtimeMultiCameraPiPRecorder.drainCompressedVideo` already does), count drops, mark take `degraded`; set `startupError` only when `writer.status == .failed` or the not-ready condition lasts > N s (suggest 5 s). Surface `recorder.failure` to the controller (callback or polled property) so the UI can stop early with a finalised file instead of at the end. Combine with H1.

**Verify:** host test with a blocked `AVAssetWriterInput` (pattern already in `ShotGuideTests/MultiCameraRecordingFrameQueueTests.swift:47` "BlockedWriter") asserting the take finishes playable with the dropped-frame count in the manifest; device procedure A with the heat soak.

---

### C3 — "Automatic" resolution selects 4K+4K at hardwareCost 1.0 on A13 with zero headroom; 2/2 such recordings failed  (CONFIRMED selection + logs; causation INFERRED, n=2)
**Code**
- `MultiCameraModes/MultiCameraResourceCostPolicy.swift:2-17`: accepted iff `hardwareCost <= 1` and `systemPressureCost <= 1`.
- `MultiCameraModeRuntime/MultiCameraIndependentFormatPolicy.swift:20-48` ranks candidate pairs by pixel count (largest first) and returns the first one that is "accepted"; `MultiCameraIndependentFormatScanner.swift:94-100` stops at the first accepted pair. No margin, no thermal/sustained-load input, no device-class guard.
- `ShotGuide/MultiCamCaptureService.swift:347-451` (`capabilityReport`) uses the same ≤1 test; `DualCaptureSupportPolicy.evaluate` likewise.
- Stabilization requested as `automatic` (active mode 1; present in the logs since b22, and made always-on by commit `6468ba9` "enable automatic EIS for build 27") coincides with the 4K pair costing 1.0 instead of 0.5408 with stabilization off (§0.2; INFERRED that the stabilization-capable format choice raises the cost, the format ids logged are identical).

**Evidence:** §0.2 (85/91 starts at 1.0), §0.3 (b22 nominal: 6 frames then delivery stopped; b23 serious: 15 s stall). SDK (`AVCaptureSession.h:629-646`, `:823-837`): `hardwareCost > 1.0` ⇒ cannot run; `AVCaptureDevice.Format.isMultiCamSupported` ⇒ "known to run sustainably" (`AVCaptureDevice.h:3747-3752`) — yet the logged takes at those exact formats did not run sustainably with recording encoders attached. The cost estimate covers the capture graph only; it does not include 2× 4K HEVC writers + PiP encoder + owned-copy memcpy (M3).

**Consequence:** the default 11 Pro dual configuration is the one with the highest observed failure rate. CRITFL1005 forbids silently lowering a *selected* quality, but `requested_resolution=automatic` is not a user-selected quality: it is the app's choice, so choosing the highest **sustainable** pair is within the rule.

**Minimal fix:** for `automatic` only, (a) reject candidate pairs with `hardwareCost > 0.85` or `systemPressureCost > 0.85` (the repo already uses 0.85 as a "headroom" threshold in `MediaProcessingResourcePolicy.swift:~22`), (b) prefer a pair whose cost leaves headroom even if pixel count is lower, (c) log `selection_reason`. Explicit user selections stay untouched and can warn ("no hardware headroom, recording may drop frames"). Document this in `docs/engineering-rules.md` §4 as an exception clarifying CRITFL1005.

**Verify:** §6 procedure A at 4K+4K explicit vs automatic after the change; compare C1 metrics at equal thermal start state; record `multicam_session_started.hardware_cost`.

---------------------------------------------------------------------------------------------------

## 2. HIGH

### H1 — No crash/kill/jetsam recovery of a partially recorded multi-camera take  (CONFIRMED code)
- `grep movieFragmentInterval|initialMovieFragmentInterval` over `ShotGuide`, `ShotGuideCameraKit/Sources`, `Packages` → **0 hits**. SDK `AVAssetWriter.h:279-286`: with fragments "a partially written asset whose writing is unexpectedly interrupted can be successfully opened and played"; default is no fragments.
- Takes live in `Application Support/ShotGuide/DualCaptures/Take-<UUID>/` (`MultiCamCaptureService.swift:3481-3491`) as `front.segment-0000.mov`/`back.segment-0000.mov` (`DualCaptureRecordingCoordinator.swift:1544-1548`) + WAV stems. The only journal (`photo-library-pending.json`, `CameraCaptureController.swift:11392-11445`, `loadPendingDualCapturePhotoSaves` :11376+) is written **after** `stopRecording` returned a take; the loader ignores directories without it. There is no launch-time scan of `Take-*` for orphans, and `.unfinished-*` links are never cleaned.
- During recording (b23) available memory was 1.47 GB of 3.95 GB (`runtime_resource_state_refreshed` 15:47:58Z) with three 4K encoders, owned-copy pools (≈ 9 × 12.4 MB × 2) and PiP queues (64 MB budget) — jetsam is plausible (INFERRED; no jetsam event in the logs).
- Related: `recording_finalization_background_time_expired` seen on 18/b20 (10-11 13:21Z) and again in later copies; the expiration handler at `CameraCaptureController.swift:2570-2576` **only logs** and does not call `endBackgroundTask`. The SDK header (`UIApplication.h:141-143`) does not state the consequence; Apple's documentation requires ending the task in the handler (UNVERIFIED here), otherwise the process may be terminated mid-finalise.

**Consequence:** any crash/force-quit/jetsam/phone death during a take loses 100% of the take, however long; orphan folders accumulate until storage is full.
**Minimal fix:** `movieFragmentInterval = 2–5 s` on front/back/PiP writers (check A13 write-throughput cost and that the passthrough merge and `alignMovieAudioToVideo` still work with fragmented sources — UNVERIFIED); write `take-active.json` (urls, start PTS, config) at record start; launch-time recovery that reopens fragmented movies, finalises into a playable copy, journals them; end the background task in the expiration handler (finish what is finishable, mark the rest recoverable).
**Verify:** new test flag needed (none exists): record 20 s of 4K dual, `xcrun devicectl device process terminate` mid-take, relaunch, expect a recovered playable take ≥ 15 s with audio. Also `kill -9`-equivalent via jetsam test harness; background during finalise on a 5-minute take.

### H2 — PiP + HUD is implemented as a ReplayKit whole-app screen recording; it ignores "Save Originals Only", discards sensor originals, forces software preview, and has no device evidence  (CONFIRMED code; device behaviour UNVERIFIED)
- `ShotGuideCameraKit/Sources/CameraCore/AppScreenRecordingCoordinator.swift:6-9`: `usesSystemRecording = isMultiCameraVideo && pictureInPicture && hudEnabled`. Call site `CameraCaptureController.swift:8717-8721` passes only `rideHUDEnabled`; `rideHUDDerivedOutput == .originalsOnly` (`CameraCore/RideHUDRecordingOutputPolicy.swift:2-4`) is **not** consulted, so "Save Originals Only" with HUD on still takes the screen path.
- `MultiCameraScreenRecording.swift` (`start` ~:62-95, `finish` ~:97-150): `capture_region=whole_application`, `camera_movie_writers=0`, `nativeOriginalPreserved=false`, `qualityControl=system_screen_recording`; omni/per-mic WAV and SW-depth/regional-LUT are refused with an error (`:66-76`). Output resolution/FPS/codec are ReplayKit's, not the selected 4K/60. `RPScreenRecorder.startRecording/stopRecording(withOutput:)` is deprecated in the iOS 27 SDK per the repo's own note (`test.md` PIPSC1015A) — re-verify before iOS 27 becomes the floor.
- `CameraCaptureController.swift:2298-2303`: `softwarePreviewSelected: recordingUsesScreenCapture || …` forces software preview frames during this path although the user is in HW-only — conflicts with MCOPT82901 ("SW + HW only when explicitly selected; record requested/applied/unsupported reason separately"). No diagnostic records that override.
- Consequence for HUD burn: because `usesScreenCapture` is true whenever HUD is on for dual PiP, `recordingCompositionSession` is nil (`:8725-8734`), so the realtime Metal+VideoToolbox PiP path **never receives a HUD style** — the HUD branch in `RealtimeMultiCameraPiPRecorder.swift:603-619` (5 Hz cached overlay) is dead code for `dualCapture` today. HUD burn for non-PiP dual layouts happens only in the deferred post-stop pipeline (`RideHUDVideoProcessor.process` → `AVAssetExportSession(AVAssetExportPresetHEVCHighestQuality)`, `RideHUDVideoProcessor.swift:197-253`).
- Zero ReplayKit PiP takes exist in any log (grep `multicam_screen_recording` → 0), and the repeat probe (`CameraRecordingRepeatProbe.swift:288-289`) enables HUD by default for `dualCapture`, so its default PiP run would hit the system consent dialog and then fail its own `compositionRequested == "true"` check (`:739`) — INFERRED, not run.

**Consequence:** the headline "HUD burned into the video" produces a screen-resolution movie of the app UI with no sensor originals, can contradict the user's originals-only choice, has an iOS-27 deprecation risk, and cannot be verified by the existing benchmark. Whether this meets "composited at recording frame rate with no preview/record delay and instant save" is unknown: ReplayKit encodes out-of-process, the app does not control or measure its cost.
**Minimal fix / decision needed (owner):** (1) at minimum honour `originalsOnly` in the policy call; (2) record `softwarePreviewForced=screen_capture` in diagnostics; (3) either measure the ReplayKit path (below) or restore the native route for HUD: render HUD once at 5 Hz into a small `CIImage` (already implemented) and composite on the Metal PiP path, with HUD optional in non-PiP layouts via a second VT session.
**Verify:** §6 procedure C.

### H3 — Realtime PiP derivative cannot run at 4K on A13 and is not counted against the encoder budget  (CONFIRMED arithmetic + logs)
- Byte budget `RealtimeMultiCameraPiPRecorder.swift:177-181`: `min(192 MB, max(64 MB, physicalMemory/64))` = **64 MB (67,108,864)** on the 11 Pro (log `callback_byte_budget`). A 4K 420 frame is 3840×2160×1.5 = 12.44 MB, so at most **5 frames** (both sides together) can be in flight (log `peak_retained_video_bytes=62,251,200` = exactly 5 frames). `enqueueCallback` (:281-294) sets `storedFailure="writer_backpressure"` as soon as the 6th arrives, permanently abandoning the derivative for that take (originals preserved; deferred composition follows).
- Both 4K attempts (b22 nominal, b23 serious): `rendered_frames=0, encoded_frames=0`. No successful realtime PiP take exists.
- Encoder concurrency: dual originals use 2 hardware HEVC `AVAssetWriter` sessions; realtime PiP adds a 3rd `VTCompressionSession` with `RequireHardwareAcceleratedVideoEncoder` (`RealtimeHardwareVideoEncoder.swift:34-48`); Horizon Lock adds 2 more `HorizonLockRecorder` writers (`MultiCamCaptureService.swift:1440`, PiP is refused when Horizon is on). The app's own resource model says `maximum_concurrent_encoders = 2` on the 11 Pro (log; `DeviceHealthKit.swift:386-399`, `min(2, hardwareEncoderCount)`), but `maximumConcurrentEncoders` is read **only** by the export planner (`MediaProcessingResourcePolicy.swift:29`); live recording admission ignores it. Real A13 hardware-session limits are not documented — UNVERIFIED.
- Post-stop deferred PiP+HUD composition uses the CI **software** renderer by design (`DeferredCaptureProcessing.swift:69-71`, `pip_compositor_first_render_started software=true`, first frame 291 ms, 4K export 10.0 s for the b23 take) — acceptable in background (no GPU allowed) but not "instant".
**Minimal fix:** size the PiP budget in frames (≥ 12 per side regardless of resolution) not bytes, reuse the already-owned copies (`MultiCameraRecordingFrameQueue` frames) instead of retaining AVFoundation buffers, count PiP's VT session in an admission check (originals first: if admission fails, defer the derivative rather than risk the originals — this is already the fallback behaviour).
**Verify:** §6 procedure B (realtime PiP without HUD) at 1080p and 4K: expect `rendered_frames == encoded_frames ≈ fps × duration`.

### H4 — Stop path waits 6 s for a "stabilization tail" that can never arrive after an interruption/stall, then throws after finalising: the finished take is not journaled and never reaches Photos  (CONFIRMED for the stall case; interruption case INFERRED)
- `MultiCamCaptureService.swift:1833-1859` loops up to 6 s for `captureStopBoundaryReached` (both sensors must deliver a frame ≥ stop PTS), breaking only on critical thermal/memory — not on `session.isInterrupted`/`!session.isRunning`.
- :1973-1980 throws `captureFailed("The stabilized capture tail did not arrive within 6 seconds…")` **after** `recorder.finish()` and `manifest.writeSidecar` succeeded. The controller catch (`CameraCaptureController.swift:10401-10420`) publishes the error and logs `recording_staging_preserved_after_failure`; no journal is written (journal only in the success path), so the finished, valid originals sit in `DualCaptures/Take-*` unreachable (see H1).
- Log: b22 11 Pro 10-13 16:16:43Z `multicam_stabilization_tail_timeout` (the 6-frame take of §0.3). Interruption-triggered stop: `CameraCaptureController.swift:~12130-12141` calls `stopRecording` on `AVCaptureSession.wasInterruptedNotification`; during an interruption no frames are delivered, so the 6 s wait is guaranteed to time out (INFERRED).
**Minimal fix:** skip/shorten the wait when the session is interrupted or not running; on tail timeout still journal and save the finalised originals (flag `tail_incomplete`) instead of throwing.
**Verify:** background the app mid-take (4K dual) and hand-lock the device; expect a playable saved take + one `degraded` flag, no 6 s dead time, no thrown error.

### H5 — No free-space gate before or during a multi-camera take  (CONFIRMED code)
- Free space is only read for diagnostics (`CameraDiagnostics.swift:221`). `-ShotGuideUITestMinimumFreeBytes` exists **only** in the test probe (`CameraRecordingRepeatProbe.swift`), not in production. `DualCaptureStorageBudget` models write *throughput*, not capacity.
- Budget: 4K dual ≈ 55 Mbps video (6.9 MB/s) + 2×AAC + up to 3×24-bit/48 kHz WAV (~0.43 MB/s) + optional PiP file + hard-link/merge copies + deferred composition output → ~0.45 GB/min before post-processing.
- With HEAD's C2 behaviour an `ENOSPC` append failure becomes a whole-take abort at stop.
**Minimal fix:** at record start require `free ≥ estimate(bitrates, planned duration cap, derivative outputs) × 1.5` (message, not silent quality drop; user can choose to proceed), poll free bytes every 2 s during the take, finalise cleanly when `< 300 MB`.
**Verify:** fill device to ~1.5 GB free (documented probe flag), record 4K dual until stop-on-low-space; expect a playable take and an explicit message.

### H6 — System pressure is not observed; only `ProcessInfo.thermalState` and the static `systemPressureCost`  (CONFIRMED code)
- `grep systemPressureState|AVCaptureSystemPressureLevel|AVCaptureSystemPressureFactors` → 0 hits in app/packages. `AVCaptureDevice.systemPressureState` (`AVCaptureDevice.h:756-763`) reports `nominal/fair/serious/critical/shutdown` plus factors and, at shutdown, the session is interrupted (reason 5, `AVCaptureSession.h:82`) — the recording would be cut with at most the generic interruption stop (H4 flow).
- Safe-finish is driven by a 2 s poll of `ProcessInfo.thermalState == .critical || memory critical` (`CameraCaptureController.swift:10567-10602`; `MultiCamCaptureService.swift:1403-1406`), evaluated in the coordinator only every ≥ 2 s on a successful append (`DualCaptureRecordingCoordinator.swift:1571-1606`).
- `maximumSystemPressureCost` is checked at *start* only (`MultiCameraResourceCostPolicy.swift:3,9-11`); header (`AVCaptureSession.h:845`) says > 1.0 may run briefly then be shut down.
**Minimal fix (CRITFL1005-compatible):** observe `systemPressureState` KVO per device; log `level` + `factors` (diagnostics only at fair/serious); at `critical`/`shutdown` request the existing safe-finish immediately (before the system interrupts); no frame-rate throttling below the selected value except at critical (the SDK suggestion to lower `activeVideoMinFrameDuration` is **not** applied because of CRITFL1005).
**Verify:** none of this has ever fired on a device; use a heat-soak on the 11 Pro and confirm log events for `systemPressureState` transitions and a finalised take at `critical`/`shutdown`.

---------------------------------------------------------------------------------------------------

## 3. MEDIUM

### M1 — Start failure is mis-attributed to hardware cost and silently persists a Photo-mode fallback  (CONFIRMED log + code)
- Log b27 11 Pro 10-15 12:51:39Z: cold launch with scene `inactive`; `startRunning()` → `capture_session_interrupted reason=1` (`AVCaptureSessionInterruptionReasonVideoDeviceNotAvailableInBackground`, `AVCaptureSession.h:74`) → `multicam_session_start_failed` with text "하드웨어 비용 1.0, 시스템 압력 0.696" → `camera_start_fallback_to_photo`. `MultiCamCaptureService.swift:676-688` assumes `!session.isRunning` means cost; costs are read while interrupted and were 1.0/0.696 for the same pair both before and during healthy runs, so they are not the cause.
- `CameraCaptureController.swift:7590-7623` then `saveSettings(fallback)`: the persisted last mode (`dualCapture`) becomes `photo` (violates "마지막 모드 복원") with a recovery banner (`recoveryModeAvailable`); the same pattern was reported in temp.md PRVNO1015A ("Retry previous mode" banner).
**Fix:** on `isRunning == false` check `session.isInterrupted` / last interruption reason; treat reasons 1/3/4 as "wait for interruptionEnded", do not fall back or persist; include the reason in the diagnostic.

### M2 — First audio arrives ≈1.0 s after the video epoch with stabilization `cinematicExtended`; take head is silent  (CONFIRMED 2 takes; cause INFERRED)
- b25 11 Pro takes: 07:07 audio first PTS 1077453.243 vs video first PTS 1077452.216 (`multicam_first_video_sample`); 09:44 `audio_first_seconds 1086911.556` vs `common_start 1086910.520` (1.036 s). Video samples are delivered ~1.5 s late relative to PTS with that mode (`multicam_first_video_sample` log time − PTS), audio is not buffered for that interval.
- After MCTIM1015A the epoch comes from video only (`DualCaptureRecordingCoordinator.swift:884-889`) — correct and verified at 3.07 s — but the audio route delegates are attached at record start (`MultiCamCaptureService.swift:1712-1717`); the first second of audio is simply never delivered to the coordinator. Candidate causes (not separated): delegate swap, audio-session reconfiguration in `prepareAirPodsRecording` (`CameraCaptureController.swift:~8783`), EIS latency asymmetry.
- Pre-writer buffering is limited to 6 s / 1024 buffers audio and **1 video frame** (`DualCaptureRecordingCoordinator.swift:87-89`), so a late-audio wait (≤ 750 ms grace, :589-593) also discards video frames.
**Fix:** audio pre-roll ring (C1 fix 3); raise `pendingVideoLimit` to the owned-frame depth; log `audio_head_gap_ms`.

### M3 — Per-frame full-resolution CPU copy on the capture queues even in HW-only mode; thermal cost unmeasured  (CONFIRMED code; cost INFERRED)
- `MultiCameraRecordingFrameQueue.swift` `makeOwnedSample`/`copyPixels` copies every recorded frame of both sensors into an app-owned `CVPixelBufferPool` (`MultiCameraSampleBufferDelegate.swift:244-251`) regardless of `previewFrameDelivery=false`. 4K 8-bit 420 = 12.44 MB/frame × 2 sensors × 30 fps ≈ 746 MB/s written + read on the `.userInteractive` queues, plus up to ~9 owned 4K frames per side resident (≈ 224 MB; `pool_capacity=9`, `pixelBudgetBytes` 96–384 MB, `:29-30`). 1080p b25 callback mean was 0.93 ms; 4K mean/p95 on A13 has never been logged without a stall.
- When the pool is exhausted (b23: 84/47 failures) the fallback is C1's blocking `queue.sync`.
**Fix/measure:** Instruments (Time Profiler + Allocations + Thermal) and `multicam_recording_preview_cadence.callback_mean_ms` at 4K; consider copy-on-demand only when the consumer is slower than the producer.

### M4 — Audio append is non-blocking but silent on failure; audio queues have lower QoS than video  (CONFIRMED code)
- `appendConcurrently` (:2005-2029) drops a buffer when `!isReadyForMoreMediaData` and only increments `audioBackPressureDrops`; nothing is surfaced unless `validateReadback` is on (`MultiCamCaptureService.swift:1981-2102`; default `readback_deferred`, `multicam_recording_readback_deferred` only logs counts).
- Audio queues: default QoS (`MultiCameraCaptureGraphRuntime.swift:541`) vs `.userInteractive` video (:42-43). Under load audio callbacks can be scheduled late; AAC×2 + PCM24×3 writers are all fed from these three queues.
- `finish()` always runs `alignMovieAudioToVideo` (:1895-2003): when audio extends > 0.35 s past video it does a full `AVAssetExportPresetPassthrough` export of the whole movie (≈ one extra copy of GBs on long 4K takes) at stop; `mergeVideoSegments` falls back to `AVAssetExportPresetHighestQuality` **re-encode** if segments differ (critical-pressure takes, :1868-1877). Both extend stop→durable time with take length (and finalisation can exceed background time, §H1).
**Fix:** `.userInitiated`+ QoS for audio queues; report drops; trim by writer `endSession(atSourceTime:)` instead of post-export where possible.

### M5 — Required microphone route missing after 750 ms fails the take with no early signal; HEAD  (CONFIRMED code; never observed)
- `DualCaptureRecordingCoordinator.swift:589-607`: if the front or back assigned route (or any WAV stem) has no sample 750 ms after both videos exist, `startupError` is set; video then stays unwritten (only 1 pending frame, :87) and the failure is only thrown at stop (`finish` :370). The user sees recording for the whole take. No test (`grep` for `필수 오디오`/`required_audio` in tests: none).
**Fix:** start without that route (silent AAC not possible after `startWriting`; so pre-create inputs from the audio format hint at record start), or fail fast in UI at +1 s and abort the start.

### M6 — Dropped frames and audio gaps are not user-visible and not a take property  (CONFIRMED code/log)
- `multicam_recording_readback_deferred dropped_frames=200` and `multicam_audio_input_gap` are diagnostics only; takes with holes are saved and shown as successful (§C1). CRITFL1005 says hardware/IO faults must not be reported as success.
**Fix:** `sync.json` gets `degraded: {video_gap_ms, audio_gap_ms, dropped_frames}`; UI badge on Photos-saved take; an AirPods/other-route gap counts too.

### M7 — Existing benchmark cannot exercise the failing regime  (CONFIRMED code/docs)
- `CameraRecordingRepeatProbe.swift:246-247` defaults to `hd1080`@30, cycles ≤ 10, repeat duration ≤ 10 s (:216-218); 4K must be requested explicitly; HUD is on by default for `dualCapture` (:288) which routes PiP into ReplayKit (H2). No flag simulates writer not-ready, low space, or system-pressure transitions; HUD burn cost has no probe at all (`-ShotGuideUITestHUDRecordingSave` checks Photos identifiers only).

---------------------------------------------------------------------------------------------------

## 4. LOW

- **L1** `AVAssetWriterInput.isReadyForMoreMediaData / expectsMediaDataInRealTime / requestMediaDataWhenReady` are marked deprecated in the iOS 27 SDK for Swift (`AVAssetWriterInput.h:158-181`, replacements `appendImmediately`/async `append`). Plan migration; replacement real-time semantics UNVERIFIED.
- **L2** HUD raster is CPU-drawn at ≈ 0.52 MP (`HUDRasterSize.dashboard`, `CameraUI/HUDRasterSize.swift:10`) and scaled up by Core Image onto the 4K canvas → soft HUD text at 4K; cost is fine (5 Hz, `RealtimeMultiCameraPiPRecorder.swift:608-616`). Per-frame HUD cost on the realtime path = one extra `composited(over:)` node (INFERRED negligible vs. the 4K PiP blend); unmeasured and currently unreachable (H2).
- **L3** `MultiCameraFrameTelemetry.intervalDroppedFrameRateAndReset()` is consumed by every `resourceDecision()` call (`MultiCamCaptureService.swift:1078-1091`), so concurrent callers (start, 2 s monitor, pressure handler) steal each other's window → dropped-rate fed to the governor is fragmentary.
- **L4** `.unfinished-<UUID>.mov` hard links and `Take-*` folders have no retention/cleanup.
- **L5** Realtime PiP renders with `CGColorSpace.itur_709`, deferred composition with `CGColorSpaceCreateDeviceRGB()` (`RealtimeMultiCameraPiPRecorder.swift:631` vs `DualCapturePiPVideoProcessor.swift:665`) — colour consistency between paths is unverified.
- **L6** `MultiCameraResourceTierPolicy` contains `balanced/enhanced/survival` reductions (resolution→1080p/720p, quality→economy, ProRes→HEVC) that are reachable only at `critical` (`DeviceHealthKit.decide` produces only `maximum`/`survival`) — keep, but make the codec swap at critical explicit in diagnostics.

---------------------------------------------------------------------------------------------------

## 5. Findings by requested topic

### (a) Thermal and hardware-cost control (11 Pro)
- Costs are read correctly from `AVCaptureMultiCamSession.hardwareCost/systemPressureCost` (`MultiCameraCaptureGraphRuntime.resourceCostSnapshot`, used at `MultiCamCaptureService.swift:372,679-698`), semantics match the SDK header (≤ 1.0 can run, > 1.0 cannot). CONFIRMED.
- Gaps: no headroom (C3); no `systemPressureState` (H6); governor is thermal/memory only and by design never reduces before critical (OK per CRITFL1005) — so the only effective control is the start-time pair choice, which picks the most expensive sustainable-by-header pair.
- Encoder concurrency: up to 3 hardware HEVC sessions (+2 with Horizon) vs a modelled limit of 2 that nothing enforces for recording (H3).
- Bitrates: compliant with the planner rule — requested == applied (27,371,520 bps per 4K30 HEVC stream, 6,842,880 per 1080p30), `aggregate_limit_bps=none`, storage back-pressure `observe`-only, recovery logged (`multicam_storage_pressure_transition normal↔bandwidthWarning` in b23, `action=observe`) — CONFIRMED in log and `DualCaptureStoragePolicy.swift`; unit tests exist (`DualCaptureEncodingPolicyTests`, `DualCaptureStoragePolicyTests`). One caveat: the "back_pressure_rate 0.5521" warning at 15:47:46 did not alter the take, and no diagnostic distinguishes it from the actual 15 s stall.

### (b) Real-time saving
- Writer back-pressure handling is the main weakness: C1 (start), C2 (not-ready), H5 (no ENOSPC), H1 (no crash recovery). `movieFragmentInterval` unused. Finalisation on stop uses a 5 s drain timeout per group, 30 s writer finish timeout, and "preserve incomplete output" on timeout; background finalisation is covered by a background task whose expiry handler does not end it (H1).
- `finish()` order and `markAsFinished` are correct (video drained, then audio inputs; `:396-430`).
- Disk: no capacity check (H5). Dropped frames: counted, never surfaced (M6).

### (c) Audio
- PTS/epoch: all capture outputs share `AVCaptureMultiCamSession.synchronizationClock` (SDK `AVCaptureSession.h:605`), the coordinator takes `requestedCaptureStart` from that clock and a video-only epoch (MCTIM1015A fix verified on 11 Pro: 3.07 s, 91/92 frames, no append failures). Audio samples are written at their original PTS; samples before the epoch are dropped (≤ 1 buffer ≈ 21–41 ms). CONFIRMED.
- Remaining A/V risks: leading ~1.0 s silent head with `cinematicExtended` (M2); 13 s audio hole when the callback chain stalls (C1); required-route 750 ms hard fail (M5); no measured drift over long takes (only first-sample skew `audio_first_skew_ms` which is always 0.000 because pre-epoch samples are dropped and all routes start from the first retained sample, i.e. it does not measure route skew). A 10–30 min take has never been logged for multi-cam.
- Multi-mic: 3 audio data outputs (`front-0`, `back-0`, `unspecified-0`) + 2 AAC writers + 3 PCM24 WAV stems on every take (`audio_route_count=3`), mix done post-stop (`AudioCompanionMovieProcessor`); per-route queues default QoS (M4).

### (d) HUD rendering while recording
- Live preview HUD: SwiftUI view fed at location rate (~1 Hz) + 1 s `TimelineView` (`CameraRideHUDViews.swift:107`), no per-frame `@Published` work. Cheap. CONFIRMED code.
- Burned HUD today: (1) dual PiP + HUD → ReplayKit whole-app screen movie (H2; no device evidence); (2) PiP without HUD → realtime Metal CI + VT HEVC passthrough path (`RealtimeMultiCameraPiPRecorder`), which has a HUD-capable branch that is unreachable for `dualCapture`; (3) all other layouts → post-stop `RideHUDVideoProcessor` export. None is a measured "HUD burned at record FPS with instant save" on the 11 Pro.
- Realtime path architecture is sound on paper: own serial queue `.userInitiated` (not the capture callbacks), bounded counts, HUD overlay cached 0.2 s, one Metal render per frame into the VT pool, compressed samples muxed passthrough, fail → originals preserved. But: input copies come from the shared owned FIFO (main-thread free), it holds 4K frames in a 64 MB budget (H3), SDR/709 only (HDR or non-709 source ⇒ derivative refused, `:322-334`), and per-frame cost is **unmeasured** (UNVERIFIED).
- Copy counts per 4K frame, PiP path: AVF buffer → owned copy (CPU memcpy) → CIImage wrap (no copy) → Metal render to VT pool buffer (GPU read 2 sources + write 1) → HEVC encode. Direct originals path adds 2 more HEVC encodes from the same owned buffer. HUD overlay: 1 CGContext raster @5 Hz → `CIImage(cgImage:)` upload.
- Same-queue question: capture callbacks only enqueue to PiP (`enqueueVideo` is `queue.async`, bounded by 32 callbacks / byte budget) — it does not run on the capture queues; but the originals' `appendVideo` and writer start do (C1).
- At `serious` thermal nothing changes (by design); at `critical` realtime PiP is refused at start (`MultiCamCaptureService.swift:1471`) and the whole take is safely finished by the 2 s monitor; ReplayKit path ends by the same monitor (`:10575-10581`). Neither has been observed on a device.

---------------------------------------------------------------------------------------------------

## 6. Verification procedures (iPhone 11 Pro, existing flags from `docs/development-validation.md` / `CameraRecordingRepeatProbe.swift`)

Common preconditions (engineering-rules §6/§10): real iPhone 11 Pro only (no simulator creation), single DerivedData `/private/tmp/HZBLK92301-device-derived`, no parallel `xcodebuild` (`pgrep -fl "xcodebuild.*HZBLK92301"`), build with `SHOTGUIDE_RECORDING_ACCEPTANCE`, `-ShotGuideUITestNoPreferencePersistence` always (protects user settings/queue), record thermal state and charger/battery before each run, copy `camera-latest.jsonl` per §8 (re-copy if exactly 20,000,000 bytes). Compare against the b23 log numbers in §0.3; report `unmeasured` rather than infer.

**A. Dual native originals, 4K, with and without heat (C1, C2, C3, H4)**
`-ShotGuideUITest -ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode dualCapture -ShotGuideUITestRecordingResolution uhd4K -ShotGuideUITestRecordingCycles 5 -ShotGuideUITestRecordingSeconds 10 -ShotGuideUITestRecordingWithoutHUD -ShotGuideUITestMinimumFreeBytes <pilot size×1.5>`
then the long form for 30 s–5 min: `-ShotGuideUITestRecordingLongRun [-ShotGuideUITestPerformanceSoak]` (cap 1800/4500 s). Run (1) from nominal, (2) after ≥ 10 min of continuous 4K dual until `thermal_state=serious`, (3) the same with explicit `-ShotGuideUITestRecordingResolution hd1080` as control.
Metrics from `multicam_*` events: `multicam_writer_ready_epoch.initialization_seconds`, `multicam_recording_owned_queue_drained` (`*_arrival_gap_max_ms`, `*_pts_gap_max_ms`, `*_ordered_pressure_drains`, `*_copy_failures`, `back_callback_max_ms`), `multicam_audio_input_gap` (count/size), `multicam_recording_finished.video_append_failures`, `multicam_recording_readback_deferred.dropped_frames`, `multicam_session_started.hardware_cost/system_pressure_cost`, `runtime_resource_state_refreshed.thermal_state`. Saved-file check: frame PTS scan of both Photos originals (max gap, frame count vs fps×duration) and audio track coverage. Pass (proposed): gaps ≤ 2 frame periods, 0 ordered drains, writer ready < 0.5 s p95, duration within ±0.1 s of request, all three conditions.
Add `-ShotGuideUITestRecordingPreviewCadence` for per-callback cadence; add `-ShotGuideUITestCaptureReliability` for `validateReadback` (full track readback).

**B. Realtime PiP derivative without HUD (H3)**
Same as A plus `-ShotGuideUITestRecordingRealtimePiP -ShotGuideUITestRecordingWithoutHUD` at 1080p then 4K; read `multicam_realtime_pip_finished` (`rendered_frames == encoded_frames`, `failure=none`, `peak_retained_video_bytes`, `hardware_encoder=true`) and probe event `realtime_pip_result.composition == completed`. Expect today: 4K fails with `writer_backpressure`.

**C. HUD paths (H2) — currently not measurable with existing flags**
1. Default probe run with HUD on (no `-ShotGuideUITestRecordingWithoutHUD`): observe whether the ReplayKit consent dialog blocks the automation and whether `multicam_screen_recording_requested/finished` appear (none in any log so far). Record `recordingWidth/Height/NominalFrameRate`, duration, audio track count from the finished event; compare with the selected 4K/30 originals.
2. Set `rideHUDDerivedOutput = originalsOnly` with HUD on and PiP; confirm what is saved (expected today: screen movie, no originals — H2).
3. HUD cost at record FPS needs new instrumentation (none exists): Instruments (Time Profiler, Metal System Trace, Thermal State) on a debug build with a flag that routes HUD into the realtime path; target: `renderAndAppend` p95 < frame period, GPU time < 70% of period, `retained_video_bytes` stable, stop→saved < 2 s.
4. For the post-stop path (non-PiP layouts) measure `pip_export_*`/`RideHUD` export wall time vs. take length and the background-time budget.

**D. Fault injection (C2, H1, H5)** — needs new acceptance-only flags (do not exist): `-ShotGuideUITestInjectWriterNotReady <ms>` (delay `isReadyForMoreMediaData`), `-ShotGuideUITestFillStorage`, kill-during-record via `xcrun devicectl device process terminate` followed by relaunch and take recovery readback. Host-level equivalents belong in `ShotGuideCameraKit/Tests/MultiCameraRuntimeTests`.

**E. Interruption and system pressure (H4, H6, M1)** — background the app during a 4K dual take (expect playable saved take, no 6 s wait); cold-launch while the screen is locked (expect no fallback to Photo and no persisted mode change); heat soak to `critical` if reachable and confirm `systemPressureState` events (new) + safe finish.

---------------------------------------------------------------------------------------------------

## 7. Test coverage inventory and gaps

Existing coverage (read, not run): `ShotGuideCameraKit/Tests/MultiCameraRuntimeTests/` — `DualCaptureEncodingPolicyTests` (bitrate planner, HEVC/H.264, 4K30/60 requested rates), `DualCaptureStoragePolicyTests` (70% safe fraction, hysteresis, noncritical never degrades), `MultiCamCaptureRecorderTests` (ACTPER1005 delayed frames/stop boundary, ALLRUN9072 queued audio drain, per-side rotation, late-frame stop, segment merge). `MultiCameraModesTests` (`MultiCameraResourceCostPolicyTests`, `DualCaptureSupportPolicyTests`), `MultiCameraModeRuntimeTests` (cost snapshot, independent/shared format scanners/policy). App tests: `MultiCameraRecordingFrameQueueTests` (blocked writer, bounded pressure order, 8/10-bit attributes), `RealtimePiPRecordingTests` (4K planar frames in shared budget, mic preroll, HW passthrough H.264/HEVC, missing-map rejection, telemetry), `DualCapturePiPLeadingRangeTests`, `AudioStemBoundaryAlignerTests`, `RideHUD*Tests`, `EnhancedMicrophoneRecorderTests/testMCTIM1015ALateAudioDoesNotTrimStabilizedVideoHead`, `HorizonLockRecorderTests`.

Gaps (no test found by grep/read):
1. Coordinator start under a stalled writer / lock-hold time budget (C1); callback-thread non-blocking assertion for `MultiCameraRecordingFrameQueue` when the pool is exhausted.
2. `isReadyForMoreMediaData == false` behaviour in `DualCaptureRecordingCoordinator` (C2) — only `RecordingWriterFinishOwnerTests` and probe code touch readiness.
3. Required-audio-route failure path / `multicam_silent_audio_routes_dropped` (M5); audio route staggered start; audio gap detection thresholds.
4. Crash/orphan recovery, `movieFragmentInterval`, `.unfinished-*` cleanup, take journal at start (H1).
5. Free-space gate (H5).
6. Tail-timeout / interruption stop (H4) and the 6 s wait with `session.isInterrupted`.
7. Thermal/critical handling for multi-cam: `isCriticalResourcePressure` appears only in one `CameraProcessingTests` fixture; no test drives critical → safe-finish → playable file; no `systemPressureState` test (H6).
8. Hardware-cost headroom policy (C3) — `MultiCameraIndependentFormatPolicyTests` assert "accepted ≤ 1" semantics, not headroom.
9. HUD: realtime HUD overlay path (dead for `dualCapture`), policy `usesSystemRecording` ignoring `originalsOnly` (only a table test in `CameraCoreTests/AppScreenRecordingCoordinatorTests.swift:78`), ReplayKit path on a device.
10. 4K-class test media: all coordinator tests use 160×120 or 1920×1080 frames; none uses 4K buffers or 2+ concurrent hardware encoder sessions.
11. A/V drift over long takes (> 5 min) and `alignMovieAudioToVideo` cost; AirPods + multi-cam track alignment.

---------------------------------------------------------------------------------------------------

## 8. Apple API facts checked against `iPhoneOS27.0.sdk` headers
| Fact | Status |
|---|---|
| `AVCaptureMultiCamSession.hardwareCost`: 0..1 fraction; > 1.0 cannot run; contributors = full-sensor vs crop, max fps, binned, depth outputs (`AVCaptureSession.h:823-837`) | CONFIRMED |
| `AVCaptureMultiCamSession.systemPressureCost`: > 1.0 not sustainable; "may run briefly"; mitigate by monitoring `systemPressureState`, reducing frame rate/GPU; critical ⇒ session interruption (`:840-846`) | CONFIRMED |
| `AVCaptureDevice.Format.isMultiCamSupported`: only such formats may be active in a multi-cam session; "known to run sustainably" (`AVCaptureDevice.h:3747-3754`) | CONFIRMED (app uses it, `MultiCamCaptureService.swift:2555,2610`) |
| `AVCaptureDevice.systemPressureState` + levels `nominal/fair/serious/critical/shutdown` + factors; shutdown ⇒ session interrupted (`AVCaptureDevice.h:756-763`, `AVCaptureSystemPressure.h:24-103`; interruption reason 5 `AVCaptureSession.h:82`) | CONFIRMED present; **not used by the app** |
| `AVCaptureSession.synchronizationClock`: all capture output buffer timestamps are on this timebase (`:601-615`) | CONFIRMED |
| `AVCaptureVideoDataOutput.alwaysDiscardsLateVideoFrames=false` ⇒ more memory use before drops (`AVCaptureVideoDataOutput.h:237-244`) | CONFIRMED |
| `AVAssetWriterInput.isReadyForMoreMediaData` with `expectsMediaDataInRealTime=true` goes NO only when the input cannot keep up; "client may need to drop samples" (`AVAssetWriterInput.h:149-156`) | CONFIRMED (docs) |
| `AVAssetWriter.movieFragmentInterval` makes interrupted files playable; default off (`AVAssetWriter.h:279-286`) | CONFIRMED docs; A13 write-cost and interplay with passthrough merge UNVERIFIED |
| iOS 27 SDK deprecates the above `AVAssetWriterInput` APIs in Swift in favour of `appendImmediately`/async `append` (`AVAssetWriterInput.h:158-181`) | CONFIRMED; semantic equivalence UNVERIFIED |
| `AVCaptureAudioDataOutput` buffer delivery cadence and behaviour when its callback queue is blocked for > 10 s (dropped vs queued) | UNVERIFIED (inferred from 13 s PTS gap) |
| Maximum concurrent hardware HEVC encoder sessions on A13 | UNVERIFIED (not in headers/docs) |
| `UIApplication` background-task expiration handler must call `endBackgroundTask` or the process may be terminated | UNVERIFIED in headers (`UIApplication.h:141-143` silent); from general Apple documentation |
| Whether `hardwareCost` saturates at exactly 1.0 (85/85 sessions) | UNVERIFIED |

## 9. Open questions for the owner
1. PIPSC1015A made PiP+HUD a ReplayKit screen movie at the owner's request ("no separate encoding"). Is losing sensor originals/selected 4K quality and ignoring "Save Originals Only" acceptable for a paid product, or should HUD move onto the native realtime path?
2. May `automatic` resolution prefer a cost-headroom pair on the 11 Pro (C3) without breaking CRITFL1005? Recommended: yes, restricted to `automatic`, documented in engineering-rules §4.
3. Should a take with a hole or tail timeout be saved (flagged `degraded`) instead of rejected? Recommended: yes, never discard captured media.

## 10. Suggested order (smallest verified step first)
1. C1 + C2 + M6 together (one change set in `DualCaptureRecordingCoordinator` + `MultiCameraRecordingFrameQueue`: writer start off-lock/pre-warm, no `queue.sync` in callbacks, not-ready = back-pressure, take `degraded` flag). Host tests first (blocked writer, not-ready, audio late), then procedure A.
2. H4 (+ journal on tail timeout) and M1 (interruption-aware start) — small, no performance risk.
3. C3 headroom rule for `automatic`.
4. H1 (fragments + take journal + orphan recovery), H5 (free space).
5. H6 (`systemPressureState` logging first, safe-finish second).
6. H2/H3 decisions, then HUD instrumentation for §6.C.
No item above is verified on a device by this audit; every fix needs the §6 procedure before being reported as improved.
