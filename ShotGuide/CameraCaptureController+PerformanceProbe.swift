import enum CameraCore.RecordingPhotoLibraryPolicy
import enum CameraCore.RecordingControlPhase
import enum CameraCore.RecordingCaptureActionPolicy
import enum CameraCore.AppScreenRecordingPolicy
import enum CameraCore.CaptureLUTPublicationPolicy
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapOrientation
@preconcurrency import AVFoundation
import struct CameraCore.PhotoQRCodePayload
import Observation
import AVKit
import os
import CoreVideo
import CameraHardwareKit
import CameraInteractionKit
import CameraMediaProcessing
import CameraSessionRuntime
import enum MultiPhotoModeRuntime.LensDistortionDeviceModel
import class MultiPhotoModeRuntime.LensDistortionProbeSession
import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CaptureGeneration
import struct CameraCore.CaptureGraphPlan
import enum CameraCore.CaptureOutputStoragePolicy
import struct CameraCore.CaptureGraphSignature
import struct CameraCore.CaptureReadiness
import enum CameraCore.CaptureResourceReadiness
import enum CameraCore.MultiCameraRole
import struct CameraCore.CaptureClock
import struct CameraCore.MultiPhotoLUTConfiguration
import struct CameraCore.MultiPhotoCapturePlan
import struct CameraCore.MultiPhotoPreviewPlan
import struct CameraCore.MultiPhotoCaptureManifest
import struct CameraCore.MultiPhotoTake
import struct CameraCore.MultiPhotoPhaseTiming
import struct CameraCore.MultiPhotoDimensions
import struct CameraCore.MultiPhotoCalibrationProfile
import enum CameraCore.MultiPhotoCompositionFOV
import struct CameraCore.MultiPhotoCompositionRequest
import CameraUI
import CameraContracts
import MultiCameraModes
import Combine
import LUTKit
import VideoModes
@preconcurrency import CoreLocation
import CoreMotion
import CryptoKit
import class MultiPhotoModeRuntime.MultiPhotoCaptureService
import struct MultiPhotoModeRuntime.MultiPhotoFocusState
import struct MultiPhotoModeRuntime.MultiPhotoMemoryResult
import struct MultiPhotoModeRuntime.MultiPhotoProcessingProgress
import struct MultiPhotoModeRuntime.MultiPhotoStagedResult
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import enum ImagePipeline.MultiPhotoOutputFormat
import ImageIO
import struct LUTKit.LUTLibrary
import Photos
import SensorEngine
import SwiftUI
import UIKit

// REFACTOR1116: probe harness is compiled only into Debug and acceptance builds; Release keeps a no-op entry point.
#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
// RFTOP1019A: acceptance and performance probe harness moved out of CameraCaptureController.swift unchanged.
// IP11OPT001: deterministic real-camera actions, opt-in only. No preferences persist.
/// LITE1103: main-thread frame pacing; camera frames on a native layer are not visible to the app.
@MainActor private final class LiteDisplayLinkSampler: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private(set) var intervals: [Double] = []
    func start() {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }
    @objc private func tick(_ link: CADisplayLink) {
        if let last { intervals.append((link.timestamp - last) * 1_000) }
        last = link.timestamp
    }
    func stop() { link?.invalidate(); link = nil }
}

