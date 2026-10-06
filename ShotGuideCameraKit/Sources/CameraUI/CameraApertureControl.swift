import SwiftUI

/// APRDET1006: the six blades animate together instead of swapping fixed icons.
public struct CameraApertureIris: View {
    private let opening: Double

    public init(value: Double, range: ClosedRange<Double>) {
        opening = ApertureControlScale(range: range).openingFraction(value)
    }

    public var body: some View {
        ZStack {
            ApertureBlades(opening: opening)
                .fill(.foreground.opacity(0.25), style: FillStyle(eoFill: true))
            ApertureBladeEdges(opening: opening)
                .stroke(.foreground, style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
            Circle().stroke(.foreground, lineWidth: 1.4)
        }
        .padding(1)
        .aspectRatio(1, contentMode: .fit)
        .animation(.easeInOut(duration: 0.12), value: opening)
        .accessibilityHidden(true)
    }
}

private func irisPoint(in rect: CGRect, radius: Double, blade: Int, offset: Double = 0) -> CGPoint {
    let angle = Double(blade) * .pi / 3 - .pi / 2 + offset
    let size = Double(min(rect.width, rect.height)) / 2
    return CGPoint(x: rect.midX + size * radius * cos(angle),
                   y: rect.midY + size * radius * sin(angle))
}

private struct ApertureBlades: Shape {
    var opening: Double
    var animatableData: Double {
        get { opening }
        set { opening = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(ellipseIn: rect)
        path.move(to: irisPoint(in: rect, radius: opening, blade: 0))
        for blade in 1..<6 { path.addLine(to: irisPoint(in: rect, radius: opening, blade: blade)) }
        path.closeSubpath()
        return path
    }
}

private struct ApertureBladeEdges: Shape {
    var opening: Double
    var animatableData: Double {
        get { opening }
        set { opening = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for blade in 0..<6 {
            path.move(to: irisPoint(in: rect, radius: 1, blade: blade, offset: .pi / 3))
            path.addLine(to: irisPoint(in: rect, radius: opening, blade: blade))
            path.addLine(to: irisPoint(in: rect, radius: opening, blade: blade + 1))
        }
        return path
    }
}

/// A slider covers the full range; repeatable buttons select individual hundredths.
public struct CameraApertureEditor: View {
    @Binding private var value: Double
    private let scale: ApertureControlScale
    private let appliedValue: Double?
    private let accessibilityPrefix: String
    private let title: String

    public init(value: Binding<Double>, range: ClosedRange<Double>, appliedValue: Double? = nil,
                title: String, accessibilityPrefix: String) {
        _value = value
        scale = ApertureControlScale(range: range)
        self.appliedValue = appliedValue
        self.title = title
        self.accessibilityPrefix = accessibilityPrefix
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                CameraApertureIris(value: value, range: scale.range)
                    .foregroundStyle(.yellow)
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(ApertureControlScale.title(scale.clamped(value)))
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .accessibilityIdentifier(accessibilityPrefix + ".value")
                    if let appliedValue, appliedValue.isFinite, appliedValue > 0,
                       abs(appliedValue - scale.clamped(value)) >= 0.005 {
                        Text("Applied \(ApertureControlScale.title(appliedValue))")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .monospacedDigit()
                            .accessibilityIdentifier(accessibilityPrefix + ".applied")
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                stepButton(by: -1, symbol: "minus", label: "Open aperture")
                if scale.range.lowerBound < scale.range.upperBound {
                    Slider(value: Binding(get: { scale.clamped(value) }, set: { value = scale.rounded($0) }),
                           in: scale.range)
                        .tint(.yellow)
                        .accessibilityLabel(title)
                        .accessibilityValue(ApertureControlScale.title(scale.clamped(value)))
                        .accessibilityIdentifier(accessibilityPrefix)
                } else {
                    Capsule().fill(.white.opacity(0.2)).frame(height: 4)
                }
                stepButton(by: 1, symbol: "plus", label: "Close aperture")
            }
            HStack {
                Text(ApertureControlScale.title(scale.range.lowerBound))
                Spacer()
                Text("±0.01")
                Spacer()
                Text(ApertureControlScale.title(scale.range.upperBound))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
        }
        .foregroundStyle(.white)
    }

    private func stepButton(by steps: Int, symbol: String, label: String) -> some View {
        Button { value = scale.stepped(value, by: steps) } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.1), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!scale.canStep(value, by: steps))
        .opacity(scale.canStep(value, by: steps) ? 1 : 0.35)
        .accessibilityLabel(label)
        .accessibilityHint("Change f-number by 0.01")
        .accessibilityIdentifier(accessibilityPrefix + (steps < 0 ? ".decrease" : ".increase"))
    }
}
