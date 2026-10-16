# AirPods / Bluetooth audio route audit (read-only) - 2026-10-16

Scope: BOKKI CAM at `/Users/u_mo_c/Documents/taption cam`. SDK checked: iPhoneOS27.0.sdk (Xcode 27.0, 27A266a). No repo file edited, nothing built, no device touched.
Legend: [CONFIRMED] = read in code / SDK header / log. [INFERRED] = follows from code but not observed. [UNVERIFIED] = Apple behavior I cannot confirm from headers.

## 0. Bottom line
- The AirPods path is an intentionally built, mostly careful design (separate CAF tracks per mic through AVAudioEngine, host-clock anchored, muxed into the .mov after the fact). Every Apple API used exists with the used signature/availability in the SDK headers [CONFIRMED].
- The supplied logs contain ZERO evidence of AirPods ever working: all 11 `airpods_recording_prepare` events (9 on iPhone12,3 = 11 Pro, 2 on iPhone19,7 = 18 Pro Max) were followed by `airpods_recording_unavailable` reason=`no_bluetooth_route_evidence` (11/11). No `airpods_recording_selected`, no `airpods_route_probe`, no hq_recording/far_field fields. Those sessions simply had no AirPods connected [CONFIRMED]. Earlier device evidence exists only in temp.md (AIR18T1004: iPhone 18, dualRoute, CAF 48k mono 3.8 s, "5 s continuity, listening quality, iPhone CAF unconfirmed") - that is iPhone 18 only; no iPhone 11 Pro AirPods record found [CONFIRMED in temp.md:504-505].
- Main risks: (1) a recorder error aborts the whole recording start with no fallback to normal capture audio, (2) a mid-take route/engine failure marks the take failed, which blocks Photos save of the processed video, (3) no AVAudioSession interruption / engine configuration-change handling, (4) HFP 16 kHz-class quality because the Bluetooth high-quality-recording option is never requested on the recorder path, (5) file IO + JSON encode inside the audio tap callback, (6) zero automated coverage for the recorder state machine, (7) no AirPods stem-press (Camera Control) remote capture.

## 1. Code path map [CONFIRMED]
- `ShotGuide/AirPodsTrackRecorder.swift` (808 lines): start (`startIfAvailable` L164), pause L321, resume L336, finish L361, engine config L401, tap write L477, route observer L571/583, session restore L639, probe L757.
- Controller glue `ShotGuide/CameraCaptureController.swift`: `prepareAirPodsRecording` L8520, `finishAirPodsRecording` L8587, ownership L8509, route-change widget refresh L1173-1195, pause/resume L6116/6121, save/render L10313, start call L8786.
- Capture service ownership: `CameraCaptureService.swift` L1514 (`configureHorizonAudioSession`), L2582 `setExternalAudioSessionManaged`, L7424 (HQ flag), L7568 `refreshMicrophoneDirection` (prefers external BT via setPreferredInput), L296 route observer. Same ownership shim in `MultiCamCaptureService.swift` L1777 and `ShotGuideCameraKit/.../DualAspectCaptureRuntime.swift` L659.
- Pure logic: `Packages/CameraContracts/.../AudioRoutingPolicy.swift`, `AirPodsAudioJournal.swift`; muxing: `Packages/CameraQualityKit/.../AirPodsMovieAudio.swift`; deferred: `ShotGuide/DeferredCaptureProcessing.swift` L1265-1360.

## 2. API verification against SDK headers [CONFIRMED]
| API used | Result |
|---|---|
| `.multiRoute` + `.dualRoute` mode, option `.allowBluetoothHFP` | Exists; Mode.dualRoute is iOS 26.2+, requires multiRoute + allowBluetoothHFP (AVAudioSessionTypes.h:205-215). Code gates with `#available(iOS 26.2, *)`. OK. Deployment target iOS 26.0 so iOS 26.0/26.1 devices always take the HFP-only fallback (by design). |
| `AVAudioSession.Port.bluetoothHFP/.bluetoothLE`, `setPreferredInput`, `availableInputs`, `routeChangeNotification` | Standard; correct use. |
| `AVAudioApplication.shared.recordPermission` | iOS 17+; OK. (Permission is requested through `AVCaptureDevice.requestAccess(.audio)`, the recorder checks AVAudioApplication - consistent in practice [UNVERIFIED that the two are always in sync right after the prompt].) |
| `AVCaptureSession.configuresApplicationAudioSessionForBluetoothHighQualityRecording` | Exists iOS 26.0 (AVCaptureSession.h:569), default false, "no effect when usesApplicationAudioSession is false". Used at CameraCaptureService L7424/2589. OK. |
| `AVAudioSessionPortDescription.bluetoothMicrophoneExtension.highQualityRecording/farFieldCapture` | Exists iOS 26.0, guarded `#available(iOS 26.0, *)` (probe L774). OK. |
| `AVAudioSession.CategoryOptions.bluetoothHighQualityRecording` (1<<19, iOS 26) and `.farFieldInput` (1<<18, iOS 26.2) | Exist in SDK but are NOT used anywhere in the app (grep) - see finding H3. |
| `kAudioOutputUnitProperty_ChannelMap` on inputNode.audioUnit | Valid AudioToolbox property; code reads it back (good). Whether the channel map + tap-format-with-fewer-channels-than-the-node is robust across AirPods models is [UNVERIFIED]; the one device PASS (iPhone 18) suggests it works there. |

