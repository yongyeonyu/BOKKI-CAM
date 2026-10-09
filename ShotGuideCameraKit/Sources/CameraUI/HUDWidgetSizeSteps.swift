/// HUDSIZ1009: integer editing steps share the same scale and map width limit.
public enum HUDWidgetSizeSteps {
    public static let minimumScale = 0.55
    public static let scaleIncrement = 0.05

    public static func maximumStep(isMap: Bool) -> Int { isMap ? 9 : 21 }

    /// Existing values stay stored as-is. Only their display is bounded here.
    public static func displayScale(_ storedScale: Double, isMap: Bool) -> Double {
        let scale = storedScale.isFinite ? storedScale : 1
        return min(max(scale, minimumScale), isMap ? 1 : 1.6)
    }

    public static func step(for scale: Double, isMap: Bool) -> Int {
        let bounded = displayScale(scale, isMap: isMap)
        return min(max(Int(((bounded - minimumScale) / scaleIncrement).rounded()), 0),
                   maximumStep(isMap: isMap))
    }

    public static func scale(for step: Int, isMap: Bool) -> Double {
        let bounded = min(max(step, 0), maximumStep(isMap: isMap))
        return ((minimumScale + Double(bounded) * scaleIncrement) * 100).rounded() / 100
    }

    public static func resizedScale(_ proposedScale: Double, isMap: Bool) -> Double {
        scale(for: step(for: proposedScale, isMap: isMap), isMap: isMap)
    }
}
