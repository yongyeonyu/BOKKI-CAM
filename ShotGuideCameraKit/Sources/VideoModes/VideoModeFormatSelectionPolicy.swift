import CameraHardwareKit

public struct SlowMotionVideoFormatSelection: Equatable, Sendable {
    public let deviceOrder: Int
    public let effectiveFrameRate: Double

    init(deviceOrder: Int, effectiveFrameRate: Double) {
        self.deviceOrder = deviceOrder
        self.effectiveFrameRate = effectiveFrameRate
    }
}

public struct CinematicVideoFormatSelectionRequest: Equatable, Sendable {
    public let targetWidth: Int?
    public let targetHeight: Int?
    public let requestedFrameRate: Double
    public let requestedZoomFactor: Double
    public let displayVideoZoomFactorMultiplier: Double
    public let wantsHDR: Bool

    public init(
        targetWidth: Int?,
        targetHeight: Int?,
        requestedFrameRate: Double,
        requestedZoomFactor: Double,
        displayVideoZoomFactorMultiplier: Double,
        wantsHDR: Bool
    ) {
        self.targetWidth = targetWidth
        self.targetHeight = targetHeight
        self.requestedFrameRate = requestedFrameRate
        self.requestedZoomFactor = requestedZoomFactor
        self.displayVideoZoomFactorMultiplier = displayVideoZoomFactorMultiplier
        self.wantsHDR = wantsHDR
    }
}

public struct SpatialVideoFormatSelectionRequest: Equatable, Sendable {
    public let targetWidth: Int?
    public let targetHeight: Int?
    public let prefersLargestRaster: Bool
    public let wantsHDR: Bool

    public init(
        targetWidth: Int?,
        targetHeight: Int?,
        prefersLargestRaster: Bool,
        wantsHDR: Bool
    ) {
        self.targetWidth = targetWidth
        self.targetHeight = targetHeight
        self.prefersLargestRaster = prefersLargestRaster
        self.wantsHDR = wantsHDR
    }
}

/// Selects native video formats for mode-specific capture policies. Results
/// retain the device-order index so the app can apply the matching AVFoundation
/// format from the same native format array.
public enum VideoModeFormatSelectionPolicy {
    public static func supportsSlowMotion(
        from formats: [CameraDeviceVideoFormatFacts],
        requestedFrameRate: Double
    ) -> Bool {
        let targetFrameRate = max(120, requestedFrameRate)
        return formats.contains { format in
            format.frameRateRanges.contains { range in
                range.maximumFrameRate >= 120
                    && range.minimumFrameRate <= targetFrameRate
            }
        }
    }

    public static func selectSlowMotion(
        from formats: [CameraDeviceVideoFormatFacts],
        requestedFrameRate: Double,
        requiresFullSensorFormat: Bool
    ) -> SlowMotionVideoFormatSelection? {
        let targetFrameRate = max(120, requestedFrameRate)
        let candidates = formats.compactMap { format -> SlowMotionCandidate? in
            guard !format.frameRateRanges.isEmpty else { return nil }
            if requiresFullSensorFormat,
               format.width != 4_032 || format.height != 3_024 {
                return nil
            }
            let exact = format.frameRateRanges.first {
                $0.minimumFrameRate <= targetFrameRate
                    && targetFrameRate <= $0.maximumFrameRate
            }
            let fallback = format.frameRateRanges
                .filter { $0.maximumFrameRate >= 120 }
                .max {
                    min($0.maximumFrameRate, targetFrameRate)
                        < min($1.maximumFrameRate, targetFrameRate)
                }
            guard let range = exact ?? fallback else { return nil }
            return SlowMotionCandidate(
                selection: SlowMotionVideoFormatSelection(
                    deviceOrder: format.deviceOrder,
                    effectiveFrameRate: min(targetFrameRate, range.maximumFrameRate)
                ),
                pixelCount: pixelCount(format)
            )
        }
        return candidates.sorted { lhs, rhs in
            if lhs.selection.effectiveFrameRate != rhs.selection.effectiveFrameRate {
                return lhs.selection.effectiveFrameRate > rhs.selection.effectiveFrameRate
            }
            return lhs.pixelCount > rhs.pixelCount
        }.first?.selection
    }

