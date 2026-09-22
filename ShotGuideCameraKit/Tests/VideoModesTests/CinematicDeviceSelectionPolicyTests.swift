import XCTest
@testable import VideoModes

final class CinematicDeviceSelectionPolicyTests: XCTestCase {
    func testRequestedZoomDistanceRanksBeforeDevicePreferences() throws {
        let selection = try XCTUnwrap(CinematicDeviceSelectionPolicy.select(
            from: [
                candidate(
                    deviceOrder: 0,
                    formatOrder: 4,
                    zoomRange: (1, 2),
                    constituentDeviceCount: 3,
                    preferredTypeRank: 0
                ),
                candidate(
                    deviceOrder: 1,
                    formatOrder: 7,
                    zoomRange: (4, 6),
                    constituentDeviceCount: 1,
                    preferredTypeRank: 2
                )
            ],
            requestedZoomFactor: 5
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
        XCTAssertEqual(selection.formatOrder, 7)
    }

    func testConstituentDeviceCountBreaksEqualZoomDistance() throws {
        let selection = try XCTUnwrap(CinematicDeviceSelectionPolicy.select(
            from: [
                candidate(deviceOrder: 0, constituentDeviceCount: 1, preferredTypeRank: 0),
                candidate(deviceOrder: 1, constituentDeviceCount: 3, preferredTypeRank: 2)
            ],
            requestedZoomFactor: 2
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
    }

    func testPreferredTypeRankBreaksEqualZoomAndConstituentCount() throws {
        let selection = try XCTUnwrap(CinematicDeviceSelectionPolicy.select(
            from: [
                candidate(deviceOrder: 0, constituentDeviceCount: 2, preferredTypeRank: 3),
                candidate(deviceOrder: 1, constituentDeviceCount: 2, preferredTypeRank: 1)
            ],
            requestedZoomFactor: 2
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
    }

    func testDeviceOrderBreaksFullRankingTie() throws {
        let selection = try XCTUnwrap(CinematicDeviceSelectionPolicy.select(
            from: [
                candidate(deviceOrder: 4, constituentDeviceCount: 2, preferredTypeRank: 1),
                candidate(deviceOrder: 2, constituentDeviceCount: 2, preferredTypeRank: 1)
            ],
            requestedZoomFactor: 2
        ))

        XCTAssertEqual(selection.deviceOrder, 2)
    }

    func testDisplayMultiplierScalesCinematicRangeBeforeDistance() throws {
        let selection = try XCTUnwrap(CinematicDeviceSelectionPolicy.select(
            from: [
                candidate(
                    deviceOrder: 0,
                    zoomRange: (1, 2),
                    displayMultiplier: 3
                ),
                candidate(
                    deviceOrder: 1,
                    zoomRange: (1, 2),
                    displayMultiplier: 4
                )
            ],
            requestedZoomFactor: 8
        ))

        XCTAssertEqual(selection.deviceOrder, 1)
    }

    func testSelectionPreservesChosenFormatOrder() throws {
        let selection = try XCTUnwrap(CinematicDeviceSelectionPolicy.select(
            from: [candidate(deviceOrder: 5, formatOrder: 9)],
            requestedZoomFactor: 2
        ))

        XCTAssertEqual(selection, CinematicDeviceSelection(deviceOrder: 5, formatOrder: 9))
    }

    func testEmptyCandidatesReturnNil() {
        XCTAssertNil(CinematicDeviceSelectionPolicy.select(from: [], requestedZoomFactor: 2))
    }

    private func candidate(
        deviceOrder: Int,
        formatOrder: Int = 0,
        zoomRange: (Double, Double) = (1, 3),
        displayMultiplier: Double = 1,
        constituentDeviceCount: Int = 1,
        preferredTypeRank: Int = 0
    ) -> CinematicDeviceSelectionCandidate {
        CinematicDeviceSelectionCandidate(
            deviceOrder: deviceOrder,
            formatOrder: formatOrder,
            minimumZoomFactor: zoomRange.0,
            maximumZoomFactor: zoomRange.1,
            displayVideoZoomFactorMultiplier: displayMultiplier,
            constituentDeviceCount: constituentDeviceCount,
            preferredTypeRank: preferredTypeRank
        )
    }
}
