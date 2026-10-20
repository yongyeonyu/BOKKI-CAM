import CameraContracts
import CoreMedia
import CoreVideo

public struct MultiCameraSensorVideoFormat: Equatable, Sendable {
    public let id: String
    public let width: Int
    public let height: Int
    public let frameRateRanges: [SensorFrameRateRange]
    public let isBinned: Bool
    public let deviceOrder: Int

    public init(
        id: String,
        width: Int,
        height: Int,
        frameRateRanges: [SensorFrameRateRange],
        isBinned: Bool,
        deviceOrder: Int
    ) {
        self.id = id
        self.width = max(1, width)
        self.height = max(1, height)
        self.frameRateRanges = frameRateRanges
        self.isBinned = isBinned
        self.deviceOrder = max(0, deviceOrder)
    }

    public var pixelCount: Int64 { Int64(width) * Int64(height) }
    public var maximumFrameRate: Double { frameRateRanges.map(\.maximum).max() ?? 0 }

    public func matches(_ resolution: MultiCameraCaptureResolution) -> Bool {
        max(width, height) == max(resolution.width, resolution.height)
            && min(width, height) == min(resolution.width, resolution.height)
    }
}

public struct MultiCameraSharedSensorFormatPlan: Equatable, Sendable {
    public let formatID: String
    public let sourceResolution: MultiCameraCaptureResolution
    public let sourceFrameRate: Double
    public let frontOutputResolution: MultiCameraCaptureResolution
    public let frontOutputFrameRate: Double
    public let backOutputResolution: MultiCameraCaptureResolution
    public let backOutputFrameRate: Double

    public init(
        formatID: String,
        sourceResolution: MultiCameraCaptureResolution,
        sourceFrameRate: Double,
        frontOutputResolution: MultiCameraCaptureResolution,
        frontOutputFrameRate: Double,
        backOutputResolution: MultiCameraCaptureResolution,
        backOutputFrameRate: Double
    ) {
        self.formatID = formatID
        self.sourceResolution = sourceResolution
        self.sourceFrameRate = sourceFrameRate
        self.frontOutputResolution = frontOutputResolution
        self.frontOutputFrameRate = frontOutputFrameRate
        self.backOutputResolution = backOutputResolution
        self.backOutputFrameRate = backOutputFrameRate
    }
}

public enum MultiCameraVideoFormatPolicy {
    private static let standardVideoOptionFrameRates = [24.0, 25.0, 30.0, 60.0]
    private static let dualAspectVideoOptionFrameRates = [24.0, 25.0, 30.0, 48.0, 50.0, 60.0, 120.0, 240.0]

    public static func matchingFormats(
        _ formats: [MultiCameraSensorVideoFormat],
        width: Int,
        height: Int,
        frameRate: Double
    ) -> [MultiCameraSensorVideoFormat] {
        guard frameRate.isFinite, frameRate > 0 else { return [] }
        let resolution = MultiCameraCaptureResolution(width: width, height: height)
        return formats
            .filter { format in
                format.matches(resolution)
                    && format.frameRateRanges.contains { $0.contains(frameRate) }
            }
            .sorted { lhs, rhs in
                let leftExcess = max(0, lhs.maximumFrameRate - frameRate)
                let rightExcess = max(0, rhs.maximumFrameRate - frameRate)
                if leftExcess != rightExcess { return leftExcess < rightExcess }
                if lhs.isBinned != rhs.isBinned { return lhs.isBinned }
                return lhs.deviceOrder < rhs.deviceOrder
            }
    }

    public static func videoOptionsSnapshot(
        frontFormats: [MultiCameraSensorVideoFormat],
        backFormats: [MultiCameraSensorVideoFormat]
    ) -> MultiCameraVideoOptionsSnapshot {
        let frontResolutions = videoOptionResolutions(for: frontFormats)
        let backResolutions = videoOptionResolutions(for: backFormats)
        let commonResolutions = MultiCameraCaptureResolution.sortedUnique(
            Set(frontResolutions).intersection(backResolutions)
        )
        let frontRates = videoOptionFrameRates(for: frontFormats)
        let backRates = videoOptionFrameRates(for: backFormats)
        let commonRates = Set(frontRates + backRates).sorted()

        return MultiCameraVideoOptionsSnapshot(
            common: videoOptions(resolutions: commonResolutions, frameRates: commonRates) { resolution, rate in
                supports(resolution, frameRate: rate, in: frontFormats)
                    && supports(resolution, frameRate: rate, in: backFormats)
            },
            front: availableVideoOptions(
                for: frontFormats,
                resolutions: frontResolutions,
                frameRates: frontRates
            ),
            back: availableVideoOptions(
                for: backFormats,
                resolutions: backResolutions,
                frameRates: backRates
            )
        )
    }

    public static func videoOptions(
        for formats: [MultiCameraSensorVideoFormat]
    ) -> [MultiCameraVideoOption] {
        availableVideoOptions(
            for: formats,
            resolutions: videoOptionResolutions(for: formats),
            frameRates: videoOptionFrameRates(for: formats)
        )
    }

