import SwiftUI

// MARK: - BOKKI CAM 디자인 시스템 · 기본 컴포넌트
//
// 이 파일은 "새 UI"가 아니라 이미 반복 구현된 패턴을 고정한 것이다.
// 화면에 새 컨트롤을 추가하는 용도로 쓰지 않는다(프로젝트 규칙 UIMIN1017A).
//
// 포함: 스크림, 유리 칩, 상태 점, 수치 표시, 패널 표면, 캡슐 버튼 스타일.

// MARK: 스크림

/// 프리뷰 위 텍스트의 가독성을 확보하는 그라디언트.
///
/// 프리뷰는 임의의 장면이므로 "밝은 하늘"과 "야간" 모두에서 텍스트가 읽혀야 한다.
/// 색만으로는 해결되지 않으므로 텍스트는 반드시 스크림 또는 유리 면 위에 둔다.
public struct BokkiScrim: View {
    public enum Edge: Sendable { case top, bottom }

    private let edge: Edge
    private let strength: Double
    private let height: CGFloat?

    /// - Parameters:
    ///   - strength: 스크림 시작점의 검정 불투명도(0~1). 기본 0.72.
    ///   - height: 그라디언트 높이. nil이면 부모 높이를 따른다.
    public init(edge: Edge = .bottom, strength: Double = 0.72, height: CGFloat? = 120) {
        self.edge = edge
        self.strength = strength
        self.height = height
    }

    public var body: some View {
        LinearGradient(
            stops: [
                .init(color: BokkiPalette.black.color(opacity: strength), location: 0),
                .init(color: BokkiPalette.black.color(opacity: strength * 0.55), location: 0.55),
                .init(color: BokkiPalette.black.color(opacity: 0), location: 1)
            ],
            startPoint: edge == .top ? .top : .bottom,
            endPoint: edge == .top ? .bottom : .top
        )
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: 상태 점

/// 녹화·경고·정상 상태를 나타내는 점. 색만으로 구분하지 않도록 라벨과 함께 쓴다.
public struct BokkiStatusDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    private let color: Color
    private let diameter: CGFloat
    private let isPulsing: Bool

    public init(color: Color, diameter: CGFloat = 8, isPulsing: Bool = false) {
        self.color = color
        self.diameter = diameter
        self.isPulsing = isPulsing
    }

    public var body: some View {
        Circle()
            .fill(color)
            .frame(width: diameter, height: diameter)
            .overlay {
                if isPulsing && !reduceMotion {
                    Circle()
                        .stroke(color.opacity(0.6), lineWidth: BokkiStroke.thin)
                        .scaleEffect(expanded ? 2.1 : 1)
                        .opacity(expanded ? 0 : 0.9)
                }
            }
            .onAppear {
                guard isPulsing, !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) {
                    expanded = true
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: 수치 표시

/// 자리수가 흔들리지 않는 수치 표시. ISO·셔터·FPS·경과 시간에 쓴다.
public struct BokkiReadout: View {
    private let value: String
    private let unit: String?
    private let style: BokkiTextStyle
    private let tint: Color

    public init(_ value: String, unit: String? = nil, style: BokkiTextStyle = .readout, tint: Color = BokkiColors.textPrimary.color) {
        self.value = value
        self.unit = unit
        self.style = style
        self.tint = tint
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: BokkiSpacing.xxs) {
            Text(value).bokki(style)
            if let unit {
                Text(unit)
                    .bokkiTextStyle(.micro)
                    .foregroundStyle(BokkiColors.textTertiary.color)
            }
        }
        .foregroundStyle(tint)
        .accessibilityElement(children: .combine)
    }
}

// MARK: 유리 칩

/// 프리뷰 위에 얹는 라벨·토글. 높이 32pt, 캡슐.
public struct BokkiGlassChip: View {
    private let title: String
    private let systemImage: String?
    private let state: BokkiControlState
    private let tint: Color?

    public init(_ title: String, systemImage: String? = nil, state: BokkiControlState = .enabled, tint: Color? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.state = state
        self.tint = tint
    }

    public var body: some View {
        HStack(spacing: BokkiSpacing.sm) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
            }
            Text(title).bokkiTextStyle(.label)
        }
        .foregroundStyle(tint ?? BokkiColors.textPrimary.color)
        .padding(.horizontal, BokkiSpacing.lg)
        .frame(height: 32)
        .background(Capsule().fill(state == .selected ? BokkiColors.glassPressed.color : BokkiColors.glass.color))
        .overlay(Capsule().strokeBorder(BokkiColors.stroke.color, lineWidth: BokkiStroke.hairline))
        .opacity(state.opacity)
        .allowsHitTesting(state.isInteractive)
        .accessibilityValue(state.accessibilityValue ?? "")
    }
}

// MARK: 패널 표면

/// 설정 패널·메뉴의 표면. 반경·테두리·그림자를 한 곳에서 고정한다.
public struct BokkiPanelSurface: ViewModifier {
    private let radius: CGFloat
    private let shadow: BokkiShadow

    public init(radius: CGFloat = BokkiRadius.lg, shadow: BokkiShadow = .floating) {
        self.radius = radius
        self.shadow = shadow
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(BokkiColors.panel.color, in: shape)
            .overlay(shape.strokeBorder(BokkiColors.stroke.color, lineWidth: BokkiStroke.hairline))
            .clipShape(shape)
            .shadow(color: shadow.color.color, radius: shadow.radius, y: shadow.y)
    }
}

public extension View {
    func bokkiPanel(radius: CGFloat = BokkiRadius.lg, shadow: BokkiShadow = .floating) -> some View {
        modifier(BokkiPanelSurface(radius: radius, shadow: shadow))
    }
}

// MARK: 버튼

/// 캡슐 버튼. 최소 44pt 터치 영역과 눌림 피드백을 보장한다.
public struct BokkiCapsuleButtonStyle: ButtonStyle {
    public enum Prominence: Sendable {
        /// 주 동작. 시안 면 + 잉크 라벨.
        case primary
        /// 보조 동작. 유리 면.
        case quiet
        /// 파괴·중단 동작. 레코드 면 + 잉크 라벨.
        case destructive
    }

    private let prominence: Prominence

    public init(_ prominence: Prominence = .quiet) {
        self.prominence = prominence
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .bokkiTextStyle(.label)
            .foregroundStyle(foreground)
            .padding(.horizontal, BokkiSpacing.xl)
            .frame(minHeight: BokkiHitTarget.minimum)
            .background(Capsule().fill(fill(pressed: configuration.isPressed)))
            .overlay(Capsule().strokeBorder(BokkiColors.stroke.color, lineWidth: BokkiStroke.hairline))
            .opacity(configuration.isPressed ? 0.86 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: BokkiMotion.instant), value: configuration.isPressed)
    }

    /// 신호색 면 위에는 잉크, 유리 면 위에는 흰색. (white on cyan 1.62:1 → 금지)
    private var foreground: Color {
        switch prominence {
        case .primary, .destructive:
            return BokkiColors.textOnSignal.color
        case .quiet:
            return BokkiColors.textPrimary.color
        }
    }

    private func fill(pressed: Bool) -> Color {
        switch prominence {
        case .primary:
            return BokkiColors.accent.color(opacity: pressed ? 0.82 : 1)
        case .destructive:
            return BokkiColors.record.color(opacity: pressed ? 0.82 : 1)
        case .quiet:
            return pressed ? BokkiColors.glassPressed.color : BokkiColors.glass.color
        }
    }
}
