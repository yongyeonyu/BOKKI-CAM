import Foundation

/// PORTRA1003: Portrait preferences are separate from the physical lens aperture
/// and the generic Photo software-aperture switch.
public struct PortraitEffectsConfiguration: Codable, Equatable, Sendable {
    public var backgroundBlurEnabled: Bool
    public var apertureFNumber: Double
    public var facePriorityEnabled: Bool
    public var compositionGuideEnabled: Bool

    public init(
        backgroundBlurEnabled: Bool = true,
        apertureFNumber: Double = 2.8,
        facePriorityEnabled: Bool = true,
        compositionGuideEnabled: Bool = true
    ) {
        self.backgroundBlurEnabled = backgroundBlurEnabled
        self.apertureFNumber = apertureFNumber
        self.facePriorityEnabled = facePriorityEnabled
        self.compositionGuideEnabled = compositionGuideEnabled
    }

    public var sanitizedApertureFNumber: Double {
        apertureFNumber.isFinite ? min(max(apertureFNumber, 1.4), 16) : 2.8
    }

    /// APRPOR1017C: the value stays defined up to f/16 (zero blur) so the preview path does
    /// not switch while the slider reaches its end; only the toggle turns it off.
    public var effectiveApertureFNumber: Double? {
        guard backgroundBlurEnabled else { return nil }
        return sanitizedApertureFNumber
    }

    public func requiresRendering(lighting: PortraitLightingEffect, intensity: Double) -> Bool {
        effectiveApertureFNumber != nil || (lighting != .natural && intensity.isFinite && intensity > 0)
    }

    private enum CodingKeys: String, CodingKey {
        case backgroundBlurEnabled, apertureFNumber, facePriorityEnabled, compositionGuideEnabled
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        backgroundBlurEnabled = try values.decodeIfPresent(Bool.self, forKey: .backgroundBlurEnabled) ?? true
        apertureFNumber = try values.decodeIfPresent(Double.self, forKey: .apertureFNumber) ?? 2.8
        facePriorityEnabled = try values.decodeIfPresent(Bool.self, forKey: .facePriorityEnabled) ?? true
        compositionGuideEnabled = try values.decodeIfPresent(Bool.self, forKey: .compositionGuideEnabled) ?? true
    }
}
