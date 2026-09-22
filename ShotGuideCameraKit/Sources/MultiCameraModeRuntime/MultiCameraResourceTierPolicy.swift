import CameraContracts
import DeviceHealthKit

/// Applies the resource tier to a requested dual-camera video configuration.
///
/// This policy only transforms immutable configuration values. Session setup,
/// resource observation, and fallback reporting remain the caller's concern.
public enum MultiCameraResourceTierPolicy {
    public static func constrainedConfiguration(
        _ configuration: MultiCameraCaptureConfiguration,
        decision: ResourceDecision
    ) -> MultiCameraCaptureConfiguration {
        if configuration.performancePolicy == .manual {
            return configuration
        }

        let resolution: MultiCameraCaptureResolution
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
                : lowerQuality(configuration.encodingQuality, ceiling: .balanced)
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
        let frontResolution = constrainedResolution(
            configuration.resolution(for: .front),
            tier: decision.tier,
            preserveFormat: preserveFormat
        )
        let backResolution = constrainedResolution(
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

        return MultiCameraCaptureConfiguration(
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
        _ resolution: MultiCameraCaptureResolution,
        tier: CaptureResourceTier,
        preserveFormat: Bool
    ) -> MultiCameraCaptureResolution {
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
}
