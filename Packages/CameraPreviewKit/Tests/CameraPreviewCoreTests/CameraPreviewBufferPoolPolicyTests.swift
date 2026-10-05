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
