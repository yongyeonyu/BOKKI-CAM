import Foundation
import OSLog
import AVFoundation
import DeviceHealthKit
import Metal
import UIKit
import Darwin
import SensorEngine
import VideoToolbox

enum CameraDeviceHealthAdapter {
    static func decision(
        snapshot: RuntimeResourceSnapshot,
        profile: DeviceResourceProfile
    ) -> ResourceDecision {
        DeviceHealthPolicy().decide(snapshot: ResourceSnapshot(
            activeProcessorCount: snapshot.activeProcessorCount,
            thermalState: thermalState(snapshot.thermalState),
            lowPowerMode: snapshot.lowPowerMode,
            hardwareCost: snapshot.cameraHardwareCost.map(Float.init),
            systemPressureCost: snapshot.cameraSystemPressureCost.map(Float.init),
            memoryPressure: memoryPressure(snapshot.memoryPressure),
            physicalMemoryBytes: snapshot.physicalMemoryBytes,
            availableMemoryBytes: snapshot.availableMemoryBytes,
            availableStorageBytes: snapshot.availableStorageBytes,
            storageWriteBytesPerSecond: snapshot.measuredStorageWriteBytesPerSecond,
            hardwareEncoderCount: snapshot.codecs.filter(\.hardwareEncode).count,
            preferredBufferedFrames: profile.preferredBufferedFrames,
            cacheMemoryFraction: profile.cacheMemoryFraction,
            profileReason: profile.resourceClass
        ))
    }

    static func allocationPlan(
        snapshot: RuntimeResourceSnapshot,
        profile: DeviceResourceProfile
    ) -> ResourceAllocationPlan {
        let decision = decision(snapshot: snapshot, profile: profile)
        let tier: ResourceTier = switch decision.allocationTier {
        case .maximum: .maximum
        case .balanced: .balanced
        case .resolutionPriority: .resolutionPriority
        case .survival: .survival
        }
        let allowed = Set(ResourceFeature.allCases.filter { feature in
            decision.allowedFeatures.contains {
                $0.rawValue == feature.rawValue
            }
        })
        return ResourceAllocationPlan(
            tier: tier,
            allowedFeatures: allowed,
            preferredBufferedFrames: decision.preferredBufferedFrames,
            cacheMemoryLimitBytes: decision.cacheMemoryLimitBytes,
            maximumConcurrentEncoders: decision.maximumConcurrentEncoders,
            reasons: decision.reasons
        )
    }

    private static func thermalState(_ value: String) -> DeviceThermalState {
        switch value.lowercased() {
        case "fair": .fair
        case "serious": .serious
        case "critical": .critical
        default: .nominal
        }
    }

    private static func memoryPressure(_ value: String) -> DeviceMemoryPressureState {
        switch value.lowercased() {
        case "normal": .normal
        case "warning": .warning
        case "critical": .critical
        default: .unknown
        }
    }
}

struct CameraDiagnosticEntry: Codable, Equatable, Sendable {
    let timestamp: String
    let sessionID: String
    let sequence: Int
    let event: String
    let fields: [String: String]
}

enum CameraPrivacySanitizer {
    static let redacted = "[redacted]"

    private static let embeddedPathPattern = try! NSRegularExpression(
        pattern: #"(?:file://)?/(?:Users|private|var|tmp|Library|Volumes)/[^\s,;\]\)\}\"']+"#
    )
    private static let captureDevicePattern = try! NSRegularExpression(
        pattern: #"com\.apple\.avfoundation\.avcapturedevice[^\s,;\]\)\}\"']*"#,
        options: [.caseInsensitive]
    )

    static func sanitizedFields(_ fields: [String: String]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: fields.map { key, value in
            (key, sanitizedString(value, key: key))
        })
    }

    static func sanitizedJSONData<T: Encodable>(
        _ value: T,
        dateEncodingStrategy: JSONEncoder.DateEncodingStrategy = .iso8601
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = dateEncodingStrategy
        let object = try JSONSerialization.jsonObject(with: encoder.encode(value))
        let sanitized = sanitizedJSONObject(object)
        return try JSONSerialization.data(
            withJSONObject: sanitized,
            options: [.prettyPrinted, .sortedKeys]
        )
    }

    static func sanitizedDiagnosticLogData(_ data: Data) -> Data {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        var sanitized = Data()
        for line in data.split(separator: 0x0A) {
            guard let entry = try? decoder.decode(CameraDiagnosticEntry.self, from: Data(line)),
                  var encoded = try? encoder.encode(CameraDiagnosticEntry(
                    timestamp: entry.timestamp,
                    sessionID: entry.sessionID,
                    sequence: entry.sequence,
                    event: entry.event,
                    fields: sanitizedFields(entry.fields)
                  )) else { continue }
            encoded.append(0x0A)
            sanitized.append(encoded)
        }
        return sanitized
    }

    private static func sanitizedJSONObject(_ value: Any, key: String? = nil) -> Any {
        if let string = value as? String {
            return sanitizedString(string, key: key)
        }
        if let values = value as? [Any] {
            return values.map { sanitizedJSONObject($0, key: key) }
        }
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (nestedKey, nestedValue) in dictionary {
                result[nestedKey] = sanitizedJSONObject(nestedValue, key: nestedKey)
            }
            return result
        }
        return value
    }

    private static func sanitizedString(_ value: String, key: String?) -> String {
        if let key, isSensitiveKey(key) { return redacted }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("/") || trimmed.lowercased().hasPrefix("file://") {
            return redacted
        }
        return replacingMatches(
            in: replacingMatches(in: value, regex: captureDevicePattern),
            regex: embeddedPathPattern
        )
    }

    private static func isSensitiveKey(_ key: String) -> Bool {
        let normalized = key.lowercased().filter(\.isLetter)
        return normalized.contains("path")
            || normalized.contains("filename")
            || normalized.contains("url")
            || normalized.contains("manifest")
            || normalized.contains("deviceid")
            || normalized == "device"
            || normalized.contains("uniqueid")
            || normalized.contains("cameraid")
            || normalized.contains("photolibraryidentifier")
            // RVWAP1015A: Photos opaque IDs are persistent library identifiers.
            || normalized.contains("assetidentifier")
            || normalized.contains("localidentifier")
    }

    private static func replacingMatches(in value: String, regex: NSRegularExpression) -> String {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.stringByReplacingMatches(
            in: value,
            range: range,
            withTemplate: redacted
        )
    }
}

