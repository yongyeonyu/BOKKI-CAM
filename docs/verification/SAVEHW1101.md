# SAVEHW1101 — photo and video save latency (in progress)

Plan: reduce save time, hardware first, no quality reduction (CRITFL1005).

## Done so far (2026-11-01, iPhone 18 Pro Max only)

| Change | File | Result |
|---|---|---|
| Removed the app's own 20–40 MP limit on Apple deferred delivery | `StillPhotoOutputQualityPlan.swift` | 48 MP native capture ~3.1 s → 0.17–0.62 s (`auto_deferred_delivery: true`), most shots; 1.3 s when shooting quickly |
| Deferred proxies go to Photos untouched | `CameraCaptureService.embedPhotoMetadata` | Proxy no longer re-encoded (1.5 → 5.7 MB) |
| GPS rounding no longer counts as lost metadata | `EncodedPhotoMetadataWriter.swift` | Cause of the re-encode found: `updated_metadata_mismatch:{GPS}/Latitude`. Package test passes; device confirmation pending |
| Video timeline read from the sample table (video track only) | `MediaTrackReadback.swift` | 17 package tests pass; device timing pending |
| GPU rendering while the app is on screen; restart on CPU if iOS takes the GPU away | `DeferredCaptureProcessing.swift` | Built; not exercised on device |
| Decoded job journals cached while the file is unchanged | `DeferredCaptureJournalStore.swift` | Built; not measured |
| Save-path events kept in `Documents/SAVEHW1101/save-path.jsonl` on probe runs | `CameraDiagnostics.swift` | Working |

## Measurements

Photo, 48 MP, no stamp, no LUT. Command:
`xcrun devicectl device process launch --device 00008160-000E195A1140000A --terminate-existing com.taption.shotguide -- -ShotGuideUITestPerformance -ShotGuideUITestLUTShots identity -ShotGuideUITestShutterBurst 3 -camera.photo.stamp.date NO -camera.photo.stamp.camera NO -camera.photo.stamp.place NO -camera.photo.resolution 8064x6048 -camera.photo.resolutionAutomatic NO`

- Shutter free: 531, 415, 425 ms.
- Photos commit (first run): 110–270 ms, up to 545 ms when several overlapped.
- Final file: 8064×6048, 3.4 MB, HDR gain map and EXIF present; the export at +60 s is byte-identical to the export at +2 s. Whether Apple's final render had already replaced the proxy at +2 s is not established. Detail checked by eye at 100 %.
- The probe's `all_saved_ms` (12.7 s) did not improve. Commit logs suggest it reflects the probe's wait, not the save; not confirmed.

Photo, 48 MP, date stamp on, LUT on: native capture still 2.6–2.8 s (`auto_deferred_delivery: false`), shutter free at exposure.

Video, no LUT, 10 s take, earlier value 409 ms stop to saved: **withdrawn.** iPhone 18 had a 10 s time-lapse interval stored, so that probe take was a time-lapse (2 accepted frames), not a video. The probe now clears the interval for the take and restores it afterwards when `-ShotGuideUITestVideoFormat` is passed.

## Metal live LUT video (2026-11-01)

Design: `ShotGuide/LiveLUTMetalGrader.swift`, shaders in `HorizonLockShaders.metal`. A 65³ lattice is baked through the real Core Image graph (calibration, cube, intensity, sensor adaptation), so the look is the export's look by construction. Bloom, halation, paper, vignette and the face guard are applied in the shader. Plain Video grades on the way to the shared writer; Horizon grades inside its render. The viewfinder keeps the sensor frame.

Command (`D` = device, values from `build/validation/SAVEHW1101/runs/`):
`xcrun devicectl device process launch --device D --terminate-existing com.taption.shotguide -- -ShotGuideUITestPerformance -ShotGuideUITestPerformanceVideoOnly -ShotGuideUITestPerformanceWaitForProcessing -ShotGuideUITestVideoLUT <look> -ShotGuideUITestVideoFormat 3840x2160@30[@stab][@hdr][@wide] [-camera.video.liveLUT YES|NO]`

10 s takes, stop to saved in Photos / to job finished:

