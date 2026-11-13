import CoreGraphics
import Foundation

// MERGEPV1113: while Multi Photo "Merge" is on, only the two lenses the merge uses run. The preview
// shows the ultra-wide feed with the wide feed on top of it, where the wide sits in the merged photo.

/// The lenses Multi Photo runs right now.
public struct MultiPhotoEffectiveRoles: Equatable, Sendable {
    /// Lenses in the preview session, in tile order.
    public let previewRoles: [MultiCameraRole]
    /// Lenses one shutter press takes.
    public let captureRoles: [MultiCameraRole]
    /// `true` while Merge fixes the lenses to wide + ultra-wide; the user's own selection is kept aside.
    public let lockedToMergePair: Bool

    public init(previewRoles: [MultiCameraRole], captureRoles: [MultiCameraRole], lockedToMergePair: Bool) {
        self.previewRoles = previewRoles
        self.captureRoles = captureRoles
        self.lockedToMergePair = lockedToMergePair
    }
}

public enum MultiPhotoMergePreviewPolicy {
    /// Merge on and both lenses present: wide + ultra-wide only, in `allowedRoles` order.
    /// Otherwise every allowed lens is previewed and the user's selection is captured.
    public static func effectiveRoles(
        mode: MultiPhotoMergeMode,
        allowedRoles: [MultiCameraRole],
        selectedRoles: Set<MultiCameraRole>,
        availableRoles: Set<MultiCameraRole>
    ) -> MultiPhotoEffectiveRoles {
        let pair = allowedRoles.filter(WideExtendedCompositionPolicy.requiredRoles.contains)
        if mode == .wideExtended,
           pair.count == WideExtendedCompositionPolicy.requiredRoles.count,
           pair.allSatisfy(availableRoles.contains) {
            return MultiPhotoEffectiveRoles(previewRoles: pair, captureRoles: pair, lockedToMergePair: true)
        }
        return MultiPhotoEffectiveRoles(
            previewRoles: allowedRoles,
            captureRoles: allowedRoles.filter(selectedRoles.contains),
            lockedToMergePair: false
        )
    }

    /// The lens selection cannot change while Merge fixes it.
    public static func allowsSelectionToggle(in roles: MultiPhotoEffectiveRoles) -> Bool {
        !roles.lockedToMergePair
    }

    /// Where the wide feed sits on top of the ultra-wide feed: centred on the ultra-wide picture and
    /// smaller by `zoomRatio`. `ultraWideContent` is the rectangle the ultra-wide picture is drawn in
    /// (letterboxing already removed). When the two feeds differ in shape, the long side follows the
    /// ratio and the short side follows the wide feed's own shape (`wideAspectRatio`, width / height),
    /// because preview formats crop the sensor's short side.
    ///
    /// MERGEADJ1113: `adjustment` moves the centre by its offset (turned to the picture as drawn,
    /// `exifOrientation`, times the content's long side; y down) and divides the size by its scale.
    public static func wideRect(
        ultraWideContent content: CGRect,
        zoomRatio: Double,
        wideAspectRatio: CGFloat? = nil,
        adjustment: MultiPhotoMergeAdjustment = .identity,
        exifOrientation: Int = 1
    ) -> CGRect {
        guard content.width > 0, content.height > 0 else { return .zero }
        var ratio = CGFloat(
            zoomRatio.isFinite && WideExtendedCompositionPolicy.zoomRatioRange.contains(zoomRatio)
                ? zoomRatio
                : WideExtendedCompositionPolicy.baselineZoomRatio
        )
        if adjustment.scale != 1 {
            ratio = min(
                max(ratio * CGFloat(adjustment.scale), CGFloat(WideExtendedCompositionPolicy.zoomRatioRange.lowerBound)),
                CGFloat(WideExtendedCompositionPolicy.zoomRatioRange.upperBound)
            )
        }
        var width = content.width / ratio
        var height = content.height / ratio
        if let wideAspectRatio, wideAspectRatio.isFinite, wideAspectRatio > 0 {
            if content.width >= content.height {
                height = width / wideAspectRatio
            } else {
                width = height * wideAspectRatio
            }
        }
        let offset = adjustment.uprightOffset(exifOrientation: exifOrientation)
        let longSide = max(content.width, content.height)
        return CGRect(
            x: content.midX + CGFloat(offset.x) * longSide - width / 2,
            y: content.midY + CGFloat(offset.y) * longSide - height / 2,
            width: width,
            height: height
        )
    }

    /// A point of the ultra-wide picture (0…1 in `content`) as a point of the wide picture (0…1 in
    /// `wideRect`), or `nil` when the wide lens does not see it.
    public static func widePoint(
        forUltraWidePoint point: CGPoint,
        ultraWideContent content: CGRect,
        wideRect: CGRect
    ) -> CGPoint? {
        guard content.width > 0, content.height > 0, wideRect.width > 0, wideRect.height > 0 else { return nil }
        let x = (content.minX + point.x * content.width - wideRect.minX) / wideRect.width
        let y = (content.minY + point.y * content.height - wideRect.minY) / wideRect.height
        guard (0...1).contains(x), (0...1).contains(y) else { return nil }
        return CGPoint(x: x, y: y)
    }
}