// RESOPT1002: Synchronous capture activity readback for off-main export workers.
/// QPAUSE1031: queued processing yields to recording and to a short hold after each still shutter.
final class CameraProcessingActivity: @unchecked Sendable {
    static let shared = CameraProcessingActivity()
    static let captureDidBecomeIdle = Notification.Name("com.taption.shotguide.processing.capture-idle")
    /// NOBG1101 (user: process at capture, not later): this was 2 s, so every LUT photo sat idle for two
    /// seconds after the last shutter. The shutter already frees at exposure, and a job yields only to recording.
    static let stillCaptureHoldSeconds: TimeInterval = comparesWithBeforeNoBackground ? 2 : 0
    /// COREHW1101: on a measurement build, `-ShotGuideCompareBeforeBGMIN` restores the old hold and
    /// always-on roll in the same binary, so before and after are measured under one build.
    /// IP11NIGHT1101: `-ShotGuideCompareNoAutoDeferred` keeps Apple's deferred delivery off on a measurement build.
    static var comparesWithoutAutoDeferred: Bool {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        ProcessInfo.processInfo.arguments.contains("-ShotGuideCompareNoAutoDeferred")
        #else
        false
        #endif
    }

    static var comparesWithBeforeNoBackground: Bool {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        ProcessInfo.processInfo.arguments.contains("-ShotGuideCompareBeforeBGMIN")
        #else
        false
        #endif
    }
    private let lock = NSLock()
    private var recordingOwners = Set<ObjectIdentifier>()
    private var stillHoldUntil: TimeInterval = 0
    private var stillHoldGeneration = 0
    private let clock: @Sendable () -> TimeInterval

    init(clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
    }

    var isRecording: Bool { lock.withLock { !recordingOwners.isEmpty } }
    /// Recording, or a still capture within the last `stillCaptureHoldSeconds`.
    var isCaptureActive: Bool { lock.withLock { captureActiveLocked() } }

    func setRecording(_ active: Bool, owner: ObjectIdentifier) {
        let becameIdle = lock.withLock {
            let wasActive = captureActiveLocked()
            if active { recordingOwners.insert(owner) }
            else { recordingOwners.remove(owner) }
            return wasActive && !captureActiveLocked()
        }
        if becameIdle { NotificationCenter.default.post(name: Self.captureDidBecomeIdle, object: nil) }
    }

    /// Each shutter extends the hold; the idle notification fires once after the last one.
    func noteStillCapture(holdSeconds: TimeInterval = stillCaptureHoldSeconds) {
        let generation = lock.withLock {
            stillHoldUntil = max(stillHoldUntil, clock() + holdSeconds)
            stillHoldGeneration += 1
            return stillHoldGeneration
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + holdSeconds + 0.05) { [weak self] in
            guard let self else { return }
            let idle = lock.withLock { self.stillHoldGeneration == generation && !self.captureActiveLocked() }
            if idle { NotificationCenter.default.post(name: Self.captureDidBecomeIdle, object: nil) }
        }
    }