extension CameraCaptureController {
    /// LITE1103: W0 preview measurement. One launch, one condition, no capture. `-ShotGuideUITestLitePreview <label>`
    /// with `-ShotGuideInitialMode`, optional `-ShotGuideUITestVideoLUT`, `-ShotGuideUITestFakeFace`, and a label
    /// containing "horizon". Writes `Documents/LITE1103/preview.json`.
    func runLitePreviewProbe() async {
        let label = LaunchArguments.value(after: .uiTestLitePreview) ?? "unnamed"
        let seconds = LaunchArguments.value(after: .uiTestVideoSeconds).flatMap(Double.init) ?? 60
        let probe = CameraPerformanceProbe.shared
        let began = probe.appStartUptime
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LITE1103", isDirectory: true)
        var report: [String: Any] = ["request_id": "LITE1103", "label": label, "status": "running",
                                     "token": Self.uitestRunToken ?? "none",
                                     "build_configuration": CameraPerformanceProbe.recordingAcceptanceCompiled ? "acceptance_compiled" : "not_compiled"]
        func write() {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: directory.appendingPathComponent("preview.json"), options: .atomic)
            }
        }
        write()
        func ready() -> Bool { accessState == .ready && !isBusy && !isModeTransitioning && hasActiveCaptureSession }
        func previewReady() -> Bool {
            if activeCaptureGraph == .dualAspect { return true }
            return activeCaptureGraph == .multiCam ? probe.validMultiCameraPreviewing : probe.validPreviewing
        }
        func wait(_ what: String, timeout: Double = 60, until predicate: () -> Bool) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + timeout
            while !predicate() {
                try Task.checkCancellation()
                if ProcessInfo.processInfo.systemUptime >= deadline {
                    throw NSError(domain: "LITE1103.timeout.\(what)", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "\(what): \(lastError ?? "no app error")"])
                }
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        do {
            var previewAt: Double?, lutsAt: Double?
            let deadline = ProcessInfo.processInfo.systemUptime + 60
            while previewAt == nil || lutsAt == nil {
                let now = ProcessInfo.processInfo.systemUptime
                if previewAt == nil, ready(), previewReady() { previewAt = now }
                if lutsAt == nil, availableLUTs.count >= 6 { lutsAt = now }
                if now >= deadline {
                    throw NSError(domain: "LITE1103.timeout.launch", code: 1, userInfo: [NSLocalizedDescriptionKey:
                        "preview=\(previewAt != nil) luts=\(lutsAt != nil): \(lastError ?? "no app error")"])
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            report["launch_to_preview_ms"] = (previewAt! - began) * 1_000
            report["launch_to_lut_ready_ms"] = (lutsAt! - began) * 1_000
            report["lut_library_load_ms"] = probe.lutLibraryLoadReadback ?? -1
            report["process_start_to_app_init_ms"] = probe.processStartToAppInitMilliseconds ?? -1
            report["launch_environment"] = CameraPerformanceProbe.environment()
            let cleanup = await DeferredCaptureProcessing.shared.storageCleanupSummary()
            report["storage_cleanup"] = ["removable_bytes": cleanup.removableBytes, "unsaved_bytes": cleanup.unsavedBytes,
                                         "unsaved_count": cleanup.unsavedCount]
            report["free_bytes"] = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(
                forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? -1
            let look = LaunchArguments.value(after: .uiTestVideoLUT).map {
                $0.hasPrefix("shotguide-") || $0 == "identity" ? $0 : "shotguide-" + $0
            } ?? "identity"
            selectEditingLUT(look)
            if label.contains("horizon") {
                var updated = settings
                if updated.videoStabilizationChoice == .action { updated.videoStabilizationChoice = .auto }
                updated.horizonLockMode = .lock360
                applySettings(updated)
            }
            if label.contains("leveloff") {
                var updated = settings
                updated.levelEnabled = false
                updated.setRideHUDEnabledForRecording(false)
                applySettings(updated)
            }
            if label.contains("hud") {
                var updated = settings
                updated.setRideHUDEnabledForRecording(true)
                updated.rideHUDStyle = .dashboard
                applySettings(updated)
            }
            try await Task.sleep(for: .seconds(3))
            try await wait("settled") { ready() && previewReady() }
            // Let the camera settle before the window opens.
            try await Task.sleep(for: .seconds(5))
            let before = CameraPerformanceProbe.environment()
            // A run that starts warm is not comparable; say so at once instead of spending the window.
            if before["thermal"] != "0" {
                report["status"] = "warm_start"
                report["thermal_start"] = before["thermal"] ?? "unavailable"
                write()
                return
            }
            let threadsBefore = CameraPerformanceProbe.threadCPUSeconds()
            let sampler = LiteDisplayLinkSampler()
            let start = ProcessInfo.processInfo.systemUptime
            var peakFootprint = Double(before["physical_footprint_bytes"] ?? "") ?? 0
            sampler.start()
            probe.beginFrames(expectedFPS: capability.activeVideoFrameRate)
            UIDevice.current.isBatteryMonitoringEnabled = true
            let pressureDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            var timeline: [[String: Any]] = []
            var nextSample = start
            while ProcessInfo.processInfo.systemUptime - start < seconds {
                try await Task.sleep(for: .seconds(1))
                let environment = CameraPerformanceProbe.environment()
                let footprint = Double(environment["physical_footprint_bytes"] ?? "") ?? 0
                peakFootprint = max(peakFootprint, footprint)
                let now = ProcessInfo.processInfo.systemUptime
                if now >= nextSample {
                    nextSample = now + 10
                    timeline.append(["t": now - start, "cpu_seconds": Double(environment["cpu_seconds"] ?? "") ?? 0,
                                     "footprint_bytes": footprint, "thermal": environment["thermal"] ?? "unavailable",
                                     "system_pressure": pressureDevice?.systemPressureState.level.rawValue ?? "unknown",
                                     "battery_level": UIDevice.current.batteryLevel,
                                     "battery_state": UIDevice.current.batteryState.rawValue])
                }
            }
            report["timeline"] = timeline
            let timing = probe.endFrames(expectedFPS: capability.activeVideoFrameRate)
            sampler.stop()
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let after = CameraPerformanceProbe.environment()
            let threadsAfter = CameraPerformanceProbe.threadCPUSeconds()
            var threadDelta: [String: Double] = [:]
            for (name, value) in threadsAfter { threadDelta[name] = value - (threadsBefore[name] ?? 0) }
            let sorted = sampler.intervals.sorted()
            report["window_seconds"] = elapsed
            report["cpu_seconds"] = (Double(after["cpu_seconds"] ?? "") ?? 0) - (Double(before["cpu_seconds"] ?? "") ?? 0)
            report["thread_cpu_seconds"] = threadDelta.filter { $0.value > 0.01 }
            report["footprint_start_bytes"] = Double(before["physical_footprint_bytes"] ?? "") ?? 0
            report["footprint_peak_bytes"] = peakFootprint
            report["peak_rss_bytes"] = after["peak_rss_bytes"] ?? "unavailable"
            report["thermal_start"] = before["thermal"] ?? "unavailable"
            report["thermal_end"] = after["thermal"] ?? "unavailable"
            report["low_power"] = after["low_power"] ?? "unavailable"
            report["display_intervals"] = sorted.count
            report["display_interval_p50_ms"] = sorted.isEmpty ? -1 : sorted[sorted.count / 2]
            report["display_interval_p95_ms"] = sorted.isEmpty ? -1 : sorted[sorted.count * 95 / 100]
            report["display_interval_max_ms"] = sorted.last ?? -1
            report["timing"] = timing
            report["mode"] = settings.mode.rawValue
            report["look"] = look
            report["horizon"] = settings.horizonLockMode.isEnabled
            report["graph"] = String(describing: activeCaptureGraph)
            report["format"] = (capability.activeVideoResolution.map { String(describing: $0) } ?? "unavailable")
                + "@" + (capability.activeVideoFrameRate.map { String($0) } ?? "unavailable")
            report["requested_format"] = String(describing: settings.videoResolution) + "@" + String(settings.frameRate)
            report["hdr"] = settings.hdrEnabled
            report["ride_hud"] = settings.rideHUDEnabled
            report["status"] = "completed"
        } catch {
            report["status"] = "failed"
            report["error"] = String(describing: error)
        }
        write()
    }

    /// PSTART1025V: which *app instance* published the current readback.
    ///
    /// `shotguide.performance.readback` is queried by bundle identifier, so when another
    /// session relaunches the same app mid-probe the test silently starts reading that
    /// instance's state. That is how `settle3` "passed" with `scenario=video_diagnostic`
    /// and how `settle6` failed on a run that was never ours. The test now passes a
    /// per-launch token and rejects any readback that does not carry it back.
    fileprivate static var uitestRunToken: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = LaunchArguments.index(in: arguments, .uiTestRunToken) else { return nil }
        let valueIndex = arguments.index(after: index)
        guard valueIndex < arguments.endIndex else { return nil }
        return arguments[valueIndex]
    }

    /// `;token=<uuid>` when the harness asked for one, empty otherwise.
    fileprivate var runTokenField: String {
        guard let token = Self.uitestRunToken else { return "" }
        return ";token=\(token)"
    }

    func startPerformanceProbeIfRequested() {
        guard CameraPerformanceProbe.enabled, performanceTask == nil else { return }
        // SAVEHW1101: the full log is too big to copy off a device; keeps its last 4 MB in a small file.
        if LaunchArguments.has(.uiTestLogTail) {
            CameraDiagnostics.shared.writeLogTail(bytes: 4_000_000)
            return
        }
        if LaunchArguments.has(.uiTestLitePreview) {
            performanceTask = Task { @MainActor [weak self] in await self?.runLitePreviewProbe() }
            return
        }
        if LaunchArguments.has(.uiTestLiveLUTBakeStress) {
            performanceTask = Task { @MainActor [weak self] in
                while self?.availableLUTs.isEmpty == true { try? await Task.sleep(for: .milliseconds(200)) }
                guard let looks = self?.availableLUTs else { return }
                await Task.detached(priority: .userInitiated) { LiveLUTParityProbe.runBakeStress(looks: looks) }.value
            }
            return
        }
        if LaunchArguments.has(.uiTestLiveLUTParity) {
            performanceTask = Task { @MainActor [weak self] in
                while self?.availableLUTs.isEmpty == true { try? await Task.sleep(for: .milliseconds(200)) }
                guard let looks = self?.availableLUTs else { return }
                await Task.detached(priority: .userInitiated) { LiveLUTParityProbe.run(looks: looks) }.value
            }
            return
        }
        if LaunchArguments.has(.uiTestRecipeChart) {
            performanceTask = Task { @MainActor [weak self] in await self?.runRecipeChartProbe() }
            return
        }
        if LaunchArguments.has(.uiTestDualAspectLensProbe) {
            performanceTask = Task { @MainActor [weak self] in await self?.runDualAspectLensProbe() }
            return
        }
        if LaunchArguments.has(.uiTestTorchProbeDualAspect) {
            performanceTask = Task { @MainActor [weak self] in await self?.runTorchProbeDualAspect() }
            return
        }
        if LaunchArguments.has(.uiTestTorchProbe) {
            performanceTask = Task { @MainActor [weak self] in await self?.runTorchProbe() }
            return
        }
        if LaunchArguments.has(.uiTestDistortionProbe) {
            performanceTask = Task { @MainActor [weak self] in await self?.runDistortionProbe() }
            return
        }
        if LaunchArguments.has(.uiTestRecipeBench) {
            performanceTask = Task { @MainActor [weak self] in
                while self?.availableLUTs.isEmpty == true { try? await Task.sleep(for: .milliseconds(200)) }
                guard let looks = self?.availableLUTs else { return }
                await Task.detached(priority: .userInitiated) { CameraLUTRecipeBench.run(looks: looks) }.value
            }
            return
        }
        if LaunchArguments.has(.uiTestLUTShots) {
            performanceTask = Task { @MainActor [weak self] in await self?.runLUTShotProbe() }
            return
        }
        if LaunchArguments.has(.uiTestRecordingRepeat) {
            #if SHOTGUIDE_RECORDING_ACCEPTANCE
            performanceTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await CameraRecordingRepeatProbe(
                    camera: self, recordingEpoch: { self.recordingEpoch },
                    publish: { self.performanceReadbackValue = $0 }
                ).run()
            }
            #else
            // An unavailable specialized probe must never fall through to a
            // different capture plan in distribution or unconfigured builds.
            performanceReadbackValue = "state=unsupported;request=REC11T1004;reason=recording_acceptance_not_compiled"
            #endif
            return
        }
        performanceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let wasBatteryMonitoringEnabled = UIDevice.current.isBatteryMonitoringEnabled
            UIDevice.current.isBatteryMonitoringEnabled = true
            defer { UIDevice.current.isBatteryMonitoringEnabled = wasBatteryMonitoringEnabled }
            let horizonOnly = LaunchArguments.has(.uiTestPerformanceHorizonOnly)
            let recordingOnly = horizonOnly || LaunchArguments.has(.uiTestPerformanceVideoOnly)
            let launchOnly = LaunchArguments.has(.uiTestPerformanceLaunchOnly)
            // MODBEN1002: opt-in timing only; production mode selection is unchanged.
            let modesOnly = LaunchArguments.has(.uiTestModeBenchmark)
            var plannedModeTransitions = 20
            let multiCamHorizonReadback = LaunchArguments.has(.uiTestPerformanceMultiCamHorizon)
            let probe = CameraPerformanceProbe.shared
            let runID = UUID().uuidString
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("\(multiCamHorizonReadback ? "MCHZN27001" : "IP11OPT001")/\(runID)", isDirectory: true)
            let requestID = multiCamHorizonReadback ? "MCHZN27001" : "IP11OPT001"
            var rows: [[String: String]] = []
            @MainActor func save(_ status: String, error: String? = nil, phase: String? = nil) {
                var environment = CameraPerformanceProbe.environment()
                environment["battery_state"] = String(UIDevice.current.batteryState.rawValue)
                environment["battery_level"] = String(UIDevice.current.batteryLevel)
                environment["build_configuration"] = Bundle.main.object(forInfoDictionaryKey: "ShotGuideBuildConfiguration") as? String ?? "unavailable"
                let modeGraphRows = rows.filter { $0["metric"] == "mode_graph_ready" }
                let lensGraphRows = rows.filter { $0["metric"] == "lens_graph_ready" }
                func stableKey(_ row: [String: String]) -> String? {
                    guard let iteration = row["iteration"] else { return nil }
                    if row["metric"] == "mode_stable_preview", let target = row["target"] {
                        return "mode:\(iteration):\(target)"
                    }
                    if row["metric"] == "lens_stable_preview", let lens = row["requested_lens_id"] {
                        return "lens:\(iteration):\(lens)"
                    }
                    return nil
                }
                let stableKeys = Set(rows.compactMap(stableKey))
                let requiredStableKeys = Set((modeGraphRows + lensGraphRows).compactMap { row -> String? in
                    if modesOnly, row["fresh_preview_route"] != "existing_sensor_sample_route" { return nil }
                    guard let iteration = row["iteration"] else { return nil }
                    if row["metric"] == "mode_graph_ready", let target = row["target"] {
                        return "mode:\(iteration):\(target)"
                    }
                    if row["metric"] == "lens_graph_ready", let lens = row["requested_lens_id"] {
                        return "lens:\(iteration):\(lens)"
                    }
                    return nil
                })
                let routesAccounted = (modeGraphRows + lensGraphRows).allSatisfy {
                    $0["fresh_preview_route"] == "existing_sensor_sample_route"
                        || $0["fresh_preview_route"] == "unavailable_no_existing_sensor_sample_route"
                }
                let stableRowsValid = rows.filter {
                    $0["metric"] == "mode_stable_preview" || $0["metric"] == "lens_stable_preview"
                }.allSatisfy {
                    $0["fresh_preview_window_valid"] == "true"
                        && $0["fresh_preview_frames_per_driver"] == "3"
                }
                let originalSaveRows = rows.filter { $0["metric"] == "record_stop_to_originals_saved" }
                let expectedStableCount = modesOnly ? modeGraphRows.filter {
                    $0["fresh_preview_route"] == "existing_sensor_sample_route"
                }.count : (!launchOnly && !recordingOnly && !multiCamHorizonReadback ? 40 : 0)
                let measurementValidity: [String: Any] = [
                    "mode_graph_ready_count": modeGraphRows.count,
                    "lens_graph_ready_count": lensGraphRows.count,
                    "original_save_stage_count": originalSaveRows.count,
                    "mode_graph_readiness_complete": modeGraphRows.count == plannedModeTransitions,
                    "planned_mode_transitions": plannedModeTransitions,
                    "lens_graph_readiness_complete": lensGraphRows.count == 20,
                    "original_save_stage_complete": originalSaveRows.count == 5,
                    "mode_lens_graph_metrics_are_stable_preview": false,
                    "fresh_preview_routes_accounted": routesAccounted,
                    "fresh_preview_required_count": expectedStableCount,
                    "fresh_preview_supported_route_count": (modeGraphRows + lensGraphRows).filter {
                        $0["fresh_preview_route"] == "existing_sensor_sample_route"
                    }.count,
                    "fresh_preview_measured_count": stableKeys.intersection(requiredStableKeys).count,
                    "fresh_preview_complete": routesAccounted
                        && requiredStableKeys.count == expectedStableCount
                        && requiredStableKeys.isSubset(of: stableKeys)
                        && stableRowsValid
                ]
                var report: [String: Any] = ["request_id": requestID, "run_id": runID,
                    "artifact_directory": directory.path,
                    "status": status, "measurements": rows, "environment": environment,
                    "settings": String(describing: self.settings), "resource_plan": self.resourceAllocationPlanReadbackValue,
                    "scenario": modesOnly ? "mode_pair_matrix" : (multiCamHorizonReadback ? "multicam_horizon_photos_readback"
                        : (launchOnly ? "launch_only"
                            : (horizonOnly ? "horizon_video_diagnostic"
                                : (recordingOnly ? "video_diagnostic" : "full_camera_matrix")))),
                    "measurement_validity": measurementValidity,
                    "phase": phase ?? rows.last?["metric"] ?? "starting",
                    "capture_state": ["busy": self.isBusy, "recording": self.isRecording,
                        "transitioning": self.isModeTransitioning, "active_session": self.hasActiveCaptureSession],
                    "native_preview_routes": probe.multiCameraPreviewReadback.merging([
                        "single_layer_is_previewing": probe.nativePreviewing
                    ]) { _, new in new },
                    "saved_asset_count": probe.savedCount, "capture_readback": self.captureReliabilityReadbackValue]
                if let error { report["error"] = error }
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: directory.appendingPathComponent("measurements.json"), options: .atomic)
                    if LaunchArguments.has(.uiTestStabilizationPairStrength) {
                        try? data.write(to: directory.deletingLastPathComponent().appendingPathComponent("pair-latest.json"), options: .atomic)
                    }
                    self.performanceReadbackValue = "state=\(status);run=\(runID)\(runTokenField);report=" + String(data: data, encoding: .utf8)!
                }
            }
            @MainActor func wait(_ label: String, timeout: Double = 40, until predicate: @MainActor () -> Bool) async throws {
                let deadline = ProcessInfo.processInfo.systemUptime + timeout
                var nextReadback = ProcessInfo.processInfo.systemUptime + 5
                while !predicate() {
                    try Task.checkCancellation()
                    if ProcessInfo.processInfo.systemUptime >= nextReadback {
                        save("running", phase: label)
                        nextReadback = ProcessInfo.processInfo.systemUptime + 5
                    }
                    if ProcessInfo.processInfo.systemUptime >= deadline {
                        throw NSError(domain: "IP11OPT001.timeout.\(label)", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "\(label): \(self.lastError ?? "no app error")"])
                    }
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
            @MainActor func ready() -> Bool { self.accessState == .ready && !self.isBusy && !self.isModeTransitioning && self.hasActiveCaptureSession }
            @MainActor func nativePreviewReady() -> Bool {
                self.activeCaptureGraph == .multiCam
                    ? probe.validMultiCameraPreviewing
                    : probe.validPreviewing
            }
            @MainActor func activeVideoInputReadback() async -> [String: String] {
                if settings.mode == .dualAspect,
                   dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses {
                    let applied = dualAspectLensSupport.appliedConfiguration
                    return [
                        "active_input_route": "dual_aspect_independent",
                        "actual_active_video_device_id": applied?.verticalLensID ?? "unavailable",
                        "actual_vertical_camera_id": applied?.verticalLensID ?? "unavailable",
                        "actual_horizontal_camera_id": applied?.horizontalLensID ?? "unavailable",
                        "actual_front_camera_id": "not_applicable",
                        "actual_back_camera_id": "not_applicable"
                    ]
                }
                if settings.mode == .multiPhoto {
                    return ["active_input_route": "multi_photo",
                        "actual_active_video_device_id": "not_single_camera",
                        "actual_front_camera_id": "not_applicable",
                        "actual_back_camera_id": "not_applicable"]
                }
                if settings.usesMultiCamSession {
                    let ids = await multiCamService.currentInputDeviceIDs()
                    return [
                        "active_input_route": "multicam",
                        "actual_active_video_device_id": "front=\(ids["front"] ?? "unavailable"),back=\(ids["back"] ?? "unavailable")",
                        "actual_front_camera_id": ids["front"] ?? "unavailable",
                        "actual_back_camera_id": ids["back"] ?? "unavailable"
                    ]
                }
                let id = capability.activeVideoDeviceID ?? "unavailable"
                return [
                    "active_input_route": "single_camera",
                    "actual_active_video_device_id": id,
                    "actual_front_camera_id": "not_applicable",
                    "actual_back_camera_id": "not_applicable"
                ]
            }
            /// APRPOR1017B moves the video input to the rear LiDAR depth camera when portrait is
            /// shot at the wide framing, because a virtual camera exposes no physical aperture.
            /// The sweep below compares uniqueIDs only, so that intended substitution used to
            /// abort the run on LiDAR devices (18 Pro Max: requested `built-in_video:0`, active
            /// `built-in_video:9`). Resolve the active device's type instead of guessing.
            @MainActor func isRearLiDARDepthDevice(_ id: String) -> Bool {
                guard id != "unavailable", !id.isEmpty else { return false }
                return CameraHardwareDiscovery.discoverVideoDevices(
                    position: .back,
                    deviceTypes: [.builtInLiDARDepthCamera]
                ).contains { $0.uniqueID == id }
            }
            @MainActor func add(
                _ name: String,
                _ start: Double,
                fields: [String: String] = [:],
                elapsedMilliseconds: Double? = nil
            ) {
                var row = fields
                row["metric"] = name
                row["milliseconds"] = String(elapsedMilliseconds
                    ?? (ProcessInfo.processInfo.systemUptime - start) * 1_000)
                row["mode"] = self.settings.mode.rawValue
                row["requested_format"] = String(describing: self.settings.videoResolution) + "@" + String(self.settings.frameRate)
                row["format"] = self.capability.activeVideoResolution.map { String(describing: $0) } ?? "unavailable"
                row["format"]! += "@" + (self.capability.activeVideoFrameRate.map { String($0) } ?? "unavailable")
                row["horizon"] = String(self.settings.horizonLockMode.isEnabled)
                row["thermal"] = String(ProcessInfo.processInfo.thermalState.rawValue)
                rows.append(row)
                save("running")
            }
            @MainActor func frameProgressSnapshot() -> [ObjectIdentifier: CameraSensorDriver.FrameProgress] {
                var snapshot: [ObjectIdentifier: CameraSensorDriver.FrameProgress] = [:]
                for driver in [sensorDriver, dualFrontSensorDriver, dualBackSensorDriver,
                               dualAspectLensService.verticalSensorDriver,
                               dualAspectLensService.horizontalSensorDriver] {
                    snapshot[ObjectIdentifier(driver)] = driver.frameProgress()
                }
                return snapshot
            }
            @MainActor func frameDrivers(for configuration: ShotGuideCaptureSettings) async throws -> [CameraSensorDriver]? {
                // NAT18T1003: read the settled policy actually applied to the
                // drivers. Source-mode LUT/profile state can predict a sample
                // route that the target's native-only preview does not use.
                // Cache generation/sessionActive describe driver preparation,
                // which can precede a warm lease or cold ready publication.
                // Validate the current capture owner's generation and the
                // applied target flags instead of treating cache age as readiness.
                let owner = await captureSessionCoordinator.snapshot()
                let expectedGeneration = CaptureGeneration(rawValue: UInt64(max(0, lifecycleGeneration)))
                let independent = configuration.mode == .dualAspect
                    && dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses
                guard let policy = appliedPreviewFrameDeliveryPolicy,
                      policy.mode == configuration.mode,
                      owner.plan?.generation == expectedGeneration,
                      policy.singleEnabled == singlePreviewFrameDeliveryRequired(for: configuration),
                      policy.multiCamEnabled == multiCamPreviewFrameDeliveryRequired(for: configuration),
                      policy.dualAspectIndependent == independent,
                      hasActiveCaptureSession else {
                    throw NSError(domain: "IP11OPT001.previewPolicyNotApplied", code: 1,
                        userInfo: [NSLocalizedDescriptionKey:
                            "Applied target preview flags and current capture-owner generation must match."])
                }
                if configuration.usesMultiCamSession {
                    guard policy.multiCamEnabled else { return nil }
                    return [dualFrontSensorDriver, dualBackSensorDriver]
                }
                switch configuration.mode {
                case .dualAspect:
                    if policy.dualAspectIndependent {
                        return [dualAspectLensService.verticalSensorDriver,
                                dualAspectLensService.horizontalSensorDriver]
                    }
                    guard policy.singleEnabled else { return nil }
                    return [sensorDriver]
                case .multiPhoto:
                    // MultiPhoto uses a separate still-preview route; this
                    // sample-buffer probe does not alter or instrument it.
                    return nil
                default:
                    guard policy.singleEnabled else { return nil }
                    return [sensorDriver]
                }
            }
            @MainActor func previewPolicyFields() -> [String: String] {
                guard let policy = appliedPreviewFrameDeliveryPolicy else { return [:] }
                return ["preview_policy_mode": policy.mode.rawValue,
                        "preview_policy_generation": String(policy.lifecycleGeneration),
                        "preview_current_capture_generation": String(lifecycleGeneration),
                        "preview_policy_session_active": String(policy.sessionActive),
                        "preview_current_session_active": String(hasActiveCaptureSession),
                        "preview_policy_single_enabled": String(policy.singleEnabled),
                        "preview_policy_multicam_enabled": String(policy.multiCamEnabled),
                        "preview_policy_independent_enabled": String(policy.dualAspectIndependent)]
            }
            @MainActor func frameBaselines(
                for drivers: [CameraSensorDriver]?,
                from snapshot: [ObjectIdentifier: CameraSensorDriver.FrameProgress]
            ) throws -> [CameraSensorDriver.FrameProgress] {
                try (drivers ?? []).map { driver in
                    guard let baseline = snapshot[ObjectIdentifier(driver)] else {
                        throw NSError(domain: "IP11OPT001.previewDriverIdentityChanged", code: 1)
                    }
                    return baseline
                }
            }
            @MainActor func waitForStablePreviewWindow(
                drivers: [CameraSensorDriver],
                baselines: [CameraSensorDriver.FrameProgress],
                startedAt: Double,
                graphReadyAt: Double,
                expectedFPS: Double?,
                timeout: Double = 3
            ) async throws -> [String: String] {
                guard !drivers.isEmpty, drivers.count == baselines.count else {
                    throw NSError(domain: "IP11OPT001.invalidPreviewRoute", code: 1)
                }
                let deadline = ProcessInfo.processInfo.systemUptime + timeout
                let intervalLimit = max(0.5, 5 / max(expectedFPS ?? 30, 1))
                while ProcessInfo.processInfo.systemUptime < deadline {
                    try Task.checkCancellation()
                    let windows = zip(drivers, baselines).map { pair in
                        pair.0.frameProgressWindow(after: pair.1, limit: 256).filter {
                            ($0.deliveryUptime ?? -.infinity) >= graphReadyAt
                        }
                    }
                    let now = ProcessInfo.processInfo.systemUptime
                    let stable = windows.allSatisfy { window in
                        guard window.count >= 3 else { return false }
                        let lastThree = Array(window.suffix(3))
                        for pair in zip(lastThree, lastThree.dropFirst()) {
                            guard pair.0.sequence + 1 == pair.1.sequence,
                                  pair.0.generation == pair.1.generation,
                                  let left = pair.0.presentationTimestamp,
                                  let right = pair.1.presentationTimestamp,
                                  left.isNumeric, right.isNumeric,
                                  right.seconds > left.seconds,
                                  right.seconds - left.seconds <= intervalLimit,
                                  let leftUptime = pair.0.deliveryUptime,
                                  let rightUptime = pair.1.deliveryUptime,
                                  rightUptime > leftUptime,
                                  rightUptime - leftUptime <= intervalLimit else { return false }
                        }
                        guard let last = lastThree.last?.deliveryUptime else { return false }
                        return now - last <= intervalLimit
                    }
                    if stable {
                        let firstDelivery = windows.compactMap { $0.first?.deliveryUptime }.max()!
                        let stableWindowStart = windows.compactMap { $0.suffix(3).first?.deliveryUptime }.max()!
                        let thirdDelivery = windows.compactMap { $0.suffix(3).last?.deliveryUptime }.max()!
                        let maximumPTSInterval = windows.flatMap { window in
                            zip(window.suffix(3), window.suffix(3).dropFirst()).compactMap { pair in
                                guard let leftPTS = pair.0.presentationTimestamp?.seconds,
                                      let rightPTS = pair.1.presentationTimestamp?.seconds else { return nil }
                                return rightPTS - leftPTS
                            }
                        }.max() ?? 0
                        return [
                            "fresh_preview_evidence": "measured_existing_route",
                            "fresh_preview_driver_count": String(drivers.count),
                            "fresh_preview_frames_per_driver": "3",
                            "fresh_preview_window_valid": "true",
                            "fresh_preview_boundary": "after_graph_ready",
                            "fresh_preview_graph_ready_ms": String((graphReadyAt - startedAt) * 1_000),
                            "fresh_preview_first_frame_ms": String((firstDelivery - startedAt) * 1_000),
                            "fresh_preview_stable_window_start_ms": String((stableWindowStart - startedAt) * 1_000),
                            "fresh_preview_stable_window_ms": String((thirdDelivery - startedAt) * 1_000),
                            "fresh_preview_max_pts_gap_seconds": String(maximumPTSInterval)
                        ]
                    }
                    try await Task.sleep(for: .milliseconds(25))
                }
                throw NSError(domain: "IP11OPT001.freshPreviewTimeout", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Existing preview route did not deliver three stable post-transition frames."])
            }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                performanceReadbackValue = "state=running;run=\(runID)\(runTokenField)"
                let began = probe.appStartUptime
                try await wait("initial_preview", timeout: 60) { ready() && nativePreviewReady() }
                add("camera_start_to_valid_preview", began, fields: [
                    "preview_evidence": activeCaptureGraph == .multiCam
                        ? "native_front_and_back_preview_layer_kvo"
                        : (probe.nativePreviewing ? "native_single_preview_layer_kvo" : "processed_preview_callback"),
                    "multicam_front_layer_is_previewing": String(probe.multiCameraPreviewReadback["multicam_front_layer_is_previewing"] ?? false),
                    "multicam_back_layer_is_previewing": String(probe.multiCameraPreviewReadback["multicam_back_layer_is_previewing"] ?? false)
                ])
                try await wait("built_in_luts", timeout: 60) { self.availableLUTs.count >= 6 }
                add("launch_to_lut_ready", began)
                if LaunchArguments.has(.uiTestPerformanceLaunchOnly) {
                    save("completed")
                    return
                }
                if LaunchArguments.has(.uiTestActionHighMatchedArm) {
                    await runActionHighMotionComparisonProbe()
                    return
                }
                if multiCamHorizonReadback {
                    // Keep the readback focused on sensor originals and the
                    // Horizon outputs. A restored creative LUT would create
                    // additional per-sensor derivative variants and make the
                    // required Photos resource roles ambiguous.
                    selectLUT("identity")
                    setMultiCameraLayout(.pictureInPicture)
                    try await wait("multicam_pip_mode", timeout: 90) {
                        ready() && self.settings.mode == .dualCapture
                            && self.multiCameraLayout == .pictureInPicture
                    }

                    var baseline = settings
                    baseline.horizonLockMode = .off
                    baseline.multiCamProcessingMode = .hardwareOnly
                    baseline.outputStoragePolicy = .originalAndProcessed
                    baseline.shakeStabilizationStrength = .off
                    baseline.videoStabilizationChoice = nil
                    baseline.stabilization = .off
                    baseline.hdrEnabled = false
                    baseline.timeLapseIntervalSeconds = 0
                    applySettings(baseline)
                    try await wait("multicam_hw_only_baseline", timeout: 60) {
                        ready() && self.settings.mode == .dualCapture
                            && self.settings.multiCamProcessingMode == .hardwareOnly
                            && !self.settings.horizonLockMode.isEnabled
                    }

                    var horizonSettings = settings
                    horizonSettings.horizonLockMode = .lock360
                    horizonSettings.shakeStabilizationStrength = .off
                    horizonSettings.videoStabilizationChoice = nil
                    horizonSettings.stabilization = .off
                    applySettings(horizonSettings)
                    try await wait("multicam_horizon_preflight", timeout: 90) {
                        ready() && self.settings.horizonLockMode == .lock360
                            && self.settings.multiCamProcessingMode == .softwareAndHardware
                            && self.horizonLockPreflightTask == nil
                    }

                    let readinessStart = ProcessInfo.processInfo.systemUptime
                    let readinessDeadline = readinessStart + 45
                    var motionReadiness = await multiCamService.horizonLockReadiness()
                    while (motionReadiness[.front] != .ready || motionReadiness[.back] != .ready),
                          ProcessInfo.processInfo.systemUptime < readinessDeadline {
                        try Task.checkCancellation()
                        try await Task.sleep(for: .milliseconds(250))
                        motionReadiness = await multiCamService.horizonLockReadiness()
                    }
                    guard motionReadiness[.front] == .ready,
                          motionReadiness[.back] == .ready else {
                        throw NSError(domain: "MCHZN27001.motionNotReady", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "MultiCam Horizon motion readiness: \(motionReadiness)"])
                    }
                    add("multicam_horizon_ready", readinessStart, fields: [
                        "horizon_mode": settings.horizonLockMode.rawValue,
                        "processing_mode": settings.multiCamProcessingMode.rawValue,
                        "storage_policy": settings.outputStoragePolicy.rawValue,
                        "native_front_preview_layer_is_previewing": String(
                            probe.multiCameraPreviewReadback["multicam_front_layer_is_previewing"] ?? false
                        ),
                        "native_back_preview_layer_is_previewing": String(
                            probe.multiCameraPreviewReadback["multicam_back_layer_is_previewing"] ?? false
                        ),
                        "front_motion_readiness": motionReadiness[.front]?.rawValue ?? "missing",
                        "back_motion_readiness": motionReadiness[.back]?.rawValue ?? "missing",
                        "pip_mode": dualPreviewConfiguration.mode.rawValue
                    ])

                    let initialAssetCount = probe.savedCount
                    let recordingStart = ProcessInfo.processInfo.systemUptime
                    capture()
                    try await wait("multicam_recording_started", timeout: 45) {
                        self.isRecording && self.settings.mode == .dualCapture
                    }
                    let capturedEpoch = recordingEpoch
                    try await Task.sleep(for: .seconds(10))
                    guard isRecording, recordingEpoch == capturedEpoch else {
                        throw NSError(domain: "MCHZN27001.recordingEndedEarly", code: 1)
                    }
                    let recordingStop = ProcessInfo.processInfo.systemUptime
                    capture()
                    try await wait("multicam_sensor_outputs_saved", timeout: 240) {
                        guard !self.isRecording, ready(),
                              let jobID = self.recentResult?.metadata["processingJobID"] else {
                            return false
                        }
                        return self.captureReliabilityReadbackValue.contains("originalSavedToPhotos=true")
                            && probe.hasCompletedVideoJob(jobID)
                    }
                    guard let rawJobID = recentResult?.metadata["processingJobID"],
                          let jobID = UUID(uuidString: rawJobID) else {
                        throw NSError(domain: "MCHZN27001.missingJobID", code: 1)
                    }
                    add("multicam_record_stop_to_sensor_outputs", recordingStop, fields: [
                        "job_id": rawJobID,
                        "originals_saved": String(captureReliabilityReadbackValue.contains("originalSavedToPhotos=true")),
                        "individual_outputs_saved": "true",
                        "asset_count": String(probe.savedCount)
                    ])

                    // Foreground opt-in readback explicitly advances the same
                    // deferred job through its idle composition stage.
                    _ = try await DeferredCaptureProcessing.shared.processIdle(jobID: jobID)
                    try await wait("multicam_pip_output_saved", timeout: 240) {
                        probe.hasCompletedIdleVideoJob(rawJobID)
                    }
                    let assets = try await probe.exportSavedAssets(to: directory, expectsAudio: true)
                    func assetEnding(_ suffix: String) -> [String: String]? {
                        assets.first { $0["original_filename"]?.hasSuffix(suffix) == true }
                    }
                    let roles: [(String, String)] = [
                        ("raw_back", "-back.mov"),
                        ("raw_front", "-front.mov"),
                        ("corrected_back", "-back-horizon.mov"),
                        ("corrected_front", "-front-horizon.mov"),
                        ("corrected_pip", "-pip.mov")
                    ]
                    var roleRows: [String: [String: String]] = [:]
                    for (role, suffix) in roles {
                        guard let row = assetEnding(suffix) else {
                            throw NSError(domain: "MCHZN27001.missingAsset.\(role)", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Missing Photos resource ending in \(suffix); rows=\(assets)"])
                        }
                        let decodedFrames = Int(row["decoded_frames"] ?? "") ?? -1
                        let nonblackFrames = Int(row["nonblack_frames_sampled_luma"] ?? "") ?? -1
                        let verifiedLeadingGapFrames = Int(row["verified_leading_gap_decoded_frames"] ?? "") ?? -1
                        let encodedSamples = Int(row["compressed_samples"] ?? "") ?? -1
                        let frameDuration = 1 / (Double(row["fps"] ?? "") ?? 0)
                        let videoPTSQuantum = Double(row["encoded_video_output_pts_quantum_seconds"] ?? "") ?? .infinity
                        let audioPTSQuantum = Double(row["audio_output_pts_quantum_seconds"] ?? "") ?? .infinity
                        let avStartSkew = Double(row["audio_video_first_sample_skew_seconds"] ?? "")
                        let gapStatus = row["leading_gap_status"] ?? "missing"
                        let verifiedGapCount = gapStatus == "none"
                            ? verifiedLeadingGapFrames == 0
                            : (gapStatus == "verified" && verifiedLeadingGapFrames == 1)
                        let audioStartIsSynchronized = frameDuration.isFinite && frameDuration > 0
                            && videoPTSQuantum.isFinite && videoPTSQuantum > 0
                            && audioPTSQuantum.isFinite && audioPTSQuantum > 0
                            && avStartSkew?.isFinite == true
                            && abs(avStartSkew ?? .infinity)
                                <= frameDuration + max(videoPTSQuantum, audioPTSQuantum) + 0.0001
                        guard row["pts_regressions"] == "0",
                              verifiedGapCount,
                              row["decoded_encoded_output_pts_match"] == "true",
                              row["compressed_multi_sample_buffers"] == "0",
                              decodedFrames > 0,
                              nonblackFrames + verifiedLeadingGapFrames == decodedFrames,
                              encodedSamples + verifiedLeadingGapFrames == decodedFrames,
                              audioStartIsSynchronized,
                              (Int(row["audio_samples"] ?? "0") ?? 0) > 0,
                              (Int(row["width"] ?? "0") ?? 0) > 0,
                              (Int(row["height"] ?? "0") ?? 0) > 0 else {
                            throw NSError(domain: "MCHZN27001.invalidAsset.\(role)", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Invalid Photos readback for \(role): \(row)"])
                        }
                        roleRows[role] = row
                    }
                    guard assets.count >= 5,
                          let rawBack = roleRows["raw_back"], let correctedBack = roleRows["corrected_back"],
                          let rawFront = roleRows["raw_front"], let correctedFront = roleRows["corrected_front"] else {
                        throw NSError(domain: "MCHZN27001.incompleteAssetSet", code: 1)
                    }
                    for (raw, corrected, role) in [
                        (rawBack, correctedBack, "back"), (rawFront, correctedFront, "front")
                    ] {
                        let rawWidth = Int(raw["width"] ?? "0") ?? 0
                        let rawHeight = Int(raw["height"] ?? "0") ?? 0
                        let correctedWidth = Int(corrected["width"] ?? "0") ?? 0
                        let correctedHeight = Int(corrected["height"] ?? "0") ?? 0
                        guard correctedWidth <= rawWidth, correctedHeight <= rawHeight,
                              correctedWidth < rawWidth || correctedHeight < rawHeight else {
                            throw NSError(domain: "MCHZN27001.correctedRasterNotCropped.\(role)", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Raw/corrected dimensions for \(role): \(rawWidth)x\(rawHeight) -> \(correctedWidth)x\(correctedHeight)"])
                        }
                    }
                    rows.append(contentsOf: assets.map { $0.merging(["metric": "saved_asset"]) { _, new in new } })
                    let captureMetadata = recentResult?.metadata ?? [:]
                    let pathFields = [
                        "raw_back_path": captureMetadata["backVideoURL"] ?? "unavailable",
                        "raw_front_path": captureMetadata["frontVideoURL"] ?? "unavailable",
                        "corrected_back_path": captureMetadata["backHorizonVideoURL"] ?? "unavailable",
                        "corrected_front_path": captureMetadata["frontHorizonVideoURL"] ?? "unavailable",
                        "sync_manifest_path": captureMetadata["multicamSyncManifestPath"] ?? "unavailable",
                        "back_corrected_offset_seconds": captureMetadata["backHorizonStartOffsetSeconds"] ?? "unavailable",
                        "front_corrected_offset_seconds": captureMetadata["frontHorizonStartOffsetSeconds"] ?? "unavailable",
                        "horizon_output_errors": captureMetadata["horizonOutputErrors"].flatMap {
                            $0.isEmpty ? nil : $0
                        } ?? "none",
                        "asset_count": String(assets.count),
                        "expected_roles": roles.map(\.0).joined(separator: ","),
                        "minimum_initial_asset_count": String(initialAssetCount)
                    ]
                    add("multicam_horizon_photos_readback", recordingStart, fields: pathFields)
                    try probe.exportProcessDiagnostics(to: directory)
                    save("completed")
                    return
                }
                if recordingOnly, !horizonOnly,
                   ProcessInfo.processInfo.arguments.contains("-camera.video.frameRate") {
                    // Apply the explicit test format after launch defaults have
                    // resolved. The saved track remains the actual-format proof.
                    var requested = settings
                    requested.frameRate = UserDefaults.standard.double(forKey: "camera.video.frameRate")
                    if let raw = UserDefaults.standard.string(forKey: "camera.video.resolution"),
                       let resolution = CaptureVideoResolution(rawValue: raw) {
                        requested.videoResolution = resolution
                    }
                    applySettings(requested)
                    try await wait("explicit_test_format") {
                        ready() && self.settings.frameRate == requested.frameRate
                            && self.settings.videoResolution == requested.videoResolution
                    }
                }
                if LaunchArguments.has(.uiTestPerformanceStabilization) {
                    let arguments = ProcessInfo.processInfo.arguments
                    let physicalShake = LaunchArguments.contains(arguments, .uiTestPerformanceStabilizationPhysical)
                    let selectedChoice: VideoStabilizationChoice?
                    if let index = LaunchArguments.index(in: arguments, .uiTestStabilizationChoice) {
                        guard arguments.indices.contains(index + 1),
                              let choice = VideoStabilizationChoice(rawValue: arguments[index + 1]) else {
                            throw NSError(domain: "ACTION2701.invalidChoice", code: 1)
                        }
                        selectedChoice = choice
                    } else { selectedChoice = nil }
                    let pairStrengthIndex = LaunchArguments.index(in: arguments, .uiTestStabilizationPairStrength)
                    var pairStrength: ShakeStabilizationStrength?
                    var pairStart: TimeInterval?
                    if let index = pairStrengthIndex {
                        guard physicalShake, index + 1 < arguments.count,
                              let strength = ShakeStabilizationStrength(rawValue: arguments[index + 1]),
                              strength == .off || strength == .high,
                              let startIndex = LaunchArguments.index(in: arguments, .uiTestStabilizationPairStart),
                              startIndex + 1 < arguments.count,
                              let start = Double(arguments[startIndex + 1]), start.isFinite else {
                            throw NSError(domain: "STABPAIR01.invalidArguments", code: 1)
                        }
                        pairStrength = strength
                        pairStart = start
                    }
                    setMode(.video)
                    try await wait("stabilization_video") { ready() && self.settings.mode == .video }
                    var baseline = settings
                    baseline.horizonLockMode = .off
                    baseline.shakeStabilizationStrength = .off
                    baseline.videoStabilizationChoice = nil
                    baseline.stabilization = physicalShake ? .off : .auto
                    baseline.timeLapseIntervalSeconds = 0
                    baseline.videoResolution = .hd1080
                    baseline.frameRate = 30
                    if pairStrength != nil || selectedChoice != nil {
                        guard let wide = availableLenses.first(where: { $0.position == .back && $0.kind == .wide && !$0.isVirtualDevice }) else {
                            throw NSError(domain: "STABPAIR01.physicalWideUnavailable", code: 1)
                        }
                        baseline.lensID = wide.id
                        baseline.position = .back
                        baseline.zoomFactor = wide.minimumZoomFactor
                    }
                    applySettings(baseline)
                    try await wait("stabilization_baseline") { ready() && self.settings.horizonLockMode == .off }
                    for horizon in (physicalShake || selectedChoice != nil ? [false] : [false, true]) {
                        var mode = settings
                        mode.horizonLockMode = horizon ? .lock360 : .off
                        applySettings(mode)
                        try await wait("stabilization_horizon") {
                            ready() && self.horizonLockPreflightTask == nil
                                && self.settings.horizonLockMode.isEnabled == horizon
                        }
                        let strengths: [ShakeStabilizationStrength] = selectedChoice.map { _ in [.off] } ?? pairStrength.map { [$0] }
                            ?? (physicalShake ? [.off, .high] : ShakeStabilizationStrength.allCases)
                        for strength in strengths {
                            var requested = settings
                            requested.shakeStabilizationStrength = strength
                            requested.videoStabilizationChoice = selectedChoice
                            applySettings(requested)
                            try await wait("stabilization_strength") {
                                ready() && self.horizonLockPreflightTask == nil
                                    && self.settings.shakeStabilizationStrength == strength
                                    && (selectedChoice == nil || self.settings.videoStabilizationChoice == selectedChoice)
                            }
                            try await Task.sleep(for: .seconds(2))
                            var fields = await captureService.stabilizationProbeReadback()
                            fields["requested_strength"] = strength.rawValue
                            fields["requested_choice"] = selectedChoice?.rawValue ?? "legacy"
                            add("stabilization_preview", ProcessInfo.processInfo.systemUptime, fields: fields)
                            let countBefore = probe.savedCount
                            if let pairStart {
                                fields["scheduled_start_epoch"] = String(pairStart)
                                save("running", phase: "pair_ready_" + strength.rawValue)
                                try await wait("pair_ready_" + strength.rawValue, timeout: 180) {
                                    Date().timeIntervalSince1970 >= pairStart
                                }
                                guard Date().timeIntervalSince1970 - pairStart < 1,
                                      ready(), !isRecording else {
                                    throw NSError(domain: "STABPAIR01.startWindowMissed", code: 1)
                                }
                            } else if physicalShake {
                                publishDiagnosticsStatus("Shake test \(strength.rawValue): recording starts in 15 seconds.")
                                save("running", phase: "physical_prepare_" + strength.rawValue)
                                try await Task.sleep(for: .seconds(15))
                            }
                            capture()
                            try await wait("stabilization_recording") { self.isRecording }
                            let epoch = recordingEpoch
                            let observedStart = Date().timeIntervalSince1970
                            if let pairStart {
                                add("paired_recording_started", ProcessInfo.processInfo.systemUptime,
                                    fields: ["scheduled_start_epoch": String(pairStart),
                                             "recording_observed_epoch": String(observedStart),
                                             "requested_strength": strength.rawValue])
                            }
                            save("running", phase: "physical_recording_" + strength.rawValue)
                            try await Task.sleep(for: .seconds(pairStart != nil ? 60 : (physicalShake ? 15 : (selectedChoice != nil ? 10 : 3))))
                            guard isRecording, recordingEpoch == epoch else {
                                throw NSError(domain: "STAB270001.recordingEndedEarly", code: 1)
                            }
                            fields = await captureService.stabilizationProbeReadback()
                            fields["requested_strength"] = strength.rawValue
                            fields["requested_choice"] = selectedChoice?.rawValue ?? "legacy"
                            fields["physical_comparison"] = String(physicalShake)
                            if physicalShake || selectedChoice != nil {
                                // STBAUT1011: legacy strength probes now exercise the
                                // same unified Off/On behavior as the visible control.
                                // ACTMODE1024: the expectation comes from the ladder,
                                // not from a fixed [1, 6] — Action resolves to 5 and
                                // On to 3, and a requested rung that silently stays
                                // Off must still fail.
                                let enabled = selectedChoice.map { $0.unified != .off } ?? strength.isEnabled
                                let resolvedMode = fields["movie_resolved_mode"] ?? "unavailable"
                                let activeMode = fields["movie_active"] ?? "unavailable"
                                let ladder = selectedChoice == .action ? ["5", "3", "1"] : ["3", "1"]
                                if enabled, !ladder.contains(resolvedMode) {
                                    capture()
                                    throw NSError(domain: "STBAUT1011.unexpectedAutoMode", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: String(describing: fields)])
                                }
                                if !enabled, resolvedMode != "0" {
                                    capture()
                                    throw NSError(domain: "STBAUT1011.unexpectedAutoMode", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: String(describing: fields)])
                                }
                                let expectedActive = enabled ? resolvedMode : "0"
                                guard fields["movie_recording"] == "true", activeMode == expectedActive else {
                                    capture()
                                    throw NSError(domain: "STAB270001.unexpectedActiveStabilization", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: String(describing: fields)])
                                }
                            }
                            add("stabilization_recording", ProcessInfo.processInfo.systemUptime, fields: fields)
                            capture()
                            try await wait("stabilization_saved", timeout: 180) {
                                !self.isRecording && ready() && probe.savedCount > countBefore
                                    && self.captureReliabilityReadbackValue.contains("originalSavedToPhotos=true")
                            }
                            add("stabilization_saved", ProcessInfo.processInfo.systemUptime,
                                fields: ["requested_strength": strength.rawValue, "readback": captureReliabilityReadbackValue])
                        }
                    }
                    let assets = try await probe.exportSavedAssets(to: directory, expectsAudio: RecordingMicrophonePolicy.readbackRequiresAudio(
                        plan: recordingAudioPlan, modeExpectsAudio: settings.includeAudio))   // AUDIT1113 (C3)
                    guard assets.count >= (pairStrength != nil || selectedChoice != nil ? 1 : (physicalShake ? 2 : 8)) else { throw NSError(domain: "STAB270001.insufficientSavedAssets", code: 1) }
                    rows.append(contentsOf: assets.map { $0.merging(["metric": "saved_asset"]) { _, new in new } })
                    try probe.exportProcessDiagnostics(to: directory)
                    save("completed")
                    return
                }
                if !recordingOnly {
                    let modes = availableModes.filter { Self.isEnabledProductMode($0) && (modesOnly || $0 != .photo) }
                    guard !modes.isEmpty else { throw NSError(domain: "IP11OPT001.noModes", code: 1) }
                    let modePairs = modesOnly
                        ? CaptureModeBenchmarkPlan.directedPairs(modes: modes, repetitions: 3) : []
                    if modesOnly { plannedModeTransitions = modePairs.count }
                    for index in 0..<plannedModeTransitions {
                        if modesOnly {
                            let source = modePairs[index].source
                            setMode(source)
                            try await wait("source_\(source.rawValue)") { ready() && self.settings.mode == source }
                        }
                        let sourceMode = settings.mode
                        let requested = modesOnly ? modePairs[index].target
                            : (index.isMultiple(of: 2) ? modes[(index / 2) % modes.count] : .photo)
                        let target = requested == .dualCapture ? multiCameraLayout.engineMode : requested
                        let frameSnapshot = frameProgressSnapshot()
                        let start = ProcessInfo.processInfo.systemUptime
                        setMode(target)
                        try await wait("mode_\(target.rawValue)") { ready() && self.settings.mode == target }
                        let graphReadyAt = ProcessInfo.processInfo.systemUptime
                        guard settings.mode == target else {
                            throw NSError(domain: "IP11OPT001.modeFallback", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Requested \(target.rawValue), applied \(settings.mode.rawValue)"])
                        }
                        let drivers = try await frameDrivers(for: settings)
                        let baselines = try frameBaselines(for: drivers, from: frameSnapshot)
                        let inputReadback = await activeVideoInputReadback()
                        let activeLensID = inputReadback["actual_active_video_device_id"] ?? "unavailable"
                        let requestedLensID = settings.mode == .dualAspect
                            ? dualAspectPreviewConfiguration.lensConfiguration.verticalLensID : settings.lensID
                        var lensSubstitution = "none"
                        var lensMatches = settings.usesMultiCamSession || settings.mode == .multiPhoto
                            || requestedLensID == nil || activeLensID == requestedLensID
                        if !lensMatches, requestedLensID != nil, settings.mode == .portrait,
                           settings.zoomFactor < 1.95, isRearLiDARDepthDevice(activeLensID) {
                            // APRPOR1017B: portrait drives the physical aperture by swapping the
                            // input to the rear LiDAR depth camera, which is the same physical
                            // wide lens (identical field of view) — framing does not change. Record
                            // the substitution instead of failing it as a silent lens fallback.
                            lensMatches = true
                            lensSubstitution = "portrait_lidar_depth_camera"
                        }
                        if !modesOnly, !lensMatches, let selectedLensID = requestedLensID {
                            throw NSError(domain: "IP11OPT001.modeLensFallback", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Mode \(target.rawValue) requested lens \(selectedLensID), active input is \(activeLensID)"])
                        }
                        var fields = inputReadback.merging([
                            "iteration": String(index),
                            "target": target.rawValue,
                            "source": sourceMode.rawValue,
                            "resolved_mode": settings.mode.rawValue,
                            "measurement_boundary": "graph_ready",
                            "requested_lens_id": requestedLensID ?? "automatic",
                            "lens_matches": String(lensMatches),
                            "lens_substitution": lensSubstitution,
                            "thermal_state": String(ProcessInfo.processInfo.thermalState.rawValue),
                            "fresh_preview_route": drivers == nil
                                ? "unavailable_no_existing_sensor_sample_route"
                                : "existing_sensor_sample_route"
                        ]) { _, new in new }
                        fields.merge(previewPolicyFields()) { _, new in new }
                        add("mode_graph_ready", start, fields: fields,
                            elapsedMilliseconds: (graphReadyAt - start) * 1_000)
                        if let drivers {
                            let windowFields = try await waitForStablePreviewWindow(
                                drivers: drivers,
                                baselines: baselines,
                                startedAt: start,
                                graphReadyAt: graphReadyAt,
                                expectedFPS: capability.activeVideoFrameRate ?? settings.frameRate
                            )
                            fields.merge(windowFields) { _, new in new }
                            fields["iteration"] = String(index)
                            fields["target"] = target.rawValue
                            fields["actual_active_video_device_id"] = activeLensID
                            add("mode_stable_preview", start, fields: fields,
                                elapsedMilliseconds: Double(windowFields["fresh_preview_stable_window_ms"] ?? ""))
                        }
                    }
                    if modesOnly {
                        // MODBEN1002: exercise latest-request wins while the first
                        // hardware transition is still running, outside timed pairs.
                        let bursts: [[CameraMode]] = [
                            [.dualCapture, .photo, .dualAspect],
                            [.photo, .dualAspect, .video],
                            [.dualCapture, .video, .photo]
                        ]
                        for round in 0..<3 {
                            for requests in bursts where requests.allSatisfy({ modes.contains($0) }) {
                                let final = requests[2]
                                let start = ProcessInfo.processInfo.systemUptime
                                for request in requests { setMode(request) }
                                try await wait("burst_\(final.rawValue)") {
                                    ready() && self.settings.mode == final
                                }
                                let expectedLens = final == .dualAspect
                                    ? dualAspectPreviewConfiguration.lensConfiguration.verticalLensID : settings.lensID
                                let input = await activeVideoInputReadback()
                                let matches = expectedLens == nil
                                    || input["actual_active_video_device_id"] == expectedLens
                                add("mode_request_burst", start, fields: input.merging([
                                    "iteration": String(round), "target": final.rawValue,
                                    "resolved_mode": settings.mode.rawValue, "lens_matches": String(matches),
                                    "requests": requests.map(\.rawValue).joined(separator: ",")
                                ]) { _, new in new })
                            }
                        }
                        try probe.exportProcessDiagnostics(to: directory)
                        save("completed")
                        return
                    }
                    let lenses = availableLenses.filter { !$0.isVirtualDevice }
                    guard lenses.count >= 2 else { throw NSError(domain: "IP11OPT001.insufficientLenses", code: 1) }
                    let currentLensID = settings.lensID
                    let initialLensIndex = lenses.firstIndex(where: { $0.id == currentLensID }) ?? -1
                    for index in 0..<20 {
                        let lens = lenses[(initialLensIndex + index + 1) % lenses.count]
                        var updated = settings
                        updated.lensID = lens.id
                        updated.zoomFactor = lens.minimumZoomFactor
                        let frameSnapshot = frameProgressSnapshot()
                        let start = ProcessInfo.processInfo.systemUptime
                        applySettings(updated)
                        try await wait("lens") { ready() && self.settings.lensID == lens.id }
                        let graphReadyAt = ProcessInfo.processInfo.systemUptime
                        let drivers = try await frameDrivers(for: settings)
                        let baselines = try frameBaselines(for: drivers, from: frameSnapshot)
                        let inputReadback = await activeVideoInputReadback()
                        let activeLensID = settings.usesMultiCamSession
                            ? inputReadback["actual_back_camera_id"] ?? "unavailable"
                            : inputReadback["actual_active_video_device_id"] ?? "unavailable"
                        guard activeLensID == lens.id else {
                            throw NSError(domain: "IP11OPT001.lensFallback", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Requested lens \(lens.id), active input is \(activeLensID)"])
                        }
                        var fields = inputReadback.merging([
                            "iteration": String(index),
                            "lens": lens.kind.rawValue,
                            "requested_lens_id": lens.id,
                            "measurement_boundary": "graph_ready",
                            "fresh_preview_route": drivers == nil
                                ? "unavailable_no_existing_sensor_sample_route"
                                : "existing_sensor_sample_route"
                        ]) { _, new in new }
                        fields.merge(previewPolicyFields()) { _, new in new }
                        fields["actual_active_video_device_id"] = activeLensID
                        add("lens_graph_ready", start, fields: fields,
                            elapsedMilliseconds: (graphReadyAt - start) * 1_000)
                        if let drivers {
                            let windowFields = try await waitForStablePreviewWindow(
                                drivers: drivers,
                                baselines: baselines,
                                startedAt: start,
                                graphReadyAt: graphReadyAt,
                                expectedFPS: capability.activeVideoFrameRate ?? settings.frameRate
                            )
                            fields.merge(windowFields) { _, new in new }
                            fields["iteration"] = String(index)
                            fields["lens"] = lens.kind.rawValue
                            fields["requested_lens_id"] = lens.id
                            fields["actual_active_video_device_id"] = activeLensID
                            add("lens_stable_preview", start, fields: fields,
                                elapsedMilliseconds: Double(windowFields["fresh_preview_stable_window_ms"] ?? ""))
                        }
                    }
                    for horizon in [false, true] {
                        setMode(.video)
                        try await wait("video") { ready() && self.settings.mode == .video }
                        var updated = settings
                        // ACTMODE1024: Action stabilization refuses Horizon Lock by design
                        // (`VideoCombinationFormatPolicy.actionHorizonLockStatus`), and the choice
                        // is persisted on the device. A unit left on Action therefore made the
                        // wait below time out with "horizon: no app error" and no diagnostic,
                        // because `applySettings` returns before recording anything. Normalise the
                        // choice for this measurement and report it in the row.
                        if updated.videoStabilizationChoice == .action {
                            updated.videoStabilizationChoice = .auto
                        }
                        updated.horizonLockMode = horizon ? .lock360 : .off
                        applySettings(updated)
                        try await wait("horizon") { ready() && self.settings.horizonLockMode.isEnabled == horizon }
                        let before = CameraPerformanceProbe.environment()
                        let start = ProcessInfo.processInfo.systemUptime
                        probe.beginFrames(expectedFPS: self.capability.activeVideoFrameRate)
                        try await Task.sleep(for: .seconds(60))
                        var fields = probe.endFrames(expectedFPS: self.capability.activeVideoFrameRate)
                        let after = CameraPerformanceProbe.environment()
                        fields["cpu_seconds"] = String((Double(after["cpu_seconds"]!) ?? 0) - (Double(before["cpu_seconds"]!) ?? 0))
                        fields["peak_rss_bytes"] = after["peak_rss_bytes"]
                        fields["horizon"] = String(horizon)
                        fields["stabilization_choice"] = updated.videoStabilizationChoice?.rawValue ?? "nil"
                        add("preview_60s", start, fields: fields)
                    }
                    setMode(.photo)
                    try await wait("photo") { ready() && self.settings.mode == .photo }
                    // PHSAVE1025V: the lens sweep above leaves an arbitrary lens applied and the
                    // photo section inherited it — all 10 captures ran on the ultra-wide on the
                    // 18 Pro Max, so shutter→library numbers were not comparable across runs or
                    // devices. Pin the back wide at 1x before sampling.
                    var photoLensKind = "inherited"
                    if let wide = availableLenses.first(where: {
                        $0.position == .back && $0.kind == .wide && !$0.isVirtualDevice
                    }) {
                        var pinned = settings
                        pinned.lensID = wide.id
                        pinned.zoomFactor = wide.minimumZoomFactor
                        applySettings(pinned)
                        try await wait("photo_lens") { ready() && self.settings.lensID == wide.id }
                        photoLensKind = wide.kind.rawValue
                    }
                    for index in 0..<10 {
                        let oldCount = probe.savedCount
                        let start = ProcessInfo.processInfo.systemUptime
                        capture()
                        try await wait("photo_saved", timeout: 180) { ready() && probe.savedCount > oldCount && self.captureReliabilityReadbackValue.contains("savedToPhotos=true") }
                        add("photo_to_library", start, fields: [
                            "iteration": String(index),
                            "lens": photoLensKind
                        ])
                    }
                }
                setMode(.video)
                try await wait("video") { ready() && self.settings.mode == .video }
                for index in 0..<(recordingOnly ? 1 : 5) {
                    var updated = settings
                    updated.horizonLockMode = horizonOnly || !index.isMultiple(of: 2) ? .lock360 : .off
                    // SAVEHW1101: `-ShotGuideUITestVideoFormat 3840x2160@30[@hdr][@stab][@wide][@square]` picks the take's format; a
                    // stored time-lapse interval would otherwise turn the take into a time-lapse. The owner's
                    // settings come back after the take.
                    let ownerSettings = settings
                    let ownerLUT = selectedLUTIdentifier
                    if let format = LaunchArguments.value(after: .uiTestVideoFormat)?.split(separator: "@"),
                       format.count >= 2, let resolution = CaptureVideoResolution(rawValue: String(format[0])),
                       let rate = Double(format[1]) {
                        updated.videoResolution = resolution
                        updated.frameRate = rate
                        updated.timeLapseIntervalSeconds = 0
                        updated.hdrEnabled = format.dropFirst(2).contains("hdr")
                        if format.dropFirst(2).contains("stab") { updated.videoStabilizationChoice = .auto }
                        if format.dropFirst(2).contains("wide") { updated.aspectRatio = .sixteenByNine }
                        if format.dropFirst(2).contains("square") { updated.aspectRatio = .oneByOne }
                    }
                    applySettings(updated)
                    defer {
                        if LaunchArguments.has(.uiTestVideoFormat) || LaunchArguments.has(.uiTestVideoLUT) {
                            selectEditingLUT(ownerLUT)
                            var restored = settings
                            restored.videoResolution = ownerSettings.videoResolution
                            restored.frameRate = ownerSettings.frameRate
                            restored.timeLapseIntervalSeconds = ownerSettings.timeLapseIntervalSeconds
                            restored.hdrEnabled = ownerSettings.hdrEnabled
                            restored.videoStabilizationChoice = ownerSettings.videoStabilizationChoice
                            restored.aspectRatio = ownerSettings.aspectRatio
                            applySettings(restored)
                        }
                    }
                    try await wait("recording_ready") { ready() && self.settings.horizonLockMode == updated.horizonLockMode }
                    // SAVEHW1101: `-ShotGuideUITestVideoLUT <id|identity>` picks the take's look.
                    if let requested = LaunchArguments.value(after: .uiTestVideoLUT) {
                        let look = requested.hasPrefix("shotguide-") || requested == "identity" ? requested : "shotguide-" + requested
                        selectEditingLUT(look)
                        try await Task.sleep(for: .milliseconds(600))
                        try await wait("recording_lut_ready") { ready() }
                    }
                    let physicalRotation = LaunchArguments.has(.uiTestPerformancePhysicalRotation)
                    if physicalRotation {
                        publishDiagnosticsStatus("Rotation test: hold upright. Recording starts in 10 seconds.")
                        try await Task.sleep(for: .seconds(10))
                    }
                    let oldCount = probe.savedCount
                    let start = ProcessInfo.processInfo.systemUptime
                    capture()
                    try await wait("recording_started") { self.isRecording }
                    let measuredRecordingEpoch = recordingEpoch
                    add("record_start", start, fields: ["iteration": String(index)])
                    if LaunchArguments.has(.uiTestPerformanceRuntimeReset) {
                        try await Task.sleep(for: .seconds(2))
                        let interruptedSession = previewSession
                        let interruptedSettings = settings
                        let resetStart = ProcessInfo.processInfo.systemUptime
                        NotificationCenter.default.post(name: AVCaptureSession.runtimeErrorNotification,
                            object: interruptedSession, userInfo: [AVCaptureSessionErrorKey:
                                NSError(domain: AVFoundationErrorDomain, code: AVError.mediaServicesWereReset.rawValue)])
                        try await wait("runtime_reset_recovered", timeout: 60) {
                            !self.isRecording && ready() && self.previewSession !== interruptedSession
                                && probe.savedCount > oldCount
                        }
                        guard settings.mode == interruptedSettings.mode,
                              settings.videoResolution == interruptedSettings.videoResolution,
                              settings.frameRate == interruptedSettings.frameRate,
                              settings.horizonLockMode == interruptedSettings.horizonLockMode else {
                            throw NSError(domain: "RECOV27002.changedSettings", code: 1)
                        }
                        add("runtime_reset_recovered", resetStart, fields: ["fresh_session": "true",
                            "recording": String(isRecording), "settings_preserved": "true"])
                        break
                    }
                    let takeSeconds = LaunchArguments.value(after: .uiTestVideoSeconds).flatMap(Int.init)
                    try await Task.sleep(for: .seconds(takeSeconds ?? (physicalRotation ? 30 : 10)))
                    guard isRecording, recordingEpoch == measuredRecordingEpoch else {
                        throw NSError(domain: "IP11OPT001.recordingEndedEarly", code: 1)
                    }
                    let stop = ProcessInfo.processInfo.systemUptime
                    capture()
                    guard settings.outputStoragePolicy == .originalAndProcessed else {
                        throw NSError(domain: "IP11OPT001.originalSaveUnavailable", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "Original Photos latency requires originalAndProcessed storage policy; applied \(settings.outputStoragePolicy.rawValue)."])
                    }
                    try await wait("video_originals_saved", timeout: 180) {
                        guard !self.isRecording, ready(),
                              let jobID = self.recentResult?.metadata["processingJobID"] else { return false }
                        // SAVEHW1101: a post-graded LUT take publishes no original, only its graded file.
                        return probe.hasCompletedOriginalVideoJob(jobID)
                            || (LaunchArguments.has(.uiTestVideoLUT) && probe.hasCompletedVideoJob(jobID))
                    }
                    guard let originalJobID = recentResult?.metadata["processingJobID"] else {
                        throw NSError(domain: "IP11OPT001.missingOriginalJobID", code: 1)
                    }
                    let originalIdentifiers = probe.originalVideoIdentifiers(for: originalJobID)
                    guard !originalIdentifiers.isEmpty || LaunchArguments.has(.uiTestVideoLUT) else {
                        throw NSError(domain: "IP11OPT001.missingOriginalAssetIDs", code: 1)
                    }
                    add("record_stop_to_originals_saved", stop, fields: [
                        "iteration": String(index),
                        "stage": "originals_saved_before_priority_processing",
                        "storage_policy": settings.outputStoragePolicy.rawValue,
                        "processing_job_id": originalJobID,
                        "original_asset_ids": originalIdentifiers.joined(separator: ","),
                        "readback": captureReliabilityReadbackValue,
                        // SAVEHW1101: how the take was graded and how its writer kept up.
                        "take_metadata": (recentResult?.metadata ?? [:])
                            .filter { $0.key.hasPrefix("lut") || $0.key.lowercased().contains("pacing")
                                || $0.key.lowercased().contains("frame") || $0.key == "videoCaptureTransport" }
                            .sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
                    ])
                    if LaunchArguments.has(.uiTestPerformanceWaitForProcessing),
                       let jobID = self.recentResult?.metadata["processingJobID"] {
                        try await wait("video_processed", timeout: 180) { probe.hasCompletedVideoJob(jobID) }
                        add("record_stop_to_priority_processed_library", stop, fields: [
                            "iteration": String(index),
                            "stage": "priority_processed_assets_saved",
                            "processing_job_id": jobID
                        ])
                    }
                }
                let assets = try await probe.exportSavedAssets(to: directory,
                    expectsAudio: !(recordingOnly && self.settings.timeLapseIntervalSeconds > 0))
                guard assets.count >= (recordingOnly ? 1 : 15) else { throw NSError(domain: "IP11OPT001.insufficientSavedAssets", code: 1) }
                rows.append(contentsOf: assets.map { $0.merging(["metric": "saved_asset"]) { _, new in new } })
                save("completed")
            } catch {
                save("failed", error: String(describing: error))
                try? probe.exportProcessDiagnostics(to: directory)
            }
        }
    }
}

