import XCTest
@testable import ShotGuide

// POSTHOG1116: only warnings and errors leave the device, and never a file, place, text or OS message.
final class ProductDiagnosticsTests: XCTestCase {
    private final class RecordingSink: ProductDiagnosticsSink, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [(ProductDiagnostics.Level, String, [String: String])] = []
        var logs: [(ProductDiagnostics.Level, String, [String: String])] { lock.withLock { stored } }
        func start(projectToken: String) {}
        func flush() {}
        func log(_ level: ProductDiagnostics.Level, _ body: String, attributes: [String: String]) {
            lock.withLock { stored.append((level, body, attributes)) }
        }
    }

    override func tearDown() {
        ProductDiagnostics.stopForTests()
        super.tearDown()
    }

    func testOnlyProblemEventsAreSent() {
        XCTAssertEqual(ProductDiagnostics.level(forEvent: "recording_stopped_writer_failed", isError: false), .error)
        XCTAssertEqual(ProductDiagnostics.level(forEvent: "single_session_start_running_timeout", isError: false), .warn)
        XCTAssertEqual(ProductDiagnostics.level(forEvent: "video_frames_dropped", isError: false), .warn)
        XCTAssertEqual(ProductDiagnostics.level(forEvent: "anything", isError: true), .error)
        XCTAssertNil(ProductDiagnostics.level(forEvent: "capture_completed", isError: false))
        XCTAssertNil(ProductDiagnostics.level(forEvent: "app_did_become_active", isError: false))
        XCTAssertNil(ProductDiagnostics.level(forEvent: "photo_saved_errorless", isError: false))
    }

    func testFieldsThatCouldIdentifyAFileOrPlaceAreDropped() {
        let sanitized = ProductDiagnosticsRedactor.sanitizedAttributes([
            "error_domain": "AVFoundationErrorDomain", "error_code": "-11800", "error_type": "NSError",
            "error_description": "The file IMG_0001.MOV could not be saved",
            "underlying_0_domain": "NSOSStatusErrorDomain", "underlying_0_description": "secret",
            "filename": "IMG_0001.MOV", "output_url": "file:///var/mobile/x.mov", "latitude": "37.5",
            "text": "hello", "job_id": "abc", "device_model": "iPhone12,3",
            "mode": "video", "codec": "hevc", "reason": "stored at /private/var/mobile/Containers/a/b.mov",
            "detail": "see https://example.com/a?b=c or me@example.com, take 1D92103E-377D-48D8-821A-BFF46D7DEE23"
        ])
        XCTAssertEqual(Set(sanitized.keys), ["error_domain", "error_code", "error_type", "underlying_0_domain",
                                             "device_model", "mode", "codec", "reason", "detail"])
        XCTAssertEqual(sanitized["reason"], "stored at <path>")
        XCTAssertFalse(sanitized["detail"]!.contains("example.com"))
        XCTAssertFalse(sanitized["detail"]!.contains("1D92103E"))
        XCTAssertEqual(ProductDiagnosticsRedactor.redact("saved IMG_0001.heic"), "saved <file>")
        XCTAssertLessThanOrEqual(ProductDiagnosticsRedactor.redact(String(repeating: "a", count: 500)).count,
                                 ProductDiagnosticsRedactor.maximumValueLength + 1)
    }

    func testRateLimitPerEvent() {
        let limiter = ProductDiagnosticsRateLimiter()
        XCTAssertTrue(limiter.admit("a_failed", now: 0))
        XCTAssertFalse(limiter.admit("a_failed", now: 1))
        XCTAssertTrue(limiter.admit("b_failed", now: 1))
        var admitted = 1
        for second in 1...100 where limiter.admit("a_failed", now: Double(second) * 3) { admitted += 1 }
        XCTAssertEqual(admitted, ProductDiagnosticsRateLimiter.maximumPerEvent)
    }

    func testTokenMustBeSet() {
        XCTAssertNil(ProductDiagnostics.projectToken(from: nil))
        XCTAssertNil(ProductDiagnostics.projectToken(from: "  "))
        XCTAssertNil(ProductDiagnostics.projectToken(from: "$(POSTHOG_API_KEY)"))
        XCTAssertEqual(ProductDiagnostics.projectToken(from: " phc_x "), "phc_x")
    }

    func testDiagnosticsRecordSendsErrorsButNotEverydayEvents() {
        let sink = RecordingSink()
        ProductDiagnostics.startForTests(sink: sink)
        let diagnostics = CameraDiagnostics.shared
        diagnostics.record("capture_completed", fields: ["mode": "photo"])
        diagnostics.record(error: NSError(domain: "AVFoundationErrorDomain", code: -11800,
                                          userInfo: [NSLocalizedDescriptionKey: "IMG_0001.MOV failed"]),
                           event: "posthog1116_test_save", fields: ["codec": "hevc", "filename": "IMG_0001.MOV"])
        diagnostics.record("posthog1116_session_start_timeout", fields: ["resolution": "4k"])
        // Other parts of the app may record at the same time; look only at this test's events.
        let mine = sink.logs.filter { $0.1.hasPrefix("posthog1116") }
        XCTAssertEqual(mine.map(\.1), ["posthog1116_test_save", "posthog1116_session_start_timeout"])
        XCTAssertEqual(mine.map(\.0), [.error, .warn])
        let errorLog = mine[0].2
        XCTAssertEqual(errorLog["error_code"], "-11800")
        XCTAssertEqual(errorLog["codec"], "hevc")
        XCTAssertNil(errorLog["filename"])
        XCTAssertNil(errorLog["error_description"])
        XCTAssertNotNil(errorLog["device_model"])
        XCTAssertFalse(errorLog.values.contains { $0.contains("IMG_0001") })
    }
}