    /// Suspends in place (keeping the in-memory step) until capture is idle.
    func waitUntilCaptureIdle() async throws {
        while isCaptureActive {
            try await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
    }

    private func captureActiveLocked() -> Bool {
        !recordingOwners.isEmpty || clock() < stillHoldUntil
    }
}

private enum RuntimeResourceProbe {
    static func capture(
        machineIdentifier: String,
        volumeURL: URL,
        fileManager: FileManager
    ) -> RuntimeResourceSnapshot {
        let processInfo = ProcessInfo.processInfo
        let physicalMemory = processInfo.physicalMemory
        let residentMemory = CameraDiagnostics.residentMemoryBytesForProbe()
        let availableMemory = UInt64(max(0, os_proc_available_memory()))
        let storageAttributes = try? fileManager.attributesOfFileSystem(forPath: volumeURL.path)
        let availableStorage = (storageAttributes?[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0
        // APPOPT1116 (review #3): the GPU lookup and the 1 MB fsync write probe ran on the main thread at every
        // launch. They now run afterwards on a utility queue (`measureDeferredHardware`), and the snapshot
        // carries them from then on. Neither feeds the allocation plan, so the plan made here is unchanged.

        return RuntimeResourceSnapshot(
            machineIdentifier: machineIdentifier,
            processorCount: processInfo.processorCount,
            activeProcessorCount: processInfo.activeProcessorCount,
            physicalMemoryBytes: physicalMemory,
            availableMemoryBytes: availableMemory,
            residentMemoryBytes: residentMemory,
            gpuName: "pending",
            gpuRecommendedWorkingSetBytes: 0,
            availableStorageBytes: availableStorage,
            measuredStorageWriteBytesPerSecond: nil,
            thermalState: thermalStateName(processInfo.thermalState),
            lowPowerMode: processInfo.isLowPowerModeEnabled,
            memoryPressure: memoryPressure(
                availableMemoryBytes: availableMemory,
                physicalMemoryBytes: physicalMemory
            ),
            codecs: codecCapabilities()
        )
    }

    /// Off the main thread only: GPU identity and a 1 MB synchronised write to the diagnostics volume.
    static func measureDeferredHardware(volumeURL: URL, fileManager: FileManager) -> DeferredHardwareProbe {
        let gpu = MTLCreateSystemDefaultDevice()
        return DeferredHardwareProbe(
            gpuName: gpu?.name ?? "unavailable",
            gpuRecommendedWorkingSetBytes: gpu?.recommendedMaxWorkingSetSize ?? 0,
            measuredStorageWriteBytesPerSecond: measureStorageWrite(in: volumeURL, fileManager: fileManager)
        )
    }

    static func refresh(_ snapshot: RuntimeResourceSnapshot) -> RuntimeResourceSnapshot {
        let processInfo = ProcessInfo.processInfo
        let availableMemory = UInt64(max(0, os_proc_available_memory()))
        return snapshot.withRuntimeState(
            availableMemoryBytes: availableMemory,
            residentMemoryBytes: CameraDiagnostics.residentMemoryBytesForProbe(),
            thermalState: thermalStateName(processInfo.thermalState),
            lowPowerMode: processInfo.isLowPowerModeEnabled,
            memoryPressure: memoryPressure(
                availableMemoryBytes: availableMemory,
                physicalMemoryBytes: processInfo.physicalMemory
            )
        )
    }

    private static func measureStorageWrite(
        in directory: URL,
        fileManager: FileManager,
        byteCount: Int = 1 * 1_024 * 1_024
    ) -> Double? {
        let url = directory.appendingPathComponent(
            ".shotguide-storage-probe-\(UUID().uuidString)",
            isDirectory: false
        )
        let data = Data(repeating: 0, count: byteCount)
        let start = DispatchTime.now().uptimeNanoseconds
        defer { try? fileManager.removeItem(at: url) }

        guard fileManager.createFile(atPath: url.path, contents: nil) else { return nil }
        do {
            let handle = try FileHandle(forWritingTo: url)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
            guard elapsed > 0 else { return nil }
            return Double(byteCount) / elapsed
        } catch {
            return nil
        }
    }

    private static func codecCapabilities() -> [RuntimeCodecCapability] {
        [
            RuntimeCodecCapability(
                codec: "h264",
                hardwareEncode: hardwareEncodeSupported(kCMVideoCodecType_H264),
                hardwareDecode: VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)
            ),
            RuntimeCodecCapability(
                codec: "hevc",
                hardwareEncode: hardwareEncodeSupported(kCMVideoCodecType_HEVC),
                hardwareDecode: VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
            ),
            RuntimeCodecCapability(
                codec: "prores",
                hardwareEncode: hardwareEncodeSupported(kCMVideoCodecType_AppleProRes422),
                hardwareDecode: VTIsHardwareDecodeSupported(kCMVideoCodecType_AppleProRes422)
            )
        ]
    }

    private static func hardwareEncodeSupported(_ codec: CMVideoCodecType) -> Bool {
        var encoderList: CFArray?
        guard VTCopyVideoEncoderList(nil, &encoderList) == noErr,
              let encoderList,
              let encoders = encoderList as? [[String: Any]] else {
            return false
        }
        let codecKey = kVTVideoEncoderList_CodecType as String
        let hardwareKey = kVTVideoEncoderList_IsHardwareAccelerated as String
        return encoders.contains { encoder in
            guard let listedCodec = (encoder[codecKey] as? NSNumber)?.uint32Value,
                  listedCodec == codec else { return false }
            return (encoder[hardwareKey] as? NSNumber)?.boolValue
                ?? (encoder[hardwareKey] as? Bool)
                ?? false
        }
    }

    private static func memoryPressure(
        availableMemoryBytes: UInt64,
        physicalMemoryBytes: UInt64
    ) -> String {
        DeviceHealthPolicy.memoryPressure(availableMemoryBytes: availableMemoryBytes,
                                         physicalMemoryBytes: physicalMemoryBytes).rawValue
    }

    private static func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
        state.shotGuideName
    }
}

/// APPOPT1116 (review #3): the launch-time hardware facts measured after `CameraDiagnostics.init`, off main.
struct DeferredHardwareProbe: Equatable, Sendable {
    let gpuName: String
    let gpuRecommendedWorkingSetBytes: UInt64
    let measuredStorageWriteBytesPerSecond: Double?

    func applied(to snapshot: RuntimeResourceSnapshot) -> RuntimeResourceSnapshot {
        RuntimeResourceSnapshot(
            machineIdentifier: snapshot.machineIdentifier,
            processorCount: snapshot.processorCount,
            activeProcessorCount: snapshot.activeProcessorCount,
            physicalMemoryBytes: snapshot.physicalMemoryBytes,
            availableMemoryBytes: snapshot.availableMemoryBytes,
            residentMemoryBytes: snapshot.residentMemoryBytes,
            gpuName: gpuName,
            gpuRecommendedWorkingSetBytes: gpuRecommendedWorkingSetBytes,
            availableStorageBytes: snapshot.availableStorageBytes,
            measuredStorageWriteBytesPerSecond: measuredStorageWriteBytesPerSecond,
            thermalState: snapshot.thermalState,
            lowPowerMode: snapshot.lowPowerMode,
            memoryPressure: snapshot.memoryPressure,
            cameraHardwareCost: snapshot.cameraHardwareCost,
            cameraSystemPressureCost: snapshot.cameraSystemPressureCost,
            droppedFrameCount: snapshot.droppedFrameCount,
            writerBackPressureCount: snapshot.writerBackPressureCount,
            codecs: snapshot.codecs
        )
    }
}

/// Privacy-safe, persistent camera diagnostics. It records device and capture
/// graph metadata only. Captured media paths, user-selected filenames, photo,
/// video, audio, and user content are never written to the log. App-generated
/// diagnostic export names may be recorded.
final class CameraDiagnostics: @unchecked Sendable {
    static let shared = CameraDiagnostics()

    // CRITFL1005: synchronous, fresh pressure readback for off-main processing.
    static var currentMemoryPressure: DeviceMemoryPressureState {
        DeviceHealthPolicy.memoryPressure(availableMemoryBytes: UInt64(os_proc_available_memory()),
                                         physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory)
    }

    let sessionIdentifier: String
    let logURL: URL
    // APPOPT1116 (review #3): the deferred hardware probe writes the snapshot from a utility queue, so both
    // values are read and written under `lock`. A snapshot stored after the probe keeps the probed fields.
    private var storedRuntimeResourceSnapshot: RuntimeResourceSnapshot?
    private var storedResourceAllocationPlan: ResourceAllocationPlan?
    private var deferredHardwareProbe: DeferredHardwareProbe?
    private(set) var runtimeResourceSnapshot: RuntimeResourceSnapshot? {
        get { lock.withLock { storedRuntimeResourceSnapshot } }
        set {
            lock.withLock {
                storedRuntimeResourceSnapshot = newValue.map { deferredHardwareProbe?.applied(to: $0) ?? $0 }
            }
        }
    }
    private(set) var resourceAllocationPlan: ResourceAllocationPlan? {
        get { lock.withLock { storedResourceAllocationPlan } }
        set { lock.withLock { storedResourceAllocationPlan = newValue } }
    }

