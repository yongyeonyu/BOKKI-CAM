# Horizon Lock (수평 고정) latency / architecture audit — NIGHT1016A

Read-only audit of /Users/u_mo_c/Documents/taption cam (main, dirty tree: CameraCaptureController/Service).
No repo file edited, nothing built, no device touched. SDK used for header checks: iPhoneOS27.0.sdk (Xcode, `xcrun --sdk iphoneos`).
Labels: MEASURED = number computed from the JSONL logs named below; CODE = read from source; ESTIMATE = my reasoning, not measured; UNVERIFIED = API/behaviour fact not confirmed from a header or a device run.

Logs analysed (scripts: /private/tmp/claude-501/an*.py, throw-away):
- 11 Pro (iPhone12,3): /private/tmp/SG2801-devlogs/PRVNO1015A/camera-r6.jsonl (one 57 s horizon run, thermal=serious the whole time) and /private/tmp/SG2801-devlogs/VIDLOG1015/11-validation-r1/before.jsonl (7 toggles, 366 metric windows; same data is copied into MCFRZ/OMNMX/RECSP/TFMAIN `11-camera-latest.jsonl`).
- iPhone 18 (iPhone19,7): /private/tmp/SG2801-devlogs/PRVNO1015A/iphone18/camera18.jsonl (508 metric windows, thermal=nominal).

---------------------------------------------------------------------------
## 0. Executive summary

1. The per-frame render itself is already cheap on A13: Metal path, 12 MP source -> 1972x2630 output, `render_ms` mean 2.73 ms (p95 ~3.0 ms) at 30 fps, 0 passthrough frames, 0 Metal fallbacks, 0 render failures (MEASURED, 11 Pro). Motion alignment uses frame-PTS interpolation (no wait, no added delay): `motion_alignment=frame_timestamp` in 56/56 (11 Pro) and 507/508 (iPhone 18) windows (MEASURED).
2. The real "added latency" of Horizon Lock is NOT the rotation. It is (a) the fixed camera->callback age of every frame (~28-61 ms, Apple pipeline, not reducible by us), (b) a ~0.5 s session stop/start when the feature is toggled, (c) a full-frame CPU memcpy on the capture queue in the recording sink, and (d) a CPU block (`waitUntilCompleted`) on the capture queue for every frame.
3. Motion *prediction/extrapolation cannot improve correctness*: a frame must be leveled with the roll at the frame's capture time, not the current roll. The code already does this (HZFAST2701). Do not "predict ahead" — it would over-correct (the code comment says the same).
4. Hardware cannot do it for the file: `AVAssetWriterInput.transform` is a static per-track matrix and cannot be set after writing starts (header verified). A per-frame roll must be baked into pixels. No iOS 27.0 SDK API provides a continuous horizon lock (grep of AVFoundation headers: only cardinal `AVCaptureDevice.RotationCoordinator` angles).
5. Top correctness risk found: `HorizonLockMetalRenderer.makeTexture` drops the `CVMetalTexture` before the GPU runs (header says retain it until done). Plausible root cause of the historic A13 "black frame" (VIDBLK926C). UNVERIFIED hypothesis, cheap fix.
6. Top resource waste found: `CoreMotionHorizonLockSource.prefetch()` is called unconditionally on every session start, so a 120 Hz Core Motion stream + estimator runs for the whole camera session even with Horizon OFF (violates engineering-rules §4 "stop sensor subscriptions you do not use").
7. Resolution is already reduced by design: fixed +/-30 deg crop => 1.5327x => output = 42.6 % of source pixels (12.19 MP -> 5.19 MP). It is disclosed, but it is the single largest "lowers resolution" item and is a product decision, not a speed item (table in §4, F3). Also the crop budget does not cover rolls between 30.1 and 76.2 deg although the mode is "360" (F4).

---------------------------------------------------------------------------
## 1. Pipeline map (CODE unless stated)

