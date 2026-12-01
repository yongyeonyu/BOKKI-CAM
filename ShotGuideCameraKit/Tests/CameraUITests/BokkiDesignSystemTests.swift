import XCTest
@testable import CameraUI

/// 디자인 토큰 회귀 검사.
///
/// 이 테스트가 막는 것: 누군가 토큰 값을 "조금 더 예쁘게" 바꿔 대비·스케일 규칙을 깨는 변경.
/// 실패하면 docs/design-system.md의 표를 함께 갱신해야 한다.
final class BokkiDesignSystemTests: XCTestCase {

    // MARK: 색 · 대비

    func testTextTokensMeetWCAGOnDarkViewfinder() {
        let surface = BokkiColors.viewfinder

        XCTAssertGreaterThanOrEqual(
            BokkiColors.textPrimary.contrast(on: surface, scheme: .dark), 7.0,
            "본문 기본 텍스트는 AAA(7:1)를 만족해야 한다"
        )
        XCTAssertGreaterThanOrEqual(
            BokkiColors.textSecondary.contrast(on: surface, scheme: .dark), 4.5,
            "보조 텍스트는 AA(4.5:1)를 만족해야 한다"
        )
        XCTAssertGreaterThanOrEqual(
            BokkiColors.textTertiary.contrast(on: surface, scheme: .dark), 4.5,
            "3차 텍스트도 본문 크기에서 AA를 만족해야 한다"
        )
        XCTAssertGreaterThanOrEqual(
            BokkiColors.textDisabled.contrast(on: surface, scheme: .dark), 3.0,
            "비활성 텍스트는 비텍스트 AA(3:1) 이상"
        )
    }

    func testTextTokensMeetWCAGOnLightSurface() {
        let surface = BokkiColors.viewfinder
        XCTAssertGreaterThanOrEqual(BokkiColors.textPrimary.contrast(on: surface, scheme: .light), 7.0)
        XCTAssertGreaterThanOrEqual(BokkiColors.textSecondary.contrast(on: surface, scheme: .light), 4.5)
        XCTAssertGreaterThanOrEqual(BokkiColors.textTertiary.contrast(on: surface, scheme: .light), 4.5)
    }

    /// 신호색을 라이트 표면의 "텍스트"로 쓰면 안 된다는 규칙을 수치로 고정한다.
    func testSignalColorsAreNotUsableAsTextOnLightSurface() {
        let light = BokkiColors.viewfinder
        for token in [BokkiColors.accent, BokkiColors.attention, BokkiColors.success] {
            let ratio = token.contrast(on: light, scheme: .light)
            XCTAssertLessThan(ratio, 4.5, "\(token.name)을 라이트 배경 텍스트로 쓰면 AA 미달이어야 한다(현재 \(ratio))")
        }
    }

    /// 신호색은 다크 표면의 면·표시자로는 충분히 밝아야 한다.
    func testSignalColorsAreVisibleOnDarkSurface() {
        let dark = BokkiColors.viewfinder
        for token in [BokkiColors.record, BokkiColors.attention, BokkiColors.success, BokkiColors.accent, BokkiColors.guide] {
            XCTAssertGreaterThanOrEqual(
                token.contrast(on: dark, scheme: .dark), 4.5,
                "\(token.name)이 다크 표면에서 4.5:1 미만이면 상태 표시로 부적합하다"
            )
        }
    }

    /// 신호색 면 위 라벨은 흰색이 아니라 잉크여야 한다.
    func testSignalFillsUseInkLabelNotWhite() {
        let white = BokkiPalette.white
        let ink = BokkiColors.textOnSignal.dark

        for token in [BokkiColors.accent, BokkiColors.attention, BokkiColors.success] {
            let fill = token.dark
            XCTAssertGreaterThanOrEqual(
                ink.contrastRatio(over: fill), 4.5,
                "\(token.name) 면 위 잉크 라벨은 AA를 만족해야 한다"
            )
            XCTAssertLessThan(
                white.contrastRatio(over: fill), 3.0,
                "\(token.name) 면 위 흰색 라벨은 3:1 미만이어야 한다(사용 금지 근거)"
            )
        }
    }

