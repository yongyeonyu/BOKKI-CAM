import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockResponsiveness
import CameraCore
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiPhotoCompositionFOV
import CameraUI
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation
import PhotosUI
import SwiftUI
import UIKit

// RFC0111006: keep the existing menu chrome, geometry and menu state together.
private struct CameraPopoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

/// A menu body that stays inside the available camera surface and scrolls when
/// a device exposes more choices than can fit in the popover.
struct CameraBoundedScrollContent<Content: View>: View {
    let maxHeight: CGFloat
    /// GRIDSLOW1111: lay the content out once. `ViewThatFits` builds it twice (fitted and scrolling) to compare; on
    /// iPhone 11 that was about 27 ms of the grid menu's 149 ms. One scroll view sized to its content does the same.
    var singlePass = false
    let content: () -> Content

    init(
        maxHeight: CGFloat = CameraSettingsUIStyle.boundedPopoverMaximumHeight,
        singlePass: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.maxHeight = maxHeight
        self.singlePass = singlePass
        self.content = content
    }

    // POPUNI1001: short menus use their content height; only long menus scroll.
    // A ScrollView as the sole root expanded even a few rows to maxHeight.
    private var menuContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            content()
        }
        .buttonStyle(CameraPopoverButtonStyle())
        .padding(8)
    }

    @Environment(\.cameraMenuDrawnInView) private var drawnInView

    @ViewBuilder
    var body: some View {
        if singlePass || drawnInView {   // POPINVIEW1112: an in-view menu lays out once, like the grid menu
            // The scroll view's ideal height is its content's; the frame caps it and `fixedSize` takes that height, so a
            // short menu is as tall as its rows and a long one scrolls at the cap.
            ScrollView(.vertical, showsIndicators: true) {
                menuContent
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollEdgeEffectStyle(.soft, for: .vertical)
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            fittingBody
        }
    }

    private var fittingBody: some View {
        ViewThatFits(in: .vertical) {
            menuContent.fixedSize(horizontal: false, vertical: true)
            ScrollView(.vertical, showsIndicators: true) {
                menuContent
            }
            // POPEDGE1029: iOS 26 draws a hard scroll-edge line at the top of a scrolling
            // menu inside the glass surface (the grey line in the grid popup); soften it.
            .scrollEdgeEffectStyle(.soft, for: .vertical)
        }
        .frame(maxHeight: maxHeight)
    }
}

// POPGRY1001: suppress UIKit's separate speech-bubble chrome. The rounded
// surface belongs to the content, so every menu uses the same appearance.
private final class CameraClearPopoverBackground: UIPopoverBackgroundView {
    override class func arrowBase() -> CGFloat { 0 }
    override class func arrowHeight() -> CGFloat { 0 }
    override class func contentViewInsets() -> UIEdgeInsets { .zero }
    override var arrowOffset: CGFloat { get { 0 } set {} }
    override var arrowDirection: UIPopoverArrowDirection { get { [] } set {} }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        layer.shadowOpacity = 0
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }
}

private struct CameraPopoverChrome: UIViewControllerRepresentable {
    let opensBelow: Bool
    final class Controller: UIViewController {
        var opensBelow = true
        override func loadView() {
            view = UIView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            configure()
        }
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            configure()
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            configure()
        }
        func configure() {
            var owner: UIViewController? = self
            while let current = owner {
                if let popover = current.popoverPresentationController {
                    // TOPPOS1001: keep arrowless chrome and constrain the layout
                    // below the source row. Enabling arrows restores native chrome.
                    // GRIDSLOW1111: set only what differs. Writing the same values again on every appear and update
                    // re-laid the popover out; on iPhone 11 the grid menu spent about 17 ms an open (125 ms the first time)
                    // here.
                    if popover.permittedArrowDirections != [] { popover.permittedArrowDirections = [] }
                    if popover.canOverlapSourceViewRect { popover.canOverlapSourceViewRect = false }
                    if popover.backgroundColor != .clear { popover.backgroundColor = .clear }
                    if popover.popoverBackgroundViewClass.map(ObjectIdentifier.init)
                        != ObjectIdentifier(CameraClearPopoverBackground.self) {
                        popover.popoverBackgroundViewClass = CameraClearPopoverBackground.self
                    }
                    if opensBelow, let sourceView = popover.sourceView,
                       let container = popover.containerView ?? sourceView.window {
                        let sourceRect = popover.sourceRect.isNull
                            ? sourceView.bounds : popover.sourceRect
                        let anchor = sourceView.convert(sourceRect, to: container)
                        // UIKit adds the display safe area to its layout margins.
                        let safeTop = container.window?.safeAreaInsets.top ?? container.safeAreaInsets.top
                        let minimumTop = max(0, anchor.maxY - safeTop + 6)
                        if popover.popoverLayoutMargins.top != minimumTop {
                            var margins = popover.popoverLayoutMargins
                            margins.top = minimumTop
                            popover.popoverLayoutMargins = margins
                        }
                    }
                }
                owner = current.parent
            }
        }
    }
    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.opensBelow = opensBelow
        return controller
    }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.opensBelow = opensBelow
        controller.configure()
    }
}

