import XCTest
@testable import VideoModes

// ACTFMT1027: Action narrows format selection to stabilizable formats of the same aspect and rate.
final class ActionStabilizationFormatPolicyTests: XCTestCase {
    func testPrefersTheStrongestRungAvailable() {
        let narrowing = ActionStabilizationFormatPolicy.narrowing([
            candidate(0, rungs: [.standard]),
            candidate(1, rungs: [.cinematicExtendedEnhanced, .cinematicExtended, .standard]),
            candidate(2, rungs: [.cinematicExtended, .standard])
        ])
        XCTAssertEqual(narrowing, .init(deviceOrders: [1], rung: .cinematicExtendedEnhanced))
    }

    func testFallsDownTheLadderWhenModeFiveIsMissing() {
        // iPhone 11 Pro: no format offers mode 5, so the strongest is 3.
        let narrowing = ActionStabilizationFormatPolicy.narrowing([
            candidate(0, rungs: [.cinematicExtended, .standard]),
            candidate(1, rungs: [.standard])
        ])
        XCTAssertEqual(narrowing, .init(deviceOrders: [0], rung: .cinematicExtended))
    }

    func testNeverChangesAspectOrFrameRateToGetStabilization() {
        let narrowing = ActionStabilizationFormatPolicy.narrowing([
            candidate(0, aspect: false, rungs: [.cinematicExtendedEnhanced]),
            candidate(1, rate: false, rungs: [.cinematicExtendedEnhanced]),
            candidate(2, rungs: [.standard])
        ])
        XCTAssertEqual(narrowing, .init(deviceOrders: [2], rung: .standard))
    }

    func testLeavesSelectionAloneWhenNothingQualifies() {
        // The 4032×3024 case: right aspect and rate, no stabilization at all.
        XCTAssertNil(ActionStabilizationFormatPolicy.narrowing([candidate(0, rungs: [])]))
        XCTAssertNil(ActionStabilizationFormatPolicy.narrowing([]))
    }

    func testKeepsEveryQualifyingFormatForTheNormalNearestRasterChoice() {
        let narrowing = ActionStabilizationFormatPolicy.narrowing([
            candidate(3, rungs: [.cinematicExtendedEnhanced]),
            candidate(7, rungs: [.cinematicExtendedEnhanced])
        ])
        XCTAssertEqual(narrowing?.deviceOrders, [3, 7])
    }

    private func candidate(
        _ order: Int,
        aspect: Bool = true,
        rate: Bool = true,
        rungs: Set<VideoConnectionStabilizationPreference>
    ) -> ActionStabilizationFormatPolicy.Candidate {
        .init(deviceOrder: order, matchesAspect: aspect, supportsFrameRate: rate, supportedRungs: rungs)
    }
}
