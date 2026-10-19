# Review: AirPods WAV export (commit e2189be) — read-only

Files read: AirPodsMovieAudio.swift (whole), DeferredCaptureProcessing.swift (enqueue, attachAirPodsAudio, saveFinalTargets, exportAirPodsWAV, stageURL, photoLibraryFilename, loadJob, deleteQueueJob, call sites ~669/676/857/860), CameraCaptureController.swift:11181 (photoLibraryOriginalFilename), DeferredCaptureJournalStore.swift (applyFileProtection, readJob/rebase), Info.plist diff.
Nothing was built or run. Line numbers are in the working tree (HEAD = e2189be + uncommitted CameraCaptureService change, which I did not touch).

## 1) Confirmed defects (ranked)

1. CONFIRMED - WAV does not carry the dual/PiP `outputStartOffset`, but the movie it must match does.
   DeferredCaptureProcessing.swift:1352-1361 computes `offset` (correctedPiPCommonStartOffsetSeconds / correctedVideoOffsetsFromCommonStart) and passes it to `AirPodsMovieAudio.render`. `renderAirPodsWAV` hardcodes `outputStartOffset: 0` (AirPodsMovieAudio.swift, the `insertAligned(... outputStartOffset: 0 ...)` call). The WAV is therefore timed against `videoHostStartSeconds` while the saved movie's audio is shifted by the offset. Scenario: dual/PiP take with video.1 offset of e.g. 80 ms -> WAV and the movie's embedded AirPods track differ by that amount; the WAV is "aligned to the first video frame" only for target 0 with zero offset. Magnitude depends on real offsets (not measured here).

2. CONFIRMED - File name does not match what the user sees, and is not "named like the saved movie".
   exportAirPodsWAV derives the name from `photoLibraryFilename(for: video)` where `video` is the staged file `.../DeferredOutputs/<key>.airpods.mov` (stageURL, :2730). Result: `ShotGuide-<10-byte SHA256 of container path>-<key>.airpods.wav`, e.g. `ShotGuide-ab12...-video.0.airpods.wav`. That is an internal Photos-dedup name (CameraCaptureController.swift:11181). In Photos the user sees IMG_xxxx / the asset date; the hash/key never appear there, so nothing in Files maps to a specific video. The commit message claim "named like the saved movie" is not true for the user's view. Also the Files folder is the only link; no timestamp/capturedAt is in the name.

3. CONFIRMED - Name is path-hash based, so a container relocation after app update/reinstall (the code itself documents this at :2927-2937, "iOS may relocate the data container") changes the hash. A job retried/resumed after relocation misses `fileExists(destination)` and writes a second WAV for the same take (duplicate). Same-container retries are idempotent (same path -> same name -> early return at the `guard !fileExists`).

4. CONFIRMED (low) - Cancellation is swallowed. `renderAirPodsWAV` awaits `Task.sleep` (throws CancellationError) and the AVAsset loads are cancellable; `exportAirPodsWAV` catches everything (`catch` -> log only), then `saveFinalTargets` returns normally. A cancelled/suspended job still proceeds to `priorityCompleted/idleCompleted = true` (:677-686, :860-866) and the WAV is never retried; the staged CAF is later discarded with the job. Result: silent permanent WAV loss on cancellation. (Never fails the video: OK per rules; but the loss is only a diagnostics line `airpods_wav_failed`, with CancellationError logged as a failure.)

## 2) Suspected issues

A. SUSPECTED - Leading silence may be lost. Writer uses `startSession(atSourceTime: .zero)` with `.wav`; WAV has no timestamps. If AirPods samples start after the video's first frame, `insertAligned` places them at `outputStart > 0` leaving an empty edit at the head of the composition. Whether `AVAssetReaderAudioMixOutput` emits zero-filled samples for the gap (WAV stays aligned) or starts at the first real sample (WAV shifted early) is not verifiable from code; needs an on-device/host test with a late-start track. Same for mid-take pause gaps and an early end (WAV shorter than the video). The commit message itself says WAV sync is unverified.