    public static func dualAspectVideoOptions(
        for formats: [MultiCameraSensorVideoFormat],
        outputResolutionsByFormatID: [String: [MultiCameraCaptureResolution]]
    ) -> [MultiCameraVideoOption] {
        let options = formats.flatMap { format -> [MultiCameraVideoOption] in
            let frameRates = Set(
                dualAspectVideoOptionFrameRates + format.frameRateRanges.flatMap { [$0.minimum, $0.maximum] }
            ).filter { $0.isFinite }.sorted()
            let supportedFrameRates = frameRates.filter { frameRate in
                format.frameRateRanges.contains { $0.contains(frameRate) }
            }
            let outputResolutions = outputResolutionsByFormatID[format.id] ?? []
            return outputResolutions.flatMap { resolution in
                supportedFrameRates.map { frameRate in
                    MultiCameraVideoOption(
                        resolution: resolution,
                        frameRate: frameRate,
                        width: format.width,
                        height: format.height
                    )
                }
            }
        }

        return Array(Set(options)).sorted {
            if $0.resolution.pixelCount != $1.resolution.pixelCount {
                return $0.resolution.pixelCount < $1.resolution.pixelCount
            }
            return $0.frameRate < $1.frameRate
        }
    }

    public static func frameRate(from duration: CMTime) -> Double? {
        guard duration.isValid, duration.isNumeric, duration.seconds > 0 else { return nil }
        let value = 1 / duration.seconds
        return value.isFinite ? value : nil
    }

    public static func preferredPixelFormatTypes(hdrApplied: Bool) -> [OSType] {
        hdrApplied
            ? [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]
            : [
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                kCVPixelFormatType_32BGRA
            ]
    }

    public static func normalizedFrameRate(
        _ requested: Double,
        resolution: MultiCameraCaptureResolution,
        formats: [MultiCameraSensorVideoFormat]
    ) -> Double {
        guard requested.isFinite, requested > 0 else {
            let candidates = formats.filter { resolution.isAutomatic || $0.matches(resolution) }
            let maximumPixelCount = candidates.map(\.pixelCount).max() ?? 0
            return candidates
                .filter { $0.pixelCount == maximumPixelCount }
                .flatMap { $0.frameRateRanges.map(\.maximum) }
                .filter { $0.isFinite && $0 > 0 }
                .max() ?? 30
        }
        return requested
    }

    public static func sharedSensorPlans(
        for requested: MultiCameraCaptureConfiguration,
        formats: [MultiCameraSensorVideoFormat]
    ) -> [MultiCameraSharedSensorFormatPlan] {
        let frontResolutionRequest = requested.resolution(for: .front)
        let backResolutionRequest = requested.resolution(for: .back)
        let frontRequestedFrameRate = max(1, normalizedFrameRate(
            requested.frameRate(for: .front),
            resolution: frontResolutionRequest,
            formats: formats
        ))
        let backRequestedFrameRate = max(1, normalizedFrameRate(
            requested.frameRate(for: .back),
            resolution: backResolutionRequest,
            formats: formats
        ))
        let requestedSourceFrameRate = max(frontRequestedFrameRate, backRequestedFrameRate)
        let manualResolutions = [frontResolutionRequest, backResolutionRequest].filter { !$0.isAutomatic }
        let sourceResolutionRequest = manualResolutions.max {
            Int64(max($0.width, 1)) * Int64(max($0.height, 1))
                < Int64(max($1.width, 1)) * Int64(max($1.height, 1))
        }
        let exactFormats = sourceResolutionRequest.map { resolution in
            formats.filter { $0.matches(resolution) }
        } ?? []
        let requestedPixelCount = sourceResolutionRequest.map {
            Int64(max($0.width, 1)) * Int64(max($0.height, 1))
        } ?? 0
        let orderedFormats = (exactFormats.isEmpty
            ? formats
            : exactFormats + formats.filter { format in
                format.pixelCount <= requestedPixelCount
                    && !exactFormats.contains { $0.id == format.id }
            })
            .sorted { lhs, rhs in
                if let sourceResolutionRequest {
                    let lhsExact = lhs.matches(sourceResolutionRequest)
                    let rhsExact = rhs.matches(sourceResolutionRequest)
                    if lhsExact != rhsExact { return lhsExact }
                }
                if lhs.pixelCount != rhs.pixelCount { return lhs.pixelCount > rhs.pixelCount }
                if lhs.maximumFrameRate != rhs.maximumFrameRate {
                    return lhs.maximumFrameRate > rhs.maximumFrameRate
                }
                if lhs.isBinned != rhs.isBinned { return !lhs.isBinned }
                return lhs.deviceOrder < rhs.deviceOrder
            }

        return orderedFormats.flatMap { format in
            frameRateCandidates(for: format, atOrBelow: requestedSourceFrameRate).map { sourceFrameRate in
                let sourceResolution = MultiCameraCaptureResolution(width: format.width, height: format.height)
                return MultiCameraSharedSensorFormatPlan(
                    formatID: format.id,
                    sourceResolution: sourceResolution,
                    sourceFrameRate: sourceFrameRate,
                    frontOutputResolution: sharedOutputResolution(
                        requested: frontResolutionRequest,
                        source: sourceResolution
                    ),
                    frontOutputFrameRate: min(
                        clampedFrameRate(frontRequestedFrameRate, for: format),
                        sourceFrameRate
                    ),
                    backOutputResolution: sharedOutputResolution(
                        requested: backResolutionRequest,
                        source: sourceResolution
                    ),
                    backOutputFrameRate: min(
                        clampedFrameRate(backRequestedFrameRate, for: format),
                        sourceFrameRate
                    )
                )
            }
        }
    }

