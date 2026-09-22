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

    func testHorizonLockGravityProjectionAndCardinalNormalization() {
        XCTAssertNil(HorizonLockGravityRoll.rollRadians(gravityX: 0.01, gravityY: 0.01))
        XCTAssertNil(HorizonLockGravityRoll.rollRadians(
            gravityX: 0.01,
            gravityY: 0.01,
            outageSeconds: 0
        ))
        XCTAssertEqual(
            HorizonLockSensorCardinalEstimator.cardinalDegrees(for: -.pi),
            180
        )
    }

    func testHorizonLockActivationKeepsPortraitAndLandscapeCardinalBases() {
        for requested in [0.0, 90.0, -90.0] {
            XCTAssertEqual(
                HorizonLockFrameOrientation.latchedBaseRotationDegrees(
                    requested: requested,
                    current: 0,
                    isRunning: false,
                    usesOrientationReference: false
                ),
                requested
            )
        }
    }

    func testHorizonLockRunningFullTurnKeepsItsActivationBase() {
        XCTAssertEqual(
            HorizonLockFrameOrientation.latchedBaseRotationDegrees(
                requested: 0,
                current: 90,
                isRunning: true,
                usesOrientationReference: false
            ),
            90
        )
        XCTAssertEqual(
            HorizonLockFrameOrientation.latchedBaseRotationDegrees(
                requested: -90,
                current: 0,
                isRunning: true,
                usesOrientationReference: true
            ),
            -90
        )
    }

    func testHorizonLockGyroFreeRunIsBoundedUnlessExplicitlyUnbounded() {
        var bounded = HorizonLockRollEstimator()
        var unbounded = HorizonLockRollEstimator()
        unbounded.unboundedGyroFreeRun = true

        for index in 0...8 {
            let timestamp = Double(index) * 0.125
            let gravity = SIMD3<Double>(0, 0, -1)
            let rate = SIMD3<Double>(0, 0, 1)
            _ = bounded.update(
                timestamp: timestamp,
                quaternion: nil,
                gravity: gravity,
                rotationRate: rate
            )
            _ = unbounded.update(
                timestamp: timestamp,
                quaternion: nil,
                gravity: gravity,
                rotationRate: rate
            )
        }

        XCTAssertEqual(bounded.rollRadians, 0.5, accuracy: 0.000_001)
        XCTAssertEqual(bounded.lastGravityGate, .tooFlat)
        XCTAssertEqual(unbounded.rollRadians, 1.0, accuracy: 0.000_001)
    }
}
