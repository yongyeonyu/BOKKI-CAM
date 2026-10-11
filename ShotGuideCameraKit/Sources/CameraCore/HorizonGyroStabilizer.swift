import Foundation

/// STBAUT1011: gyro EIS for the existing Horizon renderer, whose native EIS
/// must be off. One Euro smooths the camera trajectory, not the correction:
/// smoothing the correction itself lets fast shake escape while adding lag.
public struct HorizonLockStabilizer: Sendable {
    private var pitch = 0.0
    private var yaw = 0.0
    private var pitchPath = OneEuroFilter()
    private var yawPath = OneEuroFilter()
    private var previousTimestamp: Double?

    public init() {}

    public mutating func reset() {
        pitch = 0; yaw = 0; previousTimestamp = nil
        pitchPath.reset(); yawPath.reset()
    }

    public mutating func offset(
        timestamp: Double, rotationRate: SIMD3<Double>?,
        sourceWidth: Int, sourceHeight: Int, cropScale: Double,
        rotationDegrees: Double, fieldOfViewDegrees: Double, zoomFactor: Double,
        baseRotationDegrees: Double, mirrored: Bool
    ) -> (x: Double, y: Double) {
        guard timestamp.isFinite, let rate = rotationRate,
              rate.x.isFinite, rate.y.isFinite, rotationDegrees.isFinite,
              baseRotationDegrees.isFinite, sourceWidth > 0, sourceHeight > 0,
              cropScale.isFinite, cropScale >= 1,
              fieldOfViewDegrees.isFinite, fieldOfViewDegrees > 0, fieldOfViewDegrees < 180,
              zoomFactor.isFinite, zoomFactor >= 1 else {
            reset(); return (0, 0)
        }
        let dt = previousTimestamp.map { timestamp - $0 } ?? 0
        if previousTimestamp != nil && (dt <= 0 || dt > 0.25) {
            reset()
        }
        if previousTimestamp == nil {
            previousTimestamp = timestamp
            _ = pitchPath.filter(0, at: timestamp); _ = yawPath.filter(0, at: timestamp)
            return (0, 0)
        }
        previousTimestamp = timestamp
        pitch += rate.x * dt; yaw += rate.y * dt
        guard pitch.isFinite, yaw.isFinite else { reset(); return (0, 0) }
        let residualPitch = pitch - pitchPath.filter(pitch, at: timestamp)
        let residualYaw = yaw - yawPath.filter(yaw, at: timestamp)
        // AVFoundation videoFieldOfView describes the native landscape raster.
        // The delivered buffer may have been quarter-turned by the connection.
        let focal = Double(max(sourceWidth, sourceHeight)) * zoomFactor
            / (2 * tan(fieldOfViewDegrees * .pi / 360))
        let angle = baseRotationDegrees * .pi / 180
        let dx = -residualYaw * focal
        let dy = -residualPitch * focal
        let x = (cos(angle) * dx - sin(angle) * dy) * (mirrored ? -1 : 1)
        let y = sin(angle) * dx + cos(angle) * dy
        let margins = Self.safeMargins(width: sourceWidth, height: sourceHeight,
                                       cropScale: cropScale, rotationDegrees: rotationDegrees)
        // Smooth saturation is monotonic. The previous cosine knee snapped
        // correction back to zero precisely when the shake exceeded the crop.
        func bound(_ value: Double, _ margin: Double) -> Double {
            margin > 0 ? margin * tanh(value / margin) : 0
        }
        return (bound(x, margins.x), bound(y, margins.y))
    }

    /// Exact remaining source-space headroom after roll and the existing fixed
    /// crop. No extra crop, output resize, or black/replicated border is added.
    public static func safeMargins(width: Int, height: Int, cropScale: Double,
                                   rotationDegrees: Double) -> (x: Double, y: Double) {
        guard width > 0, height > 0, cropScale.isFinite, cropScale >= 1,
              rotationDegrees.isFinite else { return (0, 0) }
        let output = HorizonLockGeometry.outputDimensions(width: width, height: height, cropScale: cropScale)
        let radians = rotationDegrees * .pi / 180
        let c = abs(cos(radians)), s = abs(sin(radians))
        return (max(0, (Double(width) - c * Double(output.width) - s * Double(output.height)) / 2 - 2),
                max(0, (Double(height) - s * Double(output.width) - c * Double(output.height)) / 2 - 2))
    }
}