```
CoreMotion (CMMotionManager, 1/120 s requested, queue "...horizon-lock.motion" QoS userInteractive)
  CoreMotionHorizonLockSource.start            ShotGuideCameraKit/Sources/SensorEngine/CoreMotionHorizonLockSource.swift:97-198 (interval line 131)
   -> HorizonLockRollEstimator.update           .../HorizonLockMotionRuntime.swift:359 (gravity+gyro fusion, gates, rejoin 80 ms)
   -> HorizonLockFrameProcessor.appendMotionSample  ShotGuide/HorizonLockFrameProcessor.swift:411 -> HorizonLockMotionTimeline.append (256 entries)  .../HorizonLockMotionTimeline.swift:48

AVCaptureSession (data-output graph for horizon; no AVCaptureMovieFileOutput)  CameraCaptureService.swift:4625-4871
  AVCaptureVideoDataOutput  alwaysDiscardsLateVideoFrames=true (:4763), full-size buffers (policy "horizon_full_size" :7270-7288)
  pixel format 420f (875704422, MEASURED) ; HDR forced OFF with Horizon (HorizonLockHDRPolicy.swift, applied CameraCaptureController.swift:3350-3368)
  EIS forced OFF with Horizon (VideoStabilizationPolicy.swift:222/246)
   |
   v  frameQueue (single serial queue)
CameraVideoDataMultiplexer.captureOutput          ShotGuide/CameraVideoDataMultiplexer.swift:105-166
   |  (per frame: 2 lock round trips, CMSyncConvertTime x2, format-desc CFEqual, diag sampler)
   v
HorizonLockFrameProcessor.process                 ShotGuide/HorizonLockFrameProcessor.swift:450-722
   1. frame PTS -> host clock (CMSyncConvertTime, captureClock=session.synchronizationClock) :1157
   2. roll = timeline.rollRadians(at: frameHost, maxExtrap 0) else latest sample          :532-562
   3. HorizonLockFrameOrientation.opticalRollRadians -> HorizonLockAngleFilter.transform  (unwrap, target=-roll, fixed cropScale)  HorizonLockAlgorithm.swift:245
   4. negate angle (shader sign convention) :687 ; translation hard-set to 0 (gyro EIS disabled STBOF1015A :167,:676)
   5. render(): pool buffer (CVPixelBufferPool min 4, :977) -> HorizonLockMetalRenderer.render (:100)
        CVMetalTextureCache x4 textures/frame, 1 MTLCommandBuffer, 2 render passes (luma r8, chroma rg8), uniforms via setFragmentBytes, commit + waitUntilCompleted (:178)
        else Core Image fallback (10-bit / unsupported) :860-886 (CIContext shared, cacheIntermediates=false)
   6. copyPropagatedAttachments (cached dict) :1104 ; makeSampleBuffer (cached format desc) :1011, tags buffer "appOwned"
   -> HorizonLockFrame{sampleBuffer, transform}
   |
   +--> deliverPreview -> sink (CameraLUTPreview / processedFrames route; appOwned => retained, no memcpy)  multiplexer :170 ; CameraPreview.swift:517-540
   |        preview cadence cap by thermal: nominal 30 / serious 24 fps, drawable<=960 px at serious  (CameraPreviewProcessingCadence.swift)
   +--> horizonTransformObserver(frame.transform)  (UI)
   +--> horizonSink.appendVideo(sample)
   |        BufferedMovieMediaSink (non-Cinematic)  HorizonLockRecorder.swift:743-957
   |            reserve() -> copyVideo(): lock + full-frame memcpy plane by plane into a 2nd pool buffer, ON THE CAPTURE QUEUE  (:915-946)
   |            queue.async("ShotGuide.shared-movie.encoder") -> RegularVideoFramePacing -> HorizonLockRecorder.appendVideo (:118)
   |            AVAssetWriter(.mov), real-time input, HEVC/H264 per settings, no B-frames, videoInput.transform = cardinal track rotation only (:416-421), optional encode-time aspect crop
   |        HorizonLockRecorder direct (Cinematic derivative) / HorizonLockEnhancedRecorder (enhanced mic)
   +--> recorder?.append (time-lapse)

Audio: AVCaptureAudioDataOutput -> HorizonLockAudioSampleBufferDelegate -> same sink (separate queue)

Photo path (NOT the video pipeline): CameraCaptureController.swift:4775 roll = levelMonitor.gravityRollRadians (CMMotionManager #2, 30 Hz on .main, :14302) sampled at shutter press
  -> AVCapturePhotoOutput capture -> CameraCaptureService.horizonLevelledPhotoResult :2498 -> HorizonLeveling.level (HorizonLeveling.swift:60-89):
     decode HEIC/JPEG to CGImage, CIImage rotate, NEW CIContext per call (:81), createCGImage(crop), re-encode HEIC/JPEG via ImageIO. Roll not timestamp-aligned to exposure.

Toggle path: ShotGuideCameraView/controls -> controller.applySettings (CameraCaptureController.swift:3149-3320) -> horizonLockSupport preflight (:3227)
  -> service.reconfigure (CameraCaptureService.swift:780-890) -> requiresStoppedHorizonTransition (:7006) => sessionRuntime.stopRunning() (:846) -> configureSession -> startRunning -> beginHorizonLockReadinessWatch (:869)
  -> waitForHorizonLockReadiness (:1606; polls every 10 ms, up to 200x; ready = motion .ready + >=3 rendered frames + audio session ok) — awaited again at record start (:2826).

Diagnostics events (grep "horizon_"): horizon_lock_frame_metrics + horizon_lock_frame_path (1/s window), horizon_lock_motion_trace (1/s), horizon_lock_orientation_change,
 horizon_lock_pipeline_ready / _not_ready, horizon_graph_reconfiguration_stopped, horizon_lock_preflight_supported, horizon_lock_recording_orientation/_finished,
 horizon_lock_frame_processing_failed, horizon_lock_runtime_failed, horizon_sharpness_exposure_limit/_readback, horizon_low_light_exposure_limit, capture_rotation_suppressed_horizon_lock,
 photo_horizon_level_attempt/_applied (no duration field), lut_preview_heartbeat (preview consumer stats), video_delivery_lag (capture->callback age, every 30th frame, max 240).
```

