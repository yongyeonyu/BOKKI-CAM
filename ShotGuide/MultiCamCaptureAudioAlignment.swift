@preconcurrency import AVFoundation
import CameraMediaProcessing
import Foundation
import MultiCameraRuntime

/// REC11T1004: retain drained audio callbacks, but bound PCM stems to the
/// finalized video timeline before either durable saving or full readback.
enum MultiCamCaptureAudioAlignment {
    struct Result: Sendable {
        let manifest: DualCaptureSyncManifest
        let stagingFiles: [String: URL]
    }

    static func align(manifest: DualCaptureSyncManifest,
                      stagingFiles: [String: URL]) async throws -> Result {
        let sources = Dictionary(uniqueKeysWithValues: manifest.audioStems.compactMap { stem in
            (stagingFiles[stem.routeID] ?? stem.fileURL).map { (stem.routeID, $0) }
        })
        guard !sources.isEmpty else { return Result(manifest: manifest, stagingFiles: stagingFiles) }
        var generatedCopies = Set<URL>()
        do {
            async let frontEnd = videoEnd(at: manifest.frontVideoURL)
            async let backEnd = videoEnd(at: manifest.backVideoURL)
            let expectedDuration = try await max(frontEnd, backEnd)
            var alignedFiles = stagingFiles
            for stem in manifest.audioStems {
                try Task.checkCancellation()
                guard let source = sources[stem.routeID] else { continue }
                let result = try await AudioStemBoundaryAligner.align(
                    sourceURL: source, expectedDurationSeconds: expectedDuration)
                if result.outputURL != source { generatedCopies.insert(result.outputURL) }
                alignedFiles[stem.routeID] = result.outputURL
                CameraDiagnostics.shared.record("multicam_audio_stem_boundary_aligned", fields: [
                    "role": stem.role.rawValue,
                    "original_duration_seconds": String(result.originalDurationSeconds),
                    "aligned_duration_seconds": String(result.alignedDurationSeconds),
                    "expected_video_end_seconds": String(expectedDuration),
                    "trimmed_pcm_frames": String(result.trimmedFrameCount),
                    "sample_rate": String(result.sampleRate),
                    "channels": String(result.channelCount),
                    "bits_per_channel": String(result.bitsPerChannel),
                    "raw_source_preserved": "true"
                ])
            }
            try Task.checkCancellation()
            return Result(manifest: manifest.replacingAudioFiles(alignedFiles), stagingFiles: alignedFiles)
        } catch {
            // RELPKG1005: only this failed attempt's derived copies belong to
            // us; raw stems and any pre-existing staged files remain intact.
            let copies = generatedCopies
            await Task.detached(priority: .utility) {
                for url in copies { try? FileManager.default.removeItem(at: url) }
            }.value
            CameraDiagnostics.shared.record(error: error, event: "multicam_audio_stem_alignment_failed", fields: [
                "raw_source_preserved": "true"
            ])
            throw error
        }
    }

    private static func videoEnd(at url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw NSError(domain: "REC11T1004", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Recorded movie has no video track."])
        }
        let end = CMTimeRangeGetEnd(try await track.load(.timeRange)).seconds
        guard end.isFinite, end > 0 else {
            throw NSError(domain: "REC11T1004", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Recorded movie has an invalid video boundary."])
        }
        return end
    }
}

private extension DualCaptureSyncManifest {
    func replacingAudioFiles(_ files: [String: URL]) -> DualCaptureSyncManifest {
        let updatedStems = audioStems.map { stem in
            DualCaptureAudioStem(routeID: stem.routeID, role: stem.role,
                                 sourcePosition: stem.sourcePosition,
                                 firstSampleSeconds: stem.firstSampleSeconds, sampleCount: stem.sampleCount,
                                 fileURL: stem.fileURL == nil ? nil : files[stem.routeID] ?? stem.fileURL)
        }
        let updatedAudio = audioStems.first { $0.fileURL == audioURL && audioURL != nil }
            .flatMap { files[$0.routeID] } ?? audioURL
        return DualCaptureSyncManifest(
            commonStartSeconds: commonStartSeconds,
            frontFirstSampleSeconds: frontFirstSampleSeconds, backFirstSampleSeconds: backFirstSampleSeconds,
            audioFirstSampleSeconds: audioFirstSampleSeconds,
            frontFrameCount: frontFrameCount, backFrameCount: backFrameCount, audioSampleCount: audioSampleCount,
            frontVideoURL: frontVideoURL, backVideoURL: backVideoURL, audioURL: updatedAudio,
            audioStems: updatedStems, recordingConfiguration: recordingConfiguration,
            audioRoutingPlan: audioRoutingPlan, audioOutputs: audioOutputs, commonEpoch: commonEpoch,
            sourcePolicy: sourcePolicy, resultRoles: resultRoles, appliedConfiguration: appliedConfiguration)
    }
}