    private let fileManager: FileManager
    private let appVersion: String
    private let buildNumber: String
    private let deviceModel: String
    private let lock = NSLock()
    private let console = Logger(subsystem: "com.taption.shotguide", category: "CameraDiagnostics")
    private let encoder = JSONEncoder()
    private let writeQueue = DispatchQueue(label: "com.taption.shotguide.diagnostics-writer", qos: .utility)
    // Writer-queue only.
    private let timestampFormatter = ISO8601DateFormatter()
    private var writeHandle: FileHandle?
    private var writtenBytes = 0
    // Writer-queue only.
    private var sequence = 0
    private var sampleDeadlines: [String: Double] = [:]
    private var runtimeResourceProfile: DeviceResourceProfile?
    private let reliabilityHeartbeatQueue = DispatchQueue(
        label: "com.taption.shotguide.reliability-heartbeat",
        qos: .utility
    )
    private var reliabilityHeartbeatTimer: DispatchSourceTimer?
    private var reliabilitySoakStartedUptime: TimeInterval?

    private static let maximumLogBytes = 32 * 1_024 * 1_024
    private static let retainedTailBytes = 16 * 1_024 * 1_024
    private static let retainedPackageCount = 6
    private static let cinematicFocusBreadcrumbKey = "camera.cinematic.pendingFocusAttempt"

    init(
        fileManager: FileManager = .default,
        baseDirectoryURL: URL? = nil,
        sessionIdentifier: String = UUID().uuidString
    ) {
        self.fileManager = fileManager
        self.sessionIdentifier = sessionIdentifier
        appVersion = AppVersionInfo.current.version
        buildNumber = AppVersionInfo.current.build
        let base = baseDirectoryURL
            ?? (try? fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            ))
            ?? fileManager.temporaryDirectory
        let directory = base
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("Diagnostics", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // REVIEW1111: logs are for this device; they do not belong in a device or iCloud backup.
        var backupExclusion = URLResourceValues()
        backupExclusion.isExcludedFromBackup = true
        var excludedDirectory = directory
        try? excludedDirectory.setResourceValues(backupExclusion)
        logURL = directory.appendingPathComponent("camera-latest.jsonl", isDirectory: false)

        let hardwareModel = Self.hardwareModel()
        deviceModel = hardwareModel
        let resourceProfile = try? DeviceCapabilityCatalog.bundled().profile(machineIdentifier: hardwareModel)
        let runtimeSnapshot = RuntimeResourceProbe.capture(
            machineIdentifier: hardwareModel,
            volumeURL: directory,
            fileManager: fileManager
        )
        let effectiveProfile = resourceProfile ?? .unknown
        let allocationPlan = CameraDeviceHealthAdapter.allocationPlan(
            snapshot: runtimeSnapshot,
            profile: effectiveProfile
        )
        runtimeResourceProfile = effectiveProfile
        runtimeResourceSnapshot = runtimeSnapshot
        resourceAllocationPlan = allocationPlan
        record("diagnostics_session_started", fields: [
            "hardware_model": hardwareModel,
            "processor_profile": resourceProfile?.processor ?? "runtime_probe_only",
            "preferred_buffered_frames": resourceProfile.map { String($0.preferredBufferedFrames) } ?? "runtime_probe_only",
            "os_version": ProcessInfo.processInfo.operatingSystemVersionString,
            "physical_memory_bytes": String(ProcessInfo.processInfo.physicalMemory),
            "low_power_mode": String(ProcessInfo.processInfo.isLowPowerModeEnabled),
            "thermal_state": Self.thermalStateName(ProcessInfo.processInfo.thermalState),
            "launch_arguments": Self.loggedLaunchArguments()
        ])
        // APPOPT1116 (review #3): `runtime_resource_snapshot` is written once the deferred GPU and storage-write
        // probe has finished, so the row still carries every field it had.
        let knownProfile = resourceProfile != nil
        let volumeURL = directory
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let probe = RuntimeResourceProbe.measureDeferredHardware(volumeURL: volumeURL, fileManager: .default)
            self?.applyDeferredHardwareProbe(probe, knownProfile: knownProfile)
        }
        if let pending = UserDefaults.standard.dictionary(
            forKey: Self.cinematicFocusBreadcrumbKey
        ) as? [String: String] {
            record("previous_cinematic_focus_terminated", fields: pending)
            UserDefaults.standard.removeObject(forKey: Self.cinematicFocusBreadcrumbKey)
        }
    }

    /// LAT6025: a probe run is only interpretable if the log says which fixture it was launched with.
    /// Review #4: development and acceptance builds only; a customer's launch arguments are not logged.
    static func loggedLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> String {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        arguments.dropFirst().joined(separator: " ")
        #else
        "not_logged"
        #endif
    }

    func applyDeferredHardwareProbe(_ probe: DeferredHardwareProbe, knownProfile: Bool) {
        let (snapshot, profile) = lock.withLock { () -> (RuntimeResourceSnapshot?, DeviceResourceProfile) in
            deferredHardwareProbe = probe
            storedRuntimeResourceSnapshot = storedRuntimeResourceSnapshot.map(probe.applied)
            return (storedRuntimeResourceSnapshot, runtimeResourceProfile ?? .unknown)
        }
        guard let snapshot else { return }
        var resourceFields = snapshot.diagnosticFields
        if let plan = resourceAllocationPlan {
            resourceFields.merge(plan.diagnosticFields) { _, new in new }
        }
        resourceFields["known_device_profile"] = String(knownProfile)
        resourceFields["runtime_probe_required"] = String(profile.runtimeProbeRequired || !knownProfile)
        resourceFields["resource_class"] = profile.resourceClass
        record("runtime_resource_snapshot", fields: resourceFields)
    }

