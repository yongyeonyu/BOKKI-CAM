import Foundation
import CoreGraphics

struct CameraPreviewProcessingCadence: Equatable {
    let maximumFramesPerSecond: Double
    let analysisSampleStride: Int
    let segmentationSampleStride: Int
    let maximumSegmentationDimension: CGFloat
    var maximumDrawableDimension: CGFloat? = nil

    func drawableSize(bounds: CGSize, scale: CGFloat) -> CGSize {
        let native = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let factor = min(1, (maximumDrawableDimension ?? max(native.width, native.height)) / max(1, max(native.width, native.height)))
        return CGSize(width: max(1, (native.width * factor).rounded(.down)), height: max(1, (native.height * factor).rounded(.down)))
    }

    var minimumFrameInterval: TimeInterval {
        1 / max(1, maximumFramesPerSecond)
    }

    func acceptsFrame(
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

    func samplesSegmentation(frameIndex: Int) -> Bool {
        guard frameIndex > 0 else { return false }
        return (frameIndex - 1) % max(1, segmentationSampleStride) == 0
    }

    static func resolve(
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
