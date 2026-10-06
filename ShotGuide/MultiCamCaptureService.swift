@preconcurrency import AVFoundation
import CameraCore
import CameraMediaProcessing
import CameraPreviewKit
import CameraHardwareKit
import CoreMedia
import CoreImage
import DeviceHealthKit
import DualCameraEngine
import MultiCameraModes
import MultiCameraRuntime
import MultiCameraModeRuntime
import MultiCameraRecordingPolicy
import DualAspectModeRuntime
import Foundation
import Metal
import SensorEngine
import VideoModes
import VideoModeRuntime
import VideoToolbox

extension CameraSensorDriver: MultiCameraPreviewFrameSink {}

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
        let stemByRouteID = Dictionary(uniqueKeysWithValues: manifest.audioStems.map {
            ($0.routeID, $0)
        })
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
        let stemByRouteID = Dictionary(uniqueKeysWithValues: manifest.audioStems.map {
            ($0.routeID, $0)
        })
        let orderedStems = routeOrder.isEmpty
            ? manifest.audioStems
            : routeOrder.compactMap { stemByRouteID[$0] }
        return Dictionary(uniqueKeysWithValues: orderedStems.compactMap { stem in
            stem.fileURL.map { (stem.routeID, $0) }
        })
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

private extension CaptureVideoResolution {
    var multiCameraRuntimeValue: MultiCameraCaptureResolution {
        MultiCameraCaptureResolution(width: width, height: height)
    }
}

private extension CaptureVideoCodec {
    var multiCameraRuntimeValue: MultiCameraCaptureCodec {
        switch self {
        case .h264: .h264
        case .hevc: .hevc
        case .proRes422: .proRes422
        case .av1Experimental: .av1Experimental
        }
    }
}

private extension MultiCamProcessingMode {
    var multiCameraRuntimeValue: MultiCameraPreviewProcessingMode {
        switch self {
        case .hardwareOnly: .hardwareOnly
        case .softwareAndHardware: .softwareAndHardware
        }
    }
}

private extension DualCaptureVideoConfiguration {
    var multiCameraRuntimeValue: MultiCameraCaptureConfiguration {
        MultiCameraCaptureConfiguration(
            resolution: resolution.multiCameraRuntimeValue,
            frameRate: frameRate,
            frontResolution: frontResolution?.multiCameraRuntimeValue,
            frontFrameRate: frontFrameRate,
            backResolution: backResolution?.multiCameraRuntimeValue,
            backFrameRate: backFrameRate,
            codec: codec.multiCameraRuntimeValue,
            hdrEnabled: hdrEnabled,
            performancePolicy: performancePolicy,
            encodingQuality: encodingQuality,
            encoderTopology: encoderTopology,
            processingMode: processingMode.multiCameraRuntimeValue,
            mainPane: mainPane
        )
    }
}

private extension MultiCameraCaptureConfiguration {
    var dualCaptureValue: DualCaptureVideoConfiguration {
        DualCaptureVideoConfiguration(
            resolution: CaptureVideoResolution(width: resolution.width, height: resolution.height),
            frameRate: frameRate,
            frontResolution: frontResolution.map {
                CaptureVideoResolution(width: $0.width, height: $0.height)
            },
            frontFrameRate: frontFrameRate,
            backResolution: backResolution.map {
                CaptureVideoResolution(width: $0.width, height: $0.height)
            },
            backFrameRate: backFrameRate,
            codec: codec.dualCaptureValue,
            hdrEnabled: hdrEnabled,
            performancePolicy: performancePolicy,
            encodingQuality: encodingQuality,
            encoderTopology: encoderTopology,
            processingMode: processingMode.dualCaptureValue,
            mainPane: mainPane
        )
    }
}

private extension MultiCameraCaptureCodec {
    var dualCaptureValue: CaptureVideoCodec {
        switch self {
        case .h264: .h264
        case .hevc: .hevc
        case .proRes422: .proRes422
        case .av1Experimental: .av1Experimental
        }
    }
}

private extension MultiCameraPreviewProcessingMode {
    var dualCaptureValue: MultiCamProcessingMode {
        switch self {
        case .hardwareOnly: .hardwareOnly
        case .softwareAndHardware: .softwareAndHardware
        }
    }
}

private extension DualCaptureVideoOption {
    var multiCameraRuntimeValue: MultiCameraVideoOption {
        MultiCameraVideoOption(
            resolution: resolution.multiCameraRuntimeValue,
            frameRate: frameRate,
            width: width,
            height: height
        )
    }
}

private extension MultiCameraVideoOption {
    var dualCaptureValue: DualCaptureVideoOption {
        DualCaptureVideoOption(
            resolution: CaptureVideoResolution(width: resolution.width, height: resolution.height),
            frameRate: frameRate,
            width: width,
            height: height
        )
    }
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

private func publicCameraMetadataFields(for device: AVCaptureDevice?) -> [String: String] {
    guard let device else { return [:] }
    return [
        "cameraPosition": device.position == .front ? "front" : "back",
        "cameraDeviceType": device.deviceType.rawValue,
        "cameraModelID": device.modelID
    ]
}

private func dualCaptureMetadataItems(
    snapshot: CaptureMetadataSnapshot?,
    cameraFields: [String: String],
    role: String
) -> ([String: String]) -> [AVMetadataItem] {
    { additionalFields in
        guard let snapshot else { return [] }
        let fields = cameraFields.merging(["cameraRole": role]) { current, _ in current }
        return snapshot.addingMediaFields(fields)
            .addingMediaFields(additionalFields)
            .quickTimeMetadataItems
    }
}

private typealias ConfiguredDualCaptureAudioRoute = MultiCameraConfiguredAudioRoute

private final class MultiCamHorizonOutputState: @unchecked Sendable {
    private let lock = NSLock()
    private var storedFailure: String?

    var failure: String? {
        lock.lock()
        defer { lock.unlock() }
        return storedFailure
    }

    @discardableResult
    func fail(_ reason: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard storedFailure == nil else { return false }
        storedFailure = reason
        return true
    }
}

/// Public-API front/rear capture service. It is intentionally separate from
/// CameraCaptureService so single-camera mode keeps its existing graph and
/// lifecycle. The UI can opt into this service only after checking the report.
typealias MultiCamOperationCheckpoint = @Sendable () async throws -> Void

actor MultiCamCaptureService {
    nonisolated let session: AVCaptureMultiCamSession
    nonisolated let frontSensorDriver = CameraSensorDriver(bufferLimit: 1, diagnosticLabel: "multicam_front")
    nonisolated let backSensorDriver = CameraSensorDriver(bufferLimit: 1, diagnosticLabel: "multicam_back")

    private let graph: MultiCameraCaptureGraphRuntime
    private var frontOutput: AVCaptureVideoDataOutput { graph.frontOutput }
    private var backOutput: AVCaptureVideoDataOutput { graph.backOutput }
    private var frontQueue: DispatchQueue { graph.frontQueue }
    private var backQueue: DispatchQueue { graph.backQueue }
    private var frontInput: AVCaptureDeviceInput? { graph.frontInput }
    private var backInput: AVCaptureDeviceInput? { graph.backInput }
    private var audioInput: AVCaptureDeviceInput? { graph.audioInput }
    private var audioRoutes: [ConfiguredDualCaptureAudioRoute] { graph.audioRoutes }
    private var frontAudioRouteID: String? { graph.frontAudioRouteID }
    private var backAudioRouteID: String? { graph.backAudioRouteID }
    private var audioWaveformMeter: AudioWaveformMeter?
    private var delegates: [NSObject] = []
    private var frontVideoDelegate: MultiCameraSampleBufferDelegate?
    private var backVideoDelegate: MultiCameraSampleBufferDelegate?
    private var recorder: DualCaptureRecordingCoordinator?
    private var isFinishingRecording = false
    private var recordingFinalizationWaiters: [CheckedContinuation<Void, Never>] = []
    // ACTPER1005: a resumed stop/reset still owns teardown after the recording
    // finalizer returns. Keep new graph starts behind the whole teardown.
    private var pendingGraphTeardownCount = 0
    private var graphTeardownWaiters: [CheckedContinuation<Void, Never>] = []
    private var realtimePiPRecorder: (any RealtimePiPRecordingSink)?
    private var realtimePiPStartFailure: String?
    private var compositionVideoBitRate: Int?
    private var horizonProcessors: [DualCaptureCameraSide: HorizonLockFrameProcessor] = [:]
    private var horizonRecorders: [DualCaptureCameraSide: HorizonLockRecorder] = [:]
    private var horizonOutputStates: [DualCaptureCameraSide: MultiCamHorizonOutputState] = [:]
    private var horizonGeneration: UInt64 = 0
    private var horizonMode: HorizonLockMode = .off
    private var horizonMirroredBySide: [DualCaptureCameraSide: Bool] = [:]
    private var horizonCaptureRotationDegrees: Double?
    private var finishedHorizonURLs: [DualCaptureCameraSide: URL] = [:]
    private var horizonOutputErrors: [String: String] = [:]
    private var configured: Bool { graph.isConfigured }
    private var isRecording = false
    private var requestedVideoConfiguration = DualCaptureVideoConfiguration.default1080p30
    private var appliedVideoConfiguration: DualCaptureAppliedVideoConfiguration?
    private var formatPlanCache = MultiCamFormatPlanCache()
    private var lastFormatPlanCacheHit = false
    private var requestedFrontDeviceID: String?
    private var requestedBackDeviceID: String?
    private var requestedStabilization: VideoConnectionStabilizationPreference = .off
    private var recordingRotationAngle: CGFloat = 90
    private var physicalOrientation = CameraPhysicalOrientation.portrait
    private var frontRotationOverride: Double?
    private var backRotationOverride: Double?
    private var orientationEpoch: UInt64 = 0
    private let sensorOrientationRegistry = SensorOrientationRegistry()
    private var receivedMemoryWarning = false
    private var cancelledOperationRestart: Task<Void, Never>?
    private let resourceGovernor = DeviceHealthPolicy()
    private let formatRecoveryPolicy = DualCaptureFormatRecoveryPolicy()
    private let frameTelemetry = MultiCameraFrameTelemetry()
    private var previewConnectionAttachments: [UUID: [AVCaptureConnection]] = [:]

    init() {
        let graph = MultiCameraCaptureGraphRuntime { event, fields in
            CameraDiagnostics.shared.record(event, fields: fields)
        }
        self.graph = graph
        session = graph.session
    }

    /// Starts or stops one software Horizon Lock processor per live sensor.
    /// Hardware-only remains the capture default; callers invoke this only for
    /// an explicit software-plus-hardware request.
    @discardableResult
    func configureHorizonLock(
        settings: ShotGuideCaptureSettings,
        activationHostSeconds: Double? = nil
    ) throws -> [DualCaptureCameraSide: HorizonLockMotionReadiness] {
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0 else {
            throw CaptureError.alreadyRecording
        }
        horizonGeneration &+= 1
        stopHorizonProcessors()
        horizonMode = settings.horizonLockMode
        horizonMirroredBySide = [
            .front: frontInput?.device.position == .front && settings.mirrorFrontCamera,
            .back: backInput?.device.position == .front && settings.mirrorFrontCamera
        ]
        horizonCaptureRotationDegrees = settings.horizonLockCaptureOrientation.map {
            Double($0.videoRotationAngle)
        }
        guard settings.horizonLockMode.isEnabled else {
            installHorizonPreviewDelegatesIfNeeded()
            return [:]
        }
        guard configured else {
            horizonMode = .off
            horizonCaptureRotationDegrees = nil
            throw CaptureError.notConfigured
        }

        let timestamp = activationHostSeconds
            ?? CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
        let front = HorizonLockFrameProcessor(
            mode: settings.horizonLockMode,
            responsiveness: settings.horizonLockResponsiveness,
            translationEnabled: false,
            rollEnabled: true
        )
        let back = HorizonLockFrameProcessor(
            mode: settings.horizonLockMode,
            responsiveness: settings.horizonLockResponsiveness,
            translationEnabled: false,
            rollEnabled: true
        )
        do {
            // lock360 latches its reference at start. Seed both sensor bases
            // first; a later setOrientation intentionally cannot rebase it.
            let frontRotation = resolvedHorizonCaptureRotationDegrees(for: .front)
            let backRotation = resolvedHorizonCaptureRotationDegrees(for: .back)
            front.setOrientation(
                baseRotationDegrees: portraitSensorRotationDegrees(for: .front) - frontRotation,
                mirrored: horizonMirroredBySide[.front] ?? false,
                effectiveHostTimestamp: timestamp
            )
            back.setOrientation(
                baseRotationDegrees: portraitSensorRotationDegrees(for: .back) - backRotation,
                mirrored: horizonMirroredBySide[.back] ?? false,
                effectiveHostTimestamp: timestamp
            )
            try front.start()
            try back.start()
            horizonProcessors = [.front: front, .back: back]
            installHorizonPreviewDelegatesIfNeeded()
        } catch {
            front.stop()
            back.stop()
            horizonMode = .off
            installHorizonPreviewDelegatesIfNeeded()
            throw error
        }
        CameraDiagnostics.shared.record("multicam_horizon_processors_started", fields: [
            "mode": settings.horizonLockMode.rawValue,
            "front_rotation": String(frontSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees ?? 90),
            "back_rotation": String(backSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees ?? 90),
            "front_mirrored": String(horizonMirroredBySide[.front] ?? false),
            "back_mirrored": String(horizonMirroredBySide[.back] ?? false),
            "front_readiness": front.readiness.rawValue,
            "back_readiness": back.readiness.rawValue,
            "generation": String(horizonGeneration)
        ])
        return [.front: front.readiness, .back: back.readiness]
    }

    func horizonLockReadiness() -> [DualCaptureCameraSide: HorizonLockMotionReadiness] {
        Dictionary(uniqueKeysWithValues: horizonProcessors.map { ($0.key, $0.value.readiness) })
    }

    private func stopHorizonProcessors() {
        horizonProcessors.values.forEach { $0.stop() }
        horizonProcessors.removeAll(keepingCapacity: false)
    }

    private func installHorizonPreviewDelegatesIfNeeded() {
        guard configured, !isRecording else { return }
        frontVideoDelegate?.stopAcceptingVideoCallbacks()
        backVideoDelegate?.stopAcceptingVideoCallbacks()
        let processors = horizonProcessors
        let generation = horizonGeneration
        if horizonMode.isEnabled,
           let frontProcessor = processors[.front],
           let backProcessor = processors[.back] {
            let processorForSide: (DualCaptureCameraSide) -> MultiCameraHorizonFrameProcessor = { side in
                let processor = side == .front ? frontProcessor : backProcessor
                return { sampleBuffer, callbackSide, callbackGeneration in
                    guard callbackSide == side, callbackGeneration == generation else {
                        return .failed("stale_horizon_generation")
                    }
                    let previousRenderedCount = processor.renderedFrameCount
                    guard let frame = processor.process(sampleBuffer),
                          processor.renderedFrameCount > previousRenderedCount else {
                        return .failed("frame_not_leveled_\(processor.readiness.rawValue)")
                    }
                    return .corrected(frame.sampleBuffer)
                }
            }
            let statusHandler: MultiCameraHorizonFrameStatusHandler = { side, callbackGeneration, corrected, reason in
                guard callbackGeneration == generation else { return }
                CameraDiagnostics.shared.record("multicam_horizon_preview_frame", fields: [
                    "side": side.rawValue,
                    "generation": String(callbackGeneration),
                    "corrected": String(corrected),
                    "reason": reason ?? "rendered"
                ])
            }
            let frontDelegate = MultiCameraSampleBufferDelegate(
                side: .front,
                frameTelemetry: frameTelemetry,
                previewFrameSink: frontSensorDriver,
                horizonFrameProcessor: processorForSide(.front),
                horizonFrameStatusHandler: statusHandler,
                horizonGeneration: generation,
                recordDiagnostic: { event, fields in
                    CameraDiagnostics.shared.record(event, fields: fields)
                }
            )
            let backDelegate = MultiCameraSampleBufferDelegate(
                side: .back,
                frameTelemetry: frameTelemetry,
                previewFrameSink: backSensorDriver,
                horizonFrameProcessor: processorForSide(.back),
                horizonFrameStatusHandler: statusHandler,
                horizonGeneration: generation,
                recordDiagnostic: { event, fields in
                    CameraDiagnostics.shared.record(event, fields: fields)
                }
            )
            frontVideoDelegate = frontDelegate
            backVideoDelegate = backDelegate
            frontOutput.setSampleBufferDelegate(frontDelegate, queue: frontQueue)
            backOutput.setSampleBufferDelegate(backDelegate, queue: backQueue)
        } else {
            frontVideoDelegate = nil
            backVideoDelegate = nil
            frontOutput.setSampleBufferDelegate(frontSensorDriver, queue: frontQueue)
            backOutput.setSampleBufferDelegate(backSensorDriver, queue: backQueue)
        }
        frontQueue.sync {}
        backQueue.sync {}
        installAudioWaveformDelegates()
    }

    func attachPreviewConnections(
        frontLayer: AVCaptureVideoPreviewLayer,
        backLayer: AVCaptureVideoPreviewLayer
    ) -> UUID? {
        guard !Task.isCancelled, configured, session.isRunning else { return nil }
        let connections = graph.attachPreviewConnections(frontLayer: frontLayer, backLayer: backLayer)
        let replacedIDs = previewConnectionAttachments.compactMap { id, existingConnections in
            existingConnections.contains { connection in
                guard let layer = connection.videoPreviewLayer else { return false }
                return layer === frontLayer || layer === backLayer
            } ? id : nil
        }
        for id in replacedIDs {
            previewConnectionAttachments[id] = nil
        }
        guard !connections.isEmpty else { return nil }
        let id = UUID()
        previewConnectionAttachments[id] = connections
        for connection in connections {
            applyNativePreviewStabilization(to: connection)
        }
        return id
    }

    /// Logical slots are independent from AVCaptureDevice.Position. This
    /// keeps preview attachment correct for rear/rear and shared-input pairs.
    func configuredDeviceIDs() -> (front: String?, back: String?) {
        graph.configuredDeviceIDs
    }

    func detachPreviewConnections(attachmentID: UUID) {
        guard let connections = previewConnectionAttachments.removeValue(forKey: attachmentID) else { return }
        graph.detachPreviewConnections(connections)
    }

    func setAudioWaveformMeter(_ meter: AudioWaveformMeter) {
        audioWaveformMeter = meter
        if configured, !isRecording {
            installAudioWaveformDelegates()
        }
    }

    func capabilityReport(
        frontDeviceID: String? = nil,
        backDeviceID: String? = nil
    ) -> DualCaptureCapabilityReport {
        let explicitDeviceSelection = frontDeviceID != nil || backDeviceID != nil
        let discovery = discoverCameraPair(
            preferredFrontDeviceID: frontDeviceID ?? requestedFrontDeviceID,
            preferredBackDeviceID: backDeviceID ?? requestedBackDeviceID
        )
        let front = explicitDeviceSelection ? discovery.front : frontInput?.device ?? discovery.front
        let back = explicitDeviceSelection ? discovery.back : backInput?.device ?? discovery.back
        let frontVideoCapability = front.map { device in
            Self.streamCapability(
                for: device,
                inventory: Self.MultiCamFormatInventory(device: device)
            )
        }
        let backVideoCapability = back.map { device in
            Self.streamCapability(
                for: device,
                inventory: Self.MultiCamFormatInventory(device: device)
            )
        }
        let canAddOutputs = (front != nil && back != nil)
            && (configured || (session.canAddOutput(frontOutput) && session.canAddOutput(backOutput)))
        let resourceCosts = graph.resourceCostSnapshot()
        let base: DualCaptureCapabilityReport
        if !discovery.isSupportedPair {
            base = .unavailable("선택한 MultiCam 센서 조합은 동시에 사용할 수 없습니다.")
        } else {
            let decision = DualCaptureSupportPolicy.evaluate(
                isMultiCamSupported: AVCaptureMultiCamSession.isMultiCamSupported,
                hasFrontCamera: front != nil,
                hasBackCamera: back != nil,
                canAddIndependentOutputs: canAddOutputs,
                supportsAudio: CameraHardwareDiscovery.defaultAudioDevice() != nil,
                hardwareCost: configured ? resourceCosts.hardwareCost : nil,
                systemPressureCost: configured ? resourceCosts.systemPressureCost : nil
            )
            let reason: String?
            switch decision.issue {
            case .multiCameraUnavailable:
                reason = "이 기기는 멀티캠을 지원하지 않습니다."
            case .camerasMissing:
                reason = "전면과 후면 카메라가 모두 필요합니다."
            case .independentOutputsUnavailable:
                reason = "동시 영상 출력을 구성할 수 없습니다."
            case .hardwareCostExceeded:
                reason = "카메라 하드웨어 비용이 한도를 초과합니다."
            case .systemPressureExceeded:
                reason = "현재 시스템 압력으로 멀티캠을 시작할 수 없습니다."
            case .audioUnavailable:
                reason = "마이크 없이 영상만 사용할 수 있습니다."
            case nil:
                reason = nil
            }
            base = decision.isSupported ? DualCaptureCapabilityReport(
                isSupported: true,
                frontCameraID: nil,
                backCameraID: nil,
                frontCameraName: nil,
                backCameraName: nil,
                supportsAudio: decision.supportsAudio,
                supportsIndependentVideoOutputs: decision.supportsIndependentVideoOutputs,
                hardwareCost: decision.hardwareCost,
                systemPressureCost: decision.systemPressureCost,
                reason: reason
            ) : .unavailable(reason ?? "멀티캠을 시작할 수 없습니다.")
        }
        let report = base.isSupported ? DualCaptureCapabilityReport(
            isSupported: true,
            frontCameraID: front?.uniqueID,
            backCameraID: back?.uniqueID,
            frontCameraName: front?.localizedName,
            backCameraName: back?.localizedName,
            supportsAudio: base.supportsAudio,
            supportsIndependentVideoOutputs: true,
            hardwareCost: resourceCosts.hardwareCost,
            systemPressureCost: resourceCosts.systemPressureCost,
            reason: base.reason,
            frontVideoCapability: frontVideoCapability,
            backVideoCapability: backVideoCapability,
            appliedVideoConfiguration: appliedVideoConfiguration,
            fallbackReasons: appliedVideoConfiguration?.fallbackReasons ?? []
        ) : base
        CameraDiagnostics.shared.record("multicam_capability_report", fields: [
            "is_multicam_supported": String(AVCaptureMultiCamSession.isMultiCamSupported),
            "is_supported": String(report.isSupported),
            "reason": report.reason ?? "none",
            "discovered_devices": discovery.deviceSummary,
            "supported_device_sets": discovery.supportedSetSummary,
            "selected_front": front.map(Self.deviceSummary) ?? "none",
            "selected_back": back.map(Self.deviceSummary) ?? "none",
            "front_format_count": String(frontVideoCapability?.formats.count ?? 0),
            "back_format_count": String(backVideoCapability?.formats.count ?? 0),
            "front_active_format": frontVideoCapability?.activeFormatID ?? "none",
            "back_active_format": backVideoCapability?.activeFormatID ?? "none",
            "front_active_fps": frontVideoCapability?.activeMaximumFrameRate.map { String($0) } ?? "none",
            "back_active_fps": backVideoCapability?.activeMaximumFrameRate.map { String($0) } ?? "none",
            "fallback_reasons": (appliedVideoConfiguration?.fallbackReasons ?? []).joined(separator: ","),
            "hardware_cost": configured ? String(resourceCosts.hardwareCost) : "not_configured",
            "system_pressure_cost": configured ? String(resourceCosts.systemPressureCost) : "not_configured"
        ])
        return report
    }

    func start() async throws -> DualCaptureCapabilityReport {
        try await start(configuration: requestedVideoConfiguration)
    }

    func start(
        configuration: DualCaptureVideoConfiguration,
        frontDeviceID: String? = nil,
        backDeviceID: String? = nil,
        stabilization: VideoConnectionStabilizationPreference? = nil,
        checkpoint: MultiCamOperationCheckpoint = { try Task.checkCancellation() }
    ) async throws -> DualCaptureCapabilityReport {
        cancelledOperationRestart?.cancel()
        cancelledOperationRestart = nil
        try await checkpoint()
        let startupBeganAt = ProcessInfo.processInfo.systemUptime
        lastFormatPlanCacheHit = false
        CameraDiagnostics.shared.record("multicam_start_requested", fields: [
            "is_multicam_supported": String(AVCaptureMultiCamSession.isMultiCamSupported),
            "requested_resolution": configuration.resolution.rawValue,
            "requested_fps": String(configuration.frameRate),
            "requested_codec": configuration.codec.rawValue,
            "requested_front_camera": frontDeviceID ?? "default",
            "requested_back_camera": backDeviceID ?? "default",
            "performance_policy": configuration.performancePolicy.rawValue,
            "encoding_quality": configuration.encodingQuality.rawValue,
            "encoder_topology": configuration.encoderTopology.rawValue,
            "processing_mode": configuration.processingMode.rawValue
        ])
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw CaptureError.unsupported("이 기기는 멀티캠을 지원하지 않습니다.")
        }
        guard configuration.processingMode == .hardwareOnly
            || MTLCreateSystemDefaultDevice() != nil else {
            let error = CaptureError.unsupported(
                "이 기기에서는 SW + HW 멀티카메라 표시를 사용할 수 없습니다. HW only를 선택하세요."
            )
            CameraDiagnostics.shared.record(error: error, event: "multicam_processing_mode_unavailable", fields: [
                "processing_mode": configuration.processingMode.rawValue,
                "reason": "metal_device_unavailable"
            ])
            throw error
        }
        guard configuration.encoderTopology != .hardwareSoftware,
              configuration.encoderTopology != .softwareHardware else {
            throw CaptureError.unsupported(
                "iOS AVAssetWriter 공개 API는 스트림별 HW·SW 인코더 강제 배정을 지원하지 않습니다. 자동 인코더를 사용하세요."
            )
        }
        try await requestAuthorization()
        try await checkpoint()
        guard !isRecording, !isFinishingRecording else { throw CaptureError.alreadyRecording }
        if pendingGraphTeardownCount > 0 {
            await waitForGraphTeardown()
            try Task.checkCancellation()
        }
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0 else {
            throw CaptureError.alreadyRecording
        }
        let previousStabilization = requestedStabilization
        let nextStabilization = stabilization ?? previousStabilization
        var stabilizationCommitted = false
        var stabilizationApplied = false
        defer {
            if !stabilizationCommitted {
                requestedStabilization = previousStabilization
                if stabilizationApplied { applyStabilizationToConnections() }
            }
        }
        let reuseResourceDecision = resourceDecision()
        // MODBEN1002: retain identical concrete sensor streams when only the
        // presentation/main pane changes. Recheck live formats, FPS and costs.
        if configured, session.isRunning,
           frontDeviceID == nil || frontDeviceID == frontInput?.device.uniqueID,
           backDeviceID == nil || backDeviceID == backInput?.device.uniqueID,
           let applied = appliedVideoConfiguration,
           !applied.didFallback,
           !requiresStabilizationFormatUpdate(for: nextStabilization, hdrEnabled: configuration.hdrEnabled),
           MultiCameraSessionConfigurationPolicy.canRetain(
               applied: applied.applied.multiCameraRuntimeValue,
               requested: configuration.multiCameraRuntimeValue,
               constrained: constrainedConfiguration(configuration, decision: reuseResourceDecision).multiCameraRuntimeValue,
               previousRequested: applied.requested.multiCameraRuntimeValue,
               allowAutomaticReuse: !reuseResourceDecision.shouldReduceFrameRate
                   && !reuseResourceDecision.shouldReduceResolution
                   && !reuseResourceDecision.shouldSafelyFinishRecording
           ) {
            let report = capabilityReport()
            if report.isSupported,
               let frontFormat = applied.frontFormatID,
               let backFormat = applied.backFormatID,
               report.frontVideoCapability?.activeFormatID == frontFormat,
               report.backVideoCapability?.activeFormatID == backFormat,
               let frontFPS = report.frontVideoCapability?.activeMinimumFrameRate,
               let backFPS = report.backVideoCapability?.activeMinimumFrameRate,
               abs(frontFPS - applied.applied.frameRate(for: .front)) < 0.1,
               abs(backFPS - applied.applied.frameRate(for: .back)) < 0.1,
               let frontMaximumFPS = report.frontVideoCapability?.activeMaximumFrameRate,
               let backMaximumFPS = report.backVideoCapability?.activeMaximumFrameRate,
               abs(frontMaximumFPS - frontFPS) < 0.1,
               abs(backMaximumFPS - backFPS) < 0.1 {
                try await checkpoint()
                requestedVideoConfiguration = configuration
                let retained = DualCaptureVideoConfiguration(
                    resolution: applied.applied.resolution, frameRate: applied.applied.frameRate,
                    frontResolution: applied.applied.frontResolution, frontFrameRate: applied.applied.frontFrameRate,
                    backResolution: applied.applied.backResolution, backFrameRate: applied.applied.backFrameRate,
                    codec: applied.applied.codec, hdrEnabled: applied.applied.hdrEnabled,
                    performancePolicy: applied.applied.performancePolicy, encodingQuality: applied.applied.encodingQuality,
                    encoderTopology: applied.applied.encoderTopology, processingMode: applied.applied.processingMode,
                    mainPane: configuration.mainPane
                )
                appliedVideoConfiguration = DualCaptureAppliedVideoConfiguration(
                    requested: configuration, applied: retained,
                    frontWidth: applied.frontWidth, frontHeight: applied.frontHeight,
                    backWidth: applied.backWidth, backHeight: applied.backHeight,
                    didFallback: false, frontFormatID: frontFormat, backFormatID: backFormat,
                    frontFrameRate: frontFPS, backFrameRate: backFPS, fallbackReasons: []
                )
                requestedStabilization = nextStabilization
                applyStabilizationToConnections()
                stabilizationApplied = true
                CameraDiagnostics.shared.record("multicam_configuration_retained", fields: [
                    "processing_mode": configuration.processingMode.rawValue,
                    "startup_milliseconds": String(format: "%.3f",
                        (ProcessInfo.processInfo.systemUptime - startupBeganAt) * 1_000)
                ])
                stabilizationCommitted = true
                return capabilityReport()
            }
        }
        let resumesExistingPreview = session.isRunning
        defer {
            // A failed/cancelled warm update must not strand the existing graph.
            // stop() clears configured when the lifecycle actually ends.
            // MODSPD2901/REVCOD2901: a cancelled start usually belongs to a
            // superseded switch that tears the graph down next, so defer the
            // restart instead of paying for it; if no stop()/reset() claims the
            // graph within the grace period, resume it so the preview is not stranded.
            if resumesExistingPreview, configured, !session.isRunning {
                if Task.isCancelled { scheduleRestartAfterCancelledOperation() } else { session.startRunning() }
            }
        }
        let previousRequestedVideoConfiguration = requestedVideoConfiguration
        do {
            if configured,
               (frontDeviceID != nil && frontInput?.device.uniqueID != frontDeviceID
                || backDeviceID != nil && backInput?.device.uniqueID != backDeviceID) {
                throw CaptureError.configurationFailed("카메라 변경 전에 MultiCam graph를 종료해야 합니다.")
            }
            try await checkpoint()
            // Keep candidate formats out of both native and software previews.
            // Resume only after the final resource-constrained plan is applied.
            if session.isRunning {
                session.stopRunning()
                frontQueue.sync { }
                backQueue.sync { }
            }
            requestedFrontDeviceID = frontDeviceID
            requestedBackDeviceID = backDeviceID
            try configureIfNeeded(
                frontDeviceID: frontDeviceID,
                backDeviceID: backDeviceID
            )
            try await checkpoint()
            requestedVideoConfiguration = configuration
            requestedStabilization = nextStabilization
            var decision = resourceDecision()
            var constrained = constrainedConfiguration(configuration, decision: decision)
            var applied = try await applyVideoConfiguration(
                constrained,
                checkpoint: checkpoint
            )
            decision = resourceDecision()
            let postflight = constrainedConfiguration(configuration, decision: decision)
            if postflight != constrained {
                constrained = postflight
                applied = try await applyVideoConfiguration(
                    constrained,
                    checkpoint: checkpoint
                )
            }
            try await checkpoint()
            var fallbackReasons = applied.fallbackReasons
            if constrained != configuration {
                for reason in decision.reasons.map({ "resource_\($0)" })
                    where !fallbackReasons.contains(reason) {
                    fallbackReasons.append(reason)
                }
            }
            appliedVideoConfiguration = DualCaptureAppliedVideoConfiguration(
                requested: configuration,
                applied: applied.applied,
                frontWidth: applied.frontWidth,
                frontHeight: applied.frontHeight,
                backWidth: applied.backWidth,
                backHeight: applied.backHeight,
                didFallback: applied.didFallback || constrained != configuration,
                frontFormatID: applied.frontFormatID,
                backFormatID: applied.backFormatID,
                frontFrameRate: applied.frontFrameRate,
                backFrameRate: applied.backFrameRate,
                fallbackReasons: fallbackReasons
            )
            recordResourceDecision(decision)
        } catch {
            requestedVideoConfiguration = previousRequestedVideoConfiguration
            requestedStabilization = previousStabilization
            CameraDiagnostics.shared.record(error: error, event: "multicam_configuration_failed")
            throw error
        }
        let report = capabilityReport()
        guard report.isSupported else {
            throw CaptureError.unsupported(report.reason ?? "멀티캠 비용 한도를 초과했습니다.")
        }
        try await checkpoint()
        requestedStabilization = nextStabilization
        applyStabilizationToConnections()
        stabilizationApplied = true
        if !session.isRunning { session.startRunning() }
        try await checkpoint()
        guard session.isRunning else {
            let resourceCosts = graph.resourceCostSnapshot()
            let error = CaptureError.configurationFailed(
                "MultiCam 세션이 시작되지 않았습니다. 하드웨어 비용 \(resourceCosts.hardwareCost), 시스템 압력 \(resourceCosts.systemPressureCost)."
            )
            CameraDiagnostics.shared.record(error: error, event: "multicam_session_start_failed", fields: [
                "hardware_cost": String(resourceCosts.hardwareCost),
                "system_pressure_cost": String(resourceCosts.systemPressureCost)
            ])
            throw error
        }
        let resourceCosts = graph.resourceCostSnapshot()
        CameraDiagnostics.shared.record("multicam_session_started", fields: [
            "front_camera": frontInput.map { Self.deviceSummary($0.device) } ?? "none",
            "back_camera": backInput.map { Self.deviceSummary($0.device) } ?? "none",
            "audio_enabled": String(!audioRoutes.isEmpty),
            "audio_routes": audioRoutes.map { "\($0.descriptor.routeID):\($0.descriptor.role.rawValue)" }
                .joined(separator: ","),
            "processing_mode": requestedVideoConfiguration.processingMode.rawValue,
            "hardware_cost": String(resourceCosts.hardwareCost),
            "system_pressure_cost": String(resourceCosts.systemPressureCost),
            "format_plan_cache_hit": String(lastFormatPlanCacheHit),
            "startup_milliseconds": String(
                format: "%.3f",
                max(0, ProcessInfo.processInfo.systemUptime - startupBeganAt) * 1_000
            )
        ])
        try await checkpoint()
        stabilizationCommitted = true
        return report
    }

