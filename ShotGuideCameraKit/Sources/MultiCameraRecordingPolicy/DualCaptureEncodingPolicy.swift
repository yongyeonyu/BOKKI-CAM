import Foundation

public struct DualCaptureVideoDimensions: Equatable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

public enum DualCaptureCodecFamily: Equatable, Sendable {
    case hevc
    case other
}

public struct DualCaptureBitratePlan: Equatable, Sendable {
    public let requestedFrontBitsPerSecond: Int
    public let requestedBackBitsPerSecond: Int
    public let appliedFrontBitsPerSecond: Int
    public let appliedBackBitsPerSecond: Int

    public var wasConstrained: Bool {
        requestedFrontBitsPerSecond != appliedFrontBitsPerSecond
            || requestedBackBitsPerSecond != appliedBackBitsPerSecond
    }

    init(
        requestedFrontBitsPerSecond: Int,
        requestedBackBitsPerSecond: Int,
        appliedFrontBitsPerSecond: Int,
        appliedBackBitsPerSecond: Int
    ) {
        self.requestedFrontBitsPerSecond = requestedFrontBitsPerSecond
        self.requestedBackBitsPerSecond = requestedBackBitsPerSecond
        self.appliedFrontBitsPerSecond = appliedFrontBitsPerSecond
        self.appliedBackBitsPerSecond = appliedBackBitsPerSecond
    }
}

public struct DualCaptureSegmentProfile: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let frameRate: Double
    public let videoBitsPerSecond: Int

    public init(width: Int, height: Int, frameRate: Double, videoBitsPerSecond: Int) {
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.videoBitsPerSecond = videoBitsPerSecond
    }
}

public enum DualCaptureSegmentProfilePlanner {
    public static let segmentDurationSeconds: TimeInterval = 3

    public static func profile(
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

public enum DualCaptureBitratePlanner {
    public static let minimumStreamBitsPerSecond = 5_000_000
    public static let maximumAggregateBitsPerSecond = 30_000_000

    public static func plan(
        frontDimensions: DualCaptureVideoDimensions,
        frontFrameRate: Double,
        backDimensions: DualCaptureVideoDimensions,
        backFrameRate: Double,
        codec: DualCaptureCodecFamily,
        bitrateMultiplier: Double,
        maximumAggregateBitsPerSecond: Int? = nil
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
        guard let maximumAggregateBitsPerSecond else {
            return DualCaptureBitratePlan(
                requestedFrontBitsPerSecond: requestedFront,
                requestedBackBitsPerSecond: requestedBack,
                appliedFrontBitsPerSecond: requestedFront,
                appliedBackBitsPerSecond: requestedBack
            )
        }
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
        dimensions: DualCaptureVideoDimensions,
        frameRate: Double,
        codec: DualCaptureCodecFamily,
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
