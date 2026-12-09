import CameraContracts
import CameraLUTRender
import Darwin
import Foundation

/// PHG1208A01 (owner decision 2026-12-08): anonymous usage events — app launch, screen entry, the capture
/// settings and outcome of a take, and save durations — sent as PostHog Events beside the error and crash
/// logs of `ProductDiagnostics`. The SDK is started once, by `ProductDiagnostics.start`; this type never
/// starts it.
///
/// Every name is from a closed list (anything else is dropped here and again in the SDK's `beforeSend`),
/// and every property goes through `ProductDiagnosticsRedactor`. Never a photo, video, file name, path,
/// URL, location, typed text, device name or a look's city name. No session replay, no automatic screen,
/// lifecycle or interaction events, no person profile, no GeoIP.
enum ProductUsage {
    enum Event: String, CaseIterable {
        case appOpen = "app_open"
        case screenView = "screen_view"
        case featureUsed = "feature_used"
        case perf
    }

    enum Screen: String, CaseIterable {
        case camera, settings, advanced_settings, gallery, calibration, creator_prompt, about
    }

    enum Entry: String {
        case direct, deep_link, widget
    }

    enum Result: String {
        case ok, fail, cancel
    }

    /// `feature_used`: feature → allowed actions.
    static let features: [String: Set<String>] = [
        "mode": ["select"],
        "record": ["start", "stop", "cancel"],
        "photo": ["capture"],
        "lut": ["select", "clear"],
        "quality": ["resolution_change", "fps_change", "codec_change"],
        "camera_setting": ["aperture_change", "wb_change", "stabilization_change", "grid_toggle",
                           "horizon_lock_toggle"],
        "calibration": ["start", "grid_received", "result_shown"],
        "save": ["photos", "files", "share"],
        "timer": ["set", "clear"]
    ]

    static let perfOperations: Set<String> = ["first_preview", "record_start", "save_photo", "save_video"]

    /// Look kinds; the look's own (city) name never leaves the device.
    enum LUTKind: String {
        case city_lut, recipe, custom, none
    }

    static let app = "bokki-cam"
    static let schema = 1

    /// SDK properties kept on a usage event; every other `$` property is dropped.
    static let allowedSDKProperties: Set<String> = [
        "$lib", "$lib_version", "$os_name", "$os_version", "$device_model", "$device_type", "$app_version",
        "$app_build", "$locale", "$screen_width", "$screen_height", "$is_testflight", "$is_emulator",
        "$process_person_profile", "$geoip_disable"
    ]

    static func allowsEvent(_ name: String) -> Bool { Event(rawValue: name) != nil }

    /// Keeps numbers and redacted text under keys the diagnostics redactor allows, plus the listed SDK keys,
    /// and pins the event to no person profile and no GeoIP.
    static func sanitizedProperties(_ properties: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in properties {
            if key.hasPrefix("$") {
                if allowedSDKProperties.contains(key) { result[key] = value }
                continue
            }
            guard !ProductDiagnosticsRedactor.isBlockedKey(key) else { continue }
            switch value {
            case let text as String:
                guard !ProductDiagnosticsRedactor.isClockReading(key, text) else { continue }
                result[key] = ProductDiagnosticsRedactor.redact(text)
            case let number as NSNumber:
                guard !ProductDiagnosticsRedactor.isClockReading(key, number.stringValue) else { continue }
                result[key] = number
            default:
                continue
            }
        }
        result["$process_person_profile"] = false
        result["$geoip_disable"] = true
        return result
    }

    // MARK: Sending

    nonisolated(unsafe) private static var sentAppOpen = false
    nonisolated(unsafe) private static var currentScreen: (screen: Screen, since: TimeInterval)?
    private static let lock = NSLock()
    static let firstOpenKey = "productUsage.firstOpenSent"

    /// `app_open`, once per process, when the app first becomes active.
    static func appOpened(entry: Entry = .direct, defaults: UserDefaults = .standard) {
        let shouldSend = lock.withLock { () -> Bool in
            guard !sentAppOpen else { return false }
            sentAppOpen = true
            return true
        }
        guard shouldSend else { return }
        let isFirstOpen = !defaults.bool(forKey: firstOpenKey)
        defaults.set(true, forKey: firstOpenKey)
        var properties: [String: Any] = ["is_first_open": isFirstOpen, "entry": entry.rawValue]
        if let launch = processLaunchMilliseconds() { properties["launch_ms"] = launch }
        send(.appOpen, properties)
    }

