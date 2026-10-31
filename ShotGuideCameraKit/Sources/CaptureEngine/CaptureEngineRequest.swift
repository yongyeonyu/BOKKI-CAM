/// ENGV2ACT01: what the app asks the engine for. Platform-neutral, so the plan and its
/// change set are host-tested; the actor (`CaptureEngine`, iOS) turns it into a session.
///
/// CRITFL1005: dimensions and frame rate are requirements, not hints. When the device has
/// no format that meets them the engine fails with `unsupportedFormat` and the app falls
/// back to the current service; it never picks a smaller format.
public enum EngineCaptureMode: String, CaseIterable, Sendable {
    case photo
    case video
}

public enum EngineCameraPosition: String, CaseIterable, Sendable {
    case back
    case front
}

public struct EngineDimensions: Hashable, Sendable, CustomStringConvertible {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var description: String { "\(width)x\(height)" }
}

public struct CaptureEngineRequest: Equatable, Sendable {
    public var mode: EngineCaptureMode
    public var position: EngineCameraPosition
    /// `AVCaptureDevice.uniqueID` of the lens (the app's `lensID`); nil = the wide camera
    /// at `position`.
    public var deviceID: String?
    /// Photo mode: the photo size the user chose (nil = the device's largest for the format).
    public var photoDimensions: EngineDimensions?
    /// Video mode: the recorded size and rate the user chose. Photo mode: the preview format
    /// is chosen by `photoDimensions` and the rate stays at the device default.
    public var videoDimensions: EngineDimensions?
    public var frameRate: Int
    public var includesAudio: Bool
    /// True while a frame-bus consumer (scopes, analysis) is registered.
    public var deliversFrames: Bool
    /// Automatic night on this lens (NIGHTAUTO1027).
    public var automaticNight: Bool

    public init(
        mode: EngineCaptureMode,
        position: EngineCameraPosition,
        deviceID: String?,
        photoDimensions: EngineDimensions? = nil,
        videoDimensions: EngineDimensions? = nil,
        frameRate: Int = 30,
        includesAudio: Bool = false,
        deliversFrames: Bool = false,
        automaticNight: Bool = false
    ) {
        self.mode = mode
        self.position = position
        self.deviceID = deviceID
        self.photoDimensions = photoDimensions
        self.videoDimensions = videoDimensions
        self.frameRate = frameRate
        self.includesAudio = includesAudio
        self.deliversFrames = deliversFrames
        self.automaticNight = automaticNight
    }

    public var lensID: String { "\(position.rawValue).\(deviceID ?? "wide")" }

    /// The outputs this request needs. Photo mode keeps a movie output off, so the photo
    /// graph never carries the encoder; video mode keeps the photo output for stills while
    /// recording (the current service does the same).
    public var outputs: Set<EngineOutput> {
        var outputs: Set<EngineOutput> = [.preview, .photo]
        if mode == .video {
            outputs.insert(.movieFile)
            if includesAudio { outputs.insert(.audioData) }
        }
        if deliversFrames { outputs.insert(.videoData) }
        return outputs
    }

    public func formatKey() -> String {
        switch mode {
        case .photo: "photo:\(photoDimensions?.description ?? "max")"
        case .video: "video:\(videoDimensions?.description ?? "default")@\(frameRate)"
        }
    }

    public func graphRequest() -> SingleCameraGraphRequest {
        SingleCameraGraphRequest(lensID: lensID, formatKey: formatKey(), outputs: outputs, requiresStoppedRunning: false)
    }
}

public enum CaptureEngineError: Error, Equatable, Sendable, CustomStringConvertible {
    case notAuthorized
    case noDevice(String)
    case unsupportedFormat(String)
    case cannotAdd(String)
    case commitFailed(String)
    case notRunning(String)
    case busy(String)
    case captureFailed(String)

    public var description: String {
        switch self {
        case .notAuthorized: "not_authorized"
        case .noDevice(let lens): "no_device:\(lens)"
        case .unsupportedFormat(let reason): "unsupported_format:\(reason)"
        case .cannotAdd(let what): "cannot_add:\(what)"
        case .commitFailed(let reason): "commit_failed:\(reason)"
        case .notRunning(let reason): "not_running:\(reason)"
        case .busy(let what): "busy:\(what)"
        case .captureFailed(let reason): "capture_failed:\(reason)"
        }
    }
}

/// Picks the device format for a request from plain facts, so the choice is host-tested.
public struct EngineFormatCandidate: Equatable, Sendable {
    public let index: Int
    public let dimensions: EngineDimensions
    public let maxPhotoDimensions: [EngineDimensions]
    public let maxFrameRate: Double
    public let isFullRange: Bool
    public let isVideoBinned: Bool

    public init(index: Int, dimensions: EngineDimensions, maxPhotoDimensions: [EngineDimensions], maxFrameRate: Double, isFullRange: Bool, isVideoBinned: Bool) {
        self.index = index
        self.dimensions = dimensions
        self.maxPhotoDimensions = maxPhotoDimensions
        self.maxFrameRate = maxFrameRate
        self.isFullRange = isFullRange
        self.isVideoBinned = isVideoBinned
    }
}

public struct EngineFormatChoice: Equatable, Sendable {
    public let candidate: EngineFormatCandidate
    /// Photo mode: the photo size to set as `maxPhotoDimensions`.
    public let photoDimensions: EngineDimensions?
    /// True when the requested photo size does not exist on this lens and the lens's
    /// largest size was used (hardware limit, recorded as requested vs applied).
    public let photoSizeLimitedByDevice: Bool
}

public enum EngineFormatSelector {
    /// Photo: the format whose photo sizes include the requested one (the lens's largest
    /// when it has no such size), preferring full range, unbinned, then the smallest video
    /// size (lightest preview).
    /// Video: exactly the requested size, at least the requested rate, preferring full range
    /// and unbinned. Nil means unsupported — never a smaller size or a lower rate.
    public static func select(_ request: CaptureEngineRequest, from candidates: [EngineFormatCandidate]) -> EngineFormatChoice? {
        let rateOK = { (c: EngineFormatCandidate) in c.maxFrameRate >= Double(request.frameRate) - 0.01 }
        switch request.mode {
        case .photo:
            let usable = candidates.filter(rateOK)
            let largest = usable.flatMap(\.maxPhotoDimensions).max { $0.width * $0.height < $1.width * $1.height }
            let available = request.photoDimensions.map { wanted in usable.contains { $0.maxPhotoDimensions.contains(wanted) } } ?? false
            guard let target = available ? request.photoDimensions : largest else { return nil }
            guard let best = usable.filter({ $0.maxPhotoDimensions.contains(target) })
                .min(by: { rank($0).lexicographicallyPrecedes(rank($1)) }) else { return nil }
            return EngineFormatChoice(candidate: best, photoDimensions: target,
                                      photoSizeLimitedByDevice: request.photoDimensions != nil && !available)
        case .video:
            guard let size = request.videoDimensions,
                  let best = candidates.filter({ $0.dimensions == size && rateOK($0) })
                    .min(by: { rank($0).lexicographicallyPrecedes(rank($1)) }) else { return nil }
            return EngineFormatChoice(candidate: best, photoDimensions: best.maxPhotoDimensions.max { $0.width * $0.height < $1.width * $1.height }, photoSizeLimitedByDevice: false)
        }
    }

    private static func rank(_ candidate: EngineFormatCandidate) -> [Int] {
        [candidate.isFullRange ? 0 : 1,
         candidate.isVideoBinned ? 1 : 0,
         candidate.dimensions.width * candidate.dimensions.height,
         candidate.index]
    }
}