/// Test-only CoreMotion sampling; samples never feed capture or preview behavior.
final class ActionHighMotionSampleCapture: @unchecked Sendable {
    struct Sample: Codable, Sendable {
        let callbackUptime: Double
        let coreMotionTimestamp: Double
        let rotationRate: [Double]
        let userAcceleration: [Double]
        let attitude: [Double]
    }

    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let value = OperationQueue()
        value.name = "ShotGuide.ACTION2701.motion"
        value.maxConcurrentOperationCount = 1
        value.qualityOfService = .userInitiated
        return value
    }()
    private let lock = NSLock()
    private var samples: [Sample] = []
    private var callbackError: String?
    private let capacity = 6_500

    func start() throws {
        guard manager.isDeviceMotionAvailable else {
            throw NSError(domain: "ACTION2701.motionUnavailable", code: 1)
        }
        manager.deviceMotionUpdateInterval = 0.01
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, error in
            guard let self else { return }
            if let error {
                self.lock.lock()
                if self.callbackError == nil { self.callbackError = String(describing: error) }
                self.lock.unlock()
                return
            }
            guard let motion else { return }
            let rate = motion.rotationRate
            let acceleration = motion.userAcceleration
            let attitude = motion.attitude
            let sample = Sample(
                callbackUptime: ProcessInfo.processInfo.systemUptime,
                coreMotionTimestamp: motion.timestamp,
                rotationRate: [rate.x, rate.y, rate.z],
                userAcceleration: [acceleration.x, acceleration.y, acceleration.z],
                attitude: [attitude.roll, attitude.pitch, attitude.yaw]
            )
            self.lock.lock()
            if self.samples.count < self.capacity { self.samples.append(sample) }
            self.lock.unlock()
        }
    }

    func stop() -> (samples: [Sample], error: String?) {
        manager.stopDeviceMotionUpdates()
        lock.lock()
        defer { lock.unlock() }
        return (samples, callbackError)
    }
}