    func beginCinematicFocusAttempt(fields: [String: String]) {
        var breadcrumb = CameraPrivacySanitizer.sanitizedFields(fields)
        breadcrumb["session_id"] = sessionIdentifier
        breadcrumb["began_at"] = ISO8601DateFormatter().string(from: Date())
        UserDefaults.standard.set(breadcrumb, forKey: Self.cinematicFocusBreadcrumbKey)
        record("cinematic_subject_focus_attempt", fields: fields)
    }

    func completeCinematicFocusAttempt(fields: [String: String]) {
        record("cinematic_subject_focus_result", fields: fields)
        UserDefaults.standard.removeObject(forKey: Self.cinematicFocusBreadcrumbKey)
    }

    private static func isSavePathEvent(_ event: String) -> Bool {
        ["photo_", "video_", "recording_", "lut_", "deferred_", "multicam_", "session_churn", "capture_session",
         "camera_graph_recovery", "camera_error",
         // IP18ALL1107: Horizon size and buffer policy, for the iPhone 18 1230x922 save.
         "horizon_lock_frame_metrics", "horizon_lock_recording_finished", "camera_preview_buffer_policy",
         // DASLOW1107: Dual Aspect crop exports and their LUT, MP4 conversion and the final audio mix.
         "dual_aspect_export", "dual_aspect_lut_graded", "save_format_video", "clearscene_final_mix"].contains { event.hasPrefix($0) }
    }

    private var didResetSavePathLog = false

