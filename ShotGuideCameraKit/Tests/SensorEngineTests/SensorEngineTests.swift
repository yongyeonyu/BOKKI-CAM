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

    func testHorizonLockMotionTimelineRejectsStaleExtrapolation() {
        let timeline = HorizonLockMotionTimeline()
        timeline.append(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: .pi / 6))

        XCTAssertEqual(
            timeline.rollRadians(at: 1.25, maximumExtrapolationSeconds: 0.25) ?? 0,
            .pi / 6,
            accuracy: 0.000_001
        )
        XCTAssertNil(timeline.rollRadians(at: 1.251, maximumExtrapolationSeconds: 0.25))
        XCTAssertEqual(
            timeline.rollRadians(at: 0.75, maximumExtrapolationSeconds: 0.25) ?? 0,
            .pi / 6,
            accuracy: 0.000_001
        )
        XCTAssertNil(timeline.rollRadians(at: 0.749, maximumExtrapolationSeconds: 0.25))
    }

    func testHorizonLockMotionTimelineUnwrapsBranchCut() {
        let timeline = HorizonLockMotionTimeline()
        timeline.append(HorizonLockMotionSample(
            hostTimestamp: 1,
            rollRadians: 179 * .pi / 180
        ))
        timeline.append(HorizonLockMotionSample(
            hostTimestamp: 2,
            rollRadians: -179 * .pi / 180
        ))

        XCTAssertEqual(
            timeline.rollRadians(at: 2) ?? 0,
            181 * .pi / 180,
            accuracy: 0.000_001
        )
    }

    func testHorizonLockMotionTimelineInterpolatesBetweenSamples() {
        let timeline = HorizonLockMotionTimeline()
        timeline.append(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: 0))
        timeline.append(HorizonLockMotionSample(hostTimestamp: 3, rollRadians: .pi / 2))

        XCTAssertEqual(
            timeline.rollRadians(at: 2) ?? 0,
            .pi / 4,
            accuracy: 0.000_001
        )
    }

    func testHorizonLockMotionTimelineTrimKeepsLaterSamples() {
        let timeline = HorizonLockMotionTimeline()
        timeline.append(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: .pi / 6))
        timeline.append(HorizonLockMotionSample(hostTimestamp: 2, rollRadians: .pi / 3))
        timeline.trim(before: 1.5)

        XCTAssertNil(timeline.rollRadians(at: 1.25, maximumExtrapolationSeconds: 0.25))
        XCTAssertEqual(
            timeline.rollRadians(at: 2, maximumExtrapolationSeconds: 0.25) ?? 0,
            .pi / 3,
            accuracy: 0.000_001
        )
    }

    // MARK: - HZLAND925A1 landscape roll acquisition

    /// The reported landscape failure: a phone held steadily at ~49.9 degrees.
    /// The first gravity reading must be ACQUIRED (not gated against the
    /// uninitialised 0 estimate), so the estimate becomes the real roll and the
    /// gate agrees. Pre-fix this reading was `.disagreed` and the estimate
    /// stayed at 0, producing zero correction in landscape.
    func testHZLAND925A1LandscapeHeldTiltAcquiresRealRollInsteadOfGatingToZero() throws {
        var estimator = HorizonLockRollEstimator()
        estimator.setFallbackRollRadians(.pi / 2)   // landscape +/-90 cardinal

        let tilt = 49.9
        var timestamp = 0.0
        let held = Self.gravity(rollDegrees: tilt)

        var estimate: HorizonLockRollEstimate?
        for _ in 0..<12 {
            timestamp += 1.0 / 120.0
            estimate = estimator.update(
                timestamp: timestamp,
                quaternion: nil,
                gravity: held,
                rotationRate: nil          // held steady: rate_available false
            )
        }

        let resolved = try XCTUnwrap(estimate)
        XCTAssertEqual(
            estimator.lastGravityGate, .accepted,
            "a steadily-held landscape tilt must be accepted, not gated off as disagreed"
        )
        XCTAssertEqual(
            resolved.rollRadians * 180 / .pi, tilt, accuracy: 0.5,
            "the estimate must track the real gravity roll, not stay pinned at 0"
        )
        XCTAssertGreaterThan(
            abs(resolved.rollRadians) * 180 / .pi, 25,
            "a >25 degree held tilt must produce a non-zero roll (the bug produced 0)"
        )

        let landscapeLeft = HorizonLockFrameOrientation(baseRotationDegrees: 90)
        XCTAssertEqual(
            landscapeLeft.opticalRollRadians(from: resolved.rollRadians) * 180 / .pi,
            tilt - 90, accuracy: 0.5,
            "landscape optical roll is measured from the +90 cardinal reference"
        )
    }

    /// Portrait must still acquire its first reading (no regression): a
    /// near-upright phone resolves to its real small tilt and the gate agrees.
    func testHZLAND925A1PortraitFirstReadingStillAcquiresAndAgrees() throws {
        var estimator = HorizonLockRollEstimator()
        estimator.setFallbackRollRadians(0)

        let tilt = 8.0
        var timestamp = 0.0
        let held = Self.gravity(rollDegrees: tilt)
        var estimate: HorizonLockRollEstimate?
        for _ in 0..<12 {
            timestamp += 1.0 / 120.0
            estimate = estimator.update(
                timestamp: timestamp, quaternion: nil, gravity: held, rotationRate: nil
            )
        }

        let resolved = try XCTUnwrap(estimate)
        XCTAssertEqual(estimator.lastGravityGate, .accepted)
        XCTAssertEqual(resolved.rollRadians * 180 / .pi, tilt, accuracy: 0.5)
        XCTAssertEqual(
            HorizonLockFrameOrientation(baseRotationDegrees: 0)
                .opticalRollRadians(from: resolved.rollRadians) * 180 / .pi,
            tilt, accuracy: 0.5
        )
    }

    /// A reading disagreeing with an ALREADY-ESTABLISHED horizon is still
    /// refused: acquisition applies only to the first reading, so the
    /// flat-laydown fix is not regressed.
    func testHZLAND925A1EstablishedHorizonStillRefusesADisagreeingReading() {
        var estimator = HorizonLockRollEstimator()
        var timestamp = 0.0
        let level = Self.gravity(rollDegrees: 0)
        for _ in 0..<120 {
            timestamp += 1.0 / 120.0
            _ = estimator.update(
                timestamp: timestamp, quaternion: nil, gravity: level, rotationRate: nil
            )
        }
        XCTAssertEqual(estimator.lastGravityGate, .accepted)
        let settled = estimator.rollRadians

        timestamp += 1.0 / 120.0
        _ = estimator.update(
            timestamp: timestamp,
            quaternion: nil,
            gravity: SIMD3<Double>(-0.90, -0.29, -0.33),   // usable projection, 72° out of nowhere
            rotationRate: nil
        )
        XCTAssertEqual(estimator.lastGravityGate, .disagreed)
        XCTAssertEqual(
            estimator.rollRadians, settled, accuracy: 0.000_001,
            "a refused reading must not move an established estimate"
        )
    }

    /// Gravity vector whose image-plane projection encodes `degrees` of roll,
    /// with a strong (0.9) projection well past the near-flat gate.
    private static func gravity(rollDegrees degrees: Double, projection: Double = 0.9) -> SIMD3<Double> {
        let radians = degrees * .pi / 180
        let z = -sqrt(max(0, 1 - projection * projection))
        return SIMD3(-sin(radians) * projection, -cos(radians) * projection, z)
    }

    /// F1: after a horizon is ESTABLISHED, a sustained disagreement with no
    /// gyro delta must CONVERGE to gravity rather than deadlock. This is the
    /// general form of the landscape bug, one step past acquisition: a fast
    /// roll whose intervening samples carried no quaternion and no rate leaves
    /// the estimate stale, every subsequent reading is refused as `.disagreed`,
    /// and with no gyro delta nothing ever moves it. Pre-fix the estimate stays
    /// pinned; post-fix it re-locks to gravity after the converge window.
    func testHZLAND925A1EstablishedHorizonWithNoRateConvergesInsteadOfDeadlock() {
        var estimator = HorizonLockRollEstimator()
        var timestamp = 0.0
        let step = 1.0 / 120.0

        // Establish a level horizon (acquisition + tracking).
        let level = Self.gravity(rollDegrees: 0)
        for _ in 0..<120 {
            timestamp += step
            _ = estimator.update(
                timestamp: timestamp, quaternion: nil, gravity: level, rotationRate: nil
            )
        }
        XCTAssertEqual(estimator.lastGravityGate, .accepted)

        // The device is now steadily at 50 degrees, reported by gravity every
        // frame, but NO gyroscope delta arrives (quaternion nil, rate nil) — so
        // the tracking gate rejects each reading as disagreeing with the stale
        // 0 estimate. This is the deadlock.
        let tilted = Self.gravity(rollDegrees: 50)
        // Just past the convergence window (0.35 s at 120 Hz ~= 42 samples).
        for _ in 0..<60 {
            timestamp += step
            _ = estimator.update(
                timestamp: timestamp, quaternion: nil, gravity: tilted, rotationRate: nil
            )
        }

        XCTAssertEqual(
            estimator.lastGravityGate, .accepted,
            "a sustained no-rate disagreement must converge, not stay refused forever"
        )
        XCTAssertEqual(
            estimator.rollRadians * 180 / .pi, 50, accuracy: 0.5,
            "the estimate must re-lock to gravity instead of staying pinned at 0"
        )
    }

    func testHorizonLockMotionTimelineCapsHistoryAndResets() {
        let timeline = HorizonLockMotionTimeline()
        // PAIDQA1120: the history holds 640 samples since HZSYNC1117, so 700 are needed to drop index 43.
        for index in 0..<700 {
            timeline.append(HorizonLockMotionSample(
                hostTimestamp: Double(index),
                rollRadians: Double(index) / 100
            ))
        }

        XCTAssertNil(timeline.rollRadians(at: 43, maximumExtrapolationSeconds: 0.25))
        XCTAssertEqual(
            timeline.latestUnwrappedRoll?.timestamp ?? 0,
            699,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            timeline.latestUnwrappedRoll?.roll ?? 0,
            6.99,
            accuracy: 0.000_001
        )

        timeline.reset()
        XCTAssertNil(timeline.latestUnwrappedRoll)
        XCTAssertNil(timeline.rollRadians(at: 699))
    }
}
