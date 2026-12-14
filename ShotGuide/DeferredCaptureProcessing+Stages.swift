@preconcurrency import AVFoundation
import CameraContracts
import CameraCore
import CameraMediaProcessing
import CameraQualityCore
import CameraQualityRender
import DeviceHealthKit
import Darwin
import Metal
import CoreGraphics
import Foundation
import LUTKit
import Photos
import UIKit

// REFSPLIT2-1112: members of DeferredCaptureProcessing, moved out of DeferredCaptureProcessing.swift unchanged.

extension DeferredCaptureProcessing {
    func saveOriginalAssets(_ initialJob: DeferredCaptureJob) async throws -> DeferredCaptureJob {
        var job = initialJob
        try Task.checkCancellation()
        for url in job.originalVideoURLs where fileManager.fileExists(atPath: url.path) {
            try applyFileProtection(to: url)
        }
        guard job.storagePolicy == .originalAndProcessed else {
            try writeJournal(job)
            return job
        }
        // A18MIC1005: dualRoute can suspend AVCapture directional audio while
        // AVAudioEngine captures the chosen AirPods/iPhone tracks independently.
        // Retain the raw movies; restore only missing audio in the Photos copy.
        var sources = job.originalVideoURLs
        var originalIdentities: [String: URL] = [:]
        if let plan = job.airPodsAudioPlan, plan.take.failure == nil {
            for (index, raw) in job.originalVideoURLs.enumerated() {
                try Task.checkCancellation()
                guard try await AVURLAsset(url: raw).loadTracks(withMediaType: .audio).isEmpty else { continue }
                let key = "original.\(index).independent-audio"
                let destination = stageURL(job: job, key: key, fileExtension: "mov")
                let prepared: URL
                let reusable = try await reusableVideoOutput(job: job, key: key, expectedURL: destination)
                if let reusable,
                   !(try await AVURLAsset(url: reusable.url).loadTracks(withMediaType: .audio).isEmpty) {
                    job = reusable.job
                    prepared = reusable.url
                } else {
                    // A video-only checkpoint is not a completed audio recovery.
                    // Remove this derived stage so copyGenerated can publish the
                    // replacement; the raw movie and Photos identity stay intact.
                    job.completedOutputs.removeValue(forKey: key)
                    if fileManager.fileExists(atPath: destination.path) {
                        try fileManager.removeItem(at: destination)
                    }
                    try writeJournal(job)
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let rendered = try await AirPodsMovieAudio.render(source: raw,
                        destination: scratch.appendingPathComponent("microphones.mov"), plan: plan)
                    let saved = try checkpointGeneratedStage(rendered, key: key,
                                                             expectedURL: destination, job: job)
                    job = saved.job
                    prepared = saved.url
                }
                sources[index] = prepared
                originalIdentities[prepared.path] = raw
                CameraDiagnostics.shared.record("original_independent_audio_attached", fields: [
                    "sensor_index": String(index), "video_reencoded": "false", "raw_source_preserved": "true",
                    "sources": plan.take.tracks.map { $0.role.rawValue }.joined(separator: ",")
                ])
            }
        }
        let updates = try await saveArtifacts(
            sources,
            kind: .video,
            job: job,
            originalIdentities: originalIdentities,
            naming: .original
        )
        // REVIEW1130 S5: merged into the journal as it is after the save, not the snapshot from before it.
        return try checkpointPhotoSave(updates, into: job)
    }