---------------------------------------------------------------------------
## 2. Latency / cost budget

### 2a. Per-frame, 11 Pro, 30 fps, source 4032x3024 420f -> 1972x2630 (camera-r6 + VIDLOG, MEASURED unless noted)

| Stage | Value | Status |
|---|---|---|
| Sensor exposure + readout + ISP -> delegate (frame age at callback, `video_delivery_lag.staleness_ms`) | 11 Pro non-horizon: p50 -50 ms, p95 -38 ms (n=595); iPhone 18 horizon: p50 -57 ms, range -61..-28 ms (n=226). No 11 Pro sample overlapped a horizon window | MEASURED (horizon-on only on iPhone 18). Apple pipeline, not ours |
| Core Motion sample age vs frame PTS | not logged. `motion_alignment=frame_timestamp` 100 % (11 Pro), so the frame time is always inside the motion history | MEASURED (alignment) / UNMEASURED (age) |
| Motion roll lookup (binary search, lock) | not isolated; inside `render_ms` window? No — before `renderStart` | ASSUMED < 0.05 ms |
| Pool alloc (`alloc_ms`) | p50 0.040 ms; one spike 2.2 ms | MEASURED |
| Metal render incl. encode + GPU + `waitUntilCompleted` (`metal_render_ms`) | mean 2.59 ms; window p50 2.73, p95 2.96-3.0; worst window p95 33 ms / single frame 19.6 ms (VIDLOG, first window after toggle, fps 16.5 in that window) | MEASURED |
| Format desc + CMSampleBuffer create | 0.005 + 0.027 ms | MEASURED |
| Total processor `render_ms` | mean 2.73 ms, p95 2.81 ms (= 8 % of a 33 ms frame, 16 % of 16.7 ms at 60 fps) | MEASURED @30 fps; 60 fps ESTIMATE |
| Preview consumer (CameraLUTPreview): input->GPU completion `last_input_to_completion_ms` | p50 12.1, p95 20.3, max 26.2 ms; GPU exec 0.97 ms, encode 0.35 ms (so ~10 ms is queue/vsync/drawable wait) | MEASURED, but thermal=serious (preview capped to 24 fps, 960 px drawable, ~6 cadence drops/s) |
| Preview consumer iPhone 18 (nominal) | p50 12.3, p95 28.9 ms; GPU 0.59 ms | MEASURED |
| Display (drawable present -> glass) | not measured (`CameraPerformanceProbe.LatencyStage.previewInputToPresentation` exists) | UNMEASURED, ~1-2 frames ESTIMATE |
| Recording sink on capture queue: full-frame memcpy (7.8 MB, 2 planes) | not measured | UNMEASURED, ESTIMATE 1-3 ms/frame on A13 |
| AVAssetWriter append (direct recorder, on encoder queue) | not measured | UNMEASURED |
| Dropped video frames in 9 takes (11 Pro, `horizon_lock_recording_finished`) | 11 dropped / 1749 received = 0.63 % (0-2 per take) | MEASURED; cause not identified |
| Horizon-on 11 Pro frame cadence | 30.007 fps p50, 56/56 windows, 31 frames/window | MEASURED |

Not measured anywhere: 11 Pro at 60 fps with horizon, 4K horizon, photo-path duration, GPU power/thermal delta vs horizon-off.

### 2b. Toggle cost (tap -> leveled preview)

| Trace | Value | Status |
|---|---|---|
| 11 Pro, horizon ON, 6 toggles (VIDLOG): preflight -> `horizon_graph_reconfiguration_stopped` | 0.10-0.12 s (one 1.1 s outlier) | MEASURED |
| stop -> `horizon_lock_pipeline_ready` | 0.445, 0.48, 0.512, 0.54, 0.796 s (n=5; median 0.51) | MEASURED |
| stop -> `camera_start_ready` | 0.437-0.812 s; OFF toggle 0.424 s | MEASURED |
| One detailed 11 Pro trace (stop = t0): format applied +0.042, first processed 1972x2630 preview buffer +0.423, camera_start_ready +0.463, pipeline_ready +0.480 | -> tap to first leveled frame about 0.10 + 0.42 = 0.53 s | MEASURED |
| iPhone 18, 5 toggles: request -> pipeline_ready | 0.59-1.07 s | MEASURED |
| `waitForHorizonLockReadiness` itself | pipeline_ready lands 17 ms after camera_start_ready; polling granularity 10 ms; needs 3 rendered frames (100 ms @30) | MEASURED: readiness wait is NOT the bottleneck |
| Engineering target (rules §4) | same graph <= 0.35 s, cross graph <= 0.6 s. Horizon toggle = stop/start, ~0.45-0.8 s | rule vs MEASURED: over target |

