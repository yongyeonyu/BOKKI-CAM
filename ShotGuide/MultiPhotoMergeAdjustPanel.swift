import CameraCore
import CameraUI
import SwiftUI
import UIKit

/// MERGEADJ1113: the lens alignment panel over the merge preview. Four values, each moved one smallest
/// step per press (a held button repeats), plus Reset and Done. The panel only reports presses; the
/// values and what a press means on the sensor are the caller's.
struct MultiPhotoMergeAdjustPanel: View {
    enum Row: String, CaseIterable {
        case horizontal
        case vertical
        case size
        case distortion

        var title: String {
            switch self {
            case .horizontal: "Left / Right"
            case .vertical: "Up / Down"
            case .size: "Size"
            case .distortion: "Distortion"
            }
        }

        /// VoiceOver names for the two buttons.
        var stepLabels: (minus: String, plus: String) {
            switch self {
            case .horizontal: ("Move left", "Move right")
            case .vertical: ("Move up", "Move down")
            case .size: ("Smaller ratio", "Larger ratio")
            case .distortion: ("Less distortion correction", "More distortion correction")
            }
        }
    }

    /// `wide` for a phone held upright, `tall` for one held sideways (the panel is then turned a quarter).
    enum Arrangement {
        case wide
        case tall
    }

    static let identifierPrefix = "shotguide.multi-photo.merge-adjust"

    private enum Metrics {
        // MERGEADJ1113 (11/13, user): the − / + buttons meet the design system's minimum touch size (was 30 pt).
        static let rowHeight: CGFloat = BokkiHitTarget.minimum
        static let stepWidth: CGFloat = BokkiHitTarget.minimum
        static let valueWidth: CGFloat = 68
        static let labelWidth: CGFloat = 84
        static let labelHeight: CGFloat = 14
        static let actionWidth: CGFloat = 72
        static let rowSpacing: CGFloat = BokkiSpacing.xs
        static let padding: CGFloat = 10
        static var stepperWidth: CGFloat { stepWidth * 2 + valueWidth }
    }

    /// The panel's fixed size, so the caller can fit it under the wide box before it is drawn.
    static func size(for arrangement: Arrangement) -> CGSize {
        let rows = CGFloat(Row.allCases.count)
        switch arrangement {
        case .wide:
            return CGSize(
                width: Metrics.labelWidth + BokkiSpacing.sm + Metrics.stepperWidth + Metrics.padding
                    + Metrics.actionWidth + Metrics.padding * 2,
                height: rows * Metrics.rowHeight + (rows - 1) * Metrics.rowSpacing + Metrics.padding * 2
            )
        case .tall:
            let row = Metrics.labelHeight + BokkiSpacing.xxs + Metrics.rowHeight
            return CGSize(
                width: Metrics.stepperWidth + Metrics.padding * 2,
                height: rows * row + (rows - 1) * Metrics.rowSpacing + BokkiSpacing.sm
                    + BokkiHitTarget.minimum + Metrics.padding * 2
            )
        }
    }

    let arrangement: Arrangement
    let values: [Row: String]
    let canReset: Bool
    /// One step: -1 for the minus button, +1 for the plus button.
    let onStep: (Row, Int) -> Void
    let onReset: () -> Void
    let onDone: () -> Void

    var body: some View {
        Group {
            switch arrangement {
            case .wide:
                HStack(alignment: .center, spacing: Metrics.padding) {
                    VStack(spacing: Metrics.rowSpacing) {
                        ForEach(Row.allCases, id: \.self) { row in
                            HStack(spacing: BokkiSpacing.sm) {
                                title(row).frame(width: Metrics.labelWidth, alignment: .leading)
                                stepper(row)
                            }
                        }
                    }
                    VStack(spacing: BokkiSpacing.md) {
                        resetButton
                        doneButton
                    }
                    .frame(width: Metrics.actionWidth)
                }
            case .tall:
                VStack(spacing: Metrics.rowSpacing) {
                    ForEach(Row.allCases, id: \.self) { row in
                        VStack(spacing: BokkiSpacing.xxs) {
                            title(row).frame(width: Metrics.stepperWidth, height: Metrics.labelHeight, alignment: .leading)
                            stepper(row)
                        }
                    }
                    HStack(spacing: BokkiSpacing.md) {
                        resetButton
                        doneButton
                    }
                    .padding(.top, BokkiSpacing.sm - Metrics.rowSpacing)
                }
            }
        }
        .padding(Metrics.padding)
        .frame(width: Self.size(for: arrangement).width, height: Self.size(for: arrangement).height)
        .bokkiPanel(radius: BokkiRadius.md, shadow: .raised)
        // A touch on the panel itself must not reach the preview under it (tap to focus).
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(Self.identifierPrefix).panel")
    }

    private func title(_ row: Row) -> some View {
        Text(verbatim: row.title)
            .bokki(.caption)
            .lineLimit(1)
            .foregroundStyle(BokkiColors.textSecondary.color)
            .accessibilityHidden(true)
    }