extension CameraCaptureController {
    /// Runs one arm of the four-run matched Action/High physical comparison.
    /// CameraPerformanceProbe dispatches this only for an explicit UI-test arm.
    @MainActor
    func runActionHighMotionComparisonProbe() async {
        let arguments = ProcessInfo.processInfo.arguments
        guard let armIndex = LaunchArguments.index(in: arguments, .uiTestActionHighMatchedArm),
              arguments.indices.contains(armIndex + 1) else { return }
        let arm = arguments[armIndex + 1]
        guard ["high1", "action1", "action2", "high2"].contains(arm) else {
            performanceReadbackValue = "state=failed;error=invalid_matched_arm_\(arm)"
            return
        }
        let choice: VideoStabilizationChoice = arm.hasPrefix("action") ? .action : .high
        let expectedMode = choice == .action ? "5" : "3"
        let runID = UUID().uuidString
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ACTION2701/Matched/\(arm)-\(runID)", isDirectory: true)
        let probe = CameraPerformanceProbe.shared
        var rows: [[String: String]] = []
        var report: [String: Any] = [
            "request_id": "ACTION2701-MATCHED",
            "run_id": runID,
            "arm": arm,
            "choice": choice.rawValue,
            "expected_mode": expectedMode,
            "artifact_directory": directory.path,
            "status": "running",
            "measurements": rows,
            "environment": CameraPerformanceProbe.environment()
        ]

        func publish(_ status: String, error: String? = nil, phase: String? = nil) {
            report["status"] = status
            report["phase"] = phase ?? rows.last?["metric"] ?? "starting"
            report["measurements"] = rows
            report["settings"] = String(describing: settings)
            report["capture_state"] = [
                "busy": isBusy,
                "recording": isRecording,
                "transitioning": isModeTransitioning,
                "active_session": hasActiveCaptureSession
            ]
            report["saved_asset_count"] = probe.savedCount
            report["capture_readback"] = captureReliabilityReadbackValue
            if let error { report["error"] = error }
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: directory.appendingPathComponent("measurements.json"), options: .atomic)
                performanceReadbackValue = "state=\(status);run=\(runID)\(runTokenField);report=" + (String(data: data, encoding: .utf8) ?? "{}")
            }
        }

        @MainActor func wait(
            _ name: String,
            timeout: TimeInterval = 90,
            until predicate: @MainActor () -> Bool
        ) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + timeout
            var nextStatus = ProcessInfo.processInfo.systemUptime + 5
            while !predicate() {
                try Task.checkCancellation()
                let now = ProcessInfo.processInfo.systemUptime
                if now >= nextStatus {
                    publish("running", phase: name)
                    nextStatus = now + 5
                }
                guard now < deadline else {
                    throw NSError(domain: "ACTION2701.timeout.\(name)", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for \(name); lastError=\(lastError ?? "none")"])
                }
                try await Task.sleep(for: .milliseconds(50))
            }
        }

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            performanceReadbackValue = "state=running;run=\(runID)\(runTokenField)"
            try await wait("initial_ready", timeout: 60) {
                accessState == .ready && !isBusy && !isModeTransitioning && hasActiveCaptureSession
            }
            if settings.mode != .video {
                setMode(.video)
                try await wait("video_mode") {
                    accessState == .ready && !isBusy && !isModeTransitioning && settings.mode == .video
                }
            }
            guard let wide = availableLenses.first(where: {
                $0.position == .back && $0.kind == .wide && !$0.isVirtualDevice
            }) else {
                throw NSError(domain: "ACTION2701.physicalWideUnavailable", code: 1)
            }

            var baseline = settings
            baseline.mode = .video
            baseline.position = .back
            baseline.lensID = wide.id
            baseline.zoomFactor = wide.minimumZoomFactor
            baseline.horizonLockMode = .off
            baseline.timeLapseIntervalSeconds = 0
            baseline.hdrEnabled = false
            baseline.videoCodec = .hevc
            baseline.videoCaptureFraming = .automatic
            baseline.shakeStabilizationStrength = .off
            baseline.videoStabilizationChoice = nil
            baseline.stabilization = .off
            applySettings(baseline)
            try await wait("common_baseline") {
                accessState == .ready && !isBusy && !isModeTransitioning
                    && settings.mode == .video && settings.position == .back
                    && settings.lensID == wide.id && !settings.horizonLockMode.isEnabled
            }

            var highSettings = baseline
            highSettings.videoStabilizationChoice = .high
            var actionSettings = baseline
            actionSettings.videoStabilizationChoice = .action
            let highOptions = VideoCombinationFormatPolicy.options(settings: highSettings, capability: capability)
            let actionOptions = VideoCombinationFormatPolicy.options(settings: actionSettings, capability: capability)
            let actionKeys = Set(actionOptions.map { "\($0.width)x\($0.height)@\($0.frameRate)" })
            guard let commonOption = highOptions.first(where: {
                actionKeys.contains("\($0.width)x\($0.height)@\($0.frameRate)")
            }) else {
                throw NSError(domain: "ACTION2701.noCommonModeFormat", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "High and Action have no common supported format/FPS on the physical wide camera."])
            }
            let formatFields = [
                "common_physical_lens_id": wide.id,
                "common_requested_width": String(commonOption.width),
                "common_requested_height": String(commonOption.height),
                "common_requested_fps": String(commonOption.frameRate),
                "format_selection_policy": "highest_common_resolution_then_fps"
            ]

            var requested = settings
            requested.shakeStabilizationStrength = .off
            requested.videoStabilizationChoice = choice
            applySettings(requested)
            try await wait("choice_applied") {
                accessState == .ready && !isBusy && !isModeTransitioning
                    && settings.effectiveVideoStabilizationChoice == choice
            }

            // Pin the intersection after choice-driven max selection. A
            // resolution/FPS-only change does not run the max selector again.
            requested = settings
            requested.videoResolution = commonOption.resolution
            requested.frameRate = commonOption.frameRate
            applySettings(requested)
            try await wait("common_format_pinned") {
                accessState == .ready && !isBusy && !isModeTransitioning
                    && settings.videoResolution == commonOption.resolution
                    && abs(settings.frameRate - commonOption.frameRate) < 0.01
            }
            var previewReadback = await captureService.stabilizationProbeReadback()
            previewReadback.merge(formatFields) { _, new in new }
            previewReadback["requested_choice"] = choice.rawValue
            previewReadback["requested_strength"] = "off"
            rows.append(["metric": "matched_preview_readback"].merging(previewReadback) { _, new in new })
            publish("running", phase: "matched_preview_readback")
            // ACTMODE1024: say why the arm cannot run instead of reporting a
            // generic format/mode mismatch after a 60 s take.
            if previewReadback["movie_candidate_support"]?.contains("\(expectedMode)=false") == true {
                throw NSError(domain: "ACTION2701.actionRungUnsupported", code: 1,
                              userInfo: [NSLocalizedDescriptionKey:
                                "Mode \(expectedMode) is unsupported on this format: "
                                    + (previewReadback["movie_candidate_support"] ?? "unavailable")])
            }

            publishDiagnosticsStatus("Matched \(choice.rawValue.uppercased()): repeat the same handheld path from 00:10 to 00:40. Recording starts in 15 seconds and lasts 60 seconds.")
            try await Task.sleep(for: .seconds(15))
            let oldAssetCount = probe.savedCount
            let motion = ActionHighMotionSampleCapture()
            try motion.start()
            defer { _ = motion.stop() }
            let captureRequestUptime = ProcessInfo.processInfo.systemUptime
            capture()
            try await wait("recording_started", timeout: 45) { isRecording }
            let activeRecordingEpoch = recordingEpoch
            let recordingStartUptime = ProcessInfo.processInfo.systemUptime
            let recordingStartThermalState = ProcessInfo.processInfo.thermalState.rawValue
            let readbackDeadline = ProcessInfo.processInfo.systemUptime + 2
            var startFields = await captureService.stabilizationProbeReadback()
            while ProcessInfo.processInfo.systemUptime < readbackDeadline,
                  startFields["movie_recording"] != "true"
                    || startFields["movie_supported"] != "true"
                    || startFields["movie_preferred"] != expectedMode
                    || startFields["movie_active"] != expectedMode
                    || startFields["device_format"] != "\(commonOption.width)x\(commonOption.height)"
                    || Double(startFields["device_fps"] ?? "").map({ abs($0 - commonOption.frameRate) < 0.5 }) != true {
                try await Task.sleep(for: .milliseconds(100))
                startFields = await captureService.stabilizationProbeReadback()
            }
            var startRow = formatFields
            startRow.merge(startFields) { _, new in new }
            startRow["metric"] = "matched_recording_start"
            startRow["choice"] = choice.rawValue
            startRow["recording_epoch"] = String(activeRecordingEpoch)
            startRow["capture_request_uptime"] = String(captureRequestUptime)
            startRow["recording_start_observed_uptime"] = String(recordingStartUptime)
            startRow["recording_start_thermal_state"] = String(recordingStartThermalState)
            startRow["requested_active_mode"] = expectedMode
            let actualFPS = Double(startFields["device_fps"] ?? "")
            guard startFields["movie_recording"] == "true",
                  startFields["movie_supported"] == "true",
                  startFields["movie_preferred"] == expectedMode,
                  startFields["movie_active"] == expectedMode,
                  startFields["device_format"] == "\(commonOption.width)x\(commonOption.height)",
                  actualFPS.map({ abs($0 - commonOption.frameRate) < 0.5 }) == true else {
                capture()
                _ = motion.stop()
                throw NSError(domain: "ACTION2701.actualFormatOrModeMismatch", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Matched output readback mismatch: \(startRow)"])
            }
            rows.append(startRow)
            publish("running", phase: "matched_recording_started")
            try await Task.sleep(for: .seconds(60))
            guard isRecording, recordingEpoch == activeRecordingEpoch else {
                _ = motion.stop()
                throw NSError(domain: "ACTION2701.recordingEndedEarly", code: 1)
            }
            let stopRequestUptime = ProcessInfo.processInfo.systemUptime
            capture()
            try await wait("recording_stopped", timeout: 60) { !isRecording }
            let recordingStopObservedUptime = ProcessInfo.processInfo.systemUptime
            let recordingStopThermalState = ProcessInfo.processInfo.thermalState.rawValue
            let motionResult = motion.stop()
            let motionURL = directory.appendingPathComponent("motion-samples.json")
            try JSONEncoder().encode(motionResult.samples).write(to: motionURL, options: .atomic)
            try await wait("originals_saved", timeout: 90) {
                probe.savedCount > oldAssetCount
                    && captureReliabilityReadbackValue.contains("originalSavedToPhotos=true")
            }
            rows.append([
                "metric": "matched_photo_save",
                "saved_count": String(probe.savedCount),
                "stop_to_original_saved_seconds": String(ProcessInfo.processInfo.systemUptime - recordingStopObservedUptime)
            ])
            guard motionResult.error == nil else {
                throw NSError(domain: "ACTION2701.motionSamplingFailed", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: motionResult.error ?? "Motion sampling failed."])
            }
            let motionStart = recordingStartUptime + 10
            let motionEnd = recordingStartUptime + 40
            let window = motionResult.samples.filter {
                $0.callbackUptime >= motionStart && $0.callbackUptime <= motionEnd
            }
            guard window.count >= 1_000 else {
                throw NSError(domain: "ACTION2701.insufficientMotionSamples", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Only \(window.count) CoreMotion samples cover the 00:10–00:40 movement window."])
            }
            let angularMagnitudes = window.map {
                sqrt($0.rotationRate.reduce(0) { $0 + $1 * $1 })
            }
            let accelerationMagnitudes = window.map {
                sqrt($0.userAcceleration.reduce(0) { $0 + $1 * $1 })
            }
            let angularRMS = sqrt(angularMagnitudes.reduce(0) { $0 + $1 * $1 } / Double(angularMagnitudes.count))
            let accelerationRMS = sqrt(accelerationMagnitudes.reduce(0) { $0 + $1 * $1 } / Double(accelerationMagnitudes.count))
            var angularIntegral = 0.0
            for index in 1..<window.count {
                let dt = window[index].callbackUptime - window[index - 1].callbackUptime
                if dt.isFinite, dt > 0, dt < 0.1 {
                    angularIntegral += (angularMagnitudes[index] + angularMagnitudes[index - 1]) * 0.5 * dt
                }
            }
            rows.append([
                "metric": "matched_motion_window",
                "window_start_uptime": String(motionStart),
                "window_end_uptime": String(motionEnd),
                "sample_count": String(window.count),
                "sample_file": motionURL.lastPathComponent,
                "gyro_angular_rate_rms_rad_per_sec": String(angularRMS),
                "gyro_angular_path_rad": String(angularIntegral),
                "user_acceleration_rms_g": String(accelerationRMS),
                "recording_start_observed_uptime": String(recordingStartUptime),
                "stop_request_uptime": String(stopRequestUptime),
                "recording_stop_observed_uptime": String(recordingStopObservedUptime),
                "recording_start_thermal_state": String(recordingStartThermalState),
                "recording_stop_thermal_state": String(recordingStopThermalState),
                "core_motion_to_uptime_offset_start_s": window.first.map {
                    String($0.callbackUptime - $0.coreMotionTimestamp)
                } ?? "unavailable",
                "core_motion_to_uptime_offset_end_s": window.last.map {
                    String($0.callbackUptime - $0.coreMotionTimestamp)
                } ?? "unavailable",
                "format_fov_degrees": startFields["device_format_fov_degrees"] ?? "unavailable",
                "format_fov_source": startFields["device_format_fov_source"] ?? "unavailable",
                "effective_action_crop_fov_readback": "unavailable_from_AVFoundation"
            ])
            var recordingReadback = await captureService.stabilizationProbeReadback()
            recordingReadback.merge(formatFields) { _, new in new }
            recordingReadback["requested_choice"] = choice.rawValue
            recordingReadback["requested_strength"] = "off"
            recordingReadback["requested_active_mode"] = expectedMode
            recordingReadback["recording_start_thermal_state"] = String(recordingStartThermalState)
            recordingReadback["recording_stop_thermal_state"] = String(recordingStopThermalState)
            rows.append(["metric": "matched_recording_end"].merging(recordingReadback) { _, new in new })
            guard recordingStopThermalState == recordingStartThermalState else {
                throw NSError(domain: "ACTION2701.thermalStateChanged", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Thermal state changed during recording (\(recordingStartThermalState) to \(recordingStopThermalState)); cool and rerun this arm."])
            }
            let assets = try await probe.exportSavedAssets(to: directory, expectsAudio: true)
            guard let asset = assets.first(where: { $0["source"] == "PhotoKit_original_resource" }),
                  (Double(asset["duration"] ?? "") ?? 0) >= 59,
                  asset["pts_regressions"] == "0",
                  asset["decoded_frames"] == asset["nonblack_frames_sampled_luma"],
                  (Int(asset["audio_samples"] ?? "0") ?? 0) > 0 else {
                throw NSError(domain: "ACTION2701.invalidPhotoKitOriginal", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "PhotoKit readback did not contain a valid 60-second original: \(assets)"])
            }
            rows.append(["metric": "saved_asset", "arm": arm].merging(asset) { _, new in new })
            try probe.exportProcessDiagnostics(to: directory)
            publish("completed", phase: "matched_photos_readback")
        } catch {
            if isRecording { capture() }
            publish("failed", error: String(describing: error), phase: "matched_failure")
            try? probe.exportProcessDiagnostics(to: directory)
        }
    }

    /// LUTSHOT1101 (device check, colour-checker tuning): Photo mode, back wide camera; for each look
    /// in `-ShotGuideUITestLUTShots <id,id,…|all>` select it, shoot one still, wait until Photos has
    /// the saved result, then copy every saved file to `Documents/LUTSHOT1101/<run>/` with a
    /// `shots.json` index (look, file, size). Stamp/face/sensor follow the current settings.
    func runLUTShotProbe() async {
        let probe = CameraPerformanceProbe.shared
        let runID = UUID().uuidString
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LUTSHOT1101/\(runID)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var rows: [[String: String]] = []
        func save(_ status: String, error: String? = nil) {
            let body: [String: Any] = ["status": status, "error": error ?? "none", "rows": rows,
                                       "environment": CameraPerformanceProbe.environment()]
            if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: directory.appendingPathComponent("shots.json"), options: .atomic)
            }
            performanceReadbackValue = "state=\(status);request=LUTSHOT1101;run=\(runID);shots=\(rows.count)"
        }
        func ready() -> Bool { accessState == .ready && !isBusy && !isModeTransitioning && hasActiveCaptureSession }
        func wait(_ label: String, timeout: Double = 60, until predicate: () -> Bool) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + timeout
            while !predicate() {
                guard ProcessInfo.processInfo.systemUptime < deadline else {
                    throw NSError(domain: "LUTSHOT1101.timeout", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
                }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        do {
            save("running")
            try await wait("library", timeout: 30) { !availableLUTs.isEmpty }
            setMode(.photo)
            try await wait("photo") { ready() && settings.mode == .photo }
            if let wide = availableLenses.first(where: { $0.position == .back && $0.kind == .wide && !$0.isVirtualDevice }) {
                var pinned = settings
                pinned.lensID = wide.id
                pinned.zoomFactor = wide.minimumZoomFactor
                applySettings(pinned)
                try await wait("lens") { ready() && settings.lensID == wide.id }
            }
            // SHUTFREE1101: N photos in a row, each as soon as the shutter is free, then wait for all saves.
            if let burst = LaunchArguments.value(after: .uiTestShutterBurst).flatMap(Int.init), burst > 0 {
                selectEditingLUT("identity")
                try await Task.sleep(for: .milliseconds(600))
                try await wait("ready_burst") { ready() }
                let before = probe.savedIdentifiers
                let start = ProcessInfo.processInfo.systemUptime
                var frees: [String] = []
                for _ in 0..<burst {
                    try await wait("burst_free") { ready() }
                    let shot = ProcessInfo.processInfo.systemUptime
                    capturePhoto()
                    try await wait("burst_shutter") { !isBusy }
                    frees.append(String(Int((ProcessInfo.processInfo.systemUptime - shot) * 1000)))
                }
                let pressed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                try await wait("burst_saved", timeout: 240) { probe.savedCount >= before.count + burst }
                try await Task.sleep(for: .seconds(2))
                let burstDirectory = directory.appendingPathComponent("burst", isDirectory: true)
                try FileManager.default.createDirectory(at: burstDirectory, withIntermediateDirectories: true)
                _ = try await probe.exportSavedAssets(to: burstDirectory, expectsAudio: false,
                                                      identifiers: Array(probe.savedIdentifiers.subtracting(before)))
                rows.append(["look": "burst", "shots": String(burst), "shutter_free_ms": frees.joined(separator: ","),
                             "all_pressed_ms": String(pressed),
                             "all_saved_ms": String(Int((ProcessInfo.processInfo.systemUptime - start) * 1000)),
                             "saved": String(probe.savedCount - before.count)])
                save("running")
                // SAVEHW1101: a deferred proxy is replaced by Apple's final render later; check that one too.
                try await Task.sleep(for: .seconds(60))
                let lateDirectory = directory.appendingPathComponent("burst-late", isDirectory: true)
                try FileManager.default.createDirectory(at: lateDirectory, withIntermediateDirectories: true)
                _ = try await probe.exportSavedAssets(to: lateDirectory, expectsAudio: false,
                                                      identifiers: Array(probe.savedIdentifiers.subtracting(before)))
                save("completed")
                return
            }
            let requested = LaunchArguments.value(after: .uiTestLUTShots) ?? "all"
            let looks = requested == "all"
                ? availableLUTs.map(\.id)
                : requested.split(separator: ",").map { $0.hasPrefix("shotguide-") || $0 == "identity" ? String($0) : "shotguide-" + $0 }
            for look in looks where availableLUTs.contains(where: { $0.id == look }) {
                selectEditingLUT(look)
                try await Task.sleep(for: .milliseconds(600))
                try await wait("ready_\(look)") { ready() }
                let before = probe.savedIdentifiers
                let start = ProcessInfo.processInfo.systemUptime
                capturePhoto()
                // STAMPBG1101: how long the shutter is held (the stamp must not add to this).
                try await wait("shutter_\(look)") { !isBusy }
                let shutterFree = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                try await wait("saved_\(look)", timeout: 180) { ready() && probe.savedCount > before.count }
                // A look's still is processed after the shutter; give Photos a moment for the final file.
                try await Task.sleep(for: .seconds(2))
                let shotDirectory = directory.appendingPathComponent(look, isDirectory: true)
                try FileManager.default.createDirectory(at: shotDirectory, withIntermediateDirectories: true)
                let fresh = Array(probe.savedIdentifiers.subtracting(before))
                let assets = try await probe.exportSavedAssets(to: shotDirectory, expectsAudio: false, identifiers: fresh)
                rows.append(["look": look, "files": assets.compactMap { $0["file"] }.joined(separator: ","),
                             "original_filenames": assets.compactMap { $0["original_filename"] }.joined(separator: ","),
                             "shutter_free_ms": String(shutterFree),
                             "shutter_to_library_ms": String(Int((ProcessInfo.processInfo.systemUptime - start) * 1000))])
                save("running")
            }
            save("completed")
        } catch {
            save("failed", error: String(describing: error))
        }
    }
}


