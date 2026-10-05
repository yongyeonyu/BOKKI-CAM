import Foundation

/// HUDPOS1004: Dashboard map presentation follows the widget's vertical dock.
public enum HUDMapFadeLayout {
    public enum Canvas: Sendable { case preview, media }

    public enum Placement: String, Codable, Sendable {
        case bottom
        case top
        case floating

        public var hasBackground: Bool { self != .floating }
    }

    public struct Stop: Sendable {
        public let location: CGFloat
        public let alpha: CGFloat
    }

    public static let mapOverhangFraction: CGFloat = 0.4

    // Keep the long HUDFADE03A transition, without fading the docked edge.
    public static let backgroundStops = backgroundStops(for: .bottom)
    public static let featureStops = featureStops(for: .bottom)

    public static func backgroundStops(for placement: Placement) -> [Stop] {
        let bottom = (0...8).map {
            Stop(location: CGFloat($0) / 10, alpha: smoothstep(CGFloat($0) / 8))
        } + [Stop(location: 1, alpha: 1)]
        switch placement {
        case .bottom: return bottom
        case .top: return mirrored(bottom)
        case .floating: return [Stop(location: 0, alpha: 0), Stop(location: 1, alpha: 0)]
        }
    }

    public static func featureStops(for placement: Placement) -> [Stop] {
        let extent = 1 + 2 * mapOverhangFraction
        let cardEnd = (mapOverhangFraction + 1) / extent
        let bottom = (0...8).map {
            Stop(location: mapOverhangFraction * CGFloat($0) / (8 * extent),
                 alpha: smoothstep(CGFloat($0) / 8))
        } + [
            Stop(location: cardEnd, alpha: 1),
            // The unused overscan is clipped, not faded into the docked edge.
            Stop(location: cardEnd + 0.000001, alpha: 0),
            Stop(location: 1, alpha: 0)
        ]
        switch placement {
        case .bottom: return bottom
        case .top: return mirrored(bottom)
        case .floating: return [Stop(location: 0, alpha: 1), Stop(location: 1, alpha: 1)]
        }
    }

    // Preview needs space for controls. Saved media only needs an edge inset.
    public static func verticalCenterLimits(cardHeight: CGFloat, canvasSize: CGSize,
                                            canvas: Canvas = .preview) -> ClosedRange<Double> {
        guard canvasSize.width.isFinite, canvasSize.height.isFinite,
              canvasSize.width > 0, canvasSize.height > 0,
              cardHeight.isFinite, cardHeight > 0 else { return 0.5...0.5 }
        let unit = min(canvasSize.width, canvasSize.height) / 390
        let lower = min(0.5, Double(max(canvas == .preview ? 72 * unit : 0,
            cardHeight / 2 + 6 * unit) / canvasSize.height))
        let upper = max(lower, min(1, Double((canvasSize.height - max(canvas == .preview ? 170 * unit : 0,
            cardHeight / 2 + 6 * unit)) / canvasSize.height)))
        return lower...upper
    }

    /// MAPEXP1004: preserve the live dock/floating position while removing
    /// toolbar and shutter clearances from the saved video. Persisted positions
    /// and the preview's placement classification remain unchanged.
    public static func mediaCenterY(normalizedCenterY: Double, cardHeight: CGFloat,
                                     canvasSize: CGSize) -> Double {
        let preview = verticalCenterLimits(cardHeight: cardHeight, canvasSize: canvasSize)
        let media = verticalCenterLimits(cardHeight: cardHeight, canvasSize: canvasSize, canvas: .media)
        guard preview.upperBound > preview.lowerBound else { return 0.5 }
        let y = normalizedCenterY.isFinite ? normalizedCenterY : 0.5
        switch placement(normalizedCenterY: y, verticalLimits: preview) {
        case .top: return media.lowerBound
        case .bottom: return media.upperBound
        case .floating: return min(max(y, media.lowerBound), media.upperBound)
        }
    }

    /// MAPEXP1004: use the same two-axis reference as dashboard text. A narrow
    /// landscape map must not enlarge its compass/footer in proportion to width.
    public static func decorationScale(cardSize: CGSize) -> CGFloat {
        guard cardSize.width.isFinite, cardSize.height.isFinite,
              cardSize.width > 0, cardSize.height > 0 else { return 0.01 }
        return max(min(cardSize.width, cardSize.height * (540.0 / 960.0) / 0.18) / 390, 0.01)
    }

    public static func placement(normalizedCenterY: Double, verticalLimits: ClosedRange<Double>) -> Placement {
        let y = normalizedCenterY.isFinite ? normalizedCenterY : 0.5
        if y >= verticalLimits.upperBound - 0.000001 { return .bottom }
        if y <= verticalLimits.lowerBound + 0.000001 { return .top }
        return .floating
    }

    public static func renderSize(for cardSize: CGSize) -> CGSize {
        CGSize(width: cardSize.width.rounded(.up),
               height: (cardSize.height * (1 + 2 * mapOverhangFraction)).rounded(.up))
    }

    public static func cardFrame(in cardSize: CGSize) -> CGRect {
        let renderSize = renderSize(for: cardSize)
        return CGRect(x: 0, y: (renderSize.height - cardSize.height) / 2,
                      width: cardSize.width, height: cardSize.height)
    }

    public static func renderFrame(for cardFrame: CGRect) -> CGRect {
        cardFrame.insetBy(dx: 0, dy: -cardFrame.height * mapOverhangFraction)
    }

    private static func mirrored(_ stops: [Stop]) -> [Stop] {
        stops.reversed().map { Stop(location: 1 - $0.location, alpha: $0.alpha) }
    }

    private static func smoothstep(_ progress: CGFloat) -> CGFloat {
        progress * progress * (3 - 2 * progress)
    }
}
