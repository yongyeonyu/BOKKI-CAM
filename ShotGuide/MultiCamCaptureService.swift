@preconcurrency import AVFoundation
import CameraCore
import CameraHardwareKit
import CoreMedia
import CoreImage
import DeviceHealthKit
import DualCameraEngine
import Foundation
import Metal
import VideoToolbox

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

enum DualCaptureAudioRole: String, Codable, Hashable, Sendable {
    case frontCamera
    case backCamera
    case unused
    case aggregate
}

enum DualAspectAudioRoutingMode: String, Codable, Sendable {
    case independent
    case sharedFallback
    case unavailable
}

enum DualAspectAudioFallbackReason: String, Codable, Sendable {
    case noAvailableRoutes
    case onlyOneAvailableRoute
    case directionalRoutesUnavailable
    case missingDirectionalRoute
}

/// Immutable public-route snapshot used to plan Dual Aspect audio before any
/// capture graph is wired. The route ID is the only identity used downstream.
struct DualAspectAudioRouteSnapshot: Codable, Equatable, Sendable {
    let id: String
    let label: String
    let position: CameraCore.CameraPosition?
    let channelCount: Int

    init(
        id: String,
        label: String,
        position: CameraCore.CameraPosition? = nil,
        channelCount: Int = 1
    ) {
        self.id = id
        self.label = label
        self.position = position
        self.channelCount = max(1, channelCount)
    }
}

/// Deterministic pane assignment for a captured route snapshot. A shared
/// route is explicit, and every non-selected available route remains unused.
struct DualAspectAudioRoutingPlan: Codable, Equatable, Sendable {
    let availableRoutes: [DualAspectAudioRouteSnapshot]
    let verticalRouteID: String?
    let horizontalRouteID: String?
    let unusedRouteIDs: [String]
    let mode: DualAspectAudioRoutingMode
    let fallbackReason: DualAspectAudioFallbackReason?

    init(routes: [DualAspectAudioRouteSnapshot]) {
        let routes = Self.normalized(routes)
        availableRoutes = routes

        let front = routes.first { $0.position == .front }
        let back = routes.first { $0.position == .back && $0.id != front?.id }
        let assignment: (vertical: String?, horizontal: String?, mode: DualAspectAudioRoutingMode, reason: DualAspectAudioFallbackReason?)

        if let front, let back {
            assignment = (front.id, back.id, .independent, nil)
        } else if let directional = front ?? back,
                  let fallback = routes.first(where: { $0.id != directional.id }) {
            assignment = front != nil
                ? (directional.id, fallback.id, .independent, .missingDirectionalRoute)
                : (fallback.id, directional.id, .independent, .missingDirectionalRoute)
        } else if routes.count >= 2 {
            let selected = routes.prefix(2).map(\.id)
            assignment = (selected[0], selected[1], .independent, .directionalRoutesUnavailable)
        } else if let only = routes.first {
            assignment = (only.id, only.id, .sharedFallback, .onlyOneAvailableRoute)
        } else {
            assignment = (nil, nil, .unavailable, .noAvailableRoutes)
        }

        verticalRouteID = assignment.vertical
        horizontalRouteID = assignment.horizontal
        mode = assignment.mode
        fallbackReason = assignment.reason

        let selected = Set([assignment.vertical, assignment.horizontal].compactMap { $0 })
        unusedRouteIDs = routes.map(\.id).filter { !selected.contains($0) }
    }

    var usesSharedRoute: Bool {
        mode == .sharedFallback
    }

    private static func normalized(
        _ routes: [DualAspectAudioRouteSnapshot]
    ) -> [DualAspectAudioRouteSnapshot] {
        var seen = Set<String>()
        return routes
            .filter { !$0.id.isEmpty }
            .sorted {
                if $0.id != $1.id { return $0.id < $1.id }
                return $0.label < $1.label
            }
            .filter { seen.insert($0.id).inserted }
    }
}

struct DualCaptureAudioStem: Codable, Equatable, Sendable {
    let routeID: String
    let role: DualCaptureAudioRole
    let sourcePosition: String
    let firstSampleSeconds: Double
    let sampleCount: Int
    let fileURL: URL?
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

struct DualCaptureTake: Equatable, Sendable {
    let frontVideoURL: URL
    let backVideoURL: URL
    let audioURL: URL?
    let audioStemURLs: [URL]
    let stagingAudioFilesByRouteID: [String: URL]
    let manifest: DualCaptureSyncManifest
    let readback: DualCaptureTakeReadback?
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

struct MultiCamFormatPlanKey: Hashable, Sendable {
    let frontDeviceID: String
    let backDeviceID: String
    let frontSensorGeneration: UInt64
    let backSensorGeneration: UInt64
    let frontResolution: CaptureVideoResolution
    let frontFrameRate: Double
    let backResolution: CaptureVideoResolution
    let backFrameRate: Double
    let codec: CaptureVideoCodec
    let hdrEnabled: Bool
    let processingMode: MultiCamProcessingMode
    let mainPane: DualCaptureCameraSide

    init(
        frontDeviceID: String,
        backDeviceID: String,
        frontSensorGeneration: UInt64,
        backSensorGeneration: UInt64,
        configuration: DualCaptureVideoConfiguration
    ) {
        self.frontDeviceID = frontDeviceID
        self.backDeviceID = backDeviceID
        self.frontSensorGeneration = frontSensorGeneration
        self.backSensorGeneration = backSensorGeneration
        self.frontResolution = configuration.resolution(for: .front)
        self.frontFrameRate = configuration.frameRate(for: .front)
        self.backResolution = configuration.resolution(for: .back)
        self.backFrameRate = configuration.frameRate(for: .back)
        self.codec = configuration.codec
        self.hdrEnabled = configuration.hdrEnabled
        self.processingMode = configuration.processingMode
        self.mainPane = configuration.mainPane
    }
}

struct ValidatedMultiCamFormatPlan: Equatable, Sendable {
    let frontOption: DualCaptureVideoOption
    let backOption: DualCaptureVideoOption
    let frontFormatID: String
    let backFormatID: String
    let hdrApplied: Bool
}

struct MultiCamFormatPlanCache: Sendable {
    private let capacity: Int
    private var plans: [MultiCamFormatPlanKey: ValidatedMultiCamFormatPlan] = [:]
    private var insertionOrder: [MultiCamFormatPlanKey] = []

    init(capacity: Int = 24) {
        self.capacity = max(1, capacity)
    }

    mutating func plan(for key: MultiCamFormatPlanKey) -> ValidatedMultiCamFormatPlan? {
        plans[key]
    }

    mutating func insert(
        _ plan: ValidatedMultiCamFormatPlan,
        for key: MultiCamFormatPlanKey
    ) {
        insertionOrder.removeAll { $0 == key }
        plans[key] = plan
        insertionOrder.append(key)
        while insertionOrder.count > capacity {
            plans.removeValue(forKey: insertionOrder.removeFirst())
        }
    }

