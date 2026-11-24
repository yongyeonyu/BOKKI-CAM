import Foundation
import MetricKit
#if canImport(PostHog)
import PostHog
#endif

/// POSTHOG1116 (owner decision 2026-11-16, same policy as BOKKI Encoder): when something goes wrong, the
/// problem is sent to PostHog Logs (US) so it can be fixed. Only warnings and errors leave the device.
///
/// Privacy rules, enforced here rather than at each call site:
/// - No usage events, no screen or app-lifecycle events, no session replay, no person profiles.
/// - A log carries the event name, device model, app/OS versions, capture settings (mode, codec,
///   resolution, frame rate) and error domain/code/type. Never a photo, video, file name, path, URL,
///   location, typed text or an error's localized description (it can quote a file name).
/// - Keys are filtered by `ProductDiagnosticsRedactor`, values are redacted, error wording under
///   `error` / `reason` / `*_error` keys is replaced by `<text>`, and each event is rate limited.
/// - With no project token (`POSTHOG_API_KEY` empty) or under XCTest, the SDK is never started.
enum ProductDiagnostics {
    enum Level: String, Sendable {
        case warn, error, fatal
    }

    static let host = "https://us.i.posthog.com"
    static let serviceName = "bokki-cam-ios"
    static let tokenInfoKey = "POSTHOG_API_KEY"

    static var environment: String {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        "debug"
        #else
        "production"
        #endif
    }

    /// Where logs go. Tests swap in a recorder; the app uses PostHog.
    nonisolated(unsafe) static var sink: ProductDiagnosticsSink = PostHogDiagnosticsSink()
    private static let limiter = ProductDiagnosticsRateLimiter()
    nonisolated(unsafe) private static var started = false
    private static let crashReporter = ProductDiagnosticsCrashReporter()
    /// E8: redaction and the SDK's file writes run here, never on the caller (the video data queue
    /// included). Serial, so events reach the sink in the order they were reported.
    private static let workQueue = DispatchQueue(label: "bokki.product-diagnostics", qos: .utility)

    /// Starts the SDK once, from the app's `init`. Does nothing without a project token or under XCTest.
    static func start(bundle: Bundle = .main, processInfo: ProcessInfo = .processInfo) {
        guard !started, processInfo.environment["XCTestConfigurationFilePath"] == nil,
              let token = projectToken(from: bundle.object(forInfoDictionaryKey: tokenInfoKey)) else { return }
        started = true
        sink.start(projectToken: token)
        MXMetricManager.shared.add(crashReporter)
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        runSelfTestIfRequested(processInfo: processInfo)
        #endif
    }

