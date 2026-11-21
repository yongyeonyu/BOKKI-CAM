import CoreGraphics
import Foundation

/// MENUSWEEP1121: a touch-taking layer of the camera screen, as the menu sweep sees it. `hitRects` are in
/// screen points; a layer takes a touch at a point inside any of them.
public struct UISweepLayer: Equatable, Sendable, Codable {
    public let id: String
    public let zIndex: Double
    public let hitRects: [CGRect]

    public init(id: String, zIndex: Double, hitRects: [CGRect]) {
        self.id = id
        self.zIndex = zIndex
        self.hitRects = hitRects
    }
}

/// MENUSWEEP1121: one control found on screen, with the layer it is drawn in.
public struct UISweepTarget: Equatable, Sendable {
    public let id: String
    public let frame: CGRect
    public let layerID: String

    public init(id: String, frame: CGRect, layerID: String) {
        self.id = id
        self.frame = frame
        self.layerID = layerID
    }
}

/// MENUSWEEP1121 (user: with Presentation = Separate the prompt's editor, Settings and pencil took no taps,
/// because the preview above them took touches over the whole prompt band): which layers above a control
/// take the touch meant for it. Pure, so the layering rules have tests.
public enum UISweepOcclusion {
    /// Layers drawn above the control's own layer whose touch area holds the control's centre.
    /// A control in a layer the sweep does not know is checked against every layer.
    public static func blockers(for target: UISweepTarget, layers: [UISweepLayer]) -> [String] {
        guard target.frame.width > 0, target.frame.height > 0 else { return [] }
        let own = layers.first { $0.id == target.layerID }?.zIndex ?? -Double.infinity
        let centre = CGPoint(x: target.frame.midX, y: target.frame.midY)
        return layers
            .filter { $0.id != target.layerID && $0.zIndex > own }
            .filter { layer in layer.hitRects.contains { $0.contains(centre) } }
            .sorted { $0.zIndex > $1.zIndex }
            .map(\.id)
    }

    /// The layer a control with this accessibility identifier is drawn in.
    public static func layerID(forControl identifier: String) -> String {
        if identifier.hasPrefix("shotguide.creator.") { return "creatorPrompt" }
        if identifier.contains("sensorMenu") { return "sensorMenu" }
        if identifier.hasPrefix("shotguide.multicam.preview") || identifier.contains("overlayGrid.preview")
            || identifier.hasPrefix("shotguide.multi-photo.") {
            return "preview"
        }
        if identifier.hasPrefix("shotguide.camera.dual.") || identifier.hasPrefix("shotguide.camera.multiPhoto")
            || identifier.hasPrefix("shotguide.camera.cinematicToggle") || identifier.hasPrefix("shotguide.camera.video.rideHUD")
            || identifier.hasPrefix("shotguide.ride.hud.menu") || identifier.hasPrefix("shotguide.creator.prompter.menu")
            || identifier.hasPrefix("shotguide.portrait.") {
            return "subWidget"
        }
        return "controls"
    }
}
