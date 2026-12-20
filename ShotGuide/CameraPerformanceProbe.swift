import Foundation
@preconcurrency import AVFoundation
import Photos
import UIKit
import CoreImage
import ImageIO
import CameraCore
import Metal
import QuartzCore
import os

/// LITE1103: Instruments marks for W0. Compiled only with the acceptance probes and emitted only on a probe run.
enum LiteSignposts {
    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    private static let log = OSLog(subsystem: "com.taption.shotguide", category: .pointsOfInterest)
    #endif

    /// Diagnostics already name these moments, so one hook marks start and mode change without touching the capture code.
    @inline(__always)
    static func diagnosticEvent(_ event: String) {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        guard CameraPerformanceProbe.enabled else { return }
        switch event {
        case "app_launch": os_signpost(.begin, log: log, name: "Startup")
        case "app_did_become_active": os_signpost(.event, log: log, name: "AppActive")
        case "camera_mode_change_requested": os_signpost(.begin, log: log, name: "ModeSwitch")
        case "camera_start_ready", "camera_warm_reconfiguration_ready", "multicam_warm_reconfiguration_ready":
            os_signpost(.end, log: log, name: "ModeSwitch")
            os_signpost(.event, log: log, name: "CameraReady")
        default: break
        }
        #endif
    }

    static func firstPreview() {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        os_signpost(.end, log: log, name: "Startup")
        #endif
    }

    @inline(__always)
    static func lutLoad<T>(_ work: () throws -> T) rethrows -> T {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        guard CameraPerformanceProbe.enabled else { return try work() }
        os_signpost(.begin, log: log, name: "LUTLibraryLoad")
        let began = ProcessInfo.processInfo.systemUptime
        defer {
            CameraPerformanceProbe.shared.noteLUTLibraryLoad(milliseconds: (ProcessInfo.processInfo.systemUptime - began) * 1_000)
            os_signpost(.end, log: log, name: "LUTLibraryLoad")
        }
        #endif
        return try work()
    }

    @inline(__always)
    static func frameCallbackBegin() {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        os_signpost(.begin, log: log, name: "FrameCallback")
        #endif
    }

    @inline(__always)
    static func frameCallbackEnd() {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        os_signpost(.end, log: log, name: "FrameCallback")
        #endif
    }

    @inline(__always)
    static func frame<T>(_ name: StaticString, _ work: () -> T) -> T {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        guard CameraPerformanceProbe.enabled else { return work() }
        os_signpost(.begin, log: log, name: name)
        defer { os_signpost(.end, log: log, name: name) }
        #endif
        return work()
    }
}

/// IP11OPT001: inert unless explicitly launched by the real-device test plan.
final class CameraPerformanceProbe: @unchecked Sendable {
    static let enabled = LaunchArguments.contains(ProcessInfo.processInfo.arguments, .uiTestPerformance)
    // REC11T1004: keep restored user jobs out of explicitly isolated device
    // benchmarks; new takes still use the normal per-job processing APIs.
    static var isolatesPendingWork: Bool {
        isolatesPendingWork(arguments: ProcessInfo.processInfo.arguments)
    }

    /// True when this build of the app carries the recording-acceptance probes.
    static var recordingAcceptanceCompiled: Bool {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        true
        #else
        false
        #endif
    }

    static func isolatesPendingWork(arguments: [String]) -> Bool {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        // IP11V1013A: queue isolation must not select a different capture probe.
        return (LaunchArguments.contains(arguments, .uiTestIsolatePendingWork)
                && LaunchArguments.contains(arguments, .uiTestNoPreferencePersistence))
            || LaunchArguments.contains(arguments, .uiTestRecordingRepeat)
            || (LaunchArguments.contains(arguments, .uiTestCameraRestricted)
                && LaunchArguments.contains(arguments, .uiTestPerformanceManualStart))
        #else
        false
        #endif
    }
    static let shared = CameraPerformanceProbe()
    private let lock = NSLock()
    private var assetIDs: Set<String> = []
    private var completedVideoJobs: Set<String> = []
    private var completedOriginalVideoJobs: Set<String> = []
    private var originalVideoIdentifiersByJob: [String: [String]] = [:]
    // REC11T1004: retain per-take evidence so unrelated resumed jobs cannot
    // satisfy a repeated recording's Photos readback.
    private var videoIdentifiersByJob: [String: Set<String>] = [:]
    private var originalSavedUptimeByJob: [String: Double] = [:]
    private var completedIdleVideoJobs: Set<String> = []
    private let runStartedAt = Date()
    private var frameStatistics = CameraFrameTimingStatistics()
    enum LatencyStage: String, CaseIterable {
        case captureToCallback, callbackWork, previewQueueWait, previewEncode
        case previewGPU, previewInputToGPUCompletion, previewInputToPresentation
        case dualPreviewGPU, dualPreviewRenderToPresentation
        case albumFetch, albumChangeDetails
        case omniVideoLockWait, omniAudioLockWait, omniVideoWork, omniAudioWork
        case omniPCMAssembly, omniDSP
        // COREHW1101: GPU time of a capture-path render, and how long the capture queue sat waiting for it.
        case captureRenderGPU, captureRenderWait
        // LITE1103: the full-resolution copy of a camera frame in the software preview.
        case previewFrameCopy
    }

