import CameraOverlayKit
import SwiftUI
import UIKit

/// Creator overlay prompt: normalized frame storage plus the press-and-hold move/resize editor.
/// The frame is stored as "x,y,w,h" fractions of the camera canvas (the same space as
/// `CreatorPromptLayoutGeometry`), so it survives rotation and different screen sizes.
enum CreatorPromptOverlayFrame {
    static let minimumWidthFraction = 0.30
    static let minimumHeightFraction = 0.12

    static func parse(_ raw: String) -> CameraOverlayKit.NormalizedRect? {
        let tokens = raw.split(separator: ",")
        let parts = tokens.compactMap { Double($0) }
        guard tokens.count == 4, parts.count == 4, parts.allSatisfy(\.isFinite),
              parts[2] > 0, parts[3] > 0 else { return nil }
        return CameraOverlayKit.NormalizedRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
    }

    static func format(_ rect: CameraOverlayKit.NormalizedRect) -> String {
        String(format: "%.4f,%.4f,%.4f,%.4f", rect.x, rect.y, rect.width, rect.height)
    }

    /// Keeps a stored frame usable inside the currently available region.
    static func clamped(
        _ rect: CameraOverlayKit.NormalizedRect,
        in available: CameraOverlayKit.NormalizedRect
    ) -> CameraOverlayKit.NormalizedRect {
        let width = min(available.width, max(min(minimumWidthFraction, available.width), rect.width))
        let height = min(available.height, max(min(minimumHeightFraction, available.height), rect.height))
        let x = min(available.x + available.width - width, max(available.x, rect.x))
        let y = min(available.y + available.height - height, max(available.y, rect.y))
        return CameraOverlayKit.NormalizedRect(x: x, y: y, width: width, height: height)
    }
}

/// Edit layer shown after pressing and holding the overlay prompt: drag the body to move,
/// drag a corner to resize, tap outside the frame (or the check) to finish.
struct CreatorPromptFrameEditorOverlay: View {
    let canvas: CGSize
    let available: CGRect
    @Binding var frame: CGRect
    let onDone: () -> Void

    @State private var dragStartFrame: CGRect?

    private let handleSize: CGFloat = 30
    private let minimumSize = CGSize(width: 140, height: 96)

    private enum Corner: CaseIterable { case topLeading, topTrailing, bottomLeading, bottomTrailing }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { onDone() }
                .accessibilityHidden(true)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.95), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .frame(width: frame.width, height: frame.height)
                .contentShape(Rectangle())
                .position(x: frame.midX, y: frame.midY)
                .gesture(moveGesture)
                .accessibilityLabel("Prompt Frame")
                .accessibilityHint("Drag to move the prompt")
                .accessibilityIdentifier("shotguide.creator.prompt.frame")
            ForEach(Corner.allCases, id: \.self) { corner in
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 1))
                    .frame(width: handleSize * 0.6, height: handleSize * 0.6)
                    .frame(width: handleSize + 14, height: handleSize + 14)
                    .contentShape(Circle())
                    .position(point(for: corner))
                    .gesture(resizeGesture(corner))
                    .accessibilityLabel("Resize Prompt")
                    .accessibilityIdentifier("shotguide.creator.prompt.resize")
            }
            Button(action: onDone) {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.yellow))
            }
            .buttonStyle(.plain)
            .position(x: min(canvas.width - 30, frame.maxX - 8),
                      y: max(30, frame.minY - 26))
            .accessibilityLabel("Done")
            .accessibilityIdentifier("shotguide.creator.prompt.frame.done")
        }
        .frame(width: canvas.width, height: canvas.height)
    }

    private func point(for corner: Corner) -> CGPoint {
        let raw: CGPoint
        switch corner {
        case .topLeading: raw = CGPoint(x: frame.minX, y: frame.minY)
        case .topTrailing: raw = CGPoint(x: frame.maxX, y: frame.minY)
        case .bottomLeading: raw = CGPoint(x: frame.minX, y: frame.maxY)
        case .bottomTrailing: raw = CGPoint(x: frame.maxX, y: frame.maxY)
        }
        // Keep the whole grip on screen when the frame touches an edge.
        let inset = (handleSize + 14) / 2
        return CGPoint(x: min(canvas.width - inset, max(inset, raw.x)),
                       y: min(canvas.height - inset, max(inset, raw.y)))
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = dragStartFrame ?? frame
                dragStartFrame = start
                var next = start.offsetBy(dx: value.translation.width, dy: value.translation.height)
                next.origin.x = min(available.maxX - next.width, max(available.minX, next.origin.x))
                next.origin.y = min(available.maxY - next.height, max(available.minY, next.origin.y))
                frame = next
            }
            .onEnded { _ in dragStartFrame = nil }
    }

    private func resizeGesture(_ corner: Corner) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = dragStartFrame ?? frame
                dragStartFrame = start
                var minX = start.minX, maxX = start.maxX, minY = start.minY, maxY = start.maxY
                switch corner {
                case .topLeading, .bottomLeading:
                    minX = min(maxX - minimumSize.width, max(available.minX, minX + value.translation.width))
                case .topTrailing, .bottomTrailing:
                    maxX = max(minX + minimumSize.width, min(available.maxX, maxX + value.translation.width))
                }
                switch corner {
                case .topLeading, .topTrailing:
                    minY = min(maxY - minimumSize.height, max(available.minY, minY + value.translation.height))
                case .bottomLeading, .bottomTrailing:
                    maxY = max(minY + minimumSize.height, min(available.maxY, maxY + value.translation.height))
                }
                frame = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
            .onEnded { _ in dragStartFrame = nil }
    }
}
