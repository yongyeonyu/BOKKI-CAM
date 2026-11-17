// RFC0081006: app-facing capabilities, configuration and manifests retain their schema.
import CameraCore
import Foundation
import MultiCameraModes
import MultiCameraRuntime

struct DualCaptureStreamCapability: Codable, Equatable, Sendable {
    let deviceID: String
    let deviceName: String
    let position: DualCaptureCameraSide
    let formats: [SensorVideoFormat]
    let activeFormatID: String?
    let activeWidth: Int?
    let activeHeight: Int?
    let activeMinimumFrameRate: Double?
    let activeMaximumFrameRate: Double?

    var supportsMultiCam: Bool { formats.contains { $0.supportsMultiCam } }
}

/// A capability snapshot for the public AVCaptureMultiCamSession surface.
/// The report deliberately distinguishes device support from runtime readiness:
/// an MDM restriction, missing permissions, or an unavailable audio route can
/// make a supported device unusable for a particular take.
struct DualCaptureCapabilityReport: Codable, Equatable, Sendable {
    let isSupported: Bool
    let frontCameraID: String?
    let backCameraID: String?
    let frontCameraName: String?
    let backCameraName: String?
    let supportsAudio: Bool
    let supportsIndependentVideoOutputs: Bool
    let hardwareCost: Float?
    let systemPressureCost: Float?
    let reason: String?
    let frontVideoCapability: DualCaptureStreamCapability?
    let backVideoCapability: DualCaptureStreamCapability?
    let appliedVideoConfiguration: DualCaptureAppliedVideoConfiguration?
    let fallbackReasons: [String]

    init(
        isSupported: Bool,
        frontCameraID: String?,
        backCameraID: String?,
        frontCameraName: String?,
        backCameraName: String?,
        supportsAudio: Bool,
        supportsIndependentVideoOutputs: Bool,
        hardwareCost: Float?,
        systemPressureCost: Float?,
        reason: String?,
        frontVideoCapability: DualCaptureStreamCapability? = nil,
        backVideoCapability: DualCaptureStreamCapability? = nil,
        appliedVideoConfiguration: DualCaptureAppliedVideoConfiguration? = nil,
        fallbackReasons: [String] = []
    ) {
        self.isSupported = isSupported
        self.frontCameraID = frontCameraID
        self.backCameraID = backCameraID
        self.frontCameraName = frontCameraName
        self.backCameraName = backCameraName
        self.supportsAudio = supportsAudio
        self.supportsIndependentVideoOutputs = supportsIndependentVideoOutputs
        self.hardwareCost = hardwareCost
        self.systemPressureCost = systemPressureCost
        self.reason = reason
        self.frontVideoCapability = frontVideoCapability
        self.backVideoCapability = backVideoCapability
        self.appliedVideoConfiguration = appliedVideoConfiguration
        self.fallbackReasons = fallbackReasons
    }

    static func unavailable(_ reason: String) -> DualCaptureCapabilityReport {
        DualCaptureCapabilityReport(
            isSupported: false,
            frontCameraID: nil,
            backCameraID: nil,
            frontCameraName: nil,
            backCameraName: nil,
            supportsAudio: false,
            supportsIndependentVideoOutputs: false,
            hardwareCost: nil,
            systemPressureCost: nil,
            reason: reason,
            frontVideoCapability: nil,
            backVideoCapability: nil,
            appliedVideoConfiguration: nil,
            fallbackReasons: []
        )
    }
}

enum DualCapturePreviewLayout: String, Codable, Sendable {
    case frontMain
    case backMain
}

struct DualCaptureAudioOutputManifest: Codable, Equatable, Sendable {
    let commonStartSeconds: Double
    let unusedRouteMovieURLs: [String: URL]
    let finalMixRouteIDs: [String]
    let finalMixMovieURL: URL?
    let exportedWAVURLs: [String: URL]
    let failures: [String: String]
}