Time breakdown inside the 0.42 s restart (ESTIMATE, not itemised in logs): session stop, beginConfiguration/commit, audio session activate (+0.038 s, MEASURED), activeFormat set, startRunning, sensor warm-up/AE to first frame (dominant).

---------------------------------------------------------------------------
## 3. Findings ranked by impact

### F1 (correctness, high) — CVMetalTexture released before GPU use
`ShotGuide/HorizonLockMetalRenderer.swift:268-281` (`makeTexture`) returns `CVMetalTextureGetTexture(created)` and lets `created` (the CVMetalTexture) go out of scope; `render` (:100-185) then encodes with `retainedReferences = false` (:134) and no completion handler holding the CVMetalTexture. CoreVideo header (CVMetalTextureCache.h and CVMetalTexture.h, verified): "Clients should retain CVMetalTexture objects until they are done using the images in them", otherwise the buffer may be recycled. The `waitUntilCompleted` makes it work in practice, but the texture binding can already be released at encode time. This matches the historic A13-only black frame note VIDBLK926C (HorizonLockFrameProcessor.swift:81-85). Causal link UNVERIFIED. Fix is trivial: keep both CVMetalTextures (source+destination) alive in a local until the command buffer completes.
Not seen in logs: 0 `nil_render_failed` / 0 `metal_fallbacks` / 0 passthrough across 56 + 366 + 508 windows.

### F2 (resource, high) — permanent 120 Hz Core Motion stream when Horizon is OFF
`CameraCaptureService.swift:738` calls `CoreMotionHorizonLockSource.prefetch()` unconditionally inside `if !session.isRunning`; the prefetched source (`CoreMotionHorizonLockSource.swift:45-56`) starts `startDeviceMotionUpdates` at 1/120 s with an empty handler and keeps running (estimator update under lock each sample) until `cancelPrefetch` at reset/teardown (service :925, controller :2166/:2694/:2793). Only consumed if Horizon later turns on. Violates engineering-rules §4 ("사용하지 않는 기능의 ... 센서 구독 ... 중지"). Cost UNMEASURED (ESTIMATE small CPU, but it also wakes the userInteractive queue 100-120x/s on A13). Same file family also runs `levelMonitor` (30 Hz on `.main`, controller :14302) and a 100 Hz action probe (controller :15408) as separate CMMotionManagers; Apple's guidance of one CMMotionManager per app: UNVERIFIED (not in the SDK header text I grepped).

### F3 (product / resolution) — fixed 30 deg crop => 42.6 % of the pixels
`HorizonLockContracts.swift` `fixedCropMaximumDegrees = 30`; `HorizonLockGeometry.fixedCropScale`. MEASURED output `1972x2630`, `crop_scale 1.5327` from a 4032x3024 source. This is the biggest quality cost and is independent of speed. Crop table for 4032x3024 (computed, not measured): 2 deg 1.046x/91 % px; 5 deg 1.112x/81 %; 10 deg 1.216x/68 %; 15 deg 1.311x/58 %; 20 deg 1.396x/51 %; 30 deg 1.533x/43 %; 45 deg 1.650x/37 %. Engineering-rules CRITFL1005 is about auto-reduction under load; this reduction is a fixed, disclosed design, but the owner's "do not lower selected resolution" cannot hold for the roll range without either (a) a smaller default budget with edge handling, or (b) a larger source raster.

### F4 (correctness) — crop budget does not cover 30.1-76.2 deg of roll
`HorizonLockAngleFilter.transform` (HorizonLockAlgorithm.swift:259-264) applies the full unwrapped roll (mode lock360, `maximumCorrectionDegrees = .infinity`) but the output raster is sized for 30 deg only. I computed that for 4:3 the bounding scale exceeds 1.5327 for roll in [30.1, 76.2] deg (peak 1.65 at 45 deg), so source corners are missing there. The Metal sampler (`HorizonLockShaders.metal`, `constexpr sampler(coord::normalized, filter::linear)`, default address mode clamp-to-edge) will smear edge pixels; the Core Image fallback would give transparent/black. UNVERIFIED on device (no log of a >30 deg run). Product decision: either extend crop, clamp correction, or accept smear.

### F5 (CPU on capture queue) — full-frame memcpy for every recorded frame
`HorizonLockRecorder.swift:808-821` `BufferedMovieMediaSink.appendVideo` -> `copyVideo` (:915-957, memcpy at :946) runs synchronously on the capture queue for each frame (7.8 MB for 1972x2630 420f; ~470 MB/s extra DRAM read + 470 MB/s write at 30 fps). The source buffer is already an app-owned pool buffer (`appOwnedBufferAttachmentKey` set at HorizonLockFrameProcessor.swift:1056) and a fresh one is taken from the pool every frame, so the copy is not needed for isolation; backpressure is already enforced by `reserve()` (12 buffers). UNMEASURED cost; ESTIMATE 1-3 ms/frame.

