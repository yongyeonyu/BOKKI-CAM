import XCTest

/// RESTART1019A: measures the user-visible time from stopping a Video take to the
/// record control accepting the next take (accessibility value "idle"). Launches the
/// ordinary camera with the real camera and the user's own saved state untouched
/// (preference persistence disabled, as in the other UI acceptance tests).
final class RestartTimingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode", "video",
            "-ShotGuideUITestNoPreferencePersistence",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
    }

    func testRESTART1019ARecordStopToNextTakeReady() throws {
        app.launch()
        let capture = app.buttons.matching(identifier: "shotguide.capture").firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 30), "The capture control must appear")

        func waitForValue(_ value: String, timeout: TimeInterval) -> Bool {
            let predicate = NSPredicate(format: "value == %@", value)
            return XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: predicate, object: capture)],
                timeout: timeout
            ) == .completed
        }

        XCTAssertTrue(waitForValue("idle", timeout: 60), "The camera must be ready before recording")

        var lines: [String] = []
        for cycle in 0..<2 {
            capture.tap()
            XCTAssertTrue(waitForValue("recording", timeout: 20), "Take \(cycle) must start recording")
            Thread.sleep(forTimeInterval: 10)

            let stopped = Date()
            capture.tap()
            let ready = waitForValue("idle", timeout: 60)
            let readyAt = Date()
            XCTAssertTrue(ready, "Take \(cycle) must return to idle after stop")
            lines.append(String(format: "cycle=%d stop_to_idle_ms=%.0f", cycle,
                                readyAt.timeIntervalSince(stopped) * 1000))
            // Let the post-take work settle before the next take, as a user would.
            Thread.sleep(forTimeInterval: 3)
        }

        let attachment = XCTAttachment(string: lines.joined(separator: "\n"))
        attachment.name = "RESTART1019A-timing"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