No nonexistent-API misuse found.

## 3. Findings

### CRITICAL
None found by code reading alone. (Cannot be ruled out on device: see section 6.)

### HIGH

**H1. A recorder failure aborts the recording; no fallback to ordinary capture audio** [INFERRED from code]
- `CameraCaptureController.swift:8581-8584` (`catch { setAirPodsSessionOwnership(false); throw error }`) called from L8786 inside the start `do/catch` (L8940-8960: discard + failure state).
- `startIfAvailable` throws when both dualRoute and HFP fallback fail (L286-299), when channel-map readback mismatches (L439-442), `AVAudioFile` creation fails, or permission is "denied" after discovery. Any AirPods model whose channel layout differs (e.g. channel metadata nil - already hit once in AIR18T1004, temp.md:504) turns "AirPods connected" into "cannot record at all".
- Why it matters (paid product, CRITFL1005): connecting AirPods must never cost the user the recording. Rule says explicit unsupported reasons are fine, silent loss is not - but here the loss is total.
- Minimal fix: in `prepareAirPodsRecording` catch non-permission errors, record `airpods_recording_unavailable reason=<error>`, set `airPodsRecordingStatus` to a visible message ("AirPods mic unavailable, using system microphone"), restore session ownership and `return false` so the normal capture path runs. Keep `permissionDenied` as a real error.
- Verify on 11 Pro: connect AirPods, force failure (e.g. connect AirPods then start with Bluetooth mic in use by a phone call / or a debug flag that throws), confirm video records with audio and the status banner explains why.

**H2. Mid-take failure blocks saving; originals saved silent in one branch** [INFERRED]
- `AirPodsTrackRecorder.swift:609-615` (no input left after disconnect) and L629-633 (engine reconfigure failed) set `take.failure`. Then `CameraCaptureController.swift:10314` throws `CaptureError.saveFailed(failure)`, and `DeferredCaptureProcessing.swift:1322` throws `ProcessingError.permanent` (job gets `blockedReason`, L2925). So a transient route glitch makes the processed clip non-deliverable to Photos (raw file stays in app storage).
- Contrast `DeferredCaptureProcessing.swift:1265-1270`: for the original-save branch, `plan.take.failure == nil` is required to attach audio, otherwise the raw movie (which per A18MIC1005 comment can have no audio track in dualRoute) is saved silently with no audio and no notice - the two branches disagree.
- Why it matters: worst case is the user loses either the whole Photos copy or the audio without being told.
- Minimal fix: treat take failure as partial: render whatever segments have `frameCount > 0` (AirPodsMovieAudio already handles per-segment, gap = silence), mark `take.failure` as a warning field (`degraded`) and surface a visible status/diagnostic `airpods_audio_degraded`. Only throw when zero frames exist. Make both branches use the same rule.
- Verify: 11 Pro + AirPods, start recording, put AirPods in case mid-take (and variant: toggle Bluetooth off), stop, check Photos copy has video + audio for the surviving span and the app shows a notice.