    private func stepper(_ row: Row) -> some View {
        HStack(spacing: 0) {
            MultiPhotoMergeAdjustStepButton(
                systemImage: "minus",
                label: row.stepLabels.minus,
                identifier: "\(Self.identifierPrefix).\(row.rawValue).minus"
            ) { onStep(row, -1) }
            Text(verbatim: values[row] ?? "")
                .bokki(.readout)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(BokkiColors.textPrimary.color)
                .frame(width: Metrics.valueWidth, height: Metrics.rowHeight)
                .accessibilityLabel(Text(verbatim: row.title))
                .accessibilityValue(Text(verbatim: values[row] ?? ""))
                .accessibilityIdentifier("\(Self.identifierPrefix).\(row.rawValue).value")
            MultiPhotoMergeAdjustStepButton(
                systemImage: "plus",
                label: row.stepLabels.plus,
                identifier: "\(Self.identifierPrefix).\(row.rawValue).plus"
            ) { onStep(row, 1) }
        }
        .frame(width: Metrics.stepperWidth, height: Metrics.rowHeight)
        .background(Capsule().fill(BokkiColors.glass.color))
        .overlay(Capsule().strokeBorder(BokkiColors.stroke.color, lineWidth: BokkiStroke.hairline))
    }

    private var resetButton: some View {
        Button(action: onReset) { Text(verbatim: "Reset").lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity) }
            .buttonStyle(BokkiCapsuleButtonStyle(.quiet))
            .disabled(!canReset)
            .opacity(canReset ? 1 : 0.5)
            .accessibilityIdentifier("\(Self.identifierPrefix).reset")
    }

    private var doneButton: some View {
        Button(action: onDone) { Text(verbatim: "Done").lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity) }
            .buttonStyle(BokkiCapsuleButtonStyle(.primary))
            .accessibilityIdentifier("\(Self.identifierPrefix).done")
    }
}

/// One step on touch down; held, it repeats after 0.35 s at about 12 steps a second.
private struct MultiPhotoMergeAdjustStepButton: View {
    let systemImage: String
    let label: String
    let identifier: String
    let action: () -> Void

    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        Image(systemName: systemImage)
            .font(BokkiTextStyle.label.font)
            .foregroundStyle(BokkiColors.textPrimary.color)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Capsule().fill(repeatTask == nil ? Color.clear : BokkiColors.glassPressed.color))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in begin() }
                    .onEnded { _ in end() }
            )
            .onDisappear { end() }
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(identifier)
            .accessibilityAction { action() }
    }

    private func begin() {
        guard repeatTask == nil else { return }
        action()
        repeatTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            while !Task.isCancelled {
                action()
                try? await Task.sleep(for: .milliseconds(83))
            }
        }
    }

    private func end() {
        repeatTask?.cancel()
        repeatTask = nil
    }
}

/// MERGEZOOM1113: the merge preview's touches while the adjust panel is open. Two fingers pinch, one
/// finger drags, a double tap asks for 1x. A single tap does nothing here: the person is lining the
/// lenses up, and a tap at the end of a drag must not move the focus.
struct MultiPhotoMergeZoomGestureView: UIViewRepresentable {
    enum Phase {
        case began
        case changed
        case ended
    }

    /// `location` is in this view's coordinates; `magnification` is relative to the start of the gesture
    /// (1 for a drag).
    let onTransform: (Phase, CGPoint, CGFloat) -> Void
    let onDoubleTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        let pinch = UIPinchGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handlePinch(_:))
        )
        let pan = UIPanGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handlePan(_:))
        )
        pan.maximumNumberOfTouches = 1
        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(pinch)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(doubleTap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject {
        var parent: MultiPhotoMergeZoomGestureView

        init(parent: MultiPhotoMergeZoomGestureView) {
            self.parent = parent
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            guard let view = gesture.view else { return }
            switch gesture.state {
            case .began:
                parent.onTransform(.began, gesture.location(in: view), 1)
            case .changed:
                // With one finger lifted the centroid jumps to the other; wait for the end instead.
                guard gesture.numberOfTouches >= 2 else { return }
                parent.onTransform(.changed, gesture.location(in: view), gesture.scale)
            case .ended, .cancelled, .failed:
                parent.onTransform(.ended, gesture.location(in: view), gesture.scale)
            default:
                break
            }
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            switch gesture.state {
            case .began:
                // The recogniser starts after a few points of travel; the picture is taken hold of
                // where the finger first touched, so it does not jump.
                let translation = gesture.translation(in: view)
                let location = gesture.location(in: view)
                parent.onTransform(
                    .began, CGPoint(x: location.x - translation.x, y: location.y - translation.y), 1
                )
                parent.onTransform(.changed, location, 1)
            case .changed:
                parent.onTransform(.changed, gesture.location(in: view), 1)
            case .ended, .cancelled, .failed:
                parent.onTransform(.ended, gesture.location(in: view), 1)
            default:
                break
            }
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended else { return }
            parent.onDoubleTap()
        }
    }
}