    func supportedVideoOptionsSnapshot() -> DualCaptureVideoOptionsSnapshot {
        let discovery = discoverCameraPair(
            preferredFrontDeviceID: requestedFrontDeviceID,
            preferredBackDeviceID: requestedBackDeviceID
        )
        guard let front = frontInput?.device ?? discovery.front,
              let back = backInput?.device ?? discovery.back else {
            return DualCaptureVideoOptionsSnapshot(common: [], front: [], back: [])
        }
        let snapshot = MultiCameraVideoFormatPolicy.videoOptionsSnapshot(
            frontFormats: MultiCamFormatInventory(device: front).sensorFormats,
            backFormats: MultiCamFormatInventory(device: back).sensorFormats
        )
        let options = DualCaptureVideoOptionsSnapshot(
            common: snapshot.common.map(\.dualCaptureValue),
            front: snapshot.front.map(\.dualCaptureValue),
            back: snapshot.back.map(\.dualCaptureValue)
        )
        CameraDiagnostics.shared.record("multicam_video_options_enumerated", fields: [
            "option_count": String(options.common.count),
            "front_option_count": String(options.front.count),
            "back_option_count": String(options.back.count),
            "device_discovery_count": "1",
            "format_inventory_count": "2"
        ])
        return options
    }

    func supportedBackCameraIDs() -> [String] {
        discoverCameraPair().supportedBackCameraIDs
    }

    func currentVideoConfiguration() -> DualCaptureAppliedVideoConfiguration? {
        appliedVideoConfiguration
    }

    private func requiresStabilizationFormatUpdate(
        for preference: VideoConnectionStabilizationPreference, hdrEnabled: Bool
    ) -> Bool {
        guard preference != .off, preference != .automatic,
              let mode = VideoStabilizationConnectionRuntime.nativeMode(for: preference) else {
            return false
        }
        for device in [frontInput?.device, backInput?.device].compactMap({ $0 }) {
            guard !device.activeFormat.isVideoStabilizationModeSupported(mode) else { continue }
            let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            let fps = MultiCameraVideoFormatPolicy.frameRate(from: device.activeVideoMinFrameDuration) ?? 30
            let matching = Self.MultiCamFormatInventory(device: device).matchingFormats(
                width: Int(dimensions.width), height: Int(dimensions.height), frameRate: fps)
            if !VideoStabilizationConnectionRuntime.compatibleFormats(
                for: preference, among: matching, requiresHDR: hdrEnabled).isEmpty {
                return true
            }
        }
        // Keep an unsupported sensor's preview available and report the exact
        // missing mode. Never replace the user's lens or lower its output.
        return false
    }

    /// Read capture connections separately; front and back can support different
    /// modes even when they share a resolution and frame rate.
    func stabilizationReadback() -> [String: VideoStabilizationStatus] {
        [
            "front": VideoStabilizationConnectionRuntime.status(
                for: requestedStabilization, connection: frontOutput.connection(with: .video),
                format: frontInput?.device.activeFormat
            ),
            "back": VideoStabilizationConnectionRuntime.status(
                for: requestedStabilization, connection: backOutput.connection(with: .video),
                format: backInput?.device.activeFormat
            )
        ]
    }

    private func applyStabilizationToConnections() {
        for output in [frontOutput, backOutput] {
            guard let connection = output.connection(with: .video) else { continue }
            VideoStabilizationConnectionRuntime.apply(requestedStabilization, to: connection)
        }
        for connection in session.connections where connection.videoPreviewLayer != nil {
            applyNativePreviewStabilization(to: connection)
        }
        for (side, status) in stabilizationReadback() {
            CameraDiagnostics.shared.record("multicam_stabilization_applied", fields: [
                "side": side, "requested": requestedStabilization.rawValue,
                "connection_supported": String(status.connectionSupported),
                "format_supported": String(status.formatSupported),
                "preferred_mode": status.preferredModeRawValue.map(String.init) ?? "unavailable",
                "active_mode": status.activeModeRawValue.map(String.init) ?? "unavailable"
            ])
        }
    }

    private func applyNativePreviewStabilization(to connection: AVCaptureConnection) {
        let preference = VideoModeStabilizationPolicy.nativePreviewPreference(for: requestedStabilization)
        let result = VideoStabilizationConnectionRuntime.apply(preference, to: connection)
        CameraDiagnostics.shared.record("multicam_native_preview_stabilization", fields: [
            "capture_requested": requestedStabilization.rawValue,
            "preview_requested": preference.rawValue,
            "supported": String(connection.isVideoStabilizationSupported),
            "preferred_mode": result.map { String($0.preferredModeRawValue) } ?? "unavailable",
            "active_mode": result.map { String($0.activeModeRawValue) } ?? "unavailable"
        ])
    }

    func currentInputDeviceIDs() -> [String: String] {
        [
            "front": frontInput?.device.uniqueID ?? "unavailable",
            "back": backInput?.device.uniqueID ?? "unavailable"
        ]
    }

