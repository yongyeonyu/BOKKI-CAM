## IP11NIGHT1101 (2026-11-02, iPhone 11 Pro) — overnight reliability
- Stamped/LUT burst lost the third photo; FHD 4:3 10 min took 89 s after Stop (now 1.7 s); located photos re-encoded; 5.3 GB abandoned scratch. Fixed; no commit.
- Commands, numbers and open items: `docs/verification/IP11NIGHT1101.md`. Artifacts: `build/validation/IP11NIGHT1101/`.

## SAVEHW1101 — Metal live LUT video (2026-11-01)
- LUT video grades on the GPU while recording (`LiveLUTMetalGrader`), no re-encode after Stop. iPhone 18, 4K 10 s: stop to saved 4.40 s → 0.71–1.07 s, 0 frames lost, also 4K60 and Horizon. 10 minutes on iPhone 18: 18003 frames, 0 lost, 1.17 s, thermal serious from about 7 minutes. iPhone 11 Pro lost frames (10 min 4K30: 6158 of about 18000), off by policy.
- Lookahead stabilization on the shared route lost the take at Stop (LUT or not): fixed and confirmed on iPhone 18.
- After-Stop LUT grade now keeps the source's rate, raster and bit depth (21.9 → 21.0 Mbps; was 7.3 on another scene), iPhone 18. Not run on iPhone 11 Pro. HUD, Dual Aspect and aspect crop use the same writer: Mac test only, not run on a device.
- Waiting: heat comparison without the grade, cool iPhone 11 run, real HLG. Details and commands: `docs/verification/SAVEHW1101.md`; artifacts `build/validation/SAVEHW1101/`.

## LUTSHOT1101 — real shots on iPhone 11 Pro (2026-11-01)
- New probe `-ShotGuideUITestPerformance -ShotGuideUITestLUTShots <id,id,…|all>` (Photo mode, back wide): selects each look, shoots, waits for the saved Photos asset, exports it to `Documents/LUTSHOT1101/<run>/<look>/` with `shots.json`. Stamp/face/sensor follow settings (passed as `-camera.photo.stamp.date YES -camera.photo.stamp.camera YES`).
- iPhone 11 Pro run (scratchpad `shot11/`, sheet `shot11/sheet.jpg`): Apple Default / Berlin / Rome / Sydney all saved; stamp `'26 11 01 05:08` + `IPHONE 11 PRO 26MM F1.8 ISO 64 1/120` lower-left, tinted by each look. Unprocessed still carries `sensorISO=58;sensorExposure=0.008323;sensorCCT=3311`; the LUT finals lost them on the deferred metadata rewrite — fixed (job snapshot now includes the shutter's sensor fields), not yet re-shot. No gain map in any file: iPhone 11 Pro does not produce one (none in the Apple-default shot either) — gain-map check needs iPhone 18. File sizes at quality 1.0: 12.0 / 10.5 / 18.5 / 16.4 MB (12 MP HEIC).
- iPhone 18 Pro Max was showing another project's colour patches (TaptionPlan tests running), so the probe there was cancelled when our app was pushed to the background; left alone.

## HDRKEEP1101 (crop/level) — gain map follows the geometry (2026-11-01)
- `AuxiliaryImageGeometry.addTransformed` (CameraCore): each auxiliary image (HDR/ISO gain map, depth, disparity, mattes) is scaled up to the picture, given the same crop or rotation+crop, and scaled back to its own resolution; values rendered without colour management. Used by the Photo aspect crop (`centerCroppedPhotoData`, also Portrait) and `HorizonLeveling.level`. Together with the earlier copy for LUT/stamp/metadata, every re-encode of a still now keeps its gain map.
- Tests: `AuxiliaryImageGeometryTests.testLevellingKeepsAndTransformsTheGainMap` (levelled still keeps a gain map with the picture's aspect). Device (iPhone 18 Pro Max) DeferredPhoto/FeatureModels/HorizonLock/ChromeLayout 337 run: baseline failures, plus the trailing-capsule layout test, rewritten for FMTLEFT1101 (two 28 pt buttons, 2 pt from the edge; passes), and `testPRVCRS1003RunningCameraPreviewSurvivesRepeatedSessionRetirement`, which passes on re-run (intermittent). Installed on both phones. Unverified: a real iPhone HDR photo shot at 16:9 or with Horizon Lock.

## FMTLEFT1101 / ACTEXCL1101 — notch-safe top bar, Action exclusions (2026-11-01)
- User (iPhone 11 Pro): the save format at the top was cut by the notch and hard to select; settings/status still under the notch. Save format is now its own capsule top-left (`topFormatLeadingCapsule`); its menu label is 12 pt with a 44 × 38 pt hit area (`contentShape` — the bare 9 pt label answered only on its glyphs). Status + settings capsule shrunk to 28 pt buttons and pushed to the right edge. Screenshot iPhone 11 Pro `scratchpad/ip11_top_crop.png`: format left of the notch, status/settings right of it (≈307 pt+, notch ends ≈292 pt).
- User: LUT preview missing on iPhone 11 — cause is the existing LUTSTYLE1026 rule: Action (and stabilization "On" on the shared high-rate route) uses look-ahead stabilization, so the preview stays on the native layer and the LUT preview is deferred (`lut_preview_deferred=true` in `camera-latest.jsonl`); same on iPhone 18 per user. User decision: Action mode never runs together with Horizon Lock or a LUT; LUT + Horizon Lock stays allowed.
- ACTEXCL1101: the switch just turned on wins and the other turns off with a notice — Action on → Horizon Lock off / LUT back to Apple Default; Horizon Lock on → Action off; choosing a LUT → Action off (to Auto). For the remaining look-ahead case (stabilization On) a notice says the LUT preview is paused and the LUT is applied to the saved video.
- Built (generic iOS) and installed on both phones. Unverified on device: the three exclusion paths by tapping, and the notices.

## HDRKEEP1101 — graded photos keep the HDR gain map, depth and mattes (2026-11-01)
- Sensor item 3 (hardware face metadata) set aside: Vision face boxes already run on a ≤480 px copy in the background (~ms), and sensor-orientation face boxes would have to be re-mapped through rotation/mirroring per path — more risk than gain.
- Item 5 (highlight headroom): a re-encode that writes only the picture dropped every auxiliary image — the HDR/ISO gain map (highlights brighter than SDR white on HDR screens), depth/disparity and portrait/semantic mattes. Our saved test assets (`build/validation/.../asset-*.heic`) carry none. New `CameraAuxiliaryImageData.copy` (Packages/CameraQualityKit) copies them when pixels keep their positions: the LUT encode (`CameraEncodedImageProcessor`), the film stamp, and the metadata fallback (which listed depth/mattes but not the gain maps).
- Not yet: aspect crop and horizon levelling move pixels, so their gain map would need the same crop — those photos still lose it (only non-4:3 Photo aspect or Horizon Lock stills).
- Tests: host `CameraAuxiliaryImageDataTests.testLookKeepsTheGainMap` (a Core Image HEIC with a gain map, graded with a look, still has it); device (iPhone 18 Pro Max) DeferredPhoto/FeatureModels/LUT set 284 run, 3 baseline failures, none new. Installed on both phones. Unverified: an actual iPhone HDR photo's gain map after grading, and the file size against Apple's camera.

## SENSLUT1101 — sensor-driven look corrections, 1 (gain) and 2 (light) (2026-11-01)
- User: "our edge is direct sensor control — fine-tune the looks with maths others cannot do"; chose 1 and 2 first.
- `CameraLUTSensorContext` (ISO, exposure time, white-balance CCT) and `CameraLUTSensorAdaptation` in Packages/CameraLUTKit, applied in `CameraLUTRenderer.filteredImage` after the cube/face blend, before the finish:
  1. Gain: shadow saturation pulled back by up to 55% (ISO 400 → 0, ISO 3200 → full), only below ~40% grey; mid-tones/highlights untouched.
  2. Light: the look's own warm (or cool) shift, measured from its cube at mid grey, is taken back by up to 70% under 2800–4500 K (or 6500–9000 K for cool looks) as channel gains (an offset first tried turned dark hair blue in linear light — replaced).
- Where the sensor state comes from: stills — `CameraCaptureService.currentSensorContext()` (device ISO, exposure, `temperatureAndTintValues`) written into the EXIF user comment at metadata embedding (`sensorISO/sensorExposure/sensorCCT`), read back by `CameraEncodedImageProcessor` (falls back to EXIF ISO/exposure); preview — `CameraLUTSensorState.shared`, refreshed every 0.5 s by the service once a camera input exists; video — the state at the end of the take added to the job's metadata snapshot, read by `CameraLUTVideoProcessor`. Multi Camera has no single device, so no state (unchanged).
- Tests: package `CameraLUTSensorAdaptationTests` (user-comment round trip; warm look under 2900 K keeps < 60% of its daylight warmth but > 0; ISO 3200 calms shadow colour by > 25% and leaves 0.7 grey within 0.01) — all CameraLUTKit tests pass. Render on user photos `scratchpad/sens/sheet2.png` (Rome/Quebec under 2900 K: less orange skin, hair stays dark). Device (iPhone 18 Pro Max) 374 run: only baseline failures plus `testCIBLK913A1RegionalPreviewTracksEffectiveSelection`, which waited 2 s for the LUT library — 30 cubes now take just over 2 s to parse; wait raised to 5 s, CameraFeatureModelsTests 259 run, 3 baseline failures. Installed on both phones. Unverified: live camera under real tungsten and high ISO. Follow-up noted: the ~2 s LUT library parse at launch.

## LUTFACE1101 / PHOTOQ1101 / STAMP1101 (2026-11-01)
- LUTFACE1101 (user: face recognition to tidy faces a look distorts; scope: photo, preview and video): `CameraLUTFaceGuard` (Packages/CameraLUTKit) blends the look at reduced strength inside a feathered ellipse per face, inside `CameraLUTRenderer.filteredImage` (one cube pass, two blends). Per-look strength 0.40–0.65; monochrome/sepia/bleach/duotone/Sydney excluded. Detection: `CameraFaceRegionDetector` (Vision face rectangles on a ≤480 px copy) — photo once per still (`CameraEncodedImageProcessor`), preview `CameraFaceRegionTracker.latestFaces` in the background every 0.15 s (never blocks the render), video export every 0.2 s of movie time (`CameraLUTVideoProcessor`). Host test `testFaceGuardSoftensOnlyInsideTheFace`; render sheets on both selfies `scratchpad/face/sheet.png` (faces found in both). Not wired: Multi Photo preview, Dual Aspect preview, Portrait/Cinematic regional paths.
- LUTFORM1101 fix: halation/stamp light now uses `CILinearDodgeBlendMode` (the alpha-0 form added nothing); `testHalationWarmsAroundHighlights`.
- PHOTOQ1101 (user: our photos are smaller than Apple's; do not compress): every HEIF/JPEG re-encode of a user photo writes `kCGImageDestinationLossyCompressionQuality` 1.0 — crop, metadata fallback, levelling, LUT (package defaults), Cinematic/Portrait renders, deferred photo, Multi Photo, focus stack, ultra-wide/tele fusions. PNG paths are lossless already; thumbnails/diagnostics unchanged. Unverified: file size against Apple's camera on device.
- STAMP1101 (user: film-camera data-back stamp, orange, lower-left; date / camera+lens / place in English; each switched in Settings): `CameraFilmStamp` + renderer (Packages/CameraQualityKit `CameraFilmStamp.swift`): seven-segment date `'26 11 01  14:32` drawn as paths (no font file), camera and place lines in Menlo Regular (bundled with iOS, Bitstream Vera licence), LED orange with a soft halo, burned in `finalizedPhotoResult` after levelling/crop and before the LUT, so each look tints it. Settings → "Photo Stamp": Date / Camera / Place toggles (`photoStampDateStored` etc., optional for old documents; UserDefaults `camera.photo.stamp.*`). Camera line from the photo's EXIF; place from `PhotoStampPlaceNames` (CLGeocoder, en_US, cached within 300 m, never blocks the shutter). Stamped photos are always processed by the app (`photoBakesEffects`). Excluded: RAW, Live Photos, photo proxies; place needs location tagging on and a cached name (the first shot in a new area has no place line). Host tests `CameraFilmStampTests` (date text, lower-left only), sample `scratchpad/stamp/crops.png`.
- Device tests (iPhone 18 Pro Max): face build — 272 run, 14 unique failures all in the existing baseline list (camera availability/HFR/Portrait matte, `failed.txt`), none new; stamp build — CameraFeatureModels/DeferredPhoto/ChromeLayout 288 run, 3 failures all baseline. Installed on both phones. Unverified: stamp and face guard on live camera shots.

## LUTFORM1101 / LUTLIVE1101 result (2026-11-01)
- LUTFORM1101 (user: add formulas to every look where needed): new `CameraLUTFinish` (Packages/CameraLUTKit `CameraLUTFinish.swift`) applied right after the cube in `CameraLUTRenderer.filteredImage`, so preview, photo, video export and menu thumbnails share it. Position-dependent parts a cube cannot carry: vignette, highlight bloom, film halation, printed-paper texture; sizes are fractions of the short side (preview = 4K look). Table: Rome, Paris, Havana, Lisbon, Quebec, Barcelona, Los Angeles, Prague, Singapore, Tokyo, Hanoi, Dubai, Santorini, Stockholm, Istanbul, Reykjavik, Sydney; clean/selective looks unchanged. No grain (static noise reads as lens dirt in video). Video export passes the unclamped canvas (`CameraLUTVideoProcessor`).
  - Bugs found by the new host tests and fixed: CIRandomGenerator output is premultiplied (noise now from its alpha channel); additive halation glow carried alpha 1 (now 0).
  - Tests: `swift test --filter CameraLUTFinishTests` (vignette only darkens corners, unbounded canvas/zero amount untouched, preview vs 1920 px corner equal within 0.03); render sheets on 6 user photos `scratchpad/form/sheet.png`. App device tests 92/92 (`form_tests.log`). Installed on both phones. Unverified: live camera look; Portrait/Cinematic regional paths render with a clamped source skip the finish.
- LUTLIVE1101 device result — live grading is OFF on all devices (`HorizonLockFrameProcessor.liveLUTSupported = false`): iPhone 11 Pro 4K30 Horizon, even with warm-up: callbackWork p95 28.5 ms (12.8 without), max gap 266 ms, 10 frames lost; iPhone 18 Pro Max: with live LUT the take stopped at ~30 s (“Recording stopped before its requested wall duration”), 1 s gap, 40 lost — without it 60 s, 0 lost (`scratchpad/live11/{lut2,lut18,nolut18}`). The deferred grade is unchanged. The flag/skip plumbing and tests stay for a Metal cube lookup later.

## LUTGROUP1101 / LUTGRAY1101 / LUTPRINT1101C / LUTLIVE1101 warm-up (2026-11-01)
- LUTGROUP1101 (user: group by feel, Seoul first): `CameraLUTLibrary.presets` reordered — clean/bright (Seoul, Santorini, Copenhagen, Maldives, Bangkok), warm/golden/film (Rome, Paris, Havana, Lisbon, Quebec, Marrakech, Barcelona), cinematic/night (Los Angeles, Prague, Singapore, Tokyo, Hanoi, Amsterdam, Dubai), cool (Oslo, Helsinki, Stockholm), grey/selective/mono (Berlin, Dublin, Budapest, Vienna, Istanbul, Reykjavik), art (Bali, Sydney). No new UI (UIMIN1017A); identifiers unchanged so saved selections survive; names test updated.
- LUTGRAY1101 (user: Berlin grey got weak): `SKIN_KEEP` 0.65 → 0.5, skin saturation ceiling 0.65 → 0.56 (lips still treated as skin). Colour-kept area: store wood r10 33% → 19%, night r00 46% → 39%.
- LUTPRINT1101C (user: Sydney grey/beige walls printed orange, user photo `real/r13.jpg`): colour is judged by absolute chroma (s·v, ramp 0.12–0.26) instead of HSV saturation; shadowed beige wall (s 0.31, v 0.41 → chroma 0.13) stays neutral; skin, grass, sky, car paint keep their inks. Sheet `real/sydney4.png`.
- LUTLIVE1101 iPhone 11 Pro A/B (4K 4:3 30 fps Horizon lock360, 60 s, Debug): no LUT — callbackWork p95 12.8 ms, gap p95/max 33.3/33.3 ms, missing 0; live LUT — 24.1 ms, 33.4/266 ms, missing 13 (single ~0.27 s stall, likely first-use kernel compile). Added a warm-up render in `setLiveLUT`; re-measurement running. If drops remain, live bake will not be used on that device class.

## LUTSKIN1101E / LUTPRINT1101B — second selfie check (2026-11-01)
- User selfie under cool bathroom light (scratchpad `real/r12.jpg`, all looks `real/sheet_face2.png`, before/after `real/face3.png`).
- Berlin: skin (cheek hue 28°, sat 0.41) came out nearly grey while lips (6°) were caught by the boosted red primary — "skin + grey". Skin window now reaches lips (hue −8…44°), skin pixels leave the red primary (`w *= 1 - k`), and skin keeps 65% of its colour (`SKIN_KEEP` 0.5 → 0.65). Face reads evenly warm; colour-kept area on other photos +0–10 pts (night street r00 the most).
- Sydney: the face printed as a flat coral mask; skin now keeps only the tonal ink coverage (coral thinned on paper with shading).
- Verified: realcheck (no new clipping/crush; Sydney 0.48% edge "artifacts" = intended print steps), device LUT tests pass (`lut1101f.log`), installed iPhone 18 Pro Max. Unverified: live camera.

## LUTLIVE1101 / LUTFUJI1101 / LUTDUSK1101 / LUTPRINT1101 (2026-11-01)
- LUTLIVE1101 (user: LUT first, recommended scope): a leveled (Horizon Lock) Video take and leveled Multi Camera sides now grade the sensor image inside the existing Horizon render (Core Image: cube then crop/rotate in one pass; the Metal leveling path is skipped while a LUT is baked). The deferred job sees `lutBakedLive` and skips its LUT re-encode (one encode generation less). Untouched originals stay ungraded (Video: HZORIG1031 companion; Multi Camera: raw side files). Frames that skip leveling (motion not ready/stale, render failure) are still graded (`fallbackFrame`); failures are counted (`lutLiveMissedFrames`). Only plain full-frame LUTs qualify — regional/background LUT, software aperture, denoise, Cinematic, slow-mo, time-lapse, Dual Aspect and plain (movie-output) Video keep the deferred grade. Files: `HorizonLockFrameProcessor.swift`, `CameraCaptureService.swift`, `MultiCamCaptureService(.swift,+Recording.swift)`, `DualCaptureModels.swift`, `DeferredCaptureJournalStore.swift`, `DeferredCaptureProcessing.swift`, `CameraCaptureController(.swift,+RecordingLifecycle.swift)`; probe waits for the LUT library (`CameraRecordingRepeatProbe.swift`).
  - Tests (iPhone 18 Pro Max): `testLUTLIVE1101LiveLUTGradesLeveledFramesAndCounts` (CI and Metal-enabled processors), `testLiveBakedLUTFlagRoundTripsAndDefaultsOff`, HorizonLockTests 49, DeferredCaptureProcessingTests 30, JournalStore 6 — 87/87 (scratchpad `lut1101e.log`).
  - iPhone 11 Pro 4K30 Horizon A/B: first LUT run failed before recording (probe looked for LUTs before the library loaded — fixed); re-run pending. Unverified: render time/frame drops with the live LUT, saved file graded once, Multi Camera on device.
- LUTFUJI1101 Quebec tuned toward the user's Mt Fuji autumn edits: maples lean red-orange, dry grass muted gold, sky keeps a soft clean blue, warmer mid-tones, a bit more contrast. Feature distance to the references 0.342 → 0.286 (closest look).
- LUTDUSK1101 Singapore tuned toward the user's dusk-architecture edit: deeper blacks, near-neutral charcoal shadows (less teal), hotter amber highlights, lit trees keep some green. Distance 0.522 → 0.443 (now the closest look).
- LUTPRINT1101 new look "Sydney" 🇦🇺 (`sydney_print.cube`, `Scripts/generate_sydney_lut.py`): screen-print poster inks sampled from the user's posters — paper white, teal-navy, coral, ochre, forest green, harbour blue. Library now 30 looks; names test updated; ATTRIBUTION updated.
- Sheets: scratchpad `tune_sheet.png`, `sydney2.png`. Installed on iPhone 18 Pro Max. Unverified: live camera look.

## LUTSKIN1101C/D, LUTBRIGHT1101 (2nd) — selfie check, Stockholm brighter again, Berlin skin halfway (2026-11-01)
- Stockholm (user: still too dark): grey 0.18/0.5/0.8/1.0 → luma 0.18/0.47/0.74/0.92 (was 0.13/0.38/0.63/0.80, originally 0.06/0.23/0.42/0.57). Cool moonlit cast kept.
- Berlin (user: skin and grey mixed, wants halfway, not original colour): skin window widened and softened (hue 4–40°, sat 0.10–0.65, lit) so the whole face is treated evenly; kept colour is blended 50% with Berlin's grey (`SKIN_KEEP`). Skin patch sat 0.26–0.53 → 0.15–0.41; warm wood comes out half-muted.
- Selfie (user photo, scratchpad `real/r11.jpg`, sheet `real/sheet_face.png`, before/after `real/face_fix.png`): Barcelona/Singapore/Quebec/Maldives turned skin deep orange, Dubai pink, Hanoi olive. New `Scripts/lut_skin_guard.py` `guard()` wraps those six looks: in the skin range the look keeps tone/brightness, hue may move ≤8°, saturation ≤1.15× source; other colours untouched. Tokyo cube (same script as Hanoi) regenerated byte-identical.
- Verified: realcheck on 12 photos (no new clipping beyond prior values); device LUT tests (`lut1101d.log`); installed iPhone 18 Pro Max. Unverified: live camera look. Not changed: Hanoi's green-tinted dark hair (look's shadow tint).

## LUTPIPE1101 — LUT position audit (2026-11-01, read-only)
- Requirement (user): LUT right after sensor input. Holds only for live previews (CameraLUTPreview.swift:840 — after format/HDR→SDR conversion and 90° rotation only).
- Not first in saved files: video is graded after recording as a deferred re-encode, after horizon leveling/aspect crop (HorizonLockFrameProcessor.swift:807, CameraCaptureController.swift:9683) and after slow-mo retime + denoise re-encodes (DeferredCaptureProcessing.swift:1904–2099); photo LUT after horizon leveling + aspect crop (CameraCaptureService.swift:2268–2269), non-deferred Portrait runs lighting/depth before LUT while deferred runs it after; Multi Camera grades leveled per-side files (LUT before PiP/HUD — correct); Multi Photo after leveling. Scopes (histogram/waveform/zebra/peaking) read pre-LUT pixels. No double grading; HUD/PiP/composites always after LUT. Cube evaluated in gamma sRGB; HDR (HLG/PQ) values >1 clamp in the cube.
- No code changed. Fix needs files owned by S2/S3 branches → after merge.

## LUTBRIGHT1101 / LUTSKIN1101 — Stockholm brighter, Berlin keeps skin (2026-11-01)
- Stockholm (`Scripts/generate_world_luts.py` `stockholm`): user "too dark". Grey 0.5 → luma 0.22 before, 0.37 now (0.18 → 0.07/0.13); still moonlit blue, blue channel rolls off (shoulder).
- Berlin (`Scripts/generate_berlin_lut.py` `skin_weight`): faces were half skin, half grey (skin sits on the red band's fade). Skin window (hue 10–34°, sat 0.18–0.52, v > 0.35) keeps natural colour at 0.85× saturation. First try (LUTSKIN1101, wide window) kept wood/walls/warm light → user "plain picture"; narrowed (LUTSKIN1101B). Skin patches sat 0.04–0.26 → 0.20–0.40; wood (0.6,0.45,0.3) stays grey (0.11). Colour-kept area on user photos: r10 store 2.6% → 12.3% (people), r05 8.6% → 28%, others +0–5 pts.
- Verified: realcheck on 11 iPhone photos — no new clipping/crush/artifacts for Berlin/Stockholm; device tests `testLUTSET0908BundledLooksAreCompleteAndDistinct`, `testLUTRG913A1BundledLUTChangesEncodedPriorityPhotoPixels` pass, `CameraChromeLayoutTests` 5/5 (scratchpad `lut1101.log`, `lut1101b.log`); installed on iPhone 18 Pro Max. Menu thumbnails render from the cubes, so they follow. Unverified: user's look on live camera.

## MCPIPLAND1101 / MICLAND1101 / HUDMAPDOCK1101 — Landscape Multi Camera fixes (2026-11-01)
- MCPIPLAND1101 (`ShotGuideCameraView.swift` `multiFreePiP`): held sideways, the main image box used the un-turned aspect, so the main preview shrank to a small box. The box now takes the quarter-turned aspect. User confirmed the preview is normal on iPhone 18 Pro Max.
- MICLAND1101 (`CameraAudioWaveformOverlay.swift`, `ShotGuideCameraView.swift`): the three mic cards were each turned in place, so in landscape they clumped on one line and the set's limits were measured in portrait. The whole mic overlay now lives in an upright landscape canvas (`CameraLandscapeOverlayModifier`, like the HUD); per-card rotation removed; a screen-space drag is turned back into canvas space so the set follows the finger and can reach every edge.
- HUDMAPDOCK1101 (`HUDLandscapeLayout` in CameraUI, `RideHUDLayoutModel.swift`, `RideHUDDashboardRenderer.swift`, `CameraRideHUDViews.swift`): landscape map dock is right column (old behaviour) or a bottom strip right of the telemetry sidebar; dropping the map in the right column or the lower 40% picks the dock. Stored in the layout snapshot and the export layout (old journals decode as right), so the saved HUD video uses the same dock.
- Verified: `swift test --filter HUDLandscapeLayoutTests` 6/6 (2 new); app build SUCCEEDED; installed on iPhone 18 Pro Max. Unverified: mic set layout/drag in landscape and map dock switching on device, saved HUD video with bottom dock. Not re-run: `CameraChromeLayoutTests` (overlay init signature unchanged).
- Note: these edits are on the main checkout (uncommitted) and overlap S3's branch in `ShotGuideCameraView.swift`; resolve at merge.

## MERGE1031 — Side sessions merged into the main session (2026-10-31)
All work is in this one checkout (no branches); nothing committed. Entries below are written from each session's handoff for IDs that had no test.md entry.
- From "Action crash fix + iPhone 18" (local_3ecbdf65): DEV18TEST1027 and ARCHHW1031 already have entries. **QBAR1031** (`CameraResourceStatusPanel.swift`): waiting queue rows (not processing, no retry, no reason) show a yellow 0% bar, id `shotguide.processing.progress.<id>` — compile only, not seen on device.
- From "디버깅" (local_28efd1a9): **MCPIP1031B** Multi Camera PiP may now move over the whole screen (band removed; `CameraPreview.swift` free-PiP pan). **WGSNAP1031** weak magnet snap for floating widgets (6×12 grid, 12 pt margins, pulls within 10 pt): new `ShotGuideCameraKit/Sources/CameraUI/FloatingWidgetSnap.swift` + tests; wired into sub widgets, depth monitor, dual HUD, scope widgets, HUD widgets (portrait only), preview pane editor, mic group (clamped by the real group frame — fixes the bounce back on release). **LUTNOR1031 / LUTCPH1031** Oslo and Copenhagen looks; night_glow renamed Miami → Bangkok (session's default; not confirmed by the user); OpenSourceNotices updated. Verified: `swift test --filter FloatingWidgetSnapTests` 4/4. Unverified on device: PiP anywhere, snap feel (10 pt / 6×12 are guesses).
- From "프로세싱 큐" (local_cd8c17f2): **QPAUSE1031** capture comes first — `CameraProcessingActivity.isCaptureActive` (recording, or 2 s after a still shutter), `waitUntilCaptureIdle()` between photo-processing steps, video exports (PiP/denoise/LUT/HUD) stop when capture starts and resume from their checkpoint, "Paused for Capture" stage, queue tasks at utility/background priority, low-priority CIContexts; queue progress percentages for photo and video jobs. **QLUTFIX1031** photo job re-fetches its LUT from the library when the saved cube file is missing. "Capture Again" stage for photo items that need a new capture. **GRPROT1031** mic group drag starts from the offset clamped to the current screen (a portrait-sized offset no longer eats a landscape drag); **DRAGDIAG1031** `audio_group_drag_ended` diagnostics still present (keep/remove undecided). Verified: device-signed build; `testQPAUSE1031StillShutterHoldsProcessingUntilHoldExpires` and `testRESOPT1002…` passed on an iPhone 11 *simulator* (SIMRUL1003: simulator use needs the user's explicit approval — not recorded here); "Capture again" seen on the user's screenshot. Unverified: progress bar while a job runs, real pause/resume during capture, heat.
- Main-session fix during merge — **MERGE1031** (`CameraAudioWaveformOverlay.swift` `groupOffset`): WGSNAP1031 snapped the mic group even at rest, pulling the docked set from its 3 pt margin onto the screen edge (`testMicrophoneRendersAtSecondaryMenuBaseline` failed: minX 0 vs 3). Snap now applies only while a drag moves the set.
- Checks: all session marker IDs present in code (no overwritten edits); 29 bundled cube files match the presets exactly; `ShotGuideCameraKit` `swift test` 176 XCTest + Swift Testing suites pass (incl. CaptureEngine and FloatingWidgetSnap); device `xcodebuild test-without-building` on iPhone 18 Pro Max — DeferredCaptureProcessingTests, DeferredPhotoProcessingTests, CameraChromeLayoutTests, HorizonLockTests, LUTSET0908, CRAUTO1002: 109 run, 3 skipped, 1 failure → fixed → CameraChromeLayoutTests 5/5 (`scratchpad/merge_tests.log`, `merge_tests2.log`). Latest build installed on iPhone 18 Pro Max (iPhone 11 Pro still has the 디버깅 session's earlier build).

## LUTFINAL1031 — Final check: overlapping looks replaced (2026-10-31)
- Nearest-neighbour check on the 11 untouched iPhone photos (`scratchpad/nn.py`, mean ΔE per pair). Found three clusters: near-original (Maldives CC0 7.4, Dubai 7.0), teal-shadow/warm cinema (London CC0 7.4, Prague/Singapore 7.3, LA 7.9), pastel/faded (Marrakech–Copenhagen 7.0, Santorini 7.5, Lisbon 8.0).
- Changes: Maldives → new in-house vivid Velvia-style landscape (`maldives_vivid`); London removed → **Vienna** 🇦🇹 navy→apricot duotone (`vienna_duotone`); Marrakech redesigned (matte desert: terracotta-rose mids, cream highlights, cobalt sky, greens to sand, cool shadows); Dubai teal/magenta split stronger; Singapore magenta/orange stronger. CC0 `teal_punch.cube` and `emerald_film.cube` removed from the bundle (a saved selection of them falls back to identity, as before); three CC0 cubes remain unmodified.
- After: every pair ≥ 7.5 except the by-design ones (Berlin–Apple 6.6: Berlin keeps the primaries untouched; Budapest–Reykjavik 7.3: both near-mono; Dublin–Berlin 7.4: both selective). No newly clipped highlights or artifacts on any of the 11 photos for the changed looks.
- Tests: sample LUT in four `CameraProcessingTests` switched from `shotguide-teal_punch` to `shotguide-maldives_vivid`; name list updated (29 looks + Apple). `testLUTSET0908…`, `testLUTRG913A1…` PASS on iPhone 18 Pro Max (`scratchpad/final_luts4.log`); app installed. Not run: the four camera tests that use the sample LUT.

## LUTTHUMB1031 — LUT menu previews graded like the camera (2026-10-31)
- Finding: the LUT menu thumbnails are rendered live from the current cube files on `LUTReference` (no stored previews), so they already follow every look change; but they graded in Display P3 while the cubes are authored/verified as Rec.709/sRGB and the SDR camera path grades in the capture space (Rec.709 for video). Saturated colours therefore read stronger in the menu than on camera.
- Change (`ShotGuide/CameraLUTPickerView.swift`, `CameraLUTReferenceThumbnailRenderer`): grade and encode thumbnails in sRGB.
- Expected menu (same reference image, sRGB): `scratchpad/real/menu_thumbs.png`.
- Build SUCCEEDED, installed on iPhone 18 Pro Max. Unverified: the menu opened on device (needs taps).

## LUTWORLD1031 / LUTFINE1031 / LUTREAL1031 — 29 city looks, tuned apart, verified on the user's iPhone photos (2026-10-31)
- New looks (`Scripts/generate_world_luts.py`): Reykjavik 🇮🇸 B&W, Istanbul 🇹🇷 sepia, Budapest 🇭🇺 bleach bypass, Dublin 🇮🇪 grey + greens, Santorini 🇬🇷 airy high-key, Stockholm 🇸🇪 day-for-night, Amsterdam 🇳🇱 cross-process, Bali 🇮🇩 Aerochrome infrared, Dubai 🇦🇪 cyber teal/magenta, Marrakech 🇲🇦 dusty desert, Lisbon 🇵🇹 instant film, Barcelona 🇪🇸 Kodachrome slide.
- Renames (user: no Chinese cities): Shanghai → Singapore 🇸🇬 (file renamed), Hong Kong → Hanoi 🇻🇳 (file `hong_kong_90s.cube` kept so a saved selection survives).
- Berlin (LUTGRAY1031E): only red, yellow, green (reaching real yellow-green grass) and blue keep colour; the rest neutral grey. Helsinki (LUTBLU1031C): cold, icy balance with blues/cyans emphasised, warm and green quieted (separate from Oslo).
- LUTFINE1031 distinctness (`scratchpad/lutdist.py`, mean ΔE over reference crops + hue chart + grey ramp): closest pair went 4.3 → 6.7 (Reykjavik–Dublin, which differ by design only in greens). Retuned: Prague, Singapore, Marrakech, Barcelona, Dublin, Budapest, Santorini, Lisbon, Oslo (STRENGTH 2.1). The five CC0 OpenShot cubes are unmodified.
- LUTREAL1031 on 11 untouched iPhone photos (`scratchpad/real/`, `realcheck.py`): fixed newly clipped highlights with a soft shoulder (Seoul 7.9→0, LA 16.9→0, Quebec 12.8→0, Singapore 5.4→0, Bali 14.9→0, Dubai 5.1→0, Amsterdam 4.0→0, Paris 10.9→0 %); Dubai no longer turns red paint magenta or lamp-lit pavement pink; Oslo and Bali no longer recolour yellow wood. Remaining by design: Stockholm/Paris deep blacks; CC0 Rome/Havana/London unchanged (clip/crush on the sunset/dark photos).
- Test `testLUTRG913A1…` now samples a skin swatch and a blue swatch (several looks protect skin on purpose); `testLUTSET0908…` lists all 29 names. Both PASS on iPhone 18 Pro Max (`scratchpad/final_luts3.log`); app installed. Contact sheets: `scratchpad/real/sheet_r*.png`.
- Unverified: looks on live preview and saved video on device.

## LUTBLU1031 — Helsinki, Berlin's opposite (2026-10-31)
- `Scripts/generate_helsinki_lut.py` → `ShotGuide/LUTs/helsinki_blue.cube`, "Helsinki" 🇫🇮: warm sepia-cream grey (brown shadows, cream highlights, lifted blacks) with only blues (215° ±20°, fade ±58°) and cyans (185° ±10°, fade ±42°) kept and deepened; reds, yellows, skin and greens go to the warm grey. Berlin is the reverse (cool teal-grey, warm accents kept).
- Charts/photos: `scratchpad/helsinki_chart.png`, `helsinki_photo.png` (Berlin vs Helsinki).
- `testLUTSET0908…`, `testLUTRG913A1…` PASS on iPhone 18 Pro Max (18 looks incl. Apple default; `scratchpad/helsinki.log`); app installed. Unverified on real scenes.

## LUTQBC1031 / LUTGRAY1031C / LUTSGP1031 — Quebec autumn look; Berlin keeps yellow; Shanghai renamed (2026-10-31)
- LUTSGP1031: the night-neon look is now "Singapore" 🇸🇬 (`singapore_neon.cube`, `Scripts/generate_singapore_lut.py`); the earlier file/name were removed.
- LUTGRAY1031C (`Scripts/generate_berlin_lut.py`): yellows (52° ±10°, fading by ±24°) kept like the reds; orange between them stays grey. Chart `scratchpad/bq_chart.png` (middle rows).
- LUTQBC1031 Quebec 🇨🇦 (`Scripts/generate_quebec_lut.py` → `quebec_autumn.cube`), from two autumn reference stills (`scratchpad/ref/autumn1.png`, `autumn2.png`: median saturation 0.7, warm shadows and highlights, hues concentrated 0–60°). Warm all the way down, reds/oranges/yellows richer, greens turned 48° toward olive/amber, blues to slate, skin not pushed. Distinct from Rome (neutral shadows, green-yellow wash). Chart `scratchpad/bq_chart.png` (bottom rows), photo `bq_photo.png`.
- `testLUTSET0908…` and `testLUTRG913A1…` PASS on iPhone 18 Pro Max (17 looks incl. Apple default; `scratchpad/quebec.log`); app installed. Unverified: real autumn/neon scenes on device.

## LUTGRAY1031 / LUTPRG1031 / LUTSGP1031 — Berlin, Prague, Singapore looks (2026-10-31)
- LUTGRAY1031(+B) Berlin 🇩🇪 (`Scripts/generate_berlin_lut.py` → `berlin_gray.cube`): teal-grey picture (cool shadows, cream highlights), reds kept and deepened, blues/greens back at a third (user: "add blue and green"; reference still 3, Euljiro).
- Six user reference stills measured (`scratchpad/refstats.py`, crops in `scratchpad/ref/`) against the existing looks (`lutcmp.py` ramp/hue stats). Kept only the non-overlapping ones:
  - 1 rooftop (muted teal + red neon) → overlaps Tokyo / Hong Kong — skipped.
  - 2 rainy airport (bright creamy near-grey, some red) → overlaps Berlin — skipped.
  - 3 Euljiro (grey-teal + strong red) → folded into Berlin.
  - 4 wedding (low-key, deep teal shadows, coral skin) → **Prague 🇨🇿** `prague_dusk.cube` (`generate_prague_lut.py`).
  - 5 Busan (vivid cyan sky, green-cyan mids) → overlaps Maldives / Seoul — skipped.
  - 6 neon alley (amber highlights, magenta neon, deep blacks) → **Singapore 🇸🇬** (first named Shanghai; renamed at the user's request) `singapore_neon.cube` (`generate_singapore_lut.py`; yellow hue turn kept small/wide to avoid a stripe).
- Registered in `CameraLUTLibrary.swift` (names, flags), `LUTs/ATTRIBUTION.md`, LUT name test list. Previews: `scratchpad/berlin_both.png`, `new_chart.png`, `new_luts_preview.png`.
- `xcodebuild test-without-building … -only-testing:…/testLUTSET0908… -only-testing:…/testLUTRG913A1…` → both PASS (16 looks, all distinct, all change pixels) (`scratchpad/newluts.log`). App installed on iPhone 18 Pro Max. Unverified: the looks on real camera scenes.

## LUTNOR1031B / RAWICON1031 — Stronger Oslo; RAW LUT icon (2026-10-31)
- LUTNOR1031B (`Scripts/generate_oslo_lut.py` → `ShotGuide/LUTs/oslo_fjord.cube`): every grading term scaled by `STRENGTH = 1.8` (contrast, green/aqua saturation, value shifts, teal shadow split); hue turn only ×1.15 because a full 1.8× yellow→green turn showed a band between yellow and green. Comparison chart (original / previous Oslo / new Oslo): `scratchpad/oslo_cmp.png`, made with `scratchpad/lutcmp.py`. Skin patches unchanged.
- RAWICON1031 (`ShotGuide/CameraControlsView.swift` `LUTRGBIcon`): in photo modes with RAW selected the top LUT icon is the additive RGB diagram — filled red, green, blue circles with `.plusLighter`, white where all three overlap.
- Build SUCCEEDED, installed on iPhone 18 Pro Max. Unverified on device: Oslo on real scenes, the RAW icon on screen.

## UNITCMP1031 / NAMECLASH1031 — Baseline (2bfd346) vs current on iPhone 18 Pro Max; PiP composite name clash fixed (2026-10-31)
- Baseline: temporary worktree of `2bfd346`, `build-for-testing` to its own DerivedData, then the 40 tests that failed in UNITFULL1031 (LOG11O1005 left out — it crashes the test host) run on both builds back to back (`scratchpad/cmp.sh`, `cmp-base.log`, `cmp-cur.log`, `cmp.txt`). Worktree and its DerivedData removed afterwards.
- Fail in both (existing on this device, not from this work): BubbleLevelHaptics, PRVCRS1003, ACTPER1005 ×3, APPREF0908, ASPECT1020, HFR1020 ×3, MICRES1020, PORMAT1003 ×2, PhotoDepthNormalizer, RECICL1005, RESTART1020, MCROTA1009 (Actual capture).
- Passed in both on this run (flaky in the full run): all Map/HUD tests, SENCAT1020, PIPBG1003A, HUDSAV1005, MCROTA/ROTAUT ×3, LUTRG913A1.
- Base pass → current fail, now resolved:
  - NAMECLASH1031 (product bug, `ShotGuide/DeferredCaptureProcessing.swift` `readableLibraryFilename`): with FILENAME1031 a Multi Camera PiP take saved its originals and its composite both as `<date>_<time>_Video.mov`; the save step reuses an existing asset with the same name and time, so the composite was matched to the back-camera original and never reached Photos (`testCRAUTO1002…`: "Front PiP must be visible", red 0). Composites now carry `PiP` / `DualAspect`, originals of such takes are `_Original`, and an untagged processed file is `_Edited`, never `_Video`. CRAUTO1002 PASS.
  - LUTFST1011 ×2: the test's Photos-readback stub required exactly one filename; the app now checks the readable name plus the on-disk/legacy names. Stub relaxed; PASS.
  - A18MIC1005 (audio track names): only the current run converted the saved original to MP4 (`save_format_video_converted` ×2) because the device's stored save container is MP4 at that moment; MP4 passthrough drops the QuickTime track names. Environment-dependent, not code — but it means choosing MP4 loses the iPhone/AirPods track labels.
- Test updates: LUT count assertion no longer fixed (looks are still being added — now 12); Photos name regex for originals.
- `xcodebuild test-without-building … -only-testing:ShotGuideTests/DeferredPhotoProcessingTests -only-testing:…/testLUTSET0908… -only-testing:…/testCRAUTO1002…` → 26 run, 3 skipped, 0 failed (`scratchpad/fix3.log`); `DeferredCaptureProcessingTests` 30/30 (`fix1.log`).
- Noticed, not changed: `CameraCaptureController+SettingsPersistence.swift` now restores the stored `camera.timeLapse.interval` instead of forcing 0 (INTERVAL1031 at `2bfd346` forced 0 so a stored Video interval could not keep turning videos into time-lapse). Made by another session; confirm it is intended.

## UNITFULL1031 — Full ShotGuideTests on iPhone 18 Pro Max (2026-10-31)
- Command: `xcodebuild test-without-building -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" -destination 'platform=iOS,id=00008160-000E195A1140000A' -derivedDataPath /private/tmp/edge1030-dd -parallel-testing-enabled NO -only-testing:ShotGuideTests` — log `scratchpad/unitfull.log`, failed list `scratchpad/failed.txt`.
- Result: 841 executed, 40 skipped, 41 test cases failed (88 assertion failures), 550 s.
  - Map/HUD (12): RideHUDLayoutTests ×4, RideHUDMapExtentDiagnosticsTests ×2, RideHUDMapSnapshotProviderTests ×5, RealtimePiPRecordingTests ×1 — live MapLibre/snapshot rendering.
  - Camera did not open / MultiCam did not start ("camera never became available", `cameraUnavailable`, "MultiCam session did not start… system pressure 0.44", `InvalidTransition`): HFR1020 ×3, ASPECT1020, MICRES1020, RESTART1020, SENCAT1020, RECICL1005, ACTPER1005 ×3, MultiCamRotationTests ×4, PRVCRS1003.
  - Photos readback / haptics: LUTFST1011 ×2 (`photoLibraryReadbackFailed`), BubbleLevelHaptics (CoreHaptics -4805).
  - Expectation drift from this branch, test updated: `testA18MIC1005…` Photos name (now `yyyyMMdd_HHmmss_Original[_n].ext`, FILENAME1031), `testLUTRG913A1…` bundled count 5 → 10 (LUTNAME1031).
  - Still to judge: `testA18MIC1005…` audio track names (iPhone/AirPods) missing in the saved copy; PORMAT1003 ×2 path `depth_blur_ci` vs expected `portrait_effects_matte`; LOG11O1005 crashes the test host on iPhone 18 (`setMaxPhotoDimensions` not in the format's list); CRAUTO1002 front PiP not visible in the Photos copy; APPREF0908; PIPBG1003A timeout; PORMAT/PhotoDepthNormalizer.
- Retry of the 41 alone (`scratchpad/unitretry.log`): PRVCRS1003, A18MIC1005 (track names), ACTPER1005 ×3, APPREF0908, ASPECT1020 (`notConfigured`), CRAUTO1002 failed again; the run stopped after the LOG11O1005 host crash and restart, so the rest did not re-run.
- Not known: which failures already existed at `2bfd346` — no baseline run on this device yet.

## ARCHHW1031 — 캡처 엔진 재작성 전 기준 측정 (iPhone 11 Pro, 2026-10-31)
- 목적: 엔진 재작성(B, `docs/review-2026-10-31/ARCHHW1031-structure-and-hw-resources.md`)의 전후 비교 기준. 현재 엔진(`-CaptureEngineV2` 없음) 기준.
- 기기: iPhone 11 Pro `00008030-001628201AD2802E`, USB 유선, 화면 잠금 해제 상태에서 측정. 빌드: `build-for-testing`이 아닌 `build` 성공(`build/validation/ARCHHW1031/build-ip11.log`, `** BUILD SUCCEEDED **`), 같은 빌드를 `devicectl device install app`으로 설치.
- 소스: HEAD `2bfd346` + 미커밋 변경(`build/validation/ARCHHW1031/source-head.txt`에 파일 수 기록). 같은 소스에서 엔진 신규 파일(`CaptureEngine` 패키지, `CameraGPUResources`)은 아직 앱에 연결되지 않았다.
- 비교 조건 주의: 다른 세션의 미커밋 변경이 같은 트리에 있어 빌드 결과가 바뀔 수 있다. 전후 비교는 같은 커밋 기준으로 다시 해야 한다.

### 1. 콜드 스타트 (`-ShotGuideUI…` 인자 없이 `devicectl process launch --terminate-existing`, 5회)
| 실행 | `camera_start_requested` → `camera_start_ready` (`log_host_seconds`) |
|---|---|
| 1 | 836.8 ms (설치 직후) |
| 2 | 534.7 ms |
| 3 | 531.5 ms |
| 4 | 620.1 ms |
| 5 | 524.8 ms |
- 중앙값 **534.7 ms**, 최대 836.8 ms. 근거: `build/validation/ARCHHW1031/ip11-baseline-cold.jsonl`, `ip11-baseline-cold-summary.json`.
- 참고: 같은 시각에 다른 세션(12:56) 기록이 섞여 있어 측정에서 제외했다.

### 2. 5분 녹화 (`PERF1011A1` soak 인자, `-ShotGuideUITestRecordingResolution hd1080` 지정)
- 결과 파일: `build/validation/ARCHHW1031/perf1011a1/0F4C3201-3615-42A6-A371-A7D8F4B72227/measurements.json`(+ `diagnostics.jsonl`, `diagnostics-manifest.json`).
- **probe 상태: `failed`** — `Missing or reused Photos assets`. 녹화 자체는 끝났고 원본은 사진 보관함에 저장됐다(`originalSavedToPhotos=true`, `savedToPhotos=true`). 이 실패는 저장 자산 확인기의 문제로 보인다(IP11ALL1025 기록에도 같은 실패가 있었다). 확인기 원인은 아직 확정하지 않았다.
- **요청과 달랐다**: 1080p를 요청했지만 실제 기록은 **4032×3024(세로 3024×4032), 30 fps**였다(`encodedWidth=3024 encodedHeight=4032`, `nominalFPS=30.0`, `measuredFPS=30.000`). 해상도 인자가 적용되지 않은 원인은 확인하지 않았다. 따라서 이 수치는 1080p 기준선이 아니라 기기 기본 촬영 포맷 기준선이다.

| 항목 | 값 |
|---|---|
| 기록 길이 | 300.34 s (`durationSeconds=300.341667`) |
| 녹화 시작 (`record_start`) | 680.1 ms |
| 정지 → idle (`record_stop_to_idle`) | 4,151 ms |
| 정지 → 원본 저장 (`record_stop_to_originals_saved`) | 4,987 ms |
| 전달된 프레임 | 9,147 (기대 약 9,000) |
| 프레임 간격 p95 / 최대 | 33.4 ms / 133.3 ms |
| 콜백 처리 p95 / 최대 | 3.4 ms / 33.3 ms |
| PTS 역행 | 0 |
| 추정 누락 프레임 (PTS 기준) | 6 |
| 열 상태 (진단 로그) | 기록 중 `nominal` → `fair` → **`serious`** 까지 올라감 |
| 배터리 | 100%(`battery_level 1`, 충전 상태 3) |
| 저장 공간 | 여유 약 134 GB |

- 열 참고: 기록 시작 시 열 상태가 `nominal`이었고 5분 동안 `serious`까지 올랐다. 이 측정의 열 상승 값을 엔진 개선의 기준으로 쓴다.
- 근거: `build/validation/ARCHHW1031/ip11-rec-progress.jsonl`, `ip11-rec-final.jsonl`, `ip11-rec-screen.png`.

### 3. 이번 기준선으로 말할 수 없는 것
- 1080p30 기준선은 아직 없다. 해상도 인자가 적용되도록 고친 뒤 다시 측정해야 한다.
- 모드 전환 시간, 첫 사진 시간, 멀티캠 PiP 측정은 아직 하지 않았다.
- 같은 빌드의 엔진 A/B(`-CaptureEngineV2`)는 아직 없다. 엔진은 아직 앱에 연결되지 않았다.
- probe의 `failed` 상태와 자산 확인기 원인은 확정되지 않았다. 녹화와 저장은 기록에 근거가 있지만, 자산 확인 통과로 보고하지 않는다.

## UNIT1031 — Targeted app unit tests on iPhone 18 Pro Max (2026-10-31)
- First run failed to compile: `ShotGuideTests/CameraChromeLayoutTests.swift` built `DualPreviewLayoutBar` without the new `prompterAvailable` / `onTogglePrompter` (CRTMRG1031B). Fixed in the test.
- `xcodebuild test -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" -destination 'platform=iOS,id=00008160-000E195A1140000A' -derivedDataPath /private/tmp/edge1030-dd -parallel-testing-enabled NO -only-testing:...` (logs `scratchpad/unit2.log`, `unit3.log`):
  - PASS `CameraProcessingTests/testLUTSET0908BundledLooksAreCompleteAndDistinct` (10 bundled looks Seoul … Paris, distinct).
  - SKIP `CameraFeatureModelsTests/testPERF1011A1RegionalLUTAcceptancePreservesPreferencesAcrossModes` — needs launch argument `-ShotGuideUITestNoPreferencePersistence`, which `xcodebuild test` does not pass; not run.
  - `CameraChromeLayoutTests` 5/5 PASS after a fix: `testMicrophoneRendersAtSecondaryMenuBaseline` failed because the stored mic-set drag offset (MICGRP1031, `camera.waveform.group.offsetX/Y`) moved the card; the test now clears and restores those keys.
- Not run: the full `ShotGuideTests` suite (~819 tests; an earlier full run on iPhone 11 Pro left the camera stack broken until reboot).

## CINFOC1031 — Cinematic focus behavior moved to the top Focus menu (2026-10-31)
- `ShotGuide/CameraControlsView.swift`: in Cinematic the top-bar Focus menu lists Auto / Tracking / Fixed (`cinematicFocusBehavior`; icon viewfinder / scope / spot, yellow when not Auto). Other modes keep Auto / Manual. The settings panel's Cinematic section (focus menu and the "Cinematic ready · f/…" readback) was removed with its now-unused helpers.
- Build SUCCEEDED, installed on iPhone 18 Pro Max. Unverified on device: the Focus menu in Cinematic and tracking behavior while recording.

## MICGRP1031 / MIRROR1031 / PANELDEL1031 — Mic widgets as one set, front mirror menu, settings sections removed (2026-10-31)
- SUBDRG1031 extended: Multi Photo's sub widget (Preview Layout + Custom) drags with the shared offset and turns with the device (`ShotGuideCameraView.swift` `multiPhotoLayoutMenu`).
- MICGRP1031 (`CameraAudioWaveformOverlay.swift`): the microphone cards keep their docked stack and move only together (one drag on any card moves the set; offset `camera.waveform.group.offsetX/Y`); individual card dragging removed; resize in edit mode unchanged. Each card turns with `cameraContentRotationDegrees`. Cards now take touches outside edit mode (needed for the drag); the empty placeholder stays non-interactive.
- MIRROR1031 (`SensorPreviewMenuView.swift`, `ShotGuideCameraView.swift`): single-camera sensor menu shows "Mirror On/Off" while the front camera is in use (photo and video); it sets the existing `mirrorFrontCamera` (persisted `camera.mirrorFront`, reconfigures the connection). Not shown for multi-camera panes.
- PANELDEL1031 (`CameraControlsView.swift`): Dual Aspect ("Dual Recording"), Creator ("Creator Prompter") and Multi Photo ("Composition FOV") sections removed from the settings panel (Composition FOV keeps its stored value); the prompter's settings stay on the reader's own gear button.
- Build SUCCEEDED, installed on iPhone 18 Pro Max (`scratchpad/cr/s8.png` shows the panel before this change). Unverified on device: mirror menu and saved mirror result, mic set drag, landscape rotation of mic cards and Multi Photo widget.

## ROTWID1031 / SUBDRG1031 — Floating widgets turn in landscape; sub widget draggable; timer trace (2026-10-31)
- ROTWID1031: analysis scope widgets (`CameraAnalysisPreview.swift`, `rotationDegrees`, frame swapped on a quarter turn) and the depth monitor turn with `cameraContentRotationDegrees`. The Multi Camera layout bar now uses `CameraLandscapeOverlayModifier` with the device rotation in every case (was only in landscape multicam presentation); Video's Cinematic capsule already rotated.
- SUBDRG1031 (`ShotGuideCameraView.swift`): the sub widget (Multi Camera layout bar, Video's Cinematic) drags with a 12 pt threshold (taps still go to its buttons); one shared offset in `camera.subWidget.offsetX/Y`.
- Timer trace (`-ShotGuideDebugCarryTest -ShotGuideDebugTimerTrace`, `Documents/CARRYTEST.txt`): timer 3 stayed 3 in Video, Multi Photo, Multi Camera, Photo, Creator — the earlier 0 did not reproduce. Seen instead: `setMode(.multiPhoto)` showed multiPhoto at 1.5 s then video again at 2.0 s, and EV 0.7 set right after launch ended as 0.0 — changes made while the camera is still starting can be lost (not fixed).
- Dual Aspect panel section is enabled only when the Multi Camera layout is Portrait on Top or Landscape on Top (`MultiCameraLayout.engineMode == .dualAspect`).
- Build SUCCEEDED, installed on iPhone 18 Pro Max; portrait screenshot `scratchpad/cr/s7.png` unchanged layout. Unverified: landscape rotation of each widget, dragging the sub widget, debug-run timer left at 3 s on the device.

## TOPSHR1031 / PRMCLR1031 — Top-bar settings shared across modes; prompter colors fixed (2026-10-31)
- TOPSHR1031 (`ShotGuide/CameraCaptureController.swift`): `carryTopBarSettings` now also carries exposure bias, exposure mode, manual ISO, shutter, flash, torch and Live Photo (off in Multi Photo and in photo modes with Horizon Lock). On a mode switch `restoreModeProfileExtras(keepsLUT: true)` keeps the current LUT and intensity instead of the target mode's stored one; a stored RAW codec yields to a carried LUT. (Already shared before: timer, grid/overlay, scopes, level, depth, microphone, aperture, focus, white balance, stabilization, horizon.)
- Device check: `devicectl ... process launch ... -- -ShotGuideDebugCarryTest` (debug probe extended with EV/flash/LUT), result `Documents/CARRYTEST.txt`:
  - ev=0.7, flash=on, lut=shotguide-teal_punch kept through photo → multiPhoto → dualCapture → creator → photo. hist/zebra kept.
  - Problem found: timer 3 → 0 on entering Multi Photo and stays 0 afterwards. Cause not found (partial log copy). Also two `setMode` calls in the probe (video, photo) did not take effect within 6 s (busy/deferred).
- PRMCLR1031 (`CameraCreatorPromptSettingsView.swift`, `ShotGuideCameraView.swift`): Text Color and Background Color pickers removed; the reader is always white on black (matching the recording). `shotguide.creator.textColor/backgroundColor` AppStorage no longer read.
- Build SUCCEEDED, installed on iPhone 18 Pro Max. Unverified on screen: prompter settings sheet, reader colors.

## MCPIP1031 / MODORD1031 — Multi Camera free PiP, picker order (2026-10-31)
- MCPIP1031 (`ShotGuide/ShotGuideCameraView.swift`): Multi Camera (PiP layout, no custom layout) now passes a `MultiCamFreePiPLayout` like Creator: main = the main pane's upright image aspect-fit in the full screen, canvas = band between the top bar and the bottom controls. The PiP can be dragged/pinched anywhere in that band, outside the main image; it is stored relative to the main image and the recorder clamps it (`DualCapturePiPVideoProcessor` `pipRect.clamped`), so outside positions are recorded at the nearest edge.
- MODORD1031 (`ShotGuide/CameraControlsView.swift` `visibleModes`): picker order Photo · Video · Multi Photo · Multi Camera, other modes after them.
- Build SUCCEEDED, installed on iPhone 18 Pro Max. Screenshot `scratchpad/cr/s6.png`: picker shows Photo · Video · Multi Photo; Video sub widget shows "Cinematic" under the top bar.
- Unverified: PiP drag outside the main image on device, recorded PiP at the edge, preview of a landscape main image.

## CINTOP1031B — Cinematic moved to a Video sub widget (2026-10-31)
- Rule: shared controls in the top bar, mode-specific ones in the sub widget below it.
- Change: Cinematic toggle removed from the top bar (`CameraControlsView.swift`); Video/Cinematic now show a centered "Cinematic" capsule under the top bar (`ShotGuideCameraView.swift`, same position as Multi Camera's layout widget), yellow `film.fill` when on, disabled while recording/countdown.
- Build SUCCEEDED, installed on iPhone 18 Pro Max. Screenshot `scratchpad/cr/s5.png` (app reopened in Multi Camera): top bar has no film/prompter icons; Multi Camera widget shows Picture in Picture · mask · HUD map · Prompter bubble.
- Unverified: Video sub widget on screen and its tap switching Video ⇄ Cinematic; Prompter menu taps.

## CRTMRG1031B — Prompter menu beside the HUD icon (2026-10-31)
- Rule from user: shared controls live in the top bar; mode-specific controls live in the sub widget below it.
- Change: Multi Camera center widget (`ShotGuide/CameraDualPreviewLayoutBar.swift`) gets a Prompter icon (`text.bubble`, yellow when on) beside the GPS HUD icon. Its menu holds On/Off (Multi Camera ⇄ Creator via `camera.setMode`) and, when on, Presentation (Overlay / Independent). The separate presentation button in Creator moved into this menu; the top-bar prompter toggle added earlier was removed (no duplicate). HUD icon stays hidden in Creator as before.
- Exposure popover: value row now spans the width (Reset right-aligned).
- Build SUCCEEDED, installed on iPhone 18 Pro Max. Screenshot `scratchpad/cr/s4.png` (user was in Video) shows the new exposure popover style (Auto/Manual rows, ISO slider).
- Unverified: Prompter icon/menu on device, Creator ⇄ Multi Camera switching from it, taps in Creator with independent prompt.

## LUTORDER1031 (2026-10-31) — Dublin→London, Seoul을 목록 맨 위로
- 요청: "London으로"(Emerald Film, 국기 🇬🇧), "서울을 가장 위에". `CameraLUTLibrary` 내장 목록에서 Seoul을 Apple 기본 다음 첫 번째로 이동, 목록 테스트 순서 갱신. 빌드 BUILD SUCCEEDED, 설치. 미검증: 기기 목록 순서 표시.

## LUTFLAG1031 (2026-10-31) — 상단 LUT 아이콘 오른쪽 아래에 도시 국기
- 요청: "상단의 LUT 아이콘 하단에 국기로 알기 쉽게, RGB 오른쪽 아래에".
- 구현: `CameraLUTLibrary.flags`(내장 파일명→국기 이모지: Maldives 🇲🇻, Rome 🇮🇹, Havana 🇨🇺, Miami 🇺🇸, Dublin 🇮🇪, Seoul 🇰🇷, Hong Kong 🇭🇰, Tokyo 🇯🇵, Los Angeles 🇺🇸, Paris 🇫🇷), `CameraCaptureController.lutIconFlag`(현재 모드가 실제 적용 중인 LUT 기준, 가져온 사용자 LUT는 없음), `LUTRGBIcon(flag:)`가 아이콘 오른쪽 아래(10pt, +4/+4)에 표시. LUT가 꺼지면 숨김.
- 검증: 빌드 BUILD SUCCEEDED, 설치 후 `devicectl device process launch` + `capture screenshot`(scratchpad `flag.png`): Multi Camera 가로 상태에서 Dublin 🇮🇪 국기가 RGB 아이콘 모서리에 표시(가로라 아이콘과 함께 회전되어 화면상 왼쪽 아래).
- 추가 요청 "LUT 미리보기 오른쪽 하단에 국기": `CameraLUTPickerView` 각 미리보기 썸네일 오른쪽 아래에 국기(18pt, 그림자) 표시, 원본(Apple)·가져온 LUT는 없음. 빌드 BUILD SUCCEEDED, 설치.
- 사용자 지시: 중국 본토 도시는 이름 후보에서 제외(Hong Kong은 사용자 지정이라 유지).
- 미검증: 세로 화면, 다른 LUT 전환 시 국기 변경, LUT 선택 창의 국기 표시(창을 여는 UI 조작 필요).

## LUTCITY1031 (2026-10-31) — 내장 LUT 전체를 도시 이름으로
- 사용자 결정: "도시로 하자 전부다. 한국은 서울로", "우리 앱의 LUT 컨셉은 도시다".
- 이름(색감 비교 근거, scratchpad `old_sample.png`/`old_chart.png`): Teal Punch→Reykjavik(차가운 청록)→Maldives(사용자: "유명한 도시·수도 위주, 휴양지도(괌·사이판·몰디브·세부·파타야)"), Golden Years→Rome(금빛 호박), Faded Memories→Havana(바랜 빈티지), Night Glow→Miami(선명한 시안·마젠타, 깊은 검정), Emerald Film→Dublin(어둡고 차분한 고대비)→London(사용자 결정), Korea→Seoul, Hong Kong 유지, Japan→Tokyo, USA→Los Angeles, France→Paris.
- 변경: `CameraLUTLibrary.swift` 표시 이름, 생성 스크립트 TITLE·주석, `ATTRIBUTION.md`·`OpenSourceNotices.txt`(원 제작자 표기에 새 이름 병기), 내장 목록 테스트. 파일·식별자는 그대로라 저장된 선택 유지. 색감 변화 없음.
- 검증: 빌드 BUILD SUCCEEDED, iPhone 18 Pro Max 설치. 미검증: 기기 목록 표시, 앱 단위 테스트 실행.

## LUTNAME1031 (2026-10-31) — 필터 이름 변경
- 요청: "홍콩1을 홍콩, 홍콩2를 일본으로", "서머플랫폼은 한국으로".
- 추가 요청: "캐리비안 해적 → 프랑스". Pirate Gold→"France"(파일 `pirate_gold` 유지), 빌드·설치 완료. 이어서 "히어로는 미국" → Hero Cinema→"USA"(앱 UI 영어 규칙, 파일 `hero_cinema` 유지).
- 변경: 표시 이름만 Hong Kong 1→"Hong Kong", Hong Kong 2→"Japan", Summer Platform→"Korea"(`CameraLUTLibrary.swift`, 생성 스크립트 TITLE·주석, `ATTRIBUTION.md`, 내장 목록 테스트). 파일·식별자(`hong_kong_90s`, `hong_kong_street`, `summer_platform`)는 유지 → 저장된 선택 유지. 색감 변화 없음.
- 검증: 빌드 BUILD SUCCEEDED, iPhone 18 Pro Max 설치. 미검증: 기기 LUT 목록 표시.

## LUTHK1031e (2026-10-31) — Hong Kong 2: 100%에서 입술·안경 반사까지 진한 빨강
- 사용자 보고(Photo 스크린샷): 100%에서 입술과 안경 렌즈 반사(분홍빛 코팅)가 짙은 빨강으로 변함.
- 원인: 빨강 범위 채도 +0.90 배수와 명도 −16%가 채도와 무관하게 적용되고, 마젠타→빨강 색상 이동(300→320, 330→350)이 분홍을 빨강으로 끌어옴.
- 수정(`Scripts/generate_hong_kong_90s_lut.py` `street`): 빨강 강조를 이미 채도 높은 빨강(s 0.40→0.70 사이에서 점진)에만 적용(0.30 + 0.45×strong), 명도 감소도 같은 조건. 마젠타 이동 완화(300→305, 330→338).
- 확인(맥, 큐브 직접 샘플): 입술 (0.62,0.38,0.38)→(0.64,0.38,0.36), 분홍 반사 (0.70,0.50,0.62)→(0.77,0.65,0.68), 피부 (0.78,0.58,0.48)→(0.86,0.67,0.53), 트램 빨강 (0.80,0.12,0.12)→(0.78,0.01,0.00), 청록 벽 (0.35,0.70,0.70)→(0.10,0.82,0.75). 빌드 BUILD SUCCEEDED, 번들 큐브 동일, iPhone 18 Pro Max 설치.
- 사용자 확인: "좋아졌음"(기기에서 재확인).

## LUTICON1031 (2026-10-31) — 상단 LUT 아이콘 색을 선택한 LUT에 맞춤
- 요청: "LUT에 따라서 상단 LUT 아이콘 RGB 색상도 거기에 맞춰서 변경".
- 구현: `CameraCaptureController.lutIconSwatches` — 빨강(0.85,0.16,0.14)·초록(0.18,0.72,0.22)·파랑(0.16,0.32,0.86) 견본을 현재 모드가 실제로 쓰는 LUT(전체 화면 LUT, Cinematic 영역 LUT면 인물→배경 순)로 `CubeLUT.sample` 후 강도만큼 섞음. `ShotGuideCameraView`가 Color로 바꿔 `CameraControlsView(lutIconColors:)` → `LUTRGBIcon(tint:)` 세 원의 테두리·채움에 사용. LUT 없으면 기존 회색, 견본 없으면 기본 RGB.
- 검증: 빌드 BUILD SUCCEEDED, iPhone 18 Pro Max 설치. 맥에서 같은 계산으로 LUT별 아이콘 미리보기(scratchpad `lut_icons.svg`): 예) Golden Years 갈색·회색·올리브, Faded Memories 흐린 3색, Pirate Gold 금빛 계열.
- 미검증: 기기 화면에서 LUT 바꿀 때 아이콘 색 변화(UI 조작 필요, 사용자 기기 사용 중), 강도 슬라이더 연동.

## LUTHK1031d (2026-10-31) — Hong Kong 2 특색 강화
- 요청: "홍콩2 특색이 좀 부족".
- 튜닝(`Scripts/generate_hong_kong_90s_lut.py` `street`): 대비 S 0.70→0.95, 검정 0.03. 기본 채도 0.68→0.50(나머지 색 거의 무채), 빨강 +0.90(354°±18°로 좁혀 피부 침범 줄임)·명도 −16%(진한 트램 빨강), 청록 +0.95·명도 +4%(밝은 아쿠아), 피부(24°±16°) +0.35로 창백해지지 않게. 그림자 따뜻한 갈색↑, 하이라이트 따뜻함↑(r +0.035, b −0.040).
- 검증: 맥 차트·샘플 비교(scratchpad `hk12_chart.png`, `hk12_sample.png`: 원본/1/2). 빌드 BUILD SUCCEEDED, 번들 큐브 동일, iPhone 18 Pro Max 설치.
- 미검증: 실제 거리 장면 앱 미리보기·저장본. 차트 빨강 경계에 33점 격자 보간으로 약간 계단이 보임(강한 채도 변화 구간).

## LUTHK1031c (2026-10-31) — 홍콩 LUT를 1/2로 분리
- 요청: "기존 홍콩 lut도 괜찮았는데 1/2로 나누자".
- 구현: `Scripts/generate_hong_kong_90s_lut.py`가 두 개를 생성. "Hong Kong 1" = 이전 초록 필름 버전(LUTDIST1031 값 그대로 복원, 파일 `hong_kong_90s.cube` 유지 → 기존 선택 식별자 `shotguide-hong_kong_90s` 그대로), "Hong Kong 2" = 빨강-청록 거리 버전(LUTHK1031b, 새 파일 `hong_kong_street.cube`). 내장 목록·`ATTRIBUTION.md`·목록 테스트 갱신.
- 검증: 맥 차트 비교(scratchpad `hk12_chart.png`: 원본 / 1 / 2). 빌드 BUILD SUCCEEDED, 번들에 두 큐브 포함, iPhone 18 Pro Max 설치.
- 미검증: 앱 안 미리보기·저장본, 앱 단위 테스트 실행.

## LUTHK1031b (2026-10-31) — "Hong Kong 90s"를 실제 홍콩 거리 사진 레퍼런스로 재튜닝
- 요청: Threads 게시물(@idler.bin, 홍콩 웨딩 스냅) "진짜 홍콩 사진" 느낌으로 홍콩 LUT만 다듬기.
- 레퍼런스 관찰: 빨강(트램·택시·네온)과 아쿠아-청록(트램·칠한 벽·관중석)의 두 색 위주, 그 외 색은 채도 낮음, 그림자는 어두운 따뜻한 갈색, 약간 매트한 검정, 피부는 중립. 이전 버전의 화면 전체 초록 기운은 레퍼런스와 다름.
- 구현(`Scripts/generate_hong_kong_90s_lut.py`): 초록 기운 제거. 단조 증가 색상 맵(제어점 표)으로 녹색·파랑을 하나의 아쿠아-청록으로 모으고 노랑→주황, 마젠타→빨강(색상 순서가 뒤집히지 않아 그라데이션 줄무늬 없음, 회색 근처는 채도에 비례해 약하게). 채도: 기본 0.68, 빨강 +0.70, 청록 +0.60. 대비 S 0.70, 검정 0.028, 그림자 따뜻한 갈색·하이라이트 약간 따뜻함.
- 과정: 가중치 기반 큰 색상 이동은 색 순서가 뒤집혀 차트에 줄무늬 → 제어점 보간 방식으로 교체.
- 검증: 맥 CIColorCube 차트·샘플 비교(scratchpad `hk_chart.png`, `grid_sample.png`). 빌드 BUILD SUCCEEDED, 번들 큐브 동일(`cmp`), iPhone 18 Pro Max 설치.
- 미검증: 실제 야외·야간 거리 장면에서 앱 미리보기·저장본.

## CRTHIT1031 / CRTMRG1031 — Creator taps blocked; Creator merged into Multi Camera (2026-10-31)
- Report: in Creator, top-bar and mode-picker taps did nothing. Log `ShotGuideLogs-20261031-200437.jsonl`: picker taps logged normally in Creator until 11:04:19 `creator_prompt_presentation_changed presentation=independent`; after that no `mode_gesture_*` at all (only the gear panel opened).
- Cause: with an independent prompt and PiP layout (`creatorFreePiP`), the multicam preview is raised to zIndex 6.5 above the controls (zIndex 0) and kept a full-canvas `contentShape`, so SwiftUI routed every touch to the preview. The UIKit `point(inside:)` pass-through never ran for SwiftUI controls.
- Fix (`ShotGuide/ShotGuideCameraView.swift`): the preview's content shape is the free-PiP band (`creatorFreePiP.canvas`) when that layout is active; otherwise unchanged.
- Merge (`ShotGuide/CameraControlsView.swift`): Creator removed from the bottom picker (shown as Multi Camera); top-bar Prompter toggle (`text.bubble`, yellow when on) switches Multi Camera ⇄ Creator, hidden while recording-disabled. Creator's center-top layout widget unchanged.
- Build SUCCEEDED (`-derivedDataPath /private/tmp/edge1030-dd`), installed on iPhone 18 Pro Max; screenshot `scratchpad/cr/s3.png` shows picker Video · Multi Camera · Multi Photo and the Prompter icon in the top bar.
- Unverified: tap test in Creator with independent prompt (top bar, picker) — devicectl cannot tap; Prompter toggle switching; turning the prompter off from Dual Aspect returns to Multi Camera (not Dual Aspect).

## CINTOP1031 / EXPICN1031 / EXPSHT1031 — Cinematic top toggle, exposure icon, separate shutter (2026-10-31)
- Change: Cinematic removed from the bottom mode picker; top-bar `film` toggle (Video ⇄ Cinematic, shown when the device offers Cinematic). Picker treats Cinematic as Video (`pickerCurrentMode`).
- Exposure: "EV +x.x" text → `plusminus.circle` icon (yellow when compensation ≠ 0 or Manual), first slot of the top bar; LUT, Focus, White Balance moved to its right. Popover restyled to the shared top-menu chrome (headline, Auto/Manual choice rows, slider).
- Shutter: separate top-bar menu (`camera.shutter.button`) with Auto + supported speeds; a speed sets Manual exposure, Auto returns to automatic. Shutter picker removed from the exposure popover (no duplicate).
- Build: `xcodebuild build -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/edge1030-dd ...` BUILD SUCCEEDED; installed on iPhone 18 Pro Max (00008160-000E195A1140000A); launched `devicectl ... -- -ShotGuideDebugMode video`.
- Evidence: screenshot `scratchpad/top3.png` — top row: ready dot, ±, shutter, LUT, focus, WB, flash, film, aperture, live, timer, level, stabilization, depth, mic, grid; bottom picker shows Video/Creator with no Cinematic.
- Unverified: popovers (exposure/shutter) opened on device, Cinematic toggle tap actually switching session, iPhone 11 Pro top-row fit.

## LUTDIST1031 (2026-10-31) — 추가한 4개 LUT를 축별로 차별화, Hero 대비↑, Pirate를 HK와 분리
- 요청: "히어로 시네마 더 영화처럼 어두운 건 더 어둡게 밝은 건 더 밝게", "캐리비안 해적이 홍콩90년대와 차이 적음", "추가한 LUT가 각각 다른 부분(색상·암도·채도)을 맡아 100%에서 완전히 다른 느낌".
- 추가 레퍼런스(웹): Endgame 원본은 갈색·회색 위주로 탁하다는 평과 Encore 재보정 보도. Pirates는 Sonnenfeld 보정, 시리즈 색을 진홍·햇빛에 바랜 녹색·폭풍 회색으로 묘사한 글(출처 품질 낮음). 구체 수치 자료는 못 찾음.
- 축 배정·튜닝:
  - Summer Platform = 밝기: 감마 0.78로 중간톤 올림, 부드러운 대비, 검정 0.07, 채도 1.15 + 하늘 시안 강조.
  - Hong Kong 90s = 색조: 그림자·중간톤 전체 초록 기운(g +0.045/+0.060), 빨강 채도↑, 파랑 채도↓, 대비 중간, 우윳빛 검정.
  - Hero Cinema = 대비: 검정 0.008·흰색 1.0, S-커브 0.85, 색은 중립에 가까운 약한 틸·오렌지.
  - Pirate Gold = 채도: 기본 채도 0.42 + 같은 밝기의 금빛 세피아로 35% 혼합, 녹색은 카키로, 진홍만 일부 유지, 그림자는 초록 없이 강철색 청색, 깊은 검정.
- 수정: 회색 근처는 색상(hue)이 불안정해 색상별 조정이 격자점마다 달라져 Pirate 회색 단계에 줄무늬가 생김 → 세 생성 스크립트의 `hue_weight`를 채도에 비례해 약해지게 변경(줄무늬 사라짐 확인).
- 검증: 맥 CIColorCube로 원본+4개 나란히 비교(scratchpad `grid_chart.png`, `grid_sample.png`). 빌드 BUILD SUCCEEDED, 번들 큐브가 저장소와 동일(`cmp`), iPhone 18 Pro Max 설치.
- 미검증: 앱 안 실제 장면(야외·야간)에서 각 필터 100%·중간 강도 느낌, 저장본.

## LUTBB1031 (2026-10-31) — 새 필터 "Hero Cinema"(마블 스타일), "Pirate Gold"(캐리비안의 해적 스타일)
- 요청: 마블 스타일 / 캐리비안의 해적 필터. 상표명이라 앱 이름은 일반 명칭 사용.
- 레퍼런스(웹 검색, 영화 스틸 파일은 내려받지 않음): MCU — 평평하고 우윳빛, 순수한 검정 없음, 약한 틸·오렌지(Patrick Willems 영상 비평 관련 기사). Pirates — 촬영 Dariusz Wolski, 색보정 Stefan Sonnenfeld(Company 3), 따뜻한 호박색·깊은 그림자·청록 바다(1편은 비교적 차갑고 채도 낮음).
- 구현: `Scripts/generate_blockbuster_luts.py` → `hero_cinema.cube`(완만한 S-커브, 들뜬 검정 0.045, 그림자 청록·중간톤 따뜻함, 피부 채도↑·녹색↓), `pirate_gold.cube`(강한 대비, 중간·하이라이트 금빛 호박, 그림자 올리브-청록, 바다→청록·채도↓, 숲→올리브). 내장 목록 끝에 추가, `ATTRIBUTION.md`·목록 테스트 갱신.
- 검증: 맥 CIColorCube로 차트·샘플 전후 비교(scratchpad `hero_cinema_chart.png`, `pirate_gold_chart.png`, `*_2.png`). 빌드 BUILD SUCCEEDED, 번들 포함, iPhone 18 Pro Max 설치.
- 미검증: 앱 안 미리보기·저장 결과, 앱 단위 테스트 실행.

## LUTPIPE1031 / LUTGRAY1031b (2026-10-31) — Photo LUT를 Video 파이프라인으로, 상단 LUT 아이콘 상태
- 사용자 보고: "사진 모드에 LUT 적용되었는데 아이콘은 왜 회색?", "비디오랑 사진이랑 같은 LUT인데 미리보기 색감이 다름 → 비디오에 적용된 파이프라인 적용".
- 원인: Photo·Portrait·Cinematic은 영역 LUT 경로(`supportsRegionalLUT`) 사용. 저장된 설정이 없으면 `usesRegions=true`, 편집 대상 `.background` → LUT가 배경에만 적용되고 인물은 원본색, 미리보기는 사람 분할 렌더러. Video는 전체 화면 단일 LUT(`selectedLUTIdentifier`). 상단 아이콘은 `selectedLUTIdentifier`만 봐서 Photo 영역 LUT를 반영 못 함.
- 수정: `supportsRegionalLUT`를 Cinematic만으로 축소 → Photo는 Video와 같은 LUT 선택·강도·미리보기 렌더러·저장 경로 사용(`CameraCaptureController`). 그 결과 Photo의 LUT 창에서 Person/Background 탭이 사라짐(Cinematic은 유지). 아이콘은 `activePreviewLUT != nil || activeRegionalLUT?.hasEffect`(현재 모드에서 실제 적용 중인 LUT)로 판단(`ShotGuideCameraView`). 영역 LUT 보존 테스트(`testPERF1011A1…`, 인자 필요 시에만 실행)는 Cinematic만 대상으로 조정.
- 검증: 빌드 BUILD SUCCEEDED, iPhone 18 Pro Max 설치.
- 미검증: 실기기 Photo/Video 같은 LUT 미리보기 색 비교, Photo 저장본 색, 아이콘 상태(사용자 기기 사용 중이라 화면 조작 안 함). 기존에 Photo에서 저장해 둔 영역 LUT 설정은 더 이상 쓰이지 않음(Video의 LUT 선택을 따름).

## LUTHK1031 (2026-10-31) — 새 필터 "Hong Kong 90s"
- 요청: "90년대 홍콩영화 느낌" LUT, 웹에서 레퍼런스 찾아 제작.
- 레퍼런스(웹 검색): Wong Kar-wai/Christopher Doyle 작품(Chungking Express, Fallen Angels) — 초록빛 색조, 네온, 채도 높은 붉은색·호박색, 강한 대비(colorculture.org 분석, M+ Fallen Angels 소개, Reverse Shot Doyle 인터뷰).
- 구현: 자체 생성 33점 `.cube`(`Scripts/generate_hong_kong_90s_lut.py` → `ShotGuide/LUTs/hong_kong_90s.cube`). 강한 S-커브 + 초록 기운 도는 들뜬 검정, 그림자·중간톤 초록-시안(형광등), 하이라이트 호박색(텅스텐), 빨강·호박 채도↑, 파랑→청록·채도↓, 마젠타→빨강. 내장 목록 끝에 추가(`CameraLUTLibrary.swift`), `ATTRIBUTION.md` 자체 제작 명시, 목록 테스트 기대값 갱신.
- 검증: 맥 CIColorCube로 색상 차트·샘플 전후 비교(scratchpad `hkchart.png`, `hk2.png`). 빌드 BUILD SUCCEEDED, 번들 `LUTs/hong_kong_90s.cube` 포함, iPhone 18 Pro Max 설치.
- 미검증: 앱 안 미리보기·저장 결과(특히 야간 네온 장면), 앱 단위 테스트 실행.

## CINSAVE1031 (2026-10-31) — Cinematic 녹화 1회에 사진 앱 저장 1개(조사, 코드 변경 없음)
- 인계: 부모 세션(local_8b38aa20) — "시네마 모드로 두 번 찍었는데 두 번째 게 저장이 안 된다". 로그상 녹화는 06:37:06–06:37:18Z 1회뿐.
- 원인(로그·코드): 이 테이크는 `single_video_save_plan lut_effect=true regional_lut_effect=true`(job DC7CED13). `CameraCaptureController`가 `CaptureLUTPublicationPolicy.originalPublicationIntent`(LUTFST1011: 전체 또는 영역 LUT 효과가 있으면 false)에 따라 `storagePolicy=.processedOnly`, `publishOriginalToPhotos=false`로 job을 만듦 → 원본(네이티브 시네마틱 91 MB)은 사진 앱에 게시하지 않고 처리본(수평+LUT, `DeferredOutputs/video-0-lut.mov`)만 게시. Photos 2939→2940(+1)은 이 처리본. 의도된 정책 동작이며 누락 아님. LUT가 없을 때 Cinematic은 `.originalAndProcessed`.
- 앨범 열기(06:37:27 `camera_controller_stop` → `cancelPriorityProcessing`): 06:37:28에 자산 +1이 반영되고 job은 정상 완료(`retireCompletedJob`, 대기열 0). 처리 중단으로 게시가 빠진 흔적 없음.
- 사용자 결정: "Cinematic만 원본 저장".
- 수정: Cinematic 영상 job은 LUT·영역 효과와 무관하게 `storagePolicy=.originalAndProcessed`, `publishOriginalToPhotos=true`(`CameraCaptureController` job 생성부, CINSAVE1031 주석). 다른 모드는 LUTFST1011 그대로(LUT 켜면 처리본만). 사진 앱 이름: 원본 `..._Original.mov`, 처리본 `..._Horizon_LUT.mov` 등.
- 검증: 빌드(`xcodebuild build … -derivedDataPath /private/tmp/edge1030-dd`) BUILD SUCCEEDED, iPhone 18 Pro Max 설치.
- 미검증: 실기기 Cinematic+LUT 녹화 후 사진 앱 2개 게시(사용자 기기 사용 중이라 devicectl 프로브 미실행).

## LUTSUM1031 (2026-10-31) — 새 필터 "Summer Platform"
- 요청: Threads 게시물(kankokuma_1228, 아이폰 SE 역·자전거 사진) 감성의 필터 추가.
- 참고 색감(화면에서 관찰): 그림자 청록, 햇빛 하이라이트 주황, 진한 시안 계열 하늘·그늘, 채도 낮은 올리브 녹색, 중간톤 대비 강함, 검정은 살짝 들뜸.
- 구현: 33점 `.cube`를 자체 생성(`Scripts/generate_summer_platform_lut.py` → `ShotGuide/LUTs/summer_platform.cube`, 외부 LUT 사용 없음). S-커브 대비 + 검정 들뜸, 파랑 채도↑·시안 쪽 이동, 녹색 채도↓·올리브 쪽 이동, 피부/난색 채도 약간↑, 밝기 기반 청록(그림자)/주황(하이라이트) 분할. 내장 목록 끝에 "Summer Platform" 추가(`CameraLUTLibrary.swift`), `ATTRIBUTION.md`에 자체 제작 명시, 목록 테스트(`CameraProcessingTests.testLUTSET0908…`) 기대값 갱신.
- 검증: 맥에서 CIColorCubeWithColorSpace로 색상 차트·샘플 이미지 전후 비교(scratchpad `cmpchart.png`, `cmp2.png`). 빌드 BUILD SUCCEEDED, 앱 번들 `LUTs/summer_platform.cube` 포함 확인, iPhone 18 Pro Max 설치.
- 미검증: 앱 안에서 실제 미리보기·저장 결과(사용자 기기 사용 중), 앱 단위 테스트 실행, 실제 야외 장면에서의 강도 적절성.

## HZANGLE1031 (2026-10-31) — 수평 각도 30°로 바꿔도 Auto fit처럼 확대·축소되던 문제
- 사용자 보고: "30도로 설정하면 해상도 고정돼야 하는데 autofit처럼 늘었다 줄었다".
- 원인: 각도를 바꾸면 세션은 재구성되지만(`CameraCaptureController` 설정 비교에 `videoFixedCropDegrees` 포함), `configureHorizonLockProcessor`가 모드·롤·흔들림만 비교해 기존 처리기를 재사용. 처리기의 각도 필터는 생성 시 각도를 고정하므로 Auto fit(0°)에서 만든 필터가 그대로 남아 기울기에 따라 확대(zoom = 필요 배율). 앱 재시작·백그라운드 복귀 등으로 처리기가 새로 만들어질 때까지 지속.
- 수정: 처리기에 생성 각도(`fixedCropMaximumDegreesValue`)를 보관하고 재사용 조건에 각도 일치 추가(`HorizonLockFrameProcessor.swift`, `CameraCaptureService.swift`). Multi Camera는 매번 새로 생성해 해당 없음.
- 검증: 빌드(`xcodebuild build … -derivedDataPath /private/tmp/edge1030-dd`) BUILD SUCCEEDED, iPhone 18 Pro Max 설치. 기기 로그(08:46, 재생성된 처리기)는 30°에서 `crop_scale=1.5327`, `output=1972x2630` 일정. Auto→30° 전환 후 실제 화면·저장본 확인은 미실행(사용자가 기기 사용 중).

## HZORIG1031 (2026-10-31) — 단일 카메라 수평 고정 영상: 기울어진 원본도 함께 저장
- 사용자 결정: "원본 함께 저장".
- 구현: Video(단일 카메라) 수평 고정 녹화 시 두 번째 기록기가 보정 전 센서 프레임과 같은 오디오를 같은 설정(코덱·비트레이트·회전·화면비 크롭)으로 기록(`HorizonCompanionMediaSink`, `HorizonLock.swift`; 원본 프레임은 `CameraVideoDataMultiplexer`가 수평 처리 전에 전달). 정지 시 원본 파일을 촬영 파일로, 수평 보정본을 그 파생본으로 넘김 — Cinematic이 이미 쓰는 구조(`correctedVideoURLs`)라 지연 처리·저장 경로는 그대로(`CameraCaptureService.stopRecording`, `CameraCaptureController` `horizonOriginalCompanion`). 사진 앱 이름: `..._Original.mov` + `..._Horizon.mov`(LUT 등 추가 처리 시 태그 추가). LUT 효과가 있으면 기존 정책대로 원본은 사진 앱에 공개하지 않음. AirPods 녹음 중에는 오디오 정렬 기준이 하나뿐이라 원본 동시 기록을 하지 않음(보정본 1개).
- 검증: 빌드·설치. 기기 프로브 2회(`DEVSOAK1030-horig`, `-horig2`)는 녹화 시작 전 `capture_rejected reason=mode_transitioning`(앱 시작 직후 카메라 재구성 중 요청, 프로브가 재시도하지 않음)으로 녹화 자체가 안 됨 — 이번 변경 이전(05:47, 06:00)에도 같은 거부 기록 있음. 이후 사용자가 기기 사용 중이라 추가 실행 안 함.
- 미검증: 실제 2개 파일 저장(원본 기울어짐/보정본 수평), 두 개를 동시에 인코딩할 때 프레임 드롭·발열(특히 4K, iPhone 11 Pro), 앞면 카메라, 화면비 크롭 설정.

## HZNAME1031 / PLAYSTOP1031 (2026-10-31) — 수평 고정 단일 영상 이름, 앨범 재생 1초 멈춤
- 확인(사용자 화면 + 로그): 후면 Video 수평 고정 촬영은 저장 파일 1개(`video_originals_saved asset_count=1`). 단일 카메라 수평 고정은 녹화하면서 바로 수평을 맞추므로 기울어진 원본은 원래 만들어지지 않음 — 그런데 이름이 `_Original`이라 오해를 줌. 앞서 앞면에서 2개씩 저장된 것은 Voice Clear 사본(VOICEOPT1031에서 마이크 Auto면 안 만들도록 변경).
- 수정(이름): 단일 수평 고정 녹화(메타데이터 `horizon=1`, 별도 보정본 없음)는 `_Horizon`. `_Original`은 처리본이 따로 저장될 때만 붙음. 처리 내용이 없으면 `_Video`.
- 재생 1초 후 멈춤: 로그에 같은 영상의 `photo_library_video_requested`가 약 2초 간격으로 두 번(06:09:57, 06:09:59) → 재생 중 플레이어가 멈추고 다시 만들어짐. 추정 원인: 저장 직후 사진 라이브러리 갱신으로 하단 필름스트립이 다시 배치되면서, 그 위치 변화를 스크롤로 보고 다른 항목을 잠깐 선택(FILMCTR1031의 양방향 동기화) → 현재 영상 페이지가 비활성→활성으로 바뀌며 `loader.stop()`. 수정: 필름스트립은 사용자가 직접 스크롤했다가 멈췄을 때만 선택을 바꿈(`onScrollPhaseChange`).
- 검증: 빌드·설치만.
- 미검증: 저장 직후 재생이 끝까지 되는지(원인은 추정), 필름스트립을 손으로 넘겨 선택이 바뀌는지, 새 이름.

## FILENAME1031b / VOICEOPT1031 (2026-10-31) — 사진 이름 규칙, Voice Clear 조건, 태그 보강
- 사진 이름(사용자 요청): `yyyyMMdd_HHmmss_SSS_<태그>.ext`(밀리초로 연사 구분). 사진 처리 경로(`DeferredPhotoProcessing.libraryFilename`): 처리본과 함께 저장되는 원본은 `_Original`, 나머지는 `MultiPhoto`·`Horizon`(촬영 메타데이터 `horizon=1`)·`LUT`·`Aperture`·`Portrait`, 없으면 `Photo`, 한 촬영에 출력이 여럿이면 출력 키(예: 합성 화각) 추가. 대기 저장 경로(`PendingLibraryName`): `Photo`/`LivePhoto`/`Video`(+`Horizon`). 이미 저장된 예전 이름도 계속 인식(검사에 새 이름+디스크 이름+legacy 이름 함께 사용), PNG로 저장된 사진도 같은 이름의 `.png`로 인식.
- 영상 태그 보강: `AirPods`(AirPods 오디오 합성), `AudioMix`(다중 오디오 합성) 추가 → 원본과 내용이 다른 이유가 이름에 드러남. 아무것도 바뀌지 않은 처리본은 따로 저장되지 않고 원본 항목을 그대로 씀(기존 동작).
- Voice Clear(사용자): 상단 마이크가 Auto(흰색)일 때는 음성 분리 사본을 만들지 않음. 마이크를 직접 고른(노란색) 상태 + 향상된 내장 마이크 경로일 때만 적용(`CameraCaptureController` 녹화 종료 시 `voiceIsolation`).
- 참고: 수평 고정 영상이 2개 저장되는 것은 Voice Clear가 아니라 원본 공개 정책(LUT 효과가 없으면 원본도 사진 앱에 저장, `CaptureLUTPublicationPolicy.originalPublicationIntent`) 때문.
- 검증: 빌드·설치만.
- 미검증: 실제 사진/영상 저장 이름, Multi Photo 일부 저장 경로(`multiPhotoResourceFilename`, 예전 `ShotGuide-<id>` 유지), Voice Clear 조건 동작.

## FILENAME1031 (2026-10-31) — 사진 앱 저장 파일 이름: 날짜_시간_적용내용
- 이전: `ShotGuide-<경로 해시 20자>-<내부 파일명>.mov`(예: `ShotGuide-85327e6b9f2849385194-back-horizon.mp4`).
- 변경(영상, `DeferredCaptureProcessing.readableLibraryFilename`): `yyyyMMdd_HHmmss_<태그...>.ext`. 원본은 `_Original`, 처리본은 적용된 것만 순서대로 `Horizon`(수평 보정본 있음)·`LUT`·`Aperture`·`Denoise`·`VoiceClear`·`HUD`·`SlowMo`·`TimeLapse`, 없으면 `Video`. 같은 촬영의 두 번째 센서/출력은 `_2`. MP4 변환 시 확장자만 `.mp4`. 이름은 촬영 시각+작업 설정으로 정해져 재시도 때 같은 이름 → 중복 저장 방지 유지, 예전 이름으로 이미 저장된 항목도 계속 찾음. 30분 복구 프로브(`CameraRecordingRepeatProbe`)의 원본 이름 확인도 새 이름 허용.
- 검증: 빌드·설치. 확인용 8초 녹화 프로브(`Scripts/devicectl_soak.sh … fname-hz`)는 녹화 중 `CancellationError`로 실패(사용자가 같은 시각에 기기를 사용 중이었던 것으로 보임) → 실제 저장 이름 미확인.
- 미검증: 실제 저장된 이름, 사진(HEIC/PNG/Multi Photo)은 아직 예전 규칙(`ShotGuide-Pending-…`, `ShotGuide-<assetID>`) — 이번 변경은 영상만.

## FRONTHZ1031B (iPhone 18 Pro Max, 2026-10-31) — 전면 영상 저장본 수평 방향, 두 개 저장
- **두 개 저장**: 원본(가로 보정 영상, 오디오 AAC 192k 설정 → 약 185 kbps)과 자동 음성 분리 사본(REVTOP1027, 향상 마이크 사용 시 `voice_isolation=true`, 배경음 제거로 약 22 kbps)이 각각 저장됨(`single_video_save_plan` 로그). 사용자 결정: 일단 그대로 둠(변경했다가 되돌림).
- **전면 회전**: 기기 로그(`horizon_lock_frame_metrics`)에서 같은 중력 방향에 대해 전면은 후면과 반대 부호로 보정. 05:29Z 녹화는 미러 켬 + 이전 규칙(`front && mirror` → 부호 반전)으로, 이미 좌우 반전된 버퍼를 한 번 더 반전 → 저장본이 반대로 돌아감(사용자 보고와 일치). 단일 카메라는 Multi Camera 세션이 `horizonFrameIsHandednessFlipped = front && !mirrorFrontCamera`로 수정(연결 미러링=설정값임을 `CameraCaptureService` 7354행에서 확인). 이번에 Multi Camera(`horizonMirroredBySide`)도 실제 연결 `isVideoMirrored` 기준(`front && !연결미러`)으로 수정.
- 물리 근거: 미러 안 된 전면 영상은 같은 기울기에서 후면과 반대로 회전 → 반전 필요, 미러된 전면은 후면과 같음 → 반전 불필요.
- 검증: 빌드·설치. 정정: 05:47Z 녹화의 mirrored=true는 "미러 끔"이 아니라, 녹화 시작·방향 변경 때 처리기 방향을 다시 설정하는 두 곳(`CameraCaptureService` 2962·4380행 부근)이 아직 이전 규칙이라 덮어쓴 결과였음(Multi Camera 세션이 발견·수정). 마지막 설치 빌드에 포함. 내 프로브(`DEVSOAK1030-front-hz-one`)는 사용자가 동시에 기기를 조작해 실패(UI 녹화 시작/정지와 충돌).
- 미검증: 새 빌드의 전면 저장본이 실제 수평인지(미러 켬/끔 각각), Multi Camera 전면.

## HZFRONT1031 (iPhone 18 Pro Max, 2026-10-31) — 전면 Video: 미리보기는 수평, 저장본은 안 됨
- 증거: 기기 로그 `horizon_lock_frame_metrics`(14:29~14:30 KST 사용자 테스트). 전면(1440×1920, 미러 켬) 세션은 적용 회전이 `-motion_roll`, 후면은 `+motion_roll` — 같은 기울기에 반대 방향으로 보정. 사용자 확인: 새 미리보기(화면 기준 회전, 후면과 같은 부호)는 전면에서 수평 유지, 저장본(보정본·원본 2개)은 수평 안 됨.
- 원인: Video 데이터 연결이 "Mirror Front Camera"일 때 버퍼를 이미 좌우 반전해서 넘기는데, 처리기에도 `mirrored: front && mirrorFrontCamera`를 넘겨 회전 부호(와 흔들림 x 오프셋)를 한 번 더 뒤집음. 반전된 전면 버퍼는 후면과 같은 방향 규칙이므로 뒤집으면 안 되고, 반전 안 된 전면 버퍼만 뒤집어야 함.
- 수정: `CameraCaptureService.horizonFrameIsHandednessFlipped` = `front && !mirrorFrontCamera`, 처리기 생성·재설정 3곳에 적용.
- 검증: 빌드·설치만.
- 미검증: 전면 Video 저장본이 실제 수평인지(기울여 녹화 필요), 미러 끈 전면, 흔들림 보정 켠 전면의 x 방향, Multi Camera 전면 화면(`horizonMirroredBySide`는 아직 기존 규칙 — 같은 문제일 수 있음).
- **추가 수정(사용자: "여전히 전면 저장 수평고정 안됨")**: 로그 `horizon_lock_orientation_change`에서 전면 녹화 중 `mirrored=true`가 계속 기록됨 → 처리기 방향을 다시 설정하는 곳이 2곳 더 있었음(녹화 시작 시 `processor.setOrientation(... requested ...)`, 방향 변경 시 `horizonLockProcessor?.setOrientation(... currentSettings ...)`). 둘 다 `horizonFrameIsHandednessFlipped`로 교체, 빌드·설치. 미검증: 기울여 찍은 전면 저장본.
- 참고: 파일 2개는 원본 + 수평 보정본을 함께 저장하는 기존 동작.

## LUTGRAY1031 (iPhone 18 Pro Max, 2026-10-31) — 상단 LUT 아이콘: 미선택 회색, 선택 시 RGB
- 변경: `LUTRGBIcon`(`CameraControlsView.swift`)의 원 테두리를 `lutIsActive`가 false(선택된 LUT 없음, `selectedLUTIdentifier == "identity"`)면 흰색 45% 회색, true면 R/G/B 색으로 표시(채움은 기존대로 활성일 때만).
- 검증: 빌드·설치, 기본 상태 스크린샷 `/tmp/zeb/lutgray.png`에서 아이콘 회색 확인.
- 미검증: LUT를 선택했을 때 RGB로 바뀌는 모습(기기에서 LUT 선택 필요).

## HZSYNC1031 (iPhone 18 Pro Max, 2026-10-31) — 미리보기 수평 회전을 프레임 시각에 동기화
- 사용자 보고: 미리보기에서 각도·화면 회전 떨림이 남음, 120Hz보다 빠르게 보정 요청.
- 원인 판단: (1) 모션이 30Hz(메인 큐, 도착 시각을 갱신 시각으로 기록), (2) 회전이 화면 주사율로 갱신되는데 프레임은 30/60fps라 프레임 내용(과거 시점)과 회전(현재)이 어긋남 — 프레임은 캡처 당시의 기울기로 보정해야 맞음.
- 수정: `CameraLevelMonitor` 모션 100Hz, 샘플 시각은 `motion.timestamp` 사용, HUD·버블·정렬 계산은 3샘플에 1회로 줄임. `HorizonPreviewRoll`을 프레임 동기화로 변경: 미리보기 프레임이 올 때마다(단일·Multi Camera 앞 센서 드라이버 live frame handler) 그 프레임의 캡처 시각으로 모션 이력을 보간해 회전 갱신(스무딩 제거). 프레임이 오지 않는 경로는 120Hz 디스플레이 링크(0.07초 전 샘플)로 대체, 타임스탬프가 다른 시계로 보이면(1초 이상 차이) 같은 대체값 사용. `Info.plist`에는 `CADisableMinimumFrameDurationOnPhone`이 이미 있음.
- 검증: 빌드 성공, 설치, Video 모드 실행·화면 정상(`/tmp/zeb/vp2.png`, 평평한 상태).
- 미검증: **기울이며 움직일 때 떨림이 줄었는지(핵심)**, 100Hz 모션의 메인 스레드 부하, 호스트 시계 가정(캡처 타임스탬프=systemUptime)이 실제로 맞는지(어긋나면 대체 경로로 동작), Multi Camera 뒤 센서·Multi Photo는 대체 경로.

## HZJIT1031 (iPhone 18 Pro Max, 2026-10-31) — Horizon 미리보기 떨림(저장본은 정상)
- 원인(코드·사용자 녹화 `ScreenRecording_10-31-2026_14-18-56_1.mov` 분석): 미리보기 회전이 `gravityRollRadians`를 읽는데, 이 값을 알리는 `MotionHUDPublicationGate`가 0.1초에 1회·0.02° 이상 변화 때만 SwiftUI를 갱신 → 카메라는 30fps인데 회전은 최대 10Hz 계단. 또 미리보기 프레임은 수 프레임 늦게 도착하는데 회전은 현재 중력값이라 손떨림 때 내용과 어긋남. 저장본은 프레임 시각에 맞춘 모션 보간 + τ0.06 저역통과라 부드러움. 녹화의 프레임 간 변화량도 불규칙(큰 변화 3~4프레임 연속 후 2~3프레임 정지).
- 수정: `HorizonPreviewRoll`(`CameraLevelMonitor.swift`, 신규): 모션 샘플 이력을 두고 CADisplayLink(화면 주사율)로 `now − 0.07s` 시점 값을 보간해 τ0.03s로 평활. `CameraLevelMonitor.previewRoll`로 노출. Photo/Video 미리보기 회전(`PhotoHorizonPreviewLevel`), 크롭 상자(`PhotoHorizonCropOverlay`), 확대(`HorizonZoomToRaster`·`HorizonZoomToCrop`), Multi Photo, Multi Camera(`MultiCamPreviewView`)가 모두 이 값을 사용. 수평계 HUD와 저장 경로는 기존 값 그대로.
- 검증: 빌드 성공, 설치, 평평한 상태에서 Video 화면 정상 표시.
- 미검증: 실제로 떨림이 사라졌는지(기울이며 녹화/관찰 필요), 지연 0.07s·τ0.03s는 가정값(프레임 지연 실측 안 함 — 회전이 내용보다 앞서거나 뒤처져 보이면 `frameLatency` 조정), 60Hz 갱신에 따른 발열·CPU.

## HZLIB1031 (2026-10-31) — 수평 파이프라인 이음새를 CameraCore로 (1단계)
- 사용자 승인("권장 사항으로 진행")에 따라 라이브러리화 1단계만 수행(동작 유지 + 이음새 테스트). `HorizonLockGeometry.correction`(고정 한계 clamp / Auto fit 확대), `HorizonLockTransform.applyingShakeCrop` / `forRenderer` / `heldRotationDegrees`를 `CameraCore`(`HorizonLockAlgorithm.swift`)로 이동·신설, `HorizonLockFrameProcessor`와 `HorizonLockAngleFilter`가 이를 호출. 렌더러(Metal/Core Image)·뷰는 앱에 유지.
- **동작 변경 1건(버그 수정)**: 모션 샘플이 비어 직전 보정을 유지하는 프레임이, 직전 *렌더러용*(부호 반전된) 회전을 다시 반전해 반대 방향으로 돌던 문제 → `heldRotationDegrees`로 부호 복원.
- 테스트: `HorizonLockPipelineSeamTests`(필터→흔들림 크롭→렌더러 변환→held, 4개 해상도×한계 0/10/15/30×흔들림 1/1.05/1.15×±120° 전수에서 출력 모서리가 원본 안, zoom·crop 보존, 고정 한계 clamp, Auto fit 확대, held 부호). `swift test` 176개 통과, 앱 빌드·iPhone 18 Pro Max 설치.
- 미검증: held 방향 수정의 기기 효과(모션 샘플 공백 상황 재현 필요), 기울인 상태 녹화 결과. 이후 단계(사진 저장·미리보기·메뉴 크기의 크롭 계산을 같은 함수로 통일)는 아직 안 함.

## LEVVIEW1031 (iPhone 18 Pro Max, 2026-10-31) — Horizon 미리보기 방식 선택 "Level View"(전 모드 공통)
- 사용자 요청으로 추가한 메뉴: 센서 메뉴 루트에 "Level View"(Horizon 켬일 때만) → "Full frame + crop"(기울어진 전체 화면 + 저장 영역 표시, 기본) / "Cropped view"(저장 영역을 확대해 화면 가득). 저장 위치는 모든 모드가 읽는 하나의 값(`camera.horizon.levelViewCropped`, `HorizonLevelView.storageKey`).
- 적용: Photo/Portrait·Video/Cinematic은 `HorizonZoomToRaster`(래스터 기준 크롭 배율, 사진과 같은 수식)로 확대하고 크롭 오버레이를 숨김. Multi Photo는 Cropped면 기존 확대(`HorizonZoomToCrop`), Full이면 사각형 외곽선 오버레이 복원(이 때 Multi Photo의 회전도 고정 각도에서 clamp되도록 `fixedCropRadians` 전달, 확대/회전이 같은 보정 정책을 쓰도록 `PhotoHorizonPreviewPolicy` 적용). Multi Camera는 `MultiCamPreviewView.levelZoom`으로 두 화면 확대, Cropped면 화면별 크롭 상자 숨김.
- 검증: 빌드 성공. 실행 인자 `-camera.horizon.levelViewCropped YES`로 Video(`/tmp/zeb/lv_video.png`)·Multi Photo(`/tmp/zeb/lv_multiPhoto.png`) 스크린샷: 크롭 표시 없이 화면 가득 표시(폰이 평평해 배율 1).
- 미검증: 메뉴 화면에서 실제로 Level View 항목이 보이고 선택이 반영되는지(메뉴 조작은 devicectl로 못 함), 기울였을 때 확대 크기와 회전이 저장본과 일치하는지(Photo·Video·Multi Photo·Multi Camera), Multi Camera 확대 시 PiP 모서리·마스크, Creator.

## HZPREVMC1031 (iPhone 18 Pro Max, 2026-10-31) — Multi Camera 미리보기를 센서 원본 + 수평 회전 + 저장 영역 표시로
- 구현: `MultiCameraSampleBufferDelegate`의 `.corrected` 분기가 미리보기에 원본 프레임 전달(녹화 싱크는 보정 프레임 그대로). `MultiCamPreviewView`가 `CameraLevelMonitor`(objectWillChange)를 구독해 두 화면의 콘텐츠(LUT 미리보기 뷰)를 `-clampedRoll`만큼 회전(`PreviewLayerContainer.levelRotation`, 화면 경계로 클립). `ShotGuideCameraView`는 화면별 기존 빈 사각형 대신 `PhotoHorizonCropOverlay`(source=센서 래스터, 고정 각도/Auto fit은 Video와 동일 값)로 저장 영역 표시.
- 검증: 빌드 성공, 설치, `-ShotGuideDebugMode dualCapture -ShotGuideDebugFront` 실행 스크린샷 `/tmp/zeb/mc2.png`: 두 화면(PiP) 모두 원본 프레임이 정상 표시. 오버레이 로그(`Documents/MPRECT.txt`): 앞/뒤 화면 모두 source 3840×2160, quarterTurn=true, Auto fit(fixed=nil)에서 수평일 때 box=전체 화면으로 계산됨.
- 미검증: 기울였을 때 화면 회전 방향·크롭 상자가 저장본과 일치하는지(폰이 평평한 상태에서만 확인), 고정 각도에서의 박스 크기, 분할/Creator 레이아웃, 녹화 중 미리보기, 회전 시 PiP 모서리·마스크.

## HZPREV1031 (iPhone 18 Pro Max, 2026-10-31) — 영상(Video·Cinematic) Horizon 미리보기를 Photo와 동일하게
- 사용자 요청: 영상도 사진처럼 센서 전체 화면 + 저장 크롭 표시, Leveling 기능 동일.
- 구현: `CameraVideoDataMultiplexer`가 Horizon 처리기가 있어도 미리보기 싱크에는 원본 프레임을 전달(녹화/기록 싱크는 처리된 프레임 그대로). `ShotGuideCameraView`: Video·Cinematic + Horizon 켬이면 `PhotoHorizonPreviewLevel`(고정 각도는 `videoFixedCropDegrees`, Auto fit은 nil)로 미리보기를 수평 보정 회전하고 `PhotoHorizonCropOverlay`로 저장 영역(밖은 어둡게) 표시. 크롭 수식은 사진과 같은 `HorizonLeveling.outputCropRect`.
- 검증: 빌드 성공, 설치, `-ShotGuideDebugMode video -ShotGuideDebugFront`로 실행해 스크린샷 `/tmp/zeb/vp1.png`: 센서 전체 화면이 보이고 1080×1440 저장 영역이 밝게, 바깥은 어둡게 표시됨(기기가 평평한 상태).
- 미검증: 기울였을 때 미리보기 회전 방향·크롭 박스가 실제 저장본과 일치하는지(특히 가로 방향·후면·Cinematic), Auto fit 박스 변화, 녹화 중 미리보기, Multi Camera/Creator는 이번 범위 밖(미변경).

## VIDCLAMP1031 (2026-10-31) — 영상 Leveling: 고정 각도는 한계까지만, Auto fit은 확대 효과
- 사용자 결정: 영상 Leveling 메뉴 유지(삭제했다가 복원). 고정 각도(±10/15/20/30)는 사진처럼 그 각도까지만 보정하고 넘으면 한계에 머묾(확대 없음). Auto fit은 각도 제한 없이 수평을 유지하며 기울기에 필요한 만큼만 확대(줌인/줌아웃처럼 보임).
- 구현: `HorizonLockAngleFilter.transform`(고정 각도>0이면 회전을 ±각도로 clamp, zoom=1; 0이면 기존 zoom 계산). 이전 HZZOOM1031(최종 변환에 zoom 전달 누락 수정)은 유지 — Auto fit이 이 경로를 씀. `HorizonLockFixedAngleZoomTests` 기대값을 clamp로 갱신.
- 검증: `swift test` 172개 통과, 앱 빌드·iPhone 18 Pro Max 설치.
- 미검증: 기울인 상태 기기 확인(고정 각도에서 한계 후 정지, Auto fit 확대 부드러움, 흔들림 보정 병행).

## HZZOOM1031 (2026-10-31) — 영상 수평 보정 가장자리 늘어남의 진짜 원인
- **원인**: `HorizonLockFrameProcessor`가 필터가 계산한 `zoom`(고정 각도를 넘는 기울기에서 모서리를 가리는 확대, HZFIX1029)을 최종 `HorizonLockTransform` 생성 때 넘기지 않아 항상 1이었음(그 외 모션 샘플 공백 시 held 변환, 흔들림 크롭 재생성도 동일). 기울기가 고정 각도(기본 ±15°, 선택 ±30°)를 넘으면 원본 밖을 샘플링 → 가장자리 픽셀이 늘어나 보임. 해상도(크롭 크기)와는 무관. 각도를 바꿔도 소용없고 Auto fit(각도 0)이 더 심해지던 이유도 같음. `ZoomCoverageProbeTests`가 필터 계산은 맞다고 확인했으므로 누락은 전달 단계.
- **수정**: 최종 변환·held 변환(`heldZoom`)·흔들림 크롭 재생성(`zoom × cropScale / shakeCropScale`)에 zoom 전달.
- 검증: 앱 빌드 성공, iPhone 18 Pro Max 설치. 기기는 평평해서 이 경로(기울기>각도)를 실제로 타지 못함.
- 미검증: 기울인 Multi Camera/Video에서 가장자리 늘어남이 사라지는지, Auto fit에서 확대가 부드럽게 변하는지(필터 zoom은 프레임마다 즉시 변화 → 확대 떨림 가능), 흔들림 보정 켠 상태.

## VIDRECFG1031 (2026-10-31) — 영상 Leveling 각도/Auto fit이 처리기에 반영되지 않던 원인
- 코드 점검: Metal 셰이더(`HorizonLockShaders.metal`)의 회전·확대 역변환은 `affineTransform`과 일치. 문제는 수평 처리기가 세션 구성 시점의 크롭 각도로만 만들어지고, 각도·Auto fit을 바꿔도 `applyValidatedSettings`가 재구성하지 않아 이전 크롭이 계속 쓰이던 것(Horizon을 껐다 켜야 반영). 사용자가 본 "각도를 바꿔도 변화 없음", "Auto로 해도 늘어남"과 일치.
- 수정: 영상 모드에서 Horizon 켬 + `videoFixedCropDegrees` 변경 시 재구성 대상에 포함(`CameraCaptureController.swift` `manualControlsChanged`).
- 검증: 앱 빌드 성공, iPhone 18 Pro Max 설치. 
- 미검증: 기기에서 각도/Auto fit 변경 직후 미리보기·메뉴 크기·저장본이 바뀌는지, 재구성 중 깜빡임 정도.

## AUTOFIT1031 (2026-10-31) — Photo의 Auto를 Leveling "Auto fit"으로 이동, 영상에도 동일 적용
- 사진 해상도 목록에서 "Auto · size follows tilt" 행 제거. Leveling 페이지에 "Auto fit"(사진·영상)과 각도 ±10/15/20/30 표시(Horizon 켬 시). 사진은 Auto fit=`photoResolutionAutomatic`, 영상은 `videoHorizonAutoFit`. 각도를 고르면 해당 Auto 해제. Multi Photo는 Auto fit 없음(각도만).
- **계산 점검(사용자: "계산을 다시 해야 되는 거 아니야")**: `ZoomCoverageProbeTests`(신규, 3840×2160/2160×3840/1920×1080 × 롤 −90…90° × 최대각 0/15/30°)에서 `HorizonLockAngleFilter`의 변환(`affineTransform`)이 모든 경우 출력 네 모서리를 원본 안으로 역매핑 → 기하 계산 자체는 맞음. 따라서 남은 늘어남은 계산식이 아니라 렌더 경로(Metal 셰이더 부호/중심, 또는 Multi Camera 미리보기·합성 경로가 이 변환을 안 쓰는 부분)에서 나올 가능성이 큼.
- 검증: `swift test` 172개 통과, 앱 빌드·iPhone 18 Pro Max 설치.
- 미검증: 기기에서 Auto fit 메뉴 동작, 늘어남 현상 해소 여부(렌더 경로 조사 필요).

## VIDAUTO1031 (2026-10-31) — 영상 Leveling "Auto · follows tilt", ±45° 제거
- 사용자 결정: ±45°는 16:9에서 ±30°와 크기가 같아(최대 크롭이 29.4°에서 결정) 의미 없음 → 제거(`HorizonFixedCropAngle`·테스트 원복). 대신 영상 모드 Leveling 페이지에 사진의 Auto와 같은 "Auto · follows tilt" 추가.
- 동작: `videoHorizonAutoFit`(저장·복원) 이 켜지면 영상 크롭 각도 0 → 고정 크롭 없이 출력은 센서 크기, 기울기에 필요한 만큼만 확대(`HorizonLockAngleFilter`의 zoom). 메뉴 행 크기·"corrected output" 표시도 같은 값 사용. 각도를 고르면 Auto 해제.
- 검증: `swift test` 171개 통과, 앱 빌드·iPhone 18 Pro Max 설치.
- 미검증: 영상 센서 메뉴에서 Auto 선택 후 실제 녹화 결과(가장자리 늘어남 해소, 확대가 부드럽게 변하는지), 설정 변경 시 진행 중 프로세서에 즉시 반영되는지.

## LEVELVID1031 (2026-10-31) — 영상 모드에도 Leveling 각도 메뉴
- 사용자 요청: ±45°를 영상에서도 고를 수 있어야 함. 센서 메뉴의 Leveling 페이지(±10/15/20/30/45)를 Photo(명시 해상도)·Multi Photo에 더해 Video·Creator·Cinematic·Multi Camera 등 비사진 모드에도 표시(`ShotGuideCameraView.swift` `angleRows`). 같은 `horizonFixedCropAngle` 값을 공유.
- 검증: 앱 빌드 성공, iPhone 18 Pro Max 설치. 
- 미검증: 영상 모드 센서 메뉴에서 페이지가 실제로 보이는지·선택 시 출력 크기 갱신(기기 육안).

## HZ45DEG1031 (2026-10-31) — 수평 고정 크롭 각도 ±45° 추가
- 사용자 요청: ±30°에서는 큰 기울기에서 모서리(검은 부분·늘어난 가장자리)가 나오므로 ±45° 선택지 추가. `HorizonFixedCropAngle.degrees45`(`HorizonLeveling.swift`), 테스트 기대값 `[10, 15, 20, 30, 45]`로 갱신.
- 검증: `swift test`(ShotGuideCameraKit) 171개 통과, 앱 빌드·iPhone 18 Pro Max 설치 성공.
- 미검증: 4K Multi Camera에서 ±45° 선택 시 가장자리 늘어남이 사라지는지(기기 육안), 출력 크기 감소(약 0.5배)로 인한 화질 영향.

## MPZOOM1031 (iPhone 18 Pro Max, 2026-10-31) — 멀티포토 미리보기를 확대해 저장 영역에 맞춤
- 사용자 결정: 사각형 대신 미리보기를 확대해 저장 프레임과 같게 보이게 함. `HorizonZoomToCrop`(`MultiPhotoPreview.swift`)가 레벨링 회전 뒤에 Photo와 같은 `HorizonLeveling.outputCropRect` 수식으로 배율을 곱함(Auto는 기울기를 따라 변함, 고정 크기는 상수). 타일 사각형 오버레이는 제거.
- 검증: `-ShotGuideDebugMultiRes max|min` 후 `devicectl device capture screenshot`(`/tmp/zeb/mpz2_max.png`, `mpz2_min.png`): 세 타일 모두 검은 쐐기 없이 꽉 참. (MPRECT1031의 사각형 방식은 대체됨.)
- 미검증: 기기를 실제로 기울인 상태의 육안 확인(스크린샷은 평평한 상태), 미리보기 화각과 저장본 화각의 일치(미리보기는 9:16 피드, 저장은 3:4 래스터라 가장자리 구성이 다를 수 있음). `multiPhotoRasterRect`와 `showsOutline`은 미사용으로 남음.

## MPRECT1031 (iPhone 18 Pro Max, 2026-10-31) — 멀티포토 저장 영역 사각형
- **원인**: 사각형 계산이 "미리보기 피드 전체 = 사진 래스터 전체"라고 가정. 로그(`Documents/MPRECT.txt`): source 4032×3024(세로로 회전 시 3:4), 미리보기 content 130.8×232.5(9:16) → 비율이 달라 박스가 타일 밖으로 밀려 세로선만 보임.
- **수정**: `multiPhotoRasterRect`(`MultiPhotoPreviewSupportViews.swift`)로 래스터를 content rect에 cover로 놓은 사각형을 기준으로 박스 계산. 디버그 로그는 `SHOTGUIDE_RECORDING_ACCEPTANCE` 한정.
- **검증**: `-ShotGuideDebugMultiRes max|min` 실행 후 `devicectl device capture screenshot` (`/tmp/zeb/mpo2_max.png`, `mpo2_min.png`): 최대·최소 해상도 모두 세 타일(4x/1x/0.5x)에 닫힌 노란 사각형 표시.
- **미검증**: 사각형이 실제 저장 결과 영역과 픽셀 단위로 일치하는지(저장본 대조), 타일 가장자리에서 사각형이 이미지 밖으로 나가는 경우의 보기 좋음.

## QUEUEFAIL1031 / FRONTHZ1031 (iPhone 18 Pro Max, 2026-10-31) — 멀티카메라 대기열 실패 원인, 큐 오류 로그
- **대기열 항목 실패의 원인(사용자 큐 화면)**: 모두 `captureFailed("The video could not be saved because LUT rendering or its mask was not available.")`, 계획에 "Apply background depth-of-field blur · f/2.8". 내가 넣은 "모드 공통 설정"(MODEGLOBAL1031)이 소프트웨어 조리개를 멀티센서 모드(멀티카메라·크리에이터·듀얼어스펙트)까지 가져가서, 인물 마스크가 없는 그 모드의 작업이 실패함. **수정**: 멀티센서 모드에서는 조리개 강제 끔, 단일 모드로 돌아오면 기억해 둔 선택 복원(`sharedSoftwareApertureEnabled`).
- **재검증**: `-ShotGuideDebugHorizon`로 멀티카메라 12초 녹화(`build/validation/DEVSOAK1030-dual-hz`): `processingState=completed`, 보정 영상 포함 보관함 자산 5개, 큐 실패 없음. 이전에 쌓인 실패 항목은 같은 조리개 단계가 남아 있어 재시도해도 실패하므로 삭제 필요.
- **로그**: 로그 내보내기 때마다 대기열 전체를 기록(`processing_queue_snapshot`, 항목별 `processing_queue_item`: 실패 사유 전문·단계·계획 작업·소스 수·형식), 작업이 실패하는 순간에도 `deferred_job_failed`에 오류 전문 기록.
- **전면 비디오 수평계(12번)**: 같은 프로브로 전면·후면 각각 12초 수평 보정 녹화: 둘 다 보정본 포함 자산 2개 저장, 같은 오디오 길이 검증(0.13초 차이) 항목만 공통 경고. 코드 경로상 전면만 틀린 곳을 못 찾음. 단, 저장돼 있는 비디오 인터벌 값이 0보다 크면 일반 녹화가 타임랩스 경로를 타서 수평 보정본이 안 만들어짐(프로브 첫 실행에서 재현).
- **미검증**: 전면 영상에서 실제로 기울였을 때 보정 방향(미러 부호) 육안 확인, 멀티포토 사각형(9번).

## FEEDBACK1031 (사용자 30개 피드백 처리, iPhone 18 Pro Max 설치, 2026-10-31) — 미커밋
- **수정**: ① 위젯 겹침 순서(터치 이력 배열, 마지막이 맨 위) · 위젯을 키우면 측정 격자도 커짐(detail 1~3). ② 액션 모드(후면)에서 분석 6종 자동 끔 + 알림. ⑥/⑳ 필름스트립이 고정 중앙: 스크롤하면 가운데 사진이 선택, 첫·마지막 사진도 중앙에 옴(`scrollPosition`). ⑩㉒ 앨범 정보에 50% 검정 배경. ㉑ 왼쪽 하단 버튼 아이콘을 "i"로, 기존 정보 시트 버튼 삭제. ⑯ PNG: 처리된 사진 저장 경로(`DeferredPhotoLibraryWriter.savePhotosBatch`)에서도 변환(파일명 .png). ⑰ 상단 RAW/Live Photo 알약 삭제, RAW+수평계는 알림("RAW is saved unleveled…"). ⑱ "Photo saved" 알림을 처리 경로(지연 저장)·즉시 저장에도 추가. ⑳ 사람이 없을 때 Subject LUT 마스크를 깊이(평균보다 가까운 쪽)로 대체. ㉖ 인터벌: 비디오(타임랩스)는 복원, 사진은 별도 간격, 사진 인터벌 중 셔터 항상 활성(정지 가능). ㉘ 모드 이동 후 해상도 "—" 방지(구체 포맷 선택 + 메뉴 선택값 대체). ㉙ 타이머 버튼을 녹화 모드에서도 활성. ㉚ 액션 모드와 수평 보정은 동시에 켜지지 않음(나중에 켠 쪽이 우선, 알림).
- **실기기 확인**: 앨범 화면(`/tmp/zeb/album2.png`)에서 필름스트립 첫 썸네일 중앙, 정보 배경, "i" 아이콘 확인. 나머지는 빌드만(터치 확인 필요).
- **미해결**: ⑨ 멀티포토 자르기 사각형이 해상도에 따라 안 보임/벗어남(최대·최소 해상도 모두 사각형 안 보임을 재현, 원인 미확정: 소스 래스터 방향과 미리보기 내용 사각형 방향 불일치 의심), ⑫ 전면 비디오·시네마틱 수평계 미동작, ⑮ 멀티카메라 전·후 수평계 저장 원본/대기열 전부 실패, ⑱ 연사 활성화·지연, ④ RAW는 수평 미적용(알림만).
- 알림이 뜨는 경우: 기기 열 serious·식음, AirPods 연결·끊김, 사진·영상 저장/저장 실패, 백그라운드 처리 시작·완료·실패, LiDAR 1배 전용, 수평 해상도(Auto/Fixed) 안내, RAW+수평계, 액션↔수평 전환, 액션 중 분석 도구 끔, 인터벌 시작·정지.

## MODEGLOBAL1031 (iPhone 18 Pro Max, devicectl, 2026-10-31) — 상단 메뉴 값을 모든 모드에 공통 적용
- **원인**: 모드를 바꿀 때 모드별 저장 프로필(`CameraModeSettingsStore`)이 설정 전체를 그 모드의 옛 값으로 되돌리고, 프로필이 없으면 분석 도구 6종을 모두 꺼서, 모드마다 다른 값이 됨(그리드가 사진에서만 되던 것도 같은 이유).
- **수정**: `setMode`가 프로필을 복원한 뒤 상단 메뉴 값을 현재 값으로 덮어씀(`carryTopBarSettings`): 분석 6종(히스토그램·제브라·피킹·파형·퍼레이드·벡터스코프), 타이머, 수평계 표시, 수평 보정(허용 조합일 때만), 라이다 보기, 마이크 모드, 그리드 전체, 소프트웨어 조리개, 포커스, 화이트밸런스, 액션 안정화 선택, 렌즈·줌(단일 센서 모드끼리). 프로필 없는 첫 진입에서도 분석 도구를 끄지 않음. 타이머는 사진·멀티포토에만 적용되던 것을 모든 녹화 시작에도 적용(시작 카운트다운, 셔터 재입력으로 취소).
- **실기기**: `-ShotGuideDebugCarryTest`로 포토에서 히스토그램·제브라·타이머 3초를 켜고 Video→Cinematic→Photo→Creator→Photo 이동: 모든 모드에서 hist=true zebra=true timer=3 유지(`/tmp/zeb/carry/CARRYTEST.txt`). Creator는 줌 0.5(멀티센서라 줌 별도). 시네마틱 화면에서 히스토그램 위젯 표시 확인(`/tmp/zeb/carry_video.png`).
- **미검증**: 타이머로 녹화가 실제 지연 시작되는지, 모드 이동 후 조리개/포커스/화이트밸런스/LUT/그리드가 화면에 반영되는지, 줌 연동, 수평 보정 이월 시 거부되는 조합, 멀티카메라·멀티포토·듀얼어스펙트에서의 분석 위젯(센서가 여러 개라 현재 표시 안 함).

## INTERVAL1031 / MODEORDER1031 (iPhone 18 Pro Max 설치, 2026-10-31)
- **인터벌 촬영 → 포토 모드**: 포토 센서 메뉴에 Interval 행(끄기/1~60초). 간격을 정하면 셔터가 N초마다 사진 한 장씩 계속 찍고(`photo_interval_started`), 셔터를 다시 누르거나 모드 변경·백그라운드·설정 해제 시 멈춤(알림 "Interval photos stopped · N shots"). 새 설정 `photoIntervalChoice`(옵셔널, 구형 설정 호환), 저장 키 `camera.photo.interval`. 각 사진은 기존 포토 저장 경로(수평·해상도 설정 그대로).
- **비디오에서 삭제**: 비디오 센서 메뉴의 Interval 행 제거. 저장돼 있던 `camera.timeLapse.interval`이 보이지 않게 모든 영상을 타임랩스로 만들지 않도록 로드 시 항상 0으로 초기화.
- **모드 순서**: 하단 레일 순서를 Cinematic · Video · **Creator** · Multi Camera · Multi Photo · … · Photo로 변경(`CameraModePolicyRegistry.standardDescriptors`). 순서를 고정한 테스트 2개 갱신(CameraCoreTests, CameraFeatureModelsTests).
- **미검증**: 인터벌 실제 촬영(사진 라이브러리에 사진이 생기므로 아직 실행 안 함), 셔터 상태 표시(인터벌 중임을 알리는 별도 UI 없음, 알림만), 호스트 테스트 미실행, 레일 순서 화면 확인.

## LEVELMENU1030 / MPFIXED1030 (iPhone 18 Pro Max 설치, 2026-10-31)
- **Leveling 메뉴 분리**: 센서 메뉴에서 해상도 목록 끝의 "Leveling ±N°" 행을 없애고, Aspect Ratio 아래의 별도 행/페이지 "Leveling"로 분리(`SensorPreviewMenuView.levelingOptions`). 수평계가 켜졌고 고정 크기일 때만 보임: **사진(해상도 직접 선택)과 멀티포토만**. 비디오·크리에이터·시네마틱·멀티카메라(전면 포함)는 각도 메뉴 없음(수평 항상 고정).
- **비디오류 크기 표시**: 메뉴 목록의 "원본 → 자른 크기"를 자른 크기만 표시로 변경(수평계 켠 상태 전 모드). 시네마틱 하단 줄은 자른 크기(예 `1514 × 2018 · 60`)임을 실기기에서 확인.
- **멀티포토 고정 크기**: 센서마다 고정 각도 기준으로 항상 같은 크기로 저장(`MultiPhotoCaptureService.horizonLevelled(fixedCropRadians:)`, 보정 기울기는 고정 각도까지만), 크기 라벨과 자르기 사각형(`PhotoHorizonCropOverlay`)도 고정 각도 기준. 크기 추정 함수 `uprightEstimatedOutputSize(fixedCropRadians:)` 추가.
- **미검증**: 멀티포토의 사각형·라벨·Leveling 페이지를 폰 화면에서 보지 못함(디버그 진입이 이번 실행에서 Photo로 열림), 크리에이터·멀티카메라(전면 포함) 하단 해상도가 자른 크기인지, 비디오 모드 목록, 저장 파일 크기, 호스트 테스트.

## LEVELFIX1030 (iPhone 18 Pro Max 설치, 2026-10-30) — 고정 해상도에서 모든 각도 동일 크기
- **문제**: 고정 크기 모드에서도 기울기가 고정 각도(예: ±15°)를 넘으면 자르는 양이 커져 미리보기·"Leveled output" 알약·하단 해상도 값이 계속 바뀌었음(`outputCropRect`가 `max(|roll|, fixed)` 사용).
- **수정**: `HorizonLeveling.clampedRoll`(CameraCore) 추가. 고정 모드에서 보정하는 기울기를 고정 각도까지로 제한 → 어떤 기울기에서도 같은 크기. 적용: 저장 보정(`CameraCaptureService`), 크기/퍼센트 표시(`photoCaptureCropSize`, `photoLevelingPercent`), 자르기 외곽선(`PhotoHorizonCropOverlay`), 미리보기 회전(`PhotoHorizonPreviewLevel`). 고정 각도보다 더 기울면 그 각도까지만 보정되고 나머지 기울기는 남음. Auto는 기존대로 기울기에 따라 변함.
- **미검증**: 폰을 기울이며 표시 값이 일정한지, 저장 파일 크기가 표시와 같은지, 고정 각도 초과 시 미리보기 회전이 자연스러운지, 호스트 테스트 미실행(HorizonLeveling 단위 테스트에 clampedRoll 케이스 추가 필요).

## PORFIX1030 / MPLEVEL1030 (iPhone 18 Pro Max, devicectl, 2026-10-30)
- **Portrait effects 토글이 안 켜지던 원인**: Portrait 탭을 레일에서 뺄 때 `availableModes`에서 Portrait를 제외했는데, `setMode`가 그 목록으로 허용 여부를 검사해 토글의 `.portrait` 전환을 거부(`camera_mode_change_rejected`)함. `isPortraitEffectsEntry` 예외 추가, 시작 후 Portrait→Photo 강제 복귀도 같은 예외. 실기기(`-ShotGuideDebugPortraitEffects`): 모드가 Portrait로 전환, "Portrait · subject outlined"와 f/1.40 바 표시(`/tmp/zeb/pe1.png`).
- **앨범 심도 조절**: 깊이는 Portrait effects 켠 촬영에서만 사진에 저장됨(`requestsDepthData`는 .portrait만). 경고 문구에 안내 추가.
- **Multi Photo 수평 해상도**: 각 센서 타일에 `Leveled · W × H · NN%` 표시. 수평 각도를 못 얻는 상태(평평/모션 준비 전)는 이전엔 "Output Pending · Awaiting Horizon angle"만 나왔으나, 저장 경로도 그때는 보정하지 않으므로 전체 크기(100%)로 표시. 실기기(`-ShotGuideDebugMode multiPhoto`): 세 타일 모두 `Leveled · 3024 × 4032 · 100%`(`/tmp/zeb/mp2.png`).
- **미검증**: 기울였을 때 Multi Photo 퍼센트 변화와 실제 저장 크기 일치, 토글을 손으로 눌러 켜지는지(코드 경로는 디버그 호출로만 확인), 11 Pro.

## NOTICE1030 / LEVELFIX1030 (iPhone 18 Pro Max 설치, 2026-10-30) — 공통 알림 필, 고정 해상도 규칙
- **공통 알림**: 모든 짧은 상태는 가운데 상단 한 개의 필(`publishDiagnosticsStatus`)로 표시, 2초 후 1초에 걸쳐 서서히 사라짐(기존 8초 → 2초). 연결한 이벤트: 기기 뜨거움(serious)/식음, AirPods 연결·끊김(오디오 경로 변경, 이름에 AirPods 포함), 사진 저장/저장 실패(재시도), 영상 Photos 저장, 백그라운드 처리 시작·완료·실패(`CameraUserNotice`/`.cameraUserNotice`), LiDAR 1배 전용 안내, 수평 보정 해상도 안내. 기존 `publishDiagnosticsStatus` 호출 약 20곳도 같은 2초 규칙을 따름.
- **수평 해상도 규칙**: Auto = 기울기에 따라 연속 변화, 수평(0.5° 이내)이면 100%. 고정 = 모든 사진이 같은 크기: 표시도 항상 잘린 고정 크기(예: 58%), 저장도 수평이어도 고정 각도로 자름(이전엔 0.5° 이내에서 원본 크기로 저장되어 크기가 달랐음 → 저장 경로 수정). 수평계를 켜거나 Auto/고정을 바꿀 때 "Auto: resolution changes with tilt" / "Fixed: every photo is W × H" 안내.
- **"Leveling ±N°"**: 센서 메뉴 해상도 목록의 고정 크기 각도 선택. 그 각도 안에서 기울여 찍어도 모서리가 비지 않고 크기가 같도록 미리 자르는 정도(각도가 클수록 고정 크기가 작아짐). Auto에서는 이 항목이 없음.
- **미검증**: 알림 실제 표시(열, AirPods, 저장 등)와 2초 페이드, 고정 크기 저장 파일이 실제로 표시 크기와 같은지(촬영 확인 필요), 수평계 전원/Auto 전환 알림, AirPods 이름 판별, 호스트 테스트 미실행. 사진 저장 알림이 연사에서 반복 표시될 수 있음.

## SCOPEDRAG1030 / LEVEL100 / DPTMON1030 (iPhone 18 Pro Max, 2026-10-30)
- **스코프 위젯 끌 때 떨림**: 원인 1) 제스처를 `.position` 앞에 붙여 화면 좌표(local)가 위젯과 함께 움직여 번역값이 되먹임됨 → `coordinateSpace: .global`로 수정. 2) 프레임마다 측정·재그리기 → 8Hz 제한, 그림은 `drawingGroup`. 3) 드래그 중 저장소 쓰기 → 손 뗄 때 한 번만. 사용자 최종 체감 확인 대기.
- **수평 100%**: 사진 모드 수평 보정 미리보기 크기를 저장 경로와 같은 규칙으로 통일(|roll| ≤ 0.5°면 전체 해상도). 고정 각도 모드에서 수평이 맞아도 미리보기는 잘린 크기를 보여 주던 불일치 해소. 상단 "Leveled output" 알약과 하단 해상도 옆에 `· NN%`(전체 래스터 대비 면적) 표시.
- **라이다 2배 시도 → 되돌림**: 한도를 3.95로 올리자 대체 장치가 세션을 가져가 2배(사진·영상)가 선택되지 않음 → 1.95 복원. 라이다를 쓸 수 없는 줌/렌즈에서는 화면 가운데 상단에 "LiDAR depth works at 1x only" 경고(위젯 위치와 무관).
- **미검증**: 위젯 드래그 체감, 수평 % 값이 실제 저장 크기와 일치하는지 실촬영 확인, 경고 위치 스크린샷, 사진 모드 수평계 증상(무엇이 동작 안 하는지 확인 필요).

## SCOPES1030 / ALBUMINFO1030 (iPhone 18 Pro Max, devicectl, 2026-10-30) — 스코프 위젯, 앨범 정보 오버레이 확장
- **스코프 위젯**: 히스토그램·파형·RGB 퍼레이드·벡터스코프를 SwiftUI 위젯 4개로 분리(`AnalysisScopeWidgets`, CameraAnalysisPreview.swift). 각각 드래그 이동·핀치 크기·겹침 허용·마지막 터치가 위. 위치/크기는 `camera.scope.<종류>.x/y/scale`에 저장(라이다 모니터와 같은 방식). 기존 고정 위치 CAShapeLayer 제거.
- **측정(`AnalysisScopeMeasurer`)**: 프레임에서 128×96 샘플. 히스토그램 휘도+R/G/B 64구간(0/255 스파이크 때문에 납작해지지 않게 내부 최대로 정규화, 클리핑 % 따로 표시), 파형은 128열×64레벨 밀도 이미지, 퍼레이드 3채널 밀도, 벡터스코프 64×64 색차(Cb/Cr) 밀도.
- **디테일**: 눈금(0/25/50/75/100), 클리핑 표시, 평균 밝기, 퍼레이드 R/G/B 라벨, 벡터스코프 원형 눈금 4단·십자·피부톤선·6색 타깃(R/Mg/B/Cy/G/Yl).
- **실기기**: `-ShotGuideDebugScopes`(4개 모두 켜기)로 iPhone 18 Pro Max에서 4개 모두 실제 데이터로 표시, 서로 겹침 확인(`/tmp/zeb/s1.png`). 위치는 사용자가 폰을 만지는 중이라 기본 위치와 달라 보임.
- **앨범 정보 오버레이**: 파일명·형식·용량, 해상도·MP, 길이, 촬영/편집 시각, 위치(좌표·고도·정확도), 서브타입(HDR·Live·인물·슬로모 등), 즐겨찾기/보정, 사진은 카메라·렌즈·ISO·셔터·조리개·초점거리·노출보정·색 프로파일·비트·깊이/매트, 영상은 코덱·HDR/SDR·색역·fps·비트레이트·회전, 오디오 코덱·샘플레이트·채널·트랙 수. `PhotoLibraryInfoReader`(PhotoLibraryMediaView.swift).
- **미검증**: 앨범 오버레이 실기기 표시(앨범 진입·버튼은 터치 필요), 스코프 위젯 드래그/핀치 터치 동작, 전면 카메라, 영상 모드의 스코프, 수평계/가로 방향, CPU·발열 영향(분석 프레임 샘플 12k개/회, 이전 대비 비교 안 함), 11 Pro, 호스트 테스트 재실행. `PHAssetResource`의 `fileSize`는 비공개 KVC라 심사 리스크가 있을 수 있음(대안: 별도 파일 읽기).

## ZEBVIS1030 (iPhone 18 Pro Max, devicectl, 2026-10-30) — 제브라 줄무늬 가시성 조정
- 줄무늬를 화면 해상도 기준으로 계산(센서 12MP가 화면으로 줄어들며 옅어지던 문제 해소). 사용자 요청에 따라 3단계 조정: ① 7px 사선 노랑95%+검정60%(너무 눈에 띔) → ② 4px, 90%/50%(아직 눈에 띔) → ③ **2.5px 사선, 노랑70%+검정30%, 기준값 0.86**.
- ③ 스크린샷 `/tmp/zeb/p8.png`: 휴지·폰 화면의 밝은 면에만 얇은 줄무늬, 나무·케이블 등 중간 밝기에는 없음.
- 미검증: 전면 카메라, 11 Pro, 사용자 체감 최종 확인, 호스트 테스트 재실행.
- 참고: 이 스크린샷 시점 폰의 저장 포맷이 RAW(칩 `RAW`)로 바뀌어 있었음(사용자가 칩 메뉴에서 선택한 것으로 추정, 제 설정 아님).

## FOCUSPK1030 / ZEBTHR1030 (iPhone 18 Pro Max, devicectl, 2026-10-30) — 포커스 피킹 복구, 제브라 기준값 0.92→0.8
- **피킹 원인**: 프레임이 센서 전체 해상도(3024×4032)라 이웃 픽셀 차이가 작아 윤곽이 기준값(0.28)에 못 닿았고, 유일하게 강한 반응은 이미지 가장자리(미리보기 하단의 자글자글한 한 줄). 이전 침식(Minimum 0.5)도 얇은 선을 지움.
- **수정**: `CameraAnalysisPreview.focusPeakingImage`를 약 1080px 해상도에서 계산, 가장자리 clamp, 선 굵게(Maximum 1.5), 원래 크기로 복원. 사용자가 폰에서 "포커스 피킹은 되는데"로 확인.
- **제브라**: 위치는 맞음(ZEBROOT1030). 기준값을 0.92→0.8로 낮춤(경고가 더 일찍). iPhone 18 Pro Max 실행(`-ShotGuideDebugZebra`만, 기준값 인자 없음)에서 천장의 둥근 전등·패널 조명에는 줄무늬, 어두운 천장에는 없음. 스크린샷 `/tmp/zeb/p5.png`.
- **미검증**: 전면 카메라(앱 재실행으로 후면이 됨), 0.8이 사용자 체감에 적절한지, 11 Pro, 수평계 연동, 가로 방향.
- 사고: 한 번 사용자가 쓰던 메일 앱 화면을 찍음 → 즉시 삭제, 내용 미사용.

## ZEBROOT1030 (iPhone 11 Pro, devicectl, 2026-10-30) — 제브라가 미리보기와 어긋난 원인과 수정
- **재현**: Debug 빌드에 `-ShotGuideDebugZebra -ShotGuideDebugZebraThreshold 0.3`(제브라 강제 켜기·기준값 하향). 수정 전 스크린샷 `/tmp/zeb/z6.png`: 사진 미리보기는 y 357–1857px인데 제브라 줄무늬는 y 225–1725px로 같은 높이(1500px)에 **위로 132px(44pt) 어긋남**. 줄무늬가 위쪽 검은 영역까지 올라감.
- **원인**: 사진 미리보기는 `.ignoresSafeArea(.all)` 컨테이너 안의 GeometryReader(전체 화면)로 뷰포트를 계산하고, 제브라는 바깥쪽 reader(안전영역 안쪽)로 `singlePreviewViewport`를 따로 계산해 `.position` 했다. 두 reader의 캔버스 크기·원점이 달라 같은 함수라도 다른 위치가 나옴(11 Pro 상단 안전영역 44pt와 일치). 앞선 ZEBFIT1030(뷰포트 맞춤)은 이 차이를 놓쳤다.
- **수정**: [ShotGuideCameraView.swift](ShotGuide/ShotGuideCameraView.swift)에서 `CameraAnalysisOverlay`를 바깥 ZStack에서 `singleCameraPreview()`의 자체 스택 안으로 이동. 같은 frame·표시 회전·수평(Level) 변환을 구성상 공유하므로 별도 수평 modifier는 제거. `visibleAspectRatio`는 `sourceSize` 비율.
- **수정 후**: 스크린샷 `/tmp/zeb/z7.png`: 줄무늬가 사진 영역 357–1857px 안에 정확히 들어오고 위쪽 검은 영역으로 넘치지 않음. 장면 밝은 부분(흰 상자·노란 라벨)과 줄무늬 영역이 일치.
- **디버그 도구(Debug 전용, 일반 앱 영향 없음)**: `-ShotGuideDebugZebra`(제브라 켜기, 앱 시작 4초 뒤 적용), `-ShotGuideDebugZebraThreshold <값>`, 제브라 지오메트리 로그 `Documents/ZEBDBG.txt`.
- **미검증**: 수평 보정(Level) 켠 상태에서 기울였을 때 제브라 회전 동기, 가로 방향·전면 카메라·영상 모드·16:9/1:1 비율, 히스토그램·파형·피킹 오버레이 위치(같은 스택으로 옮겨 위치가 달라졌을 수 있음), 0.5x. TestFlight 118 사용자 화면에서의 최종 확인.

## SAVEFMT1030 (미커밋, 2026-10-30) — 오른쪽 상단 저장 포맷 선택
- 구현: 상단 칩이 메뉴가 됨. 영상/크리에이터/멀티캠은 MP4·MOV, 사진은 HEIC·PNG·JPG·RAW. 코덱(HEVC/H.264)은 설정 메뉴에 그대로. ProRes는 MOV 고정.
- 방식: 녹화와 후처리는 기존대로 QuickTime(.mov). 저장 직전에 `SaveFormatConverter`(CameraPhotoLibraryImporter.swift)가 MP4로 재포장(무손실 passthrough) 또는 사진을 PNG로 변환. 실패하면 원본 유지. 적용 지점: 지연 처리 영상 저장(DeferredCaptureProcessing), 라이브러리 임포터 영상·사진, 컨트롤러 영상 저장.
- 실기기(iPhone 11 Pro, `-ShotGuideDebugSaveMP4`, FHD30 30초): `save_format_video_converted container=mp4` 2회(원본·처리본), `video_originals_saved`, 상태 completed, 영상 디코딩 정상. 결과 `build/validation/DEVSOAK1030-savefmt-mp4-30b/`.
- PNG(앱 내 자체 시험 `-ShotGuideDebugPNGSelfTest`, iPhone 11 Pro): 합성 HEIC 773B → `SaveFormatConverter.photoForSaving` → PNG 5765B(확장자 png), HEIC가 아닌 데이터는 원본 유지. 촬영→Photos 저장 경로는 프로브가 사진 모드를 지원하지 않아 실행하지 못함.
- 폰에 남은 선택값(영상 MP4)은 `-ShotGuideDebugSaveReset`으로 MOV/PNG 꺼짐으로 되돌림(화면 칩 HEIC 확인).
- 미검증: 보관함 자산의 실제 확장자(.mp4) 읽기, 실제 촬영 PNG의 Photos 저장, RAW 선택, 칩 메뉴 터치 동작, 다른 저장 경로(멀티포토·듀얼·인물 사본 저장은 변환 안 함).

## RECSTART1030 (iPhone 11 Pro, devicectl, 2026-10-30 16:00–16:50) — 녹화 시작 직후 -11818 원인 확정·수정
- **원인**: 녹화 시작 직후 도착한 프리뷰 바인딩(`updatePreviewBinding`, 150ms 지연 뒤 실행)이 캡처 그래프를 바꾸면서 녹화를 즉시 끝냄. 실패 3건 모두 `single_preview_binding_applied` 구간 안에서 `movie_recording_finished_despite_error -11818` 발생. 성공 런은 바인딩이 시작 전에 끝나 있었음. 열 상태는 nominal이라 무관. 시작을 기다린 뒤 바인딩하는 안(50ms, +1.5초 지연)은 두 번 모두 실패 → 녹화 중 바인딩 자체가 원인으로 확정.
- **수정**: `ShotGuide/CameraCaptureService.swift` `updatePreviewBinding`이 녹화 시작 중·녹화 중이면 그래프를 건드리지 않고 `.notReady` 반환(진단 `single_preview_binding_deferred_for_recording`).
- **재검증**: FHD30 90초 완료(2709프레임, 30.006fps, 오디오 A/V 스큐 0, 보관함 저장), 4K30 120초 완료(failure none). 결과 `build/validation/DEVSOAK1030-fix3-4k30-120/`, 영상 판독은 `DEVSOAK1030-fix3-fhd30-90/raw/*/measurements.json`.
- **부수 수정**: `Scripts/devicectl_soak.sh` 결과 선택을 기기-맥 시계 차이에 영향받지 않게 app_launch_uptime 기준으로 변경(이전 NO_RESULT는 스크립트 버그).
- **장시간 재검증(RECSTART1030 후속)**: FHD30 10분 완료(600.3초, 30.005fps, 열 최대 1, 저장 2건) `build/validation/DEVSOAK1030-long-fhd30-600/`; 4K30 5분 완료(failure none, 열 최대 2, 저장 2건) `build/validation/DEVSOAK1030-long-4k30-300b/`(첫 시도 `long-4k30-300`은 devicectl 실행 오류 10004로 앱이 안 떠서 재실행). 미검증: 4K30 영상 프레임 수·fps 판독.
- **미검증**: 4K30 5분·FHD30 10분 장시간(90~120초만 확인), 녹화 중 프리뷰가 비어 있던 경우의 재바인딩(보류된 바인딩은 다음 뷰 갱신 때까지 재시도되지 않음), 호스트 테스트 재실행 안 함, 커밋 안 함.

## VERIFY1030 (iPhone 11 Pro, devicectl, 장치 잠금 뒤 실행, 2026-10-30 12:50–13:35) — 일부 실패
- 실행: `Scripts/devicectl_verify_ip11.sh` (TaptionPlan `with-device-lock.sh` 아래). 결과 `build/validation/VERIFY1030-ip11/`, `DEVSOAK1030-ip11-4k30/`, `DEVSOAK1030-ip11-fhd30-10m/`.
- 모드 레일: Photo 화면에 `Creator | Photo`만 표시, Portrait 탭 없음 확인(01 캡처).
- **녹화 신뢰성 실패(재현)**: 4K30 5분·FHD30 10분 모두 `recording_start_committed` 직후 같은 초에 `movie_recording_finished_despite_error`(AVFoundation -11818)로 녹화가 끝났고, 프로브는 이를 모른 채 대기 후 `cycle_0_new_job` 시간 초과(`state=failed;kind=video;errorCount=1`)로 실패. 열 상태 0–2. 앞서 11:08의 FHD30 5분은 정상 완료. 원인 미확정(시작 직후 세션 구성이 한 번 더 바뀌는 경쟁 상태 의심, 다른 앱 점유는 장치 잠금으로 배제 못 함).
- **미확인**: 인물 윤곽선·제브라·수평계 캡처. `-camera.mode portrait -camera.position front`는 `-ShotGuideUITestNoPreferencePersistence`와 함께 쓰면 적용되지 않아 후면 사진 모드 화면이 찍힘. 제브라는 어두운 장면이라 줄무늬가 안 나와 판정 불가. 인물 벤치는 `subject_pending` 60초(사람 없음), 시작 열 serious라 비교 무효.
- 호스트: CameraQualityKit 88, CameraOverlayKit 19 통과, 앱 빌드 성공.

## REL1030 / PORMRG1030 / DEVCTL1030 (미커밋, 2026-10-30)
- **신뢰성(iPhone 11 Pro, devicectl 직접 실행)**: `xcrun devicectl device process launch --terminate-existing --device 00008030-001628201AD2802E com.taption.shotguide -- -ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestPerformanceSoak -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingCycles 1 -ShotGuideUITestRecordingSeconds 300 -ShotGuideUITestRecordingResolution hd1080 -ShotGuideUITestMinimumFreeBytes 3000000000`. 결과 `build/validation/REL1030-ip11/probe3/28129C08-…/measurements.json`: 1/1 사이클 완료, 실패 없음, FHD30 5분, 열 0, 사진 보관함 저장 자산 2건, 프레임 드롭·PTS 역행 0 보고(전달 프레임 수는 이 경로에서 미측정). XCUITest(`run_shotguide_ui_reliability.sh`)는 "Timed out while enabling automation mode"로 시작 실패(`soak-results/fhd30.xcresult`).
- **미실행**: 4K30, 60fps, 사진·멀티캠 신뢰성.
- **규칙**: `AGENTS.md` DEVCTL1030, `docs/engineering-rules.md` §10에 추가(실기기 테스트 기본은 devicectl, XCUITest는 예외).
- **인물 탭 제거(PORMRG1030)**: 모드 레일에서 Portrait 제외, 내부 모드 Portrait는 레일에서 Photo로 표시. Photo의 조리개 패널 맨 위 "Portrait effects" 토글로 진입/해제(Photo ↔ 내부 Portrait). 블러·조명·구성 가이드는 기존 Portrait 바 그대로. 빌드 성공, iPhone 11 Pro 설치. 미검증: 실기기 토글 동작, 저장된 모드가 Portrait인 사용자의 복원 표시, UI 테스트(Portrait 탭 의존 시나리오는 갱신 필요).

## ADJ1030b: 촬영 직후 조절 화면에 사람/배경 LUT 선택 (미커밋)
- `PortraitDepthReviewView`에 Subject LUT·Background LUT 메뉴(없음 포함). 사람 매트(촬영 매트, 없으면 Vision 인물 분할)를 약간 번지게(가우시안) 알파로 두 LUT 결과를 섞고, 그 위에 Apple 깊이 블러 적용. 저장도 같은 경로(전해상도, `renderAdjustedPortrait`).
- 빌드 성공, iPhone 11 Pro 설치. 미검증: 실기기에서 LUT 전환 응답, 경계 품질, 저장 사본의 LUT 반영.

## ADJ1030 / ZEBLVL1030: 인물 실시간 블러 제거, 촬영 직후 심도 조절, 제브라 수평 보정 (미커밋, 사용자 지시 A)
- 인물 미리보기: 블러 제거, 사람 윤곽선(`CIMorphologyGradient` 띠)만 표시. 상태 `subject_outline`.
- 촬영 직후(Portrait + 깊이 있음, 수평 보정 크롭 없음): `PortraitDepthReviewView` 전체 화면. f/1.4–16 슬라이더, `Save copy`는 원본·기본 심도 사본은 그대로 두고 조절 사본을 Photos에 추가. 후면(깊이 없음)은 화면 없음.
- 제브라: 수평계(Horizon Lock) 켠 미리보기가 뷰 회전(`PhotoHorizonPreviewLevel`)으로 수평을 맞추는데 제브라 레이어는 원본 프레임이라 반대로 움직이던 문제 → 같은 회전·같은 뷰포트 클립 적용. 이전 `ignoresSafeArea()`도 제거(좌표가 proxy 기준). 둘 다 실기기 미검증.
- 빌드 성공(`/private/tmp/edge1030-dd`), iPhone 11 Pro 설치. iPhone 18 Pro Max는 무선 설치 오류 4016.
- 미검증: 슬라이더 응답, 저장 사본, 윤곽선 모양, 제브라 정렬, 소크 테스트(다른 xcodebuild 대기 중 미시작).

## CPUOPT1030: 인물 미리보기 CPU 추가 절감 (iPhone 11 Pro, 디버그)
- 변경: 라이브 깊이 정규화 출력 해상도 1/2(stride 2) + 격자 표본, 인물 모드 프레임 복사 상한 24fps(`setFrameCopyRateCap`, 인물에서만).
- 프로파일(`build/validation/CPUPROF1030/after.trace` → `after2.trace`, 시작 재시도 큐 제외 후 정상 구간 샘플): 정규화 1437 → 673. 프레임 복사(`makeOwnedPixelBuffer`) 1560 → 1635로 변화 없음(복사 상한 효과는 이 측정에서 확인되지 않음, 측정 시 열 상태가 달라 비교 불확실).
- 남은 정상 구간 CPU: 영상 프레임 수신/복사 약 1.8k, 미리보기 그리기 약 1.3k, 깊이 정규화 약 0.7k(18초당 ms).
- 미검증: 24fps 복사 상한 효과, 깊이 블러 경계 품질(깊이 해상도 1/2), 발열 체감, 정규화 단위 테스트(기기 필요).
- 후면 깊이(듀얼 광각 장치로 열기)는 장치·FOV 변경이 따라서 미착수.

## CPUPROF1030: 깊이 정규화 CPU 병목 제거 (iPhone 11 Pro)
- 측정: `xcrun xctrace record --template 'Time Profiler' --device 00008030-001628201AD2802E --launch -- com.taption.shotguide <portrait v3 인자>` 25초. 결과 `build/validation/CPUPROF1030/{v3d,after}.trace`.
- 원인: `CameraSensorDriver.ingestDepth` → `PhotoDepthMapNormalizer.normalize` 가 CPU 샘플의 57%(16.4k/29.4k). 깊이 프레임마다 6.5만 개 정렬 + 전 화소 루프(디버그 빌드라 더 느림).
- 수정: `PhotoDepthMapNormalizer.swift` 라이브 경로 표본 4096개로 축소, 포인터 루프, `@_optimize(speed)`. 사진 인코딩 경로는 기존 6.5만 표본 그대로.
- 결과: 해당 함수 16.4k → 1.4k 샘플, 전체 29.4k → 14.5k. 3분 벤치 평균 CPU 158% → 62% (`build/validation/PORBENCH1030-after/`).
- 주의: 벤치 시작 열이 serious(프로파일링 직후)라 fps 16.6, 중단 1회는 비교 무효. 발열 체감·fps는 미검증.
- 남은 큰 항목: 포그라운드 진입 시 지연 사진 큐 재시도(`CaptureIdleScheduler.startAutoRetry`, LUT 라이브러리 로드 반복, 최대 3회 유한), `makeOwnedPixelBuffer` 프레임 복사 약 1.5k.
- 측정은 디버그 빌드. TestFlight(릴리스)는 CPU가 더 낮을 것.

## PORBENCH1030 적용: 인물 미리보기 기본값 = 반해상도 + 24fps (v3)
- 변경: `CameraLUTPreview.swift` 기본 resolutionScale 0.5, 인물 fps 상한 24. 벤치 인자로 v0~v4 선택은 그대로.
- 빌드: `xcodebuild build -scheme "BOKKI CAM"` BUILD SUCCEEDED, 아이폰 11 Pro 설치.
- 미검증: 실사용 발열 체감, 경계 품질(0.5배), 아이폰 18 설치. 커밋·TF116 보류.

## PORBENCH1030 — 인물 모드 미리보기 발열·성능 야간 벤치마크 (진행 중, 2026-10-30 야간)

## PORBENCH1030 결과 (iPhone 11 Pro 완료, iPhone 18 Pro Max 진행 중)
- 명령: `./Scripts/portrait_bench.sh 00008030-001628201AD2802E ip11 10 12` / 결과 `build/validation/PORBENCH1030-ip11/table.txt`.
- 스크립트 버그: 복사 경로 가정이 달라 results.tsv가 전부 NO_SUMMARY. 데이터는 `<run>/<variant>-<pos>-<id>/summary.json`에 있음.
- 전면(10분): v3(0.5배+24fps)만 `nominal` 시작, 434초에 fair, serious 없음, 23.7fps, CPU 158%. v0/v1/v4는 serious로 시작해 12분 냉각 부족으로 비교 무효(오염).
- v4(효과 없음) 전면도 CPU 113%, 23.7fps: 카메라+깊이 스트림 자체가 CPU 큼.
- 후면: 효과 없음(no depth), CPU 약 56%, 열 영향 없음.
- 미검증: 깨끗한 시작 조건의 v0/v1/v2/v4 비교, 품질 PNG 비교, iPhone 18 결과(무선 복사 불안정).

- 목적: 아이폰 11 Pro(A13)에서 인물 모드를 켜 두기만 해도 발열 → `serious`에서 iOS가 카메라를 끊어(시스템 압박 reason 5) 미리보기가 검게 되는 문제를, 측정으로 변형별 비교해 기본값을 정한다. 로그 복사(`camera-latest.jsonl`)는 시점이 뒤섞여 신뢰할 수 없어 전용 결과 파일(`Documents/PORBENCH/<run>/summary.json`, `samples.json`)을 만들었다.
- 구현: `CameraLUTPreview.swift`에 `PortraitBench`(런치 인자 `-ShotGuidePortraitBench v0…v4`, 디버그/acceptance 빌드 전용, 인자 없으면 동작 불변)와 `PortraitBenchRecorder`(1초마다 열 상태·처리 fps·GPU ms·입력→표시 ms·프로세스 CPU%·효과 경로·세션 중단·배터리). 변형: v0 현재(30fps·채움 크기·분할 3프레임마다·serious 격프레임), v1 효과 반해상도, v2 v1+항상 격프레임 블러, v3 v1+24fps, v4 효과 없음(카메라+깊이 스트림만, 바닥값). 스크립트 `Scripts/portrait_bench.sh <udid> <label> [분] [냉각분]`: 변형 순서 라벨 시드로 무작위, 전·후면 각 10분 실행→복사→앱 종료→12분 냉각. 결과 `build/validation/PORBENCH1030-<label>/{results.tsv,run.log,<variant>-<position>/}`.
- 스모크(아이폰 11 Pro 전면 v0 1분, 03:17경): 샘플 60개, 평균 fps 25.9, GPU 20.4ms, 입력→표시 51ms, **평균 CPU 172%**(코어 1.7개 상시), `fair` 59초에 도달, 중단 0. CPU가 높은 것이 발열 단서 → 변형별 CPU 비교로 확인.
- 실행: ip11(유선) `Scripts/portrait_bench.sh 00008030-001628201AD2802E ip11 10 12`, ip18(무선) `… 00008160-000E195A1140000A ip18 10 12`, 각 약 4시간(초기 냉각 15분 + 10 실행 × 22분). 커밋·푸시·TF116 없음.

## TF116 보류 (2026-10-30, 사용자 결정 A)
- 아카이브는 성공했으나 App Store Connect 500 오류로 서명 프로파일 조회가 실패했고, 재시도 사전 점검은 내부 그룹 조회 실패로 막혔다. 업로드는 수행하지 않았다.
- 작업 트리에 기기에서 확인하지 않은 인물 블러(`CIDepthBlurEffect`) 변경이 남아 있어 보류한다. 빌드 번호 116은 `project.pbxproj`에 미커밋 상태.
- 재개 조건: 아이폰 11 Pro 인물 모드에서 공식 블러 결과 확인 → 커밋 → `./Scripts/testflight_release.sh --build 116`(번호 고정).

## OVLDASH1030 / OVLBOT1030 — 선 종류 버튼 터치 영역·점선 간격, 편집 메뉴 바닥으로 (미커밋, 2026-10-30 01:25, 사용자 지시)
- 스타일 행 버튼 5개(색·굵기·선 종류·점+·닫기)에 `contentShape(Rectangle())`과 최소 높이 44 적용(아이콘 바깥 빈 영역 탭도 인식). 점선 패턴 `[8,5]→[14,10]`, 점 `[2,4]→[3,9]`(더 듬성듬성). 이름 판정은 옛 패턴도 인식.
- 편집기 2줄 메뉴 하단을 셔터 줄 기준에서 **화면 바닥(홈 인디케이터 위 2pt)**으로 이동(`toolbarBottomInset`, 키 윈도우 safe area 폴백).
- OVLDEL1030: 핸들을 지우면 경로의 다음 핸들이 자동 선택돼 휴지통 연타로 연속 삭제(마지막이면 끝 핸들, 2점이 되면 직선의 가까운 끝점).
- 빌드 `bft-b35.log` BUILD SUCCEEDED, iPhone 11 Pro 설치(01:48).

## ZEBFIT1030 / OVLBAR1030 — 제브라 위치 어긋남, 편집기 상단 바 한 줄 (미커밋, 2026-10-30 01:10, 사용자 스크린샷)
- **제브라**: 분석 오버레이(`CameraAnalysisOverlay`, 제브라·피킹 Metal 뷰)가 전체 화면 중앙에 aspect‑fit으로 놓였는데 단일 미리보기는 상단 크롬과 줌 바 사이의 자체 뷰포트(`singlePreviewViewport`)에 놓여 세로로 약 40pt 어긋났다(스크린샷: 밝은 영역보다 아래쪽에 줄무늬). 오버레이를 같은 뷰포트에 `frame/position`으로 맞춤. 히스토그램·파형 등 같은 뷰의 다른 레이어도 함께 이동(뷰 기준 좌표). 미검증(실기기 확인 필요).
- **상단 바**: "Show"·"Overlay grid 1"이 두 줄로 꺾임 → subheadline, `lineLimit(1)`, 축소 0.8, 간격·패딩 축소, 높이 52→48. 빌드 `bft-b33.log`.

## PORHEAT1030 — iPhone 11 Pro 인물 모드 심도 조절 시 과열: 원인과 수정 (미커밋, 2026-10-30 00:40, 사용자 보고)
- 기기 로그(`camera-latest.jsonl`, 23:09–23:31 KST): 인물 모드 진입(23:24) 뒤 열 상태 nominal → fair(23:27) → **serious(23:29)**, 2분 만에 상승. `lut_preview_heartbeat`: `image_extent=3024x4032`(12MP 사진 raster 그대로), `last_gpu_execution_ms≈100–110`, `last_encode_ms≈143–177`, 입력→완료 ≈1초, `processing_fps_cap=24`, `segmentation_stride=1`(매 프레임 Vision 인물 분할), `dropped_frames=823`, `copy_allocation_failures=97`. 즉 **A13에서 12MP 전체 프레임에 매 프레임 배경 블러+분할을 돌려** GPU가 포화됐다. 정상이 아니다.
- 수정(`CameraLUTPreview.draw`): 인물 모드 효과(블러·조명) 입력을 **드로어블 채움 크기**(iPhone 11 Pro 세로 1125×2436, 열 단계에 따라 더 작게)로 먼저 축소하고 마스크도 같은 배율로 축소 → 처리 픽셀 12MP → ≤2.7MP(약 4.5배↓, 열 `serious`면 960 한도로 ≈ 11배↓). 이후 drawable 맞춤 배율은 1이 되어 중복 패스 없음. 이벤트 `portrait_preview_effects_state.effects_extent`로 실제 처리 크기 기록.
- 실기기 재측정(01:38–01:41, iPhone 11 Pro, 인물 모드 3분, 수정 빌드): `effects_extent` **720×960**(열 `serious` 단계의 드로어블 한도), 프레임 `image_extent` 1128×1504, `last_gpu_execution_ms` **7–24**(수정 전 100–110), `last_encode_ms` **6–8**(전 143–177), 입력→표시 **55–104ms**(전 ≈1000ms), 20초 창에서 드롭 82→104·완료 594→662(프레임 흐름 정상). 열 상태는 직전 소크·측정으로 이미 `serious`였던 기기라 그대로였고, 식은 상태에서의 상승 곡선 재측정은 미실시. 피사체가 없어 `subject_pending`/`person_mask_ready`가 번갈아 기록됨(책상 위 촬영). 빌드 `bft-b31.log` 이후.

## OVLSEP1030 — 오버레이 그리드/사진 독립 표시, 팝업 체크박스 토글, 메뉴 확대 (미커밋, 2026-10-30 00:40, 사용자 선택 1‑A·2‑A·3‑B)
- 설정 `overlayShowsGrid`/`overlayShowsPhoto`(키 `camera.overlay.showsGrid/showsPhoto`) 추가: 활성 슬롯의 그리드·사진을 각각 켜고 끔. `activeOverlayDocument`·`refreshActiveOverlayPhoto`가 플래그를 따름. 사진 추가는 슬롯 켬+사진 켬만(그리드 플래그 불변). 편집기 Show 체크박스·Save는 그리드 플래그를 조작.
- 그리드 팝업(`CameraGridSettingsPanel`): 슬롯 행 `Overlay N` 체크박스 = 슬롯 보이기/숨기기(편집기 진입 아님); 아래 `Grid ✓` + 연필(편집기), `Photo ✓` + 휴지통(사진 삭제) 또는 `Add Photo`. "Overlay Off" 행 삭제. 팝업 폭 280→330(`cameraTopPopoverSurface(width:)`), 하위 행 subheadline.
- 미검증: 실기기 조작. 빌드 `bft-b31.log`.

## OVLSHOW1029 — 편집기 상단 바: 왼쪽 Show 체크박스, 오른쪽 Cancel·Save (미커밋, 2026-10-30 00:15, 사용자 지시)
- 상단 바 왼쪽에 **Show** 체크박스(`checkmark.square`), 가운데 슬롯 이름, 오른쪽에 Cancel·Save. 체크 해제 시 즉시 카메라의 오버레이 슬롯을 끔(`overlayGridSlot = nil`), 체크 시 해당 슬롯 활성. Cancel해도 체크 상태가 유지되고, Save는 체크가 켜져 있을 때만 슬롯을 활성화한다(종전엔 Save가 항상 활성화).
- 진입 시 체크 기본값 켜짐(새 슬롯·활성 슬롯 편집 모두). 빌드 `bft-b29.log`.

## OVLEDIT1029 — 그리기 후 손을 떼면 Edit 모드로 (미커밋, 2026-10-30 00:05, 사용자 지시)
- `commitLivePath`에서 경로를 추가한 뒤 `tool = .edit`. Draw·도형 모두 적용(손을 뗀 다음 터치는 방금 그린 경로의 핸들/이동 조작). 다시 그리려면 Draw/Shape를 누른다. 빌드 `bft-b28.log`.

## OVLMENU1029C / OVLADD1029B / OVLCIR1029B / HZLIVE1029 — 편집기 3차 + 수평 라벨 실시간 (미커밋, 2026-10-29 23:50, 사용자 지시)
- **닫기(선 잇기) 아이콘 복귀**: 윗줄 점+ 옆에 `link.circle` 토글 다시 추가(사용자 요청 번복).
- **핸들 연속 추가가 안 되던 원인**: 자유곡선은 점이 6개를 넘으면 다시 6개로 핸들을 솎아 내서, 점을 하나 추가하면(7점) 방금 넣은 점이 핸들에서 빠지고 선택이 깨졌다. 수정: 24점 이하 자유곡선은 **모든 점이 핸들**(편집된 경로), 25점 이상만 옛 촘촘한 스트로크로 보고 솎음(`OverlayHandleDrag.densePointThreshold`, `decimatedIndices`). 24pt 최소 간격 한계는 유지. 테스트 보강(7점·24점 모두 핸들).
- **원형 인식 추가 완화**: 순서를 바꿔 **뾰족한 모서리(≥55°) 3·4개면 삼각형·사각형 먼저** 판정하고, 그 뒤 타원 판정을 넓힘(std/mean 0.10→0.18, 최대 편차 0.30→0.42, 끝점 간격 34→40%). 정지 판정도 0.5초·6pt → **0.4초·10pt**(손가락 미세 흔들림 허용).
- **Leveled output 라벨이 실시간으로 안 바뀌던 원인**: `CameraLevelMonitor.gravityRollRadians`가 @Published가 아니고 카메라 화면이 모니터를 구독하지 않아, 수평계 색 단계가 바뀔 때만 다시 그려졌다. 수정: 0.5° 단위로 양자화한 `quantizedRollRadians`를 발행하고, 카메라 화면이 사진 모드+수평 ON일 때만 그 값으로 재렌더(`levelRollTick`). 상단 라벨·상태 줄·크롭 박스 모두 기울기 따라 갱신.
- 사진 모드 해상도 행은 수평 ON일 때 **잘린 고정 크기만** 표시(화살표 제거, 사용자 지시); 비디오 행은 `원래 → 잘린 크기` 유지.
- 테스트: CameraOverlayKit 23/0. 빌드 `bft-b27.log` BUILD SUCCEEDED, iPhone 11 Pro 설치(23:58, 사진 모드 실행). 실기기 손 확인 대기.

## HZFIX1029 — 수평 보정 고정 각도: 사진 Auto/고정 해상도, 비디오 고정 크롭, 메뉴에 줄어든 해상도 표시 (미커밋, 2026-10-29 23:20, 사용자 지시 1‑D·2‑A·3‑B·4‑A)
- 결정: 기준 각도를 메뉴에서 선택(±10/15/20/30°, 기본 15°), 고정 출력은 잘라낸 크기 그대로 저장(업스케일 없음), 인물 모드 제외(사진만), 비디오도 같은 각도. 기준 각도를 넘기면: 사진은 더 잘라냄(수평 유지), 비디오는 출력 크기를 못 바꾸므로 **프레임을 확대**(zoom)해 모서리를 가림.
- 수학(`CameraCore/HorizonLeveling`): `outputCropRect/outputDimensions/level`에 `fixedCropRadians` 추가 — 크롭 각도 = max(실제 roll, 고정 각도). `HorizonFixedCropAngle` 열거(10/15/20/30, `outputDimensions(width:height:)`). 테스트 `HorizonFixedCropAngleTests` 3개(4:3 4032×3024 ±15° → 3076×2308, 모든 기울기 동일; 초과 시 더 작아짐; nil이면 종전과 동일).
- 비디오(`HorizonLockAngleFilter`): `fixedCropMaximumDegrees` 주입(기본 nil=모드 기본 90°). 크롭 스케일은 고정 각도로, `HorizonLockTransform.zoom = max(1, boundingScale(roll)/cropScale)`를 affine·샘플링 영역·Metal 셰이더(cos/sin ÷ zoom)에 적용. 출력 크기(writer)는 불변. 테스트 `HorizonLockFixedAngleZoomTests` 2개(16:9 ±15° → 1346×756 고정, 초과 시 zoom>1, 확대된 역변환이 출력 네 모서리를 소스 안에 둠).
- 설정: `horizonFixedCropAngle`(키 `camera.horizon.fixedCropAngle`), `photoResolutionAutomatic`(키 `camera.photo.resolutionAutomatic`). `photoFixedCropRadians` = 사진 모드·수평 ON·Auto 아님일 때 고정 각도.
- 사진 저장(`CameraCaptureService.horizonLevelledPhotoResult`): `fixedCropRadians: settings.photoFixedCropRadians` 전달, 메타데이터 `shotguideHorizonFixedCropDegrees`. Auto는 포맷의 최대 raster를 요청(`selectedPhotoDimensions`).
- 센서 메뉴(`ShotGuideCameraView.sensorMenu`): 사진 모드 해상도 목록 맨 위 **Auto**(수평 ON이면 "Auto · size follows tilt"), 수평 ON이면 각 해상도 행이 `원래 → 잘린 크기`로 표시(사진 고정·비디오), 목록 끝에 **Leveling ±10/15/20/30°** 행(현재 값 ✓). 상태 줄·크롭 박스·미리보기 오버레이(`photoCaptureCropSize`, `photoCaptureBox`, `PhotoHorizonCropOverlay`)는 고정 크롭이면 기울기와 무관하게 같은 크기, Auto면 실시간. 멀티카메라 수평 출력 크기도 선택 각도 사용.
- 빌드 `bft-b24.log` BUILD SUCCEEDED(패키지 테스트: HorizonLock·Leveling·FixedAngle 31개 통과), iPhone 11 Pro 설치(23:30). 미검증(러너 없이 사진 캡처·수평 ON을 자동화할 수 없음 — `resetHorizonForLaunch`가 런치 시 수평을 끔): 실기기 사진 저장 크기(고정/Auto), 비디오 녹화 파일 크기·초과 각도 확대 화질, 메뉴 표시. 사용자 손 확인 필요.

## OVLMENU1029B / OVLHND1029 / OVLCIR1029 — 오버레이 편집 메뉴 2차 (미커밋, 2026-10-29 22:20, 사용자 지시 7건 + 제안 2건 채택)
- **메뉴 2줄, 하단 메인 메뉴 자리**: 편집 중에는 `CameraControlsView` 캡처 블록(모드 선택·셔터·하단 바)을 숨기고(`hidesLensStrip`가 투명·비활성 처리, 레이아웃은 유지) 그 자리에 편집기 2줄을 둔다(하단 = 셔터 줄 하단). 윗줄(그리드 선택 시만): 색 ● · 굵기 값 · 선 종류 · 점+. 아랫줄: Edit(화살표 `cursorarrow`) · Draw · Shape · Undo · Redo · 휴지통 — 6개가 폭을 균등 분할해 버튼이 커짐. 닫기(경로 닫기) 버튼 삭제(사용자: 없어도 됨).
- **굵기**: −/+ 삭제, 값을 누르면 슬라이더(0.5~12, 0.5 단위).
- **색**: 왼쪽 컬러휠 삭제. ● 탭=6색 순환, **길게 누르면 컬러휠 팝오버**(`presentationCompactAdaptation(.popover)`).
- **휴지통**: 핸들이 선택돼 있으면 핸들 삭제, 아니면 그리드 삭제. **길게 누르면 항상 그리드 전체 삭제**(햅틱). 별도 점− 버튼 삭제.
- **점+**: 윗줄 선 종류 버튼 옆으로 이동(선택된 핸들 기준 긴 구간 중앙, OVLADD1029 규칙 유지).
- **핸들 수**: 자유곡선 핸들 12→**6**(`OverlayHandleDrag.freehandHandleCount`); 직선화도 6점 유지. 테스트 5개 갱신·통과(CameraOverlayKit 23/0).
- **원형 인식**: 닫힘 판정 끝점 간격 길이의 20%→34%, 둥근 정도 허용 std/mean 0.08→0.10·최대 편차 0.22→0.30(정사각형 corner 분산 ≈0.11이라 사각형은 여전히 구분). 인식 순간 `UIImpactFeedbackGenerator(.medium)` 햅틱.
- UI 테스트: 스타일 행 흐름을 새 컨트롤(굵기 슬라이더·닫기 없음)에 맞춰 수정(정규식 기대값 `White|<w>|Dashed|Open`). 빌드 `bft-b22.log` BUILD SUCCEEDED, iPhone 11 Pro 설치(22:05).
- 실기기 영상 확인(`ovl-editor5-1029-220712.xcresult`, 22:07): 하단 메인 메뉴 자리에 편집기 2줄(윗줄 ● · 1.5 · 선 종류 · ⊕, 아랫줄 Edit 화살표 · Draw · Line · Undo · Redo · 휴지통)이 표시되고 셔터·모드 줄은 숨겨짐; 스트로크가 **핸들 6개** 직선 구간으로 저장·선택됨. 테스트 자체는 러너의 느린 드래그가 10초 대기를 넘겨 1차 단언(6437행)에서 실패 — 앱 동작 문제 아님(프레임 33~43초에 경로 1개·선택 상태 확인). 휴지통 길게 누르기·색 길게 누르기·원형 인식·햅틱은 사용자 손으로 확인 필요(미검증).

## TF115 — TestFlight 1.0.3(115) 업로드·검증 완료 (2026-10-29 22:00)
- 커밋 `7ed201a`(편집기 개선·위치 정렬·패널 z‑order·기본 4K+FHD) 푸시 후 `./Scripts/testflight_release.sh --check` 13/13 PASS → `./Scripts/testflight_release.sh`: 빌드 114→115, `UPLOAD SUCCEEDED`, Delivery UUID `ea71c1b1-8804-4c7f-8d3f-c090c564093f`, ASC `115 VALID ea71c1b1-8804-4c7f-8d3f-c090c564093f`, `BOKKI CAM Internal` 그룹 빌드 목록에 115 노출. 네 조건 모두 확인. 영수증 `build/testflight/20261029T125202Z/verification.json`.
- 미검증: iPhone 18 Pro Max 실기기(오늘 UI 변경·포트레이트 미리보기·Speaker/Split 재실행).

## MCRES1029D — iPhone 11급 멀티카메라 Automatic 기본값: 후면 4K30 + 전면 FHD30 (미커밋, 2026-10-29 21:50, 사용자 선택 B)
- 사용자 결정: MCRES1029U 표를 보고 "후면 4K + 전면 FHD를 기본으로, 4K+4K 등 전체 선택은 가능". 캡은 종전처럼 **Automatic인 쪽에만** 적용되고 센서 메뉴의 명시 선택(4K+4K 포함)은 그대로 통과.
- 변경: `MultiCameraAutomaticResolutionPolicy.automaticLimits(machineIdentifier:)` → `AutomaticLimits(back: 3840×2160@30, front: 1920×1080@30)`(iPhone12,x 이하), `MultiCamCaptureService.applyingAutomaticResolutionLimit`이 면별 한도를 적용. 진단 이벤트 `multicam_automatic_resolution_capped.limit`가 `back=3840x2160@30,front=1920x1080@30` 형식으로 바뀜. 공유 해상도는 손대지 않음(양쪽 면 값이 명시되므로).
- 테스트: `MultiCameraAutomaticResolutionPolicyTests` 3개 통과. 빌드 `bft-b21.log` BUILD SUCCEEDED. **실기기 확인(21:52, iPhone 11 Pro USB, 설치 후 `-ShotGuideInitialMode dualCapture` 직접 실행, 설정 Automatic)**: `multicam_automatic_resolution_capped{machine=iPhone12,3, limit=back=3840x2160@30,front=1920x1080@30, sides=front,back}` → `multicam_video_configuration_applied` 후면 `format-42-3840x2160-30.0`, 전면 `format-24-1920x1080-30.0`, 30fps 양쪽, fallback 없음, requested=automatic. **적용 확인.** 녹화 소크(10회)는 MCRES1029U의 4K+FHD 2차 10/10이 같은 포맷으로 통과한 결과를 근거로 함.

## OVLZ1029 — 설정 패널이 열린 채 오버레이 편집기를 열면 패널이 편집기 위에 떠서 그리기가 먹히지 않음 (미커밋, 2026-10-29 21:40)
- 발견: iPhone 11 Pro에서 오버레이 편집기 UI 테스트 2개(`testOverlayGridSlotEditorPersistsPreviewOnlyDocument`, `testOverlayGridPhotoPersists…`)가 "스트로크 후 경로 0개"로 실패. xcresult 영상: 테스트 런치 인자 `-ShotGuideControlsExpanded`로 열린 설정 패널(zIndex 10)이 편집기(zIndex 9) 위에 그려져 드래그가 패널의 Codec 메뉴를 열었다. 사용자 탭 경로는 편집기 진입 시 패널을 닫아(`controlsExpanded = false`) 증상이 없었고, 이 zIndex 규칙은 10‑10 이전부터 있었음(오늘 변경과 무관).
- 수정: 오버레이 편집 중에는 컨트롤 표면 zIndex를 10으로 올리지 않음(`controlsExpanded && editingOverlayGridSlot == nil`). 패널은 편집기 뒤에 남았다가 편집 종료 후 다시 보임(테스트가 기대하는 흐름). 검증: 재빌드 후 같은 2개 테스트 재실행(아래 결과).
- 재실행 결과(실기기, 4회): 수정 후 **그리기·점 끌기·스타일·저장 단계는 통과**(영상: 스트로크가 보이는 사각형 안에 그려지고 저장 후 같은 자리에 표시됨 — OVLFIT1029 실기기 확인). 남은 실패 2건은 저장 이후 단계: ① 편집기 테스트 6534행 미리보기 값 `"1 custom overlay paths"` 불일치(같은 identifier의 미리보기 요소가 2개라 `firstMatch`가 값 없는 쪽을 잡는 것으로 보임, 미확정), ② 사진 테스트 6823행 그리드 버튼 탭 후 설정 패널이 닫혀(`panel=false`) 토글을 못 찾음. 두 기대값 모두 과거 시뮬레이터 기준이며(한국어 문자열은 016059e 영어 전환 이후 한 번도 맞을 수 없었음) 실기기에서 통과한 기록이 없다 → 앱 버그 증거 아님, 테스트 정비 과제로 남김. 추가 변경: 테스트가 기대 좌표를 `editor.visibleRect` readback으로 계산하도록 수정, 한국어 기대 문자열 영어로 수정, 실패 메시지에 실제 값 출력.
- 참고: `testOVRSHAPE71…`는 실기기에서 `XCTSkip`(시뮬레이터 전용)이라 Shape 메뉴 테스트 수정은 실기기로 검증 불가.

## MCRES1029U — iPhone 11 Pro USB 재측정: 4K+FHD 10테이크 7/10, 실패 3건은 전부 오디오 (2026-10-29 21:05, 진행 중)
- 환경: 20:30 USB(`wired`) 연결. Wi‑Fi 단일 테이크 루프(A/B/C, 유효 5테이크: 4K+4K ×3 드롭 0/5/0·거부 0, FHD+FHD ×1 드롭 0; 기기 열 `serious`로 테이크당 5분 이상)는 중지하고 러너 소크로 전환. 러너는 **USB에서도 6회 중 5회 초기화 실패**("Timed out while enabling automation mode") — 재시도 덕에 4K+FHD 1회만 완주, 4K+4K는 4회 모두 실패. 21:05 재실행 중(`usb2-stages.txt`).
- 4K+FHD(`res-4k-fhd-usb-1029-203022-2`, 간격 60초, 10초 테이크, 열 `nominal` 유지): **7/10**. 포맷 `3840x2160@30 + 1920x1080@30` 확인. **비디오: 허용 드롭 35, 거부 0** — 0.5초 규칙 아래서 비디오는 한 번도 실패하지 않음.
  - 실패 3건은 모두 **오디오**: cycle 3 `multicam_required_audio_start_failed`(후면 마이크 경로의 첫 샘플이 750ms 안에 안 옴 → "required multi-camera audio input is not ready"), cycle 4·9 "Bottom microphone WAV does not match the video duration"(허용 0.35초) — cycle 4는 오디오 끝이 비디오보다 0.36~0.84초 짧음(gap 이벤트 없이 끝이 잘림), cycle 9는 전면 마이크 경로에 0.53·0.48·0.14·0.02초 **입력 공백 4회**(합 1.17초), Bottom 스템 13.41초 vs 비디오 14.97초. 통과한 7건은 오디오/비디오 끝 차이 ≤ 30ms.
  - 비교: 오전 FHD+FHD 10/10(오디오 끝 차이 ≤ 30ms, 공백 0)·오전 4K+4K 9/10(실패 1은 비디오 스톨)에서는 오디오 이벤트 0. 즉 오늘 밤 4K+FHD는 **마이크 입력 버퍼가 끊기는 새 유형**이며, 구성(4K 인코딩 + WAV 스템 3개) 때문인지 환경(USB 충전 중·간격 60초) 때문인지는 같은 조건의 4K+4K 재실행 결과가 있어야 가른다.
- **재실행(21:00–21:23, `run=1029-205810`, 러너 1회에 초기화 성공)**:
  - 4K+4K(`res-4k-4k-usb2`): **4/10**. 비디오 거부 2건(후면 1.30초, 전면 1.30초 `input_not_ready` — 0.5초 한도 초과), 오디오 시작 실패 3건(후면 마이크 첫 샘플 750ms 초과), Bottom WAV 길이 불일치 1건. 허용 드롭 30. 열 nominal/fair.
  - 4K+FHD(`res-4k-fhd-usb2`): **10/10**. 허용 드롭 48, 거부 0, 오디오 이벤트 0 — 열 상태가 대부분 `serious`였는데도 통과.

| 조합(iPhone 11 Pro, Speaker, 10초 테이크) | 간격 | 결과 | 비디오 거부 | 오디오 실패 |
|---|---|---|---|---|
| FHD+FHD 30 (오전) | 300초 | **10/10** | 0 | 0 |
| 4K+FHD 30 (1차, 20:38) | 60초 | 7/10 | 0 | 3 |
| 4K+FHD 30 (2차, 21:12) | 60초 | **10/10** | 0 | 0 |
| 4K+4K 30 (오전) | 300초 | 9/10 | 1 (0.27초, 당시 한도 0.25초) | 0 |
| 4K+4K 30 (21:00) | 60초 | **4/10** | 2 (각 1.3초) | 4 |

- 결론: iPhone 11 Pro에서 4K+4K는 연속 촬영(60초 간격)에서 무너진다(비디오 1.3초 스톨 + 마이크 시작 실패). 4K+FHD는 17/20으로 경계선, FHD+FHD만 안정. **기본값 FHD+FHD 30 캡 유지(현재 코드) 권장**; 4K는 센서 메뉴에서 명시 선택 시 그대로 허용됨(캡은 Automatic에만 적용). 사용자 결정 대기.
- 로그: `build/validation/OVNT1029-ip11/res-4k-fhd-usb-1029-203022-2.{log,xcresult}`, `-camera-latest.jsonl`, `summary.txt`.

## OVLMENU1029 — 오버레이 편집 메뉴 개선(사용자 선택 C: 전부) (미커밋, 2026-10-29 20:40)
- 사용자가 고른 6개 항목을 모두 반영. 도구 행이 13개(가로 스크롤, Undo·삭제·점±는 밀어야 보임)에서 **7~9개(한 줄)**로 줄었다.
  1. **도구 통합**: Select·Point·Move → **Edit** 하나(핸들 드래그=점 이동, 경로 탭=선택, 경로 드래그=이동, 빈 곳 탭=선택 해제; 이동은 실제로 움직인 첫 순간에만 undo 기록). Line·Rectangle·Ellipse·Triangle → **Shape** 하나(탭=현재 도형 그리기, 길게 누르면 4종 메뉴; 마지막 선택을 기억). `edit`의 raw 값은 UI 테스트가 쓰는 `select` 유지.
  2. **상황별 표시**: 색·굵기·점선·닫기 행은 경로가 선택됐을 때만, 점 +/−는 점이 선택됐을 때만 표시.
  3. **핸들**: 선택된 경로만 표시(기존과 같음), 점 7→9pt, 터치 반경 28→32pt.
  4. **굵기 슬라이더**: 굵기 값(`1.5`)을 누르면 0.5~12(0.5 단위) 슬라이더 행이 열림. −/+는 유지.
  5. **끌기 스냅·측정**: 핸들을 끌 때 이웃 점 기준으로 0/45/90°·같은 x/y·1/4·1/3·1/2 위치에 스냅하고, 길이·각도 표시가 끌고 있는 구간을 보여줌.
  6. (3에 포함) 터치 영역 확대.
- UI 테스트: `OVRSHAPE71` 흐름을 Shape 메뉴(길게 누르기 → 항목) 방식으로 수정. 호스트 테스트는 아래 결과 참조. 실기기 손맛·배치 확인은 저녁 iPhone 18. 미검증.

## OVLFIT1029 — 그리드가 그릴 때와 저장 후 위치가 다름(아래로 내려감) (미커밋, 2026-10-29 20:20, 사용자 보고)
- 원인: 카메라 화면은 저장된 오버레이를 `CameraFramingOverlay`의 **aspect‑fit 사각형**(예: 9:16 비디오 영역, 화면 중앙 정렬) 안에 정규화 좌표로 그리는데, 편집기는 같은 정규화 좌표를 **전체 화면**에 매핑했다(`visibleAspectRatio` 미전달, 터치→정규화도 전체 화면 기준). 두 사각형의 높이가 다르니 중앙에서 멀수록 세로로 어긋나고, 아래쪽은 아래로 내려간다.
- 수정: `CameraFramingOverlay.visibleRect(aspectRatio:in:)`를 공개 정적 함수로 빼고, 편집기(`OverlayGridEditorView`)가 `visibleAspectRatio`를 받아 ① 오버레이 미리보기 ② 터치→정규화 ③ 정규화→화면(핸들·길이 측정·도형 인식·히트 테스트) 전부를 같은 사각형 기준으로 계산. `ShotGuideCameraView`는 단일 센서 화면일 때 `activeSinglePreviewAspectRatio`를 넘김(멀티카메라·듀얼·멀티포토 화면은 종전처럼 전체 캔버스 — 그 화면들은 오버레이를 다른 위치에 그리므로 별도 확인 필요, 미검증).
- 검증: 빌드 `bft-b16.log`. 실기기: 저녁 iPhone 18 비디오(16:9/자동)와 사진(4:3)에서 그린 자리 = 저장 후 자리 확인 예정. 미검증.

## OVLTOOL1029B / OVLSTR1029 — 오버레이 툴바를 모드 선택 줄 바로 위로, 자유곡선은 점 사이 직선 (미커밋, 2026-10-29 19:50, 사용자 스크린샷·지시)
- **툴바 위치**: 사용자가 빨간 선(모드 선택 줄 `Cinematic · Video · Multi Camera` 바로 위)까지 내려 달라고 함. `toolbarBottomInset`이 줌 바 아래 상태 줄(+30)이 아니라 **모드 선택 줄 상단 − 6pt**에 맞추도록 변경: 줌 바 하단 + 16(스택 간격) + 160(캡처 블록) + `modePickerVerticalOffset(−53)` − `modePickerHeight(48)`. 측정 프레임이 없을 때 기본 inset 184→140.
- **점 사이 직선**: "그리드 점과 점 사이는 직선으로 연결. 지금 점‑점 사이에 꺾이는 부분이 있음." 원인은 자유곡선이 샘플 점을 모두 보관하고 핸들만 12개 남겨, 핸들 사이에 촘촘한 샘플이 꺾임을 만든 것. 수정: 스트로크를 놓는 순간 `OverlayHandleDrag.straightened`로 **핸들 점만 남김**(13점 이상 자유곡선만; 도형·타원은 그대로). 이후 모든 점이 꼭짓점이라 끌기는 그 점만 이동, 빼기는 그 점만 제거(OVLDRG1029·OVLPTS1029의 촘촘한 구간 처리는 예전 문서용으로만 남음). 이전에 저장된 그리드도 편집기에 열 때 같은 규칙으로 직선화.
- **OVLADD1029(사용자 지시)**: "+"는 선택된 핸들 기준으로 **앞·뒤 두 구간 중 긴 쪽의 중앙**에 점을 추가(닫힌 도형은 처음↔끝 구간 포함). 선택된 핸들이 없으면 종전대로 가장 긴 구간. 24pt 최소 간격 한계는 유지.
- 테스트: `OverlayHandleDragTests` 5개 통과(`testOVLSTR1029StraightenedStrokeKeepsOnlyItsHandles` 추가). 앱 빌드 `bft-b14.log`(직선화·툴바) BUILD SUCCEEDED, `bft-b15.log`(+ 변경 포함). 실기기 위치·손맛 확인은 저녁 iPhone 18. 미커밋(다음 커밋에 포함).

## WRAP1029E — 퇴근 전 마무리: 호스트 테스트·코드 리뷰 수정·원인 추적·커밋/TestFlight 준비 (2026-10-29 19:30)
- 호스트 테스트(기기 불필요): `swift test` — ShotGuideCameraKit **166/0 실패**, CameraOverlayKit 4+17(수정 후 18)/0, CameraQualityKit 2+88/0. 로그 `scratchpad/host-tests-1029e.log`. 앱 단위 테스트(`ShotGuideTests`)는 시뮬레이터 없이 실행 불가 → 미실행(SIMRUL1003: 시뮬레이터 생성 안 함).
- 변경분 리뷰(서브에이전트, 전체 diff + 신규 8파일) → 수정 3건, 기능 추가 없음:
  - **OVLDRG1029B(확인된 버그)**: `OverlayHandleDrag`가 닫힌 경로의 처음/끝 점을 항상 같은 이음새로 가정했다. 편집기의 "경로 닫기"로 닫은 자유곡선은 처음/끝 점이 다른 점이라, 첫/마지막 핸들을 끌면 반대쪽 끝 점이 끌린 위치로 순간이동하고 이웃 핸들 선택도 한 칸 건너뛰었다. 수정: 처음/끝 점이 같은 자리(1e‑6)일 때만 이음새로 취급, 아니면 감싼 이웃은 끝 핸들 자체. 테스트 `testOVLDRG1029ClosedStrokeWithDistinctEndsKeepsItsLastPoint` 추가(총 4개 통과).
  - **MCRES1029B 보정 2건(낮은 위험)**: ① 캡이 `front === back`(단일 장치 그래프) 조기 반환 뒤에 적용돼 그 경로는 캡을 못 받았다 → 조기 반환 앞으로 이동. ② 한쪽만 캡될 때 공유 프레임레이트까지 30으로 핀돼 명시 4K 쪽이 자동 프레임레이트 대신 30을 받았다 → 공유 레이트는 양쪽 모두 캡될 때만 핀(캡된 쪽은 측면 레이트로 30).
  - 나머지(PiP originals 콜백 중복, 0.5초 허용 정책, AirPods 단일 카드, 점 삭제 인덱스, 덤프 도구 게이트, 라벨 변경) 문제 없음.
- **MCRES1029C**: 반복 프로브에 면별 해상도 인자 `-ShotGuideUITestRecordingBackResolution/-FrontResolution` 추가(기본은 종전 `-ShotGuideUITestRecordingResolution`). 이유: 프로브가 양면 해상도를 자체 인자로 덮어써서 오전 A/C 시도가 전부 FHD로 녹화됐었다(NO_REPORT 15건의 원인 중 하나).
- **A/B/C 비교(iPhone 11 Pro, Wi‑Fi, 러너 없이 직접 실행) — 진행 중**: 19:22 시도에서 기기 열 상태 `serious`(오전 소크 잔열)로 프로브가 녹화 전 최대 6분 냉각 대기(`coolCamera`)에 들어가 결과가 2분 예산 안에 안 왔다. 19:32부터 테이크 사이 150초 휴식·결과 대기 9분으로 재실행(A 4K+4K / B FHD+FHD / C 4K+FHD × 5라운드, 테이크당 10초 1회). 결과는 이 항목 아래 표로 갱신. 빌드 `/private/tmp/HZBLK92301-device-derived-b`(리뷰 수정 포함, `bft-b13.log` BUILD SUCCEEDED) 설치.
- **프로세스 2개(앱이 두 번 열림)** 추적(읽기 전용): 앱 코드에는 두 번째 인스턴스를 만들거나 옛 프로세스를 살려 둘 경로가 없다 — 백그라운드 모드는 `processing`뿐(오디오 없음), 단일 `WindowGroup`/다중 scene 키 없음, `-ShotGuideUITest*` 인자는 플래그만, 확장(appex)은 다른 실행 파일명. 백그라운드 태스크 3종은 OS 30초 한도. 결론: `devicectl install`이 새 Bundle/Application/<UUID>에 설치할 때 옛 경로의 인스턴스(pid 1032, `A77C752D…`)가 종료되지 않고 남은 **OS/설치 측 잔존**. 19:28 `devicectl device process terminate --pid 1032`로 정리. 저녁 iPhone 18에서는 설치 후 프로세스 목록이 1개인지 확인.
- **AirPods 위젯 "신호 대기"** 추적(읽기 전용, 코드 변경 없음·7‑b 보류 유지): `data_sources` 비어 있음은 무해(라우트 id는 포트 종류로 결정). 가장 유력한 지점은 `CameraCaptureService.ensureBluetoothCapableAudioSession`(약 7980행) — HFP 경로에서 `categoryOptions`가 요청 집합과 정확히 같지 않거나 모드가 `.videoRecording`이면 매 라우트 갱신마다 `setCategory`+`setActive`를 다시 호출(10초에 최대 4회) → HFP 재협상 → 라우트 변경 → 파형 델리게이트 재구성 반복으로 메터에 샘플이 안 들어옴. 확인 방법: 기기 로그 `bluetooth_audio_options_applied` 반복 여부와 `audio_waveform_no_samples`의 `audio_delegate_set/session_interrupted/options/audio_mode`. 차순위: `AudioWaveformMeter.reset()` 뒤 세대 불일치로 버퍼 폐기.
- 디스크: Mac 디스크 가득 참(ENOSPC)으로 18:xx 명령 실행 불가 → 사용자 승인(B)으로 스크래치패드 기기 복사본·`/private/tmp/HZBLK92301-device-derived`(6.3 GB)·`-c`(5.5 GB) 삭제, 여유 46 GB.
- 커밋: `a186b80` (main, 푸시 완료). TestFlight: `./Scripts/testflight_release.sh --check` 13/13 PASS → `./Scripts/testflight_release.sh` → 빌드 113→114, `UPLOAD SUCCEEDED`, Delivery UUID `af24f45a-4eb4-4c4f-8707-cee552a35876`, ASC `processingState=VALID`, `BOKKI CAM Internal` 그룹 빌드 목록에 114 노출(`build/testflight/20261029T103009Z/group-builds.txt`, receipt `verification.json`). 네 조건 모두 확인 → **TestFlight 114 완료**. 빌드 번호 커밋은 아래 별도 커밋. 실기기 미검증 목록은 커밋 메시지와 아래 항목들에 그대로 남김(포트레이트 미리보기 사각형 원인, iPhone 18 UI 변경, Speaker/Split 재실행, 기본 해상도 최종 결정).

## MCBP1029C — 녹화 중 끊김 허용치 0.25s → 0.5s (미커밋, 2026-10-29 12:15, 사용자 지시)
- 근거: iPhone 11 Pro 4K+4K 소크 10회 중 1회가 녹화 중 267ms `input_not_ready` 스톨로 실패(MCSOAK1029). 사용자 결정: 0.5초까지는 끊김을 허용하고 테이크를 살린다.
- 변경: `DualCaptureVideoAppendRejectionPolicy.backPressureGapLimitSeconds = 0.5`(시작 1.5초 허용은 그대로). 0.5초 초과 스톨은 여전히 RVWAP1015A 규칙으로 테이크 실패.
- 영향: 영상에 최대 0.5초 프레임 공백(해당 구간 마지막 프레임 유지)이 남을 수 있음; 오디오는 계속 흐름.
- 테스트: `DualCaptureVideoAppendRejectionPolicyTests` 4개 통과(0.267·0.5 허용, 0.6 거부). 앱 빌드 진행 중. 실기기 소크는 USB 연결 후.

## MCRES1029B — "Automatic" 멀티카메라 해상도를 iPhone 11 세대 이하에서 FHD로 캡 (미커밋, 2026-10-29 11:40, 사용자 선택: FHD+FHD)
- 근거: MCRES1029 — iPhone 11 Pro 4K+4K 9/10(중간 스톨 1회), FHD+FHD 10/10(스톨 0, 시작 드롭 절반). iPhone 18 Pro Max는 4K+4K 드롭 0.
- 정책: `MultiCameraRecordingPolicy/MultiCameraAutomaticResolutionPolicy.automaticLimit(machineIdentifier:)` — `iPhone12,x`(iPhone 11 세대, A13) 이하 번호의 iPhone은 1920×1080 한도, 그 외(iPhone13,x 이상·iPad)는 nil. 테스트 `MultiCameraAutomaticResolutionPolicyTests` 2개 통과.
- 적용: `MultiCamCaptureService.applyVideoConfiguration`에서 협상 전 `applyingAutomaticResolutionLimit` — 요청 해상도가 **Automatic인 쪽만** FHD로 바꾸고(센서 메뉴에서 4K를 명시하면 그대로), 이벤트 `multicam_automatic_resolution_capped{machine,limit,sides}` 기록. `CameraDiagnostics.hardwareModel()`을 내부 공개로 변경.
- 검증(11:42, 러너 없이 직접 실행): Wi‑Fi 러너가 4회 모두 안 떠서 `devicectl install/launch -ShotGuideInitialMode dualCapture`로 iPhone 11 Pro에서 실행 → 로그 `multicam_automatic_resolution_capped{machine=iPhone12,3, sides=front,back, limit=1920x1080}` → `multicam_format_plan_cached` front `format-28-1920x1080-60.0` / back `format-26-1920x1080-60.0`, `multicam_video_configuration_applied` fallback 없음. **캡 적용 확인.** 다만 `multicam_video_configuration_applied`에서 후면 `back_applied_fps=60`(전면 30) — 해상도만 낮추자 자동 프레임레이트가 1080p60을 골랐다(검증된 조합은 1080p30). → 캡에 **30fps 고정**을 추가(`PixelLimit.frameRate=30`, 자동(0)인 쪽만 핀), 이벤트 limit 표기 `1920x1080@30`. 재빌드 후 재확인(11:45, 직접 실행): `multicam_automatic_resolution_capped{limit=1920x1080@30}` → `format-24-1920x1080-30.0` ×2, `front/back_applied_fps=30`, fallback 없음 — **검증된 FHD+FHD 30fps 조합과 동일하게 적용됨.** 녹화 소크(10회)는 USB 연결 후.

## MCRES1029 — iPhone 11 Pro 멀티카메라 해상도 비교 (진행 중, 2026-10-29 10:55)
- 방법: MCSOAK1029 Speaker 10회(5분 간격, 10초 테이크), `MC_BACK_RES`/`MC_FRONT_RES`로 해상도 고정. 기기 로그 창에서 `multicam_video_back_pressure_drop_tolerated`(테이크당 최대 5건만 기록)·`multicam_video_append_rejected` 집계.

| 조합 | 포맷 | 결과 | 허용 드롭(로그) | 거부(테이크 실패) |
|---|---|---|---|---|
| 4K + 4K (07:40–08:35) | format‑42 3840×2160@30 / format‑38 3840×2160@30 | **9/10** | 47 | **1**(녹화 중 267ms 스톨) |
| FHD + FHD (08:40–09:28) | format‑24 1920×1080@30 ×2 | **10/10** | 25 | 0 |
| 4K + FHD | — | 미실행: 08:35 2회 + 10:17 재시도 3회 모두 러너 초기화 실패(Wi‑Fi). 09:28 이후 iPhone 11 Pro는 어떤 단계도 러너를 띄우지 못함 → **USB 재연결 후 저녁에 실행** | | |

- 중간 판단: FHD+FHD는 시작 버스트도 절반 수준이고 중간 스톨이 없었다. 4K+FHD 결과가 나와야 "전면만 FHD" 규칙(2‑B)을 정할 수 있다.
- 환경: Wi‑Fi 전용 연결에서 러너 초기화가 두 번에 한 번꼴로 실패해 PiP/Split 재실행 단계가 건너뛰어짐 → 스크립트 재시도 횟수 1→3회로 상향(이후 시작되는 체인부터 적용).
- 로그: `build/validation/OVNT1029-ip11/res-fhd-fhd-1029-083514-2*.{log,jsonl}`, `mc-speaker-b-1029-074036-1.log`.

## OVLTOOL1029 / OVLPTS1029 — 오버레이 편집 툴바를 줌 바 자리로, 점 빼기는 직선까지 (미커밋, 2026-10-29 10:50)
- **툴바 위치(사용자 스크린샷)**: 편집 중에는 센서 설정이 필요 없으므로 미리보기 위에 떠 있던 스타일 행+도구 행을 하단 줌 바·상태 줄(`Auto · 1x · Checking …`) 자리로 옮김. 구현: `CameraControlsView(hidesLensStrip:)`로 줌 바와 상태 줄을 투명·비활성(레이아웃·프레임 측정은 유지), `OverlayGridEditorView(controlsBand:)`에 측정된 줌 바 프레임(global)을 넘겨 툴바 하단을 상태 줄 아래에 맞춤(세로 모드). 가로 모드는 종전 오른쪽 세로 패널 유지.
- **점 빼기(−)**: 촘촘한 자유곡선에서는 핸들 하나가 구간을 대표하므로, 빼면 양옆 핸들 사이의 샘플 점을 모두 제거해 그 구간이 직선이 된다. 어떤 도형이든 점 2개가 남으면 **열린 직선(`.line`)**으로 바뀌고, 2개 미만이면 경로 삭제(타원은 3개 미만에서 삭제).
- **점 더하기(+)**: 기존 한계 유지 — 새 점이 양옆 이웃과 24pt 미만으로 가까워지면 비활성(`minimumInsertedPointSpacing`). 사용자 요청대로 "지금 한계까지만".
- 검증: 앱 빌드 진행 중. 실기기 배치·손맛 확인은 저녁 iPhone 18.

## OVLDRG1029 — 오버레이(그리드) 편집: 점을 끌면 뾰족하게 튀던 것을 매끄러운 늘어남으로 (미커밋, 2026-10-29 10:30)
- 사용자: 점을 잡고 당기면 그 점만 뾰족하게 튀어나온다. 그 부분만 부드럽게 나오고 양옆 점(핸들)에서 이어지는 선이 늘어나야 한다.
- 원인: 자유곡선(freehand)은 샘플 점을 전부 보관하고 핸들은 약 12개만 노출(`editablePointIndices`, stride). 핸들을 끌면 그 점 하나만 옮기고(`replacePathPoint`) 양옆의 촘촘한 점들은 그대로라 스파이크가 됐다.
- 수정: `CameraOverlayCore.OverlayHandleDrag` 신설 — 핸들 인덱스 계산을 공유하고, 끌린 핸들과 양옆 핸들 사이의 점들을 코사인 감쇠(이웃 핸들에서 0)로 함께 이동. 닫힌 경로는 이음새를 넘어 감싸고 처음/끝 점을 같이 둔다. 사각형·삼각형(점 4개 이하)과 타원(`smoothClosed`, 이미 스플라인)은 종전대로 그 점만 이동.
- 테스트: `OverlayHandleDragTests` 3개 통과(`cd Packages/CameraOverlayKit && swift test --filter OverlayHandleDragTests`). 앱 빌드 진행 중; 실기기 손맛 확인은 저녁.

## PRMEDT1029 — 프롬프터 편집 화면이 카메라 영역까지 전부 덮도록 (미커밋, 2026-10-29 10:05)
- 사용자 스크린샷: Creator 멀티캠(독립 배치)에서 편집 모드에 들어가도 위 카메라 미리보기(PiP 바)와 아래 미리보기 띠가 남고 편집 영역이 가운데 띠만 차지함.
- 원인: `CreatorPromptPresentation.expandsEditor`가 "오버레이 + 단일 센서 + 편집"일 때만 true라, 독립 배치·멀티캠에서는 편집 중에도 카메라 영역이 유지됐다(CRTPOS1006 설계).
- 수정: 편집 중이면 배치·센서 수와 무관하게 true → `CreatorPromptLayoutModifier`가 사용 가능 영역(상단 안전 영역~키보드 위) 전체를 에디터에 준다. 편집 종료 시 카메라 박스 복귀.
- 테스트: `CreatorPromptPresentationTests` 기대값 갱신(패키지 테스트 통과 여부는 아래 실행 결과). 실기기 확인은 저녁 iPhone 18(멀티캠 Creator 편집 진입 시 전체 화면).

## MICBTM1029 — 멀티카메라 마이크 위젯의 "EXT"는 외부 입력이 아니라 하단 내장 마이크 (미커밋, 2026-10-29 09:40)
- 사용자: 멀티카메라 비디오에서 Front·Rear 외에 EXT가 보이는데 외부 마이크를 연결한 적이 없다.
- 원인: 멀티캠 그래프는 내장 마이크 장치의 포트 3개(front/back/unspecified)를 모두 연결하고, 전·후면 카메라에 짝지어지지 않은 세 번째 포트(위치 `unspecified` = Apple 데이터 소스 명칭 **Bottom**)를 역할 `.unused`로 둔 뒤 `waveformLabel`이 그 역할을 MICNAM1003 때부터 "EXT"로 표기했다(로그 `multicam_audio_routes_configured`: `unspecified-0|unspecified|unused`). 이 포트는 여전히 미터링·WAV 스템 녹음된다.
- 수정: `MultiCamCaptureService.waveformLabel`이 역할+소스 위치로 이름을 정함 — `.unused`는 front→"Front", back→"Rear", 그 외(unspecified)→**"Bottom"**. 스템 WAV readback 라벨도 동일. 멀티캠 경로에는 외부 입력 감지가 없으므로 "EXT"는 더 이상 쓰지 않는다(싱글 카메라 위젯의 EXT = 비내장 포트 판정은 그대로).
- 검증: build-for-testing(-b) 진행, 실기기 표시는 저녁 iPhone 18 멀티카메라 비디오 위젯에서 확인 예정. 미검증.
- **MICNAME1029(사용자 지시)**: 내장 마이크는 **Front / Back / Bottom**, 외부 연결은 **Ext**, 에어팟은 AirPods로 통일. "Rear"→"Back"(위젯 라벨·마이크 모드 제목·멀티캠 라벨·시뮬레이터 스냅샷), "EXT"/"AUX"→"Ext". 관련 호스트·UI 테스트 기대값 동일하게 갱신.
- **AIRONE1029(사용자 지시 A)**: 라벨은 "AirPods" 유지. 위젯에서 L/R 배지 제거(earbud는 stereo 미터도 표시 안 함), 에어팟이 라이브 입력이면 **카드 하나만**(iPhone 트랙 카드·카메라 라우트 카드 숨김: `visibleSnapshots`). 실기기 확인은 저녁.
- **AirPods 좌/우 판별**: 불가. iPhone 18 로그 `airpods_route_probe`에서 AirPods Pro 입력(BluetoothHFP)의 `data_sources`가 비어 있고 `selected_source=none` — iOS가 좌/우 중 어느 마이크를 쓰는지 앱에 노출하지 않는다(설정 > 에어팟 > 마이크의 자동/왼쪽/오른쪽만 영향).

## PRVBLR1028B — 인물 미리보기 흐림 어긋남 근본원인: 마스크 extent 무한화 (미커밋, 2026-10-29 09:05)
- 증상(사용자 스크린샷, iPhone 18 전면 인물·Natural): 배경 흐림이 피사체와 어긋나고 좌하단에 선명한 직사각형 영역이 남음. PRVBLR1028(built‑in 정규화 교체)로도 해결되지 않았다.
- Mac 재현: `PortraitPreviewNormalizationTests.testPRVBLR1028BBuiltInNormalizationBlursEveryBackgroundRegion`(768×1024 체커보드 + 원형 피사체). 수정 전 네 모서리 출력이 1.0(과포화)·coverage 0.40. 단계별 추적 결과 `samplingMask`를 만드는 `CIColorMatrix`(bias −9)·`CIColorClamp`(alpha min 1)가 투명한 바깥을 불투명 픽셀로 만들어 **이미지 extent가 무한**이 되고, 그 뒤 `clampedToExtent()`가 아무 일도 하지 않아 Gaussian 블러가 프레임 밖을 0으로 읽는다 → 가장자리에서 coverage가 깎여 `weighted/coverage`가 틀어진다. 깊이 마스크(`CameraMaskCompositor.depthBackgroundMask`)의 bias 행렬+블러도 같은 문제.
- 수정: `PortraitEffectsRenderer.render`의 `mask`·`samplingMask`를 `cropped(to: image.extent)`로 유한 extent로 되돌린 뒤 클램프, `depthBackgroundMask`는 크롭+`clampedToExtent()` 후 블러. Metal 경로(정지 사진)도 같은 samplingMask를 쓰므로 함께 바로잡힘.
- 테스트: `cd Packages/CameraQualityKit && swift test --filter CameraMediaProcessingTests` **88개 0 실패**(신규 1 포함).
- **사용자 지적(09:15)**: 미리보기만 깨지고 사진은 정상. 위 extent 문제는 미리보기·정지 사진이 공유하는 경로라 "미리보기만" 증상을 전부 설명하지 못한다(정직한 기록). 코드 추적: Portrait 미리보기 마스크는 깊이가 아니라 Vision 인물 분할(`vision_person_segmentation`, `normalizedDepth`는 portraitMode에서 nil)이고, 프레임·분석 이미지·마스크의 회전/미러/extent 처리는 일관돼 보였다. 결론은 기기 데이터가 필요 → **PRVDUMP1029**: 런치 인자 `-ShotGuidePortraitPreviewDump`로 인물 미리보기의 입력 프레임·정규화 마스크·출력을 3초마다 PNG로 `Diagnostics/portrait-dump/`에 저장(최대 20세트), 이벤트 `portrait_preview_dump`(extent 기록). 저녁 iPhone 18에서 덤프를 받아 마스크 모양·정렬을 직접 본다.
- **FRPORT1029**(사용자 선택 A): 전면 인물 줌 바가 TrueDepth 기기 프리셋 1/2/4/8을 그대로 보여주던 것을 `LensStripPolicy.presets`에서 1x만 반환하도록 수정. 테스트 `LensStripPolicyTests.testFrontPortraitStripShowsOneXOnly`.
- 미검증: 실기기 미리보기(iPhone 18은 사용자 외출 중, iPhone 11 Pro는 해상도 비교 체인 진행 중) — 저녁에 iPhone 18 전면/후면 인물 Natural·Studio·Contour 미리보기로 확인 예정. 스크린샷의 "직사각형" 모양이 이 원인만으로 전부 설명되는지는 기기에서 봐야 한다.

## OVNT1029R — 밤샘 1차 결과 → 소크 판정·PiP readback·시작 버스트 수정 (미커밋, 2026-10-29 04:40)
- **두 체인 재시작(01:31) 후 결과**(`build/validation/OVNT1029-ip18/summary.txt`, `OVNT1029-ip11/summary.txt`):
  - iPhone 18: Multi Camera PiP 10회·Speaker 10회·Split 10회 모두 **촬영·저장은 성공**했으나 테스트 판정은 0/10(아래 원인). Creator PiP 10회 진행 중 9회 PASS. 체인은 계속 진행(Video→Cinematic→Photo→Portrait→MultiPhoto→점검→Video 30회→조합 스윕 7개).
  - iPhone 11 Pro: Speaker 10회 중 6회 원본 2개 저장(판정은 0/10, 같은 원인), **4회는 `input_not_ready` 거부로 실패**. 그 뒤 모든 단계가 러너 초기화 실패(`Timed out while enabling automation mode`). 원인: `devicectl device info` 기준 iPhone 11 Pro의 Transport가 `localNetwork`(Wi‑Fi) — **USB 연결이 끊긴 상태**라 러너를 띄울 수 없다. 케이블 재연결 필요(코드 문제 아님).
- **판정 오류 1 — Speaker/Equal Split에는 합성본이 없다**: `pipConfiguration`은 레이아웃이 PiP일 때만 만들어지고(`CameraCaptureController` 9432), Speaker/Split은 원래부터 전·후면 원본 2개만 저장한다. 로그에도 `video_originals_saved`만 있고 sidecar/composition 이벤트가 없다. MCSOAK1029 기대값을 PiP=3, Speaker/Split=2(`sensors_saved` 허용), singleSensor/Creator=1로 고쳤다.
- **판정 오류 2 — PiP 완료 readback에 원본 ID 누락(PIPJSON1029B)**: 로그상 PiP 10회 모두 `pip_layout_sidecar_written` → `composition_continued_task_*` → 8초 뒤 `composition_continued_task_completed` → 합성본 저장. 원본 2개도 `video_originals_saved`로 저장됐지만, 합성 완료 뒤 `processPriority`가 `validCompletedReadback` 조기 반환 경로를 타서 `originalsSaved` 콜백이 호출되지 않아 readback의 `originalPhotoLibraryIdentifiers`가 비어 `videos=1`로 집계됐다. 수정: 조기 반환 전에 `completed.originalIdentifiers`로 콜백 호출(`DeferredCaptureProcessing.processPriority`).
- **iPhone 11 Pro 시작 버스트(MCBP1029B)**: 거부 4건 모두 `gap_ms=266.7`, attempts 29–30(테이크 시작 약 1초), 그 전 13–14프레임은 허용됨. 정책을 "간격 ≤0.25s **또는** 세그먼트 시작 ≤1.5s(이전 0.5s, 간격이 있으면 무시됐음)"로 바꿨다. 패키지 테스트 `DualCaptureVideoAppendRejectionPolicyTests` 4/4 통과(`cd ShotGuideCameraKit && swift test --filter DualCaptureVideoAppendRejectionPolicyTests`).
- 스크립트: `XCTESTRUN` 환경변수로 xctestrun 경로를 바꿀 수 있게 함(진행 중인 체인의 DerivedData를 건드리지 않고 새 빌드로 재실행하기 위해). 새 빌드는 `/private/tmp/HZBLK92301-device-derived-b`.
- 재실행 계획: iPhone 18 체인 종료 후 `build/validation/OVNT1029-ip18/mc-rerun-stages.txt`(PiP/Speaker/Split 10@300) 자동 실행. iPhone 11 Pro는 USB 재연결 후 `OVNT1029-ip11/mc-rerun-stages.txt`.
- **iPhone 18 체인 종료(07:49)**: Creator PiP **10/10**, Video **20/20**, Cinematic **10/10**, Photo **30/30**, 조합 스윕 Creator **19/19** 통과. 06:21–07:33 사이 러너 초기화 실패(`Timed out while enabling automation mode`)로 Portrait·MultiPhoto·점검 3개·Video 30회·조합 6개가 실행되지 못함 → `missed-stages.txt`로 멀티카메라 재실행 뒤 자동 재시도 예약. 이 시간대 iPhone 18도 `Transport: localNetwork`로 보였으나 USB에는 열거돼 있었다(환경 불안정, 코드 원인 아님).
- iPhone 11 Pro: 07:40 Wi‑Fi(localNetwork)로 새 빌드 체인 시작, 러너 정상 초기화, Speaker 1회차 PASS(원본 2개).
- 호스트 테스트 전체: `./Scripts/run_host_tests.sh` exit 0, 39개 0 실패(`build/validation/OVNT1029-ip18/host-tests-1029.log`).
- iPhone 18 정리: 구 러너 `com.bokkiyaw.cam.uitests.xctrunner` 제거(사용자 선택 5‑b). 옛 앱 `com.bokkiyaw.cam`(빌드 44)도 설치돼 있음 — "앱 두 개" 실제 원인 후보, 사용자 선택(10‑A)으로 제거 완료(07:55, `devicectl device uninstall app`). 이제 iPhone 18의 `bokkiyaw` 번들 0개.
- 사용자 결정(2‑A): 시작 1.5초 버스트 허용 정책 유지(iPhone 11 Pro 영상 첫 1초에 짧은 끊김 가능, iPhone 18 영향 없음). 1‑A: Speaker/Split은 원본 2개만 저장 유지.
- **새 빌드 재실행 결과(08:36)**: iPhone 18 Multi Camera PiP **10/10 PASS, 매회 영상 3개**(원본 2 + 큐 합성 1) — PIPJSON1029/PIPJSON1029B 실기기 확인. iPhone 11 Pro Speaker 4K+4K **9/10**(1회 녹화 중간 267ms 스톨로 실패, 시작 버스트 20프레임은 모두 허용).
- 08:37 사용자 출근으로 iPhone 18 체인 중단(Speaker/Split 재실행과 건너뛴 12개 단계는 저녁에 이어서). iPhone 11 Pro는 Wi‑Fi로 해상도 비교 체인(`res-stages.txt`: 4K+FHD 10회 → FHD+FHD 10회 → PiP/Split/Creator/Video/Photo/Portrait/MultiPhoto) 계속 진행 중. 해상도 비교를 위해 MCSOAK1029에 `MC_BACK_RES`/`MC_FRONT_RES`(런치 인자 `-camera.video.dual.*.resolution`) 추가, 빌드 `/private/tmp/HZBLK92301-device-derived-c`.
- 미검증: iPhone 18 Speaker/Split 재실행·Portrait·MultiPhoto·점검·Video 30회·조합 6개(저녁 예정), iPhone 11 Pro 해상도 비교 결과(진행 중). 사용자 결정 2‑B(B: 실측 후 좋으면 고비용 기기 전면 FHD 자동 규칙) 대기.

## PIPJSON1029 — PiP 녹화: 원본 2개 + 레이아웃 JSON 저장 후 합성은 큐 작업으로 (미커밋, 2026-10-29)
- 요청: PiP 비디오는 원본 영상을 각각 녹화하고 녹화 중 PiP 위치·크기를 JSON으로 기록해 원본과 함께 폴더에 저장, 두 영상 저장 뒤 JSON 기반으로 별도 인코딩하도록 큐에 넣기.
- 기존 구조: 녹화 중 레이아웃 변경은 이미 `RecordingCompositionSession.layoutSamples`(공통 클럭 기준 `PiPVideoLayoutSample`)로 기록돼 지연 작업 저널 `pipLayoutTimeline`에 들어가고, `DualCapturePiPVideoProcessor`가 그 타임라인으로 합성함. 다만 기본 경로는 실시간 합성(RTPIPH1006, `pip-live.mov`/`pip-realtime-mix.mov`)이고 지연 합성은 효과 사용 시 폴백이었음.
- 변경: ① `PiPRecordingPolicy.composesInRealtime = false` — PiP 테이크는 실시간 합성 요청을 보내지 않음(`realtimePiPRequest: nil`), 원본 2개(back.mov/front.mov)만 기록. ② 정지 시 테이크 폴더에 `pip-layout.json`(`PiPLayoutSidecar`: version, createdAt, mode, commonStartSeconds, originals, 시작 configuration, samples[mediaSeconds+configuration], hudIncluded) 기록 → `pip_layout_sidecar_written` 진단 → 그 뒤 `DeferredCaptureProcessing.enqueue(job)`. 작업 저널의 `pipLayoutTimeline`은 같은 샘플을 담고, 합성은 원본 저장(`video_originals_saved`) 뒤 큐에서 타임라인 기반으로 렌더. 화면 녹화 폴백(`usesScreenCapture`)과 실시간 코드는 유지(opt-in용).
- 테스트: `ShotGuideTests/CameraFeatureModelsTests/testPIPJSON1029LayoutSidecarRoundTrips`(JSON 왕복·샘플 순서·시각별 configuration 조회) — 실기기 실행은 밤샘 뒤. build-for-testing SUCCEEDED(`build/validation/OVNT1029-ip18/bft-pipjson.log`).
- 실기기: 두 기기 밤샘 진행 중이라 즉시 검증 불가. 이 빌드 이후 시작되는 밤샘 Multi Camera PiP/Speaker/Split 단계(저장 영상 3개 확인)가 새 경로(원본 2개 + 큐 합성)를 그대로 검증함. 조합 스윕도 동일.

## MCSOAK1029 / MCBP1029 / OVNT1029 — iPhone 11 Pro 멀티카메라 소크 → 근본원인 수정 → 밤샘 신뢰성 계획 (미커밋, 2026-10-29)
- **MCSOAK1029 테스트 신설**(`ShotGuideUITests/MCSOAK1029Tests/testMultiCamIntervalTakes`): TEST_RUNNER_ 환경변수 MC_MODE(dualCapture/creator/video/cinematic/photo/portrait/multiPhoto), MC_LAYOUT, MC_CYCLES, MC_INTERVAL_SECONDS, MC_TAKE_SECONDS. 매 사이클 셔터 → 저장 완료 readback(비디오: state=completed + processingState completed/sensors_saved + savedToPhotos + 영상 수(Multi Camera 3 = 후면·전면·PiP 합성, 그 외 1); 사진: savedToPhotos 또는 nativeOriginalSavedToPhotos) → 스크린샷·노트, 간격 대기 중 앱 전경 유지 확인.
- **iPhone 11 Pro Multi Camera PiP 1차(구 빌드, `build/validation/MCSOAK1029-ip11/pip.log`)**: 10회 중 확인된 3회 모두 FAIL — "Capture failed: Multi-camera video input failed: input_not_ready. The recording file is kept." 진단: 자동 설정이 전·후면 **모두 4K30** + 실시간 PiP(`video_sink=direct_append_plus_realtime_pip`), 시작 0.4초 내 `multicam_video_append_rejected reason=input_not_ready attempts=13~19 back_pressure_drops=1`, 열 상태 serious. RVWAP1015A 규칙(거부 프레임 1개라도 테이크 실패)이 매번 발동 → 기기에 `*.unfinished` 조각(0.3–1.1MB)만 남음. 사용자가 본 "iPhone 11 멀티카메라 저장 안 됨"의 원인. (10/5 SOAK301005는 FHD30으로 통과했었음.)
- **MCBP1029 수정**: `MultiCameraRecordingPolicy/DualCaptureVideoAppendRejectionPolicy` — `input_not_ready` 거부가 직전 수락 프레임과의 간격 ≤0.25초(또는 첫 수락 전이면 세그먼트 시작 후 ≤0.5초)면 프레임 1개 드롭으로 허용(`multicam_video_back_pressure_drop_tolerated` 기록, 5회까지), 그 이상 간격은 기존대로 테이크 실패. 호스트 테스트 4개 passed. 코디네이터 `DualCaptureRecordingCoordinator` 거부 분기에 적용.
- **미해결(보고)**: iPhone 11 Pro에서 자동 설정이 전·후면 4K30을 고르는 것 자체(열 serious) — 기본값 하향은 사용자 결정.
- **OVNT1029 밤샘 신뢰성**: `Scripts/overnight_reliability.sh <udid> <label> <stages>` — 단계별 MCSOAK 실행, 단계마다 기기 `camera-latest.jsonl` 복사(기기 로그 32MB 회전 대비), `summary.txt` 집계. iPhone 18 단계(`build/validation/OVNT1029-ip18/stages.txt`): MC PiP/Speaker/Split 각 10회@5분, Creator PiP 10@3분, Video 20@2분, Cinematic 10@3분, Photo 30@1분, Portrait 20@1분, MultiPhoto 10@2분, FIX1028CDeviceChecks, 메뉴 전체 점검+복원, Video 30@5분(약 7.5시간). iPhone 11 Pro(`OVNT1029-ip11/stages.txt`, cinematic 제외): 진행 중인 Speaker/Split 소크 뒤 자동 시작(수정 빌드로 MC PiP 재실행 포함). 스모크(iPhone 18): photo/portrait/multiPhoto/video/creator 각 1회 PASS(creator는 합성 1개 저장이 정상이라 기대값 1로 수정).
- **COMBO1029 조합 스윕**(사용자 요청: 사진 모드 해상도·LUT, 비디오 모드·해상도·프레임·비율·LUT·멀티카메라를 하나씩 바꿔가며): `ShotGuideUITests/COMBO1029Tests/testCombinationSweep`, TEST_RUNNER_CB_MODE / CB_TAKE_SECONDS. 기준 촬영 → (멀티카메라/Creator) 레이아웃 옵션 전부 → 센서 메뉴마다 resolution / fps(비디오) / aspect / sensor 옵션 전부 → LUT 피커 옵션 전부(identity 제외) → 기준 복귀 촬영. 옵션마다 1회 촬영·저장 검증(사진: 저장 확인, 비디오: 완료+영상 수), 각 카테고리는 스윕 후 기준값으로 복귀(one-factor-at-a-time). 오케스트레이터에 `combo <name> <mode> <take>` 단계 추가. 밤샘 단계 종료 후 자동 실행 예약: iPhone 18 `OVNT1029-ip18/combo-stages.txt`(photo/portrait/multiPhoto/video/cinematic/dualCapture/creator), iPhone 11 Pro는 cinematic 제외. 기기가 모두 사용 중이라 스모크 없이 큐에 넣음(밤샘 단계 뒤에 실행되므로 실패해도 밤샘 결과에는 영향 없음).
- 로그: `build/validation/MCSOAK1029-ip11/`, `OVNT1029-ip18/`, `OVNT1029-ip11/`.

## MCSAVE1029 / VISKIP1029 / AWSTAT1029 — "멀티카메라 저장 안 됨"·"앱 두 개"·"비디오 마이크 위젯 안 나옴" (미커밋, 2026-10-29)
- **멀티카메라 저장**: iPhone 11 Pro에는 12:06 AM(테스트) 이후 세션·테이크가 없음(홈 화면, 앱 미실행). 실제 촬영은 iPhone 18(세션 396B46AE, 12:14–12:15 AM, dualCapture 38초, 실시간 PiP): `multicam_realtime_pip_finished failure=none` → `video_originals_saved asset_count=2` → `composition_continued_task_completed` — 정상 저장. "저장 실패"로 보인 것은 같은 기기에 쌓인 실패 작업 5건(`deferred-processing.json lastError="The recording has no audio track"`, voiceIsolation=true, 원본에 오디오 트랙 없음)이 수 초마다 재시도되며 오류를 띄운 것. 그 원본들은 Video 간격 1초 저장값으로 인해 무음 타임랩스로 찍힌 제 테스트 테이크(capturedAt 14:01:03Z, 15:04:15Z 등).
- **VISKIP1029 수정**: `DeferredCaptureProcessing` Voice Isolation 단계에서 현재 입력에 오디오 트랙이 없으면 `voice_isolation_skipped_no_audio` 기록 후 단계 생략(원본은 이미 저장됨). 설치 후 큐가 재시도해 7건 skip 기록, 이후 `voice_isolation_failed_original_preserved` 0건, 기기의 `deferred-processing.json` 0개(막힌 작업 모두 해소).
- **"앱이 두 개 열림"**: 앱은 단일 WindowGroup(iPhone 다중 윈도 없음). iPhone 18에 UI 테스트 러너 앱 `ShotGuideUITests-Runner`(com.taption.shotguide.uitests.xctrunner, 그리고 옛 com.bokkiyaw.cam.uitests.xctrunner)가 설치돼 있어 앱 전환기/홈에 BOKKI 앱이 두 개로 보임. 러너가 앱을 띄우는 동안 사용자가 앱을 열면 카메라 세션이 겹침 → 세션 396B46AE에서 `stray_capture_session_stopped trigger=interruption_ended`(FIX1028C 방어 동작) 1회. 러너 삭제는 사용자 결정 대기.
- **비디오 마이크 위젯**: 오늘 iPhone 18 Video 세션 17개 중 시작 시 경로가 AirPods인 세션(9개)은 모두 `audio_waveform_first_sample_ready` 0회(위젯 "waiting for signal" 고정), 내장 마이크로 시작한 세션은 모두 샘플 도착. 사용자 확인: AirPods 해제 시 위젯 표시됨. 원인 후보: iOS 26 `configuresApplicationAudioSessionForBluetoothHighQualityRecording=true`(AirPods 고음질 녹음)에서는 녹화 전 미리듣기 샘플이 오디오 데이터 출력에 오지 않음 — 확정에는 새 진단 필요.
- **AWSTAT1029 진단 추가**: `CameraCaptureService.audioWaveformPipelineFacts()`(오디오 출력 부착/델리게이트/입력 존재, 위젯 경로, 적용 경로, 세션 running/interrupted, AirPods 녹음기, 앱 오디오 세션 소유, BT HQ 플래그, AVAudioSession category/options/inputs/outputs/preferred/channels/rate). 컨트롤러가 위젯 표시 상태(preparing / waiting_for_signal / live:N) 전환마다 `audio_waveform_widget_state`(reason: camera_start_ready / first_sample) 기록, camera_start_ready 4초 후에도 샘플이 없으면 `audio_waveform_no_samples` 1회 기록. iPhone 18 실기기(AirPods 해제 상태) readback: `state=live:1, inputs=MicrophoneBuiltIn:2, applied_route=back, bluetooth_hq_recording=false`. AirPods 연결 상태의 `audio_waveform_no_samples` 수집은 다음 연결 때.
- 실행: build-for-testing SUCCEEDED(`build/validation/MCSAVE1029-ip11/bft.log`, `bft2.log`), `devicectl install/launch`, 로그 `ip18-after.jsonl`, `ip18-awstat.jsonl`, 작업 저널 `job-*.json`, 스크린샷 `ip18-screen-now.png`, `ip18-after.png`.
- 호스트 테스트: `./Scripts/run_host_tests.sh` exit 0, 6개 스위트 0 failures (`build/validation/MCSAVE1029-ip11/host-tests.log`).
- 미검증: Voice Isolation이 켜진 정상(오디오 있는) 테이크의 실기기 회귀, 러너 앱 제거 후 "앱 두 개" 재현 여부.

## AIRPODS1028 — iPhone 18 Pro Max AirPods 녹음 실기기 테스트 → 근본원인 수정 (미커밋, 2026-10-28)
- 요청: "에어팟 녹음 테스트 아이폰18에서". AirPods Pro 연결, 마이크 Auto.
- 1차 실행(`build/validation/AIRPODS1028-ip18/airpods.log`): AIRAUTO1018A 실패 "no audio track", AIRSRC1018A는 통과로 나왔지만 저장 파일이 0.33초 비디오 전용. 원인은 AirPods가 아니라 **기기에 저장된 Video 간격 1초**(`prefs.plist` `camera.timeLapse.interval = 1`): Video 촬영이 무음 타임랩스(`timelapse_recording_finished`)가 되고 `prepareAirPodsRecording`의 `interval == 0` 가드가 조용히 false. 이 상태에서 Voice Isolation이 "The recording has no audio track" 오류를 띄움 — 사용자 폰의 반복 오류와 동일.
- 2차 실행(테스트에 `-camera.timeLapse.interval 0` 고정, `airpods2.log`): 둘 다 실패 "no new Photos video". 진단: `airpods_recording_selected dualRoute AirPods+iPhone` → MultiRoute 카테고리에서 캡처 세션 오디오가 3채널 집계(MicrophoneBuiltIn:2 + BluetoothHFP:1, `session_channels=3`) → 공유 데이터 무비 writer(`writer: horizon_lock`)는 AAC 2채널로 설정(`choice=requested, channels=2`) → `horizon_lock_audio_append_failed -11800/-12780` → 종료 시 `HorizonLockRecorderError` "The operation could not be completed" → 저장 없음. AirPods 테이크(ED739B2D, AirPods+iPhone 각 10.2초 PCM)는 정상 기록됐으나 무비가 없어 버려짐.
- 수정: `SingleCameraAudioPolicy.movieCarriesCaptureAudio(includeAudio:externalRouteActive:)` 신설 — AirPods 녹음기가 오디오를 소유하면 무비 writer는 캡처 오디오를 받지 않음(`includeAudio: false`), 종료 트랙 검증도 오디오를 요구하지 않음(`recordingMovieCarriesCaptureAudio`). 지연 처리 파이프라인은 원래부터 "원본에 오디오 트랙이 없으면 AirPods 테이크로 복원"(A18MIC1005) 설계라 그대로 동작. 호스트 테스트 1개 추가(6/6 passed).
- 3차 실행(`airpods3.log`, `airpods3.xcresult`): AIRAUTO1018A·AIRSRC1018A 모두 passed. 진단: `horizon_lock_recording_finished written_audio_samples=0`(의도), `original_independent_audio_attached sources=AirPods,iPhone video_reencoded=false`, `video_originals_saved`, `airpods_wav_saved`. 첨부 원본 MOV: HEVC 9.8초 + PCM 48kHz 모노 2트랙(AirPods, iPhone). AIRAUTO readback: audio_tracks=2, 길이 4.79s = 비디오 4.79s.
- 4차 재확인(사용자 요청, AirPods Pro 연결 상태, `airpods4.log`/`airpods4.xcresult`): 두 테스트 passed. 세션 2C482B79·4DD8D73F 모두 `airpods_recording_selected dualRoute AirPods+iPhone` → writer 오디오 0(의도) → `original_independent_audio_attached` → `video_originals_saved` → `airpods_wav_saved`, 오류 없음. 저장 MOV: HEVC 9.8초 + PCM 모노 2트랙 9.82초; AIRAUTO readback audio_tracks=2, 4.81s/4.82s.
- 회귀 확인(iPhone 11 Pro, `ip11-regress.log`): 실행 중 AirPods Pro가 iPhone 11 Pro로 자동 전환돼 두 세션 모두 dualRoute 녹음이 됨(의도한 "AirPods 없는 일반 경로"가 아님). 전면 테스트 passed(MovieFileOutput 경로), 후면 테스트는 캡처 무비 readback `audioSamples=0`으로 실패 — AirPods 소유 시 무비가 비디오 전용인 것은 수정의 의도이며 Photos 사본은 `airpods_wav_saved`까지 정상. 일반 경로 회귀는 AirPods 연결 해제 후 재실행 필요.
- 일반 경로 회귀 재시도(`regress-ip18.log`, `regress-ip11.log`, `regress2-ip18.log`): 세 번 모두 실행 중 AirPods Pro가 활성 폰으로 자동 전환돼 `airpods_recording_selected dualRoute`가 됨 → AirPods 없는 경로는 여전히 미확인. AirPods 녹음기는 마이크 모드와 무관하게 Bluetooth 경로 존재만으로 시작(`AirPodsTrackRecorder.shouldDiscoverBluetoothMicrophone`)하므로, AirPods를 케이스에 넣거나 두 폰의 Bluetooth를 꺼야 일반 경로를 탈 수 있음. 첫 iPhone 18 실행은 저장된 간격 1초 때문에 타임랩스로 실패 → 녹화 헬퍼 `assertValidatedVideoSave`에 `-camera.timeLapse.interval 0` 고정(테스트만).
- 미수정(보고): ① iPhone 18에 Video 간격 1초가 저장돼 있어 Video가 무음 타임랩스로 찍힘 — 설정 변경은 사용자 결정. ② 오디오 없는 테이크의 Voice Isolation이 오류로 표시되고 대기열에서 반복 재시도됨(`voice_isolation_failed_original_preserved` 수 초 간격) — 별도 수정 필요.

## TF113-1028 — TestFlight 빌드 113 (2026-10-28)
- 기준 커밋: `88c127c` (시네마틱 센서 목록·센서/줌 싱크·프롬프터 메뉴·편집 화면·Creator 자유 PiP·인물 미리보기 블러·해상도 즉시 반영·시네마틱 조리개/깊이·RGB LUT 아이콘·PiP 아이콘·Multi Photo 센서 스왑).
- 실행: `./Scripts/testflight_release.sh --check` PREFLIGHT PASSED(13) → `./Scripts/testflight_release.sh` (112 → 113, 1.0.3).
- 결과: `UPLOAD SUCCEEDED`, Delivery UUID `5f58f188-adc6-4121-8f3a-7a80ca36f250`, processingState=VALID, `BOKKI CAM Internal` 그룹 목록에 113 노출(`asc.py group-builds` readback: 113/112/111 VALID).
- 로그: `build/validation/FIX26-1028/testflight-113.log`.
- 미검증: 빌드 113 실기기 설치·동작(iPhone 18 Pro Max는 devicectl unavailable).

## AUDREC1028 — iPhone 11 Pro 오디오·인핸스드 녹음 실기기 테스트 + 메뉴 전체 점검 (미커밋, 2026-10-28)
- 메뉴 전체 점검: `MENUWALK1028Tests/testWalkEveryMenu` passed(1866초, 15개 구성) + `testRestoreWalkSideEffects` passed (`build/validation/UIFIX1028D-ip11/walk.log`, `restore.log`). iPhone 11 Pro(망원 2x) 비디오 후면: 줌 바 `0.5 1 2 4 8` 탭마다 유지, 0.5→Ultra Wide, 1→Wide, 2·4·8→2x Telephoto (센서 메뉴↔줌 숫자 싱크 확인). 노트의 `summary=-`는 복원 후 메뉴 식별자가 바뀌어 스크립트가 옛 식별자를 찾은 것(앱의 "—" 아님).
- 녹음 테스트: `ShotGuideUITests/testVideoShutterCapturesValidatedMovieOnRealDevice`(후면), 신규 `testFrontVideoShutterCapturesValidatedMovieOnRealDevice`(전면) 모두 passed (`build/validation/AUDREC1028-ip11/audio5.log`, `audio5.xcresult`). 저장 MOV: Photos 저장, 트랙 readback valid, 오디오 샘플·오디오 트랙 > 0, A/V 시작 차이 ≤ 120ms, 오류 0.
- 인핸스드 녹음(마이크 Auto): 진단(`camera-latest5.jsonl`, build 112, 13:12–13:13Z) — 전면·후면 모두 `enhanced_applied=true`, `enhanced_inputs=back+front`, 극패턴 Stereo, multichannel stereo, 입력 2채널(앞면/뒷면 데이터 소스); 후면 녹화 writer `channels=2, 48000Hz AAC`.
- 테스트 수정: 녹화 헬퍼가 `-ShotGuideControlsExpanded`로 큰 설정 패널을 띄워 셔터를 가렸고, XCUITest가 가려지지 않은 셔터도 not hittable로 보고 → 패널 플래그 제거, 셔터는 중앙 좌표 탭. 앱 코드 변경 없음.
- 관찰: 세션당 `microphone_mode_applied` 6회(시작·경로 갱신·녹화 시작/종료) — 값은 매번 동일(멱등), 문제 증상 없음.
- 미검증: 전면 녹화의 writer 채널 수(해당 경로 이벤트 없음), 저장 파일을 기기에서 꺼내 채널 직접 확인은 안 함, 외부 마이크·AirPods.

## CRTPIP1028 — Creator PiP 화면 밖 이동 + 녹화는 가장자리 (미커밋, 2026-10-28)
- 요청: Creator PiP를 카메라 화면 밖으로 이동(멀티카메라 PiP처럼). 사용자 선택: 녹화에서는 가장 가까운 가장자리에 넣기.
- 변경: `MultiCamFreePiPLayout`(MultiCamPreviewModels) — PiP는 메인 카메라 상자 기준으로 저장하되 상자 밖(상단 바 아래~하단 컨트롤 위 프롬프트 영역)까지 이동·확대 가능. Creator 멀티 PiP에서는 미리보기 뷰가 화면 전체를 쓰고 메인 카메라는 원래 상자에, 두 창 밖의 터치는 아래(프롬프터·컨트롤)로 통과. 독립형 프롬프터일 때 미리보기를 프롬프터 위 레이어로. 녹화(`DualCapturePiPVideoProcessor`)는 기존 `clamped`로 상자 안 가장 가까운 가장자리에 배치. 화면녹화 대체 경로 영역은 메인 상자만.
- 테스트: `ShotGuideTests/CameraFeatureModelsTests/testCRTPIP1028FreePiPMovesOutsideTheBoxAndRecordsAtTheEdge`, `testCRTPIP1028FreePiPPinchKeepsItsCentre` + `testHZLENS0001…` + `CameraChromeLayoutTests` 5개 → iPhone 11 Pro 실기기 8/8 passed (`build/validation/UIFIX1028D-ip11/unit.log`).
- 실기기 스크린샷(iPhone 11 Pro, `devicectl process launch` + `capture screenshot`): `creator.png` — 상단 Prompt 메뉴 없음, 프롬프터 우하단 톱니+연필, PiP 세로 직사각형 아이콘, LUT 아이콘 RGB; `photo.png` — LUT 아이콘 위 빨강·우하 초록·좌하 파랑, 줌 바·"Wide · 1x · Physical" 일치.
- 재시도(사용자 요청 "자동화 다시 시도"): iPhone 11 Pro에서 자동화 모드 정상 시작 → `FIX1028CDeviceChecks` 5/5 passed (`build/validation/UIFIX1028D-ip11/ui3.log`). 첫 드래그는 시작점이 카메라 상자 위라 PiP를 못 잡아 좌표 수정 후 재실행 passed (`ui4.log`). `creator-pip-after.png`: PiP가 카메라 상자 아래 프롬프터 영역까지 이동, 프롬프터 위에 그려지고 영역 하단에서 멈춤.
- 미검증: 녹화 결과의 가장자리 배치(녹화 파일 미확인), iPhone 18 Pro Max(devicectl unavailable), iPad.

## UIFIX1028D — 멀티포토 센서 스왑·프롬프터 메뉴·편집 화면·LUT 아이콘·해상도 즉시 반영·인물 미리보기 블러·시네마틱 조리개/깊이 (미커밋, 2026-10-28)
- **MPSWAP1028 멀티포토 센서 변경**: Custom 레이아웃은 칸 위치를 센서별로 저장해서 순서 교환만으로는 화면이 안 바뀜 → `CameraPreviewCustomization.swapPanes`로 두 센서의 칸(위치·크기·겹침 순서)을 교환. 센서 메뉴 선택과 "Preview position" 교환 모두 적용.
- **PRMMNU1028 프롬프터 메뉴**: 상단 "Prompt" 메뉴 제거 → 프롬프터 우하단 연필 옆에 톱니(설정) 추가. 연필은 메뉴(Edit Prompt / Open Text File). 원인: 파일 열기가 설정 시트를 열고 요청 카운터로 파일 선택기를 띄웠는데, 시트가 새로 만들어질 때 처리 카운터가 0이라 이후 "설정"도 파일 선택기를 다시 띄움. 파일 열기를 `CreatorPromptFileImporter`로 분리, 설정 시트에서 가져오기 버튼·카운터 제거(설정은 설정만). 스크립트가 비어 리더가 없을 때도 같은 톱니·연필이 보임.
- **PRMEDT1028 편집 화면**: 편집 중에는 상단 안전영역부터 키보드 위까지 전체 사용, 레이아웃 색과 무관하게 어두운 배경(#262624)·흰 글자·시스템 17pt. 레이어를 상단 컨트롤 위로. (Claude 앱 전용 서체는 앱에 넣을 수 없어 시스템 서체 사용.)
- **PIPICN1028**: PiP 둥근 마스크 아이콘 → `rectangle.portrait.fill`.
- **LUTRGB1028**: 상단 LUT 아이콘을 위→시계방향 빨강·초록·파랑 원 3개로. 켜짐은 노랑 대신 옅게 채움.
- **RESFIT1028 해상도 변경 시 미리보기**: 사진/인물은 적용된 해상도가 재구성 후에야 들어와 화면을 꽉 채웠다가 4:3으로 줄었음 → 요청한 해상도로 바로 뷰포트 결정. 비디오 경로는 변경 없음.
- **PRVBLR1028 인물 미리보기 블러 위치 어긋남**(Natural/Studio/Contour만, Stage 계열 정상, 저장 사진 정상): 블러 배경을 합성하는 Metal 처리 커널 경로만 미리보기에서 어긋남(Stage는 배경을 대체해 가려짐). 미리보기는 내장 Core Image 필터(Divide + BlendWithMask)로 같은 계산을 하도록 변경, 저장 사진 경로는 그대로. 호스트 테스트 `testBuiltInNormalizationDividesByCoverageAndKeepsOriginalWithoutCoverage`(원점 0·(37,-20)) 추가.
- **CINAPR1028**: 시네마틱에서 장치가 조절 가능한 조리개 범위를 주지 않으면(미지원·고정값) 조리개 버튼 비활성.
- **CINDPT1028 시네마틱 LiDAR 미리보기**: iCloud 로그(build 110) `preview_depth_output_unavailable` — 시네마틱 장치(후면 Wide "Back Camera has no depth sensor", 전면 UW "No depth in the 3840×2160 format")에 깊이 포맷 없음, LiDAR 카메라는 시네마틱 포맷 없음 → 하드웨어상 불가. 깊이 모니터 토글을 시네마틱에서 "unavailable"로 비활성, 오버레이 숨김.
- 실행: `cd Packages/CameraQualityKit && swift test --filter "PortraitBackgroundWeightTests|PortraitEffectsRendererTests"` 14/14 passed; `xcodebuild ... build-for-testing` TEST BUILD SUCCEEDED (`build/validation/FIX26-1028/build36.log`); `./Scripts/run_host_tests.sh` exit 0 (`host-tests-1028d.log`).
- 미검증: 실기기 전부(iPhone 18 Pro Max 연결 끊김, iPad UI 테스트 러너 초기화 실패). Creator PiP 화면 밖 이동은 녹화 결과 처리 방식 결정 대기로 미구현.

## SNSMNU1028A — 시네마틱 센서 목록·"—" 제거·센서 메뉴↔줌 바 싱크·PiP 아이콘 (미커밋, 2026-10-28)
- 요청: ① 시네마틱 전면 Ultra Wide 고정 ② 센서 "—"가 선택된 상태로 보이면 안 됨(모든 모드) ③ 시네마틱 후면은 1x Wide만 가능 → 불가능 센서 목록에서 제거 ④ 센서 메뉴에서 바꾼 렌즈와 하단 배율 숫자·설정 표시 불일치(4x Telephoto 선택 시 1x 강조, "Telephoto · 4x · Limited") ⑤ PiP 모양 버튼을 세로 직사각형으로.
- 근거: iCloud `ShotGuideLogs-20261028-093456.jsonl` `cinematic_device_inventory`(iPhone19,7, build 107–111): 후면 Wide 12개, 후면 UW/Tele/가상 0개; 전면 Ultra Wide 12개, 전면 Wide/TrueDepth 0개.
- 변경:
  - `CameraModesKit/SensorMenuPolicy.swift` 신설: 시네마틱 포맷이 있는 렌즈만 목록(양면), 저장된 시네마틱 렌즈가 불가능하면 교체, 메뉴 선택값은 항상 목록에 있는 렌즈.
  - `ShotGuideCameraView`: 시네마틱 센서 목록에 정책 적용(후면 1x Wide, 전면 Ultra Wide만), 센서 선택 표시를 정책으로 보정(요청 lens → 관측 lens → 첫 렌즈). 센서 메뉴에서 렌즈 선택 시 줌을 그 렌즈의 줌 바 숫자로(`LensStripPolicy.zoom(forLens:)`; 이전엔 시네마틱 외 모두 1로 고정되어 4x Telephoto가 1x로 남음).
  - `CameraCaptureController.pinDefaultLensIfNeeded`·실행 시 점검: 시네마틱 불가능 렌즈가 저장돼 있으면 가능한 렌즈로 교체하고 줌도 맞춤.
  - `CameraDualPreviewLayoutBar`: PiP 둥근 마스크 아이콘 `rectangle.roundedtop.fill` → `rectangle.portrait.fill`.
- 호스트: `cd ShotGuideCameraKit && swift test --filter CameraModesKitTests` 84/84 passed (새 `SensorMenuPolicyTests` 4개, 줌 싱크 테스트 1개).
- 앱 빌드: build-for-testing TEST BUILD SUCCEEDED (`build/validation/FIX26-1028/build32-sensormenu.log`, `build33-pipicon.log`).
- 실기기: iPad UI 테스트 러너가 3회째 "Timed out while enabling automation mode"(`build/validation/SNSMNU1028A/ipad.log`) → 미검증. iPad는 시네마틱 포맷이 없어 ①③ 확인 대상도 아님. iPhone 18 Pro Max 연결 끊김, iPhone 11 Pro 보류.
- 남은 범위: 해상도·FPS 항목의 "—"는 이번에 손대지 않음(선택값이 목록에 없을 때만 발생).

## TF112-1028 — TestFlight 빌드 112 (2026-10-28)
- 기준 커밋: `8091d5b` (a50fcfb 수정 + LIBDEV1028A/B/C 추출 포함).
- 실행: `./Scripts/testflight_release.sh --check` PREFLIGHT PASSED(13) → `./Scripts/testflight_release.sh` (빌드 111 → 112, 1.0.3).
- 결과: `UPLOAD SUCCEEDED`, Delivery UUID `de63f295-183c-4aff-b436-41ff24e7f47e`, processingState=VALID, `BOKKI CAM Internal` 그룹 빌드 목록에 112 노출. 업로드 중 ASC 500 오류 2회(list-builds, GET UPLOAD STATE)는 altool 재시도로 통과.
- readback: `asc.py group --group 6a07ae25-…` → internal=True, build 112 VALID expired=False.
- 로그: `build/validation/FIX26-1028/testflight-112.log`. archive는 스크립트 기본값대로 삭제.
- 미검증: 빌드 112 실기기 설치·동작(iPhone 18 Pro Max·iPhone 11 Pro).

## LIBDEV1028C — 오디오 구성 규칙을 CameraModesKit으로 추출 (미커밋, 2026-10-28)
- 요청: LIBDEV1028B 다음 순위 "B" — 오디오 구성 규칙 추출.
- 변경: `ShotGuideCameraKit/Sources/CameraModesKit/SingleCameraAudioPolicy.swift` 신설(AVFoundation·CoreAudio 없음). 데이터 출력 채널 레이아웃(FOA 아니면 Unknown, FOA면 시네마틱 Stereo·그 외 HOA), 입력 FOA 여부(비디오 아님·AirPods 녹음 아님·지원), 마이크 방향 적용(비디오만), 마이크 경로 갱신(비디오·시네마틱). `CameraCaptureService`의 같은 규칙 5곳(세션 구성 기존/새 입력, 마이크 추가, 경로 갱신·입력 교체, AirPods 반환)은 `audioLayoutTag(for:mode:)`·`applyFirstOrderAmbisonicsIfWanted` 두 어댑터로 정책 호출.
- 동작 보존: 세션 구성 시 기존 입력에 FOA를 거는 경로는 원래 AirPods 녹음 여부를 보지 않았으므로 그대로 둠(`externalRouteActive: false`). AirPods 녹음 중 모드 전환 시 FOA가 다시 켜질 수 있는 잠재 문제 — 수정 여부는 사용자 결정.
- 호스트: `cd ShotGuideCameraKit && swift test --filter CameraModesKitTests` 79/79 passed (새 `SingleCameraAudioPolicyTests` 5개 포함, `build/validation/FIX26-1028/libdev-audio-modeskit-tests.log`).
- 앱 빌드: iPad 대상 build-for-testing TEST BUILD SUCCEEDED (`build/validation/FIX26-1028/build31-audio.log`).
- 실기기: iPhone 11 Pro는 잠김으로 시작 못 함 → 사용자 지시로 나중에. iPad `FIX1028CDeviceChecks` 2회 모두 "Timed out while enabling automation mode"로 테스트 러너 초기화 실패(잠금 아님, `build/validation/LIBDEV1028C/ipad-attempt1.log`, `ipad.log`) → 실기기 회귀 미확인. iPad는 마이크 권한도 없어 오디오 경로 자체는 어차피 확인 불가.

## LIBDEV1028B — 줌 바(프리셋·렌즈 선택) 규칙을 CameraModesKit으로 추출 (미커밋, 2026-10-28)
- 요청: LIBDEV1028A 다음 순위 "B" — 줌 프리셋·렌즈 선택도 같은 방식으로 추출.
- 변경: `ShotGuideCameraKit/Sources/CameraModesKit/LensStripPolicy.swift` 신설(AVFoundation·SwiftUI 없음). 줌 바 숫자(측면 고정 목록, 폴백 병합), 탭한 숫자의 렌즈, 녹화 중 잠기는 숫자, 선택 허용 오차. `CameraControlsView`는 `CameraLens.lensStripLens` 매핑과 숫자 표기만 담당. `CameraZoomPreset.mergingPhysicalLenses`는 정책 호출 래퍼로 남김(기존 앱 테스트 HZLENS0001 유지), 미사용 `stablePresets` 래퍼 제거. 장치별 프리셋 계산(`VideoZoomPolicy`)은 이미 VideoModes 패키지에 있어 변경 없음.
- 호스트: `cd ShotGuideCameraKit && swift test --filter CameraModesKitTests` 74/74 passed (새 `LensStripPolicyTests` 9개 포함).
- 앱 빌드: iPad 대상 build·build-for-testing 성공 (`build/validation/FIX26-1028/build30-lensstrip.log`, `build/validation/LIBDEV1028B-ipad/build-for-testing.log`).
- iPad Pro(iPad14,6) 회귀: `FIX1028CDeviceChecks` 4/4, `MENUWALK1028Tests/testWalkEveryMenu` passed (`build/validation/LIBDEV1028B-ipad/run.log`, `run.xcresult`). 사진·비디오 전/후면 모두 줌 바 `0.5 1 2 4 8`이 탭마다 유지, 0.5→Ultra Wide, 1·2·4·8→Wide(iPad는 망원 없음). 이후 `testRestoreWalkSideEffects`로 설정 원복 passed (`restore.log`).
- 미검증: iPhone 18 Pro Max(망원 4·8배 렌즈 전환, 녹화 중 잠금) 실기기.

## LIBDEV1028A — 장치·렌즈 결정 규칙을 CameraModesKit으로 추출 (미커밋, 2026-10-28)
- 요청: "라이브러리로 알고리즘·코어 동작 묶기" → 추천안 A(버그 줄이기·기기 없는 테스트) 1순위.
- 변경: `ShotGuideCameraKit/Sources/CameraModesKit/SingleCameraDeviceSelectionPolicy.swift` 신설(AVFoundation 없음). 전면 인물 TrueDepth, 후면 인물 LiDAR 가변 조리개, 깊이 모니터 LiDAR(<2배, 비디오는 정확 포맷 필요), 후면 사진 줌별 물리 렌즈, 선택 렌즈, 전/후면 기본 장치 규칙. 앱 `CameraCaptureService.resolveDevice`는 장치 목록·포맷 확인·진단 기록만 담당하는 어댑터로 축소. 2배 경계 재구성 규칙(`CameraCaptureController`)도 같은 정책의 `zoomChangeSwapsDepthMonitorDevice` 사용. 슬로모션·시네마틱은 포맷 인벤토리 의존이라 앱에 유지.
- 호스트: `swift test --filter SingleCameraDeviceSelectionPolicyTests` 14/14 passed, `--filter CameraModesKitTests` 65/65 passed (`build/validation/FIX26-1028/libdev-host-tests.log`, `libdev-modeskit-tests.log`).
- 앱 빌드: iPad 대상 `build-for-testing` TEST BUILD SUCCEEDED (`build28-libdev.log`, `build29-libdev.log`).
- iPad Pro(iPad14,6) 회귀: `FIX1028CDeviceChecks` 4/4 passed (`build/validation/FIX1028C-ipad/run2.log`, `run3.log`). 진단상 추출 전과 동일: 인물 전면 TrueDepth 640x480, 깊이 모니터 사진 1배 LiDAR → 2배·8배 Wide, 비디오 1배 LiDAR.
- 부수 수정: iPad 점검 테스트가 깊이 모니터 설정을 저장해 이후 실행에 남던 문제 → `-ShotGuideUITestNoPreferencePersistence` + 기본 `-camera.depthMonitor NO`. `testRestoreWalkSideEffects`로 iPad 설정 원복(passed).
- 디스크 정리: 공간 부족(132MB)으로 빌드 실패 → 이 프로젝트 재생성 가능 캐시만 삭제(`ShotGuideCameraKit/.build`, DerivedData `BOKKI_CAM-*`·`BOKKI-*`·`ShotGuideCameraKit-*`, 약 17GB). Taption 계열 DerivedData·공유 모듈 캐시·DeviceSupport·검증 증거·시뮬레이터는 보존.
- 미검증: iPhone 18 Pro Max 실기기(연결 끊김).

## FIX1028C — 인물(전면)·2배 줌·시네마틱 튕김·"Camera did not start" 근본원인 (미커밋, 2026-10-28)
- 근거: iCloud `ShotGuideLogs-20261028-092621.jsonl` (build 111 세션 DE8D2A3D, F1625890; build 107/110 세션 B72B8DEC, 425D5AE9, 2D72EB54).
- **2배 줌 무시**: 깊이 모니터 켜짐 → 후면 사진 2배 미만은 LiDAR 깊이 카메라로 대체, 이 장치 줌 상한 1.0 → `camera_zoom_applied requested_display 2.0 → applied 1.0 clamped`. 수정: 2배 경계를 넘는 줌 변경은 장치 재구성(`CameraCaptureController` needsReconfiguration). 8배는 로그상 정상 적용(applied 8.0).
- **시네마틱 튕김**: 전면 시네마틱 진입 후 마이크 경로 갱신이 FOA를 none으로 바꾸고 오디오 출력 태그는 Stereo로 남음 → `session_commit_configuration_exception: Invalid spatialAudioChannelLayoutTag` 후 세션 종료. 수정: 갱신 시 비디오 외 모드는 FOA 유지 + `syncAudioDataOutputLayoutTag()`로 commit 전 태그 동기화.
- **인물 전면 깨짐**: 저장된 Front Ultra Wide 렌즈로 실행(깊이 포맷 비활성 0x0) → Vision 분할 마스크가 정사각 4032x4032 프레임에 반 프레임 어긋남. 수정: 전면 인물은 항상 TrueDepth(`resolveDevice`), 줌 레일·센서 메뉴도 TrueDepth 기준만.
- **Camera did not start(-11800/-12780)**: 현재 세션이 reason 3(다른 클라이언트가 사용 중)으로 중단, 같은 순간 앱 내부 미추적 세션("unknown")이 중단 해제 후 running=true로 재개해 카메라 점유 → 재시도 반복 후 실패. 수정: 미추적 세션 시작/재개 즉시 정지(`stray_capture_session_stopped` 기록), 세션 폐기 시 interrupted 상태도 stopRunning.
- 실행: `xcodebuild ... -destination 'generic/platform=iOS' build-for-testing` → TEST BUILD SUCCEEDED (`build/validation/FIX26-1028/build24.log`), `Scripts/run_host_tests.sh` exit 0, `audit_design_tokens.sh` exit 0.
- **미검증**: iPhone 18 Pro Max가 연결 끊김(unavailable)이라 실기기 확인 안 함. 장치 크래시 리포트도 못 받음.

- **iPad 검증 추가 (iPad Pro 12.9 6세대 iPad14,6, iPadOS 27.0.1, iPhone 호환 모드)**: `xcodebuild test-without-building -only-testing:ShotGuideUITests/FIX1028CDeviceChecks` 4개 모두 passed (`build/validation/FIX1028C-ipad/run.log`, `run.xcresult`, 진단 `camera-latest.jsonl`).
  - 인물 전면: `preview_depth_output_configured device=TrueDepth active_depth=640x480` 확인(수정 전 iPhone 18은 Front Ultra Wide·깊이 0x0).
  - 깊이 모니터 켠 사진 2배: 1배 LiDAR → 2배 탭 시 Wide로 전환되어 `applied_display 2.0`, 다시 1배에서 LiDAR 복귀 확인.
  - 반복 시작 4회(사진/비디오): 오류·중단 0건. 원래 증상(미추적 세션 점유)은 재현되지 않아 `stray_capture_session_stopped`는 기록 없음 → 수정 자체는 iPhone 18에서 재검증 필요.
  - 시네마틱: iPad는 모든 렌즈의 cinematic 포맷 0개라 시작 불가 → 사진으로 폴백(기존 동작). 마이크 권한도 없어 시네마틱 오디오 수정은 검증 불가.

## PORTRAIT1028 — 인물 미리보기 흐림 이상·설정 버튼 겹침·메뉴 자동 점검 (2026-10-28 새벽)
- 요청: 대표님 "인물모드 이상함"(4:3, 전면, Studio), "미리보기가 전체인 경우 카메라 설정이 하단 메뉴랑 겹치지 않게", "시네마 모드 전면/후면 센서 변경 안됨·설정 아이콘 눌러도 안 됨", "앱의 모든 메뉴를 하나씩 다 변경해서 전부 확인", 이후 "난 자러간다. 알아서 다 수정해줘". 기기 `00008160-000E195A1140000A`.
- **수정됨 — 설정 버튼 겹침**: `singleMenuFrameAboveLensStrip`(ShotGuideCameraView). 미리보기가 줌 레일 아래까지 내려가는 경우(16:9 비디오·시네마틱) 설정(슬라이더) 버튼을 레일 위 영역 안에 둔다. 기기 스크린샷 `build/validation/FIX26-1028/head-cinematic-front.png`에서 플립 버튼과 분리 확인. "시네마 모드 센서 변경·설정 아이콘 안 됨"은 이 겹침(설정 버튼이 플립 버튼 위를 덮음)으로 보고 같은 수정으로 처리. 전면/후면은 메뉴가 아니라 플립 버튼으로 바꾸는 구조(메뉴는 현재 면의 렌즈만 나열).
- **원인 확정 못 함 — 인물 미리보기**: 다음을 모두 기기에서 확인했다.
  - 2efba7c(108)·ffca5ed(110)·HEAD 세 빌드 모두 가만히 있으면 정상, 움직이거나 폰을 가로로 돌리면 깨짐 → 특정 커밋 회귀가 아니라 조건 의존.
  - 정지 셀피 프레임으로 기기에서 Vision 분할(default/usesCPUOnly/setComputeDevice(cpu), balanced/accurate) + `PortraitEffectsRenderer` 실행: 마스크 또렷, Studio 결과 정상(`FIX26PortraitChainDeviceTests`, 첨부 `build/validation/FIX26-1028/chain2/`). Metal 커널은 합성 테스트 `FIX26PortraitRendererDeviceTests`도 통과.
  - 실시간 덤프(`-ShotGuidePortraitMaskDump` 또는 `Documents/PortraitDebug/enable` 마커, 4초마다 입력·분석·마스크·출력·drawable·geometry 저장, 120회 상한): 세로로 들었을 때 입력 3024×4032, 마스크 또렷, 출력 정상, drawable 539×718(열 상태 serious로 캐던스 축소), viewBounds 440×587.
  - 깨진 순간(폰 가로, `Native output 4032×3024`)의 화면은 미리보기 영역에 같은 장면이 위아래로 두 번 그려졌고, 그 시각 덤프의 LUT drawable 자체는 정상 세로 이미지였다 → 이상은 LUT 렌더러 안이 아니라 그 위(SwiftUI 배치/표시) 단계. `-ShotGuideUITestPhysicalOrientation landscapeLeft`로 컨트롤러 방향만 강제하면 재현되지 않음(회전 코디네이터 경로가 빠짐). 실제 회전 없이는 재현 불가.
  - 지금 폰에 설치된 빌드(build14)는 마커 파일로 덤프가 켜져 있다. 대표님이 다음에 인물 모드에서 폰을 돌리면 그 순간의 `Documents/PortraitDebug/NNN-{1-oriented,3-mask,5-output,6-drawable,7-geometry}`가 남는다.
- **메뉴 전체 자동 점검(`MENUWALK1028Tests`)**: 모든 모드 → 센서 메뉴 각 카테고리(옵션 하나씩 변경) → 상단 컨트롤 순으로 스크린샷·로그를 남기는 UI 테스트를 추가했다(ShotGuideUITests.swift 끝). 두 번 모두 `Timed out while enabling automation mode`(화면 잠김)로 시작하지 못함. 실행 조건: 폰 잠금 해제 + 화면 켜짐 + 20분간 조작 금지. 명령: `xcodebuild test-without-building -xctestrun ".../ShotGuideUITests_ShotGuideUITests_iphoneos27.1-arm64.xctestrun" -destination 'platform=iOS,id=00008160-000E195A1140000A' -only-testing:ShotGuideUITests/MENUWALK1028Tests`.
- 부수: 어제 밤 "시네마 모드 전환 중 튕김" 신고는 제가 bisect 빌드(108)를 설치·재실행한 시점과 일치하며 기기에 새 크래시 리포트 없음(최신 `ShotGuide-2026-10-28-000713.ips`). iCloud 로그 내보내기도 00:07 이후 없음.
- 기타 관찰(미수정): 인물 전면 readback 스트립이 "Auto · 1x · Checking"으로 남음(렌즈 미고정 설계). `devicectl copy`는 10 MB 한도.
- 근거: `build/validation/FIX26-1028/{portrait-dump/, chain2/, bisect-*.png, head-*.png, menuwalk*.log, build7~14.log}`.

## MENUFIX1028B — Creator 뒤 센서 메뉴·멀티캠 렌즈 목록 (미커밋)
- 변경: Creator 오버레이 프롬프트 위로 멀티캠 센서 버튼 이동(`creatorOverlayMenuLimit`), 멀티캠 pane 렌즈 목록을 같은 면(front/back)으로 제한.
- 실행: `xcodebuild ... build-for-testing` (build23.log) 후 `test-without-building -only-testing:ShotGuideUITests/MENUWALK1028Tests/testInsetSensorMenusOpen`, `testRestoreWalkSideEffects` — iPhone 18 Pro Max 둘 다 passed.
- artifact: `build/validation/FIX26-1028/run-*.log`
- 미해결: 멀티포토 해상도 선택 무시, 인물모드 회전 시 프리뷰 깨짐(실제 회전 덤프 필요).

## FIX26-1028 — 26개 모드별 UI·기본값·크래시 수정 (2026-10-28)
- 요청: 대표님 26개 항목 목록(시네마틱·비디오·사진·인물·멀티카메라·멀티포토·크리에이터 기본값, 더보기 해상도, PiP, 마이크 위젯, 회전 메뉴, 수평고정 크롭, 조명 메뉴, 앨범 삭제, 인물 전환 크래시, 센서 시작 실패). 기기 `00008160-000E195A1140000A`(iPhone19,7, iOS 27.2, USB). DerivedData `/private/tmp/HZBLK92301-device-derived`.
- 대표님 결정: #14 어떤 각도든 모서리 안 잘리게(해상도 고정), #13 멀티포토 세션에 깊이 출력 추가, #26 증상은 "Camera did not start + Retry".

### 수정 (코드)
- **기본 렌즈·해상도 (#1–#4, #6, #9, #10, #15, #20, #21)** `CameraCaptureController`: `defaultPhysicalLensID`/`pinDefaultLensIfNeeded` — 단일 모드 진입·카메라 전환·applySettings·콜드 런치에서 `lensID`가 nil이면 해당 면 1x 와이드를 고정한다(시네마틱은 시네마틱 포맷이 있는 물리 렌즈, 인물 전면은 TrueDepth가 가상 기기라 nil 유지 + 메뉴는 와이드 표시). `applyHighestVideoFormat`/`needsDefaultVideoFormat` — Video 외 영상 모드의 `automatic` 센티널을 최대 포맷으로 해석(시네마틱은 `supportsCinematicVideo`·cinematic fps). `reconcileDualVideoConfiguration` — 멀티카메라·크리에이터의 전면/PiP `automatic`을 협상된 적용 값으로 기록. 시네마틱 `lensID = nil` 강제 제거. 메뉴(`sensorVideoOptions`)는 시네마틱에서 가상 기기의 시네마틱 포맷 전체를 보여주고, 렌즈 선택 시 `zoomFactor = nativeZoomFactor`.
- **더보기 페이지 (#5, #7, #19, #22)** `PhotoResolutionMenuPolicy`에 `.video` 추가(후면 1080×1440·1944×2592·2448×3264, 전면 1080×1440·2316×3088), 사진·인물 후면에 1080×1440 추가. `CaptureVideoResolution.belongsBehindMoreResolutionPage(position:)`.
- **#8 PiP 잘림** `MultiCamPreviewView`: PiP 사각형을 safe area 안쪽 캔버스(`pipCanvas`)에 배치, 팬·핀치도 같은 캔버스. `safeAreaInsetsDidChange`에서 재배치.
- **#11 마이크 위젯** 단일·멀티캠 라벨을 Front / Rear / System / EXT / AirPods로 통일(“(Enhanced)” 접미사 제거).
- **#12, #18 회전 메뉴** 멀티포토·크리에이터에서 숨기고 `sensorRotation`/`dualPaneRotation`/`sensorRotationOverrides`가 Auto를 반환.
- **#13 멀티포토 LiDAR** `MultiPhotoCaptureService`: `depthMonitorEnabled`가 켜지면 backWide 역할을 LiDAR 깊이 카메라로 대체하고 `AVCaptureDepthDataOutput`을 붙인다. 깊이는 `depthDataHandler` → `CameraSensorDriver.ingestDepth`로 같은 모니터 스토어에 들어간다. 이벤트 `depth_output_configured`/`depth_output_unavailable`/`depth_substitute_evaluated`.
- **#14 수평고정** `lock360.fixedCropMaximumDegrees` 30→90(1080p 출력 1094×614→940×528). 사진 레벨링 `outputCropRect`는 전체 롤만큼 크롭(30° 클램프·2° 밴드 제거).
- **#16** 프롬프트 재생 버튼 양옆 간격 8→28pt. **#17** 크리에이터 레이아웃 Speaker·Equal Split 제거, 미리보기 PiP 타일링(CRTDUA1005) 해제, 저장된 Speaker/Equal Split은 PiP로 접음(`enforceCreatorPreviewLayout`), 싱글 화면 폭 맞춤(`fillsBounds: true`).
- **#23 인물 후면→전면 크래시** 원인: 어제 C9가 `updateVideoDataDelegate`를 `beginConfiguration` 블록 안에서 호출했고, 전면 사진의 TrueDepth 재시작(`stopRunning`)이 그 안에서 `NSGenericException`으로 abort(크래시 `ShotGuide-2026-10-28-000704/000713.ips`, 진단 15:07:12 portrait front warm reconfigure). 수정: `videoDataOutputChangeNeedsStoppedSession`로 재시작을 블록 밖으로 뺀 `updateVideoDataDelegateAndPreviewDepthOutputBatched`.
- **#24** 조명 메뉴·버튼에 효과별 아이콘·색(`PortraitLightingEffect.menuSymbol/menuTint`, `CameraTopSelectionMenu.optionSymbol/optionTint`).
- **#25** 앨범 뷰어 툴바 휴지통 + 그리드 길게 누르기 Delete(`PhotoLibraryDeletion.delete`, 시스템 확인창).
- **#26** 원인 2가지: (a) 1.1초 워치독이 정상 콜드 스타트(실측 1.13–1.16초)에서도 “Another app may be using it”을 표시(세션 락으로 상태 읽기 타임아웃 → unavailable). → 2초로 늦추고 중립 문구 `camera.start.reason.slow`. (b) 시작 중 세션 interrupted로 재시도 소진 시 `failed` + Retry가 남음 → `interruptionEndedNotification`에서 자동 `retryCameraStart`(`camera_start_retry_after_interruption`).

### 검증
- 호스트: `ShotGuideCameraKit` 2468건 실패 0, `CameraContracts` 29/0, 디자인 토큰·패키지 경계 감사 통과. 수평고정 테스트는 90° 크롭 기대값으로 갱신.
- 기기 단위: HorizonLock·CameraChromeLayout·CameraFeatureModels·HorizonLockRecorder 327건 중 실패 1(`testPRVCRS1003…`, f0f4a4e 기록된 기존 실패).
- 기기 실행(스크린샷 `build/validation/FIX26-1028/shot-*.png`, 진단 `diag-tail*.jsonl`): 시네마틱 후면 기본 3840×2160@60·전면 2160×3840@30(`video_format_default_selected`), 비디오 전면 Wide·1x 4032×3024·30, 멀티카메라·크리에이터 F/R 3840×2160·30 기록, PiP 창이 상단 스트립 아래로 내려옴, 마이크 라벨 Front/Rear/EXT/System, 세션 churn 14회(모드 전환 6·플립 포함) 크래시 없음, 2초 미만 시작에서 배너 0건, 새 크래시 리포트 0건.
- **주의**: `devicectl copy`는 10 MB까지만 복사한다(진단 파일 18.9 MB). 임시 단위 테스트로 꼬리 5–6 MB를 Documents에 복사해 읽었고 테스트는 되돌렸다.
- 2차 실행(`shot2-*.png`, `diag-tail2/3.jsonl`): 인물 전면이 다시 Front TrueDepth 640×480 깊이를 받음(1차에서는 전면 울트라와이드를 고정해 깊이 0 → 인물 전면은 렌즈 미고정으로 정정). 멀티포토 + 깊이 토글 ON(`-camera.depthMonitor YES -ShotGuideUITestNoPreferencePersistence`): `depth_substitute_evaluated substituted=true`, `depth_output_configured` LiDAR 320×180, `depth_frame_first high`, 화면에 Depth 패널 320×180·high·16 fps 표시(1차 0건은 멀티포토 모드 프로필에 저장된 토글 OFF 때문). 크리에이터 저장 레이아웃 Equal Split → PiP(원형 PiP 표시). 시네마틱 전면 콜드 스타트 2.5초에서 2초 배너가 잠깐 떠 임계를 3초로 올림(재빌드 build6).
### 미검증
- 센서 메뉴 화면 자체(렌즈·해상도·fps 기본값 표시, 더보기 분류), 앨범 삭제, 조명 아이콘, 프롬프트 버튼 간격, 수평고정 모서리, 3초 배너: 육안·수동 확인 필요.
- 시네마틱 전면은 이 기기에서 전면 울트라와이드 기기만 시네마틱 포맷을 가져 readback이 "Ultra Wide · 0.5x"로 나온다(기본 렌즈도 그 렌즈). 대표님 확인 필요.

## DEV18TEST1027 — 아이폰 18 Pro Max USB 실기기 검증 · 액션 모드 크래시 원인 확정 (2026-10-27)
- 요청: 대표님 "아이폰 18 USB 연결함. 나머지 테스트 진행해". 기기 `00008160-000E195A1140000A`(iPhone19,7, iOS 27.2, 유선). 빌드 DerivedData는 `/private/tmp/HZBLK92301-device-derived` 하나만 사용.
- 빌드: `xcodebuild ... build-for-testing`(서명, `-allowProvisioningUpdates`) → `TEST BUILD SUCCEEDED`. 최종 빌드 로그 `build/validation/DEV18TEST1027/build9.log`.
- 호스트: `ShotGuideCameraKit` `swift test` 2465건 합산 실패 0. `audit_design_tokens.sh`, `audit_camera_package_boundaries.sh` 통과.

### 단위 테스트 (기기, `-only-testing:ShotGuideTests`)
- 1차: 865건 중 실패 9건(`build/validation/DEV18TEST1027/unit.log`). 이 중 6건은 `f0f4a4e`에 이미 기록된 기존 실패다(ACTPER1005 VideoAndCreator, ASPECT1020, HFR1020 ×3, PRVCRS1003 Preparing).
- `BubbleLevelHaptics`와 `ACTPER1005 MultiCamera`는 단독 재실행 시 통과(부하 의존 플레이크로 판정).
- `HorizonLockTests.testSTBOF1015A…`: `HZSEIS1024`(d679fb3)로 gyro translation을 다시 켠 뒤 남아 있던 옛 계약이었다. 테스트를 `testHZSEIS1024GyroTranslationShiftsCoreImageAndMetalFrames`로 바꿔 gyro-on 계약으로 맞췄고, `HorizonLockTests` 48/48 통과(`unit-hzseis.log`).

### 제품 수정
1. **액션 모드 녹화 시작 크래시(재현 2/2 → 수정 후 abort 없음)**
   - 원인(기기 진단으로 확정): 액션 모드가 1920x1080 대신 **1920x1440**(`formatUnsupported`, 5→3→1 사다리)으로 떨어졌다. 이 포맷의 movie output이 제공하는 코덱은 `apch, apcn, apcs, apco`(ProRes뿐)였다. HEVC는 목록에 없었다(`movie_codec_unavailable`, `available_codecs`).
   - 그런데 ProRes는 `usesProVideoStorage` 없이 녹화할 수 없어 `NSInvalidArgumentException`이 발생했고, 처리되지 않아 앱이 abort했다(`ShotGuide-2026-10-27-232930.ips`).
   - 수정: (a) `startRecording`의 `movieOutput.startRecording`을 `SGRunCatchingObjCException`으로 감싸 예외를 시작 실패로 바꾸고 `movie_start_exception_caught`에 사유를 남긴다. (b) 요청 코덱(ProRes 제외)이 output에 없으면 시작 전에 `configurationFailed`로 거부하고 `movie_codec_unavailable`을 남긴다. ProRes를 조용히 녹화하지 않는다.
   - 결과: 액션 테스트는 크래시 없이 `state=failed`로 끝난다(`ui-action-r6.xcresult`, 원인 `movie_codec_unavailable`). **액션 모드는 이 포맷에서 여전히 녹화되지 않는다.** 대표님 결정 필요(아래 질문).
2. **미리보기 가로 맞춤(FILLW1027)**: 단일 카메라 미리보기가 viewport를 항상 채운다(`fillsBounds: !fitsCreatorPane`). `CameraSinglePreviewLayout`은 폭을 줄이지 않는다. 스크린샷 `fill-photo.png`에서 0.5x 사진 + SW 조리개 상태가 화면 폭을 채움을 확인했다. 주의: 이 상태의 처리 프레임은 9:16이고 사진은 3024x4032이므로 미리보기 시야가 저장본보다 좁다.
3. **테스트 코드 수정**: `testRECICL1005…` 2건과 `verifyRECICL1005RecordingSequence`에 `@MainActor`를 붙였다. XCUIApplication launch가 메인 스레드를 요구한다.

### UI 테스트 (기기, test-without-building; `build/validation/DEV18TEST1027/ui-summary.tsv`)
- 통과: `testDualCaptureFiveRunPerformanceWhenExplicitlyRequested` (rc=0, 95초).
- 실패(원인별):
  - 화면 잠금 상태 `Timed out while enabling automation mode`: `RECICL1005 ×2`(초기 실행), `CAPMAX0908`, `VID4K60`. 이후 잠금 해제 상태에서 재실행했다.
  - `CAPMAX0908`: `sensor.isHittable` 실패(`shotguide.sensorMenu.backWide`). 알려진 접근성 프레임 오탐(PRVZM1015A 계열).
  - `RECICL1005 VideoShutter`: 1419행 `capture.isHittable` 실패(같은 오탐 계열).
  - `RECICL1005 Cinematic…`: 14297행 "cinematic 모드 버튼 선택 후 mode rail readback이 갱신되지 않았습니다". 원인 미확인.
  - `ACTION2701`: 위 액션 모드 결정 대기(`state=failed`, `movie_codec_unavailable`).
  - `ACTMODE1024`: Horizon Lock이 30초 안에 arm되지 않음(`off`). 폰이 평평하게 놓인 상태(`gravityZ=-1`, `reason=nearFlat`)였으므로 환경 영향이 크다. 재실행 필요.
  - `MPHZN27001`: 같은 원인(`reason=nearFlat`). 재실행 필요.
  - `CNHZN27001`: `off != on`(Horizon 상태), 환경 영향 추정. 재실행 필요.
  - `HZICN9221A`, `LANDCHK281`, `CROPBOX001`, `DualAspect`, `MultiPhoto duplicate-shutter`: 이 세션에서 실패 원문만 확인했고 재실행하지 않았다. `MultiPhoto`의 중복 셔터 차단 실패는 `멀티사진 셔터가 중복 입력을 차단하지 않았습니다`.

### 미수행(이 세션에서 하지 못한 것)
- Horizon UI 테스트 재실행(폰을 세워서), 야간 자동·음성 분리·C10 시작 시간의 기기 증거 수집 — 진단 파일 `camera-latest.jsonl`에는 이번 세션 녹화 시작 로그까지만 있다. `night_scene*`, `voice_isolation`, `low_light_noise_reduction`, C10 commit 시간은 아직 확인하지 않았다.
- 이 기록은 **UI/단위 테스트 통과를 기능 통과로 처리하지 않는다.** 실패한 항목은 실패로 남긴다.

- 참고: 이 기록의 기기 결과는 DEV18TEST1027 자체 빌드 기준이다. 이후 오버레이 세션이 같은 DerivedData로 빌드하고 `ShotGuide.app`(1.0.3/110, 오버레이 포함)을 아이폰 18에 설치했다. 그 빌드는 이 기록에서 검증하지 않았다.

### 근거 경로
- 로그: `build/validation/DEV18TEST1027/{unit.log, unit-hzseis.log, build9.log, ui-*.log, ui-summary.tsv}`
- xcresult: `build/validation/DEV18TEST1027/ui-*.xcresult`, `unit*.xcresult`
- 크래시: `build/validation/DEV18TEST1027/crash/ShotGuide-2026-10-27-232930.ips`
- 진단: `build/validation/DEV18TEST1027/camera-r3.jsonl`, `camera-r6.jsonl`(`movie_codec_unavailable`), `camera-latest.jsonl`
- 스크린샷: `build/validation/DEV18TEST1027/{fill-photo.png, screen-now.png, screen-r6.png}`
- 설정 파일: `build/validation/DEV18TEST1027/prefs.plist`(modeFormats에 ProRes 없음 확인)
- 실행 스크립트(커밋 대상 아님): `build/validation/DEV18TEST1027/run-ui.sh`

## DUOSIM1027 — iPhone Duo 시뮬레이터 사용·폐기 기록 (2026-10-27, SIMRUL1003)
- 용도: 대표님 요청 "iPhone Duo에서 어떻게 보이는지". 기존 기기 `BOKKI-duo`(`CF87138B-6004-4621-BEB8-A8BA40303D9F`, iPhone Duo iPhone19,4, iOS 27.1 runtime은 대표님이 설치)를 부팅만 했다. **새 기기·runtime 생성 없음.**
- 결과:
  - 시뮬레이터 빌드는 처음에 실패했다. 원인은 `PiPScreenCaptureFallback.swift`의 `import ScreenCaptureKit`(iPhoneSimulator SDK에 없음)과 `MTLDrawable.addPresentedHandler`(시뮬레이터 미제공)였다. 둘 다 `#if !targetEnvironment(simulator)`로 감싸 해결했다.
  - 그 뒤 앱 설치·실행(pid 64735)까지 성공했다.
  - **화면 캡처는 4회 모두 검은 화면**(`simctl io screenshot`, 106,123바이트로 동일)이었다. 이 Xcode에는 `Simulator.app`이 없어 창도 열 수 없었다. 원인 미규명.
  - **Duo 화면 확인은 미달성.** 대신 외관·내부 HTML 목업(예시 배치)을 전달했다.
- 폐기(대표님 "정리하기" 선택, 같은 날):
  - `simctl uninstall`(com.taption.shotguide), `simctl shutdown`. `BOKKI-duo`는 기존 기기라 삭제하지 않았다.
  - 기본 DerivedData `BOKKI_CAM-bdroznntfznshnagtzycfnewzioy`(2026-10-24 Xcode 생성, 공용)에서 `*-iphonesimulator` 경로 12개만 삭제했다. 목록은 `/private/tmp/SG2801-devlogs/REVTOP1027/sim-cleanup-paths.txt`.
  - 스크래치 스크린샷도 삭제했다.
  - readback: `BOKKI-duo` Shutdown, `Debug-iphonesimulator` 없음, 앱 컨테이너 없음. 확보 용량 **575,200 KB**.
- 보존: iOS 27.1 runtime(대표님 설치), `BOKKI-duo` 기기, 기기용 DerivedData 산출물.

## LAT6025 — 60fps 비디오 미리보기 1초 지연 규명 (2026-10-25)
- 요청: 대표님 "60fps 비디오에서 미리보기 딜레이 있음. 로그 확인" + `ShotGuideLogs-20261025-201807.jsonl`(2026-10-18~25, 80세션 45,246건, build **104**, iPhone19,7). 지연 세션 `3EC0503A`(20:17 KST).
- **실측**: 같은 세션 안에서 30fps 구간 `staleness_ms` p50 **−33.9ms**(32표본) → 60fps 전환 직후 p50 **−1051.2ms**(51표본). 20:17:38 `−35.4` → 20:17:40 `−1048.4`로 계단. `raw_staleness_ms`와 `staleness_ms`가 1ms 이내 일치하므로 클럭 변환 오차가 아니라 **프레임이 실제로 1.05초 늙은 것**이다.
- **원인은 프리뷰가 아니라 스태빌라이제이션**: 60fps로 바꾸면 포맷이 4032×3024 → 3840×2160으로 이동하며 `stabilization_resolved`가 `off`(`connectionUnsupported`, 30fps 구간) → **`cinematicExtended`(active_mode 3)** 로 해석된다. lookahead 알고리즘이라 지연이 구조적으로 1초대. 전 세션 상관: `active_mode` 0/1 = **−36/−38ms**(33세션), `active_mode` 3 = **−985/−1051ms**(2세션).
- **코드 경로**: `CameraCaptureService.swift:6955-7009` → `VideoStabilizationPolicy.previewDataPreference`(425-439). `carriesRecordingSamples`가 참이면 guard에서 즉시 반환해 녹화용 `cinematicExtended`를 프리뷰에 그대로 준다. 그 값이 참이 되는 이유는 `requiresSharedHighRateMovieData`(354-372)의 `requestedFPS >= 60` — 60fps 이상은 비디오 데이터 출력이 녹화 원본을 겸한다(IP11V1013A).
- **모순**: `nativePreviewPreference`에는 "ACTLAT1006: preview connections must not inherit cinematic lookahead" 보호가 있는데 **데이터 출력 프리뷰는 60fps에서 그 보호를 못 받는다**.
- 부수 (a) **60fps에서 프리뷰는 30fps**: 드라이버 입력 +60/s, 프리뷰 수신 +30/s, `copy_cadence_skipped_frames` +30/s, `processing_fps_cap=30`, `cadence_maximum_fps=30` → 캡처 프레임 절반 폐기. 스태빌라이제이션과 별개 항목.
- 부수 (b) **전환·녹화 freeze**: 60fps 전환 1.27s, 녹화 시작 0.61s, 정지 1.32s. AirPods 연결 상태 녹화 시작은 `airpods_recording_prepare`→`airpods_recording_selected` **4.9s** 프리뷰 정지(`C04903B3`), 기기 회전은 그래프 재생성 **5.96s**(`camera_controller_stop`→`camera_start_ready`).
- 수정 방향 3안: (A) 60fps에서 프리뷰 탭을 네이티브 레이어로 되돌린다(ACTLAT1025가 Action에 내린 결정과 같은 모양, 권고) / (B) 60fps에서 녹화 안정화를 `standard`로 낮춘다 / (C) 현행 유지 + UI 표시. **대표님 지시로 (A) 구현 완료**(커밋 `d8ec21f` + `e739e3f`).
- **구현**: `VideoConnectionStabilizationPreference.usesLookahead`(`cinematicExtended`·`cinematicExtendedEnhanced`만, `.automatic`은 STBAUT1011이 lowLatency/standard로 해소하므로 제외) + 규칙 `previewInheritsRecordingLookahead(sharesHighRateMovieData:requestedFPS:intent:recordingPreference:)`. `ShotGuideCaptureSettings.sharesHighRateMovieData`로 공유 writer 판정을 설정 계층으로 옮겨 캡처 그래프와 프리뷰 정책이 같은 답을 쓰게 했고, `aspectCropRatio` 표는 `VideoFramingGeometry.videoAspectCropRatio(for:)`로 이동. `stabilizedSingleCameraPreviewEnabled`가 lookahead면 false → 프레임 탭이 꺼지고 네이티브 프리뷰 레이어(모드 4)가 그린다. **테이크의 안정화 요청은 불변**.
- **규칙 범위를 60fps로 좁힌 이유(실기기 오탐)**: 1차 구현은 공유 writer 3갈래(60fps·풀센서 12MP·4K 크롭) 전부에 적용했는데, 18 Pro Max 실행에서 `stabilization_preview_tap_suppressed=true` + `stabilization_resolved reason=connectionUnsupported fps=30.0`이 나왔다. 30fps에서는 물려받을 알고리즘이 없어 이득 없이 안정화 프리뷰만 잃는다. 설정 계층이 connection 지원을 볼 수 없어 ladder 최상단만 알기 때문 → `requestedFPS >= 60` 요구.
- **진단 추가**: `preview_frame_delivery_policy`에 `preview_source`(`native_layer`/`data_output`)·`stabilization_preview_tap_suppressed`, `single_preview_stabilization_applied`에 `preview_frames_suppressed_for_lookahead`. 이 필드가 없으면 수정을 로그로 증명할 수 없다.
- **검증**: 유닛 `PreviewLookaheadInheritanceTests` 10 + 기존 안정화/크롭 54 = **64개 0 실패**, generic/platform=iOS·기기(Debug) BUILD SUCCEEDED, 새 필드 실기기 출력 확인. **아이폰 18 Pro Max 실기기 4K60 창 확보**(`d8ec21f`+`e739e3f`+`4478801`): 30fps `resolved=off`/`suppressed=false` → 60fps `resolved=cinematicExtended`(`active_mode=3`)/`suppressed=true`·`preview_source=native_layer`로 전환. 기준 2·4·5 **PASS** — 특히 프리뷰 레이어가 `previewOptimized`(모드 4)를 받아 `active=4`, `state=previewing`(440×782, 3840×2160)로 살아 있음을 확인(검은 화면 아님).
- **기준 1은 지표 무효로 판정 불가**: 탭을 꺼도 `video_delivery_lag`는 계속 발생한다(60fps에서 데이터 출력이 녹화 원본이라 `requiresVideoDataOutput`이 여전히 참). 실측 p50 **−1049.2ms**·112표본·전부 `recording=0` — 이제 이 값은 **녹화 경로의 lookahead**이고 뷰파인더 프레임이 아니다. 뷰파인더 지연은 앱 내부에서 잴 수단이 없어(네이티브 레이어는 AVFoundation이 직접 그림) 외부 촬영·육안 확인이 필요하다. 세션 시작 `thermal_state=serious`.
- **주의**: 탭이 꺼지면 `video_delivery_lag` 이벤트 자체가 발생하지 않는다는 9절 서술은 **틀렸고 10절에서 정정**했다. 남은 위험: LUT·분석 오버레이가 켜지면 프레임 탭이 다시 필요해져 지연 복귀(이번 60fps 구간은 `lut: none`이라 해당 없음).
- 근거: `build/validation/LAT6025/preview-lag-60fps.md`. 미확인: 104 빌드 로그이므로 현재 워킹트리와 동일 동작인지 실기기 재측정 필요, 60fps+Action 조합은 로그에 없음.
- **후속 정정 (`c5cb344`) — fps 게이트는 틀린 대리 지표였다**: 대표님 추가 답 "**30fps도 지연 있음**"이 60fps 전용 설명을 반박했다. 판정해야 할 것은 "데이터 출력이 녹화 소스인가"이고 그 술어는 `sharesHighRateMovieData`인데, fps 조건은 이를 흉내 낸 대리 지표였고 두 번 틀렸다. ①60fps는 공유 writer 3갈래 중 하나일 뿐 — 4K+4:3(대표님 설정)은 writer 크롭 때문에 **fps 무관**하게 공유한다. ②`frameRate == 0`은 "기기 최대" 센티널이라 실제 60fps 테이크를 "60 아님"으로 읽을 수 있었다. → 규칙에서 `requestedFPS`를 제거하고 `sharesHighRateMovieData && usesLookahead(해소된 rung)`만 남겼다. 틀린 규칙을 통과시키던 테스트 2건을 삭제·교체(11건), `VideoModesTests` 60/60 통과.
- **정정 — 액션 모드는 이 수정으로 고쳐지지 않는다**: `requiresStabilizedSingleCameraPreview`가 `guard choice != .action else { return false }`(ACTLAT1025)로 액션을 먼저 배제하므로, 액션 중 `single_enabled`는 **수정 전에도 false**였다. 이 커밋이 실제로 바꾸는 것은 **일반(On) 의도의 30fps 4K 4:3** 경로(12MP 풀센서를 소프트웨어로 복사해 그리면서 정작 해소된 rung은 `.off`라 이득이 없던 경로)다.
- **기기 회수로 확인한 대표님 실제 설정**(`mode-settings.json`): 4:3 / `3840x2160` / `frameRate=120`(포맷 최대값으로 해소) / `action` / LUT `identity` / 분석 오버레이 전부 off → **프리뷰를 소프트웨어로 강제하는 요소는 없다**.
- **이 기기에서 30fps 액션은 안정화가 아예 없다**: 프로브 2회 모두 `resolved=off reason=connectionUnsupported`, 60fps는 `resolved=cinematicExtendedEnhanced`(mode 5). 30fps에 안정화도 탭도 없다면 그 지연은 안정화 파이프라인 밖 → **60fps 지연과 30fps 지연은 같은 원인이 아니다.**
- **다음 수단**: 액션은 탭이 이미 꺼져 있어 소프트웨어 경로를 더 뺄 것이 없다. 남은 것은 데이터 출력이 녹화 소스라는 사실 자체이므로 MovieFileOutput 단독 녹화로의 회귀(`IP11V1013A` 전제가 "탭 존재"였는데 액션엔 탭이 없다)가 후보이나, `SPDOPT1021` Stop 재인코딩·`OISAU1014A` cadence·오디오 라우팅을 함께 되돌려야 해 **실기기 A/B 없이 밀지 않는다**. 뷰파인더 지연은 아직 직접 잰 적이 없다 — 초시계를 띄운 다른 기기를 촬영해 같은 프레임에서 비교하는 1회 측정이 확정 수단.

## IP11BLACK1025 — dualCapture 수용 실패 원인 규명 (2026-10-25)
- 요청: `IP11ALL1025`에서 미확정으로 남긴 dualCapture `Saved movie decode/audio/output PTS validation failed` 조사. 아이폰 11 Pro `00008030-001628201AD2802E`, Debug `1.0.3(44)`.
- **결론: PTS는 정상이었다.** 3자산 전부 `decoded_encoded_output_pts_match=true`, `pts_regressions=0`, 오디오 3/3(150k~153k samples), duration 3.17–3.20s, A/V skew ≤1.7ms. 실패 원인은 **후면 트랙 맨 앞 3프레임(0–100ms)이 순수 검정**이라는 단 하나의 사실이다.
- 프레임 단위 실측(`ffprobe signalstats`, 기기에서 `asset-{0,1,2}.mov` 회수): 후면 idx 0,1,2가 `YAVG=YMAX=16`(전 픽셀 video-range black level) → 어두운 장면이 아니라 **이미지 데이터가 없는 프레임을 기록기가 채운 것**. 3프레임째부터 실제 내용(YMAX 33→111). 전면·믹스는 head부터 실제 내용(YMAX 102/248).
- 기전: `multicam_writer_ready_epoch epoch_seconds=47283.34370811`이 **후면 첫 샘플**(전면보다 31ms 늦음)에 닻을 내린다 → 후면 트랙이 epoch에서 정확히 시작하고 그 첫 샘플이 검정이라 empty edit이 생길 자리가 없다. 전면은 31ms 앞서 도착해 pre-epoch 샘플이 버려지고 1틱 empty edit으로 표현된다(`leading_gap_status=verified`).
- **진단 결함(수정)**: `leading_gap_status`가 "선두 empty edit이 증명된 1프레임으로 설명되는가"와 "트랙에 검정 프레임이 있는가"를 한 값에 섞어, edit segment가 `unavailable`인 트랙을 `invalid`로 보고했고 게이트 메시지는 PTS를 지목했다. 수정: (1) `CameraPerformanceProbe`에서 `noActualBlackFrames` 항 분리 + 신규 필드 `black_frame_status`(`none`/`leading`/`widespread`), `decoded_leading_black_frames`, `decoded_black_frame_positions`, `decoded_darkest_frame_max_luma`. `decoded_actual_black_frames` 모집단은 그대로(계약 불변). (2) `CameraRecordingRepeatProbe`의 8조건 뭉갠 게이트를 `savedMovieRejection(_:duration:writerReadyObservationDelay:)`로 분해해 **거부 사유를 이름으로** 남긴다.
- **판정 강도 불변**: 검정 프레임이 하나라도 있으면 여전히 실패(`black_frame_status == "none"`만 통과). 완화하지 않았다.
- 검증: `TEST BUILD SUCCEEDED` 오류 0, 기기 단위 `RecordingAcceptanceVerdictTests` **7/7 PASS**(`black1025-r1/r2.xcresult`), 실기기 dualCapture **3회 연속 동일 재현** — 매번 후면 0,1,2에 3프레임, `darkLuma=16`. 게이트 메시지가 `Saved movie rejected for <job> [ShotGuide-…-back.mov]: 3 leading black frame(s) at index 0,1,2, darkest sampled max luma 16`로 정확해졌다.
- **제품 결함은 미수정(대표님 결정 대기)**: 매 dualCapture 녹화마다 후면 원본 head 100ms가 검정. 믹스·전면은 깨끗해 공유 산출물엔 영향 없고 원본 후면 클립을 열·편집할 때 보인다. (A) 기록기에서 선두 검정 샘플을 버려 선두 empty edit으로 표현(전면이 이미 쓰는 방식, `MCTIM1015A` 방침과 일치, 상한·진단 필요) vs (B) 수용하고 게이트에 허용 범위 추가. 권고 (A).
- 근거: `build/validation/IP11ALL1025/dualCapture-black-frames.md` + `probe/dualCapture-r{2,3}.json` + `probe/dualCapture-assets/` + `black1025-r{1,2}.log`.
- 미확인: 아이폰 18 Pro Max 동일 증상 여부. 화면이 꺼지면 앱이 즉시 종료돼 프로브가 돌지 않는다(기존 차단 요인).

## DSTALE1025 — 깊이 모니터 stale readback 수정 (2026-10-25)
- 요청: 인계 리스크 #6(`publishUnavailable`이 snapshot을 안 비워 다른 경로에서 stale 패널 재현 가능) 착수. 소스 `ba235f4` + 이번 수정, 아이폰 11 Pro `00008030-001628201AD2802E`.
- **인계 서술 정정**: 시각 패널은 이미 `isStale`(1.5초) 가드가 있어 마지막 수치를 계속 보여주지 않는다(`PortraitDepthMonitor.swift:113`). 실제 결함은 **접근성 값**이었다 — `accessibilityValue`가 `store.snapshot`만 보고 `isStale`을 무시해, 깊이가 끊긴 뒤에도 마지막 `quality/fps`를 계속 보고했다. VERIFY1025의 초광각 거짓 통과와 같은 모양이고, 실기기 검증이 이 값을 판정에 쓰므로 그대로 두면 거짓 통과가 재발한다.
- 수정 2곳: (1) `DepthMonitorStore.publishUnavailable`이 사유가 있을 때 `snapshot = nil`로 마지막 프레임을 버린다(사유가 nil인 "요청 안 함"은 유지). (2) `accessibilityValue`를 `accessibilityReadback` 계산 프로퍼티로 바꿔 live 프레임만 `quality Nfps`로 보고, stale/없음은 `none`. 계약("있으면 quality Nfps, 없으면 none")은 그대로다.
- 검증: `TEST BUILD SUCCEEDED`(오류 0), 기기에서 `ShotGuideTests/DepthMonitorStoreTests` 2건 PASS — `testDSTALE1025UnavailableDropsTheLastFrame`, `testDSTALE1025RequestingNoDepthKeepsTheFrame`(`build/validation/IP11ALL1025/dstale-r2.xcresult`).
- **미검증**: 실기기 UI에서 패널·접근성 값이 실제로 `none`으로 바뀌는지 육안/XCUITest 확인은 못 했다(UI 자동화 `automation mode` 차단, `IP11ALL1025` 참고). 단위 테스트 통과만으로 기능 통과 처리하지 않는다.
- 남은 #6 후반부: 미리보기 시작 지연 재측정 — **완료(아래)**.
- **미리보기 시작 지연 실측**(인자 없는 콜드 스타트 8회, `log_host_seconds` 사용): `camera_start_requested` → 세션 실행 p50 344.3ms, → UI 준비(`camera_start_ready`) **p50 410.7ms / p95 676.8ms**, → 첫 previewing readback p50 907.4ms. 설치 직후 1건만 677ms이고 나머지 7건은 406–425ms → **정상 상태 UI 준비 약 0.41초, 설치 직후 약 0.68초**. 화면 표시 값은 readback이 250ms 간격 예약이라 **최대 250ms 늦게 관측된 상한**이며 실제 첫 프레임 시각이 아니다. 화면이 꺼진 상태에서 측정했고 8회 모두 후면 photo 4032×3024다. 상세 `build/validation/IP11ALL1025/preview-start-latency.md`.
- 커밋: `99a65ba`(수정+테스트). `IP11ALL1025`는 `116cc51`. push `ba235f4..116cc51 main -> main`.

## IP11ALL1025 — 아이폰 11 Pro 전 기능 검증 (2026-10-25)
- 요청: 대표님 "아이폰 11로 모든 기능 검증 및 동작 확인". 기기 `00008030-001628201AD2802E`(iPhone12,3, iOS 27.0.1, USB 유선, LiDAR 없음), 소스 `ba235f4`(코드 `502853b`), Debug `com.bokkiyaw.cam` 1.0.3(44). `TEST BUILD SUCCEEDED` 4m24s 오류 0.
- 통과: 실행·생존(PID 1087 25초 동일), 미리보기 폭 375×500=화면 폭(4:3), 전면 TrueDepth 깊이 640×480 `quality=high`, 후면 깊이는 `Back Camera has no depth sensor`로 정상 거부, 액션 모드 `nativePreview`/`native_preview_only`/`stabilization off`/LUT 하트비트 0건, 모드 13종 크래시 없음.
- 제품 모드 실측 7개: `video, dualCapture, multiPhoto, dualAspect, creator, photo, portrait`. cinematic은 `supportsCinematicVideo=false`(iPhone 11 Pro 미지원)로 목록 제외 — 실행 인자로 강제하면 photo 폴백(2회 재현)하나 사용자 도달 경로 아님. slowMotion/timeLapse는 독립 모드 폐지(VIDTLAP924/VIDSLOW924), pano·spatialPhoto는 PANDEL1001 제거.
- 촬영(수용 프로브 REC11T1004): 단일 비디오 PASS — 1920×1080(표시 1080×1920), 29.98fps, 3.168s, 오디오 1트랙, `videoDecode=true`, `photoLibraryVideoCount=1`. 단 수용 검사는 `Missing or reused Photos assets`로 실패했는데 같은 리포트가 자산 1건 저장을 보이므로 검사기 조회 문제로 판단. **dualCapture는 `IP11BLACK1025`에서 규명 완료** — PTS는 정상이고 후면 트랙 선두 3프레임(100ms)이 검정인 것이 원인이었다(위 항목).
- 16:9 미도달 재확인: `CameraCaptureController+SettingsPersistence.swift:234`의 무조건 `aspectRatio = .fourByThree` + 비율 UI 생성처 없음. 단 녹화 래스터는 1920×1080(16:9)로 정상 저장 → 결함 범위는 미리보기·사진 비율에 한정.
- **UI 자동화 차단**: `test-without-building` 3회 모두 `Timed out while enabling automation mode`. 기기에서 UI 자동화를 켠 뒤에도 동일하며, 화면이 꺼진 상태에서는 자동화 모드가 활성화되지 않는다. 같은 원인으로 진단 파일 복사가 소켓 종료로 간헐 실패(재시도 2~3회에 성공). 따라서 XCUITest 기반 항목(접근성 프레임 폭 측정, 촬영 버튼 경로, 화면 캡처)은 **미실행**이며 UI 테스트 통과로 보고하지 않는다.
- 일시 현상: 전면 카메라가 1회 `camera_unavailable`(`reason=1` 백그라운드, `access_state=unavailable`)로 시작 실패 후 재시도 skip → 단독 재실행에서 PASS. 제품 결함으로 확정하지 않음.
- 근거: `build/validation/IP11ALL1025/`(report.md, build.log, mode-sweep.tsv, logs/ 5종, probe/ 3종, ui-r1~r3.log).
- 남은 검증: 사진 촬영(프로브가 long-run 전용), 크리에이터 녹화, HUD/LUT/오버레이 화면 반영, 화면 캡처 기반 육안 확인. (멀티캠 PTS 실패 원인은 `IP11BLACK1025`에서 규명.)

## VERIFY1025 / LIDAR1025A — 아이폰 18 Pro Max 실기기 검증, 후면 초광각 깊이 수정 (2026-10-25)
- 요청: 대표님 "아이폰 18 연결해서 비율·해상도별 미리보기 다 차는지, 라이다 나오는지, 미리보기 딜레이는 없는지" 직접 확인. 기기 `00008160-000E195A1140000A`(iPhone19,7, iOS 27.2, 무선), 소스 `502853b`.
- **폭**: `shotguide.camera.singlePreviewViewport` 접근성 프레임 실측. 4032x3024/auto·2016x1512/auto·2016x1512/action 3조합 모두 `(0, 176.33, 440.0, 586.67)`, 폭 440pt가 화면 폭과 정확히 일치(±0), 높이 440÷(4/3)=586.67, `maxY ≤ screen.maxY`. 액션도 동일 기하 → 프리뷰 탭 제거가 레이아웃을 건드리지 않았다.
- **16:9 미도달(제품 결함, 미수정)**: `loadSettings`가 매 실행 `settings.aspectRatio = .fourByThree`를 강제(`CameraCaptureController+SettingsPersistence.swift:234`)하고 비율 선택 UI `CameraFormatSettingsPanel`은 어디서도 생성되지 않는 dead code. 16:9 래스터는 4:3 고정에서 후보에서 걸러져 실기기 16:9 미리보기를 만들 수 없다. 폭 맞춤 수식은 비율 독립이라 `testWIDTHFIT1025PreviewRectMatchesSlotWidthForEveryAspect`가 16:9·9:16·1:1·4:3을 단위로 덮는다.
- **깊이**: 후면 광각 `Back LiDAR Depth Camera` 320×240/4포맷 → `high 31fps` live. 전면 TrueDepth 640×480/12포맷 → `high 25fps` live.
- **LIDAR1025A 결함(수정 `502853b`)**: 후면 초광각(0.5x)에서 `preview_depth_output_unavailable`("Back Ultra Wide Camera has no depth sensor")이 찍히는데도 토글이 `on`이고 패널이 **마지막 값을 얼려** 표시. 원인: LIDAR1025의 `hasDepthMonitorDevice`는 후면 전 렌즈를 참으로 답했으나 실제 `depthMonitorDeviceSubstitute`는 **가상/광각 + zoom<1.95**만 대체. 수정: 술어를 대체 가드와 일치(`zoomFactor` 인자 추가, 후면은 LiDAR 기기 + zoom<1.95 + 가상/광각), 사유 문구 `reason(isRearCamera:hasRearLiDAR:)`로 "This lens can't reach the LiDAR sensor" 분리. 수정 후 실기기 초광각 토글 `off, unavailable` + 오버레이 없음.
- **지연**: 액션 4세션 전부 `single_preview_route_decision route=nativePreview`, `preview_frame_delivery_policy reason=native_preview_only`, `single_preview_stabilization_applied requested=off`, `lut_preview_heartbeat`·`preview_frame_color_readback` **0건** → 처리 렌더러 미실행(뷰파인더는 `AVCaptureVideoPreviewLayer`). 비액션 9세션 27.8–30.0fps(상한 30), 프레임당 p50 6.17–13.07ms/p95 12.39–23.53ms/최악 23.7ms. `video_delivery_lag` 절대값은 세션 중앙값 −37ms 시계 도메인 오프셋이라 불사용, 중앙값 기준 σ 2.0–2.6ms로 두 경로 동일. `frame_index`가 30씩 증가(12초 330–360) → 액션도 녹화 30fps 공급 유지.
- 테스트: 패키지 23건 PASS(`swift test --disable-sandbox`), 기기 유닛 2건 + UI 3건 PASS(`verify1025-r7.xcresult`, 91.8초). 신규 `testVERIFY1025DepthMonitorRunsOnRearLiDARAndClosesOnUltraWide`의 초광각 통과 조건은 "토글 off + 오버레이 없음"이다 — 이전 "fps 값 도착" 기대는 이미 떠 있던 값을 즉시 읽어 **거짓 통과**했다(첫 실행 r6에서 실제로 그렇게 통과했다).
- 남은 리스크: 비 identity LUT·히스토그램/지브라/파형/벡터스코프·소프트웨어 조리개가 켜진 액션은 `lutRequiresFrames` 때문에 여전히 처리 경로(프레임당 6–23ms). 미리보기 시작 지연은 진단 타임스탬프가 1초 해상도라 미측정.
- 근거: `build/validation/VERIFY1025/`(report.md, preview-latency.md, attachments 10개), `/tmp/sg18-reports/verify1025-r7.xcresult`.

## TF104 — TestFlight 1.0.3(104) (2026-10-25)
- 요청: 대표님 "빌드업". 소스 `502853b`(LIDAR1025A 포함), 앱 1.0.3. `CURRENT_PROJECT_VERSION`이 44로 남아 있어 `--build 104`를 명시했다.
- 절차(구 레코드 경로): pbxproj `com.bokkiyaw.cam` 16곳 → `com.taption.shotguide`, `ShotGuide.entitlements` 2줄 → `iCloud.com.taption.shotguide`, `Scripts/testflight.env`의 `TF_BUNDLE_ID`·`TF_APP_ID=6804921457`. **환경변수 오버라이드는 동작하지 않는다** — 스크립트가 env 파일을 `source`하므로 파일 값이 이긴다(이번에 `--check`가 com.bokkiyaw.cam 레코드 없음으로 실패해 확인). 복원 후 `git status` clean, 카운트 16/2 복귀.
- preflight 12항목 PASS. archive/export/upload SUCCEEDED(22,142,282 bytes).
- 결과: Delivery UUID `4a919f33-6305-4f57-9b48-ecbb645be6e6`, processingState **VALID**, `BOKKI CAM Internal` 배정(그룹 빌드 10건, 104가 최상단).
- 종료코드 2는 `.xcarchive` 정리(`SAFE_DELETE_BULK_CONFIRM_REQUIRED`) — 업로드 실패 아님. 산출물 `build/testflight/20261025T051933Z/`.
- push: `9cb7316..502853b main -> main`.

## ALLPD1015B — 아이폰11 자동 실기기 실행 (2026-10-15)
- 사용자 아이폰11 작업 없음·자동검사 가능 확인 후 fresh unlock/설정·모드·기존 support/tmp 2회 stability→설치→검사→보존 비교→정상1.0.3(25) 복원을 각 단계에서 실행. 아이폰18은 미실행.
- native r1:22PASS/5SKIP/1FAIL. 실패는 ISO8601로 저장된 테스트 manifest를 기본 JSONDecoder 숫자날짜로 읽은 fixture 문제. 테스트가 실제 DeferredPhotoJobStore.loadJob(at:)을 사용하도록 수정. 제품 loader 변경 없음.
- 추가 테스트 정합성: APRFIX1015 이후 Auto에서도 편집 가능한 동작과 충돌하던 APUIFX1007 UI검사의 disabled 기대를 enabled로 갱신. 실제 UI 통과 근거는 아님. acceptance r2 65.675초/r3 71.253초 TEST BUILD SUCCEEDED,612source drift0/서명PASS. 정상25 제품코드 변화0.
- native r2:24PASS/4SKIP/0FAIL. LUT publication/legacy/실패 보존·앨범loader 및 실제 기존앨범 preview/grid/info 읽기전용렌더·gyro offset 비활성·Omni noise-retention 검증. opt-in 미선택인 별도 album handoff/cinematic/benchmark/실제video조회4개 SKIP을 통과에 포함하지 않음.
- UI r2: runner가 automation mode enabling timeout으로 초기화 실패, 테스트 본문 미실행. native렌더와 UI터치를 구분. 같은 초기화 실패 재시도 없음. normal복원·설정/기존파일보존PASS.
- 실제카메라 native r3:3PASS/1FAIL/0SKIP. 4K30 Auto/Off/Auto 멀티카메라 cold/warm동일센서·품질·비용1이하 PASS. 사진1회native shutter PASS. Omni On/Off×FHD/4K4take PASS: 세로1080x1440/2160x2880,약30fps,각audio1track·Omni3routes·decode readback. Photos쓰기false,원본시험MOV attachment보존.
- 확인된 미통과: High/cinematicExtended(active3) 멀티카메라3초 녹화에서 앞2.047초/뒤2.071667초로 duration3±0.35초 조건 실패. HEVC1920x1080/30fps와 종료→reset→재시작/재구성차단은 PASS. 이것을 영상끝유실·시작지연 중 하나로 아직 확정하지 않음. RECSP1015A/ACTPER1005 실물수락은 유지하며 기준완화 없음.
- 독립파일검사: MOV6개 full decode exit0. 1개는 기본ffmpeg null muxer의 timebase변환에서 non-monotonic DTS 경고가 있었으나 demux timebase/passthrough 재검사 error0,원본94frames PTS strictly increasing/max gap0.033334초. 실제 원본 손상으로 단정하지 않음. `movie-decode.json`·`movie-timebase-readback.json`.
- 최종보존: r3 normal복원 성공. prefs/mode hash동일,preexisting support/tmp 변경·삭제0. 시험생성 dual take1(front/back/WAV/sync)+tmp MOV4개는 보존. 기존앨범·큐 삭제/초기화·설정복원 없음. 실제Photos저장/버튼입력/UI/HW조리개수락과 구분. 앱을 자동으로 일반실행하지 않음.
- 명령/산출물: `/private/tmp/SG2801-devlogs/ALLPD1015B/iphone11-r1/commands.txt`, `11-native-r1/r2/r3.xcresult`, `11-ui-r2.xcresult`, 각 `*-summary.json`·`*-verification.json`, `native-r3-attachments/`. 테스트2파일 수정은 미커밋, 새TestFlight 없음.

## ALLPD1015B — temp 전체 재개·완료 하위 단계 정리 (2026-10-15)
- temp 245개 제목(중복/legacy색인 포함)을 기존 실행계획·보충 alias와 대조. 실행 분류/요청별 미수락은 `docs/verification-history/2026-10-15-pending-execution-index.md` 및 artifact inventory.json. 분류 숫자를 시험 통과 수로 사용하지 않음.
- 완료로 명시된 하위 단계24문단을 `docs/verification-history/2026-10-15-completed-substeps.md`로 원문 이동. 모든245제목과 미완료 조건 유지, 닫은 요청ID0. 과거 완료는 당시 버전 근거로 유지. 사용자정정으로 대체된12범위와 옛배포/제거기능은 재실행하지 않음.
- 현재616배포 source SHA drift0, RVWAP host60의48입력 drift0/결과 재사용. 이전 ALLPD host17입력 중6변경을 발견해 최신 source/test 복사로 재검증 준비. APRFIX source의 CameraCaptureService는 후속VIDLOG 변경이며 최신배포빌드에 포함; host 정책 입력과 구분.
- 실기기:11 connected/18 unavailable. 현재작업·검사준비 질문 대기, 기기 mutation0. ASC browser 로그인 만료로 TF24/25 웹수락 대기. 현재수락 없이 완료처리하지 않음.
- 실행 결과: 최신 source 호스트47PASS(XCTest26+Swift Testing21)/0FAIL·source drift0, 정적 패키지 경계PASS(전체 SwiftPM dependency graph 해소와 구분). 실기기용 Release TEST BUILD SUCCEEDED 714.692초/612입력 drift0. sealed 앱 strict서명PASS. UI runner는 내부xctest서명PASS이나 outer seal이 이전test executable을 참조해 strict실패; task-owned 사본만 기존 development identity/metadata로 재서명 후 deep/strictPASS. 이 문제는 정상배포25 서명과 별개이며 해당 배포물 변경0.
- 준비/제한: 새source의 native9 selectors/UI8 selectors 계획을 sealed제품에 연결. 선택기 중 클래스 단위가 있어 selector수를 test개수로 세지 않음. 실제 install/test/촬영0, 예약된 기기 mutation0. 전체245제목은 미완료/색인/대체범위 포함이며 전체완료 아님. 기기상태확인·18연결·ASC로그인·원본영상/실물수락·75분성능이 남음. 새 커밋/push/배포 없음.
- 명령/artifact: `/private/tmp/SG2801-devlogs/ALLPD1015B/commands.txt`, `evidence-reuse.json`, `inventory.json`, `cleanup-readback.json`, `host-r1-result.json`, `static-boundaries-result.json`, `release-acceptance-r1-result.json`, `runner-signature-result.json`, `prepared-plans.json`.

## TFREL1015B — TestFlight 1.0.3(25) (2026-10-15)
- 요청: 현재 수정 전체 main 커밋·push·clean 및 TestFlight 배포. APRFIX1015 수동 조리개/범위 및 VIDLOG1015 오디오 route 재진입 보호 포함.
- 검증 재사용: host 조리개4 + route5 PASS, 직전 Release 서명/빌드 PASS. 아이폰11/18 실제 기능 검증은 연결·현재 작업 확인 대기로 미통과이며 temp에 유지.
- 배포 결과: 소스 main `8be9e43` push 완료. 앱/extension 빌드25, ARCHIVE/EXPORT SUCCEEDED, 서명·dSYM·버전·소스 drift0 검증. IPA21,894,748bytes 업로드 성공(Apple 일시500 이후 업로더 성공 영수증). Apple VALID, buildID `23e6d7df-6304-455d-8b98-c3c66493a1b5`. BOKKI CAM Internal 추가 후 API IN_BETA_TESTING, 그룹141builds/1tester·기존 builds/testers/속성 유지. ko/en-US 테스트 안내에 실기기 검증 진행 중 명시. 심사1.0.3 WAITING_FOR_REVIEW의 기존 선택 build 유지.
- 미완료: 브라우저 로그인 만료로 TFINT82901 내부 그룹 빌드·테스터 화면 readback 대기. API 배포 완료와 웹 수락 미완료를 분리하며 TFREL1015B temp 유지. 실기기 검증/설치 수행 없음.
- 명령/artifact: `/private/tmp/SG2801-devlogs/TFREL1015B/commands.txt`.

## VIDLOG1015 — iCloud 로그 Video 진입 실패 조사·수정 (2026-10-15)
- 원본: iCloud ShotGuideLogs/ShotGuideLogs-20261015-100854.jsonl(19,654,396bytes). 최초 dataless 상태를 Foundation startDownloadingUbiquitousItem으로 내려받아 읽음. 혼합 과거 로그24,619행 중 최신 build24/iPhone19,7 세션737행만 분리. 최신 구간10:08:15–10:08:54 KST.
- 증거: Video/Creator에서 AVFoundation -11800 → underlying NSOSStatus -10868이5회(current3/stale2). SDK AudioToolbox의 kAudioUnitErr_FormatNotSupported와 일치. Video 진입 후 Photo fallback을 확인. 마이크 preference 적용 기록36회 중33회 input_channels=0. 최초 프레임은 전달됐으나 오디오 실패 후 중단됨. EIS/LUT/조리개가 직접 원인이라고 단정하지 않음.
- 수정: routeChangeNotification마다 무조건 preference/input graph를 변경하던 경로를 gate로 보호. session running·not interrupted·현재 input 존재·채널>0·유효 sampleRate가 될 때 explicit/물리 연결변경 요청을 한 번 적용하며 category/configuration 등 자기 유발 알림은 재요청하지 않음. 초기/중단 중 요청은 준비 후 한 번 처리. 실제 route readback·Omni 외부입력 중복방지·waveform 갱신은 알림 때 유지. 오디오 끄기/포맷 축소/설정 초기화 없음.
- 검증: 원본 gate와 XCTest5개를 host harness에서 실행해5PASS/0FAIL(0.009초). 준비 전·채널0·중단→재개·self-generated100회·실제 입력변경·유효하지 않은 sample rate를 검사. Swift syntax/diff PASS. Release BUILD SUCCEEDED·codesign strict/deep PASS·변경 source SHA drift0. 이 정책 회귀는 실제 OS -10868 해소의 실기기 증거를 대신하지 않음.
- 기기:11connected,18unavailable. 이전 Device Hub11은 camera/mic active 공유 차단. 현재 촬영/저장 상태 확인 없이 강제종료·설치·촬영하지 않음. 실제18 Video↔Photo/Creator·음성/저장 검증 대기, temp ID 유지.
- 명령/artifact: `/private/tmp/SG2801-devlogs/VIDLOG1015/commands.txt`, `latest-session.jsonl`, `log-findings.json`, `source-hashes.json`, `route-tests.log`, `build-result.json`. APRFIX1015 미커밋 조리개 변경 보존. 새 Git/배포/Photos 변경 없음.

- 아이폰11 검증 착수: lockState passcodeRequired=false, 앱 PID32657 실행 확인. preferences.plist 복사 성공. 최신 로그 복사는 CoreDevice7000/POSIX60으로 실패하여 30,000,000bytes 부분 파일만 확보(마지막 정상 행 2026-10-14T20:33:46Z/build23). 현재 촬영/저장 상태의 근거로 사용하지 않음. Device Hub에서 실물11 선택이 반영되지 않아 화면 검사도 미실행. USB 재연결 및 작업 없음 확인 요청 상태이며 설치·종료·촬영은 실행하지 않음. source SHA3개 일치. 명령/사전점검 artifact: `/private/tmp/SG2801-devlogs/VIDLOG1015/11-validation-r1/commands.txt`, `lock.json`, `processes.json`, `preferences.plist`, `log-copy-result.json`, `source-check.json`.

## APRFIX1015 — 수동 조리개 및 범위 (2026-10-15, 검증 진행 중)
- 코드 확인: Auto일 때 편집기 전체가 disabled라 드래그 setter의 Manual 전환이 실행되지 않았음. Portrait SW는 상단 simulatedAperture와 실제 portraitEffects.apertureFNumber가 분리되어 있었음. HW 지원 판정은 실제 aperture-priority 대신 all-auto 조합을 조회했음. 이것을 모든 기기의 사용자 증상 원인으로 단정하지 않음.
- 수정: Auto에서 드래그로 수동 전환, Portrait 상단/실제 배경 효과 값·활성 상태 연결, 조리개 편집을 단일 settings 쓰기로 전달. HW는 SDK currentLensAperture + auto duration/ISO 지원 판정. SW min/max는 renderer 정의(1.4/16) 사용, HW는 활성 format 범위 사용. 소수 둘째 자리로 표현되지 않는 SDK 양끝을 정밀 조정 반올림이 잘라내지 않음.
- 검증: 수정 전 HEAD로 동일 테스트를 실행해 양끝 손실6assertion 실패를 재현한 뒤, 수정본 ApertureControlScale + 원본 XCTest 4개를 host harness로 실행, 4 PASS/0 FAIL (0.018초). 앱 4파일 Swift syntax parse PASS, diff check PASS. 첫 host 실행은 XCTest 검색 경로, 이후 Darwin test entrypoint 및 JIT 지원 라이브러리 누락으로 테스트 본문 실행 전 실패했으며 명시적 링크를 적용한 r4만 통과 근거로 사용.
- 빌드: 외부 build lock 해제 후 고정 DerivedData·jobs2로 Release BUILD SUCCEEDED, codesign strict/deep PASS, 변경6 Swift 파일 SHA drift0. 앱1.0.3(24). 설치/실기기 양끝·HW readback은 미검증. 외부 owner/작업을 변경하지 않음.
- 기기: devicectl 및 사용자 요청에 따른 Device Hub 확인. 실물18 unavailable, 실물11 선택 후 “Screen Sharing Unavailable — microphone or camera is active” 확인. 촬영 여부를 직접 확인할 수 없어 강제 종료하지 않음. 목록의 이름에 iPhone18이 포함된 Simulator는 실기기 근거로 사용하지 않음. 촬영/Photos 변경/큐 삭제 없음.
- 명령·artifact: `/private/tmp/SG2801-devlogs/APRFIX1015/commands.txt`, `scale-tests-r4.log`, `test-inputs.json`, `build.py`. 이전 TestFlight24는 이 수정 전 빌드이며 다시 업로드하지 않음.

## TFDOC1015A — 2026-10-15 현재 변경·검증·배포 준비 정리
- 배포 대상: BOKKI CAM 1.0.3(24). build23 이후 로컬 변경을 main에 반영하고 새 TestFlight 빌드로 올립니다. 기존 심사 선택은 이번 요청에서 변경하지 않습니다.
- 구현 반영: 애플 사진 앱 스타일 앨범(썸네일·그리드·정보/읽기 전용), 미리보기 노란 외곽선 제거·배율 간격, HUD와 같은 단계/비율의 마이크 위젯. 옴니는 NR 호출을 주석 보존·비활성화하고 모든 유효 입력의 시간 정렬/단일 믹스만 활성화했습니다. 자이로 이동 보정은 비활성화하되 손 아이콘과 하드웨어 EIS On/Off·roll leveling은 유지했습니다.
- 촬영/저장: 시작·종료/취소 우선·마감 중 재촬영 1회 예약·썸네일 대기 분리·writer callback deadline/복구 파일 참조 보존. 새 LUT 촬영은 최종 처리본만 Photos에 공개하며 로컬 원본/기존 저널은 보존합니다. composition이 있으면 합성 최종본만 공개하고 정상 최종본 큐 표시는 12초 유예합니다. PIP+HUD 촬영은 ReplayKit 화면 캡처 경로와 촬영 후 preview 선택 복원을 적용했습니다.
- 리뷰 적용: 보호된 큐 reorder, Photos/장치 ID 진단 redaction, 마이크 pane bounds, 분석 worker 1 + latest pending 1, 비활성 상태 자동 retry 중지, 영상 버퍼 byte/frame 상한과 필수 audio/append 실패 전달·복구 bytes 보존, ReplayKit 촬영별 delegate/중단 복구 inbox·Apple 복구 미리보기 UI를 반영했습니다.
- 유효 검증 재사용: RVWAP host60 PASS/0FAIL(실제 H264/AAC writer fixtures 포함), Release acceptance r4/native·UI 컴파일 및 normal r3 archive/서명 PASS. 현재 610 source SHA 동일 확인 후 버전 metadata만 23→24 변경했습니다. ALLPD Python25 PASS 및 source boundary 증거도 별도 보존하며 full dependency graph CLI/실기기 수락과 구분합니다.
- 미완료: 이번 최신 소스의 native/UI 실제 기기 실행·Photos 저장본/첫 프레임/시작·마감 지연·메모리/CPU/GPU/발열·75분 A/B 성능·실제 ReplayKit 중단/복구 저장. 물리 회전/초점/흔들림/육성/GPS는 사용자의 자동 검사 우선 결정에 따라 대기합니다. 화면 정지+오디오 지속 증상은 실제 사용자 영상의 원인 미확정입니다.
- 기기 상태 이력: 양 기기 작업 없음 확인은 받았습니다. DVREV r1은 Wi-Fi에서 preferences copy90초 timeout으로 설치 전 중단했습니다. 이후 18 wired/connected 확인, r2는 공용 foreign lock 대기 중 중단·owned process0/started marker 없음. 설치·촬영·기존 큐/Photos 변경0. 11은 USB 연결 대기이며 이전 완료 ID를 재실행하거나 자료를 초기화하지 않습니다.
- 근거: /private/tmp/SG2801-devlogs/TFDOC1015A/commands.txt·validation-reuse.json·배포 readback. 구현/기기 원문 근거: RVWAP1015A·ALLPD1015A·DVREV1015A·RECSP1015A·MICWZ1015A·STBOF1015A·OMNMX1015A·PRVZM1015A·ALBUI1014A artifact. temp.md는 기존 Git ignore를 유지하는 로컬 미완료 기록입니다.
- 현재 배포 상태: 소스 `096f078` main push/clean, build24 archive·export·upload 성공, Apple VALID·접수 ID/빌드 ID `902f78f8-b2dc-4fe5-8f43-8c6ef4564265` 일치, BOKKI CAM Internal 140빌드/테스터1명 IN_BETA_TESTING·기존 구성/심사21 보존 PASS. 새로고침에서 브라우저 세션이 만료돼 TFINT82901의 실제 빌드·테스터 화면 readback은 로그인 대기이며 전체 완료로 보고하지 않습니다. /private/tmp/SG2801-devlogs/TFDOC1015A/verification-api-ready.json 및 docs/app-store/TFDOC1015A/verification.json 참조.
- 배포 진행: main commit/push·clean 확인 후 정상 Release archive/export/upload 및 Apple VALID·BOKKI CAM Internal 그룹/테스터 화면 검증을 수행합니다. 이 문단은 최종 근거로 갱신합니다.

## RVWAP1015A — 2026-10-15 다방면 리뷰·확정 경로 수정, 실기기 수락 대기
- 녹화/오디오/파일 보존, LUT 최종본 공개·큐 순서, 앨범·마이크 UI·개인정보, 분석/백그라운드 성능 경로를 4개 독립 read-only 리뷰와 루트 검토로 확인했습니다. 세부 원인·수정은 `/private/tmp/SG2801-devlogs/RVWAP1015A/review-applied.md` 및 각 review/addendum에 기록했습니다.
- 최종 Host60 PASS(실제 movie/writer fixtures 포함), source/copied drift0. Release acceptance r4 TEST BUILD SUCCEEDED85.176초·610 inputs drift0·native/UI test 컴파일·서명 PASS. 정상 Release archive r3 ARCHIVE SUCCEEDED171.207초·610 inputs drift0·strict signature·testabilityNO/acceptance OFF/XCTest0 PASS. 현재610 source map은 두 빌드와 동일합니다.
- static source boundary와7 manifest describe PASS. 별도 show-dependencies graph CLI는 생략했으며 auditor의 고정 cycle0 출력은 graph 전체 검증으로 주장하지 않습니다. cached graph의 native compile은 성공했습니다. 첫 r1 native 실패는 새 Core 파일의 Package.sources 등록 누락을 고쳐 해소했고 실패 로그도 보존했습니다.
- ReplayKit partial preview는 촬영별 delegate UUID·복구 inbox로 보존하고 Apple 미리보기 화면으로 전달합니다. 종료 처리 중/늦은 콜백은 새 take를 종료하지 않으며, 복구 화면은 idle 뒤 표시·카메라 중지·foreground 재개 방지·UUID dismiss를 적용합니다. 사용자 저장을 자동 Photos 성공으로 표시하지 않습니다.
- 현재 기기 작업 유무 질문 미응답으로 두 기기 설치/재실행·native/UI 테스트 실행·Photos/성능·실제 시스템 중단/복구 화면 저장 검사는 수행0입니다. temp ID를 유지합니다. 데이터/설정/기존 dirty·원본·큐·archive 보존, Git/push/배포/새 simulator/자료 삭제0.
- 명령: `/private/tmp/SG2801-devlogs/RVWAP1015A/commands.txt`. 결과: results-final.md·verification-final.json. 현재 앱: `/private/tmp/SG2801-devlogs/RVWAP1015A/BOKKI-CAM-Review-r3-1.0.3-23.xcarchive/Products/Applications/ShotGuide.app`; 검사 앱/runner: release-acceptance-r4-sealed/.

## ALLPD1015A — 2026-10-15 전체 미완료 대조·코드 보완·자동 검증, 실기기 수락 대기
- 인벤토리: temp 237 headings/legacy·slash 별칭 포함230 요청 ID(+ALLPD 전체 실행 ID), 최초226 목록과 보충4개를 보존. test.md 외부39개도대조. 최신 gyro/접사/Auto배지/NR/브랜드 결정을 적용하며 옛 배포를 재실행하지 않습니다.
- 구현: 새 LUT capture는 publishOriginalToPhotos=false+processedOnly를 snapshot하여 graded final만Photos공개, 로컬 원본/기존저널/재시도 보존. 정상 foreground final-only는 최대12초 retry 목록 표시 유예; 실행 inventory/복구/순서/실패는 유지. 실제 H2643.1초hold 검출은 opt-in으로 추가, 기본nil readback은 유지. PIP+HUD screen-record take는screen-capturable SW preview를선택/종료때복원하며 저장된HW선택은변경하지않음. 앱권한AX/마이크위젯NoPreferencePersistence 메모리격리/HardwareKit format조회·VideoModeRuntime probe 경계 보완.
- 자동 결과: actual source/test subset host r7 44PASS(25XCTest+19SwiftTesting)/0FAIL/3.722초/source drift0; Python motion/performance 분석기25PASS/0FAIL(r2 격리Python3.12/numpy2.5.4/OpenCV5.0.0.93). source static boundary r3/diff checkPASS. full SwiftPM graphCLI는binary download233.976초대기후이번resolver중단으로미완료이며cachedXcode graph컴파일과구분.
- 빌드/서명: acceptance r4 TEST BUILD SUCCEEDED 39.981초, 정상Release r2 ARCHIVE SUCCEEDED174.732초. 두단계608inputs/source drift0/strict codesignPASS. 정상BOKKI CAM1.0.3(23)/com.taption.shotguide, testabilityNO/acceptanceinstrumentationOFF/XCTest0. 최종source+hostSHA 재확인(2026-10-15T06:29:08.295357+09:00).
- 실패/수정: host r1~r6 fixture/mux/reorder/hold 기준 결함과 native r1 타입/import·r2 테스트 인자순서 오류를 보존. realMOV3.1초hold는검출/정상stationarycontinuous는통과. 사용자 실제정지영상 원인·healthyPTS 동일픽셀정지는미확정이며고쳤다고보고하지않음.
- 실기기: 현재작업/잠금/피사체 질문미답변으로 설치·재실행·촬영·Photos쓰기·기존큐조작0. signednative/UI계획만준비했고실행하지않음. 물리회전/초점/흔들림/음성/GPS·양기기저장본·75분A/B성능·실제ReplayKit픽셀/음성수락은대기. build/install을수락으로처리하지않으며기능ID제거0.
- 명령/근거: [commands.txt](/private/tmp/SG2801-devlogs/ALLPD1015A/commands.txt), [현재 결과](/private/tmp/SG2801-devlogs/ALLPD1015A/execution-results-current.md), verification-r2.json, host-r7.log/result+sourceSHA, python-tests-r2.log, source-checks-r3.json, release-acceptance-r4.log/result/sources/sealed, normal-release-r2.log/result/sources, normal-app-r2.json, prepared-device-plans-r4.json, base+supplemental inventory와독립리뷰4개. 정상앱: `/private/tmp/SG2801-devlogs/ALLPD1015A/BOKKI-CAM-All-Pending-r2-1.0.3-23.xcarchive/Products/Applications/ShotGuide.app`. Git/외부배포/새simulator/사용자자료삭제0.
- ALLPD 정리: 이번 요청 소유 host/.build와 이전 acceptance-r3-sealed 중복 제품만315,749,917bytes(약316MB)삭제·부재readback. 현행acceptance4/normal2·모든Releasearchive·소스/로그/실패근거·사용자자료·다른owner/공유DerivedData보존. cleanup-owned-generated-r1.json/result. 최초다른buildownerguard에서는삭제0후정확한소유/활성참조없음으로범위를검증해정리했습니다.

## RECSP1015A — 2026-10-15 녹화 시작·종료 반응 및 재촬영 수정 중
- 확인된 코드 문제: capture의 일반 busy gate가 종료/시작 취소 입력까지 차단, 비디오에도 사진 QuickTake 길게 누르기 제스처 설치, Creator 강제 3초 카운트다운, writer finish 콜백 무한 대기, 종료 실패 후 graph 없음 상태에서 미리보기 복구 누락. 이 사실과 사용자의 최신 기기 증상 원인은 구분합니다.
- 구현: CameraCore 공통 입력 정책으로 종료/취소 우선 처리, 마감 중 명시적인 재촬영 요청 한 번 보존 후 정상 마감/현재 lifecycle에서 재시작, UI Starting/Restart/queued 상태·접근성 표시, 비디오 QuickTake 제스처 제외(진행 중 사진 QuickTake는 끝까지 유지), Creator 암묵적인 지연 제거. Native PIP 입장 실패 시 화면 캡처 허가를 암묵적으로 기다리지 않고 원본 카메라 입력과 기존 PIP/HUD 후처리 계획을 보존합니다.
- 파일 마감: CameraCore 단일 completion gate(늦은/중복 callback·timer 정리)와 CameraHardwareKit RecordingWriterFinishOwner를 사용합니다. 완료된 sample/input만 넘기고 writer의 명시적 non-Sendable 계약을 좁은 owner에서 관리합니다. 정상 파일 마감은 그대로 실행하며 30초 callback 오류에서 복구 파일 참조 보존을 성공한 경우에만 unfinished writer를 취소합니다. 정상 경로의 추가 파일 복사 0. Optional realtime PIP는 15초 보호 후 보존된 카메라 원본으로 후처리합니다. 오류를 저장 성공으로 보고하지 않습니다.
- 로그: 아이폰18에서 29,960,298 byte 파일 복사 성공. 관련 최신 녹화는 2026-10-11/build20이며 당시 tail drain 1.611초/boundary true입니다. 이번 최신 앱 재현 근거로 사용할 수 없습니다. 아이폰11 복사는 CoreDevice7000/socket60 오류. 사용자에게 발생 기기/현재 작업 유무를 질문했고 아직 답변 전이므로 기기 앱 종료·설치·촬영·큐 조작 0.
- 검증: r1 Sendable timer compile 실패 후 lock-owned completion gate로 수정. r2 생산 코드 callback/입력 테스트는 통과했으나 파일 fixture의 URL 표현 비교가 잘못되어 1개 테스트에 2개 issue. r2 helper를 실수로 재실행해 같은 SHA 실패 로그/result가 덮어써진 사실을 verification-attempts.json에 남겼습니다(기기·iOS 빌드 실행 0). fixture는 owned filename으로 수정. r3 호스트 10개/2 suite PASS(3.488초/source drift0), iOS Release는 AVAssetWriter non-Sendable capture error로 실패(101.823초/599 source drift0). r4 공통 writer owner/실제 AVAssetWriter 64×64 MOV 포함 host 11개/3 suite PASS, 정상 Release688.853초/601 source drift0/strict 서명 PASS. 이후 종료 경로의 동기 썸네일 대기를 분리했고 재촬영/사진 촬영 때 취소·현재 결과/활성 상태 일치 때만 게시합니다. WAV 복구 참조의 확장자도 보존합니다. 최종 r5 host 12개/3 suite PASS(실제 MOV 포함); 최종 r5 정상 Release227.877초/601 source drift0/strict signature PASS, instrumentation OFF/testability NO/XCTest0. 현재 source SHA도 일치하며 정상 앱 normal-release-r5-sealed/ShotGuide.app 및 verification.json에 근거를 보존합니다.
- 현재 source 문법·git diff --check PASS. 기존 사용자 설정·미디어·큐/기존 dirty 변경·원래 알고리즘을 보존하며 강제 Creator 지연과 암묵적 화면 캡처 fallback만 요청 범위에서 조정했습니다. Git/push/TestFlight/새 simulator/기존 자료 삭제 0. 성능 개선과 두 아이폰 UI/Photos 수락은 아직 측정 전입니다.
- 근거: `/private/tmp/SG2801-devlogs/RECSP1015A/commands.txt`, verification-attempts.json, host-r1/r2/r3.log/result/source, normal-release-r3.log/result/source, 18-recording-summary.json. 재촬영은 파일 마감 뒤 시작하며 Photos 완료·선택 효과 render 완료와 분리합니다.

## LGTIP1015A — 2026-10-15 아이폰11 경량·부드러운 동작 목표 문서 반영 완료
- 사용자 목표를 engineering-rules §4와 chatgpt-handoff-prompt에 명시했습니다. 기본 미리보기/조작/전환/녹화·저장 우선, 미사용 연산 중지, 기본 native 경로, 화면 비활성 시 화면용 작업 중지, 기존 설정/선택 품질/저장/큐 보존을 판단 기준으로 반영했습니다.
- 아이폰11 전후 비교 지표와 아이폰18 호환성 검증을 구분하고 기존 CRITFL1005/실기기 규칙을 유지했습니다. 문서 readback 및 git diff --check PASS. 앱 코드/사용자 설정 변경·빌드·기기 조작·Git push·배포 0. 성능 개선 또는 벤치마크 완료를 주장하지 않습니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/LGTIP1015A/commands.txt`·verification.json. 이번 문서 반영만 완료했으며 기존 실기기 대기 ID는 보존합니다.

## APDPR1015A — 2026-10-15 SW 조리개·심도 읽기 전용 검토 완료
- 광학 조리개는 빛의 양과 심도에 영향을 주지만 SW 배경 흐림은 심도 효과를 모사하며 센서 광량을 바꾸지 않습니다. 밝기는 EV/ISO/셔터와 구분합니다.
- 현재 코드: CameraApertureSettingsPanel의 softwareApertureEnabled 및 CameraControlsView의 simulatedAperture는 물리 조리개 지원 여부에 따라 lens aperture와 SW blur로 분기합니다. controller는 HW 지원 시 SW 효과를 억제하며 Portrait는 portraitEffects, Cinematic은 native simulated aperture를 사용합니다. 따라서 메뉴/설정 역할을 분리하는 것이 타당하다는 판단입니다. 동작 변경 요청을 완료한 것으로 처리하지 않습니다.
- 코드 읽기·제조사 문서 대조만 수행. 앱 소스 수정·빌드·기기 조작·Git·배포 0. 근거 `/private/tmp/SG2801-devlogs/APDPR1015A/commands.txt`·findings.txt. 기존 미완료 ID 보존.

## MICWZ1015A — 2026-10-15 마이크 위젯 HUD 동일 크기·비율 조절
- 원인: 기존 마이크 크기는 편집 때만 적용되고 편집 종료 후 기본값으로 돌아갔습니다. HUD와 다른 연속 scale 범위이며 크기 단계·조절 핸들·수치 표시가 없었습니다.
- 구현: 공통 HUDWidgetSizeSteps(Size 0~21, 0.55~1.60, 0.05 단위), 핀치/노란 핸들/접근성 1단계 조절, 크기 badge, 가로세로 균등 scale, 편집 종료 후 크기 유지. 기존 per-route scale/x/y 저장키 및 오디오 입력 보존. 여러 카드 dock 간격과 portrait 메뉴/하단 조작부 여유를 반영했습니다.
- 최초 r1: 문법 검사 exit0, Swift Testing 9개/2 suite PASS(11.948초, 원본 SHA drift0). 정상 Release archive 229.470초·595 source drift0·strict codesign PASS, XCTest 포함 0, acceptance instrumentation OFF/testability NO. r1 log/result/source 및 sealed app 보존.
- 후속 r2: 카드가 많은 화면에서도 내부 글자·미터까지 비율을 유지하도록 native 크기로 렌더 후 전체를 균등 축소합니다. 문법 검사 exit0; 최종 host Swift Testing 9개/2 suite PASS(3.665초, 원본 SHA drift0), 정상 Release archive 372.360초·595 source drift0·strict codesign PASS. XCTest 포함 0, instrumentation OFF/testability NO. 빌드 후 현재 소스 SHA도 일치합니다. 공용 잠금 소유자를 건드리지 않고 해제 후 직렬 실행했습니다.
- 실기기 핀치/핸들/크기 유지/회전 UI 수락 대기. 기기 설치·실행·기존 큐 조작·Git·외부 배포·새 simulator·삭제 0. 이전 중단된 실기기 검사는 자동 재개하지 않았습니다.
- 명령/산출물: `/private/tmp/SG2801-devlogs/MICWZ1015A/commands.txt`, host-sources-r1/r2.json, host-r1.log/result, normal-release-r1-result.json/source/log, normal-app-r1.json. 최종 host-r2.log/result, host-sources-r2.json, normal-release-r2.log/result/sources, normal-app-r2.json, source-scope-r2.json, verification.json. 정상 앱 `/private/tmp/SG2801-devlogs/MICWZ1015A/normal-release-r2-sealed/ShotGuide.app`, archive `BOKKI-CAM-Microphone-Widget-r2-1.0.3-23.xcarchive`. 이전 STBOF source manifest 대비 변경 2개/추가 2개/삭제 0개로 오디오 처리 코드는 그대로입니다. git diff --check PASS.

## STBOF1015A — 2026-10-15 EIS 손 아이콘 유지·자이로 흔들림 보정 중지
- 최종범위: 사용자정정에따라HW EIS와hand아이콘유지/EIS On·Off,SW gyro만임시중지. 최초전체stabilization Off/아이콘삭제안은미구현상태에서대체했습니다.
- 구현: single/front/back translationEnabled false 및HorizonLockFrameProcessor의legacy true요청도effective false. 실제stabilizer.offset호출블록주석보존/합성offset(0,0). Core OneEuro/HorizonLockStabilizer·rollLeveling/native EIS policy/runtime/settings파일6개는HEAD SHA동일. 선택값·해상도/FPS/HDR·사용자큐/앨범쓰기를추가하지않음.
- UI: hand아이콘·기존Off/auto selector ID유지,실제두행은 EIS Off/EIS On. 접근성label EIS/value Off·On. popup은HW실제적용상태와Horizon활성시nativeEIS Off제약표시;폐기된Gyro 활성상태문구제거.
- 검증준비: native Horizon회귀는translation true로요청해도0offset/동일visiblepixels/roll유지·CI/Metal두경로를검사하도록수정. paddingbytes는제외. 이검사의실기기실행은아직0. host는기존EIS/legacy/OneEuro알고리즘검사이며활성gyro수락으로보고하지않음.
- 현상: 앞선OMNMX중단buildowner PID94231은종료·xcodebuild0확인후본인stale lock만해제(다른owner삭제0). 타프로젝트live owner해제까지직렬대기후host를시작. r1은실제HorizonLockTransform정의파일누락으로컴파일실패(앱소스결함아님);원본HorizonLockAlgorithm을추가한r2 22PASS/0FAIL/source drift0(EIS정책15·unified2·보존gyro알고리즘5). Swift parse6파일/소스검토·git diff --check PASS. 정상Release archive396.469초/593source drift0/서명PASS/XCTest0/acceptance instrumentation OFF/testability NO. App1.0.3(23). 기기설치·실행0/새native픽셀·EIS UI실기기수락대기. verification.json/normal-app-r1.json.
- 다음개선릴리즈: disabled assignment/offset호출·각single/multi기본요청복구전에실제흔들림·근거리/망원·움직이는피사체·30/60FPS·가로회전·EIS와중복보정·프리뷰지연·저장규격/오디오싱크/큐보존을검증. 근거없는재활성/배포를하지않고구현·실기기수락·배포를구분.
- 근거/명령: /private/tmp/SG2801-devlogs/STBOF1015A/commands.txt, preserved-settings-eis-gyro.json, source-readback-r1.json, syntax-r1.log, prior-owner-readback.json. Git/외부배포/새simulator/사용자자료삭제0. 이전미완료ALB/PRV/OMN보존.

## OMNMX1015A — 2026-10-15 옴니 전체 입력 동기화 믹스·NR 비활성·백그라운드/진단
- 구현: 모든 distinct route를 기존48kHz 공통 PTS/리샘플/일시정지 경로 뒤에서 균등 stereo 믹스. acoustic duplicate 제거/3 route cap/음성·배경 선택/NR/DC·spectral filter 우회. 같은 route identity만 중복 억제. 실시간/후처리 NR 호출 및 엔진 인스턴스는 주석으로 보존; NR 알고리즘2파일은HEAD SHA와 동일. legacycontrols로NR나단일입력 bypass를재활성화할수없고metadata는 SynchronizedAllInputMix.v1/NR0.
- 일반 마이크: 영상 temporal denoise의 오디오 companion NR·중간 decode/re-encode 호출은 주석 보존하고 원본 audio track을 passthrough 병합. video NR 자체의선택/동작은변경하지않음. waveform publication24→10Hz. 필요한녹화/저장/기존큐 완료는보존.
- 백그라운드/오류: 비활성/분리된 LUT preview의watchdog중지·입력/queuedVision/GPU완료재그리기 억제 및복귀시새프레임기준. foreground전용 iCloud상태poll은신규export/배경/deinit취소(실제시스템upload보존). 무한/빈/0px분석이미지 Vision사전검사. iCloud권한안내 iPad오표기수정.
- 로그: 실제iCloud앱폴더ShotGuideLogs 최신은2026-10-06/1.0.2(14), Visionzero-raster27/LUTstall12. 18의원본과재복사동일latest는10-12/1.0.3(20), LUTstall50/playerfailed4/pickerfailed2이며23event0. 18현재설치23readback. 오래된오류를현재23실패로단정하거나전체수정/사라짐처리하지않음. 11최초copy는CoreDevice7000/socket60실패,두기기후속lockState unlockedPASS.
- 검증: Swift parse10파일PASS(semanticcompile대신아님). host r1은Visionboundary3FAIL: CGRect.infinite가finite최대폭이고CI fractionalcrop이1px로올림되는사실을재현. isInfinite/isEmpty·invalidanalysislimit검사로수정하고잘못된0.5crop fixture기대만수정. host r2 35PASS/0FAIL/sourceSHA drift0(새mix6/PCM·window8/기존NR16/Vision5). Releasehost1000blocks×3routes/480frames: oldmedian0.106458ms/p950.180083ms, newmedian0.004333ms/p950.005667ms. 실기기benchmark아님.
- 상태: iOS Release 테스트용557.386초/593 source drift0/서명PASS,이전정상빌드는사용자턴중단으로완료결과없음. 후속STBOF1015A에서옴니·앨범·배율수정포함593source 정상Release/서명PASS;실기기설치/녹음·청감수락은아직0. 사용자는양기기작업없음확인. 공용타프로젝트testlock은건드리지않고해제후직렬검사를시작. 기존ALBUI/PRVZM 변경보존;Git/배포/삭제/simulator0.
- 명령·근거: /private/tmp/SG2801-devlogs/OMNMX1015A/commands.txt, host-r1.log/host-r2.log, mix-benchmark-r1.json, preserved-noise-algorithm.json, icloud-old-summary.json, 18-log-r2-summary.json.

## PRVZM1015A — 미리보기 외곽선 제거·배율 겹침 수정 / 아이폰18 설치 (2026-10-15)
- 원인: single preview의전체canvasaspect-fit 하단과별도offset zoomrail이독립배치되어4:3화면에서교차했습니다. zoomrail을6pt 아래로옮기고동일SensorPreviewMenuLayout좌표계의실제rail CGRect.minY를source GeometryProxy원점으로변환해preview하단에8pt여유를확보했습니다.
- 새CameraUI순수geometry는원래fit크기를유지해overlap만상향이동하고세로공간자체가부족할때만동일ratio로재fit합니다. 저장raster/해상도/FPS/카메라설정은변경하지않습니다. Creator의기존전체배경계약은유지합니다. single/portrait/RAW/LivePhoto/PhotoHorizon/multicam saved-area Rectangle5개의yellowstroke만clear fill로바꿔AXbounds/출력치와mask는유지,중앙focus/level/HUD편집선은보존했습니다.
- host실제source/test body SHA동일한독립package에서5PASS/0FAIL. Full sensor375×812,portrait/landscape4canvas×5ratio,safeorigin,9:16공간부족,stale/unmeasured rail 사례를검사했습니다. 최초CoreGraphics명시import누락컴파일오류를수정하고r2에서통과했습니다. SwiftPM native build-system deprecated warning은기록했습니다.
- 정상Release archive343.129초/591source drift0·strict signature/XCTest0/acceptance macro off·testabilityNO PASS. 앱에기존ALBUI1014A앨범UI변경도포함됩니다. 새source가추가되어이전ALBUI sealed acceptance/plan은전체current source검사에서막히며후속native/UI검사는current source로새build/plan이필요합니다.
- fresh11 CoreDevice lockState45초timeout→설치/실행0.18조회 unlocked·앱/캡처확장0을확인하고설치직전다시process0·prefs/mode/Support/tmp baseline과3초stability를확인했습니다.18설치4.892초/1.0.3(23) readback PASS,prefs/mode bytes동일·기존support/tmp size/mtime·추가/변경/삭제0. 일반실행은기존큐자동재개와분리해미수행,실제화면/터치/PreviewFrame비교는미수행입니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/PRVZM1015A/commands.txt`·verification.json·host-tests-r1/r2.log·host-source-r2.json·normal-release-r1-result/source/log·normal-app-r1.json·18-install-r1-verification.json·각snapshot/기기조회입니다. 정상앱 normal-release-r1-sealed/ShotGuide.app, archive BOKKI-CAM-Preview-1.0.3-23.xcarchive. 예약된device mutation없음,기존앨범/큐미완료temp는유지합니다.
- commit/push/TestFlight/심사변경·새simulator/runtime0. 현재수정본은로컬개발용23이며기존TestFlight23과소스가다릅니다. 이ID는11/18화면수락전temp에서지우지않습니다.

## ALBUI1014A — 애플 사진 앱 스타일 앨범 UI 구현·컴파일 / 실기기 수락 대기 (2026-10-14)
- 현재worktree의신규앨범UI는미커밋이며기존TestFlight23과다릅니다. 날짜/시간·원형back/picker헤더,선택표시·자동센터링하는lazy썸네일strip,전체사진그리드(영상길이),읽기전용정보패널을추가했습니다. 사진tap으로controls표시를전환하며영상의native controls를보존했습니다.
- 원본aspectFit와기존최근Cine처리본identity추적/페이지3개한정/prefetch/local-first·iCloud명시동의·QR·권한거부독립시스템picker를유지합니다. grid/info중영상은pause/비활성화하고thumbnail은current/fast/local-only≤512px이며재요청/화면이탈generation·cancel로늦은다른asset콜백을배제합니다. 새Photos 쓰기/삭제·처리큐 기능은추가하지않았습니다.
- 컴파일: Release native/test build r2 327.240초(589source drift0),touch UI test compile r3 194.054초(589 drift0),normal developer Release archive r4 350.116초(589 drift0),strict signature/XCTest0/acceptance macro off·testabilityNO PASS. r2이후차이는새UItest한파일뿐이며앱/native testsource는동일합니다. 공용foreign lock대기는소유자변경/삭제없이기다렸고동시build/test/install0입니다.
- 새자동검사: local-only/current·cloud미재시도,asset교체late callback무시,disappear image release/callback취소3건;실제라이브러리preview/grid/info읽기전용snapshot1건;grid/info/선택/닫기실터치1건을작성·컴파일했습니다. 실행0이므로PASS로보고하지않습니다. 기존loader/cinematic/paging runtime도이번에는재실행0입니다.
- fresh기기조회:11 잠금/passcodeRequired true·실행중main1;18 CoreDevice4016. 두기기연결/잠금해제/현재작업없음질문을제출했고미답변으로설치·재실행·설정/큐/앨범쓰기0을유지했습니다. native/UI plan준비만했고queued device mutation script0입니다. normal앱이준비됐지만일반실행은기존큐자동재개와분리합니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/ALBUI1014A/commands.txt`·verification.json·각build-result/source/log·prepared-plans.json·11/18-precheck*.json/log. 정상앱normal-release-r4-sealed/ShotGuide.app·normal-app-r4.json,archive BOKKI-CAM-Album-1.0.3-23.xcarchive,검사용release-acceptance-r3-sealed/ShotGuide.app·ui-runner-r3/ShotGuideUITests-Runner.app를보존합니다.
- 재개는fresh사용자작업없음확인을device-work-confirmation.json에기록하고run-device-stage.py의11/18 native→ui를한건씩실행합니다. 각단계fresh lock/baseline/stability/서명·source→test→보존readback→normal app restore를수행합니다. XCTest암호안내는사용자직접입력이필요하며수집/우회금지. 완료한build label은재실행하지않고실패/중단시새label로helper를복사합니다. temp ID는실기기수락전유지합니다.
- 디자인참고: https://support.apple.com/guide/iphone/view-photos-and-videos-iph3d267610/ios . commit/push/TestFlight/심사변경·새simulator/runtime0입니다.

## TFMAIN1014 — main 반영·양 아이폰 설치·TestFlight1.0.3(23) 완료 (2026-10-14)
- 승인된 녹화/처리 개선·리팩토링과 build23을 main 소스commit `5ec1fd716bae0fa7e3b4172303fdb749a6f81e37`으로push했습니다. 대기기록0215957 이후 이번완료증거만 추가push하며 최종main/remoteSHA·clean은artifact final-git-complete.json을 기준으로 합니다.
- 사용자 두기기 작업없음/ASC로그인완료 확인 후 fresh lock·설정/기존파일baseline·설치직전stability 비교·archive source/signature/profile 확인을 수행했습니다.11 설치4.603초/18 설치1.953초 exit0, 양기기 BOKKI CAM1.0.3(23) readback PASS입니다.
- 양기기 prefs/mode-settings 원문SHA 동일.11 support1219/tmp440,18 support1206/tmp619 기존파일 size/mtime 동일·추가변경삭제0. 앱제거/초기화/큐삭제/촬영0. 설치후실행중main app각0이며기존큐자동재개보호로ordinary launch를하지않았습니다. 설치수락을기능검사통과로확대하지않습니다.
- r15b source587 SHA일치 확인후build번호만 변경, native23PASS/7local+2Photos영상decode/126mode-lens/54fresh preview 근거재사용. Release archive137.424초/export32.013초/upload75.643초 성공·배포입력537 drift0·메인/두확장 서명/버전/dSYM·HealthKit없음/Notice PASS. 최초helper의Capture Extensions경로누락을수정한검증으로성공archive를재사용,업로드1회. normal acceptance macro off/XCTest0.
- AppleVALID·upload접수/buildID `c9143d44-b250-46e3-b73a-b57f4d77d950` 일치. BOKKI CAM Internal139빌드/1테스터 IN_BETA_TESTING, ko/en-US 안내등록·기존138빌드/테스터ID/그룹속성/심사선택21 보존.
- 웹로그인복구 후실제그룹23 “테스트 중”·139빌드/1테스터·테스터화면의23설치표시를확인했습니다. 테스터설치표시는기능검사를대신하지않습니다. 기본viewport폭0으로첫캡처실패/좁은fullpage가있어임시1200×900에서readable증거를저장하고viewport를reset했습니다. 테스터연락처원문은artifact에만보존합니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/TFMAIN1014/commands.txt`·api-commands.jsonl·verification.json·web-readback.json·11/18-delivery-result.json·final-git-complete.json. 요약정본 `docs/app-store/TFMAIN1014/verification.json`.
- 산출물: 같은root `BOKKI-CAM-1.0.3-23.xcarchive`, `export/BOKKI CAM.ipa`, `internal-builds-readable.jpg`, `internal-testers-readable.jpg`. 완료upload/group/install helper재실행금지. 별도 OISAU/IP11/RFTOP/ordinary startup·전체UI·latency 미완료는유지하고TFMAIN1014만temp에서제거합니다.

## OISAU1014A — OIS 범위·아이폰11 자동 검증·생성 캐시 정리 (진행 중)

- 공개 제어: SDK27과 Apple 문서에서 독립 렌즈 안정화 setter는 AVCapturePhotoBracketSettings에 한정됨. 일반 photo/video에 독립 OIS On/Off/상태 readback은 없으며, 영상 안정화 Off나 photoQualityPrioritization을 독립 OIS Off로 표시하지 않음. 현재 앱에서 bracket 사용0. 새 bracket 촬영 방식 확장은 선택 질문을 남겼으나 답변 전 기존 모드 검증을 우선합니다.
- 실기기 OIS 조회: iPhone11 Pro/iOS27.0.1의 현재 Photo 포맷에서 후면Wide/Tele bracket OIS support=true, UltraWide/전면Wide/TrueDepth=false. 최대 bracket count8, 일반 native photo upper bound4032×3024. read-only 조회이며 실제 actuator On/Off/물리 흔들림 품질 검증이 아닙니다. 단일서비스의 advertised_modes를 전체제품 지원목록으로 사용하지 않습니다. 근거 ois-capability-audit.json/원문 SDK 및 Apple Markdown.
- 승인 정리: 프로젝트 내부 SwiftPM build/cache7곳+Python cache3곳 삭제. allocated 추정7,130,357,760bytes, freeAfter-freeBefore5,905,776,640bytes. Git 상태·최신r6b봉인앱 SHA 동일; source/resources/device data 삭제0. 고정 Xcode DerivedData, 로그/xcresult/미디어/백업/스토어 검증 JSON(build/validation 포함)/배포 archive 보존. cleanup-result.json에 정확한 경로. 최초 flock+lockf 동시검사는 macOS의 자기 잠금 충돌로 삭제0, 독립 lock확인 후 flock만 유지해 정리했습니다.
- 빌드/설치: r7 Release136.160초/586input drift0/서명 PASS, 사용자 fresh baseline prefs/mode/기존 metadata 일치 및 추가파일0을 확인한 뒤 설치. native18건16PASS/2FAIL. r8b144.261초/동일 입력·서명 PASS·설치·native17건15PASS/2FAIL. 검사 후 설정/mode·기존 파일 추가변경/삭제0. r7/r8b는 developer1.0.3(22), 외부 배포 아님.
- 확정/해결: shared writer가 effectiveCaptureRotationAngle에서 applied angle을 다시 빼던 double rotation을 제거해 r8b에서 세로2160×3840+올바른transform PASS. 일반마이크 channel layout 유지·AAC/tail 검사 PASS. 없는 SF Symbol camera.fill.badge.xmark는 camera.fill로 교체. r7 Auto 사진의 exact-max 기대는 SDK상 upper bound 오해로 확인해 Native request·resolved dimensions·4K 이상 delivered pixels/upper bound 검사를 유지. AVCapturePhotoOutput은 작은 이미지를 반환할 수 있으며 10MP로 upscaling하지 않음.
- 남은 결함: r7 첫4K60Video56.16fps/세로56.62fps, r8b첫Video58.03fps/세로56.30fps 및 Auto30→26.15fps. 초반0.1초대 sample gap이 있고 prepare만으로 해결되지 않았습니다. r9는 private CV pool12 video/96 audio 상한의 비동기FIFO sink로 cold encoder append를 센서 callback에서 분리, PTS/원본크기/색상 attachment 보존, overflow는 성공·FPS 축소로 위장하지 않고 실패. 차단된 mock encoder/FIFO/overflow native 회귀를 추가했으며 아직 실촬영 성공으로 보고하지 않음.
- PTS: r7 HEVC B-frame의 decode-order PTS 재배열과 Auto의 validator0.25초 상한 실패를 확인. shared realtime 경로만 frame reordering을 끄고 기존 Roll writer/validator 기준은 보존; r8b Auto의 PTS 실패가 사라졌습니다. 실제 decoder/full-file FPS·끝부분 검사는 남았습니다.
- r9b 후속: Release64.546초/586input drift0/서명·설치 PASS. native19건18PASS/1FAIL/0SKIP. 일반 Video/Creator4K60 저장 및 bounded FIFO/overflow2 신규 회귀 PASS. 사진동시촬영Video57.10fps/Auto30→25.15fps만남음; 실제packet gap은photo구간50ms/Auto492ms. 방향/native최대요청·resolved delivered/Mono AAC/tail·PTS는PASS. existing prefs/mode·기존metadata추가변경/삭제0. r10은짧은센서gap을same-time-axis held frames로채우며unique/held카운터를따로저장하도록구현중;입력고유프레임60fps로위장하거나사진품질을speed로낮추지않음. 새 pacing policy boundary·FIFO hold tests는미실행. UI core4검사는공용foreign lock600초대기초과로실행0이며native결과와분리한다.
- 진행: r8/r9의 private cleanup 호출·Swift destination label compile error는 공개cancel/SDK importer label로 정정, 실패로그 보존. r9b 빌드 진행. UI inventory223 tests/106 control identifiers는 계획 자료이고 실행 통과가 아닙니다. 카메라조작부/손떨림/LUT UI code hash가r4b와같아 유효한 기존 결과를 재사용; r4b xcresult modern metadata 때문에 단일 UI attachment export는 실패해 원래 결과를 보존했습니다. UI FPS/LUT5/HUD/메뉴·실제 Photos/camera benchmark·rapid DualAspect 원인/최종일반앱 설치는 아직 미완료입니다.
- r11 후속(2026-10-14): Release82.602초/587input drift0·서명·설치 PASS. native22PASS/0FAIL/0SKIP(42.775초), Video/Creator4K60 및 Auto0→활성30FPS 저장 회귀 PASS. 사진동시촬영 preview2초121/120/60프레임, 저장FPS60/60/30. bounded writer pacing은 고유/held 카운터를 분리해 짧은 sensor gap을 반복 프레임으로 채우며 고유60프레임으로 주장하지 않음. 저장본5개 ffmpeg전체decode exit0, 기존 설정/mode/파일 추가변경0.
- UI 환경: r10d core 및 r11 최소smoke 모두 test runner 초기화 중 automation mode60초 timeout으로0테스트 실행. testmanagerd 연결/runner authorization은성공, 실제 screenshot에 XCTest 사용을 위한 iPhone 암호입력 안내 확인. 사용자가 기기에서 직접 입력하도록 요청했으며 암호를 수집하거나 보안설정을 우회하지 않음. ui-automation-state.png 및 ui-smoke-r11-diagnostics 보존. r12는 UI fixture만 변경해현재Auto/Off 메뉴와일치, settings touch fixture의물리opt-in 허용; Release23.232초/build PASS·production소스r11동일. 실행통과는미확인.
- r13b 후속: 버퍼wrapper에서도 source-clock zero를protocol로전달해외부오디오정렬기준누락을수정. 합성회귀포함native23PASS(42.853초)·설치후settings/mode/기존파일추가변경0. r13의async XCTUnwrap compile오류는await/unwrap을분리해r13b5.428초/build PASS.
- 앱내full camera matrix(r13b2):20지원mode·20실물lens전환/5측정가능fresh route창/2×60초preview1801·1800프레임·누락0/10사진Photos저장까지성공. mode median986.731ms/lens1029.432ms/photo798.590ms이며목표latency미달. 원본영상1은4032×3024@30요청에nominal25.4497/257samples10.0967초. Horizon영상2는압축PTS재정렬0.3초가validator0.25초를초과해실패했고직접복사한원본은DTS역행0·ffmpeg전체decode exit0. 사용자백그라운드/잠금증거아님(잠금false·scene전환로그없음);camera error가graphnone으로내려간상태. 새앨범12개및실패영상/tmp/Photos원본보존.
- 전송: 최초direct launch는CLI인자구분자누락으로실행0(exit64),r13b2에서APP -- flags로실제시작. file list9의45초timeout으로monitor만종료했으며app재시작0. 별도read-onlyresume가최종failed report/diagnostics 및보존결과를수집. camera-latest복사는socketclosed error7000으로실패,앱내동일run diagnostics.jsonl을사용.
- r14수정대기:Full sensor>4K픽셀의30FPS도one native source/directwriter로확장(포맷/FPS축소0). Horizon은실제첫processed raster로bounded pool을생성해encoder초기제출을callback밖에서처리하고고유/held를구분. realtime Horizon writer의B-frame재정렬만끄며요청비트레이트/해상도/색상/validator허용치유지. 추가실촬영회귀에실제device formats의최대30FPS raster와Horizon을포함했으며아직성공으로보고하지않음.
- r14 최종 native 단계: Release110.219초/587입력 drift0·서명·설치 PASS. native23PASS/0FAIL/0SKIP(61.683초). 실제5구성 Video4K60/Creator4K60/Auto4K30/최대30FPS 포맷4032×3024/동일포맷Horizon이 각각60/60/30/30/30FPS 저장. 2초 preview120/120/60/60/60프레임. native사진은앞3구성8MP,Full/Horizon12MP이며requested/resolved픽셀일치. Full 일반3024×4032, Horizon1972×2628은기존보정crop계약으로검증. Full 포맷의일반Auto HW안정화active0,4K는active1이므로모든포맷에서HW효과를통과했다고확대하지않음.
- 반복프레임 구분: 사진동시촬영의sensor gap을채운held는14/1/11/9/9,unique source137/139/82/84/71. 출력FPS와고유촬영FPS를구분하며source누락이없다고주장하지않음. r14첨부영상7개ffmpeg전체decode exit0. 물리흔들림/초점/육성품질미검증이며nativeMovieFileOutput 원본도샘플RGB평균0.05로매우어두워화질비교조건이부족합니다.
- r14 실제 Photos 재검증: run-save-standard-r14.py가약10초VideoOnly실행을시작했고새촬영은본검사용입니다. 이후recursive file list3회45초timeout,shallow15초/screenshot15초/lockState10초timeout;연결목록의connected는실제RPC성공을뜻하지않음. 중복조회를계속하지않고monitor PID48061만SIGINT취소,finally자기lock해제·후속Horizon실행0·기기앱종료/재설치0. 실제결과·앨범상태·진행작업을확정못해USB재연결/잠금해제를요청했습니다. after-native-r14/before-save-standard-r14가마지막유효보존근거이며이후상태는미확인.
- 일반복귀 준비: r15는test-only enableCodeCoverage 옵션때문에컴파일전exit64,옵션을제거한r15b 일반Release158.034초/587입력동일·acceptance macro/testability off·BUILD SUCCEEDED. 재사용DD에서남은native XCTest bundle1개를delivery사본에서만제거하고기존Authority와Team에일치하는서명으로재서명/strict-deep검증PASS. 정상사본경로 IP11V1013A/release-delivery-r15b-sealed/ShotGuide.app. 기존설정/큐를보호하려고연결/idle/readback전설치·일반실행을하지않음.
- 추가 정리: 구형sealed apps r6b/r7/r8b/r9b/r10d/r11/r12 및old UI runners r7/r10d 삭제. 캐시10곳과합산free delta5,994,541,056bytes(공용filesystem 측정값),최신14/일반15b·현재설치기준13b·UI runner12·source manifests/로그/xcresult/미디어/백업/archive 보존. XCTest bundle 삭제는별도이며회수량합산에포함하지않음.
- 남은 수락: 모든지원UI메뉴/화면·FPS/LUT5/HUD검사,실제수정후Photos/readback,rapid DualAspect frame0재현/회귀,mode latency0.35/0.6초목표(기존median986.7ms),일반앱복귀. UI 새실행0이며앞선같은소스의유효결과만제한적으로재사용. 전체완료로보고하지않고temp IDs를유지합니다. source/context 정본 OISAU1014A/progress.json·coverage-status.json;백그라운드예약/late install script 실행0.
- 연결 복구/Photos수락: 일반Release 준비후읽기전용최종lockState가성공해앱재시작0으로새run B0A27590을no-recurse목록과baseline차분으로식별. 기존일반probe는완료상태였으며실제Photos1개/3024×4032/30FPS/10.1233초/PTS역행0/audio1·AV시작오차23.3ms·프레임최대간격33.33ms. Horizon후속10초도completed/Photos1개/1972×2628/30FPS/PTS0/audio1·시작오차0·최대간격33.33ms. 두실제Photos사본ffmpeg전체decode exit0. after-save-standard/after-save-horizon 설정/mode/기존파일추가변경0. timeout을앱저장실패로오인하지않고완료결과를회수했습니다.
- 일반설치: fresh idle/설정·파일/추가파일0·unlock·SHA를확인한뒤normal15b설치11.321초/readback1.0.3(22)/보존PASS. 기본시작에서기존사용자큐가자동재개될수있어일반실행은미수행. 화면인증과독립적으로할수있는mode-pair/rapid-burst 회귀를마무리하려acceptance14로임시재설치했고검사종료후normal15b로복귀예정입니다.
- mode-pair/최종복귀: r14 새검사126mode transitions/요청·실제lens불일치0,측정가능fresh preview54/54 PASS,latest-request burst9/9·lens불일치0,status completed. 앞선DualAspect0프레임은이번미재현이며근본원인이해결됐다고확정하지않음. graph-ready median1851.854ms로속도목표미달,이전다른fixture와직접성능개선비교하지않음. after-mode-pair prefs/mode/기존파일추가변경/삭제0. fresh idle·추가파일0·unlock·SHA확인후일반15b최종설치11.825초/readback1.0.3(22)·after-normal-final 보존PASS. 기기process조회에서ShotGuide0,테스트flags실행종료확인. 일반launch는사용자의기존큐자동재개를보호하려미수행.
- 최종 미완료: UI모든지원메뉴/FPS/LUT5/HUD화면은XCTest용기기암호입력대기(이번새UI0실행). 자동화가능한독립native/Photos/mode검사는마쳤으며UI인증완료후새baseline/새label로추가검사. 사용자실물조작/18/simulator/Git/외부배포0. 전체완료로temp를지우지않고native범위와UI미실행을분리합니다. ordinary startup과latency목표도대기입니다.
- 실행 명령/근거: /private/tmp/SG2801-devlogs/OISAU1014A/commands.txt, cleanup-result.json, ois-capability-audit.json, native-r7-summary.json, native-r7-video-timing-readback.json, ui-control-surface-matrix.json. 실제 build/install/test 명령은 /private/tmp/SG2801-devlogs/IP11V1013A/commands.txt 및 build-r7/r8b/r9b.py·resume-native-r7/r8b.py, 해당 xcresult/log/source manifest. 18·simulator·Git commit/push·스토어/TestFlight 변경0.

## IP11V1013A — 아이폰11 전 모드 검증·문제 수정 진행 기록 (2026-10-13)

- 대상: 사용자 연결·잠금 해제·작업 없음 확인을 받은 iPhone11 Pro/iOS27.0.1. 초기1.0.3(20) → 개발 Release1.0.3(22) 설치/readback, 시뮬레이터·18·Git commit/push·외부 배포0. 기존 미커밋 리팩토링을 보존했습니다.
- 빌드: acceptance r1 245.180초/r2 92.280초, 입력586개 hash drift0·strict codesign PASS. 고정 DerivedData/jobs2/공유 owner lock 사용. 전체 native r1은327.790초,808건 중772 PASS/10 FAIL/26 SKIP입니다. build/install을 기능 통과로 취급하지 않습니다.
- 보존 예외: 최초 설치 후 prefs/mode bytes·기존 support/tmp metadata 동일. r1 native 후 기존 사진 manifest35개의 mtime 변경을 발견했습니다. 변경된 경로는 manifest뿐이며 기존 파일 삭제0·prefs/mode bytes 동일·기존 tmp 변경0. 갱신 시각은 전역 DeferredPhotoJobStore를 사용하는 미래 schema 테스트와 일치합니다. 현재 manifest는 completed/blocked가 섞여 있어 전부 완료 기록이라고 단정하지 않습니다. 검사 전 manifest 원문은 복사하지 않아 의미 동등성/원래 내용 복원은 확정할 수 없습니다. 원본 기록을 임의 복원하거나 timestamps를 숨기지 않습니다.
- 수정: 미래 schema 테스트를 전용 임시 store로 격리, 동일 checkpoint bytes면 manifest atomic 재기록 생략(실제 변경 저장은 유지), 새 queue-isolation opt-in이 성능 probe를 recording-repeat로 우회하지 않도록 분리. checkpoint 보존/변경 저장 및 isolation 회귀 검사를 추가했습니다. 현재35 manifest는 읽기 전용으로 백업했습니다.
- 테스트 정정: 일반Photo single-frame/명시stacking3, 통합Auto resolved stabilization1/6, 지도 fade overscan·pixel rounding 계약에 맞게 기대값 보완. HUD OCR은 English locale fixture로 재검사합니다. 이 정정을 제품 성능 개선 수치로 보고하지 않습니다. STBAUT 프레임 부족은 진단 첨부를 보강해 원인 조사 중입니다.
- 초점: 초기 MultiPhoto AF/AE2초 settle 실패3회; 피사체가 가까운 책상이고 tele minFocus400mm가 확인되었습니다. 사용자가50cm 이상 재배치해 같은 정책으로 재검사합니다. 일반Photo native single-shutter는 PASS이나 optical AF 전체 수락과 별개입니다.
- 집중 native r2:25건 중22 PASS/3 FAIL/0 SKIP(70.132초). 미래 schema 테스트17.414→0.053초는 사용자 큐를 건드리지 않는 fixture 격리 효과이며 제품 처리 성능 개선 수치가 아닙니다. checkpoint 보존/변경 저장 신규2건 PASS. r2 종료 후 prefs/mode bytes·기존 support/tmp 추가 변경/삭제0입니다.
- 실제 UI r2:5건 중2 PASS/3 FAIL(284.385초). 제공되는6모드(video/dualCapture/multiPhoto/creator/photo/portrait)의 실제 준비·센서 메뉴 순회 및 legacy macro off에도 아이콘 부재 PASS. FPS 테스트는 준비 완료 전 메뉴 조작 뒤Photo 화면에서 FPS를 찾지 못했고, 전환 테스트는 미지원Cine를 요구했으며 LUT 테스트는 다른 ScrollView를 스크롤했습니다. 실패를 보존하고 준비 readback/지원 목록/명시LUT list scope로 재검사합니다. 제품 결함 확정이나 전체 기능 완료로 보고하지 않습니다.
- r3 준비: 실제 MultiPhoto r2는3회 중2회3원본(4032×3024)/1회AF stable deadline 실패. 새 still graph는최대5초, 기존 preview reuse는2초를 적용하고150ms·lens 이동·AF/AE 기준 유지. 실제로 안정되면 즉시 촬영하며 항상5초 기다리지 않습니다. pure policy8 PASS(신규2 포함), physical 재검증 대기. 지도 native geometry는1pixel 범위의 UIKit rounding을 기대값에 반영하며 좌표 비교도 같은native pixel 범위를 적용합니다.
- STBAUT r2 원인: 시험용 구형 systemAuto가data active3/hardwareCost1.037로 바뀐 뒤before/after sequence34동일·프레임0, Cannot Record(-11872) 기록. 이 실패는 현재 통합Auto의 정상 경로가 아니라 legacy 비교 분기입니다. r3에서는 불가능한legacy baseline을measurement_valid=false로 남기고 정상 설정으로 재시작해 optimized 프레임 및 녹화 규격을 필수 검증합니다. baseline 실패를 성공 비교나 latency 개선율로 계산하지 않습니다.
- r3 native(2026-10-14):5건 중4 PASS/1 FAIL,106.321초. MultiPhoto cold3/3·tele first/AF point 유지·native Photos3원본 JPEG coding payload/4032×3024 일치 PASS. Auto Video/Creator/Omni 프레임과4K30 HEVC3녹화 PASS. 센서→콜백 median92.038~93.615ms/p95≤95.383ms로 실제 화면 전체 지연과 구분합니다. Omni legacyAuto 비교만 유효(1592.534→92.038ms); plain Video/Creator legacyAuto0frame은measurement_valid=false이며 개선율 계산 제외. 이전 통합Auto 구현의 현재 동작 검증이지 이번 신규 성능 개선 수치가 아닙니다.
- r3 저장본:3MOV 모두host ffmpeg fullvideo/audio decode PASS. standard/Creator30.0fps·monoAAC,Omni29.677fps·stereoAAC48kHz(3초 clip)입니다. 실제 육성·야외 소음 청감/물리 흔들림·실물 회전은 사용자의 “자동 검사만” 요청으로 수행하지 않습니다.
- 지도 r3: 폭540 카드의 native map 높이675.333pt와 snapshot675pt의차이1nativepixel. radar0.166667pt·100km/h의0.471977m(현재m/pt로 환산하면동일1pixel)입니다. 고정10cm 기대값을worldunits의1nativepixel로 바꿔 순수extent 비교를 유지하는 재검사 대기입니다. 제품 지도 geometry를 바꾸지 않았습니다.
- UI r3:5건 중2 PASS/3 FAIL,169.678초. Auto 실제f값/아이콘과Portrait controls·Photo 격리 PASS. FPS는준비readback을기다려도4K60 선택후actualmodePhoto/active30으로재현되어graph실패 fallback의현재로그를읽어원인확인합니다. 모드전환은미지원Cine 제거후중복Video 선택이중앙셔터와겹쳐안전guard로멈췄으며중복동일모드는재탭하지않도록보완합니다. LUT list scope는확인됐으나row visibility 판정 실패로AX/실제화면을조사중;검사 실패를제품성공으로바꾸지않습니다. r3native/UI후prefs/mode bytes·기존파일추가변경/삭제0입니다.
- r4b native:지도와읽기전용최근 graph 실패readback2 PASS(31.249초). UI r4b는7건 중4 PASS/3 FAIL(827.167초):모드전환,실행10회,지도step/가로상한,배경On/Off PASS; 지도edge resize는AX isHittable guard 실패, LUT5는보완이동명의다른함수에잘못적용되어실제대상은원래guard를계속실행한실수로확인해원복·정확한함수scope로정정했습니다. 제품LUT결함으로확정하지않습니다.
- r4b mode benchmark:7 underlying modes directed126개 모두requested/resolved/lens 일치,기존sample-route의fresh preview54개 완료. 같은family60개median1635.326ms/p952530.823ms,cross66개median1807.729ms/p952651.283ms(목표미달). 마지막burst_dualAspect에서5초간frame0→startupPhoto fallback,전체run FAILED. partial통계를완료benchmark나신규성능개선으로보고하지않습니다. 실패당시thermalserious/footprint83,429,408bytes/peakRSS316,489,728bytes; captures0/Photos쓰기0. 설정/기존파일추가drift0. `/mode-benchmark-r4b-device/diagnostics.jsonl`의seq12100~12171에서frameconsumer와generationbinding정상·Tele4032×3024@30/hardware.7533/first-frame timeout을확인하며추가원인은미확정입니다.
- r5 4K60 재현:Movie+Data previewSized=true도hardwareCost2.0/실제frame0으로실패해proxy candidate는채택하지않았습니다. SDK AVError.h의-11872=AVErrorSessionHardwareCostOverage와AVCaptureSession.h의Movie+Data예산계산계약을확인했습니다. r6는한full-size Data출력을preview와기존HorizonLockRecorder의무변환writer가공유하도록검증중입니다. Roll/Omni/시간간격writer는제외하고선택FPS/해상도·일반AAC/NativePhoto출력은유지,clock epoch와stop drain을명시합니다. 아직제품성공으로보고하지않습니다.
- 빌드이력:r4 UI진단문자열의SDK교체오류→String(describing:)정정후r4b37.321초 PASS. r5 156.747초 PASS. r6 internal graph initializer 사용으로47.196초 FAIL→패키지policy의default-preserving sharesMovieData 인자로구현하고r6b129.346초 PASS/586input drift0·strict signature. 모든실패로그와봉인앱은보존합니다. 새4K60transport의native/저장본/UI수락은진행중이며TestFlight22에반영한것은아닙니다.
- r2 설치 후 비교: r1 이후 알려진 상태를 기준으로 prefs/mode bytes 동일·기존 support/tmp metadata 추가 변경/삭제0 PASS. 최초 r1 보존 실패는 별도 기록으로 계속 유지합니다.
- 후속 보존 확인: after-install-r6b에서 설정5키·mode profile 변경 및 새 멀티카메라 take가 발견되어 검사 재실행을 중단했습니다. 사용자가 직접 사용했고 지금 작업 없음으로 확인했으므로 현재 값/영상은 보존하고 이를 새 기준으로 삼습니다. native-r6b는 보존 guard에서 시작 전 중단되어 실행0입니다. 공유writer 표준 오디오 전달 누락을 코드 점검으로 보완하고 audio track/끝부분 필수 회귀를 추가했습니다.
- 승인 정리: cleanup-proposal.json의 중복 생성 사본11개만 삭제, freeAfter-freeBefore=1,112,702,976bytes. 최신release-acceptance-r6b-sealed 앱 binary SHA 동일·보존 PASS. 이전 product 사본은 사용자 승인으로 폐기했으며 로그·xcresult·미디어·소스·배포 archive·기기 자료는 보존했습니다. cleanup-result.json이 정확한 경로/검증 근거입니다.
- 후속 상태 (2026-10-14T01:47:35.363074+09:00): 공용lock타소유15분대기초과로r7 build 시작0/설치0/검사0. 자체 대기중기기예약만취소, 타프로세스·lock중단/삭제0. r6b가마지막설치본이며추가오디오/Auto·consumer탈착/전체해상도buffer·HUD보이는handle·benchmark저장정책fixture 보완은r7소스대기입니다. 기존manifest35개가r1이후백업과bytes SHA35/35동일이며최초의미baseline부재는해소되지않습니다. before-resume-r7설정/mode bytes·기존파일metadata보존PASS. 검증준비를실기기통과로보고하지않습니다.
- 실행 명령: `/private/tmp/SG2801-devlogs/IP11V1013A/commands.txt`; helper `build.py`, `build-r2.py`, `prepare-native.py`, `prepare-native-r2.py`, `run-native.py`, `run-native-r2.py`, `preservation.py`. artifact `native-all-r1.xcresult`, `native-all-r1-summary.json`, `after-native-r1-preservation.json`, `current-existing-manifest-index.json`, `release-acceptance-r2-sources.json`, `after-install-r2-preservation.json`. UI/실제 Photos 저장본·전체 benchmark·최종 인자 없는 설치/실행은 아직 미완료입니다.

## REVST1013A — App Store 심사 상태 조회 (2026-10-13)

- 2026-10-13 15:45:46 KST API 읽기 전용 확인: BOKKI CAM1.0.3의 버전·현재 제출 모두 `WAITING_FOR_REVIEW`, 심사 선택 build21(`7f9eda58-d46c-4453-ae60-96305d0aad37`). 제출 시각 2026-10-12 01:08:45 KST, 승인 후 자동 출시 `AFTER_APPROVAL`입니다.
- TestFlight22 배포와 App Store 심사21은 구분합니다. 심사 취소/교체/재제출, 기기/앨범/설정/큐·소스·Git 작업은 수행하지 않았습니다.
- 실행 명령 `/private/tmp/SG2801-devlogs/REVST1013A/commands.txt`; 근거 `verification.json`, `versions.json`, `selected-build.json`, `review-submissions.json`, `api-commands.jsonl`은 같은 artifact root에 있습니다.

## TFBLD1013A — 리팩토링 포함 TestFlight 1.0.3(22) 내부 배포 완료 (2026-10-13)

- 요청/결과: 현재 RFTOP1013A 리팩토링을 포함한 **BOKKI CAM 1.0.3(22)** 업로드·Apple `VALID`·`BOKKI CAM Internal` `IN_BETA_TESTING` 완료. 업로드 접수 UUID와 실제 build ID는 `e3ad1424-0c5d-4bfa-95cc-2d53dd96ddf3`로 일치합니다.
- 사전/소스: live ASC의 1.0.3 최신21을 확인한 뒤 8개 configuration의 build만22로 증가했습니다. 379개 기존 입력 중 project 파일의 build 번호 외 차이가 없어 RFTOP의 호스트17 PASS·Debug build-for-testing 결과를 재사용했습니다. 배포 입력536개가 archive 전후·upload 전후 모두 hash drift0입니다.
- Release: 공유 owner lock을 기다린 뒤 고정 DerivedData/jobs2로 archive **174.825초**, export **32.379초**, upload **71.851초**, 모두 exit0. 메인과 두 extension의 1.0.3(22)·strict/deep 서명·binary/dSYM UUID 일치, iPhone 전용/Watch 제외·HealthKit 연결 및 entitlement 없음·GPU continued-processing·One Euro/MediaPipe 고지를 확인했습니다.
- 검사 보완: 최초 archive 자체는 성공했으나 helper가 capture extension의 `Extensions/`를 빠뜨려 검증 assertion이 멈췄습니다. `PlugIns/`와 `Extensions/`를 함께 확인하도록 helper만 정정하고 성공 archive를 재사용했습니다. 재빌드0·중복 업로드0이며 원본 로그와 `verification-path-correction.json`을 보존합니다.
- TestFlight: 한국어/영어 테스트 안내를22에 등록하고 동일 내부 그룹에 추가했습니다. API와 실제 웹에서 **138빌드·테스터1명·22 “테스트 중”** 확인. 테스터 화면에는 “설치됨 1.0.3(22)”가 표시되며, 이는 웹 readback으로만 기록하고 기기 기능검사로 확대하지 않습니다. 기존137빌드·테스터ID·그룹 속성 보존을 비교했습니다.
- 웹: 사용자 로그인 완료 답변 후 확인했습니다. 중간 `No l10n response data`로 문구가 비던 화면은 TestFlight 기본 메뉴를 다시 열어 복구했고, 최종 빌드/테스터 AX·스크린샷 모두 확보했습니다. 테스터 연락처가 포함된 원문은 artifact에만 두고 Git에는 넣지 않습니다.
- 범위/제한: main 기준 `4b5f8b6` 위 미커밋 리팩토링을 포함합니다. 이번 commit/push·App Store 심사 변경0. 심사 선택 build21 ID 동일 readback. 기기 설치/실행·실기기 검사·앨범/설정/큐 변경0이며 RFTOP1013A와 기존 실기기 수락 대기를 유지했습니다.
- 명령: `/private/tmp/SG2801-devlogs/TFBLD1013A/commands.txt`·`api-commands.jsonl`. archive는 `release.py`, 완료 archive의 검증/export/upload 재개는 `release-resume.py`, Apple 처리는 `poll-processing.py`, 그룹 등록은 `finish-internal.py`. 완료한 mutation helper를 재실행하지 않습니다.
- 산출물: `/private/tmp/SG2801-devlogs/TFBLD1013A/BOKKI-CAM-1.0.3-22.xcarchive`, `export/BOKKI CAM.ipa`(21,610,641bytes, SHA256 `a10a3a0cdc276f434e8ecca03295084b696b487b3796a1453db642e9b25cc4e8`), `internal-builds-final.jpg`, `internal-testers-final.jpg`, `verification.json`. 요약 정본은 `docs/app-store/TFBLD1013A/verification.json`입니다.

## RFTOP1013A — 상위 10개 리팩토링 구현·호스트/iOS 컴파일 통과 (2026-10-13)

- 기준: main `4b5f8b6`, 시작 worktree clean. 촬영·저장·품질/UI 계약을 유지하는 10개 책임으로 한정했습니다. 구현은 완료했으며 양 실기기의 실행·저장본 수락은 대기입니다.
- 결과: 순수 정책 XCTest **17 PASS / 0 FAIL** (retry 5, cache 5, cadence 7). 호스트는 실제 production/test source symlink를 사용했고 stub·소스 사본이 없습니다. 이후에는 import만 보완되어 같은 17건 결과를 재사용했습니다.
- iOS: Xcode 27.0(27A266a), 고정 DerivedData, jobs 2, Debug `build-for-testing` r3 **TEST BUILD SUCCEEDED** / exit 0 / 95.674초. 입력 379개 hash drift 0, app strict/deep codesign PASS. 앱·테스트 컴파일/서명이며 기기에서 테스트를 실행했다는 뜻은 아닙니다.
- 구조: `CameraProcessing.swift` **3,673 → 1273줄**. 렌더링 7개 본문 SHA 동일, 전체 선언 54개 및 Omni 진단 필드 58개 유지. 신규 production 7개·native test 1개가 원래 타깃에 등록되었고 CameraCore source 3개 추가 외 패키지 의존·빌드/버전/서명 설정 변화 0.

| 순위 | 책임 | 구현 |
|---|---|---|
| 1 | 사진·영상 재시도 | `CaptureProcessingRetryState` — 두 큐의 재시도 3회·2/4/6초 대기·표시 규칙을 공통 값 타입으로 이동. 카운터는 각 actor가 소유하며 사용자 재시도·저널·대기 위치는 유지. |
| 2 | 완료 결과 캐시 | `CaptureCompletionCache` — dictionary/order 이중 상태를 FIFO 캐시 한 곳에서 관리. 기존 32건 한도, 갱신 시 순서 보존, 삭제·Photos readback 무효화 유지. |
| 3 | 옴니 프레임 간격 통계 | `VideoArrivalCadence` — host/PTS 누적 필드와 10개 샘플 한도를 분리. 같은 recorder lock에서 숫자를 누적하고 종료 때 기존 로그 문자열로 변환. |
| 4 | Dual Aspect 내보내기 | `DualAspectVideoProcessor.swift` — 두 화면의 crop·해상도·회전·export와 readback 경계 분리. |
| 5 | 사진 LUT | `CameraPhotoLUTRenderer.swift` — RAW review·사진 LUT·shared quality bridge 호출을 독립 파일로 분리. |
| 6 | 영상 색 공간 | `CameraVideoColorProfile.swift` — 픽셀/track color 태그·SDR/HDR preview adapter 분리. |
| 7 | HUD 합성 | `RideHUDVideoProcessor.swift` — HUD layout·overlay cache·telemetry compositing·export 분리. |
| 8 | Depth·SW 조리개 | `PhotoDepthMapNormalizer.swift` — depth normalization과 기존 aperture renderer를 함께 분리. |
| 9 | 시네마 배경 LUT | `CinematicBackgroundLUTRenderer.swift` — 사진 orientation·subject/depth mask·영역 LUT·SW aperture 처리 분리. |
| 10 | 시네마 LUT 영상 | `CameraLUTVideoProcessor.swift` — disparity 공급자·mask readback·LUT movie export를 같은 수명 경계로 분리. |

- 보완 이력: r1은 이동된 선언의 직접 import, r2는 기존 ImagePipeline 재수출에 기대던 본문 타입 import 누락으로 실패했습니다. 선언 소유 모듈을 대조해 CameraContracts/CameraPreviewKit/CameraQualityCore/CameraQualityRender/CameraMediaProcessing을 직접 명시했고 r3 성공을 확인했습니다. render body 변경 0; 원래 실패 log와 `import-repair.json`을 보존했습니다.
- 실기기: 11 Pro iOS 27.0.1은 최종 `passcodeRequired=true`, 18 Pro Max는 `tunnelState=unavailable`. 11의 복사 로그는 2026-10-11의 마지막 종료 기록이므로 현재 idle 근거로 사용하지 않았습니다. 현재 작업을 확정할 수 없어 설치·종료·촬영·Photos/큐 변경 0입니다. 두 기기 대상 검사는 temp에 남겼습니다. simulator 생성·사용 0.
- 보존/제한: settings/manifest/Photos 식별자·render 품질·재시도 예약 시점 유지. 순수 구조 변경이며 실기기 FPS·지연 개선을 주장하지 않습니다. 기존 TestFlight/App Store 21과 이번 로컬 개발 변경은 별도입니다.
- 명령: `swift test --package-path /private/tmp/SG2801-devlogs/RFTOP1013A/host --jobs 2`; 실제 Xcode·device read-only·검증 명령은 [RFTOP1013A/commands.txt](/private/tmp/SG2801-devlogs/RFTOP1013A/commands.txt). 실행 recipe: `/private/tmp/SG2801-devlogs/RFTOP1013A/build.py r3` (기존 결과를 덮어쓰지 말고 새 실행 label 사용).
- 산출물: [RFTOP1013A/verification.json](/private/tmp/SG2801-devlogs/RFTOP1013A/verification.json), `render-extraction.json`, `extraction-check.json`, `contract-check.json`, `project-registration-check.json`, `host-test.log`, `host-result.json`, `build-r3.log`, `build-r3-result.json`, `build-r3-sources.json`, `build-product.json`, `device11-lock-final.json`, `devices-final.json`. 고정 경로 앱: `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app` (source/binary SHA readback 후 사용).

## TFREL1012A — 2026-10-12 main 반영·TestFlight21·심사 교체 완료
- 결과: 소스 main 커밋 `70edc300237dc121a136de98cf7cc8ccc85b5918` push/원격 SHA 일치·clean 확인 후 BOKKI CAM1.0.3(21)을 업로드했습니다. Apple VALID, BOKKI CAM Internal137빌드·1테스터·IN_BETA_TESTING 및 실제 웹 빌드21 “테스트 중”/테스터 노출 PASS. 최종 결과 문서 커밋/푸시·clean은 artifact `final-git.json` 기준입니다.
- 심사: 직전1.0.3(18)는 WAITING_FOR_REVIEW였고 교체 직전에도 확인했습니다. 새21의 VALID/Internal 반영 이후 기존 제출을 취소해21을 선택하고 재제출했습니다. 새 submission `3936fbf6-7754-4e2c-b751-a26dcb58d9c1`, 제출 2026-10-12 01:08:45 KST, API·실제 배포 화면 모두1.0.3(21)/WAITING_FOR_REVIEW입니다. AFTER_APPROVAL 자동 출시를 유지했으며 아직 App Store 승인·공개 완료는 아닙니다.
- 변경/보존: 기존 옴니 소음·PCM/성능·시네마 앨범·손떨림 개선을 커밋했습니다. STBAUT1011의551 source 중550동일, 나머지 project 파일은 앱/확장/Watch8설정 build20→21만 변경했음을 정규화 SHA로 확인했습니다. marketing1.0.3 유지. Python bytecode2개는 .gitignore로 제외하고 디스크 파일은 보존했습니다.
- 검증 재사용: 같은 소스의 호스트43·18 native21고유/22실행·4K30 저장본3개·Release 일반 실행/설정·기존 큐·파일 보존 근거를 재사용했습니다. 실제 손흔들림·화면 전체 지연,11 추가검증,PERF 장시간/LUT 저장 정책 제안은 별도 대기입니다. 이번 기기 조회/설치/실행/촬영·Photos/설정/큐 쓰기·simulator/runtime 작업0이며21 TestFlight 클라이언트 설치는 하지 않았습니다.
- 배포 검증: owner.pid+owner.json 공용 lock·고정 DerivedData·jobs2로 archive173.478초/export16.890초/upload70.296초 모두 exit0.551source/580archive inputs drift0, 앱·확장3개1.0.3(21)·strict signature·dSYM UUID/HealthKit 부재·GPU entitlement·iPhone-only/Watch 제외 PASS. MediaPipe Apache-2.0 고지의 실제 archive bundle 포함 PASS.
- IPA:21,613,458bytes, SHA256 `1051aadd7eff23193f54b031807f9a840a93a78530ea3c31ef546644780d4960`. Delivery UUID와 processed build ID `7f9eda58-d46c-4453-ae60-96305d0aad37` 일치·정확한app1.0.3(21)/업로드 시각 대조 PASS. 업로드1회, 중복 업로드0.
- 스토어 보존:10locale 텍스트/제목·20스크린샷 ID/파일명/크기/checksum/이미지·앱 식별자·출시 설정은 교체 전/직전/후 동일합니다. 심사 notes의 Build21 및 변경 내용만 갱신했고 HealthKit/CareKit 삭제 안내·contact/demo 설정은 보존했습니다. TestFlight ko/en-US 설명만 새21에 반영하며 기존 빌드/테스터 ID/그룹 속성은 보존했습니다.
- 웹 후속 완료: 대표님의 로그인 완료 후 빌드19·20도 같은 그룹에서 “테스트 중”과 테스터1명 노출을 확인했습니다. TFMAIN1010/TFOMNI1010의 남은 웹 gate와 본 요청만 temp.md에서 제거하고 다른 기능 수락은 유지했습니다. 웹에 표시된 테스터의 마지막 설치는20이며21 클라이언트 설치/실행 증거로 사용하지 않습니다.
- 감사 기록: 최종 mutation audit가 Apple이 미리 만든 beta localization의 PATCH를 처음에 허용하지 않아 기록 단계에서 중단됐습니다. 새21에서 읽은 정확한 localization ID와 예정된 ko/en-US 내용만 허용하도록 보완 후 PASS. 이 보완으로 추가 서버 mutation은 없으며 `finalize-audit-initial.json`에 보존했습니다.
- 명령/산출물: `/private/tmp/SG2801-devlogs/TFREL1012A/commands.txt`·`api-commands.jsonl`·`verification.json`·`processing-readback.json`·`internal-readback.json`·`internal-web-readback.json`·`review-result.json`·`store-web-readback.json`·`store-metadata-preservation-after.json` 및 `docs/app-store/TFREL1012A/verification.json`. Archive: `/private/tmp/SG2801-devlogs/TFREL1012A/BOKKI-CAM-1.0.3-21.xcarchive`; IPA: `/private/tmp/SG2801-devlogs/TFREL1012A/export/BOKKI CAM.ipa`. 웹 screenshot/연락처 포함 원문은 artifact에만 보관하고 Git에는 넣지 않았습니다.

## STBAUT1011 — 2026-10-11~12 손떨림 방지 통합·Auto 지연
- 상태: 구현·호스트43개·아이폰18 native21개 고유 검사(22실행) PASS. 최종 Release 설치·일반 실행·화면 및 설정/기존 데이터 보존 PASS. 실제 손흔들림·화면 전체 지연 수락은 남았습니다.
- 원인 재현: 시스템 Auto는 실제 active5(extended enhanced)를 선택했습니다. 동일 아이폰18, 3840×2160@30 입력의 capture PTS→host callback 중앙값이 Video1569.11ms / Creator1569.25ms / Video+Omni1572.71ms였습니다.
- 해결: UI Off/On 두 선택으로 통합. 구버전 strength/choice는 계속 decode하며 활성 값의 실행 의미만 unified Auto로 정리합니다. 현재 센서 포맷에서 lowLatency(6)→standard(1)를 명시적으로 선택합니다. 둘 다 없으면 Off readback과 미활성 표시로 드러냅니다. 해상도/FPS/HDR를 내려서 성공 처리하지 않으며 손떨림 토글에 의한 maximum format 자동 재선택을 제거했습니다. MultiCam resource fallback도 cinematic lookahead를 다시 선택하지 않습니다.
- 실기기 지연: 수정 경로의 active1(이 포맷에서는6 미지원), 중앙값 Video65.22ms / Creator65.36ms / Video+Omni68.68ms, p95 각각69.26/69.98/73.38ms. 약95.6~95.8% 감소입니다. 센서 프레임 도착 계측이며 디스플레이 전체 photon-to-photon 지연 수치는 아닙니다.
- Open source: MediaPipe `OneEuroFilter` / Apache-2.0 / `e55df516de42abfd97d2ddf51f07e20716733bbb`를 Swift로 이식했습니다. 기존 Horizon gyro 경로의 trajectory smoothing에 사용하고 hardware EIS와 중복 적용하지 않습니다. filter 자체는 전체 영상 안정화 라이브러리가 아니며 HW Auto는 AVFoundation입니다. 원본 LICENSE와 수정·출처 고지를 CameraCore resource bundle에 동봉해 Debug 앱 포함을 확인했습니다. Gyroflow는 GPLv3 App Store exception/source 조건과 offline calibration 워크플로를 확인하고 직접 포함하지 않았습니다.
- Gyro 보정: 기존 cosine knee가 큰 흔들림에서0으로 돌아가는 동작을 monotonic saturation으로 교체. 센서 FOV/zoom·방향·미러를 사용하고 현재 roll+fixed crop의 실제 여유로 한정합니다. 별도 crop/raster 축소 없이 CI 수평 프레임도 translation을 렌더하도록 수정했습니다. 기존 motion history를 사용해 영상 프레임 시각의 angular rate를 보간하며 stale/gap에서 적분을 재시작합니다.
- 호스트: 최종 `host-tests-delivery.log` 43 PASS/source drift0. `motion-host.log`는 frame-time interpolation·expired/gap/exact/trim/reset PASS. 30/60fps stationary input의 진폭 비0.1469/0.1478, 빠른 pan 추종 지연41.34ms, 1,000,000 filter calls23.55ms(이 Mac, 참고). 합성 gyro shake의 분산 감소·모든 roll의 source 경계·timestamp/missing input/reset 회귀를 확인했습니다. 초기 테스트의 RMS는 고정 framing offset까지 포함했으므로 motion variance 기준으로 수정했고 재검증했습니다.
- 실기기: `18-native-r1.xcresult`9 PASS(실제 카메라, CI/Metal translation, 4K30 저장); `18-native-final.xcresult`10 PASS(통합·마이그레이션·format 정책); 최종 `18-native-motion.xcresult`3 PASS(gyro 보간/공백, roll 과거 프레임, CI/Metal translation 재검증). 21개 고유 검사·22실행, 최종FAIL/SKIP0입니다. 중간 r2a는 기존 High/Action 기대값2개가 달라 실패했으며 통합 Auto/기존 일반 Video 규칙에 맞게 수정 후 클래스 전체10 PASS입니다.
- 저장: Video/Creator/Omni 각1개, HEVC3840×2160@30,3.10/3.17/3.11초. 세 MOV의 AAC 포함 전체 ffmpeg decode exit0; Photos 저장 없이 시험 산출물만 유지했습니다. `saved-video-validation.json`, `18-omni-recording-frame.jpg` 확인.
- 빌드/설치: 최종 Debug23.297초·Release167.041초, 각각551source drift0/strict signature PASS. `release-delivery/ShotGuide.app`는1.0.3(20), binary SHA `e3ddaef4def6eedef426eb8bfbcb9f4b7908a93749053f2ff74a6151a2a75f87`. Release의 MediaPipe 고지/Apache license resource 포함도 확인했습니다. 아이폰18 설치 exit0, args=[] 일반 실행 PID48752, `18-final-app-readback.json`의 developer app1.0.3(20)/bundle URL과 실행 URL 일치, `18-release-normal.png`에서 기존 Cinematic 카메라 화면/실내 피사체 확인. 새 버전/업로드/Git 작업은 없습니다.
- 보존: 최초→최종 일반 실행까지 preferences semantic0·mode-settings bytes 동일·기존 support/tmp 파일 내용 metadata 변경/삭제0·support 추가0. native 실행이 만든3 MOV/coverage 파일만 tmp에 추가했습니다. OS container protection extended attributes 변화3건은 내용 변경과 별도로 기록합니다. 이전75분 중단 녹화 원본/큐를 지우거나 재생성하지 않았습니다. `18-initial-to-after-release-normal-preservation.json`.
- 빌드 환경: 시간 정렬 보완 전 중간 Release는 소유 프로세스만 취소했습니다. 이후 dependency manifest/xcframework 부재로 Debug가 compile 전 exit74였고, 고정된 official package revision/ZIP checksum을 확인해 비활성 ShotGuide DerivedData의 해당 경로만 복구했습니다. 외부 빌드/lock은 건드리지 않았고 부분 artifact도 보존했습니다. `dependency-recovery/result.json`·`build-debug-motion-restored-result.json`. 최종 회귀→Release→설치는 owner-aware transaction lock으로 순차 실행하고 소유 lock만 해제했습니다.
- 근거: `/private/tmp/SG2801-devlogs/STBAUT1011/commands.txt`, `verification.json`, `delivery-result.json`, `assessment.json`, `18-latency-recording-readback.json`, `host-source.json`, native summary/xcresult, `release-delivery-sealed.json`. 실행 helper는 `final-delivery.py`이며 단계별 명령은 commands.txt에 있습니다.
- 남음: 실제 손으로 흔드는 장면의 보정 강도·화면 전체 지연 수락. iPhone11은 앞선 사용자의18 검증 범위에 따라 실행하지 않았습니다. LUT 저장 제안 LUTFST1011 및 기존 PERF1011A1 장시간 비교는 별도 미완료로 유지합니다. 대표님의 장면 재고정/앱 유지 답변은 반영했으며 이번에75분 검사를 재시작하지 않았습니다.

## LUTFST1011 — LUT 최종본 저장 제안 코드 확인 (2026-10-11)

- 현재 경로를 읽어 LUT 사진의 기본 deferred 처리, 시네마 originalAndProcessed 강제, original-first migration을 확인했습니다. processedOnly 계약 자체는 이미 존재하지만 모든 촬영의 즉시 LUT 저장을 제공하는 것은 아닙니다.
- Photo 저장 전 렌더, 영상 경로별 LUT 동시 인코딩, 성공 결과만 Photos 발행, 지연/실패 작업의 복구 큐 보존을 변경안으로 기록했습니다. 오래 걸리는 crop보다 앞서 durable staging을 해야 한다는 기존75분 중단 제한도 의존 항목으로 연결했습니다.
- 이번 결과는 코드 검토/요구사항 기록이며 구현·성능 개선·실기기 수락 PASS가 아닙니다. 런타임 코드/설정/기존 자료/기기 변경·빌드·테스트0입니다.
- 명령/산출물: `/private/tmp/SG2801-devlogs/LUTFST1011/assessment-20261011-232600/commands.txt`, `assessment.json`, `source-readback.json`. 기존 WIP 및 PERF1011A1 유효 검증을 유지합니다.

## PERF1011A1 — 설정 복구 및 최신 Release 짧은 저장 검사 (2026-10-11)

- 사용자 확인:22:20 앱 종료/재실행은 대표님 직접 조작입니다. 이전75분 시도는49분7초 중단으로 분류하며 자동 충돌 또는75분 통과로 보고하지 않습니다. 8.31GB 원본·133MB 부분crop과 기존 사용자 원본·큐는 보존했습니다.
- 설정 격리: 호스트5검사/40assertion PASS(기존 코드4assertion FAIL),18 native10 PASS/0FAIL/0SKIP. 일회 exact-value guard 복구 native1 PASS/14.565초. preference4키와 mode-settings.json만 복구했고, unrelated preferences unchanged·mode prior bytes 일치를 기기 readback으로 확인했습니다.75분 시작 전과 비교해 semantic preference 변경0/mode bytes 동일/기존 support·tmp 내용 metadata 변경삭제0. 새tmp는 검사 profraw이며 기존 영상은 유지합니다.
- fixture/빌드: 복구용 Debug24.502초/547source drift0/strict signature PASS. 일회 test extension은 SHA 대조 후 소스에서 제거했고 현재547소스는 최신 봉인 Release와 다시 일치합니다. Release99.068초/binary e6cf9cf0cef59e10b4135c61785595b43fa4b9d783d3d1d2e68b637ec429629a·1.0.3(20)/서명 PASS를 재사용해 설치했습니다. 사전검사 r1/r2는 새 background PID로 쓰기 전 중단했으며, 홈 화면·완전한 로그·설정/파일 변동 없음으로 idle 확인 후 r3가 통과했습니다. 미확인 새 실행을 자동 종료한 것으로 취급하지 않습니다.
- 실제 짧은 촬영: `18-optimized-video-pilot-r4`,30.1667초/2880×2160(선택4K센서의4:3)/30.0fps. Photos 원본+LUT2개·각6nonblack·영상905samples·오디오 coverage99.9503%·decode timestamp 역행0·validation PASS. 촬영 전후 설정 의미/mode bytes/기존 파일 metadata·목록 변경삭제0. 신규 support 원본/LUT는 이번 job77F7F4D3…의 파일이며 다른 큐는 보존했습니다.
- 시각 제한: 원본/LUT 대표 샘플과 후속 실제 미리보기는 피사체를 식별할 수 없는 흐린 표면입니다. black-frame 검사 통과를 화질 통과로 확대하지 않았습니다. 사용자에게 재배치를 요청했으며 새로운75분 검사는 시작하지 않았습니다. 충전80%/nominal/여유238.8GB는 이번 사전 상태이며 CPU/GPU10%·전력·장시간 수락은 대기입니다.
- 현재 앱 복귀: 검사 인자 없는 일반 실행 PID48594으로 돌아왔습니다. 종료 직전 새 촬영/처리/설정 변경이 없고 소유한 pilot PID임을 확인한 뒤 실행했습니다. 일반 실행 후에도 semantic preferences 변경0/mode bytes 동일/기존 support·tmp 내용 metadata 변경삭제0입니다. `18-normal-after-journal-r1-transaction.json` 및 `final-readback-r2.json`이 최신 기준입니다. 장면 재배치 답변은 대기이며 새75분 촬영0입니다.
- 비교 기준선 준비: 원래539소스 SHA를 모두 대조한 별도 복사본에 journal/regional LUT 검사 격리만 동일하게 적용했습니다. controller1파일의 해당 두 범위만 변경하고 PCM·preview·앨범·HUD 성능 코드는 기존 기준선과 동일합니다. 공통 build input35개 SHA와 persistence/soak policy/수정된 두 범위의 optimized 코드 일치를 확인했습니다. Release281.903초/539source drift0/strict signature PASS, binary fb7c6057e3dfdbaafa175d68a2b1e0a893f705a3ba663f0402dd1b3ad04e10d4, 봉인 `baseline-safety/baseline-safe-release/ShotGuide.app`. 이 기준 앱은 기기에 설치하지 않았으며 이전 봉인 기준선/실제 worktree는 보존했습니다. 고정 DerivedData의 Release 산출물은 이제 이 기준 앱이므로 수정본 설치에 사용하지 않습니다. 수정본은 `launch-journal-preservation/optimized-release-journal/ShotGuide.app`입니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/commands.txt`, `launch-journal-preservation/owned-repair-transaction-r1.json`, `device-owned-restoration-readback.json`, `repair-fixture-removed.json`, `18-pre-18-optimized-video-75min-r1-to-after-native-owned-journal-repair-r1-preservation.json`, `18-release-journal-preflight-r3-transaction.json`, `18-optimized-video-pilot-r4-readback-summary.json`, `18-optimized-video-pilot-r4-artifacts-r1/readback.json`, `18-scene-readback-after-pilot-r4.png`.

## PERF1011A1 — 75분 검사 중단과 복구 기록 격리 (2026-10-11)

- 결과:아이폰18 `18-optimized-video-75min-r1`은49분7초까지만확인했고75분통과가아닙니다.22:20:34 background/reason1로카메라중단,22:20:43 writer정리,22:21:40 background finalization시간만료,22:23:44 새일반앱Photo복구를로그로확인했습니다. 대표님이 직접 앱 종료/재실행을 확인했습니다. stale report가running을유지한것을발견한후호스트read-only monitor만종료했고현재앱은건드리지않았습니다.
- 기록구간:98heartbeat/2947.430초,CPU0.547387(one-core fraction),physical footprint266012776→266225768bytes/최대269715560bytes,thermal serious유지. warm후기-초기중앙값메모리-712704bytes. 입력callback추정missing4는초기30초이후증가0이지만최종Omni writer는46drops/8gaps를별도보고하므로출력무손실로단정하지않습니다. 장시간원본track2947.416667초/audio2947.357979초,끝차58.687ms는로그근거이며전체decode/Photos저장검증이아닙니다.
- 보존:기존support/tmp내용metadata변경삭제0. 이번원본`ShotGuide-2146F27B-6918-4CD1-9EDF-5D405C006F4D.mov`8312778516bytes와부분crop133082970bytes보존. 새durable job/Photos완료미확인. 새일반실행에서camera.mode cinematic→photo와recovery3키추가,mode JSON변경을확인해현재값을임의원복하지않았습니다.
- 추가수정:검사/soak의CameraLaunchJournal도사용자startPending/복구값에영향을주지않도록기존persistence정책을적용했습니다. 일반실행의안전복구는유지하며기존4테스트는일반실행arguments를명시하고신규격리검사를추가했습니다. 호스트5검사/40assertion PASS(수정 전4assertion FAIL), 아이폰18 native10 PASS/0FAIL/0SKIP(12.511초), 설정/mode bytes/기존 파일 보존 PASS입니다. Debug55.951초 설치·검사 후 Release99.068초/547소스 drift0/strict signature PASS를 봉인했습니다. Release 설치는 새 PID48448 검출로 쓰기 전에 중단됐습니다. 홈 화면과 runtime 초기화2건, 후속 설정/파일 변화0를 확인했고, 이전 검사 중단으로 바뀐4preference/Photo profile의 exact-value guard 복구를 진행합니다.
- 대표장면30초pilot-r3는앞선LUT설정보존수정Release43b6c9f4…로완료:2880×2160/29.9917fps/30.1417초·원본+LUT2Photos·각6nonblack·오디오coverage99.8839%·설정/mode bytes/기존파일보존. 이는선택4K센서의4:3출력으로UHD3840×2160파일이라고부르지않습니다.
- 계획범위정정:짧은A/B3회,75분전후각1회입니다. Video/Cine의rideHUDflag는실제HUD지원근거가아니며제품에서MultiCam만지원합니다. 실제HUD는MultiCam10분기준으로검증합니다. 충전state2와장면고정이확인됐지만전력개선은판정하지않습니다.
- 명령/산출물:`/private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/commands.txt`, `18-optimized-video-75min-r1-interruption-readback.json`, `18-optimized-video-75min-r1-window-interrupted.json`, `18-long-video-interruption-finalization-events.json`, `18-pre-18-optimized-video-75min-r1-to-long-video-interrupted-r1-preservation.json`, `launch-journal-preservation/`. 원본전체로그22968319bytes복사exit0/JSONL오류0. 과거AFC tail대안은연결-3으로기기쓰기0,현재log완전복사와구분합니다.

## PERF1011A1 — Release 짧은 촬영 및 설정 보존 결함 발견 (2026-10-11)

- 보호 수정 완료: `CameraCaptureController` regional LUT가 검사/soak에서는 모드별 임시 메모리를 사용하도록 변경했습니다. 정상 앱의 UserDefaults 저장은 유지합니다.18 native6PASS/0FAIL/0SKIP(17.373s): 실제 controller 모드별/사람·전체 전환·새 controller 상태/기존 preference bytes 보존, 기존mic prefs1·soak 정책3·명시한 검사 변경 복구1. 현재 LUT가 기록된 검사값과 같거나 이미 원래 값인 경우에만 한 키를 복구했습니다. `restoration-readback.json`과 기기에서 읽은 `device-repair-readback.json`에서 원래 bytes일치·다른키쓰기0·mode bytes동일을 확인했습니다. 재설치 시 OS containermanagerd data-protection xattr만 추가됐고 기존 미디어 내용metadata/목록 변경삭제0, 새tmp는 XCTest profraw1/폴더1뿐입니다.
- 소스/빌드: 첫 수정 Debug64.957s, 복구 fixture 포함 Debug7.834s·각547source drift0/서명PASS. 일회복구 extension은 정확한SHA 대조 후 제거하고 정식40행 회귀테스트는 유지했습니다. 임시원문 및 native 당시 exact source는 artifact에 보존합니다. LLDB 복구 시도는 적용되지 않았고 디버거를 해제한 뒤 위 명시적 native fixture로 복구했습니다. 아래 발견 시점 기록과 현재 복구 완료를 구분합니다.

- 새 Release 봉인·설치: 동일547소스 BOKKI CAM1.0.3(20), binary81bda6169fdee1bc95784fbe4cbe4b6b6820f1fe2df890e2af68e01d0a2cbbb4를 보존·설치했고, inspect-only 사전 검사는 촬영 없이 통과했습니다. 앱/기기 이름·build readback은 별도 artifact에 있습니다. 초기 CLI의 `--`/빈 env 인자 오류는 기기 실행 전에 실패하여 수정했고 모두 보존했습니다.
- 사용자 조작 구분:20:38 새 영상은 대표님 직접 녹화·현재 작업 없음 답변을 받고 새 baseline으로 재개했습니다. 해당 원본·LUT 처리본과 추가2사용자 영상은 보존했습니다. waveform Omni 좌표2값(.4,.7→.7,.6)은 소스의90도 좌표 변환과 일치하며 현재 값을 보존했습니다. 수동 드래그로 단정하거나 원복하지 않았습니다.
- 수정 전 Release Video pilot10초: 원본+LUT2Photos,2160×2880/29.9655fps/10.145초, AAC coverage99.7536%, PTS/DTS 역행0. stop→originals5.800초·all outputs9.573초. 전체12개 샘플이 검은 장면이므로 시각 수락·대표 장면 성능·장시간 용량 산정에는 사용할 수 없습니다. capture→callback 약1.57초는 자동 안정화active5와 같이 기록됐고, input callback→presentation p95 약51ms와 다른 구간입니다. estimated4missing은 정지·마무리까지 포함한 집계로 인코딩 프레임 유실이라고 단정하지 않습니다.
- 수정 전 MultiCam pilot10초: 원본2+LUT2+PIP/HUD1=5Photos,3840×2160·약29.945~30.021fps·11.758~11.788초(측정 writer-ready 지연1.598초 포함), 전부6샘플 nonblack, PTS/DTS/audio 역행0·오디오 coverage99.73~99.95%. 후면은 흐릿한 가까운 표면이고 PIP/HUD 픽셀은 보입니다. 상세 광학 화질 수락은 아닙니다. 첫 artifact 복사timeout은 보존하고 r2에서33파일/680181bytes 완전 복사했습니다.
- 수정 전 Cine pilot10초: 원본+LUT2Photos,3840×2160·30fps·10.1667초·coverage100%·각6샘플 nonblack·PTS/DTS/audio 역행0. 피사체와 LUT 처리본을 확인했습니다. GPS unavailable로 HUD 픽셀은 확인하지 않았습니다. 대표님 충전/피사체 고정 답변 이후 기기 battery state2(충전)/50%·thermal1(fair)도 확인했습니다.
- 발견/미완료: Cine probe가 NoPreferencePersistence를 켰지만 regional LUT setter가 UserDefaults에 직접 써 기존 usesRegions=true/allIdentifier=identity를 false/teal_punch로 바꿨습니다. 다른 설정·mode bytes·기존 support/tmp 내용 metadata는 동일합니다. 이 검사 변경만 비교 후 복구하고, 임시 모드별 메모리로 LUT를 적용하는 수정과 실제 보존 회귀를 진행 중입니다. 변경을 숨기거나 전체 설정 보존 PASS로 보고하지 않습니다. 첫 수정 Debug64.957초·547source drift0·서명PASS. 임시복구 fixture 원문/사전파일 SHA는 regional-lut-preservation에 보존하며 native 이후 소스에서 해당 extension만 제거합니다.
- 비교 기준 정정: 초기 baseline-source가 아닌 instrumented-baseline-source539파일이 실제 baseline Release manifest와 일치(drift0)하며75분/Omni 계측을 지원합니다. 30분 제한이라는 중간 설명은 잘못된 폴더를 읽은 결과라 정정했습니다. 봉인 앱을 무조건 재빌드하지 않습니다.
- 실행/근거: `/private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/commands.txt`, short-release-pilots-summary.json, 20-38-recording-user-readback.json, charging-scene-user-confirmation.json, waveform-quarter-turn-readback.json, baseline-source-readback-correction.json, 각pilot report·artifacts 및 snapshot/preservation, regional-lut-preservation/.75분 및10분 지속검사·실제 말소리/전력 수락은 아직 미실행이며11은 이번 범위 밖입니다.

## PERF1011A1 — 아이폰18 PCM·앨범 실기기 검증 재개 (2026-10-11)

- 범위: 대표님의 “아이폰18 검증 ㄱㄱ”로18에 한해 실기기 제외를 해제했습니다. iPhone18 Pro Max/iOS27.2 beta(24B5089g), 동일547소스·signed Debug BOKKI CAM1.0.3(20), binary SHA `b4e93fcfa456be78ce4f4f34234c34083f2d8cff50573086b89d86b6d6387b2e`를 재사용했습니다. production/test 소스 수정·중복 빌드0이며11은 조회/설치/실행하지 않았습니다.
- 시작 보호: fresh lock/process/preferences/mode-settings/기존 support·tmp metadata를 연속 조회했습니다. 같은 이전 PID45697, 진단 파일 크기·수정 시각 및 설정/기존 큐·미디어가 안정적임을 확인한 후 해당 PID만 종료했습니다. 현재 사용자 idle 답변을 새로 받았다고 기록하지 않았으며 근거 종류는 `stable_readback_and_stale_diagnostics`입니다.20MB 제한에 걸리는 진단 전체 복사는 반복하지 않았습니다. 이후 검사 재개에서는 소유 테스트 PID 또는 앱 부재를 매번 다시 확인했습니다.
- native: `18-native-r1` **15PASS/0FAIL/0SKIP**. 오디오14(실물 AirPods 검사 제외)+실제 Photos 앨범1입니다. iPhone18의1,750assets에서100회 refresh 요청이2fetch/revision2로 합쳐졌습니다. 통제 잡음 AAC decode는 원래 대비0.19442277배(-14.225058dB),3입력10ms Debug DSP 중앙값1.4019167ms/p95 1.4426666ms입니다. 이는 고정 신호의 DSP 측정이며 PCM 개선률·실제 말소리 청감/전력 성과로 확대하지 않습니다. 오디오 선입력/마지막 부분·비동기 입력 순서·clock epoch·외부 stereo·리샘플링·pause/cancel/error·비율 회귀를 포함합니다.
- 실제 촬영: `18-physical-r2` **1PASS/0FAIL/0SKIP 안의4take PASS**. 실제 CameraCaptureService/카메라/마이크, FHD1920×1080·4K3840×2160 요청,HEVC30·세로4:3에서 Omni On/Off를 각각 검사했습니다. 결과1080×1440/2160×2880,On FPS30.12959/30.29001·3route/AAC2ch,Off 각각30.0/system/AAC1ch입니다.4MOV 전체 영상 decode·finite AAC/끝부분·PTS를 독립 확인했고 정렬 PTS 최대33.334ms,50ms초과 gap0입니다. 강제portrait capture angle90 API·`saveToPhotos=false` 검사로 Photos 저장/UI 수락과 구분합니다.
- 최초 실제 촬영 `r1`의 앞3take는 통과했으나 마지막4K Off에서20:11:42 앱이 background로 전환돼 `notRecording`으로 실패했습니다. 대표님이 **직접 화면을 바꾸셨음**을 확인했습니다. 사용자 중단으로 분리하고 새 보호 조회 후 r2에서4take를 재검사했습니다. 원실패 xcresult/log·앞선3MOV/독립 decode 결과를 보존하며 숨기거나 코드 결함으로 단정하지 않습니다.
- 보존: 최초→native 후→physical r2 후 preferences 의미 차이0·mode-settings bytes 동일·기존 support/tmp 내용 metadata 변경/삭제0. 추가된 항목은 이번 검사 MOV7개와 profraw3개/해당 디렉터리이며 기존 큐·원본은 보존했습니다. 전체 Photos 원본 byte hash 증명이나 실제 청감 수락은 아닙니다.75분 Release A/B·MultiCam/Cine·전력/열 검증은 후속 단계이며 PERF1011A1 전체 완료로 처리하지 않습니다.
- 명령·근거: `/private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/commands.txt`; `native-transaction-r1.json`, `physical-transaction-r1.json`/r2.json, `physical-r1-interruption-user-readback.json`, 양 성공 xcresult/summary 및 r1 실패, `18-native-r1-PERF1011A1-physical-album-refresh.json`, `18-physical-r2-OMNASP1009-actual-camera-microphone-readback.txt`, `18-physical-r2-media-readback.json`,各snapshot/preservation, `source-after-physical-r2.json`.

## PERF1011A1 — 실기기 제외, Omni PCM 버퍼 최적화 (2026-10-11)
- 범위: 대표님의 “실기기 검증 말고 다른거 진행”에 따라 이번 단계는 코드·호스트 비교·서명 빌드만 수행했습니다. 기기 검사/설치/실행·촬영/앨범/큐 조작·시뮬레이터·Git/배포 0입니다. 기존 실기기 수락은 대기 상태로 유지합니다.
- 확정 원인/수정: `EnhancedMicrophoneRecorder`는 RouteBuffer를 Dictionary에서 값으로 복사하고 매10ms `removeFirst`로 남은 PCM을 이동했습니다. `CameraQualityCore/AudioRoutePCMBuffer`로 stereo 저장 책임 하나를 분리해 recorder의 기존 lock 안에서 단독 변경하며, 소비 인덱스와 append 시 amortized compaction으로 반복 복사를 없앴습니다. 96,000frame 상한·선입력 우선 overlap·gap silence/큰 gap reset·stale input·PTS·route 대기/복귀·실시간 writer4chunk/finish 전량 drain은 보존했습니다. 크기가 이미 정확한 fusion 출력의 중복 배열 복사도 제거했습니다. 노이즈 DSP 소스와 선택 화질/해상도/FPS는 바꾸지 않았습니다.
- 최종 호스트 A/B: arm64 Mac17,4/macOS26.6.2, `swiftc -O`, 같은3route·총24,576,000frames/route, variant 순서를 교차한3회. 전후 compiler 비활성 확인. steady(1024frame callback)의 read+trim p95 중앙값 **1.542→0.750µs(-51.36%)**, PCM fixture CPU **0.085222→0.047551s(-44.20%)**. 1.6초 backlog(76,800frame batch)는 p95 **49.167→0.625µs(-98.73%)**, CPU **1.376085→0.040980s(-97.02%)**, peak RSS13,942,784→9,715,712bytes. steady append p95는0.709→0.750µs로 소폭 증가했고 fixture 전체 비용은 감소했습니다. r1보다 보수적인 compiler-idle r2를 최종 근거로 사용합니다. 전체 마이크 DSP/촬영 CPU·프레임 지연·열·전력 개선 수치가 아닙니다.
- 회귀: 실제 새 Core 소스+기존 noise/fusion/timing 테스트 **24PASS/0FAIL**(신규 PCM6 포함). 기존 Recorder의 insert/block/trim 원문을 추출한 대조군과 **8,000operation·23,980state check·664,605,016samples bit pattern 일치**, mismatch0. overflow/overlap/과거 입력/간격/empty 재사용/독립 출력 블록·stereo·긴 스트림을 확인했습니다.
- 실제 drainMix 원문+실제 DSP host fixture5개(3route, 지연, 누락 후 복귀, external, 상한 초과)에서 입력 PCM SHA·chunk/시간축·마지막137frame 보존 PASS. 최초 strict output-bit 비교(r1/r2)는 실패했습니다. 동일한 기존 mixer 두 개로도8.94e-08 차이를 재현했고, 기존 DSP의 Dictionary Float합산 순서 영향을 분리했습니다. r3는 DSP 입력 SHA 완전 동일, 출력 최대차1.3411045e-07이고 같은 기존 코드 대조군 최대차도1.3411045e-07입니다. 허용치1e-6 내이며 새 DSP 변경은 없습니다. 실패 로그와 대조군을 보존하며 출력 bitwise 일치로 보고하지 않습니다.
- 빌드/리뷰: owner.pid 공용 잠금과 고정 DerivedData만 사용. signed Debug build-for-testing **50.356s PASS**, Release **113.069s PASS**, BOKKI CAM1.0.3(20), 양쪽547sources drift0·strict signature PASS. 기존 noise/Cine album WIP와 사전 자료 보존, 변경은 PCM 소스/Recorder/신규 테스트 및 요청 기록으로 한정했습니다. PCM 접근은 기존 NSLock/withLock 내부로 확인했습니다. 패키지 경계7manifest/import 위반0, `git diff --check` PASS. 실제 하드웨어 오디오/영상·청감·75분 수락은 실행하지 않았습니다.
- 재현 자료: 빌드 당시547소스를 `optimized-source`에 복사해 SHA를 대조했습니다. 최신 Release 앱의 추가 복사/봉인은 다른 활성 build lock이60초 유지돼 실행하지 않았습니다. signed build 로그/바이너리 SHA는 확인됐고, 기존 단계의 봉인 앱/소스는 보존했습니다. 다음 실기기 수락을 재개할 경우 최신 소스에 맞는 앱을 다시 봉인해야 합니다. 이번 요청의 호스트 검증은 완료 상태입니다.
- 실행 명령/근거: `/private/tmp/SG2801-devlogs/PERF1011A1/host-pcm-20261011-192546/commands.txt`. `before-manifest.json`/before.patch, `pcm-recorder.patch`, `pcm-ab-r2.json`/benchmark-environment-r2.json/performance-summary.json, `differential.log`, `host-audio.log`/host-source.json, `mix-equivalence-r3.log`/mix-baseline-control.log와 원실패, `build-pcm-debug.log`/build-pcm-release.log 및 result/source manifests, package-boundaries.log. 기존 구현·sealed baseline은 `implementation-20261011-171355`에 그대로 보존합니다.

## PERF1011A1 — 성능 계측·앨범/HUD/진단 내보내기 최적화 (2026-10-11, 실기기 수락 대기)

- 승인 범위: 촬영 지연·전체 반응·발열/전력 계획 구현. 11/18 Video 4K30 Omni/LUT/HUD 75분, MultiCam 각10분·18 Cine10분 및 같은 조건 Release A/B를 기준으로 합니다. 실제 녹화·저장·전력 완료로 보고하지 않습니다.
- 구현: 36,000프레임 제한을 고정 크기 히스토그램/누적 계수로 교체했습니다. 0.125ms 단위 p95 상한·overflow·누락/역행을 기록하고 75분 이후 샘플도 포함합니다. 캡처 clock 변환→콜백, 프리뷰 대기/encode/GPU완료/MTL 실제 표시, Omni 잠금/PCM/DSP, 현재 physical footprint·CPU/peak를 별도 계측합니다. native PreviewLayer의 표시 시점은 미측정으로 명시합니다.
- 구현: 앨범은 Photos 조회 하나와 후속 요청 하나로 합치며 PHChange가 제공한 결과를 사용합니다. 권한 변경 시 이전 결과를 거부하고 화면 종료 시 추가 조회를 하지 않습니다. 기존 Cine 처리본 ID 우선·수동 탐색·로더 취소 처리는 보존했습니다. HUD 날짜는 포매터와 해당 초 문자열을 재사용하며 시간대/DST와 동시 export를 보호합니다.
- 구현: 진단 내보내기는 스트리밍/record 단위 autorelease로 처리하고 PERF soak는 JSON 경계의4MiB 이하 segment/manifest를 만듭니다. 기존 호출은 단일 파일 형식을 유지합니다. 75분 opt-in과30초 자원 heartbeat·저장 용량 사전 조건을 추가했습니다. 화질·해상도·FPS·bitrate·기능과 기존 큐 스키마는 축소/변경하지 않았습니다.
- 호스트 회귀: 실제 Core 소스 symlink로12PASS(통계4/조회정책4/날짜2/내보내기2), 실제 MediaStore를 controlled Photos 대역에 연결한 추가6PASS(무관/변경 notification, 권한 회수/회복, deinit 포함), 기존 비교 스크립트15PASS. 신규 native 앨범 burst 검사는 컴파일했고 기기 실행은 대기입니다. 패키지7 manifest parse·ownership/import 검사PASS입니다.
- 호스트 측정: 같은100 refresh burst 3회에서 원본 조회100·최대동시10→수정본 조회2·최대동시1. 이는 지연40ms의 Photos 대역이며 실기기 Photos 속도가 아닙니다. `-O` HUD 날짜3,000회는 p95 약0.026~0.057ms→0.000125ms였고 전체 앱 지연/에너지 개선으로 확대하지 않습니다.28,730,457bytes 진단 fixture에서 약24.6MB 동일 기록을 원본1개→4MiB 이하6개로 export하며 정규화된 전체SHA가3회 모두 동일했습니다. 마지막 비교의 피크RSS 약122.5~122.6MB→38.7~38.9MB, CPU 약0.50~0.52s→0.196~0.205s입니다.
- 빌드: 첫 계측 빌드는 Swift String.init 타입 추론1건을 수정했고, 첫 호스트 기대값은 p95의 관측 최대값 상한에 맞춰 바로잡았습니다. 실패 로그를 보존합니다. metrics2 Debug83.146초, baseline Release150.482초, optimized1 Debug61.914초, optimized Release113.647초·서명/소스545 drift0 PASS. 마지막 autorelease 보완 후 Debug final 7.495초·서명/소스545 drift0도 PASS입니다. 비교용 두 Release 앱과 각 정확한 소스/manifest를 봉인했습니다. 배포 버전은 BOKKI CAM1.0.3(20) 그대로입니다.
- 실기기: 최초 양 기기 locked.18이 잠시 unlocked여서 새 snapshot을 읽었고 prefs semantic0·mode bytes 동일·기존 support/tmp content metadata 변경/생성/삭제0·같은 PID/진단 size/time 불변이었습니다. 공용 Xcode 잠금 해제 후18 baseline1 guard에서 다시 locked를 확인하여 설치·종료·실행·촬영 전에 중단했습니다. 두 기기 새 캡처/Photos/큐 변경은0이며 마지막 잠금 해제 요청 답변은 대기입니다.
- 미완료: 11 Horizon Lock360_lock→off 원인, 두 기기 새 앱 설치/native/실제 화면·저장본,75분 전후 A/B/열·전력·메모리 성장, MultiCam/Cine 추가 촬영, 움직이는 장면/실제 청감과 사용자 화면 수락. 실기기 측정 없이 렌더/Omni/후처리 알고리즘을 추측 변경하지 않았습니다. p95 20%·CPU/GPU/energy10% 목표의 전체 촬영 성과는 아직 미검증입니다. `temp.md`에 PERF1011A1을 유지합니다.
- 명령·산출물: `/private/tmp/SG2801-devlogs/PERF1011A1/implementation-20261011-171355/commands.txt`; `initial.patch`·baseline-source-sealed.json·baseline-release-sealed.json·optimized-release-sealed.json, `host-core3.log`, `album-burst-before.json`/after.json, `album-store-regression.log`, `hud-timestamp-comparison.json`, `diagnostic-export-comparison-r2.json`, `package-boundaries.log`, `performance-comparison-tests.log`, 각build log/result, `18-initial-to-pre-baseline-preservation.json`, `18-baseline1-transaction.json`. 시뮬레이터·원본 삭제·커밋/push/TestFlight는 실행하지 않았습니다.

## CINALB1006 — 시네마틱 앨범 준비 안내·LUT 처리본 선택 수정 (2026-10-10)

- 변경: 네트워크를 허용하지 않은 사진·영상 progress는 로컬 준비 상태를 유지한다. 시네마틱 최근 결과의 구체적인 Photos ID를 앨범에 전달하고, 원본이 먼저 열렸어도 처리 완료 ID가 도착하면 LUT 처리본으로 이동한다. 사용자가 옆 페이지로 넘기거나 시스템 선택기를 사용하면 해당 선택을 유지한다. 원본·촬영 품질·처리 파이프라인은 보존했다.
- 회귀: 호스트 정책 14 PASS, iPhone18 Pro Max native 24 PASS, iPhone11 Pro 공통 앨범 native 22 PASS, 모두 FAIL/SKIP 0. 로컬 준비·명시적 cloud retry·취소/교체·ready 이후 failed·denied 시스템 선택·페이지 보존을 확인했다. 아이폰11은 사용자 확인대로 Cine 메뉴가 없어 Cine 전용 두 검사를 실행 대상에서 제외했다.
- 실제 아이폰18 앨범: 기존 신고 영상의 원본과 LUT 처리본이 있는 Photos에서 실제 PhotoLibraryView를 띄웠다. 완료 ID 전달 후 capture_output_ready/preferred_asset_selected=true를 확인했고, 동일 처리본 ID로 network_allowed=false/ready 0.8577s 재생했다. 완료 결과 ID 발행만 테스트에서 모사했으며, 새 시네마 촬영부터 부모 화면의 fullScreenCover를 여는 전체 흐름 검사는 아니다.
- 실제 Photos: 양 기기 기존 영상 각 3개를 current/high·네트워크 비허용으로 재생하고 픽셀을 decode했다. 아이폰18 신고 원본과 LUT 처리본은 각 3.933333s이며 처리본은 2160×3840, 별도 native Cine 조회도 통과했다. Photos에서 읽은 두 이미지의 색상 차이를 확인했다(방향을 맞춘 RGB 평균 차이 48.389/255; 프레임 시점·codec 차이도 포함될 수 있음). 시네마 피사체 분리·초점·LUT의 전체 시각 품질 수락으로 확대하지 않는다. Photos import/delete/download 및 새 capture 0이다.
- 빌드·설치: 고정 DerivedData/공용 소유 잠금/jobs 2로 signed Debug BOKKI CAM 1.0.3(20) build-for-testing 66.751s 성공. 소스 537개 drift 0, strict signature PASS, binary SHA `1e42354bfa9d2e4ce4e671e326b6e7bb17e5398425307a182bc6e4a2ea83fcba`. 같은 앱을 양 기기에 설치하고 앱 이름·버전·빌드 readback 및 테스트 인자 없는 일반 실행을 확인했다. 기존 Omni 미커밋 변경을 보존했다.
- 보존·아이폰11 부수 관측: native/설치까지 설정·모드·기존 큐 변화 0이었다. 아이폰11 일반 실행(PID 22344) 후 Video horizonLockMode가 360_lock→off로 바뀌어 보존 실패를 기록했다. 다른 값이 모두 같음을 확인하고 해당 실행을 종료한 뒤 원본 모드 프로필과 이 preference 한 키만 복원했다. 복원 직후와 후속 조회 모두 설정 의미·모드 bytes·기존 support/tmp 내용 metadata 변경/삭제 0이다. 신규 test profraw와 아이폰18 OS containermanagerd의 세 파일 보호 attribute만 별도 기록했다. 전체 Photos/원본 bytes hash 검사는 아니다.
- 보호 중단: 최초 18 r1은 idle 앱 종료 준비 누락으로 테스트 body 전에 차단됐고 r2에서만 기능 검사했다. 11 설치 r1은 새 PID 22337을 발견해 변경 전에 멈췄다. 당시 최신 로그는 native 종료 시점에서 끝났고 설정·큐는 같았으며, 현재 사용자 작업 없음 승인과 새 baseline으로 r2 설치했다. 복원 스크립트는 마지막 app-closed guard에서 새 PID 22361을 발견해 exit 1이었다. 복원 쓰기와 두 최종 보존 조회는 통과했지만 이 실행의 출처는 미확인이라 종료하지 않았다. 일반 실행 최신 로그 복사 세 건은 CoreDevice 7000/POSIX 60·정확히 20,000,000bytes로 invalid이며 원인 확정에 사용하지 않았다. 수평 잠금 변경의 실제 런타임 원인은 별도 조사 대기다.
- 남은 수락: 수정 앱에서 새 짧은 Cine+LUT 촬영→처리 중/완료 전후 앨범의 전체 UI 확인, 실제 cloud-only 다운로드 UI. 완료된 host/native/기존 Photos/설치를 반복할 필요는 없다. CINALB1006은 실제 남은 수락 때문에 temp.md에 유지한다. Git commit/push·버전 변경·TestFlight/Store/review·새 simulator/runtime 0이며 현재 TestFlight 20에는 이번 앨범 수정과 직전 Recorder 프레임 수정이 포함되지 않았다.
- 실행/산출물: [명령](/private/tmp/SG2801-devlogs/CINALB1006/fix-20261010-213403/commands.txt) · [통합 readback](/private/tmp/SG2801-devlogs/CINALB1006/fix-20261010-213403/final-readback.json) · [검증](/private/tmp/SG2801-devlogs/CINALB1006/fix-20261010-213403/verification.json). 같은 경로에 host/build/native logs·양 xcresult/첨부·source manifest·signature·실제 handoff/Photos 픽셀·각 snapshot/preservation·11 복원 및 새 PID audit·실패/부분 로그를 보존했다. 앱: [ShotGuide.app](/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app).

## CINALB1006 — 시네마틱 앨범 iCloud 안내·LUT 원본 선택 재신고 진단 (2026-10-10)

- 확인: iPhone18 Pro Max 개발앱 BOKKI CAM1.0.3(20). 대표님은 “Loading from iCloud 뒤 LUT 없는 원본”과 iPhone11의 Cine 메뉴 부재를 확인했다. 최신 앨범4개 소스는 OMNFR1010A 최종 설치 빌드 manifest와 모두 동일하다.
- 실제 신고 구간: KST19:54:22 Cine 녹화 시작,19:54:26 종료,19:54:28 앨범 current/high player-item 요청(network_allowed=false),19:54:33 ready4.9278s. 뒤의 두 요청은 각각0.0898s/0.1051s에 로컬 ready. 해당 앱 요청은 iCloud 다운로드를 허용하지 않았다. 기존 로그에는 progress callback 이벤트가 없어 실제 UI 상태 전이를 직접 측정한 것으로 보고하지 않는다.
- LUT 경로: single_video_save_plan에 lut_effect=true/regional_lut_effect=true. 원본은19:54:27, 별도 video-0-lut.mov는19:54:32 생성됐고 Photos refresh 수는1745→1746으로 증가했다. 해당 원본11,636,498byte/처리본6,228,835byte를 읽기 전용 복사해 원본3840×2160+90°변환/처리본2160×3840, 양쪽30fps·3.933333s를 확인했다.0.5/1.5/2.5s frame decode 성공 및 평균 RGB차7.7588/5.8695/11.6166(0~255)으로 별도 색 변환 산출물을 확인했다. 해당 pending video journal0, incident priority processing failure event0. 이 근거를 실제 선택한 Photos asset ID·처리본 Photos 픽셀·native Cine 시각 품질 수락으로 확대하지 않는다.
- 코드 근거/추론: video loader는 allowNetwork 확인 없이 progress callback을 downloading으로 바꿔 iCloud 문구를 표시할 수 있다. 앨범은 새 asset이 삽입돼도 selectedAssetID로 원본 선택을 유지하며 PhotoLibraryView()에는 최근 처리본ID가 전달되지 않는다. 원본이 먼저 열린 뒤 처리본이 생성돼도 원본에 머무는 구조가 사용자 신고를 설명한다. 실제 선택ID는 로그에 없어 코드+신고 기반 추론이다.
- 범위/대기: 이번은 원인 조사다. 제품코드/테스트 수정·Xcode build·설치/실행/종료·Photos 쓰기/삭제/다운로드·설정/기존 큐 변경0. CINALB1006에 local-only progress 표기 보호와 최근 촬영 처리본 선택 연동의 수정·실기기 UI/Photos 수락을 기록했다. iPhone11 Cine는 미지원 메뉴 부재로 이번 Cine 검사에서 제외한다.
- 실행 명령: devicectl18 apps/log/file inventory 및 해당 두 movie read-only copy, ffprobe 두 파일, ffmpeg 세 시점 decode. 정확한 argv: `/private/tmp/SG2801-devlogs/CINALB1006/followup-20261010-195515/commands.txt`.
- 산출물: 동일 경로의 `diagnosis-result.json`, `incident-events.json`, `processing-lut-events.json`, `source-check.json`, `incident-staging-files.json`, `incident-media-readback.json`, 원본/처리본 private copies. 사용자 영상은 외부 전송하지 않았다.

## OMNFR1010A — 옴니 녹화 초반 프레임 누락 수정·양 실기기 자동검증 완료 (2026-10-10)

- 결과: 최종 소스에서 iPhone11 Pro/iPhone18 Pro Max native 각각14PASS/0FAIL/0SKIP, 실제FHD/4K×Omni On/Off 각각4take PASS, 양 개발앱 최종설치/readback·test 인자없는일반실행·설정/기존원본·큐 보존을 확인했다.18의4016 연결 오류는 대표님의 USB 재연결·잠금해제 후 해소됐다. Photos 저장과 실제 주변소리·말소리 청감 수락은 OMNNS1010A의별도대기로 유지한다.
- 원인/수정: 공용 Xcode와 분리한11 재검에서도4K On29.26045/29.37063fps가 재현됐다. diagnostic4 첫 영상 콜백98.052ms 중 writer 시작11.321ms/영상append6.783ms·오디오lock대기87.312ms를 측정했고, 영상보다 약1.6초 앞선 오디오를 같은lock에서 한꺼번에 쓰는 경로를 확인했다. 실시간AAC flush를 최대4chunk로 나누고 pause/finish는 전량drain을 유지한다. FIFO·샘플수·채널·timestamp·해상도·codec·목표FPS·버퍼상한을 유지하며 새async queue/의존성을 추가하지 않았다. 선행 오디오 끝부분 저장 회귀가11 0.631초/18 0.247초에 통과했다. 최종 소스에는 임시 시간 측정 코드가 없다.
- 중간증거/한계: diagnostic2 camera case는PASS이나 DEBUG가없는target이라시간측정invalid였다. 조건을기존Debug 전용SHOTGUIDE_RECORDING_ACCEPTANCE로수정한diagnostic4는4K29.37063fps FAIL이다. fix1은signed build만PASS이고외부Xcode 발견으로 실제case NOT_RUN이다. 같은artifact의fix2는11 FHD29.709366/4K30.241287fps 및4K callback16.787ms로PASS였다. 첫FHD writer 시작74.903ms였으므로 모든callback이17ms라고 확대하지 않는다. 최초실패·보호중단·부분snapshot과sealed archive/IPA를 보존한다.
- 최종 소스: signed Debug BOKKI CAM1.0.3(20), build-for-testing25.799초/exit0, source536 drift0/strict signature PASS, binary SHA `44e443c92c3405cd46ceb2107d724a85ded0686e739ff9ece15ab6eedd2ce4fa`.18 재개 전/실행 후에도536source와binary를 대조했다. TestFlight20의noise core는같고Recorder/해당회귀검사2파일만새로달라 이번 프레임 수정은 업로드20 IPA에 없다. 이번 추가Git/업로드/Store·심사변경/새simulator/runtime/설정복원/기기초기화0이다.
- 실제카메라/마이크 결과: 요청30fps/허용30±0.5fps 기준이며portrait capture angle90 API를사용했다. 실제회전/메뉴 touch/Photos·청감 수락과구분한다.

| 기기 | FHD Omni On | FHD Off | 4K Omni On | 4K Off |
|---|---:|---:|---:|---:|
| iPhone11 Pro | 29.918700 | 30.000000 | 30.276722 | 30.000000 |
| iPhone18 Pro Max | 30.016138 | 30.000000 | 30.190678 | 30.000000 |

- 저장파일/독립decode:8take 모두portrait4:3 1080×1440/2160×2880·On3route/AAC stereo2ch·Off system/mono1ch·audio/video decode PASS다. ffmpeg8clip decode 및AAC finite/끝부분RMS를 확인했다. HEVC B-frame PTS를정렬한 최대간격은11 41.667ms/18 33.334ms이며50ms 초과gap0이다.18의오디오는3.0817~3.1650초다. 모든take의saveToPhotos=false로 검사중Photos/앨범쓰기0이며전체Photos/original bytes를hash한것으로확대하지 않는다.
- native/성능: 양각14회귀에신규선행오디오끝부분보존·기존입력/스테레오/clock/rotation/FIFO/pause/finish/cancel/실패경로를포함한다. 연결AirPods case는사전에제외한자동검사범위다. 통제잡음 AAC288,000 stereo samples의RMS비0.19442277/-14.225058dB,3입력10ms block Debug p95는11 3.588375ms/18 1.415083ms(예산10ms)다. 동일noise core의host16PASS/합성말소리 SNR+4.844728dB는유효증거를재사용하며실제환경청감완료로보고하지 않는다.
- 설치/보존: 양개발앱 BOKKI CAM1.0.3(20)/com.taption.shotguide 설치readback PASS.11 설치3.603초/normal launch0.559초·검사직후main PID22004,18 설치1.996초/normal launch0.472초·PID45541을확인했다. 성공한전후snapshot의prefs 의미변화0/mode-settings bytes 동일·기존support/queue/tmp 내용metadata 변경·삭제0/support 생성0이다. 신규tmp는검사clip/UUID/profraw이며OS containermanagerd의검사파일보호attribute 변경은별도기록했다.11 첫설치전mode-settings복사60초timeout snapshot은invalid로보존하고새r2의copy120초에서12.928초만에전체snapshot을확보해설치/일반실행/보존까지통과했다.
- 재개/완료경계: 대표님의두기기작업없음·11 직접열지않았고작업없음답변에이어 “검사기다려”에따라외부Studio 검사를3220.416초기다렸다. 외부owner/process 중단·변경0이다.11 native14후18 조회4016으로중단한failed transaction은보존했고11 설치를독립완료했다. 이후 “아이폰18 연결·잠금 해제 완료” 답변과fresh baseline에서18 미실행단계만재개해native11.038초/실제case34.248초·독립decode·설치/일반실행/보존까지PASS다. 완료된11 검사/설치는이번18재개에서반복하지않았다. 현재이요청의별도runner/공용잠금소유는없으며다른작업의공유자원을건드리지않았다.
- 명령/산출물: [최종 통합검증](/private/tmp/SG2801-devlogs/OMNFR1010A/final-readback-r1.json) · [검증 상태](/private/tmp/SG2801-devlogs/OMNFR1010A/verification.json) · [실행 명령](/private/tmp/SG2801-devlogs/OMNFR1010A/commands.txt) · [18 완료](/private/tmp/SG2801-devlogs/OMNFR1010A/final-regression-18-transaction-r1-result.json) · [11 설치](/private/tmp/SG2801-devlogs/OMNFR1010A/final-install-11-transaction-r2-result.json) · [원인 측정](/private/tmp/SG2801-devlogs/OMNFR1010A/diagnostic4-root-cause.json). 양native/physical xcresult·8clips·source manifest·built-app-final1.json·양media-readback·각snapshot/preservation·source-final-vs-uploaded20.json·실패/대기/사용자답변·기존sealed archive/IPA를 보존한다.

## OMNNS1010A — 앞선 단계: 동일 TestFlight20 소스의 실기기 오디오 검증 재개 (2026-10-10)

- 결과:대표님이두기기모두작업없음이라고답한뒤현재연결/잠금·설정/원본/큐baseline을새로확보했다.11 Pro/18 Pro Max native 각각13PASS/0FAIL/0SKIP, 통제잡음AAC 저장본RMS비0.194423(-14.225dB)·stereo288,000samples와기존입력/비율/clock/실패회귀를확인했다.3입력10ms block의Debug p95는11 3.570ms/18 1.407ms(예산10ms)다.동일source의host16PASS/합성말소리분석은재사용하며실제말소리청감수락으로확대하지않는다.
- 실제카메라/마이크:18 FHD/4K×Omni On/Off4take PASS, portrait4:3 1080×1440/2160×2880·30±0.5fps·audio/decode를확인했다.On3route·AAC stereo2ch/Off system·mono1ch이며강제portrait capture API를사용했다.실물회전/야외소리수락과구분한다.모든테스트take의saveToPhotos=false이며Photos/앨범쓰기0이다.
- 11 미통과:최초실제case에서On FHD28.371843/4K29.27614fps로2assertion FAIL, Off30.0/30.015966이다.4clip의비율/오디오/디코드는정상이며HEVC B-frame packet순서대신PTS를정렬해본누락은On의첫0.335초안에있고그뒤큰gap은없다.첨부row의state=PASS는비중단XCTAssert의성공판정을대신하지못하므로case결과FAIL을우선한다.동시공용빌드가관찰된환경과초기화를분리해재검하며원인을단정하지않는다.
- 설치/보존:18 signed Debug BOKKI CAM1.0.3(20)/com.taption.shotguide 최종설치readback·test 인자없는normal launch exit0·main process44963을확인했다.양native와실제take후prefs 의미/mode-settings bytes 동일·기존원본/큐/사진/tmp 파일내용metadata 변경·삭제0, support media/queue 추가0이다.새tmp는검사clip/UUID/profraw뿐이며18 설치시검사생성파일5개의OS containermanagerd 보호attribute 추가는별도기록했다.원본bytes/Photos라이브러리전체를hash 검증한것으로보고하지않는다.
- 소스/빌드:새Debug20 build-for-testing5.631초/exit0·source536 drift0·strict signature PASS, binary SHA `6dcdb2bc906136869d5d20c764cef865ac8e5d929e791e30a23087072272b239`.536source가TFOMNI1010 배포manifest와모두같으며이번production 변경/재업로드/commit/push/Store 변경/새simulator0이다.처음helper의post-build guard가19를기대해assert했으나실제build는성공했고Info20/signature/source/binary를직접재검증해재빌드없이수정했다.
- 보호/재개:11 physical r1 뒤공용lock의owner.json이사라져cleanup assert가발생했다.최초runner에공용규약owner.pid가없던오류를수정했고다른작업의lock/process는건드리지않았다.삭제주체는미확인이다.11 r2는새main PID21042를발견해xctestrun/case 실행전에중단했고27.9MB 최신로그복사는30초timeout/0bytes로invalid 처리했다.대표님이직접열지않았고작업없음이라고추가답한뒤새11-pre-physical-r3의설정/큐/원본동일을확인했다.공용Xcode 작업종료후정확한idle PID만graceful stop하고r3 및최종설치를이어간다.현재미통과11 FPS/설치와실제청감/Photos·기존HUD/11버튼·TF 웹대기는유지한다.
- 실행/산출물:[명령](/private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/commands.txt)·[검증](/private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/verification.json)·[native 지표](/private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/native-readback.json)·[18 실제녹화](/private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/18-physical-r1-readback.json)·[11 실패](/private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/11-physical-r1-failure-audit.json).각native/physical xcresult·첨부AAC/실제clip·source manifest·strict signature·build guard repair·pre/post snapshot/preservation·fresh 사용자확인을유지한다.App:[ShotGuide.app](/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app).

## CINAPQ1010 — 시네마 모드 조리개 f/2.8 고정 여부 질의 (2026-10-10, 읽기 전용)

- 추가 질의 확인: 현재 시네마 모드 가상 조리개는 자동 조정이 아니다. CameraLiveApertureButton의automatic 조건이!isCinematic으로 명시적으로 제외하며, 기본값/저장값 또는 수동 변경값을 유지한다. 시네마FocusBehavior.automatic의weak tracking은 초점/피사체 추적이며 f값 자동 변경과 별개다. 이 확인으로 구현을 변경하지 않았다.
- 결과: 현재 TestFlight1.0.3(20)과 해당7소스 SHA가 동일한 코드 기준, 시네마 조리개를2.8로 고정하는 제한은 없다. 상단 조리개 아이콘에서 slider/±0.01 편집이 가능하며 요청값을 activeFormat.minSimulatedAperture...maxSimulatedAperture로 제한해 input.simulatedAperture에 적용한다. UI의 범위 fallback은1.4...16, 앱 초기값/fallback은4.5이고 Reset은 기기 defaultSimulatedAperture를 우선한다. 저장된 값은camera.cinematic.aperture에서 복원한다. 현재 기기의2.8 표시 원인은 실측하지 않았으므로 저장값/적용 오류로 단정하지 않는다.
- 의미/제한: 이는 Cinematic 배경 흐림의 가상 조리개이며 물리 lensAperture와 구분된다. 요청/실제 적용 readback을 구분하고 녹화 중에는 버튼/패널을 비활성화한다. 현재 Xcode iOS27 SDK의AVCaptureInput.h에서도 녹화 중 simulatedAperture 변경은NSInvalidArgumentException이라고 명시한다. 기기 지원 범위가2.8 단일값인지 여부는 이번 질의에서 조회하지 않았다.
- 범위/근거: 질문에 대한 소스/SDK 확인만 종료했다. 구현 변경·빌드·기기 조회/설치/재시작·촬영·Photos/설정/큐 쓰기·새TestFlight 업로드0이다. [명령](/private/tmp/SG2801-devlogs/CINAPQ1010/commands.txt) · [검증](/private/tmp/SG2801-devlogs/CINAPQ1010/verification.json) · [SDK 근거](/private/tmp/SG2801-devlogs/CINAPQ1010/sdk-simulated-aperture.txt). TFOMNI1010 웹 로그인 및OMNNS1010A 등 기존 실기기 대기는 유지한다.

## TFOMNI1010 — 옴니 소음 개선 포함 TestFlight1.0.3(20), 업로드/내부 그룹 API 확인·웹 대기 (2026-10-10)

- 결과: BOKKI CAM1.0.3(20)/com.taption.shotguide를1회 업로드하고 delivery receipt·정확한 marketing version/build·관련 app ID·Apple processing VALID를 확인했다. 새 build ID `bc11739b-496b-4072-8399-49fd7ae3ee6d`를 BOKKI CAM Internal에 추가한 뒤 독립 API 조회로 IN_BETA_TESTING을 확인했다. 그룹 136빌드·기존 1테스터이며 이전135빌드·테스터 ID·그룹 속성 보존, 새 ko/en-US 테스트 설명 readback PASS다. 실제 그룹 Builds/테스터 화면은 Chrome 로그인 만료로 미확인이므로 TFINT82901 전체 완료로 보고하지 않는다.
- 포함 소스/검증: OMNNS1010A의 stationary noise reducer와 강한 음성 anchor 환경음5% 처리를 포함한다. 직전 signed Debug 검증본 source536 중535SHA 동일·project의8설정 build19→20만 변경했다. host16PASS/0FAIL과 동일 합성 말소리 SNR+4.845dB/noise-only -13.211dB를 재사용하며 실제 AAC·A13 처리 예산·주변 소리 청감/Photos 수락은 대기다. archive inputs563 및 phase별source536 drift0, 배포 binary와 UUID가 일치하는 dSYM의 새 reducer30symbols로 실제 링크를 확인했다.
- 빌드/산출물: owner-aware global lock·고정 DerivedData·jobs2로 Release archive135.233초/export15.620초/upload70.262초 모두exit0. 앱/확장3개1.0.3(20), strict signature·binary/dSYM UUID 일치·HealthKit/CareKit/관련 entitlement와usage key없음·iPhone only PASS. Watch는 소스 build번호만 올리고 archive에 포함되지 않았다. IPA21,546,962bytes/SHA256 `e7484d211f6ece587f85f35720795d6615d2d9843bb92da8d49b9971bd080260`. Archive: `/private/tmp/SG2801-devlogs/TFOMNI1010/BOKKI-CAM-1.0.3-20.xcarchive`; IPA: `/private/tmp/SG2801-devlogs/TFOMNI1010/export/BOKKI CAM.ipa`.
- 보존/경계: 심사1.0.3(18)의 WAITING_FOR_REVIEW·선택build18·AFTER_APPROVAL·app이름/bundle 동일을 다시 조회했다. Store/review mutation0, 기기 종료/실행/설치·Photos/설정/앨범/기존 큐 쓰기0, 새 simulator/runtime0이다. 이번 Git commit/push는 수행하지 않았다. main5adc808 위 승인된 로컬 수정과 build20/문서는 미커밋이며 source-state.json·release-source.patch·new-source/에 배포 소스를 봉인했다. 기존 사용자 변경·sealed 산출물·실기기 수락 대기를 보존했다.
- 준비 단계 오류: 최초 번호 guard가 과거1.0.0(20)를 현재 버전의 중복으로 판단해 source변경/업로드 전 중단됐다. app+marketing1.0.3+build20 조건으로 바로잡고 preflight-r2를 통과했다. Release의 strip-D binary에서 일반 symbol을 찾던 검사는 적용 불가였다. strip명령 확인 후 UUID가 일치하는 dSYM으로 링크를 검증했으며 코드/재빌드/재업로드 변경0이다. 최초 실패와 원인 기록을 보존했다.
- 남은 단계: 기존 로그인 요청은 미답변이며 새 자격증명 입력·인증 우회0이다. 정확한 BOKKI CAM Internal에서 build20 테스트 중 목록과 테스터 화면을 확인하고 web/internal/verification 및문서를 갱신한다. 같은 화면에서 이전build19도 확인한 후 TFMAIN1010 대기를 함께 정리한다. API 결과를 웹/클라이언트 설치로 대신하지 않으며 동일 IPA를 다시 올리지 않는다. OMNNS1010A 실기기·청감과11 실제 버튼/기존 Photos·HUD 수락은 별도 대기다.
- 실행/근거: [명령](/private/tmp/SG2801-devlogs/TFOMNI1010/commands.txt) · [검증](/private/tmp/SG2801-devlogs/TFOMNI1010/verification.json) · [Internal](/private/tmp/SG2801-devlogs/TFOMNI1010/internal-readback.json) · [심사 보존](/private/tmp/SG2801-devlogs/TFOMNI1010/store-preservation-readback.json). source-before-archive.json·archive-inputs.json·validation-reuse.json·omni-linkage-verification.json·각archive/export/upload log/result·archive-verification.json·ipa-verification.json·upload-receipt.json·processing-readback.json·api-commands.jsonl·web-readback.json을 보존한다. 인증값·테스터 연락처는 tracked 문서에 넣지 않았다.

## OMNNS1010A — 옴니 주변 소음 처리 보완·호스트/빌드 통과, 실기기 적용 대기 (2026-10-10)

- 제보/원인: 대표님이 주변 소음이 너무 크게 들어온다고 확인했다. 기존 ClearScene fusion은 음성/환경음을72/28 또는85/15로 섞고 nuisance>=0.82에서160Hz 저역만 최대35% 감쇠했다. 동일한48kHz stereo 광대역 잡음의 기존 출력 RMS비1.0013342(+0.0116dB)로 거의 감쇠하지 못함을 재현했다. 새 요구 검사2FAIL과 기존9회귀 PASS를 host-before.log에 보존했다.
- 구현: 기존 CameraQualityCore에 linked-stereo7대역의 인과적 stationary noise reducer를 추가했다. 감지한 주기성/급격한 시작은 프로필 학습에서 보호하고, 지속적인 비음성 배경을250ms 관찰한 뒤 대역별 부드러운 gain으로 감쇠한다. 두 채널에 같은 gain·고정 샘플 수를 적용하고 입력 집합 변경 시 프로필을 재설정한다. 기존 DC 처리·limiter·중복/최대3 route·외부 입력·bypass 경로를 유지한다. 음성 anchor가 확실하고 다른 입력의 음성 점수가 낮으면 환경음 비율을5%로 제한한다. UI·선택 모드·해상도·FPS·기존 설정을 변경하지 않았다.
- 호스트: exact-source16PASS/0FAIL, source drift0. 동일 광대역 잡음 RMS비0.21736085(-13.256dB), 음성 대역1200Hz 시험 신호 대비0.9712389. 조용한 주기성 신호·opposite-phase stereo·bypass·음성 anchor와3입력 유지·짧은 unvoiced attack 및 기존9회귀 PASS다. 이는 통제 신호 결과이며 실제 야외 소리/말소리 청감 수락이 아니다.
- 말소리 fixture: macOS 기본 음성 합성의 같은10.510초 PCM에 동일한 결정적 광대역 잡음을 더해 기존 감쇠0과 수정 기본값을 비교했다. noise-only구간 -13.211dB, speech-reference 대비 투영 gain0.906497, 음성 SNR2.636→7.481dB(+4.845dB), finite·클리핑0·stereo/샘플 수 동일. speech-quality.json과 noisy-reference.wav·denoised.wav를 보존했다. 이후 production 변경은 주석의 공백1개뿐임을 SHA로 역대조해 speech-quality-reuse.json에 기록했으며 검사를 반복하지 않았다.
- 빌드: 다른 Xcode 빌드가 끝난 후 소유 build lock·고정 DerivedData·메모리 압력을 고려한 jobs2로 signed Debug test build45.617초/exit0, source536 drift0·strict codesign PASS. 앱은 BOKKI CAM1.0.3(19), binary SHA는 built-app.json 기준이다. native 테스트에 실제 AAC 저장본의 소음 감쇠/스테레오/비율과3route10ms CPU 예산 검사를 추가해 컴파일했다. host/build를 A13 처리 시간·실제 mic·AAC 저장 통과로 대신하지 않는다.
- 실기기/배포 경계: 최신 CoreDevice에서11 available/unlocked·기존 앱 PID20628 실행 중,18 unavailable.11 작업 유무를 질문했으며 답변 전이다. read-only snapshot만 확보했고 앱 종료/실행/설치·촬영·Photos/기존 큐 쓰기0이다. 새 native/설치/A13 예산·실제 주변 소리 청감 수락은 대기이며 기존 OMNASP1009 수락도 유지한다. 이 수정은 미커밋 로컬 소스/Debug 앱에만 있으며 서버 TestFlight19는 TFMAIN1010 소스9acd4fe다. 이번 Git push/새 TestFlight 업로드0, TFMAIN1010 웹 노출 대기는 그대로다.
- 실행/근거: [명령](/private/tmp/SG2801-devlogs/OMNNS1010A/commands.txt) · [검증](/private/tmp/SG2801-devlogs/OMNNS1010A/verification.json) · [말소리 비교](/private/tmp/SG2801-devlogs/OMNNS1010A/speech-quality.json). host-before/after1/final1.log·각result.json·speech-quality-reuse.json·build-r1.log/result·source-build-r1.json·signature.log·built-app.json·devices-before.json·11-readonly-r1/를 보존한다. Native runner는 새 idle-confirmation과 pre-native snapshot을 요구하며 아직 실행하지 않았다. App: `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`.

## TFMAIN1010 — main 반영·TestFlight 1.0.3(19) 업로드/내부 그룹 API 확인, 웹 노출 확인 대기 (2026-10-10)

- Git: 승인된 IP11MD1010 구현·테스트와 앱/확장/Watch 8설정의 build18→19 및 문서를 main `9acd4fe8127aace79c3ce95ea3c6e88be83ff0fe`에 커밋/push했다. 당시 원격 main SHA 일치·clean을 확인했다. 아래 결과 문서의 후속 커밋/push와 최종 SHA·clean은 `final-git.json`으로 확인한다. 사용자 변경·기존 산출물을 보존했다.
- 검증 재사용: IP11MD1010 source534 중 project build 번호 외533 SHA 동일, production/test 코드 변화0. host5PASS,11/18 native 각2PASS,18 실제12버튼 전환1PASS를 재사용한다. Release archive/export/upload 후에도 source534 drift0이며,11 실제 버튼 확인과 기존 PHAPQ01010/MP4FOC1009/HUD/Photos 대기는 유지한다.
- 빌드/업로드: owner-aware build lock·고정 DerivedData·jobs4로 Release archive100.347초, export16.461초, upload65.943초 모두 exit0. 앱·확장3개 모두 BOKKI CAM1.0.3(19), strict signature와 binary/dSYM UUID 일치 PASS. Watch는 archive에 포함되지 않았다. IPA21,538,873bytes/SHA256 `c2390205a15efcc836f0742cbf115c5af026e899f32659616d56013f81fcf904`. 업로드 receipt/build ID `30428d18-427f-4594-92e1-ca5f7c66ad19`가 일치하고 실제 앱·marketing version·build19·processing VALID를 조회했다.
- 내부 그룹 API: BOKKI CAM Internal(`6a07ae25-4122-4f8d-b215-16874a39683b`)에 정확한 build19를 추가하고 독립 조회로 `IN_BETA_TESTING`을 확인했다. 그룹 빌드135개·기존 테스터1명, 이전134빌드·테스터 ID·그룹 속성 보존. 새 빌드의 한국어/영어 테스트 설명 readback PASS. 기존 심사1.0.3(18)는 `WAITING_FOR_REVIEW`·`AFTER_APPROVAL`·선택 build18 동일하며 review mutation0이다.
- 남은 단계: Chrome App Store Connect 세션 만료/로그인 화면을 직접 확인했고 대표님께 로그인을 요청했다. 그룹 Builds 목록의1.0.3(19) 테스트 중 표시와 테스터 화면 노출은 미확인이다. TFINT82901에 따라 TestFlight 전체 완료로 처리하지 않으며 TFMAIN1010은 이 웹 readback만 temp.md에 남긴다. TestFlight-client 설치·새 기기 실행/촬영·Photos/큐 변경·심사 재제출·새 simulator/runtime 작업0이다.
- 실행/산출물: [명령](/private/tmp/SG2801-devlogs/TFMAIN1010/commands.txt) · [검증](/private/tmp/SG2801-devlogs/TFMAIN1010/verification.json) · [내부 그룹](/private/tmp/SG2801-devlogs/TFMAIN1010/internal-readback.json) · [Git](/private/tmp/SG2801-devlogs/TFMAIN1010/final-git.json). ASC 요청은 api-commands.jsonl, 서명/dSYM은 archive-verification.json, 업로드/처리는 upload-receipt.json·processing-readback.json, 심사 보존은 store-preservation-readback.json, 웹 대기는 web-readback.json에 기록했다. Archive: `/private/tmp/SG2801-devlogs/TFMAIN1010/BOKKI-CAM-1.0.3-19.xcarchive`; IPA: `/private/tmp/SG2801-devlogs/TFMAIN1010/export/BOKKI CAM.ipa`. 인증값과 테스터 연락처는 tracked 문서에 포함하지 않았다.

## IP11MD1010 — 아이폰11 사진 계열에서 영상 전환 실패 (2026-10-10, 수정·양 native/18 UI 통과, 11 버튼 확인 대기)

- 결과: 수정본 BOKKI CAM 1.0.3(18)을 아이폰11 Pro와18 Pro Max에 최종 설치하고 이름·버전·build·bundle readback 및 테스트 인자 없는 일반 launch exit0를 확인했다. 아이폰11은 일반 Photo/single graph ready·busy=false까지 확인했다. 실제 카메라 native는 양 기기 각각2PASS, 아이폰18 실제 버튼12전환은1PASS다. 아이폰11 UI runner는 초기화 timeout으로 case를 시작하지 못했으며, 직접 버튼 전환 확인을 요청해 이 기준만 temp.md에 남긴다.
- 원인:11 로그에서 Multi Camera/Creator 요청은 수신됐지만4K30 preflight 하드웨어 비용0.540812가 Auto 적용 뒤1.1911111로 증가해 SDK 한도1을 넘었다. 세션 시작 실패→Photo fallback이 반복됐다. 일반 Video는 수정 전17:50:33UTC ready1회가 있었으므로 모든 영상 모드가 미지원이라고 확대하지 않는다.
- 수정: VideoModes/MultiCameraAutomaticStabilizationPolicy가 Auto에 한해 실제 지원 알고리즘과 현재 하드웨어 비용으로 선택한다. 포맷 scan/cache/retained graph에도 같은 처리를 적용하고 안정화 적용 후 최종 비용을 검사한다. 선택 센서·4K·FPS·HDR·명시 선택을 유지하며 미지원 조합을 Off로 숨기지 않는다. thermal/저전력/처리 부하를 이 선택 조건으로 사용하지 않는다. candidate scan의 반복 readback 로그는 억제하고 최종 적용값은 기록한다.
- host: exact-source 격리 package5PASS/0FAIL. 한도 안 Auto 유지·지원 비용 기반 선택·명시 선택 보존·미지원/NaN 거부를 확인했다. 최초 host의 macOS26 deployment 누락은 harness만 수정해 host-r2에서 통과했다.
- 실기기 native:11-native-r1=2PASS/0FAIL/0SKIP(49.195초),18-native-r2=2PASS/0FAIL/0SKIP(26.087초). 실제 Auto→Off→Auto/cold·warm·front main 전환에서 양3840×2160@30·동일 센서·fallback=false를 확인했다.11 Auto는 요청 automatic을 유지하고 preferred/active2(cinematic), 실제 cost1.0으로 시작했다.18은 native Auto(-1)·front active3/back active5·cost0.5를 유지했다. FHD30 Off/Low/High/Auto/Action/Off 회귀도 통과했다. production source와 해당 test source가 최종본과 동일해 유효 native 결과를 재사용했다(native-final-reuse.json).
- 아이폰18 UI:18-ui-r6=1PASS/0FAIL/0SKIP(82.467초), 실제 버튼으로 creator→multiPhoto→dualCapture→video→cinematic→video→dualCapture→multiPhoto→creator→photo→portrait→photo의12회 전환을 확인했다. 각 target graph ready·capture idle과 양 native pane 접근,12스크린샷/전체 capability readback을 보존했다. NoPreferencePersistence/ManualProcessingQueue/SkipPhotoSave로 설정과 기존 큐를 격리하고 셔터는 누르지 않았다.
- UI 실패의 구분:11-ui-r1/r2는 모두 iOS automation mode 활성화 timeout으로 case 미시작이다.18-r2/r3의 Video AX hittable=false는 실제 버튼을 누르기 전 판정 실패였다.44pt 영역(r4)·controls zIndex(r5) 실험도 효과가 없어 production UI 변경을 모두 원복했다. r6에서 화면 내 실제 버튼 bounds·셔터 제외를 확인한 중심 터치가 정상 ready/idle에 도달해 AX 오탐과 제품 전환을 분리했다. 실패 artifact는 보존한다.
- 빌드/설치: 최종 signed test build35.301초/source534 SHA drift0/strict codesignPASS. binary SHA256 `d2cda2d0396107857576abdc9b4902f38fa6b3dfd1305cf9e6fa690d4326910f`, bundle `com.taption.shotguide`. 최종 설치11=13.824초·18=3.306초/readbackPASS. 최초 설치 binary78e7…와 문서는 initial-install-evidence/에 보존했다. build/install은 기능 통과와 구분한다. 다른 작업의 build lock이 사용 중일 때 기다렸으며 해당 프로세스/공유 자원을 변경하지 않았다.
- 보존: 최초 설치의 OS containermanagerd data-protection attribute 추가는 별도 기록했다. 이후 native/UI→최종 일반 실행 구간은 양 prefs 의미·mode-settings bytes 동일, 기존 사진/큐/원본 및 tmp 기존 파일 metadata 변경/삭제0, media/queue 추가0이다. 새 tmp는 XCTest coverage profraw와 UUID 디렉터리뿐(11=2경로·18=12경로)이다.11의 실패2journal/원본6개와18 완료journal/원본·처리본을 보존했다. Photos 쓰기/삭제·사진/녹화·기존 큐 조작·설정 복원·앱 제거0이다.
- 일반 실행과 제한: 양 기기 normal launch exit0/test arguments 없음/기존 앱 종료 없음.11 최신 camera_start_ready는00:38:15UTC Photo/single·busy=false,18은 main process readback을 확인했다.18 대용량 최신 normal 로그2회 복사가 CoreDevice7000/socket closed로 정확히20,000,000bytes에서 잘려 stale/incomplete였다. invalid.json으로 제외했으며 최종 작은 prefs/mode/files snapshot은 r2로 완전하게 다시 읽어 보존을 확인했다.18 일반 실행 후 camera-ready 로그는 미확인이고, 앞선 native/12회 UI 통과와 혼동하지 않는다.11 미러링 잠금의 background camera interruption reason1도 Auto 비용 실패와 별개의 과거 원인이다.
- 남은 기준:11 실제 사진→멀티카메라→Video→사진 버튼 전환. 사용자 확인 답변 또는 정상 작동하는 physical UI 자동화의 readback이 필요하다. 동일 초기화 실패를 무작정 반복하지 않는다. 현재 main8a525f6 위 미커밋 변경이며 이번 요청의 Git commit/push·Store/TestFlight·simulator/runtime 작업0이다. 기존 PHAPQ01010/MP4FOC1009/HUD/Photos 대기는 유지한다.
- 실행/산출물: [명령](/private/tmp/SG2801-devlogs/IP11MD1010/commands.txt) · [검증](/private/tmp/SG2801-devlogs/IP11MD1010/verification.json) · [보존](/private/tmp/SG2801-devlogs/IP11MD1010/preservation.json) · [11 native](/private/tmp/SG2801-devlogs/IP11MD1010/11-native-r1.xcresult) · [18 native](/private/tmp/SG2801-devlogs/IP11MD1010/18-native-r2.xcresult) · [18 UI](/private/tmp/SG2801-devlogs/IP11MD1010/18-ui-r6.xcresult). host-r2.log·host-source-parity.json·native-final-reuse.json·source-build.json·installed-source.json·signature.log·각 install/launch result·완전한 전후snapshot·readback JSON/스크린샷·실패/invalid artifact를 보존한다. App: `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`.

## MAINIP1010 — 전체 변경 메인 커밋·푸시·두 아이폰 설치 (2026-10-10)

- 결과: main의 누적 구현·테스트·BOKKI CAM 브랜드/스토어 자료177파일을 `bea3272b90aa33b65b4d5710a4762a743084569e`로 커밋하고 일반 push했다. 원격 main SHA 일치와 push 직후 git status --porcelain 빈 결과를 확인했다. 기존 변경과 공개 자료를 보존했고 새 브랜치/강제 push/파일 정리를 하지 않았다.
- 검증 재사용: PHAPQ01010 signed Debug app과 현재 코드532파일 SHA가 모두 같다(drift0). 해당 host/native/큐 검증을 재사용하며 이번 요청에서 촬영/UI 시험과 재빌드는0회다. staged diff --check·JSON/xcstrings 파싱·자격증명 패턴 검사를 통과했다. 연락처 보존 증거는 값 대신 bool만 기록되어 있고 공개용 캡처에 개인 테스터 연락처가 없다.
- 설치/실행: 고정 DerivedData의 BOKKI CAM1.0.3(18), bundle `com.taption.shotguide`, strict codesign PASS. binary SHA256 `202e459efba19d10965999987ecf0514a8a04023c557952e4ce96ef94a79f550`. 아이폰11 Pro 설치13.753초, 아이폰18 Pro Max3.278초, 모두 exit0·앱 이름/버전/build/bundle readback 일치·normal launch exit0다. owner-aware 설치 lock을 해제했다.
- 설치 구간 보존: before→after-install 양 기기 prefs 설정값/mode-settings bytes 동일, 기존 사진·큐·원본 파일 metadata 변경/추가/삭제0.18의 Settings 파일에 OS containermanagerd의 data-protection extended attribute만 추가됐다. 앱 제거·Photos 쓰기/삭제·설정/큐 복원0이다.
- 현재 활동은 별도 기록: 설치 전11에 새 multiPhoto2건이 있었고 원본3개씩 저장 후 measured_pts_delta_exceeded_50ms로 blocked였다. 두 manifest는 설치 후에도 동일하며 원본6개를 유지했다. normal launch 이후18에서는02:58:09KST의 singlePhoto1건이 completed, 원본1·처리본1 PhotoKit ID 저장, focusStackCaptureExecuted=false/recommended1이었다. 해당 사진 요청의 SW f/1.48과 이후 현재 설정 f/1.4 변경을 구분했다. 기존 파일 삭제/사진·큐 metadata 변경0이며 현재 사진/설정을 보존했다. 새 사진/값 변경의 실행 주체는 아직 확인되지 않았으며 사용자 확인을 요청했다. 이를 agent 촬영 시험이나 실물 조리개 수락으로 보고하지 않는다.
- 완료 경계: main 코드 push→양 기기 설치 순서를 지켰다. 설치 후 검증 문서는 별도 commit/push하고 마지막 SHA/clean readback을 final-git.json에 남긴다. PHAPQ01010/MP4FOC1009 및 기존 HUD/Photos의 실물·시각 수락 대기 항목은 temp.md에 그대로 남는다. 새 simulator/runtime·Store/TestFlight 작업0이다.
- 실행/산출물: [명령](/private/tmp/SG2801-devlogs/MAINIP1010/commands.txt), [검증](/private/tmp/SG2801-devlogs/MAINIP1010/verification.json), [보존](/private/tmp/SG2801-devlogs/MAINIP1010/preservation.json), [Git](/private/tmp/SG2801-devlogs/MAINIP1010/final-git.json). source-build.json·installed-source.json·git-code-verification.json·11/18-install-result.json·launch-results.json·각 기기 before/after-install/final snapshot·18-new-photo-manifest.json을 보존했다. App: `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`.

## PHAPQ01010 — 일반 포토 단일 셔터·SW 조리개 피사체 보호·사진 큐 (2026-10-10)

- 결과/원인: ordinary Photo의 자동 근접 focus stack3프레임을 명시적 요청으로 제한해 일반 셔터는1회로 고쳤다. 이전 native manifest7건의3-frame 실행과 실제 원본/처리 책상 사진을 대조했다. 기존 processed 사진은 사람 없는 all-background mask로 전체 블러였고, 수정본은 depth/matte 검증 또는 Vision foreground instance mask를 적용한다. 피사체가 없으면 입력을 그대로 유지하며 적용 성공으로 표시하지 않는다(subject_unavailable). LUT 영역 mask는 독립 유지, preview의64×64CPU mask 검증은 cadence를 따라 segmentation worker에서 수행한다.
- 큐: active/enqueue wakeup을 coalesce하고 기존 직렬 queue/per-take lock으로 priority→composition 처리까지 이어간다. 기존18사진36작업은29singlePhoto completed/7multiPhoto outputsPersisted였으며 재개한7합성은 측정 PTS차이50ms 초과로 blocked였다. 같은 원본으로 복구할 수 없는 실패만 실패/noncompleted/재촬영 안내를 유지하고 canStart/canRetry/자동dispatch를 막는다. transient 저장/권한/IO 실패 재시도는 유지한다. queue 자체의 완료 bool도 영구실패가 남았는데 성공으로 보고하지 않는다.
- 대표님 조작/보존:17:08:25UTC(02:08:25KST)에7실패 작업을 직접 삭제했고 사용자 답변으로 확인했다. snapshot42경로 삭제와 로그7delete event가 일치한다. 재생성/복원0. PhotoKit의 정확한 기존 original IDs21개를 읽어21/21 존재와 ID 일치를 확인했다. 모든 검사는 Photos쓰기/삭제0이며 native test는 자기 UUID fixture만 정리한다. 기본 원본+처리본 저장 설정을 유지한다(촬영1회와 앨범2결과는 별도). visible 사진 manifests는 최종11=33completed,18=29completed. mode-settings bytes 동일·prefs 설정값 동일을 확인했다. 마지막 normal launch에서 각 기기 preview/LUT JSON Data3키의 순서만 재직렬화되어 raw bytes는 달랐지만 decoded JSON은 모두 같았다. 오래된 설정으로 복원하지 않았다.
- host: exact-source FocusStack 정책/실행+foreground wake14PASS; mask compositor/person/subject15개 고유PASS(마지막 real Vision flat-gray 포함); immutable failure 정책3PASS. 합계32개 고유PASS. core/lut/portrait 규약은 회귀에서 유지했다.
- 실기기: iPhone11 Pro iOS27.0.1과18 Pro Max iOS27.2 최초native 각18PASS/0FAIL/0SKIP. 실제UW의 Photo native requestID5/셔터1회/recommended1/executedfalse/HEIF4032×3024, Photos쓰기0. encoded checkerboard/matte는 피사체 contrast80% 초과 보존·배경contrast65% 미만/해상도 유지, gray는 byte동일, aperture-only checkpoint 중복 없음.18기존 실제 책상 원본 reprocess1PASS: 실제 Vision은 분리 피사체를 찾지 못했고 선명한 원본bytes/SHA256 완전동일·source파일쓰기0. 유효 mask의 배경 블러 테스트와 이 unsupported scene fallback을 구분한다.
- 최종 큐 회귀:18-native-r5=10PASS/0FAIL/1SKIP,11-native-r3=9PASS/0FAIL/0SKIP. 모든 run mode/legacy manual retry에서 영구실패 journal·원본 바이트를 다시 쓰지 않고, queue worker가 해당 job을 dispatch하지 않으며 완료로 보고하지 않는 것을 검증했다. transient retry와 order/cancel/manual/repeated start7회귀도 통과. SKIP1은 사용자가 삭제한7job의 기존큐 readback이며, PhotoKit21원본 검사는 별도로PASS.11-r2는 fresh lock guard에서 시험시작 전 차단됐고 unlock 후r3로 완료했다.
- 빌드/설치: final signed Debug BOKKI CAM1.0.3(18), source532 drift0, build-for-testing4.539초/strict codesignPASS. 최종 binary SHA256 `202e459efba19d10965999987ecf0514a8a04023c557952e4ce96ef94a79f550`.18 install3.156초/11 install9.219초, 두 이름/version/build/bundleIdentifier readback 일치와 normal launch exit0. source가 같은 실제 셔터/마스크/reprocess 검증은 재사용하고 새 큐 분기는 양 기기에서 다시 검사했다. Git diff --check PASS. Git/Store/TestFlight/simulator 작업0.
- 실패/제한: 초기mask host는 crop border resampling이 가짜foreground를 만들어 실패→clamp-before-scale로 수정/재검사.18-native-r2는 복잡한 책상에서 instance가 나온다고 잘못 가정한 검사1실패→원본보호 fallback 계약을 r3에서 확인(production 변경0).18-r4는 사용자 삭제 후 옛7경로를 읽다1실패→이벤트/사용자 확인 후r5에서 SKIP으로 분리했고 삭제를 되돌리지 않았다. build-r6은 새 opt-in helper의 try 누락으로 test compile 실패→수정, source drift0 성공. 두 대용량 CoreDevice 복사는7000/socket closed로 partial/stale였으므로 invalid metadata로 제외하고 native의1MiB tail export를 사용했다. 이 실패 증거를 보존한다.
- 남은 수락: 일반 main UI 셔터의 새 Photos 원본+처리본 화면 및 실물 피사체의 SW aperture 경계/초점/배경 흐림 시각 확인. MP4FOC1009의4배 센서 선택·근원거리/손떨림·Photos 수락도 유지한다. build/native/설치를 이 시각 수락으로 대신하지 않는다. PHAPQ01010은 이 기준만 temp.md에 남긴다.
- 실행/산출물: [실행 명령](/private/tmp/SG2801-devlogs/PHAPQ01010/commands.txt), [검증](/private/tmp/SG2801-devlogs/PHAPQ01010/verification.json), [보존](/private/tmp/SG2801-devlogs/PHAPQ01010/preservation.json), [리뷰](/private/tmp/SG2801-devlogs/PHAPQ01010/review.json), [요청 diff](/private/tmp/SG2801-devlogs/PHAPQ01010/change.patch). host/와 policy-host.log·mask-host-r2/r3.log·failure-policy-host.log,18-native-r1/r3/r4/r5.xcresult,11-native-r1/r3.xcresult,18-native-reprocess-r3/,18-photos-original-readback.json·18-queue-readback.json·user-queue-deletion-confirmation.json·source-build.json·native-validation-reuse-final.json. App: /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app.

## HUDLAN1009 — 멀티카메라 가로 메뉴·좌측 위젯·우측 세로 지도 (2026-10-09 23:50 KST)

- 구현 결과: 세로 고정 카메라 UI의 양 가로 방향에 별도의 upright 표시 canvas를 적용했습니다. PiP/HUD 메뉴는 영상 상단 중앙, 정보7위젯은 왼쪽 영역, 지도는 오른쪽 세로형 영역입니다. CameraUI/HUDLandscapeLayout이 live/저장 renderer의 배치·지도 경계와 기존 단계 크기 제한을 공유합니다. portrait 경로와 사용자의 저장 위치/크기/방향/배경을 유지하며 단순 회전으로 UserDefaults를 재작성하지 않습니다. 가로 편집 때 다른 위젯의 저장 위치를 함께 바꾸지 않습니다. capture 회전 정책은 유지하고 새 journal의 optional landscapePresentation은 실제 main-pane 출력도 가로일 때만 적용하며 옛 journal은 false로 읽습니다.
- 호스트/native: 실제 source와 byte-identical한 최소 host package의 XCTest collision5 + Swift Testing landscape4/size4 =13PASS. 지도0~9단계·3canvas·좌표 극값·legacy oversized map·양 방향 inverse projection, fractional full-width sidebar regression을 확인했습니다. 아이폰18 Pro Max(iOS27.2) native r2 11PASS/0FAIL/0SKIP: sidebar 비충돌/수직 지도/저장 journal roundtrip·legacy false·실제 SwiftUI render 및 기존 크기/dock/collision 회귀입니다. 최종 변경이 root menu 조립·회전 container·UI fixture에 한정되어 동일 renderer/model/widget/policy/native test SHA를 대조하고 native 통과를 재사용했습니다(native-validation-reuse.json).
- 실제 UI: 아이폰18의 실제 두 카메라를 켜고 방향/GPS metadata를 주입했습니다. 최종 r4의 가로 양 방향 검사1PASS/0FAIL/0SKIP, 동일 production source와 portrait fixture의 r3 크기 검사1PASS를 재사용했습니다. 각 방향 upright canvas782×440pt, 메뉴 glyph union 중심X390/기준391(오차1pt), Y24~40.33pt, 지도X586.667~782·195.333×440pt, 정보7카드 모두X7.667~273.667 안이며 서로 비충돌입니다. 실제 HUD 메뉴 열기와 screenshot을 확인했습니다. 세로 크기는9→확대9→최소0→손잡이1→확대9를 확인했습니다. 이는 손으로 돌린 센서 전이·실제 GPS 이동·새 Photos 영상의 검증이 아닙니다.
- 빌드/설치: 최종 signed Debug build25.487초/exit0, source520/drift0, strict signaturePASS·새 변경 라인 warning0·git diff --checkPASS. 아이폰18 설치2.636초/exit0, BOKKI CAM1.0.3(18)/com.taption.shotguide readback 일치. executable SHA256 `cd3eb87df02c64fa7980c39c18239128147a22c0a0a7ed8aa2acaae45e21c523`. 소유 build lock 해제. 아이폰11 Pro는 마지막 fresh snapshot도 locked여서 native/UI·설치 요청0이며 기존 main PID19429를 유지했습니다.
- 실패와 보완: native r1에서 fractional full-width frame의 maxX-width가 minX보다 미세하게 작아 ClosedRange가 crash했습니다. endpoint 하한 guard와 host/native 회귀를 추가해 해결했습니다. UI r1에서는 부모 접근성 ID가 자식 버튼 ID를 덮어 제거했고, 사용자의 기존 Equal Split 대신 검사용 PiP를 runtime에서 명시 선택했습니다. UI r2의 메뉴 중앙 오차56.33pt는 menu와 HUD의 서로 다른 safe-area 좌표가 원인이어서 full-image GeometryReader를 공유하도록 수정했습니다. r3는2PASS였으나 종료용 app.tap이 HUD Style을 선택한 촬영 컷을 발견해 메뉴를 열기 전에 layout screenshot을 찍고 모호한 tap을 제거한 r4에서 양 방향을 재확인했습니다. portrait fixture와 production source가 r3와 동일함을 별도 SHA/본문 비교로 입증했습니다. 최초 실패를 통과로 재분류하지 않습니다.
- 첫 UI의 부작용: r1 portrait map press가 Equal Split에서 셔터를 눌러23:10:43에 테스트 녹화가 시작됐습니다. teardown으로 종료되어 Take-3B50D048-6219-49E7-AF21-CFA1B68BBD23의 MOV2개는 moov가 없는 미완결 파일이며 WAV는3.611초입니다. 기기 파일과 `/private/tmp/SG2801-devlogs/HUDLAN1009/ui-r1-capture-preserved/`의 복사본을 보존했습니다. 검사 구간 diagnostic에서 Photos save-completed 이벤트는 관찰되지 않았으며 전체 Photos 보존을 이벤트 부재만으로 단정하지 않습니다. 이후 fixture는 PiP/SkipPhotoSave로 보완했고 추가 녹화 Take·큐 추가0을 확인했습니다.
- 데이터 보존: 최초18 snapshot 이후 기존 일반 앱 session90221C44가13:45:25~14:04:19 UTC에 실행됐고,13개의 새 photo manifest와 Settings JSON의13:56:15 변경은 native host 시작14:04:27 이전입니다. aperture/mode/photo resolution/video formats/resolution/stabilization6키의 현재 값을 보존했으며 과거 값으로 복원하지 않았습니다. 원래11=173/18=133 JSON 및 기존 media/queue의 삭제0, Settings 이외 원본 size/mtime 변화0입니다. after-ui-r1→최종과 설치 전→최종은 preferences/mode-settings 의미 변화0·app 원본/큐 추가/변경/삭제0(진단 로그 제외)입니다. Photos 열거/삭제나 새 저장본 수락 검사를 수행하지 않았습니다.
- 남은 범위:11 잠금 해제 후 현재 작업 확인·새 source/snapshot/revision으로 native/UI/설치, 실물 가로 양 방향/세로 복귀 화면, 새 HUD Photos 저장본. PiP에서 직접 검증한 범위와 다른 MultiCam 배치의 UI 수락을 구분하며 temp.md HUDLAN1009를 유지합니다. 새 simulator/runtime·Git commit/push·Store/TestFlight 작업0입니다.
- 명령/산출물: `/private/tmp/SG2801-devlogs/HUDLAN1009/commands.txt`·verification.json·review.json·preservation.json·task.patch·source-build.json·host.log·host-source-parity.json·native-validation-reuse.json·portrait-validation-reuse.json·18-native-r2.xcresult·18-ui-r3/r4.xcresult·18-final-relevant-events.json·ui-r1-capture-preserved/analysis.json. 대표 화면은 `18-ui-r4-HUDLAN1009-landscapeLeft-layout.png`·`18-ui-r4-HUDLAN1009-landscapeRight-layout.png`와 양 HUD menu PNG입니다. app artifact는 `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`. 실제 helper 명령과 재실행 경계는 docs/development-validation.md HUDLAN1009에 있습니다.

## HUDTAL1009 — 빨간 선까지 희미한 디밍 구간 확대 (2026-10-09)

- 결과: 디밍 배경만 Gaussian falloff와 투명 외곽 taper로 변경하고 좌우75%/상하250%까지 넓혔다. 진한 배경의 도달 위치는 기존 core 안쪽0.8H이며 실제 지도 tile/route viewport1.5W×2.5H·지도 위치/크기/방향·floating road-only·도킹/영상 clipping은 유지했다. 공통 mask를 미리보기/저장에 적용하고 cache version11로 구분한다.
- 실제 출력 비교: iPhone18의 production 저장 PNG를 같은320×200 core에 정렬했다. 사용자 빨간 선의 추정 거리1.3H에서 alpha2/255(0.8%)→17/255(6.7%). 실제1~10% 꼬리 구간은65→159px, 약2.45배다. 수치는 fade-comparison.json이며 주관적인 연결감 수락은 별도다.
- 검증: 실제 정책과 동일 source의 host10PASS, iPhone18 Pro Max(iOS27.2) native15PASS/0FAIL/0SKIP(미리보기/저장 alpha4/255 이내, 실제 MapLibre5속도 투영, 저장 도킹48조합), 최종 UI r3의 세로·가로 영상 검사2PASS/0FAIL/0SKIP 및 screenshot12장. 가로는 portrait UI 안의 landscape video이고 실물 회전·새촬영/Photos 저장 검사는 아니다.
- 실패 보존/검사 보정: UI r1의 가로 첫 축소가0.8561에 머물렀고, r2는 축소/상단 이동 뒤 작은 손잡이 조작에서 편집 종료되어 하단 이동이 실패했다. 원본 log/xcresult/영상/터치 event 및 runtime 진단을 보존했다. 움직이는 손잡이 기준의 목적 좌표를 화면 기준으로 고정하고 손잡이 직접 시작·0.25초 press·편집 유지 assertion을 적용한 r3에서 두 화면이 통과했다. r2의 정확한 hit interception 원인은 확정하지 않았다. r1 이후 production/native/host source 변화0, UI fixture만 변경되어 host/native 통과를 재사용했다(validation-reuse.json).
- 빌드/설치: 최종 signed Debug BOKKI CAM1.0.3(18), build22.341초/source505 drift0/strict signaturePASS. iPhone18 설치4.947초, iPhone11 Pro 설치13.429초, 양쪽 이름/version/build/bundle ID readback 일치. app SHA256 `85d632898faa79d93dab54bcd793365f386d6e1c464d5aec3bfc773b6b943617`.
- 보존:11 preferences/mode-settings 의미 변화0.18 mode-settings 의미 변화0이나09:45:12의 별도 실행에서 JSON mtime 변경; 같은 실행09:45:12~35의 이동·pinch 로그와 일치하는 지도 설정3키가 변경됐다(x0.5265→0.5, scale0.55→0.982448). 선택한 자동 검사는 pinch를 수행하지 않으며 사용자 직접 조작 여부를 비동기 확인 중이다. 현재 값을 그대로 보존하고 과거 설정 복원0. 기존 JSON11=173/18=124, Settings 재직렬화 이외 원본/큐 metadata 변화0·삭제0, Photos 촬영/쓰기/삭제/열거0. raw preservation.json과 preservation-interpretation.json을 구분한다. Git/Store/배포 archive 변경0, 소유 build lock 해제 확인.
- 대기: iPhone11은 마지막 fresh lockState도 passcodeRequired=true라 UI/native 실행0. temp.md HUDTAL1009를 유지하고 잠금 해제 후 최신 source/snapshot으로 같은 검사만 이어간다. 이전 HUDSOF/HUDDIM/HUDVPT의11 대기는 최신 공통 검사로 확인하며 사용자 연결감 수락·기존 HUDEDG1008의 새촬영/Photos 수락은 별도다.
- 실행/산출물: `/private/tmp/SG2801-devlogs/HUDTAL1009/commands.txt`·verification.json·fade-comparison.json·preservation.json·preservation-interpretation.json·review.json·change.diff·validation-reuse.json·host.log·host-source-parity.json·18-native-r1.xcresult·18-ui-r1/r2/r3.xcresult. 대표 화면 `18-HUDTAL1009-portrait-narrow-bottom-side-surround.png`·`18-HUDTAL1009-portrait-drag-top.png`. signed app는 `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`. 명령은 `swift test --package-path /private/tmp/SG2801-devlogs/HUDTAL1009/host --jobs 4`, 같은 폴더 build.py·run-device.py18native/ui/r2/r3·install.py·snapshot.py11/18before/after·verify-preservation.py·compare-fade.py 및 `git diff --check`.

## HUDSOF1009 — 디밍 경계 완화 및 자연스러운 연결 (2026-10-09)

- 결과: 디밍 외곽을 좌우50%/상하150%로 두 배 확대하고8분할 cubic 대신32분할 quintic smootherstep으로 양끝을 완만하게 연결했다. 실제 지도 tile/route viewport는 이전 좌우25%/상하75%와 같은 크기를 유지한다. 미리보기·저장 composite에서 배경/지도 feature 범위를 분리해 같은 alpha를 사용한다. 영상 clipping·도킹·floating road-only·지도 위치/크기/방향/opacity를 유지하며 cache version10으로 구분한다.
- 검증: repository와 동일한 정책/테스트 source host9PASS. iPhone18 Pro Max(iOS27.2) native15PASS/0FAIL/0SKIP: production SwiftUI와 저장 CoreGraphics의 양옆·모서리·넓은 상하 fade alpha가4/255 이내로 일치하며 저장 도킹48조합을 통과했다. 실제 MapLibre 투영은0/10/25/50/100km/h의 이전 viewport를 유지했다. 실제 카메라의 세로·가로 영상에서 축소/상하 이동/resize UI2PASS/0FAIL/0SKIP 및 스크린샷12장을 확인했다. 가로는 portrait UI 안의 landscape video이며 실물 phone rotation은 미실행이다.
- 경계 비교: 동일320×200 core의 production 저장 mask에서 좌우 halo80→160px, 상하150→300px. core 왼쪽4px 밖 alpha251→255,16px 밖228→253으로 본체에 연결되는 구간이 완만해졌으며80px 밖은0→130으로 외곽이 넓어졌다. raw 픽셀 비교는 fade-comparison.json. 자연스러운 정도의 최종 사용자 화면 수락은 별도다.
- 빌드·설치: signed Debug BOKKI CAM1.0.3(18), build21.768초/source505 drift0/strict signaturePASS. iPhone18 설치2.863초, iPhone11 Pro 설치10.319초, 양쪽 이름/version/build/bundle ID readback 일치. 최종 app SHA256 `c6d175ae15e83c1a92fecb38ca92d9a3c6cf49eb97f2765485728584ae44a89c`.
- 보존·대기: preferences/mode-settings 의미 변화0, 기존 JSON11=173/18=124와 원본/큐 metadata/삭제 변화0, Photos 촬영/쓰기/삭제/열거0. Git/Store/배포 archive 변경0, 소유 build lock 해제 확인. iPhone11은 passcodeRequired=true로 UI/native 실행0이라 temp.md HUDSOF1009 유지. 이전 HUDDIM1009/HUDVPT1009의11 검사도 현재 HUDSOF1009 source의 검사를 우선해 이어간다. 새촬영·Photos 저장본 수락은 기존 HUDEDG1008과 별도다.
- 실행·산출물: `/private/tmp/SG2801-devlogs/HUDSOF1009/commands.txt`·verification.json·preservation.json·review.json·request.diff·host-source-parity.json·host.log·18-native-r1.xcresult·18-ui-r1.xcresult. 대표 화면은 `18-HUDSOF1009-portrait-narrow-bottom-side-surround.png` 및 `18-HUDSOF1009-portrait-drag-top.png`. signed app는 `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`. 실행은 `swift test --package-path /private/tmp/SG2801-devlogs/HUDSOF1009/host --jobs 4`, 같은 폴더의 build.py, run-device.py18native/ui, install.py, verify-preservation.py 및 `git diff --check`.

## HUDDIM1009 — 지도 축소 시 좌우 디밍 및 사방 범위 확대 (2026-10-09)

- 결과: 미리보기·저장용 지도에 좌우25%/상하75% overscan 및 양축 smoothstep mask를 적용했다. 축소 시 양옆과 모서리가 부드럽게 디밍되며 도킹 면은 실제 영상 경계에 붙는다. 기존 floating road-only 스타일·지도 위치/크기/방향/opacity와 사용자 설정 계약을 유지했다. 변경된 snapshot 크기/mask의 cache version은9이며 기존 처리 큐를 초기화하지 않는다.
- 검증: 실제 정책 소스 host8PASS. iPhone18 Pro Max(iOS27.2) native14PASS = r1에서13개 통과 + r2에서 수정한 검사1개 통과를 재사용했다. native에서는 production SwiftUI ImageRenderer와 저장 CoreGraphics의 좌우/모서리/넓은 상하 fade alpha가4/255 이내로 일치하고, 저장 도킹48조합(FHD/4K/세로/가로/scale/opacity)도 통과했다. 실제 카메라 세로/가로 영상의 좁은 지도 UI2PASS/0FAIL/0SKIP 및 스크린샷12장을 확인했다. 가로 영상은 portrait UI 안의 landscape source이며 실물 폰 회전은 미실행이다.
- 빌드·설치: signed Debug BOKKI CAM1.0.3(18), source505 drift0/strict signaturePASS. iPhone18 설치3.076초 및 iPhone11 Pro 설치10.645초, 두 기기의 이름/version/build/bundle ID readback 일치. 최종 app SHA256 `eca95b0f4fb20bbfa89c321a9de7f807768d7faf1cc6bfb08108e35c812eb59c`.
- 보존: 두 기기의 preferences/mode-settings 의미 변화0, 기존 JSON11=173/18=124의 존재·원본/큐 size/mtime/삭제 변화0. Photos 촬영/쓰기/삭제 요청0, Photos 라이브러리 열거0. 배포 archive·Git·Store 변경0, 소유 build lock 해제 확인.
- 최초 실패·재사용: native r1의 옛 HUDFADE03A 검사는 하단 여백을 가정해1000px canvas의1002행을 읽어 실패/테스트 host crash가 났다. 실제 마지막 영상 행과 flush dock을 검사하도록 고쳤고 r2PASS. r1→최종 production source 변경0이므로 나머지13개 통과를 재사용했다. 최초 log/xcresult/crash 증거를 보존했다.
- 대기: iPhone11은 passcodeRequired=true여서 UI/native 실행0. 잠금 해제 후 같은 검사를 이어가며 temp.md HUDDIM1009를 유지한다. 새 카메라 촬영/Photos 저장본 화면 수락은 기존 HUDEDG1008과 별도다.
- 명령·산출물: `/private/tmp/SG2801-devlogs/HUDDIM1009/commands.txt`·verification.json·preservation.json·review.json·request.diff·host.log·18-native-r1/r2.xcresult·18-ui-r1.xcresult. 대표 화면은 `18-HUDDIM1009-portrait-narrow-bottom-side-surround.png` 및 `18-HUDDIM1009-portrait-drag-top.png`. signed app는 `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`. 실제 실행은 `swift test --package-path /private/tmp/SG2801-devlogs/HUDDIM1009/host --jobs 4`, 같은 근거 폴더의 build.py, run-device.py18native/r2/ui, install.py, verify-preservation.py 및 `git diff --check`.

## HUDVPT1009 — 촬영 미리보기 지도 HUD의 실제 영상 경계 (2026-10-09)

- 결과: 지도 HUD를 전체 화면 대신 native 카메라 영상 영역에 도킹/클립하도록 수정. iPhone18 실제 카메라 + GPS/telemetry fixture의 세로·가로 영상 UI2PASS/0FAIL/0SKIP(실제 드래그·resize 각5단계, screenshot10장), native 저장 경계/기존 layout 회귀2PASS(48 raster 조합), 같은 실제 정책·테스트 source의 host7PASS. signed Debug build 성공21.623초·source505 drift0·signaturePASS. 양 기기에 BOKKI CAM1.0.3(18) 로컬 개발 빌드 설치/readback 완료(18=3.016초,11=11.517초).
- 원인/수정: 기존 미리보기는 전체 화면의 고정72/170pt 여유 공간을 사용해 실제 aspect-fit 영상과 경계가 달랐다. MultiCamPreview의 기존 pane/menu callback은 보존하고 native preview layer의 metadata rectangle conversion으로 적용 회전·videoGravity를 포함한 영상 bounds를 전달한다. 지도·compass를 영상 영역에 clip하고 drag의 inverse projection/scale 변경의 dock anchor를 공유한다. 지도 base size는 실제 영상 크기에 비례한다. 기존 normalized 위치·scale·telemetry 배치·export/persistence schema는 보존하고 새 도킹 interaction만0/1 anchor로 기록한다.
- 실제 좌표: iPhone18 세로 영상 Y87…869pt, 기본 지도 bottom869pt·drag top87pt. 가로 영상 Y354.333…601.667pt, 기본 지도 bottom601.667pt·drag top354.333pt. resize 이후 경계 차이 최대 약0.13pt(픽셀 스냅 범위); clipping 및 screenshot에서 영상 밖 HUD/하단 원본 띠가 보이지 않는다. 가로 검사는 세로 UI 안의 가로 영상이며 실물 회전 검사가 아니다.
- 보존: 두 기기 preferences/mode-settings 의미 변화0. 기존 app JSON11=173/18=124 및 원본·큐 파일의 존재/size/mtime 변경0. 전체 JSON 내용 재백업 대신 metadata 비교와 preferences/mode-settings 내용 비교를 수행했다. Photos 촬영·저장·삭제 요청0; 기존 처리 큐는 테스트 실행 인자로 격리했다. 사용자 현재 설정 복원/초기화0, Git/스토어 변경0, 배포 archive와 WIP 보존.
- 미완료: iPhone11은 passcodeRequired=true로 UI/native 실행0이며 잠금 해제 후 같은 검사 대기. temp.md HUDVPT1009 유지. 새 촬영/Photos 저장본 화면 수락은 기존 HUDEDG1008과 별도다.
- 실패 보존: 초기 host는 소수점으로 저장된 dock 경계의 epsilon 차이 때문에 실패해 동일 placement tolerance로 projection을 맞췄다. 초기18 UI는 저장된 back rotation270을 유지한 가로 영상을 세로로 기대해 실패했다. 회전값은 사용자 설정을 바꾸지 않는 명시적 검사 인자로 분리했다. host-r1.log·18-ui-r1.xcresult 및 failure PNG/영상은 보존했고 통과로 재분류하지 않았다.
- 실행/근거: `python3 /private/tmp/SG2801-devlogs/HUDVPT1009/build.py`, `swift test --package-path /private/tmp/SG2801-devlogs/HUDVPT1009/host`, `python3 /private/tmp/SG2801-devlogs/HUDVPT1009/run-device.py 18 ui r2`, `python3 /private/tmp/SG2801-devlogs/HUDVPT1009/run-device.py 18 native`, `python3 /private/tmp/SG2801-devlogs/HUDVPT1009/install.py`, `python3 /private/tmp/SG2801-devlogs/HUDVPT1009/verify-preservation.py` 및 `git diff --check`. 전체 명령은 commands.txt, signed app는 `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`, 결과는 verification.json·preservation.json·review.json·request.diff·18-ui-r2.xcresult/attachments·18-native-r1.xcresult다.

## IP18DL1009 — 아이폰18 최신 로컬 앱 설치 (2026-10-09)

- 결과: HUD 상·하단 도킹 수정 포함 signed Debug BOKKI CAM1.0.3(18)을 iPhone 18 Pro Max에 설치. CoreDevice exit0/3.813초, 설치 후 앱 이름/버전/bundle ID readback 일치. signaturePASS 및 HUDEDG1008 source505 drift0/기존 native-r6 검증을 재사용해 재빌드·테스트 반복0.
- 보존: 설치 전후 현재 설정 의미 변화0, 기존 JSON124개 존재·의미 변화0, 앱 원본 size/mtime/삭제 변화0. 동일bundle ID 설치, 초기화/설정 복원/Photos 촬영·쓰기·삭제/앱 실행·Git push·스토어 업로드0. build lock 소유자 해제 확인. 실제 새 촬영·Photos/HUD 수락은 기존 HUDEDG1008과 별도이며 해당 미완료를 유지한다.
- 실행: `python3 /private/tmp/SG2801-devlogs/IP18DL1009/install.py`, `python3 /private/tmp/SG2801-devlogs/IP18DL1009/verify-preservation.py`. 근거: 같은 폴더 commands.txt·verification.json·preservation.json·build-reuse.json·install-result.json·installed-app-readback.json·설치 전후124 JSON backup. IP18DL1009는 설치 요청 완료로 temp에서 제거했다.

## HUDEDG1008 — 저장 HUD 상·하단 도킹 여백 제거 (2026-10-08)

- 결과: media 도킹 여백0, 정수 지도 bitmap 확대의 투명 경계는 출력 raster 가장자리에서 채움. 기존 opacity35% 하한/자유 배치/지도 출처/미리보기 컨트롤 공간/캐시 schema 유지. production 변경은 HUDMapFadeLayout·RideHUDDashboardRenderer 두 파일이며 다른 source drift0.
- 원인 재현: 기존 실제 HUDMapFadeLayout source를 사용한 host probe에서1080×1920 양쪽16.6153846px 틈. 첫 native raster 검사는 지도 overscan의 부분 투명 경계도 검출했다. 미세 floating-point 경계 오차는1e-6 tolerance로 검사하며0도킹 자체를 별도 assert한다.
- 검증: byte-identical production geometry/source test5개 hostPASS. signed Debug build-for-testing r6 PASS11.655초, source505 drift0 및 strict signaturePASS. iPhone 11 Pro native4PASS/0FAIL14.930초, iPhone 18 Pro Max native4PASS/0FAIL8.701초. 기기별 FHD/4K×portrait/landscape×scale0.55/1/1.6×top/bottom×opaque/min-opacity48조합의 edge alpha가255/89로 정확히 일치. encoded no-GPS standalone/fused movie fixture는 FPS·duration·source 보존도 확인했다. 두 기기 installed app readback=BOKKI CAM1.0.3(18).
- 실패 보존: 전체 macOS package는 기존 CameraMacroFocusControl의 iOS-only API로 실패해 순수 geometry source/test만 동일 바이트로 분리했다. 초기 raster 및 opacity assertion 실패도 남겼다. opacity25% 입력은 기존 export 계약에 따라35%가 되므로 최종 expectedAlpha는 실제 export.opacity를 사용한다. 이전 실패를 통과로 재분류하지 않았다.
- 보존: 11/18 기존 JSON173/123 모두 존재·의미 변화0, 앱 원본 metadata/삭제 변화0.11 설정 변화0.18 지도Y0.799→0.097은18:49:08 map drag 이벤트와 일치하는2설정 변화이며 다른 설정·큐는 유지하고 현재값을 복원하지 않았다. 이번 에이전트 UI gesture·실제 촬영/Photos 쓰기/삭제·simulator/runtime 생성·Git commit/push·스토어 배포0.
- 제한: 실제 카메라로 새 촬영한 Photos 영상의 화면 수락은 미실행. native 픽셀/encoded fixture는 이 단계와 구분하며 temp.md HUDEDG1008을 유지한다. 이번 수정은 로컬 개발 빌드이며 기존 제출 archive1.0.3(18)은 보존했다.
- 명령: `python3 /private/tmp/SG2801-devlogs/HUDEDG1008/build.py`, `python3 /private/tmp/SG2801-devlogs/HUDEDG1008/run-native.py 11` 및 `18`, `python3 /private/tmp/SG2801-devlogs/HUDEDG1008/verify-preservation.py`. 전체 실행은 commands.txt, 최종 verification.json·preservation.json·review.json·request.diff·host-isolated-r2.log·11/18-native-r6.xcresult와11/18-HUDEDG1008-top/bottom.png가 근거다.

## BRNALL1008 — BOKKI CAM 전체 표시 브랜드·1.0.3(18) 심사 재제출 (2026-10-08)

- 결과: 2026-10-08 18:29:17 KST 독립 GET에서 1.0.3(18) VALID · version/review WAITING_FOR_REVIEW. build `e2c37aae-6d88-4686-b6be-da7ce20bd4a5`, review `1dcd4968-91ba-49cd-9f55-62bade63ce92`, 제출 18:11:05 KST. 이전4ce3 대기 제출을 회수하고 동일1.0.3 버전에18을 선택하여 재제출했습니다. AFTER_APPROVAL·심사 연락처/로그인 설정·HealthKit 삭제 메모 보존, 메모의 제출 빌드는18로 갱신. Apple 승인/공개 완료가 아닙니다.
- 사진/메타데이터: 기존ko/en-US12PNG의 YYY CAM 브랜드만 BOKKI CAM으로 교체. 마스크(154,88,420,72) 밖 모든 pixel 동일·RGB/1242×2688·20PNG Vision OCR BOKKI 확인/이전 이름0·서버20COMPLETE/MD5/순서 PASS. 이미새브랜드인8locale/8PNG는ID/MD5 그대로이며10locale 제목/설명/URL 전체 값/ID 보존·기존 브랜드0. 원본12PNG 비교 증거 보존.
- 이름/ID: Developer App ID4표시 이름을 BOKKI CAM / Controls / Camera / Watch로 변경. App Store 숫자6804921457·com.taption.shotguide 및확장ID·SKU COM_TAPTION_SHOTGUIDE_2026는Apple 변경 불가·데이터 호환 항목으로 보존. 앱 locale 안내6곳·Photos/iCloud 안내·photo/video Software·4plist CFBundleName 변경. 내부 타깃/키·기존 앨범/저장파일/큐/설정 식별자는 유지했습니다.
- Release: 고정DD/jobs4/owner lock 단일 archive102.420초·export15.509초·upload91.050초 exit0. 실제 main/Controls/Lock Screen capture3bundles 1.0.3(18)/BOKKI CAM display+bundle name/strict signature/HealthKit·CareKit 링크·entitlement/usage부재 PASS. Watch source/API만 확인, archive미포함. en332/ko336 compiled string값 이전브랜드0, source262freeze/drift0·diff--checkPASS. IPA SHA256 `69dd3dfccfc71f9c37bca6269cd7d84843e18c3f63211b8fd006910b3a70e52e`.
- TestFlight: 같은group ID6a07ae25-4122-4f8d-b215-16874a39683b을BOKKI CAM Internal로이름만변경·현재18추가·기존133build와tester1명보존. API IN_BETA_TESTING/그룹18포함, 실제Chrome그룹 “1.0.3(18) 테스트 중”/17테스트중·테스터1명 화면 PASS. tester설치보고17이며18클라이언트 설치/실기기 기능 통과 아님. 기존RELNAM1008의17그룹/테스터화면 pending은 이 근거로 완료했습니다.
- 보존/제한: 이번device도구·재설치·촬영·Photos쓰기/삭제0, simulator/runtime0, commit/push0. 사용자 변경분·원본·설정/앨범/큐 및 과거archive/증거보존. 자동 접사/Auto배지 제거현재소스가18에포함됐으나11/18실물·브랜드UI수락은기존MACAUT1008/APRICO1008/BNM8C2R5D7 temp에유지합니다. Task 범위의스토어/배포는완료, 실제브랜드화면/Software태그저장값은미실행입니다.
- 명령·산출물: `docs/app-store/BRNALL1008/commands.txt`·README.md·verification.json·asset-manifest.json·screenshots/12PNG·source-screenshots/12PNG·실제ASC3JPG, 다른8PNG는LOC10C1008/screenshots/. 전체 실행 로그/helper `/private/tmp/SG2801-devlogs/BRNALL1008/`, archive `BOKKI-CAM-1.0.3-18.xcarchive`, IPA `export/ShotGuide.ipa`. 모든mutation은이미완료했으므로재실행하지않습니다. 목록순서·asset COMPLETE준비·과거다른버전18·빌드선택후PREPARE상태는ID/MD5/버전/회수·선택영수증으로검증후진행했습니다.

## RELNAM1008 — BOKKI CAM 1.0.3(17) 업로드·심사 재제출 (2026-10-08)

- 요청: APP 이름 BOKKI CAM으로 변경해서 업로드. 기존 브랜드/지원 URL 변경분을 포함하고 앱·확장·Watch Debug/Release8설정의 build만16→17로 올렸습니다. MARKETING_VERSION1.0.3·식별자/기존 설정키/저장경로/앨범명은 보존했습니다. Git commit/push 없이 현재 승인된 변경분을 배포했습니다.
- Release 검증: 다른 프로젝트 xcodebuild 종료를 기다려 고정 DD·jobs4 단일 archive152.535초 PASS, export17.022초 PASS, upload86.424초 PASS/No errors. IPA21,396,196bytes. main BOKKI CAM + Controls BOKKI CAM Controls + Extensions/lock capture BOKKI CAM Camera3bundles 실제 포함/1.0.3(17)/strict deep signature PASS. capture는 Extensions 폴더를 추가로 확인하여 기존 PlugIns-only 검사에서 누락되지 않게 기록했습니다. Watch 설정은 변경했으나 실제 archive 포함 아님. HealthKit/CareKit 링크·entitlement/usage 없음 확인. tracked source423 freeze/drift0; 기존 실제 기능 검증 재사용, 설치/촬영/Photos쓰기/삭제0.
- Upload/TestFlight API: delivery/build `4b3ded30-7ff2-4701-9f4f-8f860983461a`, preRelease1.0.3/build17/VALID. 최초2조회 미노출 후3번째 VALID. ShotGuide Internal에 추가, 한/영 변경 안내 등록. 그룹 빌드 포함·테스터1명·IN_BETA_TESTING·autoNotifyEnabled true 독립 readback. 브라우저 로그인 만료로 그룹 빌드/테스터 화면 직접 노출 검증은 로그인 요청 후 대기이며 TestFlight 전체 완료로 확대하지 않습니다.
- 출시/심사: 기존16 submission c19ada72-8388-4165-8692-d4630b77ba36 취소→DEVELOPER_REJECTED 후 동일 version ID1b13ffbd-7e29-4a09-a338-6057e63c680b를build17로 교체. 새 submission e1367317-e1bf-477e-aa4f-d396dde63c38 제출 및 WAITING_FOR_REVIEW. BOKKI CAM ko/en-US 이름·support@bokkiyaw.com 및 marketing/support/privacy URL·기존 locale/contact/AFTER_APPROVAL 보존 readback. 심사 메모의 이전 binary16 표시명 안내를 새 build17 설명으로 갱신하고 HealthKit 제거 근거 유지. Apple 승인·공개 완료가 아님.
- 제한/보존: 현재11 details tunnel disconnected. 실기기 이름/설정 링크·권한 UI와 기존 Auto/광학 수락은 미실행. 사용자 원본·설정·앨범·큐/기존 배포 archive와 기존 변경분 보존. simulator 생성/새 runtime/삭제0. RELNAM1008은 브라우저 노출 검증까지 temp 유지; BNM8C2R5D7은 실기기 UI 대기 유지.
- 명령·산출물: `/private/tmp/SG2801-devlogs/RELNAM1008/commands.txt`, `api-commands.jsonl`, `ShotGuide-1.0.3-17.xcarchive`, `export/ShotGuide.ipa`, `archive-verification.json`, `all-embedded-bundles.json`, `ipa-verification.json`, `binary-verification.json`, `internal-readback.json`, `release-verification.json`, `store-final.json`, `review-final.json`. 개인정보 없는 결과는 `docs/app-store/RELNAM1008/release-verification.json`에 보존했습니다.

## BNMIMG1008 — BOKKI CAM 이미지 대문자 수정 (2026-10-08)

- BNM8C2R5D7 후속: Imagegen으로 기존 구도/멀티카메라 및 프롬프터/LUT 이미지 상단 브랜드를 BOKKI CAM으로 수정한 새 파일 생성. 기존 이미지/앱 소스140파일 SHA 불변. 나머지 영어문구·제한·시안고지·레이아웃 육안 비교 확인; 생성형 편집 특성상 픽셀 완전 동일을 주장하지 않음.
- sips readback: PNG2 각각1206×2622·alpha없음, web JPEG2 각각603×1311·alpha없음. 앱 코드/빌드/심사/웹게시 작업0.
- 산출물: `docs/marketing/BIM8F4K2Q6/uppercase-v2/`의 BOKKI-CAM-*.png/*.jpg, prompts.json, commands.txt, verification.json. 원본 폴더는 보존.

## BNM8C2R5D7 — BOKKI CAM 이름·홈페이지 연동 (2026-10-08)

- 앱 소스: main/capture/control/Watch 표시명·권한 안내·iCloud 표시명·오류/설정/Intent 안내 갱신. 설정에 제품/지원/개인정보/메일 링크 추가. 식별자/entitlement/설정키/기존 앨범명/저장경로 불변. 기존 temp/마케팅 문서 변경 보존.
- 스토어: ko/en-US 이름·설명·홍보문구·Marketing/Support/Privacy URL, 심사 연락처 support@bokkiyaw.com 및 copyright 갱신. 10 PATCH200 + 독립GET readback PASS. 버전1.0.3/build16 및 review submission c19ada72-8388-4165-8692-d4630b77ba36 WAITING_FOR_REVIEW, AFTER_APPROVAL 유지. 심사 메모에 현재 제출 바이너리는 YYY CAM이며 향후 새 바이너리에 이름 적용됨 명시. HealthKit 삭제 근거 보존.
- 검증: 최종 signed Debug build PASS, strict deep codesign PASS, 실제 앱/Controls bundle 새 이름 확인; plist는 표시문구 외 값 동일, xcstrings JSON 정상, diff check PASS. 현재 archive build16 이름YYY CAM 보존 확인. 초기 build 후 Intent 문구 추가를 반영한 최종 증분 build로 검증. 앱 실행/실기기 촬영 성공으로 확대하지 않음.
- 홈페이지: 제공4URL HTTP200. 제출본의 지도/위치/Photos/iCloud/진단/QR/로컬큐 처리와 내용 대조. 홈페이지의 “YYY CAM으로 제출됨” 문구는 현재 ASC이름 BOKKI CAM과 제출 바이너리 표시명YYY CAM을 구분하도록 권고. 상세 `docs/app-store/BNM8C2R5D7/website-review.md`.
- 제한: 11/18 모두 disconnected. 설치/홈화면/설정 링크/권한 알림 UI 미검증. 기존 심사 보존 요청에 따라 새 바이너리 업로드·심사취소·재제출0, 디바이스 작업0, commit/push0. 실제 반영은 다음 배포 필요하므로 temp 유지.
- 명령·산출물: `/private/tmp/SG2801-devlogs/BNM8C2R5D7/build-command.txt`, `update_metadata.py`, `changes.json`, `build-final.log`, `store-verification.json`, `local-verification.json`, `website-verification.json`; repo에 개인정보 없는 `docs/app-store/BNM8C2R5D7/verification.json` 보존.

## BIM8F4K2Q6 — English feature artwork 2장 (2026-10-08)

- 결과: composition/multi-camera 및 Creator teleprompter/LUT 기능 소개용 AI 일러스트 마케팅 시안 2장 완성. 실제 UI 스크린샷이 아님을 두 이미지 하단에 표기. 멀티카메라 기기/모드 조건 표기. 제출본1.0.3(16) 소스 기능 범위만 사용.
- 검증: sips full PNG 각1206×2622·alpha없음, web JPEG 각603×1311·alpha없음. 원본 생성 이미지의 영문 제목/본문/제한/하단 고지 육안 확인. 해안 이미지와 색상 패널은 합성 예시이며 실제 앱 촬영/LUT 결과가 아님. 실제 UI 미확보로 스토어 스크린샷 제출 전 실기기 UI 필요.
- 출처: 공식 아이콘은 변경 없이 별도 복사. 포스터 내부 렌즈 마크는 해당 아이콘을 참조한 생성형 변형. 레이어 편집 원본 없음; 원본 raster 및 정확한 prompts.json 제공.
- 산출물·명령: `docs/marketing/BIM8F4K2Q6/README.md`, `manifest.json`, `commands.txt`, full PNG2/web JPG2. 앱 코드·빌드·서명·심사·사용자 데이터 변경0, git commit/push0. 홈페이지 적용은 요청한 홈페이지 채팅에서 진행.

## RELAPP1007 — TestFlight1.0.3(16)·출시 버전 변경/재제출 완료 (2026-10-07)

- 요청: TestFlight 빌드업과 출시 앱 버전 변경. 앱·확장·Watch의 Debug/Release8개 버전 설정을1.0.2(15)→1.0.3(16)으로 올렸습니다. 기능 소스는 main07dbd08을 사용하고 source483 freeze와 archive 후 drift0을 확인했습니다. 이번 실기기 설치/기능 검사0이며 기존 아이폰11 native3PASS를 재사용합니다. 실제 Auto popup/UI 및18 HW/Cine 미완료 항목은 유지합니다.
- 아카이브/전송: 고정 DerivedData·jobs4 Release archive101.731초 PASS, export17.519초 PASS, upload72.048초 exit0/UPLOAD SUCCEEDED. IPA21,396,128bytes, app/capture extension2개 실제 포함 bundle1.0.3(16)·strict deep 서명·HealthKit/CareKit 링크/entitlement/Health usage 없음 확인. Watch/Controls 설정은 버전 일치하지만 이번 archive에 포함된 것으로 확대 보고하지 않습니다. 암호화 비면제 사용false입니다.
- TestFlight: delivery/build ID `56f658a3-8354-4bb3-8cbc-bf37b6a17450`, preReleaseVersion1.0.3/build16/processing VALID. ShotGuide Internal(`6a07ae25-4122-4f8d-b215-16874a39683b`) 연결, internalBuildState IN_BETA_TESTING·autoNotifyEnabled true. 한/영 테스트 안내를 등록하고 API 그룹 빌드·테스터1명 및 Chrome 그룹의1.0.3(16) “테스트 중”, 빌드 상세의“ShotGuide Internal 내부1”·그룹 전체 테스터 접근 안내를 readback했습니다. 개인 테스터 endpoint0은 그룹 접근과 다르며 그룹 접근을 UI로 확인했습니다. 테스터의 기존 설치는15이고16 설치 완료로 보고하지 않습니다.
- 출시: 기존1.0.2/build15 심사`ced77b76-53b7-47e2-bb91-d71d5290ba79` 취소→DEVELOPER_REJECTED 확인 후 같은 출시 version ID `1b13ffbd-7e29-4a09-a338-6057e63c680b`를1.0.3/build16으로 교체했습니다. ko/en-US 메타데이터·연락처·로그인 불필요 설정과 AFTER_APPROVAL 자동 출시를 보존했습니다. HealthKit 제거 메모를 유지하고 새 버전/변경 내용을 추가했습니다. 새 submission`c19ada72-8388-4165-8692-d4630b77ba36` 제출 후 API/Chrome에서 WAITING_FOR_REVIEW/“1.0.3 심사 대기 중” 확인. Apple 승인·공개 완료가 아닙니다.
- 명령/실패 기록: 이전 RELAPP1006 tmp helper는 없어 이번 helper를 재구성했습니다. build polling include 관계 이름2건400 응답 후 API가 제공하는 실제 buildBetaDetail로 수정했고 upload 중복 실행0입니다. `commands.txt`는 credential 값을 마스킹하고 `api-commands.jsonl`은 요청/상태를 기록합니다. 인증키·토큰을 repo에 저장하지 않습니다.
- 산출물: `/private/tmp/SG2801-devlogs/RELAPP1007/ShotGuide-1.0.3-16.xcarchive`, `export/ShotGuide.ipa`, `archive-verification.json`, `ipa-verification.json`, `release-verification.json`, `internal-readback.json`, `web-readback.json`, `store-final.json`, `review-final.json`, `store-1.0.3-review.png`, `commands.txt`·`api-commands.jsonl`. main 최종 commit/push와 clean readback은 같은 폴더의`git-final.json`에 기록합니다. 이전 archive/원본/설정/앨범/큐를 삭제하거나 초기화하지 않았습니다.

## MAINCP1007 — main 커밋·푸시 요청 (2026-10-07)

- 사용자 요청: “워크트리 클린. 매인 커밋 푸쉬”. main의 누적 ShotGuide 수정·리팩토링·새 테스트·문서102개 파일을 커밋/푸시 대상으로 확인했습니다. 별도 프로젝트·원본·앨범·큐·임시 산출물 삭제, reset, force push는 수행하지 않습니다.
- 사전 검증: fetch 후 HEAD와 origin/main 모두54df1ec, ahead/behind0/0. APRREV1007 최종 signed build-r2 및 native3PASS에 사용된 source483 SHA가 현재와 모두 동일합니다. 유효 검증을 재사용하며 새 빌드/기기 검사는 반복하지 않습니다. 기존 tracked diff check는 PASS였으나 새 파일 stage 후 EOF 빈 줄16건이 발견되어 종단 LF만 정리했습니다. 각 파일의 그 외 bytes는 검증 소스와 동일하며 최종 전체 커밋 범위 diff check를 다시 확인합니다. APRAUT 실제 UI와 아이폰18 검증은 미완료 상태 그대로 유지합니다. 배포/심사 상태는 변경하지 않습니다.
- 실행·결과 근거: `/private/tmp/SG2801-devlogs/MAINCP1007/commands.txt`·`precommit.json`·`commit.log`·`push.log`·`result.json`. 최종 커밋 SHA, 원격 main readback 및 clean 판정은 result.json에 기록합니다. temp.md는 기존 ignore 정책을 유지하며 완료한 본 요청만 제거합니다.

## APRREV1007 / APRGRP1007 — 아이폰11 다중 그래프 조리개 native 완료 (2026-10-07)

- 결과: 최종 고유 native3개 PASS, SKIP0. r1은 Dual Aspect1PASS·MultiCam/MultiPhoto2FAIL, 검사 준비 오류를 보완한 r2는 실패했던2개만 실행해2PASS/0FAIL(본문11.420초). Dual Aspect 본문은 변경하지 않아 기존 성공을 재사용합니다. 실제 Auto 팝업/상단 UI 및18 HW/Cinematic 수락은 APRAUT1007에 남깁니다.
- 사용자 지시: “내가 밖이라 몰라 그냥 기존 작업 무시하고 해”. 현재 idle을 확인했다는 뜻이 아니라 작업 상태 미확인 상태에서도 테스트 재시작을 명시 승인한 것으로 기록해 진행했습니다. 기존 PID15223을 보존해야 한다는 이전 대기는 이 지시로 해제됐습니다. idle-confirmed.json은 기존 driver 호환 파일명이며 내용은 idle_state_confirmed=false, explicit_user_override입니다. 같은 검사 진행에 대해 다시 작업 없음 답변을 요구하지 않습니다.
- 실기기 값: MultiCam 기본/동일 명시 선택 wide f1.8, 실제 rear 교체 ultra f2.4; Dual Aspect 세로 주 센서 rear f1.8/front f2.2; Multi Photo wide/혼합 pair의 primary f1.8, front-only TrueDepth f2.2. 각4회250ms SDK값/실제 deviceID 대조, 잘못된 전/후면 선택·이전 선택 거부와 정지 후 모든 graph nil PASS. MultiCam 로그의 configuration_retained로 warm reuse도 확인했습니다.
- 검사 수정: 앞서 stop만 추가한 보완은 충분하지 않았습니다. MultiCam.stop은 입력 그래프를 유지하므로 실제 센서 교체 전 테스트 소유 서비스 reset이 필요했고 r2에서 반영했습니다. Multi Photo의 조합별 전면 Wide/TrueDepth 선택을 하나의 discovery ID로 제한한 assertion을 실제 입력의 요청 역할/SDK f값으로 바꿨습니다. 운영 앱 소스는 r1과 동일하며 테스트1파일만 변경했습니다. r1 실패 기록과 before-native-r2-tests.swift/native-test-corrections.patch를 보존합니다.
- 한계: Multi Photo preview/조리개 읽기는 통과했지만 capturePlan.strategy=unavailable, pair allLive=true·단일 역할 allLive=false를 그대로 첨부했습니다. 실제 사진 촬영·합성·저장 성공으로 해석하지 않습니다. UI 검사 재시도0, 아이폰18 조회/검사0입니다.
- 빌드: signed build-for-testing r2 PASS5.769초·strict deep codesign PASS·source483 drift0·version1.0.2(15). 테스트 수정만 있어 앱/패키지 동작 변경0. 이전 실제 source 함수 대조8PASS 근거 유지, git diff --check PASS입니다.
- 보존: r1/r2 후 각각 prefs 변경0·기존 보호 파일 삭제/추가/메타데이터 변경0·tmp 영상29/오디오1 메타데이터 동일, 새로 복사한67 job/mode JSON SHA 모두 동일. 원본 전체 미디어 bytes는 재복사하지 않았습니다. 테스트는 사진/영상 촬영 및 Photos 쓰기·삭제를 호출하지 않았고 앨범 초기화도 없습니다. 최종 앱 프로세스 상태는 11-after-native-r2-preservation.json에 기록합니다. Git/배포/시뮬레이터 변경0입니다.
- 근거: `/private/tmp/SG2801-devlogs/APRREV1007/validation-native.json`, `commands.txt`, `11-native-r1/r2.xcresult`·각 summary/execution.json·attachments, `build-r2.log`·`compiled-r2.json`·`source-after-native-r2.json`·`11-after-native-r1/r2-preservation.json`. 새67 SHA: `/private/tmp/SG2801-devlogs/RESUME1007/11-aprrev-native-r1-journal-check.json` 및 `11-aprrev-native-r2-journal-check.json`. APRREV/APRGRP 완료 항목만 temp에서 제거하고 APRAUT 실제 UI 미완료를 유지합니다.

## APRREV1007 — Auto 조리개 코드리뷰·다중 그래프 검사 수정 (2026-10-07)

- 결과: P2 두 건을 수정했습니다. MultiCam warm reuse의 과거 requested ID 비교를 실제 front/back 입력 deviceID 비교로 변경했고, APRGRP 다른 물리 rear 선택 전에 stop/정지 nil 확인을 추가했습니다. 전면 ID 불일치 거부도 검사합니다. source483 중 앱1(MultiCamCaptureService)·테스트1(ApertureControlRenderTests)만 변경, 다른 WIP 보존·최종 build source drift0입니다.
- 재현: 원본 apertureReading 함수 본문을 그대로 추출해 최소 데이터 fixture에서 기본(nil)→동일 센서 명시 선택 상태를 대조했습니다. 원본7PASS/1FAIL(이 상태만 실패)→수정8PASS/0FAIL입니다. default·다른 전/후면·cold explicit·stopped·unconfigured·입력 없음 조건을 함께 확인했습니다. fixture는 실제 AVFoundation 세션 없이 비교식을 검증하는 보조 근거입니다. native 실제 warm reuse/렌즈 교체 실행 성공으로 보고하지 않습니다. 다른 렌즈 검사 오류는 start의 그래프 교체 사전조건과 검사 호출 순서를 직접 대조해 확인했습니다.
- 빌드: 고정 DerivedData·jobs4·단일 Xcode signed build-for-testing r1 PASS15.879초, strict deep codesign PASS,1.0.2(15),native3개 실제 MachO 포함. 실기기 native/UI 본문 실행0·설치/launch/종료/촬영/Photos 변경0입니다. 초기 보조 Python 재현 스크립트의 괄호 문법 오류는 실행 전 수정했으며 iOS 빌드 실패는 없습니다.
- 보존: 아이폰11 before/final read-only5개 조회 모두 exit0, PID15223 유지·잠금 해제 상태. prefs 변경0·기존 파일 삭제/추가0·보호 메타데이터 변경0·tmp 영상29/오디오1 메타데이터 동일. 새로 복사한67 job/mode JSON SHA 전부 동일. 전체 원본 미디어 bytes는 다시 복사하지 않았습니다. 미러링은 연결 timeout 안내로 앱의 현재 작업 상태를 확인하지 못했고 같은 UI 초기화 실패 재시도0입니다. 아이폰18 조회/검사0, simulator/Git/배포 변경0입니다.
- 리뷰 범위: Auto 상단/popup 표시·task 취소/4Hz 갱신·서비스별 actor/queue·새3 native의 선택/정지 계약. 전체 저장소 포괄 리뷰가 아니며, 다중 그래프 실제 f값·UI/광학 수락은 미완료입니다. 새 확정 결함이 아닌 화면/역할 전환 후보는 리뷰 문서에 제한으로 구분했습니다.
- 다음: APRREV/APRGRP/APRAUT은 temp에 유지합니다. 현재 앱 작업 없음의 실제 근거와 fresh 보존 확인 후 APRREV1007의 최신 source-build-r1에 맞춘 run-native.py 11-native-r1로3개를 실행합니다. 이전 APRGRP native-r2 driver는 구소스용입니다. 대기 driver는 실행하지 않았고 idle-confirmed 파일도 생성하지 않았습니다.
- 명령: `/private/tmp/SG2801-devlogs/APRREV1007/commands.txt`, docs/development-validation.md APRREV1007. 산출물: 같은 경로의 `review.md`·`review-fixes.patch`·`predicate-regression.json`·before/after-readback-fixture.log·`build-r1.log`·`build-r1-result.json`·`compiled-r1.json`·`codesign.log`·`source-final-readback.json`·`11-final-preservation.json`·`validation-result.json`. 새67개 SHA 근거: `/private/tmp/SG2801-devlogs/RESUME1007/11-aprrev-final-journal-check.json`.

# ShotGuide 현재 검증 기록

## APRGRP1007 — Auto 조리개 다중 그래프 검사 준비·현재 작업 확인 대기 (2026-10-07)

- 결과: APRAUT1007에 남은 multiCam/dualAspect/multiPhoto 실제 읽기를 검증하는 opt-in native3개를 추가했습니다. 실제 실기기 본문은 아직 실행하지 않았고 아이폰11 현재 작업 유무 질문에 대한 답변 대기입니다. 현재 앱 PID15223을 종료/재설치하지 않았습니다. 아이폰18 제외 지시와 자동 검사 범위를 유지합니다.
- 검사 기준: MultiCam은 default nil ID와 명시적 front/rear ID로 실제 후면 SDK 값·HW only를 확인하고, 지원 조합이 있을 때 다른 후면 입력으로 교체하여 이전 ID 거부를 확인합니다. Dual Aspect는 독립 front/rear의 세로 주 입력을 교환하여 실제 값을 읽습니다. Multi Photo는 wide/wide+front/front 역할로 native preview를 준비하고 실제 활성 입력·SDK f값·capture strategy·all-live 여부를 기록합니다. 실제 Capture/Recording/Photos 호출 없이 각4회250ms 읽기 후 stop/none 및 모든 비활성 graph nil을 확인합니다. 카메라/MultiCam과 기존 마이크 권한이 필요한 경로는 opt-in/기존 권한 guard로 분리하며 새 권한을 요청하지 않습니다.
- 컴파일: r1 optional capture strategy의 rawValue 접근 누락으로4.892초 실패하여 진단 문자열에 nil/legacy 표기를 보완했습니다. r2 단일 고정 DerivedData/jobs4 signed build-for-testing8.360초 PASS, strict deep codesign PASS, 앱1.0.2(15),native3개가 실제 test MachO에 포함됨을 확인했습니다. source483 drift0·변경 파일은 ApertureControlRenderTests.swift1개이며 앱/패키지/project source bytes는 전부 이전 APRAUT r3와 동일합니다. 기존6 native/패키지7개 결과는 동일 소스 범위에서 재사용하고 새3개 실행0을 합산 PASS로 집계하지 않습니다.
- 보존: 새11 before/final snapshot의 prefs 변경0·보호 파일 삭제/추가/size·mtime 변경0·tmp 영상29+오디오1 경로/메타데이터 동일. 기존67 job/mode JSON 새 복사 전부 exit0/SHA동일입니다. 설치/실행/종료·촬영/녹화·Photos 쓰기/삭제0이며 미디어 전체 bytes는 재복사하지 않았습니다. 18 조회/설치/검사0·실패한11 UI 재시도0·Git/배포/시뮬레이터 변경0입니다.
- 화면 확인/제한: QuickTime의 입력 메뉴에서11 카메라 항목만 확인했고 화면 읽기 입력으로 확정하지 못하여 선택하지 않았습니다. 기록 시작0·새 확인창0KB에서 닫았고 기존 영상 윈도우를 보존했습니다. 현재 앱의 작업 종료를 증명하지 못했으므로 native 재설치/실행은 답변 전까지 대기합니다. driver는 fresh 보존 및 `11-idle-confirmed.json`을 함께 요구합니다. APP 조리개 상단/팝업 UI·광학 품질·18 HW/Cine 수락은 계속 미완료입니다. APRGRP1007/APRAUT1007은 temp.md에 유지합니다.
- 명령/산출물: `/private/tmp/SG2801-devlogs/APRGRP1007/commands.txt`·build.py·snapshot-small.py·check-preservation.py·run-native.py, validation-result.json·build-r1/r2 log/result·compiled-r2/codesign-r2·source-before/build-r2/final-readback·native-graph-tests.patch·11-before/final snapshot/preservation, `RESUME1007/11-aprgrp-before-journal-check.json` 및 같은 이름의67개 JSON 복사본입니다. native driver 미실행이며 실행 준비 절차는 docs/development-validation.md APRGRP1007을 따릅니다.

## APRAUT1007 — Auto 실제 조리개 값·상단 iris 연동 (2026-10-07)

- 결과: 비시네마 조리개의 OFF 표시를 Auto로 바꾸고 현재 주 센서의 실제 f값을 상단 아이콘·접근성 값·팝업에 연결했습니다. Auto에서는 읽기만 수행하고 저장된 수동 값을 유지합니다. 물리 고정 조리개도 SDK의 유효 값을 표시하며 읽기값 미확인 시 Auto/—를 표시합니다. 수동 HW/Cinematic은 실제 적용값, 수동 SW는 렌더링 요청값을 사용합니다. 수동 요청과 HW 적용값이 다르면 두 값을 구분합니다.
- 구현/SDK: `CameraDeviceApertureReading`은 실제 `AVCaptureDevice.lensAperture`와 유효한 iOS27 format min/max를 읽습니다. 가변 렌즈가 아닌 경우 실제 값으로 고정 범위를 만듭니다. 헤더의 실제 물리 위치/readonly 및 API availability를 확인했고27 API는 availability guard 안에서 사용합니다. single/multiCam/dualAspect/multiPhoto의 기존 소유 actor/queue를 통해 주 입력 값을 읽으며 Cinematic은 native input simulatedAperture를 읽습니다. 별도 `CameraLiveApertureButton`만 scene active/graph 유효 조건에서 최대4Hz, 표시값0.01 변화 기준으로 갱신하며 교체·취소 후 오래된 결과를 거부합니다. 새 session/queue 또는 프레임당 전체 controller 갱신은 없습니다. controller는 readback source 조립만 추가했습니다.

| 검증 | 실제 결과 | 근거 |
|---|---|---|
| r2 아이폰11 native 값/유효성/iris/editor | 5PASS/0FAIL/0SKIP,21.583초 | 실제 4센서 f1.8/2.2/2.4/2.0, iris 양끝/중간 픽셀 차이 및 editor 이미지 |
| r3 아이폰11 live actor | 1PASS/0FAIL/0SKIP,34.681초; 본문16.088초 | Photo/Video/singleCreator wide f1.8, Photo ultra f2.4/front f2.2; 각3회250ms 읽기, 이전 모드·렌즈 요청 nil, stop 후 nil, 수동 f8 유지 |
| r2 아이폰11 Auto↔수동 UI | runner 초기화1FAIL,본문0,67.910초 | 이전 preview 해제/native 성공이라는 새 조건에서도 automation mode timeout; 같은 재시도0 |
| 아이폰18 | 이번 변경 실기기 검사0 | 초기 CoreDevice4016으로 baseline 미성립; 사용자가11만 검사 요청, 진행 중이던 본인 소유 read-only worker 중단, 이후 조회/설치/검사0 |

- 빌드/재사용: r1은 명시적 CameraControlsView init에 새 인자를 전달하지 못한 컴파일 실패(16.959초)로 보존했습니다. init을 보완한 signed generic build-for-testing r2 PASS65.316초, native live 검사 추가·패널 들여쓰기만 정리한 r3 PASS14.292초. r2의 기존5 test body/실제 표시 로직은 유지하여 통과 근거를 재사용하고 r3에서는 새 live test1개만 실행했습니다. 최종 app1.0.2(15)·strict deep codesign PASS·483 source hash drift0·기존 WIP 보존·git diff --check PASS. 패키지 감사7 manifests·cycles0·소유/import 위반0이며 추가 파일은 readback transport/leaf display2개입니다.
- 보존: 검사 전후11 기존67 job/mode JSON은 모두 copy exit0/SHA동일, prefs 변경0, 보호 파일 삭제/추가/size·mtime 변경0, tmp 영상29+오디오1의 경로/메타데이터 동일. 촬영·녹화·Photos 쓰기·삭제0; 원본 미디어 전체 bytes는 재복사하지 않았습니다. 마지막 readback의 새 앱 PID15223을 이전 native PID15170과 같은 주체로 단정하거나 종료하지 않았고 이후 앱 mutation을 하지 않았습니다. NoPreferencePersistence+RecordingRepeat로 설정/기존 큐를 격리했습니다. 잘린20MB camera 로그는 현재 terminal 근거에서 제외했습니다. Git commit/push/branch/배포·심사·simulator/runtime 변경0입니다.
- 제한/다음: native pixel fixture와 actor readback은 실제 SwiftUI popup/상단 화면 터치 성공을 대신하지 않습니다.11 Auto↔수동·재열기·렌즈 전환 화면,18 HW 자동값/수동 정착·Cinematic 및 multiCam/dualAspect/multiPhoto 실제 live/UI는 대기입니다.11의 고정 렌즈 f값은 같은 렌즈에서 조명에 따라 변하지 않으며 이번 live 변화는 실제 센서 교체 값으로 확인했습니다. APRAUT1007을 temp.md에 유지하고 원본 APUIFX/광학 초점·손 회전·AirPods 등의 미완료 수락도 유지합니다.
- 명령: `/private/tmp/SG2801-devlogs/APRAUT1007/commands.txt`, 아래 driver 실행은 docs/development-validation.md APRAUT1007을 따릅니다. 근거: 같은 디렉터리의 validation-result.json·build-r1/r2/r3.log/result·source-build-r2/r3/final-readback·compiled-r3/codesign-r3·sdk-aperture-readback-contract.json·package-boundary-result.json·aperture-request-final.patch·11-native-r2/live-r3.xcresult/summary/tests/attachments·11-ui-r2.log/summary/new-condition·11-before/ready/after-native/final snapshots 및 preservation JSON, `RESUME1007/11-apraut-before-journal-check.json`·`11-apraut-after-r3-journal-check.json`입니다.

## APUIFX1007 — 조리개 팝업 실제 터치·미통과 원인 분리 (2026-10-07)

- 결과: APRDET1006의 실제 터치 검증을 이어갔습니다. 원본 앱 소스의 r4에서 iPhone18 Photo/Creator는 범위 양끝·한계 버튼·±0.01 왕복·ON/OFF·닫기/재열기 값을 통과했습니다. iris 화면에서 낮은 f값의 큰 구멍과 높은 f값의 작은 구멍을 확인했습니다. Portrait/Cinematic의 상한 조작은 실패했고, r6 Photo 토글도 실패하여 전체 수락은 미완료입니다.
- 최종 코드: 실제 모드 ready와 컨트롤 활성화를 확인하는 opt-in UI 검사4개 및 공용 helper를 추가했습니다. SwiftUI switch는 실제 우측 스위치를 누르고 slider는 현재 thumb에서 움직입니다. 드래그 draft/release commit(r3)과 UIKit popover 속성 반복 대입 방지(r6)는 실패를 해결하지 못해 이번 변경만 백업/현재 SHA를 확인해 원복했습니다. 앱/패키지는 작업 전 bytes 동일, source481 drift0·최종 source는 r5와 동일하며 UI 테스트1파일만 작업 전과 다릅니다. 사용자 WIP는 보존했습니다.

| 실행 | 18 UI 결과 | 빌드 시간 | 관측 |
| --- | --- | --- | --- |
| r1 | 0PASS/4FAIL | 61.237초 | switch 행 중앙 입력·Cine 상한 실패 |
| r2 | 1PASS/1FAIL | 46.855초 | 우측 switch/실제 thumb 보완, Creator PASS·Cine 16 기대→8.80 |
| r3 | 3PASS/1FAIL | 14.471초 | draft 실험에서도 Cine 9.14, 실험 원복 |
| r4 | 2PASS/2FAIL | 30.667초 | 원본 Photo/Creator PASS·Cine 팝업 사라짐·Portrait 4 기대→3.19 |
| r5 | 0PASS/2FAIL | 27.638초 | startup idle/느린 입력 후에도 Cine 5.53·Portrait 3.76 |
| r6 | 2PASS/3FAIL | 15.319초 | Creator/공용 팝업 PASS·Photo 토글/Cine 5.82/Portrait 3.79 실패, chrome 실험 원복 |

- 로그 해석: r6 Cine 실제 요청/적용은 마지막5.82로 일치하고16 요청은 생성되지 않았습니다. 이는 자동화 입력/팝업 수락 실패 근거이며 기기가 f16을 거부했다는 증거가 아닙니다. r4 HW의 finite 완료는 Photo6·Creator5·Portrait3건이며 sync_seconds=nan 취소 콜백은 적용 성공에서 제외했습니다. 끝값 스크린샷의 Applied 값은 아직 이동 중일 수 있으므로 요청값·iris 성공과 모든 물리 끝값 정착/광학 품질을 분리합니다. ±0.01 UI 왕복이 모든 개별 HW 호출의 완료를 보장하지 않습니다.
- iPhone11: fresh lockState 해제·설정/큐/기존 tmp 미디어 안정 확인 후 FPS UI를 실행했습니다.98.879초 뒤 runner가 `Timed out while enabling automation mode`로 초기화 실패했으며 본문0건입니다. UI PASS/SKIP로 집계하지 않고 동일 실패를 재시도하지 않았습니다. camera 로그 복사2건은 CoreDevice7000/POSIX60으로20,000,000 bytes에서 잘려 유효 로그 근거에서 제외했습니다. 실패한 manifest 복사1건은 해당 파일만 새로 복사해 baseline SHA 일치를 확인했고 최종67개는 모두 일치합니다.
- 복원/빌드: 최종 r7 signed build-for-testing14.182초·codesign strict PASS. 복원 앱을18에 재설치하고 설치 앱의 com.taption.shotguide·1.0.2(15) readback을 확인했습니다. 기능 테스트 재통과나 배포 완료로 간주하지 않으며 정상 앱을 새로 실행해 기존 큐를 처리하지 않았습니다.11은 기존 앱 프로세스를 유지했습니다.
- 보존: 검사 전후 설정 변경0·기존파일 삭제0·새 Photos 촬영/저장/삭제 요청0.18 기존 job/mode28·11 기존67 JSON SHA동일입니다.11 tmp 영상29+오디오1의 경로/크기/수정일 동일. 진단 로그 메타데이터만 갱신됐으며 원본 미디어 전체 bytes는 재복사하지 않았습니다. 각 실행은 NoPreferencePersistence+RecordingRepeat로 격리하고 새 label/xcresult를 사용했습니다. simulator·Git commit/push·배포/심사 변경0.
- 남은 수락: Photo 토글 반복 안정성, Portrait/Cine 끝값과 재열기/미세 버튼,11 실제 메뉴/조리개 UI, 모든 HW 끝값 정착 및 광학 품질. APUIFX1007/APRDET1006 및 기존 FPS·접사·수동 회전/AirPods 수락을 temp.md에 유지합니다. 다음 실행은 실제 손 조작이나 자동화 입력의 중단 원인에 대한 새 근거를 확보한 뒤 수행합니다.
- 명령/산출물: `/private/tmp/SG2801-devlogs/APUIFX1007/commands.txt`·validation-result.json·각 build-r1~r7-result/source-build JSON·18-ui-r1~r6 xcresult/summary/tests/attachments·11-fps-ui-r5 xcresult/summary·final-ui-evidence-index-r6.json·r4-finite-hardware-readback.json·r6-targeted-diagnostic-evidence.json·chrome-rollback-result.json·source-final-readback-r7.json·final-test-only.patch·test-only-change-scope.json·preservation-r1~r7.json·11-final-preservation.json·18-install-r7.json·18-installed-app-r7.json. snapshot/95 JSON SHA는 RESUME1007의 apuifx-* 기록을 따릅니다.

## RFC0161006 — 모드 시작·종료 Task와 lifecycle 세대값 단일 소유 (2026-10-06)
- 결과: RFNEXT1006 권장4번의 lifecycleGeneration/startupTask/shutdownTask를 기존 CameraSessionRuntime의 CaptureLifecycleTaskCoordinator(34줄) 한 객체로 묶고 실제 native-source 회귀7개(286줄)를 ShotGuideTests에 등록했습니다. Controller15431→15442줄이며3 private computed bridge가 기존 호출을 유지합니다. 녹화 마무리 수명은 후속 범위이고 실제 성능 개선을 주장하지 않습니다.
- 본문 보존: 부모 전체는3 field bridge 및 deinit 취소 route4곳 외 byte 동일합니다. 원본4 startup Task(기존 simulator demo1·native cold1·single warm1·multicam warm1) 및6 shutdown Task 전체 body/SHA 동일이며 weak self/self·상속 actor·세대 current guard·UI busy/transition·먼저 shutdown/pending startup/recording start/finalization의 value를 기다리는 순서·cold/warm graph reset/reconfigure·stop/suspend/recovery·진단·설정/queue/Photos/metadata를 보존합니다. transition expected generation 직접 adopt3곳·Int wrapping increment4곳 및 모든 기존 generation 비교는 그대로입니다. capture/recording-start·recording-finalize/session/처리 큐 소유자도 변경하지 않았습니다.
- 상태/Observation: generation은 원래 Int/default0와 관찰을 유지하고 shutdown Task도 기존처럼 관찰 가능하며 부모 getter/setter가 child Observation을 읽습니다. startup은 원래 관찰 제외를 유지한 Mutex slot입니다. install은 기존 직접 대입으로 취소/새 세대/reset/Task 생성을 추가하지 않고 snapshot은 nil/교체 뒤에도 호출자가 보관한 원래 Task를 유지할 수 있습니다. controller deinit의 첫 startup 취소 위치를 유지하고 child 해제에서도 startup 취소를 수행하며 shutdown의 완료/대기 수명은 보존합니다. 부모 실제 UI Observation은 기기 수락 범위입니다.
- 호스트 검증: 새 owner/native test 전체를 byte 그대로 사용해7PASS/0FAIL/warning0입니다. 실제 generation/shutdown Observation과 startup ignored, live Task 상태에서 세대 변경·detached/반복 startup cancel·동기 handler snapshot 재진입, previous/startup replacement의 미취소/직접 대입, nil 이후 보관 snapshot의 value drain, shutdown 교체/nil 이후 원래 Task→후속 Task의 완료 순서, owner 해제 시 startup 취소와 shutdown 지속, startup 완료 후 Task가 보유한 owner 참조 해제를 실제 Task·Observation·Mutex·actor/checked continuation·XCTest로 실행했습니다. adapter/stub/sleep polling0이며 actual app controller/mode graph/프리뷰/UI/Photos 실행은 포함하지 않습니다.
- SDK/package/iOS: 기존 Mutex/iOS18/배포26 SDK 계약은 동일 실제 SDK SHA readback으로 재사용했습니다. 원본 package ownership/import 감사 본문과 unchanged manifest7개 parse PASS/위반0, 기존 declared-cycle 근거 재사용·actual native resolver 확인. 고정 DerivedData·jobs4 단일 unsigned generic Debug build-for-testing r1 TEST BUILD SUCCEEDED(49.116초), 새 runtime/test2파일 실제 SwiftCompile·새2파일/변경 bridge/deinit warning0·native test7개 binary 포함/기기 실행0. app1.0.2(15)·source480 drift0/기존476 SHA 동일·HEAD/WIP 보존·git diff --check PASS. Xcode native test1개 등록을 undo하면 이전 resources/settings/version/dependency와 동일하며 manifest 변경0·새 의존/session/queue/Task 생성 owner0입니다.
- 보존/제한: 설정·앨범·원본·기존 처리 큐 변경0. iPhone11 기존 녹화/저장/처리/삭제 terminal 미확인(사용자는 회사라 모름)·iPhone18 연결 불가로 설치/실행/종료/촬영/Photos 쓰기0, simulator/runtime 생성·Git commit/push/배포0. 두 실기기의 실제 cold/warm/빠른 mode·정지/suspend/resume/recovery·old callback/세대·busy/프리뷰/바인딩·native 저장본과 기존 큐 보존을 확인해야 합니다. RFC0161006 및 이전 미완료/실패/Auto/cadence/black frame 항목을 temp.md에 유지합니다.
- 정리: 성공한 이번 HostCaptureLifecycle/.build만 116912128bytes(111.50MiB) 삭제하고 부재를 readback했습니다. host source/recipe/hash/log/report·고정 native 제품/의존성·기존 WIP/문서/실패/검증/배포 archive·사용자 원본을 보존했습니다. 전체 디스크 여유 변화를 이번 확보량으로 주장하지 않습니다.
- 명령: /private/tmp/SG2801-devlogs/RFC0161006/commands.txt. 근거: validation-result.json·refactor-result.json·contract-comparison-r1.json·observation-contract.json·sdk-readback.json·host-r1.log·host-source-manifest.json·host-result.json·package-audit-result.json·build-for-testing-r1.log·build-result-r1.json·compiled-native-r1.json·source-before/build-r1/final.json·preservation-final.json·temporary-cleanup.json·documentation-preservation.json.

## RFC0151006 — 녹화 시작 Task·UUID 수명 단일 조율 (2026-10-06)
- 결과: RFNEXT1006 권장4번의 녹화 시작 수명을 기존 CameraSessionRuntime의 RecordingStartTaskCoordinator(47줄) 한 객체로 분리했습니다. 원래 CaptureTaskOwnership UUID 정책은 byte/SHA 그대로 재사용하고 실제 Task 회귀8개(262줄)를 ShotGuideTests에 등록했습니다. Controller15429→15431줄이며 코드량 감소가 목적이 아닙니다. 모드/startup과 recording-finalization 분리는 후속 범위이며 실제 성능 향상으로 평가하지 않습니다.
- 계약 보존: 부모 전체는 선언한7 owner/Task/UUID/activity 라우팅 외 byte 동일합니다. startRecording 메서드와 그 안의 원본 Task는 UUID begin/finish/owns2 및 terminal activity callback5곳 외 byte 동일하며 weak self/상속 actor·Creator countdown·세션 reserve/mark·영상/오디오/LUT/HUD/orientation snapshot·busy/QuickTake·에러/취소/서비스 discard·타이머·처리/저장·resource monitor·진단 순서를 유지합니다. 모드/startup, stop/suspend의 cancel/snapshot/value-await, recovery의 이전 start drain→resource reset 순서·사진 Task/녹화 finalize owner는 변경하지 않았습니다.
- slot/UUID/activity: install은 직접 대입으로 이전 Task 취소/새 token 발급을 추가하지 않고 nil이면 원래 setter처럼 UUID를 무효화합니다. finish는 graph generation과 독립적으로 현재 UUID에만 ownership finish→slot nil→invalidate를 수행하며 이전 UUID/반복 finish는 false이고 교체 slot·activity 알림을 건드리지 않습니다. controller의 ignored computed bridge는 install 후 기존 processing activity 알림을 같은 식으로 실행하고 terminal 완료도 slot/UUID 해제 후 같은 알림으로 연결합니다. 실제 추가 activity event0, Task/token 관찰 제외와 controller deinit의 취소 위치를 유지합니다. 활동 알림의 이 동등성은 source/순서 대조이며 실제 UI 실행 근거는 아닙니다.
- 동시성/수명: nonisolated pending Task snapshot/cancel은 Mutex read lock을 해제한 뒤 Task.cancel하여 동기 cancellation handler의 slot 재조회를 막지 않습니다. cancel-only는 slot/identity를 남겨 원래 terminal/drain이 끝나게 하며 owner deinit에서는 남은 Task를 취소합니다. SDK Mutex/iOS18/배포26 계약은 RFC0141006의 동일 실제 SDK SHA readback으로 재사용했습니다. 새 session/processing queue/Task 생성 owner·package/dependency 계층0입니다.
- 호스트 검증: 새 owner·원본 UUID 정책·native test8개 전체를 byte 그대로 사용해8PASS/0FAIL/warning0입니다. current finish의 slot/token 해제·미취소/반복 false, 취소된 Task의 terminal cleanup과 slot 유지, 취소를 무시하는 이전 Task의 late callback과 교체 보호, nil 대입의 token 무효화/미취소 및 보관 snapshot의 실제 value drain, replacement 직접 대입/identity 유지, detached/반복 cancel·handler 재진입, owner 해제 취소, 완료 후 Task operation이 붙잡은 owner 참조 해제를 실제 Swift Task·Mutex·actor/checked continuation·XCTest로 검증했습니다. stub/source adaptation·sleep 기반 polling0. 앱 controller/카메라/실제 graph recovery/UI activity/오디오/Photos 실행은 이 호스트 범위에 포함하지 않습니다.
- iOS/package: 원본 source ownership/import 검사 본문 및 unchanged manifest7개 parse PASS/위반0, 기존 declared-cycle 근거 재사용·actual native resolver 확인. 고정 DerivedData·jobs4 단일 unsigned generic Debug build-for-testing r1 TEST BUILD SUCCEEDED(78.584초), 새 runtime/test2파일 실제 SwiftCompile·새2파일/변경한 ignored bridge warning0·native test8개 binary 포함/기기 실행0. app1.0.2(15)·source478 drift0/기존474 SHA 동일·HEAD/WIP 보존·git diff --check PASS. Xcode에서 새 native test1개 등록만 undo하면 이전 resources/settings/version/dependency와 동일하며 package manifest 변경0입니다.
- 보존/제한: 설정·앨범·원본·기존 처리 큐 변경0. iPhone11의 녹화/저장/처리/삭제 terminal 미확인(사용자는 회사라 모름)·iPhone18 연결 불가로 설치/실행/종료/촬영/Photos 쓰기0, simulator/runtime 생성·Git commit/push/배포0. 두 실기기의 실제 녹화 시작/중단/stop/suspend/Creator countdown/그래프 복구·빠른 교체/late callback·busy/activity·orientation/오디오/LUT/HUD·원본/처리본 저장과 기존 큐 보존을 확인해야 합니다. RFC0151006 및 이전 미완료/실패/Auto/cadence/black frame 항목을 temp.md에 유지합니다.
- 정리: 성공한 이번 HostRecordingStartLifetime/.build만 118403072bytes(112.92MiB) 삭제하고 부재를 readback했습니다. host source/recipe/hash/log/report·고정 native 제품/의존성·기존 WIP/문서/실패/검증/배포 archive·사용자 원본은 보존했습니다. 전체 디스크 여유 변화를 이번 확보량으로 주장하지 않습니다.
- 명령: /private/tmp/SG2801-devlogs/RFC0151006/commands.txt. 근거: validation-result.json·refactor-result.json·contract-comparison-r1.json·activity-callback-equivalence.json·sdk-readback.json·host-r1.log·host-source-manifest.json·host-result.json·package-audit-result.json·build-for-testing-r1.log·build-result-r1.json·compiled-native-r1.json·source-before/build-r1/final.json·preservation-final.json·temporary-cleanup.json·documentation-preservation.json.

## RFC0141006 — 사진·멀티사진·버스트 촬영 Task 수명 단일 조율 (2026-10-06)
- 결과: RFNEXT1006 권장4번의 첫 수명 경계를 구현했습니다. CameraCaptureController의 공유 captureTask/UInt64 generation을 기존 CameraSessionRuntime의 CaptureTaskCoordinator(47줄) 한 객체로 옮겼고, 실제 Task 회귀 테스트7개(219줄)를 ShotGuideTests에 등록했습니다. Controller15438→15429줄이며 mode/recording과 나머지 controller 분리는 후속 범위입니다. 줄 수 감소나 실제 성능 향상으로 평가하지 않습니다.
- 계약 보존: 원래 부모 전체는 선언한31 Task slot/generation/completion 라우팅 외 byte 동일합니다. 사진·멀티사진·버스트의 원본3 Task closure는 install 괄호 및 해당 라우팅 외 동일하고 weak self/상속 actor·시작 순서·busy/UI 정리·에러·orientation/haptics·처리/저장 계약을 유지했습니다. 완료 guard6곳의 세대 비교를 유지하며 현재 세대에서 반복 finish는 기존처럼 true, 이전 세대는 새 slot을 지우지 않습니다. install은 세대 변경/기존 Task 취소를 추가하지 않고 invalidate는 세대 증가→취소→nil 순서입니다. controller deinit 취소 위치와 외부 Task 순서·stop/suspend의 resetBusy 처리는 그대로이며 기존 모드/녹화 UUID ownership/startup/session/처리 큐/설정 owner는 변경하지 않았습니다.
- 동시성/Observation: MainActor/Observable generation과 ObservationIgnored Task slot을 단일 소유합니다. deinit에서 호출하는 nonisolated cancel/hasTask를 Mutex로 보호하되 Task.cancel은 잠금 밖에서 호출해 동기 cancellation handler가 slot을 재조회할 수 있습니다. 실제 iOS27 SDK의 Mutex init/Sendable/withLock·iOS18 availability를 확인했고 배포 타깃26입니다. 새 package/dependency/session/queue owner0, 기존 CameraSessionRuntime의 자동 소스 검색을 사용합니다.
- 호스트 검증: 앱과 byte 동일한 실제 runtime source 및 native test7개를 같은 소스로 실행해7PASS/0FAIL/warning0을 확인했습니다. 취소 handler 재진입 및 cancel-before-clear 순서, 취소를 무시하는 이전 Task의 늦은 완료와 교체 slot 보존, 같은 세대 반복 clear/미취소, detached cancel의 slot/세대 보존, install 직접 대입 계약, generation 관찰/slot 관찰 제외, owner 해제 취소를 실제 Swift Task·Synchronization.Mutex·Observation·actor/checked continuation·XCTest로 검증했습니다. 새로운 stub/host source adaptation0. controller/camera/session/UI/Photos 실행은 이 호스트 범위에 포함하지 않습니다.
- 경고 수정: 최초 host-r1의 실제 Swift test는7PASS/0FAIL/exit0이었으나 해제 테스트의 weak var never-mutated 경고1개로 runner warning gate가 실패했습니다. 원래 테스트 source·manifest/freeze·로그·실패 요약을 보존한 뒤 weak var→weak let 한 선언만 수정했습니다. weak 참조 의미와 나머지 테스트 본문·제품 source를 유지했고 host-r2에서7PASS/0FAIL/warning0입니다.
- iOS/package: 원본 source ownership/import 검사 본문과 unchanged manifest7개 parse PASS/위반0, 기존 declared-cycle 근거 재사용 및 실제 native resolver 확인. 고정 DerivedData·jobs4 단일 unsigned generic Debug build-for-testing r1 TEST BUILD SUCCEEDED(66.554초), 새 runtime/test2파일 실제 SwiftCompile·새2파일 warning0·native test7개 binary 포함/기기 실행0. app1.0.2(15)·source476 drift0/기존472 SHA 동일·HEAD/WIP 보존·git diff --check PASS. Xcode에서 새 native test1개 등록만 undo하면 이전 resources/settings/version/dependency와 동일하며 package manifest 변경0입니다.
- 보존/제한: 사용자 설정·앨범·원본·기존 처리 큐 변경0. iPhone11의 녹화/저장/처리/삭제 terminal 미확인(사용자는 회사라 모름)·iPhone18 연결 불가로 설치/실행/종료/촬영/Photos 쓰기0, simulator/runtime 생성·Git commit/push/배포0. 두 실기기의 실제 사진/멀티사진/버스트·중단/stop/복귀·빠른 교체/late result·busy/controls/orientation/haptics·저장본과 원본/큐 보존을 확인해야 합니다. RFC0141006은 temp.md에 유지하고 이전 미완료/실패/Auto/cadence/black frame 항목도 보존합니다.
- 정리: 성공한 이번 HostCaptureTaskLifecycle/.build만 116801536bytes(111.39MiB) 삭제하고 부재를 readback했습니다. host source/recipe/hash/log/report 및 최초 경고 gate 실패·고정 native 제품/의존성·기존 WIP/검증/배포 archive·사용자 원본은 보존했습니다. 전체 디스크 여유 변화를 이번 확보량으로 주장하지 않습니다.
- 명령: /private/tmp/SG2801-devlogs/RFC0141006/commands.txt. 근거: validation-result.json·refactor-result.json·contract-comparison-r1/r2.json·sdk-readback.json·mutex-sdk-contract.txt·host-r1/r2.log·host-r1-warning-gate.json·host-warning-correction.json·host-source-manifest/r2.json·host-result.json·package-audit-result.json·build-for-testing-r1.log·build-result-r1.json·compiled-native-r1.json·source-before/build-r1/build-r2/final.json·preservation-final.json·temporary-cleanup.json·documentation-preservation.json.

## RFC0131006 — native·LUT/Metal·analysis 프리뷰 renderer 경계 분리 (2026-10-06)
- 결과: RFNEXT1006 권장3번의 renderer3책임을 분리했습니다. CameraPreview.swift6781→4248줄. CameraNativePreview507줄·CameraLUTPreview1331줄·CameraAnalysisPreview782줄이며 각 representable/UIView와 native binding reference/좌표 변환기를 함께 옮겼습니다. CameraSensorDriver·shared dual overlay drawing helper·dual/multicam 모델/표시·frame sink extension은 기존 파일에 유지합니다.
- 계약 보존: 세 renderer 전체 본문 byte/SHA 동일, 나머지 원래 파일 전체는 해당3 block 제거 외 byte 동일입니다. 접근 수준/actor 격리/algorithm/새 owner/queue/Task/버퍼/registry 변화0, 타입 선언51개와 attributes multiset 동일. driver 전체 SHA 동일, native bind generation guard·Task 취소/request/attach/detach/rotation KVO/converter weak 연결, LUT/analysis의 frame handler 등록/해제·weak sourceDriver·generation reject·lock·queue/GPU submission·disconnect/deinit·display color/crop/HDR/기능을 그대로 유지했습니다. 실제 consumer 등록 allowance LUT5/analysis2·pool budget 계산과 removal도 별도 readback했습니다. HW only 기본/명시 SW·설정/해상도/FPS/HDR/품질·bitrate와 원본/큐를 보존하고 성능 개선은 주장하지 않습니다.
- 호스트 근거 재사용: LOG11O1005의 실제 CameraPreviewBufferPoolPolicy3PASS/0FAIL을 source-built-all의 정책/test/manifest SHA와 original test pass footer readback 후 재사용했습니다. default bound8·history/consumer allowance13·caller count extreme clamp33/2의 순수 정수 계산 범위입니다. 이번 호스트 실행·새 테스트/stub·host cache/fixture 생성0. 실제 native binding/Metal pixels/presentation·Vision/GPU lease·pool recovery·orientation/latency/저장 수락은 별도입니다.
- 검증 스크립트 수정: 첫 선언 multiset 감사는 regex의 leading whitespace가 앞의 빈 줄까지 포함해 동일 선언을 다르게 집계했습니다. raw whitespace difference2개·strip 후 동일 선언 및 앞선 whole-body pass를 확인하고 horizontal whitespace/정규화한 r2 감사로 해결했습니다. 제품 source 수정0, 원래 스크립트/실패 요약·SHA·raw difference correction proof를 보존했습니다. r2에서 body/driver/type/attribute·lock/Task/generation/consumer/teardown 대조 PASS입니다.
- iOS/package: 원본 ownership/import 검사 본문과7 unchanged manifest parse PASS/위반0, 기존 declared-cycle 근거 재사용·actual native resolver 확인. 고정 DerivedData·jobs4 단일 unsigned generic Debug build-for-testing r1 TEST BUILD SUCCEEDED(62.261초), 새 app3파일 실제 SwiftCompile·새 파일 warning0. 기존 관련 native binding9 및 LUT/color/analysis/pool/copy/HW-only11개 총20 test method binary 포함/실행0. app1.0.2(15)·source474 drift0/기존469 SHA 동일·HEAD/WIP 유지·git diff --check PASS. Xcode app3파일 등록을 undo하면 resources/settings/version/dependency까지 이전과 동일합니다.
- 보존/제한: 사용자 설정·앨범·원본·기존 처리 큐 변경0. iPhone11의 녹화/저장/처리/삭제 terminal 미확인(사용자는 회사라 모름)·iPhone18 연결 불가로 설치/실행/종료/촬영/Photos 쓰기0, simulator/runtime 생성·Git commit/push/배포0. 두 기기에서 native binding/모드 전환/세대 교체/취소/teardown·LUT native↔Metal route/회전/미러/HDR·analysis driver 교체/모든 선택 overlay·LUT+analysis consumer 동시 보유/pool recovery·프리뷰 복귀/저장본·실제 표시 지연/화질을 확인해야 합니다. RFC0131006은 temp.md에 유지하고 과거 미완료/실패/Auto/cadence/black frame 항목도 유지합니다.
- 정리/비용: 동일 source의 호스트 근거를 재사용해 이번 host cache/fixture 생성0·추가 삭제0bytes입니다. 고정 native 제품/의존성 및 source/recipe/hash/log/report·감사 실패/수정·기존 WIP/배포 자료·사용자 원본을 보존합니다.
- 명령: /private/tmp/SG2801-devlogs/RFC0131006/commands.txt. 근거: validation-result.json·refactor-result.json·contract-comparison-r2.json·consumer-registration-readback.json·declaration-audit-correction.json·contract-r1-failure.log·host-reuse-readback.json·package-audit-result.json·build-for-testing-r1.log·build-result-r1.json·compiled-native-r1.json·source-before/build-r2/final.json·preservation-final.json·temporary-cleanup-readback.json·documentation-preservation.json.

## RFC0121006 — 메인 카메라 RAW·LUT·그리드 경로 편집 화면 분리 (2026-10-06)
- 결과: RFNEXT1006 권장2번의 독립 화면3책임을 분리했습니다. ShotGuideCameraView.swift5368→4059줄. SensorRAWReviewView68줄·CameraLUTPickerView267줄·OverlayGridEditorView1055줄이며 LUT private thumbnail View/actor와 그리드 private tool/history/handle helper를 각 사용 화면과 함께 옮겼습니다. 부모 camera owner·수명/촬영 조립·Binding·기존 호출·grid/사진 import/store/설정 mutation은 그대로입니다.
- 계약 보존: 부모 전체는 선언한3 leaf block 제거 외 byte 동일합니다. 새3파일에서 부모-facing View3개의 internal 선언을 private로 되돌리면 원래 본문 byte와 SHA가 동일합니다. 원본 state/AppStorage/Binding wrapper86개·accessibilityIdentifier63개 multiset 동일, controller owner 단일·새 controller/state/task/store/queue 소유자0. RAW 표시 이미지/native dimension/닫기, LUT 현재 선택/intensity/recording guard/import route/Task key·취소·private actor shared/cache48·20step/336px/P3/CoreImage 본문, 그리드 init/selection·drawing/point/move/snap/shape geometry·stroke·undo/redo50·version3 save-error/콜백을 유지했습니다. 사용자 기능/해상도/FPS/HDR/품질·bitrate 변경0이며 실제 성능 개선은 주장하지 않습니다.
- 호스트 근거 재사용: RFC0111006의 기존 실제 CameraUI 계약6PASS/0FAIL/warning0을 original model/test/host 사본/test body 및 CameraContracts 입력 SHA readback 후 재사용했습니다. layout snapshot·접근성 ID·그리드 visible bounds·additive migration·N×N clamp·grid/path style Codable round-trip 범위입니다. 이번 호스트 실행·새 테스트·정책/UI stub0. 신규 SwiftUI View pixels/Binding/tap·RAW DNG image·LUT thumbnail pixels/가져오기·그리드 gesture/저장은 두 실기기 수락 범위입니다.
- iOS/package: 원본 ownership/import 검사 본문과7 unchanged manifest parse PASS/위반0, 동일 declared-cycle 근거 재사용·실제 native resolver 확인. 고정 DerivedData·jobs4의 단일 unsigned generic Debug build-for-testing r1 TEST BUILD SUCCEEDED(100.421초). 새 app3파일 실제 SwiftCompile·신규 파일 warning0, 기존 관련 RAW/LUT/grid/native test9개 binary 포함/실행0. app1.0.2(15)·source471 drift0/기존466 SHA 동일·HEAD/기존 WIP 유지·git diff --check PASS. Xcode app3파일 등록을 undo하면 resource/build settings/version/dependency까지 이전과 동일합니다.
- 보존/제한: 사용자 설정·앨범·원본·기존 처리 큐 변경0. iPhone11의 녹화/저장/처리/삭제 terminal 미확인(사용자는 회사라 모름)·iPhone18 연결 불가로 설치/실행/종료/촬영/Photos 쓰기0. simulator/runtime 생성·Git commit/push/배포0. 두 기기에서 RAW 지원/미지원 및 DNG 표시/닫기·재개, LUT 선택/강도/수입/취소/녹화 중 차단/썸네일, grid path tool/선택/이동/점 편집/형태/색·width·dash·닫기·undo/redo·취소/오류/저장·재열기와 원본/큐 보존을 실제 확인해야 합니다. RFC0121006은 temp.md에 유지하고 이전 미완료/실패/Auto/cadence/검은 frame 항목도 유지합니다.
- 정리/비용: 같은 SHA의 유효한 호스트 결과를 재사용해 이번 host cache/fixture 생성0·추가 삭제0bytes입니다. 이전 성공 host cache 부재를 readback했고 고정 native 제품/의존성, source/recipe/hash/log/report·기존 WIP/실패/배포 자료와 사용자 원본을 보존했습니다.
- 명령: /private/tmp/SG2801-devlogs/RFC0121006/commands.txt. 근거: validation-result.json·refactor-result.json·contract-comparison-r1.json·host-reuse-readback.json·package-audit-result.json·build-for-testing-r1.log·build-result-r1.json·compiled-native-r1.json·source-before/build-r1/final.json·preservation-final.json·temporary-cleanup-readback.json·documentation-preservation.json.

## RFC0111006 — CameraControls 설정 패널·공용 popover 책임 분리 (2026-10-06)
- 결과: RFNEXT1006 권장1번의 첫 책임 분리를 반영했습니다. CameraControlsView.swift4082→3395줄. 형식222줄·조리개90줄·안정화77줄·그리드166줄을 각 View로, popover/메뉴 chrome·bounded scroll·선택 메뉴 state350줄을 공용 View 파일로 옮겼습니다. 나머지 모드 gesture·촬영/녹화·설정 통지/변경·렌즈 정렬·capability readback·패널 표시 State 소유권은 기존 부모에 있습니다. 새로운 패키지/정책/처리 큐/촬영 세션 소유자0입니다.
- 계약 보존: 남은 부모 전체는 선언한 패널 호출/이동 외 byte 동일합니다. 공유 UI는 cross-file3 helper의 private 접근을 되돌리면 기존 본문과 동일하고, 버튼 스타일은 private과 body를 그대로 유지해 실제 유일한 호출 파일에 옮겼습니다. 네 패널의 선택 동작/guard/선택 후 닫기 순서·현재 모드/설정/녹화 Binding·포맷/조리개/안정화/그리드 콜백·하드웨어 readback·PhotosPicker current encoding은 원본 본문/선언된 서명·formatter·조건·들여쓰기 변경 대조로 확인했습니다. 기존 state wrapper26개 및 accessibilityIdentifier79개 multiset 동일, 새4패널 State/Task/session/controller/queue owner0. 설정/FPS/HDR/품질·bitrate/기능을 자동 축소하지 않습니다.
- 호스트 검증: 기존 CameraUIContractTests의 실제 원본6개 메서드를 byte 그대로 실행해6PASS/0FAIL/warning0을 확인했습니다. 전체 CameraUIModels.swift와 기존 CameraContracts, 실제 Foundation/CoreGraphics를 사용해 layout snapshot·접근성 ID·그리드 visible bounds·additive migration·N×N clamp·grid/path style Codable round-trip을 확인했습니다. 새 테스트/정책 stub0. CameraFramingOverlay의 SwiftUI renderer를 요구하는 기존1개는 이 호스트 범위에서 제외했으며 원본 파일/테스트 SHA를 마지막에 readback해 결과를 재사용했습니다. 신규 패널 pixels·Binding propagation·실제 tap/UI/Photos는 실기기 수락 범위입니다.
- 컴파일 수정: 첫 unsigned iOS r1은 CameraBoundedScrollContent가 호출하는 private CameraPopoverButtonStyle을 원래 파일에 남겨 접근 오류로 실패했습니다. 해당 style과 bounded-content 주석을 유일한 사용 파일인 CameraSettingsPopoverViews로 함께 옮긴 r2에서 해결했습니다. body/접근/화면 동작은 유지했고 r1 source/recipe/SHA/실패 로그와 correction proof를 보존했습니다.
- iOS/package: 고정 DerivedData·jobs4의 단일 unsigned generic Debug build-for-testing r2 TEST BUILD SUCCEEDED(83.430초). 새 app5파일 실제 SwiftCompile·신규 파일 warning0. 기존 관련 format/FPS/grid/mode/label native test8개가 binary에 포함됐으며 native 실행0. app1.0.2(15)·source468 drift0/기존461 SHA 동일·HEAD/기존 WIP 유지·git diff --check PASS. 원본 source ownership/import 검사 본문과7 unchanged manifest parse PASS/위반0, 기존 declared-cycle 근거와 r1 audit를 SHA readback해 재사용했고 실제 resolver는 native build로 확인했습니다. Xcode app5파일 등록을 되돌리면 build settings/resource/version/dependency까지 이전과 동일합니다.
- 보존/제한: 사용자 설정·앨범·원본·기존 처리 큐 변경0. iPhone11의 녹화/저장/처리/삭제 terminal 미확인(사용자는 회사라 모름)·iPhone18 연결 불가로 설치/실행/종료/촬영/Photos 쓰기0, simulator/runtime 생성·Git commit/push/배포0. 두 기기에서 메뉴 위치/스크롤/외부 탭/VoiceOver·설정 즉시 반영/메뉴 재열기·녹화 중 차단·mode/FPS/저해상도·하드웨어/SW 조리개·안정화/Horizon·그리드/N×N/overlay photo 선택/취소와 기존 원본/큐 보존을 실제 수락해야 합니다. RFC0111006은 temp.md에 유지하며 이전 미완료/실패/Auto/cadence/검은 frame 항목도 유지합니다.
- 정리: 성공한 이번 HostControlsContracts/.build만 143929344bytes(137.26MiB) 삭제하고 부재를 readback했습니다. host source/recipe/hash/log/report/실패 근거·고정 native cache/제품·기존 WIP·배포 archive·사용자 원본/자료는 보존했습니다. 전체 디스크 여유 변화는 이번 확보량으로 주장하지 않습니다.
- 명령: /private/tmp/SG2801-devlogs/RFC0111006/commands.txt. 근거: validation-result.json·contract-comparison-r1/r2.json·refactor-result-r2.json·style-boundary-correction.json·host-r1.log·host-result.json·host-source-manifest.json·build-for-testing-r1/r2.log·build-result-r2.json·compiled-native-r2.json·source-before/build-r1/build-r2/final.json·preservation-final.json·package-audit-result.json·package-audit-readback-r2.json·temporary-cleanup.json.

## RFNEXT1006 — 첫 책임 분리 이후 추가 리팩토링 후보 확인 (2026-10-06)
- 결과: 권장10개는 첫 분리까지 적용한 상태이며 더 필요한 경계를 현재 코드에서 확인했습니다. 다음 구현 순서는 CameraControlsView4082줄의 형식/조리개/그리드 패널, ShotGuideCameraView5368줄의 RAW/LUT·grid/path editor, CameraPreview6781줄의 driver/native/Metal/dual 표시, CameraCaptureController15438줄의 모드/촬영/녹화 Task 수명, CameraCaptureService8596줄의 session graph/native request/recording 수명을 권장합니다.
- 근거: 실제 현재 선언 위치와 source SHA를 recommendations.json에 기록했습니다. Controls의 Binding/콜백·popover/mode gesture owner, 촬영 화면의 단일 controller, preview의 frame lease/consumer/queue, controller의 token/generation/취소, service actor의 session/직렬화/finishing/drain을 보존하는 작은 분리 단계로 제안했습니다. 구조 개선 후보이며 구현 전 각 경계의 실제 호출·상태 소유권을 확인해야 합니다. 줄 수만으로 결함 또는 성능 개선을 확정하지 않습니다.
- 검증/범위: RFC0101006 source463 전체 SHA drift0 및 이미 통과한 host18/native compile 근거를 재사용했습니다. 추천 확인 요청이므로 app/test/package 구현·새 build/test·기기 작업·사용자 설정/앨범/원본/기존 큐 변경·삭제·Git commit/push/배포0입니다. 기존 실기기 수락 대기 ID와 문서/WIP를 그대로 보존합니다. 추천 확인 자체는 완료했고 RFNEXT1006만 temp에서 제거하며 향후 구현·실기기 수락은 별도 요청으로 기록합니다.
- 명령/산출물: /private/tmp/SG2801-devlogs/RFNEXT1006/commands.txt·review-next.py·recommendations.json·source-size.json·baseline-verification.json·preservation.json. 기존 test.md 본문·temp.md 이전 bytes 보존 및 git diff --check PASS.

## RFC0101006 — 앨범 store·loader·picker 수명·paging 경계 분리 (2026-10-06)
- 결과: RFCTOP1006 권장10번의 첫 책임 분리를 반영했습니다. PhotoLibraryMediaView.swift1132→504줄. Photos store/model143줄·image loader/shared cache185줄·video loader/playback coordinator213줄을 app 전용 파일로 옮겼고 순수 paging/target-size27줄은 기존 CameraCore로 이동했습니다. 권장1~10번의 첫 분리까지 구현했으며 두 실기기 기능 수락은 각 ID에 남아 있습니다.
- 수명: 시스템 picker item은 View State에 남기고 성공 결과·Task·복사 파일을 하나의 PhotoLibraryPickerSelection StateObject가 소유합니다. provider 원본을 UUID working file로 복사하는 Transferable 본문은 그대로입니다. transfer 대기 중 weak owner를 사용하고 취소/교체/해제 후 late copy는 publication 전에 삭제합니다. clear는 task 취소·player pause·이미지/URL 정리를 수행하며 deinit은 남은 task/copy를 정리합니다. 새로운 Photos/설정/큐 쓰기0, 기존 store/page/playback/session/controller owner와 QR/gesture 조립을 보존했습니다.
- 계약 보존: store·image/video loader·playback coordinator 전체 본문 byte 동일, paging은 enum/static 함수3개의 public access만 되돌리면 동일합니다. 나머지 View 전체는 제거한 책임과 picker owner route 외 byte 동일하며 selected viewer가 permission switch보다 먼저입니다. request current/high-quality/명시 cloud download·generation/cancel·유효 progress 기준15초 inactivity·ready 이후 failed KVO 관찰·bounded prefetch/인접 page≤3·계속 재생 조율은 변경하지 않았습니다. RVWFIX1006의 기존 controlled probe는 source chunk5개 SHA를 대조해 재사용했습니다: denied 포함 picker13분기·14초75% 진전 뒤16.764초 정상 완료/cancel0·정체15.113초 timeout/late reject·ready→failed 정리·stop/교체 후 late reject. 실제 Photos/iCloud/영상 재생 성공과 구분합니다.
- 호스트 검증:18개 고유 테스트 PASS/최종FAIL0. 새 native picker9개의 실제 Foundation working-file 생성/복사/삭제·AVPlayer URL ownership·nil/오류·취소/교체/late return·owner release/deinit을 호스트에서 실행했습니다. 기존 CameraCore phase/activity7개 및 native paging2개도 통과했습니다. macOS에서는 UIKit import/UIImage만 AppKit/NSImage로 바꾸어 실제 이미지 decode를 수행하고 lifecycle/test 본문은 그대로 사용했습니다. diagnostics IO만 host sink이며 실제 system picker UI/permissions/iCloud/movie decode/QR/gesture는 실행하지 않았습니다. movie URL 수명 테스트의 PNG fixture는 동영상 재생 통과 근거가 아닙니다.
- 검증 수정: host-r1은 새 파일의 PhotosPickerItem cross-import overlay에 필요한 SwiftUI import 누락으로 compile 실패했습니다. 원래 파일이 가진 SwiftUI import를 복원한 r2에서18PASS를 확인했습니다. 새 release 테스트의 Swift6.4 weak var 경고2개는 weak let으로 바꾸고 해당 picker9개만 r3 재검증해 compiler warning0/PASS를 확인했습니다. 변경 없는 phase/paging9개는 source SHA readback 후 r2 결과를 재사용했습니다. 원래 실패·수정 전 source/manifest/로그·import/경고 correction 근거도 보존합니다.
- iOS 검증: CLEAN71006 후 dependency/compiler cache를 고정 DerivedData에 재생성했습니다. 원래 source ownership/import 검사 본문과7 manifest parse PASS/위반0, 기존 dependency cycle 근거를 재사용했습니다. manifest 변경은 기존 CameraCore의 paging source 등록1개뿐이고 실제 dependency resolver는 native build로 확인했습니다. jobs4 unsigned generic iOS build-for-testing TEST BUILD SUCCEEDED(1221.950초), source463개 drift0/기존453개 SHA 동일, 새 app4+Core1+native test1 실제 SwiftCompile·새 파일 warning0, 관련 native method21개(새 picker9·기존 playback10·paging2) binary 포함/기기 실행0. app1.0.2(15)·HEAD/기존 WIP 유지·git diff --check PASS.
- 보존/제한: 사용자 설정·앨범·원본·기존 처리 큐 변경0. iPhone11 기존 녹화/저장/처리/삭제 terminal 미확인(사용자는 회사라 모름), iPhone18 연결 불가로 설치/실행/종료/촬영/Photos 쓰기0, simulator/runtime 생성·Git commit/push/배포0. 두 기기의 권한 denied/restricted/limited/authorized·picker 사진/영상·iCloud 진전/정체/취소/교체·ready 이후 실패/재시도·페이지 전환/연속 재생·QR/zoom/drag·화면 종료와 원본 보존은 별도 수락 대기이므로 RFC0101006을 temp.md에서 제거하지 않습니다. 기존 미완료/실패 기록과 Auto/cadence/검은 frame 항목은 유지합니다.
- 정리: 성공한 이번 HostPhotoLibraryOwnership/.build만 168603648bytes(160.79MiB) 삭제하고 부재·source/recipe SHA를 readback했습니다. fixture 잔여0. 검증 source/recipe/log/hash/report/실패 근거·기존 WIP·native cache/제품·배포 archive·사용자 원본/자료는 보존했습니다. 전체 디스크 여유 변화는 이번 확보량으로 주장하지 않습니다.
- 명령: /private/tmp/SG2801-devlogs/RFC0101006/commands.txt. 근거: validation-result.json·contract-comparison-r3.json·refactor-result.json·host-r1/r2/r3.log·host-result.json·host-source-manifest.json·picker-import-repair.json·picker-warning-repair.json·build-for-testing-r1.log·build-result-r1.json·compiled-native-r1.json·source-before/build-r1/final.json·preservation-final.json·package-audit-result.json·temporary-cleanup.json·registration-check-correction.json.

## CLEAN71006 — 리팩토링 후 불필요·재생성 파일 정리 완료 (2026-10-06)
- 결과: ShotGuide 생성물14개 정확한 경로를 삭제하고 모두 부재 readback했습니다. 삭제 전 경로별 할당 용량 합계5858488320bytes(5.46GiB). APFS 공유 블록과 다른 작업의 쓰기로 디스크 여유 증가량은 이 합계와 다를 수 있어 별도로 기록하며 전체 디스크 변화를 이번 정리의 확보량으로 주장하지 않습니다.
- 삭제 범위: ShotGuide 전용 고정 DerivedData의 Debug app/test/dependency 제품·compiler intermediate·module/SDK/compilation/explicit precompiled module cache·SourcePackages download/checkouts7곳과 workspace7 package .build metadata7곳. DerivedData WorkspacePath, 활성 process의 경로 비중첩, tracked 파일/새 구현 부재, 외부 checkout2개 clean·resolved pin/HEAD 일치·고유 local branch commit0, 최신 RFC0091006 native test binary SHA 일치를 확인한 뒤 삭제했습니다. 기존 host cache7곳과 Index cache1곳은 이미 없었으며 source/script/document 경로와 과거 ShotGuide artifact owner30개의 직접 자식만 확인했습니다. ~/.codex·전역 cache·보관 산출물 또는 DerivedData를 재귀 검색하지 않았습니다.
- 보존/검증: 프로젝트 source457개 SHA·새 리팩토링 구현·기존 WIP·HEAD54df1ec·기록 전 Git 상태 동일. 보호25경로에서 배포 archive6개 Info/stat·IPA6개 SHA·Release dSYM3개 DWARF SHA·대응 archive UUID가 없던 build11 Release app/extension3개 binary SHA·실패 조사 SOAK 원본3.08GB stat·resolved pin2개 SHA와 validation/test history를 readback했습니다. 사용자 설정/앨범/원본/기존 처리 큐·실기기 증거/xcresult·source/recipe/before/log/report·support-site 독립 repo·다른 프로젝트·SDK/runtime·공용 cache 보존. 새 build/test·실기기/Git/배포 작업0. git diff --check PASS.
- 후속 실행: RFC004~RFC009 검증의 Debug binary/native test bundle 및 SourcePackages cache 경로는 삭제되었습니다. 역사적인 compile/test/source SHA·native binary SHA·48 host PASS 및 iOS build log는 당시 검증 근거로 그대로 보존합니다. 다시 필요하면 새 label로 고정 /private/tmp/HZBLK92301-device-derived에 build-for-testing을 수행하고 pinned dependency를 재다운로드하며 package cache도 재생성됩니다. cache를 다시 만드는 빌드를 정리 검증 목적으로 실행하지 않았습니다. .xctestrun·ProfileData/실기기/실패·검증 history·불명확한 사용자 자료는 필요 근거로 남겼고 기존 실기기 미완료 요청은 유지합니다.
- 명령/artifact: /private/tmp/SG2801-devlogs/CLEAN71006/commands.txt, inventory-cleanup.py·delete-generated.py·finalize-cleanup.py, delete-manifest.json·deletions.jsonl·delete-result.json, inventory-result.json·checkout-readback.json·active-process-scope.json·latest-native-product-provenance.json, source-before/final.json·protected-before/readback.json·validation-result.json·disk-final.txt. 파일 정리의 삭제/보호 검증 완료에 따라 CLEAN71006만 temp.md에서 제거했습니다.

## RFC0091006 — 촬영 화면의 Creator·설정·레이아웃 바·Ride HUD leaf view 분리 (2026-10-06)
- 결과: RFCTOP1006 권장9번의 첫 책임4개 분리를 구현했습니다. ShotGuideCameraView.swift 6833→5368줄. CameraDualPreviewLayoutBar.swift296줄, CameraCreatorPromptViews.swift279줄, CameraCreatorPromptSettingsView.swift258줄, CameraRideHUDViews.swift650줄로 이동했습니다. 화면 조립·guide/grid editor·RAW/LUT review·advanced settings/orientation reader는 기존 파일에 있고 이 요청은 Creator/HUD 독립 화면의 첫 분리입니다.
- 보존: GuideEditorView의 전체 본문과 CameraControllerOwner의 단일 StateObject/controller 생성이 byte 동일합니다. 이동된 전체 view/helper 본문은 cross-file 호출에 필요한8 private→internal 선언(타입6·extension2)만 되돌리면 byte 동일합니다. property wrapper116개·접근성 identifier89개·task/keyboard/gesture 호출28개가 그대로이며 기존 AppStorage key·Binding·ObservedObject·recording/editing guard·통계 Task 취소·TXT import1MiB/encoding/교체 확인·색 저장값·HUD drag/resize/VoiceOver/map compass·RideHUDLayoutExportProviding 연결을 바꾸지 않았습니다. 새로운 controller/actor/queue/Task owner·package dependency0.
- 호스트 검증: 기존 source/test body를 사용해48PASS/최종FAIL0(XCTest24·Swift Testing24). CameraUI presentation/geometry·HUD bounds/fade/metric/raster, 실제 CameraContracts/CameraOverlayCore의 prompt partition/rotation·대본 Unicode/cadence/reflow/pause/cursor, 기존 native RideHUDLayoutTests8개의 isolated UserDefaults suite·옛 widget/map 방향·Codable/persistence/export·캔버스 비례 geometry를 검증했습니다. 순수 body/원본 파일19개를 SHA 대조했고 native method body8개는 byte 그대로 사용했습니다. UIKit/SwiftUI/MapLibre pixel·키보드 focus·실제 gesture·camera session/저장본은 host 검증 범위에 포함하지 않습니다. 새 테스트 소스는 추가하지 않았습니다.
- 검증 수정: host-r1은 호스트 subset의 RideHUDMapCameraPolicy 의존성 누락으로 compile 실패했습니다. 원본 MapCameraPolicy/MediaTimelineSelection2개를 추가했으며 app source 수정/SDK·UI mock0. host-r2 swift test exit0, 세 XCTest runner8/0/16과 Swift Testing0/24/0을 모두 readback했습니다. 처음 결과 집계 script의 마지막 runner만 읽던 assertion을 합산으로 바로잡았고48테스트를 재실행하지 않았습니다. 원래 실패 log와 manifest·범위 correction 근거도 보존합니다.
- iOS 검증: source457개 drift0/기존451개 SHA 동일, 변경 허용은 ShotGuideCameraView.swift·PBX4개 app source 등록뿐입니다. 원래 package source ownership/import 검사 본문·변경 없는7 manifest parse PASS/위반0, 이전 동일 declared cycle 검증을 재사용하고 실제 resolver는 native build로 확인했습니다. 고정 DerivedData·jobs4 unsigned generic iOS build-for-testing TEST BUILD SUCCEEDED(163.468초), 새 app4파일 실제 SwiftCompile·warning0, 기존 native HUD method8개 binary 포함/실기기 실행0. app version1.0.2(15), Git head 유지·git diff --check PASS. 설정/앨범/원본/기존 처리 큐 변경0.
- 실기기 제한: iPhone11 기존 녹화/사진 저장/처리/삭제 terminal 미확인(사용자는 회사라 모름), iPhone18 연결 불가로 설치·실행·종료·촬영·Photos/설정/기존 큐 변경0. simulator/runtime 생성·Git commit/push/배포0. 두 기기의 preview/canvas·프롬프터 overlay/independent·layout/rotation/dimming·키보드 focus/dismiss·파일 import/취소·대본 cursor, HUD 이동/크기/편집 종료/VoiceOver·live/export geometry·저장본 수락은 대기이며 RFC0091006은 temp.md에 유지합니다. 기존 Auto/cadence/검은 frame 미완료를 해결로 올리지 않았습니다.
- 정리: 작업 중 디스크 여유가 약200MiB까지 줄었고 다른 작업의 생성물은 건드리지 않았습니다. 성공한 이번 HostCameraLeafPolicies/.build만 190017536bytes(181.21MiB) 제거해 부재 readback했습니다. source/recipe/log/hash/report/실패 근거·이전 WIP·공유 native cache/제품·사용자 원본/앨범/큐·배포 archive를 보존했습니다. 전체 디스크 여유 변화는 이번 정리의 확보량으로 주장하지 않습니다.
- 명령: /private/tmp/SG2801-devlogs/RFC0091006/commands.txt. 근거: validation-result.json, contract-comparison-r1.json, refactor-result.json, host-r1/r2.log·host-result.json·host-source-manifest.json·host-dependency-repair.json, build-for-testing-r1.log·build-result-r1.json·compiled-native-r1.json, source-before/build/final.json, preservation-final.json, package-audit-result.json, temporary-cleanup.json·range-label-correction.json.

## RFC0081006 — MultiCamCaptureService 모델·설정 변환·Dual Aspect adapter (2026-10-06)
- 결과: 권장8번 첫 분리. service4541→3392줄, DualCaptureModels615·DualCaptureConfigurationMapping116·DualCaptureMetadataAdapter27·DualAspectLensCaptureService412줄로 나눴습니다. 모델/manifest,9개 app/runtime 변환,2개 공유 metadata 함수, 기존 Dual Aspect actor의 책임을 분리했습니다. actor/runtime/graph/recording/FIFO·encoder owner를 새로 만들지 않았고 Task/queue/package/의존성 추가0입니다. 줄 수 감소를 성능 개선으로 선언하지 않습니다.
- 보존: 남은 service와 두 actor 전체 본문이 byte 동일. 모델 CodingKeys/default·manifest·audio render plan, 설정 mapper와 metadata 본문도 동일하며 cross-file 공유를 위해9 private extension·2 private helper의 접근만 internal로 바꿨습니다. 기존 finishing/admission/teardown waiters·callback/FIFO drain·공통 epoch·원본/오디오·HW only 기본/명시 SW·선택 format/FPS/HDR/품질/bitrate, runtime graph 지원/복구·프리뷰 흐름을 유지했습니다. 기존448 source 중 service/PBX2개 외446 SHA 동일·native build 전후453 source drift0. parsed Xcode project는 app4/test1 등록을 undo하면 설정/리소스/버전/의존성까지 동일합니다.
- 호스트: 최종13PASS/0FAIL(host-r3). 새 native mapper5 source를 byte 그대로 실행해 codec/처리 모드·카메라별 exact geometry/소수 FPS·HDR/정책/quality/topology·main pane/optional cap·nil 대 explicit automatic·video option raster·미지원 저장 mode 실패/legacy HW only를 확인했습니다. 기존 native method8을 byte 그대로 재사용해 legacy main pane/SW 선택, manifest offset, 요청/적용 구분·immutable HLG/실제 FPS/audio/storage contract·route별 final mix/unused MOV-only·corrected role의 양/음 source offset을 검사했습니다. 실제 macOS AVFoundation/CoreMedia/Foundation/CameraContracts와 원본 DTO/method를 사용했으며 camera/audio/encoder/Photos 실행0입니다.
- 호스트 범위/수정: r1은 얇은 host MultiCameraModes에 기존 DualAspectSourcePolicy source/import가 빠져 실패했고 원본 source와 import를 추가했습니다. moved native Dual Aspect file에도 원래의 MultiCameraModes import를 복원했습니다. r2는 시험에서 사용하지 않는 CaptureVideoResolution.sessionPreset의 기존 iOS 전용 inputPriority가 macOS unavailable여서 host 사본의 그 getter만 iOS conditional로 감쌌습니다. tested Codable/dimension/mapper 본문은 그대로이며 session preset·localized UI·app 진단 저장은 host에서 수락하지 않았습니다. 실제 iOS getter/actor/metadata는 이번 native compile로 확인하고 실제 기능 수락은 대기합니다. 실패 로그/이전 manifest·host 사본·수정 recipe/범위 근거를 보존했습니다.
- iOS/package: unsigned generic Debug build-for-testing r1 `** TEST BUILD SUCCEEDED **`(189.455초). 새 app4+native test1 실제 SwiftCompile·신규 파일 warning0. binary의 새5/기존8 test method 포함을 확인했으나 native 실행0입니다. Debug app1.0.2(15), unchanged7 manifest dump-package/source ownership/import violation0·동일 declared graph 근거 재사용 및 실제 native resolver/build 확인. 고정 DerivedData와 jobs4만 사용, ShotGuide Xcode 동시 빌드0·OpenCV binary 중복 다운로드0입니다.
- 제한: iPhone11 기존 capture/save/process/delete terminal 미확인·사용자는 회사라 모름, iPhone18 연결 불가로 설치/실행/종료/촬영/Photos/설정/기존 큐 변경0. simulator/runtime 생성·Git commit/push/배포0. 두 기기 native 지원/committed graph 비용, 선택→적용 HW/SW·format/FPS/HDR/bitrate, 공통 epoch·원본/오디오, stop/finishing/admission/FIFO/callback drain·다음 take/preview 복원·저장본 수락은 대기입니다. 기존 Auto 비용/cadence/검은 frame 미완료는 해결로 올리지 않았고 RFC0081006을 temp.md에 유지합니다.
- 정리: native build 중 여유 공간이10GiB→1.5GiB로 줄어 성공한 이번 HostDualCaptureAdapters/.build만 233795584bytes(222.96MiB) 제거해 부재를 확인했습니다. source/recipe/log/hash/report/실패 근거·이전 WIP·고정 native 제품/의존성·사용자 원본/앨범/큐·배포 archive와 다른 프로젝트는 보존했습니다. 디스크 전체 여유 변화는 이번 정리의 확보량으로 주장하지 않습니다.
- 명령: /private/tmp/SG2801-devlogs/RFC0081006/commands.txt. 근거: validation-result.json, contract-comparison-r3.json, host-r3.log/host-result.json, host-source-manifest.json/host-native-only-getter.json/source-import-repair.json, build-for-testing-r1.log/build-result-r1.json, compiled-native-r1.json, source-before/source-final.json, preservation-final.json, temporary-cleanup.json, package-audit-result.json.

## RFC0071006 — MultiPhotoCaptureService 작업·결과·graph 준비 경계 (2026-10-06)
- 결과: 권장7번 첫 분리. service5487→5216줄, 기존 MultiPhotoModeRuntime에 operation state86·phase result/delegate158·graph readiness/reuse109줄을 분리했습니다. NSObject/@unchecked Sendable 서비스와 기존 직렬 queue/operationLock/eventLock/submission gate 소유권은 유지했고 actor·새 queue·Task owner·package/의존성 추가0입니다.
- 보존 근거: 이동·호출 routing만 undo한 전체 service가 whitespace 정규화 후 원본과 동일. 작업 상태8개 method·CapturedPhoto/coordinator/delegate 본문, ready/wait/fail·graph reuse 결정, 그룹 전체 준비→연속 capturePhoto→진단 순서,15초 timeout·취소 후 delegate drain, role별 포맷/해상도·hardware budget cache·preview 복원·noncritical 정책을 유지했습니다. 기존444 source 중 service/PBX2개 외442개 SHA 동일, build 전후448 source drift0. parsed Xcode project는 새 test1개 등록을 undo하면 설정·리소스·버전·의존성까지 동일합니다.
- 호스트: 최종38PASS/0FAIL(host-r4). production operation/coordinator native fixture11(동시64 시작1개 owner·취소 후 cleanup까지 busy·늦은 finish/phase clear·재진입 completion·원본 bytes/geometry/PTS/orientation·메모리 경계·failure/timeout/late callback·동시 완료1회), controlled graph8, photo delegate5, 기존 gate2/timing5/budget7. 실제 Foundation lock·CoreMedia·CameraContracts 및 production 본문/기존 test를 사용했습니다. runtime iOS guard와 AVFoundation import만 host adapter로 치환했고 SDK 객체는 API-shape stand-in, 데이터는 합성 Data bytes입니다. 실제 session/native 셔터·HEIF/JPEG/Photos 수락이 아닙니다. 새 native11 test의 host 사본은 byte 동일하며 테스트에서 카메라·Photos 접근0입니다.
- 검증 도구 수정: source 추출 r1은 method closing brace 경계 assert에서 쓰기 전에 중단, r2로 boundary를 바로잡았습니다. host r1 minimum macOS15→기존 dependency와 같은26, r2 AVFoundation reexport를 제거한 host copy에 CoreMedia import 추가, r3 host graph fixture의 초기화 전 self capture를 local dimensions로 수정했습니다. 실패 로그/recipe/사본을 보존했고 이 수정으로 production 동작 본문을 바꾸지 않았습니다.
- iOS: unsigned generic Debug build-for-testing r1 `** TEST BUILD SUCCEEDED **`(44.656초), 추가 production3+native test1 실제 SwiftCompile, 신규 파일 warning0. native binary의 새11개 method와 기존 opt-in physical timing method1 포함을 확인했고 실행0과 구분했습니다. Debug app1.0.2(15), 변경된7 manifest0·dump-package parse/source ownership/import violation0, 동일 declared graph 근거 재사용 및 native resolver compile 확인. 별도 OpenCV binary 중복 다운로드0.
- 제한: iPhone11 기존 녹화/사진 저장/처리/삭제 terminal을 아직 확인하지 못했고 사용자는 회사라 모릅니다. iPhone18 연결 불가. 설치·실행·종료·촬영·Photos/설정/기존 큐 쓰기0, simulator/runtime 생성0, Git commit/push/배포0. 두 기기 native지원/committed cost·동시 셔터/취소·역할별 요청→적용 최대 해상도·preview 복원·저장 원본/재실행 수락은 대기이며 RFC0071006을 temp.md에 유지합니다.
- 정리: 성공한 이번 HostMultiPhotoCapture/.build만 196452352bytes(187.35MiB) 삭제 후 부재/SHA readback. 원본/WIP/로그/실패 근거·host source/recipe·고정 iOS 제품/의존성·배포 archive와 다른 프로젝트는 보존했습니다.
- 실행 명령: /private/tmp/SG2801-devlogs/RFC0071006/commands.txt. 근거: validation-result.json, contract-comparison.json, host-r4.log/host-result.json, build-for-testing-r1.log/build-result-r1.json, compiled-native-r1.json, source-before/source-final.json, preservation-final.json, temporary-cleanup.json, package-audit-result.json.

## RFC0061006 — 다음 권장6번: 사진 manifest·파일·Photos 경계 분리 (2026-10-06)

- 구현: DeferredPhotoProcessing.swift 3,004→2,517줄. schema3의 job/종류/단계와 manifest·원본/auxiliary/LUT 파일 IO는 DeferredPhotoJobStore.swift(493줄), Photos payload/transaction/조회/readback는 DeferredPhotoLibraryWriter.swift(202줄), 파일명/상대 경로와 LUT 요청 정책은 기존 CameraContracts/DeferredPhotoFilePolicy.swift로 옮겼습니다. root와 Photos callbacks를 주입할 수 있으며 production 기본 경로/API는 유지했습니다. 책임3개·새 package/actor/Task/큐0. 줄 수 감소를 성능 개선의 근거로 쓰지 않습니다.
- 계약/소유: type 이름·접근 범위와 LUT getter 위임을 되돌린 전체 manifest Codable/CodingKeys/default/date 본문 및 save payload가 원본과 같습니다. 파일 IO12개·기본 root·iOS 보호 본문·순수 검증 조건·Photos 생성 transaction/조회/resource readback/검증된 ID만 보고하는 순서가 일치합니다. 기존 actor50개 메서드는 byte 동일,13개는 adapter의 조회 연결과 static/instance 연결만 바꿨으며 이를 정규화한 본문이 동일합니다. PhotoRenderer actor·active take/waiter/retry 상태와 RVWFIX1006 noncritical 합성 guard/멀티사진 처리 전체 본문은 그대로입니다. 기존 native DeferredPhotoProcessingTests16개 source SHA를 유지했습니다.
- 호스트 PASS20/FAIL0: 순수 정책6건(ASCII take ID/Unicode scalar 파일명·상대 경로·유한한 양수 LUT 요청)·manifest/IO8건(schema3 roundtrip/원본·paired 경로/ID/checkpoint/오류, schema1/2·missing field 기본값, 미래 version4·손상 JSON read 실패 시 byte 유지, 원본/paired 읽기·empty 거부, 외부 상대 경로 거부, 실제 LUT codec/legacy identifier mismatch, 정렬/hidden skip·read 시 root 미생성, legacy retired directory 충돌 보존)·Photos writer6건(검증된 existing pair 중복 transaction 방지, stale ID 후 payload/날짜/실제 CLLocation/proxy 전달, partial readback filter, 단일 저장 readback 실패, empty/권한 조회, transaction 오류·취소 전달)이 통과했습니다. filesystem 원본/paired는 합성 Data bytes이며 실제 HEIF/MOV decode/Live Photo 수락이 아닙니다. production body와 native test body는 module/root adapter 외 동일합니다. optional app metadata DTO는 nil fixture의 host adapter, live Photos API는 사용 시 실패하는 API-shape stand-in이며 테스트는 주입 callbacks만 실행했습니다. macOS file IO/CoreLocation·실제 package LUT/portrait/model 타입을 사용하고 iOS file protection은 실행하지 않았습니다.
- 대조 시도: 첫 계약 checker는 injected-root if의 닫힘을 default-root 분기 끝으로 선택해 빈 slice를 비교했습니다. 비교 경계만 바로잡은 r2에서 전체 계약이 통과했고 production source 변경/테스트 재실행은 없었습니다. contract-check-r1-failure.json과 최초 checker를 보존합니다. helper/codec 검사 통과 후 같은 SHA의 유효한 검증은 반복하지 않았습니다.
- iOS/패키지: 기존7 manifest SHA 유지·dump-package parse·원래 source ownership/import0 violation. 과거 동일 dependency 선언 그래프 근거와 이번 native resolver/build를 함께 확인했습니다. 고정 DerivedData/jobs4/unsigned generic Debug/COMPILER_INDEX_STORE_ENABLE=NO build-for-testing r1에서 `** TEST BUILD SUCCEEDED **`(72.081초)·444source build 전후 drift0입니다. 새 production3개/native test2개 실제 SwiftCompile·native binary의 추가14개와 기존16개 test method 포함·새 파일 경고0·앱1.0.2(15)를 확인했습니다. 기존 다른 파일 경고를0으로 보고하지 않습니다. 기존436개 source SHA와 기존 WIP·Xcode 설정/버전/리소스/패키지 참조를 보존하며 PBX는 앱2/native2 source 등록만 추가했습니다.
- 보존/대기: user settings/앨범/원본/기존 큐·기기 종료/설치/실행·Photos 쓰기/삭제·새 simulator/runtime·Git/배포 작업0. 실제11 기존 작업 terminal 미확인·18 연결 불가이므로 두 기기 single/multi-photo·LUT/portrait/합성 저장본·asset ID/중복 방지·Live Photo pair/EXIF/HDR/depth·큐 복구/재시도/active 삭제·iOS file protection/선택 품질 수락은 대기입니다. 구현/보조 검사로 실기기 PASS 처리하지 않고 RFC0061006과 기존 미완료 ID를 temp.md에 유지합니다. 성공한 request 소유 HostPhotoAdapters .build/빈 fixture 및 CameraContracts test .build만 삭제하고 정확한 용량/부재를 temporary-cleanup.json에 남겼습니다. source/recipe/log/hash/report·기존 실제/실패/배포 근거·고정 native build 제품/의존성은 보존합니다.
- 명령/artifact: `/private/tmp/SG2801-devlogs/RFC0061006/commands.txt`, execution.jsonl, refactor-source.py/register-sources.py/xcode-registrations.json, move-contracts.json/contract-comparison.json, check-contracts.py/check-contracts-r2.py/contract-check-r1-failure.json, host-policy-r1.log/host-adapters-r1.log, HostPhotoAdapters/ source·prepare-host-adapters.py/host-adapter-manifest.json, package-audit-r1.log/audit-source-boundaries.sh/package-audit-result.json, build-for-testing-r1.log/build-result-r1.json/compiled-native-r1.json, source-before/build-r1/final.json, preservation-final.json, temporary-cleanup.json, documentation-preservation.json, validation-result.json에 근거를 남겼습니다. 범위별 재검증은 docs/development-validation.md RFC0061006을 따르고 완료 generator/builder/finalizer·로그/snapshot은 덮어쓰지 않습니다.


## RFC0051006 — 다음 권장5번: DeferredCaptureProcessing journal·순수 정책 분리 (2026-10-06)

- 구현: DeferredCaptureProcessing.swift 3,452→2,906줄. job/legacy/HUD/LUT/map schema와 동기 journal IO를 DeferredCaptureJournalStore.swift로 옮기고, 단계 계획과 경로 복원/파일명 정책은 기존 platform-neutral CameraContracts의 DeferredCaptureStagePlan/DeferredCaptureJournalPathPolicy로 분리했습니다. 책임3개·새 패키지/의존 계층/actor/Task/큐 추가0이며 processing slot·renderer·지도·Photos·재시도·active 삭제 보호는 기존 actor가 소유합니다. 줄 수는 이동 지표이며 실제 성능 개선의 증거가 아닙니다.
- 계약/보존: schema의 접근 범위와 단계 getter 위임만 되돌린 전체 job Codable/default/CodingKeys 본문이 원본과 같습니다. journal 탐색/파일명/atomic write/legacy migration/retire/backup8개 본문·기본 root·iOS file protection·경로 복원/sanitizer 본문과 기존 actor92개 메서드가 일치합니다. readJob은 stored/relocated를 반환하고, actor의 옛 경로 Photos filename 조회를 이후 journal 저장 전에 유지했습니다. 438source build 전후 drift0·기존430파일 SHA 유지·앞선 code WIP20개 유지·Xcode는 앱 store와 native test 두 등록 외 변경0입니다.
- 호스트 최종 PASS15/FAIL0: 실제 CameraContracts 단계4건(슬로모션/타임랩스, 양방향 checkpoint, 명시 합성 요청, 미완료 independent output)·경로6건(nested path/URL/key/알 수 없는 필드, 같은/다른 take 원본 byte 유지, 외부 경로, 현재 경로 충돌 우선, 손상 JSON, Unicode sanitizer) 및 production journal IO5건(atomic 반복 저장/원본/checkpoint/오류 상태, 컨테이너 이동/옛 경로/offset/ID/read-only journal, 정렬·depth2 탐색, legacy 새 journal 먼저 기록/retired copy 충돌 보존, 손상/빈 legacy 실패 시 원본 byte 유지)을 확인했습니다. store/schema와 native test 본문은 module/root adapter만 제외하고 원본입니다. 일부 render/telemetry DTO는 제어된 host Codable adapter이며 iOS file protection은 macOS에서 실행하지 않았습니다. 실제 Photos/기기 큐/전체 nested schema 수락은 별도입니다.
- 검증 시도: host journal r1/r2는 보조 bridge의 기존 enum 누락/정의 오류로 실행0, r3/r4는 macOS /private/tmp·/tmp alias의 relocation 기대값 불일치, r5는 relocation 통과 뒤 directory enumeration alias의 검색 기대값 불일치였습니다. 실제 URL probe로 원인을 확인하고 fixture를 생성 뒤 표준화·검색의 원래 정렬과 canonical 파일 목록을 따로 검증한 r6이5PASS입니다. production 정책은 고치지 않았으며 실패 로그/fixture 원인 기록을 보존합니다. 동일 SHA의 pure10PASS는 재사용하고 반복 실행 횟수를 더하지 않았습니다.
- iOS/경계: 기존7 manifest SHA 유지·dump-package parse 및 원래 source ownership/import 검사0 violation. 과거 동일 dependency 선언 그래프 근거를 재사용하고 native resolver/build가 현재 그래프를 검증했습니다. unsigned generic Debug build-for-testing r1 `** TEST BUILD SUCCEEDED **`(88.809초), 새 production3개/native test 실제 SwiftCompile·native binary의5개 method 포함·새 파일 경고0·앱1.0.2(15)를 확인했습니다. 기존 다른 파일 경고는 통과0으로 주장하지 않습니다. 고정 DerivedData/jobs4만 사용하고 디스크 여유 때문에 이번 명령에 COMPILER_INDEX_STORE_ENABLE=NO를 적용했습니다. 실기기 실행/설치/종료·Photos/설정/큐 쓰기·새 simulator/runtime·Git/배포0입니다.
- 정리/대기: 통과한 package/host test .build·빈 합성 fixture와 재생성 가능한 고정 DerivedData index/compilation cache만 정리했습니다. 삭제 전 할당 용량 합계539,910,144bytes이며 실제 disk 여유 증가는 다른 쓰기/APFS와 구분합니다. 최종 absence 검사에서 재생성된 package cache marker2개/8KiB를 발견해 문서 쓰기 전에 멈췄고, 정리/readback 후 기록을 마쳤습니다. source/recipe/log/hash/report·기존 실제/실패/배포 근거·native build 제품/의존성은 보존합니다. iPhone11 기존 작업 terminal 미확인·18 연결 불가로 실제 Photos 원본/파생 저장·중복 방지·큐 복구/재시도/active 삭제 보호·iOS file protection/HUD backup·선택 품질 수락은 대기이며 RFC0051006과 기존 미완료 ID를 temp.md에 유지합니다.
- 명령/artifact: `/private/tmp/SG2801-devlogs/RFC0051006/commands.txt`, execution.jsonl, host-policy-r1.log, host-journal-r1~r6.log, HostJournals/ source/recipe, host-journal-manifest-r6.json, url-semantics-probe.swift, fixture-normalization-cause.json/fixture-normalization-discovery-r6.json, move-contracts.json/contract-comparison.json, source-before/build-r1~r4/final.json, package-audit-r1.log/package-audit-result.json/audit-source-boundaries.sh, build-device.py/build-for-testing-r1.log/build-result-r1.json, compiled-native-r1.json, low-disk-owned-cache-cleanup.json/host-cache-cleanup.json/post-audit-cache-cleanup.json, preservation-final.json, validation-result.json에 근거를 남겼습니다. 재검증 명령은 docs/development-validation.md RFC0051006을 따르고 완료 generator/builder/finalizer·로그/snapshot을 덮어쓰지 않습니다.


## RFC0041006 — 다음 권장 리팩토링: CameraProcessing 책임3개 분리 (2026-10-06)

- 구현: CameraProcessing.swift 5,332→3,643줄. 순수 ClearScene fusion/분수 지연 계산은 기존 Foundation 기반 CameraQualityCore/ClearSceneSelectiveFusionEngine.swift(600줄), AVFoundation PCM/movie·readback·취소 정리는 AudioCompanionMovieProcessor.swift(997줄), LUT 파일/캐시는 CameraLUTLibrary.swift(115줄)로 이동. EnhancedMicrophoneRecorder에는 해당 pure module import만 추가했고 Xcode는 앱 source2개만 등록. 패키지/의존 계층 추가0·UI/선택 품질/포맷/FPS/HDR/bitrate/actor 격리 변경0. 줄 수 감소를 런타임 성능 개선으로 판정하지 않음.
- 계약: audio/LUT adapter 및 남은 영상·사진/HUD/품질 본문은 이동 전과 byte 동일. DSP는 public 접근·기존 memberwise/default와 동등한 initializer만 추가했으며 이를 되돌린 전체 본문이 원본과 동일.432 source의 build 전후 drift0·기존425파일 SHA 유지·앞선 수정/리팩토링 코드 WIP14개 유지. Xcode 기존 설정/리소스/패키지 참조는 parsed project 대조 동일. 기존 native CameraProcessingTests는 변경 없이 유지.
- 호스트: 실제 CameraQualityCore 공개 API의 기존 behavioral8 PASS, 실제 AVFoundation 오디오 adapter4 PASS(black/white MOV·24-bit PCM·공통0 PTS/길이·metadata route cap/중복/원본 SHA·temporary WAV 제거·취소/유효 입력 실패 시 기존 파일 보존), LUT adapter4 PASS(6 bundled cube·명칭/순서/identity·원본/기존 가져온 cube 보존·suffix·잘못된 extension/cube·정렬/숨김/불량 파일·cache invalidation/재로드). 총16 PASS/0 FAIL. LUT root/resource bundle·module import·device identity/진단은 명시적 host adapter이며 실제 Photos/UI/마이크/기기 저장본 수락과 구분.
- 패키지: 기존7 manifest SHA 동일·dump-package parse 및 원래 소스 ownership/import 검사0 violation. 최초 full audit의 show-dependencies가 삭제된 OpenCV binary를 중복 다운로드하여 그 요청 소유 resolver만 SIGTERM으로 중단(143). r2는 source 검사 동일·manifest parse만 수행하며 기존 dependency cycle 결과는 RFC1231006에서 재사용; 이번 iOS resolver/build도 동일 선언 그래프를 검증. audit r2의 원래 footer와 실제 범위 차이는 audit-result-r2.json에 명시.
- iOS: unsigned generic Debug build-for-testing r1 `** TEST BUILD SUCCEEDED **`. 새 production3개 실제 SwiftCompile 및 기존 native ClearScene8 method binary 포함, 앱1.0.2(15)를 확인. 실기기 테스트·설치·실행·종료0·Photos/설정/기존 큐 쓰기0·simulator/runtime 생성0·Git commit/push/배포0. 고정 DerivedData만 사용·jobs4·동시 ShotGuide Xcode0.
- 정리/미완료: 성공 후 request 소유 HostAdapters .build/합성 fixture·대상 package test .build·중단된 ShotGuideCameraKit .build만 제거하고 source/log/hash/report/host 재현 recipe·기존 실제/실패/배포 증거는 보존. 필요한 고정 iOS 빌드 캐시는 유지. iPhone11 기존 작업 terminal 미확인·18 연결 불가이므로 두 기기 route/PCM/PTS/metadata·LUT 실제 preview/저장/가져오기/재실행 수락 대기. 구현/보조 검증을 실기기 완료로 올리지 않으며 RFC0041006과 기존 미완료 ID를 temp.md에 유지.
- 명령·근거: `/private/tmp/SG2801-devlogs/RFC0041006/commands.txt`·execution.jsonl·host-core-r1.log·host-adapters-r1.log·package-audit-r2.log·audit-scope.json/audit-result-r2.json·build-for-testing-r1.log·build-result-r1.json·compiled-native-r1.json·move-contracts.json/contract-comparison.json·host-adapter-manifest.json·source-before/build-r1/final.json·temporary-cleanup.json·validation-result.json. 재실행 시 새 label을 쓰고 완료된 generator/builder/finalizer·before snapshot을 덮어쓰지 않음.


## CLEAN61006 — ShotGuide 재생성·임시 파일 정리 완료 (2026-10-06)

- 결과: 소유·종류·재생성 근거를 확인한133개 정확한 경로를 삭제했습니다. 삭제 전 할당 용량 합계는14.32GiB이며 최종 기록 시 디스크 여유는16.25GiB입니다. 할당 용량과 실제 여유 증가량은 APFS 공유 블록 및 다른 작업의 쓰기 때문에 동일하지 않을 수 있어 disk-before/최종 statvfs를 각각 보존합니다. 첫 df에서는 여유373MiB/100%·heredoc ENOSPC가 확인됐고 삭제 직전 statvfs는1.84GiB였습니다.
- 삭제 범위: workspace7개 package .build+이번 HostRefactor .build, ShotGuide 전용 고정 DerivedData의 debug 제품/intermediate/index/module/SDK/compilation/의존성 다운로드 캐시로 총16곳을 제거했습니다. 의존성 checkout3개 clean·pin/HEAD와 DerivedData WorkspacePath를 확인했습니다. IPA 압축 해제 사본6곳은 보존 IPA와570개 파일이 일치했고 Python bytecode29곳·source가 있는 host 실행파일7개·합성 host fixture1곳·stale module1곳·Release object/module/resource/dependency 산출물73곳을 삭제했습니다. compiler cache를 다시 만들지 않도록 새 테스트/빌드는 실행하지 않았습니다.
- 보존/검증: 프로젝트 source428개 SHA·새 구현6개·기존 수정·HEAD54df1ec·기록 전 Git 상태가 동일합니다. 삭제133경로의 부재, 배포 archive6개 Info/metadata·IPA6개 SHA·Release dSYM3개 DWARF SHA와 실패 조사 중인 SOAK 원본3.08GB의 size/mtime/inode를 readback했습니다. 사용자 설정·앨범·기존 처리 큐·실기기/실패 근거·소스/recipe/log/report·다른 프로젝트·SDK/runtime/공유 전역 캐시를 보존하고 기기 작업·Git/배포 작업은0입니다.
- 남겨 둔 자료: build11 중간 Release app/extension3개는 어떤 보존 archive와도 실행 UUID가 일치하지 않아 대응 dSYM과 함께 보존했습니다. 실기기 영상/사진·xcresult·검증 이력/미완료 before snapshot·test-run configuration·ProfileData는 재생성 캐시로 분류하지 않았습니다. ShotGuide 범위 밖 Taption 임시 경로와 다른 프로젝트의 활성 빌드는 건드리지 않았습니다. 2차 preflight는 별도 프로젝트의 xcodebuild를 감지해 삭제 전에 멈춘 뒤 경로 겹침이 없음을 확인했고, 다음 UUID 검사도 삭제 전에 멈춘 뒤 불일치 번들3개를 제외했습니다. 검사 없는 삭제 재시도는 하지 않았습니다.
- 후속 실행: RVWALL/RVWFIX host executable과 RFC Debug app/test binary·HostRefactor .build는 삭제되었습니다. 당시 source SHA·compile/test log·compiled-native JSON·검증 결과·재생성 source/명령은 보존했습니다. 다음 검증은 새 label로 필요한 host probe 및 고정 DerivedData의 build-for-testing을 재생성하며 package dependency는 pinned version을 다시 내려받을 수 있습니다. 기존 실기기 미완료 ID는 PASS 처리하지 않고 모두 유지합니다.
- 명령/artifact: /private/tmp/SG2801-devlogs/CLEAN61006/commands.txt, cleanup-caches.py, cleanup-secondary.py, delete-manifest-phase1/phase2.json, deletions.jsonl, inventory-top-level.json, inventory-cache-and-artifacts.json, ipa-copy-comparison.json, protected-before.json, release-product-provenance.json, active-process-scope.json, retained-candidates.json, source-before/final.json, verification-before-docs.json, validation-result.json과 disk readback을 보존합니다. 파일 정리의 부재/SHA/보호 경로 검증 완료에 따라 CLEAN61006만 temp.md에서 제거했습니다.

## RFC1231006 — 권장 상위 1~3번 첫 책임 분리 반영·호스트/컴파일 통과 (2026-10-06, 두 실기기 수락 대기)

- 결과/범위: RFCTOP1006 권장 순서의 첫 분리 단위를 반영했습니다. 전체 파일 재작성 없이 CameraCaptureController의 설정 관찰·예약 수명을 CameraModePreferencesCoordinator로, CameraCaptureService의 Photos staging/import/복구·gate/cache를 CameraPhotoLibraryImporter 및 PendingPhotoLibraryMediaStore로, CameraPreview의 파형 producer와 표시를 AudioWaveformMeter 및 CameraAudioWaveformOverlay로 옮겼습니다. 촬영/세션·Task·frame driver/renderer 소유는 유지했습니다.
- 동작/보존: 설정 profile 생성·복원 본문과 JSON/key/200ms debounce는 유지합니다. Photos의 pending schema/경로, 원본 복사·shouldMoveFile=false, 묶음 실패 시 개별 저장, cancellation·activation recovery, 최근256개 asset cache·직렬 gate 및 readback 후 삭제를 함께 옮겼습니다. 파형 producer·UI 본문과 남은 preview driver/renderer 본문은 원본과 일치합니다. 사용자의 선택 기능·해상도/FPS/HDR/품질/bitrate와 HW only/critical 정책을 바꾸지 않았습니다.
- 호스트 PASS18/FAIL0: 실제 coordinator 4건(관찰 재등록/200ms debounce, defaults stream/stop, 이전 observation callback 거부, 해제 시 예약 취소), 원본에서 가져온 오디오 회귀8건(실제 macOS CoreMedia PCM·clipping/48point·publication/generation/freshness/cardinality/최대 sample·enhanced route 표시), 완전한 importer 본문+제어된 Photos 어댑터6건(denied→authorized replay/metadata, batch 실패 fallback·Live Photo 원본 유지, 잘못된 보정본의 journal 복구, foreground와 activation 중복 방지, 대기 취소 후 영상 복구, authorization·잘못된 journal 보존)을 확인했습니다. Photos API/metadata는 host stand-in이고 root만 요청의 새 fixture로 돌렸으며 실제 사용자 앨범·iCloud·기기 결과가 아닙니다.
- 검증 시도/재사용: observation/audio r1은12PASS, Photos r1은 검증 fixture의 async assertion 컴파일 오류로 실행0이며 assertion만 고친 r2가6PASS입니다. native r1 성공 후 새 test의 weak var 스타일 경고를 weak let으로 정리하고 observation r2의4PASS·native r2 성공을 확인했습니다. producer/Photos 본문 SHA가 같아 앞선8/6건과 package audit r1을 재사용했습니다. 실행 횟수를 더해 PASS 수를 부풀리지 않았습니다.
- iOS/경계: package audit7manifest·cycle0·금지 ownership/import0, 고정 DerivedData·jobs4·순차 unsigned build-for-testing r1/r2에서 TEST BUILD SUCCEEDED입니다. 최신 r2 test binary의 추가4개 method 포함·새6파일 경고0·build 중/후 source drift0을 확인했습니다. 기존의 다른 경고는 이번 범위에 포함하지 않습니다. native/device 실행0·설치/실행0이며 Debug app 표시는1.0.2(15)입니다. 새 배포가 아닙니다.
- 구조 지표: CameraCaptureController15462→15438줄, CameraCaptureService9087→8596줄, CameraPreview7852→6781줄입니다. 줄 수 감소는 이동 지표이며 성능 개선/실기기 완료 판정이 아닙니다. 두 기존 소유자의 파일 IO/Photos 거래가 서로 영향을 덜 주는 구조를 만들었고 새 정책·package/타깃은 추가하지 않았습니다.
- 소스/기록 보존: baseline422개 중 controller/service/preview/pbx4개만 변경하고 신규 Swift6개를 추가해428개를 검증했습니다. 기존418개(최근 RVWFIX1006 수정5개 포함) SHA는 동일합니다. 새6개 등록을 제거한 pbx는 원본과 같아 build setting·버전·타깃·다른 파일 등록을 유지합니다. 기존 temp/test/검증 문서 내용과 HEAD54df1ec 및 Git/배포를 보존했습니다.
- 제한/남은 수락: iPhone 11의 촬영·저장·삭제 terminal 상태가 확인되지 않았고18은 연결 불가이므로 기기 종료·재설치·새 캡처·Photos 쓰기/삭제를 요청하지 않았습니다. terminal readback 후 두 기기의 모드 설정 저장/복원·전환, 사진/Live Photo·원본/보정본 묶음·영상 저장과 실패/replay/기존 큐 보존, 파형 reset/모드 전환/표시를 실제 로그·저장본/UI로 확인해야 합니다. §1.5에 따라 RFC1231006은 temp.md에 유지하고, 기존 미완료/실패 ID와 과거 증거도 유지합니다.
- 명령/artifact: /private/tmp/SG2801-devlogs/RFC1231006/commands.txt, execution.jsonl, refactor-source.py, xcode-registrations.json, contract-comparison.json, host-source-manifest.json 및 HostRefactor/, host-observation-audio-r1.log, host-photos-r1/r2.log, host-observation-r2.log, package-audit-r1.log, build-device.py/build-device-r2.py·build-for-testing-r1/r2.log, compiled-native-r2.json, source-before/build-r1/build-r2/final.json, preserved-wip-before.json, validation-result.json을 보존합니다. 실제 실행 명령은 commands.txt, 재검증 범위/명령은 docs/development-validation.md의 RFC1231006을 기준으로 합니다.

## RFCTOP1006 — ShotGuide 리팩토링 상위10개 선정 완료 (2026-10-06, 구현 요청 아님)

- 결과/범위: 현재 생산 Swift243파일을 목록·줄 수로 비교하고 후보의 책임/선언·관련 상태/Task/IO 경계·기존 패키지/회귀와 필요한 본문을 대조해10개를 선정했습니다. 우선순위는 책임 결합/변경 파급·비동기 소유·촬영/저장 위험·테스트 가능성·최근 수정 근거를 종합한 판단이며 단순 줄 수 순위나 새 결함/성능 판정이 아닙니다.
- 순위: 1 CameraCaptureController15462줄, 2 CameraCaptureService9087줄, 3 CameraPreview7852줄, 4 CameraProcessing5332줄, 5 DeferredCaptureProcessing3452줄, 6 DeferredPhotoProcessing3004줄, 7 MultiPhotoModeRuntime/MultiPhotoCaptureService5487줄, 8 MultiCamCaptureService4541줄, 9 ShotGuideCameraView6833줄, 10 PhotoLibraryMediaView1132줄입니다. ranking.json의 모든 파일/시작 줄/주요 선언·함수 anchor를 현재 코드와 대조했습니다.
- 분리 방향: 1 작업 수명/모드·설정·복구 조율, 2 native 촬영·녹화/graph/Photos importer, 3 frame delivery·native/Metal preview·audio/UI geometry, 4 audio/DSP·video/LUT/HUD·photo/portrait·품질 adapter, 5 영상 journal·stage·map·Photos, 6 사진 manifest·renderer/stage·합성·Photos, 7 동일 runtime 안의 graph/preview/capture phase/결과 수집, 8 DualAspect adapter·모델 변환·audio/Horizon/녹화 종료, 9 Creator·guide editor·review/HUD/settings leaf view, 10 Photos store·loader/playback·picker 상태·view를 제안했습니다. 세부 첫 분리 단위·효과·검증 기준은 artifact에 있습니다.
- 근거/주의: CameraCaptureController에 모드 전환·capture task generation·설정 저장·priority 처리 연결이 집중되고 CameraCaptureService는 session과 Photos 직렬 gate까지 소유합니다. CameraPreview에는 오디오 meter·sensor driver·여러 renderer·Dual/Multi layout이 함께 있습니다. CameraProcessing 품질 정책은 이미 package policy를 호출하는 adapter이므로 중복 구현이라고 판정하지 않았습니다. MultiPhotoCaptureService는 actor가 아니라 NSObject/@unchecked Sendable+queue/lock 구조이며 기계적 actor 전환을 제안하지 않습니다. 앨범3건/사진 합성1건의 최근 오류는 RVWFIX1006에서 수정된 상태를 기준으로 했습니다.
- 보존 기준/선정 완료: 현재 source422개와 RVWFIX1006의 수정5파일·기존 기록을 그대로 유지합니다. journal schema/CodingKeys/UserDefaults/asset ID/checkpoint·원본/큐·선택 format/FPS/HDR/품질/bitrate·HW only/critical 보호·세션/Task 단일 소유와 class 소유 경계를 보존하는 단계별 리팩토링이 필요합니다. 줄 수/Task/선언 수 정규식 지표는 screening 보조값이며 AST complexity/측정 성능으로 확대하지 않습니다. 이번 요청은 후보 선정만이므로 새 source/test 변경·빌드/기기/Photos/설정/큐/Git/배포 작업0이며 기존 유효 검증을 다시 실행하지 않았습니다. 선정 요청 RFCTOP1006만 temp.md에서 정리하고 기존 수정/실기기 미완료 ID는 유지합니다.
- 명령/산출물: `rg --files ShotGuide ShotGuideCameraKit/Sources Packages/*/Sources -g '*.swift'` 범위 목록, 후보 선언/함수의 bounded `rg -n`·`sed -n`, Python 줄 수/정규식 screening·anchor/변경 SHA 검증, `python3 /private/tmp/SG2801-devlogs/RFCTOP1006/finalize-selection.py`, `git diff --check`. `/private/tmp/SG2801-devlogs/RFCTOP1006/ranking.json`, source-inventory.json, screening-metrics.json, read-commands.json·commands.txt/execution.jsonl, source-before/final.json, validation-result.json을 기준으로 합니다.

## RVWFIX1006 — 리뷰 지적 4건 수정·회귀/컴파일 검증 (2026-10-06, 실기기 수락 대기)

- 결과: 사용자 diff comment4건을 반영했습니다. 저전력/serious에서 요청된 멀티사진 합성을 생략하지 않고 thermal/memory critical에서만 대기하며, 시스템 선택 항목 viewer를 전체 Photos 권한 분기보다 먼저 표시합니다. 사진 다운로드는 monotonic uptime과 실제 진전 기준의 inactivity15초로 바꿨고 반복/역행/비유한 progress는 시간을 연장하지 않습니다. 영상 status 관찰은 재생 중 유지하고 ready 중복 callback은 재생을 다시 시작하지 않으며 실패/stop/교체에서 해제·정리합니다.
- 변경: `ShotGuide/DeferredPhotoProcessing.swift:2948`, `ShotGuide/PhotoLibraryMediaView.swift:258`/`:501`/`:623`, CameraCore 기존 PhotoLibraryLoadPhase.swift의 순수 PhotoLibraryRequestActivity, 해당 Core test와 PhotoLibraryPlaybackTests의 회귀입니다. 기본 PHCachingImageManager는 유지하고 image loader에 요청 어댑터를 주입해 실제 원본 함수의 취소/교체 회귀를 검사하도록 했습니다. 포맷·해상도·FPS·HDR·비트레이트·원본/저장 policy·사용자 선택을 축소하지 않았고 새 package/의존성/타깃/PBX 변경은 없습니다.
- 호스트: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'PhotoLibraryLoadPhaseTests|DeviceHealthKitTests'` 실제 XCTest16PASS/0FAIL입니다. Phase/activity7개(새 RVWFIX4개 포함)와 DeviceHealth9개를 case별로 집계했으며 다른 filtered target의0건 출력은 PASS로 더하지 않았습니다. 진전 이후 원래 deadline 초과·정체/중복/역행/invalid progress·monotonic clock·요청 교체/critical 보호를 확인했습니다. 메모리 여유 추정3.35GiB여서 전체690검사나 병렬 빌드는 반복하지 않았습니다.
- 생산 경로 어댑터: 제품 함수/분기7조각을 byte 그대로 복사해 현재 SHA와 대조했습니다. picker13조건(5access×image/video10·선택 없는 denied/restricted/empty authorized3), 재생 ready→failed/player·관찰·coordinator 정리, 중복ready play1회·stop 이후 늦은 실패 차단을 확인했습니다. allowNetwork=true 사진은4초25%/14초75% 이후16.764초에서도 다운로드 상태·취소0을 유지하고 최종 image로 loaded가 됐습니다. 반복/역행/NaN만 제공한 정체 요청은15.114초 timeout/cancel1·늦은 이미지/progress 차단을 확인했습니다. local-first→cloud-only→사용자 명시 다운로드와 cancel 뒤 late callback도 확인했습니다. 실제 PhotosPicker 파일 전송/iCloud 네트워크/AVPlayer 디코더 검사로 확대하지 않습니다.
- 멀티사진: 원본 processMultiPhoto/heavyWorkIsDeferred를 제어된 thermal/memory/renderer/storage 어댑터에서 실행했습니다. nominal/fair/serious×lowPower false/true×memory normal/warning12조합에서 compositionCalls1·stage completed, thermal-critical/memory-critical/both-critical3조합은 compositionCalls0·outputsPersisted입니다. priority includeComposition=false 대조는 합성을 실행하지 않습니다. 기존 출력 checkpoint·원본 경로를 바꾸지 않았으며 실제 합성 픽셀 품질/Photos 저장 검사는 아닙니다.
- 빌드/구조: `zsh Scripts/audit_camera_package_boundaries.sh` exit0·7manifest·dependency cycle0·금지 ownership/import0, 고정 `/private/tmp/HZBLK92301-device-derived`/jobs4/단일 Xcode generic iOS Debug unsigned build-for-testing exit0·`TEST BUILD SUCCEEDED`(69.797초)입니다. 앱 및 native 회귀4건의 컴파일/테스트 바이너리 method 포함을 확인했습니다. 기기 실행/Native PASS는0이며 unsigned 산출물은 바로 실기기 설치용이 아닙니다. 실제 실행 전 동일 소스 서명 빌드·terminal gate가 필요합니다. 수정 파일의 compiler warning/error0, 나머지 기존 테스트/SDK/build-phase warning은 로그에 유지했습니다.
- 보존/제한: baseline source422개 중 의도된 Swift 파일5개만 변경했고 나머지417개는 동일, 빌드/검증 중 source drift0입니다. 앞선 test.md 기록과 temp.md의 기존 다른 ID/후보/실패를 보존했습니다. 새 기기 설치/실행/종료·Photos 생성/삭제/다운로드·기존 큐 처리/삭제·설정 reset·simulator/runtime·Git commit/push/브랜치·배포/심사 변경0입니다. 아이폰11 현재 terminal 미확인/18 연결 불가로 두 실기기의 실제 선택·다운로드·재생 오류·합성/저장 수락은 대기이며 RVWFIX1006/RVWALL1006 ID를 유지합니다.
- 실행 명령: 위 swift test; `python3 /private/tmp/SG2801-devlogs/RVWFIX1006/make-regressions.py`; `python3 /private/tmp/SG2801-devlogs/RVWFIX1006/build-device.py`; `python3 /private/tmp/SG2801-devlogs/RVWFIX1006/finalize-fix.py`; `git diff --check`. build-device.py는 package audit 및 xcodebuild에 `CODE_SIGNING_ALLOWED=NO`/`CODE_SIGNING_REQUIRED=NO`를 argv로 전달하며 provisioning/기기 호출을 하지 않습니다. 정확한 명령·compile/run exit·소요시간은 commands.txt/execution.jsonl입니다.
- artifact: `/private/tmp/SG2801-devlogs/RVWFIX1006/validation-result.json`, source-before/build/final SHA, host-counts-r1.json·targeted-host-r1.log, album-result-r1.json·composition-result-r1.json·원본 함수 Swift/executable/chunk SHA와 생성 script/build/run 로그, build-result-r1.json·build-for-testing-r1.log·compiled-native-r1.json·package-audit-r1.log, preservation-final.json·commands.txt/execution.jsonl. 앞선 RVWALL1006 실패 재현/보고서는 덮어쓰지 않았습니다.

## RVWALL1006 — ShotGuide 다방면 코드 리뷰 (2026-10-06, 제품 수정 미적용)

- 결과: 최신 main `54df1ec30cc0a55278af922f9568f67e5c944c13`/1.0.2(15)을 검토하여 새 P2 4건을 확인했습니다. 제어된 호스트 어댑터에서 원본 production 함수/분기를 그대로 실행해 결함 조건 5시나리오와 정상·의도된 대조군 7시나리오를 확인했습니다. 실기기 기능 PASS나 실제 네트워크/이미지 렌더링 검사가 아닙니다. 제품 소스·기존 설정·앨범·처리 큐를 변경하지 않았습니다.
- P2/F1 — `ShotGuide/DeferredPhotoProcessing.swift:1089`/`:2950`: 지원되는 멀티사진 compositionRequest/includeComposition=true라도 저전력 또는 thermal serious에서 합성 없이 saveOutputs 후 반환합니다. 같은 조건의 수동/백그라운드 재시도도 합성 산출물을 만들지 못해 완료되지 않습니다. `docs/engineering-rules.md:37`의 CRITFL1005와 불일치합니다. 원본 processMultiPhoto+heavyWorkIsDeferred를 복사한 probe에서 low-power/serious 각각 compositionCalls0·stage outputsPersisted, nominal/fair 대조는 compositionCalls1·stage completed입니다. critical 대기와 priority의 includeComposition=false는 의도된 대조로 분리했습니다. noncritical에서는 선택 합성을 이어가고 버퍼·동시성·렌더 경로를 조절하는 수정과 해당 상태 회귀가 필요합니다.
- P2/F2 — `ShotGuide/PhotoLibraryMediaView.swift:612`: 전체 Photos readWrite 거부 상태에서 Choose from Photos로 고른 파일을 loadTransferable이 성공적으로 반환해도, content는 denied 안내를 먼저 반환합니다. systemPickedImage/player viewer는 authorized/limited 분기에만 있어 사진·영상 보기/QR 진입이 막힙니다. 원본 content probe의 denied-image/video는 Photos access is off, limited/authorized 이미지 대조는 picked-image입니다. 시스템 선택 항목 viewer를 권한 switch보다 먼저 처리해야 합니다. 시스템 선택기는 라이브러리 전체 권한 없이 선택 항목을 전달하는 계약입니다([Apple](https://developer.apple.com/documentation/PhotoKit/selecting-photos-and-videos-in-ios)). 실제 권한 UI/선택기 파일 전송을 새로 실행한 검사는 아닙니다.
- P2/F3 — `ShotGuide/PhotoLibraryMediaView.swift:252`: 명시적 allowNetwork=true 사진 다운로드의 진행 callback은 timeout을 갱신하지 않습니다. 원본 image loader probe에서4초25%·14초75% 진행을 제공했지만 시작16.329초 상태는 timeout failed·cancel1이고, 마지막 진행 후2.151초였습니다. 큰 원본/느린 네트워크에서 진행 중인 요청이15초마다 취소될 수 있습니다. 최근 유효 진행 기준의 inactivity timeout과 정지/진행/asset 교체 대조가 필요합니다. 실제 iCloud 전송 검사는 아닙니다.
- P2/F4 — `ShotGuide/PhotoLibraryMediaView.swift:486`: readyToPlay에서 item status observation을 해제하여 이후 같은 AVPlayerItem.failed를 받지 못합니다. 원본 video loader probe에서 ready 뒤 observer0, 실패 뒤 loaded/player retained/coordinator players1이며 ShotGuide fail/정리/재시도 UI 경로가 실행되지 않습니다. 처음부터 failed인 대조는 정상 실패 처리했습니다. 재생 수명 동안 관찰 또는 실패 알림을 유지하고 stop/교체 시 정리하는 수정, ready→failed 회귀가 필요합니다([Apple status 계약](https://developer.apple.com/documentation/avfoundation/avplayeritem/status-swift.enum/failed)). 실제 디코더/네트워크 오류를 발생시킨 검사는 아닙니다.
- 검토 범위: 촬영 종료의 callback admission→센서 queue→owned FIFO drain→recorder stop·VT complete/drain, bounded pending/pool/byte 예산과 포화 FIFO, Photos import 직렬 gate·취소·checkpoint/중복 복구·file non-move, metadata 보존, 수동 큐 우선순위/재정렬/active 삭제 보호, QR 취소/URL 명시 open, 설정 defaults 병합/future schema 보호, 패키지 소유 경계를 대조했습니다. F1 외 저장/촬영 경로에서 추가 결함은 검토 범위 내 확정하지 않았습니다. finish completion 중복/Photos gate 대기 취소/VT callback deadlock 후보는 실제 상위 guard·취소 확인·비동기 drain으로 반증했습니다. 모든 줄을 검사한 보안 감사나 새 성능 측정이 아닙니다.
- 기존 검증 재사용: release15 source422개 SHA drift0. RELAPP1006 CameraContracts47·Quality91·CameraKit552=690PASS/0FAIL 및 최종 package-boundaries-final의7manifest·cycle0·금지 ownership/import0을 재사용했습니다. QRPHOTO106의 QR9PASS/앨범6PASS·2SKIP은 위 새 경계의 통과 근거가 아닙니다. 기존 테스트에는 readWrite denied+picker 성공, 사진15초 이상 진행, ready→failed, noncritical 멀티사진 합성 완료 대조가 빠져 있습니다.
- 제한/기존 실패: 아이폰11 현재 녹화·저장 terminal 상태를 확인할 수 없고18은 연결 불가여서 새 기기 검사0입니다. CRTMCH1006의11 Auto 듀얼 committed cost1.1911111 시작 실패, CRTFPS1006의18 4K60 실제 cadence53–56/30fps, RTPIPH1006의 첫 raw 검은 frame·미디어 probe 실패/실제 screen picker 미수락은 기존 미완료로 유지하며 이번 리뷰의 새 재현과 구분합니다. 앱 build/install/launch/terminate·Photos 생성/삭제·원본/큐/설정 reset·simulator/runtime·commit/push/배포0입니다.
- 실행 명령: `xcrun swiftc -parse-as-library -swift-version 5 -module-name RVWALL1006AlbumProbe /private/tmp/SG2801-devlogs/RVWALL1006/album-production-probe.swift -o /private/tmp/SG2801-devlogs/RVWALL1006/album-production-probe`; 같은 executable에 album-probe-result.json 경로를 전달해 실행; `python3 /private/tmp/SG2801-devlogs/RVWALL1006/build-composition-probe.py`; `python3 /private/tmp/SG2801-devlogs/RVWALL1006/finalize-review.py`; `git diff --check`. 정확한 실행 명령과 compile/run exit·소요 시간은 commands.txt/execution.jsonl, bounded source 읽기 명령은 read-commands.json입니다. 기존 완료/실패 artifact를 덮어쓰거나 전체 패키지 검사를 반복하지 않았습니다.
- artifact: `/private/tmp/SG2801-devlogs/RVWALL1006/review-report.json`(우선순위/발생 조건/영향/수정 방향/반증/공백), `album-probe-result.json`·`composition-probe-result.json`, production-probe Swift/executable·생성 script·chunk SHA·build/run 로그, `source-reviewed.json`·`review-validation.json`, commands.txt·execution.jsonl·read-commands.json. 리뷰는 완료했으나 발견4건을 수정/실기기 수락하지 않아 RVWALL1006과 기존 ID를 temp.md에 보존합니다.

## SGCONT1006 — 빌드15 인계·아이폰11 읽기 전용 확인 (2026-10-06, 실제 기능 검증 대기)

- 결과: 인계 문서와 작업 규칙을 읽고 main `54df1ec30cc0a55278af922f9568f67e5c944c13`·초기 clean 상태를 확인했습니다. 현재 앱/시험 source422개는 RELAPP1006 `source-build-release15.json`과 SHA drift0입니다. 아이폰11의 CoreDevice 앱 readback은 version1.0.2·bundleVersion15·containerAccessible=true이고 passcodeRequired=false입니다. 버전/연결 확인은 새 촬영·UI 수락 통과가 아닙니다.
- 현재 범위: 사용자는 아이폰18이 계속 연결 불가이며11부터 진행하라고 답했습니다. 이어서 회사에 있어11의 현재 녹화·저장·처리 여부는 확인할 수 없다고 답했습니다.18 개별 연결/설치 시도0. 인계 당시15 TestFlight/Internal·심사WAITING_FOR_REVIEW 기록을 유지하며 ASC 새 조회·배포/심사 변경은 수행하지 않았습니다.
- 보존 확인: preferences와 mode-settings before/after는 모두 byte 동일·의미 변화0입니다. 기존 capture journal139개(사진manifest66·dual sync62·dual-aspect8·AirPods3)의 이름·크기·수정 시각 등 metadata 변화0. 파일 내용 전체/실행 중 큐 상태의 의미 동일성 검사는 아닙니다. 앱은 before/after PID12074로 동일하며 기기 앱 설치/실행/종료 호출0, PhotoKit 생성/삭제/다운로드 호출0. 전체앨범 자산 개수나 미디어 픽셀을 새로 검증한 것으로 보고하지 않습니다.
- 현재 상태 읽기 실패: Diagnostics 파일 원본 크기22,553,669bytes(당시stat). CoreDevice 복사2회는 모두 정확히20,000,000bytes에서 network socket 종료(CoreDevice7000/NSPOSIX60)로 실패했습니다. 사본 마지막 시각00:59:50Z는 현재 terminal 상태 증거가 아니므로 거부했습니다. 누락된 `processing-queue-order.json`도 빈 큐로 해석하지 않았습니다. 실패 사본·로그는 원본 보존 상태로 artifact에 남겼습니다.
- 대안/화면 제한: 기존 설치된 libimobiledevice1.4.0/libplist로 원격쓰기/삭제/프로세스 API가 없는 읽기 전용 AFC helper를 만들었으나 exact11 device discovery-3으로 연결되지 않았고 `idevice_id -l`도0개입니다. 라이브러리 신규 설치/기기pairing 변경은 없습니다. CUA의 최초 미러링 설정 화면은11 등록을 보여줬지만 설정 닫기·현재 AX/스크린샷·새 앱 binding은 각각timeout입니다. 목록 조회만 성공했고 `cua.computer.launch_app`은 이 호스트에 없는 메서드라 실행되지 않았습니다. 실제 iPhone 화면·터치 성공 근거는 없으며 XCTest UI automation timeout의 재시도도 하지 않았습니다.
- 신규 검사: host/native/UI 본문 모두0건. 같은422 source의 RELAPP1006 native11 1PASS·3시험HEVC1080p 전체decode/audio 및 QR9PASS/앨범6PASS+2SKIP 기록을 재사용 범위로 참조하고 이번 실행 횟수에 더하지 않습니다. CRLAYT/APRDET fixture와 실제 화면,18 Action5, QR→브라우저/cloud-only, Cine→앨범 UI 및 손 회전/조명/AirPods/GPS 수락은 미완료 유지. CRTMCH의 과거preflight0.540812→startup1.1911111은 해당 코드/SDK 비용 계약과 읽기 대조했으나 새 재현·원인 확정·수정 통과가 아닙니다. RTPIPH18 검은 첫 프레임의 기존FAIL도 유지합니다.
- 중단 기준: engineering-rules.md §11의 녹화·저장 terminal readback을 확보하지 못해 앱 재시작이 필요한 새 native/UI/촬영 검사를 대기로 두었습니다. 사용자 설정·Photos·큐·로그를 지우거나 simulator를 만들어 우회하지 않았습니다. SGCONT1006 및 기존 미완료 ID는 temp.md에 남깁니다. source 변경/commit/push/외부 제출0이며 이번 저장소 기록은 temp.md(기존ignore)·test.md입니다.
- 실행 명령: `xcrun devicectl --timeout 20 device info lockState --device 00008030-001628201AD2802E`; 같은 기기의 `device info apps --bundle-id com.taption.shotguide`/`info processes`; `device copy from`으로 preferences/mode-settings와 진단 사본 읽기; `device info files --subdirectory 'Library/Application Support/ShotGuide' --recurse --filter "relativePath ENDSWITH '.json'"`로 작은 JSON metadata 조회; `/private/tmp/SG2801-devlogs/SGCONT1006/read-app-file`(읽기 전용 대안실패); `python3 /private/tmp/SG2801-devlogs/SGCONT1006/finish-readonly.py`; `git diff --check`. 정확한실행 argv와exit/소요시간은commands.txt·execution.jsonl입니다. 완료 label/before snapshot은 재실행하거나 덮어쓰지 않습니다.
- 산출물: `/private/tmp/SG2801-devlogs/SGCONT1006/validation-result.json`, `initial-readback.json`, `apps11.json`, `source-current.json`/`source-final.json`, `preservation-final.json`, `queue-journal-metadata-final.json`, before/after preferences·mode-settings·process, 진단copy 실패로그/사본, read-app-file.c/helper/build로그, commands.txt·execution.jsonl. 새 simulator/runtime·TaptionPlan 작업은 없습니다.

## CRLAYT1006 — 마이크·카메라 플로팅·상단 그룹 배치 (2026-10-06)

- 결과/원인: 마이크 dock 상단의 기존63pt와 모드 메뉴52pt 차이11pt를 제거. Creator 싱글 전체 화면 preview의 하단 모서리가 flip과 겹치던 위치를 프롬프터/조작부를 제외한 camera pane으로 제한. codec/status/gear의 서로 다른 intrinsic width·개별 padding을 동일 슬롯과 대칭 inset으로 교체.
- 구현: CameraUI 공통52pt 기준선·세로 마이크42pt·좁은 세로 메뉴 leading53pt. 오디오 샘플 도착 전 공간 예약으로 메뉴의 늦은 가로 이동 방지. 새 CameraPreviewMenuPlacement가 실제 preview∩available camera frame 안에44pt control/4pt inset을 계산하고 메뉴 popover trigger와 hit shape도 같은 점 사용. Creator 싱글 overlay/independent에 공통 적용하며 top/side prompt에서는 해당 빈 camera pane을 선택. codec/status/gear는38pt씩·간격6pt·좌우8pt, 그룹142pt. 편집 normalized 좌표/scale·촬영/저장 포맷·화질은 변경하지 않음.
- 호스트: CameraPreviewMenuPlacementTests **3PASS/0FAIL**, 네 canvas × 세 prompt layout × 세 physical pose **36조합** 및 일반 preview/교집합/작은 pane. CameraUIContractTests **7PASS/0FAIL**. 기존 placement/test/layout 계약의 유효 근거를 재사용하며 새 capsule/예약 metrics는 최종 native에서 검사. 최초 OR filter의 본문0건은 성공 집계 제외.
- 최종r7: iOS build-for-testing **성공23.620초**, source416 SHA drift0. iPhone11 Pro(iOS27.0.1)와 iPhone18 Pro Max(iOS27.2 beta)의 CameraChromeLayoutTests 각각 **4PASS/0FAIL/0SKIP**, 실행 wall time14.204s/11.453s. production mode row·마이크·상단 그룹을 UIWindow에 실제 렌더하고 픽셀로 확인. 플로팅 검사는 production overlay 안의 대표44pt 버튼이며 sensor menu 기능을 조작하지 않음. 마이크 데이터도 fixture로 hardware 녹음 검사가 아님.
- 픽셀 readback: 11 메뉴bounds=(53,52,314,48),18=(75,52,335,48); 마이크 safeTop46 fixture에서bounds=(3,98,42,96). 플로팅 clear camera=(0,140,350,280), 버튼=(302,372,44,44)로 우측/하단4pt. capsule은11 x225/18 x290·폭142·높이38·화면 우측8pt; HEVC/H264와 status/gear의 glyph 중심 간격44pt 부근 및 좌우 내부 inset 검사. exported PNG도 직접 열어 확인. 별도 fixture 사이의 safeTop이 다르므로 원시 y값52/98을 서로 비교하여 오류로 판정하지 않음.
- 보존: 최종r7 native 전후 및 정상 앱 실행 후 양 기기 설정/모드 semantic 변화0. 11 초기 startup pending=true는 안정화 후false. 기존18 합성 큐는 r3 최초부터 r7 정상 실행까지 컨테이너 경로와 dictionary key 정규화 후 변화0. 더 이른18 r3→r6의 설정14키/모드2키 변화(dualCapture→Creator single 포함)는 중간 after-r3 snapshot이 없어 원인을 확정하지 못함; 현재 선택을 보존하고 임의 복원/초기화하지 않음. 최종0변화와 구분한 전체 관찰을 final-preservation.json에 기록. 이번 fixture는 새 촬영·Photos write/delete/download를 수행하지 않음.
- 실패/제외: r1/r2/r4의 test wiring/타입/함수 shadow 컴파일 오류는 수정 후 r7 통과. r3의 public accessibility enumeration은 빈 결과로6assertion 실패하여 실기기 픽셀 렌더로 교체, 실패 근거를 보존. 기존 UI automation enabling 실패 접근은 재실행하지 않음. 11 diagnostics copy는 처음과 올바른 camera-latest 재시도 모두 error7000·20,000,000바이트 partial이므로 유효 로그로 사용하지 않음; 잘못된 diagnostics.jsonl 경로 시도도 별도 실패 기록. native UI 픽셀 검사는 로그의 완전 수집과 구분.
- 리뷰/남은 수락: 독립 readonly 리뷰에서 지적한 375pt 마이크/모드 메뉴 충돌 위험을 leading53pt+native 픽셀로 처리. 상단 prompt에서 '무조건 prompt 위'로 이동하지 않고 빈 camera pane을 사용하여 하단 flip과 분리. 실제 Creator 전체 촬영 화면에서 세 배치와 터치는 사용자 확인 대기이며 설치/native fixture 성공으로 대체하지 않음. temp ID 유지. 다른 요청/WIP 보존, 시뮬레이터/Git commit/push/TestFlight 없음.
- 실행: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter CameraPreviewMenuPlacementTests`; `swift test --package-path ShotGuideCameraKit --jobs 4 --filter CameraUIContractTests`; `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/run-validation.py build r7`; `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/run-validation.py native 18 final-r7 r7`; `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/run-validation.py native 11 final-r7 r7`; `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/return-normal.py r7 final-r7`; `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/export-results.py final-r7`. 전체 literal argv는 commands.txt.
- 산출물: `/private/tmp/SG2801-devlogs/CRLAYT1006/validation-result.json`, `final-preservation.json`, `final-source-readback.json`, `review-resolution.json`, `request-source-changes.json`, `request.own.patch`, `source-build-r7.json`, `11-/18-final-r7.xcresult`, 각각 attachments/manifest.json·PNG·pixels-readback.txt, `layout-review.md`, `host-placement-r2.log`, `host-contract-r3.log`, `build-r7.log`.

## CINALB1006 — 앨범의 iCloud 오표시·로컬 재생 준비 (2026-10-06)
- 원인 확정: local-only (`networkAccessAllowed=false`) 요청도 공통 progress view가 무조건 Loading from iCloud로 안내. 동일 asset의 준비 중 load 재호출은 기존 poster/video 요청을 취소·재시작. requestAVAsset의 audioMix도 버리고 새 AVPlayerItem을 생성하던 코드 확인. 실제 사용자의 느린 episode에 중복 호출이 발생했는지는 기존 로그에 elapsed 이벤트가 없어 단정하지 않음.
- 변경: CameraCore PhotoLibraryLoadPhase로 local preparing / 실제 Photos download progress / cloud-only를 분리. cloud-only 결과에서만 Download 버튼. `.current` + `.highQualityFormat` requestPlayerItem으로 Photos의 편집·오디오 믹스 포함 item을 그대로 사용. in-flight/ready 재사용, stale generation 차단, ready/failed KVO, parent page가 stop 소유, poster는 local-only. Photos fetch를 main actor 밖으로 옮기고 page는 asset ID로 유지. 이미지 prefetch는 load 옵션 일치·이웃 차분 start/stop·viewport/종료 처리. 앱 자체 transcode/file copy/화질 축소 없음. openPhotoLibrary()는 원래 camera.stop() 후 열어 camera lifecycle은 변경하지 않음.
- 공통 검증: host PhotoLibraryLoadPhaseTests **3 PASS / 0 FAIL**. iPhone11 Pro (iOS27.0.1) native **7 PASS / 0 FAIL / 0 SKIP**; iPhone18 Pro Max (iOS27.2 beta) native도 **7 PASS / 0 FAIL / 0 SKIP**. 각 6건은 중복·cloud-only·로컬 실패·취소·교체·failed KVO 회귀이고, 별도 1건은 기존 ShotGuide Photos 영상3개씩 current/high quality 재생과 AVPlayerItemVideoOutput 실제 frame을 확인. 새 촬영/Photos write/delete/iCloud 다운로드 없음.
- 시네마틱 추가 검증: 최근96개 video 이내의 ShotGuide 리소스만 read-only로 확인. 식별 시 `.original` metadata만 읽고 실제 재생은 `.current` 고화질을 사용. 18 Pro Max에서는 51번째 후보가 **native Cinematic**이며 **1 PASS / 0 FAIL / 0 SKIP**, request→ready **0.0635s**, 실제 decode1080×1440 (Photos raster와 일치). 요청/다운로드/출력 format을 바꾸거나 프레임 캡처를 새 영상으로 저장하지 않음. 11 Pro는 해당 bounded window에 샘플이 없어 추가 1건 **SKIP**이며 성공에 포함하지 않음. 합계 native는 11 **7 PASS+1 SKIP**, 18 **8 PASS+0 SKIP**. 18 frame은 렌즈가 흐릿한 장면이라 시네마틱 시각적 효과의 강도/정확성 비교 근거로 쓰지 않음.
- 성능: 일반/dual 샘플의 request→ready 중앙값은 11 새0.1111s / 기존AVAsset0.1647s, 18 새0.0977s / 기존0.0700s. 순서를 교차했지만 cold/cache 영향이 있으므로 보편적인 속도 향상 비율을 주장하지 않음. 최적화는 중복 준비 취소 제거·main DB fetch 분리·prefetch 재사용이며, 느리다고 신고한 바로 그 시네마틱 clip의 UI 시간은 사용자 확인 필요. 시네마틱0.0635s도 metadata 식별 후 측정한 해당 샘플 수치임.
- 최종 빌드/재사용: r4 test build 성공(4.60s), source413 hash drift0. r3는 test-only enum `.unadjusted` 오기 컴파일 오류이고 SDK video version `.original`로 고쳐 r4 통과. r2→r4 변경은 추가 시네마틱 test 한 개뿐; 이를 제거하면 r2 test-file SHA가 정확히 복원되어 기존 host3/native7 per phone 재사용 근거 확인. 앱/패키지 source 동일. 두 기기 정상 앱 실행, 설정/모드 프로필 의미 변화0, 18 기존 듀얼 큐도 변화0. 이전 11 startup pending transient는 안정화 후 False 확인.
- 남은 화면 수락: 18 수정 앱에서 시네마틱 짧게 촬영→앨범 열기 사용자가 직접 확인 요청. 이전 양 기기의 UI automation enabling 타임아웃 접근은 반복하지 않음. real iCloud-only 다운로드는 실행하지 않았고 adapter 회귀로 분리 검증. 해당 사용자 clip/전체 UI 수락 미완료로 temp ID 유지. 시뮬레이터·Git commit/push·TestFlight 없음.
- 리뷰: independent Photos API 리뷰에서 찾은 progress heartbeat timeout 위험은 r2에서 lastActivity 갱신 순서로 수정, failed KVO 검사 추가. 테스트 로그 MapLibre MDB_MAP_FULL/Watch 미설치 경고는 별도 관찰이고 Photos 검사 실패와 혼동하지 않음.
- 실행: `swift test --package-path ShotGuideCameraKit --jobs 2 --disable-sandbox --filter PhotoLibraryLoadPhaseTests`; `python3 /private/tmp/SG2801-devlogs/CINALB1006/run-validation.py build r4`; `run-validation.py native 11 final-r2 r2` / `native 18 final-r2 r2`; `native 18 cinematic-r4 r4 testPhysicalCinematicPhotosPlayback` / `native 11 cinematic-r4 r4 testPhysicalCinematicPhotosPlayback`; `return-normal.py r4 cinematic-r4`. literal argv와 install/summary/export 명령은 commands.txt.
- 산출물: `/private/tmp/SG2801-devlogs/CINALB1006/validation-result.json`, `r4-validation-reuse.json`, `11-/18-benchmark-summary.json`, `*-final-r2.xcresult`, `*-cinematic-r4.xcresult`, 각 attachments/manifest.json, `album-api-review.md`, `source-build-r4.json`, `cinematic-r4-normal-state-readback.json`, `cinematic-r4-queue-preservation.json`, 각 요청 파일 *.own.patch. 프레임은 실제 디코딩 track raster이며 full album UI 수락을 대체하지 않음.

## APRDET1006 — 조리개 정밀 조절·iris 표시 (2026-10-06)

- 구현: 상단 조리개 팝업의 중복 `f f/`·고정 아이콘을 제거했습니다. 소수 둘째 자리 표시, 0.01 f-number 단위의 ± 버튼(44pt·길게 누르면 반복), 전체 범위 슬라이더와 범위 끝값 표시를 기존 CameraUI 모듈에 공용화했습니다. 작은 f값에서 iris 구멍이 크게 열리고 큰 f값에서 닫히며, 상단 메뉴·인물·시네마틱에서도 같은 컴포넌트를 사용합니다. OFF/녹화 중 제한과 기기의 HW/SW 선택·실제 조절 범위는 유지합니다.
- readback: 화면의 주 값은 현재 요청값입니다. 실제 적용값이 다르면 `Applied f/…`를 별도로 표시합니다. 하드웨어 setter 뒤 150ms 간격 최대 두 번의 상태 재확인과 await 전/후 최신 mode/lens/position/f/enabled 검사를 추가해 이전 요청이 새 상태를 덮지 않게 했습니다. 물리 조리개의 실제값은 SDK 계약상 요청값과 정확히 같지 않을 수 있으며, 수동 노출 조합 미지원과 정확한 물리 효과 검사는 별도입니다.
- 검증: 최종 r4 build-for-testing 성공(20.850초, 410 source SHA drift0). r4는 기존 popup UI 시험의 높이 기대값만260pt로 갱신했으며 앱/패키지/native fixture 소스는 r3와 같아 r3의 실제 기기 근거를 재사용합니다 (`r4-native-validation-reuse.json`). CameraUI 순수 정책 실제3PASS/0FAIL(끝값·두 자리 정밀도·역수 iris 크기·비정상/고정 범위). iPhone11 Pro iOS27.0.1 / iPhone18 Pro Max iOS27.2 beta native fixture 각3PASS/0FAIL/0SKIP. 각 기기에서 1.4…16과 1.48…4 범위의 open/middle/closed iris 픽셀을 비교했으며 켜진 blade 픽셀은 `[3976,7072,7168]` / `[3976,6760,7168]`로 구멍이 닫힘을 확인했습니다. 패키지 정책 SHA가 같아 host 검증은 재사용했습니다.
- 제한: 위 native는 실제 기기에서 공용 SwiftUI 그림·텍스트·패널 크기를 렌더링하는 fixture입니다. ImageRenderer의 UIKit Slider는 placeholder로 그려져 실제 팝업/슬라이더 화면 근거로 사용하지 않습니다. 두 기기의 XCUITest는 `Timed out while enabling automation mode`로 초기화 실패해 조리개 버튼 검사 본문 실행0건입니다. 실제 터치·팝업 배치·지속적 물리 readback·인물/시네마틱 기능 수락을 통과 처리하지 않았으며 사용자가 아이폰18에서 확인하겠다고 응답했으며, 실제 확인 결과는 아직 받지 않았습니다.
- 사용자 확인 중 추가 readback: 아이폰18 Creator 실제 조리개 로그의 범위1.48…4.0, 요청4.0→실제4.0052376의 유효 completion 1건을 확인했습니다 (`manual18-aperture-observations.json`). 빠른 슬라이더 이동의 `sync_seconds=nan` callback은 적용 성공으로 합산하지 않았습니다. ±0.01 버튼/그림의 사용자 확인 결과는 아직 대기이며 physical f-number 동일값으로 통과 처리하지 않았습니다.
- 보존: 두 기기 r3 설치와 일반 앱 실행, 설정·mode profile semantic 변화0, 기존18 처리 큐 semantic 변화0(컨테이너 경로만 정규화). 정상 실행 초기18 `camera.launch.startPending`은 잠시true였다가false로 복귀했고 JSON 문자열3개의 key 순서 변경은 내용이 동일했습니다. 사용자 사진/영상·대기 원본을 삭제하지 않았습니다.
- 근거: `/private/tmp/SG2801-devlogs/APRDET1006/validation-result.json`, `final-preservation.json`, `commands.txt`, `source-build-r4.json`, `request-source-changes.json`, 각 기기의 `*-final-r3.xcresult`와 `*-native-images/manifest.json`, `host-policy-swiftpm.log`, `aperture-runtime-review.md`. 이번 요청 파일만 baseline과 대조한 patch도 같은 폴더에 보관했습니다. host XCTest 독립 실행 시도2회는 framework/discovery 방식 오류로 폐기 판정하고, 실제 SwiftPM 실행3건을 최종 근거로 사용했습니다.
- 실행: `swift test --package-path ShotGuideCameraKit --jobs 2 --disable-sandbox --filter ApertureControlScaleTests`; `python3 /private/tmp/SG2801-devlogs/APRDET1006/run-validation.py build r4`; `install.py r3 11` / `install.py r3 18`; `run-validation.py native 11 final-r3 r3` / `native 18 final-r3 r3`; `return-normal.py r3 final-r3`. 전체 literal argv와 UI 초기화 실패 명령은 artifact의 commands.txt를 따릅니다.

## RTPIPH1006 — 공식 하드웨어 PIP·HUD 실시간 저장 (2026-10-06)

- 결과: 공개 AVFoundation MultiCam 입력→Metal/Core Image 합성→VideoToolbox 하드웨어 인코더→압축 sample MOV 저장을 실제11/18에서 확인했습니다. 녹화 중 PIP와HUD를 함께 인코딩하며 종료 후 영상 전체를 다시 합성·인코딩하지 않습니다. 하드웨어 사용은 요청 플래그만이 아니라 실제 encoder readback으로 판정합니다. Apple 기본 Camera의17 계열 Dual Capture와 공개 API를 구분하고 기종명이 아닌 runtime 능력을 읽습니다. 근거: [Apple MultiCam PiP](https://developer.apple.com/documentation/avfoundation/avmulticampip-capturing-from-multiple-cameras), [VideoToolbox hardware requirement](https://developer.apple.com/documentation/videotoolbox/kvtvideoencoderspecification_requirehardwareacceleratedvideoencoder).
- 수정: production HUD의 지도 누락을 초기 MapLibre 준비와 map/telemetry 동시 게시로 연결했습니다. 실제11의 대기 PCM 미전달은 raw writer의accepted/queued 샘플을 같은 공통 epoch로 전달하여 해결했습니다. 실제18 4K의 첫 프레임 뒤side2 포화는 BGRA 추정 대신 실제 NV12 byte 예약을 callback→pair queue→pending pair까지 보존하는 입력 예산으로 고쳤습니다. 예산64–192MiB/side12 안전 한도를 유지하며 마지막 main frame은 lookahead 없는 종료 flush로 보존합니다. 압력이 예산을 넘거나 필수 효과/색/지도/레이아웃 계약이 불가능하면 원본을 보존하고 명확한 deferred 사유를 남깁니다.

| 최종r12 실제10초 hold | PIP·HUD 저장 | GPU/하드웨어 encoder | 합성·인코딩·Photos decode 프레임 | 종료→전체3개 Photos | 전체 saved-media validator |
|---|---|---|---:|---:|---|
| iPhone11 Pro FHD,1080×1920/약30fps | live completed | A13/true | 330/330/330 | 13.689초 | PASS,3개 모두검은 frame0 |
| iPhone18 Pro Max FHD,1920×1080/30fps | live completed | A20 Pro/true | 351/351/351 | 6.365초 | FAIL:후면 원본 첫검은 frame1. 합성본은0 |
| iPhone18 Pro Max4K,3840×2160/30fps | live completed | A20 Pro/true | 351/351/351 | 5.621초 | PASS,3개 모두검은 frame0 |

- 선택/적용: 모든 최종take는 HW only·HEVC·high·HDR off·Horizon/LUT off이며 입력 포맷 fallback0입니다. FHD target bitrate6,842,880bps,4K27,371,520bps를 유지했습니다. 이것은 encoder 설정률이며 정지 장면의 실제 VBR 파일 평균과 구분합니다. 원본2개+PIP/HUD1개가 Photos에 저장됐고 각 resource의 전체 AVAssetReader decode·오디오1·PTS 역행0·decoded/encoded output PTS 일치를 확인했습니다.11 FHD와18 4K는 전체 검사까지 통과했지만18 FHD의 원본 실패를 합성본 성공으로 덮지 않습니다. 원본11 각331frames/18 FHD352·353/18 4K각352이며 live 합성본은 공통 epoch 이후의330·351·351frames입니다.
- 비용/종료 지연: 입력 peak는11 56,064,960/64MiB·18 FHD37,376,640/188,650,752bytes·18 4K74,701,440/188,650,752bytes이고 finish 후 예약0입니다. steady 약30fps에서100ms 초과 도착 지연·owned copy failure·pressure drain0이며 최대 front/back callback은11 5.84/4.55ms·18 FHD2.77/1.19ms·18 4K3.76/4.28ms입니다. 선택된3마이크 ClearScene 최종 mix는5.975/2.115/2.161초, 압축 영상 passthrough mux는0.227/0.156/0.088초였습니다. live 영상 재인코딩 제거를 즉시0초 Photos 저장으로 표현하지 않습니다.18 4K probe는serious에서297.239초 시작 전 cooldown 뒤fair에서 실행됐으며 제품의noncritical 해상도/품질 축소가 아닙니다. 한 take씩의 관찰이며 일반적인 개선률/장시간 성능으로 확대하지 않습니다.
- 실제 저장 화면:11 PIP Photos 사본12,701,734bytes와18 사본12,989,630bytes를 정확한 크기로 복사해 host에서도HEVC330/351frames·오디오1을 확인했습니다. 각각4초 frame에서 양 카메라, PIP 사각형/원형, 날짜/지표, 하단 fade/위치 화살표·지도 attribution을 직접 확인했습니다. 실내 정지/어두운 근접 장면이며 밝은 움직임·실제 GPS 주행 도로·지도 방향 변경·전체 화면 화질 수락은 별도입니다.18 FHD 후면 첫 encoded frame의 limited-range YAVG17.001/YMAX19, 이후YAVG43 이상을 확인했으므로 이 실패를 단순한 빈 edit segment나 검사 오탐으로 재분류하지 않았습니다. 첫 source frame의 원인은 아직 미확정이며 임의 trim/검사 완화 없음.
- 회귀 검사: 최종r12 TEST BUILD SUCCEEDED21.448초·405source SHA drift0, 두 기기 각각6PASS/0FAIL/0SKIP, 총12PASS입니다. 실제 H264/HEVC8frame main/PIP 픽셀·마지막 프레임·늦은 retry 뒤 파일 보존, queued PCM/raw 공통 epoch, 실제4K planar 비대칭3frame 도착·finish 예약0, MapLibre validGPS snapshot/GPS waiting 전환, 지도 누락의 명확한 fallback 및 기존 realtime/bad synchronization 검사를 실행했습니다.11의4K3frame fixture는 실제4K 카메라 촬영 수락이 아닙니다. 호스트 pairing9+screen quality4, 총13PASS는r5–r12의 동일 정책/테스트 SHA로 재사용합니다. 관계없는 SwiftPM target의 실행0건은 이13건에 더하지 않습니다. native PCM proof는35200samples/RMS5641.159·audible start0.016646초로 기대1/60초와 맞습니다. compressed AAC packet의음수PTS-0.027354는 priming skip2112/MOV edit를 반영해야 하며 최초 host packet-only assertion은 거부하고 실제 audible timeline으로 재검증했습니다.
- 화면 캡처 대안: iOS27 공식 ScreenCaptureKit current-app picker/stream adapter와usage description을 추가했습니다([Apple 문서](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios)). Native crop 해상도/비율/SDR 색/FPS/whole-take coverage/선택 mic를 지키고 upscaling으로 성공을 만들지 않습니다.18 r11 FHD의강제 GPU preflight 실패에서는 native preview 크기가 선택 raster보다 작아`rasterBelowSelection`으로 screen 대안이 거부됐습니다. 원본2+deferred 합성1을8.309초에 저장했으나 그take의 전체 validator는검은 source로failed입니다. OS picker/SCStream 실제 성공은 미실행이며 성공으로 기록하지 않습니다. r12의변경은 GPU recorder/test뿐이고 screen adapter/surface/service/quality policy SHA가 같아 이 admission rejection만 재사용합니다. HDR/60fps/외부 오디오·effects/장시간·강제 종료/ScreenCaptureKit 성공의 새로운 수락은 없습니다.
- 이전 실패 보존:11 r9는 초기PCM/side4 포화로live0frames→deferred였고,18 r11 4K는side2 포화로rendered1/encoded0→deferred였습니다. r9·r11 FHD의검은 원본 실패와r5–r8/r10 compiler 오류를 artifact에 보존했습니다. 전체 요청에서9take/27개 시험Photos를 생성했으며 원본·사진·큐를 삭제하지 않았습니다. r12 일반 실행 복귀 뒤 두 기기prefs/mode 의미 변화0, 기존18 failed job0BDF…의container path 이외 의미 변화0을 확인했습니다. 새 Git/Release/TestFlight/심사 작업은 없으며 제출된1.0.2(14) Release와 다른 로컬 Debug 소스입니다. 미수락 기준이 있어temp ID를 남깁니다.

실행 명령은 아래와 [development-validation.md](docs/development-validation.md)의 RTPIPH1006에 기록합니다. build/install/native/실제take는 순차 실행했고 기존 검사의 before snapshot/xcresult를 덮어쓰지 않았습니다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'RealtimeVideoPairingPolicyTests|ScreenPiPQualityPolicyTests'
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/run-validation.py build r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/run-validation.py native 11 final-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/run-validation.py native 18 final-r12 r12
xcrun xcresulttool get test-results summary --path /private/tmp/SG2801-devlogs/RTPIPH1006/11-final-r12.xcresult --format json
xcrun xcresulttool get test-results summary --path /private/tmp/SG2801-devlogs/RTPIPH1006/18-final-r12.xcresult --format json
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py launch 18 final-4k-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py launch 11 final-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py launch 18 final-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/return-normal.py r12 final-r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/analyze-results.py
git diff --check
```

근거: `/private/tmp/SG2801-devlogs/RTPIPH1006/validation-result.json`·commands.txt·execution.jsonl·request-source-r12.patch·source-before/source-build-r12/source-after-r12.json·host-policy-source-reuse.json·host-policy-tests.log·11/18-final-r12.xcresult/summary/attachments·native-r12-media-readback.json·native-r12-audio-priming-correction.json·각r9/r11/r12 report/readback/resources·final-r12-normal-state-readback.json·final-r12-queue-preservation.json·visual-readback11-r12/pip-hud-frame-4s.jpg·visual-readback18-r12/pip-hud-frame-4s.jpg/rear-first-six-signalstats.txt 및 독립 읽기 전용 API/동기/소유권/화면 캡처/오디오/byte budget 리뷰입니다. 최초 resource copy에서10MB 이상을 생략한 목록은 장치 전체 decode가 없다는 의미가 아니며 최종FHD PIP 두 파일은 위 정확한 byte readback으로 추가 복사했습니다.18 4K 큰resource3개는 장치 전체 decode로 확인했습니다.

## MCPREV1006 — 두 카메라 녹화 중 미리보기 프레임 대기 제거 (2026-10-06)

- 결과: writer 초기화/append가 센서 콜백을 막던 경로를 센서별 owned-pixel FIFO로 분리했습니다. HW only 기본을 유지하고 SW+HW는 명시 선택으로 검사했습니다. 아래 수치는 같은 FHD30/HEVC/HDR off/high·no fallback의 **카메라 콜백/도착 간격**이며 실제 화면의 모든 표시 프레임을 증명하는 수치는 아닙니다.

| 기기·센서 | 최대 callback 이전→r4(ms) | 최대 도착 간격 이전→r4(ms) | 100ms 초과 이전→r4 |
|---|---:|---:|---:|
| iPhone11 Pro 전면 | 118.47→8.33 | 118.64→40.93 | 1→0 |
| iPhone11 Pro 후면 | 132.68→4.74 | 134.08→39.91 | 1→0 |
| iPhone18 Pro Max 전면 | 46.43→3.02 | 46.64→47.64 | 0→0 |
| iPhone18 Pro Max 후면 | 49.54→1.65 | 51.04→37.90 | 0→0 |

- 구현: MultiCameraModeRuntime 패키지에 `MultiCameraRecordingFrameQueue`를 추가했습니다. 카메라 소유 픽셀을 동일 포맷/크기·원래 timing/색·attachment로 앱 pool에 복사한 뒤 일반 preview를 즉시 보내고 raw writer/PIP/Horizon을 센서별 FIFO로 처리합니다. SW preview driver는 해당 owned marker의 이중 복사를 생략합니다. padding stride를 확인하고 pool의 재사용 attachment를 지웁니다. camera callbacks→FIFO drain→recorder admission 종료를 지켜 stop 직전 수락 프레임을 보존합니다. HDR/포맷/FPS/bitrate 설정이나 native late-frame 정책은 이 수정으로 낮추지 않았습니다.
- 버퍼/제한: 기본 pending12·pool24개 이하이고 physical memory 기반96–384MiB의 **센서별** 예산에서 실제 source 크기로 capacity를 제한합니다. 예산 전체를 선할당하지 않습니다. queue/pool 포화 시 preview를 먼저 보내고 FIFO sync drain을 사용해 수락 프레임을 조용히 버리지 않습니다. 이 예외 경로는 capture callback을 다시 대기시킬 수 있습니다. 실제 r4 take 모두 copy failure0·pressure drain0·stop 후 pending0·maximum pending1–4였습니다. 무한 인코더 부하에서도 무조건 끊김0이라는 통과로 확대하지 않습니다.
- 검사: 실제 iPhone11 Pro/iOS27.0.1과 iPhone18 Pro Max/iOS27.2 beta 각각3PASS/0FAIL/0SKIP, 총6PASS입니다. blocked writer 중 preview 신속 전달/카메라 픽셀 독립 소유, 포화 시 순서·stop drain,8/10-bit 포맷·색·timing/attachment 보존을 확인했습니다. r3 native11은 exit0이었으나 새 파일이 PBX Sources에 없어 **0건 실행**됐습니다. 해당 결과를 거부하고 등록 후r4 xcresult summary의 actual total3/기기까지 확인했습니다. 이전 사용자 안내의0건 통과 오판도 정정했습니다.
- 실제 녹화: r4 각10초 hold의6take/18Photos(11 HW/SW,18 HW/SW/4K30/4K60요청)를 수행했습니다. FHD30 HW/SW 및18 4K30 입력은 약30fps·100ms 초과 도착 지연0·high/format fallback0입니다.18 4K30 최대 callback은 front3.83/back9.30ms·도착 간격39.14/38.66ms이며 thermal fair였습니다. SW steady(첫 실제 센서 frame+1초→stop 요청 전 마지막 cadence sample)의 GPU completion은11 front/back29.97/28.95fps·18 30.01/29.37fps, 입력 age 최대31.3/29.1ms·21.4/16.2ms, completion age48.6/31.8ms·50.8/63.5ms, command error/drawable nil/steady render failure0입니다. GPU completion과 실제 화면 presentation은 구분합니다.
- 저장 수락 제한: 원본2+PIP/HUD1이 매번 Photos에 생성되고 resource 전체 decode·audio track1·PTS 역행0·실제 약30fps를 읽었습니다. 그러나11 후면 및18 전면 등의 실제 검은 frame 때문에 **모든 full media probe는failed**입니다. baseline2take/6Photos와중간r3 1take/3Photos에도 같은 어두운 source 현상이 있어 총9take/27Photos를 보존했습니다.4초 추출 frame을 직접 확인했으며11 rear/18 front·rear 장면은 매우 어두웠습니다. 촬영 환경/렌즈 가림을 원인으로 단정하거나 validator 기대치를 낮추지 않았습니다. 밝고 움직이는 scene의 화면·전체 화질 수락 질문을 유지합니다.
- 품질/실시간 범위: 실제 encoding plan은 FHD 각6,842,880bps·4K 각27,371,520bps, constrained=false/aggregate limit none입니다. 복사 가능한 FHD 원본의 ffprobe는HEVC/BT.709/AAC·실제 약6.5–6.9Mbps를 확인했습니다.18 4K60요청은 front/back input max30·format fallback으로 적용/실제30fps였으므로 **60fps 수락에서 제외**했습니다. 새 프레임 큐가 이 fallback을 도입한 것은 아니며 선택 포맷 정책을 변경하지 않았습니다. realtime PIP 시작 시dashboard map snapshot unavailable로 deferred PIP/HUD 합성이 수행됐으므로 실시간 PIP/HUD 부하 검증으로 보고하지 않습니다. SW 시작/stop 주변 source stall과 Horizon enabled의 새 실기기 수락은 별도입니다.
- 빌드/보존: r4 TEST BUILD SUCCEEDED5.837초·399source SHA drift0. 이전 WIP의 다른 source hash는 유지하고 이번6수정/2신규 파일만 바뀌었습니다. 두 기기 r4 설치·일반 실행 복귀 후 prefs/mode JSON 의미 변화0, 기존18 failed job `0BDFBF52-DF4D-4A57-A317-1CCE74941607`은 container URL 정규화 외 변화0입니다. 원본/Photos/기존 큐·설정을 삭제하거나 과거 설정으로 복원하지 않았습니다. simulator/Git/배포 mutation은 없습니다. 밝은 scene/사용자 실제 화면 gate가 남아 temp ID는 유지합니다.

실행 명령(고정 DD/jobs4, Xcode·설치·촬영 직렬; 실제 argv/실패는 commands.txt·execution.jsonl):

```sh
python3 /private/tmp/SG2801-devlogs/MCPREV1006/run-validation.py build r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/run-validation.py native 11 final-r4 r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/run-validation.py native 18 final-r4 r4
xcrun xcresulttool get test-results summary --path /private/tmp/SG2801-devlogs/MCPREV1006/11-final-r4.xcresult --format json
xcrun xcresulttool get test-results summary --path /private/tmp/SG2801-devlogs/MCPREV1006/18-final-r4.xcresult --format json
python3 /private/tmp/SG2801-devlogs/MCPREV1006/run-actual-series.py 11 final-hw-r4 final-sw-r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/run-actual-series.py 18 final-hw-r4 final-sw-r4 final-4k-hw-r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/record-preview.py launch 18 final-4k60-hw-r4 r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/record-preview.py read 18 final-4k60-hw-r4 r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/return-normal.py r4 final-r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/analyze-results.py
git diff --check
```

- 산출물·근거: [validation-result.json](/private/tmp/SG2801-devlogs/MCPREV1006/validation-result.json), [commands.txt](/private/tmp/SG2801-devlogs/MCPREV1006/commands.txt), [recorder-readonly-review.md](/private/tmp/SG2801-devlogs/MCPREV1006/recorder-readonly-review.md), source-before/source-build-r4.json·build/native logs·11/18-final-r4.xcresult/summary.json·baseline/final reports/readback·normal-state/queue-preservation·frame-4s.jpg/ffprobe.json. Apple의 [TN2445](https://developer.apple.com/library/archive/technotes/tn2445/_index.html)는 느린 callback/카메라 buffer 장기 보유가 preview를 포함한 다른 output을 막을 수 있어 앱 소유 복사를 권장합니다. 우리 측 원인은 source 의존 관계와 실제 callback 측정으로 좁혔으며 TN 자체를 실기기 성공 증거로 쓰지 않습니다.

## SHUSIL1006 / PORTEN1006 — 사진 셔터음 비교와 인물 상태 영어 표시 (2026-10-06)

- 결과: 일반 Photo와 Portrait는 같은 native 셔터·같은 요청별 무음 지원 확인을 사용합니다. High-key Mono는 native 촬영 뒤의 효과 처리이며 별도의 무음 flag를 켜지 않습니다. 누락된 일반 사진 설정 호출은 발견하지 않았습니다. 현재 두 실기기의 configured output과 실제 Photo/Natural Portrait/High-key Mono 요청 모두 supported=false/enabled=false였습니다. **현재 기기에서 일반 사진 무음 성공은 아닙니다.** 사용자가 들은 인물사진의 무음 차이는 청취/당시 Live Photo 상태가 없어 원인을 확정하지 않았습니다.
- 구현: 기존 지원 시 무음 자동 적용은 유지하며 무음 미지원에 강제로true를 넣지 않습니다. 최대 해상도·코덱·quality·깊이/RAW/Live Photo와 저장 경로를 바꾸지 않았습니다. SHUSIL1006으로 실제 요청의 supported/enabled·Live Photo 요청/활성·인물 조명·native 요청 크기/quality를 CaptureResult에 기록하고 동일 촬영 진단에 위치/Live Photo/조명을 추가했습니다. 무음 차이를 조사하기 위한 값이며 소리를 측정한 값이 아닙니다.
- PORTEN1006: `Portrait · effects ready`의 한국어 값 한 줄을 기존 영어와 같은 `Portrait · effects ready`로 변경했습니다. xcstrings는 부분 텍스트 편집했으며 오류/피사체 탐색 상태와 다른 한국어 문구는 유지했습니다. 최종 compiled ko.lproj/Localizable.strings와 두 실기기의 실제 앱 Korean Bundle 조회가 영어 값을 반환합니다. CameraPreview의 하단 UILabel은 그 동일한 key를 사용합니다. 실제 사람을 인식해 ready 배지가 나타난 화면의 PNG/주관적 화면 수락을 새로 검사한 것은 아닙니다.
- 실제 촬영: iPhone11 Pro/iOS27.0.1과 iPhone18 Pro Max/iOS27.2 beta 각각 전면 Photo·Portrait Natural·Portrait High-key Mono native3셔터. 요청/실제4032×3024 HEIF·quality3, configured session_running=true, Live Photo 요청/활성=false, suppression supported/enabled=false를 확인했습니다. 원본 전체 decode/픽셀 정보는 attachment에 기록했습니다. 이 비교는 실제 native 셔터 이후의 portrait 렌더링을 defersPortraitEffects로 넘기고 saveToPhotos=false를 사용합니다. 새 Photos0·삭제0이며 High-key 효과의 최종 저장 화질/실제 무음 청취를 통과 처리하지 않습니다.
- 검사·재사용: 두 기기 각각3PASS/0FAIL/0SKIP(위 configured native 비교+한국어 상태 리소스, 기존 HEIF/JPEG 무음 안전 설정과 미지원 재사용 설정 해제). 후면 최대 Photo는 native 설정/공통 helper/Photos writer가 그대로인 PHFAST1006 r6의 기기당5실촬영/정확한 Photos readback을 영향 분석 후 재사용했습니다.11 4032×3024/18 8064×6048 모두 지원값false였으며 이번 source-before3파일이 그 유효한 manifest와 일치합니다. 언어 리소스와 진단 metadata만 추가했고 새 저해상도 preview 사진 경로를 만들지 않았습니다.
- 빌드·보존: r1 TEST BUILD SUCCEEDED18.835초·397source SHA drift0, 두 기기 설치 후 일반 실행 복귀. 시험 후 prefs/mode JSON 의미 변화0, 정상 실행4초 시점18 startup flag만 일시true였고 settled에서는 양쪽false/전체 의미 차이0입니다. 기존18 failed job `0BDFBF52-DF4D-4A57-A317-1CCE74941607`은 컨테이너 경로 정규화 외 차이0입니다. 원본·앨범·옛 큐·설정·승인 WIP를 보존했습니다. simulator/Git/TestFlight/심사 작업은 없습니다.
- 근거·제한: 읽기 전용 독립 리뷰로 두 모드 공통 경로/후처리 위치를 확인했습니다. SDK와 Apple 문서는 지원=false일 때 무음true 요청에 NSInvalidArgumentException이 발생한다고 명시합니다. 따라서 강제 요청으로 촬영 crash를 만들지 않습니다. Live Photo의 별도 시스템 셔터 처리 가능성은 당시 설정을 모르는 가설이며 무음용으로 자동 활성화하거나 최대 사진/인물 효과 조건을 바꾸지 않았습니다. 영어 문구 변경은 기록을 남겨 완료하고, 무음 미지원/차이 원인 관찰은 SHUSIL1006·기존 SHMUTE1005에 남깁니다.

실행 명령(고정 DD/jobs4·실기기 순차; 전체 명령은 commands.txt):

```sh
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/run-validation.py build r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/install.py r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/run-validation.py native 11 final-r1 r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/read-results.py 11 final-r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/run-validation.py native 18 final-r1 r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/read-results.py 18 final-r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/return-normal.py r1 final-r1
git diff --check
```

- 산출물: [validation-result.json](/private/tmp/SG2801-devlogs/SHUSIL1006/validation-result.json), [commands.txt](/private/tmp/SG2801-devlogs/SHUSIL1006/commands.txt), source-before/·source-build-r1.json·request.diff·build-r1.log,11/18-final-r1.xcresult·summary.json·attachments/manifest.json·shutter-readback.json, photo-evidence-reuse.json·shutter-path-review.md·sdk-shutter-contract.txt·Apple API .md 사본, final-r1-normal-state-readback.json·final-r1-normal-settled-preservation.json·final-r1-queue-preservation.json은 `/private/tmp/SG2801-devlogs/SHUSIL1006/`에 있습니다. 공식 [지원값 문서](https://developer.apple.com/documentation/avfoundation/avcapturephotooutput/isshuttersoundsuppressionsupported)와 [요청 설정 문서](https://developer.apple.com/documentation/avfoundation/avcapturephotosettings/isshuttersoundsuppressionenabled)를 확인했습니다. web의 text/markdown 미지원은 공식 .md 직접 읽기로 보완했으며 API 내용을 임의로 추정하지 않았습니다.

## PHFAST1006 — 최대 해상도·고화질 사진 저장 최적화 (2026-10-06)

- 결과: 선택 최대 해상도·HEIF·`.quality`를 유지하고 메타정보 추가의 중복 재압축, Photos용 전체 파일 재복사, 원본/처리본의 별도 저장 트랜잭션을 줄였습니다. 실제 최대 사진은 iPhone11 Pro 4032×3024, iPhone18 Pro Max 8064×6048이며 최종 각5회 모두 요청 최대 크기로 전달됐습니다. 두 기기에 최종 로컬 개발 앱을 설치하고 일반 실행으로 복귀했습니다.
- 확정 원인·구조: 종전 `CGImageDestinationAddImageFromSource`+Finalize 메타정보 저장은 native HEIF 픽셀을 재인코딩했습니다. 기존 `CameraMediaProcessing.EncodedPhotoMetadataWriter`로 완전한 메타정보를 복제한 뒤 `CGImageDestinationCopyImageSource`를 사용하며 이미 인코딩된 카메라 원본을 재활용합니다. RAW는 기존 원본을 유지하고 안전한 lossless 복사가 불가능한 형식/메타정보는 기존 writer로 돌아갑니다. 기존 패키지 모듈을 사용하며 외부 의존성을 추가하지 않았습니다. 앱은 AVFoundation·Photos·원본 보관 journal을 계속 담당합니다.
- 저장·복구: durable 파일 URL을 Photos에 전달해 파일→전체 Data 재복사를 없앴습니다(`shouldMoveFile=false`). 원본+처리본은 서로 다른 Photos asset으로 한 트랜잭션에 저장하며, 실패하면 같은 journal ID로 개별 저장을 재시도합니다. 정확한 Photos ID 확인 뒤에만 own journal/payload를 정리합니다. actor 재진입에도 import를 직렬화하고 최근 성공 ID를 FIFO256 범위에서 기억해 동시 재시도가 같은 asset을 재사용합니다. 배치 실패 시 두 파일 보존·유효 원본 개별 저장·실패 파일 보관/복구·동시 replay 중복0을 두 실기기에서 검사했습니다.
- 측정: baseline r0와 최종 r6 각각 기기당 실제 셔터5회(최대 4:3 3회, 16:9 2회). 아래는 **메타정보 추가 시작→필요한 모든 Photos asset 저장/ID 확인**의 평균입니다. 센서 촬영·선택 렌더링/크롭 시간은 이 구간에 포함하지 않습니다. 같은 최대 크기/품질/코덱/저장 정책을 사용했지만 장면·압축 크기·네이티브 노출/합성 시간은 통제되지 않았습니다.

| 기기·출력 | 이전 저장 구간 | 최종 저장 구간 | 감소 |
|---|---:|---:|---:|
| iPhone11 Pro 최대 4:3 | 0.455초 | 0.263초 | 42.2% |
| iPhone11 Pro 16:9 + 최대 원본 | 0.627초 | 0.239초 | 61.9% |
| iPhone18 Pro Max 최대 4:3 | 0.534초 | 0.353초 | 33.9% |
| iPhone18 Pro Max 16:9 + 최대 원본 | 0.754초 | 0.380초 | 49.5% |

- 전체 셔터→Photos 관찰 평균은11 최대4:3 1.683→0.847초/16:9 1.969→1.048초,18 최대4:3 3.225→2.969초/16:9 3.639→3.150초입니다. 센서 시간과 장면이 달라 전체 감소를 저장 코드 단독 효과로 주장하지 않습니다.18 최종 native 촬영은 약2.38~2.97초로48MP 고화질 센서 처리 시간이 남습니다. 메타정보 추가만의 평균은11 최대4:3 184.360→44.641ms,18 199.191→101.820ms입니다. 소프트웨어 재압축을 제거한 경로이며 코어 수 증가/새 GPU 권한/품질 축소에 따른 수치가 아닙니다.
- 화질·실제 저장본: 최종 기기당 최대4:3 3Photos·16:9 원본/처리본4Photos를 정확한 신규 ID로 읽었습니다. 최대4:3 native→최종의 decoded pixel SHA256, 16:9 최대 원본의 native→Photos pixel SHA256, 최종 encoded payload→Photos resource SHA256이 모두 일치합니다. 전체 HEIF decode·크기·코덱·방향·색공간/비트 깊이·TIFF/EXIF 카메라/시각/comment·GPS UTC 날짜/시각/좌표·asset 생성 시각/위치를 확인했습니다. GPS는 합성 location fixture이며 실제 이동 시험이 아닙니다. recovery fixture2Photos도 기기당 보관하므로 최종 수락 asset은 총18개이며 baseline/중간/실패 Photos도 삭제하지 않았습니다.
- 검사·빌드: host `EncodedPhotoMetadataWriterTests` 4PASS/0FAIL(HEIF/JPEG DisplayP3 픽셀·방향·카메라 메타정보, UTC GPS, 실제 disparity/auxiliary XMP 보존, Unicode comment fallback). 최종 r6 두 실기기 각각3PASS/0FAIL/0SKIP(최대 셔터/Photos, 배치 실패/동시 replay, JPEG 메타정보/RAW 불변). TEST BUILD SUCCEEDED 9.151초·397개 Swift/pbxproj/xcstrings SHA drift0·`git diff --check` 통과입니다. 호스트 검사는 실제 인물/Live Photo/LUT/Horizon/RAW/멀티포토 최대 성능을 새로 수락한 것이 아닙니다.
- 리뷰·수정 근거: 독립 read-only 리뷰의 actor 재진입과 auxiliary metadata 누락 우려를 gate+exact-ID cache·auxiliary XMP readback으로 보완했습니다. native EXIF의 Brightness/Aperture/ShutterSpeed/FNumber 유리수 표현만 절대1e-7 허용하고 업데이트한 값/나머지 필드는 엄격 비교합니다. 해당 정밀도 차이를 픽셀 변형 허용으로 사용하지 않으며 최종 실제 픽셀은 동일합니다. r1 unlinked module/r2 ambiguous type 빌드 실패, r3/r4a 픽셀/중복 replay 실패, host r4 auxiliary 객체 identity 오판,18 r5 EXIF 유리수 fallback 실패는 최종 통과와 구분하여 보존합니다. 최종 r6 native 메타정보 fallback은0회입니다.
- 별도 관찰 `PHMAXA1006`:18 r5의 최초 cold 셔터 한 번은48MP를 요청했으나 native가12MP를 전달했습니다. source와 Photos 크기는 같고 앱 resize는 없었습니다. 그 결과는48MP 성능 통과에 포함하지 않았습니다. 최종 r6 fixture는 세션 초기화 뒤1초 안정화(측정 구간 밖)를 두고 실제48MP 전달을 강제해5회 모두 통과했습니다. 즉시 cold 셔터의 항상48MP 전달 보장은 별도 미해결로 temp에 남깁니다.
- 보존: 최신 직전 snapshot 대비 시험 후 두 기기의 prefs/mode JSON 의미 변화0. 일반 실행4초 시점11의 `camera.launch.startPending`만false→true였고, 이후 settled readback에서false·전체 의미 변화0을 확인했습니다(세 Data 설정의 JSON 순서 차이는 raw bytes 비교와 구분).18 일반 실행 후도 변화0입니다. 기존18 failed job `0BDFBF52-DF4D-4A57-A317-1CCE74941607`은 컨테이너 UUID 경로 정규화 외 의미 변화0입니다. 기존 사용자 설정/앨범/실패 큐/WIP를 덮어쓰지 않았으며 simulator·Git·TestFlight·심사 변경은 없습니다. 로컬 Debug14와 기존 배포/심사 Release14 archive는 별도입니다.

실행 명령(고정 DerivedData·jobs4·실기기 순차; 전체 명령은 commands.txt):

```sh
swift test --package-path Packages/CameraQualityKit --jobs 4 --filter EncodedPhotoMetadataWriterTests
python3 /private/tmp/SG2801-devlogs/PHFAST1006/run-validation.py build r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/install.py r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/run-validation.py native 18 final-r6 r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/read-results.py 18 final-r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/run-validation.py native 11 final-r6 r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/read-results.py 11 final-r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/return-normal.py r6 final-r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/analyze-results.py r6
git diff --check
```

- 산출물: [validation-result.json](/private/tmp/SG2801-devlogs/PHFAST1006/validation-result.json), [commands.txt](/private/tmp/SG2801-devlogs/PHFAST1006/commands.txt), source-build-r6.json/build-r6.log/host-r6.log,11/18-baseline.xcresult·11/18-final-r6.xcresult·summary.json·attachments/manifest.json, baseline/final-r6 measurements/phase-measurements/diagnostics, final-r6-normal-state-readback.json·final-r6-normal-settled-preservation.json·final-r6-queue-preservation.json, final-review.md·review-gate-resolution.md·review-final-resolution.md와 실패 native probe는 `/private/tmp/SG2801-devlogs/PHFAST1006/`에 있습니다. 동일 xcresult의 summary/export는 순차 수행했고 report 스크립트의 Path 괄호 오류는11 완료 snapshot을 보존하여 이어 실행했습니다. 완료한PHFAST1006만 temp에서 제거합니다.

## CRTPOS1006 — 프롬프터 겹치기·별도 영역 선택과 디밍 (2026-10-06)

- 결과: Creator의 Prompt 왼쪽에44pt 배치 버튼을 추가했습니다. 겹치기는 영상 위에 프롬프터를 표시하고 배경에만0~100% 검정 디밍을 적용합니다(기본50%). 별도 영역은 카메라와 reader를 자동 분할하고 디밍을 비활성화합니다. 별도로 전환해도 선택한 디밍값은 보관되며 겹치기로 돌아오면 복원됩니다. 표시 설정의 segmented 선택도 같은 상태를 사용하고 녹화/카운트다운에는 배치 변경을 막습니다.
- 구조: 기존 CameraUI의 `CreatorPromptPresentation`에 raw 선택·옛 싱글overlay/듀얼independent 기본값·geometry/색 alpha 판단을 분리했습니다. 앱은 AppStorage 저장·실제 화면 조립을 담당합니다. NoPreferencePersistence에서는 새 선택/디밍을 메모리 override로 격리합니다. 기존 촬영/저장 경로·대본·읽기 cursor는 이 요청의 변경 대상이 아닙니다.
- 최종 검증: host 정책3PASS/0FAIL(기본값 호환·선택 유지·alpha 경계·keyboard/가로세로 영역 분할). 최종r11 두 실기기 각각 실제 UI1PASS/0FAIL/0SKIP, 화면 각8장/총16장입니다. 실제 배치 버튼44pt·터치, 싱글 visible preview/reader 비중첩, 싱글→두 카메라 실제 메뉴 선택, 별도에서 디밍 비활성화,100%→별도(값 유지)→겹치기(활성/값 복원)를 검사했습니다. UI1건 안에 두 센서 레이아웃이 포함되며16장을16개 테스트로 세지 않습니다.
- 조건·실제 화면: 최종 UI는 명시FHD1920×1080/30fps·HDR/HUD/horizon/enhanced mic off·NoPreferencePersistence입니다.11 진단에서 요청/적용FHD30와 양쪽FHD30 session 성공을 확인했습니다.18도 실제 두 센서 미리보기·FHD30 표시와 UI 조작을 확인했습니다.18 최신 전체 진단 복사는 CoreDevice7000/socket closed로 실패하여 부분 파일을 근거에서 제외했습니다. 추가r9의18 자동4K30 UI1PASS는 유효하지만 최종FHD fixture나 실제60fps/녹화 수락을 대신하지 않습니다. earlier18 six capture의 pose 주입과 host orientation 검사는 실제 손 회전 수락과 구분합니다.
- 빌드·재사용: finalr11 TEST BUILD SUCCEEDED29.138초·395source SHA drift0·두 기기 설치 성공. 정책/host test는r1 이후 hash가 같아3PASS를 재사용했고 최종 UI는 두 기기에서 새로 실행했습니다. 로컬Debug1.0.2(14)는 이미 제출된Release14 archive와 다릅니다.
- 보존:11 초기 snapshot→검사 후→일반 앱 복귀의 prefs/mode JSON 의미 변화0.18은 작업 시작00:18 snapshot 대비15preferences/2mode JSON top-level 차이가 있고 중간 일반 세션의 여러 모드 변경 로그를 확인했습니다. 이전 값을 덮어쓰지 않고 최신 snapshot 직전→r11 UI 후→일반 실행 후 차이0을 새로 확인했습니다. 모든 과거 비교도 artifact에 보존했습니다. 기존18 job `0BDFBF52-DF4D-4A57-A317-1CCE74941607`은 컨테이너 UUID 경로(key/value) rebase 외 계획/오류/체크포인트/Photos IDs 변화0입니다. 이 UI workflow는 셔터를 누르거나 Photos를 생성·삭제하지 않았습니다. 두 기기는 no-args 일반 실행으로 복귀했습니다.
- 수정·실패 구분:11 미러링의 카메라 제한/좌표 입력 실패와 잠금 인증/body0는 UI 통과가 아닙니다. 실제17pt 버튼은 contentShape로, clipped native preview의 full-canvas AX bounds는 Creator clipped parent 그룹으로 수정했습니다. r4 unsupported SwiftUI accessibilityFrame 빌드 실패와 cached r3 설치는 최종 근거에서 제외합니다. lazy Form의 offscreen opacity row assertion만 제거하고 실제 보이는 디밍 검사를 유지했습니다. 이 프로젝트 Debug에는 DEBUG 대신 SHOTGUIDE_RECORDING_ACCEPTANCE가 있어r8/r9 fixture 초기화가 제외됐던 점을 compiler 로그로 확정했으며, 기존 Debug-only acceptance 조건+NoPreferencePersistence+명시 field guard로 고쳤습니다. global automatic sentinel은 raw로 보존하고 FPS 인자 읽기는 double 변환을 사용합니다. 일반 실행/Release 포맷은 변경하지 않습니다.
- 별도 미해결 `CRTMCH1006`:11 자동 최대 듀얼은4K30 pair preflight0.540812로 허용돼도 출력 추가 뒤 committed cost1.1911111로 시작 실패·Photo fallback합니다(r6/r7/r9). 기존 HUDSAV 관찰과 같은 한도이며 FHD30 UI 통과를 이 문제의 해결로 쓰지 않습니다. 선택 포맷/품질을 보존하는 전체 graph 비용 조사와 일반 Auto 녹화/Photos 검증을 temp/pending에 남겼습니다. 녹화/카운트다운 disabled guard는 소스 검토이며 이번 UI 요청에서 녹화·실제 손 회전·Photos 저장/오디오 품질을 새로 통과 처리하지 않습니다.

실행 명령(고정 DerivedData·한 번에 한 Xcode 작업; 상세 명령은 artifact의 commands.txt):

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter CreatorPromptPresentationTests
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/run-validation.py build r11
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/install.py r11
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/run-validation.py native 11 ui-final-r11 r11
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/return-normal.py r11
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/run-validation.py native 18 ui-final-r11 r11
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/finish-preservation.py
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/analyze-results.py
```

- 산출물: [validation-result.json](/private/tmp/SG2801-devlogs/CRTPOS1006/validation-result.json), [commands.txt](/private/tmp/SG2801-devlogs/CRTPOS1006/commands.txt), source-build-r11.json/build-r11.log,11/18-ui-final-r11.xcresult·summary.json, ui11/18-r11-attachments/manifest.json과16 PNG, validation-reuse-r11.json, review-resolution.json, visual-review.json, failure-history.json, normal-state-readback.json, preservation18-fresh-ui-r11.json, queue-preservation-readback.json, ui11-r9/r11-diagnostic-evidence.json 및 settings18-intervening-events.json은 `/private/tmp/SG2801-devlogs/CRTPOS1006/`에 있습니다.11 xcresult 동시 read/export의 초기 DB 변환 충돌은 순차 export로 회복했고 실패 로그도 보존했습니다. simulator/Git/TestFlight/AppReview 작업은 없으며 완료한CRTPOS1006만 temp에서 제거합니다.

## CRTSAV1005 — Creator 싱글 녹화 종료→앨범 저장 지연 수정 (2026-10-05~06)

- 결과: 카메라 한 대+대본인 Creator에서 새로 생성하는 자동 denoise 파생본을 제외했습니다. native ISP 원본과 선택한 LUT/지역 LUT·조리개·HUD·AirPods 처리 계획은 유지하며, 이미 저장된 job의 denoise 계획은 바꾸지 않습니다. 일반 Video·Creator Dual의 저장 정책도 유지합니다. 새 순수 판단은 기존 CameraModesKit의 `SingleCameraVideoSavePolicy`에 두었습니다.
- 확정 원인: 단일 Creator도 종료 뒤 temporal video denoise→ClearScene 오디오 처리·mux→Photos 추가 저장을 수행했습니다. 동일 FHD30·4:3 baseline에서 일반 Video/Creator는11 3.783/3.445초,18 1.485/1.531초로 native 카메라 경로 자체의 차이는 재현되지 않았습니다. 사용 중인18 Creator 설정은4K60·4:3으로 일반 Video 설정30fps와 달랐습니다. 구도 변환 exporter가 선택HEVC도 H.264로 바꾸는 문제는 HEVCHighestQuality로 고쳤고 ProRes422 입력은 SDK의 AppleProRes422LPCM을 선택합니다. 선택4:3 구도를 만드는 필요한 export는 유지합니다.
- 측정 조건: 실제 mounted controller, 후면 한 센서·HEVC/SDR·FHD1920×1080/30fps·4:3·3초, Horizon/LUT/aperture/HUD/enhanced microphone off. 종료 요청→선택 출력 전체가 Photos에 저장된 시각을 측정합니다. 기기별 baseline1회와 최종2회이며 장시간/주관적 화질 수락으로 확장하지 않습니다.

| 기기 | 변경 전 저장 완료 | 최종2회 저장 완료 | 최종 평균 | 감소 |
|---|---:|---:|---:|---:|
| iPhone11 Pro / iOS27.0.1 | 3.445초 | 2.104 / 1.656초 | 1.880초 | 45.4% |
| iPhone18 Pro Max / iOS27.2 beta | 1.531초 | 0.870 / 0.803초 | 0.836초 | 45.4% |

- 최종 저장본: r7 Creator 각2회/총4Photos, r7 Video 각2회/총8Photos. FHD4:3 출력1080×1440 HEVC·실제30fps·오디오 트랙·길이·전체 영상/오디오 decode·검은 프레임0·선행 공백0·PTS regression0 확인. Creator4개는 native staging 파일과 Photos original resource SHA256도 동일합니다. 일반 Video의 자동 denoise는2회씩 실행됩니다. 선택 `shotguide-teal_punch` LUT는 변경 없는r4의 두 기기 각2회/원본+LUT 총8Photos를 재사용했으며, 네 쌍의 픽셀 차이와 별도 Photos ID를 확인했습니다. 수락된 출력은20개, baseline/중간/실패 원본까지 이번 요청의 기록된 Photos52개는 보존·삭제0입니다.
- 검사: host 저장 정책2PASS. r4 기기 native각2PASS/0FAIL/0SKIP: H264 SDR·HEVC SDR·HEVC Main10 HLG crop의 codec/FPS/transfer-function/바른 방향과 선택 효과·옛 journal roundtrip. r4→r7은 서비스의 센서/encoder/actualFPS 진단과 Debug opt-in benchmark의 idleTimer 수명만 다르고 policy/controller/crop/processor/test hash가 같아 native·LUT 검사를 영향 분석으로 재사용합니다. r7은 두 기기 실제 Creator/Video 녹화로 새로 검증했습니다. ProRes preset은 SDK 확인/컴파일만 했고 실촬영 수락은 아닙니다. AirPods/조리개/HUD는 계획 보존 검사이며 이번 요청에서 새 실촬영하지 않았습니다.
- 최종 빌드·상태: `final-r7` TEST BUILD SUCCEEDED38.693초, 소스393 SHA drift0, 두 기기 설치 후 일반 앱 실행 복귀. prefs와 mode-settings JSON의 시험 전/녹화 후/정상 실행 후 의미 변화0. 기존18 job `0BDFBF52-DF4D-4A57-A317-1CCE74941607`은 이전 MPFAST readback과 컨테이너 경로 rebase 외 계획/Photos 식별자/오류/체크포인트 동일합니다. 독립 리뷰의 ProRes codec 우려는 preset 분기로 보완했습니다. source14 Debug는 기존 TestFlight/심사14 Release archive와 다릅니다.
- 별도 미해결 `CRTFPS1006`:18 native4K60/10초에서 baseline55.06fps, r4 crop56.82/29.995fps, crop 없는16:9도55.74/29.995fps입니다. r5 sensor min/max60·autoFPS false·lowLightBoost false·encoder expected60이어도 actual53.48/29.995였습니다. 설정값60을 실제cadence 통과로 쓰지 않으며4K60의13.124→평균5.394초를 속도 개선 통과에 포함하지 않습니다. 시험한 노출 상한 후보도52.77fps여서 제거했고 최종r7에 해당 제약은 없습니다. 원인/60fps 수락은 temp와 pending-validation에 남겼습니다.
- 실패 근거 보존: r1 Debug/r2 async XCTest 컴파일, r3 HDR fixture 입력·SDR tag 검사 실패는 수정 뒤 통과한 검사와 구분합니다. r5 초기 probe의 native-only 기대 개수 오류와 r6b 두 번째 시작 중 background cancellation은 성공으로 쓰지 않습니다.11 r7 Video 최초 CoreDevice10004는 새 probe 생성 전 실패였고 no-process/마지막 Creator terminal readback 뒤 r7b가 완료됐습니다. 부분/큰 CoreDevice 복사 파일은 host decode 근거에서 제외합니다. simulator·Git·TestFlight·심사 작업은 이번 요청에 없습니다.
- 실행 명령: `python3 /private/tmp/SG2801-devlogs/CRTSAV1005/run-validation.py build final-r7`; `run-validation.py native 11 final-r4 final-r4` / `native 18 final-r4 final-r4`의 native 증거를 재사용했습니다. 실제 녹화는 `run-recording.py 11 creator final-creator-r7 final-r7`,18 동일, Video는11 `video final-video-r7b final-r7`,18 `video final-video-r7 final-r7`. `read-recording.py`, `inspect-media.py`, `compare-native-photos.py`와 `return-normal.py final-r7 final-video-r7 final-video-r7b` 및 `analyze-results.py`로 판정했습니다. 정확한 전체 명령은 [commands.txt](/private/tmp/SG2801-devlogs/CRTSAV1005/commands.txt).
- 산출물: [validation-result.json](/private/tmp/SG2801-devlogs/CRTSAV1005/validation-result.json), `source-build-final-r7.json`, `build-final-r7.log`, `11-final-r4.xcresult`/`18-final-r4.xcresult`, `validation-reuse-r7.json`, `recording11/18-final-creator-r7-report.json`, `media*-final-creator-r7.json`, `*-native-photos-identity.json`, `stages*.json`, `selected-lut-pixel-readback.json`, `normal-state-readback.json`, `queue-preservation-readback.json`, `high-fps-observations.json`, `review-resolution.json`은 `/private/tmp/SG2801-devlogs/CRTSAV1005/`에 있습니다.

## MPFAST1005 — 멀티포토 세 센서 촬영 시차·속도 개선 (2026-10-05)

- 수정: native 사진 요청을 한 묶음으로 제출하고 사진용 입력의 최대 스트림 예약을 기존 MultiPhoto preview와 같은15fps로 지정했습니다. 영상 녹화 FPS/사진 해상도 축소가 아니며 native 크기·`.balanced`·codec·전체 role을 유지합니다. committed cost≤1·취소 gate·delegate 종료/배수는 유지합니다. 예산을 넘는 그룹은3→2+1→개별로 나누고 exact-key/FIFO16 cache를 재사용합니다. `threeSimultaneous`/`twoPlusOne` 그룹 전략과 native timestamp50ms exact 판정을 분리하며 timestamp 누락도 exact를 차단합니다.
- 측정: 각 기기 변경 전후3회, 후면 UW/Wide/Tele·native JPEG4032×3024/12MP·balanced·rotation90·128MiB staging. 촬영 시간은 preview 준비 후 요청→메모리 원본3장 완료이며 Photos 저장 시간은 제외합니다. 사진 간 시차는 `AVCapturePhoto.timestamp`이며 처리 callback/요청 제출 시각과 구분합니다.

| 기기 | 촬영 완료 중앙값: 이전→최종 | native 촬영 시차 중앙값: 이전→최종 | 최종3센서 committed cost |
|---|---|---|---|
| iPhone11 Pro | 2.943→2.362초(19.75% 감소) | 1959.72→893.77ms(54.39% 감소) | 0.5316667 |
| iPhone18 Pro Max | 1.960→2.018초(전체 시간 개선 주장 없음) | 1264.39→823.87ms(34.84% 감소) | 0.28263158 |

- 실기기: 최종 각각3take/9native 원본 full decode·role/dimensions/UTI 검사와 마지막 take의 각3장/총6개 Photos 저장·resource 재출력·full decode PASS. JPEG coding payload 및 ICC/Adobe 색 정보 segment는 원본과 동일합니다. PhotoKit EXIF/APP 재작성으로 전체 SHA는 달라져 pixel data와 구분합니다. `11-final-r5-readback/`·`18-final-r5-readback/`에 실제 사본이 있습니다. 요청 제출 간격은11에서2.44~4.86ms,18에서0.70~0.94ms지만 최종6take의 실제 노출 시차는50ms를 넘으므로 exact=false이며 고시차 합성을 허용하지 않습니다.
- 회귀/빌드: host21PASS/0FAIL,11 native journal checkpoint·stale task·예산 회귀3PASS/0FAIL. 최종 두 기기 촬영 fixture 각각1PASS/0FAIL/0SKIP. 최종 `TEST BUILD SUCCEEDED`26.066초·391파일SHA drift0.18 baseline은 초기 r0의 native 서비스 SHA와 동일하며 측정 harness/전략 명칭만 최신입니다. 비교를 위한 서비스 임시 교체 후 정확한 최적화 bytes 복구를 확인했습니다. SDK `AVCaptureInput.h`의 입력 추가 시 override 초기화/최대 FPS 예약과 `AVCapturePhotoOutput.h`의 timestamp 계약을 확인했습니다.

실행 명령(전체 build/baseline/readback/회귀 명령은 artifact의 commands.txt):

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'MultiPhotoCaptureTimingPolicyTests|MultiPhotoCaptureSubmissionGateTests|MultiPhotoHardwareBudgetPolicyTests|MultiPhotoProductionResultPolicyTests'
python3 /private/tmp/SG2801-devlogs/MPFAST1005/run-validation.py native 11 final-r5 r5a
python3 /private/tmp/SG2801-devlogs/MPFAST1005/run-validation.py build final-r5a
python3 /private/tmp/SG2801-devlogs/MPFAST1005/run-validation.py native 18 final-r5 final-r5a
python3 /private/tmp/SG2801-devlogs/MPFAST1005/return-normal.py
python3 /private/tmp/SG2801-devlogs/MPFAST1005/analyze-results.py
```

- 근거: `/private/tmp/SG2801-devlogs/MPFAST1005/validation-result.json`, commands.txt, host-r5a.log, build-final-r5a.log,11/18-final-r5.xcresult, journal-regression11.xcresult, normal-state-readback.json, queue-preservation-readback.json. 초기30fps 예약은11 cost1.031로 순차였고, preview 사진 예열은 format의4:3 native 크기 미지원으로 제거했습니다. 준비 완료를 모두 기다린 실험은11 중앙값7.728초로 악화돼 제거했습니다. 초기 전체 JPEG SHA assertion 실패와 prototype continuation/test literal 빌드 오류를 통과로 재분류하지 않았습니다. 이후 최종 coding payload/ICC 및 host/native 검사는 위와 같이 통과했습니다.
- 범위/제한: 읽기 전용 독립 리뷰는 역할 완전성·유한 fallback·취소/lock·delegate 수명·exact3 gate에서 차단 결함을 발견하지 않았습니다. fallback은 첫 N−1 조합을 사용하며 다른 pair 전체 탐색/강제 physical over-budget 시험은 아닙니다. OS가 timestamp를 누락하면 기존 공개 asset의 phase-start fallback은 남지만 exact는 차단합니다(최종18개에는 누락 없음).3회 정지 장면의 제한된 측정이며 실제 손 동작·전체 UI shutter·HEIF 처리본/합성·장시간 수락은 별도입니다. 일반 no-args 실행 복귀·설정 의미 변화0·기존18 job/error/checkpoint/Photos IDs 변화0을 확인했습니다. 사용자 원본/큐/archive와 이번 시험 사진15개(최종6+이전 실험9)를 보존했습니다. simulator·Git/TestFlight/AppReview 작업은 없습니다. 완료한 MPFAST1005만 temp.md에서 제거합니다.

## HUDSAV1005 — 멀티카메라 HUD 저장 정책·실제 Photos 합성 저장 (2026-10-05)

- 확정 원인: 기존 기본값 `originalsOnly`와 HUD 활성화가 분리되어, 화면에 HUD가 있어도 `DeferredCaptureHUD`와 저장 합성 요청이 없었습니다.11 readback은 HUD=true/originalsOnly,18은 originalsOnly였으며 mode JSON 복원도 이 값을 재적용했습니다.
- 수정: CameraCore/RideHUDRecordingOutputPolicy로 raw/Codable 호환 정책을 분리했습니다. 새 기본값은 synchronizedHUD, HUD off→on은 원본2개+PIP/HUD1개 저장을 선택합니다. 활성 HUD의 옛 marker 없는 originalsOnly는 defaults/last-profile/mode 재진입에서 이동하며, 새 명시적 원본 전용 선택은 mode별 marker로 보존합니다. HUD off의 옛 선택·codec/해상도/FPS/저장 품질은 유지합니다. 앱 helper/UI/복원과 opt-in recording probe가 같은 활성화 함수를 씁니다.
- 자동 검사: host 정책5PASS/0FAIL. r2 native는 두 실기기 각각6PASS/0FAIL/0SKIP(설정3+합성3)입니다. validGPS Dashboard 지도 준비→durable queue→PIP+HUD→Photos→원본 resource 재수출에서320×480/HEVC/30fps, 네온 도로·방향 전환·HUD/PIP 픽셀, progress1·재처리 중복 없음·원본 bytes 보존을 확인했습니다. 공개 좌표의1초 시험 영상이며 실제 GPS 이동/터치 검사는 아닙니다.
- 최종 r4 TEST BUILD SUCCEEDED, source334 SHA drift0. r2 이후 변경은 opt-in CameraRecordingRepeatProbe 한 파일뿐이며 production 정책/복원/합성/native test는 동일합니다. 유효한 host/native를 validation-reuse-r4.json으로 재사용하고 실제 r4 앱의 반복 녹화를 새로 실행했습니다.

| 실기기 | 실제 r4 촬영·저장 | Photos 사본 검수 | 중지→모든 출력 저장 |
|---|---|---|---|
| iPhone11 Pro / iOS27.0.1 | MultiCamera 두 회 / 매회 원본2+PIP/HUD1, 총6개 | HEVC1920×1080/30fps, 표시1080×1920, 전체AV decode6/6·오디오 모두 있음·PTS 역행/실제 검은 프레임0 | 13.329초 / 12.803초 |
| iPhone18 Pro Max / iOS27.2beta | MultiCamera 두 회 / 매회 원본2+PIP/HUD1, 총6개 | HEVC1920×1080/30fps(전면 명목29.989), 전체AV decode6/6·오디오 모두 있음·PTS 역행/실제 검은 프레임0 | 6.331초 / 6.011초 |

- actual mounted controller로 shutter/start/stop/worker/PhotoKit 경로를 실행했습니다. 두 회 각각의 앨범 resource와0.5초/3초 추출 영상에서 날짜·HUD 위젯·PIP 픽셀을 확인했습니다.18 r3에서 추가 실제4K30 두 회/원본4+PIPHUD2도 device AV decode/audio/PTS를 통과했고, 합성 사본 두 개는 Mac에서 재확인했습니다. 실제 UI 자동 터치·움직이는 GPS·나침반 버튼 조작·앱 강제 종료 후 처리 검증을 뜻하지 않습니다. 실내 정지 장면의 지도 도로선은 확인하지 못했으며, validGPS native fixture의 도로 렌더와 MapLibre MDB_MAP_FULL 경고를 분리 기록합니다.
- 실패/정정 근거: 최초18은 실제3개 Photos가 유효했지만3초 hold 전에 buffered source-PTS 초기화1.60초가 있어 기존4초 상한만 초과했습니다.11 첫 시도와 r3은 mode format memory가 자동4K를 재적용해 실제 hardware cost1.19로 시작 실패했습니다. Soak fhd30 우회는600초 전용 readback으로3초 저장을 거부했습니다. 이를 성공으로 재분류하지 않고 reports/diagnostics를 보존했습니다. r4는 전체 명시 계획+mode를 단일 apply로 전달하고 관찰 writer-ready 지연만 길이 상한에 포함합니다. 일반 앱의 품질·자동 최대 선택·render 경로는 바꾸지 않았습니다.
- 보존/복귀: 검사기간11/18 prefs·mode JSON 의미 변화0, 기존18 Take596 queue도 동일했습니다. terminal completed/자기 큐0을 readback 후 두 기기를 no-args 일반 앱으로 복귀했습니다.11은 의도한 HUD 저장 정책의 global/multiPhoto profile1필드만 originalsOnly→synchronizedHUD,18은 의미 변화0입니다. JSON bytes의 key 순서 차이는 의미 변화가 아닙니다.18 옛 queue는 정상 복구로 container URL prefix만 rebasing됐고 job/checkpoint/error와 기존 Photos 원본2ID는 동일합니다.
- 제한:18 기존 Take596(job0BDFBF52…)은 serialized HUD가 없고 software aperture f/4.5의 별도 LUT/mask priority 실패가 있습니다. 이번 정책 수정으로 당시 HUD 이력을 재구성하거나 그 인물 렌더 오류를 고쳤다고 주장하지 않습니다. 기존 원본·큐와 시험 Photos는 삭제하지 않았습니다. 새 simulator·Git/배포/심사 변경 없음. 기본 HUD 합성 저장의 실기기 기준은 충족하여 이 ID만 temp에서 제거합니다.
- 근거/artifacts: `/private/tmp/SG2801-devlogs/HUDSAV1005/validation-result.json`, source-build-r4.json, validation-reuse-r4.json, build-r4.log, host-output-policy.log, native11/18-r2.xcresult와 attachments, recording11/18-r4-report.json·*-r4-readback/·*-r4-media.json·pixel-review.json, preservation-after-r4.json, normal-readback-summary.json, deferred-review.md, commands.txt. r4 run11=3E876AB6-BABD-4E4E-BB80-00BCB2BA12D8, run18=A37DDF5B-8362-4EFC-A5FD-8EA86ADDA153.

실행했던 명령(같은 근거를 재검사 없이 재사용):

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter RideHUDRecordingOutputPolicyTests
zsh /private/tmp/SG2801-devlogs/HUDSAV1005/build-r4.sh
zsh /private/tmp/SG2801-devlogs/HUDSAV1005/run-native18-r2.sh
zsh /private/tmp/SG2801-devlogs/HUDSAV1005/run-native11-r2.sh
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/install-r4.py
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/run-recording-r4.py 11
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/run-recording-r4.py 18
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/read-recording.py 11 r4
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/read-recording.py 18 r4
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/inspect-media.py 11
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/inspect-media.py 18
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/return-normal.py
```

## MAPDIR1005 — 대시보드 지도 나침반·북쪽/진행 방향 전환 (2026-10-05)

- 구현: 지도 우측 상단에 scale과 독립적인44×44pt 검정 원형 나침반 버튼. 흰 N은 북쪽 고정, 노란 ↑는 진행 방향 고정. 속도0.35m/s 초과에서는 유효 GPS course 우선, 정지/저속에서는 유효 device heading 우선. 없는 방향은 다른 센서→북쪽 순으로 fallback. 기존 북쪽 기본값·속도 zoom·배치/페이드·출처·위젯 편집 동작을 보존. 일반 실행의 layout 선택 저장은 기존 guard를 따르며 NoPreferencePersistence에서는 쓰지 않음.
- 구조: CameraCore/RideHUDMapDirectionPolicy의 순수 선택/각도/route 회전·compass freshness·RideHUDMapDirectionTimeline을 live vector/radar, marker/north indicator, snapshot renderer가 공유. CoreLocation compass는 active HUD+courseUp+기존 위치 권한일 때 시작하며 callbacks 최대5Hz. 방향 이력(max108000)은 GPS 이력(max21600)과 분리되어 속도 필터/거리/route/위치 존재 TTL을 갱신하지 않음. GPS가 없거나 만료돼도 mode tap 시각은 방향 이력에 남고 map state는 원래 GPS 유효성 gate를 통과해야 함. 기존 journal optional decode/north default 보존. snapshot manifest8/방향 cache key, regular grid≤600+명시 mode transition 시각을 병합해 off-grid 전환을 늦추지 않음.

| 최종 검사 | 결과 | 근거 |
|---|---|---|
| 호스트 Direction12+기존 CameraPolicy11 |23PASS/0FAIL|host-direction-final.log|
| 기기용 Debug r4 |TEST BUILD SUCCEEDED,330파일 SHA drift0|build-for-testing-r4.log,source-build-r4.json|
| iPhone11 Pro / iOS27.0.1 |native18PASS/0FAIL/0SKIP; 실제 compass321.540° 수신|native11-r4.log·xcresult|
| iPhone18 Pro Max / iOS27.2 beta |native18PASS/0FAIL/0SKIP; 실제 compass339.453° 수신|native18-r4.log·xcresult|
| UI 터치 / 두 기기 |runner automation mode 초기화 timeout/본문0|ui11-r3.log·xcresult,ui18-r3.log·xcresult|

- native는 실제 MapLibre 인스턴스에서 north0→moving course90→north0→stationary heading270 적용·center/zoom/instance identity 유지와 radar 투영 픽셀 일치를 확인. 기존 viewport 회귀도 통과. 실제 센서 수신 외 위치/이동값은 public Seoul fixture이며 실제 이동/손 회전이라고 기록하지 않음. 실제 snapshotter로 만든 전환 전·후 네온 지도 PNG와 cache readback, 전환 시각·정지 footer·marker/north 회전, 옛 layout/telemetry decode, 격리 defaults roundtrip, 방향 tick이 GPS TTL을 연장하지 않는 검사가 포함됨. Photos 동영상 저장 검사와 구분.
- 리뷰: sampling grid 전환 지연·중복좌표 route 소비·정지 footer 원시 course 불일치를 보완. 추가 GPS fresh guard 뒤 mode event 누락은 r4에서 GPS와 독립적인 기록으로 수정. NoPreference 저장 위반과600 전체-timeline truncation 주장은 오탐으로 철회. realtime dashboard는 기존 mapImage 미제공 시 해당 실시간 derivative를 거부하고 원본/데이터 보존 후 deferred snapshot 경로로 처리; 이번 변경에서 화면 캡처/GPU raster 경로를 새로 만들지 않음. native MapLibre MDB_MAP_FULL cache-write 경고11 40/18 38을 별도 보존했으며 도로 PNG 렌더는 성공. 캐시·Photos·큐 삭제로 숨기지 않음.
- 실행: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'RideHUDMapDirectionPolicyTests|RideHUDMapCameraPolicyTests'`; 동일 고정 DerivedData의 `xcodebuild ... build-for-testing`; `bash /private/tmp/SG2801-devlogs/MAPDIR1005/run-native18-r4.sh` 및 `run-native11-r4.sh`; UI 두 시도는 run-ui*-r3.sh. 전체 명령은 `/private/tmp/SG2801-devlogs/MAPDIR1005/commands.txt`, 결과는 validation-result.json, 독립 리뷰는 review-direction.md, 렌더 첨부는 native11-r4-attachments/·native18-r4-attachments/와 xcresult. 개발 앱1.0.2(14)와 제출된 TestFlight14 archive는 다른 소스이며 Git/push/TestFlight/App Review 변경 없음.
- 최종 readback: r4 소스330파일 SHA 일치·drift0, `git diff --check` 통과. 두 기기 테스트 전후 preferences key/value 변경0이며 사용자 설정·Photos·원본·큐를 보존. 두 기기 모두 검사 인자 없이 정상 launch(arguments=[]/activatedWhenStarted=true)를 확인. 근거 validation-result.json·preferences11-readback.json·preferences18-readback.json·normal-launch11.json·normal-launch18.json.
- 추가 RECICL11 readback: 기존 run이 terminal failed이고 첫 원본 Photos 저장·decode는 유효하나 processingState originals_saved 처리본 대기로 probe timeout. MAPDIR 검사 전에 완료 readback gate를 충족했으며 기존 원본·큐를 보존. `/private/tmp/SG2801-devlogs/MAPDIR1005/recicl11-readback/F5ACF674-5BBD-421D-AF6C-9CCBF6F20AB8/measurements.json`. RECICL11 두 회 반복/처리본 성공으로 올리지 않음.

## RECICL1005 — 녹화 시작 슬롯 해제·시네마틱 오디오 준비 수정 (2026-10-05)

- 사용자 저장 로그: Mac iCloud 동기화 폴더는10/1까지였으므로 기기 Diagnostics/Exports의 `ShotGuideLogs-20261005-152641.jsonl`을 복사해 대조.30,324,434bytes/JSON 깨진 행0. Cinematic runtime AVFoundation-11800/underlyingOSStatus-73197 이후 generation23→25, 취소된 시작 작업이 이전 generation 조건 때문에 포인터를 남겨 이후 ready Cine/Video 입력을 `start_already_pending`으로 거부한 결함을 확인했다. 원본 로그의 최초-73197 원인은 확정하지 않았다.
- 구현: CameraSessionRuntime의 `CaptureTaskOwnership` UUID 소유권과 controller terminal defer로 성공·실패·취소에서 자신의 시작 슬롯만 해제한다. 기존 lifecycle guard는 UI 보호에 유지하며 두 runtime recovery 분기 모두 pending start 종료를 기다린 후 reset한다. 새 readback은 `pendingRecordingStart`, terminal 이벤트는 `recording_start_task_released`다.
- 추가 재현/수정: standalone native Cine4K30/f16 두 take는 성공했으나 mounted app의 r3 controller 실행은 오디오 탐색 뒤 `session.isRunning=false`/notConfigured로 실제 첫 녹화 시작 실패했다. 이전 코드는 BT input이 보이지 않아도 ownership을 넘기고 SpatialCapture→VideoRecording/HFP→복원했다. CameraContracts의 Bluetooth discovery 정책은 가용·활성BT input 또는 활성BT output(A2DP/HFP/LE)의 증거가 없으면 이 전환을 생략한다. r4 prepare에는 BuiltIn input/Speaker output, `no_bluetooth_route_evidence`/`capture_audio_unchanged=true`가 기록되며 같은 Cine 경로가 성공했다. 최초 OSStatus-73197의 직접 원인 증명 또는 모든 BT route 상태의 성공으로 일반화하지 않는다.

| 최종 mounted controller 검사 | 녹화·저장 결과 | 실제 Photos 사본 |
|---|---|---|
|18 Cine, 후면, f16, HEVC4K30|2회 시작/종료·원본/처리본 저장, 시작334.7/250.5ms|4개, 표시2160×3840/30fps,3.132~3.167초, 원본AAC+APAC/처리본AAC|
|18 Video, 후면, native4:3, HEVC30|2회 시작/종료·원본/처리본 저장, 시작894.2/84.6ms|4개, 표시3024×4032/약29.95~30fps,3.132~3.138초, AAC|
|11 Video|r4 설치·probe launch 후 CoreDevice 파일/lock 응답 timeout|결과·Photos 미확인; 시작한 작업 보존|

- iPhone18 각 실행은 실제 앱 화면에 장착된 controller에서 Creator Single3초 countdown 중 **명시적 synthetic** runtime notification을 넣어 generation 변경·pending 해제를 확인한 뒤 요청 모드 두 cycle을 진행했다. 이는 실제-73197의 발생 조건을 재현했다는 뜻은 아니다. 총8개는 PhotoKit original resource를 다시 export하여 모든 video frame/audio를 decode, output PTS 일치·PTS regression0·검은 프레임0·leading gap none 확인. ffprobe로 HEVC/실제 raster/30fps/AAC 및 Cine 원본 공간 오디오/metadata를 확인하고1초 프레임을 열었다. 밝은 근접면이 흐리게 촬영된 장면으로 인물·액션 화질 수락은 아니다. Video probe 초기FHD 선택은 기존 native framing 정규화로4032×3024에 적용됐으므로 FHD 저장 통과로 기록하지 않는다.
- 보조 검사: 소유권3+세션 coordinator20=23 PASS/0 FAIL. Bluetooth discovery XCTest3와 기존 AudioRoutingPolicy Swift Testing8=11 PASS/0 FAIL. native18 standalone Cine test1PASS/0FAIL/0SKIP(두 take,10.887초)은 앱 controller/Photos 통과와 별도다. 최종 r4 TEST BUILD SUCCEEDED33.925초,411source SHA; 새 외부 dependency/simulator 없음.
- 제한/보존:18 UI test는 automation 활성화 timeout/exit65로 본문0. Mirroring도 iPhone 사용 중 timeout 상태로 Connect/기기 lock/재시도하지 않았다. 실제 터치 검증으로 controller probe를 표시하지 않는다.11 기존244개 시험 Photos 삭제 completed/remaining0 gate readback 후에만 설치했으며, 이후 응답 없음은 새 녹화 실패/성공으로 분류하지 않는다. 종료·재설치·중복 probe/임의 삭제 없이 결과 조회 대기.18 인자 없는 정상 앱으로 복귀했다. r4 전후 JSON/data decode 포함 설정 의미 변화0; 요청 최초 snapshot과는 정상 launch recovery bookkeeping3키만 추가됐고 사용자 구성 의미 변화0. 이번에 생성한8개 시험 Photos 및 기존 사용자 원본·큐·WIP·archive를 보존했다. 최종 source와 배포1.0.2(14) Release는 서로 다르며 Git/TestFlight/심사 변경 없음.
- 독립 읽기 전용 리뷰: controller leak, Native Cine API, task ownership/recovery 순서, audio discovery·guard. guard는 current route 밖의 연결 장치를 열거하지 않으므로 AirPods가 input/output 양쪽 모두 숨겨지는 실제 상태는 추가 실기기 검증이 필요하다. 같은 실패 조건의 UI 재시도 없음.
- 명령·산출물: `/private/tmp/SG2801-devlogs/RECICL1005/commands.txt`·`execution.jsonl`, `source-built.json`·`build-provenance.json`, `controller18-validation-summary-r2.json`, `photos18-cinematic-r2/`·`photos18-video-r2/`의 원본 report/diagnostics/MOV, `photos18-cinematic-media-r2.json`, `preferences18-controller-readback-r2.json`, `host-ownership.log`·`host-bluetooth.log`, `native18-r1.xcresult`·`ui18-r1.xcresult`,5개 review MD,11 timeout/cleanup gate가 증거다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'CaptureTaskOwnershipTests|CaptureSessionCoordinatorTests'
swift test --package-path Packages/CameraContracts --jobs 4 --filter 'BluetoothInputDiscoveryPolicyTests|AudioRoutingPolicyTests'
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-validation.py build
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-native.py 18
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-ui.py 18
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-controller.py 18 cinematic r2
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-controller.py 11 video r2
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-controller.py 18 video r2
```

2026-10-05 이후 실행 근거를 유지합니다. 이전 기록은 [2026-10-04까지](docs/verification-history/through-2026-10-04.md), [2026-10-02까지](docs/verification-history/through-2026-10-02.md)에 보관했습니다. 원문·실패 증거를 지우지 않았으며, 미완료 요청은 temp.md에 남아 있습니다.

## CRTDUA1005 — Creator 듀얼 미리보기 자동 분할 · 2026-10-05

- **요청/구현:** 사용자 선택은 “두 카메라 화면도 겹치지 않게 자동 분할”입니다. Creator prompt/camera 상보 geometry를 편집·키보드 상태에서도 유지하고, 남은 camera bounds를 두 사각형으로 자동 분할합니다. PIP 입력은 표시에서50:50, Speaker는70:30 비중을 유지하며 넓은 영역은 좌우, 긴 영역은 상하로 채웁니다. 앱 화면은 조립만 하고 공통 분할 계산을 기존 `CameraUI/DualPreviewTilingGeometry`로 분리했습니다. 새 의존 패키지는 없습니다.
- **표시/설정 계약:** Creator의 presentation flag만 사용하며 원래 `configuration.mode`/PIP 위치·크기·mask·저장 레이아웃을 덮어쓰지 않습니다. 원래 모드로 돌아오면 기존 PIP가 복구됩니다. tile 상태에서는 원형 확대/둥근 mask·PIP pan/pinch를 적용하지 않고 각 실제 pane으로 focus hit를 처리합니다. native/LUT/Horizon 모두 Creator pane을 aspect-fill하며 Horizon crop guide도 현재 pane에 맞춥니다. CRTOVR1005 싱글 전체 화면/50% 배경 디밍과 reader5줄·저장 해상도/FPS/codec/bitrate 경로는 유지합니다. 미리보기 fill은 센서 시야 일부를 자를 수 있습니다.
- **호스트/빌드:** `DualPreviewTilingGeometryTests` **3PASS/0FAIL**,15.284초. 상/하/옆 prompt와 세로/양쪽 가로, 키보드로 줄어든 available,50/70% 비중·offset/tiny/gap·invalid 값의 비중첩/전체 영역 채움을 검사했습니다. 최종 Debug **TEST BUILD SUCCEEDED**,10.101초, 고정 DD/jobs4·소스408SHA/drift0. r1의 CGRect 문자열 API 이름과 r2의 테스트 coordinator 타입 이름 컴파일 오류는 보완했고 해당 실패 로그는 보존했습니다. 생산 소스 빌드 r3는26.877초이며 r4는 네이티브 검사만 강화했습니다.
- **아이폰11:** iOS27.0.1에 최종 개발1.0.2(14) 설치, native **5PASS/0FAIL/0SKIP**(10.745초), 새 회귀0.140초. 전·후방 main 각각×3layout×Horizon on/off×2bounds의24배치/48pane을 실제 UIKit/MTK view에서 검사하고, 주입 source의 corrected image 네 가장자리 hit mapping 및 PIP 복귀/capture setting callback0을 확인했습니다. 이 unit 검사 자체에는 hardware capture session을 붙이지 않았습니다. 별도 실제 카메라 PNG8장으로 prompt top/bottom/side, injected Left/Right, 싱글 overlay, 정상 MultiCamera PIP를 육안 검수했습니다. r4에서 app source 차이0이므로 r3 캡처를 재사용합니다. 최종 인자 없는 정상 실행 복귀,99→99설정/JSON decode 후 의미 변경0(3키는 바이트 key 순서만 변화). 기존 Photos 삭제 완료244/remaining0 gate를 읽고 설치했으며 추가 Photos 촬영/삭제는 하지 않았습니다.
- **검증 제한/관찰:**11 UI automation은 이전 동일 조건에서 enable timeout/본문0이므로 재시도하지 않았습니다. 직접 캡처를 menu/키보드/reader 조작·실제 손 회전·녹화/저장 수락으로 확대하지 않습니다.18은 CoreDevice4016로 install/실행 미지원 상태입니다. `dual-horizon` launch 요청은 기존 launch reset 규칙에 따라 실제 off이므로 production Horizon on 화면 근거가 아니며 native on 검사와 구분합니다. 세로 Side prompt는 기존 좁은 reader 폭 때문에 약1글자씩 줄바꿈되어 가독성 수락이 남습니다. native log의 MDB_MAP_FULL framework cache 메시지는 보존하며 tests5PASS/xcresult runtimeWarnings0과 구분합니다. diagnostics 파일 전송2회는20,000,000bytes에서7000/POSIX60 실패해 부분 파일을 최신 production readback으로 사용하지 않습니다. 첫 정상 PIP fixture의 잘못된 mode raw `multiCam`은 제외하고 `dualCapture`로 다시 캡처했습니다.
- **근거:** [최종 판정](/private/tmp/SG2801-devlogs/CRTDUA1005/verification-result.json), [실제 듀얼 화면](/private/tmp/SG2801-devlogs/CRTDUA1005/preview11-dual-bottom.png), [화면 검수](/private/tmp/SG2801-devlogs/CRTDUA1005/screen-review.json), [native 결과](/private/tmp/SG2801-devlogs/CRTDUA1005/native11-summary.json), [독립 리뷰](/private/tmp/SG2801-devlogs/CRTDUA1005/code-review.md), [실행 명령](/private/tmp/SG2801-devlogs/CRTDUA1005/commands.txt). 동일 폴더의 execution.jsonl·source-built.json·source-built-r3.json·screenshot-source-reuse.json·build-provenance.json·request.diff·native11.xcresult·preferences11-final-delta.json을 보존했습니다. 새 simulator/Git/버전 변경/배포/심사는 없으며 제출14 archive와 로컬 변경을 구분합니다. 실제 수락 대기 항목이 있어 temp ID는 유지합니다.

```sh
python3 /private/tmp/SG2801-devlogs/CRTDUA1005/run-validation.py host
python3 /private/tmp/SG2801-devlogs/CRTDUA1005/run-validation.py build
python3 /private/tmp/SG2801-devlogs/CRTDUA1005/run-native.py 11
# 직접 capture wrapper는 PNG8장 생성/일반실행 복귀 후 diagnostics 전송 실패(exit1)를 분리 판정
python3 /private/tmp/SG2801-devlogs/CRTDUA1005/capture-preview.py 11
python3 /private/tmp/SG2801-devlogs/CRTDUA1005/capture-normal-pip.py 11
```

## PORGRD1005 — 인물사진 가로 실루엣 · 2026-10-05

- **구현/검증:** 최종 r2 기기용 native/UI 빌드 성공. 아이폰11 native **3PASS/0FAIL/0SKIP**. production 가이드의 4physical×4interface **16조합** 픽셀에서 눈높이·머리·어깨와 viewport 경계를 검사했고, photo preview 고정 좌표 및 Photo/Portrait 설정 격리 회귀도 통과했습니다. 통제된 입력의 native 렌더 검사이며 실제 손 회전16회를 의미하지 않습니다.
- **원인/수정:** `singleCameraPreview`의 `PortraitCompositionGuide()`는 물리적 기기/화면 방향 차이를 전달받지 않아 세로 좌표를 계속 사용했습니다. 기존 `cameraContentRotationDegrees`를 연결하고 가이드를 `CameraUI`로 이동했습니다. quarter turn에서 viewer 축 교환→기존 upright 비율 aspect-fit→중앙 회전. 세로 그림은 그대로이며 가로에서 머리를 옆으로 늘리거나 어깨를 자르지 않습니다. 앱은 UI 조립만 합니다. 사진/일반 grid/인물 조명/저장 방향 경로 변경 없음. CameraUI는 자동 source 탐색 target이므로 Package.swift/pbxproj source 추가 불필요.
- **실패/보완:** r1 native2PASS/1FAIL은 가로 점선 어깨 끝을 좁은 ROI로 검사해2pixels만 검출한 assertion 실패입니다. PNG에서 잘림은 없었으며 r2에 점선 ROI와 upright 실루엣 비율을 보완했습니다. 첫 실패 결과·PNG를 보존했습니다. 최종16PNG의 head width/height **0.8947~0.9035**이며 모두 허용 범위 통과. 독립 읽기 전용 리뷰에서 방향 부호·중복 회전·clip 회귀 없음.
- **제한:** 아이폰11 actual landscape UI test는 runner `Timed out while enabling automation mode`로 초기화 실패해 **본문0건**입니다. 사용자 실제 가로 UI 확인을 비동기로 요청했고 답변 대기입니다. 현재 사용자 가용성11만가능에 따라18 설치/검증 미실행. 실제 미리보기/사용자 화면 확인을 완료로 확대하지 않고 temp ID 유지. 오버레이만 바뀌어 새 촬영·Photos 저장 검사는 하지 않았습니다.
- **최종 실행:** iPhone11 Pro/iOS27.0.1에 Debug1.0.2(13) 설치/readback·인자 없는 정상 실행 **PID6305**. preference99→99keys/실제 변경0. source410SHA 일치·이번 변경5개파일·diff check PASS. 기존 WIP·사용자 설정/원본/Photos/큐를 보존했고 simulator·Git·버전·TestFlight 작업 없음.
- **명령/산출물:** `/private/tmp/SG2801-devlogs/PORGRD1005/commands.txt`, `request.diff`, `source-built-current.json`, `source-delta-r2.json`, `accepted-results-r2.json`, `verification-status.md`, `portrait-guide-native11-r2.xcresult`, `portrait-guide-ui11-r2.xcresult`, `rasters11-r2/`, `raster-head-proportions-r2.json`, `preview.html`, `preference-comparison11.json`. preview는 native ImageRenderer 결과로 실제 촬영 화면과 구분합니다.

```sh
# fixed DD /private/tmp/HZBLK92301-device-derived, jobs4, Xcode/install 직렬
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
python3 /private/tmp/SG2801-devlogs/PORGRD1005/run-guide.py native
python3 /private/tmp/SG2801-devlogs/PORGRD1005/run-guide.py ui-build
python3 /private/tmp/SG2801-devlogs/PORGRD1005/run-guide.py ui
# UI 실행 실패와 정상 launch/prefs 명령은 commands.txt 및 execution.jsonl 참조
git diff --check
```

# ShotGuide 검증 근거

## ROTAUT1005 — 멀티카메라·크리에이터 PIP Auto/0° 회전 (2026-10-05)

- 결과: 공통 PIP 경로의 Auto를 물리 cardinal 방향 추적, 0°를 portrait 기준 고정으로 수정했다. 사용자가 Creator는 두 카메라 PIP라고 확인했다. final r6 Debug build 성공·11/18 native 각6PASS/총12·0FAIL/0SKIP. final r6 아이폰11 실제 녹화4회/Photos12개 전부 media PASS. 아이폰18 final r6 밝은 환경 저장본과 두 기기 손 회전 UI 수락은 대기이며, 설치·metadata pose matrix를 전체 UI 완료로 확대하지 않는다.
- 원인/구현: enum의 Auto=`auto`/nil, 0°=`0`/legacy angle90 등 ID와 title 매핑은 정상이다. Auto driver target에 이전 gravity capture snapshot을 사용하고 manual raw 각도를 기기별 센서에 직접 적용하던 경로를 기존 SensorOrientationRegistry의 SDK 상대 회전으로 통일했다. Auto는 controller가 commit한 cardinal, manual은 이미 pane/role fallback이 해결된 선택값을 사용한다. driver target을 native/SW preview의 raw menu angle보다 우선해 센서 mounting 차이를 보존한다. 녹화 시작 후 방향 고정과 graph/preview 수명주기는 유지했다.
- PIP 비율 보완: `dualPaneOutputSize`는 canonical format1920×1080이며 native mounting angle을 비율 계산에 사용하면 아이폰18 front의 Auto 가로가9:16, 0° 세로가16:9로 반전된다. r5 negative test에서 native angle 검사는 통과하고 실제 rectangle frame ratio40개가 실패했다(6methods 중5PASS/1FAIL). r6에서 연결/이미지 각도는 mount-aware target, 프레임 비율은 pane manual 또는 공통 logical canvas angle로 분리했다. 독립 review의 초기 aspect 권고는 실제 Photos presentation을 대조한 뒤 정정됐다.
- 검증 범위: 실제 front/back 입력에5선택(Auto/0/90/180/270)×4요청 pose×2센서=40행/기기. expected는 production registry 재호출이 아니라 SDK RotationCoordinator.videoRotationAngleRelative를 직접 사용하며 차이0이다. 두 presentation(Multi Camera/Creator)의 실제 enabled preview connection84개(비대칭 front Auto/back90 포함)·직사각형 PIP 비율40개/기기 PASS. native 실제 UIDevice pose는 두 기기 모두3(landscapeLeft)이며4방향 pose 입력은 metadata matrix다. 기존 enum persistence·interface orientation mapping·stopped graph attachment 거절·LUT focus transform4회귀도 포함했다. HW only를 사용했고 Single Sensor Creator/모든 Horizon Lock·SW+HW 실촬영 범위를 포함하지 않는다.

| 실제 저장 근거 | 선택 / sensor front·back | 실제 presentation | 결과 |
|---|---|---|---|
| final r6 / iPhone11 Pro / 두 모드 각1take | Auto / 180·0 | 원본2+PIP1 모두1920×1080 | 2take/6Photos PASS |
| final r6 / iPhone11 Pro / 두 모드 각1take | 0° / 90·90 | 원본2+PIP1 모두1080×1920 | 2take/6Photos PASS |
| r4 / iPhone18 Pro Max / 두 모드 각1take | Auto / 90·0 | 원본2+PIP1 모두1920×1080 | 2take/6Photos PASS·최종 PIP geometry 수정 전 |
| r4 / iPhone18 Pro Max / 두 모드 각1take | 0° / 0·90 | 원본2+PIP1 모두1080×1920 | 2take/6Photos PASS·최종 PIP geometry 수정 전 |

- 미디어: 약1초 take·HEVC/FHD30/HDR off/high·원본2+processed1. 실제 PhotoKit resource를 export한 뒤 native decode와host ffprobe로 role/job/graph·presentation geometry·FPS·PTS 단조/정합·leading gap·검은 frame·audio1/길이를 확인했다. final11 프레임에서 Auto 가로 room/직사각 PIP/HUD와0° 고정 portrait output을 확인했다. 앞선 r4 양 기기8take/24Photos PASS는 보존하며 r6 성공 수로 합산하지 않는다. r4→r6 source delta는 CameraPreview와추가 test뿐이나 아이폰18의 최신 geometry 포함 실촬영 완료로 확대하지 않는다. 지도 주행/장시간 stress는 이번 수락 범위가 아니다.
- 실패/조건 기록: 초기18 baseline은 SDK mapping22/40 불일치·2methods 중1PASS/1FAIL, final 수락에서 제외했다. r4 첫18 실행은 잠금 preflight로 본문 미실행/exit75이며 잠금 해제 뒤6PASS. r4 11 Creator 첫 CLI launch는 PID 획득 실패로 종료됐고 해당 시점 새 crash log는 없었다; 유휴 확인 후1회 재시도와저장 PASS. r6 어두운 상태의11 두 take·18 한 take는 실제3Photos씩 저장됐으나 original near-black/leading-gap 검사가 실패했다. front/back0.4초 frame을 열어 거의 검은 영상임을 확인했고 11 원본 ffmpeg blackdetect는 약0.97초의 낮은 luma도 기록했다. 조명/가림과 캡처 결함을 이 자료만으로 단정하지 않는다. 사용자11 밝은 곳 준비 후같은 r6의4take/12Photos 전부 PASS.18은 사용자가지금11만가능이라고해 추가 촬영을하지 않는다. 실패3take를 성공으로 계산하거나 사진/로그를 삭제하지 않았다.
- 보존/종료: final r6 소스409SHA 일치·task baseline 대비앱4파일·test1·프로젝트 등록1/총6파일만 변화, `git diff --check` PASS. 개발앱1.0.2(13)을 두 기기에 설치했고 일반 실행args=[]·11PID6140/18PID19328 executable/liveness readback을 남겼다.11은99keys 실제 값 차이0·JSON3개 저장 순서만 변화.18은106→107keys/13keys 실제 차이가 최신 확인에서 관찰됐다(mode/position/format/PIP/waveform 관련); 이전 중간 확인은position·aperture2keys였고 시점/원인은 미확정이다. 현재 값을 보존했으며18 설정 변화0을 주장하지 않는다. rotation 선택 key는 변경 목록에 없다. 기존WIP·Photos/원본·queue/DB/cache 보존, simulator/Git mutation/Release/TestFlight 없음.
- 실행: `python3 /private/tmp/SG2801-devlogs/ROTAUT1005/run-rotation.py build r6`; `run-rotation.py native 11 r6` 및`native 18 r6`; `run-saved-r6.py 11|18`(실패), `run-saved-r6-retry11.py 11`(실패), `run-saved-r6-bright.py 11`(4take PASS), `restore-r6-final.py`, `restore-r6-bright11-final.py`, `run-rotation.py check`. 모두python3 실행이며 실제 Xcode/devicectl/ffprobe argv·exit·시간은 루트와saved의commands.txt·execution.jsonl에 있다. 고정DD·jobs4·Xcode/install 직렬이다.
- artifact: `/private/tmp/SG2801-devlogs/ROTAUT1005/verification-status.md`·`accepted-results-r6.json`·`source-before.json`·`source-built-current.json`·`independent-review.md`, rotation-build-r6.log·rotation-native11/18-r6.xcresult/summary·sensor-matrix11/18-r6.json. `saved-r6-bright/{auto,0}/`의11 report/media-validation/Photos export/host-media·frames11-r6-bright, `saved/{auto,0}/`의r4 양 기기 자료·frames18, `saved-r6/`·`saved-r6-retry11/`의비수락 자료, ordinary-final-r6/bright11-summary.json·preferences snapshots. 남은 수락은temp.md ROTAUT1005에 유지한다.

## CRITFL1005 — critical 이전 기능·선택 품질 유지 (2026-10-05)

- 결과: noncritical thermal/저전력/메모리 warning/높은 부하/저장소 추정 경고로 기능을 제외하거나 선택 해상도·FPS·HDR·encoding quality·bitrate target을 선제 축소하던 경로를 제거했다. final r5 host57PASS, 양 실기기 native 각8PASS/총16·0FAIL/0SKIP, 실제 마지막 두 take의6Photos 전부 media PASS. 실제 하드웨어/API 미지원·권한·파일 IO 오류는 별도 실패로 기록하며 모든 환경의 성공률100%를 주장하지 않는다.
- 원인/구현: 이전 fair 상태의high→balanced fallback, serious에서 PIP/SW preview/다중 촬영 처리 제한, sticky memory warning, GPU LUT의 고정256MiB 중단을 보정했다. DeviceHealthKit에 실제 available/physical memory의 공통 경계(<5% critical, <15% warning, 그 외normal)를 두고 앱에서 fresh 값을 사용한다. warning에서는 작업 순서·동시 수·buffer/cache만 조절하며 미디어 결과를 유지한다. critical의 녹화 보존/안전 종료·작업 대기·native fallback은 유지했다. 이번 source delta는 production13파일+tests8파일이며 정책/비트레이트/스토리지 제어는 패키지에서 관리한다.
- 추가 발견/수정: 고정30Mbps 합산 상한은 듀얼HEVC4K30 high의 요청 target27,371,520bps/stream을15,000,000으로 낮췄다. default aggregate cap을 없애고 명시된 cap만 opt-in으로 유지했다. 초기1MiB write의70% 추정 budget은 advisory이며 direct/PIP writer를 제한하지 않는다. storage controller는 noncritical에서 최대bandwidthWarning/observe에 머물며, 감소 단계는 fresh thermal/memory critical일 때만 허용하고 critical 해제 시 다음 관찰에서 즉시 정책 상태를 복구한다. direct/PIP 요청·적용 target과constrained를 각각 기록한다.
- host/native 범위: final host는 DeviceHealth9·DualCameraEngine18·FocusStack4·MultiCameraResourceTier7·ResourceCost3·Encoding7·Storage6의XCTest54개와CameraQualityCore SwiftTesting3개다. nominal/fair/serious 및warning/lowPower/high load의 모든 requested quality/media field, critical thermal/memory 보존, 4K30/60·HEVC/H264·비대칭·explicit cap 및storage pressure 반복/복귀를 확인했다. native에는 실제 coordinator를1byte/s라는 낮은 추정 storage budget으로 실행해 FHD high 요청/적용 target6,842,880bps가 동일하고 advisory가 기록되는 검사도 포함된다. serious/critical 경계는 정책에 값을 주입한 검증이며 기기를 강제로 과열/메모리 고갈시키지 않았다.

| 최종 actual r5, 각약1초 take | thermal / 요청·적용 | 실제 Photos | 중지→전체 저장 |
|---|---|---|---:|
| iPhone11 Pro / iOS27.0.1(24A446) | fair / high→high, fallback 없음 | 원본2+PIP/HUD1, HEVC1080×1920·30FPS·각audio1 | 5.019s |
| iPhone18 Pro Max / iOS27.2 beta(24B5089g) | nominal / high→high, fallback 없음 | 원본2+PIP/HUD1, HEVC1920×1080·30FPS·각audio1 | 2.540s |

- 실제 readback: HW only/PIP/Dashboard/FHD30/HEVC/HDR off/high 요청과 적용을 분리 확인했다. direct front/back과PIP의 bitrate target 모두6,842,880bps, aggregate_limit=none/constrained=false/advisory=true다. 실제 variable bitrate 값 자체가 target과 항상 같다는 주장이 아니다. 모든 실제 PhotoKit MOV에 대해 역할·동일job·multiCam graph/렌즈 매핑·duration/FPS·native decode/host ffprobe·PTS 단조/정합·실제 검은 프레임0·오디오를 확인했다. 저장 frame의PIP·날짜·HUD도 열어 확인했다.11은 map snapshot unavailable로 deferred 합성해 완료했고18은 realtime PIP였다.18 최종 take에는GPS sample이 없어서5종 HUD 값이`--`이고지도/마커도 없었다. 지도 시각 검수·실제 주행·모든 모드 장시간 stress·물리4K60을 이번 결과로 통과 처리하지 않는다. 단일 Debug 짧은 take의 시간이며 중앙값/개선율이 아니다.
- A18MIC1005 보완: 초기 r2 actual18은 nominal/high에서도AirPods+iPhone dualRoute 상태에서 raw2개audio0을 재현했다. 독립 take와processed named2tracks는 존재해 원본 저장 연결 누락을 확인했다. 무음 원본에만 실제 독립 take를passthrough 연결한 Photos 사본을 준비하고 원본 URL 기반filename/creationDate/ID/checkpoint를 유지했다. video-only stage 재사용도 무효화했다. 양 기기의실제 PhotoKit fixture readback에서 원본 압축 영상packet/raw bytes 동일·iPhone/AirPods named2tracks·기존 native audio 보존·동시 저장 및ID 유실 후중복 복구를 통과했다. 최종실녹화에서는 AirPods unavailable여서외부 연결 상태의 재녹음은A18MIC1005에 대기한다. 기존 무음Photos를 자동 변경하지 않았으며 단일 역할만 유효한 take의 계약/알림 경계는review에 유지한다.
- 복원/보존: 양 기기1.0.2(13) Debug 최종수정 설치·일반 실행 arguments=[]·live PID11=5781/18=18728을readback했다. baseline→final preferences11 99개/18 106개 의미값 변경0, 기존source/WIP/PIP·HUD·Photos·queue/DB/cache 보존. 추가 live diagnostics11 복사는socket closed로2번 실패해 해당 로그/부분 산출물을 보존했으며, 검사에 사용한frozen per-take diagnostics와전체Photos 사본은정상이다. simulator 생성·Git mutation·TestFlight 작업 없음.
- 명령/산출물: `python3 /private/tmp/SG2801-devlogs/CRITFL1005/run-critical.py build r5`, 같은runner의`prepare|native|saved 11|18`, host final 두 `swift test --package-path ... --jobs 4 --filter ...`, `restore-ordinary-r5.py`와source check를 실행했다. 전체실제argv·exit·시간은`commands.txt`·`execution.jsonl`. `/private/tmp/SG2801-devlogs/CRITFL1005/accepted-results-r5.json`·`source-built-current.json`·`final-source-readback-r5.json`(408SHA)·`stage-changed-source-r5.json`, final host logs·`critical-native11/18-r5.xcresult`/summary·`saved-r5/` report/media-validation/device-output/host-media/saved-hud-frames·`short-recording-benchmarks-r5.json`·normal/apps/processes/preferences readback 및독립review들을 보존한다. 이전r2/r3/r4와18 초기실패5Photos·전후성공take도유지한다. 완료된CRITFL1005만temp.md에서제거하며A18MIC1005/HUDINT1004 대기는유지한다.

## HUDGAP1004 — 가로 저장 HUD 단위 간격·지도 종횡비 검증 (2026-10-05)

- 결과: iPhone11 Pro/iOS27.0.1(24A446), iPhone18 Pro Max/iOS27.2 beta(24B5089g) native 각8PASS/총16·0FAIL/0SKIP/runtimeWarnings0, host geometry4PASS. 실제 양 기기 가로 저장1920×1080 PIP+HUD와 원본 front/back, 성공 take당3개/총6Photos MOV의 오디오·30FPS·PTS·전체 decode·검은 프레임·role/job/graph 검사를 통과했다. build/install을 저장 기능 근거로 사용하지 않았다. 아이폰18 첫 실패 take의5Photos는 별도 보존했다.
- 원인/구현: live metric은 value/unit의 같은 기준선 HStack인데 저장 renderer는 unit을 카드 하단 별도 행에 그렸다.18 보존 layout에서 다음 accent와 약−11/−7px 간격이 생겼다. CameraUI의 `HUDMetricRowLayout`로 accent/title/value-row 및 좌우 value/unit 공통 기준선 geometry를 분리하고, renderer가 측정한 글자 크기에 맞춰 fit하도록 했다. 기존 normalized 위치·scale·opacity/PIP와 지도 속도 곡선·북쪽 고정·fade 정책을 변경하지 않았다.
- native 범위:540×960/1920×1080에서 centerX .25/.75·scale .55/1/1.6의 실제 `88 M` 세 glyph와 같은 기준선(획 하단 차이0~1px), 낮은 옛 unit band의 잔상 없음, no-fix 날짜/5종--, 좌우 date·밝은 배경 shadow·opacity·persistence roundtrip·fused/deferred fixture timing/audio/source bytes를 확인했다. 첫11 r1은7PASS/1FAIL(12assertions): bitmap top/bottom 비교 오류였다. red-bottom/blue-top 대조를 넣고 테스트만 수정한r2로 통과했으며 r1→r2 production delta는0이다. snapshot test의 잘못된 SwiftUI subview hierarchy warning도 올바른 부모 controller containment로 수정했다.
- actual UI: 사용자 수동 회전 후11 방향 테스트1PASS. ready/commit 모두 `landscapeLeft|90|landscapeRight|portrait|90;xcui=3`, map long press·바깥 종료·위치 유지 확인.18 두 시도는 activation preflight 본문0으로65초 후 중단(각81.157초/exit−15), 불완전 xcresult summary/attachment export64.18 현재 UI를 PASS로 계산하지 않는다. 양 기기 Photos의 가로 presentation은 별도로 확인했으며 앱 interface는portrait다.
- 지도 비교: runtime screen에서 만든 **대표** portrait canvas11=375×812/18=440×956를 hosted production surface에 전달했다. 실제 측정 viewport11=375×264/18=440×310, media production FHD viewport=1920×350. 공용 source-free fixture에서0/10/25/50/100km/h 각각 live/snapshot의 자기 viewport corners와 예측 span ratio가 일치했다(출력 precision에서 corner delta0.00000m). 서로 다른 종횡비의 양축 지리 범위 동일성 또는 실제 사용자 GPS/주행 검증은 아니다. 기존 곡선을 임의로 바꾸지 않았다.

| 속도 | 대표 preview11 지리 범위 (가로×세로) | FHD 가로 media 지리 범위 (가로×세로) |
|---|---:|---:|
| 0km/h | 76.83×54.09m | 231.80×42.25m |
| 10km/h | 106.55×75.01m | 281.26×51.27m |
| 25km/h | 210.95×148.51m | 421.28×76.80m |
| 50km/h | 463.09×326.01m | 670.75×122.27m |
| 100km/h | 1146.90×807.42m | 1146.90×209.07m |

- 실제 프레임: 양 기기0.15/.8초 PNG를 열어 날짜/5종 숫자·단위의 같은 행과 다음 accent 여유를 확인했다.11 natural GPS1에서 map/marker/compass/footer가 보이고 날짜00:05:33→34;18 재촬영은GPS0으로 stale map/marker/footer 없이 날짜/5종--와00:22:18→19 진행을 확인했다. 현재 stationary blue roads와 전체 사용자 배치 수락은 별도 pending이다.
- 요청/적용 품질: 두 기기 모두 HW only/PIP·HEVC FHD30/HDR off·quality high를 요청했지만 실제는 thermal fair→balanced/fallback(`resource_thermal_fair`)다. 이번 단위/미디어 검사 PASS를 high/no-fallback PASS로 쓰지 않는다. 성공1초 Debug 단일 take의 중지→전체 저장11=5.207s/18=2.784s이며 중앙값·개선율·장시간 stress 주장이 아니다.
- 보존/종료: Debug YYY CAM1.0.2(13) r2 일반실행args=[]·PID11=5591/18=18580 executable/liveness,408source SHA 불변·`git diff --check` PASS. HUD/PIP/layout 변경0,18 전체106keys 차이0.11은94→99keys/13keys(마지막 mode·recovery·pane rotation·video-profile·waveform) 차이가 after-tests부터 있으며 원인/시점을 확정하지 않았다. 현재 기기 값을 보존하고 전후 snapshot을 남겼으며 전체 preference 변화0으로 보고하지 않는다. Photos/원본/queue/DB/cache·다른 WIP 보존, simulator/Git mutation/TestFlight 없음.
- 실행: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter HUDMetricRowLayoutTests`; `python3 /private/tmp/SG2801-devlogs/HUDGAP1004/run-hudgap.py build r1|r2`; `run-native-gap.py <11|18> r2`; physical UI runner `orientation 11 landscape` 및18 같은 selector 두 시도; `run-save-r2.py 11|18`, `verify-resumed18.py`, `continue-cool18.py`, `restore-ordinary-r2.py`, `final-stable-r2.py`, `finalize-hudgap-v2.py`를 python3로 실행했다. 실제argv·exit·시간은 루트 및 saved 디렉터리의 `commands.txt`·`execution.jsonl`에 있다.
- artifact: `/private/tmp/SG2801-devlogs/HUDGAP1004/verification-status.md`·`accepted-results.json`·`source-bounded-reuse-r2.json`·`final-source-readback-r2.json`, native11/18-r2 xcresult/summary/attachments·cross-aspect TXT, actual UI11 xcresult/pose TXT와18 중단 로그, `saved-r2/`·`saved-resume-r2/`·`saved-cool-r2/`의 report·media-validation·host-media·frames·metadata, `saved-frame-review-r2.json`·`short-recording-benchmarks-r2.json`·`ordinary-and-preferences-readback-r2.json`·`preference-differences-observed-r2.json`·read-only review들. 전체 HUD/실제 주행은 HUDINT1004에, 새 원본 오디오 실패는 아래 A18MIC1005에 유지한다.

## A18MIC1005 — 아이폰18 첫 가로 촬영 원본 오디오 손실 관찰 (2026-10-05)

- 후속(CRITFL1005): nominal/high·AirPods dualRoute에서도 재현해 독립 take의 원본 Photos 연결 누락을 수정했다. video-only stage 재생성과 raw/압축packet/Photos identity 보존은 양 실기기 native PhotoKit 검사 PASS. 최종 built-in route 실제 두 take도6Photos audio1 PASS이지만 AirPods 입력이 unavailable여서외부 연결 후 재녹음은대기다. 상세구현/근거는위CRITFL1005와`/private/tmp/SG2801-devlogs/CRITFL1005/accepted-results-r5.json`·`audio-recovery-review-r4.md`에 있다.
- 확인: 첫 actual18 launch는 report 없이 대기했고 명시적 process resume 후1초 take를 수행했다.5Photos 저장 후 `IP11OPT001.missingAudio`로 실패했다. native diagnostics의 camera original 두 MOV가 audio track/sample0이며 host로 복사한 첫 MOV도 ffprobe audio0이다. coordinator가750ms grace 뒤 front/back route를 제외하고 unspecified PCM만 수신한 근거가 있다. 최종 mix가 한 route로 처리됐다는 사실은 원본 방향별 오디오 계약을 충족하지 않는다.
- 재촬영: 녹화/저장 종료 후 테스트 preview를 중단하고 새 process로 한 take를 수행했다.3Photos 모두 audio1·A/V timing/PTS/full decode/role/job 검사 PASS. 다만 thermal은여전히fair·quality balanced이고 첫 손실의 원인/해결로 확대하지 않는다. 이전 동일 route 성공, 첫 실패, 새 성공을 함께 보존했다. 두 카메라 audio callback의 admission 시점/수신 경로를 더 좁혀야 하며 오디오 검사 기대치를 낮추지 않았다.
- 근거/명령: `/private/tmp/SG2801-devlogs/HUDGAP1004/saved-resume-r2/`·`saved-cool-r2/` report/diagnostics/native resource readback/host-media, `failed18-asset0-ffprobe.log`·`audio18-readonly-review.md`. `verify-resumed18.py`·`continue-cool18.py`의 실제 실행은 해당 `commands.txt`·`execution.jsonl`. 첫 실패5개와 새 성공3개 Photos 및 작업 큐를 유지했다. 정상 온도/foreground resume에서의 원인·수정 검증은 pending이다.

## SOAK301005 — 2026-10-05 아이폰11 장시간 실촬영 시작 근거

- 요청: 영상지원모드별실30분녹화/합성·사진총100회 후 이번run생성Photos만삭제. 아직실촬영전체완료아님.
- 기기: iPhone11Pro/iPhone12,3, iOS27.0.1(24A446); preflight available_modes Video/DualCapture/MultiPhoto/DualAspect/Creator/Photo/Portrait. 충전95%, free198246400000bytes, thermal1(fair).
- 준비: 고정DD `/private/tmp/HZBLK92301-device-derived` Debug1.0.2(13) build-for-testing최종r4 PASS·source411파일freeze. 신규Debugopt-inlongrun만; distributionguard비활성. first build helper SDK typo와 Optional string 변환오류는수정후재빌드.
- native safety: `cleanup-safety-native11-r1.xcresult`,2PASS/0FAIL/0SKIP; 빈/중복/없는exactID삭제거부후Photos개수불변·원본/처리job소유ID분리. native는장시간실촬영통과를대신하지않음.
- 실행: `python3 /private/tmp/SG2801-devlogs/SOAK301005/run-all.py`; 영상Video/DualAspect/MultiCameraPIP/CreatorPIP 각1800초, HEVC FHD30fps, requested/appliedformat별도. 사진Photo34/Portrait33/MultiPhoto33(합계100shutter), 현재효과보존·native direct-save/identity및durablejob구분. 사용자시뮬레이터/다른기기미요청,11만.
- 근거: `/private/tmp/SG2801-devlogs/SOAK301005/` commands.txt/execution.jsonl/run-plan.json/host-state.json/source-built-current.json/request.diff/preflight/measurements.json/preferences11-before.plist. fullmovie/photos원본Macexport없음;exactPhotoKit原資源streaming+boundedthumbnails. 실패미완료소스/자산은보존;allcompleted+IDreadback전에는삭제하지않음.

- 1차 Video 실30분: original run `903A9A50-7100-41FE-8ACD-17809F0D9678` native duration1800.235s/54016video frames/audio start0,end1800.235. stop gate120s가4:3 re-export를못기다려probe만failed; 실패원본report/diag보존. same job의native촬영시각·session·continuous60heartbeat 연결→r7 recovered run `11F8E781-65EC-48A1-B164-DA366289BF6C`, 재촬영없음. source-before→r4/r7 각각411manifest보존. 개발앱update의container이동으로r6파일guardfailed후r7존재검사만같은UUID상대경로로이동, priorcanonicalpath의Photoshashfilename은그대로검증.
- Video Photos2개actual1800.2367s/54016samples/30.0049fps/1440×1080/오디오span1800.235s/gap<1e-12s/fallback0/streamdecode6샘플씩PASS. 12JPEGcontact-sheet 눈검수:원본/denoise모두밝은책상·방향정상,검은/빈샘플없음. 원본codecavc1(14.2468Mbps) vs요청HEVC,processedhvc1(5.2990Mbps):실제포맷차이를기록하며codec보존통과로확대하지않음. stop→crop약253s, denoise비디오render843.664s;오디오/최종save별정확시간추가readback대기. integrity는화질향상/전체프레임육안검수를뜻하지않음.
- 2차 DualAspect 실제1800초촬영진행. 첫take원본/Photos/denoise자료보존, 전체영상4모드/사진100회완료전삭제하지않음. 명령 `python3 /private/tmp/SG2801-devlogs/SOAK301005/run-all.py`는accepted-runs ledger로완료Video를건너뜀. bounded썸네일만12개복사(fullmedia Mac copy없음). 근거 `video-video-recovered-r7/measurements.json`, `thumbnails/contact-sheet.jpg`, `accepted-runs.json`, `first-take-journal-r4.json`, `first-longrun-r4-owned-through-finalizer.jsonl`, `longrun-build-r7.log`.


### SOAK301005 — 장시간 중간 readback 및 재시도 원인

- 장시간 진행 갱신: Video의 동일 실제30분 take 원본/denoise Photos2개 구조 및 12 bounded JPEG 확인 완료. 원본avc1 vs 요청HEVC 차이는 별도 기록. MultiCamera 실제1803.0초/60 heartbeat, 앞뒤 원본+PIP/HUD 합성 Photos3개 약1800.13~.15초/HEVC/1080×1920/약30FPS/audio1 구조 검사 완료. PIP6표본은 유지되나 지도 화살표가 초기표본 이후 없어 HUD timeline 1개와 stale 정책 원인 조사 중; 전체 HUD 지속 표시 통과로 확대하지 않음.
- DualAspect 1차: native1800.248333초·54002frames·HEVC1920×1080@30 원본3,083,293,094B를 Mac exact backup/ffprobe/hash로 보존. generic4:3 crop480MB가 정체되어 staging/job/Photos 전에 finalization 미완료, 비수락. shared DualAspect는 이미 durable 두 role crop을 수행하므로 CameraCaptureService generic crop에서 제외하는 좁은 수정 적용(readback 완료). 현재 r7 촬영/사진 작업 중에는 build/install을 하지 않고, 모두 정착 후 r8 실30분 재시도 예정.
- 호스트 파일 접근: Documents 소스 __open 대기가 길어 임시폴더에서 동일 설치 r7의 binarySHA/manifest/기기 executable path를 확인해 독립모드 촬영만 이어갔다. 접근 재개 후 pending patch 실제 적용을 확인했고 원인(iCloud/TCC 등)은 미확정. 관련 실패자료 보존. CreatorPIP 실제30분 촬영 진행 중, 다음 Photo34/Portrait33/MultiPhoto33. 전체 미완료이므로 Photos 삭제 없음.
- 명령/산출물: `python3 -S /private/tmp/SG2801-devlogs/SOAK301005/run-installed-r7.py`, `status.py`, `collect-thumbnails.py video-dualCapture-r7`; `video-dualCapture-r7/measurements.json`, `video-dualCapture-r7/thumbnails/contact-sheet.jpg`, `multicam-longrun-review-r7.md`, `dual-aspect-crop-review.md`, `dual-aspect-r7-failed-finalization-original.mov`, `dual-aspect-r7-original-backup-ffprobe.json`, `dual-aspect-r7-original-backup.sha256`, `installed-r7-provenance.json`, `host-observations.jsonl`. MultiCamera 중지→idle 37.056초, 중지→원본 Photos 38.661초, 중지→모든 출력 2189.218초, 전체 cycle 4064.152초(저장본 읽기 검증 포함). thermal serious2에서 품질 축소·생략 없음, 완료시 peakRSS173.1MB.

- HUD 추가 원인 확인: exact MultiCamera job의 HUD timeline은 실제 GPS state 1개이며 commonStart보다2.9525초 앞선 sample. 마지막 입력 뒤10초 stale 정책으로 media 약7.05초부터 지도 state가nil, map snapshot/renderer가 지도·방향 화살표만 숨기며 날짜/거리 HUD는 계속 렌더한다. 6개 표본과 일치하여 compositor 손상으로 단정하지 않는다. 실제 위치 callback/수락 sample이 이후 들어오지 않은 이유는 per-location diagnostic 부재로 미확정. 이동 중 지속GPS/지도 품질 검증은 이번 정지 실촬영으로 통과 처리하지 않음. 근거 `video-dualCapture-r7/hud-persistence-cause-r7.md`, `visual-review-status.json`.

- CreatorPIP 실제30분 촬영 종료: r7 run `88B699DD-41D4-45CF-98CD-83EC42F2FBE4`, heartbeat60/마지막1806.1초(시작 countdown·writer 지연 포함; actual 저장본 duration은 완료 후 별도 검증). exact job `3503F802-8F68-452B-9C8A-F13A49BFC393`는 Take-61B2E1AE-482C-4C8E-8BC6-182DE6BC5843 journal로 readback 일치. 중지→idle103.734초/중지→원본Photos106.952초, original PHID2개 저장. PIP 요청·bitrate6842880/foreground-completiontrue/background-enabletrue/HUDnil. 합성·최종 Photos 검증 아직 진행중으로 전체 모드 통과나 삭제를 수행하지 않음. 근거 `video-creator-r7/latest.json`, `creator-own-journal-r7.json`, `creator-own-output-files-r7-1.json` (ClearScene WAV139,396,096B/00:04:25Z metadata; 이는 유효 오디오 검증이 아닌 처리 관찰).

- HUD 정지 cadence 검토(읽기 전용): rideHUD 위치 profile은 bestForNavigation·distanceFilter1m·fitness·automatic pause false. 녹화 telemetry append는 CLLocation callback과 시작시1회뿐이며 주기 refresh는 없다. 정지 중 callback 지연과10초 만료 정책이 충돌할 구조적 가능성은 기록하되 실제 callback 미발생 원인으로 확정하지 않음. 소스/기기/설정 변경 없음; `video-dualCapture-r7/hud-persistence-cause-r7.md` 추가 절 참조.

- 성능 측정 조건: r7 실제 SwiftDriver 컴파일 명령의 `-Onone` 및 개발용 Debug probe 실행을 확인했다. 장시간 합성 소요 시간은 이 Debug 조건의 실기기 측정값이며 TestFlight Release 성능과 동일시하지 않는다. 증거 `benchmark-build-condition-r7.json`, `longrun-build-r7.log`. Creator ClearScene WAV는139,396,096B(00:04:25Z)→336,580,096B(00:11:48Z)로 증가했고00:25:45Z audio-finalMix.mov518,524,538B 생성, 이어서 큐 합성 진행률 .22→.59 증가. 파일 크기/완료 관찰을 최종 Photos 오디오 검증으로 확대하지 않음.

### SOAK301005 — Creator30분 완료·사진 단계 시작

- Creator actual run `88B699DD-41D4-45CF-98CD-83EC42F2FBE4`, job `3503F802-8F68-452B-9C8A-F13A49BFC393`: front/PIP/back Photos3개가 모두 HEVC·1080×1920·약30FPS·1800.23~1800.26초, audio track1·coverage99.999% 이상·PTS/DTS regression0·bounded nonblack decode6개씩. exactPHIDs는 accepted-runs 및 원 report 보존. Creator 실제 HUD configuration nil, PIP만의 검증임.
- start6.027초(3초 Creator countdown 포함), stop→idle103.734초, stop→originalPhotos106.952초, stop→all outputs3508.419초(58분28초), 전체cycle5501.084초(91분41초; 최종 파일 readback 포함). 성능은 Debug/-Onone 실촬영 조건으로 기록하며 Release/TestFlight 속도로 일반화하지 않음.
- 실제 ≤320px JPEG18개(각 영상6개)를 확인: PIP6개 모두 유지, 표본의 명백한 검은 프레임 없음. 고정된 책상 장면은 샘플 전체에서 옆으로 보이며 실제 손 회전 교정/사람 인물 화질/모든 영상 프레임/오디오 청취를 통과한 것으로 보지 않음.
- Photo34회 완료·원본/보정HEIC68개(4032×3024) 구조 PASS; stop→saved2.726~6.519초. Portrait33회 완료·HEIC66개(4032×3024) 구조 PASS; stop→saved4.797~7.485초. MultiPhoto33회는 진행 중. 전체 완료 전 Photos 삭제 없음.
- 실행: `python3 -S run-installed-r7.py`, `python3 -S collect-thumbnails.py video-creator-r7`, `python3 -S collect-thumbnails.py photo-photo-r7`, `python3 -S status.py`. 산출물 `/private/tmp/SG2801-devlogs/SOAK301005/video-creator-r7/measurements.json`, `thumbnails/contact-sheet.jpg`, `visual-review-status.json`, `photo-photo-r7/measurements.json`, `photo-portrait-r7/measurements.json`.

### SOAK301005 — 사진67회 실제 저장 검수·멀티포토 합성 미지원 사례

- Photo34→68 IDs, Portrait33→66 IDs: 촬영별 원본/보정본 job·asset ID set이 report/saved_asset/thumbnail manifest/accepted-runs 사이에서 일치. 중복·누락0, 전부4032×3024 HEIC/public.heic. ≤320px 표본134개 contact sheet 확인, 명백한 공백/검정 이미지 없음. 정지 책상·거치대 장면이며 사람 인물 조명/마스크 화질 검증 아님. 독립 검토 `photo100-ownership-review-r7.md`.
- MultiPhoto r7 첫 실제 셔터 take `F76F8F37-6D8A-432A-8F46-AAE035EB808A`: 후면3원본은 Photos에 저장됐지만 각 singleton phase로 capture PTS spread2.054108833초. kind=sequential/isExactSimultaneous=false/strategy=unavailable이며 calibratedUltraWide 정확동시 합성은 blocked. 이 strict guard를 완화하거나 동시 촬영 성공으로 이름만 바꾸지 않음. 원 report는600초 합성 gate timeout failed, measurements는 최초 timing row 전이므로 빈 배열.
- 좁은 Debug 검사 보완: preserved failed phase0/33요청/0완료/1 UUID job/3 exactID + same durable journal·실제 PHAsset 읽기로 그 첫 셔터 원본을 검증하고 새 셔터32회만 이어서 총100 실제 시도를 유지. requested_contract_completed=false 및 photo_composition_unavailable를 별도 기록; test plan completed는 모든 요청 합성 통과의 의미 아님. 기능/UI/원설정/동시성 guard 변경 없음.
- 최종 삭제 전 이번 report의 false-contract job만 exact verified ID와 per-take lock으로 대조하고 `.SOAK301005-<id>` 숨김 디렉터리에 이동하여 원본/manifest는 보존. 자동 재시도가 삭제한 Photos를 다시 만들지 않도록 test-owned queue만 격리하며 사용자 큐는 유지.
- 근거 `/private/tmp/SG2801-devlogs/SOAK301005/multiphoto-own-manifest-r7-2.json`, `multiphoto-block-cause-review-r7.md`, `photo-multiPhoto-r7/measurements.json`, `r7-multiphoto-failure-preserved.json`, `before-r8/`, `continue-photos-dual-r8.py`. 이번 r8은 Debug/-Onone·실기기용 직렬 build/install 후 사진32회와 DualAspect 실제30분을 진행한다. 전체 완료 전 Photos 삭제 없음.

### SOAK301005 — 사진100회 완료·마지막 DualAspect30분 재검증

- 실제 셔터 합계100(Photo34/Portrait33/MultiPhoto33), Photos 사진233개. MultiPhoto r8 report `41F064CC-CCA0-4988-873E-C805AB4A2EBB`는 새 셔터32회+기존 r7 첫 셔터1회 재조회이며 추가 재촬영 아님. 후면3원본×33=99개가 실제4032×3024 JPEG/public.jpeg로 읽혔고 validation99/99. 사진 코덱 선호 HEIF가 센서 원본을 HEIC로 저장했다고 해석하지 않음.
- MultiPhoto 정확동시 합성33건 모두 requested_contract_completed=false, full_photo_contract_completions=0, unavailable_photo_compositions=33. 이 photo test plan의 완료는 전체 합성기능 성공이 아니라100실제시도 및 저장 원본 검사의 완료이다. 기존 first-shutter raw failedreport/manifest와 capturedAt/phase timings/정확PHIDs 보존.
- MultiPhoto 새32셔터 stop→saved min3.238/median3.544/max3.685초; 기존 첫 셔터 재검사 시간은 촬영 벤치마크에서 제외. 최종 peakRSS157.7MB·thermalfair. 전체Photo/Portrait 원본+보정134개와MultiPhoto 원본99개가 중복없는allowlist로 묶임.
- r8 직렬 Debug build-for-testing29.93초 성공·install/실제 이어촬영. production 변경은 DualAspect genericcrop 제외, 나머지 변경은 Debug 명시opt-in 검사/소유검증·실패원본 보존archive. 현재 DualAspect actual1800초 새 녹화 진행, 전체테스트미완료이므로 Photos 삭제 없음.
- 산출물 `/private/tmp/SG2801-devlogs/SOAK301005/photo-multiPhoto-r8/measurements.json`, `installed-r8-provenance.json`, `source-built-r8.json`, `longrun-build-r8.log`, `photo-continuation-guard-review-r8.md`, `benchmark-summary.json`. `python3 -S continue-photos-dual-r8.py`, `python3 -S collect-thumbnails.py photo-multiPhoto-r8`, `python3 -S summarize-measurements.py`.

### SOAK301005 — 모드별 30분·사진100회 최종 검수와 삭제 대기

- iPhone 11 Pro/iOS 27.0.1, Debug 1.0.2(13)/Swift -Onone 기준. 지원 영상 4모드(Video, MultiCamera PIP/HUD, Creator PIP, Dual Aspect)의 실제 1800초 촬영·저장본 검사를 수행했고, 사진은 Photo34/Portrait33/MultiPhoto33의 실제 셔터 총100회다. 시험계획 7개 완료와 제품 출력 계약 전체 통과는 구분한다. 사진233개·영상11개, 고유 Photos 자산244개. 원본/합성 영상66개 대표 프레임과 사진233개 축소 저장본, 총299개 bounded image를 확인했다. 전체 프레임·원해상도 화질·청취 품질·실제 사람 인물 효과·이동 GPS는 통과 범위에 포함하지 않는다.
- r8 Dual Aspect run D8472E31-09F7-43D9-853A-F7A54E892A8C/job133F0F51-7340-4C93-9A74-0B7148446541: 1801.2초 마지막 recording heartbeat, 실제 저장 원본1800.381667초·가로1800.383333초·세로1800.381667초. 세 자산 모두 HEVC/hvc1·약29.997fps·54,006 video samples·오디오1·A/V coverage 약100%·DTS/PTS 역행0·6/6 decode/nonblack. 원본과 가로1920×1080; 세로606×1080. fullView 세로 출력은 모든6표본에 상하 검정 여백이 있으므로 요청1080×1920 해상도 유지 또는 세로 꽉찬 화면 통과로 확대하지 않는다. outputSize의 source displayRect 최대 높이1080 제한과 일치하며 별도 제품 수정은 하지 않았다.
- Dual Aspect 중지→idle12.990초, 중지→원본 Photos13.346초, 명시적 큐 실행597.073초, 중지→모든 출력611.095초(10분11초), cycle2472.770초(저장본 검사 포함). peakRSS270.2MB·완료 시 thermal serious2. generic aspect crop을 이 모드에서 제외한 production 수정 후, 이전처럼 staging 전에 멈추지 않고 실제30분 재시험에서 두 파생 출력과 원본 Photos3개 저장을 확인했다. 실패한 r7 원본3GB/해시·ffprobe는 보존했다.

| 영상 모드 | 실제 30분 저장 자산 | 중지→모든 출력 | 결과·제한 |
| --- | ---: | ---: | --- |
| Video | 2 | 전체 시간 미확정; crop 약253초, denoise render843.664초 별도 | 같은 r4 실제 take를 r7에서 재촬영 없이 readback. 원본AVC/보정HEVC로 코덱 유지 통과 아님 |
| MultiCamera PIP/HUD | 3 | 2189.218초 (36분29초) | PIP6/6 유지. GPS timeline1개가 TTL10초 후 만료되어 약7.05초 뒤 지도/화살표 누락 |
| Creator PIP | 3 | 3508.419초 (58분28초) | PIP6/6 유지, HUD plan 없음. 정지 장면의 옆으로 보이는 방향을 실제 손 회전 수락으로 확대하지 않음 |
| Dual Aspect | 3 | 611.095초 (10분11초) | 원본/가로1920×1080, 세로606×1080·fullView 여백. 자동 파생 저장이 아니라 실제 명시 큐 실행도 포함 |

- Photo34→68HEIC, Portrait33→66HEIC, MultiPhoto33→99JPEG. MultiPhoto는 순차 rear3 singleton 구성에서 정확동시 합성33/33 unavailable/full contract0; 이를 성공으로 바꾸거나 실제 동시 촬영으로 위장하지 않았다. 첫 r7 셔터 원본3개는 journal·실패 phase·정확 assetID로 r8에서 재조회하고, 새32셔터만 진행했다. 첫 실패 report에는 shutter timing row가 없어 첫 촬영 소요 시간은 벤치마크에 포함하지 않았다.
- 삭제 시작 전 final-review-gate.json에서7개 runID, actual100shutters,244고유자산 및299 bounded image 검수 근거를 대조했다. cleanup manifest는 완료 report 경로만 담고 native 쪽에서 job→validated Photos ID를 재검증한다. native는 테스트 소유 blocked MultiPhoto33건을 .SOAK301005-<UUID> 숨김 archive로 이동해 원본/manifest를 보존하고, 이후 삭제한 사진을 자동 재생성하지 않게 했다. 사용자 큐는 격리/삭제 대상이 아니다.
- 현재 정확244개 PHAsset 삭제 요청이 performChanges 응답을 기다리고 있다. iOS 확인창 여부를 기기에서 확인하도록 요청했다. deleted_count/remaining_count readback 전에는 삭제 완료가 아니며, 일반 앱 복귀·설정99keys 비교도 삭제 후 실행한다. 최근 삭제된 항목의 영구 제거 및 용량 회복은 수행/검증하지 않았다.
- 실행: artifact 작업폴더에서 python3 -S continue-photos-dual-r8.py, collect-thumbnails.py video-dualAspect-r8, make-contact-sheets.py video-dualAspect-r8(번들 Python/Pillow), summarize-measurements.py, cleanup-completed-soak.py. 전체 argv/exit/duration은 commands.txt와 execution.jsonl. 산출물 /private/tmp/SG2801-devlogs/SOAK301005/의 accepted-runs.json, benchmark-summary.json, final-review-gate.json, video-dualAspect-r8/measurements.json 및 thumbnails/contact-sheet.jpg, cleanup-manifest.json, cleanup-exact-asset-allowlist.json, cleanup-test-failure-archives.json. 소스/사용자 WIP 및 실기기 실패 증거 보존; simulator/Git/TestFlight 작업 없음.

- 삭제 대기 중 Mac iPhone 미러링(com.apple.ScreenContinuity)을 실제 확인했다. 대상은 iPhone 11 Pro이지만 화면에 “iPhone 카메라 사용 중 / iPhone 카메라가 더 이상 사용되지 않을 때 iPhone 미러링이 연결됩니다.”가 표시되어 원격 시스템 확인창 접근이 불가했다. 실제 기기 삭제 확인창 텍스트 자체는 관찰하지 못했으므로 prompt가 보였다고 단정하지 않는다. native는 deleting_verified_test_assets에서 performChanges 응답 대기이며 삭제 완료 metric 없음. cleanup native run AAF2C839-F04E-4F22-B34F-8A464B14A5B7의 기존 report를 먼저 조회한 뒤 이어간다. 호스트900초timeout은 PhotoKit 요청 취소/실패 증거가 아니며, 기존 요청이 완료됐는지 확인하기 전 새 delete를 요청하지 않는다. pending-photos-delete.json에 exact244개·기존run/path·복귀 미완료를 남겼다.

### SOAK301005 — 2026-10-05 RELPKG1005에서 삭제 완료 readback

- 기존 PhotoKit 작업을 중단하거나 새 삭제를 요청하지 않고 `Documents/SOAK301005/AAF2C839-F04E-4F22-B34F-8A464B14A5B7/measurements.json`을 재조회했습니다. 최신 상태는 `completed/cleanup_completed/failure=none`이며 `verified_test_assets_deleted`에 requested244/deleted244/remaining0/readbackverified가 확인됐습니다. 기존 사용자 큐·원본·실패 archive는 보존했습니다. 최근 삭제된 항목 영구 제거는 하지 않았습니다.
- 실행: `xcrun devicectl device copy from --device 00008030-001628201AD2802E --domain-type appDataContainer --domain-identifier com.taption.shotguide --source Documents/SOAK301005/AAF2C839-F04E-4F22-B34F-8A464B14A5B7/measurements.json --destination /private/tmp/SG2801-devlogs/RELPKG1005/cleanup11-third.json --timeout 30`. 삭제 완료에 따라 후속 native 검사를 진행할 수 있습니다. Video 코덱·DualAspect 크기/여백·MultiPhoto 정확한 동시합성 등 제품 계약 검증은 별도로 남깁니다.

## SHMUTE1005 — 사진 셔터 무음 설정과 시스템 지원값 검증 (2026-10-05)

- 요청·범위: 사진 셔터 무음. 일반 Photo/Portrait/초점 스택이 공유하는 `CameraCaptureService.makePhotoSettings`와 MultiPhoto의 준비/실제 촬영 설정에 적용했다. 저장소의 실제 `capturePhoto(with:delegate:)` 두 호출 모두 공통 설정을 통과함을 검색·리뷰했다.
- 원인·구현: AVCapturePhotoSettings의 무음 기본값은 false였고 기존 코드에 설정이 없었다. CameraHardwareKit/PhotoShutterSoundConfiguration이 요청마다 해당 output의 `isShutterSoundSuppressionSupported`를 읽어 지원 시만 `isShutterSoundSuppressionEnabled=true`로 설정한다. 요청/지원/적용/미지원 사유를 단일 사진의 `photo_shutter_sound_configured`, 멀티포토의 `photo_settings_prepared`/`photo_request_begin`에 기록한다. 출력 객체를 바꿨을 때도 이전 준비값을 믿지 않는다.
- SDK·공식 문서: iOS18/macOS15부터 제공되며 프로젝트 최소OS26보다 이전 API다. 지원=false일 때 enabled=true로 capture하면 NSInvalidArgumentException을 던진다는 SDK 계약을 근거로 강제 활성화를 하지 않았다. `sdk-shutter-sound-contract.txt`와 Apple 공식 `isshuttersoundsuppressionenabled.md`/`isshuttersoundsuppressionsupported.md` 사본 보관. 공식 링크: https://developer.apple.com/documentation/avfoundation/avcapturephotooutput/isshuttersoundsuppressionsupported 및 https://developer.apple.com/documentation/avfoundation/avcapturephotosettings/isshuttersoundsuppressionenabled .
- 빌드: `python3 -S /private/tmp/SG2801-devlogs/SHMUTE1005/run-validation.py build` → 고정 DerivedData, jobs4, Debug, generic/platform=iOS `build-for-testing`; **TEST BUILD SUCCEEDED**, 37.206초. 빌드 전후 412소스 hash 일치. Debug1.0.2(13), 실행 파일 hash/전체 소스 근거는 build-provenance.json/source-built-all.json. TestFlight 업로드 근거가 아니다.
- host: 같은 스크립트 `host` → 실제 AVFoundation 객체에서 HEIF/JPEG 두 코덱 설정 확인. macOS의 미지원 output에 미리 켜진 무음을 안전하게 false로 지웠고 uniqueID/format/4032×3024/quality 유지. 컴파일/실행 exit0. iPhone 지원이나 실제 무음의 대체 근거로 사용하지 않는다.
- 아이폰18 Pro Max: 같은 스크립트 `native18` → iOS27.2(24B5089g), native XCTest **2PASS/0FAIL/0SKIP**, 7.618초. HEIF(hvc1)/JPEG 모두 requested=true/supported=false/enabled=false/reason=system_not_supported. 설정된 capture session 없이 만든 실제 OS의 AVCapturePhotoOutput/PhotoSettings readback이며 4032×3024/quality3/flash 설정·uniqueID·format 보존을 확인했다. 새로운 실촬영/Photos 저장/청취 시험은 수행하지 않았고 **현재 기기에서 무음 성공은 아님**.
- 설치·사용자 설정: 같은 빌드 설치, native 시험 후 인자 없는 일반 앱 실행 복귀 확인. preferences18-before/after107keys이며 changed_keys=[]; 사용자 설정 덮어쓰기 없음. native 로그에서 기존 MapLibre `MDB_MAP_FULL` 및 Watch앱 미설치 메시지도 관찰했으며 셔터 설정 테스트의 실패나 앱 전체 기능 통과로 해석하지 않았다.
- 아이폰11: 기존 SOAK301005 cleanup UUID AAF2C839-F04E-4F22-B34F-8A464B14A5B7을 정확한 경로에서 재조회했다. 호스트900초 대기 만료 후에도 native running/deleting_verified_test_assets, verified_test_assets_deleted0행. 진행 중인 PhotoKit 요청을 보존하기 위해 앱 종료/새 빌드 설치/이번 native시험을 하지 않았다. 중복 삭제 없음; 이전244개 삭제 완료나 일반 앱 복귀를 주장하지 않는다.
- 코드 리뷰·한계: 별도 읽기 전용 리뷰로 두 capture/준비 경로와 미지원 예외 회피 확인. 초기 availability 우려는 iOS/macOS26 최소 플랫폼 선언과 API18/15 근거로 closed. 공통 설정을 넣은 코드/검증은 완료했으나 시스템 미지원인 현재18의 실제 무음과11 촬영 검증은 미완료로 temp.md에 유지했다. simulator 생성/다운로드, Git 정리·커밋·push, 배포 없음.
- 산출물: `/private/tmp/SG2801-devlogs/SHMUTE1005/`의 commands.txt, execution.jsonl, request.diff, source-before.json/source-built-all.json, device-build-for-testing.log, native18.xcresult/native18-summary.json, settings18-readback.json, host-readback.json, preferences18-delta.json, code-review.md, validation-result.json. 두 native 테스트 이름과 전체 명령은 commands.txt, 실행 수치는 execution.jsonl에 있다.


## LOG11O1005 — 아이폰11 로그 기반 수정·최적화, 실기기 재검증 대기 (2026-10-05)

- 결과: 오류 원인별 수정7파일·독립 리뷰·host3PASS·최종 기기용 TEST BUILD SUCCEEDED. 아이폰11 실제 실행/저장/성능 개선은 아직 확인하지 않았으므로 요청 ID는 temp.md에 유지한다. 사용자 WIP·설정·기존 Photos·큐·대기 삭제 보존; simulator/Git/배포 없음.
- 기기 로그: iPhone11Pro/iPhone12,3/iOS27.0.1의 camera11-before.jsonl 21,654,728bytes/40,198행/깨진행0, UTC2026-10-04T18:59:04Z~2026-10-05T02:41:40Z. MultiPhoto33회 동일 hardwareCost2.0626862 초과 및 AVFoundationErrorDomain -11872 runtime66건. 이 수를 startRunning 두 번 호출 증거로 확대하지 않는다. Portrait1128×1504 NV12에서 pool_allocation158개 sampled log·누계750 failures; old 로그에 CVReturn이 없어 threshold 초과인지 다른 allocation 실패인지는 미확정.
- MultiPhoto 수정: 실제 multi-role committed graph hardwareCost>1만 최대16개의 service-local queue-confined cache에 기억. roles/deviceIDs·global/role별 요청 dimensions/maxPixels·선택 format순번/video subtype/크기/fps ranges/30fps·rotation·지원/선택 photo dimensions를 exact key로 구분. 이후 동일 구성은 single-role 순차 원본 촬영으로 보내며 transient pressure/timeout은 기억하지 않는다. partial success 이후 예산 초과도 남은 역할을 순차 처리. capture configure의 reduceHardwareCost 호출을 제거하여 자동 format/원본 크기 저하 방지; single-role 실제 한도 초과는 오류로 유지. 순차 결과는 exact simultaneous가 아니므로 rear3 정확동시 합성 미지원 문제 자체가 해결된 것은 아니다.
- Preview 수정: CameraPreviewCore에 history와 consumer 보유분을 합친 bounded pool 정책을 분리. 기존 history6/warm1/다음copy1의8개에 LUT/Vision/GPU consumer allowance5를 포함하여13개 상한; warm preallocation1은 유지. analysis consumer2도 별도 등록·제거하고 임계값만 갱신해 live pool/history를 재생성하지 않는다. CVReturn·threshold 여부·상한/consumer allowance 실패 진단 추가. host3개는 bounds/default/portrait 여유 검증이며 실제 Vision/GPU 보유 흐름의 통과 증거는 아니다. pool 생성 실패 시 기존 direct allocation fallback은 이번 변경 범위 밖이고 보존했다.
- 합성 수정: CompositedVideoWriter의 immutable video/audio reader sample에 alwaysCopiesSampleData=false를 읽기 시작 전 적용. codec/canvas/FPS/HDR/color/bitrate/audio passthrough 설정은 그대로 유지. 완료 이벤트에 cumulative sample read/writer wait/append/elapsed seconds를 넣어 실제 병목을 구분. 기존 software CPU 경로와 audio_back_pressure899건만으로 전체 지연의 기여율이나 전후 개선률을 확정하지 않는다.
- 리뷰: writer-change-review.md/preview-change-review.md/multiphoto-change-review.md에서 새 동작의 차단 결함 없음. fixture가 XCTest assertion 실패에도 completed JSON을 쓸 수 있다는 지적은 execution_finished로 수정, xcresult가 통과 여부를 결정하도록 명시. pool threshold 회복·여러 renderer 동시 보유·실제 cache 반복 성능은 native 실행이 필요하다.
- 검증 명령: `swift test --package-path Packages/CameraPreviewKit --jobs 4 --filter previewPool` →3PASS/0FAIL. `python3 /private/tmp/SG2801-devlogs/LOG11O1005/run-validation.py build` →r1 explicit self 누락으로7.344초/code65 실패 보존·수정, r2 TEST BUILD SUCCEEDED38.528초, fixture status 보완 후 r3 TEST BUILD SUCCEEDED6.552초, root가 실제 cache 상한 누락을 확인해 FIFO16과20-key 회귀 테스트를 추가한 최종 r4 TEST BUILD SUCCEEDED24.305초. 공통 실제 Xcode 명령은 아래와 같으며 `commands.txt`/`execution.jsonl`에도 기록. `git diff --check` PASS. 최종 Debug1.0.2(13), frozen compiled/resources/tests414 inputs drift0, binary hash는 build-provenance.json.

```sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug   -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HZBLK92301-device-derived   -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation   -allowProvisioningUpdates 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
```

- 실기기 제한: 11은 SOAK301005 exact244자산 PhotoKit 삭제 run AAF2C839-F04E-4F22-B34F-8A464B14A5B7가 running/deleting_verified_test_assets/삭제 readback0행. confirmation extension process는 관찰했으나 삭제창 픽셀은 미관찰. 사용자 조작 질문 대기; 중복 삭제·11 앱 종료·설치 없음. 18은 r2 설치 성공 후 당시11개 보조 native 테스트의 잠금 preflight만169.845초, 본문0. 해당 Xcode만 SIGINT 중단(code75), 일반 앱 launch도 잠금으로 실패. 최종 r4도 설치·apps readback 완료, 설정107→107keys/차이0·덮어쓰기 없음. native 통과·실제 촬영·사진 삭제 완료로 보고하지 않는다.
- 재개 명령: 11의 기존 PhotoKit deleted244/remaining0 응답과 일반 앱 복귀가 먼저 확인되어야 `python3 /private/tmp/SG2801-devlogs/LOG11O1005/run-validation.py native11` 허용(스크립트에 pending guard). 18 잠금 해제 후 보존된 잠금 실패 xcresult/log를 별도 이름으로 옮기고 native18 재실행. native-test-identifiers.json의최종12개는 cache FIFO16/20-key 수명 상한 및 MultiPhoto key/overage 정책·memory-only rear3 반복 촬영, pool/copy/recovery, HEVC Main10 HLG, CPU/GPU720p PIP+HUD benchmark, codec/layout/progress/cancel, portrait/landscape raster 및 delayed AAC 포함. 예정 목록이며 실제 실행0.
- 산출물: `/private/tmp/SG2801-devlogs/LOG11O1005/`의 before/(요청 전414개), source-before.json, camera11-before.jsonl, log-summary-before.json, preview-failures.json, portrait-preview-session.json, processes11.json, cleanup11-before-native.json, request.diff/changed-files, source-built-all.json, build-provenance.json, preview-policy-host.log, device-build-for-testing-r1-failed.log/r2-success.log/r3-success.log 및 최종 device-build-for-testing.log, native18.xctestrun/xcresult/native18-tests.log/preflight-stop.json, install18-final.json/apps18-final.json/preferences18-delta.json, 세 change-review.md, run-validation.py, commands.txt/execution.jsonl, validation-result.json. 전후 실기기 benchmark·최종 기능 통과는 대기.


## RELPKG1005 — 다방면 리뷰·패키지·비용 정리 및1.0.2(14) 배포 — 2026-10-05

- 승인 범위: 누적 WIP 보존, 최대10개 구조 변경(이번 정리8책임), 독립 캡처/미디어/패키지/문서 리뷰·확정 결함 수정, 개발 문서 갱신·완료 항목 정리, main commit/push·clean archive·TestFlight/Internal·웹 확인·인계 프롬프트. App Review 재제출은 변경하지 않음.
- 변경: MultiPhoto finite hardware-cost/정확한 role·device·format·photo·FPS·rotation key/FIFO16를 기존 MultiPhotoModeKit으로 분리. PCM cancellation 전달·한8192frame buffer 재사용·후속 stem 실패 시 이 시도 생성 파일만 삭제. writer Sendable owner로 접근 통일. 제거된 Panorama 활성import audit 정리. 기존 bounded Preview consumer lease·reader copy 제거·HUD geometry·MediaWallClock·셔터 support 정책 통합. hosted test의 직접 package 사본 link를 제거하고 Debug loader를 실제 앱 debug.dylib로 지정하여 중복 class 소유를 없앰.
- 호스트: Preview23·Quality75XCTest+12SwiftTesting·CameraKit490 =600PASS/0FAIL. budget5테스트의 rotation 구분 assertion 추가 후5PASS, PCM cancellation/prefix2PASS. `run-host.py`, `budget-host-final.log`, `audio-cancellation-host.log`, `host-counts.json`. 패키지 audit는 zsh 실행/7manifest·cycle0·금지import0. wrong bash caller 실패도 원문 보존.
- 최종 실기기: round8 iPhone11 Pro/iOS27.0.1 native19PASS·18 Pro Max/iOS27.2beta native19PASS, 각각 중복class경고0·일반실행 복귀·설정 key 차이0. round9는 UI harness만 바뀌었고 앱 SHA가 동일(`c7eb35a9e03b51cafe95a813e2bcca2de229a1b841f136d7bfb44848ef289e53`), native 근거 재사용. 각3take/9JPEG4032×3024·첫 budget rejection1/cache miss1·다음2take cache hit2/추가rejection0·memory-only/Photos 미작성. exact simultaneous는false이며 지원불가를 성공한 동시합성으로 보고하지 않음.
- 실패 보존: 최초18 session_not_running19건중1FAIL은 instrumentation 후 재현 안 됐으나 recovery 결함 수정으로 단정하지 않음. round3 rotation90→0 실제 변경에 따른 legitimate key miss로 cache assertion 실패; fixture의 physical portrait/angle90만 명시하고 production key 보존. round5 app stub loader link 실패→실제 debug dylib loader/직접 사본 제거. round7 UI11 automation mode enable timeout/본문0. round8 UI18 landscapeRight 버튼 hittability1FAIL·세로/Left 화면 확보; reader text 먼저 나타나는 시점 뒤 실제 hittability 최대5초 대기하되 원 assertion·크기·동작 조건 유지한 round9 UI18 1PASS/3pose.
- 보존: 기존 SOAK Photos cleanup은 requested/deleted244·remaining0·verified/completed 확인 후 기기 검사 진행. 사용자 원본/큐/실패 archive 보존. round8 UI18 설정 semantic3개(mode/multicam preview/photo resolution) 차이는 원인 미확정이고 임의 덮어쓰기 안 함; 이후 native/최종UI의 설정 baseline 차이0과 구분. 새 simulator/runtime 없음.
- 범위 제한: synthetic media/native export·GPU foreground·memory-only 실제 캡처는 실제 인물 새Photos/착용 AirPods/GPS주행/손회전/Home·lock OS GPU delivery/Release30분 처리 속도와 별도. 남은 temp ID·pending-validation을 유지함.
- 명령·산출물: `/private/tmp/SG2801-devlogs/RELPKG1005/commands.txt`, `round8/run-validation.py native11|native18`, `round9/run-validation.py build`, `round9/run-ui.py 18|11`, native/UI `.xcresult`, `validation-result.json`, 원 리뷰 및 source snapshot. `zsh Scripts/audit_camera_package_boundaries.sh`, `git diff --check`. Release/Git/Internal 최종 readback은 아래 완료 기록과 동일 artifact를 따름.

- Release·배포 완료: clean main 소스 a3a6491ef5262abca64ccbb705795c84fe41e608/406hash 일치. archive113.010초·export17.530초·upload78.833초/exit0. 앱 및 두 확장1.0.2(14)·iPhone family·Watch 제외·distribution 서명·HealthKit/CareKit 제거·앱 GPU entitlement/profile 일치 PASS. IPA20,560,439bytes, 앱/dSYM UUID42A48857-3263-31B2-8F4E-F98D53ECFB32 일치. Release loadable class4종 각각1회 PASS. stripped 일반 symbol의 nm 최초 검증 실패를 보존하고 같은 archive를 Objective-C metadata 기준으로 재검증했으며 소스 재빌드나 변경 없음.
- TestFlight 완료: Delivery UUID/ASC build ID80c1bca1-b0b2-41ee-8e97-23c1d7e6f289 일치·처리VALID·ShotGuide Internal 관계 포함/IN_BETA_TESTING·ko/en-US 테스트 내용 exact readback. 웹 그룹 목록에서1.0.2(14) 테스트 중, 빌드14 상세에서 내부 그룹/테스터1명 및 모든 그룹 테스터의 접근 가능 설명 확인. 실제 기기14 설치는 검증하지 않음. App Review 제출 변경 없음.
- 최종 UI11 제한: round9 재시도67.724초/runner exit65, 자동화 모드 활성화 timeout/테스트 본문0. 설정99→99·변화0·일반 앱 복귀. 준비 상태 변경 응답이 없어 같은 검사를 반복하지 않음.18 UI1PASS와 native 총38PASS를11 UI 수락으로 대신하지 않음.
- 최종 명령·산출물: python3 /private/tmp/SG2801-devlogs/RELPKG1005/run-release.py, resume-release.py, poll-processing.py, finish-internal-release.py; 정확한 argv는 release-runs.json(인증 값 마스킹). release-verification.json, archive-runtime-ownership.json, upload.log, testflight-api-readback.json, web-readback.json, testflight-internal14.jpg, ShotGuide-1.0.2-14.xcarchive, export/ShotGuide.ipa. 소스 커밋/push 후 문서만 후속 커밋하며 최종 원격 일치·clean은 final-git-readback.json에 기록.

## CRTPVW1005 — Creator 카메라 미리보기 상단 확대 — 2026-10-05

- 원인: Creator prompt geometry가 이미 만든 작은 상단 pane에 저장 영상 비율의 aspect-fit을 다시 적용해 중앙 미리보기가 축소됨. pane만 넓힌 round7 실제 화면은 saved crop 옵션에서 fillsBounds=false라 영상 좌우 여백·상단 빈 공간이 남아 미완료로 판정.
- 수정: single Creator viewport는 전체 pane, camera minY는 action row38pt+4pt 아래로 확대·기존 maxY/prompt 경계 보존. native/LUT 두 경로에서 명시적 aspect-fill. source-fit crop guide는 이 fill 화면에서만 제외; capture resolution/FPS/codec/bitrate·prompt5rows/버튼·다른 모드/PIP/편집pane 유지.38+22의 toolbar 치수는 공유 상수로 기존 값 그대로 사용.
- 실제 화면: iPhone18 round9 UI1PASS, portrait/landscapeLeft/landscapeRight의 영상이 가용 camera pane을 채우며 prompt 경계·조작을 유지함.18 세로 스크린샷에서 상단 메뉴 아래~prompt 위까지 실제 영상/프리뷰 모서리 설정 버튼 확인. iPhone11 최종 UI 검사는 자동화 활성화 timeout/runner exit65·본문0으로 미실행.11 화면 수락만 대기로 남김. injected pose라 실제 손 회전 저장본 수락은 아님.
- 산출물·명령: `/private/tmp/SG2801-devlogs/RELPKG1005/creator-preview18.png`, `creator-preview-screenshots.json`, `creator-preview-review.md`, `round9/ui18.xcresult` 및attachments, `python3 .../round9/run-ui.py 18`. source `ShotGuideCameraView.swift`, `CameraControlsView.swift`, `CameraUIModels.swift`.1.0.2(14) 배포 및 ShotGuide Internal 접근 readback 완료. 확대를 위해 화면 표시만 aspect-fill하므로 센서 시야 일부는 미리보기 경계에서 잘릴 수 있고 저장 해상도/화질은 유지.

## APRV141005 — 앱 심사 빌드1.0.2(14) 교체·재제출 — 2026-10-05

- 요청/원인: 사용자 최신 요청에 따라 심사 대상도 현재 TestFlight1.0.2(14)로 변경. 실제 이전 심사 대상은1.0.2(11)/build ID e5aeff31-df3e-4360-b970-464a57f42362, 심사 제출 ddbe7a1d-2908-455f-8bcd-626e7a56b4a8/WAITING_FOR_REVIEW였음.13으로 가정하지 않고 API·웹에서 확인.
- 수행: 기존 심사 제출을 사용자 승인 범위에서 회수(UI 제출 취소/확인), API COMPLETE와 버전 DEVELOPER_REJECTED 확인. 버전 ID1b13ffbd-7e29-4a09-a338-6057e63c680b의 build 관계를80c1bca1-b0b2-41ee-8e97-23c1d7e6f289로 변경. preReleaseVersion1.0.2/build14/앱6804921457/VALID·expiredfalse·usesNonExemptEncryptionfalse를 대조. 심사 메모1552문자에 Guideline2.5.1 HealthKit/CareKit·심박수 제거, CoreLocation/CoreMotion HUD 설명과 Creator 확대/오디오·MultiPhoto 개선을 반영.
- 보존: 모든 ko/en-US localization attributes, 심사 연락처/demo-account attributes, copyright·releaseTypeAFTER_APPROVAL·플랫폼·버전 정보의 exact before/after 비교 PASS. 영어 화면의 기존 스크린샷6개 유지. 기존 빈 초안1개를 재사용하고 다른 빈 초안은 보존. 앱 소스·배포 archive·Photos·기기·시뮬레이터 변경 없음.
- 최종 제출: 기존 초안66c9721b-55bf-4e97-90e6-e2e1e9a4f5b4에 버전1.0.2(14) 단일 항목 추가 후 UI 심사를 위해 제출1회. submittedDate2026-10-05T05:29:37.541Z(14:29:37KST). API 버전/제출 모두 WAITING_FOR_REVIEW, itemCount1·정확한 버전 관계 및 build14 확인. 웹 receipt의1개 항목 제출됨, 재조회한 제출 상세1.0.2(14)/심사 대기 중/동일submissionID·날짜 확인. Apple 승인 완료는 아님.
- 검증기 보정: 첫 readback의 items GET에서 include=appStoreVersion을 생략해 응답에 관계data가 없었고 matching assertion 실패. 같은 초기 응답에도 버전·제출WAITING_FOR_REVIEW/제출 날짜/항목1개가 기록됨. 초기 근거를 보존하고 include를 지정한 읽기 요청으로만 재검증 PASS; 최종 제출을 반복하지 않음.
- 문서 검증: python3 /private/tmp/SG2801-devlogs/APRV141005/verify-documents.py 및 git diff --check PASS. 현재 개발 문서10개의 로컬 링크 누락0, 배포 소스406개의 archive hash 차이0. 문서만 변경했으므로 기존 Release 검증을 재사용.
- 실행/근거: python3 /private/tmp/SG2801-devlogs/APRV141005/replace-build.py, readback.py; commands.txt와 api-commands.jsonl에 API·UI 순서/HTTP 상태 기록(인증 비노출). review-api-readback.json, review-web-readback.json, review-submitted14.jpg, review-notes.txt, initial-readback/ 및 final-git-readback.json. 완료 APRV141005만 temp.md에서 제거하고 기존 실기기 수락 대기는 보존.

## CRTOVR1005 — Creator 싱글 전체 화면·프롬프터 오버레이 — 2026-10-05

- 요청/원인: 싱글 Creator는 전체 화면을 카메라 미리보기로 쓰고 프롬프터를 겹치며 파란 배경에50% 디밍 추가. 기존 camera pane은 reader와 분할되어 reader 뒤·toolbar/하단 조작부 뒤에 live 영상이 없었음.
- 구현: ShotGuideCameraView의 싱글 camera frame을 safe-area 포함 전체 화면으로 확장. 기존 native/processed preview의 공통 aspect-fill 유지. 기존 프롬프터 위치·5줄·타이머/seek·편집/keyboard·level/grid pane 보존. 배경 tint 위/reader·editor 콘텐츠 아래에 Color.black.opacity(0.5), hit testing disabled를 추가. PIP는 기존 frame/배경을 유지하고 capture/encoding/export 설정은 변경하지 않음.
- 빌드/설치: python3 /private/tmp/SG2801-devlogs/CRTOVR1005/run-validation.py build, generic iOS/고정 DerivedData/jobs4/Debug build-for-testing 두 번 TEST BUILD SUCCEEDED(46.262s/23.162s; 두 번째는 센서 메뉴 접근성 UI assertion 추가). 소스406hash 기록.11 개발 앱1.0.2(14) 설치/readback 및 일반 실행 성공. 제출된14 archive와 다른 로컬 개발 소스임.
- UI 검사 한계: run-validation.py ui11은 runner의 automation 활성화 timeout/exit65·실제 test body0. xcresult summary의 실패1은 runner 초기화 오류이며 제품 테스트 실패1로 쓰지 않음. 재시도하지 않음.18은 잠금(passcodeRequiredtrue) 후 연결4000/usage assertion4016, 설치·UI 미실행. 사용자 준비 질문은 남겼고 임의 simulator 생성 없음.
- 실제 화면: devicectl capture screenshot으로11의 preview11-portrait.png, preview11-landscapeLeft.png, preview11-landscapeRight.png, preview11-pip.png 확인. 세 single 화면 모두 live 영상이 screen 가장자리·toolbar/하단 촬영부·reader 뒤를 채우고 파란 배경에서 camera가 비침. 메뉴 버튼도 하단 오른쪽에 노출됨. PIP는 기존 분할 camera pane/파란 바탕 유지. root 및 독립 Luna 읽기 전용 검토가 같은 화면 결과를 확인함. 가로는 injected pose이며 실제 손 회전 증거가 아님. 화면만으로 touch·keyboard·녹화/저장 통과를 주장하지 않음.
- 보존: ui11 뒤 preference raw delta0. 직접 화면4장 뒤3개 JSON 값의 키 순서만 byte delta(camera.dualAspect.previewConfiguration/camera.lut.regions.multiPhoto/camera.multicam.previewConfiguration), decode 후 semantic delta0. 사용자 설정을 덮어쓰거나 복원하지 않았고 인자 없는 정상 실행으로 복귀. 이전 SOAK PhotoKit 삭제244/remaining0/completed exact gate를 확인한 뒤 검사 시작. Photos·원본·Release·다른 소스 보존.
- 명령/산출물: run-validation.py build/ui11, capture-preview.py11 및 commands.txt·execution.jsonl, build-for-testing.log, build-provenance.json/source-built.json, ui11.xcresult/ui11-summary.json/ui11-readback.json, native preview PNG4장·screen/launch JSON, preferences11-screens-semantic-delta.json, review-notes.md, verification-result.json. 모두 /private/tmp/SG2801-devlogs/CRTOVR1005/. 구현/11 화면 확인과 조작/18 수락 대기를 구분하여 temp ID 유지. 새 커밋·TestFlight·App Review 변경 없음.

## ACTPER1005 — Video·MultiCamera 안정화 적용 및 저장 경계 보완 — 2026-10-05

- 요청/원인: Apple 기본 카메라 Action보다 약하다는 Video·MultiCamera 보고를 조사. Creator Single에서 정규화된 Video 대신 Creator mode를 안정화 정책에 전달하고, MultiCam 출력에 요청을 연결하지 않던 경로를 확인. 안정화 프레임의 single preview route/demand, native preview 모드와 capture 모드의 별도 지원 상태, async startup의 오래된 readback도 보완.
- 구현/구조: 기존 VideoModes/VideoModeRuntime 및 CameraModesKit의 공통 정책·runtime을 사용. Off/Low/Medium/High/Action/Auto 요청과 실제 active를 구분. native preview는 별도 Auto 지원을 읽고 HW only를 기본으로 유지하며, SW + HW는 사용자 명시 선택만 적용. 새 외부 의존성 없이 기존 패키지 안에서 정책·포맷/cache·timeline 책임을 정리.
- 포맷 보존: 같은 선택 센서·출력 치수/FPS/HDR에서 요청 안정화를 지원하는 포맷을 우선. warm retain에도 호환 포맷 존재를 검사하고 plan cache key에 mode raw 값을 포함. 공유 입력도 기존 협상 출력 계약을 유지. 지원 렌즈 자동 교체·해상도/FPS/HDR/화질/bitrate 선제 축소 없음. warm 취소 시 requested/preferred/active 전체를 복원하는 회귀 통과.
- 지연 timestamp 결함: 18 r7 High 짧은 MultiCam 녹화가 첫 저장 프레임 미수신으로 실패. 첫 callback 후 writer-ready clock을 epoch로 삼아 안정화로 늦게 도착한 source PTS를 거르는 경로를 확인. source capture epoch와 bounded audio retention(최대 1024 packet·6초)으로 수정. 실제 AVAssetWriter에 현재 host clock보다 2초 이전 PTS를 넣는 host 재현은 수정 후 통과. 최초 epoch와 writer 준비·전달 지연은 별도 진단값.
- 종료 보완: stop source timestamp 이후 marker까지 양 센서 tail을 대기하며 raw/PIP/Horizon이 같은 atomic video admission 결과를 사용. ignored audio는 Horizon에도 전달하지 않음. 취소 중 sleep spin 방지. 최대 6초/critical 중단을 기록하고 noncritical timeout은 원본·sidecar 보존 후 명시 실패. 마지막 한 audio packet의 경계 교차와 파생 트랙 최종 정렬은 별도 수락 범위.
- lifecycle 보완: isFinishingRecording으로 종료 중 start/record/format/Horizon/rotation을 보호. stop/reset 전체 pending teardown lease는 finalizer waiter 해제 후에도 resetGraph 완료까지 유지하고 새 start가 기다림. 마지막 native fixture는 종료 중 reconfiguration 거부, concurrent reset, reset 뒤 restart session running을 검사. 읽기 전용 독립 리뷰에서 남았던 좁은 경쟁과 중첩 reset→stop deadlock 우려를 재검토해 추가 확정 결함 없음.
- 호스트: 정책/preview route·demand 22 PASS, mode별 format cache 5 PASS, 실제 writer/source timestamp·stop boundary 7 PASS, 총 34 PASS/0 FAIL. 각각 `host-preview-stabilization.log`(13.654초), `host-format-cache.log`(13.010초), `host-timeline-r3.log`(16.493초). 변경 없는 검사는 영향 분석으로 재사용. 처음 timeline 검사 compile 오류와 중간 r2 성공 자료는 보존.
- 최종 빌드: `python3 /private/tmp/SG2801-devlogs/ACTPER1005/run-validation-r12.py build`는 고정 DerivedData/jobs 4/Debug `TEST BUILD SUCCEEDED`, 40.189초. 소스 408 SHA drift 0. 로컬 앱 1.0.2(14)는 앞서 배포·제출한 Release 14 archive와 다른 WIP 소스.
- 최종 실기기: `run-native-r9.py 18`과 `run-native-r9.py 11`을 직렬 실행. 각 2 PASS/0 FAIL/0 SKIP, Xcode 실행 33.960초/25.698초. 요청별 적용·HW only native preview·warm format 유지와 취소/종료/restart 및 실제 raw front/back HEVC 파일을 확인. XCTest runtimeWarnings 0은 기존 MDB_MAP_FULL/SFsymbol/WC console warning 제거를 뜻하지 않음.
- 전환 probe: Off→Low→High→Auto→Action→Off 1회씩의 native 구성·readback 총 시간은 11 약 1255/1479/1451/187/1421/193ms, 18 약 1077/1828/1917/759/805/833ms. 첫 preview 연결·필수 150ms settle·capability 조회까지 포함하므로 production 요청→ready latency나 개선률로 쓰지 않음. 원값·실제 앞/뒤 active·HW cost는 `stabilization-transition-benchmarks.json`에 보존.
- 실제 MultiCam 파일: 11 High 앞·뒤 active 3, HEVC 1920×1080/30fps, video 3.133333/3.100000초(94/93 frame). 18 High 앞·뒤 active 3, 동일 계약/video 3.133333/3.100000초(94/93 frame). 18 명시 선택 UltraWide front+rear Action은 active 5·sensor ID/출력 계약 보존, 동일 HEVC 1080p30/video 각각 2.700000초(81 frame), asset 약 2.710937/2.700000초. 3초 요청에 ±0.35초 native 검사는 통과했으나 정확한 3초 시작·끝 또는 무손실 동기화를 주장하지 않음. 실제 VBR은 장면에 따라 약 7Mbps로 다르며 encoder 정책 보존과 byte-identical bitrate를 구분. AAC 트랙 존재는 확인했지만 청취·AirPods 녹음 수락은 아님.
- 지원 구분: 18의 전면 TrueDepth/Wide에는 enhanced 1080p30 MultiCam 포맷이 없고 UltraWide에는 8개. Action fixture만 명시적으로 UltraWide를 선택했으며 production의 사용자 렌즈를 자동 교체하지 않음. 기본 선택 front Action 미지원/후면 active 5는 기기 전체 미지원과 다름. 11에는 이 조건의 Action 호환 front가 없어 명시 미지원, High raw 저장을 통과.
- single 재사용: 11 `native11-r5` Video·Creator High 실제 파일은 HEVC 1920×1080/약 29.97fps/약 3.10~3.17초, 18 `native18-r6` Action 파일은 HEVC 1920×1080/약 30fps/약 3.04~3.07초. 이 경로의 CameraCaptureService/Controller/FeatureModels·preview 정책 및 기존 mode mapping은 후속 MultiCam 수정의 영향이 없어 `validation-reuse.json`으로 재사용. 18 r5 background/session interruption 실패는 보존하고 사용자 전경 유지 후 같은 source r6 PASS로 분리. 초기 r4 두 기기 각 5 PASS는 당시 정책/preview·Creator/Horizon 회귀 근거이며 최신 MultiCam 저장은 r9 자료를 사용.
- 픽셀/체감 제한: 최종 앞·뒤 파일 6개에서 1초 프레임을 추출해 실제 장면/black frame 아님을 확인. 18 Action의 큰 움직임 프레임에는 강한 블러가 보여 Apple 동등 성능·화질 통과·흔들림 감소율을 주장하지 않음. Apple Camera Action과 같은 밝은 장면·동작의 handheld 대조 촬영은 미응답/미측정. Horizon roll-only/HW off 기존 정책은 그대로이며 live PIP/HUD 합성·오디오 tail/Photos·UI·실제 손 회전은 raw 파일 계약과 별도.
- 보존/readback: 최종 fresh preference 11은 99→99, 18은 107→107, raw/JSON 의미 변경 0. r4~r8 fresh 검사도 변화 0이나 별도 18 r2→r3 이전 baseline delta 9개는 원인 미확정으로 보존. Photos 추가·삭제 0, SOAK 기존 삭제 완료 gate 확인 후 설치, 두 기기 인자 없는 일반 앱으로 복귀. 11 UI automation 기존 timeout 및 20MB/POSIX60 진단 부분 파일은 같은 조건으로 반복하지 않음. simulator 생성·Git·TestFlight·App Review 변경 없음.
- 명령/근거: 위 실행과 세 host `swift test --package-path ShotGuideCameraKit --jobs 4 --filter ...`의 정확한 명령은 `commands.txt`, 시간은 `execution.jsonl`. `analyze-native-evidence.py 18 9`/`11 9`로 xcresult export·ffprobe·frame·preferences를 정리. `verification-result.json`, `host-test-counts.json`, `source-built.json`, `build-provenance.json`, `validation-reuse.json`, `native11-r9.xcresult`/`native18-r9.xcresult`, 두 `*-evidence.json`·attachment MOV/JSON 및 `frame-review.json`, `analysis-review.md`/`preview-review.md`/`format-review.md`/`timeline-review.md`가 모두 `/private/tmp/SG2801-devlogs/ACTPER1005/`에 있음. 완료된 구현·native 계약을 기록하고 실제 Apple 비교 수락은 temp ACTPER1005에 유지.


## ACTLAT1006 — 액션/High 미리보기 지연 최적화 — 2026-10-06

- 결과: 최종r5 iPhone11 Pro(iPhone12,3/iOS27.0.1 24A446) 실제 카메라 benchmark1PASS+MultiCam 전환1PASS/FAIL0/SKIP0. 사용자 출근 지시 이후 검증은11만 진행. source417 SHA drift0·기기용 TEST BUILD SUCCEEDED40.635초·host VideoStabilizationPolicyTests11PASS. 변경 없는 초기11PASS는r5 정책 추가 후 재실행으로 대체.
- 원인: single Video/Creator stabilized data preview에 녹화용 High3/Action5 lookahead가 걸림. 자동 output dimensions만으로는 Video preview-sized가 보장되지 않는 SDK 조건도 확인. r4의11은 preview-sized=true여도 해당format이4/6을 미지원하여 data3 및 약1.596초 지연 유지. 같은 실패 경로를 반복하지 않고 지원standard1을 독립preview에만 적용하는 정책으로 변경.
- 구현/구조: VideoModes에 recording-independent fast preference4→6→1 순서와 shared recording sample 보호. VideoModeRuntime에 ActionPreviewOutputRuntime(추가 의존성/새product 없음). 일반 Video/Creator single은 display-only main proxy·Enhanced는 native-size 녹화 main3/5+별도 proxy/queue. High/Action 녹화 선택·encoder/HDR/raster/FPS/bitrate 정책은 바꾸지 않음. LUT/software aperture renderer의 CameraSensorDriver 소비 경로 유지. actual format/connection support·preferred/active·hardware cost·rejection은 분리 확인.
- 순서/복구: graph transaction 시작에 old proxy detach→main port 재연결→proxy 구성. r2의 Enhanced 재구성 때 main data connection nil/녹화 거부 회귀를 해결. reset/renew/deinit/세대 전환에서 proxy sink nil, preview binding revision/generation 및 capture host time cutoff로 오래된 표시만 제한. recorder append는 cutoff 밖. 수동connection→output 역순 cleanup. optional proxy commit 실패면 invalid graph를 retire하고 같은 settings/session family/consumer를 보존하여 proxy만 제외해1회 재구성, 기존 Enhanced single-input fallback 전에 판단. 강제 실패 경로는 정적 리뷰만 수행했고 실기기 fault injection을 PASS로 주장하지 않음.
- 실제 비교: 동일1920×1080/30fps/HEVC/SDR/High 선택에서 capture timestamp→CameraSensorDriver callback entry 중앙값/최적화p95를 측정. Video1580.322→77.749ms/p95 81.438ms(95.080% 감소,60sample), Creator single1579.058→77.797ms/p95 80.808ms(95.073%,60sample), Enhanced1581.328→77.683ms/p95 90.838ms(95.087%,63sample). preview active1, recording active3 유지. hardware cost 일반/Creator0.5061111·Enhanced0.5. latency probe baseline은 해당 preview 연결만3으로 되돌려2초 settle+2초 실제 frame window를 읽으며 recording output의3을 바꾸지 않음.
- 실제 파일: 세 경로 각3초 녹화 후 실제 local HEVC1920×1080파일 및 audio track1, 전체 ffmpeg decode exit0/stderr없음. Video/Creator 약29.984fps·video3.068333초, Enhanced track probe29.665fps·video3.135초(native asset duration3.153333초)로 기록. 각1초 frame은 실제 책상 장면·black frame 아님을 시각 확인. codec/raster/FPS 계약 검사는30±0.5fps, duration>2초. bitstream VBR 약일반7.81Mbps·Enhanced5.81Mbps는 장면/경로에 따른 실제값이며 비트레이트 정책 보존과 byte-identical bitrate를 구분. 오디오 존재는 청취/AirPods 검증이 아님. Photos 생성/삭제0·로컬파일을 Photos 수락으로 대체하지 않음.
- lifecycle/멀티카메라: Enhanced generation1007 staged reconfigure 뒤 main active3+preview active1, Enhanced 해제 뒤 optional proxy 제거/movie3+display1 유지. MultiCam HW only에서 Off→Low→High→Auto→Action→Off, 양 센서format/1920×1080/30fps/output계약 보존.11 High양측active3, Action양측format미지원/active0/appliedfalse. native preview connection은 stabilization supportfalse/active0이며 이 결과를 fast native preview 보정 성공으로 해석하지 않음. dual SW+HW recording data sample 경로의 지연 개선은 주장하지 않음.
- 지원/한계:11 선택format은Action5·preview4·lowLatency6 미지원으로 High/previewstandard1만 실기기 통과.18 중간r2에서 Enhanced 전용preview4 약42.735ms는 관찰했으나 main recording connection nil로1FAIL·부분 결과였고 일반Video/Creator는data5 약1.58초 유지. 최종r5의18검사/설치는 사용자 지시에 따라 수행하지 않음.4K/60fps/HDR·live GPU 화면 presentation·실제 이동/손떨림/화각 체감 및 Apple 기본 카메라 동등 성능은 별도 수락. temp ACTLAT1006은 해당 미완료 수락만 유지.
- 실패/리뷰 보존: r1 build는DEBUG조건 때문에 probe메서드가 테스트에서 보이지 않아65→기존 runtime opt-in guard로 수정. r3 build는 staged reconfigure argument label65→실제 signature로 수정.18r2/11r4 기능 실패와 부분attachment를 덮어쓰지 않음. 독립 읽기 전용 review-r5는 확정 결함 없음, 최대한번의 preview-only binding 경쟁 가능성을 기록(녹화 영향 없음). 기존 MDB_MAP_FULL/WC console경고는 제거한 것으로 보고하지 않음.
- 보존/일반실행:11의r4/r5/nativeMultiCam 각각fresh before와 최종normal의preferences/mode-settings 의미 변화0, 전체417source hash변화0. 검증 종료 후 테스트 인자 없는11 일반 앱 실행 success. 기존 사용자자료/Photos/WIP·배포archive 보존. 추가simulator/runtime·Git/commit/push/TestFlight/App Review변경0.18추가검사/설치0.
- 명령: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter VideoStabilizationPolicyTests`; `python3 /private/tmp/SG2801-devlogs/ACTLAT1006/run-validation.py build r5`; `run-validation.py native 11 benchmark-r5 r5`; `export-results.py benchmark-r5 11`; `analyze-results.py 11 benchmark-r5`; `run-validation.py native 11 multicam-r5 r5 testACTPER1005MultiCameraAppliesChoicesAndKeepsFormatsOnWarmReuse`; `export-results.py multicam-r5 11`; `return-normal.py r5 multicam-r5 11`; `git diff --check`. 완료label은 재실행하지 않고 새label로 이전 terminal 결과를 확인. 정확한 argv/ffprobe/ffmpeg 명령은commands.txt.
- 근거: `/private/tmp/SG2801-devlogs/ACTLAT1006/validation-result.json`, `final-preservation.json`, `11-benchmark-r5-evidence.json`, `source-build-r5.json`, `implementation-r5.patch`, `commands.txt`, `execution.jsonl`, `host-stabilization-r5.log`, `11-benchmark-r5.xcresult`, `11-multicam-r5.xcresult`·attachmentJSON/MOV/1초frame,`review-r5.md` 및 초기리뷰/실패로그. 실행 절차는docs/development-validation.md ACTLAT1006.

## QRPHOTO106 — 사진 QR 인식·웹 링크 열기 (2026-10-06)

- 요청/범위: 사진으로 QR을 읽어 링크 연결. 사용자 최신 기기 지시에 따라 iPhone11 Pro만 검증했다. 앨범의 현재 선택/로드 완료 사진과 시스템 사진 선택기 이미지에 같은 생산 컴포넌트 적용. 촬영 모드/카메라 graph/사진 저장 경로를 바꾸지 않는다.
- 구현: CameraCore.PhotoQRCodePayload에 HTTP(S)/www 웹 URL 정규화·중복 제거, 비웹 내용은 읽기/복사만. 기존 ImagePipeline product의 actor scanner는 Vision QR-only, EXIF 8방향/encoded data/file/CIImage, 읽기 순서와 단일 worker, Task 취소→VNRequest.cancel 연결. 앱 모델은 사진 이동/닫기 시 generation+Photos request+deadline+task 취소, 늦은 결과를 무시한다. 선택 이미지 자동 인식은 이웃 prefetch에서 실행하지 않으며, QR 버튼의 원본 재검사도 current/local-first이고 cloud-only이면 다운로드 버튼을 명시적으로 눌러야 한다. 한 웹 QR은 링크 열기·상세/복사, 여러 QR은 목록에서 선택, 텍스트 QR은 내용/복사. 사진 로딩/원본 파일·Photos 품질은 유지.
- 최종 소스/빌드: r3 422source SHA drift0, TEST BUILD SUCCEEDED(18.086s). r1은 legacy CameraImageKit가 앱에 링크되지 않아 모듈 dependency 실패65; 이미 링크된 ImagePipeline으로 옮겨 r2 성공51.316s, 중간 취소 보완 후 r3 성공. 실패 로그를 보존하고 product/dependency 계층을 추가하지 않았다. URL host 테스트3PASS/FAIL0이며 해당 policy source는 host 실행 당시 r1과 r3 SHA 동일.
- 실기기: iPhone11 Pro, iOS27.0.1(24A446). 최종 QR native9PASS/0FAIL/0SKIP, Xcode14.264s. 생성한 QR을 실제 Vision으로 EXIF8방향, JPEG 복수QR2개, encoded file, 무코드, WIFI 텍스트, 취소/이전 사진, 원본 local-first/명시적 network/late Photos callback 회귀 검사. Photos 원본/cloud 검사는 controlled request adapter이며 실제 cloud 다운로드 성공 근거가 아니다. 이미 취소된 native 요청은 결과를 만들지 않고 다음 사진을 읽는 것까지 확인했으나 큰 원본의 수행 중 취소 반응 시간은 측정하지 않았다.
- 화면/속도: production PhotoQRCodeImageView를 기기 UIWindow에 mount한 PNG에서 QR 링크 열기·example.com·상세 보기·하단 capsule을 시각 검수. fixture 도중 OpenURLAction 호출0으로 인식만으로 외부 사이트를 열지 않는 것을 확인. 700×700 생성 QR의 8회 warm scan 중앙14.211ms,13.783~19.018ms이며 실제 인쇄물/촬영/고해상도 및 사진 로딩 시간을 포함한 종단 성능으로 확대하지 않는다. 실제 앨범 선택/QR 버튼 터치→브라우저는 사용자 UI 수락 대기.
- 앨범 회귀: 같은 r3 PhotoLibraryPlaybackTests6PASS/0FAIL/2SKIP, Xcode9.529s. in-flight 재사용, cloud 안내, local error, stopped/replaced stale result, failed AVPlayerItem 회귀 통과. 기존 실제 Photos 영상 opt-in2개는 비활성화하여 미실행이며 성공에 합산하지 않는다.
- 리뷰/보존: 독립 review-r1의 worker 취소 우려를 VNRequest.cancel로 보완, review-r3 정적 확정 결함 없음. 기기 QR/앨범 각 before 및 최종 normal의 preferences/mode-settings 의미 변경0; Photos 생성0/삭제0, 외부 URL 실행0. 테스트 종료 후11 일반 실행 success/인자 없음. 새 simulator/runtime·18 검사/설치·Git/배포 없음. 기존 MapLibre MDB_MAP_FULL/WC 경고는 QR 결함이나 해결로 계산하지 않는다.
- 명령: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter PhotoQRCodePayloadTests`; `python3 /private/tmp/SG2801-devlogs/QRPHOTO106/run-validation.py build r3`; 같은 helper의 `native 11 qr-r3 r3`, `native 11 album-r3 r3 PhotoLibraryPlaybackTests`; `export-results.py qr-r3 11`/`album-r3 11`; `return-normal.py r3 album-r3 11`; `git diff --check`. 정확한 argv는 commands.txt, 과거 완료 label을 덮어쓰거나 재실행하지 않는다.
- 근거: `/private/tmp/SG2801-devlogs/QRPHOTO106/validation-result.json`, `source-build-r3.json`, `implementation-r3.patch`, `commands.txt`, `execution.jsonl`, `host-url-policy-r1.log`, `11-qr-r3.xcresult`/`11-album-r3.xcresult`와 summary/attachments, `album-r3-normal-state-readback.json`, `review-r1.md`/`review-r3.md`. 화면: `11-qr-r3-attachments/CC75C1DD-AB67-48C5-B1A4-F9BEA6B2169E.png`. 실제 앨범 UI 수락 전까지 temp의 ID를 유지한다.

## RELAPP1006 — 메인 정리·빌드15 배포 검증 (2026-10-06, 진행 중)

- 요청/범위: 승인된 누적 변경 보존·clean main 커밋/푸시, 아이폰11/18 설치, 1.0.2 최신 TestFlight/Internal 및 심사 재제출, 인계 프롬프트. 아이폰18은 사용자 연결 불가 답변으로 설치 대기이며 임의 재시도/시뮬레이터 생성 없음.
- 호스트: CameraContracts47, CameraQualityKit91, ShotGuideCameraKit552 = 690 PASS/실패0. 명령은 `swift test --package-path <각 경로> --jobs 4`. 최초 audit는 ActionPreviewOutputRuntime의 VideoModeRuntime 배치 때문에 실패했으며 실패 로그 보존. 이를 SingleCameraModeRuntime으로 이동하고 세션 그래프와 안정화 적용 책임을 나눴습니다. 수정 후 CameraKit552 PASS, `zsh Scripts/audit_camera_package_boundaries.sh` 및 `git diff --check` exit0. 앱은 두 모듈을 이미 import하고 있으며 새 package/product/외부 의존성 없음.
- 빌드: ASC1.0.2 최대14 확인 후 앱/확장 구성8곳의 CURRENT_PROJECT_VERSION만15로 올림. 마케팅 버전1.0.2 유지. 소스 커밋/기기 검사/archive/업로드/그룹/심사 상태는 아직 진행 중이며 성공으로 처리하지 않음.
- artifact: `/private/tmp/SG2801-devlogs/RELAPP1006/host-results.json`, host-counts.json, module-validation-results.json, package-boundaries.log(최초 실패), package-boundaries-final.log, release-gate-review.md, release-plan.json, install18-status.json. 실행 명령·최종 readback은 같은 디렉터리에 남깁니다. 기존 세부 기능 근거는 각 요청의 validation-result와 test.md를 재사용하며 설치만으로 수락을 확대하지 않습니다.

### RELAPP1006 최종 배포·재제출 readback (2026-10-06T01:11:11.384085+00:00)

- Git: 사용자 WIP101파일을9d4fab3에 보존, 새 source2개의 EOF blank를c2278d7에서 정리. staged diff check가 처음 두 untracked source의 EOF를 발견했고 누적 diff check도 수정 뒤 통과했습니다. clean/main=origin 앱 소스 `c2278d71fed86e55cae016f2d27b5975a9c85714`, source429SHA archive 기준. 이후 문서만 수정하며 최종 main-final-readback을 남깁니다.
- 기기: Debug test build31.469초/422sourceSHA,11 native action-release15 1PASS/0FAIL/0SKIP80.621초. Video/Creator/Enhanced callback 중앙77.390/77.425/77.017ms·P95 약80.65/80.95/80.98ms, 각 baseline 약1.58초. recording3/preview1·Action5미지원. 실제HEVC1920×1080 시험3파일 전체decode0·audio1·비검정 scene 확인. native 종료→11 정상15 실행/설정 의미변화0·Photos 생성삭제0. devicectl 앱 readback version1.0.2/bundleVersion15 확인(초기 buildVersion 키조회 실패는 실제 bundleVersion으로 보완).18 미연결 사용자 응답으로 설치 대기.
- QR 소스 대조: 이전QRPHOTO106 r3 422파일과 현422파일 차이는 build번호·package 책임 이동·두 EOF뿐. QRnative9PASS·앨범회귀6PASS/2SKIP 기존 근거 재사용이며 실제앨범 링크 버튼/cloud-only는 미수락.
- Release: archive·export·upload 각 exit0. IPA bytes21162891,binary/dSYMUUID16C7BBCC-5426-36E4-B1B0-DBF78F63C641, 앱/확장15·iPhone·Watch미포함·서명/HealthKit·CareKit제거·GPUentitlement/profile일치·loadable class4종 각각1회. processingVALID deliveryuuid일치, buildID3aece73b-aa7a-4768-bec1-0007a921dc45. 자세한 시간은release-runs.json.
- TestFlight: ShotGuide Internal/6a07ae25-4122-4f8d-b215-16874a39683b build15 관계·IN_BETA_TESTING·테스터1명, ko/en-US 테스트내용 exactreadback. 웹 그룹 빌드목록 및 테스터 접근 화면까지 확인하고 스크린샷 보존. 아이폰18 실제 설치와 구분.
- 심사: 기존14 submission66c9721b-55bf-4e97-90e6-e2e1e9a4f5b4를 취소한 뒤15로 교체. HealthKit삭제·최신기능/QR검사경로를 메모에 명시, 연락처/demo/모든localized store attributes/AFTER_APPROVAL출시 유지. 기존빈draft에 버전1개만 추가해 제출IDced77b76-53b7-47e2-bb91-d71d5290ba79·submittedDate2026-10-06T01:09:52.247Z·version/submissionWAITING_FOR_REVIEW/WAITING_FOR_REVIEW API/web확인. 승인 완료를 주장하지 않음.
- 근거/명령: `/private/tmp/SG2801-devlogs/RELAPP1006/commands.txt`, api-commands.jsonl, source/prior-validation-source-reuse, module-placement-review, install11-readback, release-verification, testflight-api-readback, web-readback, review-api-readback, main-final-readback 및 최종 스크린샷. test.md·status·README·validation·architecture·pending·새handoff 문서 갱신. 완료없는temp ID/사용자자료·기존큐·18Take596 보존, simulator/다른프로젝트변경 없음.
- 심사 취소의 첫 웹 조작은 dialog까지 적용됐으나 확인 조작은 시간 초과로 서버 상태가 그대로였습니다. 공식 API의 canceled 요청은 CANCELING으로 접수됐고 종료를 즉시 기대한 helper assert가 실패했습니다. 재요청 없이 GET poll로 COMPLETE/DEVELOPER_REJECTED 확인 후15를 연결했으며 빈 draft에 한 항목을 추가/제출했습니다. 최초 상태/예외·cancel-state-poll·공식 schema 자료를 artifact에 보존했습니다. 최종 전체 페이지 증거는 `review-submitted15-full.jpg`이며 WAITING_FOR_REVIEW/15/제출 ID를 함께 확인합니다.

## CINLAT1006 — 시네마틱 미리보기의 이전 안정화 요청 잔류 수정 (2026-10-06)

- 결과: Cine 미리보기에서 이전 Video Auto/High 요청을 유지하던 nil 정책을 수정했습니다. 실제 원본 정책/XCTest에서2FAIL을 재현했고 수정 후 기존11+추가4=15PASS/0FAIL/호스트 경고0입니다. unsigned iOS 최종r2 TEST BUILD SUCCEEDED, 새 실기기 검사1개와 정책의 app binary 포함을 확인했습니다. 새 변경 행의 컴파일 경고0이며 기존 경고는 별도 보존합니다. 실기기 실행·설치·화면 presentation 측정은0입니다.
- 원본 로그: iCloud ShotGuideLogs-20261006-212433.jsonl,24,317,020bytes/30,951행/손상0/SHA6d5c11693944d13c81b68a4e8e4d763bc5c7f0275062ff5d7b820402e4206ac8. iPhone19,7(18 Pro Max),앱1.0.2(14),마지막12:24:33UTC=21:24:33KST. 현재 코드/배포 버전1.0.2(15)와 구분하며 로그를 사용자 iCloud 원본에서 읽기 전용 복사했습니다.
- 실제 관찰: 21:22:57 Video Auto→Cine4K30/지역LUT/surface processedFrames/수평고정Off에서2초 startup을 제외한 촬영→callback 중앙값1,620.3ms/p95 1,623.6ms/13표본. 같은 구간 input→renderer completion 중앙값27.65ms/GPU2.41ms입니다. 같은4K30/지역LUT 경로의 Video Off→Cine는21:23:49 중앙값84.1ms/2표본,21:24:22 중앙값93.35ms/p95 100.2ms/8표본입니다. 이는 모두 수정 전 관찰이며 실제 화면 presentation 또는 수정 후 감소폭으로 표시하지 않습니다. 원본 Cine settled active mode가 없어 구체적인 mode3 적용은 추론이고 nil 정책의 이전 요청 잔류는 코드/회귀로 확정합니다.
- 구현: VideoModes의 Cine video-data request를 명시적인 extended로 해석한 뒤 기존 independent fast-preview 정책에서 실제 connection/format 지원에 따라 previewOptimized4(실제 preview-sized일 때)/lowLatency6/standard1을 적용합니다. 미지원이면 explicit extended fallback을 진단하며 성공으로 간주하지 않습니다. Cine에서 비활성인 Video Enhanced/타임랩스 값은 recording-sample 보호를 켜지 않고 실제 writer 모드에서만 보호합니다. Horizon Cine의 full-size leveled source는Off, native movie는기존extended3을 유지합니다. 입력의Cinematic 효과/조리개/포맷/FPS/HDR/codec/bitrate/metadata,원본/저장/큐 경로는 변경하지 않습니다. configuration 시 요청/선호/active/미지원/샘플 소유권을 cinematic_preview_stabilization_applied로 구분합니다.
- SDK/보존: 로컬iPhoneOS27 SDK의 AVCaptureInput/Device/VideoDataOutput 헤더에서 Cine 효과 적용 대상,previewOptimized의 preview-sized 제한,lowLatency iOS26 계약을 확인했습니다. 480source 중4파일만 변경,476SHA 동일·기존11개 movie/device/writer/horizon/buffer/route 함수 본문 byte 동일·controller/renderer/driver/프로젝트/7패키지 manifest/HEAD 보존. native 기존 테스트 본문은 그대로 유지하고 검사1개만 append했습니다. 패키지 경계 감사 위반0,의존성 cycle의 같은 manifest 검증은 재사용했습니다.
- 빌드/검증 보정: r1 TEST BUILD SUCCEEDED43.676초,추가 native attachment의 불필요 try 경고1개를 확인해 해당1단어만 제거한r2는16.936초 성공입니다. 정책/호스트 원본 SHA가 같아15PASS와 패키지 감사는 재실행하지 않았습니다. Native symbol 검사에서 nm -gj가 local test를 제외하고 nm -j에는 LLVM coverage profc/profd가 함께 잡히는 사실을 실제 symbol type/demangle로 진단했습니다. text symbol1개와 app 정책을 확인했으며 해당 확인 실패/스크립트/기존 경고/로그를 보존했습니다.
- 실기기 수락 대기: iPhone18은unavailable,11은paired이며 진행 녹화/Photos/처리 작업의 terminal 미확인 상태를 보존했습니다. 종료·재설치·실행·Photos 변경·추가 simulator/runtime·Git/배포 변경0. opt-in testCINLAT1006CinematicWarmPreviewLatencyAndRecordingPreservation은 supported physical Cine에서 Auto/Off/High→Cine 실제 callback20개 이상/중앙값<250ms/지원preview1·4·6/movie3/3840×2160/30fps/f16을 확인하고 로컬HEVC4K30 녹화를 첨부하도록 준비했습니다. 기존 권한과 Performance/PerformanceStabilization/NoPreferencePersistence 인자 및 기존 작업 terminal readback 후에만 실행합니다. 기본 두 실기기의 실제 UI/지역LUT/수평고정/HDR/녹화/저장 수락 전 temp ID를 유지합니다.
- 정리: 이번에 생성한 성공 호스트 .build만120,438,784bytes(114.86MiB) 제거·부재 readback. 원본 iCloud 로그/복사본·실패/성공 로그·host 두 frozen source·recipe/SHA·실기기/Release/archive·고정 native cache와 사용자 설정/앨범/원본/기존 큐는 보존합니다. 시스템 여유 공간 변화는 삭제 확보량으로 주장하지 않습니다.
- 실행 명령: `python3 /private/tmp/SG2801-devlogs/CINLAT1006/analyze-log.py`; `run-policy-tests.py baseline` / `fixed`; `prepare-validation.py` / `prepare-validation.py r2`; `build-device.py` / `build-device.py r2`; `native-readback.py r2`; `cleanup-host-cache.py`; `git diff --check`. 세부 argv와 순서는 commands.txt/실행 기록에 남깁니다.
- 산출물: `/private/tmp/SG2801-devlogs/CINLAT1006/commands.txt`, `execution.jsonl`, `validation-result.json`, `log-analysis.json`, `cinematic-evidence.jsonl`, 원본 복사jsonl, `host-baseline/fixed.log`, `host-result-*`·`host-manifest-*`·`host-source-*`, `sdk-contract.json`/헤더 발췌, `package-audit-*`, `build-for-testing-r1/r2.log`, `build-result-r1/r2.json`, `native-readback.json`·실패1~3·frozen script, `source-before/build-r1/build-r2/final.json`, `preservation-r2.json`, `implementation-r1.patch`/`implementation.patch`, `host-cache-cleanup.json`, `documentation-preservation.json`입니다.

## CINVFY1006 — 시네마틱 수정 후 기기·로그 읽기 전용 조회 (2026-10-06)

- 결과: iPhone11 진단 파일을 실제 기기에서6.773초에 복사했습니다.24,948,640bytes/43,599행/손상0,앱1.0.2(15),마지막2026-10-06 05:50:55UTC=14:50:55KST. 마지막MultiPhoto scene/background 이벤트는recording=false,busy=false,카메라 reset/suspension settled 및finalization_in_flight=false입니다. 마지막 기록의 캡처 상태만 확인했으며 현재Photos/처리큐 전체terminal 또는 수정본Cine 기능PASS로 해석하지 않습니다.
- 연결/후속:11 paired,18unavailable; 최신iCloud 로그는기존21:24/앱14 파일 그대로입니다. 새18 연결·설치/실행/종료/촬영/설정/Photos 변경0. 조회는완료했고CINLAT1006의실제 화면/녹화/저장 수락은유지합니다. 이어지는RFC0171006은기기와독립적으로진행합니다.
- 보존/검증: 조회 기준source480 SHA는CINLAT1006 최종본과동일,추가build/test0·사용자원본/큐와기존실패/배포자료보존. 원본기기로그SHA/최근event/operation은iphone11-log-analysis.json에있고,크기20,000,000byte 잘림조건은해당없습니다.
- 실행 명령·산출물: `/private/tmp/SG2801-devlogs/CINVFY1006/commands.txt`의`xcrun devicectl list devices --timeout 12` 및`device copy from` appDataContainer/com.taption.shotguide/Library Application Support Diagnostics(camera-latest.jsonl) 읽기 전용 조회. `devices.json/log`, `copy11-r1.log`, `copy11-result.json`, `iphone11-camera-current.jsonl`, `iphone11-log-analysis.json`, `icloud-inventory.json`, `source-before.json`, `validation-result.json`을보존합니다.


## RFC0171006 — 녹화 종료 Task·백그라운드 실행권 책임 분리 (2026-10-06)

- 결과: 녹화 종료 Task와 백그라운드 실행권의 소유 경계를 기존 CameraSessionRuntime의 RecordingFinalizationTaskCoordinator로 분리했습니다. 실제 Task/Observation 호스트 회귀 7PASS·0FAIL·경고0, unsigned iOS build-for-testing 81.488초 성공, 새 코드·연결 변경 행 경고0입니다. native 테스트 7개와 런타임의 실제 앱 바이너리 포함을 확인했으며 실기기 실행은 0입니다. 기존 빌드 경고 35개는 별도로 보존했습니다.
- 원인·구현: 대형 CameraCaptureController에 저장된 pending Task와 UIKit background ID를 같은 MainActor 관찰 소유자로 옮겼습니다. 앱은 실제 SDK의 UIBackgroundTaskIdentifier/.invalid와 UIApplication API·실행권 이름·expiration 진단을 그대로 사용합니다. 패키지는 generic ID와 begin/end closure만 받아 UIKit 의존성을 추가하지 않습니다. 반복 begin/end·invalid 등록 재시도·end 호출 전 invalid 처리와 재진입 순서, 직접 Task 교체/nil·스냅샷 drain·자동 취소하지 않는 수명은 기존 동작을 유지합니다.
- 회귀 근거: 실제 Task의 관찰/해제, 중복 실행권, invalid 등록, end 중 재진입, 이전/새 Task 스냅샷의 독립적인 완료, 소유자 해제 중 취소 없음, Task가 소유자를 유지하고 호출자가 슬롯을 해제한 뒤 수명이 끝나는 7개 시나리오를 검사했습니다. 호스트는 실제 production 파일과 native XCTest 파일을 byte 그대로 복사했습니다. generic Int 계약을 사용하며 UIKit 대체 타입·복제 알고리즘·source adapter·stub는 없습니다. 실제 OS 백그라운드 실행·expiration·Photos 저장 검사는 이번 호스트 결과에 포함하지 않습니다.
- 보존: 부모의 선언/실행권 helper 4곳만 바뀌었고 그 외 부모 byte 전체와 stopRecording 본문 1,453줄이 동일합니다. 기존 480source 중 controller와 새 테스트 등록용 project만 변경했고 나머지 478개 SHA는 동일합니다. 새 runtime/test 각 1개로 총 482source이며 빌드 후 drift0입니다. 프로젝트 등록을 역으로 제거하면 원본 project byte와 같고 7개 package manifest·의존성·HEAD를 보존했습니다. CINLAT1006의 policy/service/회귀/native probe 4파일 SHA가 그대로여서 기존 시네마틱 정책 15PASS를 재사용합니다. 녹화/저장/단계화·설정/앨범/원본/기존 처리 큐와 이전 실패/배포 자료를 보존합니다.
- 빌드 확인 보정: native symbol의 원문에 클래스/메서드 이름을 직접 찾는 2회 helper lookup이 실패했습니다. 실제 Swift symbol의 공유 단어 치환을 진단한 뒤 전체 symbol을 demangle하여 정확한 클래스·메서드 서명 7개와 앱 런타임을 확인했습니다. helper 실패 원본/스크립트와 진단을 보존했고 이 확인을 위해 제품 코드 수정·재빌드·테스트 반복은 하지 않았습니다.
- 실기기 수락 대기: CINVFY1006의 11 로그 마지막 기록은 recording/busy/finalization=false와 camera background reset settled였지만 현재 Photos/처리큐 전체 terminal은 미확인입니다. 18은 연결 불가이며 재연결을 시도하지 않았습니다. 앱 종료·설치·실행·촬영·Photos 변경·새 simulator/runtime·Git/배포 변경0입니다. 두 기기의 녹화 stop/중복 stop·background drain·runtime 오류/복구·finalizing UI·durable staging/실제 저장본과 시네마틱 지연 수락 전 RFC0171006 및 CINLAT1006을 temp에 유지합니다. 릴리스는 1.0.2(15), 심사 대기입니다.
- 정리: 성공 요청 소유 HostRecordingFinalization/.build만 95,879,168bytes(91.44MiB) 제거했고 부재를 확인했습니다. frozen source/recipe/SHA·호스트/빌드 로그·기존 native cache·사용자/실기기/배포 산출물은 유지했습니다. 시스템 여유 공간 변화는 삭제 확보량으로 사용하지 않습니다.
- 실행 명령: 아래 docs/development-validation.md의 RFC0171006 절과 `/private/tmp/SG2801-devlogs/RFC0171006/commands.txt`에 실제 argv를 남겼습니다. `register-sources.py`, `prepare-validation.py`, `run-host.py`, `build-device.py r1`, `native-readback.py`, `cleanup-host-cache.py`, `finalize-documents.py` 및 `git diff --check`입니다.
- 산출물: `/private/tmp/SG2801-devlogs/RFC0171006/validation-result.json`, `commands.txt`, `execution.jsonl`, `contract-comparison.json`, `source-before/build-r1/final.json`, `implementation.patch`와 `xcode-registrations.json`, `HostRecordingFinalization/`의 실제 source/recipe, `host-source-manifest.json`/`host-r1.log`/`host-result.json`, `uikit-sdk-contract.json`, `package-audit-result.json/log`, `build-result-r1.json`/`build-for-testing-r1.log`, `native-readback.json`·실패/lookup script·`native-symbol-diagnosis.json`, `host-cache-cleanup.json`, `documentation-preservation.json`, `final-readback.json`입니다. implementation.patch는 부모와 새 runtime/test 변경이며 project 등록은 별도 등록/역변환 증거로 확인합니다.


## RFC0181006 — 네이티브 사진·영상 capture delegate 경계 분리 (2026-10-06)

- 결과: CameraCaptureService의 PhotoCaptureDelegate와 MovieRecordingDelegate를 각각 CameraPhotoCaptureDelegate.swift(기존 선언 212줄), CameraMovieRecordingDelegate.swift(기존 선언 31줄)로 분리했습니다. 부모는 8,617→8,372줄이며 서비스 actor 전체 7,995줄과 두 delegate의 모든 멤버 본문이 byte 동일합니다. unsigned iOS build-for-testing r1 308.713초·최종r2 17.743초 성공, 새 2파일 경고0, 실제 앱 바이너리에 사진4·영상2 콜백 메서드 포함을 확인했습니다. 실기기 실행0이며 기능/성능 개선 수치로 보고하지 않습니다. r1에 컴파일된 기존 코드의 경고 55개는 별도로 보존합니다. service actor 경고7개는 이전 빌드 행과 같고 나머지 경고 파일의 source SHA는 변경되지 않았습니다.
- 원인·구현: session graph/요청을 직렬화하는 actor와 네이티브 완료 콜백의 파일 경계를 분리했습니다. 기존 타입 이름을 유지하고 최상위 타입 선언의 파일 private만 앱 내부 접근으로 바꿨습니다. 내부 private 상태·init/콜백·didComplete guard·오류 판정/완료 전달, RAW/깊이/인물 matte/보정 정보·Live Photo/지연 proxy·timestamp/metadata·영상 startPTS/URL/error를 그대로 옮겼습니다. callback 큐/actor·Sendable 지정·closure capture·delegate retain·continuation/timeout/취소/세대/녹화/저장 순서는 그대로입니다. 새 SDK API·policy·의존 계층·production 사본·adapter/stub는 없습니다.
- 검증·보존: 기존482source 중 service와 앱 소스 등록용 project만 변경했고 나머지480개 SHA가 동일합니다. 새 앱 파일2개로 총484source이며 빌드 뒤 drift0입니다. 2개 Xcode 등록을 역으로 제거하면 원본 project byte와 같고 7개 package manifest/의존성과 HEAD를 보존했습니다. 서비스 이동 전 SHA는 CINLAT1006 최종 서비스와 같고 actor 전체가 보존됐습니다. 시네마틱 정책/검사2파일 및 native probe, RFC0171006 runtime/test와 controller SHA가 같아 해당 범위의 기존15PASS/7PASS를 재사용했습니다. 현재 native 바이너리에도 기존 녹화 종료 테스트7개와 Cine probe를 확인했습니다. 새 회귀/호스트 실행0이며 기존 테스트를 네이티브 delegate 기능 수락으로 합산하지 않습니다. 경계 감사 위반0·문서 후 git diff --check를 확인합니다.
- 검증 보정: 원문 Swift symbol 이름의 치환 문제는 RFC0171006에서 확인한 방식을 재사용했습니다. 전체 symbol을 demangle하여 정확한 클래스·콜백 서명을 확인하며 coverage/ObjC thunk를 기능 메서드로 중복 집계하지 않습니다. 첫 native readback은 콜백 symbol 확인 뒤 Xcode 로그의 경로 공백이 shell escape된 형식을 놓쳐 실패했습니다. 두 실제 compile 행에서 raw/escaped 경로를 대조해 경로 표기 검사만 보정했고, 이 helper 보정을 위한 제품 수정/재빌드는 없었습니다. 최종 git diff 검사에서 서비스 EOF에 남은 빈 줄1개를 정리했습니다. 그 외 모든 source SHA와 actor/delegate 본문을 보존한 r2를 증분 빌드했으며 새 delegate SHA/r1 compile·정책/host/패키지 근거는 재사용했습니다. r2 readback의 build label과 callback label 변수 충돌도 정확한 실패 경로/loop 대조로 진단한 뒤 변수명을 분리했습니다. 실패 원본/스크립트와 진단을 보존합니다. prepare helper의 중복 boolean 확인은 실제 CINLAT 서비스 baseline SHA 확인으로 강화했습니다.
- 실기기 수락 대기:11의 현재 Photos/처리큐 전체 terminal 미확인과18연결불가를 보존했습니다. 새 기기 조회/재연결·앱 종료/설치/실행/촬영·Photos 변경·새 simulator/runtime·Git/배포 변경0입니다. 기존 작업 terminal readback 후 두 기본 실기기의 Photo/Portrait/RAW·Live Photo/지원 proxy·취소/timeout/중복 완료·영상 시작/종료와 실제 저장본을 확인합니다. 그 수락 전 RFC0181006과 기존 pending ID를 temp에 유지합니다. 사용자 설정·앨범·원본·기존 처리 큐와 이전 실패/배포 자료 및 릴리스1.0.2(15) 심사 대기를 유지합니다.
- 파일/정리: source/로그/recipe/SHA와 단일 공유 native DerivedData를 보존했습니다. 이번 host cache/fixture 생성0·추가 삭제0이며 이전 성공 cache 정리 근거를 그대로 유지합니다.
- 실행 명령: `python3 /private/tmp/SG2801-devlogs/RFC0181006/extract-delegates.py`, `register-sources.py`, `prepare-validation.py`, `build-device.py`, `native-readback.py`, `build-device-r2.py`, `native-readback.py r2`, `finalize-documents.py`, `final-readback.py`, `git diff --check`. 실제 xcodebuild argv 및 순서는 commands.txt와 docs/development-validation.md RFC0181006 절을 기준으로 합니다.
- 산출물: `/private/tmp/SG2801-devlogs/RFC0181006/commands.txt`, `execution.jsonl`, `validation-result.json`, `extraction-manifest.json`, `contract-comparison.json`·`contract-comparison-r1.json`·`preservation-r2.json`, `source-before/build-r1/build-r2/final.json`, `frozen-sources/`, `implementation.patch`(service·새2파일·project 포함)·`implementation-r1.patch`·`implementation-code.patch`·`project-registration.patch`·`xcode-registrations.json`, `reused-validation.json`, `cinematic-service-baseline-readback.json`, `package-audit-result.json/log`, `build-for-testing-r1/r2.log`·`build-result-r1/r2.json`, `native-readback.json`·`native-readback-r1/r2.json`·native readback 실패 r1/r2의 script/JSON·`warning-attribution.json`·`finalize-r1-failure.json`, `documentation-preservation.json`, `final-readback.json`입니다.


## RFC0191006 — 프리뷰·녹화 프레임 전달 multiplexer 경계 분리 (2026-10-06)

- 결과: CameraVideoDataMultiplexer의 기존 선언171줄을 같은 이름의 별도 앱 파일로 분리했습니다. CameraCaptureService는8,372→8,199줄이며 actor 전체7,995줄과 multiplexer의 모든 멤버 및 나머지 service byte가 동일합니다. 최상위 타입의 파일 private만 앱 내부 접근으로 변경했습니다. unsigned iOS build-for-testing 109.526초 성공·새 파일 경고0·실제 앱의 frame callback1/호출 메서드9를 확인했습니다. 실기기 실행0이며 실제 지연/성능 개선으로 보고하지 않습니다.
- 보존: 기존 @unchecked Sendable·NSLock·private 상태/메서드·lock 획득/해제와 snapshot 순서를 유지했습니다. capture/action_preview 두 인스턴스·sink identity/generation/revision/earliest gate·CMClock 변환, horizon 변환/observer/preview/recorder 분배 순서·Enhanced/타임랩스 attach/detach/retain, 30frame/최대240 진단 기준과 프리뷰 검증 실패에서 독립적인 녹화 전달을 그대로 보존했습니다. actor의 session/queue/continuation/timeout/취소/세대/저장, RFC018 native delegate·CINLAT 정책·RFC017 수명을 변경하지 않았습니다. 포맷/해상도/FPS/HDR/비트레이트/선택 기능과 사용자 설정·앨범·원본·기존 처리 큐를 유지합니다.
- 검증: 기존484source 중 service와 새 앱 소스 등록용 project만 바뀌고 나머지482개 SHA가 동일합니다. 새 파일1개로 총485source·빌드 후 drift0, Xcode 등록 역변환 byte 동일·7package manifest/의존성/HEAD 보존·source/import 경계 감사 위반0입니다. 기존 시네마틱 정책15PASS와 녹화 종료 Task7PASS는 같은 source SHA로 재사용합니다. 이번 host/새 native 테스트 실행0이며 파일 이동을 복제하는 새 테스트는 추가하지 않았습니다. 이전 사진4/영상2 callback과 녹화 종료 native7개 및 Cine probe도 현재 바이너리에서 유지됐음을 확인했습니다. Swift symbol 전체 demangle로 정확한 메서드 서명을 확인하며 coverage/ObjC thunk는 중복 집계하지 않습니다. 다른 빌드 경고 55개는 별도로 보존합니다.
- 실기기 대기:11의 현재 Photos/처리큐 전체 terminal 미확인과18연결불가를 보존했습니다. 이번 기기 조회/재연결·종료/설치/실행/촬영/Photos 변경·새 simulator/runtime·Git/배포 변경0입니다. 두 기본 실기기의 native/processed/action preview 전환·retired sample gate·수평고정/Enhanced/타임랩스 녹화와 실제 저장본 방향/해상도/FPS/오디오·실제 Cine 지연/표시는 기존 작업 terminal readback 후 별도 수락합니다. build/install을 기능 PASS로 보고하지 않으며 RFC0191006과 기존 pending ID를 유지합니다. 릴리스는1.0.2(15), 심사 대기 상태를 유지합니다.
- 파일/명령: host cache/fixture 생성0·삭제0이며 기존 source/실패/로그/native cache·기기/배포 자료를 보존했습니다. 실행은 `python3 /private/tmp/SG2801-devlogs/RFC0191006/prepare-change.py`, `build-device.py`, `validate-and-record.py`, `git diff --check`입니다. 실제 xcodebuild argv는 commands.txt와 docs/development-validation.md RFC0191006에 기록합니다.
- 산출물: `/private/tmp/SG2801-devlogs/RFC0191006/commands.txt`, `execution.jsonl`, `validation-result.json`, `contract-comparison.json`, `source-before/build-r1/final.json`, `frozen-sources/ShotGuide/CameraVideoDataMultiplexer.swift`, `implementation.patch`, `xcode-registration.json`, `package-audit-result.json`·`package-audit-r1.log`, `build-for-testing-r1.log`·`build-result-r1.json`, `native-readback.json`, `documentation-preservation.json`, `final-readback.json`입니다.


## RFC0201007 — 시네마틱 metadata·오디오 delegate 분리 (2026-10-07, 수락 일부 대기)

- 구현: CinematicMetadataMonitor51줄·EnhancedMicrophoneAudioDelegate65줄·AudioWaveformSampleBufferDelegate30줄을 각각 앱 파일로 분리했습니다. CameraCaptureService8199→8050줄, actor7995줄과 모든 멤버 본문·NSLock·stream finish/yield·1초 유효성·meter generation/recorder/horizon 순서는 byte 그대로 보존했습니다. 타입 선언의 파일 private만 내부 접근으로 바꾸고 Xcode 앱 소스3개를 등록했습니다. 기존 multiplexer/photo/movie/CINLAT/RFC017·manifest7/HEAD54df1ec를 유지했습니다.
- 검증: signed iOS build-for-testing r1 63.767초/r2 13.715초 성공·새 delegate/수정 test 메서드 경고0·실제 앱 콜백3/메서드9 포함·source488 drift0·등록 역변환 byte 동일·source/import 경계 위반0입니다. r1 기존 경고55개/r2 기존 test 경고19개를 보존했습니다. 이동 후 기존483개SHA 동일, test 보정 후 기존482개SHA 동일입니다. r1→r2는 기존 test 메서드2개만 변경했고 다른487개 source/같은 파일170개 메서드는 동일합니다. 새 production wrapper/이동 복제 테스트를 추가하지 않았습니다.
- 실제 기기: PHYSRF1007의 고유42개 대상은11 최종41PASS/1미지원SKIP·18 최종42PASS입니다. 최초42개씩과 수정 대상2개씩 재실행을 합친 결과이며 전체42개를r2에서 반복 실행한 결과가 아닙니다. Enhanced/외부 마이크 실제route·주체focus/liveMetal UI 및18 보존 이슈가 남아temp ID를 유지합니다.
- 명령/근거: `python3 /private/tmp/SG2801-devlogs/RFC0201007/prepare.py`, `build-device.py`, `build-device.py r2`, `git diff --check`. 정확한xcodebuild·감사·nm/swift-demangle argv는RFC0201007/commands.txt에 있습니다. artifact는contract-comparison.json·implementation.patch·source-before/build-r1/build-r2/final.json·frozen-sources/·build-result-r1/r2.json·native-readback-r2.json·changed-line-warning-readback.json·validation-result.json입니다.

## PRVREG1007 — native 프리뷰 계약·Cine 지원 선검사 보정 완료 (2026-10-07)

- 원인/해결: 기존 ACTPER 프리뷰 검사가 독립data에도 movie의High3/Action5를 요구해11의standard1/18의previewOptimized4에서 실패했습니다. 기존 ACTLAT/CINLAT production 정책은 그대로 두고 preview 선호/active1·4·6와 movie 선호/active3·5를 분리 검사했습니다. Auto 요청/적용·warm frame 전진·raster/FPS를 유지합니다. Cine는 세션 시작 전 후면AVCaptureDevice.formats.isCinematicVideoCaptureSupported를 확인합니다. SDK헤더iOS26 지원을 확인했고 unsupported만SKIP하며 supported의 실패는 계속FAIL입니다.
- 검증: 최초11 40PASS/2FAIL·18 41PASS/1FAIL과xcresult/첨부를 보존했습니다. 변경된2개만 다시 실행해11 1PASS/1SKIP·18 2PASS/0FAIL입니다. 실제 SDK format counts는11[0,0,0,0],18[12,0,0,0]입니다. production 보정0·다른487개 source/같은파일170개 메서드 byte 동일·source488 drift0·수정 메서드 경고0·signed build13.715초 성공입니다. 미지원11을기능PASS로집계하지않습니다. 이test 보정ID만temp에서제거하고기기보존은PHYSRF1007에서계속추적합니다.
- 명령/근거: RFC0201007/build-device.py r2 후 `python3 /private/tmp/SG2801-devlogs/PHYSRF1007/native-validation.py 18 refactor-r2 r2 repair-only`, 같은명령의11대상입니다. PRVREG1007/test-implementation.patch·method-preservation.json·source-before/build-r2/final.json·change-contract.json·validation-result.json 및PHYSRF1007의11/18-refactor-r1/r2-summary.json·xcresult·attachments/manifest.json을참조합니다.

## PHYSRF1007 — 두 실기기 native 결과·보존 차이 (2026-10-07, 미완료)

- 실행: 실제 연결/잠금 해제와첫로그의background·recording=false·busy=false·reset settled를확인했습니다. 설정plist/mode JSON/camera log/파일목록과기존journal93개(11=66/18=27)를먼저복사했습니다. Debug SHOTGUIDE_RECORDING_ACCEPTANCE+CameraRestricted/PerformanceManualStart가실제큐격리조건입니다. 이전recipe의ProcessingQueueManualStart는구현이없어사용하지않았습니다. 단일고정DerivedData/jobs4/서명build/동일bundle ID로native42개씩순차실행하고실패대상2개만보정후재실행했습니다. snapshot.py·queue-snapshot.py·native-validation.py·launch-preview.py와정확한모든argv는PHYSRF1007/commands.txt·execution.jsonl에있습니다.
- 기능: 고유42사례의최종결과11 41PASS/1SKIP·18 42PASS/0FAIL입니다. 실제실행은첫84건+보정4건=88건이며최초3FAIL은보존했습니다. Task29·PCM waveform/route9·CV buffer/Video·Creator warm preview/로컬녹화/Cine4개가대상입니다.11 High movie3/18 Action movie5의1080p30 저장본을확인했습니다.18 Auto/Off/High→Cine callback median121.642/120.713/120.409ms·p95 123.657/123.025/123.951ms·61/61/60실제프레임,preview1/movie3·3840x2160@30/f16 및HEVC4K30 로컬녹화3.065초를확인했습니다. callback 수락이며LCD/Metal·Photos 저장수락은아닙니다. 선택검사는saveToPhotos=false이고Photos 전체inventory는미측정입니다.
- 보존: 첫검사직후설정/mode JSON·기존파일2243개의size/mtime·journal93개SHA가동일했고삭제0입니다. 최종18 snapshot에서는camera.mode/video.stabilizationChoice/video.resolution/video.horizonLockMode/cinematic.aperture5개와mode JSON,photo manifest3개/dual-processing journal1개의갱신이확인됐습니다. 해당mtime은KST00:26:23~00:27:11로두번째native(약00:29~00:30)전입니다. 사용자조작·일반/OS재실행 등원인을단정하지않습니다. 미디어삭제는발견되지않았으나전체보존PASS로보고하지않습니다. before/after원본을보존했고새설정/큐를덮어쓰거나자동복원하지않았습니다.11최종snapshot은설정/mode JSON/기존1177파일metadata동일입니다. 두번째실행후journal전체SHA재복사는미완료입니다.
- UI/중단:18은Performance자동녹화없이RecordingRepeat+NoPreferencePersistence+InitialMode cinematic의검증화면을열었지만device log copy가socket close로20,000,000byte에서실패했습니다. 부분로그는수락에서제외합니다. 새경로재복사/11test host 판정은중단됐고현재관련실행프로세스0·중단후새기기명령0입니다.11active PID가완료된restricted test host와달라종료/교체/검증UI launch를하지않았습니다. 사용자화면응답·liveMetal/주체focus·Enhanced/외부route·일반launch 수락은대기입니다.
- 다음: 과거idle snapshot으로재검사를허용하지않습니다. 각실행직전fresh process/lock/recording/busy/Photos·처리·삭제 terminal 및설정/큐snapshot이필수입니다.18보존차이원인확인전재설치/launch/설정·journal복원금지이며현재recipe도재실행차단했습니다. 사용자새변경과test부작용을먼저구분합니다. PHYSRF1007/RFC0201007/CINLAT1006과기존수락대기ID를유지합니다.
- 산출물: PHYSRF1007/11·18-before/after-r1/after-r2/preview-*.plist·json·jsonl,queue-before/after-r1.json과복사원본,refactor-r1/r2.xcresult·summary.json·attachments/,native-test-summary.json·cinematic-readback.json·preservation-readback.json·validation-result.json입니다. source488SHA/HEAD54df1ec/배포archive·실패자료를보존했습니다. 릴리스1.0.2(15)와마지막심사대기기록을유지하며새상태조회/배포·push·simulator/runtime·원본삭제0입니다.

## FPSSEL1007 — FPS 메뉴·선택·실제 적용 불일치 (2026-10-07)

- 결과: 일반 영상/Creator/Cinematic/단일 dual-aspect 캡처는 녹화 전에도 선택 FPS를 적용합니다. 아직 실제 하드웨어가 지원하지 않는 FPS를 성공으로 표시하지 않으며 slow-motion 고속 녹화/프리뷰 분리는 유지합니다. 하단 actual FPS readback은 유지했습니다.
- 원인: 메뉴는 일반 영상 범위로 Cine 최대값을 계산했고 portrait raster 옵션을 strict width/height equality로 찾았습니다. captureFrameRate의 preview30 제한이 포맷60을 덮어쓰고 controller가30으로 재조정했습니다. readonly18 로그 session FE8C783E-995D-40B6-B493-9BA982A1BEBE sequence641/643/650에 3840×2160 Cine 범위24–60/포맷선택60 → preview30 → requested60/applied30 재조정이 남아 있습니다. 이는 수정 전 증거이며 새 빌드 실기기 PASS가 아닙니다.
- 구현: 기존 VideoModes 정책에 모드별 capture FPS, Cine 전용 bounds와 공통 raster 판정을 추가했습니다. CameraFormat에 SDK snapshot의 per-format cinematic range를 전달하고 메뉴 최대/FPS 목록/선택에 사용합니다. 실제 SDK videoFrameRateRangeForCinematicVideo 계약을 사용합니다. crop/framing은 변경하지 않았습니다.
- 검증: 실제 정책 소스와 기존 패키지 테스트 파일로 만든 독립 macOS host target8PASS/0FAIL; 일반 영상 계열 preview60/recording60, Cine30/60 범위·범위없는포맷제외, portrait/landscape 같은 raster, 기존 mode defaults를 검사했습니다. native 기존 해상도 선택 테스트에 portrait4K 두 사례를 추가했고 signed build-for-testing에 컴파일했습니다(실행0). 경계 검사PASS, iOS signed build61.874초PASS, source488 drift0, 7개manifest보존, git diff --check PASS입니다.
- 실기기/제한: 두 기기의 lock/process/현재 preferences/mode JSON/diagnostic log/앱 자체 파일metadata readonly snapshot 성공입니다. 앞선 PHYSRF1007의18 설정·큐 갱신 원인이 미확인이고 fresh Photos/처리/삭제 terminal 전체 수락이 미완료라 설치/종료/launch/촬영0입니다. 새 사용자 설정·앨범·기존 큐 복원/삭제0이며 FPSSEL1007은 실제 메뉴60 선택·active FPS60·녹화 저장본의 두 기기 검증까지 대기로 유지합니다.
- 명령/산출물: /private/tmp/SG2801-devlogs/FPSSEL1007/commands.txt, host-tests.log, host-source.json, build-for-testing-r1.log, build-result-r1.json, package-audit-result-r1.json, source-build-r1.json, cinematic-sixty-root-cause.json, 11·18-readonly-*.plist/json/jsonl, validation-result.json. 앱/테스트 결과물은 /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app 및 ShotGuideTests.xctest입니다. Git commit/push/배포/시뮬레이터/runtime변경0입니다.

## MACROF1007 — 광각 초점 및 접사 꽃 버튼 (2026-10-07)

- 원인: 단일 capture의 configureNearFocus가 자동접사 true인 모든 virtual/AF ultra-wide에 near 탐색 범위를 적용했습니다. 먼 피사체의 초점을 제한할 수 있는 코드 결함입니다. controller.applySettings는 지원 기기에서 false를 true로 강제했습니다. 사용자 이미지의0.5x/Physical 표시는 명시적 초광각 선택이며, 이미지 하나로 자동접사 handoff를 확정하지 않습니다. 두기기 readonly preferences의 autoMacro는true/manual focus mode는automatic입니다. 실제 이번 화면의 초점실패 원인을 실기기 PASS로 확정하지 않습니다.
- 구현: CameraHardwareKit의 CameraMacroFocusPolicy/CameraMacroFocusControl에 공통 정책과 SDK 적용을 둡니다. 켜짐은 전체 AF range(.none), 꺼짐은 range 지원 물리 초광각에서.far입니다. virtual macro off는 AF ultra-wide fallback을 제외하고 기존 telephoto-to-wide fallback을 유지합니다. Cine의 명시적 physical 우선 제약도 유지합니다. SDK의 focusMode 재적용 계약을 적용하되 manual/locked focus를 자동으로 풀지 않습니다. controller의 false 강제true를 제거해 기존 preference 저장을 사용합니다.
- UI: 접사 제어가 가능한 현재 센서에 왼쪽 하단 camera.macro 꽃 버튼을 표시합니다. 노란색On/흰색 사선Off이며 꺼도 버튼을 남겨 재활성화할 수 있습니다. 실제 close-distance 감지 표시가 아닌 Automatic Macro 설정 표시입니다. 녹화/카운트다운/busy/모드전환 중에는 비활성화합니다. unsupported/fixed-focus/front-only 센서는 지원으로 표시하지 않습니다.
- 모드: 단일 photo/video 계열, MultiCam/Creator, MultiPhoto의 preview 순환·tap focus·사진 sustainable format, 독립 Dual Aspect에 같은 SDK 제어를 연결했습니다. MultiPhoto는 현재순환phase뿐 아니라 requestedRoles의 실제 SDK device 지원으로 버튼가용성을 판단하며 후속 phase에서도 꺼짐을 유지합니다. shared-source Dual Aspect는 기존 single capture 경로를 사용합니다. 저장해상도/FPS/quality와 사용자선택physical0.5x 렌즈를 임의로 바꾸지 않습니다.
- 검증: 실제 순수 정책·기존 test target 명의 host3PASS/0FAIL(켜짐의 먼거리허용, 꺼짐 초광각far/다른렌즈unrestricted, fallback on/off와 physical 우선); 최종 signed iOS build-for-testing r3 36.218초PASS, package boundary PASS, source491 drift0/manifest7개동일/git diff --checkPASS입니다. r1/r2 build도성공했고 확장모드/순환센서 지원 수정 후 r3를최종으로 사용합니다. 호스트 정책 SHA가 같아 불필요한 재실행 대신3PASS 근거를재사용합니다. 이전 FPSSEL1007 정책/테스트/feature model SHA를보존했습니다.
- 실기기/제한: 두기기의 fresh lock/process/preferences/mode JSON/diagnostic log/앱 자체 파일metadata readonly snapshot 성공입니다. 기존 PHYSRF1007 설정·큐 차이 원인이 미확인이고 앱들이 실행중이어서 이번 종료/설치/launch/촬영0입니다. 기존 설정/앨범/처리큐 수정·복원·삭제0입니다. 꽃 표시/터치/모드전환 유지, 근거리·원거리 AF, macro fallback active lens, 저장본 화질은11/18별로 pending이며 MACROF1007 ID를유지합니다.
- 명령/산출물: /private/tmp/SG2801-devlogs/MACROF1007/commands.txt, host-tests.log, host-source.json, build-for-testing-r1/r2/r3.log, build-result-r3.json, source-build-r3.json, package-audit-result-r3.json, implementation.patch, 11·18-readonly-*.plist/json/jsonl, validation-result.json. 서명앱은 /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app입니다. Git commit/push/배포/branch/시뮬레이터/runtime변경0입니다.

## ALLVAL1007 — 자동 검증 실행 후 사용자 재시동 요청으로 중단 (2026-10-07)

- 결과: signed iOS r1 11.746초/r2 22.901초 build-for-testing와 package boundary PASS입니다. 기존 native/UI 테스트에 opt-in 실제60FPS capture/movie readback·SDK접사 on/off/기존fallback보존·FPS메뉴/하단60·접사모드별꽃테스트를 추가했습니다. source491 SHA freeze/drift0입니다. 새두종류native/새UI 검사는 중단 전에 도달하지 않았으며 컴파일만 PASS입니다.
- 준비/보존: 사용자가11/18모두idle/home이며 자동검사만 요청했습니다.11홈화면을미러링으로확인했고 두기기fresh lock/process/preferences/mode JSON/app 자체파일metadata와queue217개(11 99/18 118)를복사했습니다. 실제jobjournal93개는11 blocked33/completed33,18 blocked3/completed23/faileddual1입니다. 과거18설정변경시각에 별도app세션의manual mode/settings이벤트가있고 3blocked photo 구성정보·1faileddual journal이변경됐음을확인했습니다. 조작주체나모든원인을단정하지않고최신상태를baseline으로보존했습니다.
- 실행:11전체 ShotGuideTests native suite를시작했습니다. 중단까지로그에완료된292PASS/2FAIL/1SKIP가있으며전체suite PASS가아닙니다. 실패는CameraFeatureModelsTests.testDefaultCaptureSettingsAreSafeAndPreviewOnly의HUD default synchronizedHUD vs originalsOnly와testEnhancedMicrophonePreferenceDefaultsOffAndRoundTrips의격리suite saveSettings가NoPreferencePersistence로억제된assertion입니다. 제품기본값·테스트격리계약을확인해야하며 아직수정하지않았습니다. mdb MAP_FULL 등SDK진단도원본로그로보존합니다.
- 중단: 사용자가맥북재시동을알리며마무리를지시하여이번xcodebuild PID28203의정확한xctestrun경로를확인하고SIGINT만보냈습니다. runner136.300초/exit75로종료했고진행중이던ACTPER MultiCam검사는완료로처리하지않습니다. 이후fresh deviceprocess에서소유한testhost PID14255는없었으며별도terminate를하지않았습니다. 자신의runner0·추가실기기실행0입니다.18native/전체UI0이며사용자재개전재시도금지입니다.
- 중단후보존:11 preferences의변경키0/mode JSON byte동일,기존파일삭제0·기존job journal size/mtime변경0을확인했습니다. 전체journal의after SHA복사는사용자중단으로하지않아SHA보존PASS로표현하지않습니다.18은테스트실행0입니다. 중단후미디어/큐복원·삭제0이며배포/브랜치/commit/push/시뮬레이터/runtime0입니다.
- 산출물/명령: /private/tmp/SG2801-devlogs/ALLVAL1007/commands.txt, build-result-r2.json, source-build-r2.json, run-tests.py,11-native-r1.log/.xcresult/-execution.json,interrupted-test-readback.json,preservation-stop-readback.json,user-restart-stop.json,validation-result.json,pending-request-inventory.json,11/18-queue-before.json 및217개복사원본,before/stopped snapshots입니다. 재개에는fresh상태확인과새label이필수이며기존로그/실패·중단자료를덮어쓰지않습니다.

## RESUME1007 — 재시동 후 검증 복구 진행 (2026-10-07)
- 재개 지시로 현재 소스를 확인했습니다. 이전 /private/tmp/SG2801-devlogs 및 고정 DerivedData는 존재하지 않아 과거 로그/217개 백업/빌드 freeze를 이번 세션에서 다시 확인할 수 없습니다. 이전 문서 수치는 당시 기록으로만 유지합니다.
- test.md 기존 HUD 정책 근거(새 기본 synchronizedHUD)에 맞춰 오래된 기본값 기대를 수정했습니다. saveSettings는 기본 ProcessInfo.arguments를 유지하며 격리 테스트에만 명시 arguments를 전달할 수 있도록 했습니다. 마이크 round-trip과 NoPreferencePersistence의 저장 억제를 함께 검사합니다. 실제 standard 설정에 대한 보호는 유지됩니다.
- 패키지 경계 audit PASS(7 manifests, cycles0, ownership/import violations0), git diff --check PASS. signed build-for-testing 및 두 기기 fresh read-only 설정/기록 복사 진행 중. 기기 설치·종료·시험 촬영은 아직 하지 않았습니다.
- 재시동 후 두 기기 unlock readback은 passcodeRequired=false이지만 앱 프로세스가 남아 있습니다.11 최근 진단은 중단된 multicam recording 구간이며18은 background reset 후 runtime probe입니다. 미러링 연결 시간 초과로 화면을 확인할 수 없어 현재 작업 없음 확인을 요청했습니다.
- 새 명령과 원본 증거: /private/tmp/SG2801-devlogs/RESUME1007/commands.txt, build-r1.log, package-audit.log, source-build-r1.json, snapshot.py, backup-json.py, run-targets.py, 11-before/ 및18-before/. 완료 판정은 대상 실제 검사 후 기록합니다.

- RESUME1007 최신 결과: signed TEST BUILD SUCCEEDED·codesign --verify --deep --strict exit0, source481 drift0. JSON 복사 결과 {"11": {"copied_json": 173, "copy_failures": 0}, "18": {"copied_json": 127, "copy_failures": 0}}입니다. 원본은 기기에 유지했고 이번 실행/촬영0입니다. 두 기기 current idle 확인 대기이며 validation-result.json에 기록합니다.

- RESUME1007 실행 재개: 사용자가 두 기기 모두 작업 없음으로 확인했습니다.11 native-r1은 __TESTROOT__ 상대 경로 오류로 본문0이며 runner가 원래 Products 경로로 확장하도록 수정한 native-r2에서3PASS/1SDK미지원SKIP입니다. 설정 기본/마이크 저장·억제2PASS, Video/Creator HEVC4K60 local 저장PASS(59.95/60fps); Cine4K60/접사 지원 없음은성공으로처리하지않습니다. prefs변경0/기존삭제0/기존 size·mtime변경0입니다. 일부원본의dataprotection extended attribute만추가되어내용변경과구분합니다.
-18 native-r1: 설정2+macro SDK3센서검사PASS, FPS검사는Video/Creator4K60저장까지통과후Cine녹화중앱이내려가실패했습니다.사용자가02:13:28이후직접앱실행·모드변경을확인했습니다. 새 실행의설정과3blocked photo/1failed dual journal 갱신을예전값으로복원하지않고fresh baseline18-before-r2(127JSON/5fresh/오류0)로보존했습니다.
-18 native-fps-r2는실제Video/Creator/Cine 프리뷰·녹화SDK60 및local4KHEVC저장PASS(약59.95/59.95/60fps)입니다. NativeSDK on/off는UW범위none→far→none,가상dualwide/triple UWfallback제외·복구/다른fallback보존을검사했습니다. 실제꽃UI/근거리초점시각평가와구분합니다.
-11UI-r1은runner initialization/automation mode timeout 66.216초로본문0,UI PASS가아닙니다.동일blind재시도없음.미러링대안도iPhone사용중/잠금필요상태라화면미확인입니다.18UI1회검사중이며같은원인이면반복하지않습니다.
-근거: RESUME1007/11-native-r2.xcresult,18-native-r1.xcresult,18-native-fps-r2.xcresult 및각attachments/,saved-movie-readback.json,18-interruption-and-relaunch.json,18-user-change-confirmed.json,18-user-session-preservation-difference.json,11-ui-r1.xcresult,commands.txt.

- RESUME1007 최종 대상 결과(중복 재시도 제외):11 24PASS/3SKIP,18 27PASS/0SKIP,합계51PASS/3SKIP입니다. 제외는11 macro SDK미지원/Cine capture SDK미지원/기존Cine Photos샘플없음입니다.18의초기FPS실패는사용자앱조작중단과연결됐고새기준r2에선PASS입니다. 두기기UI실행은각automation mode init timeout(11 66.216초,18 64.625초)·테스트본문0이며최종native집계와분리합니다. 전체역사적180개temp항목완료로보고하지않습니다.
- 지연:11 Video/Creator/Enhanced 최적callbackmedian77.33/77.62/77.53ms(High녹화유지);18 28.27/27.92/28.19ms(Action5녹화유지).18 warm Cine Auto/Off/High뒤median119.74/120.17/120.42ms,p95122.39~124.81ms,영화3/data1/f16/HEVC4K30 local저장PASS입니다. 화면presentation/실물흔들림은미측정.
- 앨범:11 native앨범20PASS/1샘플SKIP·18 21PASS(선택복사소유권9+loader/실Photos12).양기기현재고화질3영상decode,18nativeCine기존Photos assetready0.0543초/1080x1440frame decode.첨부Cine프레임은흐릿한기존장면이므로초점/시각효과품질PASS와구분합니다.Photos생성/삭제/다운로드0입니다.
- 보존:11최초baseline/18사용자변경후freshbaseline에서prefs차이0,기존파일누락0,원본size/mtime차이는Diagnostics로그만입니다.기존job93개+modeJSON2개=95개를다시복사한SHA모두동일.일부원본의시스템dataprotection extended attribute추가를내용변경과구분했습니다.소스481 drift0,gitdiff--checkPASS,HEAD54df1ec/ownXcode없음.Git/배포/임의복원/시뮬레이터0입니다.
- 실행명령: /private/tmp/SG2801-devlogs/RESUME1007/commands.txt.새대상선택은run-targets.py native-fps/native-latency/native-album/UI분기;최종검사snapshot.py와check-journals.py.결과validation-result.json/preservation-final.json,각xcresult·summary·nativeattachments,11/18-latency-readback.json,18-fps-r2-saved-movie-readback.json,11/18-final-journal-check.json을참조합니다.현재UI자동화연결실패·미러링잠금필요로UI조건에관한ID는유지합니다.

## UINEXT1007 — UI 검증 연결 복구 진행 (2026-10-07)
- 미러링설정readback에서대상이iPhone11 Pro임을확인했습니다.인증/접근설정은변경하지않고닫기만시도했습니다.연결화면이iPhone사용중/잠금필요라요청했고사용자가화면잠금을완료했습니다.
- 이후미러링창getAXState/getApp은Computer Use server timeoutReached(-10005)입니다.CUA kernel reset후enabled surface목록읽기는성공했지만미러링창재선택은같은timeout입니다.원인을미러링앱자체/OS로확정하지않습니다.창목록API는runtime미지원입니다.동일XCTestblind재시도는하지않았습니다.
- 사용자에게Mac미러링앱만종료/재실행을요청했습니다.ShotGuide종료/설치/launch/촬영/설정변경/Photos쓰기삭제0,UI수락미완료입니다.11-ui-next-before snapshot의preferences복사는실패하여fresh보존동등을판정할수없습니다.연결복구후새label로읽습니다.
- 명령/산출물: /private/tmp/SG2801-devlogs/UINEXT1007/commands.txt·readback.json, RESUME1007/11-ui-next-before/의오류로그.해당temp ID유지합니다.

- 추가read-only진단:미러링PID713 sample1초에서main runloop대기상태이며앱자체hang을확정하지않습니다.화면도구의선택/읽기timeout과구분합니다.현재runtime의computer.launch_app도미지원이라도구로메인창재열기불가.미러링접근/인증설정변경·프로세스강제종료0입니다.미러링앱재실행응답대기.

- UINEXT1007 연결 복구: 사용자가미러링앱을재실행한후홈화면/ShotGuide화면조회가성공했습니다. fresh11-ui-connected-before preferences/files복사PASS,직전final대비prefs차이0·기존누락0·size/mtime변경0/source481동일을확인했습니다. argv separator없는launch r1은parser exit64(앱실행0),r2는--분리후NoPreferencePersistence+RecordingRepeat+Video1080p30으로성공했습니다.Performance/자동녹화플래그는없습니다.
- 실제 OS경고: ‘iPhone 카메라를 Mac에서 사용할 수 없습니다.’를화면에서확인했습니다.Apple공식지원120421도미러링중카메라/마이크접근미지원으로명시하므로실제capture-ready/FPSUI수락으로쓸수없습니다. 안내를닫고Mac미러링만정상종료했습니다.이경고는XCTestautomation mode timeout의원인확정과별개입니다.
- 대안준비:QuickTime창getApp조회도timeout으로미진입.현재SPUSBHostDataType/IOUSBHostDevice read-only조회에iPhone0입니다(기존SPUSBDataType은이OS에서빈목록이라host타입으로보정).유선기기연결/잠금해제를요청했습니다.가능하면기존UI runner를변경된USB조건에서검사하고필요시QuickTime실화면을사용합니다.기존화면검증51PASS/3SKIP와이번실제UI수락0을분리하고기능ID를유지합니다.

## 2026-10-07 UINEXT1007 — 아이폰18 USB 연결 후 UI 검사 준비
사용자가 아이폰18 USB 연결을 완료했습니다. USB Host iPhone 식별 일치, passcodeRequired=false, Developer Mode/DDI 사용 가능, fresh18-ui-usb-before 설정 변경0·기존 파일 누락0·size/mtime 변경은 Diagnostics만·source481 drift0입니다. CoreDevice transport는 localNetwork 표시이므로 실제 개발 터널이 USB라고 단정하지 않습니다. 이전 무선/미러링 조건과 달라진 물리 연결에서 기존 서명 빌드 UI2건을 새 label18-ui-r2-usb로 한 번 검사합니다. 현재 로그는 대상 검증 앱의 runtime probe 세션이며 새 녹화/처리 요청 흔적이 없습니다. 근거 UINEXT1007/18-usb-before-readback.json·18-usb-lock-r1.json·18-usb-details-r1.json 및 RESUME1007/18-ui-usb-before/.

## 2026-10-07 UINEXT1007 — USB 첫 UI 실행·검증 기준 결함
18-ui-r2-usb automation 초기화 성공, 실제 UI2건 수행,217.904초/exit65: macro1PASS(FPS1FAIL). Macro 사진·영상·인물·slowMotion·timeLapse·Creator·multiPhoto·dualCapture·dualAspect9모드 On/Off/On, 왼쪽 위치/Off 유지/재활성 screenshot19개. Cine 현재 Wide/Physical은 제어 불가라 unavailable 행이며 근원거리 실물 초점의 수락이 아닙니다. FPS 실패 AX 첨부는 `Resolution, 2160 × 2880 · 60`이며 실제60은 정상입니다. currentVideoResolutionTitle은4:3 프레이밍의 실제 crop을 표시하는데 테스트가3840을 요구한 기준 오류입니다. contains60은2160에도 일치하므로 마지막 FPS 숫자로 엄밀히 검사하도록 보완합니다. UI 후fresh prefs 변경0·기존 파일 삭제0·size/mtime변경 Diagnostics만. 첫실패는 보존하고 유효 native/접사 실행은 반복하지 않습니다. 근거 RESUME1007/18-ui-r2-usb.xcresult·summary.json·attachments/5A202895-5DED-49A3-93E9-5C543C863797.txt·EE663FAF-530F-41CB-A4E7-9BEB0EA3F6E3.txt·18-ui-usb-after-r2/.

UINEXT1007 정정: UI 전체 session 로그를 대조하니 slowMotion/session73088E76와 timeLapse/sessionED24523C가 camera_mode_change_requested→photo로 전환했습니다. CameraCapability.availableModes 및 standardDescriptors에서는 두 독립 모드가 제거되어 Video 안으로 통합된 상태입니다. 따라서 위9행 중 유효 모드 수락은7개(photo/video/portrait/creator/multiPhoto/dualCapture/dualAspect)이며 두 legacy행은 제외합니다. 테스트를 앱의 실제 advertised mode rail로 구성하고 각 launch/센서 선택 뒤 실제 modeLabel까지 확인하도록 보완합니다. Cine current physicalWide는 별도 unavailable입니다. 이 변경도 UI 테스트 파일만 수정하며 app/native 소스는 그대로입니다.

UINEXT1007 r3: FPS1PASS55.476초, Video/Creator/Cine3모드에서60선택·하단정확60·메뉴Selected60 스크린샷6개. Macro는79.435초에dualAspect 기대와shutter value dualCapture 불일치로 실패했습니다. ShotGuideCameraView.modeBinding은선택dualAspect를UI용dualCapture로 매핑하며 기존session에는실제dualAspect가 기록됩니다. 제품변경 없이 Macro 모드 기준을 기존 capabilityReadback `state=ready;mode=...;`로 보완합니다. FPS 메서드는 r3와 완전히 같아 성공근거를 재사용하고 r4는 Macro만 대상 실행합니다. 근거 source modeBinding/18-ui-r3-exact.xcresult 및 fps-method-r3.swift입니다.

UINEXT1007/MACROF1007 Creator 실제 겹침: r3 Creator FPS screenshot25A74F43-1988-40FE-8D65-2D2912702C78.png에서 꽃이 앨범 썸네일과 겹칩니다. 기존 position이 Creator 전체화면 singleMenuFrame.maxY를 따라 bottomControlsTop을 넘는 원인입니다. 위치만 기존 CreatorPromptLayoutGeometry.camera 및 하단 컨트롤 경계 안으로 배치하고 실제flower/recent/shutter CGRect 비겹침을 추가 검사합니다. 이 변경 뒤 새서명빌드의FPS/UI를 대상재검증하며 backendnative/SDK 정책의 유효 근거는 재사용합니다.

## 2026-10-07 UINEXT1007 — 아이폰18 최종 FPS·접사 UI 검증 완료
- 최종 r5 서명 build-for-testing 101.529초/서명 deep strict PASS, source481 drift0. 변경은 ShotGuideCameraView의 꽃 위치와 ShotGuideUITests의 검증 기준 두 파일입니다. 패키지 경계7 manifests/순환0/금지소유·import0 PASS, git diff --check PASS, HEAD54df1ec 유지/ownXcode 없음.
- iPhone18 Pro Max iOS27.2 실제 UI2PASS/0FAIL/0SKIP, 전체238.521초. FPS 케이스64.244초: Video·single Creator·Cinematic에서4K 메뉴→60 선택→하단 마지막 필드정확60→메뉴 Selected60 유지. 스크린샷6개. Video/Cine4:3의 실제crop2160×2880과Creator2160×3840을 구분하며, 이 검사는 실제 메뉴/driver 적용표시의 수락이고 장시간 frame-throughput 품질의 추가 수락이 아닙니다.
- Macro 케이스166.357초: advertised8행을 실제capability capture mode와 대조. Video·dualCapture·multiPhoto·dualAspect·Creator·Photo·Portrait7구성에서On/Off/On,Off 유지/재활성,왼쪽 위치/isHittable,album 및shutter CGRect 비겹침 PASS. Cine current Wide/Physical sensor/format은 제어 불가 행(꽃 없음)입니다. 폐지된slowMotion/timeLapse 독립모드는 포함하지 않았고 DualAspect의UI 그룹명과실제backend mode를 구분했습니다. 이 검사는 근거리/원거리 실물배치·광학화질의 수락이 아닙니다.
- Creator의 전체화면 프리뷰가 앨범 영역까지꽃을 내려놓던 결함을 기존 대본 layout geometry의camera영역과bottomControlsTop으로 제한했습니다. 최종 On/Off 화면에서 꽃이 live 카메라 부분 왼쪽 아래에 있으며 대본·앨범을 가리지 않는 것을 직접 확인했습니다. 대본/배치 선택값을 바꾸지 않았습니다.
- 최종18 before대비 preferences변경0·기존파일삭제0·새파일0·size/mtime변경 Diagnostics만. 기존job/mode28 SHA 전부동일. 기존media는metadata를대조했으며전체원본영상byteSHA를새로복사한것은아닙니다. UI 검사에서 녹화·사진저장·삭제요청0.11은fresh설정변경0·기존job/mode67 SHA동일이나재조회도passcodeRequired=true라새UI실행0이며사용자잠금해제응답대기입니다. 과거11 Video/Creator native60과macroSDK미지원근거는유효합니다.
- 근거: /private/tmp/SG2801-devlogs/UINEXT1007/18-ui-final-r5.xcresult·18-ui-final-r5-summary.json·18-ui-final-r5-attachments/manifest.json·final-ui-evidence-index.json·preservation-final.json·source-final-readback.json·package-boundary-r5.log·readback.json. 원래r2/r3테스트실패는결함원인을명시해보존했고r4는build만실행했습니다. 실기기검증용 Debug1.0.2(15)이며 새배포/심사재제출 작업은 하지 않았습니다.
- 실행: python3 /private/tmp/SG2801-devlogs/UINEXT1007/run-ui-final.py 18; python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 ui-final-after-r5; python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 18 ui-final-after-r5. 실제 xcodebuild와export명령은UINEXT1007/commands.txt 및build-r5-command.json.11 잠금과실물수락이남아UINEXT1007/FPSSEL1007/MACROF1007을temp에서지우지않습니다.


## MACAUT1008 — 자동 접사·꽃 아이콘 제거 (2026-10-08)

- 결과: 접사 수동 꽃 버튼을 공용 preview에서 삭제했습니다. 단일/Creator/Photo/Portrait/Cine·MultiCam·MultiPhoto 순환·shared/독립 DualAspect의 live 경로는 SDK 기본 자동 접사를 적용합니다. 이전 camera.autoMacro 기본설정 키의 읽기/쓰기를 중단하고 기존 값 자체는 삭제하지 않았습니다. legacy Codable Bool은 기존 profile/큐 호환을 위해 유지하되 live 경로에서는 읽지 않습니다. 전체 AF 범위·수동 초점 잠금·Cine 물리 렌즈 우선·선택 품질을 유지합니다.
- 빌드: signed Debug build-for-testing 71.488초 PASS, codesign strict/deep PASS, BOKKI CAM 1.0.3(17), source505 drift0, package boundary PASS, diff-check PASS. 이 개발 변경은 기존 제출 build17 archive/IPA와 구분하며 새 TestFlight 업로드/심사 변경은 없습니다.
- 아이폰18 native: 대상1 PASS/0FAIL/0SKIP (실행17.250초). 물리 UW 및 virtual dual-wide/triple 3센서에서 SDK 기본 자동 설정이 전체 AF 범위 none·지원 fallback을 복구함을 확인했습니다. 검사 중 변경한 센서 설정은 defer에서 기존 값으로 복구합니다.
- 아이폰18 UI: 대상1 PASS/0FAIL/0SKIP (실행61.668초). 실제 지원 mode/ready를 확인한 Cinematic/Video/dualCapture/multiPhoto/dualAspect/Creator/Photo/Portrait 8모드에서 legacy Off 기본설정 인자를 주어도 꽃 버튼이 없고 기존 album/shutter가 존재했습니다. PNG8개 중 Video/Creator도 시각 확인했습니다. 촬영 버튼/Photos 저장·삭제 요청은 검사에서 하지 않았습니다.
- 보존: fresh 전후 JSON127개 비교·원본 파일 삭제0·원본 미디어 size/mtime 차이0·source drift0. Preferences raw Data3개 변화는 JSON key encoding 순서만 달라 실제 값 변화0입니다. JSON raw4개 중 큐3개는 enum-keyed dictionary 순서 및 업데이트 후 앱 컨테이너 경로 재배치로 논리적으로 같습니다(123 SHA동일 + 큐3 semantic동일). Video profile1개는 lens UW→Wide·zoom0.5→1·SW aperture true→false로 실질 변화가 있습니다.
- 차이 조사: UI 종료13:57:21 이후 Settings/mode-settings.json mtime13:57:30, 새 앱 PID34594(실행 주체 미확인) 및 기존 처리 작업의 LUT output/scratch 추가가 관찰됐습니다. 검사 영향과 사용자 직접 변경을 구분하기 위한 질문은 대기이며, 현재 값/신규 산출물은 보존하고 복원·삭제하지 않았습니다. 전체 원본 미디어 bytes와 해당 새 앱의 Photos 작업은 이 검사로 증명하지 않습니다.
- 제한: 아이폰11 disconnected로 미실행. 물리 근원거리 초점 화질 및 거리 변화에 따른 실제 센서 handoff는 미검증이며 설치/SDK/화면 PASS로 대신하지 않습니다. 예전 MACROF1007의 꽃 On/Off 수락은 이번 사용자 지시로 폐기했고 자동/아이콘 부재로 대체했습니다.
- 명령/산출물: /private/tmp/SG2801-devlogs/MACAUT1008/commands.txt·validation-result.json·preservation.json·native-readback.json·ui-readback.json·18-native-r1.xcresult·18-ui-r1.xcresult·18-ui-attachments/. 실제 source 및 별도 실행 명령은 docs/development-validation.md MACAUT1008.


## APRICO1008 — 조리개 Auto 배지 제거 (2026-10-08)

- 결과: CameraLiveApertureButton에서 자동 상태의 흰색 Auto 배지를 제거했습니다. 실제 f값을 반영하는 iris·자동 조리개·접근성 Auto/f값·설정 popup·수동 HW/SW 배지는 유지합니다. 표시 조건/문구/배경만 바꾼 단일 View 변경이며 다른 source504개는 MACAUT1008 hash와 같습니다. 기존 미커밋 브랜드/접사/배포 변경을 보존했습니다.
- 빌드: signed Debug build-for-testing14.148초 PASS, codesign deep/strict PASS, source505 drift0·diff-check PASS. 기존 1.0.3(17) Debug를 갱신했고 배포 archive/IPA/ASC/심사는 변경하지 않았습니다.
- 아이폰18 Pro Max: 기존 opt-in UI 검사1개를 재사용해 actual ready/controls를 지원8모드(Cine/Video/dualCapture/multiPhoto/dualAspect/Creator/Photo/Portrait)에서 확인했습니다.1PASS/0FAIL/0SKIP, 실행69.750초. 새 테스트/시뮬레이터/runtime은 만들지 않았습니다. PNG8개 중 Video/Photo에서 Auto 글자·사각 배지 부재와 iris 유지가 시각 확인됐습니다. 이 테스트의 자동 assertion은 mode/controls/접사 버튼 부재이며 Auto 배지 자체는 실제 PNG 시각 근거와 코드 diff로 검증합니다.
- 표시 외 경로: f값 읽기/4Hz 갱신/아이콘 값 계산/접근성/조리개 편집 binding은 bytes가 바뀌지 않았습니다. 촬영/Photos 쓰기·삭제 및 처리 목록 삭제를 검사에서 호출하지 않았습니다.
- 기기: 아이폰11 disconnected여서 미실행. 아이폰18 검사 전 lock 해제/Developer DDI에 따라 기존 사용자 restart override를 적용했으며 idle 확인으로 바꾸지 않습니다.
- 보존 대조 제한: before JSON127개는 MACAUT1008/18-after의 복사본 SHA를 fresh 기기 metadata 완전 일치로 재사용했습니다. after는122개(121 exact metadata 재사용·1 fresh copy)이며 기존121개 SHA동일,1개 Settings/mode-settings.json 변경,5개 JSON/4개 처리 디렉터리가 사라졌습니다. Preferences는 serialization 순서 변화와 별개로12개 실제 값이 바뀌었습니다(Video→dualCapture, HW only→SW+HW, 영상 format automatic, enhanced mic false→true 등).
- 시점/미확인: UI 종료14:28:07·마지막 test app PID34818 이후 새 앱 PID34823, mode profile mtime14:29:05. 기존 blocked MultiPhoto3 take 및 LUT 실패 DualCapture1 take의 app 내부 staging/큐 파일이 사라졌습니다. 이전 manifest에는 원본 Photos ID가 각각3/3/3/2개 저장돼 있었지만 현재 Photos 자산 존재는 재조회하지 않았습니다. 직접 설정 변경/작업 삭제 여부를 사용자에게 질문했으며 대기 중입니다. 원인·보존 PASS로 단정하지 않고 현재 값/파일을 복원·덮어쓰기·추가 삭제하지 않습니다. before JSON/metadata/전체 scope patch를 로컬 증거로 보존합니다.
- 명령: /private/tmp/SG2801-devlogs/APRICO1008/commands.txt; build.py·snapshot.py before/after·run-target.py ui·verify.py. 산출물: 같은 폴더 validation-result.json·preservation.json·file-comparison.json·aperture-button.patch·18-ui-r1.xcresult·18-ui-summary.json·18-ui-attachments/·ui-readback.json. 실제 Swift source와 변경 범위는 change-scope.json.


## LOC10C1008 — 아시아10개국·지역 스토어 제목/대표 사진 현지화 (2026-10-08)

- 결과: 1.0.3(17)에서 신규8언어(ja,zh-Hans,zh-Hant,id,ms,vi,th,hi)의 제목·부제·설명·키워드·프로모션 문구와 대표 사진1장씩 총8장을 추가했습니다. 사용자 수정 지시대로 영어권은 기존 en-US로 통일했습니다. 일본·중국 본토·대만·홍콩·인도네시아·말레이시아·베트남·태국·인도·싱가포르10개국·지역 대상이며 중국어 공유로8locale입니다. 전체10locale/사진20장입니다.
- 상태: 시작과 mutation 직전 버전/제출 WAITING_FOR_REVIEW를 확인해 기존대기 제출e1367317-e1bf-477e-aa4f-d396dde63c38만 회수했습니다. 새4ce3e64e-f73e-4b0e-91fe-56f548b03cb0으로2026-10-08T07:03:30.818Z(16:03:30 KST) 재제출했고 독립GET 버전/제출 WAITING_FOR_REVIEW, 같은build17/4b3ded30-7ff2-4701-9f4f-8f860983461a VALID입니다. 공개 완료가 아닙니다.
- 검증: 제목≤30·부제≤30·keywords≤100자/byte·promo≤170·description≤4000,8PNG1242×2688 RGB/alpha없음. 원본 actual UI 영역y660..<2240 pixel차이0,8장 시각 확인에서 문자/본문/UI 겹침 없음. 각locale 서버 내용과 파일명·크기·순서·MD5·규격 일치,8asset COMPLETE/errors없음입니다. 새 사진의 예시 장면은 원본 AI작례이며 simulator sample 값·기기/모드 제한 고지를 현지어로 유지합니다.
- 보존: 기존ko/en-US 필드·localeID·사진12장 ID/순서/MD5/파일명/규격/CDN 동일. primaryLocale en-US·same build17·copyright/releaseType AFTER_APPROVAL·HealthKit 삭제 메모 등reviewDetail SHA70f3a46880212fa522be8bbc948eb5918ec8b2ec5d6c4761aeb592aa58c237b9 유지. 대상10개국·지역 availability=true지만 CANNOT_SELL/AVAILABLE_FOR_SALE_UNRELEASED_APP이므로 승인/공개 전입니다. 지역/가격 mutation0.
- 범위/제한: 신규locale의 수평 고정 대표 사진만1장씩입니다. 기존한/영12장에는 YYY CAM 마케팅 문구가 남아 있고 이번신규8장은BOKKI CAM입니다. App Store metadata 번역이며 앱UI8언어 배포를 뜻하지 않습니다. 현재 앱 소스 WIP/앨범/기존큐를 건드리지 않았으며 바이너리·TestFlight·기기·Git 작업0. 기존11 수락/18 큐·설정 차이 원인 미확인은 별도 유지.
- 처리 근거: Apple이 AppInfoLocale 생성과 동시에 빈 version locale을 만들었으므로 초기ja POST409를 GET/PATCH로 해결했습니다. 실현값을 읽고 수정했고 기존locale/사진 삭제0입니다. 영어imagegen 시안은UI가 다시그려져 업로드하지 않았으며 최종은 기존원본 화면/현지어문구를 분리한 native canvas 템플릿입니다. Chrome download event 대기는 본문PNG 저장 뒤 이벤트 확인만 timeout이었고 이후 local export 결과의 파일/언어 매칭·PNG규격·원본UI equality를 독립 검증했습니다.
- 명령·산출물: /private/tmp/SG2801-devlogs/LOC10C1008/commands.txt·api-commands.jsonl·upload-operations.jsonl·asset-preflight.json·target-market-availability.json·localization-verification.json 및각raw readback. 유지용자료는 docs/app-store/LOC10C1008/README.md·commands.txt·metadata.json·preview.html·serve_preview.py·verification.json·asset-manifest.json·screenshots/8PNG·source-screenshots/참조1PNG·readback-gallery.jpg입니다. 실제업로드 후complete와title/description/checksum 비교,심사재제출뒤최종state/build/metadata 동일 GET까지 확인했습니다. 새binary/기기 테스트는 해당 요청의검증대상이 아닙니다.


## MAPBGO1009 — 지도 배경 On/Off 메뉴 (2026-10-09)

- 결과: 상단 GPS HUD 메뉴의 Dashboard에 `Map Background → On / Off`를 추가했습니다. 한국어는 `지도 배경 → 켬 / 끔`입니다. Off는 사방 디밍·지도 fill/배경 레이어·저장 raster의 2px 도킹 띠를 숨기며 도로·경로·위치 화살표·방향·출처 표시는 유지합니다. 지도 위치·크기·배치·방향·투영·편집·opacity와 원본 두 영상 정책은 유지했습니다.
- 저장/호환: RideHUDLayoutSnapshot과 RideHUDExportLayout에 mapBackgroundEnabled를 저장합니다. 이전 JSON·처리 journal의 누락 값은 true이며 기존 widget/orientation을 보존합니다. 녹화 스냅샷과 실시간 PIP 지도, Controller 후처리 및 Deferred build/검증/재사용 5호출점에 기록값을 전달했습니다. 배경 메뉴는 기존 녹화/countdown/편집 중 변경 금지를 따릅니다. 기본 On 입력에서는 signature의 optional 필드를 생략하여 cache version11과 이전 On signature를 유지하고, Off cache만 구분합니다. 캐시/기존 큐를 일괄 삭제하거나 재설정하지 않았습니다.
- 빌드/검토: signed Debug build-for-testing r1 59.271초 및 r2 22.227초 성공. r1은 실패가 아니며 UI 검사 3메서드에 MainActor를 명시한 r2입니다. r1 build/source/log와 변경 전 소스15개를 보존했습니다. source505 drift0, 변경 단위 경고0·JSON 카탈로그 유효·git diff --check 통과·codesign --verify --deep --strict 통과. App/Git/Store 버전·배포 변경0, 새 시뮬레이터/runtime0입니다. 모든 다른 dirty 변경을 보존했습니다.
- 아이폰18 native: iOS27.2, 대상10PASS/0FAIL/0SKIP, 전체 명령15.738초. 이전 UI/journal JSON defaultOn·Off 설정 저장/복원 및 기록 스냅샷 고정·기존 On cache byte signature 및 readback·Off cache 분리·실제 MapLibre view/tiles 재사용과 양 dock/floating 레이어 전환·기존 On 디밍·저장 도킹48조합을 확인했습니다. Off 미리보기/저장 alpha clear 및 불필요한 export dock strip 부재를 검증했습니다. 실제 Off snapshot에서 도로3814pixel과 투명38715/44030pixel을 확인했고 Off cache가 Off에서만 검증됩니다. 실제 저장 경로의 snapshot/cache/raster 근거이며 새촬영/Photos 저장 영상 수락은 아닙니다.
- 아이폰18 UI: 실제 후면/전면 카메라 세로 영상과 portrait UI 안의 가로 영상에서2PASS/0FAIL/0SKIP, 전체64.537초. 실제 상단 지도 메뉴 On 선택 표시 → Off 탭 → 미리보기 Off 접근성 값/화면 → 메뉴 Off 선택 표시 → On 탭/미리보기 복원을 확인했습니다. 세로 map frame(0,728.333,440,140.667), 가로(0,557.333,440,44.333)은 모든 전환에서 동일했습니다. screenshot8장·readback2개를 보존했습니다. 한 가로 Off screenshot에는 시스템 알림 banner가 겹쳤으나 지도 영역 검사는 영향을 받지 않았으며 알림 설정은 변경하지 않았습니다. 실물 폰 회전은 미실행입니다.
- 설치: 두 기기에 BOKKI CAM1.0.3(18) 검증한 동일 Debug 앱을 설치했습니다.18 5.000초/11 23.144초 성공, 설치 apps readback의 이름·version/build·기존 bundleIdentifier 일치. 일반 앱 새launch는 하지 않았고 테스트 실행과 분리 기록합니다.
- 보존: fresh before/after에서 두 기기 preferences·mode-settings 의미 변화0. 기존 앱 큐/미디어 존재·size/mtime 변화0·삭제0, source drift0입니다. 원본 전체 bytes/Photos 앨범은 재복사·열거하지 않았으며 촬영/Photos 쓰기/삭제 요청0입니다. 배포 archive와 기존 증거/설정/큐를 초기화하지 않았습니다. 현재 잠금 상태11 passcodeRequired=true/18=false입니다.
- 남은 수락:11은 잠겨 native/UI 실행0. 잠금 해제 후 새 stage의 보존 snapshot과 source/lock을 확인하고 최신 MAPBGO1009 `run-device.py 11 native r1`, `run-device.py 11 ui r1`을 순서대로 실행합니다. 대표님 화면 확인과 새촬영/Photos end-to-end 수락도 별도 대기로 temp에 유지합니다.
- 명령/산출물: `/private/tmp/SG2801-devlogs/MAPBGO1009/commands.txt`, build.py·run-device.py·install.py·snapshot.py·verify-preservation.py, verification.json·preservation.json·scope-audit.json·source-build.json·installed-source.json·양 install-result.json, 18-native-r1.xcresult/summary/attachments와18-ui-r1.xcresult/summary/attachments. 화면 `/private/tmp/SG2801-devlogs/MAPBGO1009/18-MAPBGO1009-portrait-menu-on-selected.png`·portrait-preview-off.png·portrait-preview-on.png 및 real-off-map.png. 앱 `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`.


## HUDSPD1009 — Dashboard Grade를 속도로 교체 (2026-10-09)

- 결과: Grade는 이동 구간의 경사도(%)입니다. Dashboard의 해당 슬롯을 Speed(한국어 속도)로 교체하고 기존 GPS-derived telemetry.speedMetersPerSecond를 사용합니다. 기존 RideMeasurementSystem의 locale/기기 단위에 따라 km/h 또는 mph를 표시합니다. 속도 미수신/음수/비유한값은 --, 유효한 정지는0.0,100미만은 소수1자리/100이상은 정수이며 preview와 저장 renderer가 CameraUI HUDSpeedText를 공유합니다. Grade가 있던 자리의 위치·크기·편집·배경/방향·다른 위젯은 그대로 사용합니다.
- 호환/범위: RideHUDWidgetID의 Swift case를 speed로 바꾸되 raw value grade는 유지했습니다. 기존 widgets JSON/저널/접근성 identifier를 강제 마이그레이션하거나 초기화하지 않습니다. 저장 위젯이 있는 과거 journal도 같은 슬롯에서 Speed로 그립니다. 명시적 dashboardLayout이 없는 아주 오래된 journal의 legacy fallback renderer는 이전 Grade/Speed 배치를 유지했습니다. 위치 ID 참조의 기존 테스트5곳과 현재 UI label 기대값1곳을 갱신했습니다. 기존 Grade telemetry 계산/기록 자체는 유지하며 새 센서/프레임 관찰·Published·timer·큐 변경은 없습니다. 앱3파일/문자열1/기존테스트4파일 및 패키지formatter·test2새파일이 범위입니다.
- 호스트: 실제 CameraUI formatter/test와 byte/SHA 동일한 최소 macOS package에서2PASS/0FAIL/경고0. missing/invalid GPS와 정지의 차이,9.3/5.8 및 고속 precision을 확인했습니다. 일반 CameraUI 전체 package나 새 simulator는 생성하지 않았습니다. `host-source-readback.json` 참조.
- 빌드: signed Debug build-for-testing r1 50.871초/r2 4.336초 성공, source507 drift0(새 untracked package Swift2파일 포함), 변경 단위 경고0·Localizable JSON 유효·git diff --check·codesign --verify --deep --strict 통과. r1/r2 소스/로그와 변경 전8파일을 보존했습니다. 둘 사이 production 소스는 전부 SHA 동일이며 r2는 아래 OCR assertion만 바꿨습니다. 새2파일은 SwiftPM 타깃에 자동 포함됐습니다.
- 아이폰18 native: iOS27.2, 고유 대상7PASS. r1은6PASS/1FAIL(12.543초)이며 실패는 OCR의 Latin KM을 Cyrillic КМ으로 읽은 단위 문자열 비교1건입니다. 실제 이미지 Speed9.3 KM/H·5.8 MPH, GPS 값과 Grade 변경에 따른 bitmap 불변은 정상입니다. 두 known lookalike만 검사에서 정규화하고 raw text/이미지/실패 xcresult를 보존했습니다. r2에서는 실패1개만 재실행1PASS/0FAIL(12.287초)이며 변환 전 test file SHA 역검증으로 나머지 모든 byte와 production이 동일함을 확인해 이전6PASS를 재사용했습니다. legacy grade slot 위치/scale·journal·background/direction 보존, 저장 GPS speed9.3/5.8 OCR·Grade99→-23이어도 Speed crop byte 동일·nil과zero output 구분, 기존 accent 좌우·Off background·Gaussian dim alpha 회귀도 통과했습니다. 원본 r1 failure를 전체0FAIL로 덮어쓰지 않습니다.
- 아이폰18 UI: 실제 후면/전면 카메라 미리보기 및 고정 GPS fixture2.58m/s에서2PASS/0FAIL/0SKIP(48.221초). en_KR은 Speed9.3 KM/H, en_US는 Speed5.8 MPH, Grade 텍스트 부재를 확인했습니다. 길게 누르면 같은 슬롯을 Speed로 선택하고 resize handle 및 숫자/단위가 유지됩니다. 두 단위 widget frame(6,438.333,169.333,79.333) 동일. screenshot4장/readback2개를 보존하고 시각 확인했습니다. 이 검사는 실제 기기 UI와 고정 telemetry 값의 결합이며 실물 이동 GPS 측정은 아닙니다.
- 설치: 양 기기에 동일 signed Debug BOKKI CAM1.0.3(18) 설치/readback 완료.18 3.005초/11 9.870초, 이름·version/build·기존 bundleIdentifier 일치. 일반 앱을 새launch하는 도구 호출은 하지 않았습니다. Git/Store 변경0·새 simulator/runtime0입니다.
- 보존:11 prefs/mode-settings 의미 변화0, 현재 잠금으로 native/UI 실행0.18은 after의 prefs15키와 mode-settings 의미 변화가 있어 **변화0으로 보고하지 않습니다**. 29,558,220bytes/손상0의 실제camera-latest에서 자동 UI 종료10:37:17.739 이후10:38:08의 별도 session84F65E0C-F895-4E31-92F8-D86F195EE0F5가 시작됐습니다.10:38:14~30 속도 슬롯 rawgrade 이동·배경Off,10:38:38~46 dualCapture→Video→Cinematic→Video가 기록됐고 저장 값(grade normalizedY0.4476987, mapBackgroundEnabled=false)과 일치합니다. 새 실행의 실제 주체는 비동기 질문 중입니다. 현재 값을 복원/덮어쓰기·프로세스 종료하지 않았으며 raw preservation.json과 preservation-interpretation.json을 구분합니다. 이 세션은 테스트 종료 후지만 그 사실만으로 사용자 직접 조작을 확정하지 않습니다.
- 기존 파일: Settings/mode-settings.json 이외 기존 큐/미디어 존재·size/mtime 변화0·삭제0, source drift0입니다. 원본 전체 bytes와 Photos 앨범은 재복사·열거하지 않았고 이번 촬영/Photos 쓰기/삭제 요청0입니다. 현재 before/after lock11=true/18=false입니다. 현재 설정·앨범·기존 처리 큐·배포 archive/이전 증거를 초기화하지 않았습니다.
- 남은 수락:11 잠금 해제 후 새 stage 보존 snapshot/현재source guard/lock으로 `run-device.py 11 native r1`·`run-device.py 11 ui r1`을 순차 수행합니다. 실제 이동GPS·새녹화/Photos 저장본·대표님 화면 수락 및18 후속 실행의 주체 확인은 temp에 유지합니다. 이전 request runner는 source가 달라 바로 재실행하지 않습니다.
- 명령/산출물: `/private/tmp/SG2801-devlogs/HUDSPD1009/commands.txt`, build.py·run-device.py·install.py·snapshot.py·verify-preservation.py, verification.json·scope-audit.json·source-build.json·validation-reuse.json·installed-source.json·양 install-result.json,18-native-r1/r2.xcresult/summary/attachments 및18-ui-r1.xcresult/summary/attachments. 화면 `/private/tmp/SG2801-devlogs/HUDSPD1009/18-HUDSPD1009-en_KR-speed-preview.png`·en_US-speed-edit.png·saved-metric.png·saved-imperial.png. 앱 `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`.

## HUDGRD1009 — Dashboard 속도 유지 및 Grade 추가 (2026-10-09)

- 결과: Speed는 그대로 두고 Grade(경사도 %)를 별도 위젯으로 추가했습니다. 기존 GPS telemetry.gradePercent를 정수 %/미수신 --로 preview와 저장 renderer에 표시합니다. 새 Grade 기본 위치는 오른쪽(0.84,0.40), 개별 선택·이동·크기 조절을 지원합니다. HUDSPD1009의 Grade 부재 UI 기준은 이번 요청으로 대체됐습니다.
- 보존: Speed persisted/accessibility ID grade와 위치·크기를 유지하고 신규 Grade는 gradient ID를 사용합니다. 기존 layout을 부분 decode해 fallback만 제공하며 저장된 사용자 값·지도 방향/배경을 초기화하지 않습니다. 신규 export는 8위젯, gradient 없는 기존 journal/큐에는 Grade를 추가로 그리지 않습니다. archive roundtrip/기존 rendered pixels 불변을 검사했습니다. 새 frame observer/timer/Published 0, 문자열 catalog는 1줄 텍스트 추가만 했습니다.
- 빌드: signed Debug build-for-testing r1 37.713초 PASS, 테스트 fixture 수정 후 r2 4.538초 PASS. source507 drift0·strict codesign PASS·git diff --check PASS. 수정 라인 신규 warning0; 변경하지 않은 UI 테스트 라인의 기존 warning24는 원본 줄 대응으로 구분했습니다.
- native/저장 raster: iPhone18 고유8PASS. r1 7PASS/1FAIL은 좌우 이동 중 Grade와 Altitude의 같은 Y 때문에 accent 측정 픽셀이 겹친 fixture 문제였습니다. 측정 대상만 Y0.80으로 분리한 r2 failed-only1PASS, production 동일 및 fixture 역변환 파일 SHA 일치로 기존7PASS를 재사용했습니다. 실패 원본/로그/xcresult는 보존합니다. Grade3%·-12% OCR, nil/zero 구분, 속도9.3KM/H·5.8MPH, 기존 Speed/지도 보존·새 Grade 독립 roundtrip·세로/가로 기본 배치 비중첩·옛 journal 렌더 불변을 확인했습니다. 기존 HUDSpeedText 호스트2PASS는 소스/테스트 SHA 동일로 재사용했습니다.
- 실기기 UI: iPhone18 actual camera + 고정 GPS2.58m/s·Grade3% fixture에서 2PASS/0FAIL/0SKIP(61.420초). metric9.3KM/H·imperial5.8MPH와 Grade3% 동시 표시, Speed/Grade 각각 선택, Grade 이동(.840,.400→.783,.426)·크기(1.00→1.12) 변경 및 Speed 배치 불변을 확인했습니다. 실제 화면4장/텍스트 readback2장·저장 합성 이미지2장을 보존하고 대표 이미지를 직접 확인했습니다. 실제 이동 GPS/Grade 측정·새 촬영·Photos 저장본 수락과 구분합니다.
- 설치: 양 기기 BOKKI CAM1.0.3(18) 로컬 signed 개발 빌드 install/readback PASS(18 4.825초/11 16.882초). iPhone11은 전후 passcode locked로 native/UI를 실행하지 않았습니다.
- 데이터: 양 기기 전후 prefs 의미 변화0·mode-settings 의미 변화0·기존 앱 큐/원본 존재·size/mtime 변화0·삭제0·Photos 촬영/쓰기/삭제 요청0. 이전 HUDSPD1009 이후 사용자가 가진 현재 설정을 이번 baseline으로 보존했습니다. 기존 별도 세션 변경의 실행 주체 확인은 이번 변경 보존 결과와 별도이며, 과거 값 복원0입니다. Git commit/push·스토어 수정0.
- 남은 수락: iPhone11 해제 후 최신 source guard/새 전후 stage로 동일 native/UI, 실제 이동 GPS/Grade·새 촬영/Photos·대표님 화면 수락. temp.md HUDGRD1009 유지. 이전 HUDSPD1009의 Grade 부재 검사는 이 요청의 Speed+Grade 동시 표시 기준으로 대체됩니다.
- 명령/산출물: `/private/tmp/SG2801-devlogs/HUDGRD1009/commands.txt`, build.py·run-device.py·install.py·snapshot.py·verify-preservation.py, verification.json·source-readback.json·scope-audit.json·validation-reuse.json·incremental.patch·source-build-r1.json/source-build.json·installed-source.json·양 install-result.json·preservation.json,18-native-r1/r2.xcresult/summary 및18-ui-r1.xcresult/summary/attachments. 대표 화면 `/private/tmp/SG2801-devlogs/HUDGRD1009/18-HUDGRD1009-en_KR-speed-grade-preview.png`·en_US-grade-edit.png·saved-speed-grade.png. 앱 `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`.

## HUDREC1009 — 녹화 시점 거리·평균 페이스 및 HUD 위치 수정 (2026-10-09)

- 결과: 녹화 요청에서 거리/경과시간을 0으로 초기화하고 해당 녹화의 평균 페이스(경과시간÷거리)를 사용합니다. 미리보기 이동은 제외하며 종료 후 두 값을 동결하고 다음 녹화에서 다시 초기화합니다. 녹화 전/유효 이동 없음은 거리0.00·페이스--입니다. 속도·Grade·고도·현재 GPS는 실시간 값을 유지합니다. 평균 페이스 선택 질문은 미답변 상태여서 안내한 권장 기준으로 구현했습니다.
- 원인/구조: 미리보기부터 누적하던 reducer와 순간 속도 기반 Pace를 CameraCore의 RideRecordingMetrics로 분리했습니다. 시작 경계에 걸친 GPS 구간은 녹화 부분만 반영하며 GPS 갭/오래된·역순 샘플/중복/시작 취소를 보호합니다. preview·실시간/지연 저장 renderer에 같은 측정값을 전달합니다. recordingMetrics 없는 기존 journal은 기존 순간 페이스를 유지하고 기존 큐를 마이그레이션하지 않습니다. 신규 timer/observer/Published0, xcstrings 수정0.
- 위치/터치: Dashboard 텍스트가 전체 화면에 배치되던 것을 지도와 같은 실제 영상 좌표로 맞췄습니다. 저장된 정규화 위치·크기를 초기화하지 않습니다. 영상 하단까지 닿은 지도(zIndex2.5)가 controls(zIndex2)의 셔터를 가려 첫 시작 이벤트가 없었고 자동 hit point가{-1,-1}이었던 문제도 확인했습니다. controls를 위에 두고 비대화형 배경·빈 하단 hit 영역·정보용 포맷 readback이 지도 편집을 막지 않도록 수정했습니다. 실제 GPS 좌표가 이상한지 여부는 고정 fixture 검사로 판정하지 않았습니다.
- 계산/저장: 동일 source 호스트3PASS. iPhone18 native고유9PASS(초기8PASS/1FAIL→실패 저장 페이스 OCR1PASS), iPhone11 native고유9PASS(초기8PASS/1FAIL→실패 저장 속도 OCR1PASS). 녹화 시작0/선행 이동 제외/시작 경계 분할/종료 동결/새 녹화/취소/GPS갭·역순·재개/기존 journal·timeline roundtrip을 확인했습니다. 저장 raster의 거리0.10KM·0.06MI와 평균 Pace5'00"/8'03" 및 Speed9.3KM/H·5.8MPH, Grade3/-12%를 검사했습니다.
- 실기기 UI: 양 기기 각각 고유3PASS/0미실행/0SKIP.11-ui-r1의3PASS(147.570초),18-ui-r4의Speed+Grade1PASS와18-ui-r5의2PASS(97.540초)를 최신 동일 production SHA로 재사용합니다. 실제 카메라+고정 GPS fixture에서 Equal Split/PiP 실제 메뉴 선택, 8위젯 영상 범위 내 배치, 지도 길게 누르기·편집 손잡이, Speed/Grade 독립 편집, 두 번의 녹화 시작·완료·재시작을 확인했습니다. 최종 UI 녹화는 각2회이며 savedToPhotos=false 조건입니다. 최종 runtime에서11 back/front프레임60/60·60/59,18 46/46·45/44; 각 시작/완료2·실패0입니다.11/18 최종 로그20,606,313/30,587,639bytes·깨진JSON0입니다.
- 실패/검사 보정:18-native-r2 Pace OCR에서 단위 slash를 숫자1로 읽어 정확한5'00"을5001로 비교했습니다. 값의 첫 숫자 토큰만 검사해 보정했습니다.11-native-r1은 H/P를 Cyrillic Н/Р로 읽어 기존 두 OCR 유사문자 정규화에 해당 두 글자만 추가했습니다. 원문 OCR·PNG와 실제 숫자/단위 assertion은 보존합니다.18-ui-r1/r2/r3은 지도/controls 겹침과 지도 정보행 터치 차단을 확인했으며 r4는 선택값 대신 generic label Layout을 읽은 assertion 오류였습니다. 레이아웃은 초기 모드에서 저장 launch key가 무시됨을 확인해 실제 UI 선택/접근성 value로 검증했습니다. 실패 원본 xcresult/log/source와 역변환 SHA/production 불변 근거를 보존했습니다. native/host 변경 없는 유효 검사는 재사용하고 실패·변경 범위만 재검증했습니다.
- 빌드/설치: 최종 signed Debug build-for-testing7.027초 PASS/source509 drift0/strict codesignPASS/git diff --checkPASS/수정 라인 신규 warning0. 양 기기 BOKKI CAM1.0.3(18) 로컬 install/readbackPASS(18 3.225초/11 10.136초). 기존 설치 근거는-r2 파일로 보존합니다. 앱 SHA와 상세 단계는 installed-source.json/source-build.json/verification.json입니다. 소유 build lock 해제를 확인했습니다.
- 보존:11은 해제 후 새 before-r2,18은 이번 before와 최종 after를 비교했습니다. 양 prefs 의미 변화0·mode-settings 의미 변화0이며 설정 JSON은 양쪽 raw SHA도 동일합니다.18의 Settings/mode-settings.json은 수정시각만 바뀌어 raw preservation과 interpretation을 구분했습니다. 기존 JSON11=173/18=124, 해당 설정 파일 외 기존 큐/원본의 존재·size/mtime 변화0·삭제0입니다. 전체 원본 파일 해시나 Photos 열거를 수행한 검사는 아닙니다. Photos 쓰기/삭제 요청0, 과거 설정 복원0.
- 남은 수락: 실제 위치/이동 GPS와 거리·평균 페이스, 새 Photos 저장본 재생, 대표님 HUD 배치 수락. '위치'의 GPS/HUD 대상 질문은 미답변입니다. temp.md에는 실제 미완료 수락만 유지합니다. 이전 지도 디밍/전체 과거 회귀의 별도 수락은 이번 scoped 검사와 구분합니다.
- 명령/산출물: /private/tmp/SG2801-devlogs/HUDREC1009/commands.txt·verification.json·review.json·incremental.patch·scope-audit.json·source-build*.json·validation-reuse.json·preservation.json·preservation-interpretation.json·runtime-recording-readback.json. host/ 및 host-tests.log,18-native-r2/r3.xcresult·11-native-r1/r2.xcresult·11-ui-r1.xcresult·18-ui-r1/r2/r3/r4/r5.xcresult/summary/attachments. 대표 화면18-ui-r5-HUDREC1009-pictureInPicture-idle-video-bounds.png·map-edit-after-controls-priority.png·recording-2-zero-missing-movement.png,11-ui-r1-HUDREC1009-pictureInPicture-readback.txt. 앱 /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app. 실제 명령은 같은 폴더 build.py·run-device.py11native/r1/r2/ui/r1·18ui/r5·install.py·snapshot.py11before-r2/11after/18after·verify-preservation.py·final-audit.py 및 git diff --check입니다.

## HUDOVL1009 — Dashboard 카드 충돌 방지 구현·렌더 검증 (2026-10-09)

- 요청/원인: 제공 실촬영 화면에서 왼쪽 Pace·Altitude·Speed·Acceleration이 겹쳤습니다. 이전 편집은 각 카드를 화면 안에만 제한하고 카드 간 충돌을 검사하지 않았습니다. Pace485'24"처럼 긴 값도 대상입니다.
- 구현: CameraUI의 순수 HUDWidgetCollisionLayout을 미리보기·저장 renderer·drag/resize/접근성 편집이 공유합니다. 비충돌 카드 위치와 카드 scale/지도 위치는 보존하고 충돌 카드만 가까운 빈 공간으로 옮깁니다. 정렬은 요청 Y 순서를 사용하고 편집 중 다른 카드는 고정합니다. 자동 표시 보정은 in-memory이며 사용자 편집 전에는 preferences/journal/큐를 쓰지 않습니다. renderer는 draw당 한 번 resolve하고 live도 표시 snapshot을 재사용합니다. Dashboard 값만 긴 한 줄 축소, 제목/단위 한 줄; 기존 Speedometer 규칙은 유지합니다.
- 호스트: 순서 보존까지 반영한 최종15PASS/0FAIL(충돌4 + 오디오 mix window2 + 기존/신규 fusion9), production/test 정확한 byte parity. 작은 canvas·가로·세로·7개 최대1.6scale·불가능 배치 거절·고정 카드·nearest drag/resize·결정성을 확인했습니다. 원래 fusion 엔진의 noise 회귀 FAIL과 새 PASS는 OMNASP1009에 분리 기록합니다.
- 아이폰11 Pro iOS27.0.1 native: r1은 HUD/원형 등9PASS와 callback-order fixture1FAIL. AVAssetReader가 track과 다른 AVURLAsset을 쓰던 테스트 fixture를 수정한 r2는11PASS/0FAIL/0SKIP. 실제 제보 cluster 순서, 여러 canvas 충돌 없음/idempotence·원본 layout/지도 불변, native saved raster의485'24" OCR를 확인했습니다. 대표 산출물 11-native-r2-HUDOVL1009-separated-long-pace-saved.png를 직접 확인했습니다. 이후 production 변경0, 실제 촬영 전용 독립 테스트만 추가해 validation-reuse.json/source SHA로 r2를 재사용합니다.
- 화면 수락 대기: 11 UI r1/r2는 com.apple.sharing.authentication12 runner 초기화 실패로 요청된3개 UI 테스트 실행0입니다.11은 이후 잠겨 실제 touch/drag/resize와 camera/mic 촬영을 실행하지 못했습니다.18은 최종 CoreDevice4016/unavailable로 이번 설치/native/UI와 사후 보존 snapshot 대기입니다. 설치/통제 렌더를 실화면 또는 실제 촬영 수락으로 처리하지 않습니다.
- 공통 빌드/리뷰: 마지막 build-for-testing11.29초 PASS, source513/drift0·strict signaturePASS·diff-checkPASS, 변경 줄 warning0(기존19건 유지), scoped incremental patch17파일. 새 observer/timer/Published0, 설정/큐 migration0. 현재 dirty checkout의 기존 변경을 보존했습니다. final app /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app, BOKKI CAM1.0.3(18)/com.taption.shotguide.11 로컬 설치/버전 readback 확인,18 실패는 별도 기록합니다. Git commit/push/TestFlight/ASC 작업0.
- 보존: 최종11 재설치 후 after-r2 snapshot에서도 preferences 의미 변화0·mode-settings 의미 변화0, 기존 Application Support JSON173개 및 원본/큐 파일 존재·size/mtime 변화0·삭제0. 진단 로그와 테스트 생성 tmp/profraw만 변경/추가입니다. Photos 쓰기/삭제/열거0.18 사후 snapshot이 없어 현재 보존을 단정하지 않습니다. 사용자 원본 MOV/이미지 삭제0. 검사 기록은 보존합니다.
- 명령/근거: /private/tmp/SG2801-devlogs/HUDOVL1009/commands.txt·verification.json·review.json·scope-audit.json·incremental.patch·source-build*.json·host-parity.json·validation-reuse.json·preservation.json, build*.log/result·host-ordered-final.log·11-native-r1/r2.xcresult·11-ui-r1/r2.xcresult·11-native-physical1-lock.json·18-install.log·devices-final.json. build.py·run-device.py11native/r1/r2/ui/r1/r2/native/physical1·install.py·install.py11·snapshot.py11after/after-r2·verify-preservation.py·final-audit.py와 docs/development-validation.md 참조. 최종 설치 executable SHA b2c90b6191d77ddc874fee6822b4c8df4d017c49fb4d8ed3edaec8ee8d4716a7은 최종 build와 일치합니다. 첫 설치 이후 독립 테스트 warning 보정 재빌드로 signed binary가 달라져 첫 install 재사용을 거절하고 다시 설치/readback했으며 install-reuse.json과 최초-r1 증거를 보존했습니다. 실패 시도는 덮어쓰지 않았습니다. 남은 항목은 temp.md HUDOVL1009에 유지합니다.

## OMNASP1009 — 옴니 인코딩 방향·합성 경계 잡음 수정 (2026-10-09)

- 사용자 제보: Video 설정2160×2880·30으로 촬영했으나 영상이 찌그러지고 Omni 합성 잡음이 생겼으며 "옴니 마이크 끄면 제대로 비율 녹화"를 추가 확인했습니다. 첨부 원본 SHA b6a00bc731d4728bf7769cec7826daa3a5083c25dedf6f74c0228ae4bc9318ec를 유지했습니다.
- 원본/로그: HEVC2880×2160/30fps/9.3067초, 회전 side data 없음, AAC48k stereo/9.2917초. 같은18 촬영07:22:38Z 로그는 videoDataOutput recommendation 부재로3840×2160 sensor fallback을 선택했습니다. 물리 세로 buffer 회전 뒤 residual transform0인 상태에서 가로 encoder 크기를 적용해 찌그러졌고 최종 crop2880×2160이 원본과 일치합니다. full-size policy였으므로 preview 해상도 축소가 원인이 아닙니다. user-frame.jpg도 직접 확인했습니다.
- 영상 수정: EnhancedMicrophoneRecorder.startWriter가 source format의 실제 width/height를 encoder에 사용합니다. 요청 크기와 동일하거나 가로/세로가 뒤집힌 쌍일 때만 허용해 해상도 축소를 성공 처리하지 않습니다. 기존 codec·bitrate·residual transform·선택 crop은 유지합니다. enhanced_microphone_video_raster_applied에 요청/실제/encoder 크기를 남깁니다.
- 오디오 수정: 구성된 route별 공통 PCM end까지 합성하여 빠른 callback이 늦은 mic를 앞질러 소비하지 않게 합니다. AudioRouteMixWindow는1초 지연 한계와 final flush를 보존하고 외부 입력은 기존 정책대로 builtin을 대체합니다. route 순서는 정렬합니다. 입력 지연/회복 진단은 상태 변화 때만 남깁니다. fusion의 기존50ms weight 전환을 sample별 보간하고 잡음 감쇠 gain은20ms ramp로 바꿔10ms 경계 step을 완화합니다.
- 잡음 재현: 원본 peak0.08594/rms0.01350/clipping0, 480sample(10ms) 경계 derivative가 median 대비5.013배였습니다. 실제 기존 fusion 엔진의 통제 저주파 입력 재현에서 boundary jump0.004182099로 FAIL, 변경 후0.000049619935로 PASS입니다. 이는 해당 경계 불연속 검사이며 야외 전체 잡음 감소율이나 최종 소리 수락은 아닙니다.
- 아이폰11 native r2: 물리 회전된 통제120×160 buffer와160×120 추천값으로 실제 codec 저장 후 세로120×160/4:3·원형 가로세로 오차≤2px을 확인했습니다. front-first/omni-first callback의 AAC decode24576samples/RMSE0.0으로 순서 동등성 통과. 기존 stereo/resample·외부 입력·pause·누락 오디오 실패·기존 output 덮어쓰기 방지 포함11PASS. 11-native-r2-OMNASP1009-portrait-circle-movie.mov와 mix-callback-order-front.mov/omni.mov가 근거입니다. host15PASS/build/설치·보존은 위 HUDOVL1009 공통 기록입니다.
- 실제 촬영 대기: 지원 FHD/4K·HEVC30·4:3에서 실제 CameraCaptureService와 카메라/마이크를 사용하는 On/Off native 테스트를 추가해 컴파일했습니다. Photos 저장을 끄고 결과 비율/FPS/오디오/decode를 읽도록 구성했으나 physical1은11 잠금 guard에서 실행 전에 중단했습니다.18은 연결4016,11 UI는 인증12입니다. 두 실기기의 실제 촬영·야외 소리·Photos 저장본/대표님 수락 기준은 temp.md OMNASP1009에 남깁니다.
- 명령/근거: /private/tmp/SG2801-devlogs/OMNASP1009/user-video-metadata.json·original-raster-evidence.json·18-relevant-events.json·user-audio-analysis.json·user-frame.jpg, 공통 HUDOVL1009/commands.txt·verification.json·review.json·host-noise-before.log·host-ordered-final.log·11-native-r2.xcresult·validation-reuse.json·preservation.json. docs/development-validation.md에 실행/후속 경계를 분리했습니다.


## IP18OM1009 — 아이폰18 최신 옴니/HUD 수정본 설치 완료 (2026-10-09 21:08 KST)

- 요청/현재 상태: 대표님이 아이폰18 다운로드를 다시 지시했습니다. 새 CoreDevice 조회에서 available/잠금 해제를 확인했고 기존4016 설치 대기를 해소했습니다. 이번 요청은 최신 로컬 개발 빌드 설치입니다.
- 설치/검증: BOKKI CAM1.0.3(18)/com.taption.shotguide를 아이폰18 Pro Max에 설치7.6508298초/exit0. 기기 apps readback에서 이름·version·bundleVersion18·bundle ID를 확인했습니다. HUDOVL1009 final source513/drift0 및 signed app SHA b2c90b6191d77ddc874fee6822b4c8df4d017c49fb4d8ed3edaec8ee8d4716a7이 동일해 기존 build/검증을 재사용했고 새 빌드·소스 변경·반복 검사0입니다. 소유 build lock 사용/반환을 확인했습니다.
- 보존: fresh18-before/after preferences 의미 변화0·mode-settings 의미 변화0. 현재 Application Support JSON125개 및 기존 큐/원본 파일 존재·size/mtime 변화0·삭제0. Photos 쓰기·삭제·열거0, 앱 실행 요청0, 사용자 자료 초기화/복원0. 이전 세션과 비교해125개의 생성 주체를 추정하지 않고 이번 직전/직후 비교만 보존 근거로 삼습니다.
- 경계: 설치 요청 완료이며 실제 옴니 On/Off 4:3 촬영/소리·Photos·HUD drag/resize 수락을 통과 처리하지 않습니다. 이 기준은 temp.md OMNASP1009/HUDOVL1009에 유지하고 IP18OM1009 완료 항목만 제거했습니다. Git/Store/TestFlight 작업0입니다.
- 실행 명령: python3 /private/tmp/SG2801-devlogs/IP18OM1009/snapshot.py18before → install.py18 → snapshot.py18after → verify-preservation.py, git diff --check. 정확한 인자는 같은 폴더 commands.txt와 docs/development-validation.md에 기록했습니다.
- 산출물: /private/tmp/SG2801-devlogs/IP18OM1009/verification.json·commands.txt·preservation.json·18-install-result.json·18-install.json/log·18-apps.json/log·signature.log·installed-source.json·source-build.json·18-before/·18-after/. 설치 앱 /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app. 과거 HUDOVL1009 실패 산출물/기존 archive와 dirty checkout 변경을 보존했습니다.


## OMNCHK1009 — 옴니 실제 입력·합성·저장 동작 확인 (2026-10-09 21:25 KST)

- 요청/기존 경계: 대표님이 옴니 마이크가 제대로 동작하는지 물었습니다. 기존15/11 통제 회귀와 IP18OM1009 설치만으로 실제 소리를 확정하지 않고 실제 카메라·마이크 검사를 실행했습니다.
- 실행: current source513/drift0와 기존 HUDOVL1009 final signed binary SHA b2c90b6191d77ddc874fee6822b4c8df4d017c49fb4d8ed3edaec8ee8d4716a7 동일. 재빌드/production 수정0, 소유 lock을 사용한18 native physical2는40.116초/exit0, 실제 테스트1PASS/0FAIL/0SKIP 안에서4take 모두 PASS. NoPreferencePersistence/ManualStart, Photos Off, 실제 CameraCaptureService·실제 Wide camera/mic를 사용했습니다.
- 실제 저장: Video·세로4:3·HEVC30·HDR/Horizon Off. FHD On1080×1440/30.081743fps, Off1080×1440/30fps;4K On2160×2880/30fps, Off2160×2880/30.016314fps. 네 take 모두 audio track1와 video decode PASS. source output 1920×1080/3840×2160 요청이 실제 portrait1080×1920/2160×3840 encoder로 적용된 뒤 선택4:3 crop을 보존했습니다.
- 실제 입력: Front/Rear/Omni의 세 SDK input port가 구성·live이며 외부 inputfalse. configured count와 live count를 함께 확인했고 readiness 실패/mix lag 이벤트0, 합성 AAC48kHz stereo를 실제 디코딩했습니다. 검사전 일반 앱 로그의 최근 옴니2take에서도3입력live와3840×2160 요청→2160×3840 적용을 확인했습니다. 이 로그의 실행 주체나 개별 마이크의 물리 구조를 추정하지 않습니다.
- 실제 오디오 분석:4파일 모두 PCM decode finite/nonzero, clipping fraction0·연속 exact무음0. On FHD peak0.35404/rms0.03718·480sample phase max/median1.20007, On4K peak0.02008/rms0.00435·phase1.16534. Off는 이번 설정에서 system mono AAC입니다. 녹음 시간이 다른 주변 소리이므로 RMS 차이를 잡음 제거율/음성 선명도 개선율로 보고하지 않습니다. 기본 입력·합성·저장 근거이며 야외 noise/voice 청감 수락은 남았습니다.
- drop 해석: 실제 native FHD/4K의 total video_drops32/30은 로그에 before_recording_epoch로 기록된 warm-up sample입니다. accepted recording video_gap_count0/total_gap0이며 audio/video end skew는FHD+0.010646초/4K-0.018초. 총 drop과 녹화 중 손실을 구분합니다.
-11/보존:11 physical2는 passcodeRequired guard에서 xcodebuild 실행 전 중단했습니다. 양 preferences/mode-settings 의미 변화0, 기존 큐/원본 존재·size/mtime 변화0·삭제0.18 진단 로그 및 검사 생성 tmpMOV4/profraw 추가만 확인했습니다.11 기존 appfiles 변화0, after 시점 별도 app process가 보이지만 실행 주체를 추정/종료하지 않았습니다.18 test host는 after 시점 종료됐습니다. Photos 쓰기·삭제·열거/설정 초기화/기존 큐 처리0, Git/Store/TestFlight 작업0입니다.
- 완료/대기: 이번 확인 문의와18 기본 실제 입력/합성/저장 검증은 완료했습니다.11 실제 촬영·통제 voice/야외 noise·Photos와 HUD UI 수락은 temp.md OMNASP1009/HUDOVL1009에서 계속 대기합니다. 같은 조건의 이미 유효한18 결과를 반복하지 않습니다.
- 명령/산출물: /private/tmp/SG2801-devlogs/OMNCHK1009/commands.txt·verification.json·preservation.json·source-build.json·18-before/·18-after/·11-before/·11-after/·18-native-physical2.xcresult·summary.json·18-physical2-relevant-events.json·18-actual-media-analysis.json·18-native-physical2-OMNASP1009-actual-camera-microphone-readback.txt·actual-1920/3840-omni-true/false.mov. 실행은 snapshot.py18/11before → run-device.py18nativephysical2 → collect-results.py18-native-physical2 → run-device.py11nativephysical2(잠금 중단) → analyze-audio.py → snapshot.py18/11after → verify-preservation.py, git diff --check. 정확한 인자는 commands.txt와 docs/development-validation.md에 있습니다. 기존 실패·archive·사용자 원본과 dirty checkout을 보존했습니다.


## MCROTA1009 — MultiCam Auto 가로 미리보기 회전 수정 (2026-10-09 22:00 KST)

- 결과: 구현·signed Debug build·아이폰18 BOKKI CAM1.0.3(18) 설치/readback 완료. 최종 source515/drift0·codesign PASS·변경 파일 새 경고0. source/host/native 저장/설치와 실제 손 회전·Photos/UI 수락을 구분합니다. 아이폰11은 새 lock guard(true)에서 테스트 시작 전 중단했고 기존 실행 앱을 종료·재설치하지 않았습니다.
- 원인: 제공21:11:26 전후 로그의 physical landscape 감지/Auto capture0·180·locked=false는 정상입니다. 세로 고정 Info.plist의 미리보기에 저장용 follow-device 각도를 적용했습니다.21:11:11 rear 수동0도는 논리90/native90이라 정상 표시됐고21:11:17 Auto는 논리0/native0으로 바뀌었습니다. front portrait native0/rear90의 SDK sensor map은 정상입니다. reported-auto-manual-comparison.json·sdk-preview-capture-contract.txt가 근거이며 [Apple preview/capture API 설명](https://developer.apple.com/documentation/avfoundation/avcapturedevice/rotationcoordinator)은 표시 layer와 저장 축을 구분합니다.
- 수정: CameraPreviewCore의 MultiCamPreviewRotationPolicy가 manual→fixed display canvas→capture 순서로 preview 논리 각도를 선택합니다. controller/service/native·SW view 조립에 portrait canvas90을 전달하고 PiP rectangle display aspect도 같은 정책으로 정합니다. 녹화 capture target은 기존 물리/수동 센서 map을 사용하며 전역 잠금/Horizon은 기존 basis를 유지합니다. UserDefaults/설정/큐 스키마 변경0입니다.
- 검증: host3PASS.18-native-r1은6PASS/0FAIL/0SKIP; 앞/뒤 독립·4요청 방향·Auto+수동4선택·PiP 앞/뒤 main+equal split·HW only/SW+HW의240 sensor rows, 기존 Creator/native sensor SDK matrix, LUT 비대칭 corner pixels·focus inverse를 확인했습니다. 실제 카메라4take/앞뒤8MOV는 Auto 가로 양방향1920×1080, Auto세로/수동0도1080×1920·30fps·decode8PASS입니다. 실제 물리폰 방향은 faceUp이고 요청 방향은 metadata matrix라 실물 회전 통과로 확대하지 않습니다.
- 최종 재검사: 새 검사 코드의 sync XCTUnwrap 안 await와 CGFloat String 변환 오류(첫2 build 실패)를 고치고,3차 build/native6PASS 후 UIDevice report read의 MainActor 경고를 정리했습니다. production 전부와 나머지5 test body 변경0을 확인해 유효 결과를 재사용했고4차 build·수정 fixture native-r2의1PASS/0FAIL/0SKIP·최종8MOV decode8PASS를 추가했습니다. source/runtime 회전 구현을 재변경하지 않았습니다. 실패/이전 성공 evidence를 보존합니다.
- 보존:18 before→after-final과11 before→after의 preferences/mode-settings 의미 변화0·기존 media/queue JSON metadata 변화0·삭제0입니다. Photos 쓰기·삭제·초기화0.18에서는 검사 자체가 새 DualCaptures만 생성했고11의 기존 app process는 유지했습니다. source drift0이며 다른 dirty 변경을 보존했습니다.
- 남은 수락: 아이폰11 설치/native(잠금/기존 작업 guard 확인 후), 실제폰 가로 양방향의 Auto 화면, Photos 저장본 UI. 비동기 손 회전 확인 질문은 답을 받지 못해 대기로 유지합니다. temp.md MCROTA1009에 해당 기준만 남깁니다.
- 실행 명령/산출물: /private/tmp/SG2801-devlogs/MCROTA1009/commands.txt·verification.json·preservation.json·review.json·task.patch·source-build.json·installed-source.json·host-policy.log·18-native-r1/r2.xcresult·18-native-r1-MCROTA1009-preview-capture-matrix.json·18-native-r2-MCROTA1009-actual-capture-matrix.json·actual-media-analysis-r2.json와8MOV. 명령은 build.py→run-device.py18native r1→collect-results.py18-native-r1→run-device.py11native r1(잠금)→install.py18→검사 metadata actor 수정/build.py→run-device.py18native r2→collect-results.py18-native-r2→analyze-media.py r2→install.py18→snapshot.py18after-final/11after→verify-preservation.py. docs/development-validation.md도 갱신합니다.


## HUDSIZ1009 — 위젯 크기 정수 단계·지도 폭 제한 (2026-10-09 22:42 KST)

- 결과: 크기 조절 중 선택 위젯에 현재 크기를 표시합니다. 최소 실제 배율0.55를0단계, 배율0.05를1단계로 하여 일반 위젯0~21, 지도0~9(영상 전체폭)입니다. 핀치·손잡이·VoiceOver 조절과 표시가 같은 CameraUI 정책을 사용합니다. 한국어는 “크기”, 영어는 “Size”입니다. 최소 크기에서도 숫자와24pt 손잡이/44pt 터치 영역을 유지합니다.
- 지도/보존 구현: preview·compass·drag/hit geometry·저장 renderer·snapshot 역산 도킹에 지도 최대1배를 적용했습니다. 이전 지도1.6배·연속 배율/위치/방향/배경 설정은 로드 시 재작성하지 않습니다. 새 크기 조절만 정수 단계로 저장하며 기존 도킹·디밍 범위를 유지합니다.
- 검증: 정확한 정책 소스 host8PASS(크기 정책4+기존 충돌4), source parity4/4. 아이폰18 native-r2 8PASS/0FAIL/0SKIP: legacy oversized map·4canvas bounds·60step/dock combinations·production SwiftUI 크기0/1/9 렌더·기존 HUD 위치/충돌/긴 pace 회귀. 실제 멀티카메라 preview UI-r2 1PASS/0FAIL/0SKIP에서9→최대 확대9→핀치 최소0→손잡이1→핀치 최대9와 영상 내 x bounds/폭 비율1/0.55/0.60/1을 확인했습니다. 실제 commit 로그도 resize_handle9(1.0), pinch0(0.55), resize_handle1(0.60), pinch9(1.0)입니다. step9의3개 스크린샷은 observation-1/2/3으로 각각 보존했습니다.
- 실패/해결: 첫 build의 복합 SwiftUI expression type-check 실패는 badge helper/CGFloat 분리로 해결했고, 다음 build의 기존 UI 검사 MainActor 속성 위치를 복구했습니다. native-r1 7PASS/1FAIL은 Vision이 숫자0을O로 읽은 OCR 오류였습니다. 실제 캡처0을 확인하고 숫자 token만O→0 정규화했습니다. UI-r1은 최소 크기13.2pt 손잡이 drag를 수신하지 않아1단계 전환 실패.44pt touch target·24pt 손잡이를 배율과 무관하게 유지해 최종 UI-r2가 통과했습니다. 최초 실패 log/xcresult/build evidence를 보존했습니다.
- 빌드/설치: 최종 signed Debug build29.104초/exit0, source517/drift0, 변경 코드 새 경고0/strict signaturePASS. 아이폰18 설치3.276초/exit0, BOKKI CAM1.0.3(18)/com.taption.shotguide apps readbackPASS. executable SHA256 `d35cfae24380d39dfc9bfe46bbd80654a12323b398248351abe1de8db393c360`. 설치 앱은 /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app입니다.
- 보존/범위: 양 기기 fresh before→after preferences/mode-settings 의미 변화0, 기존 Application Support JSON11=173/18=133 및 media/queue 존재·size/mtime 변화0·삭제0.18 tmp 검사 산출물8개만 추가됐고11 기존 main app PID19429를 유지했습니다.18 main/test host는 종료됐으며Controls extension만 관찰했습니다. Photos 쓰기·삭제·열거/설정 초기화/사용자 값 복원0, Git/Store/TestFlight 작업0. 새 Photos 녹화본 readback과 실물 회전/옴니 수락을 이 UI 검사 통과로 대신하지 않습니다.
- 남은 항목: 아이폰11은 최신 passcodeRequired guard에서 테스트 시작 전 중단·설치 요청0이므로 잠금 해제 후 native/UI/설치가 대기입니다. temp.md HUDSIZ1009에는 이 항목만 남깁니다. 이전 MCROTA1009/HUDOVL1009/OMNASP1009의 별도 수락 기준을 보존합니다.
- 명령/산출물: /private/tmp/SG2801-devlogs/HUDSIZ1009/commands.txt·verification.json·preservation.json·review.json·task.patch·host.log·host-source-parity.json·build.log·source-build.json·installed-source.json·18-native-r1/r2.xcresult·18-ui-r1/r2.xcresult·18-final-widget-events.json·18-before/after·11-before/after. 정확한 실행 인자는 commands.txt와 docs/development-validation.md에 있습니다. build lock 반환·git diff --check를 확인했습니다.


## MP4FOC1009 — 2026-10-10 멀티포토4배 초점·선택 센서 우선 촬영

- 결과: 선택된 실제 센서 역할을 촬영 시작 때 고정하고, 해당 센서를 포함한 phase와 그룹 내 capturePhoto 요청을 먼저 제출하도록 구현했습니다. capability가 정한 동시 그룹/센서 쌍·phase 비용·해상도/화질·완료 역할 제외·hardware rejection cache·저장 asset 정렬은 그대로 유지합니다. sensor menu 선택·촬영 역할 재선택·focus/LOCK 대상과 연결하고 새 preference는 만들지 않습니다.
- 확인한 원인: 기존 순서는 초광각→광각→망원으로 고정됐고 화면 sensor 교체는 capture 우선순위에 전달되지 않았습니다. output/session ready만 확인하여 capture graph 변경 후 AF/AE 안정화를 기다리지 않았습니다. SDK AVCaptureDevice.h의 activeFormat/focusRectOfInterest 계약상 포맷 변경은 터치한 초점 위치를 기본값으로 돌립니다. 포맷이 동일하면 재설정하지 않고 바뀌면 AF/AE point를 복원합니다. capture device의 실제 상태/렌즈 이동이150ms 안정된 뒤 제출하고 약2초 미수렴은 실패로 보고하며 다른 센서로 대체하지 않습니다. 기존 AE/AF LOCK·취소/작업 owner·submission gate를 유지합니다.
- 역사 로그: 10/09UTC13:49~13:50의 일반 앱 session90221C44…에서 backTelephoto의 SDK minimumFocusDistance1160mm, 근접 lensPosition0.0/minimum_focus_limit2회와 convergence_timeout1회를 확인했습니다. 당시 요청 간격 약0.49~2.21ms의 동시3센서였으므로 순서만으로 심한 흔들림의 원인을 확정하지 않습니다. 촬영 요청에 AF/AE·lensPosition·터치 위치·노출 시간/ISO 계측을 추가했습니다. 현재 새 촬영의 초점/손떨림 개선은 미검증입니다.
- 검증: 실제 정책/테스트 source SHA가 일치하는 host17개(우선순서4·AF/AE settling6·hardware budget7)PASS. signed device build-for-testing 최종6.903초/PASS, source526/drift0, codesign/deep/strict PASS, pbxproj lint/git diff --check PASS. BOKKI CAM1.0.3(18) binary SHA2567c36e18074335615354d029042f79d293968069d3f7cc195af1adea77feaebd3. 초기 host harness의 platform 미지정은26.0으로 수정했으며 첫 device build의 CGFloat 문자열 변환 오류는 Double 변환으로 수정했습니다. 실패 로그와 후속 각 source snapshot을 보존했습니다.
- 설치/실기기: 검사·설치 요청0. 11 locked/mainPID19429, 18 unlocked/mainPID42514이지만 복사한 camera-latest 마지막은10/09 14:39:55UTC라 현재 작업 여부 질문 대기입니다. engineering-rules §11 때문에 현재 app process를 종료하지 않았습니다. iPhone 미러링 대상은11이었고 QuickTime USB 화면 확인은 noWindowsAvailable로18 현재 화면을 확보하지 못했습니다. 이 조회를 idle/실기기 기능 PASS로 처리하지 않습니다.
- 보존: 18 before→after-readonly preferences.plist와mode-settings.json bytes동일·app support/tmp 파일 created/removed/modified0·mainPID42514 동일. Photos API 쓰기/삭제0, 처리 큐 요청0, simulator/Git commit/push/Store/TestFlight 변경0. 기존 WIP 및 양 기기 데이터 보존. 로컬 빌드만 갱신했으므로 기기 설치본은 앞선 HUDLAN1009 상태입니다.
- 준비/미완료: native opt-in testMP4FOC1009TelephotoFirstAndSettledOriginals는3센서 원본을 메모리 촬영하고 own Documents/MP4FOC1009 폴더에만 근거를 남깁니다. Tele 첫 요청·AF/AE false·터치 point 보존·balanced 품질·원본 raster/EXIF를 검사하며 Photos에는 쓰지 않습니다. 컴파일됐으나 실행하지 않았습니다. idle 확인과fresh snapshot 뒤 native/우선센서 실제 UI/설치/readback, 실제 근원거리/손떨림·Photos 수락을 이어갑니다. 원본 이미지 선명도를 host/build 성공으로 통과 처리하지 않으며 temp의 MP4FOC1009/MPTELE0001을 유지합니다.
- 실행 명령: /private/tmp/SG2801-devlogs/MP4FOC1009/commands.txt; build.py·snapshot.py·run-device.py. 산출물: verification.json·preservation.json·review.json·change.patch·historical-focus-and-order.json·host.log/host-source.json·build.log/build-result.json/source-build.json·signature.log·activity-guard.json·11-before/·18-before/·18-after-readonly/. app: /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app.
## PIPSC1015A — 2026-10-15 멀티카메라 PIP+HUD 시스템 화면 녹화
- 구현: dualCapture + PIP + HUD 조합에서만 ReplayKit 시스템 startRecording/stopRecording(withOutput:) 경로입니다. 별도 센서 원본 writer·PIP/HUD 합성 encoder·RecordingCompositionSession·AirPods 후처리 녹화를 시작하지 않습니다. 시스템이 앱 전체 화면(UI 포함)과 시스템 마이크를 녹화합니다. 화면에 보이는 효과를 별도 재적용하지 않고, 완성된 영상 하나를 save-only journal로 저장합니다. 그 외 모드/레이아웃은 기존 native 경로입니다.
- 계약·제한: iOS26을 SDK에서 확인했습니다. iOS27 deprecated지만 unavailable API가 아니며 iPhone11 지원 기준으로 사용합니다. 권한 동의창/앱 전체 화면/UI 포함/시스템 해상도·FPS·코덱이라는 계약을 상태 문구와 metadata에 표시합니다. 센서 4K/60fps/HDR를 화면 녹화의 적용값으로 보고하지 않습니다. 옴니 다중 입력·마이크별 WAV는 시스템 movie API로 주입할 수 없어 해당 설정의 녹화를 명시적 미지원으로 거부하며 저장된 설정을 바꾸지 않습니다. 화면 크롭·post-only 효과·외부 멀티트랙 합성은 수행하지 않습니다.
- 소유권: 다른 녹화에 start/stop/설정 변경을 하지 않습니다. 같은 take의 중복 stop은 동일 export Task를 기다립니다. 시작 취소/늦은 permission 결과를 마감하여 로컬 보존합니다. start/export callback timeout을 idle/성공으로 올리지 않고 실제 callback까지 예약을 유지합니다. 파일과 partial preview를 discard하지 않습니다. critical에서는 안전 종료, normal/serious에서는 시스템 품질에 임의 선택 품질 축소를 추가하지 않습니다.
- 호스트 r1: 원본 소스 SHA drift0, 19개/4 suite PASS(10.085초; test 실행0.296초). 신규7개는 대상 조합/native 보존, 중복 stop·다음 take, foreign recording 보호, permission 중 취소, start timeout/늦은 응답, export timeout/늦은 응답, 권한 실패를 확인합니다. 기존12개 입력/deadline/실제 Mac MOV 회귀를 포함하며 iPhone/ReplayKit 실행 근거는 아닙니다.
- 정상 Release r1: 201.222초/604 source drift0/strict signature PASS, instrumentation OFF/testability NO/XCTest0. ReplayKit Objective-C delegate의 actor 경고가 있어 이후 nonisolated 진입→명시적 MainActor Task로 수정했고 시작 입장 중 interruption도 취소로 연결했습니다. Core/test SHA가 동일하므로 19개 결과 재사용(재실행0), r2 정상 Release213.010초/604 source drift0/strict signature PASS·신규 actor 경고0. 최종 r3은 HUD 후처리용 위치/방향 timeline의 녹화 중 누적을 막되 live 거리/페이스 reducer를 유지하고, 화면에 없는 SW 심도/영역 LUT 후처리는 미지원 admission으로 알립니다. 최종 정상 Release163.496초/604 source drift0/strict signature PASS·신규 source 경고0·instrumentation OFF/testability NO/XCTest0, 현재 SHA 일치. host19 결과는 원본 SHA 동일로 재사용했습니다.
- 보존: RECSP1015A 최종 source manifest 대비 변경3파일(controller/project/package), 신규3파일(service/Core coordinator/test), 제거0·기존598입력 SHA 동일. 사용자 설정/미디어/큐·기존 dirty 변경·원래 encoder 소스 보존. Git/push/TestFlight/새 simulator/기기 설치·실행·촬영·Photos 쓰기0입니다.
- 실기기 미완료: 현재 작업 유무 질문 미답변. 두 아이폰 PIP+HUD native camera surface 실제 픽셀(검은 프레임 여부 포함)·음성/마이크 선택·권한 UI·방향·사진 보관함 식별자·정확히 한 결과·start/stop→rearm·즉시 재촬영과 성능을 수락하기 전 완료/배포하지 않습니다. 전체 화면/촬영 영역 선호 질문은 미답변이며, 현재는 사용자 요청의 "별도 인코딩 없음"에 따라 앱 전체 화면 경로를 준비했습니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/PIPSC1015A/commands.txt`, api-contract.txt, host-r1.log/result, host-sources-r1.json, host-reuse-r2.json, normal-release-r1.log/result/sources, normal-app-r1.json, source-scope-preflight.json. 공용 빌드 잠금의 다른 live owner는 중단·삭제하지 않았습니다. r2 최초 호출은 다른 잠금으로 빌드 시작 전 종료되어 산출물0; wait-normal-r2.py/r3.py가 이후 owner-aware 직렬 실행했습니다. 최종 verification.json·source-scope-final.json·host-reuse-r3.json·normal-release-r3.log/result/sources·normal-app-r3.json·normal-release-r3-sealed/ShotGuide.app 및 BOKKI-CAM-PIP-System-Screen-r3-1.0.3-23.xcarchive를 보존합니다.

## MCFRZ1015A — 2026-10-15 멀티카메라 저장본 중간 영상 정지 조사
- 두 실기기 연결 및 설치 앱 1.0.3(23)을 readback했습니다. PIPSC1015A 화면 녹화 수정본은 설치하지 않았으므로 이번 사용자 관찰을 ReplayKit 버그라고 단정하지 않습니다.
- fresh copy:18 camera-latest 29,960,298bytes/35,154 valid rows·종료2026-10-12T17:36:50Z.11 copyCoreDevice7000/socket60·20,000,000bytes 잘림, 유효 prefix는10월13일/build22 기록이며 최신/완전한 로그로 올리지 않습니다.18 Diagnostics mtime10월13일02:36KST, scoped DualCaptures 최신take10월11일23:07KST; iCloud 최신export10월6일. 이번 증상을 특정할 영상·현재 로그 근거가 없습니다.
- 코드 검토: Native coordinator는 영상 sample이 끊겨도 audio 입력을 받을 수 있고, 보통 stop은 상세track readback을 durable save 뒤로 미룹니다. 영상이 짧고 음성이 긴 결과가 정상 마감으로 지나갈 후보 경로지만 현재 사용자 녹화의 확정 원인은 아닙니다. `appendVideo` bool은 source admission이며 실제 writer append 성공으로 오해해 임의 변경하지 않았습니다. source/input 정지·encoder backpressure·합성/재생 오류를 실제 영상의 프레임PTS로 먼저 구분해야 합니다.
- 기기/조합(PIP/HUD/LUT/옴니)/현재 작업 유무 질문 대기. 원인 확정·수정·저장본 회귀 미완료로 temp 유지. 진단 읽기 외 설치·실행·종료·촬영·Photos 쓰기·큐 변경·삭제0, Git/배포0. 앱 source604개는 PIPSC 최종SHA 동일이며 새 코드/빌드/벤치마크0입니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/MCFRZ1015A/commands.txt`, assessment-r1.json, 11/18-copy-result.json, 11/18-summary-r1.json, 11/18-apps-r1.json, scoped18 directory metadata, icloud-inventory-r1.json. 원문 로그와 전송 실패 prefix를 보존했습니다.

## MCTIM1015A — 멀티카메라 High 앞부분 유실 수정 / UI 초기화 분리 (2026-10-15)
- 기존 기기 Diagnostics와 sync.json을 대조: recording_started host1077452.252, 첫 영상 PTS1077452.2155/1077452.2202, 첫 오디오 PTS1077453.2433. 공통 epoch가 늦은 오디오로 이동하여 약1초 영상이 제외됨. stop1077455.283 이후 boundary_reached=true/drain1.594초이므로 기존 실패는 tail 미수신이 아님.
- DualCaptureRecordingCoordinator의 시작 epoch 후보에서 오디오를 제외하고 retained 양쪽 영상·요청 시작만 사용. 오디오는 원래 PTS/offset 유지하며 앞으로 당기지 않음. 해상도/FPS/codec/bitrate/High 보정·3초 기대값 변경 없음.
- 회귀 `EnhancedMicrophoneRecorderTests/testMCTIM1015ALateAudioDoesNotTrimStabilizedVideoHead`: 오디오 PTS1초가 먼저 도착하고 지연된 영상 PTS0이 나중에 도착하는 순서. common/videoFirst0 유지·audioFirst1 유지·실제 frame 기록 PASS. 최초 테스트 빌드 CameraContracts import 누락을 수정했고 r2 TEST BUILD SUCCEEDED/612 source drift0/서명 PASS.
- 아이폰11 실녹화 `CameraProcessingTests/testACTPER1005MultiCameraRecordsStabilizationWithoutChangingSelectedSensorsOrOutput`: 기존 앞2.047/뒤2.071667초 → 양쪽3.066667초. FHD30 HEVC/active3 유지. warm 취소 상태 보존, finish 중 reconfigure 차단, reset 완료 후 restart PASS. compatibleAction 전면센서 unavailable은 그대로 구분. 2 tests/0 failure, 기존 설정·모드·Support/tmp 파일 변경0, 새검증촬영만 보존, 정상25 복원 PASS. Photos 저장/물리 손떨림 품질 수락은 이 검사 범위 아님.
- UI r2의 기존 실패는 iOS runner PID33408의 automation mode 초기화60초 timeout으로 테스트 본문0. DeveloperMode enabled/기기조회 정상만으로 UIAutomation 허용을 보장하지 않음. Device Hub에서 아이폰11을 명시적으로 선택해 설정→개발자 화면을 확인하니 UI 자동화 활성화가 Off임을 직접 확인(18:49). 설정값은 변경하지 않고 해당 화면을 열어 둠. 사용자에게 활성화·기기 승인 요청, 동일 Off 조건의 재실행 없음. 다른 작업의 iPad에는 기기 조작 없음.
- 명령: `python3 /private/tmp/SG2801-devlogs/MCTIM1015A/build-acceptance-r2.py`, `python3 /private/tmp/SG2801-devlogs/MCTIM1015A/iphone11-r1/run-stage-r1.py 11 native`. 실제 xcodebuild/devicectl은 artifact 루트와 iphone11-r1의 commands.txt에 기록.
- 근거: `/private/tmp/SG2801-devlogs/MCTIM1015A/before-timeline-evidence.json`, `release-acceptance-r2-result.json`, `iphone11-r1/11-native-r1.xcresult`, `11-native-r1-verification.json`, `native-attachments/7A273245-FD01-4A39-8720-96688277B965.json` 및 전후면 MOV. 두 MOV ffmpeg 전체 디코딩 오류0(saved-movie-decode.json). 일반 수정본 archive/설치 완료(아래), UIAutomation Off 사용자 활성화 대기.

- 일반본 최종: `python3 /private/tmp/SG2801-devlogs/MCTIM1015A/build-normal-r2.py` → ARCHIVE SUCCEEDED(333.491초),612입력 drift0, strict서명 PASS, acceptance macro off/testabilityNO/XCTest0. r1은 archive에 불필요한 테스트 coverage CLI 옵션을 전달해 실행전 거절되었으며 r2에서 해당 옵션 제거. 버전은 로컬1.0.3(25), 업로드/커밋/푸시 없음.
- 설치: `python3 /private/tmp/SG2801-devlogs/MCTIM1015A/iphone11-r1/install-fixed-normal-r1.py` → 아이폰11 정상수정본 설치·앱목록 readback PASS(76.602초). prefs/mode/Support/tmp 정확히 동일, 일반앱 launch는 수행하지 않음. `normal-release-r2-result.json`, `normal-app.json`, `iphone11-r1/11-fixed-normal-r1-result.json`, `BOKKI-CAM-MCTIM1015A.xcarchive`. git diff --check PASS. 설치·검사 프로세스 종료, UIAutomation 승인 이후에만 남은 UI검사 재개.

## TFREL1015C — main 반영·TestFlight 1.0.3(26) 준비 (2026-10-15)
- 범위: MCTIM1015A 영상 시작점 수정/회귀검사, ALLPD1015B 테스트 fixture·Auto UI기대 정정, 완료하위단계/대기목록 기록. 앱/확장/Watch build26 동기화.
- 근거 재사용: 최신 동일 production source의 iPhone11 High3초 양쪽3.066667초/2PASS/디코딩0오류/설정·파일보존·정상설치. UI 자동화는 iPhone11 설정 Off로 미실행이며 별도수락 유지.
- Apple 사전조회: 최신25 VALID, Internal1tester, 1.0.3 WAITING_FOR_REVIEW. 이번 요청은 TestFlight 빌드업이며 기존 심사선택 유지. 새 archive·IPA·Apple processing·그룹 readback 진행.
- 실행/산출물: /private/tmp/SG2801-devlogs/TFREL1015C/commands.txt 및 api-commands.jsonl.

### TFREL1015C 완료
- 소스/버전 커밋 `80a8050` main push 후 archive288.845초/IPA export48.997초/upload96.631초 성공. 전체616입력 SHA drift0. 앱·확장 build26/1.0.3, strict서명·dSYM일치·XCTest0·iPhone-only·HealthKit없음 검증 PASS. 기검증 source 대비 pbxproj 빌드번호만 변경(prior-validation-reuse.json).
- Apple VALID buildID `663b1d96-fcad-41b1-97d5-105c39006b5c`, BOKKI CAM Internal 142builds/1tester, IN_BETA_TESTING. 한국어/영어 테스트정보 저장·readback PASS. 기존그룹속성/테스터/과거빌드/심사선택 동일.
- 로그인 후 CUA 실제 그룹 화면: 빌드1.0.3(26) ‘테스트 중’, 내부그룹1tester/142builds, 테스터목록1명 정상 노출 확인. 테스터의 현재설치 표시는25이며26 설치완료를 의미하지 않음. 기존25/24 그룹노출도 확인하여 TFREL1015B의 남은 웹수락 완료.
- temp에서 완료 TFREL1015C/TFREL1015B만 제거. 미완료 실기기/UI자동화 수락 유지. 이번에 실기기 설치/실행·심사빌드 교체 없음.
- 명령/산출물: `/private/tmp/SG2801-devlogs/TFREL1015C/commands.txt`, `api-commands.jsonl`, `archive-verification.json`, `ipa-verification.json`, `processing-readback.json`, `internal-readback.json`, `web-before.json`, `final-readback.json`, `BOKKI-CAM-1.0.3-26.xcarchive`, `export/BOKKI CAM.ipa`.

## REV261015A — 1.0.3(26) 출시 심사 재제출 완료 (2026-10-15)
- 사용자 요청으로 기존1.0.3(21)/WAITING_FOR_REVIEW 제출3936fbf6-7754-4e2c-b751-a26dcb58d9c1 취소 후, Apple VALID/암호화false인26번(buildID663b1d96-fcad-41b1-97d5-105c39006b5c)으로 교체.
- 새 제출ID `2a6bcaaa-b3e8-4b77-be86-9cbfec3a8213`, 2026-10-15 19:32 KST 웹 ‘심사 대기 중’/1.0.3(26) 확인. API reviewSubmission·appStoreVersion 모두 WAITING_FOR_REVIEW 및 build관계26 readback PASS.
- API reviewSubmissionItems POST가2회45초timeout. 각 요청 후 GET으로item0 확인, 중복생성/전체스크립트재실행 없이 동일초안에 웹 ‘심사에 추가’→‘심사를 위해 제출’로 완료. 최종제출항목1개.
- 기존10locale설명/메타데이터 보존 비교PASS, 스크린샷변경0. HealthKit/CareKit 삭제 안내와 심사 연락처·승인후자동출시(AFTER_APPROVAL) 보존. 심사메모의 Build21을26으로 정정하고 현재 EIS On/Off·gyro비활성·OmniNR비활성/시간정렬믹스·멀티캠영상앞부분수정/아이폰11검증 설명으로 갱신.
- 명령: `/private/tmp/SG2801-devlogs/REV261015A/commands.txt` 및 `api-commands.jsonl`. 근거: `verification.json`, `review-web-final.json`, `version-web-final.json`, `build-web-final.json`, `review-detail-updated.json`, `review-submitted.jpg`. 이번 코드/빌드/실기기 변경 없음.

## CLNNC1015A — 비코드 파일 정리·새 채팅 인계 (2026-10-15)
- 사용자 명시 요청에 따라 과거 홍보/스토어 자료·중복 인계/계획 및 프로젝트 전용 생성 캐시 202파일, 논리 크기103,528,637바이트 삭제. 삭제된 문서/홍보 자료는 모두 Git 추적 여부 확인 후 정리했으며 2b43a2b에서 복구 가능.
- 소스·앱 리소스·테스트·빌드 설정624파일 SHA 전후 일치. .git/별도 yyy-cam-support/공유 DerivedData/배포 archive·IPA·dSYM/실기기 자료 보존. 코드 리뷰와 미완료 수락 원문·temp.md·기존 test.md(미커밋 REV261015A 포함) 유지.
- New_Chat.md에 최신1.0.3(26) 배포·심사 결과, MCTIM 수정/검증, UIAutomation Off와18대기 및 실행 규칙 기록. docs 상태/목록 갱신. 코드 변경·새 빌드·실기기 조작·커밋/푸시 없음.
- 명령: `python3 /private/tmp/SG2801-devlogs/CLNNC1015A/cleanup.py`, `git diff --check`. 근거: 같은 폴더 deletion-manifest.json/source-before.json/verification.json/commands.txt. 삭제대상 부재와 소스해시 동일 확인.

## CRTFX1015A — Creator 전환 실패 분석·수정 진행 (2026-10-15)
- 사용자 신고: 아이폰18, 약19:50, TestFlight26. iCloud 19:51:18 export(23,038,526bytes/JSON오류0) 중 최신48BFD3D0 세션3645행만 분석. 6회 모두 Photo→Creator single UltraWide3840×2160/60 SDR, EISOff/OmniOff로 준비완료 후25.94~38.88ms에 AVFoundation -11800/NSOSStatus -10868, 사진모드 복구. 로그상 확정은 오디오형식협상 실패이며 OS 내부 원인 단정/18수정완료 주장은 하지 않음.
- SDK AVCaptureOutputBase.h: deferred output은 startRunning 이후에 자원이 준비되며 시작에 필요한 output은 즉시 준비하도록 명시. 실제 실패 경로는 video_data immediate/audio deferred였고 실행중 Photo graph에 audio input을 추가. 이전 VIDLOG1015 preference 재진입 방지와 별개로 남아 있던 경로.
- 조치: 오디오 토폴로지 변경시에만 stop/configure/start, audio data deferred 제거(사진/movie/metadata 지연 정책 유지), 원래 runtimeError 복구로그 보존. 선택해상도/FPS/렌즈/코덱/녹음/기존 설정 변경 없음.
- 호스트: 생산 DeferredStartPolicy와 SingleCameraGraphPolicy 본문을 추출한 독립 SwiftPM harness에서4PASS(3+1). 초기 harness는 registry의 다른 mode 모듈 의존 누락으로 실패하여 검사대상 실제본문만 추출; production source 대체 없음. baseline의 실제 DeferredStartPolicy는 audio_deferred=true/검증exit1, 수정본 false/exit0. native/UI 검증과 구분.
- 근거: `/private/tmp/SG2801-devlogs/CRTFX1015A/`의 원본export/latest-session.jsonl/log-findings.json/transition-events.jsonl/host-tests-r2.log/host/source-hashes.json/baseline/{before,after}.log. 분석명령 `python3 .../analyze.py`, 호스트명령 `swift test --package-path .../host --jobs 2`.
- 아이폰11 현재 일반25/잠금해제 확인, 사용자 재실행·자동검사 승인. 아이폰18은 외부로 연결불가. 공유 빌드 잠금 소유자 존중하며 검증용 빌드 대기. 실기기 기능통과는 아직 아님.

### CRTFX1015A 아이폰11 자동 검증 완료
- r2 Release TEST BUILD SUCCEEDED144.979초,612입력SHA drift0/서명PASS. r1은 공용잠금해제 시 테스트notification API표기 수정과 빌드 시작이 겹쳐 입력변화1개를 감지하여 자체빌드만 중단(exit75/46.09초); r1설치0, r2고정소스로 재검증.
- native1PASS/0FAIL(36.557초): 실제광각·초광각 Photo↔singleCreator 각3회, 오디오토폴로지정지12회, 각Creator2초이상 실제오디오수신. session runtimeError0. UI버튼 검증과 구분.
- 새시험MOV2개 전체ffmpeg디코딩 오류0: HEVC2160×2880/60fps/영상2.033333초, AAC48kHz mono1트랙/2.057187·2.157646초. 센서4K60에서 기본4:3 framing crop 저장이며3840×2160 저장으로 주장하지 않음. Photos저장검사 아님.
- 설치/검사/일반25복원 전후preferences·mode-settings 동일, 기존Support/tmp변경·삭제0. 이번시험MOV2개만 추가보존. 이후 일반수정본빌드/설치 진행.
- 콘솔시험시작전 시스템/driver의MDB_MAP_FULL·CoreMotion보호설정읽기·AppleD5500등록메시지가 있어 전체콘솔무오류로 표현하지 않음. 소스LMDB호출없음, 캐시초기화0. 이번카메라runtime오류/저장디코딩과 구분.
- 명령/근거: CRTFX1015A/build-acceptance-r2.py, iphone11-r1/run-stage-r1.py 11 native, verify-movies.py. 같은폴더release-acceptance-r2-result.json, iphone11-r1/11-native-r1.xcresult·11-native-r1-verification.json, native-attachments/, saved-movie-verification.json, native-review.json.

### CRTFX1015A 최종 상태
- 일반본 Release ARCHIVE SUCCEEDED154.243초/612SHA drift0/strict서명PASS/XCTest0/acceptance instrumentation off. native검증소스와 일반본소스612개모두동일. artifact `BOKKI-CAM-CRTFX1015A.xcarchive`, normal-app.json, normal-release-r1-result.json.
- 일반본 설치는 다른프로젝트의 활성공용잠금 때문에600초대기 후 설치전종료. 다른작업/잠금변경0, 대기중백그라운드설치프로세스없음. 현재아이폰11은시험후복원된기존일반25. `iphone11-r1/11-fixed-normal-r1-result.json`의deferred상태를따름. 재시도는새label/현재상태·보존검사후진행.
- 코드와호스트/native검증완료, 아이폰18/iOS27.2 및실UI·일반수정본설치수락은대기. temp CRTFX1015A 유지, New_Chat.md 갱신. TestFlight/심사중26은수정전이며새커밋/푸시/배포없음. 기존비코드삭제diff보존. git diff --check PASS.

## EISON1015A — 2026-10-15 EIS 고정 및 손 메뉴 제거
- 실행 선택을 항상 `.auto`로 고정. persisted Off/legacy 강도 값은 재작성하지 않음. 하드웨어 선택은 기존 lowLatency→standard 지원 확인 경로 유지. 미지원과 독립 Horizon Lock 중복 보정 방지는 그대로 구분.
- Action의 enhanced 선택 분기를 주석으로 보존하고 automatic으로 연결. 기존 gyro shake 비활성 유지. 상단 손 버튼/팝오버 state/helper 제거, EvenlySpacedFittingRow가 남은 슬롯을 균등 재배치. 일반 설정 톱니 아이콘 유지.
- Host 24 tests, 0 failures: 실제 정책 symlink 및 앱 effective accessor를 그대로 추출한 112 조합(7 choice × 4 strength × 4 fallback) 검증. Action fallback·미지원·Horizon 분리 회귀 포함.
- 일반 Release archive PASS 282.146초, 612 source drift0, strict codesign PASS, XCTest0. 이후 변경은 실기기 EIS readback/상단 UI 테스트 두 파일뿐이며 제품 소스 동일.
- 명령: `swift test --package-path /private/tmp/SG2801-devlogs/EISON1015A/host --jobs 1`; `python3 /private/tmp/SG2801-devlogs/EISON1015A/build-normal-r1.py`. 전체 빌드 명령: `/private/tmp/SG2801-devlogs/EISON1015A/commands.txt`.
- 산출물: `/private/tmp/SG2801-devlogs/EISON1015A/host-tests.log`, `normal-release-r1-result.json`, `BOKKI-CAM-EISON1015A.xcarchive`, `post-archive-test-only-changes.json`. 실기기 검사 준비 중.

- iPhone18 native r1: 기존 Off 선택 정책 검사는 PASS, Creator 검사는 테스트가 MovieFileOutput만 존재한다고 가정해 XCTUnwrap에서 중단(미수락). 4K60 공유 데이터 녹화 경로를 고려해 실제 Movie 또는 VideoData 연결을 읽도록 검사 수정, 실패 경로의 expectation도 회수. 제품 소스 변경 없음. r1 설치/복원 모두 기존 설정·파일 보존, 정상 수정 앱 설치 완료. 진단의 EIS preferred/active=1/1 확인; 이것만으로 전체 Creator 검사 통과 처리하지 않음.
- 검증 앱 r3: build-for-testing PASS 40.073초, 612 source drift0. native r2 재검사 진행. r1 증거는 보존.

- iPhone18 Pro Max / iOS27.2 native r2: 2 tests PASS(실제 Creator/Audio/EIS 및 설정 정책). 광각·초광각 각각 Photo↔Creator 3회, 각2초 녹화, 실제 microphone sample·runtime error 감시 통과. 저장 MOV duration 2.04994/2.03742s, 각각 video1/audio1. 모든6회 EIS supported=true, preferred=1/active=1(Standard). 기존 오류 -11800/-10868 재현되지 않음.
- r2 전체74.924초. preferences/mode-settings byte 동일, 기존 Support/tmp 파일 size/mtime 변경0; 테스트 MOV2개만 새로 생성. 정상 수정 Release 앱 복원 성공. 근거: `iphone18-r1/18-native-r2.xcresult`, `18-native-r2-verification.json`, `native-attachments/94B0F746-4F38-4127-8CB0-607E566BEC08.json`. 상단 UI 검사 별도 진행.

- iPhone18 UI r2: iOS automation mode 초기화60초 timeout, 테스트 본문0(미수락). 같은 초기화 실패를 단순 반복하지 않음. r2 정상앱 복원 성공, 설정/mode-settings byte 동일·기존Support/tmp 변경0. `iphone18-r1/18-ui-r2.xcresult`, `18-ui-r2-verification.json` 참조.
- 실제 저장MOV2개를 앱 tmp에서 읽기 전용 복사: 각각 HEVC2160×2880/60fps(기본4:3프레이밍), AAC48kHz1트랙, 비디오2.033333/2.016667초. ffmpeg 전체decode exit0/error0. `saved-movies-verification.json`, `saved-movies/`에 원본/ffprobe/디코드 근거. Photos 앨범 저장은 이 검사 범위 아님.
- 최종: source612 drift0·일반수정앱18설치완료·호스트24PASS·native2PASS. UI 실제배치/터치 및 이번변경11실기기는 대기. 기존CRTfx수정/정리diff 보존, commit/push/TestFlight미수행. `verification.json`, root/iphone18-r1의 `commands.txt`가 정본.

## TFREL1015D — 2026-10-15 main 반영 및 TestFlight27
- 사용자 승인: 현재 변경 commit/push·clean 및 TestFlight 빌드업. 1.0.3(26) VALID·심사대기·기존 main remote 일치 확인 후 build27로 증가(8 configuration). 기존 승인 비코드 정리/Creator 수정/EIS 수정/인계문서 포함.
- 재사용 검증: CRTFX1015A host4/11 native1, EISON1015A host24/18 native2·저장MOV2 decode PASS. 상단UI 자동화 초기화timeout·11 최신설치 등 pending 항목 유지.
- Release archive/export/upload·Apple 처리·내부그룹 및 웹 readback 진행. 명령/증거: /private/tmp/SG2801-devlogs/TFREL1015D/commands.txt·api-commands.jsonl.

- 완료: source commit6468ba9 main push/clean 후 archive/export/upload 성공. Apple VALID, BOKKI CAM Internal 143빌드/테스터1명,27 Testing·테스터 화면 readback 완료. 기존 그룹/테스터/심사build26 보존. archive/IPA/두확장 서명·버전27·dSYM PASS, source drift0.
- 최종 증거: /private/tmp/SG2801-devlogs/TFREL1015D/processing-readback.json·internal-readback.json·web-readback.json·archive-verification.json·ipa-verification.json·git-final.json. 기존 UI 수락 및11최신설치 미완료는 temp.md 유지.

## DS1024A — 제품 계획 검토 + 디자인 시스템 1.0.0 (2026-10-24)
- 요청: "제품 계획을 검토한 뒤 디자인 시스템을 구축". 계획 문서 부재 확인 후 유지 결정·출시 전 점검·temp 백로그·배포 상태로 재구성. 검토 문서 `docs/product-plan-review-2026-10-24.md`.
- 산출물: `ShotGuideCameraKit/Sources/CameraUI/DesignSystem/` 6파일, `ShotGuideCameraKit/Tests/CameraUITests/BokkiDesignSystemTests.swift`(24검사), `docs/design-system.md`, `deliverables/design-system/index.html`, `docs/README.md` 목록 2행.
- 구현 방식: 기존 `CameraUI` 타깃에 폴더로 추가(SwiftPM 소스 글롭) — `project.pbxproj` 수정 0. 화면 코드 변경 0(토큰 병존 단계, UIMIN1017A 준수).
- 실측 근거(다크 표면 #05070A): text.primary 20.17:1, secondary 10.34:1, tertiary 6.46:1, disabled 3.47:1, record 5.92:1, attention 9.81:1, success 10.52:1, accent 12.43:1, guide 14.58:1. 라이트 표면 신호색: accent 1.54:1, attention 1.95:1, success 1.82:1(텍스트 사용 금지 근거). 신호 면 위 흰색 1.62:1 vs 잉크 12.43:1.
- 코드 실측 분포(마이그레이션 기준): `.white.opacity` 91회/37종, `.black.opacity` 69회/27종, `.system(size:)` 75회/22종, `cornerRadius:` 59회/15종.
- 검증 1: `xcodebuild -scheme CameraUI -destination 'generic/platform=iOS' build` → **BUILD SUCCEEDED**(Swift 6 언어 모드, 오류 0). DerivedData `/tmp/bokki-ds-dd`(검증 후 삭제).
- 검증 2: 앱 전체 `xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" -destination 'generic/platform=iOS' build` → **BUILD SUCCEEDED**(2m55s, 오류 0, 신규 경고 0). DerivedData `/tmp/bokki-ds-app-dd`(삭제).
- 검증 3: 토큰 검사 `Executed 24 tests, with 0 failures`. 패키지 전체 macOS 빌드는 `CameraHardwareKit`의 iOS 전용 API(`builtInUltraWideCamera` 등)로 실패(출시 전 점검 #14와 동일 한계)하므로, 디자인 시스템 5파일과 검사 1파일을 심볼릭 링크한 격리 하네스 `/tmp/bokki-ds-harness`에서 실행. 원본 파일을 링크하므로 사본 드리프트 없음.
- 미검증: 실기기 렌더링, Dynamic Type 최대 크기, VoiceOver 낭독, 다크/라이트 전환 시 패널 색. 기존 화면 치환 0건이므로 회귀 위험은 토큰 추가에 한정.
- Git: 커밋·푸시 미수행(사용자 요청 없음). 워크트리에 신규 5경로 + `docs/README.md` 2행 수정만 존재.

## UXOPT1024A / TEST1024A — UX 최적화·테스트 계획 (2026-10-24)
- 산출물: `docs/ux-optimization-plan.md`(UXOPT01~10, P0 3/P1 4/P2 3), `docs/testing-plan.md`(L0~L6, G1~G7, Phase 0~3), `docs/README.md` 2행 추가.
- 코드 재확인(HEAD 8c0c425): 10-19 리뷰 이후 변동 3건 — ①포커스 링 경합 수정됨(`ShotGuideCameraView.swift:1598-1602` `focusClearTask` 취소·핸들) ②`guideEditor` 1회 생성(STARTIO1019)으로 재초기화 제거, 단 `init` 동기 IO는 유지(`:133-197`, 로드 155/163/177/197) ③`recordingDuration += 0.25` 유지(`CameraCaptureController.swift:9942`), `isWaveformEditing` 해제 경로 없음(선언 89, 변경 2545).
- 신규 정적 게이트: `Scripts/audit_design_tokens.sh` + `Scripts/design-token-baseline.txt`. 실행 결과 white 93/93, black 72/72, font 75/75, radius 59/59, Color(red:) 27/27 → exit 0. 집계는 호출 지점 수(변수 인자 포함)이며 BRE `*`/ERE `+` 차이로 7건 누락되던 초기 측정을 정정.
- 신규 테스트 러너: `Scripts/run_design_system_tests.sh` → 임시 디렉터리에 심볼릭 링크 하네스 생성 후 `swift test --disable-sandbox`, 종료 시 정리. 실행 결과 `Executed 24 tests, with 0 failures`, exit 0.
- 수치 정합: 디자인 시스템 문서·계획 검토·HTML의 리터럴 수치를 ratchet 기준으로 통일(91/69/160 → 93/72/165).
- 실행 불가 기록: `Scripts/audit_camera_package_boundaries.sh`는 이 Mac에서 `swift package describe`의 SwiftPM 샌드박스 실패(`sandbox_apply: Operation not permitted`)로 실행 불가. 해당 서브커맨드에 `--disable-sandbox` 없음(exit 64). 테스트 계획에서 보류 항목으로 표기했으며 통과로 처리하지 않음.
- 실기기 검증 없음: P0 3항목 모두 미측정(아이폰 11 미연결). 계획 문서의 수용 기준은 전부 미충족 상태이며, 이 작업은 계획 수립까지다.

## TESTDEV1024B — 패키지 전체 macOS 테스트 + 기기 서명 차단 진단 (2026-10-24)
- 요청: "남은 항목 전부 실행" 후 아이폰 11 연결 통보. 이번 블록은 기기 실행을 막는 원인 확정과 호스트/패키지 검증까지다.
- 패키지 플랫폼 분리: `CameraHardwareKit/CameraMacroFocusControl.swift`를 `#if os(iOS)` + macOS 스텁으로 분리(35줄, 공개 시그니처 2개 동일). 이 파일이 macOS 빌드를 막던 유일한 원인이었다.
- 검증 1: `cd ShotGuideCameraKit && swift build --disable-sandbox` → **Build complete! (51.84초)**.
- 검증 2: `swift test --disable-sandbox` → **XCTest 689건 + Swift Testing 60건 = 749검사, 실패 0**, 22개 테스트 번들. 로그 `/tmp/bokki_swift_test.log`, exit 0.
- 낡은 기대값 2건 정정(소스 이력 확인 후):
  - `CameraUIContractTests`: `expandedPanelMaximumHeight` 300→460, `expandedPanelLandscapeMaximumHeight` 100→160, 파생값 `expandedPanelHeight(900)` 300→460, 횡방향(1366×1024) 100→160. 근거 커밋 `c390672`(UIPAN1018A, 2026-10-18 "taller panel so a mode's rows fit without scrolling").
  - `CameraModePolicyRegistryTests`: `metadataOutput == (mode == .cinematic)` → `(mode == .cinematic || mode.isPhotoMode)`. 근거 커밋 `8b7bb3c`(QRLIVE1018A, 사진 계열 라이브 프리뷰 QR 판독).
  - 두 건 모두 소스가 의도적으로 바뀐 뒤 테스트가 따라오지 않은 것이며, 코드 회귀가 아니다. 숫자만 맞추지 않고 근거 커밋을 주석으로 남겼다.
- 기기 실행 차단(신규): `xcodebuild test -destination "platform=iOS,id=00008030-001628201AD2802E"` → 프로비저닝 오류 4건. `iOS Team Provisioning Profile: *`(와일드카드)가 Background GPU Access·iCloud·`iCloud.com.bokkiyaw.cam`·ubiquity 컨테이너를 포함하지 않는다. `MIGRATE1024A`로 번들 ID를 `com.bokkiyaw.cam`으로 바꾼 뒤 전용 App ID/프로파일이 없다.
- 차단 원인 확정: `defaults read com.apple.dt.Xcode DVTDeveloperAccountManagerAppleIDLists` → `IDE.Identifiers.Prod = ( )`, 즉 **Xcode에 Apple ID가 로그인되어 있지 않다**. 그래서 `-allowProvisioningUpdates`도 `error: No Accounts: Add a new account in Accounts settings.`로 실패했다. 키체인에는 인증서가 있다(`Apple Development: axony99@gmail.com`, `Apple Distribution: Yongyeon Yu (4FWG8XXYM7)`), 팀은 유료 팀(스토어 프로파일 다수 보유). 로그 `/tmp/bokki_device_sign.log`.
- 시뮬레이터 대체 불가 확인: 앱 타깃이 `ShotGuide/PiPScreenCaptureFallback.swift:9`에서 `import ScreenCaptureKit`을 무조건 수행한다. `ScreenCaptureKit.framework`는 iPhoneOS SDK에만 있고 iPhoneSimulator SDK에는 없다 → **앱은 시뮬레이터로 빌드되지 않는다**. 시뮬레이터 시도 로그 `/tmp/bokki_sim_tests.log`(`Unable to resolve module dependency: 'ScreenCaptureKit'`). 따라서 `ShotGuideTests`는 실기기에서만 실행 가능하다.
- 시뮬레이터 시도 중 매크로 오류(`ObservationMacros.ObservableMacro ... malformed response`)가 먼저 났고, 원인은 `-disable-sandbox` 누락이었다. 플래그를 넣자 매크로 오류는 0건이 되고 실제 원인(ScreenCaptureKit)이 드러났다. 소스 문제로 오진하지 않도록 기록한다.
- 미검증: 실기기 단위 테스트 0건, UI 테스트 0건, P0 측정 0건. 서명이 풀리기 전까지 "기기 검증 완료"로 쓰지 않는다.
- Git: 커밋·푸시 없음. 변경 파일은 위 테스트 2개와 문서뿐이며 제품 소스 변경 0(플랫폼 분리 1건 제외).

## DEVUX1024C — 아이폰 11 실기기 단위·UI 테스트 + UXOPT03 10분 측정 (2026-10-24)
- 전제: 대표님이 Xcode에 Apple ID(`axony99@gmail.com`) 로그인. `IDE.Identifiers.Prod` 1건 확인. 자동 서명이 `com.bokkiyaw.cam` 프로파일을 만들었고 기기 빌드 **BUILD SUCCEEDED**(1m39s).
- 실기기: iPhone 11 Pro(iPhone12,3) / iOS 27.0.1(24A446) / UDID 00008030-001628201AD2802E / build 42 / app 1.0.3.
- 단위 테스트: `-only-testing:ShotGuideTests` → **Executed 834 tests, with 46 tests skipped and 0 failures**, 568.85초, `TEST SUCCEEDED`. skip은 전부 옵트인 게이트(launch argument·권한)이며 실패가 아니다.
- UI 자동화: 개발자 설정 활성화 확인. 단, `TEST_RUNNER_SHOTGUIDE_TEST_ALLVAL_PHYSICAL=1` 없이는 본문이 0.14초 만에 skip되고 `TEST SUCCEEDED`로 오인된다. 접두사 `TEST_RUNNER_`로 넘겨야 러너 환경변수가 전달된다.
- PRVZM1015A 단정 결함(수정): `app.buttons["shotguide.camera.zoom.1.0"].isHittable`이 false. 원인 추적 결과 **제품 버그 아님** — 접근성 트리에서 `shotguide.camera.single.preview`가 `{{0,44},{375,734}}`, `shotguide.camera.overlayGrid.preview`가 `{{0,0},{375,812}}`로 화면 전체 프레임을 가져 컨트롤보다 위에 잡힌다. 실제 터치는 정상이다(좌표 탭으로 2.0 프리셋을 눌러 readback `Wide · 1x · Physical` → `Telephoto · 2x · Physical` 전이 확인). 셔터·모드 버튼도 `isHittable=false`로 동일하다.
  - 조치: `isHittable` 대신 존재·윈도 내부·좌표 탭 후 readback 전이를 검사하는 기능 단정으로 교체(`tapCoordinate`, `waitForReadback` 헬퍼 추가). 수정 후 **passed (24.467초)**.
  - 부수 발견(미수정): 접근성 프레임이 실제 시각 범위보다 넓어 VoiceOver 탐색 순서가 컨트롤보다 프리뷰를 앞세울 수 있다. 제품 동작 문제가 아니므로 이번 범위에서 손대지 않고 기록만 남긴다.
- UXOPT03 10분 측정: 신규 `testUXOPT03RecordingElapsedTracksWallClock`(1920×1080@30, `-ShotGuideUITestSkipPhotoSave`). 표시값을 60초마다 읽어 실제 경과와 비교.
  - 표본: `60/61, 120/121, 180/181, 240/241, 300/301, 360/361, 420/421, 480/481, 540/541, 600/601` (형식 `실제/표시`). 최종 실제 600.61초, 표시 601초.
  - 편차는 전 구간 **1.0초 고정** — 탭과 타이머 노출 사이 지연분이며 시간에 따라 커지지 않는다. 틱 유실 누적은 재현되지 않았다. **passed (635.255초)**.
  - 저장본 대조: 같은 세션 `recording_track_readback`의 `duration_seconds=602.316667`(video_end 602.316667, audio_end 602.301208, video_start 0.016667). 마지막 표시 601초는 정지 탭 0.6초 전 값이므로 차이 1.3초는 정지 명령 처리 지연분이다. 표시와 저장 길이를 **동시에** 읽는 직접 비교는 아직 아니다(정지 순간 표시가 사라짐).
  - 표시 식별자 추가: `shotguide.camera.recordingDuration`(접근성 전용, 시각 변화 0). 계측을 위해 필요했다.
- 부수 수정(테스트 단정): `testUXOPT03`의 표본 간격을 실행 길이에 맞춰 조정(`min(60, max(15, total/3))`). 60초 스모크에서 표본 1개만 생겨 실패했던 자기 단정을 고쳤다. 허용 오차는 2.0초(표시 1초 단위 + 기준 시각 지연).
- 기기 산출물: 앱 컨테이너에 이전 UI 실행의 `tmp/ShotGuide-*.mov` 31개(최대 24.6MB)와 `Documents/{LOG11O1005,PIPMAX1003,PORGRD1005}` 픽스처가 남아 있다. 이번 10분 녹화 파일은 `-ShotGuideUITestSkipPhotoSave` 경로로 판독 후 폐기되어 남아 있지 않다. 사용자 앨범·설정은 건드리지 않았다.
- 로그: `/tmp/bokki_dev_unit_full.log`(834), `/tmp/bokki_dev_ui6.log`(PRVZM 수정 후), `/tmp/bokki_uxopt03_smoke.log`(60초), `/tmp/bokki_uxopt03_600.log`(600초), `/tmp/camera-latest.jsonl`(기기 진단 로그 3.47MB, 5286행).
- 미검증: UXOPT01·02 측정, UXOPT04 4경로 로그 실측, 아이폰 18 Pro Max 동일 실행, UI 플랜 전체(7종) 실행.

## DEV18V1024D — 아이폰 18 Pro Max 검증 (2026-10-24)
- 기기: iPhone 18 Pro Max(iPhone19,7) / iOS 27.2(24B5099f) / UDID 00008160-000E195A1140000A / build 42.
- 1차 실행은 **정지**했다. `testRECICL1005NativeCinematicWarmStartRecordsSelected4KFormat`에서 15분간 무응답(409건 통과 시점). 원인: 18은 Cinematic을 지원해 실제 세션을 시작했는데 카메라 권한이 없어 `service.start`가 반환되지 않았다. 11에서는 "Cinematic 미지원"으로 1.3초 skip되어 이 경로를 타지 않았다.
  - 조치: 같은 파일의 관례대로 권한 가드(`XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)`)를 추가. 대표님이 18에서 카메라·마이크·사진을 모두 허용한 뒤 재실행.
- 2차 실행(권한 승인 후): **Executed 834 tests, with 41 tests skipped and 3 failures (2 unexpected)**, 423.09초.
- 실패 3건 격리 재실행 → **3건 모두 재현**. 환경 요인 아님.

### 실패 1 — APRAUT1007 네이티브 조리개 판독 (테스트 계약 문제로 정정)
- 증상: `XCTUnwrap failed: expected non-nil value of type "CameraDeviceApertureReading"` (0.030초).
- 원인: 18에서 `DiscoverySession([wide, ultraWide, telephoto], .video, .unspecified)`가 **장치 1개만** 반환하고 그 장치의 `lensAperture`가 **0.0**이다. `CameraDeviceApertureReading(device:)`는 계약상 0이면 nil을 돌려준다(`CameraDeviceFormatSnapshot.swift:26`). 즉 타입 계약과 테스트 단정이 충돌했다.
- 조치: 0인 장치는 근거에 `no-reading`으로 남기고 판독 대상에서 제외, 최소 1개 장치가 판독되면 통과하도록 수정. 수정 후 **passed**, 근거 행 `AVCaptureDeviceTypeBuiltInWideAngleCamera;aperture=0.0;no-reading`.
- 남은 확인(제품): 18의 광각이 `lensAperture=0`을 보고하므로 조리개 UI가 f값을 표시하지 못할 수 있다. 같은 기기 로그에는 `photo_format_aperture_selection ... selected_variable_aperture=true, formats=72`가 있어 포맷 기반 가변 조리개는 인식된다. **화면 표시 여부는 미확인.**

### 실패 2·3 — 4K 120fps 장시간(20초) 녹화 실패 (제품 결함 후보)
- 증상: `testHFR1020LongFourKHighFrameRateTakeKeepsUpWithTheWriter`(21.806초), `testHFR1020LongFourKTakeWithLivePreviewKeepsUpWithTheWriter`(21.799초) 모두 `writer("Shared movie frame could not be copied at native dimensions.")`.
- 대조: 같은 조건의 **짧은** 4K120 테이크 `testHFR1020FourKHighFrameRateRecordsOnTheLensThatOffersIt`는 **passed (4.716초)**, 저장 결과 `2160x3840@120.0`(Back Camera). 즉 4K120 자체는 동작하고 **20초 지속**에서만 실패한다.
- 11에서는 두 테스트 모두 "This device offers no 4K 100+ fps combination"으로 skip. **18이 이 경로를 처음 실행한 기기**이므로 오늘 변경의 회귀가 아니라 잠복 경로가 노출된 것이다.
- 발생 지점: `HorizonLockRecorder.copyVideo`(`HorizonLockRecorder.swift:886-925`)가 nil 반환 → `appendVideo`가 테이크 전체를 실패로 종료(`:783`). nil 분기는 ①풀 생성 실패(에러가 `try?`로 삼켜짐) ②`kCVPixelBufferPoolAllocationThresholdKey`(기본 `maximumVideoBuffers=12`) 초과 ③크기·플레인·락 불일치다. 어느 분기인지 메시지에 남지 않는다.
- 기기 로그 정황: 같은 시각대에 `movie_recording_finished_despite_error`(AVFoundationErrorDomain **-11810**) 2건, `capture_session_interrupted(reason=3)` 반복.
- 판단: **한 프레임 복사 실패가 테이크 전체를 실패시키는 설계**가 4K120 지속 구간에서 드러났다. 수정 방향은 ①실패 분기별 진단 메시지 ②백프레셔 시 프레임 드롭+카운트 기록(사용자 녹화 보존) ③풀 상한 재산정 중 선택이 필요하며, 녹화 동작을 바꾸므로 **대표님 승인 없이 손대지 않는다.**
- 로그: `/tmp/bokki_18_unit_full.log`(1차 정지), `/tmp/bokki_18_unit_full2.log`(2차), `/tmp/bokki_18_retry3.log`(격리 재현), `/tmp/bokki_18_aperture.log`, `/tmp/camera18.jsonl`(기기 진단 3475행).
- 미검증: 18에서 UI 테스트·UXOPT03 측정 미실행. 조리개 UI 표시 확인 미실행.

## HFRDR1024E — 4K120 장시간 녹화 프레임 드롭 보존·복사 실패 분기 진단 (2026-10-24)
- 기기: iPhone 18 Pro Max(iPhone19,7) / iOS 27.2 / UDID 00008160-000E195A1140000A / build 42.
- 변경: `BufferedMovieMediaSink.appendVideo`가 `copyVideo` nil에 테이크를 실패시키지 않고 프레임만 드롭·카운트. `copyVideo`에 분기별 사유 코드, `shared_movie_encoder_queue_drained`에 `dropped_video_frames`·`drop_reasons` 추가. 버퍼 상한·fps·페이싱 정책 무변경.
- 실행: `xcodebuild test -only-testing:.../testHFR1020LongFourKHighFrameRateTakeKeepsUpWithTheWriter -only-testing:.../testHFR1020LongFourKTakeWithLivePreviewKeepsUpWithTheWriter` → **1 통과 / 1 실패**(54.6초, 빌드 포함 1분 49초). 로그 `/tmp/bokki_18_hfrdr1.log`, 기기 진단 `/tmp/camera18_hfrdr1.jsonl`.

### 통과 — 프리뷰가 붙은 실제 앱 조건
- `testHFR1020LongFourKTakeWithLivePreviewKeepsUpWithTheWriter` **passed (21.897초)**.
- `HFR1020PREVIEW lens=Back Camera requested=4K@120.0 saved=2160x3840@120.0`, `frames=2385 duration=20.015`.
- 드레인: `failed=false unique_source_video_frames=2341 held=60 dropped_video_frames=0 peak=1`.
- 즉 **20초 4K120 테이크가 프레임 손실 0으로 보존**됐다. 이전 실행에서는 같은 테스트가 `writer("Shared movie frame could not be copied at native dimensions.")`로 테이크 전체를 잃었다.

### 실패(성격 변경) — 프리뷰 없는 하네스 조건
- `testHFR1020LongFourKHighFrameRateTakeKeepsUpWithTheWriter` failed (23.589초), `CameraProcessingTests.swift:413` → `captureFailed("The Recording audio and video durations do not match.")` (`CameraMediaProcessing/MediaTrackReadback.swift:161`).
- 더 이상 복사 실패가 아니다. 드레인은 `failed=false`, 드롭 4건뿐이다: `drop_reasons = geometry(3024x4032->2160x3840)=3; pool_allocation(-6689)=1`.
  - `geometry` 3건: 풀이 2160x3840로 고정된 뒤 **사진 해상도(3024x4032) 프레임**이 영상 스트림에 섞여 들어왔다. 이전 코드에서는 이 첫 프레임이 테이크를 즉시 종료시켰다.
  - `pool_allocation(-6689)` 1건: 풀 임계 초과 1회. 일시적이며 테이크를 잃지 않았다.
- 실패 원인은 **소스 프레임 공급 부족**이다. 같은 테이크의 `horizon_lock_recording_finished`가 `received_video_frames=262 / written=258`, `video_delivery_lag`의 `frame_index`가 240에서 멈춘다(프리뷰 실행은 2370까지 진행). 즉 20초 구간에 약 2.2초 분량만 도착해 오디오(20초)와 길이가 맞지 않았다.
- 이 테스트만 `reconfigure(settings:)`에 `videoFrameSink`를 넘기지 않는다(프리뷰 소비자 없음). 실제 앱은 항상 라이브 프리뷰가 붙으므로, 이 실패는 **앱 조건이 아닌 하네스 조건**에서 발생한다. 다만 "프리뷰 소비자가 없을 때 영상 공급이 끊긴다"는 사실 자체는 제품 관점에서 확인이 필요하다(백그라운드·PiP 전환 시 프리뷰가 떨어지는 경로).

### 판정
- 승인된 목표(프레임 드롭으로 테이크 보존 + 분기 진단)는 **달성**했다. 앱 조건 테스트가 20초 4K120을 드롭 0으로 통과했고, 드롭 사유가 로그로 확정된다.
- 남은 1건은 원인이 다른 별개 문제(프리뷰 없는 조건의 소스 공급 부족)이며, 테스트 전제를 바꾸려면 승인이 필요하다. **`BUILD SUCCEEDED`·컴파일 성공은 통과 근거로 쓰지 않았다.**

## DEVUI1024F — 아이폰 18 UI 자동화·조리개·경과시간 (2026-10-24)
- 실행: `TEST_RUNNER_SHOTGUIDE_TEST_ALLVAL_PHYSICAL=1 TEST_RUNNER_UXOPT03_SECONDS=120` + 3개 UI 검사 → **2 통과 / 1 실패**(3분 29초). 로그 `/tmp/bokki_18_ui1.log`.
- `testPRVZM1015APhysicalPreviewAndZoomRailDoNotOverlapOrShowCropBorder` **passed (22.576초)** — 11에서 고친 `isHittable` 단정이 18에서도 유효하다(좌표 탭 기반 기능 단정).
- `testUXOPT03RecordingElapsedTracksWallClock` **passed (137.653초)** — `samples=["40/41","80/81","120/121"] final=120.166`. 11과 동일하게 **1초 고정 오프셋, 누적 드리프트 0**. 표시 경과시간이 벽시계를 따른다.
- `testAPRAUT1007AutoApertureUsesLiveReadbackOnPhysicalDevice` failed (16.980초), `ShotGuideUITests.swift:1103` → `XCTAssertEqual failed: ("Auto f/4.00") is not equal to ("Auto f/1.80")`.

### 조리개 결론 — 제품 표시는 정상
- 1차 단정(`value BEGINSWITH "Auto f/"`)이 **15초 안에 통과**했다. 즉 18의 활성 비디오 장치는 `lensAperture`를 정상 보고하고, 상단 조리개 버튼이 **`Auto f/1.80` 라이브 값을 표시**한다.
- 앞선 `DEV18V1024D`의 "조리개 UI가 f값을 못 보여줄 수 있다"는 우려는 **해소**됐다. 단위 검사에서 0.0을 보고한 장치는 `DiscoverySession`이 돌려준 다른 장치였고, 실제 활성 입력 장치와 다르다.
- 실패 지점은 부차 단정이다. `shotguide.camera.aperture.adjustment.value`는 슬라이더 값, 즉 **저장된 수동 요청값**이고 기본값은 `simulatedAperture: 4.5`(`CameraFeatureModels.swift:1680`)다. 이 값은 하드웨어 가변 조리개 범위로 클램프된다(`CameraControlsView.swift:867-883`).
  - 11: 하드웨어 범위가 고정 1.8 → 4.5가 1.8로 클램프 → `Auto f/1.80` == 라이브 1.80 → 통과.
  - 18: 가변 범위 1.8~4.0 → 4.5가 **4.0으로 클램프** → `Auto f/4.00` != 라이브 1.80 → 실패.
- 판정: **테스트 단정이 고정 조리개 하드웨어를 전제**한다. 가변 조리개 기기에서 "자동 라이브 값 == 저장된 수동 요청값"은 성립하지 않는 것이 정상이다(자동값은 하드웨어가 고른 값). 실제로 중요한 불변식인 "auto→manual 복귀 시 저장값 보존"은 같은 검사의 1108~1113행이 따로 검사한다.
- 남은 결정: 이 단정을 (a) 보존 불변식만 남기고 정리 (b) 고정 조리개 기기로 한정 (c) 실패로 기록만 — 중 선택 필요. 부수 관찰: 18에서 사용자가 수동 조리개를 처음 켜면 f/4.0(최대 조임)에서 시작한다. 기본값 4.5가 범위 밖이라 생기는 현상이며, 별도 UX 판단 사항이다.

### 공급 부족 원인 확정 — 세션 인터럽트(대표님 지시 조사)
- 결론: **프리뷰 소비자 부재가 원인이 아니다.** 테이크 도중 `capture_session_interrupted(reason=3)`가 발생해 약 18초 동안 프레임이 끊겼다.
- 근거(같은 로그, 초 단위 타임라인):
  - 실패 테이크(세션 `DD83C6AC…`): `04:39:42 shared_video_data_movie_started fps=120` → `04:39:44 single_session_start_running_timeout` → `04:39:44 camera_start_retry_started` → `04:39:45 camera_frame_rate_policy_applied applied=30.0 phase=preview`(녹화 중 30fps 재적용) → `04:39:45 capture_session_interrupted reason=3` → 다음 `capture_session_interruption_ended`가 **`04:40:04`, 즉 stop 이후**. 실제 프레임은 인터럽트 전 약 2.2초분(262개)만 도착.
  - 통과 테이크(세션 `9F213968…`): `04:51:49 movie_started fps=120` → 인터럽트 종료 → `04:52:09 stop`, `received_video_frames=2405`. 시작 타임아웃·재시도·30fps 재적용이 **없었다**.
- 즉 두 실행의 차이는 프리뷰 유무가 아니라 **그 순간 세션이 인터럽트됐는지**다. `video_delivery_lag`의 `frame_index`가 240에서 멈춘 것도 같은 이유이며, 이 계측은 멀티플렉서 인스턴스마다 초기화되므로 단독 근거로 쓰지 않았다.
- 앱은 이 상황을 이미 처리한다: `CameraCaptureController`가 `wasInterruptedNotification`에서 녹화 중이면 `stopRecording(deferPhotoLibrarySave: true)`로 **테이크를 정상 종료**한다(`CameraCaptureController.swift:11528-11533`). 반면 이 테스트는 `CameraCaptureService`를 직접 쓰므로 인터럽트 처리가 없어, 프레임이 끊긴 채 20초를 기다렸다가 오디오/비디오 길이 불일치로 실패한다.
- 판정: **제품 결함 아님(환경 인터럽트 + 하네스 미처리)**. 다만 `camera_start_retry_started` 직후 녹화 중 `phase=preview 30fps`가 재적용되는 경로는 별도 확인 가치가 있다(저하 경로에서 촬영 fps가 조용히 낮아질 수 있음). 이번 범위에서는 손대지 않았다.

### 최종 재실행 (HFRDR1024E 적용 후 전체)
- 아이폰 11 Pro: `Executed 834 tests, with 44 tests skipped and 0 failures` (370.8초, `TEST SUCCEEDED`). 로그 `/tmp/bokki_11_regress_hfrdr1.log`.
- 아이폰 18 Pro Max: `Executed 834 tests, with 40 tests skipped and 0 failures` (380.9초, `TEST SUCCEEDED`). 로그 `/tmp/bokki_18_full3.log`.
- 18의 4K120 20초 두 검사가 **모두 통과**했다: `HFR1020LONG saved=2160x3840@120.0 duration=20.0367`, `HFR1020PREVIEW saved=2160x3840@120.0 frames=2427 duration=20.0167`. 앞선 실패는 세션 인터럽트였음이 재실행으로 확정됐다(같은 코드, 다른 결과).
- 즉 `DEV18V1024D`의 실패 3건(조리개 계약 1 + 4K120 2)은 모두 해소되어 18은 **0실패**다.
- 조리개 UI 검사 단정 정리(`ShotGuideUITests.swift:1103`)는 코드에 반영했으나 **기기 재검증은 미완**이다. 3회 연속 `Timed out while enabling automation mode`로 러너가 초기화되지 않았다(`/tmp/bokki_18_apra2.log`·`apra3.log`·`apra4.log`). 단정 실패가 아니라 환경 실패이며, 기기 잠금 해제·화면 켜짐 상태에서 재실행이 필요하다.

## TFCFG1024A — TestFlight 자동 빌드업 구성 (2026-10-24)
- 산출물: `Scripts/testflight.env`(설정), `Scripts/testflight/asc.py`(ASC REST 헬퍼), `Scripts/testflight_release.sh`(오케스트레이터), `.workbuddy-ai/skills/testflight-buildup/SKILL.md`(트리거), `docs/testflight-automation.md`(절차·함정), `AGENTS.md` 규칙 `TFCFG1024A`.

### 인증 확인 — 통과
- 키 `~/.appstoreconnect/private_keys/AuthKey_AGB82JKGT3.p8`, 권한 `600`, 저장소 밖. 스크립트가 저장소 내부 키를 거부하는 검사 포함.
- `xcrun altool --list-apps --apiKey AGB82JKGT3 --apiIssuer 229c124e-…` → **정상 응답, 앱 레코드 7건**. Issuer ID·Key ID 조합이 유효하다.
- REST도 검증: openssl로 직접 서명한 ES256(raw r||s) JWT로 `/v1/apps`, `/v1/betaGroups/…`, `/v1/apps/<id>/builds` 모두 200. `altool --generate-jwt`는 쓰지 않는다.

### preflight 실측 (`./Scripts/testflight_release.sh --check`)
- PASS 9 / FAIL 1. `PREFLIGHT FAILED — nothing was built or uploaded.` (exit 1)
- PASS: 도구·프로젝트·공유 스킴·키 위치·키 권한·**자격 증명 유효**·베타 그룹 접근·현재 빌드 42(8개 구성)·공유 DerivedData 경합 없음.
- FAIL: `no App Store Connect app record for com.bokkiyaw.cam`.
- 경고: `group belongs to app 6804921457; it must be recreated on the com.bokkiyaw.cam record`.

### 확인된 차단 요인 2건
1. **ASC 앱 레코드 부재**: 계정의 레코드는 `6804921457` = `com.taption.shotguide`(구 번들)뿐. App ID `com.bokkiyaw.cam`(`QV6CUBB3AN`)는 포털에 있으나 ASC 앱 레코드는 별개다. `MIGRATE1024A`의 번들 변경으로 승계가 끊겼다.
2. **베타 그룹 소속 불일치**: `GET /v1/betaGroups/6a07ae25-…/app` → `6804921457`. 베타 그룹은 앱 레코드 하나에 종속되므로 새 레코드 빌드에 붙일 수 없다. 그룹 재구성 필요(`docs/development-validation.md:6`의 "TestFlight 그룹 재구성"과 일치).
- 부수 확인: 구 앱 레코드에 빌드 **163건**, 그중 `42`는 `7454113e`(2026-10-21 업로드, VALID). 즉 현재 프로젝트의 빌드 42는 **구 번들로 올라간 것**이고 `com.bokkiyaw.cam`으로는 아직 아무것도 올라가지 않았다.

### 기존 자산 점검 (그대로 쓰면 실패하는 것들)
- `ci/ExportOptions-AppStore.plist`: `destination: upload` → 헤드리스에서 Xcode XPC 부재로 실패. 사용하지 않는다.
- `ci/ExportOptions-AppStore-Manual.plist`: 프로비저닝 프로파일 UUID 4개가 계정에 없음(`/v1/profiles` 8건 중 해당 없음). 수동 서명 export 불가.
- 결론: **자동 서명 + `destination: export` + `altool`** 로 구성. 스크립트가 매 실행 시 ExportOptions를 생성한다.

### 실행 검증 범위 — 솔직한 구분
- 실행함: `--check`(위), `--dry-run`(명령 시퀀스 출력, 부작용 없음), `bash -n`·`py_compile` 구문 검사, ASC 읽기 전용 호출.
- **실행하지 않음**: archive → export → upload. 앱 레코드가 없어 업로드가 불가능하고, `-exportArchive`는 배포용 인증서·프로파일을 계정에 만들 수 있어 승인 없이 실행하지 않았다.
- 따라서 "빌드·업로드 자동 수행"은 **구성 완료·경로 검증 완료, 첫 실주행은 앱 레코드 생성 후**다. `BUILD SUCCEEDED`류의 중간 성공을 완료 근거로 쓰지 않는다.

### 서명 차단 해소 — API 프로파일 고정 서명 (2026-10-24, TFCFG1024A 후속)
- 경위: `--build-only` 첫 실주행(9분 10초, exit 70)이 archive는 성공하고 **export에서 실패**했다. 로그 `build/testflight/20261024T055754Z/run.log`.
- 실패 원문: `error: exportArchive No Accounts — Add a new account in Accounts settings.` + `No profiles for 'com.bokkiyaw.cam' / '.controls' / '.capture' were found` → `** EXPORT FAILED **`.
- 원인 1(Xcode 계정): `defaults read com.apple.dt.Xcode DVTDeveloperAccountManagerAppleIDLists` → `"IDE.Identifiers.Prod" => [ ]`, 즉 **로그인된 계정이 없다**. `-exportArchive`는 `altool`과 달리 API 키를 받지 않고 Xcode 계정을 요구한다.
- 원인 2(더 깊음): 포털 조회 결과 확장 앱 ID가 **등록조차 안 돼 있었다**. `/v1/bundleIds` 전체에서 `com.bokkiyaw.cam`(`QV6CUBB3AN`)만 있고 `.controls`·`.capture`·`.watchkitapp`은 없음. 자동 서명은 계정이 있어야 이걸 만들므로 계정이 없으면 프로파일 생성 경로가 없다.
- 원인 3(서명 정체): 아카이브 `Info.plist`의 `ApplicationProperties.SigningIdentity` = `Apple Development: axony99@gmail.com (5M6F7NN5SW)`. 즉 배포용이 아닌 개발 서명 아카이브였다.
- 권한 확인(비파괴 프로브): `POST /v1/bundleIds`·`POST /v1/profiles`에 빈 속성을 보내 **409 검증 오류**를 받았다 → CREATE 권한 있음(403 아님). `POST /v1/apps`만 403으로 막힌다.
- 조치(모두 멱등, 계정에서 되돌릴 수 있음):
  1. App ID 등록 — `.controls` → `WSBTZQR2TD`, `.capture` → `HMV268LXQ4`, `.watchkitapp` → `U74H75RQPX`.
  2. App Store 프로파일 생성(인증서 `VB6BC8HL7Y` = `Apple Distribution: Yongyeon Yu`, 로컬 인증서 serial `1F8CEC8D2F0CFA09…`와 동일) — `QU52NAZ49V`(앱, uuid `8669ee48…`), `YG36QCD6RB`(controls, `5f38c77f…`), `526N8QCV6H`(capture, `b4c84168…`), watchkitapp(`e00ab41e-5221-480b-b27f-6b27799e94aa`). 모두 `profileState=ACTIVE`.
  3. 로컬 설치: `~/Library/MobileDevice/Provisioning Profiles/` + `~/Library/Developer/Xcode/UserData/Provisioning Profiles/` 양쪽에 uuid 이름으로 복사(권한 644).
  4. `asc.py signing --ensure`로 자동화. 아카이브에 **실제로 들어 있는 번들**을 읽어 대상을 정하고, 없으면 만들고, 있으면 재사용한다. 재실행 실측에서 기존 3개는 재사용하고 watchkitapp 1개만 새로 만들었다(멱등 확인).
- 수정 후 export 실측: `** EXPORT SUCCEEDED **`, `BOKKI CAM.ipa` 22,003,030 bytes.
  - `codesign -dv` → `Authority=Apple Distribution: Yongyeon Yu (4FWG8XXYM7)`, `TeamIdentifier=4FWG8XXYM7`.
  - 확장 2개도 같은 인증서, 각자 `embedded.mobileprovision` = `BOKKI CAM Controls App Store 20261024` / `BOKKI CAM Capture App Store 20261024`.
  - 앱 프로파일: `BOKKI CAM App Store 20261024`, `get-task-allow=false`, `beta-reports-active=true`, iCloud 컨테이너 환경 `Production`, `com.apple.developer.background-tasks.continued-processing.gpu=true` 보존.
- 함정 1건 자체 발견: `GET /v1/profiles`에 `include=bundleId,certificates`가 없으면 관계가 응답에서 빠져 **"프로파일 없음"으로 오판**한다. 첫 시도에서 실제로 3건 모두 MISSING으로 잘못 나왔고, include를 넣은 뒤 정상 판정됐다.
- `--check` 재실측: **PASS 10 / FAIL 1**. 남은 FAIL은 ASC 앱 레코드 부재 하나뿐이고, 서명 항목은 `[PASS] App Store profiles present for every bundle in the project`로 바뀌었다.
- 완료 판정은 여전히 하지 않는다: 업로드·`processingState=VALID`·그룹 노출 미확인. `EXPORT SUCCEEDED`는 중간 단계다.

### 새 서명 경로 실주행 검증 (`--build-only`, 2026-10-24 15:13Z)
- 명령: `./Scripts/testflight_release.sh --build-only` → 3분 42초, 정상 종료. artifact `build/testflight/20261024T061306Z/`.
- `** ARCHIVE SUCCEEDED **` → `archive bundle=com.bokkiyaw.cam version=1.0.3 build=44`.
- `asc.py signing --ensure` 로그: 인증서 `VB6BC8HL7Y`, 3개 번들 모두 기존 프로파일 **재사용**(재생성 없음) → `ExportOptions: 3 profile mapping(s), signingStyle=manual`.
- `** EXPORT SUCCEEDED **` → `BOKKI CAM.ipa` 21MB. 이전 실패(`No Accounts`)가 재현되지 않았다.
- IPA 실측(압축 해제 후):
  - 앱: `Identifier=com.bokkiyaw.cam`, `Authority=Apple Distribution: Yongyeon Yu (4FWG8XXYM7)`, `TeamIdentifier=4FWG8XXYM7`, 프로파일 `BOKKI CAM App Store 20261024`, `get-task-allow=false`, `beta-reports-active=true`, `CFBundleVersion=44`.
  - `ShotGuideControls.appex`: 동일 인증서, `BOKKI CAM Controls App Store 20261024`.
  - `ShotGuideCaptureExtension.appex`: 동일 인증서, `BOKKI CAM Capture App Store 20261024`.
- 즉 **서명·export 경로는 더 이상 차단 요인이 아니다.** 남은 것은 업로드가 도달할 ASC 앱 레코드와 그 앱의 내부 그룹뿐이다.
- 이 실행은 업로드를 하지 않았으므로 완료가 아니다. 빌드 번호는 43 → **44**로 올라간 상태다(둘 다 업로드된 적 없음).

### 기존 앱 레코드 수정 불가 — Apple 서버 응답으로 확정 (2026-10-24, 대표님 지시 "기존에 있는걸 수정해")
- 지시: 새 앱 레코드를 만들지 말고 기존 레코드를 수정하는 방향.
- 기존 레코드 실측: `6804921457` = **name `BOKKI CAM`**, bundle `com.taption.shotguide`, sku `COM_TAPTION_SHOTGUIDE_2026`, locale `en-US`. 즉 **이름은 이미 리브랜딩됐고 번들 ID만 구 값**이다. `MIGRATE1024A`에서 프로젝트 번들만 새 값으로 바뀌고 ASC 레코드는 승계되지 않은 상태가 그대로 남아 있다.
- 시도 1(API): `apps` 리소스에 `bundleId` **관계가 존재하지 않는다**.
  - `PATCH /v1/apps/6804921457` relationships.bundleId → `409 … 'bundleId' is not a relationship on the resource 'apps'`
  - `GET /v1/apps/6804921457?include=bundleId` → `400 … 'bundleId' is not a valid relationship name`
  - 빈 attributes PATCH는 200(무변경)이므로 UPDATE 권한 자체는 있다. 즉 **번들 ID는 생성 시 고정되는 읽기 전용 속성**이다.
- 시도 2(altool, 업로드 없이 검증): 기존 레코드를 직접 지정하면 통과하는지 확인.
  - `--apple-id` 없이: `Unable to find Apple ID for Bundle ID 'com.bokkiyaw.cam' … Either create this app in App Store Connect first, or provide the Apple ID directly with --apple-id <id>. (19)`
  - `--apple-id 6804921457` 지정: **`VERIFY FAILED`** →
    `This bundle is invalid. The bundle identifier cannot be changed from the current value, 'com.taption.shotguide'. If you want to change your bundle identifier, you will need to create a new application in App Store Connect. (90055)`
- 판정: **기존 레코드의 번들 ID 변경은 애플이 서버에서 거부한다(코드 90055).** 웹 UI에서도 같은 제약이며, 애플이 안내하는 유일한 경로가 "새 애플리케이션 생성"이다. API `POST /v1/apps`는 `403`으로 막혀 있어 생성만 웹 UI여야 한다.
- 참고(대안 검토): 번들을 구 값으로 되돌리는 선택지도 capability는 성립한다 — 두 App ID 모두 `ICLOUD`·`BACKGROUND_GPU_ACCESS`·`IN_APP_PURCHASE` 보유(`com.bokkiyaw.cam`=QV6CUBB3AN, `com.taption.shotguide`=H3RTVV23VQ). 다만 entitlements가 `iCloud.com.bokkiyaw.cam` 컨테이너를 요구하므로 구 App ID에 그 컨테이너를 붙이는 포털 작업이 추가로 필요하고, `MIGRATE1024A`의 번들 변경을 되돌리는 제품 결정이 된다. 권장하지 않는다.
- 실무 함정: 새 레코드 이름을 `BOKKI CAM`으로 만들면 기존 레코드가 그 이름을 점유 중이라 거부될 수 있다(앱 이름은 플랫폼 내 유일). 그 경우 기존 레코드 이름을 먼저 바꾸거나(예: `BOKKI CAM Legacy`) 삭제해야 한다.
- 이번 조치로 코드·설정 변경은 없다(진단만). 앱 레코드 생성 전까지 업로드는 불가능하다.

### 레코드 생성 이후 자동 연결 — adopt-app.sh (2026-10-24, 대표님 A 선택)
- 배경: A(새 레코드 생성)를 선택했지만 `POST /v1/apps`가 403이라 생성만 웹 UI다. 그 뒤 단계(레코드 탐색·그룹·설정 반영)를 사람이 다시 하지 않도록 스크립트로 고정했다.
- 산출물 `Scripts/testflight/adopt-app.sh`: ①`resolve-app`으로 번들→레코드 ID 해석 ②그 앱의 베타 그룹 중 `TF_BETA_GROUP_NAME`과 같은 이름이 있으면 **재사용**, 없으면 생성 ③`Scripts/testflight.env`의 `TF_APP_ID`·`TF_BETA_GROUP_ID` 두 줄만 정확히 치환(개수 검증). 레코드가 없으면 **exit 3, 아무것도 변경하지 않음**.
- `asc.py`에 `groups --app <id>` 추가(앱별 베타 그룹 목록). 실측: 기존 레코드 `6804921457` → `6a07ae25-…  BOKKI CAM Internal  internal=True` 1건, 경로 정상.
- 검증(실제 설정 보호): `TF_ENV_FILE`로 임시 복사본을 지정해 두 경로를 모두 시험했다.
  - 레코드 없음: `no App Store Connect app record for com.bokkiyaw.cam yet.` → **exit 3**.
  - 레코드 있음(임시 파일의 번들을 `com.taption.shotguide`로 바꿔 시험): `app record: 6804921457`, `beta group: 6a07ae25-… (existing, reused)`, `wrote TF_APP_ID=… TF_BETA_GROUP_ID=…` → **exit 0**. 실제 `Scripts/testflight.env`는 `TF_APP_ID=""` 그대로임을 확인.
- 도중에 버그 1건 자체 수정: `ASC="python3 $SCRIPT_DIR/asc.py"`처럼 명령 문자열을 만들어 쓰면 **저장소 경로의 공백 때문에 단어가 쪼개져** asc.py가 실행되지 않고 빈 결과가 나온다(레코드가 있는데도 "없음"으로 오판). 함수 `asc() { python3 "$SCRIPT_DIR/asc.py" "$@"; }`로 교체해 해결.
- 대기 작업: 레코드가 나타나면 자동으로 adopt → `--check` → 실주행까지 이어지도록 40분 대기를 걸었다. 레코드가 끝내 없으면 아무것도 바꾸지 않고 종료한다.

### TFLGCY1024G — 기존 레코드로 실제 업로드 성공 (2026-10-24)
- 결과: **build 100, version 1.0.3, `com.taption.shotguide` → app `6804921457`**, 네 가지 검증 전부 충족.
  - `UPLOAD SUCCEEDED with no errors`, Delivery UUID `887e4213-2792-44d1-85b5-b713a7825c94`, 전송 22,003,244 bytes / 5.254초.
  - ASC `processingState` → **VALID** (1분 40초).
  - `BOKKI CAM Internal`(`6a07ae25-…`) 그룹 빌드 목록 **맨 위에 `100 VALID 887e4213…`** 노출(assign `assigned`).
  - `verification.json` 생성.
- 빌드 산출물 실측: `Identifier=com.taption.shotguide`, `build 100`, `version 1.0.3`, `Authority=Apple Distribution: Yongyeon Yu (4FWG8XXYM7)`, `get-task-allow=false`, iCloud 컨테이너 `iCloud.com.taption.shotguide`, 확장 2개도 각자 프로파일로 배포 서명.
- 왜 구 번들로 빌드했나: 새 번들 IPA는 이 레코드에 들어갈 수 없다(90055). 빌드 산출물에만 구 번들을 입히고 저장소는 새 번들을 유지했다.
  - `PRODUCT_BUNDLE_IDENTIFIER` 16곳, `ShotGuide.entitlements` iCloud 컨테이너 2곳, `testflight.env`의 `TF_BUNDLE_ID`·`TF_APP_ID`만 임시 변경 → 업로드 후 **백업에서 복원**.
  - 복원 검증: 세 파일 모두 백업과 `diff -q` 동일. `git diff`에 남은 변경은 기존 빌드번호 42→44뿐이고 번들은 전부 `com.bokkiyaw.cam`.
- 빌드 번호: 기존 레코드에 `42~48`이 이미 VALID라 충돌. `--build 100`으로 회피(100 이상 비어 있음).
- **스크립트 버그 1건 발견·수정**: 업로드 성공 직후 스크립트가 조용히 종료됐다(검증 단계 미실행, `verification.json` 없음).
  - 원인: `DELIVERY_UUID="$(grep -oE … upload.log | head -1)"`. `set -o pipefail` 상태에서 `head -1`이 먼저 종료하면 grep이 SIGPIPE(141)로 죽고 파이프라인 상태가 실패가 되어 `set -e`가 스크립트를 끝낸다.
  - 수정: `grep -m1 -oE … || true`. `head`를 없애 SIGPIPE 자체를 만들지 않는다.
  - 이번 실행은 업로드 이후 단계(`wait-valid`·`assign`·`group-builds`·영수증)를 수동으로 이어서 수행했고, 수정 후 스크립트는 다음 실행부터 정상 진행한다.

### UXVFY1024H — UXOPT04 편집 모드 4경로 화면·로그 실측 (2026-10-24)
- 실행: 아이폰 18 Pro Max(iOS 27.2, `00008160-000E195A1140000A`), `testUXOPT04WaveformEditingEndsOnEveryPath`.
  - 1차: **passed (122.888초)**, `TEST SUCCEEDED`. 로그 `/tmp/uxopt04_run1.log`, 진단 `/tmp/uxopt04_ip18.jsonl`.
  - 2차(모드 레일 수정 후): **passed (95.311초)**, `TEST SUCCEEDED`. 로그 `/tmp/uxopt04_run2.log`, 진단 `/tmp/uxopt04_ip18_run2.jsonl`.
- 기기 진단에서 같은 세션의 사유 4종 확인(2차 실행, UTC):

| 시각 | reason | mode | recording | controls_expanded |
|---|---|---|---|---|
| 08:43:55 | `waveform_disabled` | video | false | true |
| 08:44:20 | `waveform_unsupported` | dualCapture | false | false |
| 08:44:45 | `recording_started` | video | true | false |
| 08:45:06 | `scene_inactive` | video | false | true |

- 판정 불변식: 편집 중에만 렌더되는 `shotguide.audio.waveform.<route>.resizeHandle.<routeID>`가 사라지는지로 봤다(`CameraAudioWaveformOverlay.swift:523`의 `if isEditing` 게이트, 식별자 조립은 `:541`). 진입 자체를 헬퍼가 `waitForExistence`로 먼저 단언하므로 "핸들이 애초에 없어서 통과"하는 거짓 통과는 아니다.
- **로그의 `mode`는 종료 시점의 중간 모드다.** 레일 표시 순서는 `timeLapse, slowMotion, cinematic, video, dualCapture, multiPhoto, dualAspect, creator, photo, portrait, spatialPhoto, spatialVideo`(`ShotGuideUITests.swift`의 `cameraModeIDs`)이고, `video → photo`로 가는 도중 **첫 비디오-아닌 모드에서 즉시 해제**되므로 `dualCapture`가 찍힌다. 이후 레일은 계속 진행해 `photo`에 도달하고, 헬퍼 마지막의 `XCTAssertEqual(current, expected)`가 그 도달을 단언한다. 즉 사유 값이 기대와 다르게 보이는 것은 계측 위치 때문이며 결함이 아니다.
- **1차 실행에서 발견한 테스트 결함과 수정**: 1차는 사유는 맞았으나 `mode`가 `multiPhoto`였고 로그에 `Computed hit point {-1, -1} after scrolling to visible`가 남았다. 스와이프 직후 낡은 액세서빌리티 프레임으로 탭한 것이 원인이다.
  - 조치: 직접 만든 `selectVisibleMode`(스와이프 10회 + 화면 프레임 포함 검사)를 삭제하고 기존 `moveCameraModeOnRail(from:to:picker:)`로 교체. 이 헬퍼는 레일을 한 칸씩 끌면서 **픽커 값이 실제로 바뀌는지** 확인하고 방향을 매 반복 재계산한다.
  - 2차에서 `{-1, -1}` 없이 통과, 최종 모드 `photo` 도달 확인.
- 남은 것: 아이폰 11 Pro 동일 실행(2차 검증 기기). 녹화 중 오버레이 히트 테스트 차단은 별도 확인 필요.

### UXCLD1024J — UXOPT01 콜드 스타트 첫 프레임 실측 (2026-10-24)
- 목적: `docs/ux-optimization-plan.md` UXOPT01 수용 기준 "아이폰 11 Pro 콜드 스타트 3회 중앙값 ≤ 1.2s(첫 프리뷰 프레임)" 판정.
- 조건: 아이폰 11 Pro(iPhone12,3, iOS 27.0.1), 유선 연결, 충전 중, 발열 nominal, Debug 빌드(현재 코드, build 44) 설치 후 `devicectl process launch --terminate-existing`로 5회 실행. 스크립트 `/tmp/uxopt01_cold_start.py`, 원본 출력 `/tmp/uxopt01_result.txt`.
- **측정 방법**: 진단 로그의 `timestamp`는 초 단위로 잘려 1.2초 판정에 쓸 수 없다. 각 레코드의 `log_host_seconds`(부팅 후 경과, µs)를 쓰고, 기기 내부 구간은 그 차이로, 프로세스 기동부터는 맥 시계와의 오프셋을 복원해 **구간**으로 계산했다.
  - 오프셋 복원: `timestamp_i − log_host_seconds_i = offset − frac_i`이므로 전체 레코드의 최댓값이 `offset`의 하한(오차 < 100ms, 8천 행·5시간 기준).
  - `devicectl`은 런치 성공 뒤에 반환하므로 프로세스는 `t0`(호출 전)와 `t1`(반환) 사이에 exec됐다. 따라서 콜드 스타트는 한 점이 아니라 `[ready−t1, ready−t0]` 구간이다. 구간 폭 = RPC 시간(0.33~0.46초).
- 결과(5회, 중앙값):

| 구간 | 값 |
|---|---|
| 첫 로그 → 화면 표시(`camera_ui_screen_appeared`) | 0.129s |
| 첫 로그 → 준비 완료(`camera_start_ready`) | **0.542s** |
| 첫 로그 → 프리뷰 레이어 바인딩(`single_preview_layer_bound`) | **0.786s** |
| 첫 로그 → 첫 프레임 readback(`single_preview_layer_readback`) | 1.040s |
| 프로세스 기동 → 프리뷰 레이어 바인딩 | **1.581 ~ 2.009s** |

- 회차별(기동→레이어): `[1.587,1.915]`, `[1.582,1.927]`, `[1.573,2.037]`, `[1.580,2.009]`, `[1.581,2.018]`. 기기 내부 값은 5회 모두 0.782~0.788로 흔들림 < 6ms.
- **판정: 미달.** 하한 1.581s가 예산 1.2s를 넘는다. 즉 어떤 회차에서도 1.2s를 만족할 수 없다.
- **병목의 위치**: 첫 로그 이전 구간이 0.795~1.223s로, 앱이 통제하는 구간(0.786s)보다 크거나 같다. 이 구간은 프로세스 기동(dyld·Swift 런타임)과 `CameraDiagnostics` 최초 사용 전 앱 초기화이며, **UXOPT01이 겨냥한 `GuideEditorView.init()`의 메인 스레드 IO가 아니다.** 따라서 계획된 변경만으로는 예산을 만족할 수 없다.
  - 이 구간을 더 쪼개려면 `@main` 진입점에서 `log_host_seconds`를 한 줄 남기는 계측이 필요하다. 이번 측정에는 넣지 않았다(측정 대상 앱을 바꾸지 않기 위해).
- 재현 함정 3건:
  - `devicectl device process terminate`는 `--pid`가 필수다. 없으면 exit 64로 실패하고 앱이 계속 살아 있어 다음 `process launch`가 **무시**된다(새 세션이 안 생긴다).
  - 화면이 잠긴 상태에서는 프로세스만 만들어지고 카메라 UI가 뜨지 않아 진단 세션이 기록되지 않는다. 이때 이전 세션을 다시 읽으면 값이 5회 모두 동일하게 나와 "측정 성공"처럼 보인다. 스크립트가 세션 수 증가를 확인해 이 경우를 실패로 처리한다.
  - 앱이 실행 중이면 `process launch`는 no-op이다. `--terminate-existing`을 반드시 붙인다.

### EISDEF1024 — HW 손떨림 방지 기본 ON·최대 모드 사다리 (2026-10-24)

- 범위: 코드·패키지 테스트만 완료. **실기기 검증 미완**(다른 세션의 xcodebuild 3건이 기기·DerivedData를 점유 중이라 기기 테스트를 시작하지 않았다).
- 패키지 테스트(호스트, `swift test --package-path ShotGuideCameraKit --disable-sandbox`):

| 클래스 | 결과 |
|---|---|
| `VideoStabilizationResolutionTests` (신규) | **8 tests, 0 failures** |
| `VideoStabilizationPolicyTests` (기존) | **15 tests, 0 failures** |
| `UnifiedStabilizationTests` (기존) | **2 tests, 0 failures** |
| `MultiCameraAutomaticStabilizationPolicyTests` (기존) | **5 tests, 0 failures** |

- 빌드: `xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" -destination 'generic/platform=iOS' -configuration Debug CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox' build` → **`** BUILD SUCCEEDED **`** (3분 14초).
  - DerivedData는 `/private/tmp/EISDEF1024-derived`를 썼다. 표준 `/private/tmp/HZBLK92301-device-derived`는 **다른 세션 빌드 3건(TaptionPlan·BOKKI App·BOKKI CAM UI 테스트)이 동시에 점유**해 `build.db: database is locked`로 1차 실패했다. 동시 빌드가 끝나면 표준 경로로 재실행해 확인해야 한다.
- 단위 테스트(`ShotGuideTests`)는 **실행하지 않았다.** 이 타깃은 `PiPScreenCaptureFallback.swift`의 `import ScreenCaptureKit` 때문에 시뮬레이터에서 빌드되지 않고, 실기기 실행은 서명·기기 점유가 필요하다. 따라서 `CameraFeatureModelsTests`의 EISDEF1024 5건은 **작성만 완료, 미실행**이다.
- 검증 대기 항목(기기 없이는 판정 불가):
  - 토글 `shotguide.camera.stabilization` 존재·값 `on`, Horizon/마이크 사이 순서, 아이폰 11 폭에서 잘림 없음
  - `shake_stabilization_applied`의 `preferred_mode`/`active_mode` > 0
  - `stabilization_resolved`의 `resolved`가 5 또는 3, `reason`, `degraded`
  - 4K120에서 `stabilization_degraded reason=cadenceUnavailable`이면서 fps 120 유지, 4K60 HDR에서 HDR 유지
  - Horizon ON에서 `translation_enabled=true`·`roll_enabled=true`, 수평 ±0.3°, 크롭 모서리 검은 영역 없음
  - 토글 OFF 후 재실행 시 유지(`camera.video.stabilizationChoice=off`)
  - `LGTIP1015A`: 아이폰 11 시작 지연 증가 ≤150ms, 4K120 3연속 thermal ≤fair
- 되돌림 지점: Stage A `effectiveVideoStabilizationChoice { .auto }` 복원 / B 버튼 블록 삭제 / C `settleVideoStabilization` 호출 제거 / D `HorizonLockFrameProcessor.swift`의 `self.translationEnabled = false` 복원.

## UXVFY1024L — UXOPT02 시작 실패 표면·재시도 버튼 기기 실측 (2026-10-24)
- 대상: `testUXSTA1024KCameraStartFailureShowsStateAndRetryButton` (아이폰 18 Pro Max `00008160-000E195A1140000A`, iOS 27.2). 실패는 `-ShotGuideUITestCameraStartFailureSeconds 30`으로 유도했고, 설정 패널이 **열린 상태**(`-ShotGuideControlsExpanded`)에서 측정했다. 즉 가장 불리한 조건이다.
- 결과: **테스트 통과**. `UXSTA_RETRY frame=(173.33, 538.67, 93.67, 34.33) hittable=true` — 수정 전에는 같은 프레임에서 `isHittable=false`였고 탭이 패널에 먹혔다.
- 시간 판정(진단 로그 `camera_start_status_published`의 `since_request_ms` = `camera_start_requested` 기준):

| 구간 | 실측 | 기준 | 판정 |
|---|---|---|---|
| 시작 요청 → 첫 상태 표시(preparing) | **186ms** | ≤ 1.5s | 통과 |
| 시작 요청 → 예산 소진 + 재시도 버튼(failed) | **4,295ms** | ≤ 6s | 통과 |
| 재시도 탭 → 새 창 첫 상태 표시 | **194ms** | ≤ 1.5s | 통과 |
| 재시도 탭 → 새 창 예산 소진 | **4,376ms** | ≤ 6s | 통과 |

- 로그 순서(같은 세션): `camera_start_requested` → `preparing`(since_request 186ms) → `retry_scheduled` 1·2·3(백오프 500/1000/2000ms, `spent_ms` 0→674→1866) → `retry_exhausted`(spent 4108ms) → `failed`(since_request 4295ms) → `camera_start_alert_suppressed` → `camera_start_fallback_to_photo_failed` → **`camera_start_status_cleared`(재시도 탭)** → 새 창에서 같은 순서가 `preparing`(194ms)·`failed`(4376ms)로 재현. 즉 재시도 버튼이 예산을 실제로 되돌린다.
- 화면·로그 일치: `message_key=camera.start.reason.unavailable`이 화면 문자열과 같은 키를 가리킨다. `reason=camera_unavailable`.
- 계측 보강 2건(이번 실측 중 발견):
  1. `elapsed_ms`는 **첫 실패**부터의 거리라 "요청 후 1.5초" 기준을 잴 수 없었다. `startRequestedAt` + `since_request_ms` 필드를 추가해 기준을 직접 측정한다.
  2. 재시도마다 `camera_start_requested`가 다시 남아 `since_request_ms`가 150ms로 리셋됐다. 실패 창이 열려 있으면(`startFailureBeganAt != nil`) 시계를 다시 잡지 않도록 고쳤다. 수정 전 값 150ms는 **오독을 부르는 값**이라 폐기했다.
- 차단: **아이폰 11 Pro(`00008030-001628201AD2802E`)에서는 실행되지 않았다.** 두 번 시도 모두 `ShotGuideUITests-Runner … Timed out while enabling automation mode`(18:37, 18:52). 빌드·설치·서명은 정상이고 러너 초기화만 실패했다 — 기기 잠금/자동화 모드 활성화 상태 문제로 보이며 코드 문제가 아니다. 대표님이 기기 잠금을 풀고 한 번 실행해 주셔야 두 번째 기기 근거가 채워진다.
- 명령/산출물: `/tmp/uxsta_test19.log`, `/tmp/uxsta19-logs/camera-latest.jsonl`(기기 `Library/Application Support/ShotGuide/Diagnostics/camera-latest.jsonl`을 `devicectl device copy from`으로 읽기 전용 복사), 추출 스크립트 `/tmp/uxsta_timeline.py`. `BUILD SUCCEEDED`는 통과 근거로 쓰지 않았다.

## UXVFY1024M — UXOPT02·UXOPT04 아이폰 11 Pro 실측 (2026-10-24 21:14–21:22)
- 배경: 18:37·18:52 두 번 `Timed out while enabling automation mode`로 막혔던 11 Pro가 이번에는 정상 실행됐다(기기 잠금 해제 후). 코드 변경 없이 같은 테스트를 그대로 돌렸다.
- **UXOPT02 (11 Pro / iOS 27.0.1)** — 통과(23.320s). `UXSTA_RETRY frame=(140.67, 467.67, 93.67, 34.33) hittable=true`.
  | 구간 | 18 Pro Max | **11 Pro** | 기준 |
  |---|---|---|---|
  | 요청 → 첫 상태 표시 | 186ms | **220ms** | ≤ 1.5s |
  | 요청 → 재시도 버튼 | 4,295ms | **4,337ms** | ≤ 6s |
  | 재시도 후 첫 표시 | 194ms | **273ms** | ≤ 1.5s |
  | 재시도 후 예산 소진 | 4,376ms | — | ≤ 6s |
  두 기기 모두 재시도 탭 → `camera_start_status_cleared` → 새 창 재개까지 같은 순서로 재현됐다. 백오프도 500/1000/2000ms, `spent_ms` 0→694→1860으로 동일하다.
- **UXOPT04 (11 Pro)** — 통과(115.017s). 4경로 모두 편집 모드가 해제됐다(핸들 소멸 확인). 사유 로그:
  | 경로 | 18 Pro Max | 11 Pro |
  |---|---|---|
  | ①웨이브폼 끄기 | `waveform_disabled` | `waveform_disabled` (video) |
  | ②모드 전환 | `waveform_unsupported` | **`waveform_disabled`** (dualCapture) |
  | ③녹화 시작 | `recording_started` | `recording_started` (video) |
  | ④백그라운드 | `scene_inactive` | `scene_inactive` (video) |
- **②의 사유가 기기마다 다른 이유(로그 확정)**: `video → dualCapture` 한 스텝에서 `camera_mode_change_requested` → `camera_ui_mode_changed` → `camera_ui_waveform_editing_ended`가 같은 초에 일어난다. 종료 조건 두 개(`supportsAudioWaveform` false / `settings.waveformEnabled` false)가 **동시에** 성립하고, 먼저 도달한 `.onChange`가 사유를 선점한다. 18 Pro Max는 전자, 11 Pro는 후자가 먼저 걸렸다.
  - 근본 차이: `supportsAudioWaveform`(`ShotGuideCameraView.swift:2416`)은 `requiresVideoRecording && != timeLapse && !hidesForDashboard`만 본다. **멀티캠 오디오 제약을 반영하지 않아** dualCapture에서 뷰는 "지원"으로, 컨트롤러는 "불가"로 판단한다. 18 Pro Max는 `rideHUDEnabled`/`rideHUDStyle` 저장값 때문에 `hidesForDashboard`가 참이 되어 우연히 뷰도 false가 됐다.
  - 이번 작업 범위 밖: 고치려면 `supportsAudioWaveform`에 멀티캠 조건을 넣어야 하고, 그러면 dualCapture에서 웨이브폼 UI 자체가 사라진다(화면 변화 = 별도 승인 필요). **해제 동작 자체는 두 기기 모두 정상**이므로 UXOPT04 수용 기준은 충족한다.
- 명령/산출물: `/tmp/uxsta_test21.log`, `/tmp/uxsta21-logs/camera-latest.jsonl`, `/tmp/uxopt04_ip11.log`, `/tmp/uxopt04-ip11-logs/camera-latest.jsonl`, 추출 `/tmp/uxsta_timeline.py`·`/tmp/uxopt04_reasons.py`.

## UXVFY1024N — UXOPT09 모드 전환 지연 실측 (2026-10-24, 아이폰 11 Pro)
- 방법: `testUXOPT09ModeTransitionLatency`. 모드 레일을 앞으로만 한 칸씩 밀어 전환을 만들고, 판정은 기기 로그의 `log_host_seconds` 차이(`camera_mode_change_requested` → 첫 ready 이벤트)로 한다. 실행 2회(`/tmp/uxopt09_ip11_b.log`, `/tmp/uxopt09_ip11_c.log`), 콜드 스타트 5회, 표본 18개.
- 결과: **두 기준 모두 미달 — 각각 약 2배.**

| 분류 | n | 중앙값 | p90 | 최소 | 최대 | 계획 기준 | 배율 | 판정 |
|---|---|---|---|---|---|---|---|---|
| 같은 그래프 | 6 | **0.715s** | 0.959s | 0.518s | 0.959s | 0.35s | 2.04× | 미달 |
| 교차 그래프 | 12 | **1.219s** | 2.035s | 0.658s | 2.098s | 0.60s | 2.03× | 미달 |

- 전환별 중앙값(느린 순): `multiPhoto→creator` **1.998s**(n=4) · `dualCapture→multiPhoto` 1.219s(n=4) · `creator→portrait` 0.877s(n=3) · `photo→portrait` 0.713s(n=2) · `video→dualCapture` 0.709s(n=4) · `creator→photo` 0.553s(n=1).
- 해석:
  - **가장 느린 구간은 multiPhoto 그래프를 빠져나오는 길**(약 2.0초)이다. 교차 전환 12개 중 이 구간 4개가 상위 4개를 모두 차지한다. 반대로 multiCam으로 **들어가는** `video→dualCapture`는 0.71초로, 교차 전환 중 가장 빠르다. 즉 "교차라서 느리다"가 아니라 "multiPhoto를 정리하는 비용이 크다".
  - 같은 그래프 전환도 0.52~0.96초로 편차가 크다. 세션 재구성 없이 화면만 바뀌는 구간(`creator→photo` 0.553s)이 가장 빠르고, `creator→portrait`는 0.877s로 두 배다.
- 표본 수집 중 확인한 제약:
  - 레일을 **뒤로** 미는 제스처는 값이 바뀌지 않았다(`mode_gesture_*`만 남고 `camera_mode_change_requested` 없음). 11 Pro에는 `cinematic`이 없어 왼쪽 끝에서 더 갈 곳이 없기 때문이다. 앞으로만 미는 방식으로 바꿔 해결.
  - 한 번의 스와이프가 한 칸이 아닐 때가 있다(`creator→photo→portrait` 대신 `creator→portrait`). 그래서 같은 그래프 표본이 실행마다 1~2개씩만 나온다.
- 판단: 계획의 0.35/0.6초는 **측정 없이 정해진 값**이었고, 실측은 그 두 배다. 구현을 바로 손대기 전에 ①목표를 실측 기반으로 다시 세울지 ②`multiPhoto` 종료 경로를 최적화할지 결정이 필요하다. UXOPT09의 본체(전환 중 진행 표시)는 수치와 무관하게 체감을 개선하므로 별도로 진행할 수 있다.
- 명령/산출물: `/tmp/uxopt09_ip11_b.log`, `/tmp/uxopt09_ip11_c.log`, `/tmp/uxopt09b-logs/camera-latest.jsonl`, `/tmp/uxopt09c-logs/camera-latest.jsonl`, 집계 `/tmp/uxopt09_latency.py`.

### UXVFY1024N 재확인 — 아이폰 11 Pro 3회차 (2026-10-24 21:38)
- 대표님 지시 "아이폰11 다시 확인". 같은 계측기를 코드 변경 없이 한 번 더 돌렸다(`/tmp/uxopt09_ip11_d.log`). 이제 콜드 스타트 **8회 / 표본 31개**.
- 재현성: 전환별 범위가 좁아 값이 흔들리지 않는다. `multiPhoto→creator` 7표본이 **1.766~2.218s**, `video→dualCapture` 7표본이 **0.658~0.769s**다.
- 회차별 중앙값(같은 그래프 / 교차 그래프): 1회차 0.553 / 0.944(n=3/3) · 2회차 0.877 / 1.260(n=3/9) · 3회차 0.746 / 1.274(n=4/9). 1회차는 표본이 3개뿐이라 낮게 나왔다.
- 통합 판정(표본 31):

| 분류 | n | 중앙값 | 최소 | 최대 | 기준 | 배율 | 판정 |
|---|---|---|---|---|---|---|---|
| 같은 그래프 | 10 | **0.746s** | 0.518s | 1.272s | 0.35s | 2.13× | 미달 |
| 교차 그래프 | 21 | **1.260s** | 0.658s | 2.218s | 0.60s | 2.10× | 미달 |

- 전환별 통합 중앙값: `multiPhoto→creator` **1.961s**(n=7) · `dualCapture→multiPhoto` 1.260s(n=7) · `creator→portrait` 0.877s(n=5) · `photo→portrait` 0.874s(n=3) · `video→dualCapture` 0.721s(n=7) · `creator→photo` 0.539s(n=2).
- 결론: **앞선 1회차 수치(0.715 / 1.219)는 표본을 늘리면 0.746 / 1.260으로 수렴한다.** 두 기준 모두 약 2.1배 초과이며, 원인은 여전히 `multiPhoto` 종료 경로(약 2.0초) 하나에 집중된다.
- 집계 스크립트: `/tmp/uxopt09_runs.py`(회차별·통합·전환별 동시 출력).

## UXVFY1024P — UXOPT09 전환 경로 분해: 웜 경로 vs 콜드 경로 (2026-10-24 22:40)
- 목적: UXOPT09의 2.1배 초과가 "모든 전환이 느리다"인지 "특정 경로만 느리다"인지 가른다. 같은 로그(`/tmp/uxopt09d-logs`, 최근 3세션)에서 전환마다 어떤 경로로 갔는지 표시했다.
- 결과: **같은 그래프 = 웜 재구성, 교차 그래프 = 콜드 스타트**로 정확히 갈린다.

| 전환 | 시간 | 경로 | ready 이벤트 |
|---|---|---|---|
| video→dualCapture | 769 / 721 / 766ms | 콜드 | `camera_start_ready` |
| dualCapture→multiPhoto | 772 / 1,274 / 1,447ms | 콜드 | `camera_start_ready` |
| **multiPhoto→creator** | **2,218 / 1,955 / 1,779ms** | 콜드 | `camera_start_ready` |
| creator→photo | 524ms | **웜** | `camera_warm_reconfiguration_started` |
| creator→portrait | 617 / 1,272ms | **웜** | `camera_warm_reconfiguration_started` |
| photo→portrait | 874ms | **웜** | `camera_warm_reconfiguration_started` |

- 최악 1건(2,218ms)의 구간 분해:

| 구간 | 시간 | 내용 |
|---|---|---|
| 요청 → 다중사진 미리보기 소멸 | 0–87ms | 모드 UI 전환, LUT 소스 대기 |
| **다중사진 정리** | **87–410ms (323ms)** | `multi_photo_composition_preview_reset` → `camera_capture_resources_reset(settings_reconfiguration)`. `shutdownTask`가 이 정리를 기다린 뒤 시작한다 |
| 단일 세션 구성 | 410–538ms (128ms) | `single_session_start_begin` → `single_session_configuration_completed` |
| **`startRunning`** | **538–1,393ms (855ms)** | `single_session_start_running_requested` → `..._completed` |
| **첫 프레임 대기** | **1,393–2,216ms (823ms)** | `waitForAdvancingFrames` — 세션이 running이 된 뒤 실제 프레임 2장이 올 때까지 |

- 해석:
  - **웜 경로(같은 그래프)도 중앙값 0.746s**로 목표 0.35s의 2.1배다. 즉 "교차 전환만 잡으면 된다"가 아니다. 목표치 자체가 현재 구조에서 도달 불가능한 값이다.
  - 교차 전환 안에서는 `multiPhoto`를 **빠져나오는** 비용이 눈에 띈다(1.78~2.22s). 반대로 `multiPhoto`로 **들어가는** `dualCapture→multiPhoto`는 0.77~1.45s다. 정리(323ms) + 목적지 콜드 스타트가 겹치기 때문이다.
  - `waitForAdvancingFrames`는 50ms 폴링에 2프레임이면 100~150ms면 끝난다. 823ms가 걸렸다는 것은 **`startRunning` 반환 후 첫 프레임이 그만큼 늦게 온다**는 뜻이다. 여기가 두 번째로 큰 덩어리다.
- 권고: ①목표를 실측 기반(웜 ~0.75s, 콜드 ~1.25s)으로 재설정하고 ②실제 결함인 `multiPhoto` 종료 경로(약 2.0s)만 별도 항목으로 잡는다. 세션 수명주기 변경이라 승인과 회귀 검증이 필요하다.
- 산출물: 위 표는 `/tmp/uxopt09d-logs/camera-latest.jsonl`에서 `camera_mode_change_requested` → ready 구간의 이벤트를 시간순으로 편집한 것이다.

## UXVFY1024Q — UXOPT09 진행 표시 기기 검증 (2026-10-24 22:48–23:02)
- 구현: `CameraControlsView` 모드 레일 아래 `ModeTransitionIndicator`. `camera.isModeTransitioning`을 받아 2pt 트랙 위 조각이 왕복한다.
- 판정 방법: `camera_ui_mode_transition_indicator_shown`/`_hidden`을 **상태 기계로** 따라가, 각 전환의 ready 시점에 표시가 떠 있었는지 본다. (전환마다 `shown` 이벤트를 세는 방식은 연속 전환에서 로그가 중복 제거되어 과소 집계된다 — 처음에 9/12로 잘못 읽었고, 상태로 다시 재니 12/12였다.)
- 결과(아이폰 11 Pro, 콜드 스타트 3회 × 2회 실행):

| 실행 | 표시가 떠 있는 채로 ready | 전환 시간 범위 |
|---|---|---|
| 1차(`/tmp/uxopt09_ind1.log`) | **12/12** | 0.74–2.26s |
| 2차(`/tmp/uxopt09_ind2.log`) | **13/13** | 0.60–2.08s |
| 최종(150ms 지연 + 200ms 소멸 지연, `/tmp/uxopt09_ind3.log`) | **12/12** | 0.69–2.08s |

- 타이밍 조정 근거: 나타남에 150ms 지연을 두는 이유는 아주 짧은 재구성(포맷 변경 등)에서 깜빡이지 않게 하기 위함이다. 가장 짧은 실측 전환(0.596s)보다 충분히 작아 모든 전환에서 보인다. 사라짐에 200ms를 두는 이유는 연속 전환 사이에서 깜빡이지 않게 하기 위함이다.
- 회귀: `CameraChromeLayoutTests` 4개 통과(아이폰 11 Pro, 2.423s). 모드 레일 레이아웃·히트 테스트에 영향 없음. 표시는 `allowsHitTesting(false)`이고 `.frame(height:)`를 바꾸지 않는다.
- 미검증: **대표님 화면 수락**. 2pt 표시가 프리뷰 위에서 어떻게 보이는지는 눈으로 확인해야 한다(UXOPT03과 함께 볼 항목).
- 명령/산출물: `/tmp/uxopt09_ind1.log`, `/tmp/uxopt09_ind2.log`, `/tmp/uxopt09_ind3.log`, `/tmp/uxopt09ind3-logs/camera-latest.jsonl`, `/tmp/chrome_layout3.log`.

## UXVFY1024R — UXOPT09 화면 증거(전환 중 캡처) (2026-10-24 23:05–23:10)
- 목적: UXVFY1024Q가 남긴 "미검증: 대표님 화면 수락" 항목에 **실제 전환 중 화면**을 붙인다. 로그는 "표시가 떠 있었다"까지만 말하고, 어떻게 보이는지는 말하지 않는다.
- 방법: `testUXOPT09ModeTransitionLatency`에 스크린샷 첨부를 추가. 제스처 직후에는 전환이 아직 시작되지 않아 표시가 없다(1차 시도 실패 원인). 가장 짧은 실측 전환(0.596s)보다 짧은 **0.35s 대기 후** `XCUIScreen.main.screenshot()`을 찍고 `XCTAttachment(lifetime: .keepAlways)`로 결과 번들에 남긴다.
- 실행: 아이폰 11 Pro, `-resultBundlePath /private/tmp/uxopt09_shots3.xcresult` → **TEST SUCCEEDED**.
- 확인된 것:
  - 표시는 모드 레일의 **선택된 항목 바로 아래**, 앨범 원과 "Creative" 버튼 사이의 빈 공간에 놓인다. 모드 라벨을 가리지 않고, 프리뷰 상단 크롬과도 겹치지 않는다.
  - 2pt 트랙은 배경 위에서 흐릿하게(대비 낮게) 보이고, 그 위 조각만 밝게 보인다. 즉 "진행 중"이라는 신호는 조각 쪽이 담당하고 트랙은 존재만 알린다 — 의도한 위계다.
  - 크기: 트랙 72pt, 조각 26pt. 레일 항목 폭보다 좁아 인접 항목과 시각적으로 섞이지 않는다.
- 판정: **화면 수락 대기**. 대표님이 "이 정도면 진행 중임을 알 수 있다"고 하면 UXOPT09 종료, 아니면 대비/크기를 조정한다.
- 산출물: `docs/evidence/2026-10-24-uxopt09-mode-transition-indicator.png`(레일 크롭), `docs/evidence/2026-10-24-uxopt09-transition-fullscreen.png`(전체 화면, 문맥 확인용), `/private/tmp/uxopt09_shots3.xcresult`, `/private/tmp/rail2_big.png`(크롭 원본, 임시), `/tmp/uxopt09_shots3.log`.
- 전체 화면에서 추가로 확인된 것: 전환 중에는 **프리뷰가 검게 비어 있다**. 표시는 그 빈 화면 아래에서 유일한 "진행 중" 신호다 — 즉 이 표시는 장식이 아니라 그 순간 화면이 살아 있음을 알리는 유일한 단서다. 프리뷰 공백 자체는 UXOPT07(프리뷰 가독성)과 다른 문제이므로 여기서 다루지 않는다.

## UXAUD1024S — UXOPT05 상태 어휘 감사 (표본 21개, 2026-10-24)
- 감사 방법: 상단 액션 행·촬영 행·설정 패널에서 "상태가 바뀌는" 컨트롤을 전부 세고, 각각의 (a) 이전 표현 (b) 이전 사유 유무 (c) 새 상태 (d) 사유 문안을 적었다. 코드에서 `.disabled(` 78곳과 `.opacity(0.3/0.38/0.45/0.5/0.6)` 19곳을 대조했다.
- **발견 1 — 같은 "안 됨"이 다섯 가지 불투명도**: 0.3(상단 행) · 0.45(녹화 중 사진) · 0.5(셔터) · 0.6(설정 패널) · 0.38(디자인 토큰). 사용자는 어느 것이 "이 기기에서 안 됨"이고 어느 것이 "지금은 안 됨"인지 알 수 없다.
- **발견 2 — 눌리지 않는데 밝은 컨트롤 2개**: 카메라 전환(녹화 중), 줌/렌즈 스트립(녹화 중)은 `.disabled(...)`만 있고 불투명도를 바꾸지 않는다. 반대로 깊이 모니터는 `.disabled` 조건과 `.opacity` 조건이 서로 달라 **"눌리는데 어두운"** 상태가 존재했다.
- **발견 3 — 사유를 말하는 곳이 한 곳뿐**: 녹화 중 사진 버튼만 사유를 값·힌트에 **두 번** 적고 있었고, 나머지 20개는 사유가 없었다.

| # | 컨트롤 | 식별자 | 이전 | 새 상태 | 사유 문안 |
|---|---|---|---|---|---|
| 1 | 플래시·토치 | (topActions 1) | disabled + 0.3 | unsupported | "No flash for this camera" / "No torch for this camera" |
| 2 | Live Photo | (topActions 2) | disabled + 0.3 | unsupported / disabled | "Live Photo needs a photo mode" / "Live Photo is off for RAW" |
| 3 | 타이머 | `shotguide.camera.timer` | disabled + 0.3 | unsupported / disabled | "Timer works in photo modes only" |
| 4 | Horizon Lock | `shotguide.camera.horizonLock` | disabled + 0.3 | unsupported / disabled | "Horizon Lock is not available in this mode" |
| 5 | 안정화 | `shotguide.camera.stabilization` | disabled + 0.3 | unsupported / disabled | "Stabilization applies to video only" |
| 6 | 깊이 모니터 | `shotguide.camera.depthMonitor` | disabled + 0.3, **조건 불일치** | unsupported | "Rear depth needs a LiDAR sensor" / "Depth monitor is unavailable in a multi-camera session" |
| 7 | 마이크 | `shotguide.camera.microphoneMode` | disabled + 0.3 | unsupported / disabled | "Microphone modes apply to video only" |
| 8 | LUT | `shotguide.camera.lut` | 없음(항상 활성) | enabled | — |
| 9 | 초점 | `shotguide.camera.focus` | disabled + 0.3 | unsupported | "Manual focus is not available on this lens" |
| 10 | 화이트밸런스 | `shotguide.camera.whiteBalance` | disabled + 0.3 | unsupported | "Manual white balance is not available on this lens" |
| 11 | 그리드 | (grid) | 없음(항상 활성) | enabled | — |
| 12 | 셔터 | `shotguide.capture` | disabled + 0.5 | busy(0.6) | — (처리 중은 사유가 아니라 상태다) |
| 13 | 녹화 중 사진 | `shotguide.camera.photoDuringRecording` | disabled + 0.45, **사유 중복** | unsupported / busy | 기존 키 `camera.capture.photoDuringVideoUnsupported` |
| 14 | 카메라 전환 | `shotguide.camera.flip` | disabled, **불투명도 없음** | disabled(0.38) | "Unavailable while recording" |
| 15 | 패널 Video | `shotguide.camera.expandedPanel` | disabled + 0.4 | unsupported + 사유 줄 | "Video settings apply to video modes only" |
| 16 | 패널 Multi-Camera | 〃 | disabled + 0.4 | unsupported + 사유 줄 | "Multi-camera settings need a multi-camera mode" |
| 17 | 패널 Dual Aspect | 〃 | disabled + 0.4 | unsupported + 사유 줄 | "Dual recording settings apply to Dual Aspect" |
| 18 | 패널 Creator | 〃 | disabled + 0.4 | unsupported + 사유 줄 | "Creator prompter settings apply to Creator" |
| 19 | 패널 Multi Photo | 〃 | disabled + 0.4 | unsupported + 사유 줄 | "Composition settings apply to Multi Photo" |
| 20 | 패널 Cinematic | 〃 | disabled + 0.4 | unsupported + 사유 줄 | "Cinematic settings apply to Cinematic" |
| 21 | 패널 Analysis | 〃 | disabled + 0.4 | unsupported + 사유 줄 | "Analysis controls are not available for this output" |

- **사유 누락 0**: 19개 중 비활성이 가능한 19개 전부에 사유가 있다(8·11은 항상 활성이라 사유가 필요 없다). 빈 사유는 `BokkiControlStatus.unsupported("")`가 `disabled`로 강등되므로 구조적으로 만들어지지 않는다.
- **미적용 2건(화면 판단 필요)**: 모드 레일과 줌/렌즈 스트립은 `.disabled(isRecording)`만 있고 불투명도가 없다. 여기에 0.38을 적용하면 **녹화 중 하단 전체가 어두워지므로** 대표님 판정 없이 바꾸지 않았다. 이번 변경으로 상단 행만 어두워진다.
- **문안 검수 대상**: 위 사유 문장 12개는 새로 쓴 영어 문장이다(나머지는 기존 키 재사용). 영어 UI 고정 정책에 맞춰 짧은 평서문으로 썼고, 대표님 검수 후 확정한다.

## UXVFY1024S — UXOPT05 상태 어휘 기기 검증 (2026-10-24 23:40–2026-10-25 00:11)
- 구현: `BokkiControlStatus` + `View.bokkiControlStatus(_:value:)`, 상단 행 12개·촬영 행 2개·패널 섹션 7개 적용.
- 판정 방법: 화면을 읽지 않고 **접근성 값을 읽는다**. 사용자가 VoiceOver로 받는 정보가 곧 이 값이고, 로그보다 사용자에게 가깝다. 세 테스트가 각각 다른 상태를 만든다.
  1. `testUXOPT1024SUnsupportedControlsExplainThemselves` — 사진 모드(안정화는 영상 전용 → 미지원)
  2. `testUXOPT1024SPanelSectionsStateTheirReason` — 사진 모드 + 설정 패널(비활성 섹션의 사유 문장)
  3. `testUXOPT1024SRecordingDimsBlockedControls` — 영상 모드에서 녹화 시작(녹화 전/중 대조)

| 기기 | 미지원 컨트롤 | 녹화 전 | 녹화 중 | 패널 사유 | 결과 |
|---|---|---|---|---|---|
| 아이폰 18 Pro Max / iOS 27.2 | `on, unavailable`, `enabled=false` | `off`, `enabled=true` | `off, unavailable`, `enabled=false` | "Video settings apply to video modes only" 노출 | **3/3 통과** |
| 아이폰 11 Pro / iOS 27.0.1 | `on, unavailable`, `enabled=false` | `off`, `enabled=true` | `off, unavailable`, `enabled=false` | 〃 | **3/3 통과** |

- 해석:
  - **미지원과 비활성이 같은 컨트롤에서 상태에 따라 갈린다.** Horizon Lock은 녹화 전 `off`(누를 수 있음) → 녹화 중 `off, unavailable`(누를 수 없음)로 바뀐다. 이전에는 두 경우 모두 값이 `off` 하나였고 불투명도도 1.0 그대로여서, 사용자는 "왜 안 눌리지"를 알 수 없었다.
  - 패널 섹션은 회색만이 아니라 **이유 문장**을 보여 준다(스크린샷에서 "Video settings apply to video modes only", "Multi-camera settings need a multi-camera mode" 확인).
  - 녹화 중 상단 행은 0.38로 어두워진다. 이전에는 1.0이었다 — 이 변화가 이번 항목의 유일한 시각적 부작용이고, 대표님 화면 수락 대상이다.
- 회귀: `CameraUITests` 29개(디자인 시스템 24 + 상태·사유 5) + `CameraCoreTests` 10개, **39개 0 실패**(`Scripts/run_host_tests.sh`). 앱 `** BUILD SUCCEEDED **`.
- 실패 3건은 모두 기기 상태 문제였다(코드 변경 없음):
  - 1차: 같은 실행에서 `app.terminate()` 후 재실행 → `Runner encountered an error`. **테스트를 두 개로 분리**해 해결.
  - 2차: 러너가 연결 전 종료(`exited with code 1 before establishing connection`). 재실행에서 통과.
  - 3차: 셔터 탭에서 `Computed hit point {-1, -1}` → 러너 종료. 같은 코드가 18 Pro Max에서 먼저 통과했고, 11 Pro도 재실행에서 통과했다.
- 미검증: **VoiceOver 실제 낭독**(값 문자열은 확인했지만 소리로 듣지는 않았다), Dynamic Type 최대 크기에서 사유 줄의 줄바꿈.
- 산출물: `docs/evidence/2026-10-24-uxopt05-panel-reasons.png`, `docs/evidence/2026-10-24-uxopt05-top-row-idle.png`, `docs/evidence/2026-10-24-uxopt05-top-row-recording.png`, `/private/tmp/uxopt05_shots18.xcresult`, `/private/tmp/uxopt05_rec18.xcresult`, `/private/tmp/uxopt05_11final.xcresult`, `/tmp/uxopt05_build1.log`, `/tmp/uxopt05_hosttests.log`.

## LIDARVFY1024T — 깊이(LiDAR) 미리보기 수정 기기 검증 (2026-10-25 01:13–01:53)
- 요청: 대표님 "라이다 화면 미리보기는 센서를 한 번 변경을 해 줘야 그때부터 나오는 버그가 있음. 수정".
- 원인(로그로 확정): 깊이 모니터가 켜져 있으면 이 앱은 세션을 **후면 LiDAR 깊이 카메라**로 만든다
  (`depthMonitorDeviceSubstitute`). 그런데 `depthMonitorEnabled`는 재구성 대상이 아니어서 토글은 그래프를
  다시 만들지 않았다 → 세션은 일반 후면 카메라에 남고, 그 활성 포토 포맷(4032×3024)의 깊이 포맷은 **0개**.
  센서를 바꿔야 그때 `needsReconfiguration`이 서면서 기기가 LiDAR로 교체되어 동작한다 = 증상과 일치.

| 단계 | 기기 | 토글만 켬(센서 변경 없음) | 판정 |
|---|---|---|---|
| 수정 전 | 18 Pro Max | `none` → 실패 | 재현 |
| 수정 후 | 18 Pro Max | **`high 27fps`** → 통과 | **수정 확인** |
| 수정 후 | 18 Pro Max(런치) | `high 25fps`(전) → `high 26fps`(0.5x) → `high 26fps`(1.0x 복귀) → 통과 | 회귀 없음 |
| 수정 후 | 11 Pro | 토글 `off, unavailable`, 테스트 **skipped** | 미지원 정직 표시 |

- 기기 로그 증거(`/tmp/lidar_ok2.jsonl`, 18 Pro Max):
  - 수정 후 토글 경로: `depth_monitor_device {lidar: "true"}` → `sensor_orientation_registered
    {AVCaptureDeviceTypeBuiltInLiDARDepthCamera}` → `preview_depth_output_configured` → `depth_frame_first`.
  - 수정 전 토글 경로(`/tmp/lidar_fix2.jsonl`): `preview_depth_output_unavailable {device_name: "Back Camera",
    active_format: "4032×3024", depth_formats: "0", active_depth_format: "none"}`.
  - 영상 모드 토글: 같은 순서로 `preview_depth_output_configured {BuiltInLiDARDepthCamera, depth_formats: "4"}`.
- 추가로 함께 고친 것:
  1. 녹화 중 토글 잠금(`isRecording` → `off, unavailable`) — 토글이 기기를 바꾸므로 녹화 중에는 불가.
  2. `hasRearLiDARDepthDevice` capability 추가. 아이폰 11 Pro는 `supportsDepth`가 참(전면 TrueDepth·듀얼카메라
     사진 경로)이라 토글이 활성으로 보였지만 깊이 카메라가 없어 프레임이 오지 않았다. 이제 "Rear depth needs a
     LiDAR sensor"로 표시된다.
  3. 사유 문구 교정: 포맷 때문인데 "Back Camera has no depth sensor"라고 말하던 것을
     `No depth in the 4032×3024 format` / `... has no depth sensor`으로 구분.
- 회귀: 호스트 39개 0 실패(`Scripts/run_host_tests.sh`). 실기기 7개 통과(18 Pro Max: LiDAR 3 + UXOPT05 3 +
  `testDPTMON1018GVideoDepthMonitorFrontAndBack`), 11 Pro 2개 skip. 앱 `** BUILD SUCCEEDED **`.
- 한계(정직한 기록):
  - 0.5x 왕복 구간에서 로그에 렌즈 변경 이벤트가 없어, **초광각 경유 왕복은 실제로 검증되지 않았다**
    (LiDAR 디바이스 위에서 디지털 줌으로 처리된 것으로 보인다). 1x 복귀 후 프레임 유지까지는 확인했다.
  - 토글 시 프리뷰가 한 번 끊기는지(재구성 비용)는 **화면으로 보지 않았다**. 대표님 확인 대상.
  - VoiceOver 실제 낭독은 듣지 않았다.
- 산출물: `/tmp/lidar_fix2.jsonl`(수정 전), `/tmp/lidar_ok2.jsonl`(수정 후), `/tmp/lidar_11pro.jsonl`,
  `/tmp/lidar_test2.log`, `/tmp/lidar_11pro2.log`, `/tmp/lidar_regress.log`, `/tmp/lidar_build2.log`.

## LUTRECIPE1102 / OUTDEF1102 (2026-11-02)
- 레시피 엔진: `cd Packages/CameraLUTKit && swift test --filter CameraLUTRecipe` 11건 통과 (시트 렌더 1건 포함).
- iPhone 11 측정: `-ShotGuideUITestRecipeBench` → `build/validation/LUTRECIPE1102/bench.json`. 비교 이미지 `build/validation/LUTRECIPE1102/compare.png`.
- 저장 규칙: `python3 -I Scripts/devicectl_night_ip11.py m-outdef2|m-outdef3|m-outdef4` → `build/validation/IP11NIGHT1101/`. 표는 `docs/verification/IP11NIGHT1101.md`.
- Chart 측정: iPad 없는 실패 경로만 확인(`chart-noipad.json`). 실제 측정, Custom 화면 조작, 실제 얼굴 색은 미확인.