    /// Sends what is queued now (the SDK also sends on background, every 30 s and at 20 records).
    static func flush() {
        guard started else { return }
        let sink = sink
        workQueue.async { sink.flush() }
    }

    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    /// PAIDQA1120: `-ShotGuideDebugDiagnosticsSelfTest <tag>` sends one warning and one error through the
    /// same path as a real problem, so delivery can be checked in PostHog Logs (`selftest_tag`).
    private static func runSelfTestIfRequested(processInfo: ProcessInfo) {
        let arguments = processInfo.arguments
        guard let index = arguments.firstIndex(of: "-ShotGuideDebugDiagnosticsSelfTest") else { return }
        let tag = arguments.indices.contains(index + 1) ? arguments[index + 1] : "none"
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            CameraDiagnostics.shared.record("diagnostics_selftest_timeout", fields: [
                "selftest_tag": tag, "sample_file_name": "IMG_0001.MOV", "reason": "saved to /private/var/mobile/a/b.mov"
            ])
            CameraDiagnostics.shared.record(
                error: NSError(domain: "BOKKISelfTest", code: 1120),
                event: "diagnostics_selftest", fields: ["selftest_tag": tag])
            flush()   // once: a second flush while the first is in flight delivered the batch twice
        }
    }
    #endif

    static func projectToken(from value: Any?) -> String? {
        guard let token = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty, !token.hasPrefix("$(") else { return nil }
        return token
    }

    /// The level a diagnostics event is sent at, or nil when it stays on the device. `record(error:)`
    /// events are errors; other events are sent only when their name says something went wrong.
    static func level(forEvent event: String, isError: Bool) -> Level? {
        if isError { return .error }
        if quietEvents.contains(event) { return nil }
        if let level = lossEvents[event] { return level }
        let words = Set(event.lowercased().split(separator: "_").map(String.init))
        if !words.isDisjoint(with: ["failed", "failure", "error", "errors", "crash", "exception", "fatal"]) {
            return .error
        }
        if !words.isDisjoint(with: ["interrupted", "timeout", "timed", "expired", "rejected", "unavailable",
                                    "dropped", "stalled", "lost", "mismatch", "missing", "aborted", "invalid",
                                    "corrupt", "exhausted", "watchdog", "abandoned", "emergency"]) {
            return .warn
        }
        return nil
    }

    /// PAIDQA1120: a tap while the camera is busy is not a problem; these stay on the device.
    static let quietEvents: Set<String> = [
        "capture_rejected", "camera_mode_change_rejected", "capture_mode_rejected", "recording_start_rejected",
        "multi_photo_capture_ignored"
    ]

    /// PAIDQA1120: events whose name has no problem word but that mean a take was lost, cut short or
    /// saved incomplete.
    static let lossEvents: [String: Level] = [
        "recording_handoff_finish_never_arrived": .error,
        "recording_handoff_finished_without_file": .error,
        "photo_capture_late_delivery_window_closed": .error,
        "photo_media_services_reset": .error,
        "writer_audio_settings_none_valid": .error,
        "recording_stopped_storage_low": .warn,
        "recording_ended_by_system": .warn,
        "multicam_take_kept_one_side": .warn,
        "horizon_lock_take_saved_without_audio": .warn,
        "multi_photo_saved_without_lens": .warn,
        "lut_live_bake_non_finite": .warn,
        "lut_live_bake_render_unwritten": .warn,
        "stabilization_degraded": .warn
    ]

    /// Called by `CameraDiagnostics.record` for every event; sends the problem ones.
    static func report(event: String, fields: [String: String], isError: Bool) {
        // Cheap checks stay on the caller so the 2 s / 20 limits count at report time, in call order.
        guard started, let level = level(forEvent: event, isError: isError),
              !isBackgroundInterruption(event: event, fields: fields),
              limiter.admit(event, now: ProcessInfo.processInfo.systemUptime) else { return }
        let sink = sink
        workQueue.async {
            var attributes = ProductDiagnosticsRedactor.sanitizedAttributes(fields)
            attributes["event"] = event
            sink.log(level, event, attributes: attributes)
        }
    }

    /// The session was interrupted because the app went to the background (reason 1,
    /// `AVCaptureSession.InterruptionReason.videoDeviceNotAvailableInBackground`): expected, not a problem.
    static func isBackgroundInterruption(event: String, fields: [String: String]) -> Bool {
        (event == "capture_session_interrupted" || event == "multi_photo_service_capture_session_interrupted")
            && fields["reason"] == "1"
    }

    /// Tests only: returns after every report, flush and crash queued so far has reached the sink.
    static func drainForTests() {
        workQueue.sync {}
    }

    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    /// Tests only: route logs to `sink` as if the SDK had started.
    static func startForTests(sink: ProductDiagnosticsSink) {
        self.sink = sink
        limiter.reset()
        started = true
    }

    static func stopForTests() {
        started = false
        sink = PostHogDiagnosticsSink()
    }
    #endif

    fileprivate static func reportCrash(_ attributes: [String: String]) {
        guard started else { return }
        let sink = sink
        workQueue.async {
            sink.log(.fatal, "crash", attributes: ProductDiagnosticsRedactor.sanitizedAttributes(attributes))
            sink.flush()
        }
    }
}

/// Keeps only fields that cannot identify a person, a place or a file.
enum ProductDiagnosticsRedactor {
    static let redactedPath = "<path>"
    static let redactedURL = "<url>"
    static let redactedEmail = "<email>"
    static let redactedFileName = "<file>"
    static let maximumValueLength = 160

    /// Keys that may hold a file name, path, place, text or an OS message are dropped outright.
    private static let blockedKeyFragments = [
        "path", "url", "file", "name", "folder", "directory", "email", "user", "title", "description",
        "message", "text", "transcript", "script", "location", "latitude", "longitude", "coordinate", "gps",
        "altitude", "address", "place", "city", "country", "identifier", "asset", "album", "token", "ssid",
        "uuid", "job_id", "take_id",
        // RELREVIEW1123: the DiskSpace reason E174.1 forbids sending free space off the device.
        "free_bytes",
        // RELREVIEW1124: a time counted from boot is SystemBootTime (35F9.1) data; only elapsed times may leave the device.
        "log_host_seconds"
    ]

    /// Safe keys that contain a blocked fragment.
    private static let allowedKeys: Set<String> = [
        "error_domain", "error_code", "error_type", "device_model", "event"
    ]