| Device | Take | Before (after-Stop grade) | Live | Graded / lost |
|---|---|---|---|---|
| iPhone 18 | 4K 4:3 SDR | 4.40 s | 0.71–1.07 / 0.88–1.55 s | 302–303 / 0 |
| iPhone 18 | 4K 4:3 10-bit (repeated after the disturbed window) | 6.88 s | 0.88 / 1.08 s | 305 / 0 |
| iPhone 18 | **10 min** 4K 16:9, Hanoi | not measured | 1.17 / 1.36 s | 18003 / 0, no drops |
| iPhone 18 | 4K 16:9 | not measured | 0.78 / 0.94 s | 303 / 0 |
| iPhone 18 | 4K60 16:9 | not measured | 0.70 / 0.87 s | 603 / 0 |
| iPhone 18 | 4K 4:3, stabilization on | take lost (see below) | 2.31 / 2.87 s | 306 / 0 |
| iPhone 18 | Horizon, Hanoi | not measured | 0.77 s | 300 / 0 |
| iPhone 18 | no LUT, same route | | 0.52 / 0.59 s | |
| iPhone 11 Pro | 4K 4:3 | 8.65 s (thermal state not recorded) | 1.40 s, nominal | 304 / 0 |
| iPhone 11 Pro | 4K 16:9, Hanoi | not measured | 2.31 s, serious | 304 / 0 |
| iPhone 11 Pro | 4K60 16:9, Hanoi | | 8.99 s, serious; **373 of about 625 frames held** | off by policy |
| iPhone 11 Pro | **10 min** 4K 16:9, Hanoi | not measured | 12.17 s, serious throughout; **6158 of about 18000 frames held** (`FrameWasLate` 6202) | off by policy |

Enabled (`LiveLUTPolicy`): iPhone 18 Pro Max only. iPhone 11 Pro and every other device keep the after-Stop grade. The iPhone 11 Pro long take started hot, after earlier tests, and used the heaviest look; a cool run with a lighter look has not been tried.

Heat, iPhone 18 10-minute take: thermal state nominal, fair from about 5 minutes (14:29), serious from about 7 minutes (14:35), to the end at 14:37:55. Sampled CPU 0.3–0.5 cores. The same take without the live grade was not measured, so this does not say how much of the heat is the grade.

Frame cost, 4K, Hanoi (most finish), probe on a synthetic frame: iPhone 18 p50 1.7–2.2 ms, p95 3.9–5.2 ms; iPhone 11 Pro p50 10.5–12.7 ms, p95 14.8–20.3 ms. Bake per take on iPhone 18: 9–57 ms; iPhone 11 Pro: 380–1156 ms in Debug before the cube cache, not re-measured since.

Colour, Metal against Core Image, CIEDE2000 per sampled pixel on synthetic frames (`-ShotGuideUITestLiveLUTParity [format]`, `parity-*.json`):
- SDR 8-bit, 10-bit, all looks: mean 0.09–0.29 per format and case on iPhone 18 (target 0.5 met as a mean). 420f on iPhone 18 with the face weight: 0.13–0.18. Hard-edge-free p99 goes up to about 3 for Rome, Bali (steep cube) and Hanoi; a single look's mean stays under 0.56.
- HLG, repeated outside the disturbed window (28 of 30 looks; the probe stopped itself at thermal serious): mean 0.26 full look, 0.29–0.32 with faces; 1.33 at half intensity (p99 18), so HDR with a partial look keeps the after-Stop grade.
- iPhone 11 Pro: 420f and 420v finished, same figures; 10-bit and HLG not finished (probe stopped).
- Real files, same scene, separate takes: sampled colours within 3 levels of 255 (SDR, 10-bit).
- 10-bit raster: live saved 4032×3024, after-Stop 3840×2880 in both repeats. Likely the export's size limit; not traced.

Saved file: HEVC, same raster and orientation as before. Bitrate 22 Mbps live against 7.3 Mbps after-Stop (SDR), 34 against 7.1 Mbps (10-bit). Live writes the camera's own colour tags (full range, BT.601 matrix) where the export wrote video range BT.709.

Found and fixed: with lookahead stabilization on the shared route (for example 4K 4:3, stabilization on) the take was **lost at Stop with or without a LUT**: frames arrive 1.4 s late, the wait was bounded at 1 s and audio ran on through it, so the readback refused it as audio-longer (1.4 s against 0.35 s allowed). Audio now ends at Stop and the wait is bounded at 2.5 s.

Differences from the plan and from the export:
- Plain Video has one graded writer, no ungraded companion. A LUT take is already processed-only; a second 4K encoder adds heat.
- Live uses the sensor state at the start of the take; the export used the end.
- Faces lag detection by up to 0.2 s plus detection time; the export looked them up in step.
- 16:9 with stabilization on stays on MovieFileOutput and the after-Stop grade: on the data output, lookahead closes the viewfinder's LUT tap.
- Multi Camera, Cinematic, slow motion, regional LUT, software aperture, ProRes, denoise copy keep the after-Stop grade.

