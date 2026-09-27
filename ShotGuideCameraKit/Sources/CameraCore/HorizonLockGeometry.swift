import Foundation

/// Fixed crop geometry shared by Horizon Lock preview and recording.
public enum HorizonLockGeometry {
    /// Centered source-pixel window delivered by the fixed-crop renderer.
    /// The dimensions use the same even-floor rule as the pixel-buffer path.
    public static func outputCropRect(
        width: Int,
        height: Int,
        maximumCorrectionDegrees: Double
    ) -> CGRect {
        let output = outputDimensions(
            width: width,
            height: height,
            maximumCorrectionDegrees: maximumCorrectionDegrees
        )
        guard width > 0, height > 0, output.width > 0, output.height > 0 else { return .zero }
        return CGRect(x: (width - output.width) / 2,
                      y: (height - output.height) / 2,
                      width: output.width, height: output.height)
    }

    /// Returns the even, reduced pixel dimensions delivered after the fixed crop.
    public static func outputDimensions(
        width: Int,
        height: Int,
        maximumCorrectionDegrees: Double
    ) -> (width: Int, height: Int) {
        outputDimensions(
            width: width,
            height: height,
            cropScale: fixedCropScale(
                width: width,
                height: height,
                maximumCorrectionDegrees: maximumCorrectionDegrees
            )
        )
    }

    public static func outputDimensions(
        width: Int,
        height: Int,
        cropScale: Double
    ) -> (width: Int, height: Int) {
        guard width > 0, height > 0, cropScale.isFinite, cropScale >= 1 else {
            return (width: 0, height: 0)
        }
        return (
            width: evenFloor(Double(width) / cropScale),
            height: evenFloor(Double(height) / cropScale)
        )
    }

    public static func fixedCropScale(
        width: Int,
        height: Int,
        maximumCorrectionDegrees: Double
    ) -> Double {
        guard width > 0, height > 0 else { return 1 }
        let maximum = min(180, max(0, abs(maximumCorrectionDegrees))) * .pi / 180
        guard maximum > 0 else { return 1 }
        let width = Double(width)
        let height = Double(height)
        var candidates = [0.0, maximum]
        let widthExtremum = atan(height / width)
        let heightExtremum = atan(width / height)
        for candidate in [widthExtremum, heightExtremum, .pi / 2] where candidate <= maximum {
            candidates.append(candidate)
        }
        return candidates.map { angle in
            HorizonLeveling.boundingScale(width: width, height: height, radians: angle)
        }.max() ?? 1
    }

    private static func evenFloor(_ value: Double) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        let floored = Int(floor(value))
        return floored - floored % 2
    }
}