/// Every stream is trimmed against one AVAssetWriter epoch. Directional audio
/// is embedded in its matching camera movie. Publicly exposed audio routes not
/// used by either movie are preserved as synchronized linear-PCM WAV stems.
struct DualCaptureSyncManifest: Codable, Equatable, Sendable {
    let commonStartSeconds: Double
    let frontFirstSampleSeconds: Double
    let backFirstSampleSeconds: Double
    let audioFirstSampleSeconds: Double?
    let frontFrameCount: Int
    let backFrameCount: Int
    let audioSampleCount: Int
    let frontVideoURL: URL
    let backVideoURL: URL
    let audioURL: URL?
    let audioStems: [DualCaptureAudioStem]
    let recordingConfiguration: DualRecordingConfiguration?
    let audioRoutingPlan: DualAspectAudioRoutingPlan?
    let audioOutputs: DualCaptureAudioOutputManifest?
    let commonEpoch: UInt64?
    let sourcePolicy: DualAspectSourcePolicy?
    let resultRoles: [String]?
    let appliedConfiguration: DualAspectCaptureReadback?

    init(
        commonStartSeconds: Double,
        frontFirstSampleSeconds: Double,
        backFirstSampleSeconds: Double,
        audioFirstSampleSeconds: Double?,
        frontFrameCount: Int,
        backFrameCount: Int,
        audioSampleCount: Int,
        frontVideoURL: URL,
        backVideoURL: URL,
        audioURL: URL?,
        audioStems: [DualCaptureAudioStem] = [],
        recordingConfiguration: DualRecordingConfiguration? = nil,
        audioRoutingPlan: DualAspectAudioRoutingPlan? = nil,
        audioOutputs: DualCaptureAudioOutputManifest? = nil,
        commonEpoch: UInt64? = nil,
        sourcePolicy: DualAspectSourcePolicy? = nil,
        resultRoles: [String]? = nil,
        appliedConfiguration: DualAspectCaptureReadback? = nil
    ) {
        self.commonStartSeconds = commonStartSeconds
        self.frontFirstSampleSeconds = frontFirstSampleSeconds
        self.backFirstSampleSeconds = backFirstSampleSeconds
        self.audioFirstSampleSeconds = audioFirstSampleSeconds
        self.frontFrameCount = frontFrameCount
        self.backFrameCount = backFrameCount
        self.audioSampleCount = audioSampleCount
        self.frontVideoURL = frontVideoURL
        self.backVideoURL = backVideoURL
        self.audioURL = audioURL
        self.audioStems = audioStems
        self.recordingConfiguration = recordingConfiguration
        self.audioRoutingPlan = audioRoutingPlan
        self.audioOutputs = audioOutputs
        self.commonEpoch = commonEpoch
        self.sourcePolicy = sourcePolicy
        self.resultRoles = resultRoles
        self.appliedConfiguration = appliedConfiguration
    }

    var frontOffsetSeconds: Double {
        frontFirstSampleSeconds - commonStartSeconds
    }

    var backOffsetSeconds: Double {
        backFirstSampleSeconds - commonStartSeconds
    }

    /// Writes the optional per-take sidecar. Capture results remain usable when
    /// this diagnostic file cannot be persisted; the returned manifest and
    /// media URLs are held independently of this write.
    @discardableResult
    func writeSidecar(in directory: URL) -> Bool {
        let sidecarURL = directory.appendingPathComponent("sync.json")
        do {
            let data = try CameraPrivacySanitizer.sanitizedJSONData(self)
            try data.write(to: sidecarURL, options: .atomic)
            return true
        } catch {
            CameraDiagnostics.shared.record(
                error: error,
                event: "dual_capture_sync_manifest_sidecar_write_failed",
                fields: [
                    "sidecar": sidecarURL.lastPathComponent,
                    "media_urls_retained": "true"
                ]
            )
            return false
        }
    }

    func includingAudioOutputs(
        _ audioOutputs: DualCaptureAudioOutputManifest
    ) -> DualCaptureSyncManifest {
        DualCaptureSyncManifest(
            commonStartSeconds: commonStartSeconds,
            frontFirstSampleSeconds: frontFirstSampleSeconds,
            backFirstSampleSeconds: backFirstSampleSeconds,
            audioFirstSampleSeconds: audioFirstSampleSeconds,
            frontFrameCount: frontFrameCount,
            backFrameCount: backFrameCount,
            audioSampleCount: audioSampleCount,
            frontVideoURL: frontVideoURL,
            backVideoURL: backVideoURL,
            audioURL: audioURL,
            audioStems: audioStems,
            recordingConfiguration: recordingConfiguration,
            audioRoutingPlan: audioRoutingPlan,
            audioOutputs: audioOutputs,
            commonEpoch: commonEpoch,
            sourcePolicy: sourcePolicy,
            resultRoles: resultRoles,
            appliedConfiguration: appliedConfiguration
        )
    }
}

