import CoreVideo

public struct StillModeFrameRateRange: Equatable, Sendable {
    public let minimum: Double
    public let maximum: Double

    public init(minimum: Double, maximum: Double) {
        self.minimum = minimum
        self.maximum = maximum
    }
}

public struct StillPhotoDimensions: Equatable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var pixelCount: Int64 { Int64(width) * Int64(height) }
}

public struct StillPhotoFormatFacts: Equatable, Sendable {
    public let deviceOrder: Int
    public let previewWidth: Int
    public let previewHeight: Int
    public let frameRateRanges: [StillModeFrameRateRange]
    public let supportedPhotoDimensions: [StillPhotoDimensions]
    public let supportsDepth: Bool
    public let isHighPhotoQualitySupported: Bool
    public let isHighestPhotoQualitySupported: Bool
    /// The format exposes a real physical aperture range (APRPOR1017A).
    public let supportsVariableAperture: Bool

    public init(
        deviceOrder: Int,
        previewWidth: Int,
        previewHeight: Int,
        frameRateRanges: [StillModeFrameRateRange],
        supportedPhotoDimensions: [StillPhotoDimensions],
        supportsDepth: Bool,
        isHighPhotoQualitySupported: Bool,
        isHighestPhotoQualitySupported: Bool,
        supportsVariableAperture: Bool = false
    ) {
        self.deviceOrder = deviceOrder
        self.previewWidth = previewWidth
        self.previewHeight = previewHeight
        self.frameRateRanges = frameRateRanges
        self.supportedPhotoDimensions = supportedPhotoDimensions
        self.supportsDepth = supportsDepth
        self.isHighPhotoQualitySupported = isHighPhotoQualitySupported
        self.isHighestPhotoQualitySupported = isHighestPhotoQualitySupported
        self.supportsVariableAperture = supportsVariableAperture
    }
}

public struct PanoramaFormatFacts: Equatable, Sendable {
    public let deviceOrder: Int
    public let previewWidth: Int
    public let previewHeight: Int
    public let frameRateRanges: [StillModeFrameRateRange]

    public init(
        deviceOrder: Int,
        previewWidth: Int,
        previewHeight: Int,
        frameRateRanges: [StillModeFrameRateRange]
    ) {
        self.deviceOrder = deviceOrder
        self.previewWidth = previewWidth
        self.previewHeight = previewHeight
        self.frameRateRanges = frameRateRanges
    }
}

public struct PreviewDepthFormatFacts: Equatable, Sendable {
    public let deviceOrder: Int
    public let width: Int
    public let height: Int
    public let frameRateRanges: [StillModeFrameRateRange]
    public let pixelFormat: OSType

    public init(
        deviceOrder: Int,
        width: Int,
        height: Int,
        frameRateRanges: [StillModeFrameRateRange],
        pixelFormat: OSType
    ) {
        self.deviceOrder = deviceOrder
        self.width = width
        self.height = height
        self.frameRateRanges = frameRateRanges
        self.pixelFormat = pixelFormat
    }

    fileprivate var pixelCount: Int64 { Int64(width) * Int64(height) }
    fileprivate var prefersFloat32: Bool { pixelFormat == kCVPixelFormatType_DepthFloat32 }
}

public enum StillModeFormatSelectionPolicy {
    public static func selectPreviewDepthFormatDeviceOrder(
        from formats: [PreviewDepthFormatFacts],
        requestedFrameRate: Double
    ) -> Int? {
        var best: PreviewDepthFormatFacts?
        for format in formats {
            guard requestedFrameRate <= 0 || format.frameRateRanges.contains(where: {
                $0.minimum <= requestedFrameRate && $0.maximum >= requestedFrameRate
            }) else { continue }

            guard let current = best else {
                best = format
                continue
            }
            if format.pixelCount > current.pixelCount
                || (format.pixelCount == current.pixelCount && format.prefersFloat32 && !current.prefersFloat32) {
                best = format
            }
        }
        return best?.deviceOrder
    }

