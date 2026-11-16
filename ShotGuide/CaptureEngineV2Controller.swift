@preconcurrency import AVFoundation
import CameraContracts
import CaptureEngine
import Foundation
import SingleCameraModeRuntime

/// ARCHHW1031 P2 / ENGV2HOOK01: the app side of `-CaptureEngineV2`. With the flag the new
/// `CaptureEngine` actor owns the single-camera Photo and Video preview session; without it
/// every function here returns "not claimed" and the controller runs `CameraCaptureService`
/// exactly as before.
///
/// Scope of P2: start, Photo↔Video/lens/format changes, preview binding, and (from the
/// probe) photo and movie capture saved through the existing Photos importer. Settings the
/// engine does not apply yet are either refused up front (the request stays on the current
/// service, `engine_v2_ineligible`) or recorded as requested-but-unapplied
/// (`engine_v2_unapplied_settings`), never silently dropped.
@MainActor
final class CaptureEngineV2Host {
    static let shared = CaptureEngineV2Host()

    /// Review #4: `LaunchArguments.current` is empty in a plain Release build, so a shipping app never takes
    /// the engine flag from its launch arguments.
    let isSelected = CaptureEngineSelection.usesEngineV2(arguments: LaunchArguments.current)
    let engine = CaptureEngine(diagnostics: CaptureEngineV2Diagnostics())
    let photoImporter = CameraPhotoLibraryImporter()
    /// The engine currently owns the camera.
    private(set) var owns = false
    /// A request the engine could not serve moved the camera back to the current service for
    /// the rest of this launch, so the two never fight over the device.
    private(set) var handedBack = false
    private var operation: Task<Void, Never>?
    private var generation = 0
    private var publishedGeneration = -1

    /// Every queued start or change has been applied and published.
    var isSettled: Bool { publishedGeneration == generation }

    private init() {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        if isSelected { EngineTestHooks.shared.configure(arguments: ProcessInfo.processInfo.arguments) }
        #endif
    }

    var isActive: Bool { isSelected && !handedBack }

    /// Why the engine cannot take `settings`, or nil when it can.
    nonisolated static func ineligibility(_ settings: ShotGuideCaptureSettings, lut: String) -> String? {
        switch settings.singleCameraMode {
        case .photo, .video: break
        default: return "mode_\(settings.singleCameraMode.rawValue)"
        }
        if settings.usesMultiCamSession { return "multicam" }
        if settings.horizonLockMode != .off { return "horizon_lock" }
        if lut != "identity" { return "lut_preview" }
        if settings.singleCameraMode == .photo, settings.livePhotoEnabled { return "live_photo" }
        if settings.singleCameraMode == .video, settings.hdrEnabled { return "hdr_video" }
        if settings.photoCodec == .raw { return "raw_photo" }
        // These draw from the sensor-driver frame path, which the engine does not feed yet.
        if settings.histogramEnabled || settings.zebraEnabled || settings.focusPeakingEnabled
            || settings.waveformEnabled || settings.rgbParadeEnabled || settings.vectorscopeEnabled {
            return "analysis_overlay"
        }
        if settings.softwareApertureEnabled || settings.depthMonitorEnabled { return "depth_preview" }
        return nil
    }

    nonisolated static func request(for settings: ShotGuideCaptureSettings) -> CaptureEngineRequest {
        let video = settings.singleCameraMode == .video
        let size = settings.videoResolution
        return CaptureEngineRequest(
            mode: video ? .video : .photo,
            position: settings.position == .front ? .front : .back,
            deviceID: settings.lensID,
            photoDimensions: video ? nil : EngineDimensions(width: settings.photoResolution.width, height: settings.photoResolution.height),
            // The current service treats "automatic" as 1080p.
            videoDimensions: video ? (size.width > 0 ? EngineDimensions(width: size.width, height: size.height)
                                                     : EngineDimensions(width: 1920, height: 1080)) : nil,
            frameRate: video ? max(1, Int(settings.frameRate.rounded())) : 30,
            includesAudio: video && settings.includeAudio,
            deliversFrames: CaptureEngineV2Probe.measuresFrames,
            automaticNight: settings.exposureControlMode == .automatic && !settings.focusExposureLocked
        )
    }

    /// Settings the request carries but the P2 engine does not apply, for the record.
    nonisolated static func unappliedSettings(_ settings: ShotGuideCaptureSettings) -> [String: String] {
        var fields: [String: String] = [:]
        if settings.singleCameraMode == .video {
            fields["stabilization"] = settings.stabilization.rawValue
            fields["video_codec"] = settings.videoCodec.rawValue
        }
        if abs(settings.zoomFactor - 1) > 0.001 { fields["zoom_factor"] = String(settings.zoomFactor) }
        if settings.whiteBalanceControlMode != .automatic { fields["white_balance"] = settings.whiteBalanceControlMode.rawValue }
        if settings.focusControlMode != .automatic { fields["focus"] = settings.focusControlMode.rawValue }
        if settings.exposureControlMode != .automatic { fields["exposure"] = settings.exposureControlMode.rawValue }
        return fields
    }

    /// Runs `body` after any previous engine operation, so starts and mode changes keep
    /// their order. Returns the generation so a superseded result is not published.
    func enqueue(_ body: @escaping @MainActor (Int) async -> Void) {
        generation &+= 1
        let current = generation
        let previous = operation
        owns = true
        operation = Task { @MainActor in
            await previous?.value
            await body(current)
        }
    }