    /// `screen_view` when `screen` first shows; `stay_ms` is how long the previous screen was shown.
    static func screen(_ screen: Screen, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // The same screen again keeps its clock and sends nothing.
        let (isNew, previous) = lock.withLock { () -> (Bool, (screen: Screen, since: TimeInterval)?) in
            let previous = currentScreen
            guard previous?.screen != screen else { return (false, previous) }
            currentScreen = (screen, now)
            return (true, previous)
        }
        guard isNew else { return }
        var properties: [String: Any] = ["screen": screen.rawValue]
        if let previous {
            properties["from_screen"] = previous.screen.rawValue
            properties["stay_ms"] = milliseconds(now - previous.since)
        }
        send(.screenView, properties)
    }

    /// The screen under a closed sheet shows again (no event; it only restarts the stay clock).
    static func returned(to screen: Screen, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lock.withLock { currentScreen = (screen, now) }
    }

    static func feature(_ feature: String, _ action: String, result: Result = .ok, _ extra: [String: Any] = [:]) {
        guard features[feature]?.contains(action) == true else { return }
        var properties = extra
        properties["feature"] = feature
        properties["action"] = action
        properties["result"] = result.rawValue
        send(.featureUsed, properties)
    }

    static func perf(_ operation: String, seconds: TimeInterval, result: Result = .ok, _ extra: [String: Any] = [:]) {
        guard perfOperations.contains(operation), seconds.isFinite, seconds >= 0 else { return }
        var properties = extra
        properties["operation"] = operation
        properties["duration_ms"] = milliseconds(seconds)
        properties["result"] = result.rawValue
        send(.perf, properties)
    }

