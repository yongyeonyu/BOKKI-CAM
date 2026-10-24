import SwiftUI

// MARK: - BOKKI CAM 디자인 시스템 · 컨트롤 상태
//
// 이 앱은 "미지원"과 "비활성"을 구분해서 다룬다.
// 예: 멀티카메라 조합 미지원, 외부 오디오 라우트로 선택값이 적용되지 않음,
//     녹화 중 변경 불가, 모드 전환 중.
//
// 규칙
// - `unsupported`는 반드시 사유 문자열을 함께 보여준다. 조용히 회색으로 두지 않는다.
//   (프로젝트 규칙 MCOPT82901: 선택·실제 적용·미지원 사유를 분리 기록)
// - `disabled`와 `unsupported`는 시각적으로 달라야 한다: 전자는 흐리게, 후자는 사유 라벨과 함께.
// - `busy`는 진행 표시를 포함하며 입력을 받지 않는다.

public enum BokkiControlState: String, Sendable, CaseIterable {
    /// 조작 가능.
    case enabled
    /// 현재 선택된 값. `enabled`와 같이 조작 가능.
    case selected
    /// 처리 중(모드 전환·저장). 입력을 받지 않는다.
    case busy
    /// 지금은 조작할 수 없지만 사유가 일시적이다(녹화 중 변경 불가 등).
    case disabled
    /// 하드웨어·포맷·경로가 지원하지 않는다. 사유 표시가 필수다.
    case unsupported

    /// 컨트롤 전체에 적용할 불투명도.
    public var opacity: Double {
        switch self {
        case .enabled, .selected: 1
        case .busy: 0.6
        case .disabled: 0.38
        case .unsupported: 0.30
        }
    }

    /// 탭을 받아야 하는가.
    public var isInteractive: Bool {
        switch self {
        case .enabled, .selected: true
        case .busy, .disabled, .unsupported: false
        }
    }

    /// 진행 표시(스피너·진행 바)가 필요한가.
    public var showsProgress: Bool {
        self == .busy
    }

    /// 사유 문자열을 함께 노출해야 하는가.
    public var requiresReason: Bool {
        self == .unsupported
    }

    /// 접근성 값. VoiceOver가 "선택됨/처리 중/사용 불가"를 읽도록 한다.
    ///
    /// UXOPT1024S: 값은 **영어**다. 앱 UI가 영어 고정인데 이 값만 한국어여서
    /// VoiceOver가 영어 라벨 뒤에 한국어를 이어 읽었다("Timer, off, 사용 불가").
    /// 접근성 문자열도 화면 언어를 따라야 한다.
    public var accessibilityValue: String? {
        switch self {
        case .enabled: nil
        case .selected: "selected"
        case .busy: "in progress"
        case .disabled, .unsupported: "unavailable"
        }
    }
}

// MARK: - 사유를 가진 상태

/// 컨트롤의 상태와, 미지원일 때의 사유를 함께 들고 다니는 값.
///
/// UXOPT1024S: 상태만으로는 "왜 안 되는지"를 말할 수 없다. 이 앱의 미지원은
/// 대부분 기기·포맷·경로 조건(멀티캠 조합, LiDAR 없음, 전면 토치 없음)이라
/// 회색만 칠하면 사용자는 고장으로 읽는다(MCOPT82901).
///
/// `unsupported`는 **사유 없이 만들 수 없다**. 공백 문자열을 넘기면 `disabled`로
/// 강등되므로, 사유를 빠뜨린 컨트롤이 조용히 미지원으로 표시되는 일이 없다.
public struct BokkiControlStatus: Sendable, Equatable {
    public let state: BokkiControlState
    /// `unsupported`일 때만 값이 있다. 영어 UI 문장.
    public let reason: String?

    private init(state: BokkiControlState, reason: String?) {
        self.state = state
        self.reason = reason
    }

    public static let enabled = BokkiControlStatus(state: .enabled, reason: nil)
    public static let selected = BokkiControlStatus(state: .selected, reason: nil)
    public static let busy = BokkiControlStatus(state: .busy, reason: nil)

    /// 일시적으로 조작할 수 없다(녹화 중 변경 불가 등). 사유는 선택.
    public static func disabled(_ reason: String? = nil) -> Self {
        BokkiControlStatus(state: .disabled, reason: reason?.nilIfBlank)
    }

    /// 이 기기·설정·경로가 지원하지 않는다. 사유가 비면 `disabled`로 강등한다.
    public static func unsupported(_ reason: String) -> Self {
        guard let reason = reason.nilIfBlank else {
            return BokkiControlStatus(state: .disabled, reason: nil)
        }
        return BokkiControlStatus(state: .unsupported, reason: reason)
    }

    /// 조건이 참이면 `unsupported`, 아니면 `enabled`/`selected`.
    ///
    /// 호출부가 `.disabled(x) + .opacity(x ? 1 : 0.3)`를 반복하던 자리를 대체한다.
    public static func whenSupported(
        _ supported: Bool,
        reason: @autoclosure () -> String,
        selected: Bool = false
    ) -> Self {
        guard supported else { return .unsupported(reason()) }
        return selected ? .selected : .enabled
    }

    /// 접근성 값에 덧붙일 조각. 상태가 정상이면 `nil`.
    public var accessibilitySuffix: String? {
        state.accessibilityValue
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - 적용

/// 상태·사유·접근성을 한 곳에서 적용하는 모디파이어.
///
/// 화면 코드가 `.disabled(...)`와 `.opacity(...)`를 따로 쓰면 둘이 어긋난다
/// (실제로 이 앱에는 "눌리지 않는데 밝은" 컨트롤과 "눌리는데 어두운" 컨트롤이
/// 함께 있었다). 한 곳에서만 정한다.
private struct BokkiControlStatusModifier: ViewModifier {
    let status: BokkiControlStatus
    let value: String?

    func body(content: Content) -> some View {
        content
            .opacity(status.state.opacity)
            .disabled(!status.state.isInteractive)
            .modifier(BokkiAccessibilityValue(text: composedValue))
            .modifier(BokkiAccessibilityHint(text: status.reason))
    }

    /// 기존 값과 상태를 합친다. "off" + "unavailable" → "off, unavailable".
    private var composedValue: String {
        switch (value?.nilIfBlank, status.accessibilitySuffix) {
        case let (value?, suffix?): "\(value), \(suffix)"
        case let (value?, nil): value
        case let (nil, suffix?): suffix
        case (nil, nil): ""
        }
    }
}

/// 값이 비어 있으면 아무것도 하지 않는다. 빈 문자열로 덮어쓰면 호출부가 먼저
/// 설정한 값을 지워 VoiceOver가 오히려 정보를 잃는다.
private struct BokkiAccessibilityValue: ViewModifier {
    let text: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if text.isEmpty {
            content
        } else {
            content.accessibilityValue(Text(text))
        }
    }
}

private struct BokkiAccessibilityHint: ViewModifier {
    let text: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let text {
            content.accessibilityHint(Text(text))
        } else {
            content
        }
    }
}

public extension View {
    /// 컨트롤의 상태를 적용한다. 불투명도·입력 차단·접근성 값이 함께 결정된다.
    ///
    /// - Parameters:
    ///   - status: 상태와 사유.
    ///   - value: 기존 접근성 값(켜짐/꺼짐, 선택된 옵션 등). 상태 값이 뒤에 붙는다.
    func bokkiControlStatus(_ status: BokkiControlStatus, value: String? = nil) -> some View {
        modifier(BokkiControlStatusModifier(status: status, value: value))
    }
}
