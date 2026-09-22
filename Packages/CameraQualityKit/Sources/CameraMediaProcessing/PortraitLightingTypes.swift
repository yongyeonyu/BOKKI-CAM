import Foundation

/// Public-API approximation of Portrait Lighting. It does not reproduce
/// Apple's private renderer.
public enum PortraitLightingEffect: String, Codable, CaseIterable, Hashable, Sendable {
    case natural
    case studio
    case contour
    case stage
    case stageMono
    case highKeyMono
}

public enum PortraitLightingMaskSource: String, Codable, Hashable, Sendable {
    case depth = "avdepthdata"
    case portraitEffectsMatte = "portrait_effects_matte"
    case personSegmentation = "vision_person_segmentation"
    case unavailable
}

public enum PortraitLightingUnavailableReason: String, Codable, Hashable, Sendable {
    case depthUnavailable = "depth_unavailable"
    case personMaskUnavailable = "person_mask_unavailable"
    case invalidSource = "invalid_source"
    case renderFailed = "render_failed"
    case unsupportedCodec = "unsupported_codec"
}

/// Readback shared by preview and saved-photo processing. `fallbackReason`
/// records why depth was bypassed even when a matte or Vision mask worked.
public struct PortraitLightingStatus: Codable, Equatable, Sendable {
    public let effect: PortraitLightingEffect
    public let intensity: Double
    public let maskSource: PortraitLightingMaskSource
    public let applied: Bool
    public let fallbackReason: PortraitLightingUnavailableReason?
    public let unavailableReason: PortraitLightingUnavailableReason?

    public static func unavailable(
        effect: PortraitLightingEffect,
        intensity: Double,
        reason: PortraitLightingUnavailableReason
    ) -> Self {
        Self(
            effect: effect,
            intensity: min(max(intensity, 0), 1),
            maskSource: .unavailable,
            applied: false,
            fallbackReason: nil,
            unavailableReason: reason
        )
    }

    public var readbackValue: String {
        [
            "effect=\(effect.rawValue)",
            "intensity=\(String(format: "%.3f", intensity))",
            "mask=\(maskSource.rawValue)",
            "applied=\(applied)",
            "fallback=\(fallbackReason?.rawValue ?? "none")",
            "unavailable=\(unavailableReason?.rawValue ?? "none")"
        ].joined(separator: ";")
    }
}
