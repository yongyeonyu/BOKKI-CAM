import CoreGraphics
import Foundation

/// MICWZ1015A: Microphone cards use the dashboard's non-map scale steps.
public enum MicrophoneWidgetSizing {
    // RVWAP1015A: pane-owned waveforms never escape small PiP/dual-aspect panes.
    public static func paneFrame(in pane: CGRect, bottomClearance: CGFloat) -> CGRect {
        guard pane.width.isFinite, pane.height.isFinite, pane.width > 0, pane.height > 0 else { return .zero }
        let insetX = min(6, pane.width / 4)
        let insetY = min(8, pane.height / 4)
        let width = min(260, pane.width - insetX * 2)
        let height = min(48, pane.height - insetY * 2)
        let minY = pane.minY + insetY
        let maxY = pane.maxY - insetY - height
        let clearance = bottomClearance.isFinite ? max(0, bottomClearance) : 0
        return CGRect(x: pane.midX - width / 2,
                      y: min(max(pane.maxY - clearance - height, minY), maxY),
                      width: width, height: height)
    }

    public static func scaleKey(for routeID: String) -> String {
        let key = routeID.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: "-")
        return "camera.waveform.route.\(key).vertical.v1.scale"
    }

    /// Render content at its native proportions before fitting the whole card.
    public static func referenceSize(in canvas: CGSize, isLandscape: Bool) -> CGSize {
        let width = isLandscape ? min(180, canvas.width * 0.40)
            : CameraUIControlMetrics.dockedPortraitAudioWidgetWidth
        return CGSize(width: max(1, width), height: isLandscape ? 32 : 96)
    }

    public static func baseSize(in canvas: CGSize, isLandscape: Bool,
                                slotCount: Int = 1, dockTop: CGFloat = 0) -> CGSize {
        let reference = referenceSize(in: canvas, isLandscape: isLandscape)
        let width = reference.width, height = reference.height
        let maximumScale = CGFloat(HUDWidgetSizeSteps.scale(
            for: HUDWidgetSizeSteps.maximumStep(isMap: false), isMap: false))
        let availableWidth = max(1, canvas.width - CameraUIControlMetrics.audioWidgetVisualMargin * 2)
        let count = CGFloat(max(1, slotCount))
        let bottom = isLandscape ? 0 : CameraUIControlMetrics.bottomControlsHeight
        let availableHeight = max(1, canvas.height - bottom
            - max(dockTop, CameraUIControlMetrics.audioWidgetVisualMargin)
            - CameraUIControlMetrics.audioWidgetVisualMargin - (count - 1) * 4) / count
        let fit = min(1, availableWidth / max(width * maximumScale, 1),
                      availableHeight / (height * maximumScale))
        return CGSize(width: width * fit, height: height * fit)
    }

    public static func center(_ proposed: CGPoint, size: CGSize, in canvas: CGSize,
                              minimumTop: CGFloat = 0) -> CGPoint {
        let margin = CameraUIControlMetrics.audioWidgetVisualMargin
        let minX = min(canvas.width / 2, size.width / 2 + margin)
        let maxX = max(minX, canvas.width - size.width / 2 - margin)
        let maxY = max(canvas.height / 2, canvas.height - size.height / 2 - margin)
        let minY = min(maxY, max(size.height / 2 + margin, minimumTop + size.height / 2))
        let x = proposed.x.isFinite ? proposed.x : canvas.width / 2
        let y = proposed.y.isFinite ? proposed.y : canvas.height / 2
        return CGPoint(x: min(max(x, minX), maxX), y: min(max(y, minY), maxY))
    }

    public static func dockedTop(index: Int, slotHeight: CGFloat, safeTop: CGFloat) -> CGFloat {
        safeTop + CameraUIControlMetrics.secondaryMenuTopPadding
            + CGFloat(max(0, index)) * (slotHeight + 4)
    }
}
