import Testing
@testable import CameraPreviewCore

@Test func previewPoolKeepsItsExistingBoundWithoutExternalConsumers() {
    #expect(CameraPreviewBufferPoolPolicy.maximumBufferCount(
        minimumBufferCount: 1, requestedMaximumBufferCount: 6,
        retainedHistoryBufferCount: 6) == 8)
}

@Test func previewPoolIncludesPortraitRendererLeasesWithoutIncreasingWarmBuffers() {
    #expect(CameraPreviewBufferPoolPolicy.maximumBufferCount(
        minimumBufferCount: 1, requestedMaximumBufferCount: 4,
        retainedHistoryBufferCount: 6, retainedConsumerBufferCount: 5) == 13)
}

@Test func previewPoolAlwaysBoundsCallerSuppliedCounts() {
    #expect(CameraPreviewBufferPoolPolicy.maximumBufferCount(
        minimumBufferCount: .max, requestedMaximumBufferCount: .max,
        retainedHistoryBufferCount: .max, retainedConsumerBufferCount: .max) == 33)
    #expect(CameraPreviewBufferPoolPolicy.maximumBufferCount(
        minimumBufferCount: .min, requestedMaximumBufferCount: .min,
        retainedHistoryBufferCount: .min, retainedConsumerBufferCount: .min) == 2)
}

// LOGFILM1122: the take's grading pool has a ceiling.

@Test func liveGradePoolStaysNearItsMemoryBudgetAtFourK() {
    let tenBit420 = CameraPreviewBufferPoolPolicy.bitsPerPixel(tenBit: true, chromaSamplesPerFourPixels: 1)
    let tenBit422 = CameraPreviewBufferPoolPolicy.bitsPerPixel(tenBit: true, chromaSamplesPerFourPixels: 2)
    #expect(tenBit420 == 24)
    #expect(tenBit422 == 32)
    #expect(CameraPreviewBufferPoolPolicy.bitsPerPixel(tenBit: false, chromaSamplesPerFourPixels: 1) == 12)

    let uhd420 = CameraPreviewBufferPoolPolicy.liveGradeAllocationThreshold(
        width: 3840, height: 2160, bitsPerPixel: tenBit420, warmBufferCount: 4)
    let uhd422 = CameraPreviewBufferPoolPolicy.liveGradeAllocationThreshold(
        width: 3840, height: 2160, bitsPerPixel: tenBit422, warmBufferCount: 4)
    // About 25 MB and 33 MB a frame: 16 and 12 frames, never more than 400 MB.
    #expect(uhd420 == 16)
    #expect(uhd422 == 12)
    #expect(uhd422 * 3840 * 2160 * tenBit422 / 8 <= 400 * 1_024 * 1_024)
}

@Test func liveGradePoolAlwaysLeavesRoomAboveItsWarmBuffers() {
    // A frame too large for the budget still gets its warm buffers and two more.
    #expect(CameraPreviewBufferPoolPolicy.liveGradeAllocationThreshold(
        width: 8064, height: 6048, bitsPerPixel: 64, warmBufferCount: 6) == 8)
    // A small frame is capped, not given hundreds.
    #expect(CameraPreviewBufferPoolPolicy.liveGradeAllocationThreshold(
        width: 1280, height: 720, bitsPerPixel: 12, warmBufferCount: 4) == 16)
    #expect(CameraPreviewBufferPoolPolicy.liveGradeAllocationThreshold(
        width: 0, height: -5, bitsPerPixel: 0, warmBufferCount: 0) == 16)
}
