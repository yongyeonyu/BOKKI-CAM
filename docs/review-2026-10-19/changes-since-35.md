# REVIEW1019C - changes since TestFlight build 35 (04ab15e..HEAD 773e5ba), read-only

CONFIRMED = code path proven by reading. SUSPECTED = needs device repro or a platform-behavior check. Nothing was built, run or edited.

## 1) Confirmed defects (ranked)

1. CONFIRMED - CAPERR1019 only helps when a stop is already waiting; the real auto-finish cases still delete the file.
   - ShotGuide/CameraMovieRecordingDelegate.swift:38-48 now passes (url, nil) when AVErrorRecordingSuccessfullyFinishedKey is true.
   - ShotGuide/CameraCaptureService.swift:8153-8162 (`finishRecording`): `guard movieContinuation != nil else { removeFailedRecording(...); lifecycle = .failed; return }`. movieContinuation is set only inside stopRecording (:3479).
   - Failure: storage fills or the system ends the movie during recording. The file is valid and the delegate now says "success", but no stop is pending, so `finishRecording` deletes the movie and sets `.failed`. This is the open item recording-save.md C3. The fix reaches only a stop that races the system finish. The nil error also hides the cause from the stop-pending branch (:8166), which is harmless there.
   - No caller relied on the error for max duration or max size: no maxRecordedDuration / maxRecordedFileSize is set anywhere (grep). The nil-error change does not break any caller.

2. CONFIRMED - Mic "All" is silently lost after AirPods or a headset disconnects mid-session.
   - CaptureMicrophoneConfiguration.swift:21-27 sets `multichannelAudioMode = .none` when any non-built-in input is available, and returns.
   - The route-change refresh (CameraCaptureService.swift:7833-7925) never calls `apply` again. Its builtIn branch (:7858-7867) only sets the preferred input and data source.
   - Failure: the user selects All, AirPods are connected at graph build (mode forced to .none), the AirPods are removed. The route returns to the built-in mic but the input stays .none, with no stereo, wind-noise removal or audio zoom. The UI still shows All (yellow). It recovers only on the next graph rebuild (mode change, lens change and so on).

3. CONFIRMED - Auto/All is a silent no-op whenever any non-built-in input is listed, not only when AirPods are in use.
   - CaptureMicrophoneConfiguration.swift:21-27. AVAudioSession.availableInputs lists connected Bluetooth HFP, USB and wired-headset mics. Bluetooth HFP is listed because `ensureBluetoothCapableAudioSession` enables it.
   - It matches what refreshMicrophoneDirection already does (:7845-7857 prefers the external input). So the guard does not change which mic records. It does remove the user's choice.
   - What the user loses: with AirPods connected (even only for playback), the Auto/All button still toggles and shows "All" highlighted, but there is no stereo, wind-noise removal or audio zoom, and no front/back selection. The only trace is the diagnostic `microphone_mode_applied applied=external_input_available`. There is no UI hint. That is a state/UI mismatch.
   - AirPods that are merely paired but not connected are not listed, so they do not trigger this.

4. CONFIRMED (carried over, still open) - After All, the Auto cardioid and directional data source stay applied, and All also gets directional selection from refresh.
   - CaptureMicrophoneConfiguration .all branch (:30-44) never resets the data source or polar pattern.
   - refreshMicrophoneDirection :7860 sets the front/back data source whenever `!enhanced`. Enhanced is now always false, so this runs in All too.
   - Former mic-audio.md #3.

5. CONFIRMED (low) - The AirPods WAV is written into the user-visible Files-app Documents folder with no retention.
   - Info.plist adds UIFileSharingEnabled and LSSupportsOpeningDocumentsInPlace, which expose the whole Documents folder, not just "AirPods Audio".
   - Documents already holds MPHZN27001/<take> originals (CameraCaptureController.swift:10445) and performance-probe output (CameraCaptureController+PerformanceProbe.swift:107,1147; CameraRecordingRepeatProbe.swift:48). These now appear in Files too.
   - WAVs are never pruned. Mono 16-bit at 48 kHz is about 5.5 MB per minute and grows without bound.
   - A kill mid-export leaves a hidden `.UUID.wav` scratch file (DeferredCaptureProcessing.swift:~1404). The `defer` handles only a normal exit.

## 2) Suspected

