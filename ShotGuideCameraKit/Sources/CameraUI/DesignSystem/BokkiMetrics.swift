import CoreGraphics
import SwiftUI

// MARK: - BOKKI CAM 디자인 시스템 · 간격·형태·모션

/// 4pt 그리드 기반 간격. 값 사이를 임의로 만들지 않는다.
public enum BokkiSpacing {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 6
    public static let md: CGFloat = 8
    public static let lg: CGFloat = 12
    public static let xl: CGFloat = 16
    public static let xxl: CGFloat = 20
    public static let xxxl: CGFloat = 24
    public static let huge: CGFloat = 32
    public static let giant: CGFloat = 40

    public static let all: [CGFloat] = [xxs, xs, sm, md, lg, xl, xxl, xxxl, huge, giant]
}

/// 모서리 반경. 화면 코드의 15가지 임의 값(2~999)을 7단으로 정리한 값이다.
public enum BokkiRadius {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 20
    public static let xxl: CGFloat = 28
    /// 캡슐(알약) 형태. 실제 값은 `Capsule()`을 쓴다.
    public static let capsule: CGFloat = 999

    public static let all: [CGFloat] = [xs, sm, md, lg, xl, xxl, capsule]
}

/// 선 두께. 1pt 미만은 Retina에서 흐려지므로 hairline만 허용한다.
public enum BokkiStroke {
    public static let hairline: CGFloat = 0.5
    public static let thin: CGFloat = 1
    public static let medium: CGFloat = 1.5
    public static let focus: CGFloat = 2
}

/// 터치 영역. 장갑·한 손 조작을 기준으로 한다.
public enum BokkiHitTarget {
    /// 절대 하한. 이보다 작은 컨트롤은 `contentShape`로 44pt를 확보해야 한다.
    public static let minimum: CGFloat = 44
    /// 촬영 화면의 일반 컨트롤.
    public static let comfortable: CGFloat = 48
    /// 셔터·녹화 등 주 동작.
    public static let primary: CGFloat = 56
    /// 인접 컨트롤 사이 최소 간격.
    public static let spacing: CGFloat = BokkiSpacing.md
}

/// 모션. 값은 초 단위이며 피드백 목적만 허용한다.
public enum BokkiMotion {
    public static let instant: Double = 0.09
    public static let quick: Double = 0.14
    public static let standard: Double = 0.20
    public static let slow: Double = 0.32

    /// 패널·시트 등장.
    public static let springResponse: Double = 0.28
    public static let springDamping: Double = 0.86

    /// 상태 전환 애니메이션.
    public static func animation(_ duration: Double = standard, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: duration)
    }

    /// 등장 애니메이션.
    public static func entrance(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: springResponse, dampingFraction: springDamping)
    }

    /// 실제 적용 시간(모션 줄이기 시 0). 테스트·로그 기록용.
    public static func effectiveDuration(_ duration: Double, reduceMotion: Bool) -> Double {
        reduceMotion ? 0 : duration
    }
}

/// 그림자. 프리뷰 위에서는 그림자 대신 스크림을 쓴다(그림자는 밝은 장면에서 보이지 않는다).
public struct BokkiShadow: Sendable, Hashable {
    public let color: BokkiRGB
    public let radius: CGFloat
    public let y: CGFloat

    public init(color: BokkiRGB, radius: CGFloat, y: CGFloat) {
        self.color = color
        self.radius = radius
        self.y = y
    }

    public static let none = BokkiShadow(color: BokkiPalette.black.withAlpha(0), radius: 0, y: 0)
    /// 패널이 프리뷰 위에 떠 있을 때.
    public static let floating = BokkiShadow(color: BokkiPalette.black.withAlpha(0.35), radius: 18, y: 6)
    /// 카드·메뉴.
    public static let raised = BokkiShadow(color: BokkiPalette.black.withAlpha(0.22), radius: 10, y: 3)
}