    private static let patterns: [(NSRegularExpression, String)] = {
        func regex(_ pattern: String) -> NSRegularExpression {
            // Constant patterns; a failure here is a programming error caught by tests.
            try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        }
        return [
            (regex(#"[a-z][a-z0-9+.-]*://\S+"#), redactedURL),
            (regex(#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#), redactedEmail),
            (regex(#"(?:~|\.{1,2})?(?:/[^\s/"':;,]+){2,}/?"#), redactedPath),
            (regex(#"[^\s/"':;,]+\.(?:mp4|mov|m4v|heic|heif|jpg|jpeg|png|dng|wav|m4a|cube|json|jsonl|txt)\b"#),
             redactedFileName),
            (regex(#"[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}"#), "<id>")
        ]
    }()

    static func redact(_ text: String) -> String {
        let redacted = patterns.reduce(text) { partial, entry in
            let range = NSRange(partial.startIndex..., in: partial)
            return entry.0.stringByReplacingMatches(in: partial, range: range, withTemplate: entry.1)
        }
        return redacted.count > maximumValueLength ? String(redacted.prefix(maximumValueLength)) + "…" : redacted
    }

    static func isBlockedKey(_ key: String) -> Bool {
        if allowedKeys.contains(key) { return false }
        let lowered = key.lowercased()
        if lowered.hasPrefix("underlying_"), lowered.hasSuffix("_domain") || lowered.hasSuffix("_code") { return false }
        return blockedKeyFragments.contains { lowered.contains($0) }
    }

    static let redactedText = "<text>"

    /// PAIDQA1120 (owner decision 11/20): keys that carry an error's wording. Call sites put
    /// `localizedDescription` and alert text under them, which the rule above says never leaves the device.
    static func isErrorTextKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return lowered == "error" || lowered == "reason" || lowered.contains("failure")
            || lowered.hasSuffix("_error") || lowered.hasSuffix("_reason")
    }

    /// A sentence (anything with a space) under an error-text key is replaced; a short token such as
    /// `convergence_timeout` or a code stays.
    static func sanitizedAttributes(_ fields: [String: String]) -> [String: String] {
        fields.reduce(into: [:]) { result, entry in
            guard !isBlockedKey(entry.key) else { return }
            let isSentence = entry.value.trimmingCharacters(in: .whitespacesAndNewlines)
                .contains(where: \.isWhitespace)
            result[entry.key] = isErrorTextKey(entry.key) && isSentence ? redactedText : redact(entry.value)
        }
    }
}

/// At most one log per event name every 2 seconds and 20 per launch, so a per-frame warning cannot flood.
final class ProductDiagnosticsRateLimiter: @unchecked Sendable {
    static let minimumInterval: TimeInterval = 2
    static let maximumPerEvent = 20

    private let lock = NSLock()
    private var last: [String: TimeInterval] = [:]
    private var counts: [String: Int] = [:]

    func reset() {
        lock.lock(); defer { lock.unlock() }
        last.removeAll(); counts.removeAll()
    }

    func admit(_ event: String, now: TimeInterval) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let previous = last[event], now - previous < Self.minimumInterval { return false }
        let count = counts[event, default: 0]
        guard count < Self.maximumPerEvent else { return false }
        last[event] = now
        counts[event] = count + 1
        return true
    }
}

/// Crashes arrive from MetricKit on the next launch. Only the exception type, code, signal and app build
/// are sent; the call stack and the termination text stay on the device.
final class ProductDiagnosticsCrashReporter: NSObject, MXMetricManagerSubscriber {
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                var fields = ["app_build": crash.metaData.applicationBuildVersion,
                              "os_version": crash.metaData.osVersion,
                              "device_model": crash.metaData.deviceType]
                if let type = crash.exceptionType { fields["exception_type"] = type.stringValue }
                if let code = crash.exceptionCode { fields["exception_code"] = code.stringValue }
                if let signal = crash.signal { fields["signal"] = signal.stringValue }
                ProductDiagnostics.reportCrash(fields)
            }
        }
    }
}

protocol ProductDiagnosticsSink {
    func start(projectToken: String)
    func flush()
    func log(_ level: ProductDiagnostics.Level, _ body: String, attributes: [String: String])
}

struct PostHogDiagnosticsSink: ProductDiagnosticsSink {
    func start(projectToken: String) {
        #if canImport(PostHog)
        let config = PostHogConfig(projectToken: projectToken, host: ProductDiagnostics.host)
        // Logs only. No screen, lifecycle, interaction, exception or feature-flag traffic, and any
        // event that would still be produced is dropped before it is queued.
        config.captureScreenViews = false
        config.captureApplicationLifecycleEvents = false
        config.captureElementInteractions = false
        config.sessionReplay = false
        config.preloadFeatureFlags = false
        config.errorTrackingConfig.autoCapture = false
        config.personProfiles = .never
        config.setBeforeSend { _ in nil }

        config.logs.serviceName = ProductDiagnostics.serviceName
        config.logs.environment = ProductDiagnostics.environment
        config.logs.setBeforeSend { record in
            guard record.level == .warn || record.level == .error || record.level == .fatal else { return nil }
            record.body = ProductDiagnosticsRedactor.redact(record.body)
            record.attributes = ProductDiagnosticsRedactor.sanitizedAttributes(
                record.attributes.compactMapValues { $0 as? String ?? String(describing: $0) })
            record.screenName = nil
            // RELPAY1123: no person or session link on any record.
            record.distinctId = nil
            record.sessionId = nil
            return record
        }
        PostHogSDK.shared.setup(config)
        #endif
    }

    func flush() {
        #if canImport(PostHog)
        PostHogSDK.shared.flush()
        #endif
    }

    func log(_ level: ProductDiagnostics.Level, _ body: String, attributes: [String: String]) {
        #if canImport(PostHog)
        guard let logger = PostHogSDK.shared.logger else { return }
        switch level {
        case .warn: logger.warn(body, attributes: attributes)
        case .error: logger.error(body, attributes: attributes)
        case .fatal: logger.fatal(body, attributes: attributes)
        }
        #endif
    }
}
