import CoreGraphics
import Foundation

public struct CameraPreviewProcessingCadence: Equatable, Sendable {
    public let maximumFramesPerSecond: Double
    public let analysisSampleStride: Int
    public let segmentationSampleStride: Int
    public let maximumSegmentationDimension: CGFloat
    public let maximumDrawableDimension: CGFloat?

    init(
        maximumFramesPerSecond: Double,
        analysisSampleStride: Int,
        segmentationSampleStride: Int,
        maximumSegmentationDimension: CGFloat,
        maximumDrawableDimension: CGFloat? = nil
    ) {
        self.maximumFramesPerSecond = maximumFramesPerSecond
        self.analysisSampleStride = analysisSampleStride
        self.segmentationSampleStride = segmentationSampleStride
        self.maximumSegmentationDimension = maximumSegmentationDimension
        self.maximumDrawableDimension = maximumDrawableDimension
    }

    public func drawableSize(bounds: CGSize, scale: CGFloat) -> CGSize {
        let native = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let nativeDimension = max(native.width, native.height)
        let dimensionLimit = maximumDrawableDimension ?? nativeDimension
        let factor = min(1, dimensionLimit / max(1, nativeDimension))
        return CGSize(
            width: max(1, (native.width * factor).rounded(.down)),
            height: max(1, (native.height * factor).rounded(.down))
        )
    }

    public var minimumFrameInterval: TimeInterval {
        1 / max(1, maximumFramesPerSecond)
    }

    public func acceptsFrame(
        at uptime: TimeInterval,
        nextEligibleUptime: inout TimeInterval?
    ) -> Bool {
        let interval = minimumFrameInterval
        guard let deadline = nextEligibleUptime else {
            nextEligibleUptime = uptime + interval
            return true
        }
        guard uptime + interval * 0.1 >= deadline else { return false }
        if uptime - deadline > interval {
            nextEligibleUptime = uptime + interval
        } else {
            nextEligibleUptime = deadline + interval
        }
        return true
    }

    /// PORHEAT1030c: the same cadence with a lower frame-rate ceiling (Portrait preview).
    public func limitingFramesPerSecond(_ limit: Double) -> CameraPreviewProcessingCadence {
        CameraPreviewProcessingCadence(
            maximumFramesPerSecond: min(maximumFramesPerSecond, max(1, limit)),
            analysisSampleStride: analysisSampleStride,
            segmentationSampleStride: segmentationSampleStride,
            maximumSegmentationDimension: maximumSegmentationDimension,
            maximumDrawableDimension: maximumDrawableDimension
        )
    }

    public func samplesSegmentation(frameIndex: Int) -> Bool {
        guard frameIndex > 0 else { return false }
        return (frameIndex - 1) % max(1, segmentationSampleStride) == 0
    }

    public static func resolve(
        thermalState: ProcessInfo.ThermalState,
        lowPowerMode: Bool
    ) -> CameraPreviewProcessingCadence {
        switch thermalState {
        case .critical:
            CameraPreviewProcessingCadence(
                maximumFramesPerSecond: 10,
                analysisSampleStride: 10,
                segmentationSampleStride: 1,
                maximumSegmentationDimension: 256,
                maximumDrawableDimension: 720
            )
        case .serious:
            CameraPreviewProcessingCadence(
                maximumFramesPerSecond: 24,
                analysisSampleStride: 12,
                segmentationSampleStride: 1,
                maximumSegmentationDimension: 320,
                maximumDrawableDimension: 960
            )
        case .fair:
            CameraPreviewProcessingCadence(
                maximumFramesPerSecond: 30,
                analysisSampleStride: 8,
                segmentationSampleStride: 1,
                maximumSegmentationDimension: 448,
                maximumDrawableDimension: 1440
            )
        case .nominal:
            lowPowerMode
                ? CameraPreviewProcessingCadence(
                    maximumFramesPerSecond: 20,
                    analysisSampleStride: 5,
                    segmentationSampleStride: 1,
                    maximumSegmentationDimension: 384,
                    maximumDrawableDimension: 1280
                )
                : CameraPreviewProcessingCadence(
                    maximumFramesPerSecond: 30,
                    analysisSampleStride: 6,
                    segmentationSampleStride: 1,
                    maximumSegmentationDimension: 512
                )
        @unknown default:
            CameraPreviewProcessingCadence(
                maximumFramesPerSecond: 15,
                analysisSampleStride: 6,
                segmentationSampleStride: 1,
                maximumSegmentationDimension: 320
            )
        }
    }
}