    /// `Documents/SAVEHW1101/save-path.jsonl`; called on the serial writer.
    private func appendSavePathLog(_ data: Data) {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SAVEHW1101", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("save-path.jsonl")
        // devicectl copies only the first 10 MB of a file, so each launch of a probe run starts it afresh.
        if !didResetSavePathLog {
            didResetSavePathLog = true
            try? FileManager.default.removeItem(at: url)
        }
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    func record(_ event: String, fields: [String: String] = [:]) {
        LiteSignposts.diagnosticEvent(event)
        console.info("\(event, privacy: .public)")
        var versionedFields = ["app_version": appVersion, "build_number": buildNumber,
            "device_model": deviceModel,
            "diagnostic_schema": "2",
            "log_host_seconds": String(CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())))]
        versionedFields.merge(fields) { _, supplied in supplied }
        let date = Date()
        // MODSPD2901: sanitize, encode and append on one serial writer with a
        // kept-open handle so capture/frame threads never wait on file I/O.
        writeQueue.async { [self] in
            // REVCOD2901: number on the serial writer so file order == sequence order.
            sequence += 1
            let entry = CameraDiagnosticEntry(
                timestamp: timestampFormatter.string(from: date),
                sessionID: sessionIdentifier,
                sequence: sequence,
                event: event,
                fields: CameraPrivacySanitizer.sanitizedFields(versionedFields)
            )
            do {
                var data = try encoder.encode(entry)
                data.append(0x0A)
                try appendOnWriter(data)
                // SAVEHW1101: the full log is too big to copy off a device; a probe run keeps the
                // save-path events in a small file of their own.
                if CameraPerformanceProbe.enabled, Self.isSavePathEvent(event) { appendSavePathLog(data) }
            } catch {
                closeWriterHandle()
                console.error("diagnostics_write_failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// SAVEHW1101: `Documents/SAVEHW1101/log-tail.jsonl`, the end of the log.
    func writeLogTail(bytes: Int) {
        writeQueue.sync {
            closeWriterHandle()
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SAVEHW1101", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard let handle = try? FileHandle(forReadingFrom: logURL), let size = try? handle.seekToEnd() else { return }
            defer { try? handle.close() }
            try? handle.seek(toOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0)
            try? handle.readToEnd()?.write(to: directory.appendingPathComponent("log-tail.jsonl"))
        }
    }

    /// Blocks until every queued `record` has reached the log file.
    func flush() {
        writeQueue.sync { closeWriterHandle() }
    }

    private func appendOnWriter(_ data: Data) throws {
        if writeHandle == nil {
            if !fileManager.fileExists(atPath: logURL.path) {
                try Data().write(to: logURL, options: .atomic)
            }
            writeHandle = try FileHandle(forWritingTo: logURL)
            writtenBytes = Int(try writeHandle?.seekToEnd() ?? 0)
        } else {
            writtenBytes = Int(try writeHandle?.seekToEnd() ?? 0)
        }
        try writeHandle?.write(contentsOf: data)
        writtenBytes += data.count
        if writtenBytes >= Self.maximumLogBytes {
            closeWriterHandle()
            try rotateIfNeededLocked()
        }
    }

    private func closeWriterHandle() {
        try? writeHandle?.close()
        writeHandle = nil
    }

    /// Gate before constructing expensive diagnostics; state changes still use record directly.
    func shouldSample(_ key: String, interval: Double, now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard now.isFinite, interval.isFinite, interval > 0 else { return false }
        if let deadline = sampleDeadlines[key], now < deadline { return false }
        sampleDeadlines[key] = now + interval
        return true
    }

    static func deviceFields(_ device: AVCaptureDevice) -> [String: String] {
        guard device.hasMediaType(.video) else {
            return ["sensor_type": device.deviceType.rawValue, "sensor_readback": "not_video"]
        }
        let format = device.activeFormat
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let gains = device.deviceWhiteBalanceGains
        // Diagnostics must not call AVFoundation conversion APIs: a device
        // transitioning between capture graphs can expose invalid WB gains and
        // temperatureAndTintValues raises an Objective-C exception (90939).
        var fields = [
            "sensor_type": device.deviceType.rawValue,
            "sensor_position": String(device.position.rawValue),
            "sensor_virtual": String(device.isVirtualDevice),
            "sensor_zoom": String(describing: device.videoZoomFactor),
            "sensor_format": "\(dimensions.width)x\(dimensions.height)",
            "sensor_pixel_format": String(CMFormatDescriptionGetMediaSubType(format.formatDescription)),
            "sensor_color_space": String(device.activeColorSpace.rawValue),
            "sensor_supported_color_spaces": format.supportedColorSpaces.map { String($0.rawValue) }.joined(separator: ","),
            "sensor_hdr": String(device.isVideoHDREnabled),
            "sensor_auto_hdr": String(device.automaticallyAdjustsVideoHDREnabled),
            "sensor_min_frame_duration": String(CMTimeGetSeconds(device.activeVideoMinFrameDuration)),
            "sensor_max_frame_duration": String(CMTimeGetSeconds(device.activeVideoMaxFrameDuration)),
            "sensor_iso": String(device.iso),
            "sensor_exposure_seconds": String(CMTimeGetSeconds(device.exposureDuration)),
            "sensor_exposure_bias": String(device.exposureTargetBias),
            "sensor_exposure_offset": String(device.exposureTargetOffset),
            "sensor_exposure_adjusting": String(device.isAdjustingExposure),
            "sensor_wb_mode": String(device.whiteBalanceMode.rawValue),
            "sensor_wb_adjusting": String(device.isAdjustingWhiteBalance),
            "sensor_connected": String(device.isConnected),
            "sensor_focus_position": String(device.lensPosition),
            "sensor_fov_degrees": String(format.videoFieldOfView)
        ]
        fields.merge(whiteBalanceDiagnosticFields(gains, maximumGain: device.maxWhiteBalanceGain)) { _, new in new }
        return fields
    }

    static func whiteBalanceDiagnosticFields(
        _ gains: AVCaptureDevice.WhiteBalanceGains, maximumGain: Float
    ) -> [String: String] {
        let valid = maximumGain.isFinite && maximumGain >= 1
            && [gains.redGain, gains.greenGain, gains.blueGain].allSatisfy {
                $0.isFinite && $0 >= 1 && $0 <= maximumGain
            }
        return [
            "sensor_wb_gains_rgb": "\(gains.redGain),\(gains.greenGain),\(gains.blueGain)",
            "sensor_wb_max_gain": String(maximumGain),
            "sensor_wb_gains_valid": String(valid),
            "sensor_wb_kelvin": "not_computed",
            "sensor_wb_tint": "not_computed",
            "sensor_wb_conversion": "disabled_diagnostic_exception_risk"
        ]
    }

    static func frameColorFields(_ buffer: CVPixelBuffer) -> [String: String] {
        var fields = [
            "frame_width": String(CVPixelBufferGetWidth(buffer)),
            "frame_height": String(CVPixelBufferGetHeight(buffer)),
            "frame_pixel_format": String(CVPixelBufferGetPixelFormatType(buffer)),
            "frame_plane_count": String(CVPixelBufferGetPlaneCount(buffer))
        ]
        for (name, key) in [("primaries", kCVImageBufferColorPrimariesKey),
                            ("transfer", kCVImageBufferTransferFunctionKey),
                            ("matrix", kCVImageBufferYCbCrMatrixKey),
                            ("cg_color_space", kCVImageBufferCGColorSpaceKey)] {
            fields["frame_" + name] = CVBufferCopyAttachment(buffer, key, nil).map { String(describing: $0) } ?? "absent"
        }
        return fields
    }

    func record(error: Error, event: String, fields: [String: String] = [:]) {
        var details = fields
        let nsError = error as NSError
        details["error_type"] = String(reflecting: type(of: error))
        details["error_description"] = error.localizedDescription
        details["error_domain"] = nsError.domain
        details["error_code"] = String(nsError.code)
        var underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        for depth in 0..<8 {
            guard let error = underlying else { break }
            details["underlying_\(depth)_domain"] = error.domain
            details["underlying_\(depth)_code"] = String(error.code)
            details["underlying_\(depth)_description"] = error.localizedDescription
            underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }

        record(event, fields: details)
    }

    func recordRuntimeCaptureMetrics(
        hardwareCost: Float?,
        systemPressureCost: Float?,
        droppedFrameCount: Int = 0,
        writerBackPressureCount: Int = 0
    ) {
        guard let snapshot = runtimeResourceSnapshot else { return }
        let liveSnapshot = RuntimeResourceProbe.refresh(snapshot)
        let updated = liveSnapshot.withCaptureMetrics(
            cameraHardwareCost: hardwareCost.map { Double($0) } ?? liveSnapshot.cameraHardwareCost,
            cameraSystemPressureCost: systemPressureCost.map { Double($0) }
                ?? liveSnapshot.cameraSystemPressureCost,
            droppedFrameCount: UInt64(max(0, droppedFrameCount)),
            writerBackPressureCount: UInt64(max(0, writerBackPressureCount))
        )
        let profile = runtimeResourceProfile ?? .unknown
        let plan = CameraDeviceHealthAdapter.allocationPlan(
            snapshot: updated,
            profile: profile
        )
        runtimeResourceSnapshot = updated
        resourceAllocationPlan = plan
        var fields = updated.diagnosticFields
        fields.merge(plan.diagnosticFields) { _, new in new }
        record("runtime_resource_capture_update", fields: fields)
    }

    @discardableResult
    func refreshRuntimeResourceState() -> ResourceAllocationPlan? {
        guard let snapshot = runtimeResourceSnapshot else { return nil }
        let updated = RuntimeResourceProbe.refresh(snapshot)
        let plan = CameraDeviceHealthAdapter.allocationPlan(
            snapshot: updated,
            profile: runtimeResourceProfile ?? .unknown
        )
        let stateChanged = snapshot.thermalState != updated.thermalState
            || snapshot.lowPowerMode != updated.lowPowerMode
            || snapshot.memoryPressure != updated.memoryPressure
            || resourceAllocationPlan != plan
        runtimeResourceSnapshot = updated
        resourceAllocationPlan = plan
        if stateChanged {
            var fields = updated.diagnosticFields
            fields.merge(plan.diagnosticFields) { _, new in new }
            record("runtime_resource_state_refreshed", fields: fields)
        }
        return plan
    }

    /// Device-only heartbeat for the opt-in long-running UI test. Simulator
    /// runs never satisfy the test's real-sensor gate, and normal launches do
    /// not start this timer.
    func startReliabilitySoakIfRequested() {
        guard LaunchArguments.contains(ProcessInfo.processInfo.arguments, .uiTestSoak) else { return }
        let expectedDuration = Self.reliabilitySoakDurationSeconds()
        lock.lock()
        guard reliabilityHeartbeatTimer == nil else {
            lock.unlock()
            return
        }
        reliabilitySoakStartedUptime = ProcessInfo.processInfo.systemUptime
        lock.unlock()

        UIDevice.current.isBatteryMonitoringEnabled = true
        record("reliability_soak_started", fields: [
            "expected_duration_seconds": String(expectedDuration),
            "heartbeat_interval_seconds": "30",
            "sensor_validation": "real_device_required"
        ])
        let timer = DispatchSource.makeTimerSource(queue: reliabilityHeartbeatQueue)
        timer.schedule(
            deadline: .now() + .seconds(30),
            repeating: .seconds(30),
            leeway: .seconds(2)
        )
        timer.setEventHandler { [weak self] in
            self?.recordReliabilityHeartbeat()
        }
        lock.lock()
        reliabilityHeartbeatTimer = timer
        lock.unlock()
        timer.resume()
    }

    static func reliabilitySoakDurationSeconds(arguments: [String] = ProcessInfo.processInfo.arguments) -> Int {
        guard let optionIndex = LaunchArguments.index(in: arguments, .uiTestSoakDuration),
              arguments.indices.contains(optionIndex + 1),
              let requested = Int(arguments[optionIndex + 1]) else { return 10 * 60 }
        return min(max(requested, 60), 120 * 60)
    }

    static func validatedReliabilitySoakCompletion(
        reason: String,
        result: String,
        expectedDurationSeconds: Int,
        recordingElapsedSeconds: Double?
    ) -> (reason: String, result: String) {
        guard result == "pass" else { return (reason, result) }
        guard let recordingElapsedSeconds else {
            return ("recording_elapsed_seconds_missing", "fail")
        }
        guard recordingElapsedSeconds + 2 >= Double(expectedDurationSeconds) else {
            return ("recording_stopped_before_expected_duration", "fail")
        }
        return (reason, result)
    }

    @discardableResult
    func finishReliabilitySoak(
        reason: String,
        result: String,
        fields: [String: String] = [:]
    ) -> (reason: String, result: String)? {
        guard LaunchArguments.contains(ProcessInfo.processInfo.arguments, .uiTestSoak) else { return nil }
        lock.lock()
        let started = reliabilitySoakStartedUptime
        let timer = reliabilityHeartbeatTimer
        reliabilityHeartbeatTimer = nil
        reliabilitySoakStartedUptime = nil
        lock.unlock()
        timer?.cancel()

        var details = fields
        let expectedDuration = Self.reliabilitySoakDurationSeconds()
        let completion = Self.validatedReliabilitySoakCompletion(
            reason: reason,
            result: result,
            expectedDurationSeconds: expectedDuration,
            recordingElapsedSeconds: fields["recording_elapsed_seconds"].flatMap(Double.init)
        )
        details["reason"] = completion.reason
        details["result"] = completion.result
        details["expected_duration_seconds"] = String(expectedDuration)
        if completion.result != result {
            details["requested_reason"] = reason
            details["requested_result"] = result
        }
        if let started {
            details["elapsed_seconds"] = String(
                format: "%.1f",
                max(0, ProcessInfo.processInfo.systemUptime - started)
            )
        }
        record("reliability_soak_finished", fields: details)
        return completion
    }

    private func recordReliabilityHeartbeat() {
        lock.lock()
        let started = reliabilitySoakStartedUptime
        lock.unlock()
        guard let started else { return }

        UIDevice.current.isBatteryMonitoringEnabled = true
        record("reliability_soak_heartbeat", fields: [
            "elapsed_seconds": String(
                format: "%.1f",
                max(0, ProcessInfo.processInfo.systemUptime - started)
            ),
            "thermal_state": Self.thermalStateName(ProcessInfo.processInfo.thermalState),
            "battery_level": String(format: "%.3f", UIDevice.current.batteryLevel),
            "battery_state": Self.batteryStateName(UIDevice.current.batteryState),
            "low_power_mode": String(ProcessInfo.processInfo.isLowPowerModeEnabled),
            "memory_resident_bytes": String(Self.residentMemoryBytes())
        ])
    }

    func makePackage(now: Date = Date()) throws -> URL {
        record("diagnostics_package_requested")

        let packageDirectory = logURL.deletingLastPathComponent()
            .appendingPathComponent("Exports", isDirectory: true)
        try fileManager.createDirectory(at: packageDirectory, withIntermediateDirectories: true)
        let packageURL = packageDirectory.appendingPathComponent(
            "ShotGuideLogs-\(Self.filenameTimestamp(now)).jsonl",
            isDirectory: false
        )
        // Review #2: the read runs on the serial writer, after every queued record and never during a rotation,
        // instead of under the shared lock that `shouldSample` and the resource snapshot take on capture paths.
        // Callers run this off the main thread (`exportDiagnostics`).
        let logData: Data? = writeQueue.sync {
            closeWriterHandle()
            guard fileManager.fileExists(atPath: logURL.path) else { return nil }
            return try? Data(contentsOf: logURL)
        }
        if let logData {
            try CameraPrivacySanitizer.sanitizedDiagnosticLogData(logData)
                .write(to: packageURL, options: .atomic)
        } else {
            try Data().write(to: packageURL, options: .atomic)
        }
        lock.lock()
        prunePackagesLocked(in: packageDirectory)
        lock.unlock()
        return packageURL
    }

    private func rotateIfNeededLocked() throws {
        guard let size = (try? fileManager.attributesOfItem(atPath: logURL.path)[.size]) as? NSNumber,
              size.intValue >= Self.maximumLogBytes else { return }
        // APPOPT1116 (REVIEW1111 D): read only the retained tail. Loading the whole 32 MB file and then copying its
        // last 16 MB twice held ~64 MB on the writer queue at every rotation. The kept bytes are the same.
        let handle = try FileHandle(forReadingFrom: logURL)
        defer { try? handle.close() }
        let total = try handle.seekToEnd()
        let keep = UInt64(Self.retainedTailBytes)
        try handle.seek(toOffset: total > keep ? total - keep : 0)
        let tail = try handle.readToEnd() ?? Data()
        if let newline = tail.firstIndex(of: 0x0A), newline < tail.endIndex {
            try tail[tail.index(after: newline)...].write(to: logURL, options: .atomic)
        } else {
            try tail.write(to: logURL, options: .atomic)
        }
    }

    private func prunePackagesLocked(in directory: URL) {
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let packages = files.filter {
            $0.lastPathComponent.hasPrefix("ShotGuideLogs-") && $0.pathExtension == "jsonl"
        }.sorted {
            let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return left > right
        }
        for stale in packages.dropFirst(Self.retainedPackageCount) {
            try? fileManager.removeItem(at: stale)
        }
    }

    private static func filenameTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    static func hardwareModel() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafeBytes(of: &systemInfo.machine) { bytes in
            let value = bytes.prefix { $0 != 0 }
            return String(decoding: value, as: UTF8.self)
        }
    }

    private static func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
        state.shotGuideName
    }

    private static func batteryStateName(_ state: UIDevice.BatteryState) -> String {
        switch state {
        case .unknown: return "unknown"
        case .unplugged: return "unplugged"
        case .charging: return "charging"
        case .full: return "full"
        @unknown default: return "unknown"
        }
    }

    static func residentMemoryBytesForProbe() -> UInt64 {
        residentMemoryBytes()
    }

    private static func residentMemoryBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(
                    mach_task_self_,
                    task_flavor_t(MACH_TASK_BASIC_INFO),
                    $0,
                    &count
                )
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.resident_size) : 0
    }
}

