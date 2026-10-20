@preconcurrency import AVFoundation
import Foundation

// MICAUTO1019: applies the Auto / All microphone choice to the single-camera Video
// session's audio input. Nothing here changes the camera session type or the video
// format, so the selected resolution and frame rate are kept on every device.
enum CaptureMicrophoneConfiguration {
    /// Configures `input` for Video mode. While AirPods (Bluetooth) or another external
    /// input owns the route, iOS ignores built-in multichannel modes, so the input stays `.none`.
    static func apply(
        _ mode: CaptureMicrophoneMode,
        cameraPosition: CameraLensPosition,
        to input: AVCaptureDeviceInput,
        externalRouteActive: Bool
    ) {
        // MICAUTO1019: AirPods/headset connected but not yet recording separately still own
        // the route; forcing the built-in mic here would be undone right away by the
        // microphone direction refresh (two route changes per graph setup).
        let audioSession = AVAudioSession.sharedInstance()
        let externalInputAvailable = (audioSession.availableInputs ?? []).contains { $0.portType != .builtInMic }
            || audioSession.currentRoute.inputs.contains { $0.portType != .builtInMic }
        guard !externalRouteActive, !externalInputAvailable else {
            input.multichannelAudioMode = .none
            CameraDiagnostics.shared.record("microphone_mode_applied", fields: [
                "requested": mode.rawValue, "applied": externalRouteActive ? "external_route" : "external_input_available"
            ])
            return
        }
        switch mode {
        case .all:
            // Stereo keeps the movie's existing 2-channel AAC writers; first-order
            // ambisonics would need 4-channel writers in Video mode.
            let stereo = input.isMultichannelAudioModeSupported(.stereo)
            let wanted: AVCaptureMultichannelAudioMode = stereo ? .stereo : .none
            if input.multichannelAudioMode != wanted { input.multichannelAudioMode = wanted }
            if stereo, input.isWindNoiseRemovalSupported, !input.isWindNoiseRemovalEnabled {
                input.isWindNoiseRemovalEnabled = true
            }
            var audioZoom = false
            if #available(iOS 26.4, *), stereo, input.isAudioZoomSupported {
                if !input.isAudioZoomEnabled { input.isAudioZoomEnabled = true }
                audioZoom = true
            }
            // All must not stay pinned to the directional pattern Auto chose earlier. A source that
            // offers a stereo pattern delivers the two-channel capture the capture-level mode asks for.
            if let selected = AVAudioSession.sharedInstance().availableInputs?
                .first(where: { $0.portType == .builtInMic })?.selectedDataSource {
                let useStereoPattern = stereo && selected.supportedPolarPatterns?.contains(.stereo) == true
                try? selected.setPreferredPolarPattern(useStereoPattern ? .stereo : nil)
            }
            CameraDiagnostics.shared.record("microphone_mode_applied", fields: [
                "requested": "all",
                "applied": stereo ? "stereo" : "mono_unsupported",
                "wind_noise_removal": String(stereo && input.isWindNoiseRemovalSupported),
                "audio_zoom": String(audioZoom)
            ])
        case .auto:
            if input.multichannelAudioMode != .none { input.multichannelAudioMode = .none }
            let source = selectBuiltInDataSource(facing: cameraPosition)
            CameraDiagnostics.shared.record("microphone_mode_applied", fields: [
                "requested": "auto",
                "camera_position": cameraPosition.rawValue,
                "applied": source ?? "system_default"
            ])
        }
    }

    /// Other modes (ambisonic capture) must not inherit the stereo pattern an earlier Video "All"
    /// take left on the shared audio session.
    static func clearStereoPattern() {
        guard let selected = AVAudioSession.sharedInstance().availableInputs?
            .first(where: { $0.portType == .builtInMic })?.selectedDataSource,
              selected.selectedPolarPattern == .stereo else { return }
        try? selected.setPreferredPolarPattern(nil)
    }

    /// Selects the built-in microphone on the side the camera faces, with a directional
    /// (cardioid) pattern when offered. Returns the selected data source name, or nil when
    /// the device does not expose a matching source (the system default is kept).
    @discardableResult
    static func selectBuiltInDataSource(facing position: CameraLensPosition) -> String? {
        let audioSession = AVAudioSession.sharedInstance()
        guard let builtIn = audioSession.availableInputs?.first(where: { $0.portType == .builtInMic }),
              let sources = builtIn.dataSources else { return nil }
        let wanted: AVAudioSession.Orientation = position == .front ? .front : .back
        guard let source = sources.first(where: { $0.orientation == wanted }) else { return nil }
        // Directional pattern for Auto: cardioid, else subcardioid (iPhone 11 Pro offers only
        // the latter). Without one, a pattern left over from All (stereo) is cleared.
        let patterns = source.supportedPolarPatterns ?? []
        let directional: AVAudioSession.PolarPattern? = patterns.contains(.cardioid) ? .cardioid
            : (patterns.contains(.subcardioid) ? .subcardioid : nil)
        let patternSettled = directional.map { source.selectedPolarPattern == $0 }
            ?? (source.selectedPolarPattern != .stereo)
        // Already selected: avoid a redundant route change (they re-trigger route observers).
        if builtIn.selectedDataSource?.dataSourceID == source.dataSourceID,
           audioSession.preferredInput?.uid == builtIn.uid, patternSettled {
            return source.dataSourceName
        }
        do {
            try source.setPreferredPolarPattern(directional)
            try builtIn.setPreferredDataSource(source)
            try audioSession.setPreferredInput(builtIn)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "microphone_data_source_failed")
            return nil
        }
        return source.dataSourceName
    }
}