**H3. Bluetooth high-quality recording / LE-audio quality never requested on the recorder path** [CONFIRMED in code, effect UNVERIFIED on device]
- Recorder uses `setCategory(.playAndRecord, mode: .videoRecording, options: [.allowBluetoothHFP])` (L202-204, L271) and multiRoute/dualRoute with only `.allowBluetoothHFP` (L252). The SDK header says `bluetoothHighQualityRecording` "is currently compatible only with mode Default" and can be combined with allowBluetoothHFP as fallback (AVAudioSessionTypes.h:616-629).
- The capture path flips `configuresApplicationAudioSessionForBluetoothHighQualityRecording = !AirPodsTrackRecorder.isActive` (CameraCaptureService L7424) so the HQ opt-in is deliberately turned off exactly when the dedicated AirPods recorder runs, and it has no effect when the app owns the audio session (header). Net: AirPods recordings are likely HFP (8/16 kHz class) on AirPods that support full-bandwidth capture. Hardware format sampleRate is read from the node (L409), so the files will be whatever the route gives; the one device log says 48 kHz CAF on iPhone 18 in dualRoute (temp.md:505) - [UNVERIFIED] whether that is real 48 kHz content or upsampled HFP.
- Minimal fix (needs device A/B): in the non-dualRoute fallback use `.default` mode with `[.allowBluetoothHFP, .bluetoothHighQualityRecording]` and log `highQualityRecording.isEnabled` from the probe; keep videoRecording fallback if activation fails. Also query `farFieldCapture` support and log it (no behavior change).
- Verify: record 10 s speech with AirPods Pro (2nd gen+ / 3), check `airpods_route_probe` fields `hq_recording=supported/enabled` and spectrum of the CAF (energy above 4 kHz means wideband).

**H4. No audio-session interruption or engine configuration-change handling** [CONFIRMED by grep]
- Neither `AVAudioSession.interruptionNotification`, `AVAudioEngineConfigurationChange`, `mediaServicesWereReset`, nor `prefersNoInterruptionsFromSystemAlerts` appears in ShotGuide/ or packages (only `AVCaptureSession.wasInterruptedNotification` for the video session). The recorder only listens to `routeChangeNotification` (L571).
- Phone call / Siri / alarm / another app grabbing the mic stops the AVAudioEngine; the take stays "active", video continues, no frames written, no status. At stop `finish()` only fails when zero frames exist in total (L387-393), so a take silent after the first seconds is saved as success with a short audio track. Header explicitly recommends `setPrefersNoInterruptionsFromSystemAlerts` for HQ Bluetooth recording (AVAudioSessionTypes.h:632-634).
- Minimal fix: observe interruption begin/end and `AVAudioEngine.configurationChangeNotification`; on begin write a `discontinuity` marker + status, on end restart engine via `configureEngine`; on media services reset treat as failure H2-style (partial). Call `setPrefersNoInterruptionsFromSystemAlerts(true)` for the take, restore after.
- Verify: during an AirPods take call the phone from another phone, decline after 5 s; also trigger Siri; stop; check audio length vs video and diagnostics.

### MEDIUM

**M1. Route-change handler restarts the engine on every route notification, unfiltered** [CONFIRMED code, loop risk INFERRED]
- `handleRouteChange` (L583-635) ignores `AVAudioSessionRouteChangeReasonKey`; any `categoryChange`, `override`, `routeConfigurationChange` triggers `stopEngineAndCloseSegments()` + new segment/new engine. The capture service already learned this lesson (VIDLOG1015, CameraCaptureService L299-303 filters to newDeviceAvailable/oldDeviceUnavailable because own setters feed back). Starting a new engine can itself emit config/route notifications -> repeated segments (many tiny CAFs, `discontinuity: audioRouteChanged`).
- Fix: only rebuild when the active input set changed (compare UIDs / port types of `currentRoute.inputs` against current mapped channels) or reason is `newDeviceAvailable/oldDeviceUnavailable`. 
- Verify: log segment count per 60 s take with stable AirPods; expect 1 segment per role.

**M2. Heavy work on the audio tap thread and on the main actor** [CONFIRMED]
- Tap callback `write` (L477-520) holds `writeLock`, allocates an `AVAudioPCMBuffer` per buffer per role, writes the file, and every ~1 s calls `persistJournal` which JSON-encodes (pretty-printed, sorted) the whole take and does atomic file replace (L507, L667-688). The same lock guards `take` accessed from main (pause/finish/route change).
- `startIfAvailable`, `pause`, `resume`, `finish` are `@MainActor` and perform `setCategory`, `setActive`, `AVAudioEngine.start()`, `AVAudioFile` creation (L164-318, L401-475). engineering-rules section 4 forbids main-actor session config/file IO for AVCaptureSession; same spirit for Bluetooth `setActive(true)` which can block for hundreds of ms while HFP negotiates, hurting start latency on A13.
- Fix: move journal writes to a serial utility queue (coalesce, <=1 per 2 s), reuse one buffer, move start/finish to a dedicated actor. 
- Verify: Instruments / `log_host_seconds` delta from `recording_start_requested` to `recording_start_committed` with AirPods vs without on the 11 Pro; check dropped video frames during a 2-minute take.