// TORCHPROBE1108: hops between modes with the light on and logs every change of the LED state, so the
// blink can be read from `torch_probe_state` / `torch_call` by `log_host_seconds` without a person.
extension CameraCaptureController {
    private func startTorchStatePoller() -> Task<Void, Never> {
        Task.detached(priority: .userInitiated) {
            let devices = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInWideAngleCamera, .builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera],
                mediaType: .video, position: .back
            ).devices.filter(\.hasTorch)
            var last: [String: String] = [:]
            while !Task.isCancelled {
                for device in devices {
                    let state = "\(device.torchMode.rawValue)/\(device.isTorchActive)/\(String(format: "%.2f", device.torchLevel))"
                    if last[device.deviceType.rawValue] != state {
                        last[device.deviceType.rawValue] = state
                        CameraDiagnostics.shared.record("torch_probe_state", fields: [
                            "device": device.deviceType.rawValue, "mode_active_level": state
                        ])
                    }
                }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
    }

    private func recordDualAspectTorchStep(_ step: String) {
        CameraDiagnostics.shared.record("torch_probe_step", fields: [
            "step": step, "mode": settings.mode.rawValue, "graph": activeCaptureGraph.rawValue,
            "torch_level": String(settings.torchLevel),
            "source_policy": String(describing: dualAspectPreviewConfiguration.lensConfiguration.sourcePolicy),
            "independent_lenses": String(dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses)
        ])
    }