    mutating func removePlan(for key: MultiCamFormatPlanKey) {
        plans.removeValue(forKey: key)
        insertionOrder.removeAll { $0 == key }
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

/// A small, deterministic policy used before touching AVCaptureMultiCamSession.
/// Keeping this pure makes support decisions testable in the simulator.
enum DualCaptureSupportPolicy {
    static func evaluate(
        isMultiCamSupported: Bool,
        hasFrontCamera: Bool,
        hasBackCamera: Bool,
        canAddIndependentOutputs: Bool,
        supportsAudio: Bool,
        hardwareCost: Float?,
        systemPressureCost: Float?
    ) -> DualCaptureCapabilityReport {
        guard isMultiCamSupported else { return .unavailable("이 기기는 멀티캠을 지원하지 않습니다.") }
        guard hasFrontCamera && hasBackCamera else { return .unavailable("전면과 후면 카메라가 모두 필요합니다.") }
        guard canAddIndependentOutputs else { return .unavailable("동시 영상 출력을 구성할 수 없습니다.") }
        guard hardwareCost.map({ $0 <= 1.0 }) ?? true else {
            return .unavailable("카메라 하드웨어 비용이 한도를 초과합니다.")
        }
        guard systemPressureCost.map({ $0 <= 1.0 }) ?? true else {
            return .unavailable("현재 시스템 압력으로 멀티캠을 시작할 수 없습니다.")
        }
        return DualCaptureCapabilityReport(
            isSupported: true,
            frontCameraID: nil,
            backCameraID: nil,
            frontCameraName: nil,
            backCameraName: nil,
            supportsAudio: supportsAudio,
            supportsIndependentVideoOutputs: true,
            hardwareCost: hardwareCost,
            systemPressureCost: systemPressureCost,
            reason: supportsAudio ? nil : "마이크 없이 영상만 사용할 수 있습니다."
        )
    }
}

struct DualCaptureDeviceDescriptor: Equatable, Sendable {
    enum Position: String, Sendable {
        case front
        case back
        case unspecified
    }

    let id: String
    let position: Position
    let deviceType: String
    let isVirtual: Bool
}

struct DualCaptureDevicePairSelection: Equatable, Sendable {
    let frontID: String
    let backID: String
}

/// Selects only a pair Apple explicitly lists as valid for simultaneous use.
/// The preference for physical wide cameras keeps the initial graph cost low,
/// while still admitting the Ultra Wide Center Stage camera used by iPad.
enum DualCaptureDevicePairSelector {
    static func select(
        from supportedSets: [[DualCaptureDeviceDescriptor]],
        preferredBackID: String? = nil
    ) -> DualCaptureDevicePairSelection? {
        var candidates: [(selection: DualCaptureDevicePairSelection, score: Int)] = []
        for set in supportedSets {
            let fronts = set.filter { $0.position == .front }
            let backs = set.filter {
                $0.position == .back && (preferredBackID == nil || $0.id == preferredBackID)
            }
            for front in fronts {
                for back in backs {
                    candidates.append((
                        DualCaptureDevicePairSelection(frontID: front.id, backID: back.id),
                        rank(front) + rank(back)
                    ))
                }
            }
        }
        return candidates.min {
            if $0.score != $1.score { return $0.score < $1.score }
            if $0.selection.frontID != $1.selection.frontID {
                return $0.selection.frontID < $1.selection.frontID
            }
            return $0.selection.backID < $1.selection.backID
        }?.selection
    }

    private static func rank(_ device: DualCaptureDeviceDescriptor) -> Int {
        let virtualPenalty = device.isVirtual ? 100 : 0
        let typeRank: Int
        switch device.deviceType {
        case AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue:
            typeRank = 0
        case AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue:
            typeRank = 1
        case AVCaptureDevice.DeviceType.builtInTrueDepthCamera.rawValue:
            typeRank = 2
        case AVCaptureDevice.DeviceType.builtInTelephotoCamera.rawValue:
            typeRank = 3
        default:
            typeRank = 10
        }
        return virtualPenalty + typeRank
    }
}

enum DualCaptureCameraSide: String, Codable, Hashable, Sendable {
    case front
    case back
}

struct DualCaptureAudioRouteDescriptor: Equatable, Sendable {
    let routeID: String
    let role: DualCaptureAudioRole
    let sourcePosition: String
}

struct DualCaptureAudioStoragePlan: Equatable, Sendable {
    let routeIDs: [String]
    let assignedRouteIDs: [String]
    let unusedRouteIDs: [String]
    let finalMixRouteIDs: [String]
    let stagingWAVRouteIDs: [String]
    let exportedWAVRouteIDs: [String]

    static func make(
        routeIDs: [String],
        assignedRouteIDs: [String],
        savePerRouteWAV: Bool
    ) -> DualCaptureAudioStoragePlan {
        let routes = unique(routeIDs)
        let routeSet = Set(routes)
        let assigned = unique(assignedRouteIDs).filter(routeSet.contains)
        let assignedSet = Set(assigned)
        let unused = routes.filter { !assignedSet.contains($0) }
        return DualCaptureAudioStoragePlan(
            routeIDs: routes,
            assignedRouteIDs: assigned,
            unusedRouteIDs: unused,
            finalMixRouteIDs: routes,
            stagingWAVRouteIDs: savePerRouteWAV ? routes : unused,
            exportedWAVRouteIDs: savePerRouteWAV ? routes : []
        )
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

enum DualCaptureAudioAppendResult: String {
    case queued
    case accepted
    case dropped
    case ignored
}

private func publicCameraMetadataFields(for device: AVCaptureDevice?) -> [String: String] {
    guard let device else { return [:] }
    return [
        "cameraPosition": device.position == .front ? "front" : "back",
        "cameraDeviceType": device.deviceType.rawValue,
        "cameraModelID": device.modelID
    ]
}

struct DualCaptureBitratePlan: Equatable, Sendable {
    let requestedFrontBitsPerSecond: Int
    let requestedBackBitsPerSecond: Int
    let appliedFrontBitsPerSecond: Int
    let appliedBackBitsPerSecond: Int

    var wasConstrained: Bool {
        requestedFrontBitsPerSecond != appliedFrontBitsPerSecond
            || requestedBackBitsPerSecond != appliedBackBitsPerSecond
    }
}

struct DualCaptureStorageBudget: Equatable, Sendable {
    static let safeWriteFraction = 0.70
    static let defaultContainerOverheadBitsPerSecond = 256_000

    let measuredWriteBytesPerSecond: Double?
    let safeWriteBitsPerSecond: Int?
    let reservedNonVideoBitsPerSecond: Int

    init(
        measuredWriteBytesPerSecond: Double?,
        reservedNonVideoBitsPerSecond: Int = defaultContainerOverheadBitsPerSecond
    ) {
        let validMeasurement: Double?
        if let value = measuredWriteBytesPerSecond, value.isFinite, value > 0 {
            validMeasurement = value
        } else {
            validMeasurement = nil
        }
        self.measuredWriteBytesPerSecond = validMeasurement
        safeWriteBitsPerSecond = validMeasurement.map { value in
            Int(max(0, value * Self.safeWriteFraction * 8).rounded(.down))
        }
        self.reservedNonVideoBitsPerSecond = max(0, reservedNonVideoBitsPerSecond)
    }

    var maximumVideoBitsPerSecond: Int? {
        safeWriteBitsPerSecond.map { max(0, $0 - reservedNonVideoBitsPerSecond) }
    }

    func requiredBitsPerSecond(videoBitsPerSecond: Int) -> Int {
        max(0, videoBitsPerSecond) + reservedNonVideoBitsPerSecond
    }

    func state(for videoBitsPerSecond: Int) -> String {
        guard let maximumVideoBitsPerSecond else { return "unknown" }
        return videoBitsPerSecond <= maximumVideoBitsPerSecond ? "within" : "over"
    }
}

enum DualCaptureStoragePressureState: String, Codable, Equatable, Sendable {
    case normal
    case bandwidthWarning
    case bitrateReduce
    case resolutionFPSReduce
    case emergencyDrop

    var adaptationAction: DualCaptureStorageAdaptationAction {
        switch self {
        case .normal: return .keepProfile
        case .bandwidthWarning: return .observe
        case .bitrateReduce: return .lowerBitrateAtNextSegment
        case .resolutionFPSReduce: return .lowerResolutionOrFPSAtNextSegment
        case .emergencyDrop: return .dropVideoFrames
        }
    }

    fileprivate var next: Self? {
        switch self {
        case .normal: return .bandwidthWarning
        case .bandwidthWarning: return .bitrateReduce
        case .bitrateReduce: return .resolutionFPSReduce
        case .resolutionFPSReduce: return .emergencyDrop
        case .emergencyDrop: return nil
        }
    }

    fileprivate var previous: Self? {
        switch self {
        case .normal: return nil
        case .bandwidthWarning: return .normal
        case .bitrateReduce: return .bandwidthWarning
        case .resolutionFPSReduce: return .bitrateReduce
        case .emergencyDrop: return .resolutionFPSReduce
        }
    }
}

enum DualCaptureStorageAdaptationAction: String, Codable, Equatable, Sendable {
    case keepProfile
    case observe
    case lowerBitrateAtNextSegment
    case lowerResolutionOrFPSAtNextSegment
    case dropVideoFrames
}

struct DualCaptureStoragePressureTransition: Equatable, Sendable {
    let from: DualCaptureStoragePressureState
    let to: DualCaptureStoragePressureState
    let action: DualCaptureStorageAdaptationAction
    let reason: String
}

struct DualCaptureStoragePressureController: Equatable, Sendable {
    static let minimumStateDwellSeconds: TimeInterval = 2
    static let healthySamplesToRecover = 2
    static let backPressureWarningRate = 0.05

    private(set) var state: DualCaptureStoragePressureState = .normal
    private(set) var pressureSamples = 0
    private(set) var healthySamples = 0
    private(set) var stateEnteredAt: TimeInterval?

    var adaptationAction: DualCaptureStorageAdaptationAction { state.adaptationAction }

    mutating func observe(
        requiredBitsPerSecond: Int,
        safeVideoBitsPerSecond: Int?,
        backPressureRate: Double,
        now: TimeInterval
    ) -> DualCaptureStoragePressureTransition? {
        guard now.isFinite else { return nil }
        let storageOverBudget = safeVideoBitsPerSecond.map {
            requiredBitsPerSecond > max(0, $0)
        } ?? false
        let writerUnderPressure = backPressureRate.isFinite
            && backPressureRate >= Self.backPressureWarningRate
        let overloaded = storageOverBudget || writerUnderPressure
        let enteredAt = stateEnteredAt ?? now
        guard now - enteredAt >= Self.minimumStateDwellSeconds || stateEnteredAt == nil else {
            if overloaded {
                pressureSamples += 1
                healthySamples = 0
            } else {
                healthySamples += 1
                pressureSamples = 0
            }
            return nil
        }

        if overloaded {
            pressureSamples += 1
            healthySamples = 0
            guard let next = state.next else { return nil }
            let previous = state
            state = next
            stateEnteredAt = now
            pressureSamples = 0
            return DualCaptureStoragePressureTransition(
                from: previous,
                to: next,
                action: next.adaptationAction,
                reason: storageOverBudget ? "storage_over_budget" : "writer_back_pressure"
            )
        }

        pressureSamples = 0
        healthySamples += 1
        guard healthySamples >= Self.healthySamplesToRecover,
              let previous = state.previous else { return nil }
        let oldState = state
        state = previous
        stateEnteredAt = now
        healthySamples = 0
        return DualCaptureStoragePressureTransition(
            from: oldState,
            to: previous,
            action: previous.adaptationAction,
            reason: "healthy_hysteresis"
        )
    }
}

struct DualCaptureSegmentProfile: Equatable, Sendable {
    let width: Int
    let height: Int
    let frameRate: Double
    let videoBitsPerSecond: Int

    var pixelCount: Int { max(1, width) * max(1, height) }
}

enum DualCaptureSegmentProfilePlanner {
    static let segmentDurationSeconds: TimeInterval = 3

    static func profile(
        for state: DualCaptureStoragePressureState,
        base: DualCaptureSegmentProfile
    ) -> DualCaptureSegmentProfile {
        let width = max(2, base.width) & ~1
        let height = max(2, base.height) & ~1
        switch state {
        case .normal, .bandwidthWarning:
            return base
        case .bitrateReduce:
            return DualCaptureSegmentProfile(
                width: width,
                height: height,
                frameRate: max(1, base.frameRate),
                videoBitsPerSecond: max(
                    DualCaptureBitratePlanner.minimumStreamBitsPerSecond,
                    Int(Double(base.videoBitsPerSecond) * 0.65)
                )
            )
        case .resolutionFPSReduce, .emergencyDrop:
            let scale = min(
                1,
                1_920 / Double(width),
                1_080 / Double(height)
            )
            let reducedWidth = max(2, Int((Double(width) * scale).rounded(.down))) & ~1
            let reducedHeight = max(2, Int((Double(height) * scale).rounded(.down))) & ~1
            let reducedFrameRate = min(max(1, base.frameRate), 30)
            let pixelRatio = Double(reducedWidth * reducedHeight) / Double(max(1, width * height))
            let frameRatio = reducedFrameRate / max(base.frameRate, 1)
            return DualCaptureSegmentProfile(
                width: reducedWidth,
                height: reducedHeight,
                frameRate: reducedFrameRate,
                videoBitsPerSecond: max(
                    DualCaptureBitratePlanner.minimumStreamBitsPerSecond,
                    Int(Double(base.videoBitsPerSecond) * pixelRatio * frameRatio * 0.85)
                )
            )
        }
    }
}

enum DualCaptureBitratePlanner {
    static let minimumStreamBitsPerSecond = 5_000_000
    static let maximumAggregateBitsPerSecond = 30_000_000

    static func plan(
        frontDimensions: CMVideoDimensions,
        frontFrameRate: Double,
        backDimensions: CMVideoDimensions,
        backFrameRate: Double,
        codec: AVVideoCodecType,
        bitrateMultiplier: Double,
        maximumAggregateBitsPerSecond: Int = maximumAggregateBitsPerSecond
    ) -> DualCaptureBitratePlan {
        let multiplier = min(max(bitrateMultiplier, 0.35), 1)
        let highFront = requestedBitsPerSecond(
            dimensions: frontDimensions,
            frameRate: frontFrameRate,
            codec: codec,
            bitrateMultiplier: 1
        )
        let highBack = requestedBitsPerSecond(
            dimensions: backDimensions,
            frameRate: backFrameRate,
            codec: codec,
            bitrateMultiplier: 1
        )
        let requestedFront = qualityAdjusted(highFront, multiplier: multiplier)
        let requestedBack = qualityAdjusted(highBack, multiplier: multiplier)
        let aggregateLimit = max(
            maximumAggregateBitsPerSecond,
            minimumStreamBitsPerSecond * 2
        )
        guard highFront + highBack > aggregateLimit else {
            return DualCaptureBitratePlan(
                requestedFrontBitsPerSecond: requestedFront,
                requestedBackBitsPerSecond: requestedBack,
                appliedFrontBitsPerSecond: requestedFront,
                appliedBackBitsPerSecond: requestedBack
            )
        }

        let frontReducible = highFront - minimumStreamBitsPerSecond
        let backReducible = highBack - minimumStreamBitsPerSecond
        let reducibleTotal = max(frontReducible + backReducible, 1)
        let availableAboveFloor = aggregateLimit - minimumStreamBitsPerSecond * 2
        let ratio = Double(availableAboveFloor) / Double(reducibleTotal)
        let highAppliedFront = minimumStreamBitsPerSecond + Int(Double(frontReducible) * ratio)
        let highAppliedBack = minimumStreamBitsPerSecond + Int(Double(backReducible) * ratio)
        let appliedFront = min(
            requestedFront,
            qualityAdjusted(highAppliedFront, multiplier: multiplier)
        )
        let appliedBack = min(
            requestedBack,
            qualityAdjusted(highAppliedBack, multiplier: multiplier)
        )
        return DualCaptureBitratePlan(
            requestedFrontBitsPerSecond: requestedFront,
            requestedBackBitsPerSecond: requestedBack,
            appliedFrontBitsPerSecond: appliedFront,
            appliedBackBitsPerSecond: appliedBack
        )
    }

    private static func qualityAdjusted(_ bitsPerSecond: Int, multiplier: Double) -> Int {
        max(minimumStreamBitsPerSecond, Int(Double(bitsPerSecond) * multiplier))
    }

    private static func requestedBitsPerSecond(
        dimensions: CMVideoDimensions,
        frameRate: Double,
        codec: AVVideoCodecType,
        bitrateMultiplier: Double
    ) -> Int {
        let pixelsPerSecond = Double(max(dimensions.width, 1))
            * Double(max(dimensions.height, 1))
            * max(frameRate, 1)
        let bitsPerPixel = codec == .hevc ? 0.11 : 0.18
        return Int(min(
            max(Double(minimumStreamBitsPerSecond), pixelsPerSecond * bitsPerPixel * bitrateMultiplier),
            140_000_000
        ))
    }
}

/// Both movies and route WAVs start on the capture clock after their writers
/// are ready, excluding initialization gaps without changing sample timestamps.
final class DualCaptureRecordingCoordinator: @unchecked Sendable {
    private enum VideoAppendResult {
        case accepted
        case rejected(String)
    }

    private let lock = NSLock()
    private let videoAppendGroup = DispatchGroup()
    private let audioAppendGroup = DispatchGroup()
    private let frontWriterLock = NSLock()
    private let backWriterLock = NSLock()
    private let stemWriterLocks: [String: NSLock]
    private let frontURL: URL
    private let backURL: URL
    private let audioRoutes: [DualCaptureAudioRouteDescriptor]
    private let frontAudioRouteID: String?
    private let backAudioRouteID: String?
    private let stemURLs: [String: URL]
    private let videoCodec: AVVideoCodecType
    private let hdrEnabled: Bool
    private let frontFrameRate: Double
    private let backFrameRate: Double
    private let bitrateMultiplier: Double
    private let storageBudget: DualCaptureStorageBudget
    private let synchronizationClock: CMClock?
    private let videoRotationAngle: CGFloat
    private let frontVideoRotationAngle: CGFloat
    private let backVideoRotationAngle: CGFloat
    private let frontVideoMirrored: Bool
    private let backVideoMirrored: Bool
    private let frontMetadataSnapshot: CaptureMetadataSnapshot?
    private let backMetadataSnapshot: CaptureMetadataSnapshot?
    private let recordingConfiguration: DualRecordingConfiguration?
    private var frontWriter: AVAssetWriter?
    private var backWriter: AVAssetWriter?
    private var stemWriters: [String: AVAssetWriter] = [:]
    private var frontInput: AVAssetWriterInput?
    private var backInput: AVAssetWriterInput?
    private var frontAudioInput: AVAssetWriterInput?
    private var backAudioInput: AVAssetWriterInput?
    private var stemInputs: [String: AVAssetWriterInput] = [:]
    private var frontFirst: CMTime?
    private var backFirst: CMTime?
    private var audioFirstByRoute: [String: CMTime] = [:]
    private var frontWrittenFirst: CMTime?
    private var backWrittenFirst: CMTime?
    private var audioWrittenFirstByRoute: [String: CMTime] = [:]
    private var commonStart: CMTime?
    private var frontPending: [CMSampleBuffer] = []
    private var backPending: [CMSampleBuffer] = []
    private var audioPendingByRoute: [String: [CMSampleBuffer]] = [:]
    private var frontCount = 0
    private var backCount = 0
    private var audioCounts: [String: Int] = [:]
    private var audioInputEndByRoute: [String: Double] = [:]
    private var audioInputGapSecondsByRoute: [String: Double] = [:]
    private var audioInputGapCountByRoute: [String: Int] = [:]
    private var readinessBeganAt: Date?
    private var didStart = false
    private var didFinish = false
    private var acceptsSamples = true
    private var startupError: Error?
    private let pendingVideoLimit = 1
    private let pendingAudioLimit = 24
    private var videoAppendAttempts = 0
    private var videoBackPressureDrops = 0
    private var audioAppendAttempts = 0
    private var audioBackPressureDrops = 0
    private var videoAppendFailureReasons: [String: Int] = [:]
    private var storagePressureController = DualCaptureStoragePressureController()
    private var appliedVideoBitsPerSecond = 0
    private var lastStoragePressureObservationUptime: TimeInterval = 0
    private var lastPressureObservationVideoAttempts = 0
    private var lastPressureObservationVideoDrops = 0
    private var latestStorageBackPressureRate = 0.0
    private let segmentRenderContext = CIContext(options: [.cacheIntermediates: false])
    private var frontPixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var backPixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var frontAudioFormatDescription: CMFormatDescription?
    private var backAudioFormatDescription: CMFormatDescription?
    private var baseFrontSegmentProfile: DualCaptureSegmentProfile?
    private var baseBackSegmentProfile: DualCaptureSegmentProfile?
    private var frontSegmentProfile: DualCaptureSegmentProfile?
    private var backSegmentProfile: DualCaptureSegmentProfile?
    private var frontSegmentStart: CMTime?
    private var backSegmentStart: CMTime?
    private var frontSegmentIndex = 0
    private var backSegmentIndex = 0
    private var frontSegmentURLs: [URL] = []
    private var backSegmentURLs: [URL] = []
    private var pendingSegmentState: DualCaptureStoragePressureState?
    private var pendingSegmentSides: Set<DualCaptureCameraSide> = []
    private var frontLastOutputPTS: CMTime?
    private var backLastOutputPTS: CMTime?
    private var segmentFrameRateDrops = 0
    private var segmentTransitionCount = 0

    init(
        frontURL: URL,
        backURL: URL,
        audioRoutes: [DualCaptureAudioRouteDescriptor],
        frontAudioRouteID: String?,
        backAudioRouteID: String?,
        stemURLs: [String: URL],
        videoCodec: AVVideoCodecType,
        hdrEnabled: Bool,
        frontFrameRate: Double,
        backFrameRate: Double,
        bitrateMultiplier: Double = 1,
        videoRotationAngle: CGFloat,
        frontVideoRotationAngle: CGFloat? = nil,
        backVideoRotationAngle: CGFloat? = nil,
        frontVideoMirrored: Bool = false,
        backVideoMirrored: Bool = false,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        frontMetadataFields: [String: String] = [:],
        backMetadataFields: [String: String] = [:],
        recordingConfiguration: DualRecordingConfiguration? = nil,
        storageBudget: DualCaptureStorageBudget? = nil,
        synchronizationClock: CMClock? = nil
    ) {
        self.frontURL = frontURL
        self.synchronizationClock = synchronizationClock
        self.backURL = backURL
        self.audioRoutes = audioRoutes
        stemWriterLocks = Dictionary(uniqueKeysWithValues: audioRoutes.map {
            ($0.routeID, NSLock())
        })
        self.frontAudioRouteID = frontAudioRouteID
        self.backAudioRouteID = backAudioRouteID
        self.stemURLs = stemURLs
        self.videoCodec = videoCodec
        self.hdrEnabled = hdrEnabled
        self.frontFrameRate = frontFrameRate
        self.backFrameRate = backFrameRate
        self.bitrateMultiplier = min(max(bitrateMultiplier, 0.35), 1)
        self.storageBudget = storageBudget ?? DualCaptureStorageBudget(
            measuredWriteBytesPerSecond: nil
        )
        self.videoRotationAngle = videoRotationAngle
        self.frontVideoRotationAngle = frontVideoRotationAngle ?? videoRotationAngle
        self.backVideoRotationAngle = backVideoRotationAngle ?? videoRotationAngle
        self.frontVideoMirrored = frontVideoMirrored
        self.backVideoMirrored = backVideoMirrored
        self.recordingConfiguration = recordingConfiguration
        frontMetadataSnapshot = metadataSnapshot?.addingMediaFields(
            frontMetadataFields.merging(["cameraRole": "front"]) { current, _ in current }
        )
        backMetadataSnapshot = metadataSnapshot?.addingMediaFields(
            backMetadataFields.merging(["cameraRole": "back"]) { current, _ in current }
        )
    }

    func stagingAudioFilesByRouteID() -> [String: URL] {
        stemURLs
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer, side: DualCaptureCameraSide) {
        lock.lock()
        guard acceptsSamples, !didFinish, startupError == nil,
              let timestamp = sampleTimestamp(sampleBuffer) else {
            lock.unlock()
            return
        }
        let writerLock: NSLock
        switch side {
        case .front:
            if frontFirst == nil {
                frontFirst = timestamp
                CameraDiagnostics.shared.record("multicam_first_video_sample", fields: [
                    "side": "front",
                    "pts_seconds": String(timestamp.seconds)
                ])
            }
            if !didStart {
                frontPending.append(sampleBuffer)
                if frontPending.count > pendingVideoLimit {
                    frontPending.removeFirst(frontPending.count - pendingVideoLimit)
                }
            }
            writerLock = frontWriterLock
        case .back:
            if backFirst == nil {
                backFirst = timestamp
                CameraDiagnostics.shared.record("multicam_first_video_sample", fields: [
                    "side": "back",
                    "pts_seconds": String(timestamp.seconds)
                ])
            }
            if !didStart {
                backPending.append(sampleBuffer)
                if backPending.count > pendingVideoLimit {
                    backPending.removeFirst(backPending.count - pendingVideoLimit)
                }
            }
            writerLock = backWriterLock
        }
        if !didStart {
            startIfReadyLocked()
            lock.unlock()
            return
        }
        videoAppendGroup.enter()
        lock.unlock()
        defer { videoAppendGroup.leave() }
        _ = appendVideoConcurrently(
            sampleBuffer,
            side: side,
            writerLock: writerLock
        )
    }

    func appendAudio(
        _ sampleBuffer: CMSampleBuffer,
        routeID: String
    ) -> DualCaptureAudioAppendResult {
        lock.lock()
        guard !didFinish, startupError == nil,
              audioRoutes.contains(where: { $0.routeID == routeID }),
              let timestamp = sampleTimestamp(sampleBuffer) else {
            lock.unlock()
            return .ignored
        }
        let duration = CMSampleBufferGetDuration(sampleBuffer).seconds
        if duration.isFinite, duration > 0 {
            if let previousEnd = audioInputEndByRoute[routeID] {
                let gap = timestamp.seconds - previousEnd
                if gap > 0.002 {
                    audioInputGapSecondsByRoute[routeID, default: 0] += gap
                    audioInputGapCountByRoute[routeID, default: 0] += 1
                    if audioInputGapCountByRoute[routeID, default: 0] <= 5 {
                        CameraDiagnostics.shared.record("multicam_audio_input_gap", fields: [
                            "route_id": routeID,
                            "previous_end_seconds": String(previousEnd),
                            "pts_seconds": String(timestamp.seconds),
                            "gap_seconds": String(gap),
                            "writer_started": String(didStart),
                            "epoch_seconds": commonStart.map { String($0.seconds) } ?? "none"
                        ])
                    }
                }
            }
            audioInputEndByRoute[routeID] = timestamp.seconds + duration
        }
        if audioFirstByRoute[routeID] == nil {
            audioFirstByRoute[routeID] = timestamp
            CameraDiagnostics.shared.record("multicam_first_audio_sample", fields: [
                "route_id": routeID,
                "pts_seconds": String(timestamp.seconds)
            ])
        }
        if !didStart {
            audioPendingByRoute[routeID, default: []].append(sampleBuffer)
            if let count = audioPendingByRoute[routeID]?.count, count > pendingAudioLimit {
                audioPendingByRoute[routeID]?.removeFirst(count - pendingAudioLimit)
            }
            startIfReadyLocked()
            lock.unlock()
            return .queued
        }
        audioAppendGroup.enter()
        lock.unlock()
        defer { audioAppendGroup.leave() }
        let result = appendAudioSampleConcurrently(sampleBuffer, routeID: routeID)
        if result == .accepted {
            lock.withLock {
                recordAcceptedAudioLocked(routeID: routeID, timestamp: timestamp)
            }
        }
        return result
    }

    func stopAcceptingSamples() {
        lock.withLock { acceptsSamples = false }
    }

    func finish() async throws -> DualCaptureSyncManifest {
        let finishContext = try lock.withLock {
            guard !self.didFinish else {
                throw CaptureError.captureFailed("멀티캠 녹화가 이미 종료되었습니다.")
            }
            self.didFinish = true
            if let startupError = self.startupError { throw startupError }
            guard self.didStart,
                  let commonStart = self.commonStart,
                  let frontFirst = self.frontFirst,
                  let backFirst = self.backFirst else {
                throw CaptureError.captureFailed("멀티캠의 양쪽 첫 프레임을 받지 못했습니다.")
            }
            return (
                commonStart: commonStart,
                frontFirst: frontFirst,
                backFirst: backFirst,
                frontVideoInput: self.frontInput,
                backVideoInput: self.backInput,
                frontAudioInput: self.frontAudioInput,
                backAudioInput: self.backAudioInput,
                stemInputs: self.stemInputs,
                frontSegmentURLs: self.frontSegmentURLs,
                backSegmentURLs: self.backSegmentURLs,
                writers: [self.frontWriter, self.backWriter].compactMap { $0 }
                    + Array(self.stemWriters.values)
            )
        }
        let recordingStart = finishContext.commonStart
        let writers = finishContext.writers

        let videoDrainBeganAt = ProcessInfo.processInfo.systemUptime
        guard await waitForGroup(videoAppendGroup, timeout: 5) else {
            writers.forEach { $0.cancelWriting() }
            _ = await waitForGroup(videoAppendGroup, timeout: 1)
            let error = CaptureError.captureFailed("멀티캠 영상 writer 입력 종료가 5초를 초과했습니다.")
            CameraDiagnostics.shared.record(error: error, event: "multicam_video_append_drain_timed_out")
            throw error
        }
        let videoDrainMilliseconds = max(
            0,
            (ProcessInfo.processInfo.systemUptime - videoDrainBeganAt) * 1_000
        )
        let appendError = lock.withLock { startupError }
        if let appendError {
            writers.forEach { $0.cancelWriting() }
            throw appendError
        }

        frontWriterLock.withLock { finishContext.frontVideoInput?.markAsFinished() }
        backWriterLock.withLock { finishContext.backVideoInput?.markAsFinished() }

        guard await waitForGroup(audioAppendGroup, timeout: 5) else {
            writers.forEach { $0.cancelWriting() }
            let error = CaptureError.captureFailed("멀티캠 오디오 writer 입력 종료가 5초를 초과했습니다.")
            CameraDiagnostics.shared.record(error: error, event: "multicam_audio_append_drain_timed_out")
            throw error
        }
        frontWriterLock.withLock { finishContext.frontAudioInput?.markAsFinished() }
        backWriterLock.withLock { finishContext.backAudioInput?.markAsFinished() }
        for routeID in finishContext.stemInputs.keys.sorted() {
            guard let input = finishContext.stemInputs[routeID],
                  let writerLock = stemWriterLocks[routeID] else {
                continue
            }
            writerLock.withLock { input.markAsFinished() }
        }

        let statistics = lock.withLock {
            let snapshot = (
                frontCount: frontCount,
                backCount: backCount,
                frontWrittenFirst: frontWrittenFirst,
                backWrittenFirst: backWrittenFirst,
                audioCounts: audioCounts,
                audioInputEndByRoute: audioInputEndByRoute,
                audioInputGapSecondsByRoute: audioInputGapSecondsByRoute,
                audioInputGapCountByRoute: audioInputGapCountByRoute,
                audioWrittenFirstByRoute: audioWrittenFirstByRoute,
                videoAppendFailureReasons: videoAppendFailureReasons,
                videoAppendAttempts: videoAppendAttempts,
                audioAppendAttempts: audioAppendAttempts,
                audioBackPressureDrops: audioBackPressureDrops,
                segmentTransitionCount: segmentTransitionCount,
                segmentFrameRateDrops: segmentFrameRateDrops,
                frontSegmentCount: frontSegmentURLs.count,
                backSegmentCount: backSegmentURLs.count
            )
            frontWriter = nil
            backWriter = nil
            stemWriters.removeAll()
            return snapshot
        }

        let writerFinishBeganAt = ProcessInfo.processInfo.systemUptime
        await finishWriters(writers)
        let writerFinishMilliseconds = max(
            0,
            (ProcessInfo.processInfo.systemUptime - writerFinishBeganAt) * 1_000
        )
        if let incomplete = writers.first(where: { $0.status != AVAssetWriter.Status.completed }) {
            let error = incomplete.error
                ?? CaptureError.captureFailed(
                    "멀티캠 writer가 완료되지 않았습니다: \(incomplete.status.rawValue)"
                )
            CameraDiagnostics.shared.record(error: error, event: "multicam_writer_finish_failed")
            throw error
        }

        guard let frontFirstSample = statistics.frontWrittenFirst,
              let backFirstSample = statistics.backWrittenFirst else {
            throw CaptureError.captureFailed("멀티캠의 실제 기록 영상 첫 프레임을 받지 못했습니다.")
        }

        let mediaFinalizeBeganAt = ProcessInfo.processInfo.systemUptime
        async let frontFinalize: Void = finalizeVideo(
            segments: finishContext.frontSegmentURLs,
            destination: frontURL,
            side: "front"
        )
        async let backFinalize: Void = finalizeVideo(
            segments: finishContext.backSegmentURLs,
            destination: backURL,
            side: "back"
        )
        _ = try await (frontFinalize, backFinalize)
        let mediaFinalizeMilliseconds = max(
            0,
            (ProcessInfo.processInfo.systemUptime - mediaFinalizeBeganAt) * 1_000
        )

        let audioFirstSeconds = statistics.audioWrittenFirstByRoute.values.map(\.seconds)
        let audioFirstMinimum = audioFirstSeconds.min()
        let audioFirstMaximum = audioFirstSeconds.max()
        let videoAppendFailures = statistics.videoAppendFailureReasons
            .keys
            .sorted()
            .map { reason in
                "\(reason)=\(statistics.videoAppendFailureReasons[reason, default: 0])"
            }
            .joined(separator: ",")
        CameraDiagnostics.shared.record("multicam_recording_finished", fields: [
            "common_start_seconds": String(recordingStart.seconds),
            "front_first_seconds": String(frontFirstSample.seconds),
            "back_first_seconds": String(backFirstSample.seconds),
            "audio_first_seconds": audioFirstMinimum.map { String($0) } ?? "none",
            "audio_first_skew_ms": String(
                format: "%.3f",
                max(0, (audioFirstMaximum ?? 0) - (audioFirstMinimum ?? 0)) * 1_000
            ),
            "audio_route_count": String(statistics.audioWrittenFirstByRoute.count),
            "front_frame_count": String(statistics.frontCount),
            "back_frame_count": String(statistics.backCount),
            "audio_sample_count": String(statistics.audioCounts.values.reduce(0, +)),
            "video_append_attempts": String(statistics.videoAppendAttempts),
            "audio_append_attempts": String(statistics.audioAppendAttempts),
            "audio_append_failures": String(statistics.audioBackPressureDrops),
            "segment_transition_count": String(statistics.segmentTransitionCount),
            "segment_frame_rate_drops": String(statistics.segmentFrameRateDrops),
            "front_segment_count": String(statistics.frontSegmentCount),
            "back_segment_count": String(statistics.backSegmentCount),
            "video_append_drain_ms": String(format: "%.3f", videoDrainMilliseconds),
            "writer_finish_ms": String(format: "%.3f", writerFinishMilliseconds),
            "media_finalize_ms": String(format: "%.3f", mediaFinalizeMilliseconds),
            "video_append_failures": videoAppendFailures
        ])
        for route in audioRoutes {
            CameraDiagnostics.shared.record("multicam_audio_input_timeline", fields: [
                "role": route.role.rawValue,
                "last_end_seconds": String(statistics.audioInputEndByRoute[route.routeID] ?? 0),
                "gap_seconds": String(statistics.audioInputGapSecondsByRoute[route.routeID] ?? 0),
                "gap_count": String(statistics.audioInputGapCountByRoute[route.routeID] ?? 0),
                "accepted_buffer_count": String(statistics.audioCounts[route.routeID] ?? 0)
            ])
        }
        let exportsPerRouteWAV = recordingConfiguration?.audio.savePerRouteWAV == true
        let audioStems = audioRoutes.compactMap { route -> DualCaptureAudioStem? in
            guard let first = statistics.audioWrittenFirstByRoute[route.routeID] else { return nil }
            return DualCaptureAudioStem(
                routeID: route.routeID,
                role: route.role,
                sourcePosition: route.sourcePosition,
                firstSampleSeconds: first.seconds,
                sampleCount: statistics.audioCounts[route.routeID, default: 0],
                fileURL: exportsPerRouteWAV ? stemURLs[route.routeID] : nil
            )
        }
        let compatibilityAudioURL = audioStems.compactMap(\.fileURL).first
        return DualCaptureSyncManifest(
            commonStartSeconds: recordingStart.seconds,
            frontFirstSampleSeconds: frontFirstSample.seconds,
            backFirstSampleSeconds: backFirstSample.seconds,
            audioFirstSampleSeconds: audioStems.map(\.firstSampleSeconds).min(),
            frontFrameCount: statistics.frontCount,
            backFrameCount: statistics.backCount,
            audioSampleCount: statistics.audioCounts.values.reduce(0, +),
            frontVideoURL: frontURL,
            backVideoURL: backURL,
            audioURL: compatibilityAudioURL,
            audioStems: audioStems,
            recordingConfiguration: recordingConfiguration
        )
    }

    func backPressureRate() -> Double {
        lock.lock()
        defer { lock.unlock() }
        guard videoAppendAttempts > 0 else { return 0 }
        return Double(videoBackPressureDrops) / Double(videoAppendAttempts)
    }

    func audioBackPressureRate() -> Double {
        lock.lock()
        defer { lock.unlock() }
        guard audioAppendAttempts > 0 else { return 0 }
        return Double(audioBackPressureDrops) / Double(audioAppendAttempts)
    }

    private func startIfReadyLocked() {
        guard !didStart, startupError == nil, let frontFirst, let backFirst else { return }
        let expectedAudioRouteIDs = Set(audioRoutes.map(\.routeID))
        let availableAudioRouteIDs = Set(audioFirstByRoute.keys)
        let missingAudioRouteIDs = expectedAudioRouteIDs.subtracting(availableAudioRouteIDs)
        if readinessBeganAt == nil { readinessBeganAt = Date() }
        if !missingAudioRouteIDs.isEmpty,
           Date().timeIntervalSince(readinessBeganAt ?? Date()) < 0.75 {
            return
        }
        if !missingAudioRouteIDs.isEmpty {
            CameraDiagnostics.shared.record("multicam_silent_audio_routes_dropped", fields: [
                "route_ids": missingAudioRouteIDs.sorted().joined(separator: ","),
                "grace_milliseconds": "750"
            ])
        }
        guard let frontSample = frontPending.first,
              let backSample = backPending.first,
              let frontFormat = CMSampleBufferGetFormatDescription(frontSample),
              let backFormat = CMSampleBufferGetFormatDescription(backSample) else { return }
        let frontSegmentURL = segmentURL(for: .front, index: 0)
        let backSegmentURL = segmentURL(for: .back, index: 0)
        var createdWriters: [AVAssetWriter] = []
        do {
            let frontWriter = try AVAssetWriter(outputURL: frontSegmentURL, fileType: .mov)
            let backWriter = try AVAssetWriter(outputURL: backSegmentURL, fileType: .mov)
            let frontDimensions = CMVideoFormatDescriptionGetDimensions(frontFormat)
            let backDimensions = CMVideoFormatDescriptionGetDimensions(backFormat)
            let frontOutputWidth = recordingConfiguration?.front.map { descriptor in
                descriptor.width > 0
                    ? min(descriptor.width, Int(frontDimensions.width))
                    : Int(frontDimensions.width)
            } ?? Int(frontDimensions.width)
            let frontOutputHeight = recordingConfiguration?.front.map { descriptor in
                descriptor.height > 0
                    ? min(descriptor.height, Int(frontDimensions.height))
                    : Int(frontDimensions.height)
            } ?? Int(frontDimensions.height)
            let backOutputWidth = recordingConfiguration?.back.map { descriptor in
                descriptor.width > 0
                    ? min(descriptor.width, Int(backDimensions.width))
                    : Int(backDimensions.width)
            } ?? Int(backDimensions.width)
            let backOutputHeight = recordingConfiguration?.back.map { descriptor in
                descriptor.height > 0
                    ? min(descriptor.height, Int(backDimensions.height))
                    : Int(backDimensions.height)
            } ?? Int(backDimensions.height)
            let frontNeedsResize = Int(frontDimensions.width) != frontOutputWidth
                || Int(frontDimensions.height) != frontOutputHeight
            let backNeedsResize = Int(backDimensions.width) != backOutputWidth
                || Int(backDimensions.height) != backOutputHeight
            let minimumAggregateBitsPerSecond =
                DualCaptureBitratePlanner.minimumStreamBitsPerSecond * 2
            let storageAggregateLimit = storageBudget.maximumVideoBitsPerSecond.map {
                max(minimumAggregateBitsPerSecond, $0)
            }
            let aggregateLimit = min(
                DualCaptureBitratePlanner.maximumAggregateBitsPerSecond,
                storageAggregateLimit ?? DualCaptureBitratePlanner.maximumAggregateBitsPerSecond
            )
            let bitratePlan = DualCaptureBitratePlanner.plan(
                frontDimensions: CMVideoDimensions(
                    width: Int32(frontOutputWidth),
                    height: Int32(frontOutputHeight)
                ),
                frontFrameRate: frontFrameRate,
                backDimensions: CMVideoDimensions(
                    width: Int32(backOutputWidth),
                    height: Int32(backOutputHeight)
                ),
                backFrameRate: backFrameRate,
                codec: videoCodec,
                bitrateMultiplier: bitrateMultiplier,
                maximumAggregateBitsPerSecond: aggregateLimit
            )
            let appliedAggregateBitsPerSecond =
                bitratePlan.appliedFrontBitsPerSecond + bitratePlan.appliedBackBitsPerSecond
            appliedVideoBitsPerSecond = appliedAggregateBitsPerSecond
            let frontProfile = DualCaptureSegmentProfile(
                width: frontOutputWidth,
                height: frontOutputHeight,
                frameRate: frontFrameRate,
                videoBitsPerSecond: bitratePlan.appliedFrontBitsPerSecond
            )
            let backProfile = DualCaptureSegmentProfile(
                width: backOutputWidth,
                height: backOutputHeight,
                frameRate: backFrameRate,
                videoBitsPerSecond: bitratePlan.appliedBackBitsPerSecond
            )
            baseFrontSegmentProfile = frontProfile
            baseBackSegmentProfile = backProfile
            frontSegmentProfile = frontProfile
            backSegmentProfile = backProfile
            let storageState = storageBudget.state(for: appliedAggregateBitsPerSecond)
            CameraDiagnostics.shared.record("multicam_storage_budget", fields: [
                "measured_write_bytes_per_second": storageBudget.measuredWriteBytesPerSecond.map {
                    String(format: "%.1f", $0)
                } ?? "unknown",
                "safe_write_bits_per_second": storageBudget.safeWriteBitsPerSecond.map(String.init)
                    ?? "unknown",
                "reserved_non_video_bits_per_second": String(
                    storageBudget.reservedNonVideoBitsPerSecond
                ),
                "maximum_video_bits_per_second": storageBudget.maximumVideoBitsPerSecond.map(
                    String.init
                ) ?? "unknown",
                "required_bits_per_second": String(
                    storageBudget.requiredBitsPerSecond(
                        videoBitsPerSecond: appliedAggregateBitsPerSecond
                    )
                ),
                "applied_video_bits_per_second": String(appliedAggregateBitsPerSecond),
                "state": storageState,
                "adaptation_action": storagePressureController.adaptationAction.rawValue,
                "safe_fraction": String(format: "%.2f", DualCaptureStorageBudget.safeWriteFraction)
            ])
            CameraDiagnostics.shared.record("multicam_encoding_bitrate_plan", fields: [
                "front_requested_bps": String(bitratePlan.requestedFrontBitsPerSecond),
                "back_requested_bps": String(bitratePlan.requestedBackBitsPerSecond),
                "front_applied_bps": String(bitratePlan.appliedFrontBitsPerSecond),
                "back_applied_bps": String(bitratePlan.appliedBackBitsPerSecond),
                "aggregate_limit_bps": String(aggregateLimit),
                "constrained": String(bitratePlan.wasConstrained),
                "storage_budget_state": storageState,
                "video_sink": "direct_append",
                "encoder_realtime": "true",
                "prioritize_encoding_speed": String(bitratePlan.wasConstrained)
            ])
            frontWriter.metadata = frontMetadataSnapshot?.addingMediaFields([
                "width": String(frontOutputWidth),
                "height": String(frontOutputHeight),
                "frameRate": String(frontFrameRate)
            ]).quickTimeMetadataItems ?? []
            backWriter.metadata = backMetadataSnapshot?.addingMediaFields([
                "width": String(backOutputWidth),
                "height": String(backOutputHeight),
                "frameRate": String(backFrameRate)
            ]).quickTimeMetadataItems ?? []
            createdWriters.append(contentsOf: [frontWriter, backWriter])
            let frontInput: AVAssetWriterInput
            let frontPixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
            if frontNeedsResize {
                let input = AVAssetWriterInput(
                    mediaType: .video,
                    outputSettings: videoSettings(
                        for: frontFormat,
                        frameRate: frontFrameRate,
                        bitRate: bitratePlan.appliedFrontBitsPerSecond,
                        prioritizeEncodingSpeed: bitratePlan.wasConstrained,
                        outputWidth: frontOutputWidth,
                        outputHeight: frontOutputHeight
                    )
                )
                frontPixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
                    assetWriterInput: input,
                    sourcePixelBufferAttributes: [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                        kCVPixelBufferWidthKey as String: frontOutputWidth,
                        kCVPixelBufferHeightKey as String: frontOutputHeight,
                        kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                    ]
                )
                frontInput = input
            } else {
                frontInput = AVAssetWriterInput(
                    mediaType: .video,
                    outputSettings: videoSettings(
                        for: frontFormat,
                        frameRate: frontFrameRate,
                        bitRate: bitratePlan.appliedFrontBitsPerSecond,
                        prioritizeEncodingSpeed: bitratePlan.wasConstrained
                    ),
                    sourceFormatHint: frontFormat
                )
                frontPixelBufferAdaptor = nil
            }
            let backInput: AVAssetWriterInput
            let backPixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
            if backNeedsResize {
                let input = AVAssetWriterInput(
                    mediaType: .video,
                    outputSettings: videoSettings(
                        for: backFormat,
                        frameRate: backFrameRate,
                        bitRate: bitratePlan.appliedBackBitsPerSecond,
                        prioritizeEncodingSpeed: bitratePlan.wasConstrained,
                        outputWidth: backOutputWidth,
                        outputHeight: backOutputHeight
                    )
                )
                backPixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
                    assetWriterInput: input,
                    sourcePixelBufferAttributes: [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                        kCVPixelBufferWidthKey as String: backOutputWidth,
                        kCVPixelBufferHeightKey as String: backOutputHeight,
                        kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                    ]
                )
                backInput = input
            } else {
                backInput = AVAssetWriterInput(
                    mediaType: .video,
                    outputSettings: videoSettings(
                        for: backFormat,
                        frameRate: backFrameRate,
                        bitRate: bitratePlan.appliedBackBitsPerSecond,
                        prioritizeEncodingSpeed: bitratePlan.wasConstrained
                    ),
                    sourceFormatHint: backFormat
                )
                backPixelBufferAdaptor = nil
            }
            frontInput.transform = Self.videoTransform(
                angle: frontVideoRotationAngle,
                width: CGFloat(frontOutputWidth),
                height: CGFloat(frontOutputHeight),
                mirror: frontVideoMirrored
            )
            backInput.transform = Self.videoTransform(
                angle: backVideoRotationAngle,
                width: CGFloat(backOutputWidth),
                height: CGFloat(backOutputHeight),
                mirror: backVideoMirrored
            )
            frontInput.expectsMediaDataInRealTime = true
            backInput.expectsMediaDataInRealTime = true
            guard frontWriter.canAdd(frontInput), backWriter.canAdd(backInput) else {
                throw CaptureError.captureFailed("멀티캠 영상 writer 입력을 추가할 수 없습니다.")
            }
            frontWriter.add(frontInput)
            backWriter.add(backInput)

            var frontAudioInput: AVAssetWriterInput?
            var backAudioInput: AVAssetWriterInput?
            var frontAudioFormatDescription: CMFormatDescription?
            var backAudioFormatDescription: CMFormatDescription?
            if let routeID = frontAudioRouteID,
               let sample = audioPendingByRoute[routeID]?.first,
               let format = CMSampleBufferGetFormatDescription(sample) {
                let input = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: Self.compressedAudioSettings(for: format),
                    sourceFormatHint: format
                )
                input.expectsMediaDataInRealTime = true
                guard frontWriter.canAdd(input) else {
                    throw CaptureError.captureFailed("전면 영상 오디오 입력을 추가할 수 없습니다.")
                }
                frontWriter.add(input)
                frontAudioInput = input
                frontAudioFormatDescription = format
            }
            if let routeID = backAudioRouteID,
               let sample = audioPendingByRoute[routeID]?.first,
               let format = CMSampleBufferGetFormatDescription(sample) {
                let input = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: Self.compressedAudioSettings(for: format),
                    sourceFormatHint: format
                )
                input.expectsMediaDataInRealTime = true
                guard backWriter.canAdd(input) else {
                    throw CaptureError.captureFailed("후면 영상 오디오 입력을 추가할 수 없습니다.")
                }
                backWriter.add(input)
                backAudioInput = input
                backAudioFormatDescription = format
            }

            var stemWriters: [String: AVAssetWriter] = [:]
            var stemInputs: [String: AVAssetWriterInput] = [:]
            for route in audioRoutes where stemURLs[route.routeID] != nil {
                guard let url = stemURLs[route.routeID],
                      let sample = audioPendingByRoute[route.routeID]?.first,
                      let format = CMSampleBufferGetFormatDescription(sample) else { continue }
                let writer = try AVAssetWriter(outputURL: url, fileType: .wav)
                createdWriters.append(writer)
                let input = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: Self.linearPCMAudioSettings(for: format),
                    sourceFormatHint: format
                )
                input.expectsMediaDataInRealTime = true
                guard writer.canAdd(input) else {
                    throw CaptureError.captureFailed("마이크 WAV 입력을 추가할 수 없습니다.")
                }
                writer.add(input)
                stemWriters[route.routeID] = writer
                stemInputs[route.routeID] = input
            }

            let firstSampleEpoch = ([frontFirst, backFirst] + Array(audioFirstByRoute.values)).max() ?? max(frontFirst, backFirst)
            guard frontWriter.startWriting() else {
                throw frontWriter.error ?? CaptureError.captureFailed("전면 영상 writer를 시작할 수 없습니다.")
            }
            guard backWriter.startWriting() else {
                throw backWriter.error ?? CaptureError.captureFailed("후면 영상 writer를 시작할 수 없습니다.")
            }
            for writer in stemWriters.values {
                guard writer.startWriting() else {
                    throw writer.error ?? CaptureError.captureFailed("마이크 WAV writer를 시작할 수 없습니다.")
                }
            }
            // Writer initialization can block capture delivery. Start the media
            // timeline only once every writer is ready, on the capture clock.
            let writerReadyTime = synchronizationClock.map { CMClockGetTime($0) } ?? firstSampleEpoch
            let epoch = writerReadyTime.isNumeric ? max(firstSampleEpoch, writerReadyTime) : firstSampleEpoch
            CameraDiagnostics.shared.record("multicam_writer_ready_epoch", fields: [
                "first_sample_epoch_seconds": String(firstSampleEpoch.seconds),
                "epoch_seconds": String(epoch.seconds),
                "initialization_seconds": String((epoch - firstSampleEpoch).seconds)
            ])
            frontWriter.startSession(atSourceTime: epoch)
            backWriter.startSession(atSourceTime: epoch)
            stemWriters.values.forEach { $0.startSession(atSourceTime: epoch) }
            self.frontWriter = frontWriter
            self.backWriter = backWriter
            self.stemWriters = stemWriters
            self.frontInput = frontInput
            self.backInput = backInput
            self.frontAudioInput = frontAudioInput
            self.backAudioInput = backAudioInput
            self.frontAudioFormatDescription = frontAudioFormatDescription
            self.backAudioFormatDescription = backAudioFormatDescription
            self.frontPixelBufferAdaptor = frontPixelBufferAdaptor
            self.backPixelBufferAdaptor = backPixelBufferAdaptor
            self.frontSegmentStart = epoch
            self.backSegmentStart = epoch
            self.frontSegmentIndex = 0
            self.backSegmentIndex = 0
            self.frontSegmentURLs = [frontSegmentURL]
            self.backSegmentURLs = [backSegmentURL]
            self.frontLastOutputPTS = nil
            self.backLastOutputPTS = nil
            self.pendingSegmentState = nil
            self.pendingSegmentSides.removeAll()
            self.segmentFrameRateDrops = 0
            self.segmentTransitionCount = 0
            self.stemInputs = stemInputs
            commonStart = epoch
            didStart = true
            frontPending.forEach { sample in
                appendVideoIfAtOrAfterEpoch(
                    sample,
                    to: self.frontInput,
                    adaptor: self.frontPixelBufferAdaptor,
                    profile: self.frontSegmentProfile,
                    epoch: epoch,
                    side: .front
                )
            }
            backPending.forEach { sample in
                appendVideoIfAtOrAfterEpoch(
                    sample,
                    to: self.backInput,
                    adaptor: self.backPixelBufferAdaptor,
                    profile: self.backSegmentProfile,
                    epoch: epoch,
                    side: .back
                )
            }
            for (routeID, samples) in audioPendingByRoute {
                samples.forEach { sample in
                    guard let timestamp = sampleTimestamp(sample), timestamp >= epoch else { return }
                    _ = appendAudioSampleLocked(sample, routeID: routeID)
                }
            }
            frontPending.removeAll(keepingCapacity: false)
            backPending.removeAll(keepingCapacity: false)
            audioPendingByRoute.removeAll(keepingCapacity: false)
        } catch {
            startupError = error
            createdWriters.forEach { $0.cancelWriting() }
            ([frontURL, backURL, frontSegmentURL, backSegmentURL] + Array(stemURLs.values)).forEach {
                try? FileManager.default.removeItem(at: $0)
            }
            frontPending.removeAll(keepingCapacity: false)
            backPending.removeAll(keepingCapacity: false)
            audioPendingByRoute.removeAll(keepingCapacity: false)
            CameraDiagnostics.shared.record(error: error, event: "multicam_writer_start_failed")
        }
    }

