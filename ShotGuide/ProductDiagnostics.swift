import Foundation
import MetricKit
#if canImport(PostHog)
import PostHog
#endif

/// POSTHOG1116 (owner decision 2026-11-16, same policy as BOKKI Encoder): when something goes wrong, the
/// problem is sent to PostHog Logs (US) so it can be fixed. Only warnings and errors leave the device.
///
/// ERRSEND1126 (owner decision 2026-11-26): an error, a lost take and an interrupted camera are sent at once,
/// with the diagnostic events that led to them (`recent_log`).
///
/// PHG1208A01 (owner decision 2026-12-08, replaces "errors only"): usage events are collected too — app
/// launch, screen entry, capture settings and outcome of a take (mode, codec, resolution, frame rate,
/// duration bucket, dropped-frame bucket), and save durations — alongside the existing error and crash
/// pipeline (`ProductUsage`, PostHog Events). Automatic capture stays off: no session replay, no automatic
/// screen or lifecycle events, no element interactions, no person profile, and never a video, photo, file
/// name, path or location. Always on when a token is present; disclosed in the privacy policy, the in-app
/// notice and the App Store privacy label.
///
/// Privacy rules, enforced here rather than at each call site:
/// - Usage events only from `ProductUsage`'s closed list; no session replay, no automatic screen,
///   lifecycle or interaction events, no person profiles.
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
    private static let recent = ProductDiagnosticsRecentEvents()
    /// ERRSEND1126: an error waits this long (so errors that come together leave together), and two error
    /// flushes are this far apart (a flush while one is in flight delivered a batch twice).
    nonisolated(unsafe) static var errorFlushDelay: TimeInterval = 1
    static let errorFlushSpacing: TimeInterval = 5
    // Only touched on `workQueue`.
    nonisolated(unsafe) private static var errorFlushPending = false
    nonisolated(unsafe) private static var lastErrorFlush = -TimeInterval.infinity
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

    private static func scheduleErrorFlush() {
        guard !errorFlushPending else { return }
        errorFlushPending = true
        let now = ProcessInfo.processInfo.systemUptime
        let delay = max(errorFlushDelay, lastErrorFlush + errorFlushSpacing - now)
        workQueue.asyncAfter(deadline: .now() + delay) {
            errorFlushPending = false
            lastErrorFlush = ProcessInfo.processInfo.systemUptime
            sink.flush()
        }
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
            // The error sends itself (ERRSEND1126).
            CameraDiagnostics.shared.record(
                error: NSError(domain: "BOKKISelfTest", code: 1120),
                event: "diagnostics_selftest", fields: ["selftest_tag": tag])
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

    /// ERRSEND1126: warnings the user sees as the camera stopping; sent like an error, as are `lossEvents`.
    static let interruptionEvents: Set<String> = [
        "capture_session_interrupted", "multi_photo_service_capture_session_interrupted"
    ]

    static func isUrgent(event: String, level: Level) -> Bool {
        level != .warn || interruptionEvents.contains(event) || lossEvents[event] != nil
    }

    /// Called by `CameraDiagnostics.record` for every event; sends the problem ones.
    static func report(event: String, fields: [String: String], isError: Bool) {
        // Cheap checks stay on the caller so the 2 s / 20 limits count at report time, in call order.
        guard started else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let level = level(forEvent: event, isError: isError)
        // The history is taken before this event joins it.
        let urgent = level.map { isUrgent(event: event, level: $0) } ?? false
        let history = urgent ? recent.snapshot() : nil
        recent.append(.init(time: now, event: event, fields: fields))
        guard let level, !isBackgroundInterruption(event: event, fields: fields),
              limiter.admit(event, now: now) else { return }
        let sink = sink
        workQueue.async {
            var attributes = ProductDiagnosticsRedactor.sanitizedAttributes(fields)
            attributes["event"] = event
            attributes[ProductDiagnosticsRecentEvents.attributeKey] = nil
            if let history, !history.isEmpty {
                attributes[ProductDiagnosticsRecentEvents.attributeKey] =
                    ProductDiagnosticsRecentEvents.text(history, now: now)
            }
            sink.log(level, event, attributes: attributes)
            if urgent { scheduleErrorFlush() }
        }
    }

    /// The session was interrupted because the app went to the background (reason 1,
    /// `AVCaptureSession.InterruptionReason.videoDeviceNotAvailableInBackground`): expected, not a problem.
    static func isBackgroundInterruption(event: String, fields: [String: String]) -> Bool {
        (event == "capture_session_interrupted" || event == "multi_photo_service_capture_session_interrupted")
            && fields["reason"] == "1"
    }

    /// PHG1208A01: a usage event from `ProductUsage`, through the same started SDK and queue. Names outside
    /// the closed list are dropped; properties are sanitized again in the SDK's `beforeSend`.
    static func capture(_ name: String, properties: [String: Any]) {
        guard started, ProductUsage.allowsEvent(name) else { return }
        let sink = sink
        workQueue.async {
            sink.capture(name, properties: ProductUsage.sanitizedProperties(properties))
        }
    }

    /// Tests only: returns after every report, flush and crash queued so far has reached the sink.
    static func drainForTests() {
        workQueue.sync {}
    }

    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    /// Tests only: route logs to `sink` as if the SDK had started.
    static func startForTests(sink: ProductDiagnosticsSink) {
        workQueue.sync {
            self.sink = sink
            errorFlushPending = false
            lastErrorFlush = -.infinity
        }
        limiter.reset()
        recent.reset()
        started = true
    }

    static func stopForTests() {
        started = false
        errorFlushDelay = 1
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
    static let redactedImportedLUT = "user-lut"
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
        "log_host_seconds",
        // ERRSEND1126: free or needed space under its other names.
        "storage_bytes", "remaining_bytes"
    ]

    /// ERRSEND1126 (35F9.1): words of a key whose value is a clock reading counted from boot.
    private static let clockWords: Set<String> = ["pts", "uptime", "timestamp", "timestamps", "epoch", "host", "ns"]
    private static let wordPattern = try! NSRegularExpression(pattern: "[A-Z]+(?![a-z])|[A-Z]?[a-z]+")

    /// A boot clock can also hide under a plain `…_seconds` key; no duration the app logs is over an hour.
    static func isClockReading(_ key: String, _ value: String) -> Bool {
        let words = wordPattern.matches(in: key, range: NSRange(key.startIndex..., in: key))
            .compactMap { Range($0.range, in: key).map { key[$0].lowercased() } }
        if !clockWords.isDisjoint(with: words) { return true }
        return words.contains("seconds") && (Double(value).map { $0 > 3_600 } ?? false)
    }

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
            // The same id inside a longer value (a list, `look=user-…`).
            (regex(#"(?<![A-Za-z0-9_-])user-[^\s,;|:]+"#), redactedImportedLUT),
            (regex(#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#), redactedEmail),
            (regex(#"(?:~|\.{1,2})?(?:/[^\s/"':;,]+){2,}/?"#), redactedPath),
            (regex(#"[^\s/"':;,]+\.(?:mp4|mov|m4v|heic|heif|jpg|jpeg|png|dng|wav|m4a|cube|json|jsonl|txt)\b"#),
             redactedFileName),
            (regex(#"[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}"#), "<id>")
        ]
    }()

    private static func redactPatterns(_ text: String) -> String {
        patterns.reduce(text) { partial, entry in
            let range = NSRange(partial.startIndex..., in: partial)
            return entry.0.stringByReplacingMatches(in: partial, range: range, withTemplate: entry.1)
        }
    }

    static func redact(_ text: String) -> String {
        // ERRSEND1126: an imported look's id is `user-<file name>`; the name may hold spaces.
        if text.hasPrefix("user-") { return redactedImportedLUT }
        let redacted = redactPatterns(text)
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
            guard !isBlockedKey(entry.key), !isClockReading(entry.key, entry.value) else { return }
            // ERRSEND1126: built line by line under the same rules; only its own length limit applies.
            if entry.key == ProductDiagnosticsRecentEvents.attributeKey {
                result[entry.key] = String(redactPatterns(entry.value).suffix(ProductDiagnosticsRecentEvents.maximumLength))
                return
            }
            let isSentence = entry.value.trimmingCharacters(in: .whitespacesAndNewlines)
                .contains(where: \.isWhitespace)
            result[entry.key] = isErrorTextKey(entry.key) && isSentence ? redactedText : redact(entry.value)
        }
    }
}

/// ERRSEND1126: the last diagnostic events, kept in memory and sent only with an error, as one line each:
/// seconds before the error, event name, then `key=value`. A value that is not a short code or number
/// (it has a space or a non-ASCII character) is replaced, so no typed text or file name goes along.
final class ProductDiagnosticsRecentEvents: @unchecked Sendable {
    struct Entry: Sendable {
        let time: TimeInterval
        let event: String
        let fields: [String: String]
    }

    static let attributeKey = "recent_log"
    static let capacity = 60
    static let maximumLength = 8_000
    /// Already on the record itself.
    private static let repeatedKeys: Set<String> = ["app_version", "build_number", "device_model", "diagnostic_schema"]

    private let lock = NSLock()
    private var entries: [Entry] = []

    func reset() { lock.withLock { entries.removeAll() } }

    func append(_ entry: Entry) {
        lock.withLock {
            entries.append(entry)
            if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
        }
    }

    func snapshot() -> [Entry] { lock.withLock { entries } }

    /// Oldest first; when it is too long the oldest lines go.
    static func text(_ entries: [Entry], now: TimeInterval) -> String {
        var lines: [String] = []
        var length = 0
        for entry in entries.reversed() {
            let fields = ProductDiagnosticsRedactor.sanitizedAttributes(
                entry.fields.filter { !repeatedKeys.contains($0.key) && $0.key != attributeKey })
            let pairs = fields.sorted { $0.key < $1.key }.map { key, value in
                let isCode = value.allSatisfy { $0.isASCII && !$0.isWhitespace }
                return "\(key)=\(isCode ? value : ProductDiagnosticsRedactor.redactedText)"
            }
            let line = ([String(format: "-%.1fs", max(0, now - entry.time)), entry.event] + pairs).joined(separator: " ")
            length += line.count + 1
            if length > maximumLength { break }
            lines.append(line)
        }
        return lines.reversed().joined(separator: "\n")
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
    /// PHG1208A01: a usage event (PostHog Events, not Logs).
    func capture(_ name: String, properties: [String: Any])
}

struct PostHogDiagnosticsSink: ProductDiagnosticsSink {
    func start(projectToken: String) {
        #if canImport(PostHog)
        let config = PostHogConfig(projectToken: projectToken, host: ProductDiagnostics.host)
        // No automatic screen, lifecycle, interaction, exception or feature-flag traffic. PHG1208A01: only
        // `ProductUsage`'s closed list of events is queued, with its properties sanitized again; any other
        // event the SDK would produce is dropped.
        config.captureScreenViews = false
        config.captureApplicationLifecycleEvents = false
        config.captureElementInteractions = false
        config.sessionReplay = false
        config.preloadFeatureFlags = false
        config.errorTrackingConfig.autoCapture = false
        config.personProfiles = .never
        config.setBeforeSend { event in
            guard ProductUsage.allowsEvent(event.event) else { return nil }
            event.properties = ProductUsage.sanitizedProperties(event.properties)
            return event
        }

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

    func capture(_ name: String, properties: [String: Any]) {
        #if canImport(PostHog)
        PostHogSDK.shared.capture(name, properties: properties)
        #endif
    }
}
