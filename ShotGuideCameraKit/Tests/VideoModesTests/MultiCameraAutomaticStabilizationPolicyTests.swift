import XCTest
@testable import VideoModes

final class MultiCameraAutomaticStabilizationPolicyTests: XCTestCase {
    func testAutoUsesFirstSupportedAlgorithmWithinMeasuredHardwareLimit() {
        var current = VideoConnectionStabilizationPreference.automatic
        var applied: [VideoConnectionStabilizationPreference] = []
        let resolved = MultiCameraAutomaticStabilizationPolicy.resolve(
            requested: .automatic, maximumHardwareCost: 1,
            hardwareCost: { current == .standard ? 0.94 : 1.191 },
            supports: { _ in true },
            apply: { current = $0; applied.append($0) })
        XCTAssertEqual(resolved, .standard)
        XCTAssertEqual(current, .standard)
        XCTAssertFalse(applied.contains(.off))
        XCTAssertFalse(applied.contains(.cinematic))
    }

    func testSupportedAutoIsKeptWithoutApplyingAReplacement() {
        let resolved = MultiCameraAutomaticStabilizationPolicy.resolve(
            requested: .automatic, maximumHardwareCost: 1, hardwareCost: { 0.99 },
            supports: { _ in XCTFail("No fallback needed"); return true },
            apply: { _ in XCTFail("Do not replace a supported Auto selection") })
        XCTAssertEqual(resolved, .automatic)
    }

    func testExplicitChoicesAreKeptEvenWhenHardwareCostExceedsLimit() {
        for requested in [VideoConnectionStabilizationPreference.off, .standard, .cinematic,
                          .cinematicExtended, .cinematicExtendedEnhanced] {
            let resolved = MultiCameraAutomaticStabilizationPolicy.resolve(
                requested: requested, maximumHardwareCost: 1, hardwareCost: { 1.191 },
                supports: { _ in XCTFail("An explicit choice is not adaptive"); return true },
                apply: { _ in XCTFail("An explicit choice must not change") })
            XCTAssertEqual(resolved, requested)
        }
    }

    func testUnsupportedAlgorithmsAreSkippedAndAnUnrunnableAutoIsRestored() {
        var applied: [VideoConnectionStabilizationPreference] = []
        let resolved = MultiCameraAutomaticStabilizationPolicy.resolve(
            requested: .automatic, maximumHardwareCost: 1, hardwareCost: { 1.2 },
            supports: { $0 == .standard }, apply: { applied.append($0) })
        XCTAssertEqual(resolved, .automatic)
        XCTAssertEqual(applied, [.standard, .automatic])
    }

    func testNonfiniteCostCannotBeAcceptedAsSupportedHardware() {
        var applied: [VideoConnectionStabilizationPreference] = []
        let resolved = MultiCameraAutomaticStabilizationPolicy.resolve(
            requested: .automatic, maximumHardwareCost: 1, hardwareCost: { .nan },
            supports: { _ in true }, apply: { applied.append($0) })
        XCTAssertEqual(resolved, .automatic)
        XCTAssertEqual(applied.last, .automatic)
        XCTAssertFalse(applied.contains(.off))
    }
}
