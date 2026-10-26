/// MICROUTE1026C: which microphone the app should be listening to, decided once
/// from data instead of re-decided on every route refresh.
///
/// The reported symptom was a Video-mode entry where the microphone alternated
/// between "system" and "rear". Nothing was choosing a route and holding it:
/// every refresh (`startSingleSession`, `configureSession`, the AVAudioSession
/// route observer, the waveform wiring) recomputed a preference from whatever
/// `AVAudioSession` happened to report at that instant, and each write could
/// itself trigger a route change that fed the next refresh. The label then
/// followed the transient `selectedDataSource`, which is nil until the route
/// settles — "System Microphone" one frame, "Rear Microphone" the next.
///
/// This policy has no side effects. Given the requested mode and the inputs the
/// device actually offers, it returns the one route to use, so the caller can
/// apply it idempotently and stop asking.
public enum MicrophoneRouteKind: String, Sendable, CaseIterable {
    /// Built-in microphone on the side the front camera faces.
    case front
    /// Built-in microphone on the side the rear camera faces.
    case back
    /// Any microphone that is neither the front nor the rear built-in source.
    case system
    /// AirPods (or another Bluetooth headset) microphone.
    case airPods
    /// Wired external microphone: Lightning/USB-C, headset jack, USB audio.
    case aux
}

/// What the device offers right now. Built once per resolution, never re-read
/// mid-decision.
public struct MicrophoneInputInventory: Equatable, Sendable {
    public var hasAirPods: Bool
    public var hasAux: Bool
    public var hasBuiltInFront: Bool
    public var hasBuiltInBack: Bool
    /// A built-in microphone exists but exposes no directional data source, so
    /// it can only be addressed as "system".
    public var hasSystemBuiltIn: Bool

    public init(
        hasAirPods: Bool = false,
        hasAux: Bool = false,
        hasBuiltInFront: Bool = false,
        hasBuiltInBack: Bool = false,
        hasSystemBuiltIn: Bool = false
    ) {
        self.hasAirPods = hasAirPods
        self.hasAux = hasAux
        self.hasBuiltInFront = hasBuiltInFront
        self.hasBuiltInBack = hasBuiltInBack
        self.hasSystemBuiltIn = hasSystemBuiltIn
    }

    /// A device with one built-in microphone array and no accessories.
    public static func builtInOnly(front: Bool = true, back: Bool = true) -> Self {
        .init(
            hasBuiltInFront: front,
            hasBuiltInBack: back,
            hasSystemBuiltIn: !front && !back
        )
    }

    public func offers(_ kind: MicrophoneRouteKind) -> Bool {
        switch kind {
        case .front: return hasBuiltInFront
        case .back: return hasBuiltInBack
        case .system: return hasSystemBuiltIn
        case .airPods: return hasAirPods
        case .aux: return hasAux
        }
    }

    /// One-line form for the diagnostic log.
    public var readbackValue: String {
        [
            "airpods=\(hasAirPods)",
            "aux=\(hasAux)",
            "front=\(hasBuiltInFront)",
            "back=\(hasBuiltInBack)",
            "system=\(hasSystemBuiltIn)"
        ].joined(separator: ";")
    }
}

/// The resolved route plus what it should feed.
public struct MicrophoneRouteResolution: Equatable, Sendable {
    public let kind: MicrophoneRouteKind
    /// True when the route is captured as a combined pair rather than a single
    /// input. `enhancedInputs` names the pair for the diagnostic.
    public let enhanced: Bool
    public let enhancedInputs: [MicrophoneRouteKind]
    /// Why this route won. Recorded so a run can explain itself without the
    /// inventory.
    public let reason: String

    public init(
        kind: MicrophoneRouteKind,
        enhanced: Bool,
        enhancedInputs: [MicrophoneRouteKind],
        reason: String
    ) {
        self.kind = kind
        self.enhanced = enhanced
        self.enhancedInputs = enhancedInputs
        self.reason = reason
    }
}

/// The capture graph the route is being resolved for. Cinematic and the
/// multi-camera combination have different enhanced-microphone rules.
public enum MicrophoneSessionKind: String, Sendable {
    case single
    case cinematic
    /// Rear + front recorded together (Multi-camera / Creator combination).
    case multiCameraCombination
}

public enum MicrophoneRoutePolicy {
    /// The stated order when the requested route cannot be honoured:
    /// AirPods, then an external microphone, then the sensor-direction
    /// microphone, then the system default.
    public static let fallbackPriority: [MicrophoneRouteKind] = [
        .airPods, .aux, .back, .front, .system
    ]