    /// TORCHPROBE1109: shared-sensor Dual Aspect with the light on: lit in place, re-entered, session restarted.
    func runTorchProbeDualAspect() async {
        for _ in 0..<100 where !hasActiveCaptureSession { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(2))
        let poller = startTorchStatePoller()
        // TORCHDA1111: iPhone 18's saved vertical pane is the front camera, which has no torch; share the back wide lens.
        if let back = dualAspectLensOptions.first(where: { $0.position == .back && $0.kind == .wide }) {
            setDualAspectLens(back.id, pane: .vertical)
            try? await Task.sleep(for: .seconds(2))
        }
        setDualAspectSourcePolicy(.sharedSensorCrop)
        try? await Task.sleep(for: .seconds(4))
        recordDualAspectTorchStep("shared_sensor_ready")
        var updated = settings
        updated.torchLevel = 1
        applySettings(updated)
        try? await Task.sleep(for: .seconds(4))
        recordDualAspectTorchStep("lit_in_place")
        setMode(.video)
        try? await Task.sleep(for: .seconds(5))
        recordDualAspectTorchStep("left_to_video")
        setMode(.dualAspect)
        try? await Task.sleep(for: .seconds(6))
        recordDualAspectTorchStep("reentered")
        // stop() cancels this probe's task, so the waits below must not inherit that cancellation.
        func wait(_ seconds: Int) async { await Task.detached { try? await Task.sleep(for: .seconds(seconds)) }.value }
        stop()
        await wait(2)
        recordDualAspectTorchStep("stopped")
        start()
        await wait(7)
        recordDualAspectTorchStep("restarted")
        var off = settings
        off.torchLevel = 0
        applySettings(off)
        await wait(2)
        poller.cancel()
        recordDualAspectTorchStep("done")
    }