    /// 유리 면 위에서도 보조 텍스트가 읽혀야 한다.
    func testTextOnGlassKeepsContrast() {
        let glass = BokkiColors.glass.dark.composited(over: BokkiColors.viewfinder.dark)
        XCTAssertGreaterThanOrEqual(BokkiColors.textPrimary.dark.contrastRatio(over: glass), 7.0)
        XCTAssertGreaterThanOrEqual(BokkiColors.textSecondary.dark.contrastRatio(over: glass), 4.5)
    }

    /// 토큰 이름은 문서·로그의 키로 쓰이므로 중복이 없어야 한다.
    func testSemanticTokenNamesAreUnique() {
        let names = BokkiColors.all.map(\.name)
        XCTAssertEqual(Set(names).count, names.count, "중복된 토큰 이름: \(names)")
    }

    /// 강조색은 DJI 계열 블루를 다크 표면용으로 밝힌 #3D9CFF(DESIGNDJI1130).
    /// 값이 바뀌면 라이드 HUD 경로와 문서 대비표도 함께 바뀌므로 값 자체를 고정한다.
    func testAccentIsBrightenedEngineeringBlue() {
        XCTAssertEqual(BokkiColors.accent.dark.hexString, "#3D9CFF")
        XCTAssertGreaterThanOrEqual(
            BokkiColors.accent.contrast(on: BokkiColors.viewfinder, scheme: .dark), 7.0,
            "지도 경로·주 동작 버튼이 밝은 장면 스크림 위에서도 보이도록 다크 표면 AAA 유지"
        )
        XCTAssertGreaterThanOrEqual(
            BokkiColors.accent.contrast(on: BokkiColors.panel, scheme: .dark), 4.5,
            "패널 위 선택 링·버튼도 AA 이상"
        )
    }

    /// DJI 원칙: 제목은 semibold(600) 이하. 큰 수치(카운트다운)만 예외.
    func testHeadingsAreNoHeavierThanSemibold() {
        for style in [BokkiTextStyle.display, .title, .headline, .hero] {
            XCTAssertNotEqual(style.weight, .bold, "\(style)는 semibold 이하여야 한다")
            XCTAssertNotEqual(style.weight, .heavy)
            XCTAssertNotEqual(style.weight, .black)
        }
    }

    /// 기존 `GuideColor.yellow`(1, 0.85, 0)와 같은 값.
    func testGuideYellowKeepsLegacyGuideColor() {
        XCTAssertEqual(BokkiColors.guide.dark.hexString, "#FFD900")
    }

    // MARK: 타이포

    func testReadingTypeScaleIsStrictlyOrdered() {
        let reading: [BokkiTextStyle] = [.micro, .caption, .label, .body, .headline, .title, .display, .hero, .countdown]
        let sizes = reading.map(\.size)
        for (small, large) in zip(sizes, sizes.dropFirst()) {
            XCTAssertLessThan(small, large, "읽기 스케일이 역전되었다: \(sizes)")
        }
    }

    func testNoStyleIsSmallerThanTenPoints() {
        for style in BokkiTextStyle.allCases {
            XCTAssertGreaterThanOrEqual(style.size, 10, "\(style)가 10pt 미만이면 A13 실기기에서 판독 불가")
        }
    }

    func testLineHeightLeavesRoomForDescenders() {
        for style in BokkiTextStyle.allCases {
            XCTAssertGreaterThanOrEqual(
                style.lineHeight, style.size * 1.08,
                "\(style) 행 높이가 글자 크기 대비 부족하다"
            )
        }
    }

    func testReadoutStylesAreMonospaced() {
        for style in [BokkiTextStyle.readout, .readoutLarge] {
            XCTAssertEqual(style.design, .monospaced, "\(style)은 고정폭 글리프를 써야 한다")
            XCTAssertTrue(style.isNumeric)
        }
    }