B. SUSPECTED - Multiple targets: only `targets.first` is exported (:1383-1385). In priority vs. idle paths `saveFinalTargets` can run for different "first" targets (priority stage targets, later PiP/HUD composition targets at :860), producing two WAVs with different hash names for one take; for dual-sensor takes only sensor 0 is exported, with no indication to the user. Needs a run with dual/PiP to confirm.

C. SUSPECTED - Sample rate: `airPods.segments.first?.sampleRate ?? 48_000` is not validated (insertAligned skips non-finite/<=0 rates, this does not). A first segment with rate 0/NaN gives `AVSampleRateKey` invalid -> WAV fails (logged, video unaffected). A mid-take route change to another rate is resampled to the first rate (fine, just not measured). Mono is forced (`AVNumberOfChannelsKey: 1`): a stereo AirPods input would be downmixed; AirPods mic is normally mono so low risk.

D. SUSPECTED - Disk full: moveItem/write failure is caught and logged; scratch `.UUID.wav` is removed by `defer`, so no partial file. But a failure mode exists where `writer.finishWriting` fails leaving nothing and no user-facing indication (no retry, no message). Also scratch lives in the shared Files-visible folder (hidden dot-name; a crash mid-write leaves an orphan `.UUID.wav` that is never cleaned because only the current scratch is deleted).

E. SUSPECTED - Files exposure: `UIFileSharingEnabled` exposes all of Documents. I found no other `documentDirectory` use in the sources I grepped (grep with --include failed in this shell; the check was incomplete, see section 3). If anything else lives in Documents it becomes user-visible/deletable. Users can delete the WAV in Files; app never reads it back, so no data-loss risk to app state. The user-visible folder name is the English "AirPods Audio" (OK for English-text rule).

F. SUSPECTED (low) - File protection: the WAV and folder get the default class; the project applies `completeUntilFirstUserAuthentication` explicitly to originals (DeferredCaptureJournalStore.swift:570). Default for app-container files is normally the same class, but this is not set or verified for the WAV.

G. SUSPECTED (low) - Redundant work: when the movie rendering already exists, the WAV re-reads CAF files and decodes the `.airpods.mov` just for `duration`; cost not measured (no performance claim made).

## Verified OK
- insertAligned refactor is behavior-preserving: old inline stop term was `span.sourceHostStartTime + duration.seconds / durationMultiplier + outputStartOffset - span.outputStartTime`; new passes `sourceSeconds: duration.seconds / durationMultiplier` from `render`, identical. Loop body, `inserted` handling, scaleTimeRange afterward unchanged.
- Resume after restart: `plan.staged(in: job.directory)` runs in `enqueue` (:190), so CAFs are copied into `<job>/microphone-inputs` and the journal stores them; relocation rebasing rewrites journal paths. The WAV export runs before the job is marked completed and before `deleteQueueJob` can remove the directory (deleteQueueJob refuses active jobs). I found no code that deletes the AirPods CAFs before the WAV export (grep for delete/purge on microphone-inputs: none).
- WAV failure cannot fail the video: all errors are caught in exportAirPodsWAV (aside from cancellation behavior in #4); scratch file removed by `defer`; atomic move from hidden scratch to final name.
- Slow motion / time lapse excluded, matching `durationMultiplier` limitation.

## 3) Not read
- AudioTimelinePolicy / AudioPauseInterval implementation (pause math assumed correct).
- AirPodsTrackRecorder.swift (how CAF segments, hostStartSeconds, discontinuities are produced) and `finishAirPodsRecording`.
- Whether `videoHostStartSeconds` truly equals the first video frame host time.
- Full grep for other Documents users (my `--include` grep errored in zsh), entitlements/data-protection settings, and the uncommitted CameraCaptureService change.
- Tests (no WAV test exists in the commit; none was run).
