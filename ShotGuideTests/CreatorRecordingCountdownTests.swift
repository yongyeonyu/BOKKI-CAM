import XCTest
@testable import ShotGuide

@MainActor
final class CreatorRecordingCountdownTests: XCTestCase {
    func testRealMonotonicClockHasThreeSecondsAndOrderedPresentation() async throws {
        let start = ProcessInfo.processInfo.systemUptime
        var values: [Int] = []
        var instants: [Double] = []
        try await CreatorRecordingCountdown.run(isCurrent: { true }, present: {
            values.append($0)
            instants.append(ProcessInfo.processInfo.systemUptime - start)
        })
        XCTAssertEqual(values, [3, 2, 1])
        XCTAssertGreaterThanOrEqual(instants[1], 0.95)
        XCTAssertGreaterThanOrEqual(instants[2], 1.95)
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - start, 2.95)
    }
}