### F6 (capture-queue blocking) — `waitUntilCompleted` per frame
`HorizonLockMetalRenderer.swift:178` blocks the capture queue until the GPU finishes (inside the 2.6 ms). The comment says it mirrors Core Image's old behaviour. Because `alwaysDiscardsLateVideoFrames = true` (service :4763), any stall > one frame interval drops a camera frame; the 1-2 dropped frames per take (MEASURED, 0.63 %) may or may not come from this (cause unproven). It is throughput headroom (60 fps, 4K), not latency: GPU time is unchanged, delivery would still happen after GPU completion.

### F7 (toggle latency) — session stop/start on every Horizon transition
`CameraCaptureService.swift:7006-7017` returns true if previous OR next uses the horizon pipeline, so any reconfigure while Horizon is active (also Horizon->Horizon) stops the session (:846). MEASURED 0.45-0.80 s stop->ready on 11 Pro. The stop exists for stability reasons: "old 4032x3024 graph still delivering into the new 1080p Horizon pipeline" (:830-833) and ICDBG1001A (media services reset on iOS 27.2 for Photo Horizon). Most toggles also change lens/format (wide -> ultra-wide max 4032x3024@30 per product decision), so a restart is needed anyway for those; only a toggle where activeFormat, lens and FPS are already identical could skip it.

### F8 (cold start) — first window after toggle is slow
11 Pro VIDLOG: first horizon window `fps` min 16.46, `render_ms` max 19.6 ms, window p95 up to 33 ms (MEASURED). Candidates (ESTIMATE, not isolated): PSO creation + `makeDefaultLibrary` + CVMetalTextureCache creation inside `HorizonLockMetalRenderer.init` (called when the processor is created at toggle, `HorizonLockFrameProcessor.swift:184`), pool growth beyond min 4 buffers (alloc 2.2 ms spike), first-use IOSurface mapping.

### F9 (photo) — decode + CI + re-encode on a new CIContext
`HorizonLeveling.swift:81` creates a `CIContext` per photo; the whole HEIC/JPEG is decoded, rotated, re-encoded (generation loss; handling of depth/gain-map/HDR metadata in the ImageIO re-encode UNVERIFIED). Roll is the 30 Hz main-queue gravity-only value at shutter press (controller :4775, :14302), not interpolated at the exposure timestamp and not the same estimator as video. No duration field in `photo_horizon_level_applied`, so cost is UNMEASURED.

### F10 (feature loss / consistency) — Horizon forces HDR off, EIS off, 8-bit
HDR is turned off automatically (HorizonLockHDRPolicy.swift:13-18; status text "HDR was turned off automatically for Horizon Lock", controller :3259-3264); EIS forced `.off` (VideoStabilizationPolicy.swift:222, :246) and the gyro shake path is disabled (STBOF1015A; HorizonLockFrameProcessor.swift:167, :676). Metal renderer is 8-bit only (`makeTexture` default case :263-266; test `testTenBitSourceFallsBackInsteadOfRendering`), 10-bit falls back to Core Image. This is documented behaviour, but it is a standing conflict with "never lower selected quality" for HDR users. EIS-off is plausible (hardware EIS warps the image including roll, so gravity roll no longer matches the pixels) — UNVERIFIED on device.

### F11 (minor) — per-frame overheads in the multiplexer
`CameraVideoDataMultiplexer.captureOutput` (:105-166): 3 lock/unlock pairs, 2x `CMSyncConvertTime` (once for `latestVideoHostSeconds`, again inside `deliverPreview`), a `CFEqual` of format descriptions each frame (:129-137), and the processor adds a third conversion (`hostTimestamp`). Individually microseconds, UNMEASURED. `resolveHorizonLockSupport` allocates a throw-away `CoreMotionHorizonLockSource()` (service :1338) per preflight.

### F12 (preview thermal cap) — not Horizon-specific but visible in 11 Pro trace
At `thermal serious` the preview consumer is capped at 24 fps with a 960 px drawable (`CameraPreviewProcessingCadence.resolve`). The only 11 Pro horizon run available (camera-r6) was entirely at `serious`, so its preview numbers (24 fps accepted, ~6 drops/s counted in `dropped_frames`) are cadence caps, not render failures. Recording FPS was unaffected (30.007 fps).

### Facts that were checked and are fine
- No CPU pixel copy in the preview path: appOwned buffer is retained (CameraPreview.swift:517-540).
- No format conversion: output pool format = source format (420f -> 420f) (HorizonLockFrameProcessor.swift:821-831); no BGRA round trip.
- Per-frame allocations are limited to the pool buffer and the CMSampleBuffer (format desc, attachments cached). 0.04 ms alloc.
- Single GPU pass per frame (luma + chroma in one command buffer); no second full-res render in preview and record: both consume the same buffer.
- Interpolated motion lookup at the frame's PTS, no wait for future samples (HZFAST2701). 1/508 fallback to "latest" on iPhone 18.

---------------------------------------------------------------------------
## 4. Apple API verification (SDK iPhoneOS27.0, headers)

