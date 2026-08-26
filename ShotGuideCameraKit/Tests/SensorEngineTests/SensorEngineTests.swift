import XCTest
import CameraCore
@testable import SensorEngine

final class SensorEngineTests: XCTestCase {
    func testClampsCaptureSettingsToObservedHardware() {
        let capability = CaptureCapability(supportsRAW: false, supportsProRes: false, supportsHDR: false, supportsAudio: true)
        let snapshot = SensorCapabilitySnapshot(capability: capability, minimumExposureEV: -2, maximumExposureEV: 2, maximumZoomFactor: 4, supportedFrameRates: [24, 30, 60], maximumWidth: 3840, maximumHeight: 2160)
        var settings = CaptureSettings(mode: .video, zoomFactor: 10, exposureEV: 6, frameRate: 50, width: 8_000, height: 6_000, photoCodec: .raw, videoCodec: .proRes422, hdrEnabled: true)
        settings = snapshot.clamped(settings)
        XCTAssertEqual(settings.zoomFactor, 4)
        XCTAssertEqual(settings.exposureEV, 2)
        XCTAssertEqual(settings.frameRate, 60)
        XCTAssertEqual(settings.width, 3_840)
        XCTAssertEqual(settings.photoCodec, .heif)
        XCTAssertEqual(settings.videoCodec, .hevc)
        XCTAssertFalse(settings.hdrEnabled)
    }

    func testLensSelectionRequiresRequestedPosition() throws {
        let lenses = [CameraLens(id: "back-wide", position: .back, kind: .wide)]
        let planner = SensorConfigurationPlanner()
        XCTAssertEqual(try planner.selectLens(id: nil, position: .back, from: lenses).id, "back-wide")
        XCTAssertThrowsError(try planner.selectLens(id: nil, position: .front, from: lenses))
        XCTAssertThrowsError(try planner.selectLens(id: "missing", position: .back, from: lenses))
    }
}