- S1. All mode plus the directional preferred data source (:7858-7867) may collapse stereo to a single mic. Needs a device log (`multichannel_mode`, `input_channels` in `video_microphone_direction_applied`).
- S2. Auto after All does not reset isWindNoiseRemovalEnabled or isAudioZoomEnabled (apply .auto branch sets only .none). Whether iOS clears these when the mode changes is unknown.
- S3. refreshMicrophoneDirectionAfterRouteChange (:339) returns when `session.isRunning` is false. This is correct for multicam. A real AirPods connect or disconnect while the single session is momentarily stopped (interruption, mode switch) is dropped. The next explicit refresh (:785, :2732, :4601, :7601, :7637) usually catches it, but `requestPreferences` is lost.
- S4. airPodsAudioPlan WAV condition `targets.count == 1` plus the excluded flags. The WAV is skipped silently, with no diagnostic, for dual, PiP, slow-motion and time-lapse takes. A user who expects a WAV with AirPods gets none.
- S5. `exportAirPodsWAV` returns early when the destination exists (:1402). The name comes from photoLibraryFilename, so a retried job after a name collision is skipped without a log line.
- S6. ShotGuideApp @State guideEditor holds a GuideEditorView struct. Its non-@State lets (store, overlay stores, initial @State values) are frozen at the first .active. This is equivalent to the old behavior in practice, because the old body re-created the struct but SwiftUI kept the existing @State. The only difference is that the init cost is not repeated.

## 3) Previously reported items

Verified fixed or fine:
- Deferred aspect crop removal (ASPCDEF1): complete. No match in ShotGuide/, ShotGuideTests/ or ShotGuideUITests/ for aspectCropPending, aspectCropAspect, aspectCropForceLandscape, deferAspectCrop, aspectCropMayBeNeeded, `strict:`, crop_deferred, InlineAspectCrop or ASPCDEF. The controller's deferredAspectCrop branches are gone. The inline path (`applyVideoAspectCropIfNeeded` plus `saveVideoToLibrary`) is intact in both the movieOutput and recorder branches. The strict test is removed. The only residue is the historical TFREL1019A text in docs/development-validation.md, which is fine.
- recording-save C2 (valid take deleted on a Successfully-Finished error): fixed for the stop-pending case only. See defect 1.
- photo-deferred C3 (orphan job directory): fixed in DeferredPhotoProcessing.swift:401-405 and :483, with a test.
- Locked-device unreadable overlay photo deleted: fixed (CameraFeatureModels.swift:1378-1393), with a test.
- ui-preview C1 (GuideEditorView init on every scene change): fixed by building it once. presentsCamera never returns to false, and the locked-capture importer `.task` is unchanged. No launch-argument fixture depended on re-init: the arguments are read in CameraCaptureController, not in ShotGuideApp or GuideEditorView.
- settings-ui #1 (duplicate pbxproj object IDs): no duplicates remain in the PBXBuildFile or PBXFileReference sections.
- settings-ui #2 (UI tests use the old id): fixed in the active tests. Two uses remain, in skipped tests at ShotGuideUITests.swift:2252 and :9626. They are dead code.
- multicam (side) literal: fixed (MultiCamCaptureService.swift:2114 and :2118 now interpolate).
- Multicam route-change collapse (MCAUD1019): the guard is correct for the multicam owner.
- Refactor file moves: the multiset comparison of removed controller lines against the new files shows only intended removals (deferred crop, enhanced-mic key, deprecated bool). No logic loss found. The access-widening from private to internal in the moved extensions did not change behavior.
- Mic Auto/All persistence: the load and save round trip is tested. A stored enhanced-mic "on" is ignored.

Still open:
- mic-audio #2/#3 (see defect 4 and S2).
- settings-ui #3: the Enhanced Microphone code is still present but unreachable (CameraCaptureService `enhanced` branches, EnhancedMicrophoneRecorder.swift, clearEnhancedAudioRoutes, :4562 `wantsDirectional`). enforceAudioPolicy forces enhancedMicrophoneEnabled false.
- recording-save C3 (see defect 1).
- Korean user-visible strings: C7 is still open. About 60 `CaptureError` strings in CameraCaptureService.swift remain Korean (for example :1802, :2117, :3691, :3819, :3939, :3994). The diff introduces no new Korean or English strings other than the two OverlayGrid errors (CameraFeatureModels.swift:1225-1232 and :1332-1336), which flipped from Korean to English. This is consistent with the English-only direction. The new UI labels "Microphone", "Auto" and "All" are English and consistent. No mixed-language regression was introduced.

## 4) Not read
- The full text of the 15,000-line CameraCaptureController (only diffs and moved-line accounting). The PerformanceProbe, DualAspect and SettingsPersistence extensions were only checked for moved-line equality, not logic.
- CameraLaunchRecovery.swift, CameraLevelMonitor.swift, MultiPhotoStagingModels.swift, PendingDualCaptureModels.swift and RideLocationModels.swift (moved wholesale, checked by line accounting only).
- All of AirPodsTrackRecorder, AirPodsAudioJournal and AudioTimelinePolicy internals (WAV alignment correctness).
- Tests were not run. No device behavior was observed.
- The ensureBluetoothCapableAudioSession body: the claim that Bluetooth HFP is listed in availableInputs relies on its name and the existing refresh logic.
