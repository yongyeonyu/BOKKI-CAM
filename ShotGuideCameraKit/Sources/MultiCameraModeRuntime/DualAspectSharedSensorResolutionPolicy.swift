import Foundation

public struct DualAspectSharedSensorCandidate: Equatable, Sendable {
    public let sourceResolution: MultiCameraCaptureResolution
    public let verticalCropResolution: MultiCameraCaptureResolution
    public let horizontalCropResolution: MultiCameraCaptureResolution
    public let maximumFrameRate: Double

    public init(
        sourceResolution: MultiCameraCaptureResolution,
        verticalCropResolution: MultiCameraCaptureResolution,
        horizontalCropResolution: MultiCameraCaptureResolution,
        maximumFrameRate: Double
    ) {
        self.sourceResolution = sourceResolution
        self.verticalCropResolution = verticalCropResolution
        self.horizontalCropResolution = horizontalCropResolution
        self.maximumFrameRate = maximumFrameRate
    }
}

public enum DualAspectSharedSensorResolutionPolicy {
    public static func selectSourceResolution(
        candidates: [DualAspectSharedSensorCandidate],
        requestedVerticalResolution: MultiCameraCaptureResolution,
        requestedHorizontalResolution: MultiCameraCaptureResolution,
        verticalFrameRate: Double,
        horizontalFrameRate: Double
    ) -> MultiCameraCaptureResolution {
        let cropCapable = candidates.filter { candidate in
            canProvide(candidate.verticalCropResolution, requested: requestedVerticalResolution)
                && canProvide(candidate.horizontalCropResolution, requested: requestedHorizontalResolution)
        }
        let requestedFrameRate = [verticalFrameRate, horizontalFrameRate]
            .filter { $0.isFinite && $0 > 0 }
            .max() ?? 0
        let frameRateCapable = cropCapable.filter {
            requestedFrameRate <= 0 || $0.maximumFrameRate >= requestedFrameRate
        }
        let hasManualOutput = !requestedVerticalResolution.isAutomatic
            || !requestedHorizontalResolution.isAutomatic

        if hasManualOutput, !cropCapable.isEmpty {
            let selectionPool = frameRateCapable.isEmpty ? cropCapable : frameRateCapable
            return selectionPool.min { lhs, rhs in
                let lhsPixelCount = pixelCount(lhs.sourceResolution)
                let rhsPixelCount = pixelCount(rhs.sourceResolution)
                if lhsPixelCount != rhsPixelCount { return lhsPixelCount < rhsPixelCount }
                return lhs.maximumFrameRate > rhs.maximumFrameRate
            }?.sourceResolution ?? .automatic
        }

        let fallbackPool = cropCapable.isEmpty ? candidates : cropCapable
        return fallbackPool.max { lhs, rhs in
            let lhsPixelCount = pixelCount(lhs.sourceResolution)
            let rhsPixelCount = pixelCount(rhs.sourceResolution)
            if lhsPixelCount != rhsPixelCount { return lhsPixelCount < rhsPixelCount }
            return lhs.maximumFrameRate < rhs.maximumFrameRate
        }?.sourceResolution ?? .automatic
    }

    private static func canProvide(
        _ crop: MultiCameraCaptureResolution,
        requested: MultiCameraCaptureResolution
    ) -> Bool {
        guard !requested.isAutomatic else { return true }
        return max(crop.width, crop.height) >= max(requested.width, requested.height)
            && min(crop.width, crop.height) >= min(requested.width, requested.height)
    }

    private static func pixelCount(_ resolution: MultiCameraCaptureResolution) -> Int64 {
        Int64(resolution.width) * Int64(resolution.height)
    }
}