Disturbed window: iPhone 18 was also running another session's soak from 22:15 to 22:42, and this session removed that session's device lock by mistake at about 22:16. The HLG comparison (about 22:16) ran inside that window and was repeated on 11-02 with the same figures. The 10-bit takes (22:29–22:31: 1.02 s live, 7.11 s after-Stop) were repeated at 23:42 and the table holds the repeat. That session's two soaks ended with no result for the same reason. Runs from 22:50 on were after the window; runs before 22:15 were not overlapped by those soaks.

## After-Stop grade at the source's rate (2026-11-02)

`CameraLUTVideoProcessor` wrote through the export preset, which chose 7 Mbps for a 22 Mbps take and limited 4032 wide to 3840. A plain full-frame take now goes through `CompositedVideoWriter` with the source's rate, raster and bit depth, the encoder in real-time mode (in offline mode it stopped at 39 % of the source). Regional LUT, background LUT, aperture, Cinematic, more than one video or audio track, and an app off screen keep the preset; a writer failure falls back to the preset.

iPhone 18, 10 s, `-camera.video.liveLUT NO` where needed:

| Take | Source rate | Saved rate | Raster | Stop to saved |
|---|---|---|---|---|
| 4K 4:3 SDR | 21.9 Mbps | 21.0 Mbps (preset: 7.3 on another scene) | 2160×2880 | 6.05 s (preset 4.40 s, on a lighter look and another scene) |
| 4K 16:9, stabilization on | 22.5 Mbps | 22.1 Mbps | 2160×3840 | 11.4 s, export part 9.5 s |
| 4K 4:3 10-bit | 8.7 Mbps | 6.2 Mbps, Main 10 | 3024×4032 (preset: 2880×3840) | 5.42 s (preset 6.88 s) |

Colour: writer against preset on the Mac, same source and composition (`CompositedVideoWriterColorTests`, opt-in): mean difference about 1 of 255 per channel (SDR), about 0.6 (10-bit); channel means within 0.8. Same scene on iPhone 18, back to back, Hanoi, frame 150 (`f_post`, `f_live`): channel means 144.6/157.4/118.4 after-Stop against 146.8/160.1/120.3 live, mean absolute difference 2.1–2.7 of 255 (live slightly brighter); 5.0 Mbps against 5.6 Mbps on this low-detail scene; stop to saved 6.00 s against 0.64 s. Runs: `build/validation/SAVEHW1101/runs/{s_post,s_wide,q_10,f_post,f_live}`.

Not run on iPhone 11 Pro, where every LUT take now uses this path.

HUD, Dual Aspect and the stop-path aspect crop use the same writer through `CompositedVideoWriter.exportKeepingSourceQuality` (source's rate per pixel, composition's raster, source's bit depth; the crop keeps the source's metadata as the preset did). Each falls back to its preset. Mac test only (`testCropKeepsRatePerPixelWhenRequested`, opt-in, 22 Mbps 2880×2160 source, cropped to 2880×1620, from a file and from an `AVMutableComposition`): target 16.5 Mbps, saved 14.0 Mbps, audio kept. **Not exercised on a device.** Three iPhone 18 takes aimed at the stop-path crop (1920×1080 at 4:3 and 1:1, stabilization off and on) were all cropped by the writer while recording and logged no `video_aspect_crop` event, so that path did not run; the probe has no HUD or Dual Aspect take. Slow motion (`AVAssetExportPresetHighestQuality`, retime export) was not asked for and is unchanged.

## Waiting

- Stamp without blocking capture (Photos edit after the final render).
- Single render for LUT + stamp photos.
- Heat of the same 10-minute take without the live grade, for comparison.
- iPhone 11 Pro: cool long take, to decide whether any format can be enabled there.
- iPhone 11 Pro: after-Stop value from a cool phone; 10-bit and HLG colour comparison.
- Real HLG file: the "HDR" take here was 10-bit tagged BT.709, not HLG.
- After-Stop grade at the source's rate on iPhone 11 Pro, and its time there.
- HUD, Dual Aspect and stop-path aspect crop at the source's rate on a device: a real HUD and a Dual Aspect take are needed, and a take that reaches the stop-path crop.
- Compact journal (cube stored separately).
