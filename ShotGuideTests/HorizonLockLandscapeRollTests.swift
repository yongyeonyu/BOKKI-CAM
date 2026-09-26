import CameraCore
import XCTest
import simd
import SensorEngine
@testable import ShotGuide

/// HZLAND925A1 — Horizon Lock applied zero roll correction in landscape.
///
/// Device log (build 90940, HEAD bf54908): the phone was physically tilted
/// ~49.9 degrees while held steady in a landscape sensor-cardinal orientation.
/// `atan2(-gx, -gy)` correctly reported ~49.87 degrees of gravity roll, yet the
/// gravity gate reported `gate=disagreed` and the estimate stayed at 0:
/// `measured_roll_degrees 0.0`, `motion_roll 0.0`, `rotation_degrees 0.0`,
/// `rate_available false`. The correction was therefore always zero.
///
/// Root cause: the very first trustworthy gravity reading was run through the
/// TRACKING gate (`abs(gravityRoll - rollRadians) <= gravityAgreementDegrees`)
/// and compared against the uninitialised estimate (0). A steadily-held tilt
/// past the agreement window (25 degrees) disagrees with that guess, is
/// refused, and — with no gyroscope delta to nudge it — the estimate is pinned
/// at 0 for the session. The gate must only REJECT a reading that disagrees
/// with an already-ESTABLISHED horizon; acquisition of the first reading is not
/// a disagreement.
///
/// These tests fail on the current bug (estimate stuck at 0, gate `.disagreed`)
/// and pass after the fix (first reading acquired, gate `.accepted`, non-zero
/// optical roll in landscape). Portrait acquisition is asserted unchanged, and
/// the established-horizon disagreement rejection is asserted intact so the
/// flat-laydown fix is not regressed.
final class HorizonLockLandscapeRollTests: XCTestCase {
    private let step = 1.0 / 120.0

    /// Gravity vector whose image-plane projection encodes `degrees` of roll,
    /// with a strong (0.9) projection so it is well past the near-flat gate.
    private func gravity(rollDegrees degrees: Double, projection: Double = 0.9) -> SIMD3<Double> {
        let radians = degrees * .pi / 180
        let z = -sqrt(max(0, 1 - projection * projection))
        return SIMD3(-sin(radians) * projection, -cos(radians) * projection, z)
    }

    /// The reported landscape failure: a phone held steadily at ~49.9 degrees.
    /// The first gravity reading must be acquired (not gated against 0), so the
    /// estimate is the real roll and the gate agrees.
    func testHZLAND925A1LandscapeHeldTiltAcquiresRealRollInsteadOfGatingToZero() throws {
        var estimator = HorizonLockRollEstimator()
        // A landscape session references a +/-90 degree cardinal; the screen
        // supplies that as the fallback until gravity resolves.
        estimator.setFallbackRollRadians(.pi / 2)

        let tilt = 49.9
        var timestamp = 0.0
        let held = gravity(rollDegrees: tilt)

        // Held steady: no gyroscope delta between samples (rate_available false).
        var estimate: HorizonLockRollEstimate?
        for _ in 0..<12 {
            timestamp += step
            estimate = estimator.update(
                timestamp: timestamp,
                quaternion: nil,
                gravity: held,
                rotationRate: nil
            )
        }

        let resolved = try XCTUnwrap(estimate)
        XCTAssertEqual(
            estimator.lastGravityGate,
            .accepted,
            "a steadily-held landscape tilt must be accepted, not gated off as disagreed"
        )
        XCTAssertEqual(
            resolved.rollRadians * 180 / .pi,
            tilt,
            accuracy: 0.5,
            "the estimate must track the real gravity roll, not stay pinned at 0"
        )
        XCTAssertGreaterThan(
            abs(resolved.rollRadians) * 180 / .pi,
            25,
            "a >25 degree held tilt must produce a non-zero roll (the bug produced 0)"
        )

        // The landscape cardinal maps the device roll onto the optical plane;
        // a genuinely tilted horizon yields a non-zero correction.
        let landscapeLeft = HorizonLockFrameOrientation(baseRotationDegrees: 90)
        let opticalRoll = landscapeLeft.opticalRollRadians(from: resolved.rollRadians)
        XCTAssertEqual(
            opticalRoll * 180 / .pi,
            tilt - 90,
            accuracy: 0.5,
            "landscape optical roll is measured from the +90 cardinal reference"
        )

        var filter = HorizonLockAngleFilter(mode: .lock360)
        let transform = filter.transform(
            rollRadians: opticalRoll,
            timestamp: timestamp,
            width: 160,
            height: 120
        )
        XCTAssertGreaterThan(
            abs(transform.rotationDegrees),
            1,
            "a real landscape tilt must bake a non-zero roll correction into the frame"
        )
    }