    private static func send(_ event: Event, _ properties: [String: Any]) {
        var properties = properties
        properties["app"] = app
        properties["schema"] = schema
        properties["app_version"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        properties["build"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        properties["build_channel"] = buildChannel
        properties["locale"] = Locale.current.identifier
        ProductDiagnostics.capture(event.rawValue, properties: properties.compactMapValues { $0 })
    }

    static let buildChannel: String = {
        if ProductDiagnostics.environment == "debug" { return "debug" }
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" ? "testflight" : "app_store"
    }()

    // MARK: App hooks

    /// The app's presentation surfaces (`camera_ui_presentation_changed`) that are screens here.
    static func screen(forSurface surface: String) -> Screen? {
        switch surface {
        case "controls": .settings
        case "recent_capture": .gallery
        case "creator_settings": .creator_prompt
        case "calibration": .calibration
        default: nil
        }
    }

    /// A surface over the camera opened or closed.
    static func presentation(_ surface: String, isPresented: Bool) {
        guard let screen = screen(forSurface: surface) else { return }
        if isPresented { self.screen(screen) } else { returned(to: .camera) }
    }

    nonisolated(unsafe) private static var sentFirstPreview = false

    /// `perf first_preview`: process start to the first camera ready, once per launch.
    static func firstPreviewReady(mode: String) {
        let shouldSend = lock.withLock { () -> Bool in
            guard !sentFirstPreview else { return false }
            sentFirstPreview = true
            return true
        }
        guard shouldSend, let launch = processLaunchMilliseconds() else { return }
        perf("first_preview", seconds: Double(launch) / 1_000, ["mode": mode])
    }

    nonisolated(unsafe) private static var droppedAtTakeStart: UInt64?

    /// The session's dropped-frame count when a take starts, so the stop can report the take's own.
    static func takeStarted() {
        let dropped = CameraDiagnostics.shared.runtimeResourceSnapshot?.droppedFrameCount
        lock.withLock { droppedAtTakeStart = dropped }
    }

    /// `feature_used record stop` with the take's length range and dropped-frame range.
    static func takeStopped(_ attributes: [String: Any], seconds: TimeInterval, passed: Bool) {
        let now = CameraDiagnostics.shared.runtimeResourceSnapshot?.droppedFrameCount
        let start = lock.withLock { () -> UInt64? in
            defer { droppedAtTakeStart = nil }
            return droppedAtTakeStart
        }
        var attributes = attributes
        attributes["duration_bucket"] = durationBucket(seconds: seconds)
        if let now, let start, now >= start {
            attributes["dropped_frames_bucket"] = droppedFramesBucket(Int(clamping: now - start))
        }
        feature("record", "stop", result: passed ? .ok : .fail, attributes)
    }

    /// A save to Photos finished: `perf save_photo|save_video` and `feature_used save photos`.
    static func saved(_ operation: String, seconds: TimeInterval, bytes: Int64) {
        let size = sizeBucket(bytes: bytes)
        perf(operation, seconds: seconds, ["size_bucket": size])
        feature("save", "photos", ["size_bucket": size])
    }

    static func token(_ value: Any) -> String {
        if let raw = value as? any RawRepresentable, let text = raw.rawValue as? String { return text }
        return String(describing: value)
    }

    /// Mode, codec, resolution and frame rate of a take, under the app's own names.
    static func takeAttributes(_ settings: ShotGuideCaptureSettings) -> [String: Any] {
        var attributes: [String: Any] = ["mode": settings.mode.rawValue]
        if !settings.mode.isPhotoMode {
            attributes["codec"] = token(settings.videoCodec)
            attributes["resolution"] = token(settings.videoResolution)
            attributes["fps"] = Int(settings.frameRate.rounded())
        } else {
            attributes["codec"] = token(settings.photoCodec)
            attributes["resolution"] = token(settings.photoResolution)
        }
        return attributes
    }

    /// `feature_used` for what the user changed through the settings binding (one tap may change several).
    static func settingsChanged(from old: ShotGuideCaptureSettings, to new: ShotGuideCaptureSettings) {
        if old.videoCodec != new.videoCodec {
            feature("quality", "codec_change", ["value_bucket": token(new.videoCodec), "mode": new.mode.rawValue])
        }
        if old.timerDuration != new.timerDuration {
            let seconds = Int(new.timerDuration.rounded())
            feature("timer", seconds > 0 ? "set" : "clear", ["value_bucket": "\(seconds)s"])
        }
        if old.whiteBalanceControlMode != new.whiteBalanceControlMode {
            feature("camera_setting", "wb_change", ["value_bucket": token(new.whiteBalanceControlMode)])
        }
        if old.videoStabilizationChoice != new.videoStabilizationChoice {
            feature("camera_setting", "stabilization_change",
                    ["value_bucket": new.videoStabilizationChoice.map { token($0) } ?? "off"])
        }
        if old.horizonLockMode != new.horizonLockMode {
            feature("camera_setting", "horizon_lock_toggle", ["value_bucket": token(new.horizonLockMode)])
        }
        if old.gridPreset != new.gridPreset || old.nByNGridDimension != new.nByNGridDimension {
            feature("camera_setting", "grid_toggle", ["value_bucket": token(new.gridPreset)])
        }
        if old.softwareApertureEnabled != new.softwareApertureEnabled || old.simulatedAperture != new.simulatedAperture {
            let value = new.softwareApertureEnabled ? String(format: "f%.1f", new.simulatedAperture) : "off"
            feature("camera_setting", "aperture_change", ["value_bucket": value])
        }
    }

    // MARK: Buckets (no exact sizes or lengths leave the device)

    static func milliseconds(_ seconds: TimeInterval) -> Int {
        guard seconds.isFinite else { return 0 }
        return Int((max(0, seconds) * 1_000).rounded())
    }

    static func durationBucket(seconds: TimeInterval) -> String {
        switch seconds {
        case ..<5: "<5s"
        case ..<30: "5-30s"
        case ..<120: "30s-2m"
        case ..<600: "2-10m"
        case ..<1_800: "10-30m"
        default: "30m+"
        }
    }

    static func droppedFramesBucket(_ count: Int) -> String {
        switch count {
        case ...0: "0"
        case 1...5: "1-5"
        case 6...30: "6-30"
        default: "30+"
        }
    }

    static func sizeBucket(bytes: Int64) -> String {
        switch Double(bytes) / 1_000_000 {
        case ..<5: "<5MB"
        case ..<50: "5-50MB"
        case ..<500: "50-500MB"
        case ..<2_000: "0.5-2GB"
        default: "2GB+"
        }
    }

    /// A look id as its kind; the city name stays on the device.
    static func lutKind(_ id: String?) -> LUTKind {
        guard let id, !id.isEmpty, id != "identity" else { return .none }
        if id.hasPrefix("user-") { return .custom }
        if CameraLUTRecipe.baseIdentifier(id) != id { return .recipe }   // a look adjusted and frozen
        if id.hasPrefix("recipe-") { return .recipe }
        return .city_lut
    }

    /// Milliseconds from process start (kernel start time) to now.
    static func processLaunchMilliseconds() -> Int? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return nil }
        let start = info.kp_proc.p_starttime
        let started = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        let elapsed = Date().timeIntervalSince1970 - started
        guard elapsed.isFinite, elapsed >= 0, elapsed < 600 else { return nil }
        return milliseconds(elapsed)
    }

    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    static func resetForTests() {
        lock.withLock {
            sentAppOpen = false
            sentFirstPreview = false
            currentScreen = nil
        }
    }
    #endif
}