extension DualCaptureRecordingResult {
    var syncManifest: DualCaptureSyncManifest {
        DualCaptureSyncManifest(
            commonStartSeconds: commonStartSeconds,
            frontFirstSampleSeconds: frontFirstSampleSeconds,
            backFirstSampleSeconds: backFirstSampleSeconds,
            audioFirstSampleSeconds: audioFirstSampleSeconds,
            frontFrameCount: frontFrameCount,
            backFrameCount: backFrameCount,
            audioSampleCount: audioSampleCount,
            frontVideoURL: frontVideoURL,
            backVideoURL: backVideoURL,
            audioURL: audioURL,
            audioStems: audioStems,
            recordingConfiguration: recordingConfiguration
        )
    }
}

struct DualCaptureTake: Equatable, Sendable {
    let frontVideoURL: URL
    let backVideoURL: URL
    let audioURL: URL?
    let audioStemURLs: [URL]
    let stagingAudioFilesByRouteID: [String: URL]
    let manifest: DualCaptureSyncManifest
    let readback: DualCaptureTakeReadback?
    var frontHorizonVideoURL: URL? = nil
    var backHorizonVideoURL: URL? = nil
    /// Source capture-clock PTS corresponding to time zero in each corrected
    /// role movie. Retain these offsets when composing role outputs so
    /// differing motion-readiness times do not shift the cameras out of sync.
    var frontHorizonFirstSourceSeconds: Double? = nil
    var backHorizonFirstSourceSeconds: Double? = nil
    var horizonOutputErrors: [String: String] = [:]
    var realtimePiPVideoURL: URL? = nil
    var realtimePiPFailure: String? = nil
    /// Host-clock timestamp of the first encoded realtime PiP video frame.
    /// Used to align the live-composed video track with the take's common
    /// capture timeline when its provisional audio is replaced after capture.
    var realtimePiPHostStartSeconds: Double? = nil
    var compositionVideoBitRate: Int? = nil
    /// LUTLIVE1101: both leveled role movies were graded live while recording.
    var horizonLUTBakedLive = false
    /// MULTILUT1103: every frame of the live composite took the look while recording.
    var framesLUTBakedLive = false
    /// REVIEW1117-SAVE Q1: at least one frame of a sensor file took the look while recording, though not every frame
    /// did. Grading those files again would put the look twice on the frames already graded (single camera rule).
    var framesLUTGradedAny = false
}

/// REVIEW1117-SAVE Q1: what a Multi Camera take's live look grading covered, from the two sides' frame counts.
enum LiveLUTGradeCoverage {
    /// Every frame of both sides took the look: the live composite is a final file.
    static func isComplete(_ counts: [(graded: Int, missed: Int)]) -> Bool {
        counts.count == 2 && counts.allSatisfy { $0.graded > 0 && $0.missed == 0 }
    }
    /// Any frame took the look: the sensor files must not be graded a second time.
    static func gradedAny(_ counts: [(graded: Int, missed: Int)]) -> Bool {
        counts.contains { $0.graded > 0 }
    }
}

struct DualCaptureAudioOutputSource: Codable, Equatable, Sendable {
    let routeID: String
    let role: DualCaptureAudioRole
    let sourceURL: URL
}

struct DualCaptureAudioRenderPlan: Codable, Equatable, Sendable {
    let baseManifest: DualCaptureSyncManifest
    let plannedRouteIDs: [String]
    let deliveredRouteIDs: [String]
    let unusedRouteSources: [DualCaptureAudioOutputSource]
    let finalMixSources: [DualCaptureAudioOutputSource]
    let finalMixMovieURL: URL
    let exportedWAVURLs: [String: URL]
}