    /// 큰 숫자(카운트다운·속도)는 둥근 디자인을 유지하되 자리수 폭은 고정한다.
    /// 9:59 → 10:00에서 폭이 변하면 시선이 튄다.
    func testDisplayNumeralsKeepRoundedDesignWithTabularDigits() {
        for style in [BokkiTextStyle.countdown, .hero] {
            XCTAssertEqual(style.design, .rounded)
            XCTAssertTrue(style.isNumeric, "\(style)도 자리수 폭이 고정되어야 한다")
        }
    }

    // MARK: 간격 · 형태 · 터치

    func testSpacingScaleIsOrderedAndMostlyOnFourPointGrid() {
        let values = BokkiSpacing.all
        XCTAssertEqual(values, values.sorted())
        XCTAssertEqual(Set(values).count, values.count)
        // 2pt(헤어라인 보정)와 6pt(칩 내부)만 그리드 예외로 허용한다.
        let exceptions: Set<CGFloat> = [BokkiSpacing.xxs, BokkiSpacing.sm]
        for value in values where !exceptions.contains(value) {
            XCTAssertEqual(value.truncatingRemainder(dividingBy: 4), 0, "\(value)pt가 4pt 그리드를 벗어났다")
        }
    }

    func testRadiusScaleIsOrdered() {
        let values = BokkiRadius.all
        XCTAssertEqual(values, values.sorted())
        XCTAssertGreaterThanOrEqual(BokkiRadius.capsule, 100, "캡슐 값은 실제 반경이 아니라 완전 곡률 표식이다")
    }

    func testHitTargetsMeetAppleMinimum() {
        XCTAssertGreaterThanOrEqual(BokkiHitTarget.minimum, 44)
        XCTAssertGreaterThan(BokkiHitTarget.comfortable, BokkiHitTarget.minimum)
        XCTAssertGreaterThan(BokkiHitTarget.primary, BokkiHitTarget.comfortable)
        XCTAssertGreaterThanOrEqual(BokkiHitTarget.spacing, 8, "인접 컨트롤은 최소 8pt 떨어뜨린다")
    }

    func testStrokeHairlineIsSubPoint() {
        XCTAssertLessThan(BokkiStroke.hairline, 1)
        XCTAssertEqual(BokkiStroke.thin, 1)
        XCTAssertGreaterThan(BokkiStroke.focus, BokkiStroke.medium)
    }

    // MARK: 상태

    func testOnlyEnabledAndSelectedAreInteractive() {
        for state in BokkiControlState.allCases {
            let expected = state == .enabled || state == .selected
            XCTAssertEqual(state.isInteractive, expected, "\(state) 상호작용 판정이 잘못되었다")
        }
    }

    func testStateOpacityIsOrdered() {
        XCTAssertEqual(BokkiControlState.enabled.opacity, 1)
        XCTAssertEqual(BokkiControlState.selected.opacity, 1)
        XCTAssertGreaterThan(BokkiControlState.busy.opacity, BokkiControlState.disabled.opacity)
        XCTAssertGreaterThan(BokkiControlState.disabled.opacity, BokkiControlState.unsupported.opacity)
    }

    func testUnsupportedRequiresReasonAndBusyShowsProgress() {
        XCTAssertTrue(BokkiControlState.unsupported.requiresReason, "미지원은 사유 표시가 필수다(MCOPT82901)")
        XCTAssertTrue(BokkiControlState.busy.showsProgress)
        XCTAssertFalse(BokkiControlState.disabled.requiresReason, "일시적 비활성은 사유 문구를 강제하지 않는다")
        XCTAssertNil(BokkiControlState.enabled.accessibilityValue)
        XCTAssertNotNil(BokkiControlState.unsupported.accessibilityValue)
    }

    // MARK: 상태 + 사유 (UXOPT1024S)

