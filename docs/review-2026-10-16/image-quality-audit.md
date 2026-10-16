# BOKKI CAM image-quality audit (read-only) - NIGHT1016A

Scope: night photo, Cinematic video, Portrait, LUT pipeline, camera tuning. No repo file edited, nothing built, no device touched.
Evidence: source in `/Users/u_mo_c/Documents/taption cam`, SDK headers `iPhoneOS27.0.sdk/.../AVFoundation.framework/Headers` (cited as H:file:line), logs `/private/tmp/SG2801-devlogs/PRVNO1015A/camera-r6.jsonl` (iPhone 11 Pro, iPhone12,3) and `iphone18/camera18.jsonl` (iPhone19,7).
Convention: UNVERIFIED = could not be confirmed from header, log or a fetched Apple page. No parity with Apple Camera is claimed anywhere below.

## 0. Cross-cutting findings (read first)

1. Apple's Night mode, Deep Fusion, Smart HDR and Photographic Styles have no switch in any public header. `grep -i night` over all AVFoundation headers returns only a reaction-effect name (H:AVCaptureReactions.h:62). The only public lever is `photoQualityPrioritization` (+ `maxPhotoQualityPrioritization` on the output). Apple's WWDC21 text says it is "a hint" and AVCapturePhotoOutput "chooses the most appropriate algorithm for the current scene" (https://developer.apple.com/videos/play/wwdc2021/10247). An Apple Developer Forums thread asking how to use Night mode from AVFoundation (Oct 2020) has no answer (https://developer.apple.com/forums/thread/665022). Conclusion: an app cannot force or even detect the system multi-second Night capture.
2. The app already requests the maximum public setting for photos: output max = `.quality` (CameraCaptureService.swift:5292 via StillPhotoOutputQualityPlan.resolve, StillPhotoOutputQualityPlan.swift `maxPhotoQualityPrioritization: .quality`), per-shot `.quality` (default arg at :7294, applied :7363). Log readback confirms: `photo_shutter_sound_configured.quality_prioritization = AVCapturePhotoQualityPrioritization(rawValue: 3)` (3 = quality) on iPhone 11 Pro builds 25 and 27, codec heif, 4032x3024. So "requested vs applied" is NOT the cause; the request is already at the ceiling.
3. Portrait on BOTH devices runs on a single physical `builtInWideAngleCamera` (log `camera_device_configuration_readback`: `sensor_virtual=false`, type Wide) and every portrait entry logs `preview_depth_output_unavailable fallback=vision_person_segmentation` (33x on 11 Pro, 1x on 18) with `portrait_preview_effects_state mask=unavailable state=subject_pending`. A single wide camera has no `supportedDepthDataFormats`; the app then silently falls back to Vision person segmentation. This is the biggest gap against "Apple-level portrait".
4. The recorded-file LUT is a post-record re-export (`AVMutableVideoComposition(applyingFiltersTo:)` + `AVAssetExportPresetHEVCHighestQuality`, CameraLUTVideoProcessor.swift:134 and :340-352), not a live write. The live preview path makes a full-resolution CPU memcpy of every accepted frame (CameraPreview.swift:520-543, copy at :796-830). Both contradict goal 4 as phrased.
5. The preview cadence policy lowers preview fps/drawable under thermal states (Packages/CameraPreviewKit/Sources/CameraPreviewCore/CameraPreviewProcessingCadence.swift:63-100: serious = 24 fps + 960 px drawable, fair = 30 fps + 1440 px, nominal = 30 fps). In the 11 Pro log 403 of 558 LUT heartbeats were at `thermal_state=serious, processing_fps_cap=24`. This is a silent preview-quality reduction under CRITFL1005 (rules say only buffers/queues/paths may be adjusted, not selected function/quality). Preview vs recorded file are different things, so flag it as a policy conflict to be decided by the owner, not as a bug.

---

## 1. Night mode (low-light photo)

### Current state
- Photo mode: `sessionPreset = .photo` (CameraCaptureService.swift:4760), physical back lens chosen by zoom, not the virtual triple (:8120-8130; log `sensor_type=BuiltInWideAngleCamera, sensor_virtual=false` for photo on 11 Pro, 106 readbacks wide / 82 ultra-wide / 43 tele).
- Output flags from `StillPhotoOutputQualityPlan.resolve`: ZSL ON when supported, responsive capture ON (requires ZSL), fast-capture-prioritization OFF, auto-deferred only for 20-40 MP (not on 12 MP A13), CADC ON (:5266-5314).
- `automaticallyEnablesLowLightBoostWhenAvailable = true` for every mode (:5355-5357). That is a VIDEO/preview feature (H:AVCaptureDevice.h:2041-2048), not photo Night mode. Log: `movie_frame_rate_readback.low_light_boost_enabled=false` on both devices (readbacks are at 25 ms exposure, bright enough).
- Burst merge (`CameraBurstMerger`, CameraProcessing.swift:767) is quality-lab only: `recordQualitySampleIfEnabled` (CameraCaptureController.swift:11967) is gated by `qualityLabEnabled`; the doc comment says production keeps AVFoundation's native result. So no app-side night stacking is shipped.
- Exposure caps: Horizon-lock video caps `activeMaxExposureDuration` to 1/240 with a low-light relax task (:5389-5420). It is gated on `singleCameraMode == .video`, and restored otherwise (:5381-5388), so it does not touch photo. Manual exposure (`setExposureModeCustom`) is only in manual mode.
- Logged low-light facts (11 Pro): ISO reaches 3073 (format max) with exposure 33-66 ms in `camera_device_configuration_readback` (335 rows; max exposure 0.0665 s). So dark scenes were seen by the sensor. There is NO per-photo log of exposure, ISO, `photoProcessingTimeRange`, or EXIF exposure time, so a "night engaged" claim cannot be proven or disproven from today's logs (only 2-3 `photo_native_request_begin` rows exist; one HEIF source was 654 KB at 12 MP, `photo_metadata_embedding_completed`).

### Apple API facts
- `maxPhotoQualityPrioritization` default `.balanced`; per-capture value may not exceed it (H:AVCapturePhotoOutput.h:344). `photoQualityPrioritization` description: techniques "reduce noise, preserve detail in low light, freeze motion"; `.quality` = willingness to wait "perhaps significantly" longer (H:AVCapturePhotoOutput.h:1380). `photoProcessingTimeRange` on the resolved settings tells expected processing time (same header, line ~402-414 discussion; WWDC21 https://developer.apple.com/videos/play/wwdc2021/10247).
- Zero shutter lag: "Enabling zero shutter lag reduces or eliminates shutter lag when using Balanced or Quality at the cost of additional memory... The timestamp of the AVCapturePhoto may be slightly earlier than when capturePhoto was called... isn't available when using manual exposure or bracketed capture." (H:AVCapturePhotoOutput.h:699). iOS 17+ apps get ZSL automatically when supported.
- `isAutoStillImageStabilizationEnabled` is deprecated and "no longer provides meaningful information" (H:AVCapturePhotoOutput.h:402, :1392).
- Video-side low light: `lowLightBoost*` (H:AVCaptureDevice.h:2018-2048; may drop frames on switch) and NEW iOS 27 `AVCaptureConnection.automaticallyEnablesLowLightVideoNoiseReduction` (H:AVCaptureSession.h:1275-1288, default true for movie file output connections, formats flagged by `lowLightVideoNoiseReductionSupported` H:AVCaptureDevice.h:4126-4131).
- Bracketing / RAW: `AVCapturePhotoBracketSettings`, Bayer RAW and Apple ProRAW (`isAppleProRAWSupported`, used at :4822-4826) exist, but RAW/bracket skip the system multi-frame fusion (H:AVCapturePhotoOutput.h:1390 "Bayer RAW photos may not be processed") and ZSL is unavailable with bracketing.

### Gap
- What the owner sees ("night mode does not engage") cannot be fixed by an API call: the system decides, and nothing public reports it. Apple Camera uses private capture-time logic (long multi-frame exposure with on-screen timer, private tone mapping); a third-party app gets, at best, the same Smart-HDR/Deep-Fusion-class fusion that `.quality` triggers on A13. Do not promise parity.
- Candidate app-side causes that can reduce fusion depth, all UNVERIFIED (no A/B data exists):
  a. ZSL + responsive capture ON for `.quality`: ZSL pulls the already-buffered frames at tap time; Apple documents the cost (timestamp earlier, memory) but does not say whether long-exposure Night captures are suppressed. A/B needed.
  b. Photo runs on a physical lens, not the virtual triple (log). Whether the virtual device gets different fusion on A13 is UNVERIFIED; Apple's own Night mode on iPhone 11 Pro is documented for the Wide camera only (UNVERIFIED, from memory, no URL fetched).
  c. Face-driven AE (portrait only) and EV bias are not involved in Photo (bias 0.0 in all 335+446 readbacks).
- Misleading comment/behaviour: NGHTHZ2801 (:5351) states the setting enables "night mode"; it only enables video low-light boost.

### Recommended changes (small, safe, ordered)
1. Add measurement first (no behaviour change): in `performNativePhotoCapture` (CameraCaptureService.swift:2071-2135) and `PhotoCaptureDelegate` (CameraPhotoCaptureDelegate.swift:47-61, :140-185) log per shot: device.iso, device.exposureDuration, `resolvedSettings.photoProcessingTimeRange`, `photoOutput.isZeroShutterLagEnabled/isResponsiveCaptureEnabled`, EXIF ExposureTime/ISO from `photo.metadata`, `device.isLowLightBoostEnabled`, lens type, `didCapturePhotoFor` -> `didFinishProcessingPhoto` wall time. Expected visible effect: none; makes night claims testable.
2. A/B switch (debug flag only, not user-facing): variant B = ZSL and responsive capture OFF for the lens/scene when `device.iso > 0.45*maxISO || exposure > 1/30` (same predicate as :2223). Keep `.quality`. Compare `photoProcessingTimeRange` upper bound, delivered EXIF exposure, and shadow noise on a tripod scene vs Apple Camera. If B yields materially longer processing + cleaner shadows, make it the low-light behaviour; this does not reduce selected quality, so CRITFL1005 holds. Target: PHOTO block in `StillPhotoOutputQualityPlan.resolve` (needs a scene-dependent input) or a runtime toggle in `configurePhotoQualityPipeline` (:5266; note ZSL changes need a session transaction per H:699).
3. Optional A/B: let Photo use the virtual back camera (builtInTripleCamera) when zoom allows instead of physical lens (:8120). Risk: lens-switch behaviour and existing zoom/lens UI contracts; measure only.
4. Honest UI: if the system gives no indication, show "processing" using `photoProcessingTimeRange` (WWDC21 guidance) instead of claiming Night. Rename the NGHTHZ comment/label (video low-light boost).
5. Video low light on iOS 27 only: keep `automaticallyEnablesLowLightVideoNoiseReduction` at its default (true for movie file output); do not disable. If a custom writer replaces AVCaptureMovieFileOutput (Horizon/LUT paths), the system default is NOT applied (H:AVCaptureSession.h:1282 says default is for movie file output connections) - set it explicitly guarded by `#available(iOS 27, *)` and `isLowLightVideoNoiseReductionSupported`. Power cost is documented ("at the cost of additional power").
6. Only if the owner wants more than the system gives: ship the existing `CameraBurstMerger` (Vision translational registration + average, CameraProcessing.swift:767) behind an explicit "Multi-frame night" shot with a visible capture time and ProRAW/bracket-free 8-frame limit. This is an app-made approach (similar in spirit to open-source HDR+/multi-frame stackers); fidelity is clearly below Apple Night/Deep Fusion; ghosting and A13 memory/time cost are real; UNVERIFIED expected gain. Not recommended before steps 1-2 data.

### Risk
Steps 1,4: none. Step 2: may lengthen low-light shutter-to-delivery; must not regress normal-light shot-to-shot (guard with the low-light predicate). Step 5: power/thermal. Step 6: heavy.

### How to measure on iPhone 11 Pro
Tripod, 3 lux-ish scene (same scene, Apple Camera Night vs app step-2 A/B vs current): record per-shot log from step 1; compare EXIF exposure, `photoProcessingTimeRange`, shot-to-shot time, noise (SD in a flat shadow patch) and a blind comparison. Run in `nominal` thermal state; log thermal state with each shot.

---

## 2. Cinematic video

### Current state
- Uses the public Cinematic Video capture API correctly: `AVCaptureDeviceInput.isCinematicVideoCaptureEnabled = true`, `simulatedAperture` from `format.min/maxSimulatedAperture`, `AVCaptureMetadataOutput` with `requiredMetadataObjectTypesForCinematicVideoCapture`, tracking/fixed focus via `setCinematicVideoTrackingFocus(...)` / `setCinematicVideoFixedFocus(...)` (CameraCaptureService.swift:6087-6140, :4175-4275). Format is picked from formats with `isCinematicVideoCaptureSupported` (:6416, :6444, resolveCinematicDevice :8001-8062). Depth data output is removed when cinematic is active (:4783-4787), as the header requires.
- Evidence on iPhone 18 Pro Max (camera18.jsonl): `cinematic_device_inventory` shows only the Wide camera with 12 cinematic formats, zoom 1.0-3.0, 3840x2160, 24-30 fps; ultra-wide, tele and virtual cameras report 0. `cinematic_capture_enabled simulated_aperture=2.8`. Stabilization `cinematicExtended` on recording.
- Evidence on iPhone 11 Pro (camera-r6.jsonl): zero `cinematic_*` events (never started). UNVERIFIED whether any 11 Pro format reports `isCinematicVideoCaptureSupported`; Apple's WWDC25 session only says Dual Wide (back) and TrueDepth (front), 1080p/4K at 30 fps (https://developer.apple.com/videos/play/wwdc2025/319/) and that the feature began on iPhone 13. A13 is very likely unsupported in hardware; the app code path would throw `unsupported("시네마틱 비디오")` (:6087-6095).
- A software fallback exists for LUT/blur on non-Cinematic video: Vision person segmentation (CinematicBackgroundLUTRenderer / `visionBackgroundMask`, CameraLUTVideoProcessor.swift:226-280) with a 720 px analysis cap. It is NOT a Cinematic-mode substitute.
- Missing public API use: `cinematicVideoCaptureSceneMonitoringStatuses` is never observed (grep: no hit in ShotGuide/). `isCinematicVideoMetadataCaptureSupported` (iOS 27) is not read.

### Apple API facts
- H:AVCaptureInput.h:418-436 (capture, aperture, depth output forbidden), H:AVCaptureDevice.h:1376-1403 (focus modes/methods), :2828-2835 (scene monitoring: "scene is too dark" hint), :3993-4033 (format support, zoom range, frame-rate range, iOS 27 metadata capture support). WWDC25 session: movie file output stores disparity + metadata for non-destructive editing with the Cinematic framework; video data output and preview layer receive the effect baked in; `notEnoughLight` is the only status (https://developer.apple.com/videos/play/wwdc2025/319/).
- Apple Camera's Cinematic mode uses the same capture primitives plus private UI/ML tuning; the public API is Apple's own Cinematic pipeline, so on supported hardware the capture-side depth/rack-focus quality is the system one. What is not replicable: Apple Camera's exact subject-selection UX tuning and Photos app editing.

### Gap
- On A13 the feature is hardware-absent; the app cannot offer system Cinematic there. A software "pseudo-cinematic" (Vision segmentation blur) would be visibly worse (edge halo, no depth continuity, no rack-focus) and heavy on A13; do not label it Cinematic.
- On supported devices: no low-light hint, no use of `videoFrameRateRangeForCinematicVideo`-based UI beyond fps reconcile, cinematic is available only on the Wide lens on iPhone 18 per the log (hardware/format reality, not an app bug).

### Recommended changes
1. Observe `device.cinematicVideoCaptureSceneMonitoringStatuses` (KVO) in Cinematic mode and surface "Not enough light" (CameraCaptureService near :6133; publish via the existing Cinematic status object, not per-frame @Published, per engineering-rules §4). Visible effect: user knows why subject tracking is poor. Risk: low.
2. On iPhone 11 Pro, hide or disable Cinematic with an explicit "not supported by this camera hardware" reason using `format.isCinematicVideoCaptureSupported` across `device.formats` (already computed in `cinematic_device_inventory`); record the unsupported reason separately from success (AGENTS.md MCOPT-style evidence separation). Do not substitute a software blur silently.
3. iOS 27: read `isCinematicVideoMetadataCaptureSupported` and log it; decide later whether metadata-only capture helps the LUT derivative path (it already reads disparity via `CinematicDisparityMaskProvider`).
4. Keep depth output removed while cinematic is enabled (already correct).

### Risk
Low for 1-3. 

### How to measure
iPhone 18: scene dark/bright, log the scene status transitions and compare with Apple Camera. iPhone 11 Pro: enumerate `device.formats` on all back/front devices and log the count with `isCinematicVideoCaptureSupported` once (expected 0, UNVERIFIED).

---

## 3. Portrait mode

### Current state
- Intended pipeline: Portrait requests `isDepthDataDeliveryEnabled`, `isPortraitEffectsMatteDeliveryEnabled` on the output (CameraCaptureService.swift:4846-4850) and per shot (:7353-7362), selects a depth-capable photo format (`preferredPhotoFormat(requiresDepth: true)` :5913, :6149-6180) and an `AVCaptureDepthDataOutput` for the preview (:5156-5245), then renders effects in app: `PortraitEffectsRenderer`, `PortraitLightingRenderer` (Packages/CameraQualityKit/Sources/CameraMediaProcessing), depth normalization `PhotoDepthMapNormalizer.swift`, depth-quality gate `value.depthDataQuality == .high` (CameraPhotoCaptureDelegate.swift:74).
- Reality in logs: the chosen device is `builtInWideAngleCamera`, non-virtual, on both phones (log rows above), so `supportedDepthDataFormats` is empty and `preview_depth_output_unavailable` fires on every portrait start; mask source falls back to Vision (`portrait_preview_effects_state mask=vision_person_segmentation` on 18, `mask=unavailable state=subject_pending` on 11 Pro for all 30 rows). The 11 Pro log has no `photo_native_request_begin` in portrait mode, so portrait stills with depth/matte were never exercised there.
- Device selection logic: only Photo mode gets the "pick physical lens by zoom" branch (resolveDevice, :8120). Portrait goes through `settings.lensID` first (:8132-8135); a physical `lensID` carried over from Photo/lens picker leaves Portrait on that physical wide. The exact carry-over source in `CameraCaptureController` was not traced to a line (UNVERIFIED which assignment, candidates: lens memory, `capability.lenses` selection at CameraCaptureController.swift:3099, :3318).
- Also: `device.automaticallyAdjustsVideoHDREnabled = (mode == .portrait)` (:5694) and face-driven AF/AE enabled in portrait (:5422-5440) are sound uses of public API.

### Apple API facts
- Depth/portrait-effects-matte delivery is available only on depth-capable devices/formats: `AVCaptureDeviceFormat.supportedDepthDataFormats` non-empty and `isPortraitEffectsMatteStillImageDeliverySupported` (H:AVCaptureDevice.h:3731-3738, AVPortraitEffectsMatte.h). Output property `isDepthDataDeliverySupported` depends on the current session config (device/format); apps must set `isDepthDataDeliveryEnabled` before `isPortraitEffectsMatteDeliveryEnabled` (done).
- `isDepthDataFiltered` default YES (fills holes, H:AVCapturePhotoOutput.h:1486).
- Also public: system video effects Portrait Effect (`AVCaptureDevice.isPortraitEffectEnabled`, `activeFormat.isPortraitEffectSupported`, H:AVCaptureDevice.h:2546-2571, 3835-3855), Studio Light (H:3861-3908) and Background Replacement (H:2653-2670, 3940-3950). These are user-toggled in Control Center (class-level `...Enabled` read-only for apps; the header text refers to the NSCamera*Enabled Info.plist keys) and apply to video frames; apps cannot turn them on programmatically - UNVERIFIED beyond header text, not fetched from Apple docs. They are not a still-photo portrait solution.
- Semantic segmentation mattes (hair/skin/teeth/glasses; WWDC19 https://developer.apple.com/videos/play/wwdc2019/260/) exist for refinement of Portrait stills on supported devices (UNVERIFIED which A13 conditions).
- Not replicable: Apple Camera's Portrait lighting (Natural/Studio/Contour/Stage), depth-of-field simulation tuning, and Photos' re-editable depth are private; the app's `PortraitLightingRenderer` is its own approximation.

### Gap
- The main defect is device choice: Portrait never uses a depth-capable camera on the 11 Pro/18 logs. With `fallback=vision_person_segmentation` there is no real depth, no Apple portrait-effects matte, no hair/edge-quality matte: visible edge halos, wrong blur on non-person subjects. Apple's matte is "tuned for high quality portrait effects rendering" (H:AVCaptureDevice.h:3736).
- The 11 Pro depth hardware that matters: rear Dual Wide / Triple virtual devices (and TrueDepth on the front); the log shows `BuiltInTrueDepthCamera sensor_virtual=true` rows (37), so the front path has depth-capable hardware available.

### Recommended changes
1. Force a depth-capable device in Portrait: in `resolveDevice` add a Portrait branch before the `lensID` branch: back = `builtInDualWideCamera`/`builtInTripleCamera`/`builtInDualCamera` whose `activeFormat`/some format has non-empty `supportedDepthDataFormats` (reuse `StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(requiresDepth:true)`), front = `builtInTrueDepthCamera`; drop a stale physical `lensID` and surface the chosen lens in the UI. Zoom/lens picker should then address the virtual device's zoom factors (display multiplier already handled, rules §3 ZMPHYS2801). Target: CameraCaptureService.swift:8120-8135 + CameraCaptureController lens carry-over (:3099, :3318). Expected visible effect: `preview_depth_output_configured source=avdepthdata`, `portraitEffectsMatte` present in photo payload, much cleaner subject edges.
2. Log, per portrait shot: `isDepthDataDeliverySupported`, `isPortraitEffectsMatteDeliverySupported` (output), `depthDataQuality`, `depthDataAccuracy`, matte pixel size, plus the mask source actually used for the final render (`portraitBackgroundMaskSource` exists at :2196; keep).
3. Make fallback explicit, not silent: if no depth device is available (e.g. user pinned an unsupported lens), show "Depth unavailable - using person segmentation" in the UI and tag the file metadata (the file already carries `portraitBackgroundMaskSource`).
4. Use portrait-effects matte as the primary mask and Vision only for refinement (already the priority order in `CameraMaskCompositor.selectBackgroundMask`; verify matte reaches the final render by checking `photoPayload.portraitEffectsMatte` non-nil in logs).
5. Optional: when `AVCaptureDevice.isPortraitEffectEnabled` is already true system-wide (read-only class property) skip app-side software blur on video preview to avoid double processing (UNVERIFIED behaviour; measure).

### Risk
Step 1 changes lens behavior (virtual device zoom, depth format restricts photo/video format, `isZeroShutterLagSupported` may flip off with depth delivery per H:AVCapturePhotoOutput.h:689). A13 memory/thermal with a depth output + video data + photo: measure. Depth only works with `AVCaptureSession` not MultiCam.

### How to measure
iPhone 11 Pro, portrait on a person at 1.2 m and 2.5 m: log `preview_depth_output_configured`, matte presence, `depthDataQuality`; compare edge quality against Apple Camera Portrait with 100% crop; record preview fps and `last_gpu_execution_ms`/thermal during 2 minutes.

---

## 4. LUT pipeline (preview + recorded file)

### Current state
- Preview: `AVCaptureVideoDataOutput` -> `CameraSensorDriver` (CameraPreview.swift:122) -> CPU memcpy into a pooled IOSurface buffer per accepted frame (:520-543, `makeOwnedPixelBuffer` :726-795, `copyPixelBuffer` :796-830), -> `CameraLUTPreviewView` (CameraLUTPreview.swift) with `CIContext(mtlDevice:)` rendering a `CIImage(cvPixelBuffer:)` through `CIColorCubeWithColorSpace` (Packages/CameraLUTKit/.../CameraLUTRender.swift:124-135) to an `MTKView` drawable (:949-982). Cube is a 64^3 RGBA float `Data` passed as `inputCubeData` on every frame (CameraLUTRender.swift:104-135; prepared once, but the NSData is bound to the filter each frame). Input colour space forced to sRGB for cube domain (CameraLUTRender.swift:55-70); display/HDR colour handled via `CameraPreviewDisplayColorPlan`.
- Pixel format: `VideoDataPixelFormatPolicy` prefers 420f (full-range) then 420v, 10-bit 420v-x only for HDR (VideoDataPixelFormatPolicy.swift:4-17). Log shows `lut_color_basis=recorded_video`, `source_color_range=full`, ITU_R_709. (Device `sensor_pixel_format 875704438` = '420v' in `camera_device_configuration_readback` is the activeFormat media subtype, not the data-output format; UNVERIFIED whether this is the same for the data output.)
- Recorded file: AVCaptureMovieFileOutput records unprocessed video; LUT is applied afterwards as a derivative export (CameraLUTVideoProcessor.swift:134 `CameraLUTVideoProcessor`; :340-352 `AVAssetExportPresetHEVCHighestQuality`; callers CameraCaptureController.swift:10209 etc.). Derivative generation is skipped when `prioritizeDurableSave`. Horizon-lock/PiP/dual paths have their own Metal/CI writers but not a general live LUT recorder.
- Preview perf on A13 (camera-r6.jsonl, 558 heartbeats): GPU median 2.1 ms, p95 87 ms, max 104 ms; input-to-completion median 30 ms, p95 552 ms; render extent mostly 3024x4032 (photo-sized frames, 499 rows) vs 1972x2630/1128x1504 for video; session counters: received 9141 / accepted 7308 / dropped 1877 (20%), 1544 dropped of 1938 in one session; thermal serious in 72% of heartbeats (caps 24 fps). On iPhone 18: GPU median 0.65 ms, p95 4.6 ms, i2c p95 45 ms, drops 0.3-10%. `lut_preview_render_failure reason=sensor_frame_stalled` 37x on 11 Pro (build 22), `lut_preview_native_fallback_requested` 4x.
- Caveat: those heartbeats mix modes (photo-size LUT preview, Portrait with Vision work). The p95 87-104 ms GPU spikes coincide with the full-res frames and segmentation, not pure LUT.

### Apple API facts
- `AVCaptureVideoDataOutput.availableVideoPixelFormatTypes`/`videoSettings` pixel formats; Metal-compatible IOSurface-backed buffers can be wrapped without copy via `CVMetalTextureCache` (standard, used by MetalPetal: "uses CVMetalTextureCache and IOSurface to directly map CVPixelBuffers to Metal textures", https://github.com/MetalPetal/MetalPetal). Metal textures carry no colour-space tag; sRGB-suffix formats apply gamma on read/write (same page).
- `CIColorCubeWithColorSpace` is Core Image's 3D-LUT filter; Core Image runs on Metal and can render directly to an `MTLTexture` via `CIContext.render(_:to:commandBuffer:...)` (what the app does). Apple does not document whether it caches the cube texture across frames when the same NSData is set; UNVERIFIED (measure).
- AVCaptureVideoDataOutput sample buffers are recycled by the capture pipeline; holding them beyond the callback starves the pool (the existing code's comment at CameraPreview.swift:515-519 says the same; frames retained too long cause drops). The driver copies to avoid that; the alternative is to retain only 1-2 sample buffers with a small bounded in-flight count and let the output's `alwaysDiscardsLateVideoFrames` handle overload.
- Recording processed frames in real time requires an `AVAssetWriter` + `AVAssetWriterInputPixelBufferAdaptor` (or AVCaptureMovieFileOutput cannot apply filters); this replaces the system movie output and loses its features (Cinematic metadata, spatial audio, system stabilization pipeline options). Not a "camera feature" Apple exposes; it is the standard open-source approach (e.g. MetalPetal sample/GPUImage-style writers; I did not verify a specific repo's implementation).

### Gap
- (a) The preview does a full-res CPU memcpy per frame (about 12-18 MB at 4032x3024 420f, plus bandwidth contention on A13) - the exact "extra copy" goal 4 wants removed. Only Horizon-owned buffers skip it (CameraPreview.swift:515-519).
- (b) Preview fps is capped to 30 (nominal), 24 (serious) regardless of selected 60 fps; frames are skipped by policy (`copy_cadence_skipped_frames` up to 17,636 in one iPhone 18 session), not just by GPU limits.
- (c) The recorded LUT file is a second-generation HEVC re-encode through a generic preset, so bitrate/10-bit/HDR/60 fps may not match the original recording settings (CRITFL1005 evidence needed; the preset does not preserve the original bitrate).
- (d) 64^3 float cube (4 MB) + per-frame `CIFilter` graph allocation is heavier than a Metal `MTLTexture3D` (rgba16Float, created once, hardware trilinear) sampled in a single compute/fragment pass; GPU time is already low (median 0.65-2.1 ms), so (d) is a power/overhead optimization, not the main fix.
- (e) Preview colour: preview is Display P3 / EDR plan with sRGB cube domain; the recorded export is tagged with the source profile. Mismatch risk between preview and file is documented in code comments (CameraLUTRender.swift:55-70) - verify by pixel comparison.

### Recommended changes (small safe steps)
1. Measurement: log copy cost per frame (`copyPixelBuffer` ms) and bytes/s, `CVPixelBufferGetWidth/Height/Format` of delivered frames, and drops split by cause (cadence skip vs pool vs GPU in-flight). Target: CameraPreview.swift:437-560 and the heartbeat at CameraLUTPreview.swift:1372-1391. No behaviour change.
2. Remove the memcpy for the LUT preview: retain the original `CVPixelBuffer` (wrapped in a bounded 2-slot ring, release on `commandBuffer` completion) and set `videoDataOutput.alwaysDiscardsLateVideoFrames = true` (already set, CameraCaptureService.swift:4776). Fall back to the copy only on pool exhaustion. Risk: capture-pool starvation -> frame drops; mitigate with `kCVPixelBufferPoolMinimumBufferCountKey`-style headroom and measure `dropped_frames`. Expected effect: lower CPU/memory bandwidth, fewer `sensor_frame_stalled` on A13.
3. Render directly from the camera buffer through `CVMetalTextureCache` -> compute kernel with `MTLTexture3D` LUT (both planes of 420f sampled, Y/CbCr to RGB with the buffer's matrix attachments, apply LUT, write to the drawable). Keep the Core Image path as the fallback. Move the kernel/policy into `Packages/CameraLUTKit` per rules §5. Expected effect: removal of CI graph build per frame, constant memory, lower power. Risk: colour management (range, matrix, transfer function); must be pixel-checked against the current CI output for every LUT and for SDR/HDR/P3. This is the largest step; do it after 1-2 show the copy/CI costs.
4. Align preview cap with selected fps: allow 60 fps preview when the selected recording fps is 60 and thermal is nominal/fair (CameraPreviewProcessingCadence.swift:63-100 currently pins 30/30/24). Resolve the CRITFL1005 conflict explicitly: under `serious` keep the rule "reduce buffers/queue/path, not frame rate/resolution" or get owner sign-off for preview-only throttling.
5. Recorded file with LUT: choose (i) keep derivative but use an export preset/`AVAssetWriter` settings that match the source (codec, bitrate from the recorded track `estimatedDataRate`, 10-bit, same fps, same colour tags) - small and safe; or (ii) build an `AVAssetWriter` live LUT recorder fed by the same GPU frame (largest change; loses system movie output features incl. Cinematic; A13 realtime 4K60 write is UNVERIFIED and likely risky). Recommend (i) now, (ii) only for 1080p30/4K30 SDR on the owner's explicit request with a recording-time drop-frame acceptance test.

### Risk
Step 2/3: ownership/lifetime bugs, colour shifts, possible new drops; step 4: heat/battery (owner decision); step 5(ii): loses native recording features.

### How to measure on iPhone 11 Pro
Same scene, 4K30 and 1080p60, LUT on/off, nominal thermal (cool down first): compare `dropped_frames`, `copy_cadence_skipped_frames`, `last_gpu_execution_ms` median/p95, `last_input_to_completion_ms` p95, device CPU %, battery drain over 10 minutes, and the recorded file's frame-time deltas (`MediaTrackReadback`/AVAssetReader) for dropped frames. Compare preview vs final file with a 3x3 patch colour check using a colour chart.

---

## 5. Quality tuning via Apple APIs and open-source practice

### Verified/likely-valuable items from SDK headers
- Photo: keep `.quality` + ZSL/responsive; use `isHighPhotoQualitySupported`/`isHighestPhotoQualitySupported` facts (already read, :6167-6168); consider enabling `isFastCapturePrioritizationEnabled` only for burst (already deliberate, :5302).
- Video: `automaticallyEnablesLowLightVideoNoiseReduction` (iOS 27, see 1.5); `preferredVideoStabilizationMode` is configured (Cinematic uses cinematicExtended); `isVideoHDREnabled` and `automaticallyAdjustsVideoHDREnabled` handled (:5693-5700); `automaticallyAdjustsVideoHDREnabled` only forced for Portrait.
- Cinematic: scene monitoring (section 2).
- Reading `AVCapturePhoto.metadata` EXIF for exposure/ISO and `photoProcessingTimeRange` for UX (section 1).
- Open-source practice (recorded for reference, not verified line by line): MetalPetal documents the CVMetalTextureCache/IOSurface zero-copy mapping and colour-space handling pitfalls (https://github.com/MetalPetal/MetalPetal); WWDC21 session 10247 for quality prioritization semantics; Apple's `AVCam` sample for photo/video outputs (not fetched; UNVERIFIED).

### Mis-set / unused in the app today
- `automaticallyEnablesLowLightBoostWhenAvailable = true` is set but is not photo night mode (NGHTHZ2801 label is misleading).
- No logging of per-shot exposure/ISO/processing time.
- Cinematic `cinematicVideoCaptureSceneMonitoringStatuses` unused.
- iOS 27 `lowLightVideoNoiseReduction*` unused (only matters for non-movie-file-output writers).
- Portrait: no depth-capable camera selected (section 3).
- Preview cadence caps contradict CRITFL1005 intent under thermal states (section 0.5).

---

## 6. Ranked implementation backlog

| # | Change | Goal | Effort | Risk | Expected visible effect |
|---|---|---|---|---|---|
| 1 | Per-shot photo telemetry (ISO, exposure, `photoProcessingTimeRange`, ZSL flags, EXIF exposure) | 1, 5 | S | none | makes night claims testable; unblocks #3 |
| 2 | Portrait: select depth-capable device (Dual Wide/Triple/TrueDepth) + log depth/matte readback; drop stale physical lens | 3 | M | medium (lens/zoom UX) | real depth + portrait matte instead of Vision fallback; cleaner edges |
| 3 | Low-light A/B: ZSL/responsive OFF when dark, keep `.quality` (debug flag first) | 1 | S | low-medium | possible longer fusion/cleaner shadows; may add shot-to-shot time (UNVERIFIED gain) |
| 4 | Remove per-frame CPU memcpy in LUT preview (bounded retain ring) | 4 | M | medium (pool starvation) | fewer drops/stalls on A13, lower CPU/heat |
| 5 | Re-encode LUT derivative with source-matching bitrate/codec/fps/colour (replace generic preset) | 4 | M | low-medium | recorded LUT file keeps selected quality |
| 6 | Cinematic: `notEnoughLight` hint + explicit unsupported reason on 11 Pro (no silent software substitute) | 2 | S | low | honest UX; no false "Cinematic" claims |
| 7 | Preview cadence: align to selected fps; settle CRITFL1005 conflict for serious thermal | 4 | S | thermal/battery | smoother LUT preview at 60 fps |
| 8 | Metal 3D-LUT kernel via CVMetalTextureCache (CI as fallback), kernel in CameraLUTKit | 4 | L | colour regressions | lower GPU/power, constant memory; needs colour verification |
| 9 | iOS 27 low-light video noise reduction for custom writers | 1, 5 | S | power | cleaner dark video on writers that bypass movie output |
| 10 | Optional "Multi-frame night" using `CameraBurstMerger` (explicit slow shot) | 1 | L | high | modest night improvement, far below Apple Night; heavy on A13 |
| 11 | Live AVAssetWriter LUT recorder (only 30 fps tiers) | 4 | L | high | removes post-export wait; loses movie-output features |

Honest fidelity statement: after #1-#3 the app can match what the public `.quality` pipeline delivers on A13 (system fusion decided by iOS), but not Apple Camera's Night mode timer/exposure behaviour; Cinematic on iPhone 11 Pro stays unsupported in hardware (UNVERIFIED but strongly indicated); Portrait quality can approach the system depth/matte pipeline once a depth-capable camera is used, but Apple's lighting effects and depth tuning remain private; live LUT on the recorded file is a pipeline trade-off, not a switch.