    func attachAirPodsAudio(_ targets: [VideoTarget], job initial: DeferredCaptureJob)
        async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        guard let plan = initial.airPodsAudioPlan else { return (initial, targets) }
        if let failure = plan.take.failure {
            // AIRDROP1018A: a failed independent AirPods recording (for example no frames while the
            // Bluetooth route re-negotiated) must not turn a good video into an error. The movie
            // keeps its own captured audio; only the extra AirPods version is skipped.
            CameraDiagnostics.shared.record("airpods_audio_skipped", fields: ["reason": failure])
            return (initial, targets)
        }
        var job = initial
        var outputs: [VideoTarget] = []
        for target in targets {
            try Task.checkCancellation()
            let key = target.key + ".airpods"
            let destination = stageURL(job: job, key: key, fileExtension: "mov")
            if target.url == destination {
                outputs.append(target)
                continue
            }
            if let reusable = try await reusableVideoOutput(job: job, key: key, expectedURL: destination) {
                job = reusable.job
                outputs.append(VideoTarget(key: target.key, url: destination))
                continue
            }
            var offset = 0.0
            if target.key.contains("pip") {
                offset = job.correctedPiPCommonStartOffsetSeconds ?? 0
            } else if let offsets = job.correctedVideoOffsetsFromCommonStart {
                let index = target.key.hasPrefix("video.1") ? 1 : 0
                if offsets.indices.contains(index) { offset = offsets[index] }
            }
            var multiplier = 1.0
            if job.slowMotion, !job.timeLapse, let original = job.originalVideoURLs.first {
                let sourceAsset = AVURLAsset(url: original)
                if let video = try await sourceAsset.loadTracks(withMediaType: .video).first {
                    let fps = Double(try await video.load(.nominalFrameRate))
                    multiplier = max((fps > 0 ? fps : 120) / 30, 2)
                }
            }
            let scratch = try makeScratchDirectory(job: job, label: key)
            defer { try? fileManager.removeItem(at: scratch) }
            let rendered = try await AirPodsMovieAudio.render(source: target.url,
                destination: scratch.appendingPathComponent("microphones.mov"), plan: plan, outputStartOffset: offset, durationMultiplier: multiplier)
            let saved = try checkpointGeneratedStage(rendered, key: key, expectedURL: destination, job: job)
            job = saved.job
            outputs.append(VideoTarget(key: target.key, url: destination))
        }
        return (job, outputs)
    }

    func saveFinalTargets(
        _ targets: [VideoTarget],
        job initialJob: DeferredCaptureJob,
        gradedSides: Bool = false
    ) async throws -> DeferredCaptureJob {
        var job = initialJob
        for (index, target) in targets.enumerated() {
            try Task.checkCancellation()
            let updates = try await saveArtifacts([target.url], kind: .video, job: job,
                                                  naming: gradedSides ? .gradedSide(index: index) : .processed(index: index))
            // REVIEW1130 S5: merged into the journal as it is after the save, not the snapshot from before it.
            job = try checkpointPhotoSave(updates, into: job) { $0.completedOutputs["\(target.key).final"] = target.url }
        }
        // AIRWAV1019: with AirPods, also keep the AirPods microphone as its own WAV in the
        // Files app, named like the saved movie. A WAV failure never fails the video.
        // Single-sensor takes only: dual/PiP takes carry corrected start offsets that the WAV
        // does not apply, so it would drift from the movie's embedded AirPods audio.
        if let plan = job.airPodsAudioPlan, plan.take.failure == nil,
           !job.slowMotion, !job.timeLapse, targets.count == 1, let first = targets.first,
           job.correctedPiPCommonStartOffsetSeconds == nil, job.correctedVideoOffsetsFromCommonStart == nil {
            await exportAirPodsWAV(video: first.url, plan: plan,
                                   capturedAt: stableCreationDate(for: first.url, job: job))
        }
        return job
    }

    private func exportAirPodsWAV(video: URL, plan: AirPodsMovieAudioPlan, capturedAt: Date) async {
        do {
            let documents = try fileManager.url(for: .documentDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true)
            let folder = documents.appendingPathComponent("AirPods Audio", isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            // AIRWAV1019: a readable name from the take's capture time. Photos shows the movie
            // with its date and time, and the internal Photos filename (ShotGuide-<hash>-...) is
            // not visible to the user. The same capture time gives the same name on a retry.
            let stamp = Self.airPodsWAVStampFormatter.string(from: capturedAt)
            let destination = folder.appendingPathComponent("BOKKI-\(stamp).wav")
            guard !fileManager.fileExists(atPath: destination.path) else { return }
            let scratch = folder.appendingPathComponent(".\(UUID().uuidString).wav")
            defer { try? fileManager.removeItem(at: scratch) }
            _ = try await AirPodsMovieAudio.renderAirPodsWAV(video: video, destination: scratch, plan: plan)
            try fileManager.moveItem(at: scratch, to: destination)
            CameraDiagnostics.shared.record("airpods_wav_saved", fields: [
                "filename": destination.lastPathComponent
            ])
        } catch is CancellationError {
            // Leave the WAV for the next run of this job; the AirPods tracks are still staged.
            CameraDiagnostics.shared.record("airpods_wav_cancelled")
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "airpods_wav_failed")
        }
    }

    func saveLegacyDerivedAssets(_ initialJob: DeferredCaptureJob) async throws -> DeferredCaptureJob {
        var job = initialJob
        guard let legacyState = job.legacyState else { return job }
        for (index, url) in legacyState.derivedVideoURLs.enumerated() {
            try Task.checkCancellation()
            job = try await saveInputStage(
                url,
                key: "legacy.video.\(index)",
                kind: .video,
                job: job
            )
        }
        for (index, url) in legacyState.derivedAudioURLs.enumerated() {
            try Task.checkCancellation()
            job = try await saveInputStage(
                url,
                key: "legacy.audio.\(index)",
                kind: .audio,
                job: job
            )
        }
        job.legacyState = nil
        try writeJournal(job)
        return job
    }

    func processAudio(_ initialJob: DeferredCaptureJob) async throws -> DeferredCaptureJob {
        guard let plan = initialJob.audioPlan else { return initialJob }
        var job = initialJob
        let fileLines = [
            CameraCaptureController.photoLibraryOriginalFilename(
                for: plan.baseManifest.backVideoURL
            ),
            CameraCaptureController.photoLibraryOriginalFilename(
                for: plan.baseManifest.frontVideoURL
            )
        ]

        for (routeID, url) in plan.exportedWAVURLs.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            job = try checkpointInputStage(
                url,
                key: "audio.wav.\(safeComponent(routeID))",
                kind: .audio,
                job: job
            )
        }

        for source in plan.unusedRouteSources.sorted(by: { $0.routeID < $1.routeID }) {
            let key = "audio.companion.\(safeComponent(source.routeID))"
            let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
            if let reusable = try await reusableVideoOutput(
                job: job,
                key: key,
                expectedURL: expectedURL
            ) {
                job = reusable.job
                continue
            }
            try checkIdleResources()
            let scratch = try makeScratchDirectory(job: job, label: key)
            defer { try? fileManager.removeItem(at: scratch) }
            let wavCopy = try copyInput(
                source.sourceURL,
                to: scratch.appendingPathComponent("microphone.wav")
            )
            let position = plan.baseManifest.audioStems.first {
                $0.routeID == source.routeID
            }?.sourcePosition
            let microphoneName: String = switch position {
            case "front": "Front Microphone"
            case "back": "Back Microphone"
            case "bottom": "Bottom Microphone"
            default: "Microphone (\(source.routeID))"
            }
            let result = try await audioProcessor.process(
                wavURL: wavCopy,
                displayLines: fileLines + ["Microphone: \(microphoneName)"],
                metadataSnapshot: job.metadataSnapshot?.addingMediaFields([
                    "outputRole": "unusedAudioCompanion",
                    "audioRouteID": source.routeID
                ])
            )
            try Task.checkCancellation()
            let saved = try checkpointGeneratedStage(
                result.movieURL,
                key: key,
                expectedURL: expectedURL,
                job: job
            )
            job = saved.job
        }

        guard !plan.deliveredRouteIDs.isEmpty else { return job }
        let expectedRoutes = Set(plan.deliveredRouteIDs)
        let actualRoutes = Set(plan.finalMixSources.map(\.routeID))
        guard expectedRoutes == actualRoutes, !plan.finalMixSources.isEmpty else {
            throw ProcessingError.permanent("final mix audio sources do not match the recorded routes")
        }
        let finalKey = "audio.finalMix"
        let finalExpectedURL = stageURL(job: job, key: finalKey, fileExtension: "mov")
        if job.finalMixHostStartSeconds == nil {
            job.finalMixHostStartSeconds = plan.baseManifest.commonStartSeconds
                + (try await audioProcessor.finalMixCommonOriginSeconds(sources: plan.finalMixSources))
            try writeJournal(job)
        }
        if let reusable = try await reusableVideoOutput(
            job: job,
            key: finalKey,
            expectedURL: finalExpectedURL
        ) {
            return reusable.job
        }
        try checkIdleResources()
        let finalMix = try await audioProcessor.processFinalMixWithReport(
            sources: plan.finalMixSources,
            outputURL: finalExpectedURL,
            metadataSnapshot: job.metadataSnapshot?.addingMediaFields([
                "outputRole": "finalMix",
                "audioRouteIDs": plan.finalMixSources.map(\.routeID).joined(separator: ","),
                "audioSynthesis": ClearSceneSynchronizedMixer.algorithm
            ]),
            displayLines: fileLines + [
                "Synthesis: \(ClearSceneSynchronizedMixer.algorithm)"
            ]
        )
        try Task.checkCancellation()
        job.finalMixHostStartSeconds = plan.baseManifest.commonStartSeconds + finalMix.commonOriginSeconds
        return try checkpointGeneratedStage(
            finalMix.movieURL,
            key: finalKey,
            expectedURL: finalExpectedURL,
            job: job
        ).job
    }

    /// DASLOW1107: the LUT a native two-lens Dual Aspect bakes into its crops, when it is a plain full-frame
    /// grade. Regional, background-only, aperture, live-graded and PiP-composited takes keep their own stage.
    func independentDualAspectCropGrade(for job: DeferredCaptureJob) async throws -> DualAspectLUTGrade? {
        guard job.independentDualAspectSourcesAreNative, job.independentDualAspectConfiguration != nil,
              !job.lutBakedLive, !job.compositesLUTInPiP, job.regionalLUT == nil, job.lutScope == .fullFrame,
              !(job.softwareApertureFNumber.map { SoftwareApertureRenderer.hasEffect(fNumber: $0) } ?? false),
              let item = try await resolveLUT(for: job), hasRenderableLUT(in: job, item: item) else { return nil }
        return DualAspectLUTGrade(item: item, intensity: job.lutIntensity, sensor: job.metadataSnapshot?.sensorContext)
    }

    func processBaseVideos(
        _ initialJob: DeferredCaptureJob,
        sourceTargets: [VideoTarget]? = nil,
        cropGrade: DualAspectLUTGrade? = nil
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        var targets: [VideoTarget] = []
        let sensors = sourceTargets ?? job.originalVideoURLs.enumerated().map {
            VideoTarget(key: "video.\($0.offset)", url: $0.element)
        }

        if let plan = job.dualAspectPlan {
            let result = try await processSharedDualAspect(
                plan,
                sourceURL: sensors.first?.url ?? plan.sourceURL,
                job: job
            )
            job = result.job
            targets.append(contentsOf: result.targets)
        }
        if job.independentDualAspectSourcesAreNative,
           job.independentDualAspectPriorityOutputsAreComplete,
           sourceTargets?.allSatisfy({ $0.key.hasPrefix("dual.independent.") }) == true {
            targets = sourceTargets ?? []
            return (job, targets)
        }
        if let configuration = job.independentDualAspectConfiguration {
            let result = try await processIndependentDualAspect(
                configuration,
                sourceTargets: sensors,
                job: job,
                grade: cropGrade
            )
            job = result.job
            targets.append(contentsOf: result.targets)
        }
        if targets.isEmpty {
            targets = sensors
        }
        return (job, targets)
    }

    private func processSharedDualAspect(
        _ plan: PendingDualAspectProcessingPlan,
        sourceURL: URL,
        job initialJob: DeferredCaptureJob
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        let verticalKey = "dual.shared.vertical"
        let horizontalKey = "dual.shared.horizontal"
        let verticalURL = stageURL(job: job, key: verticalKey, fileExtension: "mov")
        let horizontalURL = stageURL(job: job, key: horizontalKey, fileExtension: "mov")
        var vertical = try await reusableVideoOutput(
            job: job,
            key: verticalKey,
            expectedURL: verticalURL
        )
        job = vertical?.job ?? job
        var horizontal = try await reusableVideoOutput(
            job: job,
            key: horizontalKey,
            expectedURL: horizontalURL
        )
        job = horizontal?.job ?? job
        if vertical == nil || horizontal == nil {
            try checkIdleResources()
            let scratch = try makeScratchDirectory(job: job, label: "dual.shared")
            defer { try? fileManager.removeItem(at: scratch) }
            let sourceCopy = try copyInput(
                sourceURL,
                to: scratch.appendingPathComponent("shared-source.mov")
            )
            let configuration = plan.configuration
            let set = try await (await dualAspectRenderer(for: job)).process(
                sourceURL: sourceCopy,
                verticalResolution: plan.appliedConfiguration?.appliedVerticalResolution
                    ?? configuration.verticalResolution,
                horizontalResolution: plan.appliedConfiguration?.appliedHorizontalResolution
                    ?? configuration.horizontalResolution,
                verticalFrameRate: plan.appliedConfiguration?.appliedVerticalFrameRate
                    ?? configuration.verticalFrameRate,
                horizontalFrameRate: plan.appliedConfiguration?.appliedHorizontalFrameRate
                    ?? configuration.horizontalFrameRate,
                verticalCenter: configuration.verticalCenter.point,
                horizontalCenter: configuration.appliedHorizontalCenter.point,
                sourceFraming: configuration.sourceFraming,
                verticalMirrored: configuration.verticalMirror,
                horizontalMirrored: configuration.horizontalMirror,
                verticalOrientation: configuration.verticalOrientation,
                horizontalOrientation: configuration.horizontalOrientation,
                metadataSnapshot: job.metadataSnapshot,
                rotationTimeline: plan.rotationTimeline
            )
            try Task.checkCancellation()
            if vertical == nil {
                vertical = try await reusableOrSaveGenerated(
                    set.vertical.fileURL,
                    key: verticalKey,
                    expectedURL: verticalURL,
                    job: job
                )
                job = vertical!.job
            }
            if horizontal == nil {
                horizontal = try await reusableOrSaveGenerated(
                    set.horizontal.fileURL,
                    key: horizontalKey,
                    expectedURL: horizontalURL,
                    job: job
                )
                job = horizontal!.job
            }
        }
        guard let vertical, let horizontal else {
            throw ProcessingError.invalidJob("shared Dual Aspect outputs are incomplete")
        }
        return (
            job,
            [
                VideoTarget(key: verticalKey, url: vertical.url),
                VideoTarget(key: horizontalKey, url: horizontal.url)
            ]
        )
    }

    private func processIndependentDualAspect(
        _ configuration: DualAspectPreviewConfiguration,
        sourceTargets: [VideoTarget],
        job initialJob: DeferredCaptureJob,
        grade: DualAspectLUTGrade? = nil
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        guard sourceTargets.count >= 2 else {
            throw ProcessingError.permanent("independent Dual Aspect requires [back, front] originals")
        }
        var job = initialJob
        let verticalKey = "dual.independent.vertical"
        let horizontalKey = "dual.independent.horizontal"
        let verticalURL = stageURL(job: job, key: verticalKey, fileExtension: "mov")
        let horizontalURL = stageURL(job: job, key: horizontalKey, fileExtension: "mov")
        var vertical = try await reusableVideoOutput(
            job: job,
            key: verticalKey,
            expectedURL: verticalURL
        )
        job = vertical?.job ?? job
        var horizontal = try await reusableVideoOutput(
            job: job,
            key: horizontalKey,
            expectedURL: horizontalURL
        )
        job = horizontal?.job ?? job
        if vertical == nil || horizontal == nil {
            if job.independentDualAspectSourcesAreNative {
                try checkPriorityResources()
            } else {
                try checkIdleResources()
            }
            let scratch = try makeScratchDirectory(job: job, label: "dual.independent")
            defer { try? fileManager.removeItem(at: scratch) }
            // originalVideoURLs is always [back, front]; the processor's
            // vertical pane is front and its horizontal pane is back.
            let frontCopy = try copyInput(
                sourceTargets[1].url,
                to: scratch.appendingPathComponent("front.mov")
            )
            let backCopy = try copyInput(
                sourceTargets[0].url,
                to: scratch.appendingPathComponent("back.mov")
            )
            let derivatives = try await (await dualAspectRenderer(for: job)).process(
                verticalSourceURL: frontCopy,
                horizontalSourceURL: backCopy,
                verticalResolution: configuration.verticalResolution,
                horizontalResolution: configuration.horizontalResolution,
                verticalCenter: configuration.verticalCenter.point,
                horizontalCenter: configuration.appliedHorizontalCenter.point,
                metadataSnapshot: job.metadataSnapshot,
                grade: grade
            )
            if let grade {
                CameraDiagnostics.shared.record("dual_aspect_lut_graded_in_crop", fields: [
                    "lut": grade.item.id, "intensity": String(grade.intensity)
                ])
            }
            try Task.checkCancellation()
            if vertical == nil {
                vertical = try await reusableOrSaveGenerated(
                    derivatives.vertical.fileURL,
                    key: verticalKey,
                    expectedURL: verticalURL,
                    job: job
                )
                job = vertical!.job
            }
            if horizontal == nil {
                horizontal = try await reusableOrSaveGenerated(
                    derivatives.horizontal.fileURL,
                    key: horizontalKey,
                    expectedURL: horizontalURL,
                    job: job
                )
                job = horizontal!.job
            }
        }
        guard let vertical, let horizontal else {
            throw ProcessingError.invalidJob("independent Dual Aspect outputs are incomplete")
        }
        return (
            job,
            [
                VideoTarget(key: verticalKey, url: vertical.url),
                VideoTarget(key: horizontalKey, url: horizontal.url)
            ]
        )
    }

    func processPiP(
        _ configuration: MultiCamPreviewConfiguration,
        sourceTargets: [VideoTarget],
        job initialJob: DeferredCaptureJob,
        hudContext: RideHUDVideoCompositingContext? = nil
    ) async throws -> (job: DeferredCaptureJob, target: VideoTarget) {
        guard sourceTargets.count >= 2 else {
            throw ProcessingError.permanent("PiP requires [back, front] originals")
        }
        let key = hudContext == nil ? "pip" : "pip.hud"
        let expectedURL = stageURL(job: initialJob, key: key, fileExtension: "mov")
        if let reusable = try await reusableVideoOutput(
            job: initialJob,
            key: key,
            expectedURL: expectedURL
        ) {
            return (reusable.job, VideoTarget(key: key, url: reusable.url))
        }
        try checkIdleResources()
        var job = initialJob
        let scratch = try makeScratchDirectory(job: job, label: key)
        defer { try? fileManager.removeItem(at: scratch) }
        let frontCopy = try copyInput(
            sourceTargets[1].url,
            to: scratch.appendingPathComponent("front.mov")
        )
        let backCopy = try copyInput(
            sourceTargets[0].url,
            to: scratch.appendingPathComponent("back.mov")
        )
        let finalMixURL = job.completedOutputs["audio.finalMix"]
            .flatMap { fileManager.fileExists(atPath: $0.path) ? $0 : nil }
        let finalMixOffset = job.finalMixHostStartSeconds.flatMap { origin in
            job.audioPlan.map { origin - $0.baseManifest.commonStartSeconds }
        }
        let correctedOffsets: [Double]?
        if job.correctedVideoURLs != nil {
            guard let offsets = job.correctedVideoOffsetsFromCommonStart,
                  offsets.count == 2, offsets.allSatisfy(\.isFinite) else {
                throw ProcessingError.permanent(
                    "Corrected PiP timeline offsets are unavailable; original and per-sensor outputs were preserved."
                )
            }
            correctedOffsets = offsets
        } else {
            correctedOffsets = nil
        }
        if let correctedOffsets {
            guard let window = try await DualCapturePiPVideoProcessor.correctedTimelineWindow(
                frontURL: frontCopy,
                backURL: backCopy,
                finalMixAudioURL: finalMixURL,
                configuration: configuration,
                offsetsFromCommonStart: correctedOffsets,
                finalMixAudioOffsetFromCommonStart: finalMixOffset
            ) else {
                throw ProcessingError.permanent(
                    "Corrected PiP media has no shared synchronized window; original and per-sensor outputs were preserved."
                )
            }
            job.correctedPiPCommonStartOffsetSeconds = window.commonStartSeconds
        }
        let resourcePlan = await videoResourcePlan(targets: sourceTargets, composition: true)
        // SAVEHW1101 (user: use the hardware): on screen the GPU renders, background composition or not.
        let useGPU = compositionGPUJobs.contains(job.id) || resourcePlan.usesGPU
        if useGPU, !compositionGPUJobs.contains(job.id) { foregroundGPUCompositionJobs.insert(job.id) }
        let processor = useGPU
            ? foregroundPiPProcessor : pipProcessor
        CameraDiagnostics.shared.record("video_processing_resources_selected", fields: [
            "job_id": job.id.uuidString, "stage": "pip",
            "renderer": useGPU ? "gpu" : "cpu",
            "export_workers": "1"
        ])
        // OUTDEF1103: the one encode of this take carries the look.
        let lookItem = job.compositesLUTInPiP ? try await resolveLUT(for: job) : nil
        let look = hasRenderableLUT(in: job, item: lookItem) ? lookItem : nil
        let output: URL
        do { output = try await Self.yieldingToCapture { [job] in
            try await processor.process(
                frontURL: frontCopy,
                backURL: backCopy,
                configuration: configuration,
                finalMixAudioURL: finalMixURL,
                metadataSnapshot: job.metadataSnapshot,
                correctedOffsetsFromCommonStart: correctedOffsets,
                finalMixAudioOffsetFromCommonStart: finalMixOffset,
                hudContext: hudContext,
                configurationTimeline: job.pipLayoutTimeline,
                requestedBitRate: job.compositionVideoBitRate,
                look: look,
                lookIntensity: job.lutIntensity,
                onProgress: { fraction in
                    Task { await self.reportCompositionProgress(initialJob.id, 0.20 + 0.75 * fraction) }
                }
            )
        } } catch {
            await saveOriginalsAfterCompositeFailure(job, error: error)
            throw error
        }
        try Task.checkCancellation()
        let saved = try checkpointGeneratedStage(
            output,
            key: key,
            expectedURL: expectedURL,
            job: job
        )
        job = saved.job
        return (job, VideoTarget(key: key, url: saved.url))
    }

    func processVideoStages(
        _ initialJob: DeferredCaptureJob,
        targets: [VideoTarget],
        applyRetime: Bool,
        applyDenoise: Bool,
        applyLUT: Bool,
        applyHUD: Bool,
        applyVoiceIsolation: Bool = false,
        mapSnapshots: RideHUDMapSnapshotProvider.Snapshots? = nil
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        // LUTLIVE1101: a take graded live while recording is not graded a second time.
        let applyLUT = applyLUT && !initialJob.lutBakedLive
        // APRALL2801: the software-aperture blur is baked in the same LUT export
        // pass. When there is no LUT but blur is requested, run the pass with an
        // identity LUT so only the masked background blur is applied.
        let wantsSoftwareAperture = job.softwareApertureFNumber
            .map { SoftwareApertureRenderer.hasEffect(fNumber: $0) } ?? false
        let resolvedLUTItem = applyLUT ? try await resolveLUT(for: job) : nil
        let lutItem = resolvedLUTItem
            ?? ((applyLUT && wantsSoftwareAperture) ? CameraLUTItem(cube: LUTCatalog.identity3D()) : nil)
        let isBackgroundRenderer = await usesSoftwareRendererForPriority()
        // SAVEHW1101 (user: use the hardware): only an app off screen renders on the CPU.
        let useSoftwarePriorityRenderer = !compositionGPUJobs.contains(job.id) && isBackgroundRenderer
        if !useSoftwarePriorityRenderer, compositionJobs.contains(job.id), !compositionGPUJobs.contains(job.id) {
            foregroundGPUCompositionJobs.insert(job.id)
        }
        let denoiseProcessor = useSoftwarePriorityRenderer
            ? backgroundDenoisedProcessor
            : denoisedProcessor
        let lutProcessor = useSoftwarePriorityRenderer
            ? backgroundLUTVideoProcessor
            : lutVideoProcessor
        if let lutItem, lutItem.cube.descriptor.dimension == .oneD {
            throw ProcessingError.permanent("1D LUT video processing is unsupported")
        }
        // RESOPT1002: Only independent, stateless LUT exports share a task group, one export at a time (DAHANG1105).
        // Journals and Photos remain owned by this actor; source order is restored after rendering.
        if targets.count > 1, !applyRetime, !applyDenoise, !applyHUD, !applyVoiceIsolation,
           applyLUT, let lutItem, hasRenderableLUT(in: job, item: lutItem),
           !wantsSoftwareAperture, !useSoftwarePriorityRenderer, job.regionalLUT == nil, job.lutScope == .fullFrame {
            let plan = await videoResourcePlan(targets: targets)
            if plan.maximumConcurrentVideoExports > 1 {
                return try await processIndependentLUTTargets(job, targets: targets, item: lutItem)
            }
        }
        var resultTargets: [VideoTarget] = []
        // QPAUSE1031: queue progress counts each enabled stage as it starts, so the bar moves on the queue row.
        let stagesPerTarget = (applyRetime && job.slowMotion && !job.timeLapse ? 1 : 0)
            + (applyDenoise && job.denoise ? 1 : 0) + (applyVoiceIsolation && job.voiceIsolation ? 1 : 0)
            + (applyLUT && lutItem != nil ? 1 : 0) + (applyHUD && job.hud != nil ? 1 : 0)
        let stageTotal = Double(max(1, targets.count * stagesPerTarget))
        let progressJobID = job.id
        var stagesStarted = 0.0
        compositionProgress[progressJobID] = 0
        func stageStarted() {
            stagesStarted += 1
            reportCompositionProgress(progressJobID, 0.95 * (stagesStarted - 1) / stageTotal)
        }

        for target in targets {
            try Task.checkCancellation()
            var currentURL = target.url

            if applyRetime, job.slowMotion, !job.timeLapse {
                stageStarted()
                let key = "\(target.key).retime"
                let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
                if let reusable = try await reusableCheckpoint(
                    job: job,
                    key: key,
                    expectedURL: expectedURL
                ) {
                    job = reusable.job
                    currentURL = reusable.url
                } else {
                    activeQueueStage = key.hasSuffix(".denoise") ? "Noise Reduction" : (key.hasSuffix(".lut") ? "Color Grading" : "Retiming")
                    try checkPriorityResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let sourceCopy = try copyInput(
                        currentURL,
                        to: scratch.appendingPathComponent("source.mov")
                    )
                    let renderedURL = scratch.appendingPathComponent("retimed.mov")
                    try await retimeSlowMotion(
                        sourceURL: sourceCopy,
                        outputURL: renderedURL,
                        metadataSnapshot: job.metadataSnapshot
                    )
                    try Task.checkCancellation()
                    let saved = try checkpointGeneratedStage(
                        renderedURL,
                        key: key,
                        expectedURL: expectedURL,
                        job: job
                    )
                    job = saved.job
                    currentURL = saved.url
                }
            }

            if applyDenoise, job.denoise {
                stageStarted()
                let key = "\(target.key).denoise"
                let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
                if let reusable = try await reusableCheckpoint(
                    job: job,
                    key: key,
                    expectedURL: expectedURL
                ) {
                    job = reusable.job
                    currentURL = reusable.url
                } else {
                    activeQueueStage = key.hasSuffix(".denoise") ? "Noise Reduction" : (key.hasSuffix(".lut") ? "Color Grading" : "Retiming")
                    try checkPriorityResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let sourceCopy = try copyInput(
                        currentURL,
                        to: scratch.appendingPathComponent("source.mov")
                    )
                    do {
                        let metadataSnapshot = job.metadataSnapshot
                        let renderedURL = try await Self.yieldingToCapture {
                            try await denoiseProcessor.process(sourceURL: sourceCopy, metadataSnapshot: metadataSnapshot)
                        }
                        try Task.checkCancellation()
                        let saved = try checkpointGeneratedStage(
                            renderedURL,
                            key: key,
                            expectedURL: expectedURL,
                            job: job
                        )
                        job = saved.job
                        currentURL = saved.url
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        // SAVE270001: the original is already durable in Photos.
                        // Retain the failed correction for retry; do not label
                        // the uncorrected original as a completed derivative.
                        CameraDiagnostics.shared.record(
                            error: error,
                            event: "video_denoise_failed_original_preserved"
                        )
                        throw error
                    }
                }
            }

            // REVTOP1027: Apple voice isolation on the audio track; the video packets are copied.
            // The untouched source audio is kept in app storage ("original preserved").
            if applyVoiceIsolation, job.voiceIsolation {
                stageStarted()
                let key = "\(target.key).voice"
                let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
                if let reusable = try await reusableCheckpoint(
                    job: job,
                    key: key,
                    expectedURL: expectedURL
                ) {
                    job = reusable.job
                    currentURL = reusable.url
                } else if try await AVURLAsset(url: currentURL).loadTracks(withMediaType: .audio).isEmpty {
                    // VISKIP1029: a take with no audio track (a silent time-lapse, or a take whose
                    // audio never existed) has nothing to isolate. Throwing here kept the job in
                    // the queue forever and showed "The recording has no audio track" after every
                    // launch and after every later take; the original is already saved.
                    CameraDiagnostics.shared.record("voice_isolation_skipped_no_audio", fields: ["key": key])
                } else {
                    activeQueueStage = "Voice Isolation"
                    try checkPriorityResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    do {
                        let renderedURL = try await isolatedVoiceMovie(job: job, from: currentURL, key: target.key,
                                                                       scratch: scratch)
                        try Task.checkCancellation()
                        let saved = try checkpointGeneratedStage(
                            renderedURL,
                            key: key,
                            expectedURL: expectedURL,
                            job: job
                        )
                        job = saved.job
                        currentURL = saved.url
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        // Same rule as denoise: keep the job for retry, never label the
                        // unprocessed take as the voice-isolated derivative.
                        CameraDiagnostics.shared.record(
                            error: error,
                            event: "voice_isolation_failed_original_preserved"
                        )
                        throw error
                    }
                }
            }

            let shouldApplyLUT = applyLUT
                && (hasRenderableLUT(in: job, item: lutItem) || wantsSoftwareAperture)
            if shouldApplyLUT, let lutItem {
                stageStarted()
                let key = "\(target.key).lut"
                let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
                if let reusable = try await reusableCheckpoint(
                    job: job,
                    key: key,
                    expectedURL: expectedURL
                ) {
                    job = reusable.job
                    currentURL = reusable.url
                } else {
                    activeQueueStage = key.hasSuffix(".denoise") ? "Noise Reduction" : (key.hasSuffix(".lut") ? "Color Grading" : "Retiming")
                    try checkPriorityResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let sourceCopy = try copyInput(
                        currentURL,
                        to: scratch.appendingPathComponent("source.mov")
                    )
                    let rendered = try await Self.yieldingToCapture { [job] in
                        try await lutProcessor.process(
                            sourceURL: sourceCopy,
                            item: lutItem,
                            intensity: job.lutIntensity,
                            metadataSnapshot: job.metadataSnapshot,
                            backgroundOnly: job.lutScope == .background,
                            regionalLUT: job.regionalLUT,
                            softwareApertureFNumber: wantsSoftwareAperture
                                ? job.softwareApertureFNumber : nil
                        )
                    }
                    guard rendered.derivativeURL.standardizedFileURL
                        != sourceCopy.standardizedFileURL else {
                        throw ProcessingError.permanent(
                            "LUT renderer returned the ungraded source"
                        )
                    }
                    try Task.checkCancellation()
                    let saved = try checkpointGeneratedStage(
                        rendered.derivativeURL,
                        key: key,
                        expectedURL: expectedURL,
                        job: job
                    )
                    job = saved.job
                    currentURL = saved.url
                }
            }

            if applyHUD, let hud = job.hud {
                stageStarted()
                let key = "\(target.key).hud"
                let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
                if let reusable = try await reusableCheckpoint(
                    job: job,
                    key: key,
                    expectedURL: expectedURL
                ) {
                    job = reusable.job
                    currentURL = reusable.url
                } else {
                    try checkIdleResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let sourceCopy = try copyInput(
                        currentURL,
                        to: scratch.appendingPathComponent("source.mov")
                    )
                    let commonStartSeconds = hudCommonStartSeconds(for: target.key, job: job, hud: hud)
                    let hudProcessor = useSoftwarePriorityRenderer ? hudVideoProcessor : foregroundHUDVideoProcessor
                    let rendered = try await Self.yieldingToCapture { [job] in
                        try await hudProcessor.process(
                            sourceURL: sourceCopy,
                            style: hud.style,
                            measurementSystem: hud.measurementSystem,
                            timeline: hud.timeline,
                            commonStartSeconds: commonStartSeconds,
                            layout: hud.layout,
                            mapSnapshots: mapSnapshots,
                            metadataSnapshot: job.metadataSnapshot
                        )
                    }
                    try Task.checkCancellation()
                    let saved = try checkpointGeneratedStage(
                        rendered.fileURL,
                        key: key,
                        expectedURL: expectedURL,
                        job: job
                    )
                    job = saved.job
                    currentURL = saved.url
                }
            }

            resultTargets.append(VideoTarget(key: target.key, url: currentURL))
        }
        return (job, resultTargets)
    }

    private func videoResourcePlan(targets: [VideoTarget], composition: Bool = false) async -> MediaProcessingResourcePlan {
        var pixels: UInt64 = 0
        for target in targets {
            guard let tracks = try? await AVURLAsset(url: target.url).loadTracks(withMediaType: .video),
                  let track = tracks.first, let size = try? await track.load(.naturalSize),
                  size.width.isFinite, size.height.isFinite,
                  abs(size.width) <= 32_768, abs(size.height) <= 32_768 else {
                return .resolve(snapshot: ResourceSnapshot(), inputCount: 1, estimatedMemoryPerExport: 1,
                                isForeground: false, isRecording: true, hasGPU: false)
            }
            let count = UInt64(abs(size.width) * abs(size.height))
            pixels = composition ? pixels + count : max(pixels, count)
        }
        // Working estimate includes render buffers and framework overhead; retain half of
        // the process headroom for preview, encoders and the next capture.
        let memoryPerExport = 128 * UInt64(1_024 * 1_024) + pixels * 64
        let runtime = await MainActor.run {
            CameraDiagnostics.shared.refreshRuntimeResourceState()
            return (UIApplication.shared.applicationState == .active, CameraDiagnostics.shared.runtimeResourceSnapshot)
        }
        let info = ProcessInfo.processInfo
        let memory = UInt64(os_proc_available_memory())
        let thermal: DeviceThermalState = switch info.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .critical
        }
        let snapshot = ResourceSnapshot(activeProcessorCount: info.activeProcessorCount,
            thermalState: thermal, lowPowerMode: info.isLowPowerModeEnabled,
            hardwareCost: runtime.1?.cameraHardwareCost.map(Float.init),
            systemPressureCost: runtime.1?.cameraSystemPressureCost.map(Float.init),
            memoryPressure: DeviceHealthPolicy.memoryPressure(availableMemoryBytes: memory,
                                                              physicalMemoryBytes: info.physicalMemory),
            physicalMemoryBytes: info.physicalMemory, availableMemoryBytes: memory,
            hardwareEncoderCount: runtime.1?.codecs.filter(\.hardwareEncode).count ?? 1)
        let plan = MediaProcessingResourcePlan.resolve(snapshot: snapshot,
            inputCount: composition ? 1 : targets.count, estimatedMemoryPerExport: memoryPerExport,
            isForeground: runtime.0, isRecording: CameraProcessingActivity.shared.isCaptureActive,
            hasGPU: CameraGPUResources.shared != nil)
        CameraDiagnostics.shared.record("video_processing_resource_plan", fields: [
            "active_processor_count": String(info.activeProcessorCount), "available_memory_bytes": String(memory),
            "estimated_memory_per_export": String(memoryPerExport), "thermal_state": thermal.rawValue,
            "export_workers": String(plan.maximumConcurrentVideoExports), "gpu": String(plan.usesGPU)
        ])
        return plan
    }

    private func processIndependentLUTTargets(
        _ initialJob: DeferredCaptureJob, targets: [VideoTarget], item: CameraLUTItem
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        var results = targets
        var finishedExports = 0
        var work: [LUTExportWork] = []
        defer { work.forEach { try? fileManager.removeItem(at: $0.scratch) } }
        for (index, target) in targets.enumerated() {
            try Task.checkCancellation()
            let key = "\(target.key).lut"
            let expected = stageURL(job: job, key: key, fileExtension: "mov")
            if let reusable = try await reusableCheckpoint(job: job, key: key, expectedURL: expected) {
                job = reusable.job
                results[index] = VideoTarget(key: target.key, url: reusable.url)
            } else {
                let scratch = try makeScratchDirectory(job: job, label: key)
                do {
                    let input = try copyInput(target.url, to: scratch.appendingPathComponent("source.mov"))
                    work.append(LUTExportWork(index: index, target: target, expectedURL: expected, scratch: scratch, input: input))
                } catch {
                    try? fileManager.removeItem(at: scratch)
                    throw error
                }
            }
        }
        activeQueueStage = "Color Grading"
        let intensity = job.lutIntensity
        let metadata = job.metadataSnapshot
        let inputs = work
        try await withThrowingTaskGroup(of: (LUTExportWork, URL).self) { group in
            var next = 0
            func submit(_ input: LUTExportWork) {
                group.addTask {
                    try Task.checkCancellation()
                    let output = try await withThrowingTaskGroup(of: URL.self) { renderGroup in
                        renderGroup.addTask {
                            // Fresh actor/context isolates per-export mutable renderer state.
                            let renderer = CameraLUTVideoProcessor(usesSoftwareRenderer: false)
                            let rendered = try await renderer.process(sourceURL: input.input, item: item,
                                intensity: intensity, metadataSnapshot: metadata)
                            guard rendered.derivativeURL.standardizedFileURL != input.input.standardizedFileURL else {
                                throw ProcessingError.permanent("LUT renderer returned the ungraded source")
                            }
                            defer { try? FileManager.default.removeItem(at: rendered.derivativeURL) }
                            try Task.checkCancellation()
                            let staged = input.scratch.appendingPathComponent("lut-rendered.mov")
                            try FileManager.default.moveItem(at: rendered.derivativeURL, to: staged)
                            return staged
                        }
                        renderGroup.addTask {
                            while true {
                                try await Task.sleep(for: .milliseconds(200))
                                let info = ProcessInfo.processInfo
                                let active = await MainActor.run { UIApplication.shared.applicationState == .active }
                                let captureBlocks = CameraProcessingActivity.shared.isCaptureActive
                                    && !CompositedExportPause.hasPausableExport   // QUEUEHOLD1102
                                guard active, !captureBlocks,
                                      info.thermalState != .critical,
                                      CameraDiagnostics.currentMemoryPressure != .critical else {
                                    throw ProcessingError.resourceConstrained
                                }
                            }
                        }
                        defer { renderGroup.cancelAll() }
                        return try await renderGroup.next()!
                    }
                    try Task.checkCancellation()
                    return (input, output)
                }
            }
            // DAHANG1105: two of these at once stopped within the first frames on iPhone 18 and never finished
            // (4 of 4 runs, longest 15 minutes). One at a time wrote both in 38 s. Cause not traced.
            if let first = inputs.first {
                try checkPriorityResources()
                submit(first)
                next = 1
            }
            while let (input, output) = try await group.next() {
                try Task.checkCancellation()
                let saved = try checkpointGeneratedStage(output, key: "\(input.target.key).lut",
                    expectedURL: input.expectedURL, job: job)
                job = saved.job
                results[input.index] = VideoTarget(key: input.target.key, url: saved.url)
                finishedExports += 1
                reportCompositionProgress(job.id, 0.95 * Double(finishedExports) / Double(max(1, inputs.count)))
                if next < inputs.count {
                    try checkPriorityResources()
                    submit(inputs[next])
                    next += 1
                }
            }
        }
        return (job, results)
    }

    func resolveLUT(for job: DeferredCaptureJob) async throws -> CameraLUTItem? {
        if let regional = job.regionalLUT, regional.hasEffect {
            if let cube = [regional.person, regional.background]
                .compactMap({ $0 })
                .first(where: { $0.descriptor.identifier != "identity" }) {
                return CameraLUTItem(cube: cube)
            }
        }
        if let cube = job.lutCube {
            return CameraLUTItem(cube: cube)
        }
        guard let identifier = job.dualAspectPlan?.lutIdentifier.map(CameraLUTPresets.currentIdentifier),   // LUTMERGE1103
              identifier != "identity",
              job.lutIntensity > 0 else {
            return nil
        }
        do {
            let items = try await CameraLUTLibrary().load()
            guard let item = items.first(where: { $0.id == identifier }) else {
                throw ProcessingError.permanent("migrated LUT is unavailable: \(identifier)")
            }
            return item
        } catch let error as ProcessingError {
            throw error
        } catch {
            throw ProcessingError.permanent("migrated LUT could not be loaded: \(identifier)")
        }
    }

    private func retimeSlowMotion(
        sourceURL: URL,
        outputURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws {
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else {
            throw ProcessingError.invalidJob("slow-motion source duration is invalid")
        }

        let composition = AVMutableComposition()
        var sourceVideoTrack: AVAssetTrack?
        for mediaType in [AVMediaType.video, .audio] {
            guard let sourceTrack = try await asset.loadTracks(withMediaType: mediaType).first,
                  let targetTrack = composition.addMutableTrack(
                      withMediaType: mediaType,
                      preferredTrackID: kCMPersistentTrackID_Invalid
                  ) else { continue }
            if mediaType == .video { sourceVideoTrack = sourceTrack }
            try targetTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration),
                of: sourceTrack,
                at: .zero
            )
            if mediaType == .video {
                targetTrack.preferredTransform = try await sourceTrack.load(.preferredTransform)
            }
        }
        guard let sourceVideoTrack else {
            throw ProcessingError.invalidJob("slow-motion source has no video track")
        }
        let nominalFrameRate = Double(try await sourceVideoTrack.load(.nominalFrameRate))
        let capturedFrameRate = nominalFrameRate > 0 ? nominalFrameRate : 120
        let multiplier = max(capturedFrameRate / 30, 2)
        composition.scaleTimeRange(
            CMTimeRange(start: .zero, duration: duration),
            toDuration: CMTimeMultiplyByFloat64(duration, multiplier: multiplier)
        )
        try? fileManager.removeItem(at: outputURL)
        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw ProcessingError.invalidJob("slow-motion exporter could not be created")
        }
        let snapshot = metadataSnapshot?.addingMediaFields([
            "shotguideCapturedFrameRate": String(capturedFrameRate),
            "shotguideTimeScale": String(multiplier)
        ])
        if let snapshot {
            exporter.metadata = snapshot.quickTimeMetadataItems
        } else {
            exporter.metadata = try await asset.load(.metadata)
        }
        try await exporter.export(to: outputURL, as: .mov)
    }
}