    /// TORCHDA1109 follow-up: tap focus with the light on, then a lens change to independent lenses and back.
    /// Records LED state and the focus request so the lit/unlit result is read from the log, not from a person.
    func runDualAspectLensProbe() async {
        for _ in 0..<100 where !hasActiveCaptureSession { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(2))
        let poller = startTorchStatePoller()
        setDualAspectSourcePolicy(.sharedSensorCrop)
        try? await Task.sleep(for: .seconds(4))
        var lit = settings
        lit.torchLevel = 1
        applySettings(lit)
        try? await Task.sleep(for: .seconds(4))
        recordDualAspectTorchStep("shared_lit")
        focusAndExpose(at: CGPoint(x: 0.3, y: 0.4), pane: .vertical)
        try? await Task.sleep(for: .seconds(4))
        recordDualAspectTorchStep("shared_focus_vertical")
        let sharedLensID = dualAspectPreviewConfiguration.lensConfiguration.verticalLensID
        guard let otherLensID = dualAspectLensOptions.first(where: {
            $0.id != sharedLensID && $0.position == .back
        })?.id else {
            recordDualAspectTorchStep("no_other_back_lens")
            poller.cancel()
            return
        }
        setDualAspectLens(otherLensID, pane: .horizontal)
        try? await Task.sleep(for: .seconds(6))
        recordDualAspectTorchStep("independent_after_switch")
        focusAndExpose(at: CGPoint(x: 0.6, y: 0.5), pane: .horizontal)
        try? await Task.sleep(for: .seconds(4))
        recordDualAspectTorchStep("independent_focus_horizontal")
        if let sharedLensID { setDualAspectLens(sharedLensID, pane: .horizontal) }
        try? await Task.sleep(for: .seconds(6))
        recordDualAspectTorchStep("shared_again")
        var off = settings
        off.torchLevel = 0
        applySettings(off)
        try? await Task.sleep(for: .seconds(2))
        poller.cancel()
        recordDualAspectTorchStep("done")
    }