**M3. Audio/video sync has no latency compensation and is not measured on device** [INFERRED / UNVERIFIED]
- Audio origin = `AVAudioTime.hostTime` of the first buffer (L480, L504); video origin = movie `startPTS` converted through `session.synchronizationClock` (CameraCaptureService L2609, L3057). Bluetooth input latency (HFP typically 100-250 ms, LE Audio similar) is not read (`inputLatency`/`ioBufferDuration` never referenced) and no compensation is applied in `AirPodsMovieAudio.render`. Whether `AVAudioTime.hostTime` already accounts for device input latency is [UNVERIFIED]. Unit tests only cover synthetic offsets (AirPodsMovieAudioTests) and the iPhone-18 AIR18T1004 run measured presence, not lip-sync.
- Also `render` throws when `videoHostStartSeconds == nil` (AirPodsMovieAudio L52): no anchor -> whole audio refused (controller shows "video clock verification pending" but save fails, see H2).
- Fix: record `session.inputLatency` + `route` at take start into the journal, add a per-route offset applied in render, calibrate with a clap test; make missing-anchor fall back to a best-effort anchor (first video sample host time) with a warning instead of refusing.
- Verify: clap in front of camera with AirPods in, 30 s take on 11 Pro; measure clap-peak vs flash/impact frame offset; repeat after pause/resume and after a disconnect/reconnect.

**M4. Silent-audio guards rely on "any frame" only** [CONFIRMED code]
- `finish()` success = any segment with frames>0 (L387). No level check (all-zero buffers from a muted/stolen BT mic pass), no gap accounting vs video duration. Fix: compute written duration/coverage in journal and RMS floor; surface "AirPods audio covers 41% of the clip".

**M5. `hasBluetoothMicrophone` / discovery can still miss connected AirPods** [CONFIRMED by test.md:1202]
- `shouldDiscoverBluetoothMicrophone` (L143-160) uses availableInputs, activeInputs, or a connected BT output. A reviewer already noted the case where AirPods are hidden in both input and output under the active capture category (test.md:1202). Result is `airpods_recording_unavailable` even though AirPods are on the ears. Fix idea: also accept `AVAudioSession.sharedInstance().currentRoute` after a temporary `.playAndRecord + allowBluetoothHFP` probe only when the widget shows AirPods; or use `AVAudioRoutingArbiter`-free approach: observe `AVAudioSession.routeChangeNotification` `newDeviceAvailable` history. Verify with the exact scenario: AirPods connected but nothing playing, app freshly launched.

### LOW
- **L1. Camera Control / stem-press remote capture not implemented** [CONFIRMED absent]: no `AVCaptureEventInteraction` anywhere. SDK: `AVCaptureEventInteraction` iOS 17.2, `AVCaptureEvent.playSound/shouldPlaySound` iOS 26, "AirPods Camera Control ... not available in the European Union" (AVCaptureEvent.h:63-78). If "remote shutter with AirPods stem press" is a selling point, adding `AVCaptureEventInteraction` to the camera view and starting/stopping recording from `.ended` events is the path; needs a play-sound decision. Exact phases/behaviour on real AirPods [UNVERIFIED].
- **L2. Probe/diagnostics leak risk handled** (productName() strips owner name) - good; but `AirPodsTrackRecorder.swift:772` logs `channelName` raw for non-product names (intended for AIRSID2901) - confirm it cannot contain the owner's name. [INFERRED]
- **L3. Status strings are Korean/English mixed hard-coded** (L39-47, L308, L595 etc.), not routed through Localizable.xcstrings - minor for a paid app shipping in several languages.
- **L4. Recording uses video-mode `videoRecording` + `.defaultToSpeaker` in horizon session** (CameraCaptureService L1535) and A2DP->HFP switch degrades the user's playback while recording; expected but should be documented in-app. 
- **L5. `pause()` stops the engine entirely** (L324-326): resume re-negotiates route (possible click/latency); acceptable but each pause creates new segment and relies on pauseIntervals timing with start==end then fixed at resume (L329-352) - if app is killed during pause the interval stays zero-length (journal recovery). [INFERRED]