| Fact | Result |
|---|---|
| `AVCaptureConnection.videoRotationAngle`, `isVideoRotationAngleSupported:` (iOS 17+) | VERIFIED (AVCaptureSession.h:1064-1091). Header notes rotation "does not necessarily result in physical rotation of video buffers", and Spring-2024 iPad front camera defaults to 180. Only cardinal values are used by this app; whether non-cardinal values are accepted is UNVERIFIED (app never sets them) |
| `AVCaptureDevice.RotationCoordinator.videoRotationAngleForHorizonLevelPreview/Capture` (iOS 17+) | VERIFIED to exist (AVCaptureDevice.h:3110-3127), documented as angles "relative to gravity"; whether they are continuous or quantized to 90 deg: UNVERIFIED (app treats them as cardinal). New in iOS 27: `videoRotationAngleRelativeToDeviceOrientation:` (:3140) |
| Any continuous "horizon lock"/"level" capture API | NOT FOUND: grep -i horizon over AVFoundation headers returns only RotationCoordinator and unrelated text. Apple's own Camera app "Action mode" horizon lock is not exposed (UNVERIFIED beyond header absence) |
| `AVCaptureVideoStabilizationMode`: Off, Standard, Cinematic, CinematicExtended, PreviewOptimized (17), CinematicExtendedEnhanced (18), LowLatency (26, "no additional latency, reduced FOV"), Auto | VERIFIED (AVCaptureDevice.h:3299-3315). `LowLatency` is the only mode documented as zero extra latency; whether its warp is compatible with software roll leveling (roll mapping assumes un-warped pixels) is UNVERIFIED and untested here |
| `AVCaptureVideoDataOutput.alwaysDiscardsLateVideoFrames` | VERIFIED (AVCaptureVideoDataOutput.h:237-244): YES drops frames captured while the delegate queue is blocked. App sets YES (service :4763) |
| `AVCaptureVideoDataOutput.automaticallyConfiguresOutputBufferDimensions` (13+) | VERIFIED; app disables preview-sized delivery for horizon (full-size) |
| `AVAssetWriterInput.transform` | VERIFIED (AVAssetWriterInput.h:311-317): static preferred transform, cannot change after writing started => cannot carry per-frame roll |
| `CMMotionManager.deviceMotionUpdateInterval` | VERIFIED header text: value "capped to certain minimum and maximum values", check delivered timestamps. App requests 1/120; actual rate on A13/A19: UNVERIFIED (not logged) |
| `CVMetalTextureCache` | VERIFIED: retain CVMetalTexture until finished (CVMetalTextureCache.h ~line 80, CVMetalTexture.h:40); textures age out after 1 s unless `kCVMetalTextureCacheMaximumTextureAgeKey` set; `CVMetalTextureCacheFlush` exists |
| `MTLSharedEvent` | present in Metal (MTLEvent.h; `MTLSharedEventListener.sharedListener` iOS 26+). Not needed for same-queue/same-device chains; CPU consumers (VideoToolbox/AVAssetWriter) still need the command-buffer completion handler |
| Single CMMotionManager per app guidance | UNVERIFIED (not in header) |
| 10-bit biplanar into Metal (`r16Unorm`/`rg16Unorm` per plane, 16-bit container, MSB aligned) | UNVERIFIED on A13 for IOSurface render targets and for our pool; needs a device test |

---------------------------------------------------------------------------
## 5. Ranked optimisation proposals

Each: gain (ESTIMATE unless a measured baseline exists), risk to correctness, how to measure on 11 Pro. Common measurement harness: launch with `-ShotGuideUITestPerformance` (CameraPerformanceProbe.enabled; stages captureToCallback, callbackWork, previewQueueWait, previewEncode, previewGPU, previewInputToGPUCompletion, previewInputToPresentation; ShotGuide/CameraPerformanceProbe.swift:44-48) plus `-ShotGuideUITestNoPreferencePersistence`; scene fixed, same thermal start (nominal), 3x10 min A/B, 11 Pro first, then 18 (docs/development-validation.md §performance, rules §4 "전후 비교", record frame interval/drop, p50/p95, thermal, memory). Existing events: `horizon_lock_frame_metrics`/`_path` (render_ms, p50/p95_render_ms, metal_render_ms, frames_*), `lut_preview_heartbeat` (max/last_input_to_completion_ms, dropped_frames, thermal_state), `video_delivery_lag`, `horizon_lock_recording_finished` (dropped_video_frames), `camera_mode_change_requested` -> `horizon_lock_pipeline_ready`/`camera_start_ready`. Add one new field per change (listed below) rather than new per-frame logs.