/// Shared surface for top controls and their list dropdowns.
/// GRIDINVIEW1112: the menus' look on its own, for a menu drawn in the camera view instead of a system popover.
private struct CameraTopMenuStyle: ViewModifier {
    var width: CGFloat = 280
    func body(content: Content) -> some View {
        content
            .frame(width: width)
            .foregroundStyle(.white)
            .tint(.yellow)
            .preferredColorScheme(.dark)
            .background(Color.black.opacity(0.46), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.32), radius: 20, y: 8)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shotguide.camera.topPopover")
    }
}

private struct CameraTopPopoverSurface: ViewModifier {
    let opensBelow: Bool
    var width: CGFloat = 280
    @Environment(\.cameraMenuDrawnInView) private var drawnInView

    @ViewBuilder
    func body(content: Content) -> some View {
        if drawnInView {
            content.modifier(CameraTopMenuStyle(width: width))   // POPINVIEW1112
        } else {
            popoverBody(content: content)
        }
    }

    /// POPDES1001 / UIPOL1016A: the same chrome as an in-view menu (`CameraTopMenuStyle`), in a system popover.
    private func popoverBody(content: Content) -> some View {
        content
            .modifier(CameraTopMenuStyle(width: width))
            .background(CameraPopoverChrome(opensBelow: opensBelow).allowsHitTesting(false))
            .presentationBackground(Color.clear)
            .presentationCompactAdaptation(.popover)
    }
}

extension View {
    func cameraTopPopoverSurface(opensBelow: Bool = true, width: CGFloat = 280) -> some View {
        modifier(CameraTopPopoverSurface(opensBelow: opensBelow, width: width))
    }

    /// GRIDINVIEW1112: the same look for a menu the camera view draws itself.
    func cameraTopMenuSurface(width: CGFloat = 280) -> some View {
        modifier(CameraTopMenuStyle(width: width))
    }
}

struct CameraTopPopoverChoice: View {
    let title: String
    let selected: Bool
    var symbol: String? = nil
    /// FIX26-1028 (#24): an optional colour for the symbol (the lighting effects' tone).
    var tint: Color? = nil
    var icon: AnyView? = nil

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                icon.frame(width: 22)
            } else if let symbol, !symbol.isEmpty {
                Image(systemName: symbol)
                    .symbolRenderingMode(tint == nil ? .hierarchical : .monochrome)
                    .foregroundStyle(tint ?? Color.primary)
                    .frame(width: 22)
            }
            Text(title)
            Spacer(minLength: 12)
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.yellow)
            }
        }
        // UIPOL1016A: SF text, selected row emphasised like system menus.
        .font(.system(size: 15, weight: selected ? .semibold : .regular))
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(
            selected ? Color.white.opacity(0.10) : Color.clear,
            in: RoundedRectangle(cornerRadius: BokkiRadius.sm, style: .continuous)
        )
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct CameraTopSelectionMenu<Option: Hashable, LabelContent: View>: View {
    let title: String
    let selected: Option
    let options: [Option]
    let optionTitle: (Option) -> String
    let onSelect: (Option) -> Void
    var optionIdentifier: (Option) -> String = { "shotguide.camera.topPopover.option.\(String(describing: $0))" }
    var optionSymbol: ((Option) -> String)? = nil
    var optionTint: ((Option) -> Color)? = nil
    /// GRIDICON1112: a drawn icon in place of a symbol, e.g. a grid's own lines.
    var optionIcon: ((Option, Bool) -> AnyView)? = nil
    /// Extra rows under the choices, e.g. the Voice Clear switch under Microphone.
    var footer: AnyView? = nil
    /// MERGEADJ1113: extra rows that close the menu themselves, e.g. Adjust under Merge.
    var dismissingFooter: ((@escaping () -> Void) -> AnyView)? = nil
    @ViewBuilder let label: () -> LabelContent
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: { label() }
            .buttonStyle(.plain)
            .frame(minHeight: 38)
            .task {
                // POPINVIEW1112: `-ShotGuideUITestMenuProbe <title>` opens the menu with that title once the camera has
                // settled, so an in-view menu can be checked on a device without a finger.
                let arguments = ProcessInfo.processInfo.arguments
                guard let index = LaunchArguments.index(in: arguments, .uiTestMenuProbe),
                      arguments.indices.contains(index + 1), arguments[index + 1] == title else { return }
                try? await Task.sleep(for: .seconds(6))
                isPresented = true
            }
            .cameraInViewMenu(isPresented: $isPresented, arrowEdge: .top) {
                CameraBoundedScrollContent {
                    Text(title)
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 4)
                    ForEach(options, id: \.self) { option in
                        Button {
                            onSelect(option)
                            isPresented = false
                        } label: {
                            CameraTopPopoverChoice(
                                title: optionTitle(option), selected: selected == option,
                                symbol: optionSymbol?(option), tint: optionTint?(option),
                                icon: optionIcon?(option, selected == option)
                            )
                        }
                        .accessibilityIdentifier(optionIdentifier(option))
                    }
                    if let footer { footer }
                    if let dismissingFooter { dismissingFooter { isPresented = false } }
                }
                .cameraTopPopoverSurface()
            }
    }
}

