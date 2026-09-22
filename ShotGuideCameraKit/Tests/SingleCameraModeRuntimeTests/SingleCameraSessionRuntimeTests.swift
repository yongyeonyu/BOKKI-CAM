#if os(iOS)
@preconcurrency import AVFoundation
import XCTest
@testable import SingleCameraModeRuntime

@MainActor
final class SingleCameraSessionRuntimeTests: XCTestCase {
    func testRequestingCurrentSessionFamilyPreservesIdentity() {
        let runtime = SingleCameraSessionRuntime()
        let original = runtime.session

        XCTAssertFalse(runtime.replaceSessionIfNeeded(multiCam: false))
        XCTAssertTrue(runtime.session === original)
    }

    func testMultiCamFamilyReplacementWhenSupported() throws {
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw XCTSkip("MultiCam session family is not supported on this device.")
        }

        let runtime = SingleCameraSessionRuntime()
        let original = runtime.session

        XCTAssertTrue(runtime.replaceSessionIfNeeded(multiCam: true))
        XCTAssertTrue(runtime.session is AVCaptureMultiCamSession)
        XCTAssertFalse(runtime.session === original)
        XCTAssertFalse(runtime.replaceSessionIfNeeded(multiCam: true))
    }

    func testTearDownActiveGraphPreservesIdentityAndIsIdempotent() throws {
        let runtime = SingleCameraSessionRuntime()
        let activeSession = runtime.session
        let output = AVCaptureVideoDataOutput()

        activeSession.beginConfiguration()
        guard activeSession.canAddOutput(output) else {
            activeSession.commitConfiguration()
            throw XCTSkip("Video data output is unavailable in this environment.")
        }
        activeSession.addOutput(output)
        activeSession.commitConfiguration()
        XCTAssertTrue(activeSession.outputs.contains(where: { $0 === output }))

        runtime.tearDownActiveGraph()
        XCTAssertTrue(runtime.session === activeSession)
        XCTAssertTrue(activeSession.controls.isEmpty)
        XCTAssertTrue(activeSession.connections.isEmpty)
        XCTAssertTrue(activeSession.outputs.isEmpty)
        XCTAssertTrue(activeSession.inputs.isEmpty)

        runtime.tearDownActiveGraph()
        XCTAssertTrue(runtime.session === activeSession)
        XCTAssertTrue(activeSession.outputs.isEmpty)
    }

    func testRecreateSessionPreservingFamilyUsesFreshIdentityAndClearsOldGraph() throws {
        let runtime = SingleCameraSessionRuntime()
        let oldSession = runtime.session
        let output = AVCaptureVideoDataOutput()

        oldSession.beginConfiguration()
        guard oldSession.canAddOutput(output) else {
            oldSession.commitConfiguration()
            throw XCTSkip("Video data output is unavailable in this environment.")
        }
        oldSession.addOutput(output)
        oldSession.commitConfiguration()

        let replacement = runtime.recreateSessionPreservingFamily()

        XCTAssertFalse(replacement === oldSession)
        XCTAssertTrue(runtime.session === replacement)
        XCTAssertFalse(replacement is AVCaptureMultiCamSession)
        XCTAssertTrue(oldSession.controls.isEmpty)
        XCTAssertTrue(oldSession.connections.isEmpty)
        XCTAssertTrue(oldSession.outputs.isEmpty)
        XCTAssertTrue(oldSession.inputs.isEmpty)
        XCTAssertTrue(replacement.outputs.isEmpty)
        XCTAssertTrue(replacement.inputs.isEmpty)
    }

    func testRepeatedFreshSessionRecreationKeepsRetiredSessionsBounded() {
        let runtime = SingleCameraSessionRuntime()

        for _ in 0..<5 {
            let oldSession = runtime.session
            let replacement = runtime.recreateSessionPreservingFamily()
            XCTAssertFalse(replacement === oldSession)
            XCTAssertTrue(runtime.session === replacement)
        }

        XCTAssertEqual(runtime.retiredSessionGenerationCount, 3)
    }

    func testRetiredSessionRetentionIsBoundedToThreeGenerations() throws {
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw XCTSkip("MultiCam session family is not supported on this device.")
        }

        let runtime = SingleCameraSessionRuntime()

        for family in [true, false, true] {
            XCTAssertTrue(runtime.replaceSessionIfNeeded(multiCam: family))
        }
        XCTAssertEqual(runtime.retiredSessionGenerationCount, 3)

        XCTAssertTrue(runtime.replaceSessionIfNeeded(multiCam: false))
        XCTAssertEqual(runtime.retiredSessionGenerationCount, 3)
    }
}
#endif
