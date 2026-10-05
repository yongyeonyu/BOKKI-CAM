import CameraCore
import Foundation
import XCTest

final class MediaWallClockTests: XCTestCase {
    func testGPSHUD1004CapturedDateSurvivesISOJournalAndRebasedMediaTime() throws {
        let captured = Date(timeIntervalSince1970: 1_800_000_000.375)
        let clock = try XCTUnwrap(MediaWallClock(hostTimeSeconds: 100, timestamp: captured))
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(MediaWallClock.self, from: encoder.encode(clock))
        XCTAssertEqual(restored, clock)
        XCTAssertEqual(try XCTUnwrap(restored.timestamp(atHostSeconds: 100.875))
            .timeIntervalSince(captured), 0.875, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(restored.timestamp(atHostSeconds: 99.5))
            .timeIntervalSince(captured), -0.5, accuracy: 0.000001)
    }

    func testGPSHUD1004WallClockRejectsNonfiniteAndPreservesSameTimeAtLargeAnchor() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000.375)
        XCTAssertNil(MediaWallClock(hostTimeSeconds: .nan, timestamp: date))
        XCTAssertNil(MediaWallClock(hostTimeSeconds: 1, timestamp: Date(timeIntervalSinceReferenceDate: .infinity)))
        let clock = try XCTUnwrap(MediaWallClock(hostTimeSeconds: 1e30, timestamp: date))
        XCTAssertEqual(clock.timestamp(atHostSeconds: 1e30), date)
        XCTAssertNil(clock.timestamp(atHostSeconds: .infinity))
    }
}
