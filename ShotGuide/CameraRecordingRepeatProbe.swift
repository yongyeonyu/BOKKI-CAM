#if SHOTGUIDE_RECORDING_ACCEPTANCE
import BokkiEncoderCore
import CameraMediaProcessing
import enum CameraLUTRender.CameraLUTPresets
import CameraHardwareKit
import Foundation
import ImagePipeline
import StillModes
import CameraCore
import VideoModes
import Photos
import UIKit
import AVFoundation

/// REC11T1004: reusable, explicitly enabled physical recording acceptance.
/// Ordinary launches and distribution builds never run this capture plan.
@MainActor
final class CameraRecordingRepeatProbe {
    private let camera: CameraCaptureController
    private let recordingEpoch: () -> UInt64
    private let publish: (String) -> Void
    private let probe = CameraPerformanceProbe.shared
    private let runID = UUID().uuidString
    private let arguments = ProcessInfo.processInfo.arguments
    private var rows: [[String: String]] = []
    private var jobIDs = Set<String>()
    private var assetIDs = Set<String>()
    private var phase = "starting"
    private var availableModes: [String] = []
    private var mode = CameraMode.video
    private var cycles = 5
    private var duration = 3.0
    private var creatorSingle = false
    private var requestedPhotoCaptures = 0
    private var freshPhotoShutters = 0
    private var ownedRecordingEpoch: UInt64?
    private var recoveredJobs: [[String: String]] = []
    // SOAK301005: explicit long-run opt-in; ordinary repeat acceptance keeps
    // its short recording and full-export regression checks.
    private var isLongRun: Bool { LaunchArguments.contains(arguments, .uiTestRecordingLongRun) }
    private var isPerformanceSoak: Bool { LaunchArguments.contains(arguments, .uiTestPerformanceSoak) }
    private var isSingleVideoSaveBenchmark: Bool {
        LaunchArguments.contains(arguments, .uiTestSingleVideoSave)
    }
    private var requestID: String {
        if isPerformanceSoak { return "PERF1011A1" }
        if LaunchArguments.contains(arguments, .uiTestRecordingRealtimePiP) { return "RTPIPH1006" }
        if LaunchArguments.contains(arguments, .uiTestRecordingPreviewCadence) { return "MCPREV1006" }
        if isSingleVideoSaveBenchmark { return "CRTSAV1005" }
        if LaunchArguments.contains(arguments, .uiTestHUDRecordingSave) { return "HUDSAV1005" }
        if LaunchArguments.contains(arguments, .uiTestRecordingStartRecovery) { return "RECICL1005" }
        return isLongRun ? "SOAK301005" : "REC11T1004"
    }
    private var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(requestID)/\(runID)", isDirectory: true)
    }

    init(camera: CameraCaptureController, recordingEpoch: @escaping () -> UInt64,
         publish: @escaping (String) -> Void) {
        self.camera = camera
        self.recordingEpoch = recordingEpoch
        self.publish = publish
    }

    private func argument(_ name: LaunchFlag) -> String? {
        guard let index = LaunchArguments.index(in: arguments, name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    private var ready: Bool {
        camera.accessState == .ready && !camera.isBusy && !camera.isModeTransitioning
            && camera.hasActiveCaptureSession && !camera.isRecording
    }

    private var appliedLayout: String {
        guard camera.settings.mode == .creator else { return camera.multiCameraLayout.rawValue }
        return camera.settings.isSingleSensorCreator ? MultiCameraLayout.singleSensor.rawValue
            : camera.dualPreviewConfiguration.mode.rawValue
    }

    private func error(_ message: String) -> NSError {
        NSError(domain: requestID, code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func save(_ status: String, failure: String? = nil) async {
        if isLongRun, let result = camera.recentResult,
           let id = result.metadata["processingJobID"], jobIDs.contains(id) {
            for key in ["originalPhotoLibraryIdentifiers", "photoLibraryIdentifiers"] {
                assetIDs.formUnion((result.metadata[key] ?? "").split(separator: ";").map(String.init))
            }
        }
        let freeBytes = await Task.detached(priority: .utility) {
            (try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())[.systemFreeSize] as? NSNumber)?.int64Value ?? -1
        }.value
        let ownQueue = await (DeferredCaptureProcessing.shared.queueSnapshot()
            + DeferredPhotoProcessing.shared.queueSnapshot()).filter {
            jobIDs.contains(String($0.id.dropFirst(6)))
        }.map { item -> [String: String] in
            ["id": item.id, "stage": item.stage, "progress": item.progressFraction.map { String($0) } ?? "unavailable",
             "reason": item.reason ?? "none", "originals_saved": String(item.originalsSaved)]
        }
        let report: [String: Any] = [
            "request_id": requestID, "run_id": runID, "status": status,
            "device_free_bytes": freeBytes,
            "battery_level": UIDevice.current.batteryLevel,
            "battery_state": UIDevice.current.batteryState.rawValue,
            "physical_orientation": UIDevice.current.orientation.rawValue,
            "recovered_jobs": recoveredJobs,
            "phase": phase, "mode": mode.rawValue, "creator_single_sensor": creatorSingle,
            "planned_cycles": cycles, "requested_record_seconds": duration,
            "requested_photo_captures": requestedPhotoCaptures,
            "fresh_photo_shutters": freshPhotoShutters,
            "recovered_photo_shutters": rows.filter { $0["metric"] == "photo_cycle_completed"
                && $0["shutter_origin"] == "prior_run" }.count,
            "unavailable_photo_compositions": rows.filter { $0["metric"] == "photo_composition_unavailable" }.count,
            "full_photo_contract_completions": rows.filter { $0["metric"] == "photo_cycle_completed"
                && $0["requested_contract_completed"] != "false" }.count,
            "ride_hud_enabled": camera.settings.rideHUDEnabled,
            "preferences_persistence_disabled": LaunchArguments.contains(arguments, .uiTestNoPreferencePersistence),
            "front_rotation_selection": camera.dualPaneRotation(for: .front).rawValue,
            "back_rotation_selection": camera.dualPaneRotation(for: .back).rawValue,
            "front_sensor_rotation": camera.dualFrontSensorDriver.previewOrientationTargetSnapshot?.captureRotationDegrees ?? -1,
            "back_sensor_rotation": camera.dualBackSensorDriver.previewOrientationTargetSnapshot?.captureRotationDegrees ?? -1,
            "available_modes": availableModes,
            "environment": CameraPerformanceProbe.environment(),
            "performance": probe.timingReadback(),
            "measurements": rows, "processing_job_ids": jobIDs.sorted(),
            "processing_queue": ownQueue,
            "photo_library_identifiers": assetIDs.sorted(),
            "completed_cycles": rows.filter { $0["metric"] == "record_cycle_completed" }.count,
            "completed_photo_captures": rows.filter { $0["metric"] == "photo_cycle_completed" }.count,
            "settings": String(describing: camera.settings),
            "applied_layout": appliedLayout,
            "active_graph": camera.activeCaptureGraph.rawValue,
            "requested_lens_id": camera.settings.lensID ?? "automatic",
            "active_lens_id": camera.capability.activeVideoDeviceID ?? "unavailable",
            // GPSHUD1004: record actual location availability, without changing it.
            "ride_location_available": String(camera.rideLocation != nil),
            "applied_dual_video_configuration": String(describing: camera.appliedDualVideoConfiguration),
            "applied_dual_aspect_configuration": String(describing: camera.dualAspectLensSupport.appliedConfiguration),
            "resource_plan": camera.resourceAllocationPlanReadbackValue,
            "capture_readback": camera.captureReliabilityReadbackValue,
            "capture_state": ["busy": camera.isBusy, "recording": camera.isRecording,
                              "transitioning": camera.isModeTransitioning,
                              "active_session": camera.hasActiveCaptureSession],
            "native_preview_routes": probe.multiCameraPreviewReadback.merging([
                "single_layer_is_previewing": probe.nativePreviewing
            ]) { _, new in new },
            "failure": failure ?? "none"
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            let destination = directory.appendingPathComponent("measurements.json")
            try await Task.detached(priority: .utility) {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: destination, options: .atomic)
            }.value
            publish("state=\(status);run=\(runID);report=" + String(decoding: data, as: UTF8.self))
        } catch {
            publish("state=failed;run=\(runID);report_write_error=\(error)")
        }
    }

    private func wait(_ label: String, timeout: Double = 90,
                      until predicate: () async throws -> Bool) async throws {
        phase = label
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var nextReport = ProcessInfo.processInfo.systemUptime + 5
        while !(try await predicate()) {
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw error("Timeout \(label): \(camera.lastError ?? camera.captureReliabilityReadbackValue)")
            }
            if ProcessInfo.processInfo.systemUptime >= nextReport {
                await save("running")
                nextReport = ProcessInfo.processInfo.systemUptime + 5
            }
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    /// LITE1103: reads the settings back through Photos, the way BOKKI Filter will.
    private static func savedCaptureSettings(identifier: String) async -> String {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return "asset_missing" }
        let options = PHVideoRequestOptions()
        options.version = .original
        options.deliveryMode = .highQualityFormat
        let movie: AVAsset? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { movie, _, _ in
                continuation.resume(returning: movie)
            }
        }
        guard let movie, let metadata = try? await movie.load(.metadata) else { return "unreadable" }
        let item = metadata.first { $0.identifier?.rawValue == "mdta/com.taption.shotguide.capture" }
        return (try? await item?.load(.stringValue)) ?? "absent"
    }

    private func add(_ metric: String, cycle: Int, start: Double,
                     fields: [String: String] = [:], completedAt: Double? = nil) async {
        var row = fields
        row.merge([
            "metric": metric, "iteration": String(cycle), "mode": mode.rawValue,
            "milliseconds": String(((completedAt ?? ProcessInfo.processInfo.systemUptime) - start) * 1_000),
            "thermal": String(ProcessInfo.processInfo.thermalState.rawValue),
            "recording_epoch": String(recordingEpoch()),
            "requested_format": "\(camera.settings.videoResolution)@\(camera.settings.frameRate)",
            "active_format": "\(String(describing: camera.capability.activeVideoResolution))@\(String(describing: camera.capability.activeVideoFrameRate))",
            "active_graph": camera.activeCaptureGraph.rawValue,
            "active_lens_id": camera.capability.activeVideoDeviceID ?? "unavailable",
            "applied_layout": appliedLayout,
            "applied_dual_video_configuration": String(describing: camera.appliedDualVideoConfiguration),
            "applied_dual_aspect_configuration": String(describing: camera.dualAspectLensSupport.appliedConfiguration),
            // NEXT1128: what jetsam counts, now and at its highest since launch.
            "footprint_mb": String(Int(ProcessMemoryFootprint.current().footprintMegabytes)),
            "footprint_peak_mb": String(Int(ProcessMemoryFootprint.current().lifetimePeakMegabytes))
        ]) { _, new in new }
        rows.append(row)
        await save("running")
    }

    func run() async {
        CameraDiagnostics.shared.record("probe_run_started", fields: ["request": requestID])
        let monitored = UIDevice.current.isBatteryMonitoringEnabled
        UIDevice.current.isBatteryMonitoringEnabled = true
        defer { UIDevice.current.isBatteryMonitoringEnabled = monitored }
        let idleDisabled = UIApplication.shared.isIdleTimerDisabled
        let preventsAutomaticSleep = isLongRun || isSingleVideoSaveBenchmark
            || LaunchArguments.contains(arguments, .uiTestRecordingPreviewCadence)
        if preventsAutomaticSleep { UIApplication.shared.isIdleTimerDisabled = true }
        defer { if preventsAutomaticSleep { UIApplication.shared.isIdleTimerDisabled = idleDisabled } }
        do {
            guard LaunchArguments.contains(arguments, .uiTestNoPreferencePersistence) else {
                throw error("Recording acceptance requires disabled preference persistence.")
            }
            guard let raw = argument(.uiTestRecordingMode),
                  let requestedMode = CameraMode(rawValue: raw),
                  requestedMode.requiresVideoRecording || isLongRun else {
                throw error("An explicit recording mode is required.")
            }
            mode = requestedMode
            cycles = min(10, max(1, argument(.uiTestRecordingCycles).flatMap(Int.init) ?? 5))
            duration = min(isLongRun ? (isPerformanceSoak ? 4_500 : 1_800) : 10,
                max(1, argument(.uiTestRecordingSeconds).flatMap(Double.init) ?? 3))
            creatorSingle = LaunchArguments.contains(arguments, .uiTestRecordingCreatorSingle)
            await save("running")
            try await wait("initial_camera_ready", timeout: 60) { self.ready && !self.camera.availableModes.isEmpty }
            availableModes = camera.availableModes.map(\.rawValue)
            // ALL11BENCH1106: Portrait is Photo's portrait-effects switch, not a mode in the rail.
            guard camera.availableModes.contains(mode) || (mode == .portrait && camera.portraitEffectsAvailable) else {
                phase = "unsupported_mode"
                await save("unsupported")
                return
            }
            let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            guard access == .authorized || access == .limited else {
                throw error("Photos read/write access is required for saved-resource acceptance: \(access.rawValue)")
            }
            if isLongRun, LaunchArguments.contains(arguments, .uiTestLongRunInspectOnly) {
                phase = "preflight_completed"
                await save("completed")
                return
            }
            if isLongRun, let path = argument(.uiTestLongRunCleanupManifest) {
                try await cleanup(path)
                return
            }
            // HUDSAV1005: enter with the complete explicit plan atomically;
            // setMode would restore cached automatic per-sensor maxima.
            var settings = camera.settings
            settings.mode = mode
            settings.timeLapseIntervalSeconds = 0
            settings.horizonLockMode = LaunchArguments.contains(arguments, .debugHorizon) ? .lock360 : .off
            if LaunchArguments.contains(arguments, .debugFront) {
                settings.position = .front
                settings.lensID = nil
            }
            settings.videoResolution = argument(.uiTestRecordingResolution)
                .flatMap(CaptureVideoResolution.init(rawValue:)) ?? .hd1080
            // FMTARG1110: `-ShotGuideUITestRecordingFPS` applies to every run, not only the single-video and
            // preview-cadence benchmarks; a 4K60 request used to record at 30 here.
            settings.frameRate = argument(.uiTestRecordingFPS).flatMap(Double.init)
                ?? (isLongRun && mode == .slowMotion ? 120 : 30)
            // FMTARG1110: `-ShotGuideUITestRecordingAspect 16:9|4:3|1:1|9:16` for every run; without it the
            // default 4:3 cropped a 1920x1080 request to 1080x1440 in the saved file.
            if let aspect = argument(.uiTestRecordingAspect).flatMap(CameraAspectRatio.init(rawValue:)) {
                settings.aspectRatio = aspect
            }
            if isSingleVideoSaveBenchmark {
                guard mode == .video || (mode == .creator && creatorSingle) else {
                    throw error("Single-video save acceptance requires Video or Creator Single Sensor")
                }
                // CRTSAV1005: compare the same explicit capture/effect plan;
                // the user's persisted modes remain untouched.
                settings.creatorSingleSensor = mode == .creator
                settings.aspectRatio = argument(.uiTestRecordingAspect)
                    .flatMap(CameraAspectRatio.init(rawValue:)) ?? .fourByThree
                settings.softwareApertureEnabled = false
                settings.timeLapseIntervalSeconds = 0
                settings.frameRate = argument(.uiTestRecordingFPS).flatMap(Double.init) ?? 30
            }
            // MCRES1029C: per-side overrides so a 4K + FHD mix can be probed.
            settings.dualFrontVideoResolution = argument(.uiTestRecordingFrontResolution)
                .flatMap(CaptureVideoResolution.init(rawValue:)) ?? settings.videoResolution
            settings.dualBackVideoResolution = argument(.uiTestRecordingBackResolution)
                .flatMap(CaptureVideoResolution.init(rawValue:)) ?? settings.videoResolution
            settings.dualFrontFrameRate = 30
            settings.dualBackFrameRate = 30
            if LaunchArguments.contains(arguments, .uiTestRecordingPreviewCadence) {
                let fps = argument(.uiTestRecordingFPS).flatMap(Double.init) ?? 30
                settings.frameRate = fps
                settings.dualFrontFrameRate = fps
                settings.dualBackFrameRate = fps
            }
            settings.videoCodec = .hevc
            settings.hdrEnabled = LaunchArguments.contains(arguments, .uiTestRecordingHDR)
            // ALL11BENCH1106: Time-lapse lives in Video as an interval; 0 is normal video.
            if let interval = argument(.uiTestRecordingTimeLapseInterval).flatMap(Double.init), interval > 0 {
                settings.timeLapseIntervalSeconds = interval
            }
            // ALL11BENCH1106: `-ShotGuideUITestRecordingLens ultraWide|telephoto` records on that back lens.
            if let kind = argument(.uiTestRecordingLens).flatMap(CameraLensKind.init(rawValue:)) {
                guard let lens = camera.capability.lenses.first(where: {
                    $0.position == settings.position && $0.kind == kind && !$0.isVirtualDevice
                }) else { throw error("No \(kind.rawValue) lens on this camera side") }
                settings.lensID = lens.id
            }
            // IP18ALL1107: iPhone 18 coverage. Each argument is optional; without it the run is unchanged.
            if let fps = argument(.uiTestRecordingDualFPS).flatMap(Double.init) {
                settings.dualFrontFrameRate = fps
                settings.dualBackFrameRate = fps
            }
            if let choice = argument(.uiTestRecordingStabilization).flatMap(VideoStabilizationChoice.init(rawValue:)) {
                settings.videoStabilizationChoice = choice
            }
            if let codec = argument(.uiTestRecordingCodec).flatMap(CaptureVideoCodec.init(rawValue:)) {
                settings.videoCodec = codec
            }
            if let microphone = argument(.uiTestRecordingMicrophone).flatMap(CaptureMicrophoneMode.init(rawValue:)) {
                settings.microphoneMode = microphone
            }
            settings.multiCamProcessingMode = .hardwareOnly
            if LaunchArguments.contains(arguments, .uiTestRecordingPreviewCadence),
               LaunchArguments.contains(arguments, .uiTestRecordingSoftwarePreview) {
                settings.multiCamProcessingMode = .softwareAndHardware
            }
            settings.includeAudio = mode.resolvedAudioInclusion(requested: true)
            settings.timerDuration = 0
            settings.saveToPhotos = true
            // OUTDEF1102: a run can state the setting it tests.
            settings.outputStoragePolicy = UserDefaults.standard.string(forKey: "camera.output.storagePolicy")
                .flatMap(CaptureOutputStoragePolicy.init(rawValue:)) ?? .originalAndProcessed
            settings.backgroundCompositionEnabled = true
            // WAVFIX1004: allow an explicit audio/PIP acceptance plan when a
            // device has no GPS fix, without inventing HUD location samples.
            settings.setRideHUDEnabledForRecording(!LaunchArguments.contains(arguments, .uiTestRecordingWithoutHUD))
            // REALTIME1116: Video's own HUD switch is opt-in, so existing Video runs are unchanged.
            settings.videoRideHUDEnabled = LaunchArguments.contains(arguments, .uiTestRecordingVideoHUD)
            settings.rideHUDStyle = .dashboard
            CameraDiagnostics.shared.record("probe_settings_requested", fields: [
                "aspect": settings.aspectRatio.rawValue, "resolution": settings.videoResolution.rawValue,
                "frame_rate": String(settings.frameRate), "mode": settings.mode.rawValue
            ])
            camera.applySettings(settings, restoringModePreferences: true)
            try await wait("mode_ready") { self.ready && self.camera.settings.mode == self.mode }
            CameraDiagnostics.shared.record("probe_settings_after_mode_ready", fields: [
                "aspect": camera.settings.aspectRatio.rawValue, "resolution": camera.settings.videoResolution.rawValue,
                "frame_rate": String(camera.settings.frameRate)
            ])
            // IP18ALL1107: `-ShotGuideUITestRecordingLayout speaker|equalSplit|...` for Multi Camera.
            if let layout = argument(.uiTestRecordingLayout).flatMap(MultiCameraLayout.init(rawValue:)) {
                camera.setMultiCameraLayout(layout)
                try await wait("layout_ready") { self.ready && self.camera.multiCameraLayout == layout }
            }
            // HWGATE1105: a phone on automatic format picked its maximum over the request, and a 4K30 run recorded 4K60.
            if isSingleVideoSaveBenchmark {
                let requested = settings
                if camera.settings.frameRate != requested.frameRate || camera.settings.videoResolution != requested.videoResolution {
                    camera.applySettings(requested, restoringModePreferences: true)
                }
                try await wait("requested_format") {
                    self.ready && self.camera.settings.frameRate == requested.frameRate
                        && self.camera.settings.videoResolution == requested.videoResolution
                }
            }
            if isLongRun, let path = argument(.uiTestLongRunRecoverManifest) {
                try await recoverLongVideo(path)
                phase = "completed"
                try await Task.detached(priority: .utility) { [probe, directory] in
                    try probe.exportProcessDiagnostics(to: directory)
                }.value
                await save("completed")
                return
            }
            if isLongRun, mode.isPhotoMode {
                try await photos()
                phase = "completed"
                await save("completed")
                return
            }
            if mode == .dualAspect {
                // IP11NIGHT1101: enter as a user does, by changing mode; the settings applied above do not
                // select lenses, and recording then refused with "Both ... lenses must be selected".
                camera.setMode(.photo)
                try await wait("dual_aspect_leave") { self.ready && self.camera.settings.mode == .photo }
                camera.setMode(.dualAspect)
                try await wait("dual_aspect_enter") { self.ready && self.camera.settings.mode == .dualAspect }
                // REC11T1004: normalize both role requests for a repeatable
                // FHD/30 benchmark instead of the user's automatic 4K choice.
                var configuration = camera.dualAspectPreviewConfiguration
                configuration.verticalResolution = .hd1080
                configuration.horizontalResolution = .hd1080
                configuration.verticalFrameRate = 30
                configuration.horizontalFrameRate = 30
                camera.updateDualAspectPreviewConfiguration(configuration)
                try await wait("dual_aspect_format_ready") {
                    self.ready && self.camera.dualAspectPreviewConfiguration == configuration
                }
            }
            if mode == .dualCapture || mode == .creator {
                // NEXT1128: a Multi Camera run keeps the layout it asked for; this block used to reset it to PiP.
                let requestedLayout = mode == .dualCapture
                    ? argument(.uiTestRecordingLayout).flatMap(MultiCameraLayout.init(rawValue:)) : nil
                let expectedLayout: MultiCameraLayout = creatorSingle ? .singleSensor
                    : requestedLayout ?? .pictureInPicture
                camera.setMultiCameraLayout(expectedLayout)
                try await wait("layout_ready") {
                    self.ready && self.camera.settings.mode == self.mode
                        && self.appliedLayout == expectedLayout.rawValue
                }
                // ROTAUT1005: explicit pane selection for physical recording
                // acceptance; NoPreferencePersistence preserves user choices.
                if let raw = argument(.uiTestRecordingRotation),
                   let rotation = CameraSensorRotation(rawValue: raw), !creatorSingle {
                    let revision = camera.orientationApplicationRevision
                    camera.setDualPaneRotation(rotation, pane: .front)
                    camera.setDualPaneRotation(rotation, pane: .back)
                    try await wait("rotation_ready") {
                        self.camera.orientationApplicationRevision > revision
                            && self.camera.dualPaneRotation(for: .front) == rotation
                            && self.camera.dualPaneRotation(for: .back) == rotation
                    }
                }
            }
            if isSingleVideoSaveBenchmark || isPerformanceSoak {
                camera.setLUTEditingTarget(.all)
                if LaunchArguments.contains(arguments, .uiTestRecordingColorEffect) {
                    // LUTLIVE1101: the bundled library loads after launch; wait for it instead of failing.
                    try await wait("lut_library_ready") {
                        self.camera.availableLUTs.contains { !$0.isIdentity && $0.cube.descriptor.dimension == .threeD }
                    }
                    // LUTRECIPE1102: `-ShotGuideUITestRecordingLook <id>` picks the look to time.
                    // RELREVIEW1123: an old queue may still name a renamed look.
                    let asked = argument(.uiTestRecordingLook).map(CameraLUTPresets.currentIdentifier)
                    guard let lut = camera.availableLUTs.first(where: {
                        !$0.isIdentity && $0.cube.descriptor.dimension == .threeD && (asked == nil || $0.id == asked)
                    }) else { throw error("Color-effect acceptance requires an installed 3D LUT") }
                    camera.selectEditingLUT(lut.id)
                    camera.setEditingLUTIntensity(argument(.uiTestRecordingLUTIntensity).flatMap(Double.init) ?? 1)
                } else {
                    camera.selectEditingLUT("identity")
                }
            }
            settings = camera.settings
            if LaunchArguments.contains(arguments, .uiTestRecordingStartRecovery) {
                try await verifyRecordingStartRecovery(restoring: settings)
            }
            if let rawRecoveryID = argument(.uiTestRecordingRecoverJob) {
                guard let recoveryID = UUID(uuidString: rawRecoveryID) else {
                    throw error("Invalid recovery job ID")
                }
                jobIDs.insert(recoveryID.uuidString)
                let recoveryStart = ProcessInfo.processInfo.systemUptime
                _ = try await DeferredCaptureProcessing.shared.saveOriginals(jobID: recoveryID)
                try await finishDerivatives(recoveryID, expectsPIP: true, cycle: -1, explicitlyStart: true)
                guard let identifiers = await DeferredCaptureProcessing.shared
                    .recordingAcceptanceCompletedPhotoIdentifiers(for: recoveryID) else {
                    throw error("Recovered take has no verified durable Photos identifiers")
                }
                let destination = directory.appendingPathComponent("recovered-" + recoveryID.uuidString)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                let assets = try await probe.exportSavedAssets(to: destination, expectsAudio: true,
                    identifiers: identifiers)
                guard assets.count >= 3,
                      assets.allSatisfy({ $0["decoded_encoded_output_pts_match"] == "true"
                          && $0["decoded_actual_black_frames"] == "0" && $0["pts_regressions"] == "0"
                          && (Int($0["audio_samples"] ?? "") ?? 0) > 0 }) else {
                    throw error("Recovered take failed Photos media validation")
                }
                try JSONSerialization.data(withJSONObject: assets, options: [.sortedKeys])
                    .write(to: destination.appendingPathComponent("assets.json"), options: .atomic)
                recoveredJobs.append(["processing_job_id": recoveryID.uuidString,
                    "saved_assets": String(assets.count), "photos_media_validated": "true",
                    "milliseconds_since_recovery_request": String((ProcessInfo.processInfo.systemUptime - recoveryStart) * 1_000)])
                await save("running")
            }
            for cycle in 0..<cycles {
                try await record(cycle)
            }
            phase = "completed"
            try await Task.detached(priority: .utility) { [probe, directory] in
                try probe.exportProcessDiagnostics(to: directory)
            }.value
            await save("completed")
        } catch {
            // Stop an owned recording through the same public shutter path;
            // preserve every file/queue job on any failure or cancellation.
            if camera.isRecording, ownedRecordingEpoch == recordingEpoch() {
                camera.capture()
            }
            let deadline = ProcessInfo.processInfo.systemUptime + 120
            while camera.isRecording || camera.isBusy || camera.isModeTransitioning,
                  ProcessInfo.processInfo.systemUptime < deadline {
                // The caller may be cancelled by app backgrounding. An
                // uncancelled delay must yield so finalization can settle.
                await Task.detached(priority: .utility) {
                    try? await Task.sleep(for: .milliseconds(100))
                }.value
            }
            let failure = String(describing: error)
            if !camera.hasActiveCaptureSession { camera.resumePreview() }
            try? await Task.detached(priority: .utility) { [probe, directory] in
                try probe.exportProcessDiagnostics(to: directory)
            }.value
            await save("failed", failure: failure)
        }
    }

    // RECICL1005: reproduce the pending-start cancellation/generation change on
    // the mounted production controller. This synthetic fault is explicit opt-in.
    private func verifyRecordingStartRecovery(restoring settings: ShotGuideCaptureSettings) async throws {
        var countdownSettings = settings
        countdownSettings.mode = .creator
        countdownSettings.creatorSingleSensor = true
        camera.applySettings(countdownSettings)
        try await wait("recovery_countdown_graph_ready") {
            self.ready && self.camera.settings.mode == .creator && self.camera.settings.isSingleSensorCreator
        }
        camera.capture()
        try await wait("recovery_start_pending", timeout: 5) { self.camera.countdown != nil && self.camera.isBusy }
        let session = camera.previewSession
        let fault = NSError(domain: AVFoundationErrorDomain, code: AVError.unknown.rawValue,
            userInfo: [NSLocalizedDescriptionKey: "RECICL1005 synthetic recording-start recovery",
                       NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -73197)])
        NotificationCenter.default.post(name: AVCaptureSession.runtimeErrorNotification, object: session,
                                        userInfo: [AVCaptureSessionErrorKey: fault])
        try await wait("recovery_start_released", timeout: 45) {
            self.ready && self.camera.settings.mode == .photo
                && self.camera.captureReliabilityAccessibilityValue.contains("pendingRecordingStart=false")
        }
        rows.append(["metric": "recording_start_runtime_recovery", "fault_source": "synthetic_notification",
                     "pending_start_released": "true", "recovered_mode": camera.settings.mode.rawValue,
                     "readback": camera.captureReliabilityAccessibilityValue])
        camera.lastError = nil
        camera.applySettings(settings)
        try await wait("recording_settings_restored_after_recovery") {
            self.ready && self.camera.settings.mode == self.mode
        }
        await save("running")
    }

    // SOAK301005: a short finalization timeout cannot turn an already recorded
    // 30-minute sensor movie into a new take. Recover only its exact durable job,
    // preserving the failed report and checking the original process evidence.
    private func recoverLongVideo(_ manifestPath: String) async throws {
        func ownedURL(_ path: String) throws -> URL {
            guard path.hasPrefix("Documents/SOAK301005/"), !path.contains(".."),
                  !path.contains("\\") else { throw error("Unowned long-run recovery path") }
            return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(path)
        }
        let manifestURL = try ownedURL(manifestPath)
        let manifestData = try await Task.detached(priority: .utility) { try Data(contentsOf: manifestURL) }.value
        guard let manifest = try JSONSerialization.jsonObject(with: manifestData) as? [String: String],
              mode == .video, cycles == 1, duration == 1_800,
              let reportPath = manifest["failed_report_path"],
              let diagnosticPath = manifest["diagnostics_path"],
              let journalPath = manifest["captured_journal_path"],
              let jobString = manifest["processing_job_id"], let uuid = UUID(uuidString: jobString) else {
            throw error("An exact failed Video take and durable journal are required for recovery")
        }
        let reportURL = try ownedURL(reportPath)
        let diagnosticsURL = try ownedURL(diagnosticPath)
        let journalURL = try ownedURL(journalPath)
        let material = try await Task.detached(priority: .utility) {
            (try Data(contentsOf: reportURL), try Data(contentsOf: diagnosticsURL), try Data(contentsOf: journalURL))
        }.value
        guard let previous = try JSONSerialization.jsonObject(with: material.0) as? [String: Any],
              previous["request_id"] as? String == requestID,
              let previousRun = previous["run_id"] as? String, UUID(uuidString: previousRun) != nil,
              reportPath == "Documents/SOAK301005/\(previousRun)/measurements.json",
              diagnosticPath == "Documents/SOAK301005/\(previousRun)/diagnostics.jsonl",
              previous["status"] as? String == "failed",
              previous["mode"] as? String == mode.rawValue,
              previous["phase"] as? String == "cycle_0_stop_to_idle",
              previous["requested_record_seconds"] as? Double == duration,
              previous["planned_cycles"] as? Int == 1,
              previous["completed_cycles"] as? Int == 0,
              let previousRows = previous["measurements"] as? [[String: String]],
              let startRow = previousRows.first(where: { $0["metric"] == "record_start" }) else {
            throw error("Recovery requires the unchanged failed report of the owned 30-minute take")
        }
        let beats = previousRows.filter { $0["metric"] == "recording_heartbeat" }
        let elapsed = beats.compactMap { $0["elapsed_seconds"].flatMap(Double.init) }
        guard beats.count == elapsed.count, beats.count >= 60,
              elapsed.first.map({ $0 > 0 && $0 < 35 }) == true,
              elapsed.last.map({ $0 >= duration && $0 < duration + 5 }) == true,
              zip(elapsed, elapsed.dropFirst()).allSatisfy({ $1 > $0 && $1 - $0 < 35 }),
              (beats + [startRow]).allSatisfy({
                  $0["mode"] == mode.rawValue && $0["iteration"] == "0"
                      && $0["recording_epoch"] == startRow["recording_epoch"]
              }) else { throw error("The original process did not prove continuous 30-minute recording") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let capturedJob = try decoder.decode(DeferredCaptureJob.self, from: material.2)
        guard capturedJob.id == uuid, capturedJob.metadataSnapshot?.mediaFields["mode"] == mode.rawValue,
              let capturedAt = capturedJob.metadataSnapshot?.capturedAt,
              capturedJob.originalVideoURLs.count == 1, capturedJob.denoise,
              capturedJob.storagePolicy == .originalAndProcessed else {
            throw error("Recovered journal differs from the owned Video output contract")
        }
        let diagnostics = String(decoding: material.1, as: UTF8.self).split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
        let starts = diagnostics.filter { $0["event"] as? String == "recording_start_requested" }
        let tracks = diagnostics.filter { $0["event"] as? String == "recording_track_readback" }
        guard starts.count == 1, tracks.count == 1,
              let start = starts.first, let track = tracks.first,
              let session = start["sessionID"] as? String, track["sessionID"] as? String == session,
              let startFields = start["fields"] as? [String: String], startFields["mode"] == mode.rawValue,
              let startTimestamp = start["timestamp"] as? String,
              ISO8601DateFormatter().date(from: startTimestamp) == capturedAt,
              let trackFields = track["fields"] as? [String: String],
              let nativeDuration = trackFields["duration_seconds"].flatMap(Double.init),
              abs(nativeDuration - duration) < 5, trackFields["video_decode"] == "true",
              (Int(trackFields["video_sample_count"] ?? "") ?? 0) >= 45_000,
              (Int(trackFields["audio_sample_count"] ?? "") ?? 0) > 0 else {
            throw error("Recovered job has no matching native recording readback and capture time")
        }
        rows = previousRows
        jobIDs.insert(uuid.uuidString)
        let recoveryStart = ProcessInfo.processInfo.systemUptime
        phase = "recovery_owned_originals_saved"
        await save("running")
        let originalFilename = CameraCaptureController.photoLibraryOriginalFilename(for: capturedJob.originalVideoURLs[0])
        let originals: [String]
        let identifiers: [String]
        let resolution: String
        let liveJournal = capturedJob.directory.appendingPathComponent("deferred-processing.json")
        let alreadyCompleted = await DeferredCaptureProcessing.shared
            .recordingAcceptanceCompletedPhotoIdentifiers(for: uuid)
        if FileManager.default.fileExists(atPath: liveJournal.path) || alreadyCompleted != nil {
            originals = try await DeferredCaptureProcessing.shared.saveOriginals(jobID: uuid)
            try await finishDerivatives(uuid, expectsPIP: false, cycle: 0, explicitlyStart: true)
            guard let completed = await DeferredCaptureProcessing.shared
                .recordingAcceptanceCompletedPhotoIdentifiers(for: uuid) else {
                throw error("Recovered take's durable outputs did not complete")
            }
            identifiers = completed
            resolution = "durable_job_completed_identifiers"
        } else {
            // Retired jobs keep their actual files; the old process's in-memory
            // completed-ID cache is lost on an app update. Match BOTH the exact
            // path-hash filename and capturedAt, never a date-only album list.
            guard capturedJob.lutCube == nil, capturedJob.regionalLUT == nil,
                  capturedJob.softwareApertureFNumber == nil, capturedJob.airPodsAudioPlan == nil,
                  capturedJob.correctedVideoURLs == nil, capturedJob.hud == nil else {
                throw error("Retired recovery is restricted to the original plus denoise contract")
            }
            let expected = [capturedJob.originalVideoURLs[0], capturedJob.directory
                .appendingPathComponent("DeferredOutputs/video-0-denoise.mov")]
            // Updating a development app can relocate its container. The
            // prior canonical paths MUST remain the Photos filename identity;
            // only file-existence checks use the same relative paths in this
            // process's current container.
            let stagedDirectoryID = capturedJob.directory.lastPathComponent
            guard UUID(uuidString: stagedDirectoryID) != nil,
                  capturedJob.directory.path.hasSuffix("/Library/Application Support/ShotGuide/DualCaptures/" + stagedDirectoryID),
                  capturedJob.originalVideoURLs[0].deletingLastPathComponent().standardizedFileURL == capturedJob.directory.standardizedFileURL else {
                throw error("Retired recovery has an unowned staged source directory")
            }
            let currentDirectory = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(
                "Library/Application Support/ShotGuide/DualCaptures/" + stagedDirectoryID)
            let relocated = [currentDirectory.appendingPathComponent(capturedJob.originalVideoURLs[0].lastPathComponent),
                currentDirectory.appendingPathComponent("DeferredOutputs/video-0-denoise.mov")]
            guard relocated.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
                throw error("Retired recovery has missing owned original/denoise files in the current container")
            }
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@ AND creationDate <= %@",
                PHAssetMediaType.video.rawValue, capturedAt.addingTimeInterval(-0.5) as NSDate,
                capturedAt.addingTimeInterval(0.5) as NSDate)
            let candidates = PHAsset.fetchAssets(with: options)
            var exact: [String] = []
            for url in expected {
                let filename = CameraCaptureController.photoLibraryOriginalFilename(for: url)
                var matches: [String] = []
                candidates.enumerateObjects { asset, _, _ in
                    // FILENAME1031: originals are now saved as `<date>_<time>_Original.<ext>`.
                    if PHAssetResource.assetResources(for: asset).contains(where: {
                        $0.originalFilename == filename || $0.originalFilename.hasSuffix("_Original.\(url.pathExtension)")
                    }) {
                        matches.append(asset.localIdentifier)
                    }
                }
                guard matches.count == 1 else {
                    throw error("Retired recovery requires one Photos ID for each exact path-hash filename")
                }
                exact.append(matches[0])
            }
            guard Set(exact).count == expected.count,
                  capturedJob.photoIdentifiers[capturedJob.originalVideoURLs[0].path] == exact[0] else {
                throw error("Retired recovery original differs from the captured journal's exact Photos ID")
            }
            if let capturedDerivedID = capturedJob.photoIdentifiers[expected[1].path], capturedDerivedID != exact[1] {
                throw error("Retired recovery derivative differs from the captured journal's exact Photos ID")
            }
            originals = [exact[0]]
            identifiers = exact
            resolution = "retired_job_path_hash_filename_and_original_id"
        }
        guard !originals.isEmpty, identifiers.count >= 2, Set(originals).isSubset(of: Set(identifiers)) else {
            throw error("Recovered original and processed outputs are not durably saved")
        }
        assetIDs.formUnion(identifiers)
        phase = "recovery_owned_photos_resource_validation"
        await save("running")
        let destination = directory.appendingPathComponent(uuid.uuidString, isDirectory: true)
        try await Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        }.value
        let assets = try await CameraLongRunAssetValidation.validate(identifiers: identifiers,
            expectsAudio: true, thumbnailDirectory: destination)
        guard assets.count == identifiers.count,
              assets.contains(where: { $0["original_filename"] == originalFilename
                  || ($0["original_filename"] ?? "").contains("_Original.") }),
              assets.allSatisfy({ $0["validation_passed"] == "true"
                  && abs((Double($0["duration"] ?? "") ?? 0) - duration) < 5 }) else {
            throw error("Recovered 30-minute Photos media failed its duration/audio/decode validation")
        }
        for var asset in assets {
            asset["metric"] = "saved_asset"
            asset["iteration"] = "0"
            asset["mode"] = mode.rawValue
            asset["processing_job_id"] = uuid.uuidString
            rows.append(asset)
        }
        recoveredJobs.append(["processing_job_id": uuid.uuidString, "previous_run_id": previousRun,
            "previous_failed_report_path": reportPath, "original_session_id": session,
            "original_native_duration_seconds": String(nativeDuration),
            "recording_repeated": "false", "photos_media_validated": "true", "identity_resolution": resolution,
            "saved_assets": String(assets.count), "milliseconds_since_recovery_request":
                String((ProcessInfo.processInfo.systemUptime - recoveryStart) * 1_000)])
        try await wait("recovery_preview_ready") { self.ready && self.camera.settings.mode == self.mode }
        await add("record_cycle_completed", cycle: 0, start: recoveryStart,
            fields: ["processing_job_id": uuid.uuidString, "saved_assets": String(assets.count),
                "recovered_without_recapture": "true", "original_native_duration_seconds": String(nativeDuration),
                "preview_restored": "true"])
    }

    private func record(_ cycle: Int) async throws {
        let assetsBeforeCycle = assetIDs
        try await wait("cycle_\(cycle)_ready") { self.ready && self.camera.settings.mode == self.mode }
        if isPerformanceSoak {
            // The operator derives this budget from the same-quality pilot's
            // original/derivative sizes, with temporary copies and free margin.
            // Missing space never triggers quality reduction or user cleanup.
            guard let required = argument(.uiTestMinimumFreeBytes).flatMap(Int64.init), required > 0 else {
                throw error("Performance capture requires an explicit storage budget from its pilot plan")
            }
            let free = await Task.detached(priority: .utility) {
                (try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())[.systemFreeSize] as? NSNumber)?.int64Value ?? -1
            }.value
            guard free >= required else { throw error("Insufficient free storage: \(free) bytes, requires \(required)") }
            await add("recording_storage_preflight", cycle: cycle, start: ProcessInfo.processInfo.systemUptime,
                fields: ["free_bytes": String(free), "required_bytes": String(required)])
        }
        if ProcessInfo.processInfo.thermalState == .critical
            || (!isLongRun && ProcessInfo.processInfo.thermalState == .serious) {
            try await coolCamera(cycle: cycle)
            camera.resumePreview()
            try await wait("cycle_\(cycle)_preview_after_cooling") { self.ready }
        }
        let previousJob = camera.recentResult?.metadata["processingJobID"]
        // MCHZPIP1111: a Horizon take saves its leveled copies instead of a composite (LITE1103, FINISH1105).
        let expectsPIP = (mode == .dualCapture || mode == .creator) && !creatorSingle
            && !camera.settings.horizonLockMode.isEnabled
        let wallStart = Date()
        let start = ProcessInfo.processInfo.systemUptime
        if isPerformanceSoak { probe.beginFrames(expectedFPS: camera.capability.activeVideoFrameRate) }
        // IP11NIGHT1101: turning Horizon on reconfigures after `ready` first holds; a press then is
        // rejected as mode_transitioning, as a real tap would be, and the wait below never ends.
        if camera.settings.horizonLockMode.isEnabled {
            try await Task.sleep(for: .seconds(2))
            try await wait("cycle_\(cycle)_settled_before_record", timeout: 30) {
                self.ready && !self.camera.isBusy && !self.camera.isModeTransitioning
            }
        }
        let exportOriginal = isLongRun && duration <= 15
            && arguments.contains("-ShotGuideUITestExportOriginal")
        let motionCapture = exportOriginal ? ActionHighMotionSampleCapture() : nil
        try motionCapture?.start()
        camera.capture()
        try await wait("cycle_\(cycle)_recording_started", timeout: 45) {
            self.camera.isRecording && self.camera.settings.mode == self.mode
        }
        let epoch = recordingEpoch()
        ownedRecordingEpoch = epoch
        await add("record_start", cycle: cycle, start: start)
        var writerReadyObservationDelay = 0.0
        if expectsPIP {
            let writerWait = ProcessInfo.processInfo.systemUptime
            try await wait("cycle_\(cycle)_writer_started", timeout: 15) {
                guard self.camera.isRecording, self.recordingEpoch() == epoch,
                      self.camera.settings.mode == self.mode else { return false }
                return await self.camera.dualPreviewService.recordingAcceptanceWriterHasStarted()
            }
            writerReadyObservationDelay = ProcessInfo.processInfo.systemUptime - writerWait
            await add("record_writer_start_delay", cycle: cycle, start: writerWait)
        }
        if isLongRun {
            let deadline = ProcessInfo.processInfo.systemUptime + duration
            phase = "cycle_\(cycle)_recording"
            while ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(for: .seconds(max(0.001, min(30, deadline - ProcessInfo.processInfo.systemUptime))))
                guard camera.isRecording, recordingEpoch() == epoch, camera.settings.mode == mode else {
                    throw error("Recording stopped before its requested wall duration")
                }
                await add("recording_heartbeat", cycle: cycle, start: start,
                    fields: CameraPerformanceProbe.environment().merging(probe.timingReadback()) { _, new in new }
                        .merging(["elapsed_seconds": String(ProcessInfo.processInfo.systemUptime - start)]) { _, new in new })
            }
        } else {
            try await Task.sleep(for: .seconds(duration))
        }
        guard camera.isRecording, recordingEpoch() == epoch, camera.settings.mode == mode else {
            throw error("Recording ended or changed its mode/epoch before stop, cycle \(cycle)")
        }
        if LaunchArguments.contains(arguments, .uiTestRecordingPreviewCadence), expectsPIP {
            await add("recording_preview_cadence", cycle: cycle, start: start,
                      fields: await camera.dualPreviewService.recordingPreviewCadenceReadback())
        }
        let stop = ProcessInfo.processInfo.systemUptime
        camera.capture()
        if let motionCapture {
            let motionResult = motionCapture.stop()
            guard motionResult.error == nil else { throw error("Motion sampling failed") }
            let motionURL = directory.appendingPathComponent("motion-samples-\(cycle).json")
            try JSONEncoder().encode(motionResult.samples).write(to: motionURL, options: .atomic)
            await add("motion_sampled", cycle: cycle, start: start,
                      fields: ["sample_count": String(motionResult.samples.count),
                               "sample_file": motionURL.lastPathComponent])
        }
        try await wait("cycle_\(cycle)_stop_to_idle", timeout: isLongRun ? 10_800 : 120) { self.ready }
        ownedRecordingEpoch = nil
        await add("record_stop_to_idle", cycle: cycle, start: stop)
        if isPerformanceSoak {
            await add("recording_frame_summary", cycle: cycle, start: start,
                fields: probe.endFrames(expectedFPS: camera.capability.activeVideoFrameRate))
        }
        try await wait("cycle_\(cycle)_new_job", timeout: 20) {
            guard let result = self.camera.recentResult,
                  let id = result.metadata["processingJobID"] else { return false }
            return id != previousJob && result.mode == self.mode && result.capturedAt >= wallStart
        }
        guard let id = camera.recentResult?.metadata["processingJobID"],
              let uuid = UUID(uuidString: id), jobIDs.insert(id).inserted else {
            throw error("Missing/duplicate processing job ID, cycle \(cycle)")
        }
        let metadata = camera.recentResult?.metadata ?? [:]
        if LaunchArguments.contains(arguments, .uiTestRecordingRealtimePiP), expectsPIP {
            await add("realtime_pip_result", cycle: cycle, start: stop,
                fields: ["composition": metadata["realtimeComposition"] ?? "missing",
                         "fallback_reason": metadata["realtimeCompositionFallbackReason"] ?? "",
                         "queue_listed": String(await CaptureProcessingQueue.shared.snapshot().contains { $0.id == "video:\(id)" }),
                         "processing_job_id": id])
        }
        // FINISH1105: a composite that waits for the user's answer is requested, not absent.
        guard !expectsPIP || metadata["compositionRequested"] == "true" || metadata["awaitsFinishApproval"] == "true"
                || LaunchArguments.contains(arguments, .uiTestRecordingOriginalsOnly) else {
            throw error("Requested PIP was absent from recording job \(id)")
        }
        // QUEUEHOLD1102: a second take while this one's export is running, as a user who keeps shooting.
        if let seconds = argument(.uiTestRecordDuringExport).flatMap(Double.init) {
            try await wait("cycle_\(cycle)_export_running", timeout: 60) { CompositedExportPause.hasPausableExport }
            try await Task.sleep(for: .seconds(2))
            let overlapStart = ProcessInfo.processInfo.systemUptime
            try await wait("cycle_\(cycle)_overlap_ready", timeout: 30) { self.ready }
            camera.capture()
            try await wait("cycle_\(cycle)_overlap_recording", timeout: 30) { self.camera.isRecording }
            try await Task.sleep(for: .seconds(seconds))
            camera.capture()
            try await wait("cycle_\(cycle)_overlap_idle", timeout: 120) { self.ready }
            await add("overlap_take_recorded", cycle: cycle, start: overlapStart)
        }
        try await wait("cycle_\(cycle)_originals_saved", timeout: isLongRun ? 14_400 : 180) {
            // IP11NIGHT1101: a graded take publishes only its graded file, so it has no originals step.
            self.probe.hasCompletedOriginalVideoJob(id) || self.probe.hasCompletedVideoJob(id)
        }
        let originals = probe.originalVideoIdentifiers(for: id)
        guard !originals.isEmpty || probe.hasCompletedVideoJob(id) else {
            throw error("No original Photos ID for \(id)")
        }
        guard !expectsPIP || originals.count >= 2 || camera.settings.outputStoragePolicy == .processedOnly else {
            throw error("Missing PIP sensor original for \(id)")
        }
        await add("record_stop_to_originals_saved", cycle: cycle, start: stop,
                  fields: ["processing_job_id": id, "original_asset_ids": originals.joined(separator: ";")],
                  completedAt: probe.originalSavedUptime(for: id))
        // LITE1103: measures Stop to saved originals; the runner ends the app before any composite.
        if LaunchArguments.contains(arguments, .uiTestRecordingOriginalsOnly) {
            let destination = directory.appendingPathComponent(id, isDirectory: true)
            try await Task.detached(priority: .utility) {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            }.value
            // HWGATE1105: Multi Camera + Horizon has no originals step; its Horizon files are the job's videos.
            let saved = originals.isEmpty ? probe.videoIdentifiers(for: id) : originals
            let assets = try await CameraLongRunAssetValidation.validate(identifiers: saved,
                expectsAudio: camera.settings.timeLapseIntervalSeconds == 0, thumbnailDirectory: destination)
            for var asset in assets {
                asset["metric"] = "saved_asset"
                asset["iteration"] = String(cycle)
                asset["processing_job_id"] = id
                if let identifier = asset["photo_library_identifier"] {
                    asset["capture_settings"] = await Self.savedCaptureSettings(identifier: identifier)
                }
                rows.append(asset)
            }
            guard assets.count == saved.count, saved.count >= 2,
                  assets.allSatisfy({ $0["validation_passed"] == "true"
                      && abs((Double($0["duration"] ?? "") ?? 0) - duration) < 5 }) else {
                throw error("Original Photos validation failed for \(id)")
            }
            assetIDs.formUnion(saved)
            await add("record_cycle_completed", cycle: cycle, start: start,
                      fields: ["processing_job_id": id, "saved_assets": String(assets.count),
                               "capture_readback": camera.captureReliabilityReadbackValue])
            return
        }
        // REC11T1004: Dual Aspect defers cropped role outputs while the camera
        // is active. Exercise the same explicit queue action as its Proceed
        // button, and keep this timing separate from automatic sensor saving.
        if mode == .dualAspect {
            try await wait("cycle_\(cycle)_foreground_job_saved", timeout: isLongRun ? 14_400 : 180) {
                self.probe.hasCompletedVideoJob(id)
            }
            let automaticallyComplete = await DeferredCaptureProcessing.shared.queueJobIsComplete(uuid)
            if !automaticallyComplete {
                try await wait("cycle_\(cycle)_derivative_queue_available", timeout: 90) {
                    if await DeferredCaptureProcessing.shared.queueJobIsComplete(uuid) { return true }
                    let queue = await DeferredCaptureProcessing.shared.queueSnapshot()
                    return queue.contains { $0.id == "video:" + id && $0.canStart }
                }
                phase = "cycle_\(cycle)_manual_derivative_queue"
                await save("running")
                let queueStart = ProcessInfo.processInfo.systemUptime
                guard try await DeferredCaptureProcessing.shared.runQueueJob(uuid, mode: .manual) else {
                    throw error("Dual Aspect queue action could not start \(id)")
                }
                await add("manual_derivative_queue", cycle: cycle, start: queueStart,
                          fields: ["processing_job_id": id, "automatic_before_queue": "false"])
            }
        }
        // FINISH1105: the take waits for the user. Ask now, answer with `-ShotGuideUITestFinishChoice`, and time the answer.
        if metadata["awaitsFinishApproval"] == "true" {
            let finishing = LaunchArguments.value(after: .uiTestFinishChoice) == "finish"
            let asked = ProcessInfo.processInfo.systemUptime
            camera.askToFinishPendingTake()
            try await wait("cycle_\(cycle)_finish_\(finishing ? "approved" : "declined")", timeout: finishing ? 3_600 : 180) {
                let done = await DeferredCaptureProcessing.shared.queueJobIsComplete(uuid)
                return done && !self.camera.isFinishingTake
            }
            let saved = probe.videoIdentifiers(for: id)
            await add("finish_choice_completed", cycle: cycle, start: asked,
                      fields: ["processing_job_id": id, "choice": finishing ? "finish" : "keep_originals",
                               "photos_ids": String(saved.count), "originals": String(originals.count)])
            assetIDs.formUnion(saved)
            await add("record_cycle_completed", cycle: cycle, start: start, fields: ["processing_job_id": id])
            return
        }
        try await finishDerivatives(uuid, expectsPIP: expectsPIP, cycle: cycle)
        let identifiers = probe.videoIdentifiers(for: id)
        // SAVEHW1101: a take graded while it recorded has one file, the final one.
        // PROBEDRV1110: a take that planned no derivative (no look, voice copy, HUD, level, aperture) has only
        // its originals in Photos; demanding a second asset failed a correct save and ended the run at cycle 0.
        let requiresDistinctDerivative = !LaunchArguments.contains(arguments, .uiTestRecordingNativeOutputOnly)
            && metadata["lutBakedLive"] != "true"
            && metadata["derivedOutputPlanned"] != "false"
        guard !identifiers.isEmpty, Set(originals).isSubset(of: Set(identifiers)),
              (!requiresDistinctDerivative || !Set(identifiers).subtracting(originals).isEmpty),
              assetsBeforeCycle.isDisjoint(with: identifiers) else {
            throw error("Missing or reused Photos assets for \(id)")
        }
        if isSingleVideoSaveBenchmark,
           LaunchArguments.contains(arguments, .uiTestRecordingNativeOutputOnly),
           (identifiers.count != 1 || Set(identifiers) != Set(originals)) {
            throw error("Plain Creator must preserve one native movie without a duplicate encode")
        }
        assetIDs.formUnion(identifiers)
        await add("record_stop_to_all_outputs_saved", cycle: cycle, start: stop,
                   fields: ["processing_job_id": id, "asset_count": String(identifiers.count),
                            "composition_requested": metadata["compositionRequested"] ?? "false",
                            "single_creator": String(camera.settings.isSingleSensorCreator),
                            "selected_aspect": camera.settings.aspectRatio.rawValue,
                            "software_aperture": String(camera.settings.softwareApertureEnabled),
                            "selected_lut": camera.editingLUTIdentifier])
        phase = "cycle_\(cycle)_photos_resource_validation"
        let inspectLook = isSingleVideoSaveBenchmark && !isLongRun && argument(.uiTestRecordingLook) != nil
            && LaunchArguments.contains(arguments, .uiTestRecordingColorEffect)
            && LaunchArguments.contains(arguments, .uiTestRecordingLookReadback)
        let destination = inspectLook
            ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            : directory.appendingPathComponent(id, isDirectory: true)
        defer { if inspectLook { try? FileManager.default.removeItem(at: destination) } }
        try await Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        }.value
        // TLAUD1110 (backlog: interval-shot probe audio expectation): a Video take with an interval records no
        // audio by design (ALL11BENCH1106), so the saved file must not be failed for the missing track.
        let expectsAudio = mode.resolvedAudioInclusion(requested: true) && camera.settings.timeLapseIntervalSeconds == 0
        // Keep the exact PhotoKit resource for an explicitly requested, short
        // stabilization comparison. Ordinary long runs remain bounded.
        let assets = isLongRun && !exportOriginal
            ? try await CameraLongRunAssetValidation.validate(identifiers: identifiers,
                expectsAudio: expectsAudio, thumbnailDirectory: destination)
            : try await probe.exportSavedAssets(to: destination, expectsAudio: expectsAudio, identifiers: identifiers)
        let names = assets.compactMap { $0["original_filename"] }
        await add("saved_asset_names", cycle: cycle, start: stop, fields: ["names": names.joined(separator: ",")])
        if mode == .dualAspect {
            // IP11NIGHT1101: saved names are now `<date>_DualAspect.mov` and `<date>_DualAspect_2.mov`.
            guard names.filter({ $0.contains("_DualAspect") }).count >= 2 else {
                throw error("Missing distinct vertical/horizontal Dual Aspect Photos roles for \(id): \(names)")
            }
        }
        if expectsPIP {
            // IP11NIGHT1101: saved names are now `<date>_Original.mov`, `<date>_Original_2.mov` and `<date>_PiP….mov`.
            let expectsOriginals = camera.settings.outputStoragePolicy == .originalAndProcessed
            guard !expectsOriginals || names.filter({ $0.contains("_Original") }).count >= 2,
                  names.contains(where: { $0.contains("_PiP") }) else {
                throw error("Missing front/back originals or PIP Photos role for \(id): \(names)")
            }
            if mode == .dualCapture && camera.settings.rideHUDEnabled {
                guard names.contains(where: { $0.contains("_PiP") && $0.contains("HUD") }) else {
                    throw error("Missing synchronized HUD/PIP Photos role for \(id)")
                }
            }
        }
        for var asset in assets {
            if inspectLook, let file = asset["file"] {
                let movie = AVURLAsset(url: destination.appendingPathComponent(file))
                let items = try await movie.load(.metadata).filter { $0.identifier == VideoEncoding.captureIdentifier }
                asset["capture_count"] = String(items.count)
                asset["capture_original"] = String(originals.contains(asset["photo_library_identifier"] ?? ""))
                if items.count == 1, let json = try await items[0].load(.stringValue),
                   let fields = VideoEncoding.captureFields(json) {
                    for key in ["lutRecipeVersion", "lutIdentifier", "lutIntensity", "lutScope", "lutApplied", "outputRole"] {
                        asset[key] = fields[key]
                    }
                }
            }
            asset["requested_hold_seconds"] = String(duration)
            asset["writer_ready_observation_delay_seconds"] = String(writerReadyObservationDelay)
            asset["metric"] = "saved_asset"
            asset["iteration"] = String(cycle)
            asset["mode"] = mode.rawValue
            asset["processing_job_id"] = id
            asset["file"] = inspectLook ? nil : id + "/" + (asset["file"] ?? "missing")
            rows.append(asset)
        }
        if isLongRun {
            guard assets.count == identifiers.count,
                  assets.allSatisfy({ asset in
                      let valid = exportOriginal
                          ? asset["decoded_frames"] == asset["nonblack_frames_sampled_luma"]
                              && (Int(asset["decoded_frames"] ?? "") ?? 0) > 0
                              && asset["pts_regressions"] == "0"
                          : asset["validation_passed"] == "true"
                      return valid && (Double(asset["duration"] ?? "") ?? 0) > 0
                  }),
                  // TLAUD1110: a Video take with an interval is compressed like Time-lapse (10 s -> 0.37 s), so its
                  // file length is not the hold time either.
                  mode == .timeLapse || camera.settings.timeLapseIntervalSeconds > 0 || assets.allSatisfy({
                      abs((Double($0["duration"] ?? "") ?? 0) - duration) < 5
                  }) else { throw error("Long recording Photos validation failed for \(id)") }
        } else {
            guard assets.count == identifiers.count else {
                throw error("Saved movie count mismatch for \(id): \(assets.count) of \(identifiers.count)")
            }
            // IP11BLACK1025: name the predicate that rejected a saved movie. Eight conditions
            // used to collapse into "decode/audio/output PTS validation failed", and a
            // dualCapture back track whose PTS matched one-to-one was reported as a PTS
            // defect when the real finding was three leading black frames.
            for asset in assets {
                if let rejection = Self.savedMovieRejection(asset, duration: duration,
                                                            writerReadyObservationDelay: writerReadyObservationDelay) {
                    throw error("Saved movie rejected for \(id) [\(asset["original_filename"] ?? "unknown")]: \(rejection)")
                }
            }
        }
        guard ready, camera.settings.mode == mode else { throw error("Preview not ready after Photos validation") }
        await add("record_cycle_completed", cycle: cycle, start: start,
                  fields: ["processing_job_id": id, "saved_assets": String(assets.count),
                           "preview_restored": "true", "capture_readback": camera.captureReliabilityReadbackValue])
    }

    /// IP11BLACK1025: return the first reason a saved movie is unacceptable, or nil.
    /// Pure so the acceptance rules can be exercised without a physical take.
    static func savedMovieRejection(
        _ asset: [String: String], duration: Double, writerReadyObservationDelay: Double
    ) -> String? {
        guard (Int(asset["decoded_frames"] ?? "") ?? 0) > 0 else { return "no decoded frame" }
        guard (Int(asset["nonblack_frames_sampled_luma"] ?? "") ?? 0) > 0 else {
            return "every sampled frame is black"
        }
        let measured = Double(asset["duration"] ?? "") ?? 0
        guard measured >= duration - 0.25 else {
            return "duration \(measured) s is shorter than the requested \(duration) s"
        }
        // Buffered source-PTS frames precede the observed writer-ready boundary. Keep that
        // measured prefix in the duration budget.
        guard measured <= duration + writerReadyObservationDelay + 1 else {
            return "duration \(measured) s exceeds the writer-ready budget of \(duration + writerReadyObservationDelay + 1) s"
        }
        guard asset["pts_regressions"] == "0" else {
            return "output PTS regressed \(asset["pts_regressions"] ?? "missing") time(s)"
        }
        guard (Int(asset["audio_samples"] ?? "") ?? 0) > 0 else { return "no audio samples" }
        guard asset["decoded_encoded_output_pts_match"] == "true" else {
            return "decoded and encoded output PTS do not match one-to-one"
        }
        guard asset["leading_gap_status"] != "invalid" else {
            return "leading edit gap is not explained by a proven leading segment"
        }
        // The black-frame verdict stays explicit. It used to be folded into
        // `leading_gap_status`, so this gate could not distinguish a leading warm-up from a
        // mid-clip content drop, and both were reported as a PTS defect.
        let blackStatus = asset["black_frame_status"] ?? "missing"
        switch blackStatus {
        case "none":
            return nil
        case "leading":
            let count = asset["decoded_leading_black_frames"] ?? "unknown"
            let positions = asset["decoded_black_frame_positions"] ?? "unknown"
            let luma = asset["decoded_darkest_frame_max_luma"] ?? "unknown"
            return "\(count) leading black frame(s) at index \(positions), darkest sampled max luma \(luma)"
        case "widespread":
            return "black frames past the head at index \(asset["decoded_black_frame_positions"] ?? "unknown")"
        default:
            return "black frame status \(blackStatus)"
        }
    }

    private func coolCamera(cycle: Int) async throws {
        let start = ProcessInfo.processInfo.systemUptime
        guard camera.pauseRecordingAcceptancePreviewForThermalHeadroom() else {
            throw error("Cannot release a busy or recording camera for thermal recovery")
        }
        try await wait("cycle_\(cycle)_thermal_cooldown", timeout: 360) {
            let thermal = ProcessInfo.processInfo.thermalState
            return !self.camera.hasActiveCaptureSession && thermal != .critical
                && (self.isLongRun || thermal != .serious)
        }
        await add("thermal_cooldown", cycle: cycle, start: start)
    }

    private func photos() async throws {
        requestedPhotoCaptures = min(100, max(1, argument(.uiTestLongRunPhotoCount).flatMap(Int.init) ?? 100))
        var settings = camera.settings
        settings.saveToPhotos = true
        settings.outputStoragePolicy = .originalAndProcessed
        settings.timerDuration = 0
        // NEXT1128: `-ShotGuideDebugHorizon` also applies to long-run photos.
        settings.horizonLockMode = LaunchArguments.contains(arguments, .debugHorizon) ? .lock360 : .off
        settings.livePhotoEnabled = false
        // IP18ALL1107: `-ShotGuideUITestPhotoCodec raw|jpeg` and `-ShotGuideUITestPhotoResolution megapixels48|...`.
        settings.photoCodec = argument(.uiTestPhotoCodec).flatMap(CapturePhotoCodec.init(rawValue:)) ?? .heif
        if let resolution = argument(.uiTestPhotoResolution).flatMap(CapturePhotoResolution.init(rawValue:)) {
            settings.photoResolution = resolution
        }
        // NATRAW1121: `-ShotGuideUITestNaturalPhoto YES|DNG|NO` (DNG also keeps the Bayer original).
        if let natural = argument(.uiTestNaturalPhoto) {
            settings.naturalPhotoChoice = natural != "NO"
            settings.naturalKeepsDNGChoice = natural == "DNG"
        }
        // NATNR1124: `-ShotGuideUITestNaturalNoiseReduction off|low|medium|high`, the menu's steps.
        if let level = argument(.uiTestNaturalNoiseReduction).flatMap(NaturalNoiseReductionLevel.init(rawValue:)) {
            settings.naturalLuminanceNRChoice = level.amount
        }
        // NATWIDE1124: `-ShotGuideUITestPhotoZoom 0.5|2|…` starts the photos on the lens for that zoom.
        if let zoom = argument(.uiTestPhotoZoom).flatMap(Double.init), zoom.isFinite, zoom > 0 {
            settings.zoomFactor = zoom
        }
        camera.applySettings(settings)
        try await wait("photo_settings_ready") { self.ready && self.camera.settings.mode == self.mode }
        // PAIDQA1120: `-ShotGuideUITestUltraWideCorrectionToggle YES|NO` changes the 0.5x correction on the
        // running camera, as the sensor menu switch does, before the first shot.
        if let value = argument(.uiTestUltraWideCorrectionToggle), value.hasPrefix("live") {
            // The pre-fix behaviour, kept for A/B: the device is changed while the session runs.
            UltraWideGeometricCorrection.setCorrectionEnabled(value == "liveYES")
            try await Task.sleep(for: .seconds(1))
        } else if let value = argument(.uiTestUltraWideCorrectionToggle) {
            var toggled = camera.settings
            toggled.ultraWideDistortionCorrectionEnabled = (value as NSString).boolValue
            camera.applySettings(toggled)
            try await Task.sleep(for: .milliseconds(300))
            try await wait("ultrawide_correction_ready") { self.ready && self.camera.settings.mode == self.mode }
        }
        let firstIndex: Int
        if let path = argument(.uiTestLongRunResumePhotoReport) {
            try await recoverInterruptedMultiPhoto(path)
            firstIndex = 1
        } else { firstIndex = 0 }
        for index in firstIndex..<requestedPhotoCaptures {
            try await wait("photo_\(index)_ready") { self.ready && self.camera.settings.mode == self.mode }
            // PHOTO24FIRST1128: `-ShotGuideUITestFirstShutterDelayMs N` waits before the first shot only.
            if index == firstIndex, let delay = argument(.uiTestFirstShutterDelayMs).flatMap(Int.init), delay > 0 {
                try await Task.sleep(for: .milliseconds(delay))
            }
            let assetsBeforeShutter = assetIDs
            let start = ProcessInfo.processInfo.systemUptime
            let capturedAfter = Date()
            camera.capture()
            freshPhotoShutters += 1
            try await wait("photo_\(index)_capture_result", timeout: 180) {
                guard let result = self.camera.recentResult else { return false }
                return result.mode == self.mode && result.kind == .photo && result.capturedAt >= capturedAfter
                    && (result.metadata["processingJobID"] != nil || (self.ready && result.savedToPhotos))
            }
            guard let captured = camera.recentResult else { throw error("New shutter has no capture result") }
            // NGT1016A: shutter-latency-only run. Records shutter-to-originals and shutter-to-ready,
            // then skips the post-processing/composition wait (that is measured elsewhere).
            if LaunchArguments.contains(arguments, .uiTestShutterOnly) {
                await add("photo_shutter_to_result", cycle: index, start: start,
                    fields: ["capture_timestamp": ISO8601DateFormatter().string(from: captured.capturedAt)])
                try await wait("photo_\(index)_shutter_only_ready", timeout: 60) { self.ready }
                await add("photo_shutter_to_ready", cycle: index, start: start)
                await add("photo_cycle_completed", cycle: index, start: start,
                    fields: ["saved_assets": "0", "ownership_kind": "shutter_only",
                             "requested_contract_completed": "false", "shutter_origin": "current_run"])
                await save("running")
                try await Task.sleep(for: .seconds(1.5))
                continue
            }
            let id: String
            let originals: [String]
            let derivatives: [String]
            let identifiers: [String]
            let pipeline: String
            var fullContractCompleted = true
            if let jobID = captured.metadata["processingJobID"] {
                guard UUID(uuidString: jobID) != nil, jobIDs.insert(jobID).inserted else {
                    throw error("Photo capture has no unique owned job ID")
                }
                id = jobID
                await save("running")
                try await wait("photo_\(index)_priority_outputs_saved", timeout: 300) {
                    self.ready && self.camera.recentResult?.metadata["processingJobID"] == id
                        && self.camera.recentResult?.metadata["processingState"] == "complete"
                }
                // Identity MultiPhoto legitimately has only per-sensor originals;
                // preserve the requested effects and verify the durable job's full contract.
                var outputReadback: DeferredPhotoProcessing.LongRunPhotoReadback?
                try await wait("photo_\(index)_composition_saved", timeout: 600) {
                    do {
                        outputReadback = try await DeferredPhotoProcessing.shared.longRunPhotoReadback(takeID: id)
                    } catch DeferredPhotoProcessingError.missingJob {
                        // NIGHT1123 (iPhone 11 Pro, Portrait x5): `removeFinishedJobs()` may reclaim a completed job
                        // whose files are all in Photos before this read. The capture result still lists the saved
                        // Photos IDs; the saved-asset checks below read those back from Photos.
                        let metadata = self.camera.recentResult?.metadata ?? [:]
                        let saved = { (key: String) in (metadata[key] ?? "").split(separator: ";").map(String.init) }
                        guard self.mode != .multiPhoto,   // Multi Photo's composition contract needs the job itself
                              metadata["processingJobID"] == id, metadata["processingState"] == "complete",
                              !saved("originalPhotoLibraryIdentifiers").isEmpty else {
                            throw self.error("Photo job \(id) is gone before its outputs were confirmed")
                        }
                        outputReadback = DeferredPhotoProcessing.LongRunPhotoReadback(
                            identifiers: Array(Set(saved("originalPhotoLibraryIdentifiers") + saved("photoLibraryIdentifiers"))).sorted(),
                            originals: saved("originalPhotoLibraryIdentifiers"), derivatives: saved("photoLibraryIdentifiers"),
                            capturedAt: self.camera.recentResult?.capturedAt ?? Date(), fullContractCompleted: true,
                            unavailableCompositionReason: nil)
                        await self.add("photo_job_reclaimed_before_readback", cycle: index, start: start,
                                  fields: ["processing_job_id": id])
                    }
                    if outputReadback != nil { return true }
                    let queue = await DeferredPhotoProcessing.shared.queueSnapshot()
                    if let item = queue.first(where: { $0.id == "photo:" + id }), item.canStart {
                        _ = try await DeferredPhotoProcessing.shared.runQueueJob(id, mode: .manual)
                    }
                    return false
                }
                let metadata = camera.recentResult?.metadata ?? [:]
                originals = (metadata["originalPhotoLibraryIdentifiers"] ?? "").split(separator: ";").map(String.init)
                derivatives = (metadata["photoLibraryIdentifiers"] ?? "").split(separator: ";").map(String.init)
                guard let outputReadback,
                      !outputReadback.identifiers.isEmpty,
                      !originals.isEmpty,
                      Set(originals + derivatives).isSubset(of: Set(outputReadback.identifiers)) else {
                    throw error("Requested photo outputs were not durably completed: \(id)")
                }
                identifiers = outputReadback.identifiers
                fullContractCompleted = outputReadback.fullContractCompleted
                pipeline = fullContractCompleted ? "durable_photo_job_full_contract"
                    : "durable_photo_job_originals_verified_composition_unavailable"
                if let reason = outputReadback.unavailableCompositionReason {
                    await add("photo_composition_unavailable", cycle: index, start: start,
                        fields: ["processing_job_id": id, "reason": reason,
                                 "requested_contract_completed": "false"])
                }
            } else {
                // Native identity Photo is already saved by capturePhoto(). The
                // correlation tag is local to this fresh shutter result, not a queue job.
                guard ready, captured.savedToPhotos,
                      let finalID = captured.metadata["photoLibraryIdentifier"], !finalID.isEmpty else {
                    throw error("Native photo did not provide its exact saved Photos ID")
                }
                id = "native-capture:" + UUID().uuidString
                guard jobIDs.insert(id).inserted else { throw error("Duplicate native shutter correlation") }
                originals = captured.metadata["nativeOriginalPhotoLibraryIdentifier"].map { [$0] } ?? [finalID]
                derivatives = [finalID]
                identifiers = Array(Set(originals + derivatives)).sorted()
                pipeline = "native_capture_result_direct_save"
            }
            guard assetsBeforeShutter.isDisjoint(with: identifiers) else { throw error("Photo capture reused another shutter's Photos ID") }
            assetIDs.formUnion(identifiers)
            await add("photo_stop_to_saved", cycle: index, start: start,
                fields: ["processing_job_id": id, "ownership_kind": pipeline,
                         "capture_timestamp": ISO8601DateFormatter().string(from: captured.capturedAt),
                         "original_asset_ids": originals.joined(separator: ";"),
                         "processed_asset_ids": derivatives.joined(separator: ";"),
                         "distinct_processed_asset_count": String(Set(derivatives).subtracting(originals).count)])
            let assets = try await CameraLongRunAssetValidation.validate(identifiers: identifiers, expectsAudio: false,
                thumbnailDirectory: directory.appendingPathComponent(id.replacingOccurrences(of: ":", with: "-"), isDirectory: true))
            guard assets.count == identifiers.count,
                  assets.allSatisfy({ $0["validation_passed"] == "true" }) else {
                throw error("Saved photo decode/metadata validation failed: \(id)")
            }
            for var asset in assets {
                asset["metric"] = "saved_asset"
                asset["processing_job_id"] = id
                asset["ownership_kind"] = pipeline
                asset["iteration"] = String(index)
                asset["mode"] = mode.rawValue
                rows.append(asset)
            }
            await add("photo_cycle_completed", cycle: index, start: start,
                fields: ["processing_job_id": id, "saved_assets": String(identifiers.count), "ownership_kind": pipeline,
                         "requested_contract_completed": String(fullContractCompleted), "shutter_origin": "current_run"])
        }
    }

    // SOAK301005: continue the exact 100-shutter plan after the first MultiPhoto
    // encountered an unsupported sequential-composition result. This verifies
    // that prior shutter's real originals; it never adds a replacement shutter.
    private func recoverInterruptedMultiPhoto(_ path: String) async throws {
        let components = path.split(separator: "/")
        guard isLongRun, mode == .multiPhoto, requestedPhotoCaptures == 33,
              components.count == 4, components[0] == "Documents", components[1] == "SOAK301005",
              UUID(uuidString: String(components[2])) != nil, components[3] == "measurements.json" else {
            throw error("Photo continuation must name one exact SOAK301005 MultiPhoto report")
        }
        let priorURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(path)
        let priorData = try await Task.detached(priority: .utility) { try Data(contentsOf: priorURL) }.value
        guard let prior = try JSONSerialization.jsonObject(with: priorData) as? [String: Any],
              prior["request_id"] as? String == requestID,
              prior["run_id"] as? String == String(components[2]), prior["mode"] as? String == "multiPhoto",
              prior["status"] as? String == "failed", prior["requested_photo_captures"] as? Int == 33,
              prior["completed_photo_captures"] as? Int == 0,
              prior["phase"] as? String == "photo_0_composition_saved",
              let priorRows = prior["measurements"] as? [[String: String]], priorRows.isEmpty,
              let priorJobs = prior["processing_job_ids"] as? [String], priorJobs.count == 1,
              let priorIDs = prior["photo_library_identifiers"] as? [String], priorIDs.count == 3 else {
            throw error("Photo continuation requires the preserved first-shutter failure and its exact three originals")
        }
        let id = priorJobs[0]
        guard UUID(uuidString: id) != nil,
              let readback = try await DeferredPhotoProcessing.shared.longRunPhotoReadback(takeID: id),
              !readback.fullContractCompleted, let reason = readback.unavailableCompositionReason,
              Set(priorIDs) == Set(readback.identifiers), readback.originals.count == 3,
              readback.derivatives.isEmpty, jobIDs.insert(id).inserted else {
            throw error("Prior MultiPhoto ownership or unsupported-composition evidence does not match")
        }
        assetIDs.formUnion(readback.identifiers)
        let start = ProcessInfo.processInfo.systemUptime
        await add("photo_composition_unavailable", cycle: 0, start: start,
            fields: ["processing_job_id": id, "reason": reason, "requested_contract_completed": "false",
                     "prior_report": path, "shutter_origin": "prior_run",
                     "capture_timestamp": ISO8601DateFormatter().string(from: readback.capturedAt)])
        let assets = try await CameraLongRunAssetValidation.validate(identifiers: readback.identifiers, expectsAudio: false,
            thumbnailDirectory: directory.appendingPathComponent(id, isDirectory: true))
        guard assets.count == 3, assets.allSatisfy({ $0["validation_passed"] == "true" }) else {
            throw error("Prior MultiPhoto originals did not pass real Photos readback")
        }
        for var asset in assets {
            asset["metric"] = "saved_asset"; asset["processing_job_id"] = id
            asset["ownership_kind"] = "prior_run_originals_verified_composition_unavailable"
            asset["iteration"] = "0"; asset["mode"] = mode.rawValue; rows.append(asset)
        }
        await add("photo_cycle_completed", cycle: 0, start: start,
            fields: ["processing_job_id": id, "saved_assets": "3", "shutter_origin": "prior_run",
                     "prior_report": path, "requested_contract_completed": "false",
                     "timing_scope": "reinspection_only_not_shutter_to_save"])
    }

    private func cleanup(_ relativePath: String) async throws {
        guard relativePath == "Documents/SOAK301005/cleanup-manifest.json" else {
            throw error("Cleanup manifest must be the explicit SOAK301005 manifest")
        }
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(relativePath)
        let data = try await Task.detached(priority: .utility) { try Data(contentsOf: url) }.value
        let manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard manifest?["request_id"] as? String == "SOAK301005",
              manifest?["all_tests_finished"] as? Bool == true,
              let expectedVideoModes = manifest?["expected_video_modes"] as? [String],
              Set(expectedVideoModes) == Set(availableModes.filter { CameraMode(rawValue: $0)?.requiresVideoRecording == true }),
              let expectedPhotoModes = manifest?["expected_photo_modes"] as? [String],
              Set(expectedPhotoModes) == Set(availableModes.filter { CameraMode(rawValue: $0)?.isPhotoMode == true }),
              let expectedPhotoTotal = manifest?["expected_photo_total"] as? Int, expectedPhotoTotal > 0,
              let runs = manifest?["runs"] as? [[String: Any]], !runs.isEmpty else {
            throw error("All-test completion and exact per-run ownership are required before deletion")
        }
        var ids = Set<String>()
        var completedVideoModes = Set<String>()
        var completedPhotoModes = Set<String>()
        var completedPhotoTotal = 0
        var readReportPaths = Set<String>()
        var unavailablePhotoJobs: [String: [String]] = [:]
        for run in runs {
            guard let path = run["report_path"] as? String,
                  path.hasPrefix("Documents/SOAK301005/"),
                  !path.contains(".."), path.hasSuffix("/measurements.json"),
                  readReportPaths.insert(path).inserted else {
                throw error("Unowned cleanup report path")
            }
            let reportURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(path)
            let reportData = try await Task.detached(priority: .utility) { try Data(contentsOf: reportURL) }.value
            guard let report = try JSONSerialization.jsonObject(with: reportData) as? [String: Any],
                  report["request_id"] as? String == "SOAK301005",
                  report["status"] as? String == "completed", report["phase"] as? String == "completed",
                  let rawMode = report["mode"] as? String, let reportMode = CameraMode(rawValue: rawMode),
                  let jobs = report["processing_job_ids"] as? [String], !jobs.isEmpty,
                  let owned = report["photo_library_identifiers"] as? [String], !owned.isEmpty,
                  let measurements = report["measurements"] as? [[String: String]] else {
                throw error("Cleanup report is incomplete or not owned")
            }
            let completionMetric: String
            let expectedCount: Int
            if reportMode.requiresVideoRecording {
                guard expectedVideoModes.contains(rawMode), completedVideoModes.insert(rawMode).inserted,
                      report["requested_record_seconds"] as? Double == 1_800,
                      report["planned_cycles"] as? Int == 1, report["completed_cycles"] as? Int == 1 else {
                    throw error("Each supported video mode must complete its actual 30-minute take")
                }
                completionMetric = "record_cycle_completed"
                expectedCount = 1
            } else {
                guard expectedPhotoModes.contains(rawMode), completedPhotoModes.insert(rawMode).inserted,
                      let count = report["requested_photo_captures"] as? Int, count > 0,
                      report["completed_photo_captures"] as? Int == count else {
                    throw error("Every photo shutter target must be complete before cleanup")
                }
                completionMetric = "photo_cycle_completed"
                expectedCount = count
                completedPhotoTotal += count
            }
            let completions = measurements.filter { $0["metric"] == completionMetric }
            guard completions.count == expectedCount,
                  Set(completions.compactMap { $0["iteration"].flatMap(Int.init) }) == Set(0..<expectedCount),
                  Set(completions.compactMap { $0["processing_job_id"] }) == Set(jobs),
                  ids.isDisjoint(with: owned) else {
                throw error("Cleanup reports have missing shutters, overlapping assets or unverified jobs")
            }
            let verified = Set(measurements.filter {
                $0["metric"] == "saved_asset" && $0["validation_passed"] == "true"
                    && jobs.contains($0["processing_job_id"] ?? "")
            }.compactMap { $0["photo_library_identifier"] })
            guard verified == Set(owned) else { throw error("Cleanup allowlist differs from validated job assets") }
            for completion in completions where completion["requested_contract_completed"] == "false" {
                guard reportMode == .multiPhoto, let id = completion["processing_job_id"],
                      measurements.contains(where: { $0["metric"] == "photo_composition_unavailable"
                          && $0["processing_job_id"] == id }) else {
                    throw error("Only the explicit unsupported MultiPhoto cases may be archived")
                }
                unavailablePhotoJobs[id] = measurements.filter {
                    $0["metric"] == "saved_asset" && $0["processing_job_id"] == id
                        && $0["validation_passed"] == "true"
                }.compactMap { $0["photo_library_identifier"] }
            }
            ids.formUnion(owned)
        }
        guard completedVideoModes == Set(expectedVideoModes),
              completedPhotoModes == Set(expectedPhotoModes), completedPhotoTotal == expectedPhotoTotal else {
            throw error("All supported video modes and the entire photo target must finish before deletion")
        }
        assetIDs = ids
        for id in unavailablePhotoJobs.keys.sorted() {
            let archived = try await DeferredPhotoProcessing.shared.archiveLongRunUnavailableComposition(
                takeID: id, expectedIdentifiers: unavailablePhotoJobs[id] ?? [])
            rows.append(["metric": "test_failure_job_archived", "processing_job_id": id,
                         "archive": archived, "original_files_preserved": "true"])
        }
        phase = "deleting_verified_test_assets"
        await save("running")
        let result = try await CameraLongRunAssetValidation.deleteVerifiedAssets(identifiers: ids.sorted())
        rows.append(result.merging(["metric": "verified_test_assets_deleted"]) { _, new in new })
        phase = "cleanup_completed"
        await save("completed")
    }

    private func finishDerivatives(_ uuid: UUID, expectsPIP: Bool, cycle: Int,
                                   explicitlyStart: Bool = false) async throws {
        let id = uuid.uuidString
        var needsExplicitStart = explicitlyStart
        var previewPaused = false
        try await wait("cycle_\(cycle)_derived_saved", timeout: isLongRun ? 14_400 : 420) {
            if await DeferredCaptureProcessing.shared.queueJobIsComplete(uuid) {
                if explicitlyStart {
                    return await DeferredCaptureProcessing.shared
                        .recordingAcceptanceCompletedPhotoIdentifiers(for: uuid) != nil
                }
                return !expectsPIP || self.probe.hasCompletedIdleVideoJob(id)
            }
            let queue = await DeferredCaptureProcessing.shared.queueSnapshot()
            guard let item = queue.first(where: { $0.id == "video:" + id }) else { return false }
            let resourceWait = item.stage == "Waiting"
                && (item.reason?.contains("resourceConstrained") == true || item.reason?.contains("thermal") == true)
            if let failure = item.reason, !resourceWait {
                throw self.error("Derivative job \(id) failed: \(failure)")
            }
            if item.canStart, resourceWait || needsExplicitStart {
                let thermal = ProcessInfo.processInfo.thermalState
                if resourceWait, !previewPaused || thermal == .critical || (!self.isLongRun && thermal == .serious) {
                    try await self.coolCamera(cycle: cycle)
                    previewPaused = true
                }
                self.phase = "cycle_\(cycle)_resource_recovery_queue"
                await self.save("running")
                let start = ProcessInfo.processInfo.systemUptime
                let started = try await DeferredCaptureProcessing.shared.runQueueJob(uuid, mode: .manual)
                needsExplicitStart = false
                await self.add("resource_recovery_queue", cycle: cycle, start: start,
                    fields: ["processing_job_id": id, "started": String(started)])
            }
            return false
        }
        if previewPaused {
            camera.resumePreview()
            try await wait("cycle_\(cycle)_preview_after_resource_recovery") { self.ready }
        }
    }
}
#endif
