import CameraContracts
import CameraOverlayCore

public enum DualAspectOrientation: String, Codable, Sendable { case portrait; case landscape }
public struct DualAspectOutput: Codable, Equatable, Sendable {
    public let orientation: DualAspectOrientation
    public let crop: CropRect
    public init(orientation: DualAspectOrientation, crop: CropRect) { self.orientation = orientation; self.crop = crop }
}
public struct DualAspectModePolicy: Sendable {
    private let calculator = AspectCropCalculator()
    public init() {}
    public func outputs(sourceWidth: Double, sourceHeight: Double, portrait: AspectRatio = .nineBySixteen, landscape: AspectRatio = .sixteenByNine) -> [DualAspectOutput] {
        [
            DualAspectOutput(orientation: .portrait, crop: calculator.centeredCrop(sourceWidth: sourceWidth, sourceHeight: sourceHeight, target: portrait)),
            DualAspectOutput(orientation: .landscape, crop: calculator.centeredCrop(sourceWidth: sourceWidth, sourceHeight: sourceHeight, target: landscape))
        ]
    }
}
