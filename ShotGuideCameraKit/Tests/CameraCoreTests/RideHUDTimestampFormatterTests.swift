import Foundation
import XCTest
@testable import CameraCore

final class RideHUDTimestampFormatterTests: XCTestCase {
    private func reference(_ date: Date, _ zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy/MM/dd\nHH:mm:ss"
        return formatter.string(from: date)
    }

    func testSecondsTimezoneAndDayBoundariesMatchOriginalFormatter() throws {
        let formatter = RideHUDTimestampFormatter()
        for zoneName in ["Asia/Seoul", "America/Los_Angeles", "UTC"] {
            let zone = try XCTUnwrap(TimeZone(identifier: zoneName))
            for value in [-1.25, -0.1, 0, 0.9, 1, 1_793_516_399.9, 1_793_516_400, 1_793_520_000] {
                let date = Date(timeIntervalSince1970: value)
                XCTAssertEqual(formatter.string(from: date, timeZone: zone), reference(date, zone))
                XCTAssertEqual(formatter.string(from: date, timeZone: zone), reference(date, zone))
            }
        }
    }

    func testConcurrentExportsKeepTheirOwnDateAndTimezone() async {
        let formatter = RideHUDTimestampFormatter()
        await withTaskGroup(of: Bool.self) { group in
            for offset in 0..<50 {
                group.addTask {
                    let date = Date(timeIntervalSince1970: Double(offset) + 1_700_000_000)
                    let zone = TimeZone(secondsFromGMT: (offset % 10) * 3_600)!
                    let expected = DateFormatter()
                    expected.locale = Locale(identifier: "en_US_POSIX")
                    expected.timeZone = zone
                    expected.dateFormat = "yyyy/MM/dd\nHH:mm:ss"
                    return formatter.string(from: date, timeZone: zone) == expected.string(from: date)
                }
            }
            for await matches in group { XCTAssertTrue(matches) }
        }
    }
}
