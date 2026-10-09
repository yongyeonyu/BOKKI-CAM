/// Keeps a fixed preview canvas independent of the orientation of saved video.
public enum MultiCamPreviewRotationPolicy {
    // MCROTA1009: Auto follows the screen canvas; an explicit pane rotation
    // remains relative to that canvas. Capture still follows the handset.
    public static func deviceAngle(
        captureAngle: Double,
        paneOverride: Double?,
        fixedCanvasAngle: Double?
    ) -> Double {
        paneOverride ?? fixedCanvasAngle ?? captureAngle
    }
}
