import Foundation
import SwiftUI

// MARK: - BOKKI CAM 디자인 시스템 · 색상 토큰
//
// 이 파일이 색의 유일한 출처다. 화면 코드에서 `.white.opacity(...)`,
// `.black.opacity(...)`, `Color(red:green:blue:)`를 직접 쓰지 않는다.
//
// 실측으로 확인한 규칙 세 가지:
//
// 1. 신호색(record·attention·success·accent)은 **면과 표시자**에만 쓴다.
//    라이트 배경 위 텍스트로 쓰면 대비가 무너진다.
//    blue on #F7F9FC = 2.69:1, amber = 1.95:1, success = 1.82:1 (AA 4.5 미달).
// 2. 신호색 면 위의 라벨은 흰색이 아니라 `BokkiColors.textOnSignal`(잉크)을 쓴다.
//    white on blue = 2.84:1 vs ink950 on blue = 7.10:1.
// 3. 프리뷰(임의의 장면) 위 텍스트는 색이 아니라 **스크림 위에서만** 읽힌다.
//    `BokkiColors.textPrimary` 등은 `BokkiScrim` 또는 유리 면 위에서 사용한다.
//
// 대비 수치는 WCAG 2.1 상대휘도식으로 계산하며 `BokkiDesignSystemTests`가 회귀를 막는다.

/// 앱 크롬이 그려질 배경 종류. BOKKI CAM의 촬영 화면은 항상 어둡다.
public enum BokkiColorScheme: String, Sendable, CaseIterable {
    case dark
    case light
}

