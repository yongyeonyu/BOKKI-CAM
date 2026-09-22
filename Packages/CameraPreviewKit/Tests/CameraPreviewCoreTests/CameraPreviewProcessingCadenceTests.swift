import CoreGraphics
import Foundation
import Testing
@testable import CameraPreviewCore

@Test func previewCadenceResolvesThermalAndPowerLimits() {
    let nominal = CameraPreviewProcessingCadence.resolve(
        thermalState: .nominal,
        lowPowerMode: false
    )
    let lowPower = CameraPreviewProcessingCadence.resolve(
        thermalState: .nominal,
        lowPowerMode: true
    )
    let fair = CameraPreviewProcessingCadence.resolve(
        thermalState: .fair,
        lowPowerMode: false
    )
    let serious = CameraPreviewProcessingCadence.resolve(
        thermalState: .serious,
        lowPowerMode: false
    )
    let critical = CameraPreviewProcessingCadence.resolve(
        thermalState: .critical,
        lowPowerMode: false
    )

    #expect(nominal.maximumFramesPerSecond == 30)
    #expect(nominal.analysisSampleStride == 6)
    #expect(nominal.maximumSegmentationDimension == 512)
    #expect(nominal.maximumDrawableDimension == nil)
    #expect(lowPower.maximumFramesPerSecond == 20)
    #expect(lowPower.analysisSampleStride == 5)
    #expect(lowPower.maximumSegmentationDimension == 384)
    #expect(lowPower.maximumDrawableDimension == 1280)
    #expect(fair.maximumFramesPerSecond == 30)
    #expect(fair.analysisSampleStride == 8)
    #expect(fair.maximumSegmentationDimension == 448)
    #expect(fair.maximumDrawableDimension == 1440)
    #expect(serious.maximumFramesPerSecond == 24)
    #expect(serious.analysisSampleStride == 12)
    #expect(serious.maximumSegmentationDimension == 320)
    #expect(serious.maximumDrawableDimension == 960)
    #expect(critical.maximumFramesPerSecond == 10)
    #expect(critical.analysisSampleStride == 10)
    #expect(critical.maximumSegmentationDimension == 256)
    #expect(critical.maximumDrawableDimension == 720)
    #expect(nominal.segmentationSampleStride == 1)
    #expect(lowPower.segmentationSampleStride == 1)
    #expect(fair.segmentationSampleStride == 1)
    #expect(serious.segmentationSampleStride == 1)
    #expect(critical.segmentationSampleStride == 1)
}

@Test func previewCadenceCapsDrawableResolutionAndPreservesAspectRatio() {
    let cadence = CameraPreviewProcessingCadence.resolve(
        thermalState: .serious,
        lowPowerMode: false
    )
    let bounds = CGSize(width: 393, height: 852)
    let drawable = cadence.drawableSize(bounds: bounds, scale: 3)

    #expect(drawable.height == 960)
    #expect(abs(drawable.width / drawable.height - bounds.width / bounds.height) < 0.002)
    let processedPixelsPerSecond = Double(drawable.width * drawable.height)
        * cadence.maximumFramesPerSecond
    #expect(processedPixelsPerSecond < Double(1179 * 2556 * 30))
}

@Test func previewCadenceAcceptsFirstFrameAndThrottlesByDeadline() {
    let cadence = CameraPreviewProcessingCadence.resolve(
        thermalState: .nominal,
        lowPowerMode: false
    )
    var nextEligibleUptime: TimeInterval?

    #expect(cadence.acceptsFrame(at: 10, nextEligibleUptime: &nextEligibleUptime))
    #expect(!cadence.acceptsFrame(
        at: 10 + cadence.minimumFrameInterval / 2,
        nextEligibleUptime: &nextEligibleUptime
    ))
    #expect(cadence.acceptsFrame(
        at: 10 + cadence.minimumFrameInterval * 1.01,
        nextEligibleUptime: &nextEligibleUptime
    ))

    let fair = CameraPreviewProcessingCadence.resolve(
        thermalState: .fair,
        lowPowerMode: false
    )
    var fairNextEligibleUptime: TimeInterval?
    let acceptedAtThirtyFPS = (0...30).reduce(into: 0) { count, frame in
        if fair.acceptsFrame(
            at: Double(frame) / 30,
            nextEligibleUptime: &fairNextEligibleUptime
        ) {
            count += 1
        }
    }
    #expect((30...31).contains(acceptedAtThirtyFPS))
}