enum ShotGuideDiagnosticsICloudExporter {
    static let containerIdentifier = "iCloud.com.taption.shotguide"
    static let folderName = "ShotGuideLogs"
    static let uploadPollIntervals = [1, 5, 10, 20, 30, 60]

    typealias UbiquityTransfer = (_ sourceURL: URL, _ destinationURL: URL) throws -> Void

    struct ExportResult: Equatable, Sendable {
        let packageURL: URL
        let destinationURL: URL
        let folderURL: URL
    }

    struct UploadStatus: Equatable, Sendable {
        let isUbiquitousItem: Bool
        let isUploading: Bool
        let isUploaded: Bool
        let errorDescription: String?

        var phase: UploadPhase {
            if errorDescription != nil { return .failed }
            if isUploaded { return .uploaded }
            if isUploading { return .uploading }
            return isUbiquitousItem ? .pending : .notUbiquitous
        }
    }

    enum UploadPhase: String, Equatable, Sendable {
        case notUbiquitous
        case uploading
        case uploaded
        case pending
        case failed
    }

    enum ExportError: LocalizedError {
        case iCloudUnavailable

        var errorDescription: String? {
            "iCloud Drive is not available. Check iCloud Drive and BOKKI CAM access on this device."
        }
    }

    static func export(
        packageURL: URL,
        fileManager: FileManager = .default,
        ubiquityContainerURL: URL? = nil,
        stagingDirectoryURL: URL? = nil,
        transferItem: UbiquityTransfer? = nil
    ) throws -> ExportResult {
        let containerURL: URL
        if let ubiquityContainerURL {
            containerURL = ubiquityContainerURL
        } else if let resolved = fileManager.url(forUbiquityContainerIdentifier: containerIdentifier) {
            containerURL = resolved
        } else {
            throw ExportError.iCloudUnavailable
        }

        let folderURL = containerURL
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
        try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let destinationURL = availableDestinationURL(
            named: packageURL.lastPathComponent,
            in: folderURL,
            fileManager: fileManager
        )

        if let transferItem {
            try transferItem(packageURL, destinationURL)
        } else {
            let stagingDirectory = stagingDirectoryURL
                ?? packageURL.deletingLastPathComponent()
                    .appendingPathComponent("PendingUploads", isDirectory: true)
            try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
            let stagingURL = stagingDirectory.appendingPathComponent(
                ".icloud-upload-\(UUID().uuidString)-\(packageURL.lastPathComponent)",
                isDirectory: false
            )
            try fileManager.copyItem(at: packageURL, to: stagingURL)
            do {
                try fileManager.setUbiquitous(
                    true,
                    itemAt: stagingURL,
                    destinationURL: destinationURL
                )
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "diagnostics_icloud_export_failed",
                    fields: ["staging_path": stagingURL.path]
                )
                try? fileManager.removeItem(at: stagingURL)
                throw error
            }
        }

