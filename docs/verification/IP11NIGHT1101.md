# IP11NIGHT1101 — iPhone 11 Pro overnight reliability run (2026-11-01 to 11-02)

iPhone 11 Pro only, driven by devicectl (`Scripts/devicectl_night_ip11.py`). Debug build, on USB power, phone at rest. Results and queues: `build/validation/IP11NIGHT1101/`. Nothing committed.

53 launches, 26 completed. The failures below are explained one by one; most were probe faults. No app crash or CPU report in the whole run (the last ones on the device are from 22:14, before it started).

## App problems found and fixed

| Problem | Evidence | Fix | After |
|---|---|---|---|
| Stamped or LUT shots taken quickly: third photo lost, "Photo capture processing timed out" | Exposed, never delivered, no late delivery. Happened when it overlapped a shot still being fully processed; deferred (unstamped) shots were not affected. `captureReadiness` never reported not-ready | On A13, a fully processed shot waits for the previous one (`CameraCaptureService`) | 3 shots ×6 and 10 shots ×1: all 28 saved, no time-out. Interval is about 1.6 s |
| FHD 4:3, 10 min: 89 s from Stop to saved | 88 s in `video_aspect_crop_applied` | Writer crops while encoding below 4K too (`needsWriterAspectCrop`) | 1.6 s to originals, 1.7 s to all, 5 frames short of the timeline |
| Located photos re-encoded in full | Altitude and positioning error return in whole metres (wrote 31.34, read 31) | GPS tolerance 1 m for those keys | No fallback in the last burst. Altitude in the file is rounded to the metre, as before |
| Abandoned export scratch never removed | 5.3 GB on this phone | Removed before a launch's first job | Code in; removal on device not read back |

Also this session, not specific to this phone: stamp near-white, no outline, drawn after the look (checked on a saved Reykjavik photo); the stamp joins the look's render; face correction renders only around faces; no 2 s wait after the shutter; level monitor 33 Hz and no display link unless Horizon is on.

## Measured (after the fixes where they apply)

| Item | Stop to saved | Frames | Thermal |
|---|---|---|---|
| Video 4K 60 s ×5 | 0.58–0.78 s to originals | 3 short of the timeline | nominal |
| Video 4K 5 min | 1.16 s to originals, 1.33 s to all | 3 short, max gap 133 ms | nominal |
| Video 4K 30 min | 3.36 s to originals, 3.49 s to all | 4 short, max gap 100 ms | nominal |
| Horizon 4K 5 min | 1.16 s, all 1.62 s | 0 short | up to fair |
| LUT 4K 60 s (graded after Stop) | **58.8 s** | 3 short | nominal |
| Multi Camera, Creator FHD 60 s | originals about 2 s, composite **40–46 s** | | nominal |
| Photo ×100, paced | about 0.6 s per save, none lost | | up to serious |

Thermal stayed nominal at rest on USB power, so this does not bound heat in the hand.

## Probe faults fixed
- Plain video expected a derivative: `-ShotGuideUITestRecordingNativeOutputOnly`.
- Horizon pressed record during reconfiguration: now waits; a real tap in that moment is still refused once.
- LUT take waited for originals it does not publish.
- Multi Camera name check predated the current file names.

## Not settled
- Multi Camera: the last run stopped at the probe's HUD role check (`Missing synchronized HUD/PIP`). Saved names show a composite and two originals, so this looks like another stale check. Not confirmed.
- Dual Aspect: never recorded. "Both the portrait and landscape lenses must be selected": the probe sets no lens. A real user's first entry not checked.
- Mode benchmark: failed at `source_video` with no app error. Cause not found, so mode switching on this phone is unmeasured tonight.
- Session churn: ran 200 iterations with no crash report; no result file exists, so nothing more is known.
- 2 s hold removal compared with the old value: the "before" runs failed for the photo-loss cause, so no valid comparison exists.
- Live LUT stays off here (`LiveLUTPolicy`), so LUT video costs about real time after Stop. Calibration, the real-face preview speed, Multi Photo stamp and the frame-drop setting (drops during recording were 1; left unchanged) were not changed or measured.
- About 2–5 frames are consistently short near the start of takes on this phone, gap 100–133 ms. Cause not looked at.
- The stamp's camera line reads `IPHONE12,3`: the raw model id, not the name. Not fixed.
- Other iPhones: nothing tonight. The serial rule applies to A13 and older by GPU family; only iPhone 11 Pro was measured.

## Test files left on the phone
About 15 GB of test videos and photos in Photos (free space 118 → 101 GB). Nothing was deleted.

## OUTDEF1102 — saved files per mode (iPhone 11 Pro, 2026-11-02)

Original + Processed unless marked. Read from `saved_asset_names` in `build/validation/IP11NIGHT1101/m-outdef2`, `m-outdef3`, `m-outdef4`, `r-perf`; earlier `l-outdef` for the rows it covers.

| Mode | Setting | Saved |
|---|---|---|
| Multi Camera, LUT | Both | Original, Original_2, PiP composite (OUTDEF1103, not yet read back) |
| Multi Camera, LUT | Processed | PiP composite (OUTDEF1103, not yet read back). If the composite fails: Original, Original_2 |
| Multi Camera, no LUT | Processed | Original, Original_2, PiP composite |
| Creator, LUT | Both | Original, Original_2, LUT, LUT_2, PiP composite |
| Creator, LUT | Processed | LUT, LUT_2, PiP composite |
| Video, LUT | Processed | LUT |
| Video, no LUT | Processed | Video |
| Horizon | Processed | Horizon |
| Dual Aspect | Processed | DualAspect, DualAspect_2 |

User decision (2026-11-03, OUTDEF1103): a Multi Camera PiP take with a LUT grades its composite in one encode and makes no graded camera files. Creator, Horizon and realtime takes are unchanged.

User decision (2026-11-02): Multi Camera with no LUT on Processed keeps both camera files beside the composite, so neither camera's picture is lost.

Fixed on the way: Multi Camera sides and composite shared a name; a Processed Horizon take with no look failed its job (`Final-only publication requires the selected LUT`); a Processed Dual Aspect take kept its original, then an `Edited` copy. Dual Aspect Both was not rerun after these fixes. A multi-photo Processed run took 2 photos; its file names were not recorded.

## LUTRECIPE1102 — speed

`-ShotGuideUITestRecipeBench`, four rounds of every case in turn, thermal state 1 at the end. Median per frame, BGRA render.

| Case | 1080p GPU / wall ms | 4K GPU / wall ms |
|---|---|---|
| Cube | 8.2 / 12.8 | 19.1–22.7 / 28.6–33.0 |
| Formula alone, 6 bands | 9.6 / 14.3 | 17.0 / 26.1 |
| Formula 2 bands + cube | 12.4 / 17.1 | 20.0 / 29.4 |
| Formula 6 bands + cube | 13.6 / 18.3 | 20.6 / 30.9 |

4K does not scale with pixels from 1080p; the reason is not known. Formula-only looks cost about the same as a cube; a recipe on an imported cube adds about 5 ms at 1080p. GPU and software renderers gave the same pixel.

60 s 4K takes, Stop to saved, in the order run with heat rising: Copenhagen cube 32.5 s then 53.9 s; Berlin 95.4 s then 47.2 s; Dublin 60.8 s then 36.4 s. Frames delivered 1823–1859, 2–3 missing, in every run. The spread is larger than any difference between looks, so these runs settle nothing about export speed.