@Test func previewCadenceSamplesSegmentationFromTheFirstAcceptedFrame() {
    let cadence = CameraPreviewProcessingCadence(
        maximumFramesPerSecond: 30,
        analysisSampleStride: 6,
        segmentationSampleStride: 3,
        maximumSegmentationDimension: 512
    )

    #expect(!cadence.samplesSegmentation(frameIndex: 0))
    #expect(cadence.samplesSegmentation(frameIndex: 1))
    #expect(!cadence.samplesSegmentation(frameIndex: 2))
    #expect(!cadence.samplesSegmentation(frameIndex: 3))
    #expect(cadence.samplesSegmentation(frameIndex: 4))
}

@Test func frameCopyPolicyThrottlesOnlyUnownedThermalPreviewBuffers() {
    let serious = CameraPreviewProcessingCadence.resolve(
        thermalState: .serious,
        lowPowerMode: false
    )
    var activeCadence: CameraPreviewProcessingCadence?
    var nextEligibleUptime: TimeInterval?
    var delivered = 0

    for index in 0..<300 {
        if CameraPreviewFrameCopyPolicy.thermalLimitedPreview.shouldCopyBuffer(
            isAppOwnedBuffer: false,
            cadence: serious,
            at: Double(index) / 30,
            activeCadence: &activeCadence,
            nextEligibleUptime: &nextEligibleUptime
        ) {
            delivered += 1
        }
    }
    #expect(delivered == 240)

    var bypassDeadline: TimeInterval?
    #expect(CameraPreviewFrameCopyPolicy.fullRate.shouldCopyBuffer(
        isAppOwnedBuffer: false,
        cadence: serious,
        at: 20,
        activeCadence: &activeCadence,
        nextEligibleUptime: &bypassDeadline
    ))
    #expect(bypassDeadline == nil)
    #expect(CameraPreviewFrameCopyPolicy.thermalLimitedPreview.shouldCopyBuffer(
        isAppOwnedBuffer: true,
        cadence: serious,
        at: 20,
        activeCadence: &activeCadence,
        nextEligibleUptime: &bypassDeadline
    ))
    #expect(bypassDeadline == nil)
}

@Test func frameCopyPolicyResetsDeadlineWhenCadenceChanges() {
    let serious = CameraPreviewProcessingCadence.resolve(
        thermalState: .serious,
        lowPowerMode: false
    )
    let critical = CameraPreviewProcessingCadence.resolve(
        thermalState: .critical,
        lowPowerMode: false
    )
    var activeCadence: CameraPreviewProcessingCadence? = serious
    var nextEligibleUptime: TimeInterval? = 20.2

    #expect(CameraPreviewFrameCopyPolicy.thermalLimitedPreview.shouldCopyBuffer(
        isAppOwnedBuffer: false,
        cadence: critical,
        at: 20,
        activeCadence: &activeCadence,
        nextEligibleUptime: &nextEligibleUptime
    ))
    #expect(activeCadence == critical)
    #expect(!CameraPreviewFrameCopyPolicy.thermalLimitedPreview.shouldCopyBuffer(
        isAppOwnedBuffer: false,
        cadence: critical,
        at: 20 + 1.0 / 30,
        activeCadence: &activeCadence,
        nextEligibleUptime: &nextEligibleUptime
    ))
}
