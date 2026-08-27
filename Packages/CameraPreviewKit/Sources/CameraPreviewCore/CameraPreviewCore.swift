import CameraContracts
import Foundation

public enum PreviewContentMode: String, Codable, Sendable {
    case aspectFit
    case aspectFill
}

public enum PreviewLayoutKind: String, Codable, CaseIterable, Sendable {
    case single
    case pip
    case speaker
    case equalSplit
    case grid2x2
}

public struct PreviewNormalizedRect: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        let safeWidth = min(max(width, 0.05), 1)
        let safeHeight = min(max(height, 0.05), 1)
        self.x = min(max(x, 0), 1 - safeWidth)
        self.y = min(max(y, 0), 1 - safeHeight)
        self.width = safeWidth
        self.height = safeHeight
    }
}

public struct PreviewLayoutConfiguration: Codable, Equatable, Sendable {
    public let kind: PreviewLayoutKind
    public let primaryRole: MultiCameraRole?
    public let secondaryRole: MultiCameraRole?
    public let contentMode: PreviewContentMode
    public let pipFrame: PreviewNormalizedRect
    public let pipIsCircular: Bool
    public let orientation: CameraOutputOrientation

    public init(
        kind: PreviewLayoutKind,
        primaryRole: MultiCameraRole? = nil,
        secondaryRole: MultiCameraRole? = nil,
        contentMode: PreviewContentMode = .aspectFit,
        pipFrame: PreviewNormalizedRect = .init(x: 0.66, y: 0.06, width: 0.3, height: 0.3),
        pipIsCircular: Bool = false,
        orientation: CameraOutputOrientation = .automatic
    ) {
        self.kind = kind
        self.primaryRole = primaryRole
        self.secondaryRole = secondaryRole
        self.contentMode = contentMode
        self.pipFrame = pipFrame
        self.pipIsCircular = pipIsCircular
        self.orientation = orientation
    }
}

public enum PreviewAspectTransform {
    public static func scale(
        sourceWidth: Double,
        sourceHeight: Double,
        viewportWidth: Double,
        viewportHeight: Double,
        mode: PreviewContentMode
    ) -> Double {
        guard sourceWidth > 0, sourceHeight > 0, viewportWidth > 0, viewportHeight > 0 else {
            return 1
        }
        let widthScale = viewportWidth / sourceWidth
        let heightScale = viewportHeight / sourceHeight
        return mode == .aspectFit ? min(widthScale, heightScale) : max(widthScale, heightScale)
    }
}
