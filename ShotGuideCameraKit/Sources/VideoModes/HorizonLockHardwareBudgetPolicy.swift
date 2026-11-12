/// POLICYPKG1112: moved unchanged from `CameraCaptureService`.
public enum HorizonLockHardwareBudgetPolicy {
    /// VIDREC925A: keeps the observed high-frame-rate hardware overage out of the graph: above 60 fps at 4K or
    /// more. Full-sensor 4:3 formats at 60 fps or less are not rejected solely for exceeding 4K's pixel count.
    public static func exceedsObservedBudget(width: Int, height: Int, frameRate: Double) -> Bool {
        let pixels = Double(width) * Double(height)
        return frameRate > 60.01 && pixels >= 3_840.0 * 2_160.0
    }
}