    public static func selectCinematic(
        from formats: [CameraDeviceVideoFormatFacts],
        request: CinematicVideoFormatSelectionRequest
    ) -> Int? {
        let requestedFrameRate = request.requestedFrameRate > 0
            ? request.requestedFrameRate
            : 30
        let zoomMultiplier = VideoZoomPolicy.normalizedDisplayMultiplier(
            request.displayVideoZoomFactorMultiplier
        )
        let candidates = formats.filter {
            $0.supportsCinematicVideo && $0.cinematicFrameRateRange != nil
        }
        return candidates.min { lhs, rhs in
            let lhsRange = lhs.cinematicFrameRateRange!
            let rhsRange = rhs.cinematicFrameRateRange!
            let lhsFPSDistance = frameRateDistance(requestedFrameRate, from: lhsRange)
            let rhsFPSDistance = frameRateDistance(requestedFrameRate, from: rhsRange)
            if lhsFPSDistance != rhsFPSDistance { return lhsFPSDistance < rhsFPSDistance }

            let lhsZoomDistance = VideoZoomPolicy.distance(
                request.requestedZoomFactor,
                from: VideoZoomRange(
                    minimum: lhs.minimumCinematicZoomFactor * zoomMultiplier,
                    maximum: lhs.maximumCinematicZoomFactor * zoomMultiplier
                )
            )
            let rhsZoomDistance = VideoZoomPolicy.distance(
                request.requestedZoomFactor,
                from: VideoZoomRange(
                    minimum: rhs.minimumCinematicZoomFactor * zoomMultiplier,
                    maximum: rhs.maximumCinematicZoomFactor * zoomMultiplier
                )
            )
            if lhsZoomDistance != rhsZoomDistance { return lhsZoomDistance < rhsZoomDistance }
            return formatScore(
                lhs,
                targetWidth: request.targetWidth,
                targetHeight: request.targetHeight,
                wantsHDR: request.wantsHDR
            ) < formatScore(
                rhs,
                targetWidth: request.targetWidth,
                targetHeight: request.targetHeight,
                wantsHDR: request.wantsHDR
            )
        }?.deviceOrder
    }

    public static func selectSpatialVideo(
        from formats: [CameraDeviceVideoFormatFacts],
        request: SpatialVideoFormatSelectionRequest
    ) -> Int? {
        let spatialFormats = formats.filter(\.supportsSpatialVideo)
        guard !spatialFormats.isEmpty else { return nil }
        let formatsAtThirtyFPS = spatialFormats.filter { format in
            format.frameRateRanges.contains {
                $0.minimumFrameRate <= 30 && $0.maximumFrameRate >= 30
            }
        }
        let candidates = formatsAtThirtyFPS.isEmpty ? spatialFormats : formatsAtThirtyFPS
        if request.prefersLargestRaster {
            return candidates.max { lhs, rhs in
                let lhsPixels = pixelCount(lhs)
                let rhsPixels = pixelCount(rhs)
                if lhsPixels != rhsPixels { return lhsPixels < rhsPixels }
                return formatScore(
                    lhs,
                    targetWidth: nil,
                    targetHeight: nil,
                    wantsHDR: request.wantsHDR
                ) < formatScore(
                    rhs,
                    targetWidth: nil,
                    targetHeight: nil,
                    wantsHDR: request.wantsHDR
                )
            }?.deviceOrder
        }
        return candidates.min { lhs, rhs in
            let lhsScore = formatScore(
                lhs,
                targetWidth: request.targetWidth,
                targetHeight: request.targetHeight,
                wantsHDR: request.wantsHDR
            )
            let rhsScore = formatScore(
                rhs,
                targetWidth: request.targetWidth,
                targetHeight: request.targetHeight,
                wantsHDR: request.wantsHDR
            )
            if lhsScore != rhsScore { return lhsScore < rhsScore }
            return pixelCount(lhs) > pixelCount(rhs)
        }?.deviceOrder
    }

    private static func frameRateDistance(
        _ requestedFrameRate: Double,
        from range: CameraDeviceFrameRateRange
    ) -> Double {
        abs(
            min(max(requestedFrameRate, range.minimumFrameRate), range.maximumFrameRate)
                - requestedFrameRate
        )
    }

    private static func formatScore(
        _ format: CameraDeviceVideoFormatFacts,
        targetWidth: Int?,
        targetHeight: Int?,
        wantsHDR: Bool
    ) -> Int64 {
        let pixels = pixelCount(format)
        let targetPixels: Int64? = if let targetWidth, let targetHeight {
            Int64(targetWidth) * Int64(targetHeight)
        } else {
            nil
        }
        let resolutionPenalty = targetPixels.map { abs(pixels - $0) } ?? -pixels
        let hdrPenalty: Int64 = wantsHDR && !format.supportsHDR ? 100_000_000 : 0
        return resolutionPenalty + hdrPenalty
    }

    private static func pixelCount(_ format: CameraDeviceVideoFormatFacts) -> Int64 {
        Int64(format.width) * Int64(format.height)
    }

    private struct SlowMotionCandidate {
        let selection: SlowMotionVideoFormatSelection
        let pixelCount: Int64
    }
}