    private func appendAudioSampleLocked(
        _ sampleBuffer: CMSampleBuffer,
        routeID: String
    ) -> DualCaptureAudioAppendResult {
        var targetCount = 0
        var acceptedCount = 0
        if routeID == frontAudioRouteID, let frontAudioInput {
            targetCount += 1
            if appendLocked(sampleBuffer, to: frontAudioInput) { acceptedCount += 1 }
        }
        if routeID == backAudioRouteID, let backAudioInput {
            targetCount += 1
            if appendLocked(sampleBuffer, to: backAudioInput) { acceptedCount += 1 }
        }
        if let stemInput = stemInputs[routeID] {
            targetCount += 1
            if appendLocked(sampleBuffer, to: stemInput) { acceptedCount += 1 }
        }
        guard targetCount > 0 else { return .ignored }
        let result = acceptedCount == targetCount ? DualCaptureAudioAppendResult.accepted : .dropped
        if result == .accepted, let timestamp = sampleTimestamp(sampleBuffer) {
            recordAcceptedAudioLocked(routeID: routeID, timestamp: timestamp)
        }
        return result
    }

    private func recordAcceptedAudioLocked(routeID: String, timestamp: CMTime) {
        if audioWrittenFirstByRoute[routeID] == nil {
            audioWrittenFirstByRoute[routeID] = timestamp
        }
        audioCounts[routeID, default: 0] += 1
    }

    private func appendAudioSampleConcurrently(
        _ sampleBuffer: CMSampleBuffer,
        routeID: String
    ) -> DualCaptureAudioAppendResult {
        var targetCount = 0
        var acceptedCount = 0
        let (frontStart, backStart, audioStart) = lock.withLock {
            (frontSegmentStart, backSegmentStart, commonStart)
        }
        if routeID == frontAudioRouteID, let frontAudioInput {
            targetCount += 1
            if appendConcurrently(
                sampleBuffer,
                to: frontAudioInput,
                writerLock: frontWriterLock,
                minimumTimestamp: frontStart
            ) { acceptedCount += 1 }
        }
        if routeID == backAudioRouteID, let backAudioInput {
            targetCount += 1
            if appendConcurrently(
                sampleBuffer,
                to: backAudioInput,
                writerLock: backWriterLock,
                minimumTimestamp: backStart
            ) { acceptedCount += 1 }
        }
        if let stemInput = stemInputs[routeID], let writerLock = stemWriterLocks[routeID] {
            targetCount += 1
            if appendConcurrently(
                sampleBuffer,
                to: stemInput,
                writerLock: writerLock,
                minimumTimestamp: audioStart
            ) { acceptedCount += 1 }
        }
        guard targetCount > 0 else { return .ignored }
        return acceptedCount == targetCount ? .accepted : .dropped
    }

    private func appendLocked(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput?) -> Bool {
        guard let input else { return false }
        audioAppendAttempts += 1
        guard input.isReadyForMoreMediaData else {
            audioBackPressureDrops += 1
            return false
        }
        guard input.append(sampleBuffer) else {
            audioBackPressureDrops += 1
            return false
        }
        return true
    }

    private func appendVideoLocked(
        _ sampleBuffer: CMSampleBuffer,
        to input: AVAssetWriterInput?,
        adaptor: AVAssetWriterInputPixelBufferAdaptor? = nil,
        profile: DualCaptureSegmentProfile? = nil
    ) -> Bool {
        videoAppendAttempts += 1
        let result = appendVideoSample(
            sampleBuffer,
            to: input,
            adaptor: adaptor,
            profile: profile
        )
        switch result {
        case .accepted:
            return true
        case let .rejected(reason):
            videoBackPressureDrops += 1
            videoAppendFailureReasons[reason, default: 0] += 1
            return false
        }
    }

    private func appendVideoConcurrently(
        _ sampleBuffer: CMSampleBuffer,
        side: DualCaptureCameraSide,
        writerLock: NSLock
    ) -> Bool {
        writerLock.lock()
        var pressureTransition: DualCaptureStoragePressureTransition?
        lock.lock()
        let canAppend = acceptsSamples && !didFinish && startupError == nil
        let shouldRotate = canAppend && shouldRotateSegmentLocked(
            side: side,
            timestamp: sampleTimestamp(sampleBuffer)
        )
        lock.unlock()
        guard canAppend else {
            writerLock.unlock()
            return false
        }
        if shouldRotate {
            do {
                try rotateSegmentIfNeeded(side: side, sampleBuffer: sampleBuffer)
            } catch {
                lock.lock()
                startupError = error
                lock.unlock()
                writerLock.unlock()
                CameraDiagnostics.shared.record(error: error, event: "multicam_segment_transition_failed")
                return false
            }
        }

        lock.lock()
        let currentInput: AVAssetWriterInput?
        let currentAdaptor: AVAssetWriterInputPixelBufferAdaptor?
        let currentProfile: DualCaptureSegmentProfile?
        let lastOutputPTS: CMTime?
        let segmentStart: CMTime?
        switch side {
        case .front:
            currentInput = frontInput
            currentAdaptor = frontPixelBufferAdaptor
            currentProfile = frontSegmentProfile
            lastOutputPTS = frontLastOutputPTS
            segmentStart = frontSegmentStart
        case .back:
            currentInput = backInput
            currentAdaptor = backPixelBufferAdaptor
            currentProfile = backSegmentProfile
            lastOutputPTS = backLastOutputPTS
            segmentStart = backSegmentStart
        }
        let canAppendAfterRotation = !didFinish && startupError == nil
        if canAppendAfterRotation,
           let timestamp = sampleTimestamp(sampleBuffer),
           let segmentStart,
           timestamp < segmentStart {
            videoAppendAttempts += 1
            videoAppendFailureReasons["before_segment_start", default: 0] += 1
            lock.unlock()
            writerLock.unlock()
            return false
        }
        let shouldDropForStoragePressure = canAppendAfterRotation
            && storagePressureController.adaptationAction == .dropVideoFrames
        if shouldDropForStoragePressure {
            videoAppendAttempts += 1
            videoBackPressureDrops += 1
            videoAppendFailureReasons["storage_emergency_drop", default: 0] += 1
            pressureTransition = observeStoragePressureLocked(
                now: ProcessInfo.processInfo.systemUptime
            )
        }
        let timestamp = sampleTimestamp(sampleBuffer)
        let shouldDropForSegmentFrameRate: Bool
        if let timestamp,
           let currentProfile,
           let lastOutputPTS,
           currentProfile.frameRate > 0 {
            shouldDropForSegmentFrameRate = timestamp.seconds - lastOutputPTS.seconds
                < (1 / currentProfile.frameRate) - 0.001
        } else {
            shouldDropForSegmentFrameRate = false
        }
        if shouldDropForSegmentFrameRate {
            videoAppendAttempts += 1
            segmentFrameRateDrops += 1
            videoAppendFailureReasons["segment_frame_rate_drop", default: 0] += 1
            lock.unlock()
            writerLock.unlock()
            return false
        }
        lock.unlock()
        if !canAppendAfterRotation {
            writerLock.unlock()
            return false
        }
        if shouldDropForStoragePressure {
            writerLock.unlock()
            CameraDiagnostics.shared.record("multicam_storage_emergency_drop", fields: [
                "reason": "storage_pressure",
                "applied_video_bits_per_second": String(appliedVideoBitsPerSecond)
            ])
            recordStoragePressureTransition(pressureTransition)
            return false
        }
        let result = appendVideoSample(
            sampleBuffer,
            to: currentInput,
            adaptor: currentAdaptor,
            profile: currentProfile
        )
        lock.lock()
        videoAppendAttempts += 1
        if case let .rejected(reason) = result {
            videoBackPressureDrops += 1
            videoAppendFailureReasons[reason, default: 0] += 1
        }
        pressureTransition = observeStoragePressureLocked(
            now: ProcessInfo.processInfo.systemUptime
        )
        if case .accepted = result, let timestamp {
            switch side {
            case .front:
                frontLastOutputPTS = timestamp
                recordAcceptedVideoLocked(side: .front, timestamp: timestamp)
            case .back:
                backLastOutputPTS = timestamp
                recordAcceptedVideoLocked(side: .back, timestamp: timestamp)
            }
        }
        lock.unlock()
        writerLock.unlock()
        recordStoragePressureTransition(pressureTransition)
        if case .accepted = result { return true }
        return false
    }

    private func appendVideoSample(
        _ sampleBuffer: CMSampleBuffer,
        to input: AVAssetWriterInput?,
        adaptor: AVAssetWriterInputPixelBufferAdaptor?,
        profile: DualCaptureSegmentProfile?
    ) -> VideoAppendResult {
        guard let input else { return .rejected("missing_video_input") }
        guard input.isReadyForMoreMediaData else { return .rejected("input_not_ready") }
        if let adaptor {
            guard let timestamp = sampleTimestamp(sampleBuffer),
                  let sourceBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
                  let profile,
                  let destinationBuffer = makeDownscaledPixelBuffer(
                    from: sourceBuffer,
                    width: profile.width,
                    height: profile.height
                  ) else {
                return .rejected("segment_pixel_buffer_conversion_failed")
            }
            return adaptor.append(destinationBuffer, withPresentationTime: timestamp)
                ? .accepted
                : .rejected("sample_buffer_append_failed")
        }
        return input.append(sampleBuffer)
            ? .accepted
            : .rejected("sample_buffer_append_failed")
    }

    private func shouldRotateSegmentLocked(
        side: DualCaptureCameraSide,
        timestamp: CMTime?
    ) -> Bool {
        guard let timestamp,
              let pendingSegmentState,
              pendingSegmentSides.contains(side) else { return false }
        let currentProfile: DualCaptureSegmentProfile?
        let baseProfile: DualCaptureSegmentProfile?
        let segmentStart: CMTime?
        switch side {
        case .front:
            currentProfile = frontSegmentProfile
            baseProfile = baseFrontSegmentProfile
            segmentStart = frontSegmentStart
        case .back:
            currentProfile = backSegmentProfile
            baseProfile = baseBackSegmentProfile
            segmentStart = backSegmentStart
        }
        guard let currentProfile,
              let baseProfile,
              let segmentStart,
              timestamp.seconds >= segmentStart.seconds
                + DualCaptureSegmentProfilePlanner.segmentDurationSeconds else {
            return false
        }
        return DualCaptureSegmentProfilePlanner.profile(
            for: pendingSegmentState,
            base: baseProfile
        ) != currentProfile
    }

    private func rotateSegmentIfNeeded(
        side: DualCaptureCameraSide,
        sampleBuffer: CMSampleBuffer
    ) throws {
        guard let timestamp = sampleTimestamp(sampleBuffer),
              let sampleFormat = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            throw CaptureError.captureFailed("세그먼트 전환 sample 형식을 확인할 수 없습니다.")
        }
        let currentWriter: AVAssetWriter
        let currentVideoInput: AVAssetWriterInput
        let currentAudioInput: AVAssetWriterInput?
        let audioFormat: CMFormatDescription?
        let nextProfile: DualCaptureSegmentProfile
        let nextIndex: Int
        let outputURL: URL
        let pendingState: DualCaptureStoragePressureState
        lock.lock()
        guard let state = pendingSegmentState,
              pendingSegmentSides.contains(side) else {
            lock.unlock()
            return
        }
        switch side {
        case .front:
            guard let writer = frontWriter,
                  let input = frontInput,
                  let base = baseFrontSegmentProfile,
                  let current = frontSegmentProfile else {
                lock.unlock()
                throw CaptureError.captureFailed("전면 세그먼트 상태가 준비되지 않았습니다.")
            }
            currentWriter = writer
            currentVideoInput = input
            currentAudioInput = frontAudioInput
            audioFormat = frontAudioFormatDescription
            nextProfile = DualCaptureSegmentProfilePlanner.profile(for: state, base: base)
            nextIndex = frontSegmentIndex + 1
            outputURL = segmentURL(for: .front, index: nextIndex)
            if nextProfile == current {
                lock.unlock()
                return
            }
        case .back:
            guard let writer = backWriter,
                  let input = backInput,
                  let base = baseBackSegmentProfile,
                  let current = backSegmentProfile else {
                lock.unlock()
                throw CaptureError.captureFailed("후면 세그먼트 상태가 준비되지 않았습니다.")
            }
            currentWriter = writer
            currentVideoInput = input
            currentAudioInput = backAudioInput
            audioFormat = backAudioFormatDescription
            nextProfile = DualCaptureSegmentProfilePlanner.profile(for: state, base: base)
            nextIndex = backSegmentIndex + 1
            outputURL = segmentURL(for: .back, index: nextIndex)
            if nextProfile == current {
                lock.unlock()
                return
            }
        }
        pendingState = state
        lock.unlock()

        currentVideoInput.markAsFinished()
        currentAudioInput?.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        currentWriter.finishWriting { finished.signal() }
        guard finished.wait(timeout: .now() + 5) == .success else {
            throw CaptureError.captureFailed("멀티캠 세그먼트 writer 종료가 5초를 초과했습니다.")
        }
        guard currentWriter.status == .completed else {
            throw currentWriter.error
                ?? CaptureError.captureFailed("멀티캠 세그먼트 writer가 완료되지 않았습니다.")
        }

        let next = try makeVideoSegmentWriter(
            side: side,
            outputURL: outputURL,
            format: sampleFormat,
            profile: nextProfile,
            audioFormat: audioFormat,
            startTime: timestamp
        )
        lock.lock()
        switch side {
        case .front:
            frontWriter = next.writer
            frontInput = next.input
            frontAudioInput = next.audioInput
            frontPixelBufferAdaptor = next.adaptor
            frontSegmentProfile = nextProfile
            frontSegmentStart = timestamp
            frontSegmentIndex = nextIndex
            frontSegmentURLs.append(outputURL)
            frontLastOutputPTS = nil
        case .back:
            backWriter = next.writer
            backInput = next.input
            backAudioInput = next.audioInput
            backPixelBufferAdaptor = next.adaptor
            backSegmentProfile = nextProfile
            backSegmentStart = timestamp
            backSegmentIndex = nextIndex
            backSegmentURLs.append(outputURL)
            backLastOutputPTS = nil
        }
        pendingSegmentSides.remove(side)
        if pendingSegmentSides.isEmpty {
            pendingSegmentState = nil
            appliedVideoBitsPerSecond = (frontSegmentProfile?.videoBitsPerSecond ?? 0)
                + (backSegmentProfile?.videoBitsPerSecond ?? 0)
        }
        segmentTransitionCount += 1
        let aggregateBitsPerSecond = appliedVideoBitsPerSecond
        lock.unlock()
        CameraDiagnostics.shared.record("multicam_storage_segment_transition", fields: [
            "side": side.rawValue,
            "from_state": pendingState.rawValue,
            "segment_index": String(nextIndex),
            "width": String(nextProfile.width),
            "height": String(nextProfile.height),
            "frame_rate": String(nextProfile.frameRate),
            "video_bits_per_second": String(nextProfile.videoBitsPerSecond),
            "aggregate_video_bits_per_second": String(aggregateBitsPerSecond),
            "segment_duration_target_seconds": String(
                DualCaptureSegmentProfilePlanner.segmentDurationSeconds
            )
        ])
    }

