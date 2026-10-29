import CameraContracts

// LIBDEV1028C: how a single-camera session configures its microphone, as pure rules.
//
// The same answers were written out at five places in `CameraCaptureService` (session build,
// microphone added later, route refresh, input swap, AirPods hand-back). The FIX26-1028
// Cinematic crash was two of those places disagreeing: the route refresh dropped FOA while the
// data output kept its Stereo tag, and the next commit threw "Invalid
// spatialAudioChannelLayoutTag". The app now asks this policy and maps the answer to
// AVFoundation and Core Audio values.

/// The layout the audio data output asks for. It must follow the input's multichannel mode.
public enum SingleCameraAudioLayout: String, Equatable, Sendable {
    /// `kAudioChannelLayoutTag_Unknown`: the only tag a non-FOA input accepts.
    case unknown
    /// `kAudioChannelLayoutTag_Stereo`: the system's stereo render of FOA (Cinematic encodes
    /// stereo AAC while the native movie keeps its spatial tracks).
    case stereo
    /// `kAudioChannelLayoutTag_HOA_ACN_SN3D | 4`: first-order ambisonics.
    case firstOrderAmbisonics
}

public enum SingleCameraAudioPolicy {
    /// The data output layout for an input in this multichannel state.
    public static func layout(inputUsesFirstOrderAmbisonics: Bool, mode: CameraMode) -> SingleCameraAudioLayout {
        guard inputUsesFirstOrderAmbisonics else { return .unknown }
        return mode == .cinematic ? .stereo : .firstOrderAmbisonics
    }

    /// Whether the microphone input should capture FOA. Video (and single-sensor Creator) uses
    /// the directional or stereo microphone instead, and an AirPods track recorder owns the
    /// route while it runs.
    public static func inputWantsFirstOrderAmbisonics(
        singleCameraModeIsVideo: Bool,
        externalRouteActive: Bool,
        supported: Bool
    ) -> Bool {
        supported && !singleCameraModeIsVideo && !externalRouteActive
    }

    /// Video applies the chosen microphone direction to the input; every other mode clears
    /// the built-in stereo pattern.
    public static func appliesMicrophoneDirection(singleCameraModeIsVideo: Bool) -> Bool {
        singleCameraModeIsVideo
    }

    /// AIRPODS1028: while the AirPods recorder owns the audio (dual route), the capture
    /// session's input is the 3-channel aggregate of the built-in pair and the HFP microphone.
    /// The shared-data movie writer cannot encode that stream as the 2-channel AAC it was
    /// configured for (every append failed with -11800/-12780 and the take errored out at
    /// stop), and the AirPods take restores the audio afterwards anyway. So the movie carries
    /// capture audio only when no external route owns it.
    public static func movieCarriesCaptureAudio(includeAudio: Bool, externalRouteActive: Bool) -> Bool {
        includeAudio && !externalRouteActive
    }

    /// MICROUTE1026C: the route refresh runs for Video and for Cinematic, which forbids the
    /// enhanced pair but still takes a single aux or AirPods input.
    public static func refreshesMicrophoneRoute(singleCameraModeIsVideo: Bool, mode: CameraMode) -> Bool {
        singleCameraModeIsVideo || mode == .cinematic
    }
}
