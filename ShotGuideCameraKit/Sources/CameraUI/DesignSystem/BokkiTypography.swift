import SwiftUI

// MARK: - BOKKI CAM 디자인 시스템 · 타이포그래피
//
// 산발적인 `.system(size:)` 호출을 11개 스타일로 고정한다.
// 기준: 현재 앱에서 실제로 쓰이는 크기(7, 7.5, 8, 9, 11, 12, 14, 15, 16, 17, 31, 42, 44, 76)를
// 7단 읽기 스케일 + 4단 수치 스케일로 정리한 값이다.
//
// 규칙
// - 수치(타임코드·ISO·셔터·FPS·거리)는 `readout`/`readoutLarge`만 쓴다. 자리수가 흔들리지 않아야 한다.
// - 10pt(`micro`) 미만은 쓰지 않는다. 기존 7~9pt 라벨은 `micro`로 올린다.
// - 대문자 라벨은 `tracking`을 함께 적용해 10~13pt에서도 판독되게 한다.

public enum BokkiTextStyle: String, Sendable, CaseIterable {
    /// 카운트다운·대형 타이머. 화면 폭을 크게 쓰는 단일 숫자.
    case countdown
    /// 화면당 하나의 큰 값(속도, 남은 시간).
    case hero
    /// 패널 제목.
    case display
    /// 섹션 제목.
    case title
    /// 행 제목·버튼 라벨.
    case headline
    /// 본문·설명.
    case body
    /// 컨트롤 라벨·탭.
    case label
    /// 보조 설명·캡션.
    case caption
    /// 최소 크기 라벨·배지.
    case micro
    /// 수치 소형(ISO·셔터·FPS).
    case readout
    /// 수치 대형(녹화 경과·타임코드).
    case readoutLarge

    public var size: CGFloat {
        switch self {
        case .countdown: 76
        case .hero: 44
        case .display: 28
        case .title: 22
        case .headline: 17
        case .body: 15
        case .label: 13
        case .caption: 12
        case .micro: 10
        case .readout: 12
        case .readoutLarge: 20
        }
    }

    public var weight: Font.Weight {
        switch self {
        case .countdown, .display: .bold
        case .hero, .title, .headline, .label, .micro, .readout, .readoutLarge: .semibold
        case .body: .regular
        case .caption: .medium
        }
    }

    public var design: Font.Design {
        switch self {
        case .countdown, .hero: .rounded
        case .readout, .readoutLarge: .monospaced
        default: .default
        }
    }

    /// 권장 행 높이(pt). `lineSpacing` 계산에 쓴다.
    public var lineHeight: CGFloat {
        switch self {
        case .countdown: 84
        case .hero: 52
        case .display: 34
        case .title: 28
        case .headline: 22
        case .body: 20
        case .label: 18
        case .caption: 16
        case .micro: 13
        case .readout: 16
        case .readoutLarge: 24
        }
    }

    /// 자간(pt). 대문자 라벨은 0.4 이상.
    public var tracking: CGFloat {
        switch self {
        case .micro: 0.6
        case .label, .caption: 0.4
        case .countdown, .hero, .display: -0.5
        default: 0
        }
    }

    /// 자리수가 변해도 폭이 흔들리지 않아야 하는 스타일.
    public var isNumeric: Bool {
        self == .readout || self == .readoutLarge || self == .countdown || self == .hero
    }

    public var font: Font {
        .system(size: size, weight: weight, design: design)
    }

    /// `Text`에 스타일을 한 번에 적용한다.
    public func apply(to text: Text) -> Text {
        var styled = text.font(font).tracking(tracking)
        if isNumeric {
            styled = styled.monospacedDigit()
        }
        return styled
    }
}

// MARK: - 사용 편의

public extension View {
    /// 뷰에 폰트·자간을 적용한다. 수치 고정이 필요하면 `Text.bokki(_:)`를 쓴다.
    func bokkiTextStyle(_ style: BokkiTextStyle) -> some View {
        self.font(style.font).tracking(style.tracking)
    }
}

public extension Text {
    /// 수치 스타일은 자리수 고정(`monospacedDigit`)까지 적용한다.
    func bokki(_ style: BokkiTextStyle) -> Text {
        style.apply(to: self)
    }
}