/// Shared top layout menu for multi-input preview surfaces.
/// Callers provide the layout type and apply the resulting selection to their
/// preview controller, keeping the capture settings model unchanged.
struct CameraTopLayoutMenu<Layout: Hashable>: View {
    let title: String
    let selected: Layout
    let options: [Layout]
    let optionTitle: (Layout) -> String
    let optionSymbol: (Layout) -> String
    let optionIdentifier: (Layout) -> String
    let onSelect: (Layout) -> Void
    let accessibilityIdentifier: String
    let maxHeight: CGFloat
    let presetSelectionEnabled: Bool
    @State private var isPresented = false
    let customLayoutMenu: ((@escaping () -> Void) -> AnyView)?
    let additionalMenuContent: ((@escaping () -> Void) -> AnyView)?

    init(
        title: String,
        selected: Layout,
        options: [Layout],
        optionTitle: @escaping (Layout) -> String,
        optionSymbol: @escaping (Layout) -> String,
        optionIdentifier: @escaping (Layout) -> String = { String(describing: $0) },
        onSelect: @escaping (Layout) -> Void,
        accessibilityIdentifier: String,
        maxHeight: CGFloat = CameraSettingsUIStyle.boundedPopoverMaximumHeight,
        presetSelectionEnabled: Bool = true,
        customLayoutMenu: ((@escaping () -> Void) -> AnyView)? = nil,
        additionalMenuContent: ((@escaping () -> Void) -> AnyView)? = nil
    ) {
        self.title = title
        self.selected = selected
        self.options = options
        self.optionTitle = optionTitle
        self.optionSymbol = optionSymbol
        self.optionIdentifier = optionIdentifier
        self.onSelect = onSelect
        self.accessibilityIdentifier = accessibilityIdentifier
        self.maxHeight = maxHeight
        self.presetSelectionEnabled = presetSelectionEnabled
        self.customLayoutMenu = customLayoutMenu
        self.additionalMenuContent = additionalMenuContent
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Label(optionTitle(selected), systemImage: optionSymbol(selected))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, 10)
                .frame(minHeight: CameraSettingsUIStyle.rowMinimumHeight)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .cameraInViewMenu(isPresented: $isPresented, arrowEdge: .top) {
            CameraBoundedScrollContent(maxHeight: maxHeight) {
                if let customLayoutMenu {
                    Text("Custom Layout")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.68))
                    customLayoutMenu { isPresented = false }
                    Divider()
                }
                ForEach(options, id: \.self) { option in
                    Button {
                        onSelect(option)
                        isPresented = false
                    } label: {
                        CameraTopPopoverChoice(
                            title: optionTitle(option),
                            selected: option == selected,
                            symbol: optionSymbol(option)
                        )
                    }
                    .accessibilityAddTraits(option == selected ? .isSelected : [])
                    .accessibilityIdentifier(
                        "\(accessibilityIdentifier).option.\(optionIdentifier(option))"
                    )
                    .disabled(!presetSelectionEnabled)
                }
                if let additionalMenuContent {
                    additionalMenuContent { isPresented = false }
                        .disabled(!presetSelectionEnabled)
                }
            }
            .cameraTopPopoverSurface()
        }
        .accessibilityLabel(title)
        .accessibilityValue(optionTitle(selected))
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

struct CameraExpandedPanelBoundsKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// SETCLS1003: only the area outside the visible card accepts dismissal taps.
struct CameraSettingsOutsideShape: Shape {
    let panelBounds: CGRect

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addRoundedRect(in: panelBounds, cornerSize: CGSize(width: 28, height: 28))
        return path
    }
}


// MARK: - POPINVIEW1112 (user: the other menus open slowly too): every menu drawn in the camera view