    func testUnsupportedWithoutReasonDowngradesToDisabled() {
        // 사유를 빠뜨린 컨트롤이 조용히 미지원으로 표시되면 MCOPT82901이 깨진다.
        // 컴파일이 아니라 값 단계에서 막는다: 빈 사유는 미지원이 될 수 없다.
        for blank in ["", "   ", "\n"] {
            let status = BokkiControlStatus.unsupported(blank)
            XCTAssertEqual(status.state, .disabled, "빈 사유 '\(blank.debugDescription)'가 미지원으로 통과했다")
            XCTAssertNil(status.reason)
        }
    }

    func testUnsupportedKeepsReasonAndBlocksInput() {
        let status = BokkiControlStatus.unsupported("Rear depth needs a LiDAR sensor")
        XCTAssertEqual(status.state, .unsupported)
        XCTAssertEqual(status.reason, "Rear depth needs a LiDAR sensor")
        XCTAssertFalse(status.state.isInteractive)
        XCTAssertEqual(status.accessibilitySuffix, "unavailable")
    }

    func testWhenSupportedSplitsReasonFromState() {
        let supported = BokkiControlStatus.whenSupported(true, reason: "unused")
        XCTAssertEqual(supported.state, .enabled)
        XCTAssertNil(supported.reason, "지원되는 컨트롤에 사유가 붙으면 VoiceOver가 없는 문제를 읽는다")

        let unsupported = BokkiControlStatus.whenSupported(false, reason: "No flash for this camera")
        XCTAssertEqual(unsupported.state, .unsupported)
        XCTAssertEqual(unsupported.reason, "No flash for this camera")
    }

    func testDisabledReasonIsOptionalAndTrimmed() {
        XCTAssertNil(BokkiControlStatus.disabled().reason)
        XCTAssertNil(BokkiControlStatus.disabled("   ").reason)
        XCTAssertEqual(BokkiControlStatus.disabled(" Unavailable while recording ").reason,
                       "Unavailable while recording")
    }

    func testAccessibilityStateWordsAreEnglish() {
        // 앱 UI는 영어 고정이다. 이 값만 한국어면 VoiceOver가 영어 라벨 뒤에
        // 한국어를 이어 읽는다("Timer, off, 사용 불가").
        for state in BokkiControlState.allCases {
            guard let value = state.accessibilityValue else { continue }
            XCTAssertTrue(value.allSatisfy { $0.isASCII },
                          "\(state)의 접근성 값 '\(value)'에 비ASCII 문자가 있다")
        }
    }

    // MARK: 모션

    func testMotionRespectsReduceMotion() {
        XCTAssertEqual(BokkiMotion.effectiveDuration(BokkiMotion.standard, reduceMotion: true), 0)
        XCTAssertNil(BokkiMotion.animation(BokkiMotion.standard, reduceMotion: true))
        XCTAssertNotNil(BokkiMotion.animation(BokkiMotion.standard, reduceMotion: false))
        XCTAssertNil(BokkiMotion.entrance(reduceMotion: true))
    }

    func testMotionDurationsStayInFeedbackRange() {
        for duration in [BokkiMotion.instant, BokkiMotion.quick, BokkiMotion.standard, BokkiMotion.slow] {
            XCTAssertLessThanOrEqual(duration, 0.4, "0.4초를 넘는 UI 전환은 촬영 피드백을 방해한다")
        }
        XCTAssertEqual([BokkiMotion.instant, BokkiMotion.quick, BokkiMotion.standard, BokkiMotion.slow],
                       [BokkiMotion.instant, BokkiMotion.quick, BokkiMotion.standard, BokkiMotion.slow].sorted())
    }

    // MARK: 대비 계산기 자체

    func testContrastMathMatchesKnownReferenceValues() {
        let white = BokkiPalette.white
        let black = BokkiPalette.black
        XCTAssertEqual(white.contrastRatio(over: black), 21, accuracy: 0.01)
        XCTAssertEqual(black.contrastRatio(over: black), 1, accuracy: 0.01)
        // 50% 회색(#808080) on white ≈ 3.95:1
        let midGray = BokkiRGB(hex: 0x808080)
        XCTAssertEqual(midGray.contrastRatio(over: white), 3.95, accuracy: 0.05)
    }
}