    func isCurrent(_ value: Int) -> Bool { value == generation && isActive }

    func markPublished(_ value: Int) { publishedGeneration = max(publishedGeneration, value) }

    func handBack(reason: String) {
        guard !handedBack else { return }
        handedBack = true
        owns = false
        CameraDiagnostics.shared.record("engine_v2_handed_back", fields: ["reason": reason])
    }

    func stop() {
        guard owns else { return }
        owns = false
        generation &+= 1
        let previous = operation
        operation = Task { [engine] in
            await previous?.value
            await engine.stop()
        }
    }

    /// Waits for every queued engine operation (the probe and hand-back use this).
    func drain() async {
        await operation?.value
    }
}

struct CaptureEngineV2Diagnostics: EngineDiagnostics {
    func record(_ event: String, fields: [String: String]) {
        CameraDiagnostics.shared.record(event, fields: fields)
    }
}

extension CameraCaptureController {
    /// ENGV2HOOK01 (startCapture): true when the engine takes this start.
    /// `publishCapability` stores the lens/format inventory (the controller's `capability`,
    /// which mode availability and the format menus read); the current service builds it in
    /// `start`, so the engine path asks the same discovery for it.
    func captureEngineV2ClaimsStart(publishCapability: @escaping @MainActor (CaptureCapability) -> Void) -> Bool {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        CaptureEngineV2Probe.startIfRequested(camera: self)
        #endif
        let host = CaptureEngineV2Host.shared
        guard host.isActive else { return false }
        if let reason = CaptureEngineV2Host.ineligibility(settings, lut: selectedLUTIdentifier) {
            CameraDiagnostics.shared.record("engine_v2_ineligible", fields: ["reason": reason, "phase": "start"])
            host.handBack(reason: reason)
            return false
        }
        if capability == .unavailable {
            Task { @MainActor [captureService] in
                publishCapability(await captureService.discoverCapabilities())
            }
        }
        runCaptureEngineV2(settings, phase: "start")
        return true
    }

    /// ENGV2HOOK01 (applySettings): true when the engine takes a reconfiguring change. The
    /// caller stores `updated` as the controller's settings.
    func captureEngineV2ClaimsSettings(_ updated: ShotGuideCaptureSettings, requiresReconfiguration: Bool) -> Bool {
        let host = CaptureEngineV2Host.shared
        guard host.isActive, host.owns, requiresReconfiguration else { return false }
        if let reason = CaptureEngineV2Host.ineligibility(updated, lut: selectedLUTIdentifier) {
            CameraDiagnostics.shared.record("engine_v2_ineligible", fields: ["reason": reason, "phase": "settings"])
            handCaptureEngineV2Back(reason: reason)
            return true
        }
        runCaptureEngineV2(updated, phase: "settings")
        return true
    }

    /// ENGV2HOOK01 (updateSinglePreviewBinding): nil when the current service binds.
    func captureEngineV2BindPreview(
        _ reference: CameraNativePreviewLayerReference
    ) async -> SingleCameraNativePreviewBinding.Outcome? {
        let host = CaptureEngineV2Host.shared
        guard host.isActive, host.owns else { return nil }
        guard reference.binding.isCurrent(reference.request) else { return .superseded }
        if reference.request.session == nil {
            await host.engine.detachPreview(reference.layer)
            return .detached
        }
        let attached = await host.engine.attachPreview(reference.layer)
        guard reference.binding.isCurrent(reference.request) else {
            await host.engine.detachPreview(reference.layer)
            return .superseded
        }
        return attached ? .attached : .notReady
    }

    /// ENGV2HOOK01 (stop, suspendForBackground).
    func captureEngineV2Stop() {
        CaptureEngineV2Host.shared.stop()
    }

    private func runCaptureEngineV2(_ target: ShotGuideCaptureSettings, phase: String) {
        let host = CaptureEngineV2Host.shared
        let request = CaptureEngineV2Host.request(for: target)
        let unapplied = CaptureEngineV2Host.unappliedSettings(target)
        if !unapplied.isEmpty {
            CameraDiagnostics.shared.record("engine_v2_unapplied_settings", fields: unapplied)
        }
        host.enqueue { [weak self] generation in
            do {
                let report = try await host.engine.apply(request)
                guard let self, host.isCurrent(generation) else { return }
                host.markPublished(generation)
                self.captureEngineV2PublishReady(mode: target.mode, fields: [
                    "phase": phase,
                    "engine_change": report.change,
                    "engine_total_ms": String(format: "%.1f", report.totalMilliseconds),
                    "active_format": report.state.activeFormat,
                    "photo_size_limited_by_device": String(report.state.photoSizeLimitedByDevice)
                ])
            } catch {
                CameraDiagnostics.shared.record("engine_v2_apply_failed", fields: [
                    "phase": phase, "error": String(describing: error)
                ])
                guard let self, host.isCurrent(generation) else { return }
                self.handCaptureEngineV2Back(reason: "apply_failed")
            }
        }
    }

    /// Stops the engine and restarts the camera on the current service with the current
    /// settings. The engine never runs again in this launch.
    private func handCaptureEngineV2Back(reason: String) {
        let host = CaptureEngineV2Host.shared
        host.stop()
        host.handBack(reason: reason)
        Task { @MainActor [weak self] in
            await host.drain()
            guard let self else { return }
            self.stop()
            self.start()
        }
    }
}
