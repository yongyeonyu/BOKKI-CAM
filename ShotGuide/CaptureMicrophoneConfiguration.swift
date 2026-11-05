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
            hasAux: inputs.contains(where: isExternalWired),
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
        // AVCaptureSession carries exactly one audio input, so only the built-in
        // pair can be combined: `.stereo` is the front + rear array. An AirPods
        // or aux route asked to combine with the system input is honoured as a
        // single input; the diagnostic says so instead of pretending.
        let isBuiltInRoute = resolution.kind == .front || resolution.kind == .back
        let enhancedApplied = resolution.enhanced && isBuiltInRoute
            && input.isMultichannelAudioModeSupported(.stereo)
        var appliedPattern: AVAudioSession.PolarPattern?

        // The preferred input is what actually moves the route. Writing it when
        // it is already correct is what used to re-trigger the route observer,
        // so every write here is guarded by a comparison. While AirPods are
        // recording on their own they own the route; moving it would fight them.
        //
        // MICRES1026D: the pattern is passed down instead of being repaired
        // afterwards. `selectedDataSource` is nil until a route settles, so the
        // old "if a directional pattern survived, switch it to stereo" step
        // silently did nothing on the first take after a fresh session — the
        // file came out mono while the diagnostic claimed enhanced. One call,
        // one decision, no window for the two to disagree.
        if !externalRouteActive {
            appliedPattern = applyPreferredInput(
                for: resolution.kind,
                inventory: inventory,
                prefersStereoPattern: enhancedApplied,
                audioSession: audioSession
            )
        }

        let wanted: AVCaptureMultichannelAudioMode = enhancedApplied ? .stereo : .none
        if input.multichannelAudioMode != wanted { input.multichannelAudioMode = wanted }
        if enhancedApplied, input.isWindNoiseRemovalSupported, !input.isWindNoiseRemovalEnabled {
            input.isWindNoiseRemovalEnabled = true
        }
        if enhancedApplied, #available(iOS 26.4, *), input.isAudioZoomSupported,
           !input.isAudioZoomEnabled {
            input.isAudioZoomEnabled = true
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
            "multichannel_mode": String(input.multichannelAudioMode.rawValue),
            // The pattern the route was given, so a mono file with a stereo
            // request is visible here instead of only in the recorded asset.
            "polar_pattern": appliedPattern?.rawValue ?? "unset"
        ])
        return resolution
    }

    private static func applyPreferredInput(
        for kind: MicrophoneRouteKind,
        inventory: MicrophoneInputInventory,
        prefersStereoPattern: Bool,
        audioSession: AVAudioSession
    ) -> AVAudioSession.PolarPattern? {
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
            return nil
        case .aux:
            for port in [AVAudioSession.Port.usbAudio, .headsetMic, .lineIn] {
                if inputs.contains(where: { $0.portType == port }) {
                    prefer(port, port.rawValue)
                    break
                }
            }
            return nil
        case .front, .back:
            // The side comes from the policy; the pattern comes from whether the
            // decision is the enhanced pair or a single directional microphone.
            return selectBuiltInDataSource(
                facing: kind == .front ? .front : .back,
                prefersStereoPattern: prefersStereoPattern
            ).pattern
        case .system:
            // System means "whatever the OS picks". Releasing the preference is
            // the honest way to say that, and it cannot fight itself.
            if audioSession.preferredInput != nil { try? audioSession.setPreferredInput(nil) }
            return nil
        }
    }

    /// EXTMIC1104: a wired input keeps its own channels. iOS may open a stereo USB
    /// microphone as one channel, and the capture output and the movie follow what
    /// the session reports, so ask for two whenever the hardware really has two.
    /// A mono input is left alone. Guarded by the stored preference, so the route
    /// change this write can cause does not write it again.
    static func requestStereoFromExternalInput(
        audioSession: AVAudioSession = .sharedInstance()
    ) {
        guard audioSession.currentRoute.inputs.contains(where: isExternalWired),
              audioSession.maximumInputNumberOfChannels >= 2,
              audioSession.preferredInputNumberOfChannels != 2 else { return }
        do {
            try audioSession.setPreferredInputNumberOfChannels(2)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "external_mic_channels_failed")
        }
        CameraDiagnostics.shared.record("external_mic_channels_requested", fields: routeReadback(audioSession))
    }

    static func isExternalWired(_ port: AVAudioSessionPortDescription) -> Bool {
        port.portType == .usbAudio || port.portType == .headsetMic || port.portType == .lineIn
    }

    /// What the route really offers, for the logs. Port names can carry personal
    /// names, so only types and channel counts are written.
    static func routeReadback(
        _ audioSession: AVAudioSession = .sharedInstance()
    ) -> [String: String] {
        [
            "inputs": audioSession.currentRoute.inputs
                .map { "\($0.portType.rawValue):\($0.channels?.count ?? 0)" }.joined(separator: ","),
            "available_inputs": (audioSession.availableInputs ?? [])
                .map(\.portType.rawValue).joined(separator: ","),
            "preferred_input": audioSession.preferredInput?.portType.rawValue ?? "none",
            "input_channels": String(audioSession.inputNumberOfChannels),
            "max_input_channels": String(audioSession.maximumInputNumberOfChannels),
            "preferred_input_channels": String(audioSession.preferredInputNumberOfChannels),
            "sample_rate": String(audioSession.sampleRate),
            "category": audioSession.category.rawValue,
            "mode": audioSession.mode.rawValue
        ]
    }

    /// Other modes (ambisonic capture) must not inherit the stereo pattern an earlier Video "All"
    /// take left on the shared audio session.
    static func clearStereoPattern() {
        guard let selected = AVAudioSession.sharedInstance().availableInputs?
            .first(where: { $0.portType == .builtInMic })?.selectedDataSource,
              selected.selectedPolarPattern == .stereo else { return }
        try? selected.setPreferredPolarPattern(nil)
    }

    /// What a built-in data-source selection asked for and what the device reports.
    struct BuiltInSelection {
        var sourceName: String?
        /// The pattern this call asked for. `nil` means "no directional pattern
        /// available, so leave the source alone".
        var pattern: AVAudioSession.PolarPattern?
        /// Read back from the source after the write. This is the field that
        /// tells mono from stereo in a receipt: `selectedDataSource` can be nil
        /// while a route settles, but a source object held here is not.
        var readback: AVAudioSession.PolarPattern?
    }

    /// Selects the built-in microphone on the side the camera faces and applies the
    /// pattern that side's role needs: `.stereo` when the decision is the enhanced
    /// front + rear pair, otherwise the directional (cardioid, else subcardioid)
    /// pattern the single-mic modes have always used.
    ///
    /// MICRES1026D: the pattern is a parameter, not a follow-up repair. The previous
    /// shape asked for a directional pattern here and then tried to switch it to
    /// stereo by reading `selectedDataSource` — which is nil until a route settles —
    /// so the first take after a fresh session recorded mono while the diagnostic
    /// reported the enhanced pair.
    @discardableResult
    static func selectBuiltInDataSource(
        facing position: CameraLensPosition,
        prefersStereoPattern: Bool = false
    ) -> BuiltInSelection {
        let audioSession = AVAudioSession.sharedInstance()
        guard let builtIn = audioSession.availableInputs?.first(where: { $0.portType == .builtInMic }),
              let sources = builtIn.dataSources else { return BuiltInSelection() }
        let wanted: AVAudioSession.Orientation = position == .front ? .front : .back
        guard let source = sources.first(where: { $0.orientation == wanted }) else {
            return BuiltInSelection()
        }
        let patterns = source.supportedPolarPatterns ?? []
        let supported = patterns.compactMap(Self.polarPattern(from:))
        let target = MicrophoneRoutePolicy.polarPattern(
            prefersStereo: prefersStereoPattern,
            supported: supported
        ).flatMap(Self.avPattern(from:))
        let patternSettled = target.map { source.selectedPolarPattern == $0 }
            ?? (source.selectedPolarPattern != .stereo)
        // Already selected: avoid a redundant route change (they re-trigger route observers).
        if builtIn.selectedDataSource?.dataSourceID == source.dataSourceID,
           audioSession.preferredInput?.uid == builtIn.uid, patternSettled {
            return BuiltInSelection(
                sourceName: source.dataSourceName,
                pattern: target,
                readback: source.selectedPolarPattern
            )
        }
        do {
            try source.setPreferredPolarPattern(target)
            try builtIn.setPreferredDataSource(source)
            try audioSession.setPreferredInput(builtIn)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "microphone_data_source_failed")
            return BuiltInSelection(sourceName: nil, pattern: target, readback: nil)
        }
        return BuiltInSelection(
            sourceName: source.dataSourceName,
            pattern: target,
            readback: source.selectedPolarPattern
        )
    }

    /// Bridges the policy's pattern vocabulary to `AVAudioSession` so the
    /// decision itself can live in a tested pure function.
    static func polarPattern(from pattern: AVAudioSession.PolarPattern) -> MicrophonePolarPattern? {
        switch pattern {
        case .stereo: return .stereo
        case .cardioid: return .cardioid
        case .subcardioid: return .subcardioid
        case .omnidirectional: return .omnidirectional
        default: return nil
        }
    }

    static func avPattern(from pattern: MicrophonePolarPattern) -> AVAudioSession.PolarPattern? {
        switch pattern {
        case .stereo: return .stereo
        case .cardioid: return .cardioid
        case .subcardioid: return .subcardioid
        case .omnidirectional: return .omnidirectional
        }
    }
}
