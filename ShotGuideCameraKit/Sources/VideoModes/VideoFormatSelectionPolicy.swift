import CameraContracts
import CameraHardwareKit

public struct VideoFormatSelectionRequest: Equatable, Sendable {
    public let targetWidth: Int?
    public let targetHeight: Int?
    public let requestedFrameRate: Double
    public let wantsHDR: Bool
    public let requiresMultiCam: Bool
    public let requiresExactDimensions: Bool

    public init(
        targetWidth: Int?,
        targetHeight: Int?,
        requestedFrameRate: Double,
        wantsHDR: Bool,
        requiresMultiCam: Bool,
        requiresExactDimensions: Bool
    ) {
        self.targetWidth = targetWidth
        self.targetHeight = targetHeight
        self.requestedFrameRate = requestedFrameRate
        self.wantsHDR = wantsHDR
        self.requiresMultiCam = requiresMultiCam
        self.requiresExactDimensions = requiresExactDimensions
    }
}

public struct VideoFormatSelection: Equatable, Sendable {
    public let deviceOrder: Int
    public let selectedFrameRate: Double
    public let bestAvailableFrameRate: Double

    init(deviceOrder: Int, selectedFrameRate: Double, bestAvailableFrameRate: Double) {
        self.deviceOrder = deviceOrder
        self.selectedFrameRate = selectedFrameRate
        self.bestAvailableFrameRate = bestAvailableFrameRate
    }
}

public enum VideoFormatSelectionPolicy {
    public static func requiresExactFullSensorVideoFormat(
        width: Int,
        height: Int,
        for mode: CameraMode,
        enhancedMicrophoneEnabled: Bool
    ) -> Bool {
        width == 4_032
            && height == 3_024
            && !(mode == .video && enhancedMicrophoneEnabled)
    }

    public static func select(
        from formats: [CameraDeviceVideoFormatFacts],
        request: VideoFormatSelectionRequest
    ) -> VideoFormatSelection? {
        let candidates = formats.compactMap { format -> Candidate? in
            guard !request.requiresMultiCam || format.supportsMultiCam else { return nil }
            let requestedRate = request.requestedFrameRate > 0
                ? request.requestedFrameRate
                : format.frameRateRanges.map(\.maximumFrameRate).max() ?? 30
            guard let frameRate = nearestSupportedFrameRate(
                requested: requestedRate,
                ranges: format.frameRateRanges
            ) else {
                return nil
            }
            if request.requiresExactDimensions {
                guard format.width == request.targetWidth,
                      format.height == request.targetHeight,
                      format.frameRateRanges.contains(where: {
                          $0.minimumFrameRate <= request.requestedFrameRate
                              && request.requestedFrameRate <= $0.maximumFrameRate
                      }) else {
                    return nil
                }
            }
            return Candidate(format: format, frameRate: frameRate)
        }
        guard !candidates.isEmpty else { return nil }

        let minimumRequestedRate = request.requestedFrameRate > 0
            ? request.requestedFrameRate
            : 30
        let frameRateEligible = candidates.filter {
            $0.frameRate >= minimumRequestedRate - 0.01
        }
        let eligible = frameRateEligible.isEmpty ? candidates : frameRateEligible
        guard let selected = eligible.min(by: { isPreferred($0, over: $1, request: request) }) else {
            return nil
        }
        return VideoFormatSelection(
            deviceOrder: selected.format.deviceOrder,
            selectedFrameRate: selected.frameRate,
            bestAvailableFrameRate: eligible.map(\.frameRate).max() ?? 0
        )
    }

    public static func nearestSupportedFrameRate(
        requested: Double,
        ranges: [CameraDeviceFrameRateRange]
    ) -> Double? {
        guard requested.isFinite, requested > 0 else { return nil }
        let validRanges = ranges.filter {
            $0.minimumFrameRate.isFinite
                && $0.maximumFrameRate.isFinite
                && $0.minimumFrameRate >= 0
                && $0.maximumFrameRate >= $0.minimumFrameRate
                && $0.maximumFrameRate > 0
        }
        guard !validRanges.isEmpty else { return nil }
        if validRanges.contains(where: {
            $0.minimumFrameRate <= requested && requested <= $0.maximumFrameRate
        }) {
            return requested
        }
        let lowerRates = validRanges
            .filter { $0.minimumFrameRate <= requested }
            .map { min(requested, $0.maximumFrameRate) }
        return lowerRates.max() ?? validRanges.map(\.minimumFrameRate).min()
    }

    private static func isPreferred(
        _ lhs: Candidate,
        over rhs: Candidate,
        request: VideoFormatSelectionRequest
    ) -> Bool {
        let lhsScore = score(lhs.format, request: request)
        let rhsScore = score(rhs.format, request: request)
        if lhsScore != rhsScore { return lhsScore < rhsScore }
        let lhsRateDistance = abs(lhs.frameRate - request.requestedFrameRate)
        let rhsRateDistance = abs(rhs.frameRate - request.requestedFrameRate)
        if lhsRateDistance != rhsRateDistance { return lhsRateDistance < rhsRateDistance }
        return lhs.frameRate > rhs.frameRate
    }

    private static func score(
        _ format: CameraDeviceVideoFormatFacts,
        request: VideoFormatSelectionRequest
    ) -> Int64 {
        let pixels = Int64(format.width) * Int64(format.height)
        let targetPixels: Int64? = if let width = request.targetWidth, let height = request.targetHeight {
            Int64(width) * Int64(height)
        } else {
            nil
        }
        let resolutionPenalty = targetPixels.map { abs(pixels - $0) } ?? -pixels
        let hdrPenalty: Int64 = request.wantsHDR && !format.supportsHDR ? 100_000_000 : 0
        return resolutionPenalty + hdrPenalty
    }

    private struct Candidate {
        let format: CameraDeviceVideoFormatFacts
        let frameRate: Double
    }
}
