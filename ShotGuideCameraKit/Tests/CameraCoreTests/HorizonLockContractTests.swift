import XCTest
@testable import CameraCore

final class HorizonLockContractTests: XCTestCase {
    func testModePreservesPersistedValuesAndLegacyDecoding() throws {
        XCTAssertEqual(HorizonLockMode.off.rawValue, "off")
        XCTAssertEqual(HorizonLockMode.lock360.rawValue, "360_lock")
        XCTAssertEqual(HorizonLockMode.level, .lock360)
        XCTAssertEqual(HorizonLockMode.full360, .lock360)

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        XCTAssertEqual(
            try decoder.decode(HorizonLockMode.self, from: encoder.encode(HorizonLockMode.lock360)),
            .lock360
        )
        for legacyValue in ["level_15", "level_30", "level_60", "level_90"] {
            XCTAssertEqual(
                try decoder.decode(HorizonLockMode.self, from: encoder.encode(legacyValue)),
                .lock360
            )
        }
        XCTAssertEqual(
            try decoder.decode(HorizonLockMode.self, from: encoder.encode("unknown")),
            .off
        )
    }

    func testModeGeometryPolicyKeepsUnifiedFullRollAndFixedCrop() {
        XCTAssertFalse(HorizonLockMode.off.isEnabled)
        XCTAssertTrue(HorizonLockMode.lock360.isEnabled)
        XCTAssertFalse(HorizonLockMode.lock360.usesOrientationReference)
        XCTAssertNil(HorizonLockMode.lock360.levelClampDegrees)
        XCTAssertTrue(HorizonLockMode.lock360.maximumCorrectionDegrees.isInfinite)
        XCTAssertEqual(HorizonLockMode.off.fixedCropMaximumDegrees, 0)
        // FIX26-1028 (#14): the crop covers the full quarter turn, so no roll shows a corner.
        XCTAssertEqual(HorizonLockMode.lock360.fixedCropMaximumDegrees, 90)
    }

    func testResponsivenessValuesAndCodableNamesStayStable() throws {
        let values: [(HorizonLockResponsiveness, String, Double, Double)] = [
            (.fast, "fast", 0.03, 4.0),
            (.medium, "medium", 0.06, 2.5),
            (.slow, "slow", 0.12, 1.5)
        ]
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for (value, rawValue, smoothingTau, slewFraction) in values {
            XCTAssertEqual(value.rawValue, rawValue)
            XCTAssertEqual(value.smoothingTau, smoothingTau)
            XCTAssertEqual(value.slewFractionPerSecond, slewFraction)
            XCTAssertEqual(
                try decoder.decode(HorizonLockResponsiveness.self, from: encoder.encode(value)),
                value
            )
        }
    }

    func testSupportResultCarriesFixedCropAndUnsupportedState() {
        let support = HorizonLockSupport.supported(
            mode: .lock360,
            width: 1_920,
            height: 1_080,
            frameRate: 30
        )
        XCTAssertTrue(support.isSupported)
        XCTAssertNil(support.reason)
        XCTAssertEqual(support.frameRate, 30)
        // 1920x1080 under the 90° cover crop (diagonal / short side ≈ 2.04).
        XCTAssertEqual(support.outputDimensions, HorizonLockOutputDimensions(width: 940, height: 528))
        XCTAssertTrue(support.outputDimensions.isValid)

        let unsupported = HorizonLockSupport.unsupported(.lock360, reason: "Unavailable")
        XCTAssertFalse(unsupported.isSupported)
        XCTAssertEqual(unsupported.reason, "Unavailable")
        XCTAssertEqual(unsupported.outputDimensions, HorizonLockOutputDimensions(width: 0, height: 0))
        XCTAssertFalse(unsupported.outputDimensions.isValid)
    }
}