    /// Resolves the route for a requested kind.
    ///
    /// `automatic` means "follow the sensor": AirPods, then aux, then the
    /// built-in source on the side `cameraPosition` faces, then the other
    /// built-in source, then system.
    public static func resolve(
        requested: MicrophoneRouteKind?,
        cameraPosition: MicrophoneRouteKind,
        inventory: MicrophoneInputInventory,
        sessionKind: MicrophoneSessionKind = .single
    ) -> MicrophoneRouteResolution {
        let (kind, reason) = choose(
            requested: requested,
            cameraPosition: cameraPosition,
            inventory: inventory
        )
        let enhanced = enhancedInputs(
            for: kind,
            inventory: inventory,
            sessionKind: sessionKind
        )
        return MicrophoneRouteResolution(
            kind: kind,
            enhanced: !enhanced.isEmpty,
            enhancedInputs: enhanced,
            reason: reason
        )
    }

    private static func choose(
        requested: MicrophoneRouteKind?,
        cameraPosition: MicrophoneRouteKind,
        inventory: MicrophoneInputInventory
    ) -> (MicrophoneRouteKind, String) {
        if let requested, inventory.offers(requested) {
            return (requested, "requested")
        }
        // An explicit request that the device cannot honour falls through the
        // priority ladder. The sensor-direction step starts at the camera side
        // when the request was automatic, and at the rear otherwise — the rear
        // microphone is the one the app treats as the "main" built-in.
        var ladder = fallbackPriority
        if requested == nil {
            ladder = ladder.filter { $0 != .back && $0 != .front }
            let sensor = cameraPosition == .front ? [MicrophoneRouteKind.front, .back]
                                                   : [.back, .front]
            ladder.insert(contentsOf: sensor, at: min(2, ladder.count))
        }
        if let winner = ladder.first(where: { inventory.offers($0) }) {
            let why = requested == nil ? "automatic" : "requested_unavailable"
            return (winner, why)
        }
        // No input at all. The system default is the only answer, and saying so
        // is better than oscillating between two guesses.
        return (.system, "no_input_available")
    }

    /// The enhanced (combined) microphone table.
    ///
    /// - No aux and no AirPods: front → front + rear, rear → front + rear.
    /// - aux connected: front → system + aux, rear → system + aux.
    /// - AirPods: front → AirPods + system, rear → AirPods + system.
    /// - Cinematic: no enhanced microphone at all; a single aux or AirPods
    ///   input is still allowed (that is `resolve`'s job, not this one).
    /// - Multi-camera / Creator combination: rear + front + (system, aux or
    ///   AirPods). Each individual take uses its own microphone.
    public static func enhancedInputs(
        for kind: MicrophoneRouteKind,
        inventory: MicrophoneInputInventory,
        sessionKind: MicrophoneSessionKind
    ) -> [MicrophoneRouteKind] {
        if sessionKind == .cinematic { return [] }
        if sessionKind == .multiCameraCombination {
            switch kind {
            case .aux: return [.back, .front, .aux]
            case .airPods: return [.back, .front, .airPods]
            case .system: return inventory.hasBuiltInFront && inventory.hasBuiltInBack
                ? [.back, .front, .system] : []
            case .front, .back: return inventory.hasBuiltInFront && inventory.hasBuiltInBack
                ? [.back, .front] : []
            }
        }
        switch kind {
        case .front, .back:
            // The pair needs both built-in sources. One of them alone has
            // nothing to combine with.
            return inventory.hasBuiltInFront && inventory.hasBuiltInBack ? [.back, .front] : []
        case .aux:
            // aux is paired with whatever system input is left, per the table.
            return inventory.hasSystemBuiltIn ? [.system, .aux] : [.aux]
        case .airPods:
            return inventory.hasSystemBuiltIn ? [.airPods, .system] : [.airPods]
        case .system:
            return []
        }
    }
}

/// MICRES1026D: the pattern a built-in data source is given, which decides
/// whether the recorded file is stereo or mono.
///
/// This used to be decided in two steps — "select the side with a directional
/// pattern" and then, for the enhanced pair, "switch it to stereo if a
/// directional pattern survived". The second step read `selectedDataSource`,
/// which is nil until a route settles, so on the first take after a fresh
/// session it silently did nothing: the file was mono while the diagnostic
/// reported the enhanced pair. One decision, one write.
public enum MicrophonePolarPattern: String, Sendable, CaseIterable {
    case stereo
    case cardioid
    case subcardioid
    case omnidirectional
}

extension MicrophoneRoutePolicy {
    /// The pattern for a built-in source on the side a route picked.
    ///
    /// The enhanced pair must be `.stereo` — the front + rear array is what
    /// makes the file two-channel. A single directional microphone keeps the
    /// cardioid pattern it has always used, falling back to subcardioid on
    /// hardware that does not offer cardioid (iPhone 11 Pro). Returns nil when
    /// the source offers no usable pattern, so the caller leaves it alone.
    public static func polarPattern(
        prefersStereo: Bool,
        supported: [MicrophonePolarPattern]
    ) -> MicrophonePolarPattern? {
        if prefersStereo, supported.contains(.stereo) { return .stereo }
        if supported.contains(.cardioid) { return .cardioid }
        if supported.contains(.subcardioid) { return .subcardioid }
        return nil
    }
}