    private func makeVideoSegmentWriter(
        side: DualCaptureCameraSide,
        outputURL: URL,
        format: CMFormatDescription,
        profile: DualCaptureSegmentProfile,
        audioFormat: CMFormatDescription?,
        startTime: CMTime
    ) throws -> (
        writer: AVAssetWriter,
        input: AVAssetWriterInput,
        adaptor: AVAssetWriterInputPixelBufferAdaptor?,
        audioInput: AVAssetWriterInput?
    ) {
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        let sourceDimensions = CMVideoFormatDescriptionGetDimensions(format)
        let needsResize = Int(sourceDimensions.width) != profile.width
            || Int(sourceDimensions.height) != profile.height
        let metadata = side == .front ? frontMetadataSnapshot : backMetadataSnapshot
        writer.metadata = metadata?.addingMediaFields([
            "width": String(profile.width),
            "height": String(profile.height),
            "frameRate": String(profile.frameRate),
            "segment": "true"
        ]).quickTimeMetadataItems ?? []
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor?
        if needsResize {
            let scaledInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: videoSettings(
                    for: format,
                    frameRate: profile.frameRate,
                    bitRate: profile.videoBitsPerSecond,
                    prioritizeEncodingSpeed: true,
                    outputWidth: profile.width,
                    outputHeight: profile.height
                )
            )
            adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: scaledInput,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: profile.width,
                    kCVPixelBufferHeightKey as String: profile.height,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                ]
            )
            input = scaledInput
        } else {
            input = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: videoSettings(
                    for: format,
                    frameRate: profile.frameRate,
                    bitRate: profile.videoBitsPerSecond,
                    prioritizeEncodingSpeed: true
                ),
                sourceFormatHint: format
            )
            adaptor = nil
        }
        input.transform = Self.videoTransform(
            angle: side == .front ? frontVideoRotationAngle : backVideoRotationAngle,
            width: needsResize ? CGFloat(profile.width) : CGFloat(sourceDimensions.width),
            height: needsResize ? CGFloat(profile.height) : CGFloat(sourceDimensions.height),
            mirror: side == .front ? frontVideoMirrored : backVideoMirrored
        )
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else {
            throw CaptureError.captureFailed("멀티캠 세그먼트 영상 입력을 추가할 수 없습니다.")
        }
        writer.add(input)

        var audioInput: AVAssetWriterInput?
        if let audioFormat {
            let candidate = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: Self.compressedAudioSettings(for: audioFormat),
                sourceFormatHint: audioFormat
            )
            candidate.expectsMediaDataInRealTime = true
            guard writer.canAdd(candidate) else {
                throw CaptureError.captureFailed("멀티캠 세그먼트 오디오 입력을 추가할 수 없습니다.")
            }
            writer.add(candidate)
            audioInput = candidate
        }
        guard writer.startWriting() else {
            throw writer.error ?? CaptureError.captureFailed("멀티캠 세그먼트 writer를 시작할 수 없습니다.")
        }
        writer.startSession(atSourceTime: startTime)
        return (writer, input, adaptor, audioInput)
    }

    private func makeDownscaledPixelBuffer(
        from source: CVPixelBuffer,
        width: Int,
        height: Int
    ) -> CVPixelBuffer? {
        guard width > 0, height > 0 else { return nil }
        var destination: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true
            ] as CFDictionary,
            &destination
        )
        guard status == kCVReturnSuccess, let destination else { return nil }
        segmentRenderContext.render(CIImage(cvPixelBuffer: source), to: destination)
        return destination
    }

    private func segmentURL(for side: DualCaptureCameraSide, index: Int) -> URL {
        let name = side == .front ? "front" : "back"
        return frontURL.deletingLastPathComponent()
            .appendingPathComponent("\(name).segment-\(String(format: "%04d", index)).mov")
    }

    private func recordStoragePressureTransition(
        _ transition: DualCaptureStoragePressureTransition?
    ) {
        guard let transition else { return }
        let latestBackPressureRate = lock.withLock { latestStorageBackPressureRate }
        CameraDiagnostics.shared.record("multicam_storage_pressure_transition", fields: [
            "from": transition.from.rawValue,
            "to": transition.to.rawValue,
            "action": transition.action.rawValue,
            "reason": transition.reason,
            "required_bits_per_second": String(
                storageBudget.requiredBitsPerSecond(
                    videoBitsPerSecond: appliedVideoBitsPerSecond
                )
            ),
            "safe_video_bits_per_second": storageBudget.maximumVideoBitsPerSecond.map(String.init)
                ?? "unknown",
            "back_pressure_rate": String(format: "%.4f", latestBackPressureRate)
        ])
    }

    private func observeStoragePressureLocked(
        now: TimeInterval
    ) -> DualCaptureStoragePressureTransition? {
        guard appliedVideoBitsPerSecond > 0,
              now - lastStoragePressureObservationUptime >= 2 else {
            return nil
        }
        lastStoragePressureObservationUptime = now
        let attemptsSinceLastObservation = max(
            0,
            videoAppendAttempts - lastPressureObservationVideoAttempts
        )
        let dropsSinceLastObservation = max(
            0,
            videoBackPressureDrops - lastPressureObservationVideoDrops
        )
        lastPressureObservationVideoAttempts = videoAppendAttempts
        lastPressureObservationVideoDrops = videoBackPressureDrops
        let rate = attemptsSinceLastObservation > 0
            ? Double(dropsSinceLastObservation) / Double(attemptsSinceLastObservation)
            : 0
        latestStorageBackPressureRate = rate
        let transition = storagePressureController.observe(
            requiredBitsPerSecond: storageBudget.requiredBitsPerSecond(
                videoBitsPerSecond: appliedVideoBitsPerSecond
            ),
            safeVideoBitsPerSecond: storageBudget.maximumVideoBitsPerSecond,
            backPressureRate: rate,
            now: now
        )
        if let transition {
            scheduleSegmentAdaptationLocked(for: transition.to)
        }
        return transition
    }

    private func scheduleSegmentAdaptationLocked(
        for state: DualCaptureStoragePressureState
    ) {
        let frontTarget = baseFrontSegmentProfile.map {
            DualCaptureSegmentProfilePlanner.profile(for: state, base: $0)
        }
        let backTarget = baseBackSegmentProfile.map {
            DualCaptureSegmentProfilePlanner.profile(for: state, base: $0)
        }
        var sides = Set<DualCaptureCameraSide>()
        if let frontTarget, frontTarget != frontSegmentProfile {
            sides.insert(.front)
        }
        if let backTarget, backTarget != backSegmentProfile {
            sides.insert(.back)
        }
        if sides.isEmpty {
            pendingSegmentState = nil
            pendingSegmentSides.removeAll()
        } else {
            pendingSegmentState = state
            pendingSegmentSides = sides
        }
    }

    private func waitForGroup(_ group: DispatchGroup, timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: group.wait(timeout: .now() + timeout) == .success)
            }
        }
    }

    private func finishWriters(_ writers: [AVAssetWriter]) async {
        await withCheckedContinuation { continuation in
            let group = DispatchGroup()
            for writer in writers {
                group.enter()
                writer.finishWriting { group.leave() }
            }
            group.notify(queue: .global(qos: .userInitiated)) {
                continuation.resume()
            }
        }
    }

    private func finalizeVideo(
        segments: [URL],
        destination: URL,
        side: String
    ) async throws {
        try await mergeVideoSegments(segments, to: destination, side: side)
        try await alignMovieAudioToVideo(at: destination, side: side)
    }

    func mergeVideoSegments(
        _ segments: [URL],
        to destination: URL,
        side: String
    ) async throws {
        guard !segments.isEmpty else {
            throw CaptureError.captureFailed("(side) 세그먼트가 없습니다.")
        }
        try? FileManager.default.removeItem(at: destination)
        if segments.count == 1 {
            try FileManager.default.moveItem(at: segments[0], to: destination)
            CameraDiagnostics.shared.record("multicam_storage_segments_merged", fields: [
                "side": side,
                "segment_count": "1",
                "merge_mode": "move"
            ])
            return
        }

        let composition = AVMutableComposition()
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw CaptureError.captureFailed("(side) 세그먼트 병합 영상 트랙을 만들 수 없습니다.")
        }
        var compositionAudio: AVMutableCompositionTrack?
        var cursor = CMTime.zero
        var videoRanges: [(CMTimeRange, CGSize, CGAffineTransform)] = []
        var firstVideoFormatDescription: CMFormatDescription?
        var firstVideoNaturalSize: CGSize?
        var firstVideoTransform: CGAffineTransform?
        var firstVideoFrameRate: Float?
        var maximumVideoFrameRate: Float = 0
        var canPassThroughVideo = true
        for segment in segments {
            let asset = AVURLAsset(url: segment)
            guard let video = try await asset.loadTracks(withMediaType: .video).first else {
                throw CaptureError.captureFailed("(side) 세그먼트 영상 트랙이 없습니다.")
            }
            let range = try await video.load(.timeRange)
            guard range.duration.isNumeric, range.duration.seconds > 0 else {
                throw CaptureError.captureFailed("(side) 세그먼트 시간이 올바르지 않습니다.")
            }
            try compositionVideo.insertTimeRange(range, of: video, at: cursor)
            if let audio = try await asset.loadTracks(withMediaType: .audio).first {
                if compositionAudio == nil {
                    compositionAudio = composition.addMutableTrack(
                        withMediaType: .audio,
                        preferredTrackID: kCMPersistentTrackID_Invalid
                    )
                }
                let audioRange = try await audio.load(.timeRange)
                let videoStartSeconds = range.start.seconds
                let videoEndSeconds = CMTimeRangeGetEnd(range).seconds
                let audioStartSeconds = audioRange.start.seconds
                let audioEndSeconds = CMTimeRangeGetEnd(audioRange).seconds
                guard videoStartSeconds.isFinite,
                      videoEndSeconds.isFinite,
                      audioStartSeconds.isFinite,
                      audioEndSeconds.isFinite,
                      audioEndSeconds > audioStartSeconds else {
                    continue
                }
                let sourceStartSeconds = max(videoStartSeconds, audioStartSeconds)
                let sourceEndSeconds = min(videoEndSeconds, audioEndSeconds)
                if sourceEndSeconds > sourceStartSeconds {
                    let clippedAudioRange = CMTimeRange(
                        start: CMTime(seconds: sourceStartSeconds, preferredTimescale: 600),
                        duration: CMTime(
                            seconds: sourceEndSeconds - sourceStartSeconds,
                            preferredTimescale: 600
                        )
                    )
                    let insertionOffset = CMTime(
                        seconds: max(0, audioStartSeconds - videoStartSeconds),
                        preferredTimescale: 600
                    )
                    try compositionAudio?.insertTimeRange(
                        clippedAudioRange,
                        of: audio,
                        at: cursor + insertionOffset
                    )
                }
            }
            let naturalSize = try await video.load(.naturalSize)
            let preferredTransform = try await video.load(.preferredTransform)
            let frameRate = try await video.load(.nominalFrameRate)
            if frameRate.isFinite, frameRate > 0 {
                maximumVideoFrameRate = max(maximumVideoFrameRate, frameRate)
            }
            if let formatDescription = try await video.load(.formatDescriptions).first {
                if let firstVideoFormatDescription,
                   !CMFormatDescriptionEqual(
                        firstVideoFormatDescription,
                        otherFormatDescription: formatDescription
                    ) {
                    canPassThroughVideo = false
                } else if firstVideoFormatDescription == nil {
                    firstVideoFormatDescription = formatDescription
                }
            } else {
                canPassThroughVideo = false
            }
            if let firstVideoNaturalSize {
                canPassThroughVideo = canPassThroughVideo && naturalSize == firstVideoNaturalSize
            } else {
                firstVideoNaturalSize = naturalSize
            }
            if let firstVideoTransform {
                canPassThroughVideo = canPassThroughVideo && preferredTransform == firstVideoTransform
            } else {
                firstVideoTransform = preferredTransform
            }
            if let firstVideoFrameRate {
                canPassThroughVideo = canPassThroughVideo
                    && abs(frameRate - firstVideoFrameRate) <= 0.001
            } else {
                firstVideoFrameRate = frameRate
            }
            let displayRect = CGRect(origin: .zero, size: naturalSize)
                .applying(preferredTransform)
                .standardized
            guard displayRect.width > 0, displayRect.height > 0 else {
                throw CaptureError.captureFailed("(side) 세그먼트 방향 정보가 올바르지 않습니다.")
            }
            videoRanges.append((
                CMTimeRange(start: cursor, duration: range.duration),
                displayRect.size,
                preferredTransform
            ))
            cursor = cursor + range.duration
        }

        if canPassThroughVideo, let preferredTransform = firstVideoTransform {
            compositionVideo.preferredTransform = preferredTransform
            if let exporter = AVAssetExportSession(
                asset: composition,
                presetName: AVAssetExportPresetPassthrough
            ) {
                let metadata = side == "front" ? frontMetadataSnapshot : backMetadataSnapshot
                exporter.metadata = metadata?.quickTimeMetadataItems ?? []
                do {
                    try await exporter.export(to: destination, as: .mov)
                    guard exporter.status == .completed else {
                        throw exporter.error
                            ?? CaptureError.captureFailed(
                                "(side) 세그먼트 passthrough 병합이 완료되지 않았습니다."
                            )
                    }
                    for segment in segments {
                        try? FileManager.default.removeItem(at: segment)
                    }
                    CameraDiagnostics.shared.record("multicam_storage_segments_merged", fields: [
                        "side": side,
                        "segment_count": String(segments.count),
                        "merge_mode": "passthrough",
                        "duration_seconds": String(format: "%.3f", cursor.seconds)
                    ])
                    return
                } catch {
                    try? FileManager.default.removeItem(at: destination)
                    CameraDiagnostics.shared.record(error: error, event: "multicam_passthrough_merge_fallback")
                }
            }
            compositionVideo.preferredTransform = .identity
        }

        let renderWidth = max(
            2,
            videoRanges.map { $0.1.width }.max() ?? 2
        )
        let renderHeight = max(
            2,
            videoRanges.map { $0.1.height }.max() ?? 2
        )
        let renderSize = CGSize(
            width: CGFloat(Int(renderWidth.rounded(.up)) & ~1),
            height: CGFloat(Int(renderHeight.rounded(.up)) & ~1)
        )
        let layerInstruction = AVMutableVideoCompositionLayerInstruction(
            assetTrack: compositionVideo
        )
        var instructions: [AVMutableVideoCompositionInstruction] = []
        for (range, displaySize, preferredTransform) in videoRanges {
            let scale = min(
                renderSize.width / max(displaySize.width, 1),
                renderSize.height / max(displaySize.height, 1)
            )
            let transform = preferredTransform.concatenating(
                CGAffineTransform(scaleX: scale, y: scale)
            ).concatenating(
                CGAffineTransform(
                    translationX: (renderSize.width - displaySize.width * scale) / 2,
                    y: (renderSize.height - displaySize.height * scale) / 2
                )
            )
            layerInstruction.setTransform(transform, at: range.start)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = range
            instruction.layerInstructions = [layerInstruction]
            instructions.append(instruction)
        }
        let videoComposition = AVMutableVideoComposition()
        videoComposition.instructions = instructions
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = maximumVideoFrameRate > 0
            ? CMTime(seconds: 1 / Double(maximumVideoFrameRate), preferredTimescale: 60_000)
            : CMTime(value: 1, timescale: 60)
        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw CaptureError.captureFailed("(side) 세그먼트 병합 exporter를 만들 수 없습니다.")
        }
        exporter.videoComposition = videoComposition
        let metadata = side == "front" ? frontMetadataSnapshot : backMetadataSnapshot
        exporter.metadata = metadata?.quickTimeMetadataItems ?? []
        try await exporter.export(to: destination, as: .mov)
        guard exporter.status == .completed else {
            throw exporter.error
                ?? CaptureError.captureFailed("(side) 세그먼트 병합이 완료되지 않았습니다.")
        }
        for segment in segments {
            try? FileManager.default.removeItem(at: segment)
        }
        CameraDiagnostics.shared.record("multicam_storage_segments_merged", fields: [
            "side": side,
            "segment_count": String(segments.count),
            "merge_mode": "composition",
            "duration_seconds": String(format: "%.3f", cursor.seconds),
            "render_width": String(Int(renderSize.width)),
            "render_height": String(Int(renderSize.height))
        ])
    }

    private func alignMovieAudioToVideo(at url: URL, side: String) async throws {
        let asset = AVURLAsset(url: url)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("\(side) 영상 트랙이 없습니다.")
        }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else { return }
        let videoRange = try await video.load(.timeRange)
        let videoStartSeconds = videoRange.start.seconds
        let videoEndSeconds = CMTimeRangeGetEnd(videoRange).seconds
        guard videoRange.start.isNumeric,
              videoRange.duration.isNumeric,
              videoRange.duration.seconds > 0,
              videoStartSeconds.isFinite,
              videoEndSeconds.isFinite else {
            throw CaptureError.captureFailed("\(side) 영상 트랙 시간이 올바르지 않습니다.")
        }

        var audioRanges: [(AVAssetTrack, CMTimeRange)] = []
        var longestAudioEndSeconds = -Double.greatestFiniteMagnitude
        for audio in audioTracks {
            let range = try await audio.load(.timeRange)
            let audioStartSeconds = range.start.seconds
            let audioEndSeconds = CMTimeRangeGetEnd(range).seconds
            guard range.start.isNumeric,
                  range.duration.isNumeric,
                  range.duration.seconds > 0,
                  audioStartSeconds.isFinite,
                  audioEndSeconds.isFinite,
                  audioEndSeconds > audioStartSeconds else {
                throw CaptureError.captureFailed("\(side) 오디오 트랙 시간이 올바르지 않습니다.")
            }
            audioRanges.append((audio, range))
            longestAudioEndSeconds = max(longestAudioEndSeconds, audioEndSeconds)
        }
        let audioTailSeconds = longestAudioEndSeconds - videoEndSeconds
        guard audioTailSeconds > MediaTrackReadback.durationToleranceSeconds else { return }

        let composition = AVMutableComposition()
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw CaptureError.captureFailed("\(side) 오디오 정렬 영상 트랙을 만들 수 없습니다.")
        }
        try compositionVideo.insertTimeRange(videoRange, of: video, at: .zero)
        compositionVideo.preferredTransform = try await video.load(.preferredTransform)

        var trimmedAudioTrackCount = 0
        for (audio, range) in audioRanges {
            let audioStartSeconds = range.start.seconds
            let audioEndSeconds = CMTimeRangeGetEnd(range).seconds
            let sourceStartSeconds = max(videoStartSeconds, audioStartSeconds)
            let sourceEndSeconds = min(videoEndSeconds, audioEndSeconds)
            guard sourceEndSeconds > sourceStartSeconds else { continue }
            guard let compositionAudio = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                throw CaptureError.captureFailed("\(side) 오디오 정렬 트랙을 만들 수 없습니다.")
            }
            let clippedRange = CMTimeRange(
                start: CMTime(seconds: sourceStartSeconds, preferredTimescale: 600),
                duration: CMTime(
                    seconds: sourceEndSeconds - sourceStartSeconds,
                    preferredTimescale: 600
                )
            )
            let insertionTime = CMTime(
                seconds: max(0, audioStartSeconds - videoStartSeconds),
                preferredTimescale: 600
            )
            try compositionAudio.insertTimeRange(
                clippedRange,
                of: audio,
                at: insertionTime
            )
            trimmedAudioTrackCount += 1
        }
        guard trimmedAudioTrackCount > 0 else {
            throw CaptureError.captureFailed("\(side) 오디오 정렬 결과가 비어 있습니다.")
        }

        let temporaryURL = url.deletingLastPathComponent().appendingPathComponent(
            ".\(url.deletingPathExtension().lastPathComponent)-aligned-\(UUID().uuidString).mov"
        )
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            throw CaptureError.captureFailed("\(side) 오디오 정렬 exporter를 만들 수 없습니다.")
        }
        exporter.metadata = try await asset.load(.metadata)
        try await exporter.export(to: temporaryURL, as: .mov)
        guard exporter.status == .completed else {
            throw exporter.error
                ?? CaptureError.captureFailed("\(side) 오디오 정렬 export가 완료되지 않았습니다.")
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporaryURL)
        CameraDiagnostics.shared.record("multicam_recording_audio_aligned", fields: [
            "side": side,
            "video_end_seconds": String(format: "%.6f", videoEndSeconds),
            "audio_end_seconds": String(format: "%.6f", longestAudioEndSeconds),
            "trimmed_tail_seconds": String(format: "%.6f", audioTailSeconds),
            "trimmed_audio_track_count": String(trimmedAudioTrackCount),
            "export_preset": AVAssetExportPresetPassthrough
        ])
    }

    private func appendConcurrently(
        _ sampleBuffer: CMSampleBuffer,
        to input: AVAssetWriterInput?,
        writerLock: NSLock,
        minimumTimestamp: CMTime? = nil
    ) -> Bool {
        guard let input else { return false }
        writerLock.lock()
        defer { writerLock.unlock() }
        if let minimumTimestamp = minimumTimestamp,
           let timestamp = sampleTimestamp(sampleBuffer),
           timestamp < minimumTimestamp {
            return false
        }
        lock.lock()
        let canAppend = !didFinish && startupError == nil
        lock.unlock()
        guard canAppend else { return false }
        let accepted = input.isReadyForMoreMediaData && input.append(sampleBuffer)
        lock.lock()
        audioAppendAttempts += 1
        if !accepted { audioBackPressureDrops += 1 }
        lock.unlock()
        return accepted
    }

    private func appendVideoIfAtOrAfterEpoch(
        _ sampleBuffer: CMSampleBuffer,
        to input: AVAssetWriterInput?,
        adaptor: AVAssetWriterInputPixelBufferAdaptor?,
        profile: DualCaptureSegmentProfile?,
        epoch: CMTime,
        side: DualCaptureCameraSide
    ) {
        guard let timestamp = sampleTimestamp(sampleBuffer), timestamp >= epoch else { return }
        guard appendVideoLocked(
            sampleBuffer,
            to: input,
            adaptor: adaptor,
            profile: profile
        ) else { return }
        recordAcceptedVideoLocked(side: side, timestamp: timestamp)
    }

    private func recordAcceptedVideoLocked(side: DualCaptureCameraSide, timestamp: CMTime) {
        switch side {
        case .front:
            if frontWrittenFirst == nil { frontWrittenFirst = timestamp }
            frontCount += 1
        case .back:
            if backWrittenFirst == nil { backWrittenFirst = timestamp }
            backCount += 1
        }
    }

    private func sampleTimestamp(_ sampleBuffer: CMSampleBuffer) -> CMTime? {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        return timestamp.isNumeric ? timestamp : nil
    }

    private func videoSettings(
        for format: CMFormatDescription,
        frameRate: Double,
        bitRate: Int,
        prioritizeEncodingSpeed: Bool,
        outputWidth: Int? = nil,
        outputHeight: Int? = nil
    ) -> [String: Any] {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        var compressionProperties: [String: Any] = [
            AVVideoAverageBitRateKey: bitRate,
            AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded()),
            AVVideoAllowFrameReorderingKey: false,
            kVTCompressionPropertyKey_RealTime as String: true
        ]
        if prioritizeEncodingSpeed {
            compressionProperties[kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String] = true
        }
        if hdrEnabled, videoCodec == .hevc {
            compressionProperties[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel
        }
        var settings: [String: Any] = [
            AVVideoCodecKey: videoCodec,
            AVVideoWidthKey: outputWidth ?? Int(dimensions.width),
            AVVideoHeightKey: outputHeight ?? Int(dimensions.height),
            AVVideoCompressionPropertiesKey: compressionProperties
        ]
        settings[AVVideoColorPropertiesKey] = hdrEnabled
            ? [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
            ]
            : [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        return settings
    }

    private static func videoTransform(
        angle: CGFloat,
        format: CMFormatDescription,
        mirror: Bool = false
    ) -> CGAffineTransform {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        return videoTransform(
            angle: angle,
            width: CGFloat(dimensions.width),
            height: CGFloat(dimensions.height),
            mirror: mirror
        )
    }

    private static func videoTransform(
        angle: CGFloat,
        width: CGFloat,
        height: CGFloat,
        mirror: Bool = false
    ) -> CGAffineTransform {
        switch (Int(angle.rounded()).quotientAndRemainder(dividingBy: 360).remainder, mirror) {
        case (90, false), (-270, false):
            return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        case (90, true), (-270, true):
            return CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case (180, false), (-180, false):
            return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        case (180, true), (-180, true):
            return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
        case (270, false), (-90, false):
            return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        case (270, true), (-90, true):
            return CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: height, ty: width)
        case (_, true):
            return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: width, ty: 0)
        default:
            return .identity
        }
    }

    private static func compressedAudioSettings(for format: CMFormatDescription) -> [String: Any] {
        let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: streamDescription?.mSampleRate ?? 48_000,
            AVNumberOfChannelsKey: Int(streamDescription?.mChannelsPerFrame ?? 1),
            AVEncoderBitRateKey: 192_000
        ]
    }

    private static func linearPCMAudioSettings(for format: CMFormatDescription) -> [String: Any] {
        let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
        return [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: streamDescription?.mSampleRate ?? 48_000,
            AVNumberOfChannelsKey: Int(streamDescription?.mChannelsPerFrame ?? 1),
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
    }
}

private final class DualCaptureSampleBufferDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let side: DualCaptureCameraSide?
    let audioRouteID: String?
    let recorder: DualCaptureRecordingCoordinator?
    let frameTelemetry: DualCaptureFrameTelemetry?
    let previewDriver: CameraSensorDriver?
    let audioWaveformMeter: AudioWaveformMeter?
    let audioWaveformRouteID: String?
    let audioWaveformLabel: String?
    let audioWaveformIsShared: Bool
    let audioWaveformGeneration: AudioWaveformMeter.Generation?
    private var didRecordWaveformWriterBridge = false

    init(
        side: DualCaptureCameraSide?,
        audioRouteID: String? = nil,
        recorder: DualCaptureRecordingCoordinator? = nil,
        frameTelemetry: DualCaptureFrameTelemetry? = nil,
        previewDriver: CameraSensorDriver? = nil,
        audioWaveformMeter: AudioWaveformMeter? = nil,
        audioWaveformRouteID: String? = nil,
        audioWaveformLabel: String? = nil,
        audioWaveformIsShared: Bool = false
    ) {
        self.side = side
        self.audioRouteID = audioRouteID
        self.recorder = recorder
        self.frameTelemetry = frameTelemetry
        self.previewDriver = previewDriver
        self.audioWaveformMeter = audioWaveformMeter
        self.audioWaveformRouteID = audioWaveformRouteID
        self.audioWaveformLabel = audioWaveformLabel
        self.audioWaveformIsShared = audioWaveformIsShared
        audioWaveformGeneration = audioWaveformMeter?.currentGeneration()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if let side {
            previewDriver?.captureOutput(output, didOutput: sampleBuffer, from: connection)
            frameTelemetry?.recordDelivered(side: side)
            recorder?.appendVideo(sampleBuffer, side: side)
        } else if let audioRouteID {
            if let audioWaveformMeter,
               let audioWaveformRouteID,
               let audioWaveformLabel {
                audioWaveformMeter.consume(
                    sampleBuffer,
                    routeID: audioWaveformRouteID,
                    label: audioWaveformLabel,
                    isShared: audioWaveformIsShared,
                    generation: audioWaveformGeneration
                )
            }
            let appendResult = recorder?.appendAudio(sampleBuffer, routeID: audioRouteID)
            if !didRecordWaveformWriterBridge,
               audioWaveformMeter != nil,
               let appendResult,
               appendResult == .accepted {
                let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                if timestamp.isNumeric {
                    didRecordWaveformWriterBridge = true
                    CameraDiagnostics.shared.record("audio_waveform_writer_same_sample", fields: [
                        "role": waveformDiagnosticRole,
                        "pts_seconds": String(format: "%.6f", timestamp.seconds),
                        "writer_disposition": appendResult.rawValue
                    ])
                }
            }
        }
    }

    private var waveformDiagnosticRole: String {
        let route = audioWaveformRouteID?.lowercased() ?? ""
        if route.contains("front") { return "front" }
        if route.contains("back") { return "back" }
        if route.contains("unused") { return "unused" }
        return audioWaveformIsShared ? "shared" : "microphone"
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didDrop sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let side else { return }
        frameTelemetry?.recordDropped(
            side: side,
            reason: Self.droppedFrameReason(sampleBuffer)
        )
    }

    private static func droppedFrameReason(_ sampleBuffer: CMSampleBuffer) -> String {
        guard let reason = CMGetAttachment(
            sampleBuffer,
            key: kCMSampleBufferAttachmentKey_DroppedFrameReason,
            attachmentModeOut: nil
        ) as? String else { return "unknown" }
        if reason == kCMSampleBufferDroppedFrameReason_FrameWasLate as String {
            return "frame_was_late"
        }
        if reason == kCMSampleBufferDroppedFrameReason_OutOfBuffers as String {
            return "out_of_buffers"
        }
        if reason == kCMSampleBufferDroppedFrameReason_Discontinuity as String {
            return "discontinuity"
        }
        return "other"
    }
}

private final class DualCaptureFrameTelemetry: @unchecked Sendable {
    struct Totals: Sendable {
        let delivered: Int
        let dropped: Int
        let droppedReasons: [String: Int]

        var droppedFrameRate: Double {
            let total = delivered + dropped
            return total > 0 ? Double(dropped) / Double(total) : 0
        }
    }

    private let lock = NSLock()
    private var intervalDelivered = 0
    private var intervalDropped = 0
    private var totalDelivered = 0
    private var totalDropped = 0
    private var intervalDroppedReasons: [String: Int] = [:]
    private var totalDroppedReasons: [String: Int] = [:]

