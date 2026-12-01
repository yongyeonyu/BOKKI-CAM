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
        /// 주 동작. 강조색(블루) 면 + 잉크 라벨, 테두리 없음.
        case primary
        /// 보조 동작. 유리 면 + 1pt 강조 테두리(외곽선 캡슐).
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
            .overlay(Capsule().strokeBorder(border, lineWidth: borderWidth))
            .opacity(configuration.isPressed ? 0.86 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: BokkiMotion.instant), value: configuration.isPressed)
    }

    /// 신호색 면은 테두리 없이 면만, 보조 동작은 외곽선 캡슐로 구분한다.
    private var border: Color {
        switch prominence {
        case .primary, .destructive:
            return .clear
        case .quiet:
            return BokkiColors.strokeEmphasis.color
        }
    }

    private var borderWidth: CGFloat {
        prominence == .quiet ? BokkiStroke.thin : 0
    }

    /// 신호색 면 위에는 잉크, 유리 면 위에는 흰색. (white on blue 2.84:1 → 금지)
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