        return ExportResult(
            packageURL: packageURL,
            destinationURL: destinationURL,
            folderURL: folderURL
        )
    }

    static func uploadStatus(at url: URL) -> UploadStatus {
        do {
            let values = try url.resourceValues(forKeys: [
                .isUbiquitousItemKey,
                .ubiquitousItemIsUploadingKey,
                .ubiquitousItemIsUploadedKey,
                .ubiquitousItemUploadingErrorKey
            ])
            return UploadStatus(
                isUbiquitousItem: values.isUbiquitousItem ?? false,
                isUploading: values.ubiquitousItemIsUploading ?? false,
                isUploaded: values.ubiquitousItemIsUploaded ?? false,
                errorDescription: values.ubiquitousItemUploadingError?.localizedDescription
            )
        } catch {
            return UploadStatus(
                isUbiquitousItem: false,
                isUploading: false,
                isUploaded: false,
                errorDescription: error.localizedDescription
            )
        }
    }

    private static func availableDestinationURL(
        named filename: String,
        in directory: URL,
        fileManager: FileManager
    ) -> URL {
        let source = URL(fileURLWithPath: filename)
        let stem = source.deletingPathExtension().lastPathComponent
        let extensionName = source.pathExtension
        var candidate = directory.appendingPathComponent(filename, isDirectory: false)
        var suffix = 2
        while fileManager.fileExists(atPath: candidate.path) {
            let nextName = extensionName.isEmpty
                ? "\(stem)-\(suffix)"
                : "\(stem)-\(suffix).\(extensionName)"
            candidate = directory.appendingPathComponent(nextName, isDirectory: false)
            suffix += 1
        }
        return candidate
    }
}
