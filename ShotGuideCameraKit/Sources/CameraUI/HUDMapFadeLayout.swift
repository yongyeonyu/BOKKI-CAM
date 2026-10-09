import CoreGraphics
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

    // HUDTAL1009: lengthen the faint background tail, keeping map coverage.
    public static let mapOverhangFraction: CGFloat = 0.75
    public static let horizontalOverhangFraction: CGFloat = 0.25
    public static let dimmingOverhangFraction: CGFloat = 2.5
    public static let horizontalDimmingOverhangFraction: CGFloat = 0.75
    private static let fadeSteps = 32
    private static let backgroundFadeSteps = 64

    // Keep the long HUDFADE03A transition, without fading the docked edge.
    public static let backgroundStops = backgroundStops(for: .bottom)
    public static let featureStops = featureStops(for: .bottom)

    public static func backgroundStops(for placement: Placement) -> [Stop] {
        let extent = 1 + 2 * dimmingOverhangFraction
        let end = (dimmingOverhangFraction + 1) / extent
        let bottom = backgroundRamp(until: (dimmingOverhangFraction + 0.8) / extent,
                                    distanceToSoftnessRatio: (dimmingOverhangFraction + 0.8) / 0.9)
            + [Stop(location: end, alpha: 1),
             Stop(location: end + 0.000001, alpha: 0), Stop(location: 1, alpha: 0)]
        switch placement {
        case .bottom: return bottom
        case .top: return mirrored(bottom)
        case .floating: return [Stop(location: 0, alpha: 0), Stop(location: 1, alpha: 0)]
        }
    }

    public static func featureStops(for placement: Placement) -> [Stop] {
        let extent = 1 + 2 * mapOverhangFraction
        let cardEnd = (mapOverhangFraction + 1) / extent
        let bottom = ramp(until: mapOverhangFraction / extent) + [
            Stop(location: cardEnd, alpha: 1),
            // The unused overscan is clipped, not faded into the docked edge.
            Stop(location: cardEnd + 0.000001, alpha: 0),
            Stop(location: 1, alpha: 0)
        ]
        switch placement {
        case .bottom: return bottom
        case .top: return mirrored(bottom)
        case .floating:
            let leading = Array(bottom.prefix(fadeSteps + 1))
            return leading + mirrored(leading)
        }
    }

    public static let horizontalStops = horizontalStops(overhang: horizontalOverhangFraction)
    public static let horizontalBackgroundStops: [Stop] = {
        let leading = backgroundRamp(
            until: horizontalDimmingOverhangFraction / (1 + 2 * horizontalDimmingOverhangFraction),
            distanceToSoftnessRatio: horizontalDimmingOverhangFraction / 0.25)
        return leading + mirrored(leading)
    }()

    // HUDEDG1008: preview reserves controls; media docks flush to the video edge.
    public static func verticalCenterLimits(cardHeight: CGFloat, canvasSize: CGSize,
                                            canvas: Canvas = .preview) -> ClosedRange<Double> {
        guard canvasSize.width.isFinite, canvasSize.height.isFinite,
              canvasSize.width > 0, canvasSize.height > 0,
              cardHeight.isFinite, cardHeight > 0 else { return 0.5...0.5 }
        let unit = min(canvasSize.width, canvasSize.height) / 390
        let edgeInset: CGFloat = canvas == .preview ? 6 * unit : 0
        let lower = min(0.5, Double(max(canvas == .preview ? 72 * unit : 0,
            cardHeight / 2 + edgeInset) / canvasSize.height))
        let upper = max(lower, min(1, Double((canvasSize.height - max(canvas == .preview ? 170 * unit : 0,
            cardHeight / 2 + edgeInset)) / canvasSize.height)))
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

    // HUDVPT1009: keep the persisted layout's original coordinate contract,
    // but project its legal interval onto the actual aspect-fit video region.
    public static func previewCenterY(normalizedCenterY: Double, cardHeight: CGFloat,
                                      canvasSize: CGSize, videoBounds: CGRect,
                                      layoutCardHeight: CGFloat? = nil) -> CGFloat {
        let stored = verticalCenterLimits(cardHeight: layoutCardHeight ?? cardHeight, canvasSize: canvasSize)
        let span = stored.upperBound - stored.lowerBound
        let y = normalizedCenterY.isFinite ? normalizedCenterY : 0.5
        let fraction: Double
        switch placement(normalizedCenterY: y, verticalLimits: stored) {
        case .top: fraction = 0
        case .bottom: fraction = 1
        case .floating: fraction = span > 0 ? (y - stored.lowerBound) / span : 0.5
        }
        let halfHeight = min(max(cardHeight, 0), videoBounds.height) / 2
        return videoBounds.minY + halfHeight
            + CGFloat(fraction) * max(0, videoBounds.height - cardHeight)
    }

    public static func previewDragDeltaY(translation: CGFloat, cardHeight: CGFloat,
                                         canvasSize: CGSize, videoBounds: CGRect,
                                         layoutCardHeight: CGFloat? = nil) -> Double {
        let stored = verticalCenterLimits(cardHeight: layoutCardHeight ?? cardHeight, canvasSize: canvasSize)
        let available = videoBounds.height - cardHeight
        guard available > 0 else { return 0 }
        return Double(translation / available) * (stored.upperBound - stored.lowerBound)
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
        CGSize(width: (cardSize.width * (1 + 2 * horizontalDimmingOverhangFraction)).rounded(.up),
               height: (cardSize.height * (1 + 2 * dimmingOverhangFraction)).rounded(.up))
    }

    public static func featureRenderSize(for cardSize: CGSize) -> CGSize {
        CGSize(width: (cardSize.width * (1 + 2 * horizontalOverhangFraction)).rounded(.up),
               height: (cardSize.height * (1 + 2 * mapOverhangFraction)).rounded(.up))
    }

    public static func featureFrame(in cardSize: CGSize) -> CGRect {
        let render = renderSize(for: cardSize), features = featureRenderSize(for: cardSize)
        return CGRect(x: (render.width - features.width) / 2, y: (render.height - features.height) / 2,
                      width: features.width, height: features.height)
    }

    public static func cardFrame(in cardSize: CGSize) -> CGRect {
        let renderSize = renderSize(for: cardSize)
        return CGRect(x: (renderSize.width - cardSize.width) / 2,
                      y: (renderSize.height - cardSize.height) / 2,
                      width: cardSize.width, height: cardSize.height)
    }

    public static func renderFrame(for cardFrame: CGRect) -> CGRect {
        cardFrame.insetBy(dx: -cardFrame.width * horizontalDimmingOverhangFraction,
                          dy: -cardFrame.height * dimmingOverhangFraction)
    }

    private static func horizontalStops(overhang: CGFloat) -> [Stop] {
        let leading = ramp(until: overhang / (1 + 2 * overhang))
        return leading + mirrored(leading)
    }

    private static func ramp(until location: CGFloat) -> [Stop] {
        (0...fadeSteps).map {
            let t = CGFloat($0) / CGFloat(fadeSteps)
            // Quintic smootherstep has zero slope and curvature at both ends.
            return Stop(location: location * t, alpha: t * t * t * (t * (t * 6 - 15) + 10))
        }
    }

    private static func backgroundRamp(until location: CGFloat, distanceToSoftnessRatio: CGFloat) -> [Stop] {
        let exponent = Double(distanceToSoftnessRatio * distanceToSoftnessRatio / 2)
        let floor = exp(-exponent)
        return (0...backgroundFadeSteps).map {
            let t = CGFloat($0) / CGFloat(backgroundFadeSteps)
            let distance = Double(1 - t)
            let gaussian = CGFloat((exp(-exponent * distance * distance) - floor) / (1 - floor))
            // The outermost 15% joins clear camera pixels with zero slope.
            let edge = min(t / 0.15, 1)
            let taper = edge * edge * edge * (edge * (edge * 6 - 15) + 10)
            return Stop(location: location * t, alpha: min(max(gaussian * taper, 0), 1))
        }
    }

    private static func mirrored(_ stops: [Stop]) -> [Stop] {
        stops.reversed().map { Stop(location: 1 - $0.location, alpha: $0.alpha) }
    }

}
