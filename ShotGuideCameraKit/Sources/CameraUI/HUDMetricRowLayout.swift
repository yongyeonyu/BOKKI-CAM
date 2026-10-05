import Foundation

/// HUDGAP1004: rendered metric geometry matching the live value/unit baseline.
public enum HUDMetricRowLayout {
    public struct Frames: Equatable, Sendable {
        public let accent: CGRect
        public let title: CGRect
        public let valueRow: CGRect
    }

    public struct TextFrames: Equatable, Sendable {
        public let value: CGRect
        public let unit: CGRect
    }

    /// Returns empty finite frames when the widget frame is empty or invalid.
    /// The accent is leading-anchored; callers can mirror it for trailing layout.
    public static func frames(in widgetFrame: CGRect) -> Frames {
        guard isValid(widgetFrame) else {
            return Frames(accent: .zero, title: .zero, valueRow: .zero)
        }
        return Frames(
            accent: CGRect(
                x: widgetFrame.minX,
                y: widgetFrame.minY,
                width: widgetFrame.width * 0.24,
                height: widgetFrame.height * 0.03
            ),
            title: CGRect(
                x: widgetFrame.minX,
                y: widgetFrame.minY + widgetFrame.height * 0.08,
                width: widgetFrame.width,
                height: widgetFrame.height * 0.24
            ),
            valueRow: CGRect(
                x: widgetFrame.minX,
                y: widgetFrame.minY + widgetFrame.height * 0.34,
                width: widgetFrame.width,
                height: widgetFrame.height * 0.44
            )
        )
    }

    /// Places pre-fitted text boxes on one baseline and anchors the entire pair
    /// to the requested edge. Sizes are preserved; the caller owns fitting.
    public static func textFrames(
        in row: CGRect,
        valueSize: CGSize,
        valueAscender: CGFloat,
        unitSize: CGSize,
        unitAscender: CGFloat,
        alignment: HUDMetricAlignment,
        gap: CGFloat
    ) -> TextFrames {
        guard isValid(row),
              isValidText(size: valueSize, ascender: valueAscender),
              isValidText(size: unitSize, ascender: unitAscender) else {
            return emptyTextFrames
        }

        let descent = max(valueSize.height - valueAscender, unitSize.height - unitAscender)
        let ascent = max(valueAscender, unitAscender)
        let occupiedHeight = ascent + descent
        guard occupiedHeight.isFinite, occupiedHeight <= row.height else {
            return emptyTextFrames
        }

        let effectiveGap = gap.isFinite ? max(0, gap) : 0
        let textWidth = valueSize.width + unitSize.width
        guard textWidth.isFinite, textWidth <= row.width else {
            return emptyTextFrames
        }
        let effectiveGapWithinRow = min(effectiveGap, row.width - textWidth)
        let pairWidth = textWidth + effectiveGapWithinRow
        let pairMinX = alignment == .leading ? row.minX : row.maxX - pairWidth
        let baselineY = row.minY + (row.height - occupiedHeight) / 2 + ascent
        let valueFrame = CGRect(
            x: pairMinX,
            y: baselineY - valueAscender,
            width: valueSize.width,
            height: valueSize.height
        )
        let unitFrame = CGRect(
            x: valueFrame.maxX + effectiveGapWithinRow,
            y: baselineY - unitAscender,
            width: unitSize.width,
            height: unitSize.height
        )
        guard isFinite(valueFrame), isFinite(unitFrame) else {
            return emptyTextFrames
        }
        return TextFrames(value: valueFrame, unit: unitFrame)
    }

    private static var emptyTextFrames: TextFrames {
        TextFrames(value: .zero, unit: .zero)
    }

    private static func isValidText(size: CGSize, ascender: CGFloat) -> Bool {
        size.width.isFinite && size.height.isFinite &&
            size.width > 0 && size.height > 0 &&
            ascender.isFinite && ascender >= 0 && ascender <= size.height
    }

    private static func isValid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite &&
            rect.width.isFinite && rect.height.isFinite &&
            rect.width > 0 && rect.height > 0 &&
            rect.minX.isFinite && rect.maxX.isFinite &&
            rect.minY.isFinite && rect.maxY.isFinite
    }

    private static func isFinite(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite &&
            rect.width.isFinite && rect.height.isFinite &&
            rect.minX.isFinite && rect.maxX.isFinite &&
            rect.minY.isFinite && rect.maxY.isFinite
    }
}