extension DualCaptureTake {
    /// Time-zero location for each corrected role movie on the raw take's
    /// common capture timeline. PiP composition should insert each corrected
    /// movie at this offset instead of placing both at zero.
    var horizonTimelineOffsetsFromCommonStart: [DualCaptureCameraSide: Double] {
        var offsets: [DualCaptureCameraSide: Double] = [:]
        if let sourcePTS = frontHorizonFirstSourceSeconds {
            let offset = sourcePTS - manifest.commonStartSeconds
            if offset.isFinite { offsets[.front] = offset }
        }
        if let sourcePTS = backHorizonFirstSourceSeconds {
            let offset = sourcePTS - manifest.commonStartSeconds
            if offset.isFinite { offsets[.back] = offset }
        }
        return offsets
    }

    var finalMixAudioSources: [DualCaptureAudioOutputSource] {
        let configuredRouteIDs = manifest.recordingConfiguration?.audio.finalMixRouteIDs ?? []
        let desiredRouteIDs = configuredRouteIDs.isEmpty
            ? manifest.audioStems.map(\.routeID)
            : configuredRouteIDs
        let stemByRouteID = Dictionary(manifest.audioStems.map {
            ($0.routeID, $0)
        }, uniquingKeysWith: { first, _ in first })
        var seenURLs = Set<URL>()
        return desiredRouteIDs.compactMap { routeID in
            guard let stem = stemByRouteID[routeID] else { return nil }
            let sourceURL: URL? = if let stagingURL = stagingAudioFilesByRouteID[routeID] {
                stagingURL
            } else if let fileURL = stem.fileURL {
                fileURL
            } else {
                switch stem.role {
                case .frontCamera, .aggregate: frontVideoURL
                case .backCamera: backVideoURL
                case .unused: nil
                }
            }
            guard let sourceURL, seenURLs.insert(sourceURL).inserted else { return nil }
            return DualCaptureAudioOutputSource(
                routeID: routeID,
                role: stem.role,
                sourceURL: sourceURL
            )
        }
    }

