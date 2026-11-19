import CameraContracts
import CoreImage

// MERGEPREV1119: the merge preview shows the ultra-wide with the same automatic alignment the saved photo
// gets (`WideExtendedCompositionCore.automaticAlignment`): a homography and a k1 change fitted to patches
// matched between the two live feeds. Both feeds are the upright pictures the preview draws, the
// ultra-wide already straightened by the preview's own distortion values, so what is measured is what is
// left on screen. Local warp is not part of the preview.
extension WideExtendedCompositionCore {
    /// The alignment to draw the ultra-wide with, or `nil` when the pictures cannot be matched or applying
    /// it would not lower the error along the seam.
    /// - Parameters:
    ///   - centreOffsetX: centre of the wide's footprint from the ultra-wide's centre, fraction of its
    ///     width, x right.
    ///   - centreOffsetY: the same, fraction of its height, y UP.
    ///   - footprintScale: width of the footprint as a fraction of the ultra-wide's width, times `zoomRatio`
    ///     (1 = the calibrated footprint).
    public func measurePreviewAlignment(
        wide: CIImage,
        ultraWide: CIImage,
        zoomRatio: Double,
        centreOffsetX: Double,
        centreOffsetY: Double,
        footprintScale: Double,
        manuallyAdjusted: Bool,
        longSide: Int = 512
    ) -> LensPairAlignment? {
        guard zoomRatio.isFinite, zoomRatio > 0, footprintScale.isFinite, footprintScale > 0,
              centreOffsetX.isFinite, centreOffsetY.isFinite else { return nil }
        let registration = Registration(
            offsetX: centreOffsetX, offsetY: centreOffsetY, scale: footprintScale,
            confidence: 0.5, gains: (1, 1, 1)
        )
        let outcome = automaticAlignment(
            wide: wide, ultraWide: ultraWide, ratio: zoomRatio, registration: registration,
            limits: manuallyAdjusted ? .afterManualAdjustment : .default,
            longSide: CGFloat(min(max(longSide, 256), 1024))
        )
        return outcome.accepted ? outcome.alignment : nil
    }

    /// `image` moved by `homography` the way the saved photo moves the ultra-wide: U'(q) = V(H q), long-side
    /// units about the centre, y down. `nil` for a homography that cannot be inverted or moves a corner
    /// out of range.
    public static func homographyWarped(_ image: CIImage, homography: [Double]) -> CIImage? {
        guard homography.count == 9, homography != LensPairAlignment.identityHomography,
              let inverse = LensPairAlignmentFitter.inverse(homography) else { return image }
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, !extent.isInfinite else { return nil }
        let longSide = Double(max(extent.width, extent.height))
        func moved(_ point: CGPoint) -> CGPoint {
            let x = (Double(point.x - extent.minX) - Double(extent.width) / 2) / longSide
            let y = (Double(extent.height) / 2 - Double(point.y - extent.minY)) / longSide
            let target = LensPairAlignmentFitter.predicted(x, y, homography: inverse, k1: 0)
            let movedX: Double = target.x * longSide + Double(extent.width) / 2
            let movedY: Double = Double(extent.height) / 2 - target.y * longSide
            return CGPoint(x: extent.minX + CGFloat(movedX), y: extent.minY + CGFloat(movedY))
        }
        let corners = [
            CGPoint(x: extent.minX, y: extent.maxY), CGPoint(x: extent.maxX, y: extent.maxY),
            CGPoint(x: extent.maxX, y: extent.minY), CGPoint(x: extent.minX, y: extent.minY)
        ].map(moved)
        guard corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        return image.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(cgPoint: corners[0]),
            "inputTopRight": CIVector(cgPoint: corners[1]),
            "inputBottomRight": CIVector(cgPoint: corners[2]),
            "inputBottomLeft": CIVector(cgPoint: corners[3])
        ]).cropped(to: extent)
    }

    /// The ultra-wide's distortion values with the alignment's k1 change added; `nil` when there is none to
    /// add or the result would fold the picture over itself. `base == nil` (no entry) gives an entry with
    /// the centre in the middle and the picture's own size as reference, as the saved photo does.
    public static func distortion(
        adding alignment: LensPairAlignment, to base: ResolvedLensDistortion?, pictureWidth: Int, pictureHeight: Int
    ) -> ResolvedLensDistortion? {
        guard abs(alignment.k1Delta) > LensDistortionGeometry.negligibleCoefficient else { return base }
        let referenceWidth = base?.referenceWidth ?? max(pictureWidth, pictureHeight)
        let referenceHeight = base?.referenceHeight ?? min(pictureWidth, pictureHeight)
        guard referenceWidth > 1, referenceHeight > 1 else { return base }
        let kernel = base?.kernelCoefficients ?? (0, 0, 0)
        let coefficients = [kernel.0 + alignment.k1Delta, kernel.1, kernel.2]
        let diagonal = (Double(referenceWidth) * Double(referenceWidth)
            + Double(referenceHeight) * Double(referenceHeight)).squareRoot()
        guard LensDistortionGeometry.isMonotonic(
            coefficients: coefficients,
            maximumRadius: diagonal / Double(max(referenceWidth, referenceHeight))
        ) else { return base }
        return ResolvedLensDistortion(
            role: .backUltraWide,
            source: base?.source ?? .measured,
            version: base?.version ?? LensDistortionTable.currentVersion,
            coefficients: coefficients,
            centerX: base?.centerX ?? 0.5,
            centerY: base?.centerY ?? 0.5,
            referenceWidth: referenceWidth,
            referenceHeight: referenceHeight,
            fitResidualPixels: base?.fitResidualPixels
        )
    }
}