extension DeferredCaptureProcessing {
    /// REVTOP1027 / REALTIME1116: the voice isolated while the take recorded is used when it is there (a packet copy of
    /// the video); otherwise, or if it cannot be used, the take's audio is isolated now.
    func isolatedVoiceMovie(job: DeferredCaptureJob, from currentURL: URL, key: String, scratch: URL) async throws -> URL {
        let output = scratch.appendingPathComponent("voice.mov")
        let originalAudio = try Self.originalAudioArchiveURL(job: job, key: key)
        if let live = LiveVoiceSidecar.read(from: job.directory) {
            let started = ProcessInfo.processInfo.systemUptime
            do {
                let url = try await VoiceIsolationProcessor.processWithLiveVoice(
                    movieURL: currentURL, liveAudioURL: LiveVoiceSidecar.audioURL(in: job.directory),
                    liveAudioOffsetSeconds: live.offsetSeconds, outputURL: output, originalAudioURL: originalAudio)
                CameraDiagnostics.shared.record("voice_isolation_live_used", fields: [
                    "mux_seconds": String(format: "%.2f", ProcessInfo.processInfo.systemUptime - started),
                    "offset_seconds": String(format: "%.4f", live.offsetSeconds),
                    "silenced_buffers": String(live.silencedBuffers), "audit": "REALTIME1116"])
                return url
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "voice_isolation_live_fell_back")
            }
        }
        let started = ProcessInfo.processInfo.systemUptime
        let sourceCopy = try copyInput(currentURL, to: scratch.appendingPathComponent("source.mov"))
        let url = try await VoiceIsolationProcessor.process(
            movieURL: sourceCopy, outputURL: output,
            workingDirectory: scratch.appendingPathComponent("work", isDirectory: true),
            originalAudioURL: originalAudio)
        CameraDiagnostics.shared.record("voice_isolation_after_stop", fields: [
            "seconds": String(format: "%.2f", ProcessInfo.processInfo.systemUptime - started), "audit": "REALTIME1116"])
        return url
    }
}
