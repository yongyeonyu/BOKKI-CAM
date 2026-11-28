import XCTest
@testable import ShotGuide

// POSTHOG1116: only warnings and errors leave the device, and never a file, place, text or OS message.
final class ProductDiagnosticsTests: XCTestCase {
    private final class RecordingSink: ProductDiagnosticsSink, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [(ProductDiagnostics.Level, String, [String: String])] = []
        var logs: [(ProductDiagnostics.Level, String, [String: String])] { lock.withLock { stored } }
        func start(projectToken: String) {}
        var onFlush: (() -> Void)?
        func flush() { onFlush?() }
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
        // PAIDQA1120: timeouts written as "timed_out", exhausted recoveries and lost or cut-short takes are sent.
        for event in ["photo_capture_timed_out", "recording_start_timed_out", "recording_stop_timed_out",
                      "camera_graph_recovery_exhausted", "camera_session_start_watchdog_fired",
                      "horizon_lock_take_abandoned", "multicam_storage_emergency_drop",
                      "recording_stopped_storage_low", "recording_ended_by_system"] {
            XCTAssertEqual(ProductDiagnostics.level(forEvent: event, isError: false), .warn, event)
        }
        for event in ["recording_handoff_finish_never_arrived", "photo_media_services_reset"] {
            XCTAssertEqual(ProductDiagnostics.level(forEvent: event, isError: false), .error, event)
        }
        // A tap while the camera is busy stays on the device.
        for event in ProductDiagnostics.quietEvents {
            XCTAssertNil(ProductDiagnostics.level(forEvent: event, isError: false), event)
        }
        XCTAssertEqual(ProductDiagnostics.level(forEvent: "capture_rejected", isError: true), .error)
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
        // PAIDQA1120: an error's wording never leaves the device; a short reason token does.
        XCTAssertEqual(sanitized["reason"], ProductDiagnosticsRedactor.redactedText)
        let errors = ProductDiagnosticsRedactor.sanitizedAttributes([
            "error": "The file “IMG 0001” couldn’t be opened.", "writer_error": "Cannot Complete Action",
            "capture_failure": "disk is full", "reason": "convergence_timeout", "error_code": "-11819",
            "os_version": "Version 27.2 (Build 24B119)"
        ])
        XCTAssertEqual(errors["error"], ProductDiagnosticsRedactor.redactedText)
        XCTAssertEqual(errors["writer_error"], ProductDiagnosticsRedactor.redactedText)
        XCTAssertEqual(errors["capture_failure"], ProductDiagnosticsRedactor.redactedText)
        XCTAssertEqual(errors["reason"], "convergence_timeout")
        XCTAssertEqual(errors["error_code"], "-11819")
        XCTAssertEqual(errors["os_version"], "Version 27.2 (Build 24B119)")
        XCTAssertFalse(sanitized["detail"]!.contains("example.com"))
        XCTAssertFalse(sanitized["detail"]!.contains("1D92103E"))
        XCTAssertEqual(ProductDiagnosticsRedactor.redact("saved IMG_0001.heic"), "saved <file>")
        XCTAssertLessThanOrEqual(ProductDiagnosticsRedactor.redact(String(repeating: "a", count: 500)).count,
                                 ProductDiagnosticsRedactor.maximumValueLength + 1)
    }

    func testTimeCountedFromBootAndFreeSpaceNeverLeaveTheDevice() {
        let sanitized = ProductDiagnosticsRedactor.sanitizedAttributes([
            "log_host_seconds": "12345.6", "free_bytes": "1000", "elapsed_seconds": "2.5"
        ])
        XCTAssertNil(sanitized["log_host_seconds"])
        XCTAssertNil(sanitized["free_bytes"])
        XCTAssertEqual(sanitized["elapsed_seconds"], "2.5")
    }

    // ERRSEND1126: an imported look is identified by its file name, which must not leave the device.
    func testImportedLookNamesNeverLeaveTheDevice() {
        let sanitized = ProductDiagnosticsRedactor.sanitizedAttributes([
            "lut": "user-ClientShoot", "from": "user-My Look 2", "to": "identity",
            "detail": "looks=user-ClientShoot,identity"
        ])
        XCTAssertEqual(sanitized, ["lut": "user-lut", "from": "user-lut", "to": "identity",
                                   "detail": "looks=user-lut,identity"])
        let text = ProductDiagnosticsRecentEvents.text(
            [.init(time: 0, event: "lut_selection_changed",
                   fields: ["from": "user-My Look 2", "to": "user-ClientShoot"])], now: 1)
        XCTAssertEqual(text, "-1.0s lut_selection_changed from=user-lut to=user-lut")
        XCTAssertEqual(ProductDiagnosticsRedactor.sanitizedAttributes(["recent_log": text])["recent_log"], text)
    }

    // ERRSEND1126: the recent events carry many fields; none may tell free space or a time counted from boot.
    func testRecentEventsCarryNoStorageOrBootClock() {
        let hidden = [
            "available_storage_bytes": "92160000000", "remaining_bytes": "10", "last_pts_seconds": "683936.8",
            "launch_uptime": "683106.1", "first_pts_ns": "1", "recordingVideoStartPTS": "5",
            "capture_timestamp": "1", "epoch_seconds": "9", "motion_host_seconds": "4",
            "front_first_seconds": "613804.5"
        ]
        let kept = ["attempts": "2", "elapsed_seconds": "2.5", "timeout_seconds": "30",
                    "available_memory_bytes": "3322361752", "ghosts": "0", "commit_milliseconds": "5000"]
        let sanitized = ProductDiagnosticsRedactor.sanitizedAttributes(hidden.merging(kept) { a, _ in a })
        XCTAssertEqual(sanitized, kept)
        let text = ProductDiagnosticsRecentEvents.text(
            [.init(time: 0, event: "step", fields: hidden)], now: 1)
        XCTAssertEqual(text, "-1.0s step")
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

    // ERRSEND1126: the camera stopping is sent like an error.
    func testAnInterruptedCameraCarriesTheRecentEventsAndIsFlushed() {
        let flushed = expectation(description: "flush")
        flushed.assertForOverFulfill = false
        let sink = RecordingSink()
        sink.onFlush = { flushed.fulfill() }
        ProductDiagnostics.errorFlushDelay = 0
        ProductDiagnostics.startForTests(sink: sink)
        ProductDiagnostics.report(event: "errsend_before", fields: ["mode": "photo"], isError: false)
        ProductDiagnostics.report(event: "capture_session_interrupted", fields: ["reason": "3"], isError: false)
        wait(for: [flushed], timeout: 5)
        ProductDiagnostics.drainForTests()
        let sent = sink.logs.first { $0.1 == "capture_session_interrupted" }
        XCTAssertEqual(sent?.0, .warn)
        XCTAssertEqual(sent?.2["reason"], "3")
        XCTAssertTrue(sent?.2["recent_log"]?.contains("errsend_before mode=photo") == true)
        XCTAssertTrue(ProductDiagnostics.isUrgent(event: "recording_ended_by_system", level: .warn))
        XCTAssertFalse(ProductDiagnostics.isUrgent(event: "video_frames_dropped", level: .warn))
    }

    // ERRSEND1126: an error takes what led to it and leaves at once; an ordinary warning does neither.
    func testAnErrorCarriesTheRecentEventsAndIsFlushed() {
        let flushed = expectation(description: "flush")
        flushed.assertForOverFulfill = false
        let sink = RecordingSink()
        sink.onFlush = { flushed.fulfill() }
        ProductDiagnostics.errorFlushDelay = 0
        ProductDiagnostics.startForTests(sink: sink)
        ProductDiagnostics.report(event: "errsend_step", fields: [
            "mode": "photo", "app_version": "1", "title": "My trip", "cue": "hello world", "output": "대본"
        ], isError: false)
        ProductDiagnostics.report(event: "errsend_session_timeout", fields: [:], isError: false)
        ProductDiagnostics.report(event: "errsend_save", fields: ["support_code": "6A988A3A", "recent_log": "x y"],
                                  isError: true)
        wait(for: [flushed], timeout: 5)
        ProductDiagnostics.drainForTests()
        let mine = sink.logs.filter { $0.1.hasPrefix("errsend") }
        XCTAssertEqual(mine.map(\.1), ["errsend_session_timeout", "errsend_save"])
        XCTAssertNil(mine[0].2["recent_log"])
        XCTAssertEqual(mine[1].2["support_code"], "6A988A3A")
        let log = mine[1].2["recent_log"] ?? ""
        XCTAssertTrue(log.contains("errsend_step cue=<text> mode=photo output=<text>"), log)
        XCTAssertTrue(log.contains("errsend_session_timeout"), log)
        XCTAssertFalse(log.contains("errsend_save"), log)
        for hidden in ["trip", "hello", "대본", "x y", "app_version"] { XCTAssertFalse(log.contains(hidden), hidden) }
    }

    func testTheRecentLogKeepsItsNewestLinesAndSurvivesTheLastRedaction() {
        let recent = ProductDiagnosticsRecentEvents()
        for index in 0..<200 {
            recent.append(.init(time: Double(index), event: "step_\(index)",
                                fields: ["detail": String(repeating: "a", count: 150)]))
        }
        XCTAssertEqual(recent.snapshot().count, ProductDiagnosticsRecentEvents.capacity)
        let text = ProductDiagnosticsRecentEvents.text(recent.snapshot(), now: 200)
        XCTAssertLessThanOrEqual(text.count, ProductDiagnosticsRecentEvents.maximumLength)
        XCTAssertTrue(text.hasSuffix(String(repeating: "a", count: 150)))
        XCTAssertTrue(text.contains("-1.0s step_199"))
        XCTAssertFalse(text.contains("step_140 "))
        let sent = ProductDiagnosticsRedactor.sanitizedAttributes(["recent_log": text])["recent_log"]
        XCTAssertEqual(sent, text)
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
        ProductDiagnostics.drainForTests()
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

    // E8: reports are handled off the calling thread but still arrive in order; a background interruption
    // (reason 1) is not sent, other reasons are.
    func testReportsArriveInOrderAndBackgroundInterruptionIsNotSent() {
        let sink = RecordingSink()
        ProductDiagnostics.startForTests(sink: sink)
        ProductDiagnostics.report(event: "e8_first_timeout", fields: [:], isError: false)
        ProductDiagnostics.report(event: "capture_session_interrupted", fields: ["reason": "1"], isError: false)
        ProductDiagnostics.report(event: "multi_photo_service_capture_session_interrupted",
                                  fields: ["reason": "1"], isError: false)
        ProductDiagnostics.report(event: "capture_session_interrupted", fields: ["reason": "2"], isError: false)
        ProductDiagnostics.report(event: "multi_photo_service_capture_session_interrupted",
                                  fields: ["reason": "3"], isError: false)
        ProductDiagnostics.report(event: "e8_last_failed", fields: [:], isError: false)
        ProductDiagnostics.drainForTests()
        let mine = sink.logs.filter { $0.1.hasPrefix("e8_") || $0.1.contains("capture_session_interrupted") }
        XCTAssertEqual(mine.map(\.1), ["e8_first_timeout", "capture_session_interrupted",
                                       "multi_photo_service_capture_session_interrupted", "e8_last_failed"])
        XCTAssertEqual(mine[1].2["reason"], "2")
        XCTAssertEqual(mine[2].2["reason"], "3")
    }
}