    var exportedPerRouteWAVURLs: [URL] {
        Array(exportedPerRouteWAVs.values).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    var exportedPerRouteWAVs: [String: URL] {
        guard manifest.recordingConfiguration?.audio.savePerRouteWAV == true else { return [:] }
        let routeOrder = manifest.recordingConfiguration?.audio.finalMixRouteIDs ?? []
        let stemByRouteID = Dictionary(manifest.audioStems.map {
            ($0.routeID, $0)
        }, uniquingKeysWith: { first, _ in first })
        let orderedStems = routeOrder.isEmpty
            ? manifest.audioStems
            : routeOrder.compactMap { stemByRouteID[$0] }
        return Dictionary(orderedStems.compactMap { stem in
            stem.fileURL.map { (stem.routeID, $0) }
        }, uniquingKeysWith: { first, _ in first })
    }

    var audioRenderPlan: DualCaptureAudioRenderPlan {
        let deliveredRouteIDs = Self.uniqueRouteIDs(manifest.audioStems.map(\.routeID))
        let configuredRouteIDs = manifest.recordingConfiguration?.audio.finalMixRouteIDs ?? []
        let plannedRouteIDs = configuredRouteIDs.isEmpty
            ? deliveredRouteIDs
            : Self.uniqueRouteIDs(configuredRouteIDs)
        let unusedRouteSources: [DualCaptureAudioOutputSource] = manifest.audioStems.compactMap { stem in
            guard stem.role == .unused,
                  let sourceURL = stagingAudioFilesByRouteID[stem.routeID] else { return nil }
            return DualCaptureAudioOutputSource(
                routeID: stem.routeID,
                role: stem.role,
                sourceURL: sourceURL
            )
        }
        return DualCaptureAudioRenderPlan(
            baseManifest: manifest,
            plannedRouteIDs: plannedRouteIDs,
            deliveredRouteIDs: deliveredRouteIDs,
            unusedRouteSources: unusedRouteSources,
            finalMixSources: finalMixAudioSources,
            finalMixMovieURL: frontVideoURL.deletingLastPathComponent()
                .appendingPathComponent("final-mix-white.mov"),
            exportedWAVURLs: exportedPerRouteWAVs
        )
    }

    private static func uniqueRouteIDs(_ routeIDs: [String]) -> [String] {
        var seen = Set<String>()
        return routeIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

struct DualCaptureTrackReadback: Equatable, Sendable {
    let encodedWidth: Int
    let encodedHeight: Int
    let nominalFrameRate: Double
    let measuredFrameRate: Double
    let durationSeconds: Double
    let videoSampleCount: Int
    let audioSampleCount: Int
    let audioTrackCount: Int
    let videoEndSeconds: Double
    let videoDecode: Bool
}

struct DualCaptureTakeReadback: Equatable, Sendable {
    let front: DualCaptureTrackReadback
    let back: DualCaptureTrackReadback
    let audioStemCount: Int
    let audioStemSampleCount: Int
    let deliveredFrames: Int
    let droppedFrames: Int
    let droppedFrameReasons: [String: Int]
    let encoderBackPressure: Double
    let audioWriterBackPressure: Double
}

struct DualCaptureVideoConfiguration: Codable, Hashable, Sendable {
    let resolution: CaptureVideoResolution
    let frameRate: Double
    let mainPane: DualCaptureCameraSide
    let frontResolution: CaptureVideoResolution?
    let frontFrameRate: Double?
    let backResolution: CaptureVideoResolution?
    let backFrameRate: Double?
    let codec: CaptureVideoCodec
    let hdrEnabled: Bool
    let performancePolicy: VideoPerformancePolicy
    let encodingQuality: VideoEncodingQualityFloor
    let encoderTopology: DualEncoderTopology
    let processingMode: MultiCamProcessingMode

    private enum CodingKeys: String, CodingKey {
        case resolution
        case frameRate
        case mainPane
        case frontResolution
        case frontFrameRate
        case backResolution
        case backFrameRate
        case codec
        case hdrEnabled
        case performancePolicy
        case encodingQuality
        case encoderTopology
        case processingMode
    }

    init(
        resolution: CaptureVideoResolution,
        frameRate: Double,
        frontResolution: CaptureVideoResolution? = nil,
        frontFrameRate: Double? = nil,
        backResolution: CaptureVideoResolution? = nil,
        backFrameRate: Double? = nil,
        codec: CaptureVideoCodec,
        hdrEnabled: Bool = false,
        performancePolicy: VideoPerformancePolicy = .automatic,
        encodingQuality: VideoEncodingQualityFloor = .high,
        encoderTopology: DualEncoderTopology = .automatic,
        processingMode: MultiCamProcessingMode = .hardwareOnly,
        mainPane: DualCaptureCameraSide = .back
    ) {
        self.resolution = resolution
        self.frameRate = frameRate
        self.mainPane = mainPane
        self.frontResolution = frontResolution
        self.frontFrameRate = frontFrameRate
        self.backResolution = backResolution
        self.backFrameRate = backFrameRate
        self.codec = codec
        self.hdrEnabled = hdrEnabled
        self.performancePolicy = performancePolicy
        self.encodingQuality = encodingQuality
        self.encoderTopology = encoderTopology
        self.processingMode = processingMode
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            resolution: try values.decode(CaptureVideoResolution.self, forKey: .resolution),
            frameRate: try values.decode(Double.self, forKey: .frameRate),
            frontResolution: try values.decodeIfPresent(CaptureVideoResolution.self, forKey: .frontResolution),
            frontFrameRate: try values.decodeIfPresent(Double.self, forKey: .frontFrameRate),
            backResolution: try values.decodeIfPresent(CaptureVideoResolution.self, forKey: .backResolution),
            backFrameRate: try values.decodeIfPresent(Double.self, forKey: .backFrameRate),
            codec: try values.decode(CaptureVideoCodec.self, forKey: .codec),
            hdrEnabled: try values.decode(Bool.self, forKey: .hdrEnabled),
            performancePolicy: try values.decode(VideoPerformancePolicy.self, forKey: .performancePolicy),
            encodingQuality: try values.decode(VideoEncodingQualityFloor.self, forKey: .encodingQuality),
            encoderTopology: try values.decode(DualEncoderTopology.self, forKey: .encoderTopology),
            processingMode: try values.decodeIfPresent(MultiCamProcessingMode.self, forKey: .processingMode)
                ?? .hardwareOnly,
            mainPane: try values.decodeIfPresent(DualCaptureCameraSide.self, forKey: .mainPane) ?? .back
        )
    }

    func resolution(for side: DualCaptureCameraSide) -> CaptureVideoResolution {
        switch side {
        case .front: frontResolution ?? resolution
        case .back: backResolution ?? resolution
        }
    }

    func frameRate(for side: DualCaptureCameraSide) -> Double {
        switch side {
        case .front: frontFrameRate ?? frameRate
        case .back: backFrameRate ?? frameRate
        }
    }

    static let default1080p30 = DualCaptureVideoConfiguration(
        resolution: .hd1080,
        frameRate: 30,
        codec: .hevc,
        hdrEnabled: false,
        performancePolicy: .automatic,
        encodingQuality: .high,
        encoderTopology: .automatic,
        processingMode: .hardwareOnly
    )
}

struct DualCaptureVideoOption: Hashable, Sendable {
    let resolution: CaptureVideoResolution
    let frameRate: Double
    let width: Int
    let height: Int
}

struct DualCaptureVideoOptionsSnapshot: Sendable {
    let common: [DualCaptureVideoOption]
    let front: [DualCaptureVideoOption]
    let back: [DualCaptureVideoOption]
}

struct DualCaptureAppliedVideoConfiguration: Codable, Equatable, Sendable {
    let requested: DualCaptureVideoConfiguration
    let applied: DualCaptureVideoConfiguration
    let frontWidth: Int
    let frontHeight: Int
    let backWidth: Int
    let backHeight: Int
    let didFallback: Bool
    let frontFormatID: String?
    let backFormatID: String?
    let frontFrameRate: Double?
    let backFrameRate: Double?
    let fallbackReasons: [String]

    var fallbackReason: String? { fallbackReasons.first }

    var hasRequestedFormatMismatch: Bool {
        [DualCaptureCameraSide.front, .back].contains { side in
            let resolution = requested.resolution(for: side)
            return (!resolution.isAutomatic && resolution != applied.resolution(for: side))
                || abs(requested.frameRate(for: side) - applied.frameRate(for: side)) > 0.1
        }
    }

    init(
        requested: DualCaptureVideoConfiguration,
        applied: DualCaptureVideoConfiguration,
        frontWidth: Int,
        frontHeight: Int,
        backWidth: Int,
        backHeight: Int,
        didFallback: Bool,
        frontFormatID: String? = nil,
        backFormatID: String? = nil,
        frontFrameRate: Double? = nil,
        backFrameRate: Double? = nil,
        fallbackReasons: [String] = []
    ) {
        self.requested = requested
        self.applied = applied
        self.frontWidth = frontWidth
        self.frontHeight = frontHeight
        self.backWidth = backWidth
        self.backHeight = backHeight
        self.didFallback = didFallback
        self.frontFormatID = frontFormatID
        self.backFormatID = backFormatID
        self.frontFrameRate = frontFrameRate
        self.backFrameRate = backFrameRate
        self.fallbackReasons = fallbackReasons
    }

    func captureContract(
        assignedAudioRouteIDs: [String],
        finalMixRouteIDs: [String] = [],
        savesPerRouteWAV: Bool,
        storagePolicy: CaptureOutputStoragePolicy
    ) -> DualRecordingConfiguration {
        let colorSpace = applied.hdrEnabled ? "ITU-R BT.2020 HLG" : nil
        return DualRecordingConfiguration(
            front: CaptureFormatDescriptor(
                width: frontWidth,
                height: frontHeight,
                frameRate: frontFrameRate ?? applied.frameRate(for: .front),
                codec: applied.codec.rawValue,
                colorSpace: colorSpace
            ),
            back: CaptureFormatDescriptor(
                width: backWidth,
                height: backHeight,
                frameRate: backFrameRate ?? applied.frameRate(for: .back),
                codec: applied.codec.rawValue,
                colorSpace: colorSpace
            ),
            audio: AudioMixProfile(
                assignedRouteIDs: assignedAudioRouteIDs,
                finalMixRouteIDs: finalMixRouteIDs,
                savePerRouteWAV: savesPerRouteWAV,
                preserveAllSpeech: true
            ),
            storagePolicy: storagePolicy
        )
    }
}