    func handleResourcePressure(memoryWarning: Bool = false) -> ResourceDecision {
        if memoryWarning { receivedMemoryWarning = true }
        let decision = resourceDecision()
        recordResourceDecision(decision)
        let wasResourceLimited = appliedVideoConfiguration?.fallbackReasons.contains {
            $0.hasPrefix("resource_")
        } ?? false
        let shouldAttemptRestore = formatRecoveryPolicy.shouldRestoreRequestedFormat(
            performancePolicy: requestedVideoConfiguration.performancePolicy,
            wasResourceLimited: wasResourceLimited,
            tier: decision.tier,
            isRecording: isRecording,
            memoryWarning: decision.reasons.contains("memory_critical")
        )
        if shouldAttemptRestore {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await self?.attemptRequestedConfigurationRestore()
            }
        }
        return decision
    }

    private func attemptRequestedConfigurationRestore() async {
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0 else { return }
        let recoveredDecision = resourceDecision()
        let stillResourceLimited = appliedVideoConfiguration?.fallbackReasons.contains {
            $0.hasPrefix("resource_")
        } ?? false
        guard formatRecoveryPolicy.shouldRestoreRequestedFormat(
            performancePolicy: requestedVideoConfiguration.performancePolicy,
            wasResourceLimited: stillResourceLimited,
            tier: recoveredDecision.tier,
            isRecording: false,
            memoryWarning: recoveredDecision.reasons.contains("memory_critical")
        ) else { return }
        await restoreRequestedVideoConfiguration()
    }

    private func restoreRequestedVideoConfiguration() async {
        guard configured, !isRecording else { return }
        do {
            let restored = try await applyVideoConfiguration(
                requestedVideoConfiguration,
                checkpoint: { try Task.checkCancellation() }
            )
            appliedVideoConfiguration = DualCaptureAppliedVideoConfiguration(
                requested: requestedVideoConfiguration,
                applied: restored.applied,
                frontWidth: restored.frontWidth,
                frontHeight: restored.frontHeight,
                backWidth: restored.backWidth,
                backHeight: restored.backHeight,
                didFallback: restored.didFallback,
                frontFormatID: restored.frontFormatID,
                backFormatID: restored.backFormatID,
                frontFrameRate: restored.frontFrameRate,
                backFrameRate: restored.backFrameRate,
                fallbackReasons: restored.fallbackReasons
            )
            let requestedResolution = requestedVideoConfiguration.resolution.rawValue
            let requestedFPS = String(requestedVideoConfiguration.frameRate)
            let frontAppliedResolution = restored.applied.resolution(for: .front).rawValue
            let backAppliedResolution = restored.applied.resolution(for: .back).rawValue
            let frontAppliedFPS = restored.frontFrameRate.map { String($0) } ?? "unknown"
            let backAppliedFPS = restored.backFrameRate.map { String($0) } ?? "unknown"
            CameraDiagnostics.shared.record("multicam_video_configuration_restored", fields: [
                "requested_resolution": requestedResolution,
                "requested_fps": requestedFPS,
                "front_applied_resolution": frontAppliedResolution,
                "back_applied_resolution": backAppliedResolution,
                "front_applied_fps": frontAppliedFPS,
                "back_applied_fps": backAppliedFPS,
                "fallback_reasons": restored.fallbackReasons.joined(separator: ",")
            ])
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "multicam_video_configuration_restore_failed")
        }
    }

    func setRecordingRotationAngle(
        _ angle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation = .portrait,
        frontRotationOverride: Double? = nil,
        backRotationOverride: Double? = nil
    ) {
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0,
              [0, 90, 180, 270].contains(angle) else { return }
        recordingRotationAngle = angle
        self.physicalOrientation = physicalOrientation
        self.frontRotationOverride = frontRotationOverride
        self.backRotationOverride = backRotationOverride
        refreshSensorOrientationResolutions()
        CameraDiagnostics.shared.record("multicam_recording_rotation_changed", fields: [
            "angle": String(describing: angle),
            "physical_orientation": physicalOrientation.rawValue,
            "orientation_epoch": String(orientationEpoch)
        ])
    }

    func setZoomFactor(_ displayFactor: Double, side: DualCaptureCameraSide) throws {
        let device = side == .front ? frontInput?.device : backInput?.device
        guard let device else { throw CaptureError.notConfigured }
        let multiplier = max(Double(device.displayVideoZoomFactorMultiplier), 0.01)
        let requestedHardwareFactor = displayFactor / multiplier
        let appliedHardwareFactor = min(
            max(requestedHardwareFactor, device.minAvailableVideoZoomFactor),
            device.maxAvailableVideoZoomFactor
        )
        try device.lockForConfiguration()
        device.videoZoomFactor = appliedHardwareFactor
        device.unlockForConfiguration()
        CameraDiagnostics.shared.record("multicam_zoom_applied", fields: [
            "side": side.rawValue,
            "device": device.uniqueID,
            "requested_display_factor": String(displayFactor),
            "applied_display_factor": String(Double(appliedHardwareFactor) * multiplier)
        ])
    }

    /// REVCOD2901: resume a graph left stopped by a cancelled operation unless
    /// the superseding operation stops or reconfigures it first.
    private func scheduleRestartAfterCancelledOperation() {
        cancelledOperationRestart?.cancel()
        cancelledOperationRestart = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.restartCancelledOperationGraphIfIdle()
        }
    }

    private func restartCancelledOperationGraphIfIdle() {
        cancelledOperationRestart = nil
        guard configured, !session.isRunning, !isRecording, !isFinishingRecording,
              pendingGraphTeardownCount == 0 else { return }
        CameraDiagnostics.shared.record("multicam_cancelled_operation_graph_resumed")
        session.startRunning()
    }

    func stop() async throws {
        pendingGraphTeardownCount += 1
        defer { completeGraphTeardown() }
        cancelledOperationRestart?.cancel()
        cancelledOperationRestart = nil
        if isFinishingRecording {
            await withCheckedContinuation { recordingFinalizationWaiters.append($0) }
        }
        var recordingError: Error?
        if isRecording {
            do {
                _ = try await stopRecording()
            } catch {
                recordingError = error
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_recording_stop_failed_during_teardown"
                )
            }
        }
        frontVideoDelegate?.stopAcceptingVideoCallbacks()
        backVideoDelegate?.stopAcceptingVideoCallbacks()
        graph.stopRunning()
        frontQueue.sync {}
        backQueue.sync {}
        stopHorizonProcessors()
        horizonMode = .off
        horizonCaptureRotationDegrees = nil
        receivedMemoryWarning = false
        CameraDiagnostics.shared.record("multicam_session_stopped")
        if let recordingError { throw recordingError }
    }

    func reset() async throws {
        // Hold the outer lease across stop() and the subsequent graph reset.
        pendingGraphTeardownCount += 1
        defer { completeGraphTeardown() }
        var stopError: Error?
        do {
            try await stop()
        } catch {
            stopError = error
        }
        for connections in previewConnectionAttachments.values {
            graph.detachPreviewConnections(connections)
        }
        previewConnectionAttachments.removeAll(keepingCapacity: false)
        graph.resetGraph()
        delegates.removeAll(keepingCapacity: false)
        recorder = nil
        appliedVideoConfiguration = nil
        requestedFrontDeviceID = nil
        requestedBackDeviceID = nil
        frontRotationOverride = nil
        backRotationOverride = nil
        frontSensorDriver.setOrientationResolution(nil)
        backSensorDriver.setOrientationResolution(nil)
        frontSensorDriver.discardBufferedFrames()
        backSensorDriver.discardBufferedFrames()
        CameraDiagnostics.shared.record("multicam_graph_reset")
        if let stopError { throw stopError }
    }

    private func waitForGraphTeardown() async {
        while pendingGraphTeardownCount > 0 {
            await withCheckedContinuation { graphTeardownWaiters.append($0) }
        }
    }

    private func completeGraphTeardown() {
        pendingGraphTeardownCount -= 1
        guard pendingGraphTeardownCount == 0 else { return }
        let waiters = graphTeardownWaiters
        graphTeardownWaiters.removeAll(keepingCapacity: false)
        waiters.forEach { $0.resume() }
    }

    private func resourceDecision() -> ResourceDecision {
        let resourceCosts = configured ? graph.resourceCostSnapshot() : nil
        return resourceGovernor.decide(snapshot: ResourceSnapshot(
            activeProcessorCount: ProcessInfo.processInfo.activeProcessorCount,
            thermalState: Self.resourceThermalState(ProcessInfo.processInfo.thermalState),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            hardwareCost: resourceCosts?.hardwareCost,
            systemPressureCost: resourceCosts?.systemPressureCost,
            droppedFrameRate: frameTelemetry.intervalDroppedFrameRateAndReset(),
            encoderBackPressure: recorder?.backPressureRate() ?? 0,
            memoryWarning: receivedMemoryWarning,
            memoryPressure: CameraDiagnostics.currentMemoryPressure
        ))
    }

    private func currentStorageBudget() -> DualCaptureStorageBudget {
        var reservedBitsPerSecond = DualCaptureStorageBudget.defaultContainerOverheadBitsPerSecond
        if frontAudioRouteID != nil {
            reservedBitsPerSecond += 192_000
        }
        if backAudioRouteID != nil {
            reservedBitsPerSecond += 192_000
        }
        for route in audioRoutes where route.descriptor.role == .unused {
            reservedBitsPerSecond += 1_536_000
        }
        return DualCaptureStorageBudget(
            measuredWriteBytesPerSecond: CameraDiagnostics.shared
                .runtimeResourceSnapshot?
                .measuredStorageWriteBytesPerSecond,
            reservedNonVideoBitsPerSecond: reservedBitsPerSecond
        )
    }

    private func constrainedConfiguration(
        _ configuration: DualCaptureVideoConfiguration,
        decision: ResourceDecision
    ) -> DualCaptureVideoConfiguration {
        MultiCameraResourceTierPolicy.constrainedConfiguration(
            configuration.multiCameraRuntimeValue,
            decision: decision
        ).dualCaptureValue
    }

    private func recordResourceDecision(_ decision: ResourceDecision) {
        CameraDiagnostics.shared.record("multicam_resource_decision", fields: [
            "tier": decision.tier.rawValue,
            "workers": String(decision.maxConcurrentWorkers),
            "high_cost_preview": String(decision.usesHighCostPreview),
            "machine_learning": String(decision.usesMachineLearning),
            "reduce_fps": String(decision.shouldReduceFrameRate),
            "reduce_resolution": String(decision.shouldReduceResolution),
            "safe_finish": String(decision.shouldSafelyFinishRecording),
            "reasons": decision.reasons.joined(separator: ",")
        ])
    }

    private static func resourceThermalState(
        _ state: ProcessInfo.ThermalState
    ) -> DeviceThermalState {
        switch state {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .serious
        }
    }

    func focusAndExpose(at devicePoint: CGPoint, side: DualCaptureCameraSide) throws {
        let device = switch side {
        case .front: frontInput?.device
        case .back: backInput?.device
        }
        guard let device else { throw CaptureError.notConfigured }
        let point = CGPoint(
            x: min(max(devicePoint.x, 0), 1),
            y: min(max(devicePoint.y, 0), 1)
        )
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.isFocusPointOfInterestSupported {
            device.focusPointOfInterest = point
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            } else if device.isFocusModeSupported(.autoFocus) {
                device.focusMode = .autoFocus
            }
        }
        if device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = point
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            } else if device.isExposureModeSupported(.autoExpose) {
                device.exposureMode = .autoExpose
            }
        }
        CameraDiagnostics.shared.record("multicam_focus_exposure_requested", fields: [
            "side": side == .front ? "front" : "back",
            "x": String(describing: point.x),
            "y": String(describing: point.y)
        ])
    }

    func setTorchLevel(_ level: Float, side: DualCaptureCameraSide) throws {
        let device = switch side {
        case .front: frontInput?.device
        case .back: backInput?.device
        }
        guard let device else { throw CaptureError.notConfigured }
        guard device.hasTorch else { throw CaptureError.unsupported("선택 카메라 토치") }
        let clamped = min(max(level, 0), 1)
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if clamped == 0 {
            device.torchMode = .off
        } else {
            try device.setTorchModeOn(level: clamped)
        }
        CameraDiagnostics.shared.record("multicam_torch_changed", fields: [
            "side": side == .front ? "front" : "back",
            "level": String(clamped)
        ])
    }

    /// APRALL2801: drive the physical variable aperture on one MultiCam device
    /// (iPhone 18 Pro Max class). Aperture-priority custom exposure with the
    /// duration/ISO left on Auto so MultiCam keeps balanced brightness. When the
    /// effect is off, or the hardware is fixed-aperture, the device is returned
    /// to continuous auto exposure (which unlocks the aperture). On every current
    /// shipping MultiCam device the capability guard fails and this is a no-op.
    func setHardwareAperture(fNumber: Float, enabled: Bool, side: DualCaptureCameraSide) throws {
        let device = side == .front ? frontInput?.device : backInput?.device
        guard let device else { throw CaptureError.notConfigured }
        guard #available(iOS 27, *) else { return }
        let format = device.activeFormat
        let minAperture = format.minLensAperture
        let maxAperture = format.maxLensAperture
        guard maxAperture > minAperture + 0.01 else { return }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if enabled, device.isExposureModeSupported(.custom) {
            let target = min(max(fNumber, minAperture), maxAperture)
            guard format.supportsExposureModeCustom(
                lensAperture: target,
                duration: AVCaptureDevice.autoExposureDuration,
                iso: AVCaptureDevice.autoISO
            ) else { return }
            device.setExposureModeCustom(
                lensAperture: target,
                duration: AVCaptureDevice.autoExposureDuration,
                iso: AVCaptureDevice.autoISO
            ) { syncTime in
                CameraDiagnostics.shared.record("multicam_hardware_aperture_applied", fields: [
                    "side": side == .front ? "front" : "back",
                    "requested": String(fNumber),
                    "target": String(target),
                    "applied": String(device.lensAperture),
                    "sync_seconds": String(CMTimeGetSeconds(syncTime))
                ])
            }
        } else if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
    }

    func startRecording(
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        previewFrameDelivery: Bool = true,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        savePerRouteWAV: Bool = false,
        realtimePiPRequest: RealtimeMultiCameraPiPRecordingRequest? = nil
    ) async throws -> (
        frontVideoURL: URL,
        backVideoURL: URL,
        audioURL: URL?,
        frontHorizonURL: URL?,
        backHorizonURL: URL?
    ) {
        guard configured, session.isRunning else { throw CaptureError.notConfigured }
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0,
              recorder == nil else { throw CaptureError.alreadyRecording }
        // RTPIPH1006: the system screen picker can suspend preparation. Hold
        // the existing recording-transition lease so teardown and another
        // start cannot replace this graph while permission is being handled.
        isFinishingRecording = true
        defer {
            isFinishingRecording = false
            let waiters = recordingFinalizationWaiters
            recordingFinalizationWaiters.removeAll(keepingCapacity: false)
            waiters.forEach { $0.resume() }
        }
        if requestedStabilization == .cinematicExtendedEnhanced {
            let states = stabilizationReadback()
            guard states.count == 2, states.values.allSatisfy(\.isApplied) else {
                throw CaptureError.unsupported(
                    "Action stabilization is unavailable for one or both active MultiCam sensors and formats."
                )
            }
        }
        lastAirPodsVideoOrigin = nil
        guard let appliedVideoConfiguration else { throw CaptureError.notConfigured }
        // The data-output connections can already rotate the delivered sample
        // buffers. Match the preview's target-minus-applied contract for the
        // native writers, using the exact connections that feed their delegates.
        guard let frontVideoConnection = frontOutput.connection(with: .video),
              let backVideoConnection = backOutput.connection(with: .video) else {
            throw CaptureError.configurationFailed("멀티캠 영상 출력 연결을 찾을 수 없습니다.")
        }
        let frontTargetOrientation = frontSensorDriver.previewOrientationTargetSnapshot
        let backTargetOrientation = backSensorDriver.previewOrientationTargetSnapshot
        let frontTargetRotation = frontTargetOrientation?.captureRotationDegrees
            ?? frontSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
            ?? Double(recordingRotationAngle)
        let backTargetRotation = backTargetOrientation?.captureRotationDegrees
            ?? backSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
            ?? Double(recordingRotationAngle)
        let frontAppliedRotation = Double(frontVideoConnection.videoRotationAngle)
        let backAppliedRotation = Double(backVideoConnection.videoRotationAngle)
        let frontWriterRotation = CameraSourceToDisplayTransform(
            rotationDegrees: (frontTargetRotation - frontAppliedRotation)
                * (frontVideoConnection.isVideoMirrored ? -1 : 1),
            mirrorsHorizontally: false
        ).rotationDegrees
        let backWriterRotation = CameraSourceToDisplayTransform(
            rotationDegrees: (backTargetRotation - backAppliedRotation)
                * (backVideoConnection.isVideoMirrored ? -1 : 1),
            mirrorsHorizontally: false
        ).rotationDegrees
        let takeDirectory = try makeTakeDirectory()
        let frontURL = takeDirectory.appendingPathComponent("front.mov")
        let backURL = takeDirectory.appendingPathComponent("back.mov")
        let audioStoragePlan = DualCaptureAudioStoragePlan.make(
            routeIDs: audioRoutes.map(\.descriptor.routeID),
            assignedRouteIDs: [frontAudioRouteID, backAudioRouteID].compactMap { $0 },
            savePerRouteWAV: savePerRouteWAV
        )
        let routeByID = Dictionary(uniqueKeysWithValues: audioRoutes.map {
            ($0.descriptor.routeID, $0.descriptor)
        })
        let stemURLs = Dictionary(uniqueKeysWithValues: audioStoragePlan.stagingWAVRouteIDs
            .enumerated().map { index, routeID in
                let role = routeByID[routeID]?.role.rawValue ?? "route"
                return (
                    routeID,
                    takeDirectory.appendingPathComponent(
                        "microphone-\(role)-\(String(format: "%02d", index + 1)).wav"
                    )
                )
            })
        let writerCodec: AVVideoCodecType = appliedVideoConfiguration.applied.codec == .h264
            ? .h264
            : .hevc
        let hasAssignedHorizonAudio = frontAudioRouteID != nil || backAudioRouteID != nil
        let recordingConfiguration = appliedVideoConfiguration.captureContract(
            assignedAudioRouteIDs: audioStoragePlan.assignedRouteIDs,
            finalMixRouteIDs: audioStoragePlan.finalMixRouteIDs,
            savesPerRouteWAV: savePerRouteWAV,
            storagePolicy: storagePolicy
        )
        let storageBudget = currentStorageBudget()
        // CRITFL1005: preserve the requested quality for direct and PIP writers.
        // Initial storage throughput is advisory; critical pressure is sampled live.
        let compositionBitratePlan = DualCaptureBitratePlanner.plan(
            frontDimensions: DualCaptureVideoDimensions(
                width: appliedVideoConfiguration.frontWidth,
                height: appliedVideoConfiguration.frontHeight
            ),
            frontFrameRate: appliedVideoConfiguration.applied.frameRate(for: .front),
            backDimensions: DualCaptureVideoDimensions(
                width: appliedVideoConfiguration.backWidth,
                height: appliedVideoConfiguration.backHeight
            ),
            backFrameRate: appliedVideoConfiguration.applied.frameRate(for: .back),
            codec: writerCodec == .hevc ? .hevc : .other,
            bitrateMultiplier: appliedVideoConfiguration.applied.encodingQuality.bitrateMultiplier
        )
        let selectedCompositionBitRate = appliedVideoConfiguration.applied.mainPane == .front
            ? compositionBitratePlan.appliedFrontBitsPerSecond
            : compositionBitratePlan.appliedBackBitsPerSecond
        let recorder = DualCaptureRecordingCoordinator(
            frontURL: frontURL,
            backURL: backURL,
            audioRoutes: audioRoutes.map(\.descriptor),
            frontAudioRouteID: frontAudioRouteID,
            backAudioRouteID: backAudioRouteID,
            stemURLs: stemURLs,
            videoCodec: writerCodec,
            hdrEnabled: appliedVideoConfiguration.applied.hdrEnabled,
            frontFrameRate: appliedVideoConfiguration.applied.frameRate(for: .front),
            backFrameRate: appliedVideoConfiguration.applied.frameRate(for: .back),
            bitrateMultiplier: appliedVideoConfiguration.applied.encodingQuality.bitrateMultiplier,
            videoRotationAngle: recordingRotationAngle,
            frontVideoRotationAngle: CGFloat(frontWriterRotation),
            backVideoRotationAngle: CGFloat(backWriterRotation),
            frontMetadataItems: dualCaptureMetadataItems(
                snapshot: metadataSnapshot,
                cameraFields: publicCameraMetadataFields(for: frontInput?.device),
                role: "front"
            ),
            backMetadataItems: dualCaptureMetadataItems(
                snapshot: metadataSnapshot,
                cameraFields: publicCameraMetadataFields(for: backInput?.device),
                role: "back"
            ),
            diagnosticRecorder: { event, fields in
                CameraDiagnostics.shared.record(event, fields: fields)
            },
            diagnosticErrorRecorder: { error, event, fields in
                CameraDiagnostics.shared.record(error: error, event: event, fields: fields)
            },
            captureErrorFactory: { CaptureError.captureFailed($0) },
            recordingConfiguration: recordingConfiguration,
            storageBudget: storageBudget,
            isCriticalResourcePressure: {
                ProcessInfo.processInfo.thermalState == .critical
                    || CameraDiagnostics.currentMemoryPressure == .critical
            },
            synchronizationClock: session.synchronizationClock
        )
        var horizonOutputs: [DualCaptureCameraSide: HorizonLockRecorder] = [:]
        let outputStates: [DualCaptureCameraSide: MultiCamHorizonOutputState] = [
            .front: MultiCamHorizonOutputState(),
            .back: MultiCamHorizonOutputState()
        ]
        var frontHorizonURL: URL?
        var backHorizonURL: URL?
        if horizonMode.isEnabled {
            do {
                for side in [DualCaptureCameraSide.front, .back] {
                    guard horizonProcessors[side] != nil else {
                        throw CaptureError.configurationFailed("MultiCam Horizon Lock processor for \(side.rawValue)")
                    }
                    let dimensions = side == .front
                        ? (appliedVideoConfiguration.frontWidth, appliedVideoConfiguration.frontHeight)
                        : (appliedVideoConfiguration.backWidth, appliedVideoConfiguration.backHeight)
                    let frameRate = appliedVideoConfiguration.applied.frameRate(for: side)
                    let url = takeDirectory.appendingPathComponent("\(side.rawValue)-horizon.mov")
                    let videoSettings: [String: Any] = [
                        AVVideoCodecKey: writerCodec,
                        AVVideoWidthKey: dimensions.0,
                        AVVideoHeightKey: dimensions.1,
                        AVVideoCompressionPropertiesKey: [
                            AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded()),
                            AVVideoMaxKeyFrameIntervalKey: max(1, Int(frameRate.rounded()))
                        ]
                    ]
                    let sideFields = publicCameraMetadataFields(
                        for: side == .front ? frontInput?.device : backInput?.device
                    )
                    let trackRotation = CGFloat(resolvedHorizonCaptureRotationDegrees(for: side))
                    horizonOutputs[side] = try HorizonLockRecorder(
                        outputURL: url,
                        videoSettings: videoSettings,
                        metadata: dualCaptureMetadataItems(
                            snapshot: metadataSnapshot,
                            cameraFields: sideFields,
                            role: side.rawValue
                        )(["horizon_lock": "software_rendered"]),
                        includeAudio: hasAssignedHorizonAudio,
                        trackTransform: CGAffineTransform(rotationAngle: trackRotation * .pi / 180),
                        sourceTimelineOriginProvider: { recorder.commonStartSeconds }
                    )
                    if side == .front { frontHorizonURL = url } else { backHorizonURL = url }
                }
            } catch {
                horizonOutputs.values.forEach { $0.cancel() }
                throw error
            }
        }
        horizonRecorders = horizonOutputs
        self.horizonOutputStates = outputStates
        let realtimeSnapshot = realtimePiPRequest?.state.snapshot(
            atHostTimeSeconds: CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
        )
        var realtimeRecorder: (any RealtimePiPRecordingSink)?
        var realtimeFailure = realtimePiPRequest?.admissionFailure
        if let realtimePiPRequest, realtimeFailure == nil {
            if horizonMode.isEnabled {
                realtimeFailure = "horizon_processed_frames_not_supported"
            } else if appliedVideoConfiguration.applied.hdrEnabled {
                realtimeFailure = "hdr_realtime_renderer_unsupported"
            } else if ProcessInfo.processInfo.thermalState == .critical {
                realtimeFailure = "thermal_pressure"
            } else if let realtimeSnapshot,
                      realtimeSnapshot.configuration.mode != .pictureInPicture {
                realtimeFailure = "layout_is_not_picture_in_picture"
            } else if let realtimeSnapshot,
                      (realtimeSnapshot.configuration.mainPane == .front) !=
                        (appliedVideoConfiguration.applied.mainPane == .front) {
                realtimeFailure = "preview_and_capture_main_pane_mismatch"
            } else if let realtimeSnapshot,
                      realtimeSnapshot.hasMissingRequiredDashboardMap {
                realtimeFailure = "dashboard_map_snapshot_unavailable"
            } else if case nil = realtimeSnapshot {
                realtimeFailure = "pip_state_unavailable"
            }

            if realtimeFailure == nil, let realtimeSnapshot {
                let mainSide = appliedVideoConfiguration.applied.mainPane
                let selectedAudioRouteID = mainSide == .front
                    ? (frontAudioRouteID ?? backAudioRouteID)
                    : (backAudioRouteID ?? frontAudioRouteID)
                do {
                    #if SHOTGUIDE_RECORDING_ACCEPTANCE
                    if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestForceScreenPiP") {
                        throw CaptureError.unsupported("explicit_screen_capture_fallback_test")
                    }
                    #endif
                    realtimeRecorder = try RealtimeMultiCameraPiPRecorder(
                        state: realtimePiPRequest.state,
                        outputURL: takeDirectory.appendingPathComponent("pip-live.mov"),
                        mainSide: mainSide,
                        mainAudioRouteID: selectedAudioRouteID,
                        frontSize: CGSize(
                            width: appliedVideoConfiguration.frontWidth,
                            height: appliedVideoConfiguration.frontHeight
                        ),
                        backSize: CGSize(
                            width: appliedVideoConfiguration.backWidth,
                            height: appliedVideoConfiguration.backHeight
                        ),
                        frontRotationDegrees: frontWriterRotation,
                        backRotationDegrees: backWriterRotation,
                        frontFrameRate: appliedVideoConfiguration.applied.frameRate(for: .front),
                        backFrameRate: appliedVideoConfiguration.applied.frameRate(for: .back),
                        codec: writerCodec,
                        bitrate: selectedCompositionBitRate,
                        metadata: dualCaptureMetadataItems(
                            snapshot: metadataSnapshot,
                            cameraFields: publicCameraMetadataFields(
                                for: mainSide == .front ? frontInput?.device : backInput?.device
                            ),
                            role: "pip"
                        )([
                            "outputRole": "pip_live",
                            "pipMainRole": mainSide.rawValue,
                            "pipMask": (realtimeSnapshot.configuration.pipMask ?? .roundedRectangle).rawValue
                        ]),
                        sourceTimelineOriginProvider: { recorder.commonStartSeconds }
                    )
                } catch {
                    let nativeFailure = "writer_admission_failed: \(String(describing: error))"
                    if let region = realtimePiPRequest.screenCaptureRegion {
                        do {
                            realtimeRecorder = try await PiPScreenCaptureFallback.prepare(
                                outputURL: takeDirectory.appendingPathComponent("pip-screen.mov"),
                                region: region, mainSide: mainSide, mainAudioRouteID: selectedAudioRouteID,
                                outputSize: realtimeCompositionCanvasSize(mainPane: realtimeSnapshot.configuration.mainPane),
                                frameRate: appliedVideoConfiguration.applied.frameRate(for: mainSide),
                                codec: writerCodec, bitrate: selectedCompositionBitRate,
                                metadata: dualCaptureMetadataItems(snapshot: metadataSnapshot,
                                    cameraFields: publicCameraMetadataFields(
                                        for: mainSide == .front ? frontInput?.device : backInput?.device),
                                    role: "pip")(["outputRole": "pip_screen_capture", "pipMainRole": mainSide.rawValue]))
                            realtimeFailure = nil
                            CameraDiagnostics.shared.record("multicam_screen_pip_prepared",
                                fields: ["native_path_failure": nativeFailure])
                        } catch {
                            realtimeFailure = nativeFailure + ";screen_fallback:" + String(describing: error)
                        }
                    } else { realtimeFailure = nativeFailure + ";screen_fallback:preview_region_unavailable" }
                }
            }
        }
        if Task.isCancelled || pendingGraphTeardownCount > 0 || !configured || !session.isRunning {
            realtimeRecorder?.cancel()
            horizonOutputs.values.forEach { $0.cancel() }
            throw CancellationError()
        }
        realtimePiPRecorder = realtimeRecorder
        realtimePiPStartFailure = realtimeFailure
        compositionVideoBitRate = selectedCompositionBitRate
        self.recorder = recorder
        frameTelemetry.reset()
        let generation = horizonGeneration
        let frameProcessorForSide: (DualCaptureCameraSide) -> MultiCameraHorizonFrameProcessor? = { [horizonProcessors, outputStates] side in
            guard let processor = horizonProcessors[side] else { return nil }
            guard let outputState = outputStates[side] else { return nil }
            return { sampleBuffer, callbackSide, callbackGeneration in
                guard callbackSide == side, callbackGeneration == generation else {
                    return .failed("stale_horizon_generation")
                }
                if let failure = outputState.failure {
                    return .failed(failure)
                }
                let previousRenderedCount = processor.renderedFrameCount
                let frame = processor.process(sampleBuffer)
                let didRender = processor.renderedFrameCount > previousRenderedCount
                let readiness = processor.readiness
                let reason = "frame_not_leveled_\(readiness.rawValue)"
                switch MultiCameraHorizonRenderDisposition.resolve(
                    didRender: didRender,
                    motionIsStarting: readiness == .starting
                ) {
                case .corrected:
                    guard let frame else { return .failed("render_result_missing") }
                    return .corrected(frame.sampleBuffer)
                case .pending:
                    return .pending(reason)
                case .failed:
                    return .failed(reason)
                }
            }
        }
        let frameSinkForSide: (DualCaptureCameraSide) -> MultiCameraHorizonFrameSink? = { [horizonOutputs, outputStates] side in
            guard let sink = horizonOutputs[side] else { return nil }
            guard let outputState = outputStates[side] else { return nil }
            return { sampleBuffer, callbackSide, callbackGeneration in
                guard callbackSide == side,
                      callbackGeneration == generation,
                      outputState.failure == nil else { return }
                sink.appendVideo(sampleBuffer)
            }
        }
        let frameStatusHandler: MultiCameraHorizonFrameStatusHandler?
        if horizonMode.isEnabled {
            frameStatusHandler = { [outputStates] side, callbackGeneration, corrected, reason in
                guard callbackGeneration == generation else { return }
                guard !corrected,
                      let reason,
                      reason != "frame_not_leveled_starting",
                      let state = outputStates[side],
                      state.fail(reason) else { return }
                CameraDiagnostics.shared.record("multicam_horizon_processing_failed", fields: [
                    "side": side.rawValue,
                    "generation": String(callbackGeneration),
                    "reason": reason,
                    "original_preserved": "true"
                ])
            }
        } else {
            frameStatusHandler = nil
        }
        let realtimeVideoSampleHandler: MultiCameraRealtimeVideoSampleHandler? = realtimeRecorder.map { sink in
            { sampleBuffer, side in sink.enqueueVideo(sampleBuffer, side: side) }
        }
        let realtimeAudioSampleHandler: MultiCameraRealtimeAudioSampleHandler? = realtimeRecorder.map { sink in
            { sampleBuffer, routeID in sink.enqueueAudio(sampleBuffer, routeID: routeID) }
        }
        let frontDelegate = MultiCameraSampleBufferDelegate(
            side: .front,
            recorder: recorder,
            frameTelemetry: frameTelemetry,
            previewFrameSink: previewFrameDelivery ? frontSensorDriver : nil,
            horizonFrameProcessor: frameProcessorForSide(.front),
            horizonFrameSink: frameSinkForSide(.front),
            horizonFrameStatusHandler: frameStatusHandler,
            realtimeVideoSampleHandler: realtimeVideoSampleHandler,
            horizonGeneration: generation,
            recordDiagnostic: { event, fields in
                CameraDiagnostics.shared.record(event, fields: fields)
            }
        )
        let backDelegate = MultiCameraSampleBufferDelegate(
            side: .back,
            recorder: recorder,
            frameTelemetry: frameTelemetry,
            previewFrameSink: previewFrameDelivery ? backSensorDriver : nil,
            horizonFrameProcessor: frameProcessorForSide(.back),
            horizonFrameSink: frameSinkForSide(.back),
            horizonFrameStatusHandler: frameStatusHandler,
            realtimeVideoSampleHandler: realtimeVideoSampleHandler,
            horizonGeneration: generation,
            recordDiagnostic: { event, fields in
                CameraDiagnostics.shared.record(event, fields: fields)
            }
        )
        let waveformGeneration = audioWaveformMeter?.currentGeneration() ?? 0
        let assignedFrontAudioRouteID = frontAudioRouteID
        let assignedBackAudioRouteID = backAudioRouteID
        let audioDelegates = audioRoutes.map { route -> MultiCameraSampleBufferDelegate in
            let routeID = route.descriptor.routeID
            let horizonAudioHandler: MultiCameraHorizonAudioSampleHandler?
            if horizonMode.isEnabled {
                horizonAudioHandler = { sampleBuffer, callbackRouteID in
                    guard callbackRouteID == routeID else { return }
                    if assignedFrontAudioRouteID == callbackRouteID {
                        horizonOutputs[.front]?.appendAudio(sampleBuffer, routeID: callbackRouteID)
                    }
                    if assignedBackAudioRouteID == callbackRouteID {
                        horizonOutputs[.back]?.appendAudio(sampleBuffer, routeID: callbackRouteID)
                    }
                }
            } else {
                horizonAudioHandler = nil
            }
            return MultiCameraSampleBufferDelegate(
                side: nil,
                audioRouteID: route.descriptor.routeID,
                recorder: recorder,
                horizonAudioSampleHandler: horizonAudioHandler,
                realtimeAudioSampleHandler: realtimeAudioSampleHandler,
                waveformSampleHandler: audioWaveformMeter.map {
                    makeWaveformSampleHandler(for: $0)
                },
                waveformRouteID: waveformRouteID(for: route.descriptor),
                waveformLabel: waveformLabel(for: route.descriptor.role),
                waveformIsShared: waveformIsShared(route.descriptor),
                waveformGeneration: waveformGeneration,
                recordDiagnostic: { event, fields in
                    CameraDiagnostics.shared.record(event, fields: fields)
                }
            )
        }
        delegates = [frontDelegate, backDelegate].map { $0 as NSObject }
            + audioDelegates.map { $0 as NSObject }
        // Build every take delegate before swapping any output. Old video
        // callbacks are stopped, then each output is switched exactly once;
        // draining the queues below closes the old generation before start
        // returns and before these delegates can feed a later take.
        frontVideoDelegate?.stopAcceptingVideoCallbacks()
        backVideoDelegate?.stopAcceptingVideoCallbacks()
        frontOutput.alwaysDiscardsLateVideoFrames = false
        backOutput.alwaysDiscardsLateVideoFrames = false
        for (route, delegate) in zip(audioRoutes, audioDelegates) {
            route.output.setSampleBufferDelegate(delegate, queue: route.queue)
        }
        frontOutput.setSampleBufferDelegate(frontDelegate, queue: frontQueue)
        backOutput.setSampleBufferDelegate(backDelegate, queue: backQueue)
        audioRoutes.forEach { $0.queue.sync {} }
        frontQueue.sync {}
        backQueue.sync {}
        frontVideoDelegate = frontDelegate
        backVideoDelegate = backDelegate
        isRecording = true
        for (side, target, applied, residual, connection) in [
            ("front", frontTargetRotation, frontAppliedRotation, frontWriterRotation, frontVideoConnection),
            ("back", backTargetRotation, backAppliedRotation, backWriterRotation, backVideoConnection)
        ] {
            CameraDiagnostics.shared.record("multicam_writer_rotation_resolved", fields: [
                "side": side,
                "input_rotation": String(applied),
                "input_mirrored": String(connection.isVideoMirrored),
                "target_rotation": String(target),
                "writer_residual_rotation": String(residual),
                "orientation_epoch": String(orientationEpoch)
            ])
        }
        let startedFields: [String: String] = [
            "audio_enabled": String(!audioRoutes.isEmpty),
            "front_audio_route": frontAudioRouteID ?? "none",
            "back_audio_route": backAudioRouteID ?? "none",
            "unused_audio_routes": audioStoragePlan.unusedRouteIDs.joined(separator: ","),
            "final_mix_routes": audioStoragePlan.finalMixRouteIDs.joined(separator: ","),
            "wav_export_routes": audioStoragePlan.exportedWAVRouteIDs.joined(separator: ","),
            "front_camera_id": frontInput?.device.uniqueID ?? "none",
            "back_camera_id": backInput?.device.uniqueID ?? "none",
            "front_resolution": appliedVideoConfiguration.applied.resolution(for: .front).rawValue,
            "front_frame_rate": String(appliedVideoConfiguration.applied.frameRate(for: .front)),
            "back_resolution": appliedVideoConfiguration.applied.resolution(for: .back).rawValue,
            "back_frame_rate": String(appliedVideoConfiguration.applied.frameRate(for: .back)),
            "codec": appliedVideoConfiguration.applied.codec.rawValue,
            "output_storage_policy": storagePolicy.rawValue,
            "recording_contract": "DualRecordingConfiguration",
            "horizon_lock_mode": horizonMode.rawValue,
            "horizon_generation": String(generation),
            "video_sink": realtimeRecorder == nil ? "direct_append" : "direct_append_plus_realtime_pip",
            "realtime_pip_requested": String(realtimePiPRequest != nil),
            "realtime_pip_started": String(realtimeRecorder != nil),
            "realtime_pip_start_failure": realtimeFailure ?? "none",
            "composition_video_bitrate": String(selectedCompositionBitRate),
            "composition_video_bitrate_requested": String(
                appliedVideoConfiguration.applied.mainPane == .front
                    ? compositionBitratePlan.requestedFrontBitsPerSecond
                    : compositionBitratePlan.requestedBackBitsPerSecond
            ),
            "composition_video_bitrate_constrained": String(compositionBitratePlan.wasConstrained),
            "preview_frame_delivery": String(previewFrameDelivery),
            "rotation_angle": String(describing: recordingRotationAngle)
        ]
        CameraDiagnostics.shared.record("multicam_recording_started", fields: startedFields)
        let exportedAudioURL = savePerRouteWAV
            ? stemURLs.values.sorted { $0.lastPathComponent < $1.lastPathComponent }.first
            : nil
        return (frontURL, backURL, exportedAudioURL, frontHorizonURL, backHorizonURL)
    }

    func setExternalAudioSessionManaged(_ managed: Bool) {
        session.usesApplicationAudioSession = true
        session.automaticallyConfiguresApplicationAudioSession = !managed
    }

    // MCPREV1006: actual capture callback progress; preview-layer KVO alone
    // does not prove that fresh video frames keep arriving during recording.
    func recordingPreviewCadenceReadback() -> [String: String] {
        var fields = frameTelemetry.callbackCadenceReadback()
        for (side, delegate) in [("front", frontVideoDelegate), ("back", backVideoDelegate)] {
            for (key, value) in delegate?.videoProcessingReadback() ?? [:] { fields[side + "_" + key] = value }
        }
        return fields
    }

    // RTPIPH1006: the same source raster/residual rotation used by the writer.
    func realtimeCompositionCanvasSize(mainPane: MultiCamPreviewPane) -> CGSize {
        guard let applied = appliedVideoConfiguration else { return CGSize(width: 9, height: 16) }
        let size = mainPane == .front
            ? CGSize(width: applied.frontWidth, height: applied.frontHeight)
            : CGSize(width: applied.backWidth, height: applied.backHeight)
        let driver = mainPane == .front ? frontSensorDriver : backSensorDriver
        let connection = (mainPane == .front ? frontOutput : backOutput).connection(with: .video)
        let target = driver.previewOrientationTargetSnapshot?.captureRotationDegrees
            ?? driver.orientationResolutionSnapshot?.captureRotationDegrees ?? Double(recordingRotationAngle)
        let rotation = CGFloat(target - Double(connection?.videoRotationAngle ?? 0))
        let bounds = CGRect(origin: .zero, size: size).applying(
            CGAffineTransform(rotationAngle: rotation * .pi / 180)).standardized
        return bounds.size
    }

    private var lastAirPodsVideoOrigin: Double?
    func recordingAudioHostOrigin() -> Double? { lastAirPodsVideoOrigin }

    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    // WAVFIX1004: begin short-take measurement after the writers establish
    // their capture epoch, rather than the earlier recording UI state.
    func recordingAcceptanceWriterHasStarted() -> Bool {
        isRecording && recorder?.commonStartSeconds != nil
    }
    #endif

    func recordingAudioHostOrigin(sourceSeconds: Double) -> Double? {
        guard sourceSeconds.isFinite, let clock = session.synchronizationClock else { return nil }
        let time = CMSyncConvertTime(CMTime(seconds: sourceSeconds, preferredTimescale: 1_000_000), from: clock, to: CMClockGetHostTimeClock())
        return time.isNumeric && time.seconds.isFinite ? time.seconds : nil
    }

    func stopRecording(validateReadback: Bool = false) async throws -> DualCaptureTake {
        guard isRecording, let recorder else { throw CaptureError.notRecording }
        isRecording = false
        isFinishingRecording = true
        defer {
            isFinishingRecording = false
            let waiters = recordingFinalizationWaiters
            recordingFinalizationWaiters.removeAll(keepingCapacity: false)
            waiters.forEach { $0.resume() }
        }
        var stabilizationTailTimedOut = false
        if let clock = session.synchronizationClock {
            let sourceStop = CMClockGetTime(clock)
            recorder.requestCaptureStop(at: sourceStop)
            let began = ProcessInfo.processInfo.systemUptime
            var critical = false
            while !recorder.captureStopBoundaryReached,
                  ProcessInfo.processInfo.systemUptime - began < 6 {
                critical = ProcessInfo.processInfo.thermalState == .critical
                    || CameraDiagnostics.currentMemoryPressure == .critical
                if critical { break }
                // Finalizing a user-requested stop must also drain after task
                // cancellation without turning a cancelled sleep into a spin.
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(20)) {
                        continuation.resume()
                    }
                }
            }
            stabilizationTailTimedOut = !recorder.captureStopBoundaryReached && !critical
            CameraDiagnostics.shared.record("multicam_stabilization_tail_drained", fields: [
                "source_stop_seconds": String(sourceStop.seconds),
                "boundary_reached": String(recorder.captureStopBoundaryReached),
                "drain_seconds": String(ProcessInfo.processInfo.systemUptime - began),
                "critical": String(critical)
            ])
        }
        let realtimeRecorder = self.realtimePiPRecorder
        let realtimeWasRequested = realtimeRecorder != nil || realtimePiPStartFailure != nil
        let realtimeStartFailure = realtimePiPStartFailure
        let compositionBitRate = compositionVideoBitRate
        frontVideoDelegate?.stopAcceptingVideoCallbacks()
        backVideoDelegate?.stopAcceptingVideoCallbacks()
        frontOutput.setSampleBufferDelegate(frontSensorDriver, queue: frontQueue)
        backOutput.setSampleBufferDelegate(backSensorDriver, queue: backQueue)
        frontOutput.alwaysDiscardsLateVideoFrames = true
        backOutput.alwaysDiscardsLateVideoFrames = true
        audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
        frontQueue.sync {}
        backQueue.sync {}
        audioRoutes.forEach { $0.queue.sync {} }
        // MCPREV1006: no camera callback remains, but admitted owned frames
        // may still be encoding. Close recorder admission only after both FIFOs.
        await frontVideoDelegate?.drainVideoProcessing()
        await backVideoDelegate?.drainVideoProcessing()
        CameraDiagnostics.shared.record("multicam_recording_owned_queue_drained",
                                        fields: recordingPreviewCadenceReadback())
        recorder.stopAcceptingSamples()
        defer {
            self.recorder = nil
            self.realtimePiPRecorder = nil
            self.realtimePiPStartFailure = nil
            self.compositionVideoBitRate = nil
            installAudioWaveformDelegates()
        }
        let frameTotals = frameTelemetry.totals()
        var stagingAudioFilesByRouteID = recorder.stagingAudioFilesByRouteID()
        let manifest: DualCaptureSyncManifest
        do {
            let finishedManifest = try await recorder.finish().syncManifest
            let alignment = try await MultiCamCaptureAudioAlignment.align(
                manifest: finishedManifest, stagingFiles: stagingAudioFilesByRouteID)
            manifest = alignment.manifest
            stagingAudioFilesByRouteID = alignment.stagingFiles
            lastAirPodsVideoOrigin = recordingAudioHostOrigin(sourceSeconds: manifest.commonStartSeconds)
        } catch {
            realtimeRecorder?.cancel()
            horizonRecorders.values.forEach { $0.cancel() }
            horizonRecorders.removeAll()
            horizonOutputStates.removeAll()
            installHorizonPreviewDelegatesIfNeeded()
            throw error
        }
        finishedHorizonURLs.removeAll()
        horizonOutputErrors.removeAll()
        var finishedHorizonOrigins: [DualCaptureCameraSide: Double] = [:]
        for (side, horizonRecorder) in horizonRecorders {
            if let failure = horizonOutputStates[side]?.failure {
                horizonRecorder.cancel()
                horizonOutputErrors[side.rawValue] = failure
                continue
            }
            do {
                let finishedURL = try await horizonRecorder.finish()
                if let origin = horizonRecorder.readback.videoTimelineOriginSeconds,
                   origin.isFinite {
                    finishedHorizonURLs[side] = finishedURL
                    finishedHorizonOrigins[side] = origin
                } else {
                    horizonOutputErrors[side.rawValue] =
                        "Horizon Lock output is missing its source timeline origin."
                    finishedHorizonURLs[side] = nil
                    try? FileManager.default.removeItem(at: finishedURL)
                }
            } catch {
                horizonRecorder.cancel()
                horizonOutputErrors[side.rawValue] = error.localizedDescription
                CameraDiagnostics.shared.record(error: error, event: "multicam_horizon_output_failed", fields: [
                    "side": side.rawValue,
                    "generation": String(horizonGeneration),
                    "original_preserved": "true"
                ])
            }
        }
        horizonRecorders.removeAll()
        horizonOutputStates.removeAll()
        installHorizonPreviewDelegatesIfNeeded()
        let takeDirectory = manifest.frontVideoURL.deletingLastPathComponent()
        manifest.writeSidecar(in: takeDirectory)
        let realtimePiPURL = await realtimeRecorder?.finish()
        let realtimePiPHostStartSeconds = realtimeRecorder?.hostStartSeconds
        let realtimePiPFailure = realtimeWasRequested && realtimePiPURL == nil
            ? (realtimeRecorder?.failureReason ?? realtimeStartFailure ?? "realtime_pip_incomplete")
            : nil
        var realtimeReadback = realtimeRecorder?.readback ?? [:]
        realtimeReadback.merge([
            "requested": String(realtimeWasRequested),
            "completed": String(realtimePiPURL != nil),
            "failure": realtimePiPFailure ?? "none",
            "originals_preserved": "true"
        ], uniquingKeysWith: { _, new in new })
        CameraDiagnostics.shared.record("multicam_realtime_pip_finished", fields: realtimeReadback)
        let durableTake = DualCaptureTake(
            frontVideoURL: manifest.frontVideoURL,
            backVideoURL: manifest.backVideoURL,
            audioURL: manifest.audioURL,
            audioStemURLs: manifest.audioStems.compactMap(\.fileURL),
            stagingAudioFilesByRouteID: stagingAudioFilesByRouteID,
            manifest: manifest,
            readback: nil,
            frontHorizonVideoURL: finishedHorizonURLs[.front],
            backHorizonVideoURL: finishedHorizonURLs[.back],
            frontHorizonFirstSourceSeconds: finishedHorizonOrigins[.front],
            backHorizonFirstSourceSeconds: finishedHorizonOrigins[.back],
            horizonOutputErrors: horizonOutputErrors,
            realtimePiPVideoURL: realtimePiPURL,
            realtimePiPFailure: realtimePiPFailure,
            realtimePiPHostStartSeconds: realtimePiPHostStartSeconds,
            compositionVideoBitRate: compositionBitRate
        )
        if stabilizationTailTimedOut {
            CameraDiagnostics.shared.record("multicam_stabilization_tail_timeout", fields: [
                "originals_preserved": "true", "manifest_written": "true", "timeout_seconds": "6"
            ])
            throw CaptureError.captureFailed(
                "The stabilized capture tail did not arrive within 6 seconds. Source files and their manifest were preserved."
            )
        }
        guard validateReadback else {
            CameraDiagnostics.shared.record("multicam_recording_readback_deferred", fields: [
                "delivered_frames": String(frameTotals.delivered),
                "dropped_frames": String(frameTotals.dropped),
                "reason": "durable_save_priority"
            ])
            return durableTake
        }
        do {
            let hasSharedAudio = manifest.audioStems.contains { $0.role == .aggregate }
            let expectsFrontAudio = hasSharedAudio
                || manifest.audioStems.contains { $0.role == .frontCamera }
            let expectsBackAudio = hasSharedAudio
                || manifest.audioStems.contains { $0.role == .backCamera }
            async let frontReadback = Self.validateTrackReadback(
                at: manifest.frontVideoURL,
                side: "front",
                expectsAudio: expectsFrontAudio
            )
            async let backReadback = Self.validateTrackReadback(
                at: manifest.backVideoURL,
                side: "back",
                expectsAudio: expectsBackAudio
            )
            let movieReadbacks = try await (frontReadback, backReadback)
            let expectedStemDuration = max(
                movieReadbacks.0.videoEndSeconds,
                movieReadbacks.1.videoEndSeconds
            )
            var audioStemReadbackCount = 0
            var audioStemSampleCount = 0
            for stem in manifest.audioStems {
                guard let fileURL = stagingAudioFilesByRouteID[stem.routeID]
                    ?? stem.fileURL else { continue }
                let readback = try await MediaTrackReadback.validateAudio(
                    at: fileURL,
                    expectedDurationSeconds: expectedStemDuration,
                    // WAVFIX1004: use the same Front/Rear/Aux name as the meter.
                    label: "\(waveformLabel(for: stem.role)) 마이크 WAV"
                )
                audioStemReadbackCount += 1
                audioStemSampleCount += readback.sampleCount
                CameraDiagnostics.shared.record("multicam_audio_stem_readback", fields: [
                    "role": stem.role.rawValue,
                    "file_extension": fileURL.pathExtension.lowercased(),
                    "sample_count": String(readback.sampleCount),
                    "first_pts_seconds": String(format: "%.6f", readback.firstPresentationSeconds),
                    "last_pts_seconds": String(format: "%.6f", readback.lastPresentationSeconds),
                    "end_seconds": String(format: "%.6f", readback.maximumEndSeconds),
                    "max_pts_regression_ms": String(
                        format: "%.3f",
                        readback.maximumRegressionSeconds * 1_000
                    )
                ])
            }
            let droppedFrameReasons = frameTotals.droppedReasons
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ",")
            CameraDiagnostics.shared.record("multicam_frame_telemetry", fields: [
                "delivered_frames": String(frameTotals.delivered),
                "dropped_frames": String(frameTotals.dropped),
                "dropped_frame_reasons": droppedFrameReasons,
                "dropped_frame_rate": String(frameTotals.droppedFrameRate),
                "encoder_back_pressure": String(recorder.backPressureRate()),
                "audio_writer_back_pressure": String(recorder.audioBackPressureRate())
            ])
            let takeReadback = DualCaptureTakeReadback(
                front: movieReadbacks.0,
                back: movieReadbacks.1,
                audioStemCount: audioStemReadbackCount,
                audioStemSampleCount: audioStemSampleCount,
                deliveredFrames: frameTotals.delivered,
                droppedFrames: frameTotals.dropped,
                droppedFrameReasons: frameTotals.droppedReasons,
                encoderBackPressure: recorder.backPressureRate(),
                audioWriterBackPressure: recorder.audioBackPressureRate()
            )
            CameraDiagnostics.shared.record("multicam_recording_readback_complete", fields: [
                "front_encoded_dimensions": "\(takeReadback.front.encodedWidth)x\(takeReadback.front.encodedHeight)",
                "front_nominal_fps": String(takeReadback.front.nominalFrameRate),
                "front_measured_fps": String(format: "%.3f", takeReadback.front.measuredFrameRate),
                "front_duration_seconds": String(format: "%.3f", takeReadback.front.durationSeconds),
                "back_encoded_dimensions": "\(takeReadback.back.encodedWidth)x\(takeReadback.back.encodedHeight)",
                "back_nominal_fps": String(takeReadback.back.nominalFrameRate),
                "back_measured_fps": String(format: "%.3f", takeReadback.back.measuredFrameRate),
                "back_duration_seconds": String(format: "%.3f", takeReadback.back.durationSeconds),
                "front_audio_track_count": String(takeReadback.front.audioTrackCount),
                "back_audio_track_count": String(takeReadback.back.audioTrackCount),
                "audio_stem_count": String(takeReadback.audioStemCount),
                "audio_stem_sample_count": String(takeReadback.audioStemSampleCount),
                "dropped_frames": String(takeReadback.droppedFrames),
                "dropped_frame_reasons": droppedFrameReasons,
                "encoder_back_pressure": String(takeReadback.encoderBackPressure),
                "audio_writer_back_pressure": String(takeReadback.audioWriterBackPressure)
            ])
            return DualCaptureTake(
                frontVideoURL: manifest.frontVideoURL,
                backVideoURL: manifest.backVideoURL,
                audioURL: manifest.audioURL,
                audioStemURLs: manifest.audioStems.compactMap(\.fileURL),
                stagingAudioFilesByRouteID: stagingAudioFilesByRouteID,
                manifest: manifest,
                readback: takeReadback,
                frontHorizonVideoURL: finishedHorizonURLs[.front],
                backHorizonVideoURL: finishedHorizonURLs[.back],
                frontHorizonFirstSourceSeconds: finishedHorizonOrigins[.front],
                backHorizonFirstSourceSeconds: finishedHorizonOrigins[.back],
                horizonOutputErrors: horizonOutputErrors,
                realtimePiPVideoURL: realtimePiPURL,
                realtimePiPFailure: realtimePiPFailure,
                realtimePiPHostStartSeconds: realtimePiPHostStartSeconds,
                compositionVideoBitRate: compositionBitRate
            )
        } catch {
            CameraDiagnostics.shared.record("multicam_failed_staging_preserved", fields: [
                "exists_after": String(FileManager.default.fileExists(atPath: takeDirectory.path)),
                "reason": "readback"
            ])
            CameraMediaReadbackAdapter.recordSkewFailure(error)
            throw CameraMediaReadbackAdapter.captureError(error)
        }
    }

    private static func validateTrackReadback(
        at url: URL,
        side: String,
        expectsAudio: Bool
    ) async throws -> DualCaptureTrackReadback {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard fileSize > 0 else {
                throw CaptureError.captureFailed("\(side) 영상 파일이 비어 있습니다.")
            }
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw CaptureError.captureFailed("\(side) 영상 트랙이 없습니다.")
            }
            let readback = try await MediaTrackReadback.validateMovie(
                at: url,
                expectsAudio: expectsAudio,
                label: "\(side) 녹화"
            )
            let videoDecode = try await Self.validateVideoFrameDecode(
                at: url,
                durationSeconds: readback.durationSeconds
            )
            async let naturalSize = track.load(.naturalSize)
            async let transform = track.load(.preferredTransform)
            async let frameRate = track.load(.nominalFrameRate)
            async let dataRate = track.load(.estimatedDataRate)
            let values = try await (
                naturalSize,
                transform,
                frameRate,
                dataRate
            )
            let geometry = try MediaTrackGeometryValidator.validate(
                naturalSize: values.0,
                preferredTransform: values.1
            )
            let audioStartSeconds = readback.firstAudioPresentationSeconds
            let videoStartSeconds = readback.video.minimumPresentationSeconds
            let audioVideoStartSkewMilliseconds = audioStartSeconds.map {
                abs($0 - videoStartSeconds) * 1_000
            }
            let measuredDuration = max(
                readback.video.maximumEndSeconds - readback.video.minimumPresentationSeconds,
                0
            )
            let measuredFrameRate = measuredDuration > 0
                ? Double(readback.video.sampleCount) / measuredDuration
                : 0
            CameraDiagnostics.shared.record("multicam_recording_track_readback", fields: [
                "side": side,
                "file_extension": url.pathExtension.lowercased(),
                "encoded_width": String(geometry.encodedWidth),
                "encoded_height": String(geometry.encodedHeight),
                "presentation_width": String(geometry.presentationWidth),
                "presentation_height": String(geometry.presentationHeight),
                "nominal_fps": String(values.2),
                "measured_fps": String(format: "%.3f", measuredFrameRate),
                "estimated_bit_rate": String(values.3),
                "duration_seconds": String(readback.durationSeconds),
                "file_bytes": String(fileSize),
                "video_sample_count": String(readback.video.sampleCount),
                "audio_sample_count": String(readback.audioSampleCount),
                "audio_track_count": String(readback.audio.count),
                "video_start_seconds": String(format: "%.6f", videoStartSeconds),
                "video_last_pts_seconds": String(
                    format: "%.6f",
                    readback.video.lastPresentationSeconds
                ),
                "video_end_seconds": String(format: "%.6f", readback.video.maximumEndSeconds),
                "video_max_pts_regression_ms": String(
                    format: "%.3f",
                    readback.video.maximumRegressionSeconds * 1_000
                ),
                "audio_start_seconds": audioStartSeconds.map {
                    String(format: "%.6f", $0)
                } ?? "none",
                "audio_end_seconds": readback.lastAudioEndSeconds.map {
                    String(format: "%.6f", $0)
                } ?? "none",
                "audio_video_start_skew_ms": audioVideoStartSkewMilliseconds.map {
                    String(format: "%.3f", $0)
                } ?? "none",
                "video_decode": String(videoDecode)
            ])
            return DualCaptureTrackReadback(
                encodedWidth: geometry.encodedWidth,
                encodedHeight: geometry.encodedHeight,
                nominalFrameRate: Double(values.2),
                measuredFrameRate: measuredFrameRate,
                durationSeconds: readback.durationSeconds,
                videoSampleCount: readback.video.sampleCount,
                audioSampleCount: readback.audioSampleCount,
                audioTrackCount: readback.audio.count,
                videoEndSeconds: readback.video.maximumEndSeconds,
                videoDecode: videoDecode
            )
        } catch {
            var fields = await Self.trackReadbackFailureFields(at: url)
            fields["side"] = side
            fields["file_extension"] = url.pathExtension.lowercased()
            CameraMediaReadbackAdapter.recordSkewFailure(error)
            if let readbackError = error as? MediaTrackReadbackError,
               case .audioVideoSkew(let evidence) = readbackError {
                fields.merge(CameraMediaReadbackAdapter.skewFields(evidence)) { _, new in new }
            }
            CameraDiagnostics.shared.record(
                error: error,
                event: "multicam_recording_track_readback_failed",
                fields: fields
            )
            throw CameraMediaReadbackAdapter.captureError(error)
        }
    }

    private static func validateVideoFrameDecode(
        at url: URL,
        durationSeconds: Double
    ) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let previewSeconds = durationSeconds.isFinite
            ? min(max(durationSeconds * 0.1, 0.05), 0.5)
            : 0
        do {
            _ = try await generator.image(
                at: CMTime(seconds: previewSeconds, preferredTimescale: 600)
            )
            return true
        } catch {
            _ = try await generator.image(at: .zero)
            return true
        }
    }

    private static func trackReadbackFailureFields(at url: URL) async -> [String: String] {
        var fields: [String: String] = [
            "file_exists": String(FileManager.default.fileExists(atPath: url.path))
        ]
        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let fileSize = attributes[.size] as? NSNumber {
            fields["file_bytes"] = String(fileSize.int64Value)
        }
        let asset = AVURLAsset(url: url)
        if let duration = try? await asset.load(.duration), duration.isNumeric,
           duration.seconds.isFinite {
            fields["file_duration_seconds"] = String(format: "%.6f", duration.seconds)
        }
        guard let videoTracks = try? await asset.loadTracks(withMediaType: .video),
              let video = videoTracks.first,
              let videoRange = try? await video.load(.timeRange),
              videoRange.start.isNumeric,
              videoRange.duration.isNumeric else {
            return fields
        }
        let videoEndSeconds = CMTimeRangeGetEnd(videoRange).seconds
        fields["video_track_start_seconds"] = String(
            format: "%.6f",
            videoRange.start.seconds
        )
        fields["video_track_end_seconds"] = String(format: "%.6f", videoEndSeconds)
        guard let audioTracks = try? await asset.loadTracks(withMediaType: .audio) else {
            return fields
        }
        var longestAudioEndSeconds: Double?
        for audio in audioTracks {
            guard let range = try? await audio.load(.timeRange),
                  range.start.isNumeric,
                  range.duration.isNumeric else { continue }
            let endSeconds = CMTimeRangeGetEnd(range).seconds
            guard endSeconds.isFinite else { continue }
            longestAudioEndSeconds = max(longestAudioEndSeconds ?? endSeconds, endSeconds)
        }
        if let longestAudioEndSeconds {
            fields["audio_track_end_seconds"] = String(
                format: "%.6f",
                longestAudioEndSeconds
            )
            fields["audio_video_end_skew_ms"] = String(
                format: "%.3f",
                abs(longestAudioEndSeconds - videoEndSeconds) * 1_000
            )
        }
        return fields
    }

    private func requestAuthorization() async throws {
        let videoStatus = await CameraHardwareDiscovery.requestAuthorization(for: .video)
        CameraDiagnostics.shared.record("multicam_video_authorization", fields: [
            "status": videoStatus.rawValue
        ])
        switch videoStatus {
        case .authorized:
            break
        case .restricted:
            throw CaptureError.cameraRestricted
        case .denied, .notDetermined:
            throw CaptureError.cameraDenied
        case .unavailable:
            throw CaptureError.cameraDenied
        }

        guard CameraHardwareDiscovery.defaultAudioDevice() != nil else {
            CameraDiagnostics.shared.record("multicam_audio_authorization", fields: [
                "status": "no_audio_device"
            ])
            return
        }
        let audioStatus = await CameraHardwareDiscovery.requestAuthorization(for: .audio)
        CameraDiagnostics.shared.record("multicam_audio_authorization", fields: [
            "status": audioStatus.rawValue
        ])
    }

    private func configureIfNeeded(
        frontDeviceID: String?,
        backDeviceID: String?
    ) throws {
        guard !configured else { return }
        let discovery = discoverCameraPair(
            preferredFrontDeviceID: frontDeviceID,
            preferredBackDeviceID: backDeviceID
        )
        guard let front = discovery.front, let back = discovery.back else {
            throw CaptureError.unsupported("선택한 MultiCam 센서 조합을 찾지 못했습니다.")
        }
        guard discovery.isSupportedPair else {
            throw CaptureError.unsupported("선택한 MultiCam 센서 조합은 동시에 사용할 수 없습니다.")
        }
        do {
            try graph.configureIfNeeded(
                front: front,
                back: back,
                frontVideoDelegate: frontSensorDriver,
                backVideoDelegate: backSensorDriver
            )
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "multicam_graph_configuration_failed")
            throw Self.mapRuntimeError(error)
        }
        refreshSensorOrientationResolutions()
        installAudioWaveformDelegates()
        // NGHTHZ2801: enable automatic low-light (night) boost on both MultiCam
        // constituent devices so night mode applies to multi capture as well.
        for device in [front, back] where device.isLowLightBoostSupported {
            if (try? device.lockForConfiguration()) != nil {
                device.automaticallyEnablesLowLightBoostWhenAvailable = true
                device.unlockForConfiguration()
            }
        }
    }

    private func installAudioWaveformDelegates() {
        guard let audioWaveformMeter, !audioRoutes.isEmpty else {
            audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
            delegates = [frontVideoDelegate, backVideoDelegate].compactMap { $0 as NSObject? }
            return
        }
        let waveformSampleHandler = makeWaveformSampleHandler(for: audioWaveformMeter)
        let waveformGeneration = audioWaveformMeter.currentGeneration()
        let audioDelegates = audioRoutes.map { route in
            MultiCameraSampleBufferDelegate(
                side: nil,
                audioRouteID: route.descriptor.routeID,
                waveformSampleHandler: waveformSampleHandler,
                waveformRouteID: waveformRouteID(for: route.descriptor),
                waveformLabel: waveformLabel(for: route.descriptor.role),
                waveformIsShared: waveformIsShared(route.descriptor),
                waveformGeneration: waveformGeneration,
                recordDiagnostic: { event, fields in
                    CameraDiagnostics.shared.record(event, fields: fields)
                }
            )
        }
        delegates = [frontVideoDelegate, backVideoDelegate].compactMap { $0 as NSObject? }
            + audioDelegates.map { $0 as NSObject }
        for (route, delegate) in zip(audioRoutes, audioDelegates) {
            route.output.setSampleBufferDelegate(delegate, queue: route.queue)
        }
    }

    private func waveformRouteID(for descriptor: DualCaptureAudioRouteDescriptor) -> String {
        "multicam.\(descriptor.role.rawValue).\(descriptor.routeID)"
    }

    private func makeWaveformSampleHandler(
        for meter: AudioWaveformMeter
    ) -> MultiCameraWaveformSampleHandler {
        { sampleBuffer, routeID, label, isShared, generation in
            meter.consume(
                sampleBuffer,
                routeID: routeID,
                label: label,
                isShared: isShared,
                generation: generation
            )
        }
    }

    private func waveformLabel(for role: DualCaptureAudioRole) -> String {
        switch role {
        case .frontCamera: "Front"
        case .backCamera: "Rear"
        case .aggregate: "Shared"
        // MICNAM1003: this extra input is still metered/recorded; name its UI role.
        case .unused: "Aux"
        }
    }

    private func waveformIsShared(_ descriptor: DualCaptureAudioRouteDescriptor) -> Bool {
        descriptor.role == .aggregate
            || (frontAudioRouteID == descriptor.routeID && backAudioRouteID == descriptor.routeID)
    }

    private func refreshSensorOrientationResolutions() {
        orientationEpoch &+= 1
        let sensors: [(device: AVCaptureDevice?, driver: CameraSensorDriver,
                       slot: String, override: Double?)] = [
            (frontInput?.device, frontSensorDriver, "front", frontRotationOverride),
            (backInput?.device, backSensorDriver, "back", backRotationOverride)
        ]
        for (device, driver, slot, paneOverride) in sensors {
            guard let device else { continue }
            let role = sensorRole(for: device)
            let isPhysicallyFront = device.position == .front
            let sensor = sensorOrientationRegistry.snapshot(
                device: device,
                role: role,
                orientationEpoch: orientationEpoch,
                supportsMirroring: isPhysicallyFront,
                mirrorsByDefault: isPhysicallyFront
            )
            // ROTAUT1005: Auto follows the committed physical cardinal, not an
            // earlier gravity snapshot. Manual angles use the same per-sensor
            // mapping: upright 0° is not raw AVFoundation 90° on every camera.
            let manualAngle = paneOverride
            let requestedAngle = manualAngle ?? Double(recordingRotationAngle)
            let resolvedAngle = sensorOrientationRegistry.captureRotationAngle(
                for: device, deviceOrientationAngle: requestedAngle
            )
            driver.setPreviewOrientationTarget(CameraOrientationResolution(
                sensor: sensor,
                canvas: .followDevice,
                mirror: isPhysicallyFront,
                physicalOrientation: physicalOrientation,
                previewRotationDegrees: resolvedAngle,
                captureRotationDegrees: resolvedAngle,
                orientationEpoch: orientationEpoch
            ))
            CameraDiagnostics.shared.record("multicam_sensor_orientation_resolved", fields: [
                "role": role.rawValue,
                "position": slot,
                "rotation_selection": manualAngle.map {
                    String(Int(($0 + 270).truncatingRemainder(dividingBy: 360)))
                } ?? "auto",
                "requested_device_angle": String(requestedAngle),
                "sensor_upright_angle": sensor.portraitCaptureAngle.map { String($0) } ?? "unknown",
                "coordinator_capture_angle": String(sensor.captureAngle),
                "coordinator_preview_angle": String(sensor.previewAngle),
                "target_preview_angle": String(resolvedAngle),
                "target_capture_angle": String(resolvedAngle),
                "physical_orientation": physicalOrientation.rawValue
            ])
        }
        updateHorizonProcessorOrientations()
    }

    private func updateHorizonProcessorOrientations() {
        guard horizonMode.isEnabled, !horizonProcessors.isEmpty else { return }
        let now = CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
        horizonProcessors[.front]?.setOrientation(
            baseRotationDegrees: portraitSensorRotationDegrees(for: .front) - resolvedHorizonCaptureRotationDegrees(for: .front),
            mirrored: horizonMirroredBySide[.front] ?? false,
            effectiveHostTimestamp: now
        )
        horizonProcessors[.back]?.setOrientation(
            baseRotationDegrees: portraitSensorRotationDegrees(for: .back) - resolvedHorizonCaptureRotationDegrees(for: .back),
            mirrored: horizonMirroredBySide[.back] ?? false,
            effectiveHostTimestamp: now
        )
    }

    private func portraitSensorRotationDegrees(for side: DualCaptureCameraSide) -> Double {
        guard let device = side == .front ? frontInput?.device : backInput?.device else { return 90 }
        return sensorOrientationRegistry.captureRotationAngle(for: device, deviceOrientationAngle: 90)
    }

    private func resolvedHorizonCaptureRotationDegrees(for side: DualCaptureCameraSide) -> Double {
        let resolvedBySensor = side == .front
            ? frontSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
            : backSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
        return resolvedBySensor
            ?? horizonCaptureRotationDegrees
            ?? Double(recordingRotationAngle)
    }

    private func sensorRole(for device: AVCaptureDevice) -> MultiCameraRole {
        if device.position == .front { return .front }
        switch device.deviceType {
        case .builtInUltraWideCamera: return .backUltraWide
        case .builtInTelephotoCamera: return .backTelephoto
        default: return .backWide
        }
    }

    private struct CameraPairDiscovery {
        let devices: [AVCaptureDevice]
        let front: AVCaptureDevice?
        let back: AVCaptureDevice?
        let isSupportedPair: Bool
        let supportedBackCameraIDs: [String]
        let deviceSummary: String
        let supportedSetSummary: String
    }

    private func discoverCameraPair(
        preferredFrontDeviceID: String? = nil,
        preferredBackDeviceID: String? = nil
    ) -> CameraPairDiscovery {
        let discovery = CameraHardwareDiscovery.discoverySession()
        let supportedSets = discovery.supportedMultiCamDeviceSets.map(Array.init)
        let descriptors = supportedSets.map { $0.map(Self.descriptor) }
        let selectedIDs = DualCaptureDevicePairSelector.select(
            availableDevices: discovery.devices.map(Self.descriptor),
            supportedSets: descriptors,
            preferredFrontID: preferredFrontDeviceID,
            preferredBackID: preferredBackDeviceID
        )
        let devicesByID = Dictionary(uniqueKeysWithValues: discovery.devices.map { ($0.uniqueID, $0) })
        let isSupportedPair: Bool = {
            guard let selectedIDs,
                  let front = devicesByID[selectedIDs.frontID],
                  let back = devicesByID[selectedIDs.backID] else { return false }
            if front.uniqueID == back.uniqueID {
                return front.formats.contains(where: \.isMultiCamSupported)
            }
            return supportedSets.contains { set in
                let ids = Set(set.map(\.uniqueID))
                return ids.contains(front.uniqueID) && ids.contains(back.uniqueID)
            }
        }()
        let supportedBackCameraIDs = Set(
            supportedSets.flatMap { set in
                set.filter { $0.position == .back }.map(\.uniqueID)
            }
            + discovery.devices.filter { device in
                device.position == .back
                    && device.formats.contains(where: \.isMultiCamSupported)
            }.map(\.uniqueID)
        ).sorted()
        let setSummary = supportedSets.enumerated().map { index, set in
            "set\(index)=[\(set.map(Self.deviceSummary).sorted().joined(separator: ","))]"
        }.joined(separator: ";")
        return CameraPairDiscovery(
            devices: discovery.devices,
            front: selectedIDs.flatMap { devicesByID[$0.frontID] },
            back: selectedIDs.flatMap { devicesByID[$0.backID] },
            isSupportedPair: isSupportedPair,
            supportedBackCameraIDs: supportedBackCameraIDs,
            deviceSummary: discovery.devices.map(Self.deviceSummary).joined(separator: ";"),
            supportedSetSummary: setSummary.isEmpty ? "none" : setSummary
        )
    }

    private struct MultiCamFormatInventory {
        let sensorFormats: [MultiCameraSensorVideoFormat]
        let streamFormats: [SensorVideoFormat]
        let sensorGeneration: UInt64
        private let formatsByID: [String: AVCaptureDevice.Format]
        private let idsByFormatIdentity: [ObjectIdentifier: String]

        init(device: AVCaptureDevice) {
            var sensorFormats: [MultiCameraSensorVideoFormat] = []
            var streamFormats: [SensorVideoFormat] = []
            var formatsByID: [String: AVCaptureDevice.Format] = [:]
            var idsByFormatIdentity: [ObjectIdentifier: String] = [:]
            var generation: UInt64 = 14_695_981_039_346_656_037
            func mix(_ text: String) {
                for byte in text.utf8 {
                    generation ^= UInt64(byte)
                    generation &*= 1_099_511_628_211
                }
            }
            mix(device.uniqueID)

            for (index, format) in device.formats.enumerated() {
                let id = MultiCamCaptureService.formatID(for: format, index: index)
                formatsByID[id] = format
                idsByFormatIdentity[ObjectIdentifier(format)] = id
                guard format.isMultiCamSupported else { continue }

                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let ranges = format.videoSupportedFrameRateRanges.map {
                    SensorFrameRateRange(minimum: $0.minFrameRate, maximum: $0.maxFrameRate)
                }
                sensorFormats.append(MultiCameraSensorVideoFormat(
                    id: id,
                    width: Int(dimensions.width),
                    height: Int(dimensions.height),
                    frameRateRanges: ranges,
                    isBinned: format.isVideoBinned,
                    deviceOrder: index
                ))
                if let minimum = ranges.map(\.minimum).min(),
                   let maximum = ranges.map(\.maximum).max(), maximum > 0 {
                    streamFormats.append(SensorVideoFormat(
                        id: id,
                        width: Int(dimensions.width),
                        height: Int(dimensions.height),
                        minimumFrameRate: minimum,
                        maximumFrameRate: maximum,
                        supportsHDR: format.isVideoHDRSupported,
                        supportsMultiCam: true,
                        bitDepth: format.isVideoHDRSupported ? 10 : 8,
                        supportsStabilization: format.isVideoStabilizationModeSupported(.standard)
                            || format.isVideoStabilizationModeSupported(.cinematicExtended),
                        frameRateRanges: ranges
                    ))
                }
                let nativeRanges = format.videoSupportedFrameRateRanges.map {
                    "\($0.minFrameRate)-\($0.maxFrameRate)"
                }.joined(separator: ",")
                mix(
                    "\(index)|\(dimensions.width)x\(dimensions.height)|\(nativeRanges)|"
                        + "\(format.isVideoHDRSupported)|\(format.isVideoBinned)"
                )
            }

            self.sensorFormats = sensorFormats
            self.streamFormats = streamFormats
            self.sensorGeneration = generation
            self.formatsByID = formatsByID
            self.idsByFormatIdentity = idsByFormatIdentity
        }

        func format(matching id: String) -> AVCaptureDevice.Format? {
            formatsByID[id]
        }

        func id(for format: AVCaptureDevice.Format) -> String? {
            idsByFormatIdentity[ObjectIdentifier(format)]
        }

        func matchingFormats(width: Int, height: Int, frameRate: Double) -> [AVCaptureDevice.Format] {
            MultiCameraVideoFormatPolicy.matchingFormats(
                sensorFormats,
                width: width,
                height: height,
                frameRate: frameRate
            ).compactMap { formatsByID[$0.id] }
        }
    }

    private static func sensorVideoCapability(
        for device: AVCaptureDevice,
        inventory: MultiCamFormatInventory
    ) -> SensorVideoCapability {
        let stream = streamCapability(for: device, inventory: inventory)
        return SensorVideoCapability(
            deviceID: stream.deviceID,
            position: stream.position == .front ? .front : .back,
            lensKind: CameraCore.CameraLensKind(
                rawValue: CameraHardwareDiscovery.sensorKind(for: device.deviceType).rawValue
            ) ?? .unknown,
            formats: stream.formats
        )
    }

    private static func streamCapability(
        for device: AVCaptureDevice,
        inventory: MultiCamFormatInventory
    ) -> DualCaptureStreamCapability {
        let activeDimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        return DualCaptureStreamCapability(
            deviceID: device.uniqueID,
            deviceName: device.localizedName,
            position: device.position == .front ? .front : .back,
            formats: inventory.streamFormats,
            activeFormatID: inventory.id(for: device.activeFormat),
            activeWidth: Int(activeDimensions.width),
            activeHeight: Int(activeDimensions.height),
            activeMinimumFrameRate: MultiCameraVideoFormatPolicy.frameRate(
                from: device.activeVideoMaxFrameDuration
            ),
            activeMaximumFrameRate: MultiCameraVideoFormatPolicy.frameRate(
                from: device.activeVideoMinFrameDuration
            )
        )
    }

    private static func formatID(for format: AVCaptureDevice.Format, index: Int) -> String {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        return "format-\(index)-\(dimensions.width)x\(dimensions.height)-\(maxFPS)"
    }

    private static func formatPlanKey(
        front: AVCaptureDevice,
        back: AVCaptureDevice,
        configuration: DualCaptureVideoConfiguration,
        frontInventory: MultiCamFormatInventory,
        backInventory: MultiCamFormatInventory,
        stabilization: VideoConnectionStabilizationPreference
    ) -> MultiCamFormatPlanKey {
        MultiCamFormatPlanKey(
            frontDeviceID: front.uniqueID,
            backDeviceID: back.uniqueID,
            frontSensorGeneration: frontInventory.sensorGeneration,
            backSensorGeneration: backInventory.sensorGeneration,
            configuration: configuration.multiCameraRuntimeValue,
            stabilizationModeRawValue: stabilization.modeRawValue
        )
    }

    private func applyVideoConfiguration(
        _ requested: DualCaptureVideoConfiguration,
        checkpoint: MultiCamOperationCheckpoint
    ) async throws -> DualCaptureAppliedVideoConfiguration {
        cancelledOperationRestart?.cancel()
        cancelledOperationRestart = nil
        try await checkpoint()
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0,
              let front = frontInput?.device,
              let back = backInput?.device else { throw CaptureError.notConfigured }
        // Format recovery also calls this directly on an already running graph.
        let resumesPreview = session.isRunning
        if resumesPreview {
            session.stopRunning()
            frontQueue.sync { }
            backQueue.sync { }
        }
        defer {
            if resumesPreview, configured, !session.isRunning {
                if Task.isCancelled { scheduleRestartAfterCancelledOperation() } else { session.startRunning() }
            }
        }
        if front === back {
            return try await applySharedDeviceVideoConfiguration(
                requested,
                device: front,
                checkpoint: checkpoint
            )
        }
        let frontInventory = Self.MultiCamFormatInventory(device: front)
        let backInventory = Self.MultiCamFormatInventory(device: back)
        let frontFormats = frontInventory.sensorFormats
        let backFormats = backInventory.sensorFormats
        let frontRequest = DualCaptureVideoConfiguration(
            resolution: requested.resolution(for: .front),
            frameRate: MultiCameraVideoFormatPolicy.normalizedFrameRate(
                requested.frameRate(for: .front),
                resolution: requested.resolution(for: .front).multiCameraRuntimeValue,
                formats: frontFormats
            ),
            codec: requested.codec,
            mainPane: requested.mainPane
        )
        let backRequest = DualCaptureVideoConfiguration(
            resolution: requested.resolution(for: .back),
            frameRate: MultiCameraVideoFormatPolicy.normalizedFrameRate(
                requested.frameRate(for: .back),
                resolution: requested.resolution(for: .back).multiCameraRuntimeValue,
                formats: backFormats
            ),
            codec: requested.codec,
            mainPane: requested.mainPane
        )
        let negotiated = DualSensorVideoNegotiator().negotiate(
            front: Self.sensorVideoCapability(for: front, inventory: frontInventory),
            back: Self.sensorVideoCapability(for: back, inventory: backInventory),
            frontRequest: SensorVideoRequest(
                width: frontRequest.resolution.isAutomatic ? nil : frontRequest.resolution.width,
                height: frontRequest.resolution.isAutomatic ? nil : frontRequest.resolution.height,
                frameRate: frontRequest.frameRate
            ),
            backRequest: SensorVideoRequest(
                width: backRequest.resolution.isAutomatic ? nil : backRequest.resolution.width,
                height: backRequest.resolution.isAutomatic ? nil : backRequest.resolution.height,
                frameRate: backRequest.frameRate
            )
        )
        guard let negotiated,
              let negotiatedFrontFormat = frontInventory.format(matching: negotiated.front.formatID),
              let negotiatedBackFormat = backInventory.format(matching: negotiated.back.formatID) else {
            throw CaptureError.unsupported("요청한 전·후면 MultiCam 해상도와 FPS를 적용할 수 없습니다.")
        }
        let negotiatedFrontOption = DualCaptureVideoOption(
            resolution: CaptureVideoResolution(
                width: negotiated.front.width,
                height: negotiated.front.height
            ),
            frameRate: negotiated.front.frameRate,
            width: negotiated.front.width,
            height: negotiated.front.height
        )
        let negotiatedBackOption = DualCaptureVideoOption(
            resolution: CaptureVideoResolution(
                width: negotiated.back.width,
                height: negotiated.back.height
            ),
            frameRate: negotiated.back.frameRate,
            width: negotiated.back.width,
            height: negotiated.back.height
        )
        let frontOptions = [negotiatedFrontOption] + MultiCameraVideoFormatPolicy.rankedFallbacks(
            for: frontRequest.multiCameraRuntimeValue,
            options: MultiCameraVideoFormatPolicy.videoOptions(for: frontFormats)
        ).map(\.dualCaptureValue).filter { $0 != negotiatedFrontOption }
        let backOptions = [negotiatedBackOption] + MultiCameraVideoFormatPolicy.rankedFallbacks(
            for: backRequest.multiCameraRuntimeValue,
            options: MultiCameraVideoFormatPolicy.videoOptions(for: backFormats)
        ).map(\.dualCaptureValue).filter { $0 != negotiatedBackOption }
        let codec: CaptureVideoCodec = requested.codec == .proRes422 ? .hevc : requested.codec
        let planKey = Self.formatPlanKey(
            front: front,
            back: back,
            configuration: requested,
            frontInventory: frontInventory,
            backInventory: backInventory,
            stabilization: requestedStabilization
        )
        var formatApplicationCount = 0
        var formatScanApplicationCount = 0
        var usedCachedPlan = false
        var selected: (
            frontOption: DualCaptureVideoOption,
            backOption: DualCaptureVideoOption,
            frontFormat: AVCaptureDevice.Format,
            backFormat: AVCaptureDevice.Format,
            hdrApplied: Bool
        )?
        var shouldRestoreConfiguration = true
        let previousFrontConfiguration = MultiCameraCaptureGraphRuntime.captureDeviceConfiguration(front)
        let previousBackConfiguration = MultiCameraCaptureGraphRuntime.captureDeviceConfiguration(back)
        let rollbackFrontInput = frontInput
        let rollbackBackInput = backInput
        let previousFrontMinimumFrameDurationOverride = rollbackFrontInput?.videoMinFrameDurationOverride
        let previousBackMinimumFrameDurationOverride = rollbackBackInput?.videoMinFrameDurationOverride
        defer {
            if shouldRestoreConfiguration {
                session.beginConfiguration()
                do {
                    try MultiCameraCaptureGraphRuntime.restoreDeviceConfiguration(
                        previousFrontConfiguration,
                        on: front
                    )
                } catch {
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "multicam_independent_scan_front_rollback_failed"
                    )
                }
                do {
                    try MultiCameraCaptureGraphRuntime.restoreDeviceConfiguration(
                        previousBackConfiguration,
                        on: back
                    )
                } catch {
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "multicam_independent_scan_back_rollback_failed"
                    )
                }
                if let rollbackFrontInput, let previousFrontMinimumFrameDurationOverride {
                    rollbackFrontInput.videoMinFrameDurationOverride = previousFrontMinimumFrameDurationOverride
                }
                if let rollbackBackInput, let previousBackMinimumFrameDurationOverride {
                    rollbackBackInput.videoMinFrameDurationOverride = previousBackMinimumFrameDurationOverride
                }
                session.commitConfiguration()
            }
        }

        if let cached = formatPlanCache.plan(for: planKey),
           let frontFormat = frontInventory.format(matching: cached.frontFormatID),
           let backFormat = backInventory.format(matching: cached.backFormatID) {
            do {
                let frontOption = cached.frontOption.dualCaptureValue
                let backOption = cached.backOption.dualCaptureValue
                try await checkpoint()
                formatApplicationCount += 1
                try graph.applyFormats(
                    front: frontFormat,
                    back: backFormat,
                    frontFrameRate: frontOption.frameRate,
                    backFrameRate: backOption.frameRate,
                    frontDevice: front,
                    backDevice: back,
                    hdrEnabled: cached.hdrApplied
                )
                try await checkpoint()
                let resourceCosts = graph.resourceCostSnapshot()
                if MultiCameraResourceCostPolicy.isWithinBudget(
                    hardwareCost: resourceCosts.hardwareCost,
                    systemPressureCost: resourceCosts.systemPressureCost
                ) {
                    selected = (
                        frontOption,
                        backOption,
                        frontFormat,
                        backFormat,
                        cached.hdrApplied
                    )
                    usedCachedPlan = true
                    lastFormatPlanCacheHit = true
                    CameraDiagnostics.shared.record("multicam_format_plan_cache_hit", fields: [
                        "front_format_id": cached.frontFormatID,
                        "back_format_id": cached.backFormatID,
                        "configuration_scan_count": "0",
                        "format_application_count": "1",
                        "hardware_cost": String(resourceCosts.hardwareCost),
                        "system_pressure_cost": String(resourceCosts.systemPressureCost)
                    ])
                } else {
                    formatPlanCache.removePlan(for: planKey)
                    CameraDiagnostics.shared.record("multicam_format_plan_cache_rejected", fields: [
                        "reason": "resource_cost_changed",
                        "hardware_cost": String(resourceCosts.hardwareCost),
                        "system_pressure_cost": String(resourceCosts.systemPressureCost)
                    ])
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                formatPlanCache.removePlan(for: planKey)
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_format_plan_cache_rejected",
                    fields: ["reason": "format_apply_failed"]
                )
            }
        } else {
            formatPlanCache.removePlan(for: planKey)
        }

        let scan = try await MultiCameraIndependentFormatScanner.scan(
            isolatedBy: self,
            frontOptions: selected == nil ? frontOptions.map(\.multiCameraRuntimeValue) : [],
            backOptions: selected == nil ? backOptions.map(\.multiCameraRuntimeValue) : [],
            mainPane: requested.mainPane,
            requestedHDR: requested.hdrEnabled,
            checkpoint: checkpoint,
            frontFormats: { option in
                let matching = frontInventory.matchingFormats(
                        width: option.width,
                        height: option.height,
                        frameRate: option.frameRate
                    )
                let compatible = VideoStabilizationConnectionRuntime.compatibleFormats(
                    for: requestedStabilization, among: matching, requiresHDR: requested.hdrEnabled)
                if requestedStabilization != .off, requestedStabilization != .automatic,
                   !compatible.isEmpty { return compatible }
                return option == negotiatedFrontOption.multiCameraRuntimeValue
                    ? [negotiatedFrontFormat] : matching
            },
            backFormats: { option in
                let matching = backInventory.matchingFormats(
                        width: option.width,
                        height: option.height,
                        frameRate: option.frameRate
                    )
                let compatible = VideoStabilizationConnectionRuntime.compatibleFormats(
                    for: requestedStabilization, among: matching, requiresHDR: requested.hdrEnabled)
                if requestedStabilization != .off, requestedStabilization != .automatic,
                   !compatible.isEmpty { return compatible }
                return option == negotiatedBackOption.multiCameraRuntimeValue
                    ? [negotiatedBackFormat] : matching
            },
            hdrApplied: { frontFormat, backFormat in
                requested.hdrEnabled
                    && codec == .hevc
                    && frontFormat.isVideoHDRSupported
                    && backFormat.isVideoHDRSupported
                    && frontOutput.availableVideoPixelFormatTypes.contains(
                        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                    )
                    && backOutput.availableVideoPixelFormatTypes.contains(
                        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                    )
            },
            apply: { candidate, phase in
                formatApplicationCount += 1
                if phase == .candidate { formatScanApplicationCount += 1 }
                do {
                    try graph.applyFormats(
                        front: candidate.frontFormat,
                        back: candidate.backFormat,
                        frontFrameRate: candidate.frontOption.frameRate,
                        backFrameRate: candidate.backOption.frameRate,
                        frontDevice: front,
                        backDevice: back,
                        hdrEnabled: candidate.hdrApplied
                    )
                    return true
                } catch {
                    let event = phase == .candidate
                        ? "multicam_independent_format_candidate_failed"
                        : "multicam_independent_format_selection_failed"
                    CameraDiagnostics.shared.record(error: error, event: event)
                    return false
                }
            },
            readCosts: {
                let resourceCosts = graph.resourceCostSnapshot()
                return (
                    hardwareCost: resourceCosts.hardwareCost,
                    pressureCost: resourceCosts.systemPressureCost
                )
            },
            didEvaluate: { candidate, preflight in
                CameraDiagnostics.shared.record(
                    "multicam_independent_format_candidate_preflight",
                    fields: [
                        "front": "\(candidate.frontOption.resolution.rawValue)@\(candidate.frontOption.frameRate)",
                        "back": "\(candidate.backOption.resolution.rawValue)@\(candidate.backOption.frameRate)",
                        "front_format_id": frontInventory.id(for: candidate.frontFormat) ?? "unknown",
                        "back_format_id": backInventory.id(for: candidate.backFormat) ?? "unknown",
                        "front_binned": String(candidate.frontFormat.isVideoBinned),
                        "back_binned": String(candidate.backFormat.isVideoBinned),
                        "hardware_cost": String(preflight.hardwareCost),
                        "system_pressure_cost": String(preflight.pressureCost),
                        "accepted": String(preflight.accepted)
                    ]
                )
            },
            didFindBest: { candidate, preflight, pairCount in
                CameraDiagnostics.shared.record("multicam_independent_format_preflight", fields: [
                    "front": "\(candidate.frontOption.resolution.rawValue)@\(candidate.frontOption.frameRate)",
                    "back": "\(candidate.backOption.resolution.rawValue)@\(candidate.backOption.frameRate)",
                    "front_format_id": frontInventory.id(for: candidate.frontFormat) ?? "unknown",
                    "back_format_id": backInventory.id(for: candidate.backFormat) ?? "unknown",
                    "format_pair_count": String(pairCount),
                    "hardware_cost": String(preflight.hardwareCost),
                    "system_pressure_cost": String(preflight.pressureCost),
                    "accepted": String(preflight.accepted)
                ])
            },
            didRejectSelection: { _, preflight in
                CameraDiagnostics.shared.record("multicam_independent_format_selection_cost_changed", fields: [
                    "hardware_cost": String(preflight.hardwareCost),
                    "system_pressure_cost": String(preflight.pressureCost)
                ])
            }
        )
        if let selection = scan.selection {
            let candidate = selection.candidate
            selected = (
                candidate.frontOption.dualCaptureValue,
                candidate.backOption.dualCaptureValue,
                candidate.frontFormat,
                candidate.backFormat,
                candidate.hdrApplied
            )
        }
        guard let selected else {
            throw CaptureError.unsupported("MultiCam 비용 한도 안에서 전·후면 독립 포맷 조합을 적용할 수 없습니다.")
        }
        let selectedFrontFormatID = frontInventory.id(for: selected.frontFormat) ?? "unknown"
        let selectedBackFormatID = backInventory.id(for: selected.backFormat) ?? "unknown"
        if !usedCachedPlan {
            formatPlanCache.insert(
                ValidatedMultiCamFormatPlan(
                    frontOption: selected.frontOption.multiCameraRuntimeValue,
                    backOption: selected.backOption.multiCameraRuntimeValue,
                    frontFormatID: selectedFrontFormatID,
                    backFormatID: selectedBackFormatID,
                    hdrApplied: selected.hdrApplied
                ),
                for: planKey
            )
            CameraDiagnostics.shared.record("multicam_format_plan_cached", fields: [
                "front_format_id": selectedFrontFormatID,
                "back_format_id": selectedBackFormatID,
                "configuration_scan_count": String(formatScanApplicationCount),
                "format_application_count": String(formatApplicationCount)
            ])
        }
        let frontPixelFormats = Set(frontOutput.availableVideoPixelFormatTypes)
        let backPixelFormats = Set(backOutput.availableVideoPixelFormatTypes)
        let preferredPixelFormats = MultiCameraVideoFormatPolicy.preferredPixelFormatTypes(
            hdrApplied: selected.hdrApplied
        )
        let pixelFormat = preferredPixelFormats.first {
            frontPixelFormats.contains($0) && backPixelFormats.contains($0)
        }
        if let pixelFormat {
            let settings = [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat]
            frontOutput.videoSettings = settings
            backOutput.videoSettings = settings
        } else {
            // An empty dictionary keeps AVFoundation on each output's native format.
            // Do not force a format that only one output advertises: the setter raises
            // an Objective-C exception instead of returning a Swift error.
            frontOutput.videoSettings = [:]
            backOutput.videoSettings = [:]
        }
        CameraDiagnostics.shared.record("multicam_video_output_pixel_format", fields: [
            "selected": pixelFormat.map(String.init) ?? "native",
            "front_preview_sized": String(frontOutput.deliversPreviewSizedOutputBuffers),
            "back_preview_sized": String(backOutput.deliversPreviewSizedOutputBuffers),
            "front_available": frontPixelFormats.sorted().map(String.init).joined(separator: ","),
            "back_available": backPixelFormats.sorted().map(String.init).joined(separator: ",")
        ])
        let applied = DualCaptureVideoConfiguration(
            resolution: selected.backOption.resolution,
            frameRate: selected.backOption.frameRate,
            frontResolution: selected.frontOption.resolution,
            frontFrameRate: selected.frontOption.frameRate,
            backResolution: selected.backOption.resolution,
            backFrameRate: selected.backOption.frameRate,
            codec: codec,
            hdrEnabled: selected.hdrApplied,
            performancePolicy: requested.performancePolicy,
            encodingQuality: requested.encodingQuality,
            encoderTopology: requested.encoderTopology,
            processingMode: requested.processingMode,
            mainPane: requested.mainPane
        )
        let frontDimensions = CMVideoFormatDescriptionGetDimensions(selected.frontFormat.formatDescription)
        let backDimensions = CMVideoFormatDescriptionGetDimensions(selected.backFormat.formatDescription)
        var fallbackReasons = negotiated.fallbackReasons
        if pixelFormat == nil {
            fallbackReasons.append("pixel_format_fallback_native")
        }
        if requested.resolution(for: .front) != .automatic,
           requested.resolution(for: .front) != selected.frontOption.resolution {
            fallbackReasons.append("front_resolution_fallback")
        }
        if requested.frameRate(for: .front) > 0,
           requested.frameRate(for: .front) != selected.frontOption.frameRate {
            fallbackReasons.append("front_frame_rate_fallback")
        }
        if requested.resolution(for: .back) != .automatic,
           requested.resolution(for: .back) != selected.backOption.resolution {
            fallbackReasons.append("back_resolution_fallback")
        }
        if requested.frameRate(for: .back) > 0,
           requested.frameRate(for: .back) != selected.backOption.frameRate {
            fallbackReasons.append("back_frame_rate_fallback")
        }
        if requested.codec == .proRes422 { fallbackReasons.append("codec_fallback_prores_unavailable") }
        if requested.hdrEnabled != selected.hdrApplied { fallbackReasons.append("hdr_fallback_unavailable") }
        let result = DualCaptureAppliedVideoConfiguration(
            requested: requested,
            applied: applied,
            frontWidth: Int(frontDimensions.width),
            frontHeight: Int(frontDimensions.height),
            backWidth: Int(backDimensions.width),
            backHeight: Int(backDimensions.height),
            didFallback: !fallbackReasons.isEmpty,
            frontFormatID: selectedFrontFormatID,
            backFormatID: selectedBackFormatID,
            frontFrameRate: MultiCameraVideoFormatPolicy.frameRate(from: front.activeVideoMinFrameDuration),
            backFrameRate: MultiCameraVideoFormatPolicy.frameRate(from: back.activeVideoMinFrameDuration),
            fallbackReasons: fallbackReasons
        )
        let resourceCosts = graph.resourceCostSnapshot()
        CameraDiagnostics.shared.record("multicam_video_configuration_applied", fields: [
            "requested_resolution": requested.resolution.rawValue,
            "requested_fps": String(requested.frameRate),
            "front_requested_resolution": requested.resolution(for: .front).rawValue,
            "front_requested_fps": String(requested.frameRate(for: .front)),
            "back_requested_resolution": requested.resolution(for: .back).rawValue,
            "back_requested_fps": String(requested.frameRate(for: .back)),
            "applied_resolution": applied.resolution.rawValue,
            "applied_fps": String(applied.frameRate),
            "front_applied_resolution": selected.frontOption.resolution.rawValue,
            "back_applied_resolution": selected.backOption.resolution.rawValue,
            "codec": applied.codec.rawValue,
            "performance_policy": applied.performancePolicy.rawValue,
            "encoding_quality_requested": requested.encodingQuality.rawValue,
            "encoding_quality_applied": applied.encodingQuality.rawValue,
            "encoder_topology": applied.encoderTopology.rawValue,
            "processing_mode": applied.processingMode.rawValue,
            "hdr_requested": String(requested.hdrEnabled),
            "hdr_applied": String(selected.hdrApplied),
            "front_dimensions": "\(frontDimensions.width)x\(frontDimensions.height)",
            "back_dimensions": "\(backDimensions.width)x\(backDimensions.height)",
            "did_fallback": String(result.didFallback),
            "fallback_reasons": fallbackReasons.joined(separator: ","),
            "front_format_id": result.frontFormatID ?? "unknown",
            "back_format_id": result.backFormatID ?? "unknown",
            "front_applied_fps": result.frontFrameRate.map { String($0) } ?? "unknown",
            "back_applied_fps": result.backFrameRate.map { String($0) } ?? "unknown",
            "front_input_max_fps": frontInput.flatMap {
                MultiCameraVideoFormatPolicy.frameRate(from: $0.videoMinFrameDurationOverride)
            }.map { String($0) } ?? "unbounded",
            "back_input_max_fps": backInput.flatMap {
                MultiCameraVideoFormatPolicy.frameRate(from: $0.videoMinFrameDurationOverride)
            }.map { String($0) } ?? "unbounded",
            "hardware_cost": String(resourceCosts.hardwareCost),
            "system_pressure_cost": String(resourceCosts.systemPressureCost)
        ])
        try await checkpoint()
        lastFormatPlanCacheHit = usedCachedPlan
        shouldRestoreConfiguration = false
        return result
    }

    /// A physical device may feed both logical slots. AVFoundation exposes one
    /// format and one source cadence for that input, while each output can
    /// retain its own writer FPS and rotation contract. The source cadence is
    /// therefore the higher requested slot rate and the writer drops frames
    /// for the lower slot.
    private func applySharedDeviceVideoConfiguration(
        _ requested: DualCaptureVideoConfiguration,
        device: AVCaptureDevice,
        checkpoint: MultiCamOperationCheckpoint
    ) async throws -> DualCaptureAppliedVideoConfiguration {
        guard let input = frontInput, input === backInput else {
            throw CaptureError.configurationFailed("The shared sensor input state is inconsistent.")
        }
        let frontRequest = requested.resolution(for: .front)
        let backRequest = requested.resolution(for: .back)
        let inventory = Self.MultiCamFormatInventory(device: device)
        let sensorFormats = inventory.sensorFormats
        guard !sensorFormats.isEmpty else {
            throw CaptureError.unsupported("The selected shared sensor has no MultiCam format.")
        }
        let originalCandidates = MultiCameraVideoFormatPolicy.sharedSensorPlans(
            for: requested.multiCameraRuntimeValue,
            formats: sensorFormats
        ).compactMap { plan in
            inventory.format(matching: plan.formatID).map {
                MultiCameraSharedSensorFormatScanner.Candidate(plan: plan, format: $0)
            }
        }
        // Prefer native stabilization within the existing source/output
        // contract; a smaller or slower plan cannot win on stabilization alone.
        let firstPlan = originalCandidates.first?.plan
        let compatibleFormats = VideoStabilizationConnectionRuntime.compatibleFormats(
            for: requestedStabilization, among: originalCandidates.map(\.format),
            requiresHDR: requested.hdrEnabled)
        let compatibleIdentities = Set(compatibleFormats.map(ObjectIdentifier.init))
        let compatibleCandidates = originalCandidates.filter {
            $0.plan.sourceResolution == firstPlan?.sourceResolution
                && $0.plan.sourceFrameRate == firstPlan?.sourceFrameRate
                && compatibleIdentities.contains(ObjectIdentifier($0.format))
        }
        let candidatePool = requestedStabilization != .off && requestedStabilization != .automatic
            && !compatibleCandidates.isEmpty ? compatibleCandidates : originalCandidates
        guard !candidatePool.isEmpty else {
            throw CaptureError.unsupported("The shared sensor cannot apply the requested resolution and frame rate.")
        }
        let previousDeviceConfiguration = MultiCameraCaptureGraphRuntime.captureDeviceConfiguration(device)
        let previousMinimumFrameDurationOverride = input.videoMinFrameDurationOverride
        var shouldRestoreConfiguration = true
        defer {
            if shouldRestoreConfiguration {
                session.beginConfiguration()
                do {
                    try MultiCameraCaptureGraphRuntime.restoreDeviceConfiguration(
                        previousDeviceConfiguration,
                        on: device
                    )
                } catch {
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "multicam_shared_scan_rollback_failed"
                    )
                }
                input.videoMinFrameDurationOverride = previousMinimumFrameDurationOverride
                session.commitConfiguration()
            }
        }
        let codec: CaptureVideoCodec = requested.codec == .proRes422 ? .hevc : requested.codec
        let selectedCandidate = try await MultiCameraSharedSensorFormatScanner.selectFirstWithinBudget(
            isolatedBy: self,
            candidates: candidatePool,
            checkpoint: checkpoint,
            hdrApplied: { candidate in
                requested.hdrEnabled
                && codec == .hevc
                && candidate.format.isVideoHDRSupported
                && frontOutput.availableVideoPixelFormatTypes.contains(
                    kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                )
                && backOutput.availableVideoPixelFormatTypes.contains(
                    kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                )
            },
            apply: { candidate, candidateHDR in
                try graph.applySharedFormat(
                    candidate.format,
                    frameRate: candidate.plan.sourceFrameRate,
                    input: input,
                    hdrEnabled: candidateHDR
                )
            },
            readCosts: {
                let resourceCosts = graph.resourceCostSnapshot()
                return (
                    hardwareCost: resourceCosts.hardwareCost,
                    systemPressureCost: resourceCosts.systemPressureCost
                )
            },
            didFail: { candidate, error in
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_shared_input_format_candidate_failed",
                    fields: ["frame_rate": String(candidate.plan.sourceFrameRate)]
                )
            },
            didEvaluate: { candidate, _, hardwareCost, pressureCost, accepted in
                CameraDiagnostics.shared.record("multicam_shared_input_format_candidate_preflight", fields: [
                    "format_id": candidate.plan.formatID,
                    "frame_rate": String(candidate.plan.sourceFrameRate),
                    "hardware_cost": String(hardwareCost),
                    "system_pressure_cost": String(pressureCost),
                    "accepted": String(accepted)
                ])
            }
        )
        guard let selectedCandidate else {
            throw CaptureError.unsupported("The shared sensor exceeds the MultiCam cost limit.")
        }
        let resourceCosts = graph.resourceCostSnapshot()
        guard MultiCameraResourceCostPolicy.isWithinBudget(
            hardwareCost: resourceCosts.hardwareCost,
            systemPressureCost: resourceCosts.systemPressureCost
        ) else {
            throw CaptureError.unsupported("The shared sensor exceeds the MultiCam cost limit.")
        }
        let candidate = selectedCandidate.candidate.format
        let selectedPlan = selectedCandidate.candidate.plan
        let sourceFrameRate = selectedPlan.sourceFrameRate
        let appliedFrontFrameRate = selectedPlan.frontOutputFrameRate
        let appliedBackFrameRate = selectedPlan.backOutputFrameRate
        let hdrApplied = selectedCandidate.hdrApplied
        let dimensions = CMVideoFormatDescriptionGetDimensions(candidate.formatDescription)
        let actualResolution = CaptureVideoResolution(
            width: selectedPlan.sourceResolution.width,
            height: selectedPlan.sourceResolution.height
        )
        let frontOutputResolution = CaptureVideoResolution(
            width: selectedPlan.frontOutputResolution.width,
            height: selectedPlan.frontOutputResolution.height
        )
        let backOutputResolution = CaptureVideoResolution(
            width: selectedPlan.backOutputResolution.width,
            height: selectedPlan.backOutputResolution.height
        )
        let formatID = selectedPlan.formatID
        var fallbackReasons: [String] = []
        if !frontRequest.isAutomatic && frontOutputResolution != frontRequest {
            fallbackReasons.append("front_resolution_fallback")
        }
        if !backRequest.isAutomatic && backOutputResolution != backRequest {
            fallbackReasons.append("back_resolution_fallback")
        }
        if requested.frameRate(for: .front) > 0,
           abs(appliedFrontFrameRate - requested.frameRate(for: .front)) > 0.01 {
            fallbackReasons.append("front_frame_rate_fallback")
        }
        if requested.frameRate(for: .back) > 0,
           abs(appliedBackFrameRate - requested.frameRate(for: .back)) > 0.01 {
            fallbackReasons.append("back_frame_rate_fallback")
        }
        if requested.codec == .proRes422 { fallbackReasons.append("codec_fallback_prores_unavailable") }
        if requested.hdrEnabled != hdrApplied { fallbackReasons.append("hdr_fallback_unavailable") }
        let applied = DualCaptureVideoConfiguration(
            resolution: actualResolution,
            frameRate: appliedBackFrameRate,
            frontResolution: frontOutputResolution,
            frontFrameRate: appliedFrontFrameRate,
            backResolution: backOutputResolution,
            backFrameRate: appliedBackFrameRate,
            codec: codec,
            hdrEnabled: hdrApplied,
            performancePolicy: requested.performancePolicy,
            encodingQuality: requested.encodingQuality,
            encoderTopology: requested.encoderTopology,
            processingMode: requested.processingMode,
            mainPane: requested.mainPane
        )
        let result = DualCaptureAppliedVideoConfiguration(
            requested: requested,
            applied: applied,
            frontWidth: frontOutputResolution.width,
            frontHeight: frontOutputResolution.height,
            backWidth: backOutputResolution.width,
            backHeight: backOutputResolution.height,
            didFallback: !fallbackReasons.isEmpty,
            frontFormatID: formatID,
            backFormatID: formatID,
            frontFrameRate: appliedFrontFrameRate,
            backFrameRate: appliedBackFrameRate,
            fallbackReasons: fallbackReasons
        )
        let appliedResourceCosts = graph.resourceCostSnapshot()
        CameraDiagnostics.shared.record("multicam_shared_input_format_applied", fields: [
            "device_id": device.uniqueID,
            "format_id": formatID,
            "dimensions": "\(dimensions.width)x\(dimensions.height)",
            "source_fps": String(sourceFrameRate),
            "front_output_fps": String(appliedFrontFrameRate),
            "back_output_fps": String(appliedBackFrameRate),
            "hardware_cost": String(appliedResourceCosts.hardwareCost),
            "system_pressure_cost": String(appliedResourceCosts.systemPressureCost),
            "fallback_reasons": fallbackReasons.joined(separator: ",")
        ])
        shouldRestoreConfiguration = false
        return result
    }

    private static func descriptor(_ device: AVCaptureDevice) -> DualCaptureDeviceDescriptor {
        let position: DualCaptureDeviceDescriptor.Position = switch device.position {
        case .front: .front
        case .back: .back
        default: .unspecified
        }
        let deviceType: DualCaptureDeviceDescriptor.DeviceType = switch device.deviceType {
        case .builtInWideAngleCamera: .wide
        case .builtInUltraWideCamera: .ultraWide
        case .builtInTrueDepthCamera: .trueDepth
        case .builtInTelephotoCamera: .telephoto
        default: .other
        }
        return DualCaptureDeviceDescriptor(
            id: device.uniqueID,
            position: position,
            deviceType: deviceType,
            isVirtual: device.isVirtualDevice
        )
    }

    private static func deviceSummary(_ device: AVCaptureDevice) -> String {
        MultiCameraCaptureGraphRuntime.deviceSummary(device)
    }

    private static func mapRuntimeError(_ error: Error) -> Error {
        guard let error = error as? MultiCameraModeRuntimeError else { return error }
        switch error {
        case .unsupported(let reason):
            let message: String
            switch reason {
            case "graph_input_output_unavailable":
                message = "전면·후면 멀티캠 그래프를 구성할 수 없습니다."
            case "video_input_port_missing":
                message = "비디오 입력 포트를 찾을 수 없습니다."
            case "video_connection_unavailable":
                message = "멀티캠 비디오 연결을 구성할 수 없습니다."
            case "no_multicam_format":
                message = "선택한 센서에 MultiCam 지원 포맷이 없습니다."
            default:
                message = reason
            }
            return CaptureError.unsupported(message)
        case .configurationFailed(let message): return CaptureError.configurationFailed(message)
        case .alreadyRecording: return CaptureError.alreadyRecording
        case .cameraDenied: return CaptureError.cameraDenied
        case .cameraRestricted: return CaptureError.cameraRestricted
        case .captureFailed(let message): return CaptureError.captureFailed(message)
        case .notConfigured: return CaptureError.notConfigured
        case .notRecording: return CaptureError.notRecording
        }
    }

    private func makeTakeDirectory() throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/DualCaptures", isDirectory: true)
        let directory = root.appendingPathComponent("Take-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

/// Owns the independent physical-camera pair used by Dual Aspect. Distinct
/// front/rear or rear/rear lenses use the MultiCam graph; shared source crops
/// stay in the single-sensor graph owned by the controller.
actor DualAspectLensCaptureService {
    nonisolated let verticalSensorDriver: CameraSensorDriver
    nonisolated let horizontalSensorDriver: CameraSensorDriver

    private let runtime: DualAspectCaptureRuntime
    private let videoProcessor = DualAspectVideoProcessor()
    private var audioWaveformMeter: AudioWaveformMeter?
    private var recordingMetadataSnapshot: CaptureMetadataSnapshot?
    private var verticalResolution = CaptureVideoResolution.hd1080
    private var horizontalResolution = CaptureVideoResolution.hd1080
    private var verticalFrameRate = 30.0
    private var horizontalFrameRate = 30.0
    private var verticalCropCenter = CGPoint(x: 0.5, y: 0.5)
    private var horizontalCropCenter = CGPoint(x: 0.5, y: 0.5)
    private var sourcePolicy: DualAspectSourcePolicy = .independentSensors
    private var usesHorizonLevelRotation = true
    private var sensorRotationOverrides: [MultiCameraRole: Double] = [:]

    init() {
        let vertical = CameraSensorDriver(bufferLimit: 1, diagnosticLabel: "dual_aspect_vertical")
        let horizontal = CameraSensorDriver(bufferLimit: 1, diagnosticLabel: "dual_aspect_horizontal")
        verticalSensorDriver = vertical
        horizontalSensorDriver = horizontal
        runtime = DualAspectCaptureRuntime(
            verticalFrameSink: vertical,
            horizontalFrameSink: horizontal,
            recordDiagnostic: { event, fields in
                CameraDiagnostics.shared.record(event, fields: fields)
            }
        )
    }

    func setAudioWaveformMeter(_ meter: AudioWaveformMeter) async {
        audioWaveformMeter = meter
        await runtime.setWaveformSampleHandler(
            Self.waveformHandler(for: meter),
            generation: meter.currentGeneration(),
            generationProvider: { meter.currentGeneration() }
        )
    }

    func setRotationAngle(
        _ angle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation = .portrait,
        usesHorizonLevelRotation: Bool = true,
        sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    ) async {
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.sensorRotationOverrides = sensorRotationOverrides
        await runtime.setRotationAngle(
            angle,
            physicalOrientation: physicalOrientation,
            usesHorizonLevelRotation: usesHorizonLevelRotation,
            sensorRotationOverrides: sensorRotationOverrides
        )
    }

    func setPanePresentation(
        verticalMirror: Bool,
        horizontalMirror: Bool,
        verticalOrientation: CameraPhysicalOrientation,
        horizontalOrientation: CameraPhysicalOrientation
    ) async {
        await runtime.setPanePresentation(
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation
        )
    }

    func focusAndExpose(at devicePoint: CGPoint, pane: DualAspectPreviewPane) async throws {
        do {
            try await runtime.focusAndExpose(
                at: devicePoint,
                pane: pane == .vertical ? .vertical : .horizontal
            )
        } catch {
            throw Self.mapRuntimeError(error)
        }
    }

    func supportReport(
        verticalLensID: String?,
        horizontalLensID: String?,
        sourcePolicy: DualAspectSourcePolicy? = nil
    ) async -> DualAspectLensSupportReport {
        let report = await runtime.supportReport(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            sourcePolicy: sourcePolicy
        )
        return Self.appReport(from: report)
    }

    func start(
        verticalLensID: String?,
        horizontalLensID: String?,
        verticalResolution: CaptureVideoResolution,
        horizontalResolution: CaptureVideoResolution,
        verticalFrameRate: Double,
        horizontalFrameRate: Double,
        verticalCropCenter: CGPoint,
        horizontalCropCenter: CGPoint,
        rotationAngle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation,
        sourcePolicy: DualAspectSourcePolicy = .independentSensors,
        verticalMirror: Bool = false,
        horizontalMirror: Bool = false,
        verticalOrientation: CameraPhysicalOrientation = .landscapeRight,
        horizontalOrientation: CameraPhysicalOrientation = .portraitUpsideDown,
        checkpoint: MultiCamOperationCheckpoint = { try Task.checkCancellation() }
    ) async throws -> DualAspectLensSupportReport {
        self.verticalResolution = verticalResolution
        self.horizontalResolution = horizontalResolution
        self.verticalFrameRate = verticalFrameRate
        self.horizontalFrameRate = horizontalFrameRate
        self.verticalCropCenter = verticalCropCenter
        self.horizontalCropCenter = horizontalCropCenter
        self.sourcePolicy = sourcePolicy
        let request = DualAspectCaptureRequest(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            verticalResolution: Self.runtimeResolution(verticalResolution),
            horizontalResolution: Self.runtimeResolution(horizontalResolution),
            verticalFrameRate: verticalFrameRate,
            horizontalFrameRate: horizontalFrameRate,
            verticalCropCenter: verticalCropCenter,
            horizontalCropCenter: horizontalCropCenter,
            rotationAngle: rotationAngle,
            physicalOrientation: physicalOrientation,
            sourcePolicy: sourcePolicy,
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            usesHorizonLevelRotation: usesHorizonLevelRotation,
            sensorRotationOverrides: sensorRotationOverrides
        )
        do {
            return Self.appReport(from: try await runtime.start(request: request, checkpoint: checkpoint))
        } catch {
            throw Self.mapRuntimeError(error)
        }
    }

    func startRecording(
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        commonEpoch: UInt64? = nil,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        savePerRouteWAV: Bool = false
    ) async throws {
        let directory = try makeTakeDirectory()
        let meter = audioWaveformMeter
        let request = DualAspectRecordingRequest(
            verticalURL: directory.appendingPathComponent("vertical-9x16.mov"),
            horizontalURL: directory.appendingPathComponent("horizontal-16x9.mov"),
            savePerRouteWAV: savePerRouteWAV,
            storagePolicy: storagePolicy,
            commonEpoch: commonEpoch
        )
        let adapters = DualAspectRecordingAdapters(
            metadataItems: { device, role in
                dualCaptureMetadataItems(
                    snapshot: metadataSnapshot,
                    cameraFields: publicCameraMetadataFields(for: device),
                    role: role
                )
            },
            recordDiagnostic: { event, fields in
                CameraDiagnostics.shared.record(event, fields: fields)
            },
            recordDiagnosticError: { error, event, fields in
                CameraDiagnostics.shared.record(error: error, event: event, fields: fields)
            },
            captureError: { CaptureError.captureFailed($0) },
            waveformSample: meter.map(Self.waveformHandler(for:)),
            waveformGeneration: meter?.currentGeneration() ?? 0
        )
        do {
            try await runtime.startRecording(request: request, adapters: adapters)
            recordingMetadataSnapshot = metadataSnapshot
        } catch {
            throw Self.mapRuntimeError(error)
        }
    }

    func setExternalAudioSessionManaged(_ managed: Bool) async {
        await runtime.setExternalAudioSessionManaged(managed)
    }

    func recordingAudioHostOrigin() async -> Double? {
        await runtime.recordingAudioHostOrigin()
    }

    func stopRecording(deferPostProcessing: Bool = false) async throws -> DualCaptureTake {
        do {
            let raw = try await runtime.stopRecording()
            let recording = raw.recording
            if deferPostProcessing {
                let appliedConfiguration = raw.appliedConfiguration.map(Self.appReadback(from:))
                let manifest = DualCaptureSyncManifest(
                    commonStartSeconds: recording.commonStartSeconds,
                    frontFirstSampleSeconds: recording.frontFirstSampleSeconds,
                    backFirstSampleSeconds: recording.backFirstSampleSeconds,
                    audioFirstSampleSeconds: recording.audioFirstSampleSeconds,
                    frontFrameCount: recording.frontFrameCount,
                    backFrameCount: recording.backFrameCount,
                    audioSampleCount: recording.audioSampleCount,
                    frontVideoURL: recording.frontVideoURL,
                    backVideoURL: recording.backVideoURL,
                    audioURL: recording.audioURL,
                    audioStems: recording.audioStems,
                    recordingConfiguration: recording.recordingConfiguration,
                    audioRoutingPlan: raw.audioRoutingPlan,
                    commonEpoch: raw.commonEpoch,
                    sourcePolicy: raw.sourcePolicy,
                    resultRoles: ["vertical", "horizontal"],
                    appliedConfiguration: appliedConfiguration
                )
                manifest.writeSidecar(in: recording.frontVideoURL.deletingLastPathComponent())
                recordingMetadataSnapshot = nil
                return DualCaptureTake(
                    frontVideoURL: recording.frontVideoURL,
                    backVideoURL: recording.backVideoURL,
                    audioURL: recording.audioURL,
                    audioStemURLs: recording.audioStems.compactMap(\.fileURL),
                    stagingAudioFilesByRouteID: raw.stagingAudioFilesByRouteID,
                    manifest: manifest,
                    readback: nil
                )
            }
            let derivatives = try await videoProcessor.process(
                verticalSourceURL: recording.frontVideoURL,
                horizontalSourceURL: recording.backVideoURL,
                verticalResolution: verticalResolution,
                horizontalResolution: horizontalResolution,
                verticalCenter: verticalCropCenter,
                horizontalCenter: horizontalCropCenter,
                metadataSnapshot: recordingMetadataSnapshot
            )
            recordingMetadataSnapshot = nil
            let appliedConfiguration = raw.appliedConfiguration.map(Self.appReadback(from:))
            let manifest = DualCaptureSyncManifest(
                commonStartSeconds: recording.commonStartSeconds,
                frontFirstSampleSeconds: recording.frontFirstSampleSeconds,
                backFirstSampleSeconds: recording.backFirstSampleSeconds,
                audioFirstSampleSeconds: recording.audioFirstSampleSeconds,
                frontFrameCount: recording.frontFrameCount,
                backFrameCount: recording.backFrameCount,
                audioSampleCount: recording.audioSampleCount,
                frontVideoURL: derivatives.vertical.fileURL,
                backVideoURL: derivatives.horizontal.fileURL,
                audioURL: recording.audioURL,
                audioStems: recording.audioStems,
                recordingConfiguration: recording.recordingConfiguration,
                audioRoutingPlan: raw.audioRoutingPlan,
                commonEpoch: raw.commonEpoch,
                sourcePolicy: raw.sourcePolicy,
                resultRoles: ["vertical", "horizontal"],
                appliedConfiguration: appliedConfiguration
            )
            manifest.writeSidecar(in: derivatives.vertical.fileURL.deletingLastPathComponent())
            return DualCaptureTake(
                frontVideoURL: derivatives.vertical.fileURL,
                backVideoURL: derivatives.horizontal.fileURL,
                audioURL: recording.audioURL,
                audioStemURLs: recording.audioStems.compactMap(\.fileURL),
                stagingAudioFilesByRouteID: raw.stagingAudioFilesByRouteID,
                manifest: manifest,
                readback: nil
            )
        } catch {
            throw Self.mapRuntimeError(error)
        }
    }

    func stop() async throws {
        do {
            try await runtime.stop()
        } catch {
            throw Self.mapRuntimeError(error)
        }
    }

    private static func waveformHandler(for meter: AudioWaveformMeter) -> DualAspectWaveformSampleHandler {
        { sampleBuffer, routeID, label, isShared, generation in
            meter.consume(
                sampleBuffer,
                routeID: routeID,
                label: label,
                isShared: isShared,
                generation: generation
            )
        }
    }

    private static func runtimeResolution(
        _ resolution: CaptureVideoResolution
    ) -> DualAspectCaptureResolution {
        DualAspectCaptureResolution(width: resolution.width, height: resolution.height)
    }

    private static func appResolution(
        _ resolution: DualAspectCaptureResolution
    ) -> CaptureVideoResolution {
        CaptureVideoResolution(width: resolution.width, height: resolution.height)
    }

    private static func appResolution(
        _ resolution: DualAspectCaptureResolution?
    ) -> CaptureVideoResolution? {
        resolution.map { appResolution($0) }
    }

    private static func appReadback(
        from readback: DualAspectRuntimeReadback
    ) -> DualAspectCaptureReadback {
        DualAspectCaptureReadback(
            sourcePolicy: readback.sourcePolicy,
            verticalLensID: readback.verticalLensID,
            horizontalLensID: readback.horizontalLensID,
            requestedVerticalResolution: Self.appResolution(readback.requestedVerticalResolution),
            requestedHorizontalResolution: Self.appResolution(readback.requestedHorizontalResolution),
            appliedVerticalResolution: Self.appResolution(readback.appliedVerticalResolution),
            appliedHorizontalResolution: Self.appResolution(readback.appliedHorizontalResolution),
            requestedVerticalFrameRate: readback.requestedVerticalFrameRate,
            requestedHorizontalFrameRate: readback.requestedHorizontalFrameRate,
            appliedVerticalFrameRate: readback.appliedVerticalFrameRate,
            appliedHorizontalFrameRate: readback.appliedHorizontalFrameRate,
            verticalFormatID: readback.verticalFormatID,
            horizontalFormatID: readback.horizontalFormatID,
            verticalMirror: readback.verticalMirror,
            horizontalMirror: readback.horizontalMirror,
            verticalOrientation: readback.verticalOrientation,
            horizontalOrientation: readback.horizontalOrientation,
            commonEpoch: readback.commonEpoch,
            fallbackReasons: readback.fallbackReasons
        )
    }

    private static func appReport(
        from report: DualAspectRuntimeSupportReport
    ) -> DualAspectLensSupportReport {
        DualAspectLensSupportReport(
            isSupported: report.isSupported,
            verticalLensID: report.verticalLensID,
            horizontalLensID: report.horizontalLensID,
            hardwareCost: report.hardwareCost,
            systemPressureCost: report.systemPressureCost,
            reason: report.issue.map(reason(for:)),
            sourcePolicy: report.sourcePolicy,
            appliedConfiguration: report.appliedConfiguration.map(appReadback(from:))
        )
    }

    private static func reason(for issue: DualAspectRuntimeSupportIssue) -> String {
        switch issue {
        case .lensesRequired: "세로·가로 렌즈를 각각 선택해야 합니다."
        case .deviceNotFound: "선택한 물리 렌즈를 현재 기기에서 찾을 수 없습니다."
        case .sharedSourceMismatch: "공통 센서 crop 모드는 하나의 동일한 source를 선택해야 합니다."
        case .duplicateIndependentSource:
            "독립 센서 모드에서는 동일 physical device를 두 pane에 사용할 수 없습니다. 공통 센서 crop으로 전환하세요."
        case .multiCamUnavailable: "이 기기는 독립 센서 다중 카메라를 지원하지 않습니다."
        case .noMultiCamFormats: "선택한 렌즈가 독립 센서용 비디오 포맷을 제공하지 않습니다."
        case .unsupportedDeviceSet:
            "선택한 전면·후면 또는 후면·후면 렌즈 조합은 이 기기에서 동시에 사용할 수 없습니다."
        case .costExceeded: "선택한 독립 센서 렌즈의 하드웨어 비용이 한도를 초과합니다."
        }
    }

    private static func mapRuntimeError(_ error: Error) -> Error {
        guard let error = error as? DualAspectRuntimeError else { return error }
        switch error {
        case .unsupported(let reason):
            if let issue = DualAspectRuntimeSupportIssue(rawValue: reason) {
                return CaptureError.unsupported(Self.reason(for: issue))
            }
            return CaptureError.unsupported(reason)
        case .configurationFailed(let message): return CaptureError.configurationFailed(message)
        case .notConfigured: return CaptureError.notConfigured
        case .alreadyRecording: return CaptureError.alreadyRecording
        case .notRecording: return CaptureError.notRecording
        case .recordingMustStopFirst:
            return CaptureError.captureFailed("녹화 중인 Dual Aspect 렌즈 그래프는 먼저 녹화를 종료해야 합니다.")
        case .captureFailed(let message): return CaptureError.captureFailed(message)
        }
    }

    private func makeTakeDirectory() throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/DualCaptures", isDirectory: true)
        let directory = root.appendingPathComponent("Take-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
