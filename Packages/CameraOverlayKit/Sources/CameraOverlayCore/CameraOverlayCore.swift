import CameraContracts

public struct NormalizedRect: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = min(max(0, x), 1)
        self.y = min(max(0, y), 1)
        self.width = min(max(0, width), 1 - self.x)
        self.height = min(max(0, height), 1 - self.y)
    }
}

public enum DualPreviewLayout: String, Codable, CaseIterable, Sendable {
    case pip
    case speaker
    case equalSplit
}

public struct DualPreviewFrames: Codable, Equatable, Sendable {
    public let main: NormalizedRect
    public let sub: NormalizedRect

    public init(main: NormalizedRect, sub: NormalizedRect) {
        self.main = main
        self.sub = sub
    }
}

public struct OverlayLayoutEngine: Sendable {
    public init() {}

    public func frames(for layout: DualPreviewLayout, subSize: (width: Double, height: Double) = (0.30, 0.22), subOrigin: (x: Double, y: Double) = (0.66, 0.05)) -> DualPreviewFrames {
        switch layout {
        case .pip:
            return DualPreviewFrames(
                main: NormalizedRect(x: 0, y: 0, width: 1, height: 1),
                sub: NormalizedRect(x: subOrigin.x, y: subOrigin.y, width: subSize.width, height: subSize.height)
            )
        case .speaker:
            return DualPreviewFrames(
                main: NormalizedRect(x: 0, y: 0, width: 0.70, height: 1),
                sub: NormalizedRect(x: 0.70, y: 0, width: 0.30, height: 1)
            )
        case .equalSplit:
            return DualPreviewFrames(
                main: NormalizedRect(x: 0, y: 0, width: 0.5, height: 1),
                sub: NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1)
            )
        }
    }
}

public struct CropRect: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct AspectCropCalculator: Sendable {
    public init() {}

    public func centeredCrop(sourceWidth: Double, sourceHeight: Double, target: AspectRatio) -> CropRect {
        guard sourceWidth > 0, sourceHeight > 0 else { return CropRect(x: 0, y: 0, width: 0, height: 0) }
        let targetRatio: Double
        switch target {
        case .fourByThree: targetRatio = 4.0 / 3.0
        case .sixteenByNine: targetRatio = 16.0 / 9.0
        case .nineBySixteen: targetRatio = 9.0 / 16.0
        case .oneByOne: targetRatio = 1
        }
        let sourceRatio = sourceWidth / sourceHeight
        if sourceRatio > targetRatio {
            let width = sourceHeight * targetRatio
            return CropRect(x: (sourceWidth - width) / 2, y: 0, width: width, height: sourceHeight)
        }
        let height = sourceWidth / targetRatio
        return CropRect(x: 0, y: (sourceHeight - height) / 2, width: sourceWidth, height: height)
    }

    public func crop(
        sourceWidth: Double,
        sourceHeight: Double,
        target: AspectRatio,
        centerX: Double,
        centerY: Double
    ) -> CropRect {
        let centered = centeredCrop(
            sourceWidth: sourceWidth,
            sourceHeight: sourceHeight,
            target: target
        )
        guard centered.width > 0, centered.height > 0 else { return centered }
        let normalizedX = min(max(centerX, 0), 1)
        let normalizedY = min(max(centerY, 0), 1)
        return CropRect(
            x: min(max(sourceWidth * normalizedX - centered.width / 2, 0), sourceWidth - centered.width),
            y: min(max(sourceHeight * normalizedY - centered.height / 2, 0), sourceHeight - centered.height),
            width: centered.width,
            height: centered.height
        )
    }
}
