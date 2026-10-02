import CameraContracts
import MultiCameraModeRuntime
import XCTest

final class MultiCameraSessionConfigurationPolicyTests: XCTestCase {
    private func configuration(
        resolution: MultiCameraCaptureResolution = .hd1080,
        front: MultiCameraCaptureResolution = .uhd4K,
        back: MultiCameraCaptureResolution = .uhd4K,
        fps: Double = 30, hdr: Bool = false,
        processing: MultiCameraPreviewProcessingMode = .hardwareOnly,
        main: DualCaptureCameraSide = .back
    ) -> MultiCameraCaptureConfiguration {
        .init(resolution: resolution, frameRate: fps,
              frontResolution: front, frontFrameRate: fps,
              backResolution: back, backFrameRate: fps,
              codec: .hevc, hdrEnabled: hdr, processingMode: processing, mainPane: main)
    }

    func testLayoutAndUnusedGlobalResolutionDoNotRestartConcreteStreams() {
        let applied = configuration()
        let requested = configuration(resolution: .uhd4K, main: .front)
        XCTAssertNotEqual(applied, requested)
        XCTAssertTrue(MultiCameraSessionConfigurationPolicy.canRetain(
            applied: applied, requested: requested, constrained: requested))
    }

    func testChangingOneStreamOrEncodingCannotRetainOldConfiguration() {
        let applied = configuration()
        for requested in [configuration(front: .hd1080), configuration(back: .hd1080),
                          configuration(fps: 60), configuration(hdr: true),
                          configuration(processing: .softwareAndHardware)] {
            XCTAssertFalse(MultiCameraSessionConfigurationPolicy.canRetain(
                applied: applied, requested: requested, constrained: requested))
        }
    }

    func testAutomaticNegotiationAndPressureReductionMustReconfigure() {
        let applied = configuration()
        let automatic = configuration(front: .automatic)
        XCTAssertFalse(MultiCameraSessionConfigurationPolicy.canRetain(
            applied: applied, requested: automatic, constrained: automatic))
        XCTAssertFalse(MultiCameraSessionConfigurationPolicy.canRetain(
            applied: applied, requested: applied, constrained: configuration(fps: 24)))
        XCTAssertFalse(MultiCameraSessionConfigurationPolicy.canRetain(
            applied: applied, requested: configuration(fps: .nan), constrained: applied))
    }
    func testNegotiatedAutomaticIntentRequiresExplicitPermissionAndUnchangedIntent() {
        let applied = configuration()
        let automatic = configuration(front: .automatic, back: .automatic, fps: 0)
        let moved = configuration(front: .automatic, back: .automatic, fps: 0, main: .front)
        XCTAssertTrue(MultiCameraSessionConfigurationPolicy.canRetain(
            applied: applied, requested: moved, constrained: moved,
            previousRequested: automatic, allowAutomaticReuse: true))
        XCTAssertFalse(MultiCameraSessionConfigurationPolicy.canRetain(
            applied: applied, requested: moved, constrained: moved,
            previousRequested: automatic, allowAutomaticReuse: false))
        XCTAssertFalse(MultiCameraSessionConfigurationPolicy.canRetain(
            applied: applied, requested: moved, constrained: moved,
            previousRequested: applied, allowAutomaticReuse: true))
        XCTAssertFalse(MultiCameraSessionConfigurationPolicy.canRetain(
            applied: applied, requested: moved, constrained: configuration(front: .hd1080),
            previousRequested: automatic, allowAutomaticReuse: true))
    }

}