    public static func rankedFallbacks(
        for requested: MultiCameraCaptureConfiguration,
        options: [MultiCameraVideoOption]
    ) -> [MultiCameraVideoOption] {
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

        let requestedPixels = requested.resolution.pixelCount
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

    private static func videoOptionResolutions(
        for formats: [MultiCameraSensorVideoFormat]
    ) -> [MultiCameraCaptureResolution] {
        MultiCameraCaptureResolution.sortedUnique(formats.lazy.filter {
            max($0.width, $0.height) >= 1_920 && min($0.width, $0.height) >= 1_080
        }.map { MultiCameraCaptureResolution(width: $0.width, height: $0.height) })
    }

    private static func videoOptionFrameRates(
        for formats: [MultiCameraSensorVideoFormat]
    ) -> [Double] {
        // A format's lower bound is often 1 fps; only rates a camera is actually run at are offered.
        Set(standardVideoOptionFrameRates + formats.flatMap { format in
            format.frameRateRanges.flatMap { [$0.minimum, $0.maximum] }
        }.filter { $0.isFinite && $0 >= 24 }).sorted()
    }

    private static func videoOptions(
        resolutions: [MultiCameraCaptureResolution],
        frameRates: [Double],
        isSupported: (MultiCameraCaptureResolution, Double) -> Bool
    ) -> [MultiCameraVideoOption] {
        resolutions.flatMap { resolution in
            frameRates.compactMap { frameRate in
                guard isSupported(resolution, frameRate) else { return nil }
                return MultiCameraVideoOption(
                    resolution: resolution,
                    frameRate: frameRate,
                    width: resolution.width,
                    height: resolution.height
                )
            }
        }
    }

    private static func availableVideoOptions(
        for formats: [MultiCameraSensorVideoFormat],
        resolutions: [MultiCameraCaptureResolution],
        frameRates: [Double]
    ) -> [MultiCameraVideoOption] {
        videoOptions(resolutions: resolutions, frameRates: frameRates) { resolution, rate in
            supports(resolution, frameRate: rate, in: formats)
        }
    }

    private static func supports(
        _ resolution: MultiCameraCaptureResolution,
        frameRate: Double,
        in formats: [MultiCameraSensorVideoFormat]
    ) -> Bool {
        formats.contains { format in
            format.matches(resolution)
                && format.frameRateRanges.contains { $0.contains(frameRate) }
        }
    }

    private static func frameRateCandidates(
        for format: MultiCameraSensorVideoFormat,
        atOrBelow requestedFrameRate: Double
    ) -> [Double] {
        let hasRateAtOrBelowRequest = format.frameRateRanges.contains {
            $0.minimum <= requestedFrameRate
        }
        var rates: [Double] = []
        var seenRates: Set<Double> = []
        for range in format.frameRateRanges {
            let requestedRates = [
                requestedFrameRate,
                60.0,
                50.0,
                48.0,
                30.0,
                25.0,
                24.0,
                range.minimum,
                min(range.maximum, requestedFrameRate)
            ]
            for rate in requestedRates {
                guard rate.isFinite, rate > 0,
                      format.frameRateRanges.contains(where: { $0.contains(rate) }),
                      rate <= requestedFrameRate || !hasRateAtOrBelowRequest,
                      seenRates.insert(rate).inserted else { continue }
                rates.append(rate)
            }
        }
        return rates.sorted(by: >)
    }

    private static func clampedFrameRate(
        _ requested: Double,
        for format: MultiCameraSensorVideoFormat
    ) -> Double {
        let ranges = format.frameRateRanges.sorted { $0.minimum < $1.minimum }
        guard let first = ranges.first else { return max(1, requested) }
        if ranges.contains(where: { $0.contains(requested) }) { return requested }
        if requested < first.minimum { return first.minimum }
        return ranges.last?.maximum ?? max(1, requested)
    }

    private static func sharedOutputResolution(
        requested: MultiCameraCaptureResolution,
        source: MultiCameraCaptureResolution
    ) -> MultiCameraCaptureResolution {
        guard !requested.isAutomatic else { return source }
        let sourceLong = max(source.width, source.height)
        let sourceShort = min(source.width, source.height)
        let requestedLong = max(requested.width, requested.height)
        let requestedShort = min(requested.width, requested.height)
        guard sourceLong >= requestedLong, sourceShort >= requestedShort else { return source }
        return requested
    }
}