    func reset() {
        lock.lock()
        intervalDelivered = 0
        intervalDropped = 0
        totalDelivered = 0
        totalDropped = 0
        intervalDroppedReasons.removeAll(keepingCapacity: true)
        totalDroppedReasons.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    func recordDelivered(side: DualCaptureCameraSide) {
        lock.lock()
        intervalDelivered += 1
        totalDelivered += 1
        lock.unlock()
    }

    func recordDropped(side: DualCaptureCameraSide, reason: String) {
        lock.lock()
        intervalDropped += 1
        totalDropped += 1
        let key = "\(side.rawValue)_\(reason)"
        intervalDroppedReasons[key, default: 0] += 1
        totalDroppedReasons[key, default: 0] += 1
        lock.unlock()
    }

    func intervalDroppedFrameRateAndReset() -> Double {
        lock.lock()
        defer { lock.unlock() }
        let total = intervalDelivered + intervalDropped
        let rate = total > 0 ? Double(intervalDropped) / Double(total) : 0
        intervalDelivered = 0
        intervalDropped = 0
        intervalDroppedReasons.removeAll(keepingCapacity: true)
        return rate
    }

    func totals() -> Totals {
        lock.lock()
        defer { lock.unlock() }
        return Totals(
            delivered: totalDelivered,
            dropped: totalDropped,
            droppedReasons: totalDroppedReasons
        )
    }
}

private struct ConfiguredDualCaptureAudioRoute {
    let descriptor: DualCaptureAudioRouteDescriptor
    let port: AVCaptureInput.Port
    let output: AVCaptureAudioDataOutput
    let queue: DispatchQueue
}

/// Public-API front/rear capture service. It is intentionally separate from
/// CameraCaptureService so single-camera mode keeps its existing graph and
/// lifecycle. The UI can opt into this service only after checking the report.
typealias MultiCamOperationCheckpoint = @Sendable () async throws -> Void

actor MultiCamCaptureService {
    nonisolated let session: AVCaptureMultiCamSession
    nonisolated let frontSensorDriver = CameraSensorDriver(bufferLimit: 1)
    nonisolated let backSensorDriver = CameraSensorDriver(bufferLimit: 1)

    private let frontOutput = AVCaptureVideoDataOutput()
    private let backOutput = AVCaptureVideoDataOutput()
    private let frontQueue = DispatchQueue(label: "com.taption.shotguide.multicam.front")
    private let backQueue = DispatchQueue(label: "com.taption.shotguide.multicam.back")
    private var frontInput: AVCaptureDeviceInput?
    private var backInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var audioRoutes: [ConfiguredDualCaptureAudioRoute] = []
    private var frontAudioRouteID: String?
    private var backAudioRouteID: String?
    private var audioWaveformMeter: AudioWaveformMeter?
    private var delegates: [NSObject] = []
    private var recorder: DualCaptureRecordingCoordinator?
    private var configured = false
    private var isRecording = false
    private var requestedVideoConfiguration = DualCaptureVideoConfiguration.default1080p30
    private var appliedVideoConfiguration: DualCaptureAppliedVideoConfiguration?
    private var formatPlanCache = MultiCamFormatPlanCache()
    private var lastFormatPlanCacheHit = false
    private var requestedFrontDeviceID: String?
    private var requestedBackDeviceID: String?
    private var recordingRotationAngle: CGFloat = 90
    private var physicalOrientation = CameraPhysicalOrientation.portrait
    private var usesHorizonLevelRotation = true
    private var sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    private var frontRotationOverride: Double?
    private var backRotationOverride: Double?
    private var orientationEpoch: UInt64 = 0
    private let sensorOrientationRegistry = SensorOrientationRegistry()
    private var receivedMemoryWarning = false
    private let resourceGovernor = DeviceHealthPolicy()
    private let formatRecoveryPolicy = DualCaptureFormatRecoveryPolicy()
    private let frameTelemetry = DualCaptureFrameTelemetry()

    init() {
        session = AVCaptureMultiCamSession()
        // These outputs feed the movie writers, not just the display.
        for output in [frontOutput, backOutput] {
            output.automaticallyConfiguresOutputBufferDimensions = false
            output.deliversPreviewSizedOutputBuffers = false
        }
    }

    func attachPreviewConnections(
        frontLayer: AVCaptureVideoPreviewLayer,
        backLayer: AVCaptureVideoPreviewLayer
    ) -> [AVCaptureConnection] {
        guard !Task.isCancelled, configured, session.isRunning else { return [] }
        var addedConnections: [AVCaptureConnection] = []
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for layer in [frontLayer, backLayer] {
            if let connection = layer.connection,
               session.connections.contains(where: { $0 === connection }) {
                session.removeConnection(connection)
            }
            layer.setSessionWithNoConnection(session)
        }
        for (layer, input) in [(frontLayer, frontInput), (backLayer, backInput)] {
            guard let input,
                  let port = input.ports.first(where: { $0.mediaType == .video }) else { continue }
            let connection = AVCaptureConnection(inputPort: port, videoPreviewLayer: layer)
            guard session.canAddConnection(connection) else { continue }
            session.addConnection(connection)
            addedConnections.append(connection)
        }
        return addedConnections
    }

    /// Logical slots are independent from AVCaptureDevice.Position. This
    /// keeps preview attachment correct for rear/rear and shared-input pairs.
    func configuredDeviceIDs() -> (front: String?, back: String?) {
        (frontInput?.device.uniqueID, backInput?.device.uniqueID)
    }

    func detachPreviewConnections(
        frontLayer: AVCaptureVideoPreviewLayer,
        backLayer: AVCaptureVideoPreviewLayer
    ) {
        detachPreviewConnections([frontLayer.connection, backLayer.connection].compactMap { $0 })
        frontLayer.session = nil
        backLayer.session = nil
    }

    func detachPreviewConnections(_ connections: [AVCaptureConnection]) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for connection in connections {
            let layer = connection.videoPreviewLayer
            if session.connections.contains(where: { $0 === connection }) {
                session.removeConnection(connection)
            }
            if layer?.connection == nil { layer?.session = nil }
        }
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
        let frontVideoCapability = front.map(Self.streamCapability)
        let backVideoCapability = back.map(Self.streamCapability)
        let canAddOutputs = (front != nil && back != nil)
            && (configured || (session.canAddOutput(frontOutput) && session.canAddOutput(backOutput)))
        let base: DualCaptureCapabilityReport
        if !discovery.isSupportedPair {
            base = .unavailable("선택한 MultiCam 센서 조합은 동시에 사용할 수 없습니다.")
        } else {
            base = DualCaptureSupportPolicy.evaluate(
                isMultiCamSupported: AVCaptureMultiCamSession.isMultiCamSupported,
                hasFrontCamera: front != nil,
                hasBackCamera: back != nil,
                canAddIndependentOutputs: canAddOutputs,
                supportsAudio: CameraHardwareDiscovery.defaultAudioDevice() != nil,
                hardwareCost: configured ? session.hardwareCost : nil,
                systemPressureCost: configured ? session.systemPressureCost : nil
            )
        }
        let report = base.isSupported ? DualCaptureCapabilityReport(
            isSupported: true,
            frontCameraID: front?.uniqueID,
            backCameraID: back?.uniqueID,
            frontCameraName: front?.localizedName,
            backCameraName: back?.localizedName,
            supportsAudio: base.supportsAudio,
            supportsIndependentVideoOutputs: true,
            hardwareCost: session.hardwareCost,
            systemPressureCost: session.systemPressureCost,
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
            "hardware_cost": configured ? String(session.hardwareCost) : "not_configured",
            "system_pressure_cost": configured ? String(session.systemPressureCost) : "not_configured"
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
        checkpoint: MultiCamOperationCheckpoint = { try Task.checkCancellation() }
    ) async throws -> DualCaptureCapabilityReport {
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
        guard !isRecording else { throw CaptureError.alreadyRecording }
        let resumesExistingPreview = session.isRunning
        defer {
            // A failed/cancelled warm update must not strand the existing graph.
            // stop() clears configured when the lifecycle actually ends.
            if resumesExistingPreview, configured, !session.isRunning { session.startRunning() }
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
            CameraDiagnostics.shared.record(error: error, event: "multicam_configuration_failed")
            throw error
        }
        let report = capabilityReport()
        guard report.isSupported else {
            throw CaptureError.unsupported(report.reason ?? "멀티캠 비용 한도를 초과했습니다.")
        }
        try await checkpoint()
        if !session.isRunning { session.startRunning() }
        try await checkpoint()
        guard session.isRunning else {
            let error = CaptureError.configurationFailed(
                "MultiCam 세션이 시작되지 않았습니다. 하드웨어 비용 \(session.hardwareCost), 시스템 압력 \(session.systemPressureCost)."
            )
            CameraDiagnostics.shared.record(error: error, event: "multicam_session_start_failed", fields: [
                "hardware_cost": String(session.hardwareCost),
                "system_pressure_cost": String(session.systemPressureCost)
            ])
            throw error
        }
        CameraDiagnostics.shared.record("multicam_session_started", fields: [
            "front_camera": frontInput.map { Self.deviceSummary($0.device) } ?? "none",
            "back_camera": backInput.map { Self.deviceSummary($0.device) } ?? "none",
            "audio_enabled": String(!audioRoutes.isEmpty),
            "audio_routes": audioRoutes.map { "\($0.descriptor.routeID):\($0.descriptor.role.rawValue)" }
                .joined(separator: ","),
            "processing_mode": requestedVideoConfiguration.processingMode.rawValue,
            "hardware_cost": String(session.hardwareCost),
            "system_pressure_cost": String(session.systemPressureCost),
            "format_plan_cache_hit": String(lastFormatPlanCacheHit),
            "startup_milliseconds": String(
                format: "%.3f",
                max(0, ProcessInfo.processInfo.systemUptime - startupBeganAt) * 1_000
            )
        ])
        try await checkpoint()
        return report
    }

    func supportedVideoOptions() -> [DualCaptureVideoOption] {
        let discovery = discoverCameraPair(
            preferredFrontDeviceID: requestedFrontDeviceID,
            preferredBackDeviceID: requestedBackDeviceID
        )
        guard let front = frontInput?.device ?? discovery.front,
              let back = backInput?.device ?? discovery.back else { return [] }
        let options = Self.commonVideoOptions(front: front, back: back)
        CameraDiagnostics.shared.record("multicam_video_options_enumerated", fields: [
            "option_count": String(options.count),
            "configuration_scan_count": "0"
        ])
        return options
    }

    func supportedVideoOptions(for side: DualCaptureCameraSide) -> [DualCaptureVideoOption] {
        let discovery = discoverCameraPair(
            preferredFrontDeviceID: requestedFrontDeviceID,
            preferredBackDeviceID: requestedBackDeviceID
        )
        let device = side == .front
            ? (frontInput?.device ?? discovery.front)
            : (backInput?.device ?? discovery.back)
        guard let device else { return [] }
        return Self.streamVideoOptions(device: device)
    }

    func supportedBackCameraIDs() -> [String] {
        discoverCameraPair().supportedBackCameraIDs
    }

    func currentVideoConfiguration() -> DualCaptureAppliedVideoConfiguration? {
        appliedVideoConfiguration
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
            memoryWarning: receivedMemoryWarning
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
        guard !isRecording else { return }
        let recoveredDecision = resourceDecision()
        let stillResourceLimited = appliedVideoConfiguration?.fallbackReasons.contains {
            $0.hasPrefix("resource_")
        } ?? false
        guard formatRecoveryPolicy.shouldRestoreRequestedFormat(
            performancePolicy: requestedVideoConfiguration.performancePolicy,
            wasResourceLimited: stillResourceLimited,
            tier: recoveredDecision.tier,
            isRecording: false,
            memoryWarning: receivedMemoryWarning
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
        usesHorizonLevelRotation: Bool = true,
        sensorRotationOverrides: [MultiCameraRole: Double] = [:],
        frontRotationOverride: Double? = nil,
        backRotationOverride: Double? = nil
    ) {
        guard !isRecording, [0, 90, 180, 270].contains(angle) else { return }
        recordingRotationAngle = angle
        self.physicalOrientation = physicalOrientation
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.sensorRotationOverrides = sensorRotationOverrides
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

    func stop() async throws {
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
        if session.isRunning { session.stopRunning() }
        receivedMemoryWarning = false
        CameraDiagnostics.shared.record("multicam_session_stopped")
        if let recordingError { throw recordingError }
    }

    func reset() async throws {
        var stopError: Error?
        do {
            try await stop()
        } catch {
            stopError = error
        }
        frontOutput.setSampleBufferDelegate(nil, queue: nil)
        backOutput.setSampleBufferDelegate(nil, queue: nil)
        audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
        session.beginConfiguration()
        for connection in session.connections {
            session.removeConnection(connection)
        }
        session.outputs.forEach(session.removeOutput)
        session.inputs.forEach(session.removeInput)
        session.commitConfiguration()

        frontInput = nil
        backInput = nil
        audioInput = nil
        audioRoutes.removeAll(keepingCapacity: false)
        frontAudioRouteID = nil
        backAudioRouteID = nil
        delegates.removeAll(keepingCapacity: false)
        recorder = nil
        appliedVideoConfiguration = nil
        requestedFrontDeviceID = nil
        requestedBackDeviceID = nil
        frontRotationOverride = nil
        backRotationOverride = nil
        configured = false
        frontSensorDriver.setOrientationResolution(nil)
        backSensorDriver.setOrientationResolution(nil)
        frontSensorDriver.discardBufferedFrames()
        backSensorDriver.discardBufferedFrames()
        CameraDiagnostics.shared.record("multicam_graph_reset")
        if let stopError { throw stopError }
    }

    private func resourceDecision() -> ResourceDecision {
        resourceGovernor.decide(snapshot: ResourceSnapshot(
            activeProcessorCount: ProcessInfo.processInfo.activeProcessorCount,
            thermalState: Self.resourceThermalState(ProcessInfo.processInfo.thermalState),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            hardwareCost: configured ? session.hardwareCost : nil,
            systemPressureCost: configured ? session.systemPressureCost : nil,
            droppedFrameRate: frameTelemetry.intervalDroppedFrameRateAndReset(),
            encoderBackPressure: recorder?.backPressureRate() ?? 0,
            memoryWarning: receivedMemoryWarning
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
        if configuration.performancePolicy == .manual {
            return configuration
        }
        let resolution: CaptureVideoResolution
        let frameRate: Double
        let quality: VideoEncodingQualityFloor
        switch decision.tier {
        case .maximum:
            return configuration
        case .enhanced:
            resolution = configuration.resolution
            frameRate = configuration.performancePolicy == .resolutionAndFrameRatePriority
                ? configuration.frameRate
                : min(configuration.frameRate, 30)
            quality = configuration.performancePolicy == .qualityPriority
                ? .high
                : Self.lowerQuality(configuration.encodingQuality, ceiling: .balanced)
        case .balanced:
            resolution = configuration.performancePolicy == .resolutionAndFrameRatePriority
                ? configuration.resolution
                : (configuration.resolution == .uhd4K ? .hd1080 : configuration.resolution)
            frameRate = configuration.performancePolicy == .resolutionAndFrameRatePriority
                ? configuration.frameRate
                : min(configuration.frameRate, 30)
            quality = configuration.performancePolicy == .qualityPriority ? .high : .economy
        case .survival:
            resolution = configuration.performancePolicy == .resolutionAndFrameRatePriority
                ? configuration.resolution
                : .hd720
            frameRate = configuration.performancePolicy == .resolutionAndFrameRatePriority
                ? configuration.frameRate
                : min(configuration.frameRate, 30)
            quality = configuration.performancePolicy == .qualityPriority ? .high : .economy
        }
        let preserveFormat = configuration.performancePolicy == .resolutionAndFrameRatePriority
        let frontResolution = Self.constrainedResolution(
            configuration.resolution(for: .front),
            tier: decision.tier,
            preserveFormat: preserveFormat
        )
        let backResolution = Self.constrainedResolution(
            configuration.resolution(for: .back),
            tier: decision.tier,
            preserveFormat: preserveFormat
        )
        let frontFrameRate = preserveFormat
            ? configuration.frameRate(for: .front)
            : min(configuration.frameRate(for: .front), 30)
        let backFrameRate = preserveFormat
            ? configuration.frameRate(for: .back)
            : min(configuration.frameRate(for: .back), 30)
        return DualCaptureVideoConfiguration(
            resolution: resolution,
            frameRate: frameRate,
            frontResolution: frontResolution,
            frontFrameRate: frontFrameRate,
            backResolution: backResolution,
            backFrameRate: backFrameRate,
            codec: configuration.codec == .proRes422 ? .hevc : configuration.codec,
            hdrEnabled: configuration.hdrEnabled,
            performancePolicy: configuration.performancePolicy,
            encodingQuality: quality,
            encoderTopology: configuration.encoderTopology,
            processingMode: configuration.processingMode,
            mainPane: configuration.mainPane
        )
    }

    private static func constrainedResolution(
        _ resolution: CaptureVideoResolution,
        tier: CaptureResourceTier,
        preserveFormat: Bool
    ) -> CaptureVideoResolution {
        guard !preserveFormat else { return resolution }
        switch tier {
        case .maximum, .enhanced:
            return resolution
        case .balanced:
            return resolution == .uhd4K ? .hd1080 : resolution
        case .survival:
            return .hd720
        }
    }

    private static func lowerQuality(
        _ requested: VideoEncodingQualityFloor,
        ceiling: VideoEncodingQualityFloor
    ) -> VideoEncodingQualityFloor {
        let rank: [VideoEncodingQualityFloor: Int] = [.economy: 0, .balanced: 1, .high: 2]
        return rank[requested, default: 0] <= rank[ceiling, default: 0] ? requested : ceiling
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

    func startRecording(
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        previewFrameDelivery: Bool = true,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        savePerRouteWAV: Bool = false
    ) throws -> (frontVideoURL: URL, backVideoURL: URL, audioURL: URL?) {
        guard configured, session.isRunning else { throw CaptureError.notConfigured }
        guard !isRecording, recorder == nil else { throw CaptureError.alreadyRecording }
        guard let appliedVideoConfiguration else { throw CaptureError.notConfigured }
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
        let recordingConfiguration = appliedVideoConfiguration.captureContract(
            assignedAudioRouteIDs: audioStoragePlan.assignedRouteIDs,
            finalMixRouteIDs: audioStoragePlan.finalMixRouteIDs,
            savesPerRouteWAV: savePerRouteWAV,
            storagePolicy: storagePolicy
        )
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
            frontVideoRotationAngle: CGFloat(
                frontSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
                    ?? Double(recordingRotationAngle)
            ),
            backVideoRotationAngle: CGFloat(
                backSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
                    ?? Double(recordingRotationAngle)
            ),
            metadataSnapshot: metadataSnapshot,
            frontMetadataFields: publicCameraMetadataFields(for: frontInput?.device),
            backMetadataFields: publicCameraMetadataFields(for: backInput?.device),
            recordingConfiguration: recordingConfiguration,
            storageBudget: currentStorageBudget(),
            synchronizationClock: session.synchronizationClock
        )
        self.recorder = recorder
        frameTelemetry.reset()
        let frontDelegate = DualCaptureSampleBufferDelegate(
            side: .front,
            recorder: recorder,
            frameTelemetry: frameTelemetry,
            previewDriver: frontSensorDriver
        )
        let backDelegate = DualCaptureSampleBufferDelegate(
            side: .back,
            recorder: recorder,
            frameTelemetry: frameTelemetry,
            previewDriver: backSensorDriver
        )
        let audioDelegates = audioRoutes.map { route in
            DualCaptureSampleBufferDelegate(
                side: nil,
                audioRouteID: route.descriptor.routeID,
                recorder: recorder,
                audioWaveformMeter: audioWaveformMeter,
                audioWaveformRouteID: waveformRouteID(for: route.descriptor),
                audioWaveformLabel: waveformLabel(for: route.descriptor),
                audioWaveformIsShared: waveformIsShared(route.descriptor)
            )
        }
        delegates = [frontDelegate, backDelegate].map { $0 as NSObject }
            + audioDelegates.map { $0 as NSObject }
        frontOutput.alwaysDiscardsLateVideoFrames = false
        backOutput.alwaysDiscardsLateVideoFrames = false
        frontOutput.setSampleBufferDelegate(frontDelegate, queue: frontQueue)
        backOutput.setSampleBufferDelegate(backDelegate, queue: backQueue)
        for (route, delegate) in zip(audioRoutes, audioDelegates) {
            route.output.setSampleBufferDelegate(delegate, queue: route.queue)
        }
        isRecording = true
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
            "video_sink": "direct_append",
            "preview_frame_delivery": String(previewFrameDelivery),
            "rotation_angle": String(describing: recordingRotationAngle)
        ]
        CameraDiagnostics.shared.record("multicam_recording_started", fields: startedFields)
        let exportedAudioURL = savePerRouteWAV
            ? stemURLs.values.sorted { $0.lastPathComponent < $1.lastPathComponent }.first
            : nil
        return (frontURL, backURL, exportedAudioURL)
    }

    func stopRecording(validateReadback: Bool = false) async throws -> DualCaptureTake {
        guard isRecording, let recorder else { throw CaptureError.notRecording }
        isRecording = false
        recorder.stopAcceptingSamples()
        frontOutput.setSampleBufferDelegate(frontSensorDriver, queue: frontQueue)
        backOutput.setSampleBufferDelegate(backSensorDriver, queue: backQueue)
        frontOutput.alwaysDiscardsLateVideoFrames = true
        backOutput.alwaysDiscardsLateVideoFrames = true
        audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
        frontQueue.sync {}
        backQueue.sync {}
        audioRoutes.forEach { $0.queue.sync {} }
        defer {
            self.recorder = nil
            installAudioWaveformDelegates()
        }
        let frameTotals = frameTelemetry.totals()
        let stagingAudioFilesByRouteID = recorder.stagingAudioFilesByRouteID()
        let manifest = try await recorder.finish()
        let takeDirectory = manifest.frontVideoURL.deletingLastPathComponent()
        do {
            let manifestData = try CameraPrivacySanitizer.sanitizedJSONData(manifest)
            try manifestData.write(
                to: takeDirectory.appendingPathComponent("sync.json"),
                options: .atomic
            )
            let durableTake = DualCaptureTake(
                frontVideoURL: manifest.frontVideoURL,
                backVideoURL: manifest.backVideoURL,
                audioURL: manifest.audioURL,
                audioStemURLs: manifest.audioStems.compactMap(\.fileURL),
                stagingAudioFilesByRouteID: stagingAudioFilesByRouteID,
                manifest: manifest,
                readback: nil
            )
            guard validateReadback else {
                CameraDiagnostics.shared.record("multicam_recording_readback_deferred", fields: [
                    "delivered_frames": String(frameTotals.delivered),
                    "dropped_frames": String(frameTotals.dropped),
                    "reason": "durable_save_priority"
                ])
                return durableTake
            }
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
                    label: "\(stem.role.rawValue) 마이크 WAV"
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
                readback: takeReadback
            )
        } catch {
            CameraDiagnostics.shared.record("multicam_failed_staging_preserved", fields: [
                "exists_after": String(FileManager.default.fileExists(atPath: takeDirectory.path)),
                "reason": "readback_or_manifest"
            ])
            throw error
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
            let audioStartSeconds = readback.firstAudioPresentationSeconds
            let videoStartSeconds = readback.video.minimumPresentationSeconds
            let audioVideoStartSkewMilliseconds = audioStartSeconds.map {
                abs($0 - videoStartSeconds) * 1_000
            }
            let presentationBounds = CGRect(origin: .zero, size: values.0)
                .applying(values.1)
                .standardized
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
                "encoded_width": String(Int(values.0.width.rounded())),
                "encoded_height": String(Int(values.0.height.rounded())),
                "presentation_width": String(Int(presentationBounds.width.rounded())),
                "presentation_height": String(Int(presentationBounds.height.rounded())),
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
                encodedWidth: Int(values.0.width.rounded()),
                encodedHeight: Int(values.0.height.rounded()),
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
            CameraDiagnostics.shared.record(
                error: error,
                event: "multicam_recording_track_readback_failed",
                fields: fields
            )
            throw error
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
            throw CaptureError.unsupported(
                "선택한 MultiCam 센서 조합을 찾지 못했습니다."
            )
        }
        guard discovery.isSupportedPair else {
            throw CaptureError.unsupported("선택한 MultiCam 센서 조합은 동시에 사용할 수 없습니다.")
        }
        try ensureMultiCamFormat(on: front)
        if front !== back { try ensureMultiCamFormat(on: back) }
        let frontInput = try AVCaptureDeviceInput(device: front)
        let backInput = front === back ? frontInput : try AVCaptureDeviceInput(device: back)
        session.beginConfiguration()
        var succeeded = false
        defer {
            if !succeeded {
                for route in audioRoutes where session.outputs.contains(where: { $0 === route.output }) {
                    session.removeOutput(route.output)
                }
                if session.outputs.contains(where: { $0 === frontOutput }) { session.removeOutput(frontOutput) }
                if session.outputs.contains(where: { $0 === backOutput }) { session.removeOutput(backOutput) }
                if session.inputs.contains(where: { $0 === frontInput }) { session.removeInput(frontInput) }
                if front !== back,
                   session.inputs.contains(where: { $0 === backInput }) { session.removeInput(backInput) }
                if let audioInput, session.inputs.contains(where: { $0 === audioInput }) {
                    session.removeInput(audioInput)
                }
                self.audioInput = nil
                self.audioRoutes.removeAll()
                self.frontAudioRouteID = nil
                self.backAudioRouteID = nil
            }
            session.commitConfiguration()
        }

        let canAddFrontInput = session.canAddInput(frontInput)
        let canAddBackInput = front === back || session.canAddInput(backInput)
        let canAddFrontOutput = session.canAddOutput(frontOutput)
        let canAddBackOutput = session.canAddOutput(backOutput)
        CameraDiagnostics.shared.record("multicam_graph_preflight", fields: [
            "front_device": Self.deviceSummary(front),
            "back_device": Self.deviceSummary(back),
            "can_add_front_input": String(canAddFrontInput),
            "can_add_back_input": String(canAddBackInput),
            "can_add_front_output": String(canAddFrontOutput),
            "can_add_back_output": String(canAddBackOutput)
        ])
        guard canAddFrontInput, canAddBackInput, canAddFrontOutput, canAddBackOutput else {
            throw CaptureError.unsupported("전면·후면 멀티캠 그래프를 구성할 수 없습니다.")
        }
        session.addInputWithNoConnections(frontInput)
        if front !== back { session.addInputWithNoConnections(backInput) }
        session.addOutputWithNoConnections(frontOutput)
        session.addOutputWithNoConnections(backOutput)
        try addVideoConnection(input: frontInput, output: frontOutput)
        try addVideoConnection(input: backInput, output: backOutput)

        if CameraHardwareDiscovery.authorizationState(for: .audio) == .authorized,
           let audioInput = CameraHardwareDiscovery.makeDefaultAudioInput(),
           session.canAddInput(audioInput) {
            session.addInputWithNoConnections(audioInput)
            let configuredRoutes = configureAudioRoutes(for: audioInput)
            if configuredRoutes.isEmpty {
                session.removeInput(audioInput)
                CameraDiagnostics.shared.record("multicam_audio_graph_skipped", fields: [
                    "reason": "no_connectable_public_audio_ports"
                ])
            } else {
                self.audioInput = audioInput
                self.audioRoutes = configuredRoutes
            }
        }
        self.frontInput = frontInput
        self.backInput = backInput
        refreshSensorOrientationResolutions()
        frontOutput.alwaysDiscardsLateVideoFrames = true
        backOutput.alwaysDiscardsLateVideoFrames = true
        frontOutput.setSampleBufferDelegate(frontSensorDriver, queue: frontQueue)
        backOutput.setSampleBufferDelegate(backSensorDriver, queue: backQueue)
        configured = true
        succeeded = true
        installAudioWaveformDelegates()
        CameraDiagnostics.shared.record("multicam_graph_configured", fields: [
            "front_device": Self.deviceSummary(front),
            "back_device": Self.deviceSummary(back),
            "audio_enabled": String(!audioRoutes.isEmpty),
            "front_audio_route": frontAudioRouteID ?? "none",
            "back_audio_route": backAudioRouteID ?? "none",
            "unused_audio_routes": audioRoutes
                .filter { $0.descriptor.role == .unused }
                .map(\.descriptor.routeID)
                .joined(separator: ","),
            "hardware_cost": String(session.hardwareCost),
            "system_pressure_cost": String(session.systemPressureCost)
        ])
    }

    private func configureAudioRoutes(
        for input: AVCaptureDeviceInput
    ) -> [ConfiguredDualCaptureAudioRoute] {
        struct Candidate {
            let id: String
            let position: AVCaptureDevice.Position
            let port: AVCaptureInput.Port
        }
        struct Connected {
            let candidate: Candidate
            let output: AVCaptureAudioDataOutput
            let queue: DispatchQueue
        }

        let requestedPositions: [AVCaptureDevice.Position] = [.front, .back, .unspecified]
        var candidates: [Candidate] = []
        var seenPorts = Set<ObjectIdentifier>()
        for position in requestedPositions {
            let ports = input.ports(
                for: .audio,
                sourceDeviceType: .microphone,
                sourceDevicePosition: position
            )
            for (index, port) in ports.enumerated() where seenPorts.insert(ObjectIdentifier(port)).inserted {
                let positionName = Self.positionName(port.sourceDevicePosition)
                candidates.append(Candidate(
                    id: "\(positionName)-\(index)",
                    position: port.sourceDevicePosition,
                    port: port
                ))
            }
        }
        for (index, port) in input.ports.filter({ $0.mediaType == .audio }).enumerated()
            where seenPorts.insert(ObjectIdentifier(port)).inserted {
            candidates.append(Candidate(
                id: "aggregate-\(index)",
                position: port.sourceDevicePosition,
                port: port
            ))
        }

        var connected: [Connected] = []
        for candidate in candidates {
            let output = AVCaptureAudioDataOutput()
            guard session.canAddOutput(output) else { continue }
            session.addOutputWithNoConnections(output)
            let connection = AVCaptureConnection(inputPorts: [candidate.port], output: output)
            guard session.canAddConnection(connection) else {
                session.removeOutput(output)
                continue
            }
            session.addConnection(connection)
            connected.append(Connected(
                candidate: candidate,
                output: output,
                queue: DispatchQueue(label: "com.taption.shotguide.multicam.audio.\(candidate.id)")
            ))
        }

        let routingPorts = connected.map { connected in
            let channels = connected.candidate.port.formatDescription.flatMap {
                CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame
            } ?? 1
            let packagePosition: CameraCore.CameraPosition?
            switch connected.candidate.position {
            case .front: packagePosition = .front
            case .back: packagePosition = .back
            default: packagePosition = nil
            }
            return DualCameraEngine.AudioInputPort(
                id: connected.candidate.id,
                label: Self.positionName(connected.candidate.position),
                position: packagePosition,
                channelCount: Int(channels)
            )
        }
        let planned = AudioRoutingPlanner().plan(ports: routingPorts)
        let omniRouteID = connected.first { $0.candidate.position == .unspecified }?.candidate.id
        frontAudioRouteID = planned.frontPortID ?? omniRouteID ?? planned.backPortID
        backAudioRouteID = planned.backPortID ?? omniRouteID ?? planned.frontPortID

        let usedRouteIDs = Set([frontAudioRouteID, backAudioRouteID].compactMap { $0 })
        var routes = connected.map { connected in
            let role: DualCaptureAudioRole
            if connected.candidate.id == frontAudioRouteID,
               connected.candidate.id == backAudioRouteID {
                role = .aggregate
            } else if connected.candidate.id == frontAudioRouteID {
                role = .frontCamera
            } else if connected.candidate.id == backAudioRouteID {
                role = .backCamera
            } else {
                role = .unused
            }
            return ConfiguredDualCaptureAudioRoute(
                descriptor: DualCaptureAudioRouteDescriptor(
                    routeID: connected.candidate.id,
                    role: role,
                    sourcePosition: Self.positionName(connected.candidate.position)
                ),
                port: connected.candidate.port,
                output: connected.output,
                queue: connected.queue
            )
        }

        if session.hardwareCost > 1 {
            let expendable = routes.filter { !usedRouteIDs.contains($0.descriptor.routeID) }
            for route in expendable {
                if session.outputs.contains(where: { $0 === route.output }) {
                    session.removeOutput(route.output)
                }
            }
            routes.removeAll { route in expendable.contains(where: { $0.output === route.output }) }
            CameraDiagnostics.shared.record("multicam_unused_audio_removed_for_cost", fields: [
                "removed_routes": expendable.map(\.descriptor.routeID).joined(separator: ","),
                "hardware_cost": String(session.hardwareCost)
            ])
        }

        CameraDiagnostics.shared.record("multicam_audio_routes_configured", fields: [
            "device": input.device.localizedName,
            "candidate_count": String(candidates.count),
            "connected_count": String(routes.count),
            "front_route": frontAudioRouteID ?? "none",
            "back_route": backAudioRouteID ?? "none",
            "routes": routes.map {
                "\($0.descriptor.routeID)|\($0.descriptor.sourcePosition)|\($0.descriptor.role.rawValue)"
            }.joined(separator: ";"),
            "planner_reason": planned.reason ?? "none"
        ])
        return routes
    }

    private func installAudioWaveformDelegates() {
        guard let audioWaveformMeter, !audioRoutes.isEmpty else {
            audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
            delegates.removeAll()
            return
        }
        let audioDelegates = audioRoutes.map { route in
            DualCaptureSampleBufferDelegate(
                side: nil,
                audioRouteID: route.descriptor.routeID,
                audioWaveformMeter: audioWaveformMeter,
                audioWaveformRouteID: waveformRouteID(for: route.descriptor),
                audioWaveformLabel: waveformLabel(for: route.descriptor),
                audioWaveformIsShared: waveformIsShared(route.descriptor)
            )
        }
        delegates = audioDelegates.map { $0 as NSObject }
        for (route, delegate) in zip(audioRoutes, audioDelegates) {
            route.output.setSampleBufferDelegate(delegate, queue: route.queue)
        }
    }

    private func waveformRouteID(for descriptor: DualCaptureAudioRouteDescriptor) -> String {
        "multicam.\(descriptor.role.rawValue).\(descriptor.routeID)"
    }

    private func waveformLabel(for descriptor: DualCaptureAudioRouteDescriptor) -> String {
        switch descriptor.role {
        case .frontCamera: "Front"
        case .backCamera: "Rear"
        case .aggregate: "Shared"
        case .unused: "Unused"
        }
    }

    private func waveformIsShared(_ descriptor: DualCaptureAudioRouteDescriptor) -> Bool {
        descriptor.role == .aggregate
            || (frontAudioRouteID == descriptor.routeID && backAudioRouteID == descriptor.routeID)
    }

    private func addVideoConnection(input: AVCaptureDeviceInput, output: AVCaptureVideoDataOutput) throws {
        guard let port = input.ports.first(where: { $0.mediaType == .video }) else {
            throw CaptureError.unsupported("비디오 입력 포트를 찾을 수 없습니다.")
        }
        let connection = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(connection) else {
            throw CaptureError.unsupported("멀티캠 비디오 연결을 구성할 수 없습니다.")
        }
        session.addConnection(connection)
        CameraDiagnostics.shared.record("multicam_video_connection_added", fields: [
            "device": Self.deviceSummary(input.device),
            "port_count": String(input.ports.count)
        ])
    }

    private func refreshSensorOrientationResolutions() {
        orientationEpoch &+= 1
        if let device = frontInput?.device {
            let role = sensorRole(for: device)
            let isPhysicallyFront = device.position == .front
            let sensor = sensorOrientationRegistry.snapshot(
                device: device,
                role: role,
                orientationEpoch: orientationEpoch,
                supportsMirroring: isPhysicallyFront,
                mirrorsByDefault: isPhysicallyFront
            )
            frontSensorDriver.setPreviewOrientationTarget(CameraOrientationResolution(
                sensor: sensor,
                canvas: .followDevice,
                mirror: isPhysicallyFront,
                physicalOrientation: physicalOrientation,
                previewRotationDegrees: frontRotationOverride
                    ?? sensorRotationOverrides[role]
                    ?? (usesHorizonLevelRotation
                        ? sensor.captureAngle
                        : Double(recordingRotationAngle)),
                captureRotationDegrees: frontRotationOverride
                    ?? sensorRotationOverrides[role]
                    ?? (usesHorizonLevelRotation
                        ? sensor.captureAngle
                        : Double(recordingRotationAngle)),
                orientationEpoch: orientationEpoch
            ))
        }
        if let device = backInput?.device {
            let role = sensorRole(for: device)
            let isPhysicallyFront = device.position == .front
            let sensor = sensorOrientationRegistry.snapshot(
                device: device,
                role: role,
                orientationEpoch: orientationEpoch,
                supportsMirroring: isPhysicallyFront,
                mirrorsByDefault: isPhysicallyFront
            )
            backSensorDriver.setPreviewOrientationTarget(CameraOrientationResolution(
                sensor: sensor,
                canvas: .followDevice,
                mirror: isPhysicallyFront,
                physicalOrientation: physicalOrientation,
                previewRotationDegrees: backRotationOverride
                    ?? sensorRotationOverrides[role]
                    ?? (usesHorizonLevelRotation
                        ? sensor.captureAngle
                        : Double(recordingRotationAngle)),
                captureRotationDegrees: backRotationOverride
                    ?? sensorRotationOverrides[role]
                    ?? (usesHorizonLevelRotation
                        ? sensor.captureAngle
                        : Double(recordingRotationAngle)),
                orientationEpoch: orientationEpoch
            ))
        }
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
        let defaultSelection = DualCaptureDevicePairSelector.select(
            from: descriptors,
            preferredBackID: preferredBackDeviceID
        )
        let devicesByID = Dictionary(uniqueKeysWithValues: discovery.devices.map { ($0.uniqueID, $0) })
        let selectedIDs: (front: String, back: String)? = {
            if let preferredFrontDeviceID,
               let preferredBackDeviceID,
               devicesByID[preferredFrontDeviceID] != nil,
               devicesByID[preferredBackDeviceID] != nil {
                return (preferredFrontDeviceID, preferredBackDeviceID)
            }
            if let preferredFrontDeviceID,
               let set = supportedSets.first(where: { set in
                   set.contains { $0.uniqueID == preferredFrontDeviceID }
               }),
               let back = set.first(where: {
                   $0.position == .back
                       && (preferredBackDeviceID == nil || $0.uniqueID == preferredBackDeviceID)
               }) {
                return (preferredFrontDeviceID, back.uniqueID)
            }
            if let preferredBackDeviceID,
               let set = supportedSets.first(where: { set in
                   set.contains { $0.uniqueID == preferredBackDeviceID }
               }),
               let front = set.first(where: {
                   $0.position == .front
                       && (preferredFrontDeviceID == nil || $0.uniqueID == preferredFrontDeviceID)
               }) {
                return (front.uniqueID, preferredBackDeviceID)
            }
            guard let defaultSelection else { return nil }
            return (defaultSelection.frontID, defaultSelection.backID)
        }()
        let isSupportedPair: Bool = {
            guard let selectedIDs,
                  let front = devicesByID[selectedIDs.front],
                  let back = devicesByID[selectedIDs.back] else { return false }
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
            front: selectedIDs.flatMap { devicesByID[$0.front] },
            back: selectedIDs.flatMap { devicesByID[$0.back] },
            isSupportedPair: isSupportedPair,
            supportedBackCameraIDs: supportedBackCameraIDs,
            deviceSummary: discovery.devices.map(Self.deviceSummary).joined(separator: ";"),
            supportedSetSummary: setSummary.isEmpty ? "none" : setSummary
        )
    }

    private static func commonVideoOptions(
        front: AVCaptureDevice,
        back: AVCaptureDevice
    ) -> [DualCaptureVideoOption] {
        let frontResolutions = Set(multiCamResolutions(for: front))
        let backResolutions = Set(multiCamResolutions(for: back))
        let resolutions = CaptureVideoResolution.sortedUnique(frontResolutions.intersection(backResolutions))
        let discoveredFrameRates = (front.formats + back.formats)
            .filter(\.isMultiCamSupported)
            .flatMap { $0.videoSupportedFrameRateRanges.flatMap { [$0.minFrameRate, $0.maxFrameRate] } }
            .filter { $0.isFinite && $0 > 0 }
        let frameRates = Set([24.0, 25.0, 30.0, 60.0] + discoveredFrameRates).sorted()
        var options: [DualCaptureVideoOption] = []
        for resolution in resolutions {
            for frameRate in frameRates where
                matchingMultiCamFormat(
                    on: front,
                    width: resolution.width,
                    height: resolution.height,
                    frameRate: frameRate
                ) != nil
                    && matchingMultiCamFormat(
                        on: back,
                        width: resolution.width,
                        height: resolution.height,
                        frameRate: frameRate
                    ) != nil {
                options.append(DualCaptureVideoOption(
                    resolution: resolution,
                    frameRate: frameRate,
                    width: resolution.width,
                    height: resolution.height
                ))
            }
        }
        return options
    }

    private static func streamVideoOptions(device: AVCaptureDevice) -> [DualCaptureVideoOption] {
        let resolutions = multiCamResolutions(for: device)
        let discoveredFrameRates = device.formats
            .filter(\.isMultiCamSupported)
            .flatMap { $0.videoSupportedFrameRateRanges.flatMap { [$0.minFrameRate, $0.maxFrameRate] } }
            .filter { $0.isFinite && $0 > 0 }
        let frameRates = Set([24.0, 25.0, 30.0, 60.0] + discoveredFrameRates).sorted()
        return resolutions.flatMap { resolution in
            frameRates.compactMap { frameRate in
                guard matchingMultiCamFormat(
                    on: device,
                    width: resolution.width,
                    height: resolution.height,
                    frameRate: frameRate
                ) != nil else { return nil }
                return DualCaptureVideoOption(
                    resolution: resolution,
                    frameRate: frameRate,
                    width: resolution.width,
                    height: resolution.height
                )
            }
        }
    }

    private static func multiCamResolutions(for device: AVCaptureDevice) -> [CaptureVideoResolution] {
        CaptureVideoResolution.sortedUnique(device.formats.lazy.filter(\.isMultiCamSupported).map { format in
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return CaptureVideoResolution(width: Int(dimensions.width), height: Int(dimensions.height))
        })
    }

    private static func normalizedFrameRate(
        _ requested: Double,
        for device: AVCaptureDevice,
        resolution: CaptureVideoResolution
    ) -> Double {
        guard requested.isFinite, requested > 0 else {
            let candidates = device.formats.filter { format in
                guard format.isMultiCamSupported else { return false }
                guard resolution.isAutomatic else {
                    let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                    return max(Int(dimensions.width), Int(dimensions.height))
                            == max(resolution.width, resolution.height)
                        && min(Int(dimensions.width), Int(dimensions.height))
                            == min(resolution.width, resolution.height)
                }
                return true
            }
            let maximumPixelCount = candidates.map { format in
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return Int64(dimensions.width) * Int64(dimensions.height)
            }.max() ?? Int64(0)
            return candidates
                .filter {
                    let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                    return Int64(dimensions.width) * Int64(dimensions.height) == maximumPixelCount
                }
                .flatMap { $0.videoSupportedFrameRateRanges.map(\.maxFrameRate) }
                .filter { $0.isFinite && $0 > 0 }
                .max() ?? 30
        }
        return requested
    }

    private static func samePhysicalResolution(
        _ lhs: CaptureVideoResolution,
        _ rhs: CaptureVideoResolution
    ) -> Bool {
        lhs.isAutomatic && rhs.isAutomatic
            || (!lhs.isAutomatic && !rhs.isAutomatic
                && max(lhs.width, lhs.height) == max(rhs.width, rhs.height)
                && min(lhs.width, lhs.height) == min(rhs.width, rhs.height))
    }

    private static func clampedFrameRate(
        _ requested: Double,
        for format: AVCaptureDevice.Format
    ) -> Double {
        let ranges = format.videoSupportedFrameRateRanges
            .sorted { $0.minFrameRate < $1.minFrameRate }
        guard let first = ranges.first else { return max(1, requested) }
        if ranges.contains(where: {
            $0.minFrameRate <= requested && requested <= $0.maxFrameRate
        }) {
            return requested
        }
        if requested < first.minFrameRate { return first.minFrameRate }
        return ranges.last?.maxFrameRate ?? max(1, requested)
    }

    private static func sharedOutputResolution(
        requested: CaptureVideoResolution,
        source: CaptureVideoResolution
    ) -> CaptureVideoResolution {
        guard !requested.isAutomatic else { return source }
        let sourceLong = max(source.width, source.height)
        let sourceShort = min(source.width, source.height)
        let requestedLong = max(requested.width, requested.height)
        let requestedShort = min(requested.width, requested.height)
        guard sourceLong >= requestedLong, sourceShort >= requestedShort else {
            return source
        }
        return requested
    }

    private static func sensorVideoCapability(for device: AVCaptureDevice) -> SensorVideoCapability {
        let stream = streamCapability(for: device)
        return SensorVideoCapability(
            deviceID: stream.deviceID,
            position: stream.position == .front ? .front : .back,
            lensKind: CameraCore.CameraLensKind(
                rawValue: CameraHardwareDiscovery.sensorKind(for: device.deviceType).rawValue
            ) ?? .unknown,
            formats: stream.formats
        )
    }

    private static func streamCapability(for device: AVCaptureDevice) -> DualCaptureStreamCapability {
        let formats = device.formats.enumerated().compactMap { index, format -> SensorVideoFormat? in
            guard format.isMultiCamSupported else { return nil }
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let ranges = format.videoSupportedFrameRateRanges.map {
                SensorFrameRateRange(minimum: $0.minFrameRate, maximum: $0.maxFrameRate)
            }
            guard let minimum = ranges.map(\.minimum).min(),
                  let maximum = ranges.map(\.maximum).max(), maximum > 0 else { return nil }
            return SensorVideoFormat(
                id: formatID(for: format, index: index),
                width: Int(dimensions.width),
                height: Int(dimensions.height),
                minimumFrameRate: minimum,
                maximumFrameRate: maximum,
                supportsHDR: format.isVideoHDRSupported,
                supportsMultiCam: true,
                bitDepth: format.isVideoHDRSupported ? 10 : 8,
                frameRateRanges: ranges
            )
        }
        let activeDimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        return DualCaptureStreamCapability(
            deviceID: device.uniqueID,
            deviceName: device.localizedName,
            position: device.position == .front ? .front : .back,
            formats: formats,
            activeFormatID: device.formats.firstIndex { $0 === device.activeFormat }.map {
                formatID(for: device.activeFormat, index: $0)
            },
            activeWidth: Int(activeDimensions.width),
            activeHeight: Int(activeDimensions.height),
            activeMinimumFrameRate: frameRate(from: device.activeVideoMaxFrameDuration),
            activeMaximumFrameRate: frameRate(from: device.activeVideoMinFrameDuration)
        )
    }

    private static func formatID(for format: AVCaptureDevice.Format, index: Int) -> String {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        return "format-\(index)-\(dimensions.width)x\(dimensions.height)-\(maxFPS)"
    }

    private static func sensorGeneration(for device: AVCaptureDevice) -> UInt64 {
        var value: UInt64 = 14_695_981_039_346_656_037
        func mix(_ text: String) {
            for byte in text.utf8 {
                value ^= UInt64(byte)
                value &*= 1_099_511_628_211
            }
        }
        mix(device.uniqueID)
        for (index, format) in device.formats.enumerated() where format.isMultiCamSupported {
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let ranges = format.videoSupportedFrameRateRanges.map {
                "\($0.minFrameRate)-\($0.maxFrameRate)"
            }.joined(separator: ",")
            mix(
                "\(index)|\(dimensions.width)x\(dimensions.height)|\(ranges)|"
                    + "\(format.isVideoHDRSupported)|\(format.isVideoBinned)"
            )
        }
        return value
    }

    private static func formatPlanKey(
        front: AVCaptureDevice,
        back: AVCaptureDevice,
        configuration: DualCaptureVideoConfiguration
    ) -> MultiCamFormatPlanKey {
        MultiCamFormatPlanKey(
            frontDeviceID: front.uniqueID,
            backDeviceID: back.uniqueID,
            frontSensorGeneration: sensorGeneration(for: front),
            backSensorGeneration: sensorGeneration(for: back),
            configuration: configuration
        )
    }

    private static func format(
        on device: AVCaptureDevice,
        matching formatID: String
    ) -> AVCaptureDevice.Format? {
        device.formats.enumerated().first {
            Self.formatID(for: $0.element, index: $0.offset) == formatID
        }?.element
    }

    private static func frameRate(from duration: CMTime) -> Double? {
        guard duration.isValid, duration.isNumeric, duration.seconds > 0 else { return nil }
        let value = 1 / duration.seconds
        return value.isFinite ? value : nil
    }

    private static func matchingMultiCamFormat(
        on device: AVCaptureDevice,
        width: Int,
        height: Int,
        frameRate: Double
    ) -> AVCaptureDevice.Format? {
        matchingMultiCamFormats(
            on: device,
            width: width,
            height: height,
            frameRate: frameRate
        ).first
    }

    private static func matchingMultiCamFormats(
        on device: AVCaptureDevice,
        width: Int,
        height: Int,
        frameRate: Double
    ) -> [AVCaptureDevice.Format] {
        device.formats.enumerated()
            .filter { _, format in
                guard format.isMultiCamSupported else { return false }
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return max(Int(dimensions.width), Int(dimensions.height)) == width
                    && min(Int(dimensions.width), Int(dimensions.height)) == height
                    && format.videoSupportedFrameRateRanges.contains {
                        $0.minFrameRate <= frameRate && $0.maxFrameRate >= frameRate
                    }
            }
            .sorted { lhs, rhs in
                let leftMaximum = lhs.element.videoSupportedFrameRateRanges
                    .map(\.maxFrameRate).max() ?? 0
                let rightMaximum = rhs.element.videoSupportedFrameRateRanges
                    .map(\.maxFrameRate).max() ?? 0
                let leftExcess = max(0, leftMaximum - frameRate)
                let rightExcess = max(0, rightMaximum - frameRate)
                if leftExcess != rightExcess { return leftExcess < rightExcess }
                if lhs.element.isVideoBinned != rhs.element.isVideoBinned {
                    return lhs.element.isVideoBinned
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private func applyVideoConfiguration(
        _ requested: DualCaptureVideoConfiguration,
        checkpoint: MultiCamOperationCheckpoint
    ) async throws -> DualCaptureAppliedVideoConfiguration {
        try await checkpoint()
        guard !isRecording,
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
            if resumesPreview, configured, !session.isRunning { session.startRunning() }
        }
        if front === back {
            return try await applySharedDeviceVideoConfiguration(
                requested,
                device: front,
                checkpoint: checkpoint
            )
        }
        let frontRequest = DualCaptureVideoConfiguration(
            resolution: requested.resolution(for: .front),
            frameRate: Self.normalizedFrameRate(
                requested.frameRate(for: .front),
                for: front,
                resolution: requested.resolution(for: .front)
            ),
            codec: requested.codec,
            mainPane: requested.mainPane
        )
        let backRequest = DualCaptureVideoConfiguration(
            resolution: requested.resolution(for: .back),
            frameRate: Self.normalizedFrameRate(
                requested.frameRate(for: .back),
                for: back,
                resolution: requested.resolution(for: .back)
            ),
            codec: requested.codec,
            mainPane: requested.mainPane
        )
        let negotiated = DualSensorVideoNegotiator().negotiate(
            front: Self.sensorVideoCapability(for: front),
            back: Self.sensorVideoCapability(for: back),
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
              let negotiatedFrontFormat = Self.format(on: front, matching: negotiated.front.formatID),
              let negotiatedBackFormat = Self.format(on: back, matching: negotiated.back.formatID) else {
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
        let frontOptions = [negotiatedFrontOption] + Self.rankedFallbacks(
            for: frontRequest,
            options: Self.streamVideoOptions(device: front)
        ).filter { $0 != negotiatedFrontOption }
        let backOptions = [negotiatedBackOption] + Self.rankedFallbacks(
            for: backRequest,
            options: Self.streamVideoOptions(device: back)
        ).filter { $0 != negotiatedBackOption }
        let codec: CaptureVideoCodec = requested.codec == .proRes422 ? .hevc : requested.codec
        let planKey = Self.formatPlanKey(
            front: front,
            back: back,
            configuration: requested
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
        let previousFront = (
            front.activeFormat,
            front.activeVideoMinFrameDuration,
            front.activeVideoMaxFrameDuration,
            frontInput?.videoMinFrameDurationOverride
        )
        let previousBack = (
            back.activeFormat,
            back.activeVideoMinFrameDuration,
            back.activeVideoMaxFrameDuration,
            backInput?.videoMinFrameDurationOverride
        )
        defer {
            if shouldRestoreConfiguration {
                session.beginConfiguration()
                try? restoreFormat(
                    previousFront.0,
                    minimumDuration: previousFront.1,
                    maximumDuration: previousFront.2,
                    on: front
                )
                try? restoreFormat(
                    previousBack.0,
                    minimumDuration: previousBack.1,
                    maximumDuration: previousBack.2,
                    on: back
                )
                if let previousFrontMinimumFrameDurationOverride = previousFront.3 {
                    frontInput?.videoMinFrameDurationOverride = previousFrontMinimumFrameDurationOverride
                }
                if let previousBackMinimumFrameDurationOverride = previousBack.3 {
                    backInput?.videoMinFrameDurationOverride = previousBackMinimumFrameDurationOverride
                }
                session.commitConfiguration()
            }
        }

        if let cached = formatPlanCache.plan(for: planKey),
           let frontFormat = Self.format(on: front, matching: cached.frontFormatID),
           let backFormat = Self.format(on: back, matching: cached.backFormatID) {
            do {
                try await checkpoint()
                formatApplicationCount += 1
                try applyFormats(
                    front: frontFormat,
                    back: backFormat,
                    frontFrameRate: cached.frontOption.frameRate,
                    backFrameRate: cached.backOption.frameRate,
                    frontDevice: front,
                    backDevice: back,
                    hdrEnabled: cached.hdrApplied
                )
                try await checkpoint()
                if session.hardwareCost <= 1, session.systemPressureCost <= 1 {
                    selected = (
                        cached.frontOption,
                        cached.backOption,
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
                        "hardware_cost": String(session.hardwareCost),
                        "system_pressure_cost": String(session.systemPressureCost)
                    ])
                } else {
                    formatPlanCache.removePlan(for: planKey)
                    CameraDiagnostics.shared.record("multicam_format_plan_cache_rejected", fields: [
                        "reason": "resource_cost_changed",
                        "hardware_cost": String(session.hardwareCost),
                        "system_pressure_cost": String(session.systemPressureCost)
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

        let candidatePairs = frontOptions.enumerated().flatMap { frontIndex, frontOption in
            backOptions.enumerated().map { backIndex, backOption in
                (frontIndex + backIndex, frontIndex, backIndex, frontOption, backOption)
            }
        }.sorted {
            let lhsMain = requested.mainPane == .front ? $0.3 : $0.4
            let rhsMain = requested.mainPane == .front ? $1.3 : $1.4
            if lhsMain.resolution.pixelCount != rhsMain.resolution.pixelCount {
                return lhsMain.resolution.pixelCount > rhsMain.resolution.pixelCount
            }
            let lhsSecondary = requested.mainPane == .front ? $0.4 : $0.3
            let rhsSecondary = requested.mainPane == .front ? $1.4 : $1.3
            if lhsSecondary.resolution.pixelCount != rhsSecondary.resolution.pixelCount {
                return lhsSecondary.resolution.pixelCount > rhsSecondary.resolution.pixelCount
            }
            if lhsMain.frameRate != rhsMain.frameRate {
                return lhsMain.frameRate > rhsMain.frameRate
            }
            if lhsSecondary.frameRate != rhsSecondary.frameRate {
                return lhsSecondary.frameRate > rhsSecondary.frameRate
            }
            if $0.0 != $1.0 { return $0.0 < $1.0 }
            if $0.1 != $1.1 { return $0.1 < $1.1 }
            return $0.2 < $1.2
        }
        for (_, _, _, frontOption, backOption) in candidatePairs where selected == nil {
            try await checkpoint()
            let frontFormats = frontOption == negotiatedFrontOption
                ? [negotiatedFrontFormat]
                : Self.matchingMultiCamFormats(
                    on: front,
                    width: frontOption.width,
                    height: frontOption.height,
                    frameRate: frontOption.frameRate
                )
            let backFormats = backOption == negotiatedBackOption
                ? [negotiatedBackFormat]
                : Self.matchingMultiCamFormats(
                    on: back,
                    width: backOption.width,
                    height: backOption.height,
                    frameRate: backOption.frameRate
                )
            var best: (
                front: AVCaptureDevice.Format,
                back: AVCaptureDevice.Format,
                hdrApplied: Bool,
                hardwareCost: Float,
                pressureCost: Float,
                accepted: Bool
            )?
            for frontFormat in frontFormats {
                for backFormat in backFormats {
                    try await checkpoint()
                    let hdrApplied = requested.hdrEnabled
                        && codec == .hevc
                        && frontFormat.isVideoHDRSupported
                        && backFormat.isVideoHDRSupported
                        && frontOutput.availableVideoPixelFormatTypes.contains(
                            kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                        )
                        && backOutput.availableVideoPixelFormatTypes.contains(
                            kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                        )
                    do {
                        formatApplicationCount += 1
                        formatScanApplicationCount += 1
                        try applyFormats(
                            front: frontFormat,
                            back: backFormat,
                            frontFrameRate: frontOption.frameRate,
                            backFrameRate: backOption.frameRate,
                            frontDevice: front,
                            backDevice: back,
                            hdrEnabled: hdrApplied
                        )
                    } catch {
                        CameraDiagnostics.shared.record(
                            error: error,
                            event: "multicam_independent_format_candidate_failed"
                        )
                        continue
                    }
                    try await checkpoint()
                    let hardwareCost = session.hardwareCost
                    let pressureCost = session.systemPressureCost
                    let accepted = hardwareCost <= 1 && pressureCost <= 1
                    let preservesRequestedHDR = !requested.hdrEnabled || hdrApplied
                    let bestPreservesRequestedHDR = best.map {
                        !requested.hdrEnabled || $0.hdrApplied
                    } ?? false
                    let shouldSelect = best == nil
                        || (accepted && best?.accepted == false)
                        || (accepted == best?.accepted
                            && preservesRequestedHDR
                            && !bestPreservesRequestedHDR)
                        || (accepted == best?.accepted
                            && preservesRequestedHDR == bestPreservesRequestedHDR
                            && pressureCost < (best?.pressureCost ?? .greatestFiniteMagnitude))
                        || (accepted == best?.accepted
                            && preservesRequestedHDR == bestPreservesRequestedHDR
                            && pressureCost == best?.pressureCost
                            && hardwareCost < (best?.hardwareCost ?? .greatestFiniteMagnitude))
                    if shouldSelect {
                        best = (
                            frontFormat,
                            backFormat,
                            hdrApplied,
                            hardwareCost,
                            pressureCost,
                            accepted
                        )
                    }
                    CameraDiagnostics.shared.record(
                        "multicam_independent_format_candidate_preflight",
                        fields: [
                            "front": "\(frontOption.resolution.rawValue)@\(frontOption.frameRate)",
                            "back": "\(backOption.resolution.rawValue)@\(backOption.frameRate)",
                            "front_format_id": Self.formatID(
                                for: frontFormat,
                                index: front.formats.firstIndex { $0 === frontFormat } ?? -1
                            ),
                            "back_format_id": Self.formatID(
                                for: backFormat,
                                index: back.formats.firstIndex { $0 === backFormat } ?? -1
                            ),
                            "front_binned": String(frontFormat.isVideoBinned),
                            "back_binned": String(backFormat.isVideoBinned),
                            "hardware_cost": String(hardwareCost),
                            "system_pressure_cost": String(pressureCost),
                            "accepted": String(accepted)
                        ]
                    )
                }
            }
            guard let best else { continue }
            CameraDiagnostics.shared.record("multicam_independent_format_preflight", fields: [
                "front": "\(frontOption.resolution.rawValue)@\(frontOption.frameRate)",
                "back": "\(backOption.resolution.rawValue)@\(backOption.frameRate)",
                "front_format_id": Self.formatID(
                    for: best.front,
                    index: front.formats.firstIndex { $0 === best.front } ?? -1
                ),
                "back_format_id": Self.formatID(
                    for: best.back,
                    index: back.formats.firstIndex { $0 === best.back } ?? -1
                ),
                "format_pair_count": String(frontFormats.count * backFormats.count),
                "hardware_cost": String(best.hardwareCost),
                "system_pressure_cost": String(best.pressureCost),
                "accepted": String(best.accepted)
            ])
            guard best.accepted else { continue }
            try await checkpoint()
            do {
                formatApplicationCount += 1
                try applyFormats(
                    front: best.front,
                    back: best.back,
                    frontFrameRate: frontOption.frameRate,
                    backFrameRate: backOption.frameRate,
                    frontDevice: front,
                    backDevice: back,
                    hdrEnabled: best.hdrApplied
                )
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_independent_format_selection_failed"
                )
                continue
            }
            try await checkpoint()
            guard session.hardwareCost <= 1, session.systemPressureCost <= 1 else {
                CameraDiagnostics.shared.record("multicam_independent_format_selection_cost_changed", fields: [
                    "hardware_cost": String(session.hardwareCost),
                    "system_pressure_cost": String(session.systemPressureCost)
                ])
                continue
            }
            selected = (frontOption, backOption, best.front, best.back, best.hdrApplied)
            break
        }
        guard let selected else {
            throw CaptureError.unsupported("MultiCam 비용 한도 안에서 전·후면 독립 포맷 조합을 적용할 수 없습니다.")
        }
        let selectedFrontFormatID = Self.formatID(
            for: selected.frontFormat,
            index: front.formats.firstIndex { $0 === selected.frontFormat } ?? -1
        )
        let selectedBackFormatID = Self.formatID(
            for: selected.backFormat,
            index: back.formats.firstIndex { $0 === selected.backFormat } ?? -1
        )
        if !usedCachedPlan {
            formatPlanCache.insert(
                ValidatedMultiCamFormatPlan(
                    frontOption: selected.frontOption,
                    backOption: selected.backOption,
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
        let preferredPixelFormats = Self.preferredVideoPixelFormats(forHDR: selected.hdrApplied)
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
            frontFrameRate: Self.frameRate(from: front.activeVideoMinFrameDuration),
            backFrameRate: Self.frameRate(from: back.activeVideoMinFrameDuration),
            fallbackReasons: fallbackReasons
        )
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
                Self.frameRate(from: $0.videoMinFrameDurationOverride)
            }.map { String($0) } ?? "unbounded",
            "back_input_max_fps": backInput.flatMap {
                Self.frameRate(from: $0.videoMinFrameDurationOverride)
            }.map { String($0) } ?? "unbounded",
            "hardware_cost": String(session.hardwareCost),
            "system_pressure_cost": String(session.systemPressureCost)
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
        let requestedFrameRates = [
            Self.normalizedFrameRate(
                requested.frameRate(for: .front),
                for: device,
                resolution: frontRequest
            ),
            Self.normalizedFrameRate(
                requested.frameRate(for: .back),
                for: device,
                resolution: backRequest
            )
        ].map { max(1, $0) }
        let requestedSourceFrameRate = requestedFrameRates.max() ?? 30
        let candidates = device.formats.filter(\.isMultiCamSupported)
        guard !candidates.isEmpty else {
            throw CaptureError.unsupported("The selected shared sensor has no MultiCam format.")
        }
        let manualResolutions = [frontRequest, backRequest].filter { !$0.isAutomatic }
        let sourceResolutionRequest = manualResolutions.max {
            Int64(max($0.width, 1)) * Int64(max($0.height, 1))
                < Int64(max($1.width, 1)) * Int64(max($1.height, 1))
        }
        struct SharedFormatCandidate {
            let format: AVCaptureDevice.Format
            let frameRate: Double
        }
        func hasResolution(
            _ format: AVCaptureDevice.Format,
            matching resolution: CaptureVideoResolution
        ) -> Bool {
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return max(Int(dimensions.width), Int(dimensions.height)) == max(resolution.width, resolution.height)
                && min(Int(dimensions.width), Int(dimensions.height)) == min(resolution.width, resolution.height)
        }
        let exactResolutionCandidates = sourceResolutionRequest.map { resolution in
            candidates.filter { hasResolution($0, matching: resolution) }
        } ?? []
        let fallbackResolutionCandidates: [AVCaptureDevice.Format] = {
            guard let resolution = sourceResolutionRequest else { return candidates }
            let requestedPixels = Int64(resolution.width) * Int64(resolution.height)
            return candidates.filter { format in
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let pixels = Int64(dimensions.width) * Int64(dimensions.height)
                return pixels <= requestedPixels
            }
        }()
        let resolutionCandidates = (exactResolutionCandidates.isEmpty
            ? candidates
            : exactResolutionCandidates + fallbackResolutionCandidates.filter { candidate in
                !exactResolutionCandidates.contains { exact in exact === candidate }
            })
            .sorted { lhs, rhs in
                if let resolution = sourceResolutionRequest {
                    let lhsExact = hasResolution(lhs, matching: resolution)
                    let rhsExact = hasResolution(rhs, matching: resolution)
                    if lhsExact != rhsExact { return lhsExact }
                }
                let lhsDimensions = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
                let rhsDimensions = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
                let lhsPixels = Int64(lhsDimensions.width) * Int64(lhsDimensions.height)
                let rhsPixels = Int64(rhsDimensions.width) * Int64(rhsDimensions.height)
                if lhsPixels != rhsPixels { return lhsPixels > rhsPixels }
                let lhsFPS = lhs.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
                let rhsFPS = rhs.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
                if lhsFPS != rhsFPS { return lhsFPS > rhsFPS }
                if lhs.isVideoBinned != rhs.isVideoBinned { return !lhs.isVideoBinned }
                return (device.formats.firstIndex { $0 === lhs } ?? 0)
                    < (device.formats.firstIndex { $0 === rhs } ?? 0)
            }
        var candidatePool: [SharedFormatCandidate] = []
        for format in resolutionCandidates {
            let ranges = format.videoSupportedFrameRateRanges
            let hasRateAtOrBelowRequest = ranges.contains {
                $0.minFrameRate <= requestedSourceFrameRate
            }
            var rates: [Double] = []
            var seenRates: Set<Double> = []
            for range in ranges {
                let requestedRates: [Double] = [
                    requestedSourceFrameRate,
                    60,
                    50,
                    48,
                    30,
                    25,
                    24,
                    range.minFrameRate,
                    min(range.maxFrameRate, requestedSourceFrameRate)
                ]
                for rate in requestedRates {
                    guard rate.isFinite, rate > 0,
                          ranges.contains(where: {
                              $0.minFrameRate <= rate && rate <= $0.maxFrameRate
                          }),
                          rate <= requestedSourceFrameRate || !hasRateAtOrBelowRequest,
                          seenRates.insert(rate).inserted else {
                        continue
                    }
                    rates.append(rate)
                }
            }
            rates.sort(by: >)
            candidatePool.append(contentsOf: rates.map {
                SharedFormatCandidate(format: format, frameRate: $0)
            })
        }
        guard !candidatePool.isEmpty else {
            throw CaptureError.unsupported("The shared sensor cannot apply the requested resolution and frame rate.")
        }
        let previous = (
            device.activeFormat,
            device.activeVideoMinFrameDuration,
            device.activeVideoMaxFrameDuration,
            input.videoMinFrameDurationOverride
        )
        var shouldRestoreConfiguration = true
        defer {
            if shouldRestoreConfiguration {
                session.beginConfiguration()
                try? restoreFormat(
                    previous.0,
                    minimumDuration: previous.1,
                    maximumDuration: previous.2,
                    on: device
                )
                input.videoMinFrameDurationOverride = previous.3
                session.commitConfiguration()
            }
        }
        let codec: CaptureVideoCodec = requested.codec == .proRes422 ? .hevc : requested.codec
        var selectedCandidate: SharedFormatCandidate?
        var hdrApplied = false
        for candidate in candidatePool {
            let candidateHDR = requested.hdrEnabled
                && codec == .hevc
                && candidate.format.isVideoHDRSupported
                && frontOutput.availableVideoPixelFormatTypes.contains(
                    kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                )
                && backOutput.availableVideoPixelFormatTypes.contains(
                    kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                )
            do {
                try await checkpoint()
                try applySharedFormat(
                    candidate.format,
                    frameRate: candidate.frameRate,
                    input: input,
                    hdrEnabled: candidateHDR
                )
                try await checkpoint()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_shared_input_format_candidate_failed",
                    fields: ["frame_rate": String(candidate.frameRate)]
                )
                continue
            }
            let hardwareCost = session.hardwareCost
            let pressureCost = session.systemPressureCost
            let accepted = hardwareCost <= 1 && pressureCost <= 1
            CameraDiagnostics.shared.record("multicam_shared_input_format_candidate_preflight", fields: [
                "format_id": Self.formatID(
                    for: candidate.format,
                    index: device.formats.firstIndex { $0 === candidate.format } ?? -1
                ),
                "frame_rate": String(candidate.frameRate),
                "hardware_cost": String(hardwareCost),
                "system_pressure_cost": String(pressureCost),
                "accepted": String(accepted)
            ])
            guard accepted else { continue }
            selectedCandidate = candidate
            hdrApplied = candidateHDR
            break
        }
        guard let selectedCandidate else {
            throw CaptureError.unsupported("The shared sensor exceeds the MultiCam cost limit.")
        }
        guard session.hardwareCost <= 1, session.systemPressureCost <= 1 else {
            throw CaptureError.unsupported("The shared sensor exceeds the MultiCam cost limit.")
        }
        let candidate = selectedCandidate.format
        let sourceFrameRate = selectedCandidate.frameRate
        let appliedFrontFrameRate = min(
            Self.clampedFrameRate(requestedFrameRates[0], for: candidate),
            sourceFrameRate
        )
        let appliedBackFrameRate = min(
            Self.clampedFrameRate(requestedFrameRates[1], for: candidate),
            sourceFrameRate
        )
        let dimensions = CMVideoFormatDescriptionGetDimensions(candidate.formatDescription)
        let actualResolution = CaptureVideoResolution(
            width: Int(dimensions.width),
            height: Int(dimensions.height)
        )
        let frontOutputResolution = Self.sharedOutputResolution(
            requested: frontRequest,
            source: actualResolution
        )
        let backOutputResolution = Self.sharedOutputResolution(
            requested: backRequest,
            source: actualResolution
        )
        let formatIndex = device.formats.firstIndex { $0 === candidate }
        let formatID = formatIndex.map {
            Self.formatID(for: candidate, index: $0)
        }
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
        CameraDiagnostics.shared.record("multicam_shared_input_format_applied", fields: [
            "device_id": device.uniqueID,
            "format_id": formatID ?? "unknown",
            "dimensions": "\(dimensions.width)x\(dimensions.height)",
            "source_fps": String(sourceFrameRate),
            "front_output_fps": String(appliedFrontFrameRate),
            "back_output_fps": String(appliedBackFrameRate),
            "hardware_cost": String(session.hardwareCost),
            "system_pressure_cost": String(session.systemPressureCost),
            "fallback_reasons": fallbackReasons.joined(separator: ",")
        ])
        shouldRestoreConfiguration = false
        return result
    }

    private func applySharedFormat(
        _ format: AVCaptureDevice.Format,
        frameRate: Double,
        input: AVCaptureDeviceInput,
        hdrEnabled: Bool
    ) throws {
        session.beginConfiguration()
        do {
            try setFormat(
                format,
                frameRate: frameRate,
                hdrEnabled: hdrEnabled,
                on: input.device
            )
            input.videoMinFrameDurationOverride = CMTime(
                seconds: 1 / frameRate,
                preferredTimescale: 60_000
            )
            guard let appliedRate = Self.frameRate(from: input.videoMinFrameDurationOverride),
                  abs(appliedRate - frameRate) <= 0.1 else {
                throw CaptureError.configurationFailed("공유 센서 입력 FPS 상한 적용 결과가 요청과 다릅니다.")
            }
            session.commitConfiguration()
        } catch {
            session.commitConfiguration()
            throw error
        }
    }

    static func preferredVideoPixelFormats(forHDR hdrApplied: Bool) -> [OSType] {
        hdrApplied
            ? [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]
            : [
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                kCVPixelFormatType_32BGRA
            ]
    }

    static func rankedFallbacks(
        for requested: DualCaptureVideoConfiguration,
        options: [DualCaptureVideoOption]
    ) -> [DualCaptureVideoOption] {
        if requested.resolution.isAutomatic {
            return options.sorted { lhs, rhs in
                let lhsExactFPS = lhs.frameRate == requested.frameRate
                let rhsExactFPS = rhs.frameRate == requested.frameRate
                if lhsExactFPS != rhsExactFPS { return lhsExactFPS }
                let lhsWithinFPS = lhs.frameRate <= requested.frameRate
                let rhsWithinFPS = rhs.frameRate <= requested.frameRate
                if lhsWithinFPS != rhsWithinFPS { return lhsWithinFPS }
                let leftPixels = lhs.width * lhs.height
                let rightPixels = rhs.width * rhs.height
                if leftPixels != rightPixels { return leftPixels > rightPixels }
                return abs(lhs.frameRate - requested.frameRate) < abs(rhs.frameRate - requested.frameRate)
            }
        }
        let requestedPixels = requested.resolution.isAutomatic ? .max : requested.resolution.pixelCount
        let allowed = options.filter {
            $0.width * $0.height <= requestedPixels && $0.frameRate <= requested.frameRate
        }
        return allowed.sorted { lhs, rhs in
            let lhsExactFPS = lhs.frameRate == requested.frameRate
            let rhsExactFPS = rhs.frameRate == requested.frameRate
            if lhsExactFPS != rhsExactFPS { return lhsExactFPS }
            let lhsExactResolution = lhs.resolution == requested.resolution
            let rhsExactResolution = rhs.resolution == requested.resolution
            if lhsExactResolution != rhsExactResolution { return lhsExactResolution }
            let leftPixels = lhs.width * lhs.height
            let rightPixels = rhs.width * rhs.height
            if leftPixels != rightPixels { return leftPixels > rightPixels }
            return lhs.frameRate > rhs.frameRate
        }
    }

    private func applyFormats(
        front frontFormat: AVCaptureDevice.Format,
        back backFormat: AVCaptureDevice.Format,
        frontFrameRate: Double,
        backFrameRate: Double,
        frontDevice: AVCaptureDevice,
        backDevice: AVCaptureDevice,
        hdrEnabled: Bool?
    ) throws {
        guard let frontInput,
              let backInput,
              frontInput.device === frontDevice,
              backInput.device === backDevice else {
            throw CaptureError.notConfigured
        }
        let previousFront = (frontDevice.activeFormat, frontDevice.activeVideoMinFrameDuration, frontDevice.activeVideoMaxFrameDuration)
        let previousBack = (backDevice.activeFormat, backDevice.activeVideoMinFrameDuration, backDevice.activeVideoMaxFrameDuration)
        let previousFrontMinimumFrameDurationOverride = frontInput.videoMinFrameDurationOverride
        let previousBackMinimumFrameDurationOverride = backInput.videoMinFrameDurationOverride
        session.beginConfiguration()
        do {
            try setFormat(
                frontFormat,
                frameRate: frontFrameRate,
                hdrEnabled: hdrEnabled,
                on: frontDevice
            )
            try setFormat(
                backFormat,
                frameRate: backFrameRate,
                hdrEnabled: hdrEnabled,
                on: backDevice
            )
            frontInput.videoMinFrameDurationOverride = CMTime(
                seconds: 1 / frontFrameRate,
                preferredTimescale: 60_000
            )
            backInput.videoMinFrameDurationOverride = CMTime(
                seconds: 1 / backFrameRate,
                preferredTimescale: 60_000
            )
            guard let frontInputMaximumFrameRate = Self.frameRate(
                from: frontInput.videoMinFrameDurationOverride
            ), abs(frontInputMaximumFrameRate - frontFrameRate) <= 0.1,
                  let backInputMaximumFrameRate = Self.frameRate(
                    from: backInput.videoMinFrameDurationOverride
                  ), abs(backInputMaximumFrameRate - backFrameRate) <= 0.1 else {
                throw CaptureError.configurationFailed("MultiCam 입력 FPS 상한 적용 결과가 요청과 다릅니다.")
            }
            session.commitConfiguration()
        } catch {
            try? restoreFormat(
                previousFront.0,
                minimumDuration: previousFront.1,
                maximumDuration: previousFront.2,
                on: frontDevice
            )
            try? restoreFormat(
                previousBack.0,
                minimumDuration: previousBack.1,
                maximumDuration: previousBack.2,
                on: backDevice
            )
            frontInput.videoMinFrameDurationOverride = previousFrontMinimumFrameDurationOverride
            backInput.videoMinFrameDurationOverride = previousBackMinimumFrameDurationOverride
            session.commitConfiguration()
            throw error
        }
    }

    private func setFormat(
        _ format: AVCaptureDevice.Format,
        frameRate: Double,
        hdrEnabled: Bool?,
        on device: AVCaptureDevice
    ) throws {
        guard frameRate.isFinite, frameRate > 0 else {
            throw CaptureError.unsupported("유효하지 않은 FPS \(frameRate)")
        }
        guard format.videoSupportedFrameRateRanges.contains(where: {
            $0.minFrameRate <= frameRate && $0.maxFrameRate >= frameRate
        }) else { throw CaptureError.unsupported("\(device.localizedName) \(frameRate) FPS") }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        // Capability preflight changes formats repeatedly. HDR state must not
        // be toggled during that probe because some MultiCam formats expose an
        // immutable HDR state and AVFoundation raises an Objective-C exception.
        if let hdrEnabled, format.isVideoHDRSupported {
            device.automaticallyAdjustsVideoHDREnabled = false
            if device.isVideoHDREnabled != hdrEnabled {
                device.isVideoHDREnabled = hdrEnabled
            }
        }
        let duration = CMTime(seconds: 1 / frameRate, preferredTimescale: 60_000)
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        guard device.activeFormat === format,
              let appliedRate = Self.frameRate(from: device.activeVideoMinFrameDuration),
              abs(appliedRate - frameRate) <= 0.1 else {
            throw CaptureError.configurationFailed("\(device.localizedName)의 activeFormat/FPS 적용 결과가 요청과 다릅니다.")
        }
    }

    private func restoreFormat(
        _ format: AVCaptureDevice.Format,
        minimumDuration: CMTime,
        maximumDuration: CMTime,
        on device: AVCaptureDevice
    ) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        device.activeVideoMinFrameDuration = minimumDuration
        device.activeVideoMaxFrameDuration = maximumDuration
    }

    private func ensureMultiCamFormat(on device: AVCaptureDevice) throws {
        guard !device.activeFormat.isMultiCamSupported else { return }
        let supported = device.formats.filter(\.isMultiCamSupported)
        guard !supported.isEmpty else {
            throw CaptureError.unsupported("\(device.localizedName)에 MultiCam 지원 포맷이 없습니다.")
        }
        let preferred = supported.filter {
            let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            let pixels = Int(dimensions.width) * Int(dimensions.height)
            return pixels <= 1_920 * 1_080
                && $0.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
        }.max {
            let left = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions($1.formatDescription)
            return Int(left.width) * Int(left.height) < Int(right.width) * Int(right.height)
        } ?? supported[0]
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = preferred
        if preferred.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }) {
            let duration = CMTime(seconds: 1 / 30, preferredTimescale: 60_000)
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
        let dimensions = CMVideoFormatDescriptionGetDimensions(preferred.formatDescription)
        CameraDiagnostics.shared.record("multicam_format_selected", fields: [
            "device": Self.deviceSummary(device),
            "width": String(dimensions.width),
            "height": String(dimensions.height),
            "target_fps": "30"
        ])
    }

    private static func descriptor(_ device: AVCaptureDevice) -> DualCaptureDeviceDescriptor {
        let position: DualCaptureDeviceDescriptor.Position = switch device.position {
        case .front: .front
        case .back: .back
        default: .unspecified
        }
        return DualCaptureDeviceDescriptor(
            id: device.uniqueID,
            position: position,
            deviceType: device.deviceType.rawValue,
            isVirtual: device.isVirtualDevice
        )
    }

    private static func deviceSummary(_ device: AVCaptureDevice) -> String {
        let position = switch device.position {
        case .front: "front"
        case .back: "back"
        default: "unspecified"
        }
        let multiCamFormats = device.formats.lazy.filter(\.isMultiCamSupported).count
        return "\(position)|\(device.deviceType.rawValue)|\(device.localizedName)|id=\(device.uniqueID)|virtual=\(device.isVirtualDevice)|multicam_formats=\(multiCamFormats)"
    }

    private static func positionName(_ position: AVCaptureDevice.Position) -> String {
        switch position {
        case .front: return "front"
        case .back: return "back"
        case .unspecified: return "unspecified"
        @unknown default: return "unknown"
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
    nonisolated let session: AVCaptureMultiCamSession
    nonisolated let verticalSensorDriver: CameraSensorDriver
    nonisolated let horizontalSensorDriver: CameraSensorDriver

    private let verticalOutput = AVCaptureVideoDataOutput()
    private let horizontalOutput = AVCaptureVideoDataOutput()
    private let verticalQueue = DispatchQueue(label: "com.taption.shotguide.dualaspect.vertical")
    private let horizontalQueue = DispatchQueue(label: "com.taption.shotguide.dualaspect.horizontal")
    private var verticalInput: AVCaptureDeviceInput?
    private var horizontalInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var audioRoutes: [ConfiguredDualCaptureAudioRoute] = []
    private var audioRoutingPlan = DualAspectAudioRoutingPlan(routes: [])
    private var verticalConnection: AVCaptureConnection?
    private var horizontalConnection: AVCaptureConnection?
    private var delegates: [NSObject] = []
    private var recorder: DualCaptureRecordingCoordinator?
    private var recordingMetadataSnapshot: CaptureMetadataSnapshot?
    private var audioWaveformMeter: AudioWaveformMeter?
    private let videoProcessor = DualAspectVideoProcessor()
    private var configured = false
    private var isRecording = false
    private var verticalResolution = CaptureVideoResolution.hd1080
    private var horizontalResolution = CaptureVideoResolution.hd1080
    private var verticalFrameRate = 30.0
    private var horizontalFrameRate = 30.0
    private var verticalCropCenter = CGPoint(x: 0.5, y: 0.5)
    private var horizontalCropCenter = CGPoint(x: 0.5, y: 0.5)
    private var sourcePolicy: DualAspectSourcePolicy = .independentSensors
    private var verticalMirror = false
    private var horizontalMirror = false
    private var verticalOrientation = CameraPhysicalOrientation.landscapeRight
    private var horizontalOrientation = CameraPhysicalOrientation.portraitUpsideDown
    private var rotationAngle: CGFloat = 90
    private var physicalOrientation = CameraPhysicalOrientation.portrait
    private var usesHorizonLevelRotation = true
    private var sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    private var orientationEpoch: UInt64 = 0
    private var recordingCommonEpoch: UInt64?
    private var recordingAppliedConfiguration: DualAspectCaptureReadback?
    private var appliedConfiguration: DualAspectCaptureReadback?
    private let sensorOrientationRegistry = SensorOrientationRegistry()

    init() {
        session = AVCaptureMultiCamSession()
        verticalSensorDriver = CameraSensorDriver(bufferLimit: 1)
        horizontalSensorDriver = CameraSensorDriver(bufferLimit: 1)
    }

    func setAudioWaveformMeter(_ meter: AudioWaveformMeter) {
        audioWaveformMeter = meter
        if configured, !isRecording {
            installAudioWaveformDelegate()
        }
    }

    func setRotationAngle(
        _ angle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation = .portrait,
        usesHorizonLevelRotation: Bool = true,
        sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    ) {
        rotationAngle = angle
        self.physicalOrientation = physicalOrientation
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.sensorRotationOverrides = sensorRotationOverrides
        refreshSensorOrientationResolutions()
        CameraDiagnostics.shared.record("dual_aspect_rotation_changed", fields: [
            "angle": String(describing: angle),
            "connections_remain_sensor_native": "true",
            "physical_orientation": physicalOrientation.rawValue,
            "orientation_epoch": String(orientationEpoch)
        ])
    }

    func setPanePresentation(
        verticalMirror: Bool,
        horizontalMirror: Bool,
        verticalOrientation: CameraPhysicalOrientation,
        horizontalOrientation: CameraPhysicalOrientation
    ) {
        guard !isRecording else { return }
        guard self.verticalMirror != verticalMirror
            || self.horizontalMirror != horizontalMirror
            || self.verticalOrientation != verticalOrientation
            || self.horizontalOrientation != horizontalOrientation else { return }
        self.verticalMirror = verticalMirror
        self.horizontalMirror = horizontalMirror
        self.verticalOrientation = verticalOrientation
        self.horizontalOrientation = horizontalOrientation
        refreshSensorOrientationResolutions()
        appliedConfiguration = appliedConfiguration?.applyingPresentation(
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            commonEpoch: orientationEpoch
        )
    }

    func focusAndExpose(at devicePoint: CGPoint, pane: DualAspectPreviewPane) throws {
        let device = pane == .vertical ? verticalInput?.device : horizontalInput?.device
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
        CameraDiagnostics.shared.record("dual_aspect_focus_exposure_requested", fields: [
            "pane": pane.rawValue,
            "lens_id": device.uniqueID,
            "x": String(describing: point.x),
            "y": String(describing: point.y)
        ])
    }

    func supportReport(
        verticalLensID: String?,
        horizontalLensID: String?,
        sourcePolicy requestedSourcePolicy: DualAspectSourcePolicy? = nil
    ) -> DualAspectLensSupportReport {
        let sourcePolicy = requestedSourcePolicy
            ?? (verticalLensID == horizontalLensID ? .sharedSensorCrop : .independentSensors)
        guard let verticalLensID, let horizontalLensID else {
            return DualAspectLensSupportReport.unavailable(
                "세로·가로 렌즈를 각각 선택해야 합니다.",
                sourcePolicy: sourcePolicy
            )
        }
        let devices = discoverPhysicalDevices()
        guard let vertical = devices.first(where: { $0.uniqueID == verticalLensID }),
              let horizontal = devices.first(where: { $0.uniqueID == horizontalLensID }) else {
            return DualAspectLensSupportReport(
                isSupported: false,
                verticalLensID: verticalLensID,
                horizontalLensID: horizontalLensID,
                hardwareCost: nil,
                systemPressureCost: nil,
                reason: "선택한 물리 렌즈를 현재 기기에서 찾을 수 없습니다.",
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        if sourcePolicy == .sharedSensorCrop {
            guard verticalLensID == horizontalLensID else {
                return DualAspectLensSupportReport(
                    isSupported: false,
                    verticalLensID: vertical.uniqueID,
                    horizontalLensID: horizontal.uniqueID,
                    hardwareCost: nil,
                    systemPressureCost: nil,
                    reason: "공통 센서 crop 모드는 하나의 동일한 source를 선택해야 합니다.",
                    sourcePolicy: sourcePolicy,
                    appliedConfiguration: appliedConfiguration
                )
            }
            return DualAspectLensSupportReport(
                isSupported: true,
                verticalLensID: vertical.uniqueID,
                horizontalLensID: horizontal.uniqueID,
                hardwareCost: nil,
                systemPressureCost: nil,
                reason: nil,
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        guard verticalLensID != horizontalLensID else {
            return DualAspectLensSupportReport(
                isSupported: false,
                verticalLensID: vertical.uniqueID,
                horizontalLensID: horizontal.uniqueID,
                hardwareCost: nil,
                systemPressureCost: nil,
                reason: "독립 센서 모드에서는 동일 physical device를 두 pane에 사용할 수 없습니다. 공통 센서 crop으로 전환하세요.",
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            return DualAspectLensSupportReport(
                isSupported: false,
                verticalLensID: vertical.uniqueID,
                horizontalLensID: horizontal.uniqueID,
                hardwareCost: nil,
                systemPressureCost: nil,
                reason: "이 기기는 독립 센서 다중 카메라를 지원하지 않습니다.",
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        guard vertical.formats.contains(where: { $0.isMultiCamSupported }),
              horizontal.formats.contains(where: { $0.isMultiCamSupported }) else {
            return DualAspectLensSupportReport(
                isSupported: false,
                verticalLensID: vertical.uniqueID,
                horizontalLensID: horizontal.uniqueID,
                hardwareCost: nil,
                systemPressureCost: nil,
                reason: "선택한 렌즈가 독립 센서용 비디오 포맷을 제공하지 않습니다.",
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        let supportedSets = CameraHardwareDiscovery.discoverySession(
            deviceTypes: CameraHardwareDiscovery.videoDeviceTypes
        ).supportedMultiCamDeviceSets
        guard supportedSets.contains(where: { set in
            let ids = Set(set.map(\.uniqueID))
            return ids.contains(vertical.uniqueID) && ids.contains(horizontal.uniqueID)
        }) else {
            return DualAspectLensSupportReport(
                isSupported: false,
                verticalLensID: vertical.uniqueID,
                horizontalLensID: horizontal.uniqueID,
                hardwareCost: nil,
                systemPressureCost: nil,
                reason: "선택한 전면·후면 또는 후면·후면 렌즈 조합은 이 기기에서 동시에 사용할 수 없습니다.",
                sourcePolicy: sourcePolicy,
                appliedConfiguration: appliedConfiguration
            )
        }
        let hardwareCost = configured ? session.hardwareCost : nil
        let systemPressureCost = configured ? session.systemPressureCost : nil
        let withinBudget = (hardwareCost.map { $0 <= 1 } ?? true)
            && (systemPressureCost.map { $0 <= 1 } ?? true)
        return DualAspectLensSupportReport(
            isSupported: withinBudget,
            verticalLensID: vertical.uniqueID,
            horizontalLensID: horizontal.uniqueID,
            hardwareCost: hardwareCost,
            systemPressureCost: systemPressureCost,
            reason: withinBudget ? nil : "선택한 독립 센서 렌즈의 하드웨어 비용이 한도를 초과합니다.",
            sourcePolicy: sourcePolicy,
            appliedConfiguration: appliedConfiguration
        )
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
        horizontalOrientation: CameraPhysicalOrientation = .portraitUpsideDown
    ) throws -> DualAspectLensSupportReport {
        let report = supportReport(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            sourcePolicy: sourcePolicy
        )
        guard report.isSupported,
              let verticalLensID,
              let horizontalLensID else {
            throw CaptureError.unsupported(report.reason ?? "선택한 렌즈 조합을 사용할 수 없습니다.")
        }
        guard sourcePolicy == .independentSensors else {
            throw CaptureError.configurationFailed(
                "공통 센서 crop은 single sensor graph에서 처리해야 합니다."
            )
        }
        let devices = discoverPhysicalDevices()
        guard let vertical = devices.first(where: { $0.uniqueID == verticalLensID }),
              let horizontal = devices.first(where: { $0.uniqueID == horizontalLensID }) else {
            throw CaptureError.unsupported("선택한 물리 렌즈를 찾을 수 없습니다.")
        }
        guard !configured, !isRecording else {
            throw CaptureError.configurationFailed("Dual Aspect 독립 센서 그래프가 이미 실행 중입니다.")
        }
        self.verticalResolution = verticalResolution
        self.horizontalResolution = horizontalResolution
        self.verticalFrameRate = max(1, verticalFrameRate)
        self.horizontalFrameRate = max(1, horizontalFrameRate)
        self.verticalCropCenter = verticalCropCenter
        self.horizontalCropCenter = horizontalCropCenter
        self.sourcePolicy = sourcePolicy
        self.verticalMirror = verticalMirror
        self.horizontalMirror = horizontalMirror
        self.verticalOrientation = verticalOrientation
        self.horizontalOrientation = horizontalOrientation
        self.rotationAngle = rotationAngle
        self.physicalOrientation = physicalOrientation
        let previousVerticalFormat = (
            vertical.activeFormat,
            vertical.activeVideoMinFrameDuration,
            vertical.activeVideoMaxFrameDuration
        )
        let previousHorizontalFormat = (
            horizontal.activeFormat,
            horizontal.activeVideoMinFrameDuration,
            horizontal.activeVideoMaxFrameDuration
        )
        var formatsApplied = false
        defer {
            if !formatsApplied {
                try? restoreFormat(
                    previousVerticalFormat.0,
                    minimumDuration: previousVerticalFormat.1,
                    maximumDuration: previousVerticalFormat.2,
                    on: vertical
                )
                try? restoreFormat(
                    previousHorizontalFormat.0,
                    minimumDuration: previousHorizontalFormat.1,
                    maximumDuration: previousHorizontalFormat.2,
                    on: horizontal
                )
            }
        }
        let verticalFormat = try configureFormat(
            vertical,
            resolution: verticalResolution,
            frameRate: verticalFrameRate,
            pane: .vertical
        )
        let horizontalFormat = try configureFormat(
            horizontal,
            resolution: horizontalResolution,
            frameRate: horizontalFrameRate,
            pane: .horizontal
        )
        self.verticalFrameRate = verticalFormat.frameRate
        self.horizontalFrameRate = horizontalFormat.frameRate
        appliedConfiguration = DualAspectCaptureReadback(
            sourcePolicy: sourcePolicy,
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            requestedVerticalResolution: verticalResolution,
            requestedHorizontalResolution: horizontalResolution,
            appliedVerticalResolution: verticalFormat.resolution,
            appliedHorizontalResolution: horizontalFormat.resolution,
            requestedVerticalFrameRate: verticalFrameRate,
            requestedHorizontalFrameRate: horizontalFrameRate,
            appliedVerticalFrameRate: verticalFormat.frameRate,
            appliedHorizontalFrameRate: horizontalFormat.frameRate,
            verticalFormatID: verticalFormat.formatID,
            horizontalFormatID: horizontalFormat.formatID,
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            commonEpoch: orientationEpoch,
            fallbackReasons: [verticalFormat.fallbackReason, horizontalFormat.fallbackReason]
                .compactMap { $0 }
        )
        try configureGraph(vertical: vertical, horizontal: horizontal, formatsAlreadyConfigured: true)
        configured = true
        formatsApplied = true
        if (session.hardwareCost > 1 || session.systemPressureCost > 1), audioInput != nil {
            removeAudioGraph()
            CameraDiagnostics.shared.record("dual_aspect_audio_removed_for_cost", fields: [
                "hardware_cost": String(session.hardwareCost),
                "system_pressure_cost": String(session.systemPressureCost)
            ])
        }
        let configuredReport = supportReport(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            sourcePolicy: sourcePolicy
        )
        guard configuredReport.hardwareCost.map({ $0 <= 1 }) ?? true,
              configuredReport.systemPressureCost.map({ $0 <= 1 }) ?? true else {
            try stop()
            throw CaptureError.unsupported("선택한 독립 센서 렌즈의 하드웨어 비용이 한도를 초과합니다.")
        }
        verticalOutput.setSampleBufferDelegate(verticalSensorDriver, queue: verticalQueue)
        horizontalOutput.setSampleBufferDelegate(horizontalSensorDriver, queue: horizontalQueue)
        installAudioWaveformDelegate()
        session.startRunning()
        guard session.isRunning else {
            try stop()
            throw CaptureError.configurationFailed("Dual Aspect 독립 센서 세션을 시작할 수 없습니다.")
        }
        CameraDiagnostics.shared.record("dual_aspect_lens_graph_started", fields: [
            "vertical_lens_id": verticalLensID,
            "horizontal_lens_id": horizontalLensID,
            "source_policy": sourcePolicy.rawValue,
            "vertical_applied_format": appliedConfiguration?.verticalFormatID ?? "none",
            "horizontal_applied_format": appliedConfiguration?.horizontalFormatID ?? "none",
            "vertical_output_resolution": appliedConfiguration?.appliedVerticalResolution?.rawValue ?? "none",
            "horizontal_output_resolution": appliedConfiguration?.appliedHorizontalResolution?.rawValue ?? "none",
            "vertical_applied_fps": String(appliedConfiguration?.appliedVerticalFrameRate ?? 0),
            "horizontal_applied_fps": String(appliedConfiguration?.appliedHorizontalFrameRate ?? 0),
            "physical_orientation": physicalOrientation.rawValue,
            "vertical_orientation": verticalOrientation.rawValue,
            "horizontal_orientation": horizontalOrientation.rawValue,
            "fallback_reasons": appliedConfiguration?.fallbackReasons.joined(separator: ";") ?? "",
            "hardware_cost": String(session.hardwareCost),
            "system_pressure_cost": String(session.systemPressureCost)
        ])
        return supportReport(
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            sourcePolicy: sourcePolicy
        )
    }

    func startRecording(
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        commonEpoch: UInt64? = nil,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        savePerRouteWAV: Bool = false
    ) throws {
        guard configured, session.isRunning else { throw CaptureError.notConfigured }
        guard !isRecording, recorder == nil else { throw CaptureError.alreadyRecording }
        let directory = try makeTakeDirectory()
        let verticalURL = directory.appendingPathComponent("vertical-9x16.mov")
        let horizontalURL = directory.appendingPathComponent("horizontal-16x9.mov")
        let assignedRouteIDs = [
            audioRoutingPlan.verticalRouteID,
            audioRoutingPlan.horizontalRouteID
        ].compactMap { $0 }
        let audioStoragePlan = DualCaptureAudioStoragePlan.make(
            routeIDs: audioRoutes.map(\.descriptor.routeID),
            assignedRouteIDs: assignedRouteIDs,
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
                    directory.appendingPathComponent(
                        "microphone-\(role)-\(String(format: "%02d", index + 1)).wav"
                    )
                )
            })
        recordingCommonEpoch = commonEpoch ?? orientationEpoch
        appliedConfiguration = appliedConfiguration?.applyingCommonEpoch(recordingCommonEpoch)
        recordingAppliedConfiguration = appliedConfiguration
        let recordingConfiguration = DualRecordingConfiguration(
            audio: AudioMixProfile(
                assignedRouteIDs: audioStoragePlan.assignedRouteIDs,
                finalMixRouteIDs: audioStoragePlan.finalMixRouteIDs,
                savePerRouteWAV: savePerRouteWAV,
                preserveAllSpeech: true
            ),
            storagePolicy: storagePolicy
        )
        let coordinator = DualCaptureRecordingCoordinator(
            frontURL: verticalURL,
            backURL: horizontalURL,
            audioRoutes: audioRoutes.map(\.descriptor),
            frontAudioRouteID: audioRoutingPlan.verticalRouteID,
            backAudioRouteID: audioRoutingPlan.horizontalRouteID,
            stemURLs: stemURLs,
            videoCodec: .hevc,
            hdrEnabled: false,
            frontFrameRate: verticalFrameRate,
            backFrameRate: horizontalFrameRate,
            videoRotationAngle: rotationAngle,
            frontVideoRotationAngle: CGFloat(
                adjustedCaptureRotation(
                    verticalSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
                        ?? Double(rotationAngle),
                    orientation: verticalOrientation,
                    defaultOrientation: .portrait
                )
            ),
            backVideoRotationAngle: CGFloat(
                adjustedCaptureRotation(
                    horizontalSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
                        ?? Double(rotationAngle),
                    orientation: horizontalOrientation,
                    defaultOrientation: .landscapeRight
                )
            ),
            frontVideoMirrored: verticalMirror,
            backVideoMirrored: horizontalMirror,
            metadataSnapshot: metadataSnapshot,
            frontMetadataFields: publicCameraMetadataFields(for: verticalInput?.device),
            backMetadataFields: publicCameraMetadataFields(for: horizontalInput?.device),
            recordingConfiguration: recordingConfiguration,
            synchronizationClock: session.synchronizationClock
        )
        recorder = coordinator
        recordingMetadataSnapshot = metadataSnapshot
        let verticalDelegate = DualAspectSampleBufferDelegate(
            driver: verticalSensorDriver,
            side: .front,
            recorder: coordinator
        )
        let horizontalDelegate = DualAspectSampleBufferDelegate(
            driver: horizontalSensorDriver,
            side: .back,
            recorder: coordinator
        )
        let audioDelegates = audioRoutes.map { route in
            DualCaptureSampleBufferDelegate(
                side: nil,
                audioRouteID: route.descriptor.routeID,
                recorder: coordinator,
                audioWaveformMeter: audioWaveformMeter,
                audioWaveformRouteID: waveformRouteID(for: route.descriptor),
                audioWaveformLabel: waveformLabel(for: route.descriptor),
                audioWaveformIsShared: waveformIsShared(route.descriptor)
            )
        }
        delegates = [verticalDelegate as NSObject, horizontalDelegate as NSObject]
            + audioDelegates.map { $0 as NSObject }
        verticalOutput.setSampleBufferDelegate(verticalDelegate, queue: verticalQueue)
        horizontalOutput.setSampleBufferDelegate(horizontalDelegate, queue: horizontalQueue)
        for (route, delegate) in zip(audioRoutes, audioDelegates) {
            route.output.setSampleBufferDelegate(delegate, queue: route.queue)
        }
        isRecording = true
        CameraDiagnostics.shared.record("dual_aspect_lens_recording_started", fields: [
            "vertical_lens_id": verticalInput?.device.uniqueID ?? "none",
            "horizontal_lens_id": horizontalInput?.device.uniqueID ?? "none",
            "common_epoch": recordingCommonEpoch.map(String.init) ?? "none",
            "vertical_resolution": verticalResolution.rawValue,
            "horizontal_resolution": horizontalResolution.rawValue,
            "physical_orientation": physicalOrientation.rawValue,
            "vertical_orientation": verticalOrientation.rawValue,
            "horizontal_orientation": horizontalOrientation.rawValue,
            "vertical_frame_rate": String(verticalFrameRate),
            "horizontal_frame_rate": String(horizontalFrameRate),
            "audio_routing_mode": audioRoutingPlan.mode.rawValue,
            "audio_routing_fallback": audioRoutingPlan.fallbackReason?.rawValue ?? "none",
            "vertical_audio_route": audioRoutingPlan.verticalRouteID ?? "none",
            "horizontal_audio_route": audioRoutingPlan.horizontalRouteID ?? "none",
            "unused_audio_routes": audioStoragePlan.unusedRouteIDs.joined(separator: ","),
            "wav_export_routes": audioStoragePlan.exportedWAVRouteIDs.joined(separator: ",")
        ])
    }

    private func adjustedCaptureRotation(
        _ base: Double,
        orientation: CameraPhysicalOrientation,
        defaultOrientation: CameraPhysicalOrientation
    ) -> Double {
        base + orientation.modeTextRotationAngle - defaultOrientation.modeTextRotationAngle
    }

    func stopRecording() async throws -> DualCaptureTake {
        guard isRecording, let recorder else { throw CaptureError.notRecording }
        isRecording = false
        recorder.stopAcceptingSamples()
        self.recorder = nil
        let metadataSnapshot = recordingMetadataSnapshot
        recordingMetadataSnapshot = nil
        let appliedConfigurationSnapshot = recordingAppliedConfiguration ?? appliedConfiguration
        verticalOutput.setSampleBufferDelegate(verticalSensorDriver, queue: verticalQueue)
        horizontalOutput.setSampleBufferDelegate(horizontalSensorDriver, queue: horizontalQueue)
        audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
        verticalQueue.sync {}
        horizontalQueue.sync {}
        audioRoutes.forEach { $0.queue.sync {} }
        delegates.removeAll()
        defer { installAudioWaveformDelegate() }
        let manifest = try await recorder.finish()
        let derivatives = try await videoProcessor.process(
            verticalSourceURL: manifest.frontVideoURL,
            horizontalSourceURL: manifest.backVideoURL,
            verticalResolution: verticalResolution,
            horizontalResolution: horizontalResolution,
            verticalCenter: verticalCropCenter,
            horizontalCenter: horizontalCropCenter,
            metadataSnapshot: metadataSnapshot
        )
        let processedManifest = DualCaptureSyncManifest(
            commonStartSeconds: manifest.commonStartSeconds,
            frontFirstSampleSeconds: manifest.frontFirstSampleSeconds,
            backFirstSampleSeconds: manifest.backFirstSampleSeconds,
            audioFirstSampleSeconds: manifest.audioFirstSampleSeconds,
            frontFrameCount: manifest.frontFrameCount,
            backFrameCount: manifest.backFrameCount,
            audioSampleCount: manifest.audioSampleCount,
            frontVideoURL: derivatives.vertical.fileURL,
            backVideoURL: derivatives.horizontal.fileURL,
            audioURL: manifest.audioURL,
            audioStems: manifest.audioStems,
            recordingConfiguration: manifest.recordingConfiguration,
            audioRoutingPlan: audioRoutingPlan,
            audioOutputs: manifest.audioOutputs,
            commonEpoch: recordingCommonEpoch,
            sourcePolicy: sourcePolicy,
            resultRoles: ["vertical", "horizontal"],
            appliedConfiguration: appliedConfigurationSnapshot
        )
        let manifestURL = derivatives.vertical.fileURL.deletingLastPathComponent().appendingPathComponent("sync.json")
        try CameraPrivacySanitizer.sanitizedJSONData(processedManifest).write(
            to: manifestURL,
            options: .atomic
        )
        return DualCaptureTake(
            frontVideoURL: derivatives.vertical.fileURL,
            backVideoURL: derivatives.horizontal.fileURL,
            audioURL: manifest.audioURL,
            audioStemURLs: manifest.audioStems.compactMap(\.fileURL),
            stagingAudioFilesByRouteID: recorder.stagingAudioFilesByRouteID(),
            manifest: processedManifest,
            readback: nil
        )
    }

    func stop() throws {
        if isRecording {
            throw CaptureError.captureFailed("녹화 중인 Dual Aspect 렌즈 그래프는 먼저 녹화를 종료해야 합니다.")
        }
        verticalOutput.setSampleBufferDelegate(nil, queue: nil)
        horizontalOutput.setSampleBufferDelegate(nil, queue: nil)
        audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
        delegates.removeAll()
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        if let verticalInput, session.inputs.contains(where: { $0 === verticalInput }) { session.removeInput(verticalInput) }
        if let horizontalInput, session.inputs.contains(where: { $0 === horizontalInput }) { session.removeInput(horizontalInput) }
        if let audioInput, session.inputs.contains(where: { $0 === audioInput }) { session.removeInput(audioInput) }
        if session.outputs.contains(where: { $0 === verticalOutput }) { session.removeOutput(verticalOutput) }
        if session.outputs.contains(where: { $0 === horizontalOutput }) { session.removeOutput(horizontalOutput) }
        for route in audioRoutes where session.outputs.contains(where: { $0 === route.output }) {
            session.removeOutput(route.output)
        }
        session.commitConfiguration()
        verticalInput = nil
        horizontalInput = nil
        audioInput = nil
        audioRoutes.removeAll()
        audioRoutingPlan = DualAspectAudioRoutingPlan(routes: [])
        verticalConnection = nil
        horizontalConnection = nil
        recordingMetadataSnapshot = nil
        recordingCommonEpoch = nil
        recordingAppliedConfiguration = nil
        appliedConfiguration = nil
        configured = false
        verticalSensorDriver.setOrientationResolution(nil)
        horizontalSensorDriver.setOrientationResolution(nil)
        CameraDiagnostics.shared.record("dual_aspect_lens_graph_stopped")
    }

    private func configureGraph(
        vertical: AVCaptureDevice,
        horizontal: AVCaptureDevice,
        formatsAlreadyConfigured: Bool = false
    ) throws {
        let verticalInput = try AVCaptureDeviceInput(device: vertical)
        let horizontalInput = try AVCaptureDeviceInput(device: horizontal)
        let candidateAudioInput: AVCaptureDeviceInput?
        if CameraHardwareDiscovery.authorizationState(for: .audio) == .authorized {
            candidateAudioInput = CameraHardwareDiscovery.makeDefaultAudioInput()
        } else {
            candidateAudioInput = nil
        }
        if !formatsAlreadyConfigured {
            _ = try configureFormat(
                vertical,
                resolution: verticalResolution,
                frameRate: verticalFrameRate,
                pane: .vertical
            )
            _ = try configureFormat(
                horizontal,
                resolution: horizontalResolution,
                frameRate: horizontalFrameRate,
                pane: .horizontal
            )
        }
        session.beginConfiguration()
        var succeeded = false
        defer {
            if !succeeded {
                for route in audioRoutes where session.outputs.contains(where: { $0 === route.output }) {
                    session.removeOutput(route.output)
                }
                if session.outputs.contains(where: { $0 === verticalOutput }) { session.removeOutput(verticalOutput) }
                if session.outputs.contains(where: { $0 === horizontalOutput }) { session.removeOutput(horizontalOutput) }
                if session.inputs.contains(where: { $0 === verticalInput }) { session.removeInput(verticalInput) }
                if session.inputs.contains(where: { $0 === horizontalInput }) { session.removeInput(horizontalInput) }
                if let candidateAudioInput,
                   session.inputs.contains(where: { $0 === candidateAudioInput }) {
                    session.removeInput(candidateAudioInput)
                }
                audioRoutes.removeAll()
                audioRoutingPlan = DualAspectAudioRoutingPlan(routes: [])
            }
            session.commitConfiguration()
        }
        guard session.canAddInput(verticalInput), session.canAddInput(horizontalInput),
              session.canAddOutput(verticalOutput), session.canAddOutput(horizontalOutput) else {
            throw CaptureError.unsupported("Dual Aspect 독립 센서 그래프를 구성할 수 없습니다.")
        }
        session.addInputWithNoConnections(verticalInput)
        session.addInputWithNoConnections(horizontalInput)
        session.addOutputWithNoConnections(verticalOutput)
        session.addOutputWithNoConnections(horizontalOutput)
        let verticalConnection = try addConnection(
            input: verticalInput,
            output: verticalOutput,
            rotationAngle: 0
        )
        let horizontalConnection = try addConnection(
            input: horizontalInput,
            output: horizontalOutput,
            rotationAngle: 0
        )
        if let candidateAudioInput,
           session.canAddInput(candidateAudioInput) {
            session.addInputWithNoConnections(candidateAudioInput)
            let configuredRoutes = configureAudioRoutes(for: candidateAudioInput)
            if !configuredRoutes.isEmpty {
                self.audioInput = candidateAudioInput
            } else {
                session.removeInput(candidateAudioInput)
                audioRoutingPlan = DualAspectAudioRoutingPlan(routes: [])
            }
        }
        self.verticalInput = verticalInput
        self.horizontalInput = horizontalInput
        self.verticalConnection = verticalConnection
        self.horizontalConnection = horizontalConnection
        refreshSensorOrientationResolutions()
        succeeded = true
    }

    private func configureAudioRoutes(
        for input: AVCaptureDeviceInput
    ) -> [ConfiguredDualCaptureAudioRoute] {
        struct Candidate {
            let id: String
            let position: AVCaptureDevice.Position
            let port: AVCaptureInput.Port
        }
        struct Connected {
            let candidate: Candidate
            let output: AVCaptureAudioDataOutput
            let queue: DispatchQueue
        }

        let requestedPositions: [AVCaptureDevice.Position] = [.front, .back, .unspecified]
        var candidates: [Candidate] = []
        var seenPorts = Set<ObjectIdentifier>()
        for position in requestedPositions {
            let ports = input.ports(
                for: .audio,
                sourceDeviceType: .microphone,
                sourceDevicePosition: position
            )
            for (index, port) in ports.enumerated()
                where seenPorts.insert(ObjectIdentifier(port)).inserted {
                candidates.append(Candidate(
                    id: "dualAspect-\(Self.audioPositionName(port.sourceDevicePosition))-\(index)",
                    position: port.sourceDevicePosition,
                    port: port
                ))
            }
        }
        for (index, port) in input.ports.filter({ $0.mediaType == .audio }).enumerated()
            where seenPorts.insert(ObjectIdentifier(port)).inserted {
            candidates.append(Candidate(
                id: "dualAspect-\(Self.audioPositionName(port.sourceDevicePosition))-\(index)",
                position: port.sourceDevicePosition,
                port: port
            ))
        }

        var connected: [Connected] = []
        for candidate in candidates {
            let output = AVCaptureAudioDataOutput()
            guard session.canAddOutput(output) else { continue }
            session.addOutputWithNoConnections(output)
            let connection = AVCaptureConnection(inputPorts: [candidate.port], output: output)
            guard session.canAddConnection(connection) else {
                session.removeOutput(output)
                continue
            }
            session.addConnection(connection)
            connected.append(Connected(
                candidate: candidate,
                output: output,
                queue: DispatchQueue(label: "com.taption.shotguide.dualaspect.audio.\(candidate.id)")
            ))
        }

        let snapshots = connected.map { route in
            DualAspectAudioRouteSnapshot(
                id: route.candidate.id,
                label: Self.audioPositionName(route.candidate.position),
                position: Self.cameraPosition(route.candidate.position),
                channelCount: route.candidate.port.formatDescription.flatMap {
                    CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame
                }.map { Int($0) } ?? 1
            )
        }
        let plan = DualAspectAudioRoutingPlan(routes: snapshots)
        let routes = connected.map { route in
            let role: DualCaptureAudioRole
            if route.candidate.id == plan.verticalRouteID,
               route.candidate.id == plan.horizontalRouteID {
                role = .aggregate
            } else if route.candidate.id == plan.verticalRouteID {
                role = .frontCamera
            } else if route.candidate.id == plan.horizontalRouteID {
                role = .backCamera
            } else {
                role = .unused
            }
            return ConfiguredDualCaptureAudioRoute(
                descriptor: DualCaptureAudioRouteDescriptor(
                    routeID: route.candidate.id,
                    role: role,
                    sourcePosition: Self.audioPositionName(route.candidate.position)
                ),
                port: route.candidate.port,
                output: route.output,
                queue: route.queue
            )
        }
        audioRoutingPlan = plan
        audioRoutes = routes
        CameraDiagnostics.shared.record("dual_aspect_audio_routes_configured", fields: [
            "candidate_count": String(candidates.count),
            "connected_count": String(routes.count),
            "mode": plan.mode.rawValue,
            "fallback_reason": plan.fallbackReason?.rawValue ?? "none",
            "vertical_route": plan.verticalRouteID ?? "none",
            "horizontal_route": plan.horizontalRouteID ?? "none",
            "unused_routes": plan.unusedRouteIDs.joined(separator: ","),
            "routes": routes.map {
                "\($0.descriptor.routeID)|\($0.descriptor.sourcePosition)|\($0.descriptor.role.rawValue)"
            }.joined(separator: ";")
        ])
        return routes
    }

    private func installAudioWaveformDelegate() {
        guard audioInput != nil, let audioWaveformMeter, !audioRoutes.isEmpty else {
            audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
            delegates.removeAll()
            return
        }
        let audioDelegates = audioRoutes.map { route in
            DualCaptureSampleBufferDelegate(
                side: nil,
                audioRouteID: route.descriptor.routeID,
                audioWaveformMeter: audioWaveformMeter,
                audioWaveformRouteID: waveformRouteID(for: route.descriptor),
                audioWaveformLabel: waveformLabel(for: route.descriptor),
                audioWaveformIsShared: waveformIsShared(route.descriptor)
            )
        }
        delegates = audioDelegates.map { $0 as NSObject }
        for (route, delegate) in zip(audioRoutes, audioDelegates) {
            route.output.setSampleBufferDelegate(delegate, queue: route.queue)
        }
    }

    private func waveformRouteID(for descriptor: DualCaptureAudioRouteDescriptor) -> String {
        "dualAspect.\(descriptor.role.rawValue).\(descriptor.routeID)"
    }

    private func waveformLabel(for descriptor: DualCaptureAudioRouteDescriptor) -> String {
        switch descriptor.role {
        case .frontCamera: "Vertical"
        case .backCamera: "Horizontal"
        case .aggregate: "Shared"
        case .unused: "Unused"
        }
    }

    private func waveformIsShared(_ descriptor: DualCaptureAudioRouteDescriptor) -> Bool {
        descriptor.role == .aggregate
            || (audioRoutingPlan.verticalRouteID == descriptor.routeID
                && audioRoutingPlan.horizontalRouteID == descriptor.routeID)
    }

    private static func cameraPosition(
        _ position: AVCaptureDevice.Position
    ) -> CameraCore.CameraPosition? {
        switch position {
        case .front: .front
        case .back: .back
        default: nil
        }
    }

    private static func audioPositionName(
        _ position: AVCaptureDevice.Position
    ) -> String {
        switch position {
        case .front: "front"
        case .back: "back"
        case .unspecified: "unspecified"
        @unknown default: "unknown"
        }
    }

    private func removeAudioGraph() {
        audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
        session.beginConfiguration()
        for route in audioRoutes where session.outputs.contains(where: { $0 === route.output }) {
            session.removeOutput(route.output)
        }
        if let audioInput,
           session.inputs.contains(where: { $0 === audioInput }) {
            session.removeInput(audioInput)
        }
        session.commitConfiguration()
        audioInput = nil
        audioRoutes.removeAll()
        audioRoutingPlan = DualAspectAudioRoutingPlan(routes: [])
        delegates.removeAll()
    }

    private func addConnection(
        input: AVCaptureDeviceInput,
        output: AVCaptureVideoDataOutput,
        rotationAngle: CGFloat
    ) throws -> AVCaptureConnection {
        guard let port = input.ports.first(where: { $0.mediaType == .video }) else {
            throw CaptureError.unsupported("독립 센서 비디오 포트를 찾을 수 없습니다.")
        }
        let connection = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(connection) else {
            throw CaptureError.unsupported("독립 센서 preview connection을 구성할 수 없습니다.")
        }
        if connection.isVideoRotationAngleSupported(rotationAngle) {
            connection.videoRotationAngle = rotationAngle
        }
        session.addConnection(connection)
        return connection
    }

    private func refreshSensorOrientationResolutions() {
        orientationEpoch &+= 1
        if let device = verticalInput?.device {
            let sensor = sensorOrientationRegistry.snapshot(
                device: device,
                orientationEpoch: orientationEpoch
            )
            verticalSensorDriver.setOrientationResolution(CameraOrientationResolution(
                sensor: sensor,
                canvas: Self.outputCanvas(for: verticalOrientation),
                mirror: verticalMirror,
                physicalOrientation: physicalOrientation,
                previewRotationDegrees: sensorRotationOverrides[sensorRole(for: device)]
                    ?? (usesHorizonLevelRotation
                        ? sensor.previewAngle
                        : Double(rotationAngle)),
                captureRotationDegrees: sensorRotationOverrides[sensorRole(for: device)]
                    ?? (usesHorizonLevelRotation
                        ? sensor.captureAngle
                        : Double(rotationAngle)),
                orientationEpoch: orientationEpoch
            ))
        }
        if let device = horizontalInput?.device {
            let sensor = sensorOrientationRegistry.snapshot(
                device: device,
                orientationEpoch: orientationEpoch
            )
            horizontalSensorDriver.setOrientationResolution(CameraOrientationResolution(
                sensor: sensor,
                canvas: Self.outputCanvas(for: horizontalOrientation),
                mirror: horizontalMirror,
                physicalOrientation: physicalOrientation,
                previewRotationDegrees: sensorRotationOverrides[sensorRole(for: device)]
                    ?? (usesHorizonLevelRotation
                        ? sensor.previewAngle
                        : Double(rotationAngle)),
                captureRotationDegrees: sensorRotationOverrides[sensorRole(for: device)]
                    ?? (usesHorizonLevelRotation
                        ? sensor.captureAngle
                        : Double(rotationAngle)),
                orientationEpoch: orientationEpoch
            ))
        }
    }

    private func sensorRole(for device: AVCaptureDevice) -> MultiCameraRole {
        switch device.deviceType {
        case .builtInUltraWideCamera: return .backUltraWide
        case .builtInTelephotoCamera: return .backTelephoto
        case .builtInTrueDepthCamera: return .front
        default: return device.position == .front ? .front : .backWide
        }
    }

    private struct ConfiguredFormat {
        let resolution: CaptureVideoResolution
        let frameRate: Double
        let formatID: String?
        let fallbackReason: String?
    }

    private static func outputCanvas(
        for orientation: CameraPhysicalOrientation
    ) -> CameraModeOutputCanvas {
        switch orientation {
        case .portrait, .portraitUpsideDown: .portrait
        case .landscapeLeft, .landscapeRight: .landscape
        }
    }

    private func configureFormat(
        _ device: AVCaptureDevice,
        resolution: CaptureVideoResolution,
        frameRate: Double,
        pane: DualAspectPreviewPane
    ) throws -> ConfiguredFormat {
        let candidates = device.formats.filter(\.isMultiCamSupported)
        guard !candidates.isEmpty else {
            throw CaptureError.unsupported("선택한 렌즈가 다중 카메라 비디오 포맷을 지원하지 않습니다.")
        }
        let requestedFrameRate = Self.normalizedFrameRate(
            frameRate,
            for: device,
            resolution: resolution,
            pane: pane,
            physicalOrientation: physicalOrientation
        )
        let outputResolution: (AVCaptureDevice.Format) -> CaptureVideoResolution = { format in
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return CaptureVideoResolution(
                width: Int(dimensions.width),
                height: Int(dimensions.height)
            ).maximumAspectCrop(
                portrait: pane == .vertical,
                deviceOrientation: self.physicalOrientation
            )
        }
        let resolutionCandidates = candidates.filter { format in
            resolution.isAutomatic || Self.canProvideOutput(
                outputResolution(format),
                requested: resolution
            )
        }
        let fpsCandidates = resolutionCandidates.filter {
            $0.videoSupportedFrameRateRanges.contains {
                $0.minFrameRate <= requestedFrameRate && $0.maxFrameRate >= requestedFrameRate
            }
        }
        let exactCandidates = fpsCandidates.isEmpty ? resolutionCandidates : fpsCandidates
        let candidate = exactCandidates.sorted { lhs, rhs in
            let leftOutput = outputResolution(lhs)
            let rightOutput = outputResolution(rhs)
            if resolution.isAutomatic {
                if leftOutput.pixelCount != rightOutput.pixelCount {
                    return leftOutput.pixelCount > rightOutput.pixelCount
                }
            } else if leftOutput.pixelCount != rightOutput.pixelCount {
                return leftOutput.pixelCount < rightOutput.pixelCount
            }
            let left = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            let leftPixels = Int64(left.width) * Int64(left.height)
            let rightPixels = Int64(right.width) * Int64(right.height)
            if leftPixels != rightPixels { return leftPixels > rightPixels }
            return Self.maximumFrameRate(for: lhs) > Self.maximumFrameRate(for: rhs)
        }.first ?? candidates.sorted { lhs, rhs in
            let requestedPixels = resolution.isAutomatic
                ? Int64.max
                : Int64(max(resolution.width, 1)) * Int64(max(resolution.height, 1))
            let leftOutput = outputResolution(lhs)
            let rightOutput = outputResolution(rhs)
            let leftPixels = Int64(leftOutput.pixelCount)
            let rightPixels = Int64(rightOutput.pixelCount)
            if requestedPixels == Int64.max {
                if leftPixels != rightPixels { return leftPixels > rightPixels }
                return Self.maximumFrameRate(for: lhs) > Self.maximumFrameRate(for: rhs)
            }
            let leftDistance = abs(leftPixels - requestedPixels)
            let rightDistance = abs(rightPixels - requestedPixels)
            if leftDistance != rightDistance { return leftDistance < rightDistance }
            return Self.maximumFrameRate(for: lhs) > Self.maximumFrameRate(for: rhs)
        }.first
        guard let candidate else {
            throw CaptureError.unsupported("선택한 렌즈의 비디오 포맷을 구성할 수 없습니다.")
        }
        let appliedFrameRate = Self.clampedFrameRate(requestedFrameRate, for: candidate)
        let dimensions = CMVideoFormatDescriptionGetDimensions(candidate.formatDescription)
        let sourceOutputResolution = outputResolution(candidate)
        let appliedResolution = resolution.isAutomatic
            ? sourceOutputResolution
            : (Self.canProvideOutput(sourceOutputResolution, requested: resolution)
                ? resolution
                : sourceOutputResolution)
        let formatIndex = device.formats.firstIndex { $0 === candidate }
        let maximumFrameRate = candidate.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        let formatID = formatIndex.map {
            "format-\($0)-\(dimensions.width)x\(dimensions.height)-\(maximumFrameRate)"
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = candidate
        let duration = CMTime(value: 1, timescale: CMTimeScale(max(1, Int(appliedFrameRate.rounded()))))
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        guard device.activeFormat === candidate else {
            throw CaptureError.configurationFailed(
                "\(device.localizedName)의 activeFormat 적용 결과가 요청 포맷과 다릅니다."
            )
        }
        let actualFrameRate = CMTimeGetSeconds(device.activeVideoMinFrameDuration)
        let readbackFrameRate = actualFrameRate.isFinite && actualFrameRate > 0
            ? 1 / actualFrameRate
            : appliedFrameRate
        var fallbackReasons: [String] = []
        if resolutionCandidates.isEmpty || fpsCandidates.isEmpty {
            fallbackReasons.append(
                "\(device.localizedName) format/FPS fallback: requested=\(resolution.rawValue)@\(requestedFrameRate), applied=\(appliedResolution.rawValue)@\(readbackFrameRate)"
            )
        }
        if frameRate > 0,
           abs(readbackFrameRate - frameRate) > 0.01,
           fpsCandidates.contains(where: { $0 === candidate }) {
            fallbackReasons.append(
                "\(device.localizedName) FPS fallback: requested=\(frameRate), applied=\(readbackFrameRate)"
            )
        }
        return ConfiguredFormat(
            resolution: appliedResolution,
            frameRate: readbackFrameRate,
            formatID: formatID,
            fallbackReason: fallbackReasons.isEmpty ? nil : fallbackReasons.joined(separator: "; ")
        )
    }

    private static func clampedFrameRate(
        _ requested: Double,
        for format: AVCaptureDevice.Format
    ) -> Double {
        let ranges = format.videoSupportedFrameRateRanges
            .sorted { $0.minFrameRate < $1.minFrameRate }
        guard let first = ranges.first else { return max(1, requested) }
        if ranges.contains(where: {
            $0.minFrameRate <= requested && requested <= $0.maxFrameRate
        }) {
            return requested
        }
        if requested < first.minFrameRate { return first.minFrameRate }
        return ranges.last?.maxFrameRate ?? max(1, requested)
    }

    private static func maximumFrameRate(for format: AVCaptureDevice.Format) -> Double {
        format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
    }

    private static func normalizedFrameRate(
        _ requested: Double,
        for device: AVCaptureDevice,
        resolution: CaptureVideoResolution,
        pane: DualAspectPreviewPane,
        physicalOrientation: CameraPhysicalOrientation
    ) -> Double {
        guard requested.isFinite, requested > 0 else {
            let candidates = device.formats
                .filter { format in
                    guard format.isMultiCamSupported else { return false }
                guard !resolution.isAutomatic else { return true }
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                    let outputResolution = CaptureVideoResolution(
                        width: Int(dimensions.width),
                        height: Int(dimensions.height)
                    ).maximumAspectCrop(
                        portrait: pane == .vertical,
                        deviceOrientation: physicalOrientation
                    )
                    return canProvideOutput(outputResolution, requested: resolution)
                }
            let maximumPixelCount = candidates.map { format in
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return Int64(dimensions.width) * Int64(dimensions.height)
            }.max() ?? Int64(0)
            return candidates
                .filter {
                    let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                    return Int64(dimensions.width) * Int64(dimensions.height) == maximumPixelCount
                }
                .map(Self.maximumFrameRate)
                .filter { $0.isFinite && $0 > 0 }
                .max() ?? 30
        }
        return requested
    }

    private static func canProvideOutput(
        _ source: CaptureVideoResolution,
        requested: CaptureVideoResolution
    ) -> Bool {
        guard !requested.isAutomatic else { return true }
        return max(source.width, source.height) >= max(requested.width, requested.height)
            && min(source.width, source.height) >= min(requested.width, requested.height)
    }

    private func restoreFormat(
        _ format: AVCaptureDevice.Format,
        minimumDuration: CMTime,
        maximumDuration: CMTime,
        on device: AVCaptureDevice
    ) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        device.activeVideoMinFrameDuration = minimumDuration
        device.activeVideoMaxFrameDuration = maximumDuration
    }

    private func discoverPhysicalDevices() -> [AVCaptureDevice] {
        CameraHardwareDiscovery.discoverVideoDevices(
            position: .unspecified,
            deviceTypes: CameraHardwareDiscovery.videoDeviceTypes,
            physicalOnly: true
        )
    }

    private func makeTakeDirectory() throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/DualAspectCaptures", isDirectory: true)
        let directory = root.appendingPathComponent("Take-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

private final class DualAspectSampleBufferDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let driver: CameraSensorDriver
    private let side: DualCaptureCameraSide
    private let recorder: DualCaptureRecordingCoordinator

    init(driver: CameraSensorDriver, side: DualCaptureCameraSide, recorder: DualCaptureRecordingCoordinator) {
        self.driver = driver
        self.side = side
        self.recorder = recorder
        super.init()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        driver.captureOutput(output, didOutput: sampleBuffer, from: connection)
        recorder.appendVideo(sampleBuffer, side: side)
    }
}
