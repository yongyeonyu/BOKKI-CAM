import Foundation

/// HUDFADE03A: Keep the editable card unchanged while extending only its map drawing.
public enum HUDMapFadeLayout {
    public struct Stop: Sendable {
        public let location: CGFloat
        public let alpha: CGFloat
    }

    public static let mapOverhangFraction: CGFloat = 0.4

    // The background reaches full opacity at 80% instead of the previous 40%.
    public static let backgroundStops: [Stop] = (0...8).map {
        Stop(location: CGFloat($0) / 10, alpha: smoothstep(CGFloat($0) / 8))
    } + [Stop(location: 0.88, alpha: 1), Stop(location: 0.94, alpha: 0.5), Stop(location: 1, alpha: 0)]

    // A symmetric render surface keeps the geographic center under the marker.
    // Its extra bottom area is transparent; features fade in above the background.
    public static let featureStops: [Stop] = {
        let extent = 1 + 2 * mapOverhangFraction
        return (0...8).map {
            Stop(location: mapOverhangFraction * CGFloat($0) / (8 * extent),
                 alpha: smoothstep(CGFloat($0) / 8))
        } + [
            Stop(location: (mapOverhangFraction + 0.88) / extent, alpha: 1),
            Stop(location: (mapOverhangFraction + 0.94) / extent, alpha: 0.5),
            Stop(location: (mapOverhangFraction + 1) / extent, alpha: 0),
            Stop(location: 1, alpha: 0)
        ]
    }()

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

    private static func smoothstep(_ progress: CGFloat) -> CGFloat {
        progress * progress * (3 - 2 * progress)
    }
}