    /// Portrait must still acquire its first reading (no regression): a phone
    /// held near-upright resolves to ~0 and the gate agrees.
    func testHZLAND925A1PortraitFirstReadingStillAcquiresAndAgrees() throws {
        var estimator = HorizonLockRollEstimator()
        estimator.setFallbackRollRadians(0)

        let tilt = 8.0
        var timestamp = 0.0
        let held = gravity(rollDegrees: tilt)
        var estimate: HorizonLockRollEstimate?
        for _ in 0..<12 {
            timestamp += step
            estimate = estimator.update(
                timestamp: timestamp,
                quaternion: nil,
                gravity: held,
                rotationRate: nil
            )
        }

        let resolved = try XCTUnwrap(estimate)
        XCTAssertEqual(estimator.lastGravityGate, .accepted)
        XCTAssertEqual(resolved.rollRadians * 180 / .pi, tilt, accuracy: 0.5)

        let portrait = HorizonLockFrameOrientation(baseRotationDegrees: 0)
        XCTAssertEqual(
            portrait.opticalRollRadians(from: resolved.rollRadians) * 180 / .pi,
            tilt,
            accuracy: 0.5,
            "portrait roll is measured directly from the 0 cardinal reference"
        )
    }

    /// A reading that disagrees with an ALREADY-ESTABLISHED horizon is still
    /// refused. Acquisition applies only to the first reading, so the
    /// flat-laydown fix (a single bad near-flat reading must not wind the roll)
    /// is not regressed.
    func testHZLAND925A1EstablishedHorizonStillRefusesADisagreeingReading() {
        var estimator = HorizonLockRollEstimator()
        var timestamp = 0.0

        // Establish a level horizon first (this is the acquisition).
        let level = gravity(rollDegrees: 0)
        for _ in 0..<120 {
            timestamp += step
            _ = estimator.update(
                timestamp: timestamp, quaternion: nil, gravity: level, rotationRate: nil
            )
        }
        XCTAssertEqual(estimator.lastGravityGate, .accepted)
        let settled = estimator.rollRadians

        // A usable projection reporting 72 degrees out of nowhere: a bad
        // measurement, not a real turn. It must be refused now that a horizon
        // is established.
        timestamp += step
        _ = estimator.update(
            timestamp: timestamp,
            quaternion: nil,
            gravity: SIMD3<Double>(-0.90, -0.29, -0.33),
            rotationRate: nil
        )
        XCTAssertEqual(estimator.lastGravityGate, .disagreed)
    }

    /// F1: after a horizon is ESTABLISHED, a sustained disagreement with no
    /// gyro delta must CONVERGE to gravity rather than deadlock forever. This
    /// is the general form of the landscape bug, one step past acquisition.
    func testHZLAND925A1EstablishedHorizonWithNoRateConvergesInsteadOfDeadlock() {
        var estimator = HorizonLockRollEstimator()
        var timestamp = 0.0

        let level = gravity(rollDegrees: 0)
        for _ in 0..<120 {
            timestamp += step
            _ = estimator.update(
                timestamp: timestamp, quaternion: nil, gravity: level, rotationRate: nil
            )
        }
        XCTAssertEqual(estimator.lastGravityGate, .accepted)

        // Steadily at 50°, reported every frame, but NO gyro delta arrives.
        let tilted = gravity(rollDegrees: 50)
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
            "the estimate must re-lock to gravity instead of staying pinned"
        )
    }

    /// F1 bound: a SINGLE disagreeing reading must still be refused (it has not
    /// been sustained long enough to converge), so the flat-laydown protection
    /// — one bad near-flat reading must not move the estimate — is intact.
    func testHZLAND925A1SingleDisagreeingReadingIsStillRefusedNotConverged() {
        var estimator = HorizonLockRollEstimator()
        var timestamp = 0.0
        let level = gravity(rollDegrees: 0)
        for _ in 0..<120 {
            timestamp += step
            _ = estimator.update(
                timestamp: timestamp, quaternion: nil, gravity: level, rotationRate: nil
            )
        }
        let settled = estimator.rollRadians

        timestamp += step
        _ = estimator.update(
            timestamp: timestamp,
            quaternion: nil,
            gravity: gravity(rollDegrees: 72),
            rotationRate: nil
        )
        XCTAssertEqual(estimator.lastGravityGate, .disagreed)
        XCTAssertEqual(
            estimator.rollRadians, settled, accuracy: 0.000_001,
            "one disagreeing reading must not converge — only a sustained one does"
        )
    }
}