    public static func selectPhotoFormatDeviceOrder(
        from formats: [StillPhotoFormatFacts],
        requestedDimensions: StillPhotoDimensions,
        requiresDepth: Bool
    ) -> Int? {
        let candidates = formats.compactMap { format -> RankedPhotoFormat? in
            guard !requiresDepth || format.supportsDepth else { return nil }
            return RankedPhotoFormat(format: format)
        }
        guard !candidates.isEmpty else { return nil }

        let exact = candidates.filter {
            $0.format.supportedPhotoDimensions.contains {
                $0.width == requestedDimensions.width && $0.height == requestedDimensions.height
            }
        }
        let eligible: [RankedPhotoFormat]
        if !exact.isEmpty {
            eligible = exact
        } else {
            let targetPixels = requestedDimensions.pixelCount
            let maintainingTarget = candidates.filter { $0.maximumPhotoPixelCount >= targetPixels }
            eligible = maintainingTarget.isEmpty ? candidates : maintainingTarget
        }

        guard let best = eligible.max(by: isLessPreferred) else { return nil }
        // APRPOR1017A: a format with a physical aperture range is only chosen when it ranks
        // exactly like the best one (same quality, preview size, frame rate and photo size), so
        // the user's requested resolution and quality are never reduced for it.
        guard !best.format.supportsVariableAperture else { return best.format.deviceOrder }
        let equivalent = eligible.filter {
            $0.format.supportsVariableAperture
                && $0.photoQualityRank == best.photoQualityRank
                && $0.previewPixelCount == best.previewPixelCount
                && $0.maximumFrameRate == best.maximumFrameRate
                && $0.maximumPhotoPixelCount == best.maximumPhotoPixelCount
        }
        return (equivalent.max(by: isLessPreferred) ?? best).format.deviceOrder
    }

    public static func selectPanoramaFormatDeviceOrder(
        from formats: [PanoramaFormatFacts]
    ) -> Int? {
        let thirtyFPSFormats = formats.filter { format in
            format.frameRateRanges.contains {
                $0.minimum <= 30 && $0.maximum >= 30
            }
        }
        let candidates = thirtyFPSFormats.isEmpty ? formats : thirtyFPSFormats
        let boundedCandidates = candidates.filter { $0.previewPixelCount <= 1_920 * 1_440 }
        let eligible = boundedCandidates.isEmpty ? candidates : boundedCandidates
        return eligible.max(by: isLowerResolution)?.deviceOrder
    }

    public static func selectPhotoOutputDimensions(
        from supportedDimensions: [StillPhotoDimensions],
        requestedDimensions: StillPhotoDimensions
    ) -> StillPhotoDimensions? {
        guard let largest = supportedDimensions.max(by: { $0.pixelCount < $1.pixelCount }) else {
            return nil
        }
        if let exact = supportedDimensions.first(where: {
            $0.width == requestedDimensions.width && $0.height == requestedDimensions.height
        }) {
            return exact
        }
        let targetPixels = requestedDimensions.pixelCount
        return supportedDimensions
            .filter { $0.pixelCount <= targetPixels }
            .max { $0.pixelCount < $1.pixelCount }
            ?? supportedDimensions.min { $0.pixelCount < $1.pixelCount }
            ?? largest
    }

    private static func isLessPreferred(_ lhs: RankedPhotoFormat, _ rhs: RankedPhotoFormat) -> Bool {
        if lhs.photoQualityRank != rhs.photoQualityRank {
            return lhs.photoQualityRank < rhs.photoQualityRank
        }
        if lhs.previewPixelCount != rhs.previewPixelCount {
            return lhs.previewPixelCount < rhs.previewPixelCount
        }
        if lhs.maximumFrameRate != rhs.maximumFrameRate {
            return lhs.maximumFrameRate < rhs.maximumFrameRate
        }
        if lhs.maximumPhotoPixelCount != rhs.maximumPhotoPixelCount {
            return lhs.maximumPhotoPixelCount < rhs.maximumPhotoPixelCount
        }
        return lhs.format.deviceOrder > rhs.format.deviceOrder
    }

    private static func isLowerResolution(_ lhs: PanoramaFormatFacts, _ rhs: PanoramaFormatFacts) -> Bool {
        if lhs.previewPixelCount != rhs.previewPixelCount {
            return lhs.previewPixelCount < rhs.previewPixelCount
        }
        return lhs.deviceOrder > rhs.deviceOrder
    }
}

private struct RankedPhotoFormat {
    let format: StillPhotoFormatFacts
    let photoQualityRank: Int
    let previewPixelCount: Int64
    let maximumFrameRate: Double
    let maximumPhotoPixelCount: Int64

    init(format: StillPhotoFormatFacts) {
        self.format = format
        photoQualityRank = format.isHighestPhotoQualitySupported
            ? 2
            : format.isHighPhotoQualitySupported ? 1 : 0
        previewPixelCount = Int64(format.previewWidth) * Int64(format.previewHeight)
        maximumFrameRate = format.frameRateRanges.map(\.maximum).max() ?? 0
        maximumPhotoPixelCount = format.supportedPhotoDimensions.map(\.pixelCount).max() ?? 0
    }
}

private extension PanoramaFormatFacts {
    var previewPixelCount: Int64 { Int64(previewWidth) * Int64(previewHeight) }
}