| # | Change | Expected gain | Correctness risk | Measure |
|---|---|---|---|---|
| 1 | Keep source+destination `CVMetalTexture` alive until command-buffer completion (F1). Optionally also set a texture-cache max-age and flush on format change | none for speed; removes a latent wrong/black-frame hazard | very low | HorizonLockMetalRendererTests (existing: black-luma, rotation block, matches CI), then 30 min horizon soak on 11 Pro: `nil_render_failed`, `metal_fallbacks`, saved-file black-frame validator already used in RECSP/OISAU runs |
| 2 | Stop calling `prefetch()` unconditionally (F2). Start Core Motion on the Horizon *tap* (controller, before preflight) so its first-sample latency overlaps the 0.1 s preflight + ~0.4 s restart; keep a short idle linger (e.g. 10 s) so quick off/on toggles stay warm. Merge the 30 Hz level monitor and the 120 Hz horizon source into one CMMotionManager | saves a permanent 100-120 Hz wakeup + estimator cost when OFF; no change to toggle time if motion start (<~50 ms ESTIMATE) hides under the restart | low; must keep `consumePrefetched` adoption semantics and gravity reference; photo-level HUD must keep working | New field `motion_first_sample_ms` (tap -> first sample); CPU via Instruments Time Profiler / `os_signpost` on the motion queue; A/B idle camera 10 min horizon OFF, thermal + battery; keep `horizon_lock_pipeline_ready - camera_mode_change_requested` unchanged-or-better |
| 3 | Drop the memcpy in `BufferedMovieMediaSink.copyVideo` for appOwned frames; retain the CMSampleBuffer in the queue, bounded by existing `reserve()` (12). Make the processor pool `MetalCompatibility` + minimum ~8 and pre-allocate | ESTIMATE 1-3 ms/frame CPU on capture queue and ~0.9 GB/s DRAM traffic saved at 30 fps (5.2 MP); more at 60 fps / 4K | low-medium: pool growth (memory = up to 12 x 7.8 MB = 94 MB, same bound as today); must preserve backpressure failure behaviour and pacing copies (`pacedCopy` only changes timing) | `callbackWork` stage p50/p95 before/after; `shared_movie_encoder_queue_drained.peak_video_buffers`; memory (Instruments Allocations); `dropped_video_frames` per take over >=10 takes of 2 min; saved-file PTS/FPS validator |
| 4 | Warm the renderer: build one shared `HorizonLockMetalRenderer` (library, 3 PSOs, texture cache) at camera start for Video/Photo when Horizon is available, not at toggle time; run one dummy render + pre-allocate pool buffers | ESTIMATE 10-50 ms off toggle and removes the first-window stall (MEASURED symptom: 16.5 fps window, 19.6 ms max render, p95 33 ms) | low (PSO/memory only); memory +~4 pool buffers | new timing marks in `horizon_lock_pipeline_ready` (`renderer_init_ms`, `first_render_ms`); first-window `fps` and `render_ms` max in `horizon_lock_frame_metrics` over >=20 toggles |
| 5 | Async completion: drop `waitUntilCompleted`; encode, `addCompletedHandler`, hand the frame to preview/writer from a serial completion queue (depth 2-3 in flight, same PTS order) | capture-queue CPU back by ~2.3 ms of the 2.7 ms (ESTIMATE); latency about equal (GPU time dominates, +0.1-0.3 ms hop); main benefit is 60 fps/4K headroom and fewer late-frame drops | medium: ordering, buffer lifetime (see #1), `forcePassthrough/stop()` races, cardinal orientation boundary logic uses processor state; needs backpressure rule (drop vs block) that never reduces FPS silently (CRITFL1005) | `metal_render_ms` (will fall to encode-only), `callbackWork`, `dropped_video_frames`, `previewInputToPresentation`; 11 Pro 1080p60 and 4K30 horizon runs (currently unmeasured) |
| 6 | Avoid stopping the session when lens, activeFormat, FPS and graph are unchanged (F7): same-graph warm reconfigure; keep stop path for format/graph changes and iOS 27.2 Photo Horizon (ICDBG1001A) | ESTIMATE 0.3-0.4 s on repeat toggles (stop/start part of the MEASURED 0.45-0.80 s); no gain when the toggle changes lens/format (common first toggle: wide -> ultra-wide 4032x3024@30) | HIGH: documented media-services reset (ICDBG1001A) and old-graph-into-new-raster crash (:830-833); gate behind a flag, only when `activeFormat` identical, feature-flag per OS | `camera_mode_change_requested` -> `horizon_lock_pipeline_ready`, >=20 toggles per case, p50/p95 vs the MEASURED 0.45-0.80 s baseline; run the existing ICDBG repro; zero `horizon_lock_runtime_failed` |
| 7 | Preview without a leveled intermediate when NOT recording: Metal preview pass samples the source frame with the same `HorizonLockTransform`; render the 5.2 MP leveled buffer only while recording (or when another consumer needs processed frames) | ESTIMATE ~0.5-1 ms GPU/frame and ~0.5 GB/s DRAM saved while previewing at 30 fps; larger at 60 fps; lower thermal | medium: preview/record parity (same transform struct, same PTS roll) must be bit-for-bit consistent in geometry; handoff at record start must not glitch; LUT/analysis overlays currently assume processed frames | `previewGPU`, `previewInputToGPUCompletion`, thermal state progression over 20 min, A/B power; pixel parity test (existing Metal-vs-CI test pattern) preview vs saved frame |
| 8 | Motion timing calibration: look up roll at PTS + k (k = half exposure/readout, ESTIMATE 8-17 ms at 30 fps) and log residual; no extrapolation beyond the newest sample | accuracy, not latency: error = angular rate x offset (e.g. 90 deg/s x 10 ms = 0.9 deg) | low-medium; wrong sign/size would worsen leveling | Motorised turntable or hand-roll with an on-screen horizon chart at known rate; sweep k in {-10..+20 ms}; compare saved-frame edge angle vs gyro roll; new fields `motion_age_ms` (frame host time minus newest sample time) and `sample_interval_ms` (verify the real Core Motion rate) in `horizon_lock_frame_metrics` |
| 9 | Photo path: shared long-lived `CIContext` (Metal), roll interpolated from the shared motion timeline at `AVCapturePhoto.timestamp` rather than gravity at button press; avoid second lossy encode where the original is already crop-aligned (needs a decision on HEIC re-encode quality); log duration | ESTIMATE: removes per-photo CIContext creation (tens of ms) and improves roll alignment while moving; re-encode cost unknown until measured | medium: HDR/gain-map/depth metadata through ImageIO re-encode UNVERIFIED | Add `duration_ms` (decode/render/encode split) to `photo_horizon_level_applied`; 20 photos on 11 Pro; compare saved HEIC metadata and a horizon-chart accuracy test |
| 10 | 10-bit path in the Metal renderer (r16Unorm/rg16Unorm planes) so Horizon no longer forces HDR off | quality (CRITFL1005), not speed; Core Image fallback is slower than Metal (no 10-bit measurement exists) | medium: UNVERIFIED render-target support / range scaling on A13; colour attachment propagation | `HorizonLockMetalRendererTests` ten-bit parity vs CI; saved-file full decode + colour readback validator |
| 11 | Crop policy (F3/F4): make the roll budget an explicit product setting (e.g. 15 deg = 1.311x, 58 % px; 30 deg = 1.533x) and define behaviour beyond the budget (clamp/hold, or accept edge smear) | up to +37 % linear output resolution at 15 deg vs 30 deg (computed, geometric) | product decision; clamping changes the "360" promise | geometry unit tests (HorizonLockGeometryTests); on-device >30 deg roll clip to see the actual wedge; saved raster readback |
| 12 | Minor: collapse duplicate `CMSyncConvertTime`/lock work in the multiplexer; reuse one `CoreMotionHorizonLockSource.isAvailable` instead of allocating per preflight | microseconds, ESTIMATE | very low | `callbackWork` |

Rejected / not valid:
- Motion prediction or extrapolation to "hide sensor latency": wrong for leveling (the pixels were captured ~30-60 ms ago; the correct correction is the roll at that moment, which the code already uses). It would only help a HUD overlay, not the image.
- Transform metadata (QuickTime matrix) for the per-frame roll: static per track, set before writing (AVAssetWriterInput.transform). Not equivalent. The only legitimate use is the existing cardinal rotation (HorizonLockRecorder.swift:421).
- Rotating only the preview layer while saving unrotated pixels: breaks "file is leveled" (Photos/other players ignore any extra data).
- Hardware stabilisation as horizon lock: no such API in the 27.0 SDK headers; `LowLatency` stabilisation is only a possible EIS companion (untested interaction with roll mapping).

---------------------------------------------------------------------------
## 6. Recommended implementation order (small, safe steps)

1. F1 fix (retain CVMetalTextures) + unit test that destroys source/destination mid-flight is not possible, so rely on existing renderer tests + soak. No behaviour change.
2. Instrumentation only (one commit): `horizon_lock_frame_metrics` add `motion_age_ms`, `sample_interval_ms`, `copy_ms` (recorder), `wait_ms` (GPU wait); `horizon_lock_pipeline_ready` add `renderer_init_ms`, `motion_first_sample_ms`, `tap_to_ready_ms`; `photo_horizon_level_applied` add `duration_ms`. Then take the missing baselines on 11 Pro: 1080p60, 4K30, 4032x3024@30 for 10 min each at nominal thermal; 20 toggles; 20 photos.
3. F2: remove unconditional prefetch; start motion at tap; idle linger. Verify toggle time unchanged-or-better.
4. #3 (drop memcpy) with memory + drop checks.
5. #4 warm renderer + pool.
6. #5 async completion (after #1 and the baselines show the capture queue is a bottleneck at 60 fps/4K; otherwise skip).
7. #7 preview-only bypass, then #6 conditional no-stop toggle behind a flag, each with 11 Pro A/B and the ICDBG repro.
8. Product decisions needed from the owner before any code: crop budget (F3/F4), HDR/10-bit and EIS coexistence (F10).

Open measurement gaps (do not report as done): horizon-on `video_delivery_lag` on 11 Pro; display latency; GPU/CPU/thermal cost of Horizon vs OFF; 60 fps and 4K horizon on 11 Pro; photo-path duration; actual Core Motion delivery rate; behaviour beyond 30 deg roll.