/// 플랫폼에 종속되지 않는 sRGB 색 표현.
///
/// `SwiftUI.Color` 대신 이 값을 토큰의 원본으로 두는 이유:
/// - 대비 계산을 UIKit/AppKit 없이 단위 테스트에서 검증할 수 있다.
/// - 저장·직렬화가 필요할 때 그대로 쓸 수 있다(기존 `GuideColor`와 같은 접근).
public struct BokkiRGB: Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// `0xRRGGBB` 형태의 16진수.
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    public var hexString: String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    public func withAlpha(_ alpha: Double) -> BokkiRGB {
        BokkiRGB(red: red, green: green, blue: blue, alpha: alpha)
    }

    public var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    public func color(opacity: Double) -> Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }

    /// Core Graphics·UIKit 그리기(지도 경로, 영상에 합성되는 HUD)용 sRGB 색.
    public var cgColor: CGColor {
        cgColor(opacity: alpha)
    }

    public func cgColor(opacity: Double) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: opacity)
    }

    // MARK: 대비

    /// 반투명 색을 배경 위에 합성한 실제 표시 색.
    public func composited(over background: BokkiRGB) -> BokkiRGB {
        guard alpha < 1 else { return self }
        let a = max(0, min(1, alpha))
        return BokkiRGB(
            red: red * a + background.red * (1 - a),
            green: green * a + background.green * (1 - a),
            blue: blue * a + background.blue * (1 - a)
        )
    }

    /// WCAG 2.1 상대휘도.
    public var relativeLuminance: Double {
        func linear(_ value: Double) -> Double {
            let v = max(0, min(1, value))
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2.1 대비비(1:1 ~ 21:1). 투명도는 `background` 위 합성 후 계산한다.
    public func contrastRatio(over background: BokkiRGB) -> Double {
        let foreground = composited(over: background)
        let a = foreground.relativeLuminance
        let b = background.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

// MARK: - 원시 팔레트

/// 원시 색상값. 화면 코드에서는 직접 쓰지 않고 `BokkiColors`의 의미 토큰을 쓴다.
public enum BokkiPalette {
    // 잉크: 어두운 크롬의 기준 램프
    public static let ink950 = BokkiRGB(hex: 0x05070A)
    public static let ink900 = BokkiRGB(hex: 0x0B0E13)
    public static let ink800 = BokkiRGB(hex: 0x12161D)
    public static let ink700 = BokkiRGB(hex: 0x1A2029)
    public static let ink600 = BokkiRGB(hex: 0x232B36)
    public static let ink500 = BokkiRGB(hex: 0x2E3846)

    // 포그: 라이트 표면(설정 문서·지원 사이트·마케팅)
    public static let fog50 = BokkiRGB(hex: 0xF7F9FC)
    public static let fog100 = BokkiRGB(hex: 0xEDF1F7)
    public static let fog200 = BokkiRGB(hex: 0xDCE3EE)

    // 슬레이트: 라이트 표면 위 보조 텍스트
    public static let slate500 = BokkiRGB(hex: 0x5B6880)
    public static let slate600 = BokkiRGB(hex: 0x46536A)

    public static let white = BokkiRGB(hex: 0xFFFFFF)
    public static let black = BokkiRGB(hex: 0x000000)

    // 신호색: 촬영 상태와 시스템 표시. 면/표시자 전용.
    public static let signalRed = BokkiRGB(hex: 0xFF453A)
    public static let signalAmber = BokkiRGB(hex: 0xFF9F0A)
    public static let signalGreen = BokkiRGB(hex: 0x32D74B)
    /// 시스템 강조·라이드 HUD 지도 경로의 블루(DESIGNDJI1130).
    /// DJI 계열 블루 #0070D5는 다크 표면에서 4.11:1이라, 같은 색상 계열을 밝혀
    /// 다크 표면 7.10:1(AAA)을 확보했다. 이전 값은 시안 #00E0F2.
    public static let signalBlue = BokkiRGB(hex: 0x3D9CFF)
    /// 가이드 오버레이 기본색(기존 `GuideColor.yellow`와 동일).
    public static let guideYellow = BokkiRGB(hex: 0xFFD900)
}

// MARK: - 의미 토큰

/// 다크/라이트 두 값을 함께 갖는 의미 색상 토큰.
public struct BokkiSemanticColor: Hashable, Sendable {
    public let name: String
    public let dark: BokkiRGB
    public let light: BokkiRGB

    public init(name: String, dark: BokkiRGB, light: BokkiRGB) {
        self.name = name
        self.dark = dark
        self.light = light
    }

    public func rgb(for scheme: BokkiColorScheme) -> BokkiRGB {
        scheme == .dark ? dark : light
    }

    public func color(for scheme: BokkiColorScheme) -> Color {
        rgb(for: scheme).color
    }

    /// 앱 크롬은 다크 고정이므로 기본값은 다크.
    public var color: Color { dark.color }

    /// 다크 값에 불투명도를 적용한 색(눌림·비활성 표현용).
    public func color(opacity: Double) -> Color {
        dark.color(opacity: opacity)
    }

    /// 이 색을 `surface` 위에 올렸을 때의 대비비.
    public func contrast(on surface: BokkiSemanticColor, scheme: BokkiColorScheme = .dark) -> Double {
        rgb(for: scheme).contrastRatio(over: surface.rgb(for: scheme))
    }
}

// MARK: - 의미 색상 세트

public enum BokkiColors {

    // MARK: 표면

    /// 프리뷰 뒤 배경. 앱의 기준 표면.
    public static let viewfinder = BokkiSemanticColor(
        name: "surface.viewfinder", dark: BokkiPalette.ink950, light: BokkiPalette.fog50
    )
    /// 설정 패널 본문.
    public static let panel = BokkiSemanticColor(
        name: "surface.panel", dark: BokkiPalette.ink800, light: BokkiPalette.white
    )
    /// 패널 위에 한 단 올라간 카드/선택 행.
    public static let panelRaised = BokkiSemanticColor(
        name: "surface.panelRaised", dark: BokkiPalette.ink700, light: BokkiPalette.fog100
    )
    /// 프리뷰 위에 얹는 유리 면(칩·툴바).
    public static let glass = BokkiSemanticColor(
        name: "surface.glass",
        dark: BokkiPalette.white.withAlpha(0.08),
        light: BokkiPalette.ink950.withAlpha(0.06)
    )
    /// 눌린 상태·선택된 유리 면.
    public static let glassPressed = BokkiSemanticColor(
        name: "surface.glassPressed",
        dark: BokkiPalette.white.withAlpha(0.16),
        light: BokkiPalette.ink950.withAlpha(0.12)
    )

    // MARK: 텍스트

    /// 본문·수치의 기본 텍스트. 다크 표면 대비 20.17:1.
    public static let textPrimary = BokkiSemanticColor(
        name: "text.primary", dark: BokkiPalette.white, light: BokkiPalette.ink950
    )
    /// 보조 설명. 다크 표면 대비 10.34:1.
    public static let textSecondary = BokkiSemanticColor(
        name: "text.secondary", dark: BokkiPalette.white.withAlpha(0.72), light: BokkiPalette.slate600
    )
    /// 3차 라벨·단위. 다크 표면 대비 6.46:1. 본문에는 쓰지 않는다.
    public static let textTertiary = BokkiSemanticColor(
        name: "text.tertiary", dark: BokkiPalette.white.withAlpha(0.56), light: BokkiPalette.slate500
    )
    /// 비활성 텍스트. 다크 표면 대비 3.47:1 — 큰 글자·비필수에만.
    public static let textDisabled = BokkiSemanticColor(
        name: "text.disabled", dark: BokkiPalette.white.withAlpha(0.38), light: BokkiPalette.slate500.withAlpha(0.6)
    )
    /// 신호색 면 위의 라벨. 흰색 금지(white on blue 2.84:1).
    public static let textOnSignal = BokkiSemanticColor(
        name: "text.onSignal", dark: BokkiPalette.ink950, light: BokkiPalette.ink950
    )

    // MARK: 받침

    /// 프리뷰 위 컨트롤 캡슐·원형 버튼의 받침(검정 42%). 상단 바·렌즈 줄에서 반복되던 값.
    public static let backdrop = BokkiSemanticColor(
        name: "surface.backdrop", dark: BokkiPalette.black.withAlpha(0.42), light: BokkiPalette.white.withAlpha(0.42)
    )
    /// 프리뷰 위 편집 도구 바·라벨의 진한 받침(검정 72%, `BokkiScrim` 기본 세기와 같음).
    public static let backdropStrong = BokkiSemanticColor(
        name: "surface.backdropStrong", dark: BokkiPalette.black.withAlpha(0.72), light: BokkiPalette.white.withAlpha(0.72)
    )

    // MARK: 선

    /// 구분선·테두리 기본. 다크 표면 대비 1.9:1 — 장식용이며 정보를 담지 않는다.
    public static let stroke = BokkiSemanticColor(
        name: "stroke.base", dark: BokkiPalette.white.withAlpha(0.16), light: BokkiPalette.ink950.withAlpha(0.12)
    )
    /// 선택·포커스 테두리.
    public static let strokeEmphasis = BokkiSemanticColor(
        name: "stroke.emphasis", dark: BokkiPalette.white.withAlpha(0.28), light: BokkiPalette.ink950.withAlpha(0.24)
    )

    // MARK: 신호

    /// 녹화 중. 다크 표면 대비 5.92:1.
    public static let record = BokkiSemanticColor(
        name: "signal.record", dark: BokkiPalette.signalRed, light: BokkiPalette.signalRed
    )
    /// 주의·한계(저장 공간 부족, 미지원 사유 안내). 9.81:1.
    public static let attention = BokkiSemanticColor(
        name: "signal.attention", dark: BokkiPalette.signalAmber, light: BokkiPalette.signalAmber
    )
    /// 저장 완료·정상. 10.52:1.
    public static let success = BokkiSemanticColor(
        name: "signal.success", dark: BokkiPalette.signalGreen, light: BokkiPalette.signalGreen
    )
    /// 시스템 강조(주 동작 버튼, 지도 경로, 라이브 표시). 7.10:1.
    /// 행동 색은 이것 하나다. 넓은 면·장식에 쓰지 않는다.
    public static let accent = BokkiSemanticColor(
        name: "signal.accent", dark: BokkiPalette.signalBlue, light: BokkiPalette.signalBlue
    )
    /// 가이드 오버레이 선. 14.58:1.
    public static let guide = BokkiSemanticColor(
        name: "signal.guide", dark: BokkiPalette.guideYellow, light: BokkiPalette.guideYellow
    )

    /// 화면 코드에서 쓰는 전체 목록(문서·테스트의 누락 검사용).
    public static let all: [BokkiSemanticColor] = [
        viewfinder, panel, panelRaised, glass, glassPressed, backdrop, backdropStrong,
        textPrimary, textSecondary, textTertiary, textDisabled, textOnSignal,
        stroke, strokeEmphasis,
        record, attention, success, accent, guide
    ]
}
