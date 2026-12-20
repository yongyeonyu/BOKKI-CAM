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
import class MultiPhotoModeRuntime.PhotoResolutionProbeSession
import struct MultiPhotoModeRuntime.PhotoResolutionProbeReport
import class MultiPhotoModeRuntime.DistortionVariantProbeSession
import struct MultiPhotoModeRuntime.DistortionVariantReport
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

// REFACTOR1117: action, LUT-shot, torch, Dual Aspect lens and distortion probes, moved unchanged out of
// CameraCaptureController+PerformanceProbe.swift. Debug and acceptance builds only.
#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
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

    // PAIR1215: inspect the resources Photos actually returned. Do not copy pixels,
    // location, dates, filenames or asset identifiers into the handoff report.
    private func lookPairReadback(_ assets: [[String: String]], in folder: URL) throws -> [[String: String]] {
        var rows: [[String: String]] = []
        var rawKey = ""
        var recipeKeys: [String] = []
        for asset in assets {
            let file = asset["file"] ?? ""
            let url = folder.appendingPathComponent(file)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] else {
                throw NSError(domain: "PAIR1215.exif", code: 1)
            }
            let type = (CGImageSourceGetType(source) as String?) ?? "unknown"
            if url.pathExtension.lowercased() == "dng" || type == "com.adobe.raw-image" {
                rawKey = RawDevelopHandover.captureKey(
                    dateTimeOriginal: exif[kCGImagePropertyExifDateTimeOriginal] as? String,
                    subsecond: exif[kCGImagePropertyExifSubsecTimeOriginal].map { String(describing: $0) })
                rows.append(["role": "dng", "type": type])
                continue
            }
            let original = asset["original_filename"]?.contains("_Original_") == true
            var row = ["role": original ? "original" : "processed", "type": type]
            let comment = exif[kCGImagePropertyExifUserComment] as? String ?? ""
            if let recipe = RawDevelopHandover.recipe(fromComment: comment) {
                recipeKeys.append(recipe.captureKey)
                row["engine"] = recipe.engine
                row["author"] = recipe.author.rawValue
                row["ev"] = String(recipe.exposureEV)
                row["stack"] = recipe.stackMode
                row["frames"] = String(recipe.stackedFrameCount)
                row["lutIdentifier"] = recipe.lutIdentifier
                if recipe.lutIdentifier != nil { row["lutIntensity"] = String(recipe.lutIntensity) }
            } else if comment.hasPrefix("BOKKI CAM;") {
                let keys = ["lutRecipeVersion", "lutIdentifier", "lutIntensity", "lutScope", "lutApplied", "outputRole"]
                for part in comment.split(separator: ";") {
                    let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    guard pair.count == 2, keys.contains(String(pair[0])) else { continue }
                    guard row.updateValue(String(pair[1]), forKey: String(pair[0])) == nil else {
                        throw NSError(domain: "PAIR1215.duplicate", code: 1)
                    }
                }
            }
            rows.append(row)
        }
        if let index = rows.firstIndex(where: { $0["role"] == "dng" }) {
            rows[index]["matches"] = String(!rawKey.isEmpty && recipeKeys.count == 2
                && recipeKeys.allSatisfy { $0 == rawKey })
            let ids = assets.compactMap { $0["photo_library_identifier"] }
            let saved = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            let dates = (0..<saved.count).compactMap { saved.object(at: $0).creationDate }.sorted()
            if dates.count == 3, let first = dates.first, let last = dates.last {
                rows[index]["sameCaptureTime"] = String(last.timeIntervalSince(first) < 1)
            }
        }
        return rows
    }

    /// LUTSHOT1101 (device check, colour-checker tuning): Photo mode, back wide camera; for each look
    /// in `-ShotGuideUITestLUTShots <id,id,…|all>` select it, shoot one still, wait until Photos has
    /// the saved result, then copy every saved file to `Documents/LUTSHOT1101/<run>/` with a
    /// `shots.json` index (look, file, size). Stamp/face/sensor follow the current settings.
    func runLUTShotProbe() async {
        let creatorFilter = ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestCreatorFilter")
        let resultURL = URL.documentsDirectory.appendingPathComponent("CreatorFilterStatus.txt")
        func reportCreator(_ state: String) {
            if creatorFilter { try? Data(state.utf8).write(to: resultURL, options: .atomic) }
        }
        if creatorFilter {
            guard LaunchArguments.has(.uiTestNoPreferencePersistence), LaunchArguments.has(.uiTestIsolatePendingWork),
                  LaunchArguments.value(after: .uiTestLUTShots) == "shotguide-golden_years_film",
                  LaunchArguments.value(after: .uiTestRecordingLUTIntensity) == "0.8",
                  LaunchArguments.value(after: .uiTestPhotoCodec) == "heif",
                  LaunchArguments.value(after: .uiTestNaturalPhoto) == "NO" else { return }
            reportCreator("starting")
        }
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
            // PHOTO48FIRST1126: a graded Video take, then a plain still. The take leaves its own bake answer on the
            // service while Photo's stays "no", so the shutter must not rebuild (`photo_shutter_configuration`).
            if let value = LaunchArguments.value(after: .uiTestShotAfterTake) {
                let look = value.hasPrefix("shotguide-") ? value : "shotguide-" + value
                selectEditingLUT("identity")
                try await Task.sleep(for: .seconds(2))
                for step in ["before_take", "after_take"] {
                    if step == "after_take" {
                        setMode(.video)
                        try await wait("video") { ready() && settings.mode == .video }
                        selectEditingLUT(look)
                        try await Task.sleep(for: .seconds(2))
                        try await wait("video_ready") { ready() }
                        capture()
                        try await wait("take_started") { isRecording }
                        try await Task.sleep(for: .seconds(3))
                        capture()
                        try await wait("take_stopped", timeout: 120) { !isRecording && ready() }
                        selectEditingLUT("identity")
                        try await Task.sleep(for: .seconds(2))
                        setMode(.photo)
                        try await wait("photo_again") { ready() && settings.mode == .photo }
                        try await Task.sleep(for: .seconds(3))
                    }
                    try await wait("ready_\(step)") { ready() }
                    let before = probe.savedIdentifiers
                    let expected = expectedPhotoBakesEffects
                    capturePhoto()
                    try await wait("saved_\(step)", timeout: 180) { ready() && probe.savedCount > before.count }
                    try await Task.sleep(for: .seconds(2))
                    let shotDirectory = directory.appendingPathComponent(step, isDirectory: true)
                    try FileManager.default.createDirectory(at: shotDirectory, withIntermediateDirectories: true)
                    let assets = try await probe.exportSavedAssets(to: shotDirectory, expectsAudio: false,
                        identifiers: Array(probe.savedIdentifiers.subtracting(before)))
                    rows.append(["look": step, "expected_bakes": String(expected),
                                 "files": assets.compactMap { $0["file"] }.joined(separator: ",")])
                    save("running")
                }
                save("completed")
                return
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
            // A single explicitly configured pair uses the same shutter and queue as the app.
            if let value = LaunchArguments.value(after: .uiTestRecordingLUTIntensity) {
                guard LaunchArguments.has(.uiTestNoPreferencePersistence),
                      let amount = Double(value), amount.isFinite, amount > 0, amount <= 1,
                      looks.count == 1, let id = looks.first, id != "identity",
                      availableLUTs.contains(where: { $0.id == id && !$0.isUserImported }),
                      let codec = LaunchArguments.value(after: .uiTestPhotoCodec).flatMap(CapturePhotoCodec.init(rawValue:)),
                      codec != .raw else { throw NSError(domain: "PAIR1215.arguments", code: 1) }
                let natural = LaunchArguments.value(after: .uiTestNaturalPhoto) == "DNG"
                var request = settings
                request.photoCodec = codec
                request.photoResolution = .megapixels12
                request.naturalPhotoChoice = natural
                request.naturalKeepsDNGChoice = natural
                request.photoPNGChoice = false
                request.outputStoragePolicy = .originalAndProcessed
                request.locationTaggingEnabled = false
                request.photoStampCamera = false
                request.photoStampDate = false
                request.photoStampPlace = false
                request.livePhotoEnabled = false
                request.timerDuration = 0
                request.photoIntervalChoice = nil
                request.saveToPhotos = true
                applySettings(request)
                try await wait("pair_settings") { ready() && settings.photoCodec == codec }
                setLUTEditingTarget(.all)
                selectEditingLUT(id)
                setEditingLUTIntensity(amount)
                try await Task.sleep(for: .milliseconds(600))
                try await wait("pair_ready") { ready() }
                let before = probe.savedIdentifiers
                if creatorFilter { BokkiCreatorStore.beginFilterProbe() }
                let start = Date()
                capturePhoto()
                try await wait("pair_saved", timeout: 120) {
                    guard ready() else { return false }
                    if probe.savedIdentifiers.subtracting(before).count >= (natural ? 3 : 2) { return true }
                    // If Natural fell back to ordinary HEIC, report the actual resources instead of timing out.
                    guard let shot = recentResult, shot.capturedAt >= start else { return false }
                    return shot.metadata["processingState"] == "complete"
                }
                var fresh = probe.savedIdentifiers.subtracting(before)
                if let shot = recentResult, shot.capturedAt >= start {
                    for key in ["originalPhotoLibraryIdentifiers", "photoLibraryIdentifiers"] {
                        fresh.formUnion((shot.metadata[key] ?? "").split(separator: ";").map(String.init))
                    }
                }
                if creatorFilter {
                    reportCreator("captured")
                    reportCreator(try await BokkiCreatorStore.probeFilterHandoff(since: start))
                    return
                }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(runID, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                defer { try? FileManager.default.removeItem(at: folder) }
                let assets = try await probe.exportSavedAssets(to: folder, expectsAudio: false,
                    identifiers: Array(fresh))
                rows = try lookPairReadback(assets, in: folder)
                save("completed")
                return
            }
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
            if creatorFilter { reportCreator("failed"); return }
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

    /// PHOTORES1119: largest photo per rear lens in a multi-camera session and through the rear virtual
    /// camera, written to `Documents/PHOTORES1119/resolution.json`. The app's camera is stopped while the
    /// probe captures; no photo is saved.
    func runPhotoResolutionProbe() async {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PHOTORES1119", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func save(_ report: PhotoResolutionProbeReport) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try? encoder.encode(report).write(to: directory.appendingPathComponent("resolution.json"), options: .atomic)
        }
        save(PhotoResolutionProbeReport(state: "waiting_for_camera", deviceModel: LensDistortionDeviceModel.current))
        for _ in 0..<100 where !hasActiveCaptureSession { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(3))
        // stop() cancels this probe's task, so the captures must not inherit that cancellation.
        stop()
        let report = await Task.detached { () -> PhotoResolutionProbeReport in
            try? await Task.sleep(for: .seconds(2))
            return await PhotoResolutionProbeSession(saveDirectory: directory).measure()
        }.value
        save(report)
        CameraDiagnostics.shared.record("photo_resolution_probe_finished", fields: [
            "state": report.state,
            "captures": report.captures.map { capture in
                capture.requestedMaxPhoto + "=" + capture.photos.map { "\($0.sourceDeviceType):\($0.imagePixels ?? "?")" }
                    .joined(separator: "|")
            }.joined(separator: ",")
        ])
        start()
    }

    /// GDC1120: four ultra-wide photos with the device's geometric and the output's content-aware distortion correction
    /// on and off, written to `Documents/GDC1120/`. The app's camera is stopped while they are taken; nothing is saved to Photos.
    func runDistortionVariantProbe() async {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GDC1120", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func save(_ report: DistortionVariantReport) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try? encoder.encode(report).write(to: directory.appendingPathComponent("variants.json"), options: .atomic)
        }
        save(DistortionVariantReport(deviceModel: LensDistortionDeviceModel.current))
        for _ in 0..<100 where !hasActiveCaptureSession { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(3))
        stop()
        let report = await Task.detached { () -> DistortionVariantReport in
            try? await Task.sleep(for: .seconds(5))
            return await DistortionVariantProbeSession().measure(saveDirectory: directory)
        }.value
        save(report)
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
#endif
