import Foundation

/// PIPMAX1003: scale the visible mask uniformly until its first edge reaches the canvas.
public enum PiPLayoutGeometry {
    public static func resolvedFrame(
        normalizedRect: CGRect,
        in bounds: CGRect,
        isCircle: Bool,
        outputAspectRatio: CGFloat? = nil,
        referenceCanvasAspectRatio: CGFloat? = nil,
        edgeInset: CGFloat = 0,
        presentationScale: CGFloat = 1
    ) -> CGRect {
        guard valid(bounds), valid(normalizedRect) else { return .zero }
        let inset = edgeInset.isFinite ? max(0, edgeInset) : 0
        let safe = bounds.insetBy(dx: min(inset, bounds.width / 2), dy: min(inset, bounds.height / 2))
        guard valid(safe) else { return .zero }
        let center = CGPoint(x: safe.minX + normalizedRect.midX * safe.width,
                             y: safe.minY + normalizedRect.midY * safe.height)
        var size = CGSize(width: normalizedRect.width * safe.width,
                          height: normalizedRect.height * safe.height)
        if let reference = referenceCanvasAspectRatio, reference.isFinite, reference > 0 {
            // Keep the same size relative to the short canvas edge when preview and movie aspects differ.
            let referenceBounds = CGRect(x: 0, y: 0, width: reference, height: 1)
            let referenceFrame = resolvedFrame(normalizedRect: normalizedRect, in: referenceBounds,
                                               isCircle: isCircle, outputAspectRatio: outputAspectRatio)
            let scale = min(safe.width, safe.height) / min(referenceBounds.width, referenceBounds.height)
            size = CGSize(width: referenceFrame.width * scale, height: referenceFrame.height * scale)
        } else if isCircle {
            let side = min(size.width, size.height)
            size = CGSize(width: side, height: side)
        } else if let ratio = outputAspectRatio, ratio.isFinite, ratio > 0 {
            let width = sqrt(size.width * size.height * ratio)
            size = CGSize(width: width, height: width / ratio)
        }
        let overscan = presentationScale.isFinite ? max(1, presentationScale) : 1
        let fit = min(1, safe.width / (size.width * overscan), safe.height / (size.height * overscan))
        size = CGSize(width: size.width * fit, height: size.height * fit)
        return centeredFrame(size: size, center: center, in: safe, presentationScale: overscan)
    }

    public static func resizedNormalizedRect(
        _ normalizedRect: CGRect,
        in bounds: CGRect,
        scale requestedScale: CGFloat,
        isCircle: Bool,
        outputAspectRatio: CGFloat? = nil,
        referenceCanvasAspectRatio: CGFloat? = nil
    ) -> CGRect {
        let start = resolvedFrame(normalizedRect: normalizedRect, in: bounds,
                                  isCircle: isCircle, outputAspectRatio: outputAspectRatio,
                                  referenceCanvasAspectRatio: referenceCanvasAspectRatio)
        guard valid(start) else { return normalizedRect }
        let maximumScale = min(bounds.width / start.width, bounds.height / start.height)
        let minimumScale = isCircle
            ? min(bounds.width, bounds.height) * 0.16 / start.width
            : max(bounds.width * 0.16 / start.width, bounds.height * 0.12 / start.height)
        let requested = requestedScale.isFinite ? max(0, requestedScale) : 1
        let scale = min(max(requested, min(minimumScale, maximumScale)), maximumScale)
        let frame = centeredFrame(size: CGSize(width: start.width * scale, height: start.height * scale),
                                  center: CGPoint(x: start.midX, y: start.midY), in: bounds)
        return CGRect(x: (frame.minX - bounds.minX) / bounds.width,
                      y: (frame.minY - bounds.minY) / bounds.height,
                      width: frame.width / bounds.width, height: frame.height / bounds.height)
    }

    private static func centeredFrame(size: CGSize, center: CGPoint, in bounds: CGRect,
                                      presentationScale: CGFloat = 1) -> CGRect {
        let halfWidth = size.width * presentationScale / 2
        let halfHeight = size.height * presentationScale / 2
        let x = min(max(center.x, bounds.minX + halfWidth), bounds.maxX - halfWidth)
        let y = min(max(center.y, bounds.minY + halfHeight), bounds.maxY - halfHeight)
        return CGRect(x: x - size.width / 2, y: y - size.height / 2,
                      width: size.width, height: size.height)
    }

    private static func valid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite && rect.height.isFinite
            && rect.width > 0 && rect.height > 0
    }
}