    /// COREHW1101: one line a second on a probe run, the hardware picture the frame timings lack: how many
    /// cores' worth of CPU the app uses, and the temperature and pressure it runs under. Per-thread and
    /// Neural Engine time are not visible from inside an app; `xctrace` covers those.
    func startRuntimeSampling() {
        guard Self.enabled, runtimeSampler == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "com.taption.shotguide.probe.runtime", qos: .utility))
        var last: (cpu: Double, uptime: Double)?
        let pressureDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler {
            let uptime = ProcessInfo.processInfo.systemUptime
            guard let cpu = Self.processCPUSeconds() else { return }
            defer { last = (cpu, uptime) }
            guard let last, uptime > last.uptime else { return }
            CameraDiagnostics.shared.record("video_runtime_sample", fields: [
                "cores_used": String(format: "%.2f", (cpu - last.cpu) / (uptime - last.uptime)),
                "active_cores": String(ProcessInfo.processInfo.activeProcessorCount),
                "thermal": ProcessInfo.processInfo.thermalState.shotGuideName,
                "system_pressure": pressureDevice?.systemPressureState.level.rawValue ?? "unknown"
            ])
        }
        timer.resume()
        runtimeSampler = timer
    }

    private static func processCPUSeconds() -> Double? {
        var info = task_thread_times_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_thread_times_info_data_t>.size / MemoryLayout<natural_t>.size)
        let live = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_THREAD_TIMES_INFO), $0, &count)
            }
        }
        var basic = mach_task_basic_info_data_t()
        var basicCount = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
        let finished = withUnsafeMutablePointer(to: &basic) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &basicCount)
            }
        }
        guard live == KERN_SUCCESS, finished == KERN_SUCCESS else { return nil }
        func seconds(_ value: time_value_t) -> Double { Double(value.seconds) + Double(value.microseconds) / 1_000_000 }
        // Threads still alive, plus the time of those that have exited.
        return seconds(info.user_time) + seconds(info.system_time)
            + seconds(basic.user_time) + seconds(basic.system_time)
    }

    /// COREHW1101: call after `waitUntilCompleted`, with the moment the wait began.
    func recordCaptureRender(_ commandBuffer: MTLCommandBuffer, waitStartedAt: Double) {
        guard Self.enabled else { return }
        recordLatency(.captureRenderWait, milliseconds: (ProcessInfo.processInfo.systemUptime - waitStartedAt) * 1_000)
        if commandBuffer.gpuEndTime > commandBuffer.gpuStartTime {
            recordLatency(.captureRenderGPU, milliseconds: (commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1_000)
        }
    }
    private var latencies: [LatencyStage: CameraLatencyDistribution] = [:]
    private var runtimeSampler: DispatchSourceTimer?
    private var firstFrameSeconds: Double?
    private var lastFrameSeconds: Double?
    private var largeGapOffsets: [String] = []
    // FRMGAP1110: absolute PTS (host clock) of the first frame and of each large gap, so a gap can be put next
    // to the diagnostics events (`log_host_seconds`) that happen while a take starts.
    private var largeGapHostSeconds: [String] = []
    private var collecting = false
    private var previewing = false
    private var previewingByRoute: [String: Bool] = [:]
    private var processedPreviewUptime: Double?
    private var launchUptime = ProcessInfo.processInfo.systemUptime
    func markAppStart() {
        lock.withLock {
            launchUptime = ProcessInfo.processInfo.systemUptime
            appInitDate = Date()
        }
    }
    private var appInitDate: Date?
    private var lutLibraryLoadMilliseconds: Double?
    private var firstPreviewMarked = false
    func noteLUTLibraryLoad(milliseconds: Double) { lock.withLock { lutLibraryLoadMilliseconds = lutLibraryLoadMilliseconds ?? milliseconds } }
    var lutLibraryLoadReadback: Double? { lock.withLock { lutLibraryLoadMilliseconds } }
    /// LITE1103: time dyld and static init spend before `App.init`, which `appStartUptime` does not see.
    var processStartToAppInitMilliseconds: Double? {
        var process = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &process, &size, nil, 0) == 0, let initialized = lock.withLock({ appInitDate }) else { return nil }
        let started = process.kp_proc.p_starttime
        return (initialized.timeIntervalSince1970 - (Double(started.tv_sec) + Double(started.tv_usec) / 1_000_000)) * 1_000
    }
    /// LITE1103: CPU seconds per thread name; index 0 of `task_threads` is the main thread. Threads that
    /// already exited are missing here, so the total comes from `environment()`.
    static func threadCPUSeconds() -> [String: Double] {
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return [:] }
        defer {
            for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[index]) }
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: list), vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride))
        }
        var result: [String: Double] = [:]
        for index in 0..<Int(count) {
            var info = thread_extended_info_data_t()
            var infoCount = mach_msg_type_number_t(MemoryLayout<thread_extended_info_data_t>.size / MemoryLayout<natural_t>.size)
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(infoCount)) {
                    thread_info(list[index], thread_flavor_t(THREAD_EXTENDED_INFO), $0, &infoCount)
                }
            }
            guard status == KERN_SUCCESS else { continue }
            let name = withUnsafeBytes(of: info.pth_name) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            let key = index == 0 ? "main" : (name.isEmpty ? "unnamed" : name)
            result[key, default: 0] += Double(info.pth_user_time + info.pth_system_time) / 1_000_000_000
        }
        return result
    }
    var appStartUptime: Double { lock.withLock { launchUptime } }
    /// PSTART1025V #1: the launch time lived in memory only, so a run could not say where the
    /// ~700 ms at the head of `camera_start_to_valid_preview` came from — app start, scene
    /// activation and the first camera request were one unlabeled gap. Capture the first active
    /// scene phase next to the launch time; `environment()` publishes both, and every report
    /// already carries `environment`.
    private var firstActiveUptime: Double?
    @discardableResult
    func markFirstActive() -> Double {
        lock.withLock {
            if let firstActiveUptime { return firstActiveUptime }
            let now = ProcessInfo.processInfo.systemUptime
            firstActiveUptime = now
            return now
        }
    }
    var appActiveUptime: Double? { lock.withLock { firstActiveUptime } }

    func setPreviewing(_ value: Bool, route: String = "single") {
        guard Self.enabled else { return }
        lock.withLock {
            if route == "single" { previewing = value }
            else { previewingByRoute[route] = value }
            if value, !firstPreviewMarked {
                firstPreviewMarked = true
                LiteSignposts.firstPreview()
            }
        }
    }
    var nativePreviewing: Bool { lock.withLock { previewing } }
    func processedPreviewCompleted() {
        guard Self.enabled else { return }
        lock.withLock { processedPreviewUptime = ProcessInfo.processInfo.systemUptime }
    }
    var validPreviewing: Bool {
        lock.withLock {
            previewing || processedPreviewUptime.map { ProcessInfo.processInfo.systemUptime - $0 < 1 } == true
        }
    }
    var validMultiCameraPreviewing: Bool {
        lock.withLock {
            previewingByRoute["multicam.front"] == true
                && previewingByRoute["multicam.back"] == true
        }
    }
    var multiCameraPreviewReadback: [String: Bool] {
        lock.withLock {
            [
                "multicam_front_layer_is_previewing": previewingByRoute["multicam.front"] == true,
                "multicam_back_layer_is_previewing": previewingByRoute["multicam.back"] == true
            ]
        }
    }
    func saved(_ identifiers: [String]) {
        guard Self.enabled else { return }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        var currentRunIDs: [String] = []
        fetched.enumerateObjects { asset, _, _ in
            if let created = asset.creationDate, created >= self.runStartedAt {
                currentRunIDs.append(asset.localIdentifier)
            }
        }
        lock.withLock { assetIDs.formUnion(currentRunIDs) }
    }
    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    // PAIR1215: this identifier comes directly from the current DNG save transaction.
    // PhotoKit may derive the date from Bayer EXIF instead of the app's capture snapshot.
    func savedNaturalOriginal(_ identifier: String) {
        guard Self.enabled else { return }
        let missedByDate = lock.withLock { assetIDs.insert(identifier).inserted }
        CameraDiagnostics.shared.record("natural_original_readback", fields: [
            "missed_by_date": String(missedByDate)
        ])
    }
    #endif
    var savedCount: Int { lock.withLock { assetIDs.count } }
    /// LUTSHOT1101: the saved asset identifiers so far, to export one shot's files at a time.
    var savedIdentifiers: Set<String> { lock.withLock { assetIDs } }
    func videoJobCompleted(_ jobID: UUID, identifiers: [String]) {
        guard Self.enabled else { return }
        saved(identifiers)
        lock.withLock {
            videoIdentifiersByJob[jobID.uuidString, default: []].formUnion(identifiers)
            if !identifiers.isEmpty && identifiers.allSatisfy({ assetIDs.contains($0) }) {
                completedVideoJobs.insert(jobID.uuidString)
            }
        }
    }
    /// OUTDEF1102: a Processed Dual Aspect take saves only its crops, after this stage.
    func videoJobCompletedWithoutFiles(_ jobID: UUID) {
        guard Self.enabled else { return }
        _ = lock.withLock { completedVideoJobs.insert(jobID.uuidString) }
    }
    func hasCompletedVideoJob(_ jobID: String) -> Bool {
        lock.withLock { completedVideoJobs.contains(jobID) }
    }
    /// The originals callback fires only after the original Photos transaction
    /// completed. Keep that stage separate from the later graded-output job.
    func videoOriginalsCompleted(_ jobID: UUID, identifiers: [String]) {
        guard Self.enabled, !identifiers.isEmpty else { return }
        lock.withLock {
            assetIDs.formUnion(identifiers)
            originalVideoIdentifiersByJob[jobID.uuidString] = identifiers
            videoIdentifiersByJob[jobID.uuidString, default: []].formUnion(identifiers)
            if originalSavedUptimeByJob[jobID.uuidString] == nil {
                originalSavedUptimeByJob[jobID.uuidString] = ProcessInfo.processInfo.systemUptime
            }
            completedOriginalVideoJobs.insert(jobID.uuidString)
        }
    }
    func hasCompletedOriginalVideoJob(_ jobID: String) -> Bool {
        lock.withLock { completedOriginalVideoJobs.contains(jobID) }
    }
    func originalVideoIdentifiers(for jobID: String) -> [String] {
        lock.withLock { originalVideoIdentifiersByJob[jobID] ?? [] }
    }
    func videoIdentifiers(for jobID: String) -> [String] {
        lock.withLock { Array(videoIdentifiersByJob[jobID] ?? []).sorted() }
    }
    func originalSavedUptime(for jobID: String) -> Double? {
        lock.withLock { originalSavedUptimeByJob[jobID] }
    }
    /// Distinguishes final composition completion from the earlier sensor
    /// stage so opt-in readback can wait for PiP/HUD assets as well.
    func videoJobIdleCompleted(_ jobID: UUID, identifiers: [String]) {
        guard Self.enabled else { return }
        saved(identifiers)
        lock.withLock {
            videoIdentifiersByJob[jobID.uuidString, default: []].formUnion(identifiers)
            if !identifiers.isEmpty && identifiers.allSatisfy({ assetIDs.contains($0) }) {
                completedIdleVideoJobs.insert(jobID.uuidString)
            }
        }
    }
    func hasCompletedIdleVideoJob(_ jobID: String) -> Bool {
        lock.withLock { completedIdleVideoJobs.contains(jobID) }
    }
    func frame(_ buffer: CMSampleBuffer, captureClock: CMClock?) {
        guard Self.enabled else { return }
        let seconds = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        guard seconds.isFinite else { return }
        lock.withLock {
            guard collecting else { return }
            frameStatistics.record(presentationSeconds: seconds)
            // IP11NIGHT1101: where in the take a frame gap falls, seconds from its first frame.
            if firstFrameSeconds == nil { firstFrameSeconds = seconds }
            if let lastFrameSeconds, seconds - lastFrameSeconds > 0.06, largeGapOffsets.count < 24 {
                largeGapOffsets.append(String(format: "%.2f", seconds - (firstFrameSeconds ?? seconds)))
                largeGapHostSeconds.append(String(format: "%.3f", seconds))
            }
            lastFrameSeconds = seconds
        }
        // PERF1011A1: never subtract an unknown capture clock from host uptime.
        if let captureClock {
            let hostPTS = CMSyncConvertTime(CMSampleBufferGetPresentationTimeStamp(buffer),
                from: captureClock, to: CMClockGetHostTimeClock()).seconds
            recordLatency(.captureToCallback,
                milliseconds: (CMClockGetTime(CMClockGetHostTimeClock()).seconds - hostPTS) * 1_000)
        }
    }
    func beginFrames(expectedFPS: Double? = nil) {
        lock.withLock {
            frameStatistics = .init(expectedFPS: expectedFPS)
            latencies.removeAll(keepingCapacity: true)
            collecting = true
        }
    }
    func endFrames(expectedFPS: Double?) -> [String: String] {
        let fpsChanged = lock.withLock {
            collecting = false
            return expectedFPS != frameStatistics.expectedFPS
        }
        var result = timingReadback()
        if fpsChanged {
            result["estimated_missing_frames_from_pts"] = "unavailable_fps_changed"
        }
        return result
    }

    func recordLatency(_ stage: LatencyStage, milliseconds: Double) {
        guard Self.enabled, milliseconds.isFinite, milliseconds >= 0 else { return }
        lock.withLock { latencies[stage, default: .init()].record(milliseconds: milliseconds) }
    }

    func observePresentation(of drawable: MTLDrawable, inputUptime: Double,
                             stage: LatencyStage = .previewInputToPresentation) {
        guard Self.enabled else { return }
        // MTLDrawable uses Core Animation's host clock. Convert our uptime
        // origin once; completion of a command buffer is a separate metric.
        let inputHostTime = CACurrentMediaTime() - (ProcessInfo.processInfo.systemUptime - inputUptime)
        #if !targetEnvironment(simulator)
        drawable.addPresentedHandler { [weak self] displayed in
            guard displayed.presentedTime > 0 else { return }
            self?.recordLatency(stage, milliseconds: (displayed.presentedTime - inputHostTime) * 1_000)
        }
        #endif
    }

    func timingReadback() -> [String: String] {
        lock.withLock {
            var result = [
                "delivered_frames": String(frameStatistics.deliveredFrames),
                "frame_gap_p50_ms": frameStatistics.gaps.percentile(0.5).map { String($0) } ?? "unavailable",
                "frame_gap_p95_ms": frameStatistics.gaps.percentile(0.95).map { String($0) } ?? "unavailable",
                "frame_gap_max_ms": String(frameStatistics.gaps.maximumMilliseconds),
                "pts_regressions": String(frameStatistics.ptsRegressions),
                "expected_fps": frameStatistics.expectedFPS.map { String($0) } ?? "unavailable",
                "estimated_missing_frames_from_pts": frameStatistics.expectedFPS == nil ? "unavailable"
                    : String(frameStatistics.estimatedMissingFrames),
                "sampling_path": "single_video_data_output",
                "large_gap_offsets_s": largeGapOffsets.joined(separator: ","),
                "large_gap_host_seconds": largeGapHostSeconds.joined(separator: ","),
                "first_frame_host_seconds": firstFrameSeconds.map { String(format: "%.3f", $0) } ?? "unavailable",
                "percentile_resolution_ms": String(CameraLatencyDistribution.resolutionMilliseconds),
                "native_preview_presentation": "not_measured_by_video_data_callback"
            ]
            for (stage, distribution) in latencies {
                let key = stage.rawValue
                result[key + "_samples"] = String(distribution.count)
                result[key + "_p50_ms"] = distribution.percentile(0.5).map { String($0) } ?? "unavailable"
                result[key + "_p95_ms"] = distribution.percentile(0.95).map { String($0) } ?? "unavailable"
                result[key + "_max_ms"] = String(distribution.maximumMilliseconds)
                result[key + "_total_ms"] = String(distribution.totalMilliseconds)
                result[key + "_overflow_samples"] = String(distribution.overflowCount)
            }
            return result
        }
    }
    static func environment() -> [String: String] {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ value: timeval) -> Double { Double(value.tv_sec) + Double(value.tv_usec) / 1_000_000 }
        var system = utsname()
        uname(&system)
        var vmInfo = task_vm_info_data_t()
        var vmCount = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let vmStatus = withUnsafeMutablePointer(to: &vmInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &vmCount)
            }
        }
        let model = withUnsafePointer(to: &system.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
        }
        return ["device_model": model, "uptime": String(ProcessInfo.processInfo.systemUptime),
                // PSTART1025V #1: absolute anchors for "app launch -> scene active -> first
                // camera request". Without them a report cannot attribute its head latency.
                "app_launch_uptime": String(Self.shared.appStartUptime),
                "app_active_uptime": Self.shared.appActiveUptime.map { String($0) } ?? "unavailable",
                "cpu_seconds": String(seconds(usage.ru_utime) + seconds(usage.ru_stime)),
                "peak_rss_bytes": String(usage.ru_maxrss),
                "physical_footprint_bytes": vmStatus == KERN_SUCCESS ? String(vmInfo.phys_footprint) : "unavailable",
                "thermal": String(ProcessInfo.processInfo.thermalState.rawValue),
                "low_power": String(ProcessInfo.processInfo.isLowPowerModeEnabled),
                "os": ProcessInfo.processInfo.operatingSystemVersionString]
    }
    /// IP11BLACK1025: how the black frames a saved movie still carries are distributed.
    /// Reported separately from `leading_gap_status`, which answers only whether the empty
    /// edit at the head of the track is explained by a proven one-frame leading segment.
    enum BlackFrameShape: String {
        /// No black frame past the leading edit gap.
        case none
        /// Every black frame is one unbroken run at the head of the track. This is the
        /// shape a multicam stream produces while its sensor is still warming up: the
        /// first samples carry valid PTS but no image data, so the writer encodes black.
        case leading
        /// A black frame appears after real content, or the black run is not contiguous
        /// with the head. That is a content drop, not warm-up.
        case widespread
    }

    static func blackFrameShape(isBlack: [Bool]) -> BlackFrameShape {
        let blackCount = isBlack.filter { $0 }.count
        guard blackCount > 0 else { return .none }
        let leadingRun = isBlack.prefix { $0 }.count
        return blackCount == leadingRun ? .leading : .widespread
    }

    /// Compact, bounded rendering of the black frame indices so a device readback stays small.
    static func compactFramePositions(_ isBlack: [Bool], limit: Int = 16) -> String {
        let positions = isBlack.enumerated().filter { $0.element }.map(\.offset)
        guard !positions.isEmpty else { return "none" }
        let head = positions.prefix(limit).map(String.init).joined(separator: ",")
        return positions.count > limit ? "\(head)+\(positions.count - limit)" : head
    }

    /// Read back only assets whose PhotoKit transactions completed in this process.
    /// Resource export is after timing, so validation does not pollute capture latency.
    func exportSavedAssets(
        to directory: URL, expectsAudio: Bool = true, identifiers requestedIDs: [String]? = nil
    ) async throws -> [[String: String]] {
        let identifiers = lock.withLock {
            requestedIDs.map { Array(Set($0)).sorted() } ?? Array(assetIDs).sorted()
        }
        var results: [[String: String]] = []
        for (index, identifier) in identifiers.enumerated() {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
                throw NSError(domain: "IP11OPT001.assetMissing", code: 1)
            }
            let resources = PHAssetResource.assetResources(for: asset)
            guard let resource = resources.first(where: { $0.type == .video || $0.type == .photo }) else {
                throw NSError(domain: "IP11OPT001.resourceMissing", code: 1)
            }
            let ext = URL(fileURLWithPath: resource.originalFilename).pathExtension
            let url = directory.appendingPathComponent("asset-\(index).\(ext.isEmpty ? "bin" : ext)")
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = false
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
            var row = ["file": url.lastPathComponent, "source": "PhotoKit_original_resource",
                       "photo_library_identifier": identifier,
                       "original_filename": resource.originalFilename,
                       "width": String(asset.pixelWidth), "height": String(asset.pixelHeight)]
            if asset.mediaType == .video {
                let movie = AVURLAsset(url: url)
                let tracks = try await movie.loadTracks(withMediaType: .video)
                guard let track = tracks.first else { throw NSError(domain: "IP11OPT001.noVideo", code: 1) }
                row["fps"] = String(try await track.load(.nominalFrameRate))
                // IMPL1124: file colour tags and codec, read here because large ProRes takes cannot be copied off.
                if let format = try await track.load(.formatDescriptions).first {
                    let tags = CMFormatDescriptionGetExtensions(format) as NSDictionary? ?? [:]
                    row["color_primaries"] = tags[kCMFormatDescriptionExtension_ColorPrimaries] as? String ?? "untagged"
                    row["transfer_function"] = tags[kCMFormatDescriptionExtension_TransferFunction] as? String ?? "untagged"
                    row["ycbcr_matrix"] = tags[kCMFormatDescriptionExtension_YCbCrMatrix] as? String ?? "untagged"
                    let code = CMFormatDescriptionGetMediaSubType(format).bigEndian
                    row["codec"] = withUnsafeBytes(of: code) { String(decoding: $0, as: UTF8.self) }
                }
                let nominalFPS = Double(try await track.load(.nominalFrameRate))
                let frameDuration = nominalFPS > 0 ? 1 / nominalFPS : 0
                let videoNaturalTimeScale = try await track.load(.naturalTimeScale)
                guard videoNaturalTimeScale > 0 else {
                    throw NSError(domain: "IP11OPT001.videoTimebase", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Video track has no positive natural time scale"])
                }
                let encodedOutputPTSQuantum = 1 / Double(videoNaturalTimeScale)
                row["duration"] = String(try await movie.load(.duration).seconds)
                let audioTracks = try await movie.loadTracks(withMediaType: .audio)
                guard !expectsAudio || !audioTracks.isEmpty else { throw NSError(domain: "IP11OPT001.missingAudio", code: 1) }
                row["audio_tracks"] = String(audioTracks.count)
                row["preferred_transform"] = String(describing: try await track.load(.preferredTransform))
                let segments = try await track.load(.segments)
                let leadingEmptySegment = segments.first?.isEmpty == true ? segments.first : nil
                let leadingEmptyStart = leadingEmptySegment?.timeMapping.target.start.seconds ?? .nan
                let leadingEmptyEnd = leadingEmptySegment.map {
                    $0.timeMapping.target.start.seconds + $0.timeMapping.target.duration.seconds
                } ?? .nan
                let leadingEmptyDuration = leadingEmptySegment?.timeMapping.target.duration.seconds ?? 0
                let compressedReader = try AVAssetReader(asset: movie)
                let compressedOutput = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
                compressedOutput.alwaysCopiesSampleData = false
                compressedReader.add(compressedOutput)
                guard compressedReader.startReading() else {
                    throw compressedReader.error ?? NSError(domain: "IP11OPT001.compressedRead", code: 1)
                }
                var encodedOutputPTS: [Double] = []
                var compressedSampleBuffers = 0
                var compressedSamples = 0
                var compressedZeroSampleBuffers = 0
                var compressedEmptyMediaBuffers = 0
                var compressedEditBoundaryBuffers = 0
                var compressedMultiSampleBuffers = 0
                while let sample = compressedOutput.copyNextSampleBuffer() {
                    let sampleCount = CMSampleBufferGetNumSamples(sample)
                    if sampleCount == 0 {
                        compressedZeroSampleBuffers += 1
                        let attachments = (CMCopyDictionaryOfAttachments(
                            allocator: kCFAllocatorDefault,
                            target: sample,
                            attachmentMode: kCMAttachmentMode_ShouldPropagate
                        ) as? [String: Any]) ?? [:]
                        if attachments["EmptyMedia"] != nil { compressedEmptyMediaBuffers += 1 }
                        if attachments["EditBoundary"] != nil { compressedEditBoundaryBuffers += 1 }
                        continue
                    }
                    let outputPresentationTime = CMSampleBufferGetOutputPresentationTimeStamp(sample)
                    let outputPTS = outputPresentationTime.seconds
                    guard outputPTS.isFinite else {
                        throw NSError(domain: "IP11OPT001.compressedRead", code: 2,
                                      userInfo: [NSLocalizedDescriptionKey: "Compressed sample has invalid output PTS"])
                    }
                    compressedSampleBuffers += 1
                    compressedSamples += sampleCount
                    if sampleCount != 1 { compressedMultiSampleBuffers += 1 }
                    encodedOutputPTS.append(outputPTS)
                }
                guard compressedReader.status == .completed, !encodedOutputPTS.isEmpty else {
                    throw compressedReader.error ?? NSError(domain: "IP11OPT001.compressedRead", code: 3)
                }
                encodedOutputPTS.sort()
                let reader = try AVAssetReader(asset: movie)
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
                output.alwaysCopiesSampleData = false
                reader.add(output)
                guard reader.startReading() else { throw reader.error ?? NSError(domain: "IP11OPT001.decode", code: 1) }
                var frames = 0
                var nonBlack = 0
                var firstPTS: Double?
                var lastPTS: Double?
                var decodedFrames: [(pts: Double, isBlack: Bool, maxLuma: UInt8)] = []
                var ptsRegressions = 0
                var maximumFrameGap = 0.0
                while let sample = output.copyNextSampleBuffer() {
                    guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                    frames += CMSampleBufferGetNumSamples(sample)
                    let pts = CMSampleBufferGetOutputPresentationTimeStamp(sample).seconds
                    guard pts.isFinite else {
                        throw NSError(domain: "IP11OPT001.decode", code: 2,
                                      userInfo: [NSLocalizedDescriptionKey: "Decoded frame has invalid output PTS"])
                    }
                    if firstPTS == nil { firstPTS = pts }
                    if let lastPTS {
                        if pts <= lastPTS { ptsRegressions += 1 }
                        maximumFrameGap = max(maximumFrameGap, pts - lastPTS)
                    }
                    lastPTS = pts
                    var isBlack = true
                    var frameMaxLuma: UInt8 = 0
                    if let buffer = CMSampleBufferGetImageBuffer(sample) {
                        CVPixelBufferLockBaseAddress(buffer, .readOnly)
                        if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
                            let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
                            let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
                            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
                            let bytes = base.assumingMemoryBound(to: UInt8.self)
                            var maximum: UInt8 = 0
                            for y in Swift.stride(from: 0, to: height, by: max(1, height / 32)) {
                                for x in Swift.stride(from: 0, to: width, by: max(1, width / 32)) { maximum = max(maximum, bytes[y * stride + x]) }
                            }
                            frameMaxLuma = maximum
                            isBlack = maximum <= 20
                            if !isBlack { nonBlack += 1 }
                        }
                        CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
                    }
                    decodedFrames.append((pts, isBlack, frameMaxLuma))
                }
                guard reader.status == .completed, frames > 0, nonBlack > 0,
                      decodedFrames.count == frames else {
                    throw reader.error ?? NSError(domain: "IP11OPT001.blackOrUndecodableMovie", code: 1)
                }
                row["video_first_pts"] = firstPTS.map(String.init(describing:)) ?? "unavailable"
                row["pts_regressions"] = String(ptsRegressions)
                row["maximum_frame_gap_seconds"] = String(maximumFrameGap)
                row["compressed_sample_buffers"] = String(compressedSampleBuffers)
                row["compressed_samples"] = String(compressedSamples)
                row["compressed_zero_sample_buffers"] = String(compressedZeroSampleBuffers)
                row["compressed_empty_media_buffers"] = String(compressedEmptyMediaBuffers)
                row["compressed_edit_boundary_buffers"] = String(compressedEditBoundaryBuffers)
                row["compressed_multi_sample_buffers"] = String(compressedMultiSampleBuffers)
                row["encoded_video_first_output_pts"] = String(encodedOutputPTS[0])
                row["encoded_video_output_pts_quantum_seconds"] = String(encodedOutputPTSQuantum)
                row["leading_empty_segment_start_seconds"] = leadingEmptyStart.isFinite ? String(leadingEmptyStart) : "unavailable"
                row["leading_empty_segment_end_seconds"] = leadingEmptyEnd.isFinite ? String(leadingEmptyEnd) : "unavailable"
                row["leading_empty_segment_duration_seconds"] = String(leadingEmptyDuration)
                row["audio_expected"] = String(expectsAudio)
                row["audio_samples"] = "0"
                row["audio_zero_sample_buffers"] = "0"
                row["audio_empty_media_buffers"] = "0"
                row["audio_edit_boundary_buffers"] = "0"
                row["audio_output_pts_quantum_seconds"] = "unavailable"
                if let audioTrack = audioTracks.first {
                    let audioNaturalTimeScale = try await audioTrack.load(.naturalTimeScale)
                    guard audioNaturalTimeScale > 0 else {
                        throw NSError(domain: "IP11OPT001.audioTimebase", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "Audio track has no positive natural time scale"])
                    }
                    let audioOutputPTSQuantum = 1 / Double(audioNaturalTimeScale)
                    row["audio_output_pts_quantum_seconds"] = String(audioOutputPTSQuantum)
                    let audioReader = try AVAssetReader(asset: movie)
                    let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
                    audioReader.add(audioOutput)
                    guard audioReader.startReading() else { throw audioReader.error ?? NSError(domain: "IP11OPT001.audioDecode", code: 1) }
                    var audioSamples = 0
                    var audioZeroSampleBuffers = 0
                    var audioEmptyMediaBuffers = 0
                    var audioEditBoundaryBuffers = 0
                    while let sample = audioOutput.copyNextSampleBuffer() {
                        let sampleCount = CMSampleBufferGetNumSamples(sample)
                        if sampleCount == 0 {
                            audioZeroSampleBuffers += 1
                            let attachments = (CMCopyDictionaryOfAttachments(
                                allocator: kCFAllocatorDefault,
                                target: sample,
                                attachmentMode: kCMAttachmentMode_ShouldPropagate
                            ) as? [String: Any]) ?? [:]
                            if attachments["EmptyMedia"] != nil { audioEmptyMediaBuffers += 1 }
                            if attachments["EditBoundary"] != nil { audioEditBoundaryBuffers += 1 }
                            continue
                        }
                        if audioSamples == 0 {
                            let audioStartTime = CMSampleBufferGetOutputPresentationTimeStamp(sample)
                            let audioStart = audioStartTime.seconds
                            guard audioStart.isFinite else {
                                throw NSError(domain: "IP11OPT001.audioDecode", code: 2,
                                              userInfo: [NSLocalizedDescriptionKey: "Audio sample has invalid output PTS"])
                            }
                            row["audio_first_pts"] = String(audioStart)
                            if let firstEncodedPTS = encodedOutputPTS.first {
                                row["av_start_skew_seconds"] = String(audioStart - firstEncodedPTS)
                                row["audio_video_first_sample_skew_seconds"] = String(audioStart - firstEncodedPTS)
                            }
                        }
                        audioSamples += sampleCount
                    }
                    guard audioReader.status == .completed, audioSamples > 0 else {
                        throw audioReader.error ?? NSError(domain: "IP11OPT001.emptyAudio", code: 1)
                    }
                    row["audio_samples"] = String(audioSamples)
                    row["audio_zero_sample_buffers"] = String(audioZeroSampleBuffers)
                    row["audio_empty_media_buffers"] = String(audioEmptyMediaBuffers)
                    row["audio_edit_boundary_buffers"] = String(audioEditBoundaryBuffers)
                }
                row["decoded_frames"] = String(frames)
                row["nonblack_frames_sampled_luma"] = String(nonBlack)
                let frameGapTolerance = frameDuration > 0
                    ? frameDuration + encodedOutputPTSQuantum + 0.0001
                    : encodedOutputPTSQuantum + 0.0001
                let timestampMatchTolerance = encodedOutputPTSQuantum + 0.00001
                let encodedFirstPTS = encodedOutputPTS[0]
                let firstMediaSegment = segments.first(where: { !$0.isEmpty })
                let firstMediaStart = firstMediaSegment?.timeMapping.target.start.seconds ?? .nan
                let leadingSegmentIsProven = leadingEmptySegment.map { _ in
                    leadingEmptyStart.isFinite && leadingEmptyEnd.isFinite
                        && abs(leadingEmptyStart) <= timestampMatchTolerance
                        && leadingEmptyDuration > 0
                        && leadingEmptyDuration <= frameGapTolerance
                        && abs(firstMediaStart - leadingEmptyEnd) <= timestampMatchTolerance
                        && abs(encodedFirstPTS - leadingEmptyEnd) <= timestampMatchTolerance
                } ?? false
                // A one-tick empty edit is shorter than the timestamp matching
                // tolerance. Classify only frames strictly inside the proven
                // empty segment; the remaining real frames must still match
                // every encoded sample one-to-one and contain no black frames.
                let leadingDecoded = decodedFrames.prefix {
                    leadingSegmentIsProven && $0.pts < leadingEmptyEnd - 0.000000001
                }
                let decodedAfterLead = Array(decodedFrames.dropFirst(leadingDecoded.count))
                let timestampPairsMatch = decodedAfterLead.count == encodedOutputPTS.count
                    && zip(decodedAfterLead, encodedOutputPTS).allSatisfy { pair in
                        abs(pair.0.pts - pair.1) <= timestampMatchTolerance
                    }
                let leadingBlackMatchesSegment = leadingDecoded.count == 1
                    && leadingDecoded[0].isBlack
                    && leadingSegmentIsProven
                    && leadingDecoded[0].pts >= leadingEmptyStart - timestampMatchTolerance
                    && leadingDecoded[0].pts < leadingEmptyEnd + timestampMatchTolerance
                // IP11BLACK1025: two independent verdicts.
                // `leading_gap_status` answers exactly one question — is the empty edit at
                // the head of the track explained by a proven one-frame leading segment?
                // Black pixels past that point are a separate fact and get their own field.
                // They used to be folded into this verdict, so a dualCapture back track whose
                // first samples carried valid PTS but no image data reported
                // `leading_gap_status = invalid` while its edit segment was `unavailable` and
                // its decoded/encoded PTS matched one-to-one — a label that sent the reader
                // hunting for a timestamp defect that did not exist.
                let leadingGapValid = timestampPairsMatch
                    && compressedMultiSampleBuffers == 0
                    && (leadingDecoded.isEmpty || leadingBlackMatchesSegment)
                row["verified_leading_gap_decoded_frames"] = leadingGapValid ? String(leadingDecoded.count) : "0"
                row["leading_gap_status"] = leadingDecoded.isEmpty
                    ? (leadingGapValid ? "none" : "invalid")
                    : (leadingGapValid ? "verified" : "invalid")
                row["leading_gap_output_pts_start"] = leadingDecoded.first.map { String($0.pts) } ?? "unavailable"
                row["leading_gap_output_pts_end"] = leadingDecoded.last.map { String($0.pts) } ?? "unavailable"
                row["leading_gap_duration_seconds"] = leadingDecoded.first.map {
                    String(max(0, encodedFirstPTS - $0.pts))
                } ?? "0"
                row["decoded_encoded_output_pts_match"] = String(timestampPairsMatch)
                // Same population as `decoded_actual_black_frames`: frames the leading edit
                // does not already excuse. Keeping one population avoids counting the excused
                // leading frame twice.
                let afterLeadIsBlack = decodedAfterLead.map { $0.isBlack }
                row["decoded_actual_black_frames"] = String(afterLeadIsBlack.filter { $0 }.count)
                row["black_frame_status"] = Self.blackFrameShape(isBlack: afterLeadIsBlack).rawValue
                row["decoded_leading_black_frames"] = String(afterLeadIsBlack.prefix { $0 }.count)
                row["decoded_black_frame_positions"] = Self.compactFramePositions(afterLeadIsBlack)
                // Distinguishes a written-black frame (uniform video-range black) from a dim
                // scene: the writer fills with a flat level, a sensor still sees noise.
                // Measured over the same population as the fields above, so a track whose
                // leading edit already excuses a black frame does not report luma 16 here.
                row["decoded_darkest_frame_max_luma"] = String(decodedAfterLead.map { $0.maxLuma }.min() ?? 0)
            } else {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
                    throw NSError(domain: "IP11OPT001.photoDecode", code: 1)
                }
                row["decoded"] = "true"
            }
            results.append(row)
        }
        try exportProcessDiagnostics(to: directory)
        return results
    }
    func exportProcessDiagnostics(to directory: URL) throws {
        guard Self.enabled else { return }
        do {
            // Keep device readback small and scoped to this test process. This
            // runs after capture timing and never changes normal app exports.
            let diagnostics = CameraDiagnostics.shared
            diagnostics.flush()
            try CameraSessionLogExporter.export(source: diagnostics.logURL, directory: directory,
                sessionID: diagnostics.sessionIdentifier,
                maximumSegmentBytes: LaunchArguments.contains(ProcessInfo.processInfo.arguments, .uiTestPerformanceSoak)
                    ? 4 * 1_024 * 1_024 : Int.max)
        }
    }

}