/// GRIDINVIEW1112 showed a system popover alone cost about 70 ms an open on iPhone 11. A menu attached with
/// `cameraInViewMenu` is drawn by `cameraInViewMenuHost` in the camera view instead, under (or over) its button, and a
/// touch outside closes it, as the popover did. Without a host above it, the system popover is used as before.
struct CameraInViewMenuItem {
    let anchor: Anchor<CGRect>
    let opensBelow: Bool
    let content: AnyView
    let dismiss: () -> Void
}

struct CameraInViewMenuKey: PreferenceKey {
    static let defaultValue: [CameraInViewMenuItem] = []
    static func reduce(value: inout [CameraInViewMenuItem], nextValue: () -> [CameraInViewMenuItem]) {
        value.append(contentsOf: nextValue())
    }
}

private struct CameraMenuDrawnInViewKey: EnvironmentKey { static let defaultValue = false }
private struct CameraInViewMenuHostKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True inside a menu the camera view draws itself.
    var cameraMenuDrawnInView: Bool {
        get { self[CameraMenuDrawnInViewKey.self] }
        set { self[CameraMenuDrawnInViewKey.self] = newValue }
    }
    /// True under a `cameraInViewMenuHost`.
    var cameraInViewMenuHostInstalled: Bool {
        get { self[CameraInViewMenuHostKey.self] }
        set { self[CameraInViewMenuHostKey.self] = newValue }
    }
}

private struct CameraInViewMenuModifier<MenuContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let arrowEdge: Edge
    @ViewBuilder let menu: () -> MenuContent
    @Environment(\.cameraInViewMenuHostInstalled) private var hostInstalled

    @ViewBuilder
    func body(content: Content) -> some View {
        if hostInstalled {
            content.anchorPreference(key: CameraInViewMenuKey.self, value: .bounds) { anchor in
                isPresented
                    ? [CameraInViewMenuItem(anchor: anchor, opensBelow: arrowEdge != .bottom, content: AnyView(menu()),
                                            dismiss: { isPresented = false })]
                    : []
            }
        } else {
            content.popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: arrowEdge) { menu() }
        }
    }
}

/// Puts one menu under or over the button it belongs to, inside the screen.
private struct CameraInViewMenuPlacement: Layout {
    let source: CGRect
    let opensBelow: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let menu = subviews.first else { return }
        let margin: CGFloat = 6
        let below = max(0, bounds.height - source.maxY - margin * 2)
        let above = max(0, source.minY - margin * 2)
        // Open on the asked side unless the other one has clearly more room for a menu of any size.
        let usesBelow = opensBelow ? (below >= 160 || below >= above) : !(above >= 160 || above >= below)
        let room = usesBelow ? below : above
        let size = menu.sizeThatFits(ProposedViewSize(width: bounds.width - margin * 2, height: room))
        let height = min(size.height, room)
        let x = min(max(source.midX - size.width / 2, margin), max(margin, bounds.width - size.width - margin))
        let y = usesBelow ? source.maxY + margin : source.minY - margin - height
        menu.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading,
                   proposal: ProposedViewSize(width: size.width, height: height))
    }
}

private struct CameraInViewMenuHost: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.cameraInViewMenuHostInstalled, true)
            .overlayPreferenceValue(CameraInViewMenuKey.self) { items in
                if !items.isEmpty {
                    GeometryReader { proxy in
                        ZStack(alignment: .topLeading) {
                            Color.black.opacity(0.001)
                                .contentShape(Rectangle())
                                .onTapGesture { items.last?.dismiss() }   // the innermost open menu closes first
                                .accessibilityHidden(true)
                            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                                CameraInViewMenuPlacement(source: proxy[item.anchor], opensBelow: item.opensBelow) {
                                    item.content
                                        .environment(\.cameraMenuDrawnInView, true)
                                        .environment(\.cameraInViewMenuHostInstalled, true)
                                }
                            }
                        }
                    }
                    .ignoresSafeArea()
                    .onSweepCloseAll { items.forEach { $0.dismiss() } }   // MENUSWEEP1121
                }
            }
    }
}

extension View {
    /// POPINVIEW1112: in place of `.popover(isPresented:attachmentAnchor:arrowEdge:)` for a camera menu.
    func cameraInViewMenu<MenuContent: View>(isPresented: Binding<Bool>, arrowEdge: Edge = .top,
                                             @ViewBuilder content: @escaping () -> MenuContent) -> some View {
        modifier(CameraInViewMenuModifier(isPresented: isPresented, arrowEdge: arrowEdge, menu: content))
    }

    /// POPINVIEW1112: draws the menus of everything inside, above it all.
    func cameraInViewMenuHost() -> some View { modifier(CameraInViewMenuHost()) }
}