## 4. Log evidence summary [CONFIRMED]
Files: `PRVNO1015A/camera-r6.jsonl` (30,572 lines, iPhone12,3) and `PRVNO1015A/iphone18/camera18.jsonl` (31,263 lines, iPhone19,7).
- `airpods_recording_prepare`: 9 (r6: 7 video + 2 dualCapture), 2 (iPhone 18, video). Always `available_input_types=MicrophoneBuiltIn`, `active_input_types=MicrophoneBuiltIn`, category PlayAndRecord, audio_mode Default (r6: also empty) or VideoRecording (18).
- `airpods_recording_unavailable`: 9 + 2, every one reason=`no_bluetooth_route_evidence`. 0 other reasons, 0 `airpods_recording_selected`, 0 `airpods_route_probe`, 0 `airpods_audio_finish_failed`.
- `video_microphone_direction_applied` always `external=false`. Conclusion: these logs show the negative-discovery path working (capture audio left unchanged, as RECICL1005 intends), and say nothing about the positive path.
- No sign in these logs of AirPods on the 11 Pro at all; a physical test is mandatory.

## 5. Test coverage
Exists:
- `AudioRoutingPolicyTests` (8), `BluetoothInputDiscoveryPolicyTests` (3), `MicrophoneRouteRefreshGateTests` (5): pure policy.
- `AirPodsMovieAudioTests` (7): synthetic render, pauses, offset, slow-motion scale, staged plan, rejection cases.
- `ShotGuideTests/EnhancedMicrophoneRecorderTests.swift`: `testAIR18T1004ConnectedAirPodsWritesPlayableAudio` (L256) is skipped unless env `SHOTGUIDE_TEST_CONNECTED_AIRPODS=1` and a physical device; plus clock alignment tests for the separate enhanced-mic recorder.
Gaps (no tests at all):
1. `AirPodsTrackRecorder` state machine (start fallback ordering, pause/resume, route change, restore session) - no protocol seam/AVAudioSession abstraction.
2. Interruption / configuration change / media reset (feature absent).
3. take.failure handling end-to-end (controller L10314, deferred L1322 vs L1265 mismatch).
4. Sample-rate mismatch (16 kHz HFP vs 48 kHz built-in in one dualRoute take), mono/stereo channel maps with nil `port.channels`.
5. Mid-take disconnect / reconnect flows; journal recovery after crash (`airpods-audio-take.json` partial).
6. No measured A/V sync tolerance on a real device.
7. iPhone 11 Pro AirPods run: none recorded.

## 6. Owner manual verification checklist (iPhone 11 Pro, then iPhone 18 Pro Max)
Preconditions: AirPods paired and in ears, microphone permission granted, Release or debug build with diagnostics. Copy `camera-latest.jsonl` after each step (docs/engineering-rules.md section 8).
1. Connect AirPods, open app, Video mode, tap record 15 s speaking, stop. Expect `airpods_recording_selected` (audio_route dualRoute on iOS 26.2+, else bluetoothOnly), `airpods_route_probe` with hq_recording values. Photos copy: play, confirm voice audible on both tracks (iPhone, AirPods). 
2. Same but AirPods connected only as headphones, nothing playing, app cold-launched (M5 scenario).
3. Clap-sync test (M3): record with video of a clap, compare offset.
4. Mid-take disconnect: put AirPods in case at 5 s, stop at 12 s. Expect clip saved with audio for the whole span (iPhone mic after disconnect) and visible notice (tests H2).
5. Interruption: phone call decline / Siri during take (H4).
6. Pause/resume x3 in a take.
7. AirPods disconnect before pressing record, then reconnect during preview: widget updates, next take uses AirPods.
8. Failure path (H1): AirPods connected + Bluetooth mic held by another app (FaceTime), start recording: recording should still start with built-in mic and a message.
9. Quality (H3): spectrogram of the CAF/mov audio track for energy above 4 kHz.
10. Optional (L1): stem-press while camera open (US region; not EU).
Do not mark passed from build/install alone.

## 7. UNVERIFIED list
- Whether `AVAudioTime.hostTime` includes Bluetooth input latency.
- Whether HQ BT recording applies when the app, not AVCaptureSession, owns the session (header says no effect for capture-session flag when usesApplicationAudioSession is false).
- Behavior of channel-map tap format (fewer channels than node) across AirPods generations and LE Audio firmware.
- Exact behavior of iOS 27 beta AirPods (Pro 3 etc.) multiRoute: all knowledge here is from headers and the repo's own iPhone 18 run.
- AirPods Camera Control stem-press event semantics beyond the header text.
