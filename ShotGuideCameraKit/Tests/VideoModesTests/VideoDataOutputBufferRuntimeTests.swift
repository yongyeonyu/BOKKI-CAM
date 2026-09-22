#if os(iOS) || targetEnvironment(macCatalyst)
import AVFoundation
import XCTest
import VideoModeRuntime

final class VideoDataOutputBufferRuntimeTests: XCTestCase {
    func testAutomaticPreviewDimensionsLeavesManualDeliveryUnchanged() {
        let output = AVCaptureVideoDataOutput()
        let initialDelivery = output.deliversPreviewSizedOutputBuffers

        let readback = VideoDataOutputBufferRuntime.configure(
            to: output,
            automaticDimensions: true,
            disablePreviewSizedDelivery: false
        )

        XCTAssertTrue(readback.automaticDimensions)
        XCTAssertEqual(readback.previewSizedDelivery, initialDelivery)
    }

    func testNativeSizeDeliveryCanBeDisabledWithoutLaterRestoringIt() {
        let output = AVCaptureVideoDataOutput()

        let nativeSize = VideoDataOutputBufferRuntime.configure(
            to: output,
            automaticDimensions: false,
            disablePreviewSizedDelivery: true
        )
        let unchanged = VideoDataOutputBufferRuntime.configure(
            to: output,
            automaticDimensions: false,
            disablePreviewSizedDelivery: false
        )

        XCTAssertFalse(nativeSize.automaticDimensions)
        XCTAssertFalse(nativeSize.previewSizedDelivery)
        XCTAssertFalse(unchanged.previewSizedDelivery)
    }
}
#endif