    /// DISTTABLE1112: the lens values the device reports for each rear lens, written to
    /// `Documents/DISTTABLE1112/distortion.json`. First what Multi Photo's own graph can deliver (no capture),
    /// then one measuring capture on the rear virtual camera with the app's camera stopped. No photo is saved.
    func runDistortionProbe() async {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DISTTABLE1112", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func save(_ report: LensDistortionProbeReport) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try? encoder.encode(report).write(to: directory.appendingPathComponent("distortion.json"), options: .atomic)
        }
        var report = LensDistortionProbeReport(state: "waiting_for_camera", deviceModel: LensDistortionDeviceModel.current)
        save(report)
        for _ in 0..<100 where !hasActiveCaptureSession { try? await Task.sleep(for: .milliseconds(100)) }
        if settings.mode != .multiPhoto { setMode(.multiPhoto) }
        try? await Task.sleep(for: .seconds(6))
        let facts = await multiPhotoCaptureService.lensCalibrationFacts()
        report.state = "measuring"
        report.notes = ["mode=\(settings.mode.rawValue)", "graph=\(activeCaptureGraph.rawValue)"]
        report.lenses = facts
        save(report)
        // stop() cancels this probe's task, so the measuring capture must not inherit that cancellation.
        stop()
        var measured = await Task.detached { () -> LensDistortionProbeReport in
            try? await Task.sleep(for: .seconds(2))
            return await LensDistortionProbeSession().measure()
        }.value
        measured.notes = report.notes + measured.notes
        for fact in facts {
            if let index = measured.lenses.firstIndex(where: { $0.role == fact.role }) {
                measured.lenses[index].multiPhotoDeliverySupported = fact.multiPhotoDeliverySupported
                measured.lenses[index].multiPhotoDeliveryEnabled = fact.multiPhotoDeliveryEnabled
                measured.lenses[index].multiPhotoGeometricCorrectionSupported = fact.multiPhotoGeometricCorrectionSupported
                measured.lenses[index].multiPhotoGeometricCorrectionEnabled = fact.multiPhotoGeometricCorrectionEnabled
                measured.lenses[index].missing = fact.missing + measured.lenses[index].missing
            } else {
                var unmeasured = fact
                unmeasured.missing.append("lens_not_in_measuring_capture")
                measured.lenses.append(unmeasured)
            }
        }
        save(measured)
        CameraDiagnostics.shared.record("distortion_probe_finished", fields: [
            "state": measured.state,
            "device_model": measured.deviceModel,
            "lenses": measured.lenses.map { "\($0.role):\($0.delivered)" }.joined(separator: ","),
            "notes": measured.notes.joined(separator: ";")
        ])
        start()
    }

    func runTorchProbe() async {
        for _ in 0..<100 where !hasActiveCaptureSession { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(2))
        let poller = startTorchStatePoller()
        var updated = settings
        updated.torchLevel = 1
        applySettings(updated)
        CameraDiagnostics.shared.record("torch_probe_step", fields: ["step": "torch_on", "mode": settings.mode.rawValue])
        try? await Task.sleep(for: .seconds(4))
        let hops: [CameraMode] = [.multiPhoto, .video, .photo, .video, .dualCapture, .video]
        for round in 0..<2 {
            for mode in hops {
                CameraDiagnostics.shared.record("torch_probe_step", fields: ["step": "hop", "round": String(round), "to": mode.rawValue])
                setMode(mode)
                try? await Task.sleep(for: .seconds(5))
            }
        }
        var flashOn = settings
        flashOn.flashMode = .on
        applySettings(flashOn)
        setMode(.multiPhoto)
        try? await Task.sleep(for: .seconds(5))
        var multiPhotoFlash = settings
        multiPhotoFlash.flashMode = .on
        applySettings(multiPhotoFlash)
        try? await Task.sleep(for: .seconds(1))
        CameraDiagnostics.shared.record("torch_probe_step", fields: [
            "step": "multi_photo_capture", "mode": settings.mode.rawValue, "flash": settings.flashMode.rawValue
        ])
        capture()
        try? await Task.sleep(for: .seconds(9))
        poller.cancel()
        CameraDiagnostics.shared.record("torch_probe_step", fields: ["step": "done"])
    }
}

#else

extension CameraCaptureController {
    /// REFACTOR1116: Release has no probe harness; launch arguments cannot start one.
    func startPerformanceProbeIfRequested() {}
}

#endif
