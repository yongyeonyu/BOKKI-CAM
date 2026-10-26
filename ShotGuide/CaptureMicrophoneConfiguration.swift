@preconcurrency import AVFoundation
import Foundation
import VideoModes

// MICAUTO1019: applies the microphone choice to the single-camera session's audio
// input. Nothing here changes the camera session type or the video format, so the
// selected resolution and frame rate are kept on every device.
//
// MICROUTE1026C: the decision now comes from `MicrophoneRoutePolicy` — one pure
// answer per (mode, camera side, inventory) — instead of being re-derived from
// whatever `AVAudioSession` reported at the instant of each refresh. That is what
// made Video-mode entry alternate between the system and the rear microphone.
enum CaptureMicrophoneConfiguration {
    /// What the device offers, read once per decision.
    static func inventory(
        from audioSession: AVAudioSession = .sharedInstance()
    ) -> MicrophoneInputInventory {
        let inputs = audioSession.availableInputs ?? []
        let builtIn = inputs.first { $0.portType == .builtInMic }
        let orientations = Set((builtIn?.dataSources ?? []).compactMap(\.orientation))
        return MicrophoneInputInventory(
            hasAirPods: inputs.contains {
                $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE
            },
            hasAux: inputs.contains {
                $0.portType == .usbAudio || $0.portType == .headsetMic || $0.portType == .lineIn
            },
            hasBuiltInFront: orientations.contains(.front),
            hasBuiltInBack: orientations.contains(.back),
            hasSystemBuiltIn: builtIn != nil
        )
    }

    /// Resolves and applies the route. Returns the resolution so the caller can
    /// latch it and record it.
    @discardableResult
    static func apply(
        _ mode: CaptureMicrophoneMode,
        cameraPosition: CameraLensPosition,
        to input: AVCaptureDeviceInput,
        sessionKind: MicrophoneSessionKind = .single,
        externalRouteActive: Bool = false,
        audioSession: AVAudioSession = .sharedInstance()
    ) -> MicrophoneRouteResolution {
        let inventory = inventory(from: audioSession)
        let resolution = MicrophoneRoutePolicy.resolve(
            requested: mode.requestedRoute,
            cameraPosition: cameraPosition == .front ? .front : .back,
            inventory: inventory,
            sessionKind: sessionKind
        )
        // The preferred input is what actually moves the route. Writing it when
        // it is already correct is what used to re-trigger the route observer,
        // so every write here is guarded by a comparison. While AirPods are
        // recording on their own they own the route; moving it would fight them.
        if !externalRouteActive {
            applyPreferredInput(for: resolution.kind, inventory: inventory, audioSession: audioSession)
        }

        // AVCaptureSession carries exactly one audio input, so only the built-in
        // pair can be combined: `.stereo` is the front + rear array. An AirPods
        // or aux route asked to combine with the system input is honoured as a
        // single input; the diagnostic says so instead of pretending.
        let isBuiltInRoute = resolution.kind == .front || resolution.kind == .back
        let enhancedApplied = resolution.enhanced && isBuiltInRoute
            && input.isMultichannelAudioModeSupported(.stereo)
        let wanted: AVCaptureMultichannelAudioMode = enhancedApplied ? .stereo : .none
        if input.multichannelAudioMode != wanted { input.multichannelAudioMode = wanted }
        if enhancedApplied, input.isWindNoiseRemovalSupported, !input.isWindNoiseRemovalEnabled {
            input.isWindNoiseRemovalEnabled = true
        }
        if enhancedApplied, #available(iOS 26.4, *), input.isAudioZoomSupported,
           !input.isAudioZoomEnabled {
            input.isAudioZoomEnabled = true
        }
        // A directional pattern left over from a previous single-mic choice must
        // not survive an enhanced selection.
        if enhancedApplied,
           let selected = audioSession.availableInputs?
            .first(where: { $0.portType == .builtInMic })?.selectedDataSource,
           selected.supportedPolarPatterns?.contains(.stereo) == true,
           selected.selectedPolarPattern != .stereo {
            try? selected.setPreferredPolarPattern(.stereo)
        }
        CameraDiagnostics.shared.record("microphone_mode_applied", fields: [
            "requested": mode.rawValue,
            "camera_position": cameraPosition.rawValue,
            "route": resolution.kind.rawValue,
            "reason": resolution.reason,
            "enhanced_requested": String(resolution.enhanced),
            "enhanced_applied": String(enhancedApplied),
            "enhanced_inputs": resolution.enhancedInputs.map(\.rawValue).joined(separator: "+"),
            "session_kind": sessionKind.rawValue,
            "inventory": inventory.readbackValue,
            "multichannel_mode": String(input.multichannelAudioMode.rawValue)
        ])
        return resolution
    }

    private static func applyPreferredInput(
        for kind: MicrophoneRouteKind,
        inventory: MicrophoneInputInventory,
        audioSession: AVAudioSession
    ) {
        let inputs = audioSession.availableInputs ?? []
        func prefer(_ port: AVAudioSession.Port, _ reason: String) {
            guard let match = inputs.first(where: { $0.portType == port }),
                  audioSession.preferredInput?.uid != match.uid else { return }
            try? audioSession.setPreferredInput(match)
            CameraDiagnostics.shared.record("microphone_preferred_input", fields: [
                "port": reason,
                "uid_match": String(audioSession.preferredInput?.uid == match.uid)
            ])
        }
        switch kind {
        case .airPods:
            if let match = inputs.first(where: {
                $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE
            }), audioSession.preferredInput?.uid != match.uid {
                try? audioSession.setPreferredInput(match)
                CameraDiagnostics.shared.record("microphone_preferred_input", fields: ["port": "airpods"])
            }
        case .aux:
            for port in [AVAudioSession.Port.usbAudio, .headsetMic, .lineIn] {
                if inputs.contains(where: { $0.portType == port }) {
                    prefer(port, port.rawValue)
                    return
                }
            }
        case .front, .back:
            // Keeps the directional (cardioid) pattern the single-mic modes have
            // always used; only the choice of side comes from the policy.
            selectBuiltInDataSource(facing: kind == .front ? .front : .back)
        case .system:
            // System means "whatever the OS picks". Releasing the preference is
            // the honest way to say that, and it cannot fight itself.
            if audioSession.preferredInput != nil { try? audioSession.setPreferredInput(nil) }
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
