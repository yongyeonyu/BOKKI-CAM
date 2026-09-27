import SwiftUI
import AVFoundation

enum SensorPreviewMenuLayout {
    static let coordinateSpace = "shotguide.camera.surface"

    static func center(in frame: CGRect, maximumY: CGFloat?, atTop: Bool = false) -> CGPoint {
        let x = min(max(frame.maxX - 26, frame.minX + 22), frame.maxX - 22)
        let y = atTop ? frame.minY + 26 : min(max(frame.maxY - 26, frame.minY + 22), frame.maxY - 22)
        return CGPoint(x: x, y: maximumY.map { min(y, max(frame.minY + 22, $0 - 22)) } ?? y)
    }
}

private struct SensorPreviewMenuMaximumYKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

private struct SensorPreviewMenuMinimumYKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

private struct SensorPreviewMenuArrowEdgeKey: EnvironmentKey {
    static let defaultValue: Edge = .bottom
}

extension EnvironmentValues {
    var sensorPreviewMenuMaximumY: CGFloat? {
        get { self[SensorPreviewMenuMaximumYKey.self] }
        set { self[SensorPreviewMenuMaximumYKey.self] = newValue }
    }

    var sensorPreviewMenuMinimumY: CGFloat? {
        get { self[SensorPreviewMenuMinimumYKey.self] }
        set { self[SensorPreviewMenuMinimumYKey.self] = newValue }
    }

    var sensorPreviewMenuArrowEdge: Edge {
        get { self[SensorPreviewMenuArrowEdgeKey.self] }
        set { self[SensorPreviewMenuArrowEdgeKey.self] = newValue }
    }
}

struct SensorPreviewMenuOption: Hashable, Identifiable, Sendable {
    enum Group: Hashable, Sendable {
        case standard
        case low
    }

    let id: String
    let title: String
    let group: Group

    init(id: String, title: String, group: Group = .standard) {
        self.id = id
        self.title = title
        self.group = group
    }
}

enum SensorPreviewMenuPage {
    case root
    case sensor
    case resolution
    case lowResolution
    case frameRate
    case rotation
    case interval
    case captureFraming
    case sourceFraming
}

struct SensorPreviewMenuView: View {
    private enum Metrics {
        static let menuWidth: CGFloat = 320
        static let rowHeight: CGFloat = 48
        static let horizontalPadding: CGFloat = 12
        static let maximumHeight: CGFloat = 420
    }

    let sensorID: String
    let sensorOptions: [SensorPreviewMenuOption]
    let selectedSensorID: String?
    let resolutionOptions: [SensorPreviewMenuOption]
    let selectedResolutionID: String?
    let frameRateOptions: [SensorPreviewMenuOption]
    let selectedFrameRateID: String?
    let rotationOptions: [SensorPreviewMenuOption]
    let selectedRotationID: String?
    var appliedStatus: String? = nil
    let showsFrameRate: Bool
    let showsRotation: Bool
    let onSensorSelected: (String) -> Void
    let onResolutionSelected: (String) -> Void
    let onFrameRateSelected: (String) -> Void
    let onRotationSelected: (String) -> Void

    var sourceFraming: DualAspectSourceFraming? = nil
    var onSourceFramingSelected: ((DualAspectSourceFraming) -> Void)? = nil
    var captureFraming: VideoCaptureFraming? = nil
    var onCaptureFramingSelected: ((VideoCaptureFraming) -> Void)? = nil
    var interval: Double? = nil
    var onIntervalSelected: ((Double) -> Void)? = nil

    @Binding var isPresented: Bool
    @Binding var page: SensorPreviewMenuPage
    @Environment(\.sensorPreviewMenuArrowEdge) private var arrowEdge

    var body: some View {
        Button {
            page = .root
            isPresented = true
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.68), in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("Sensor settings")
        .accessibilityValue(summary)
        .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID)")
        .popover(
            isPresented: $isPresented,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: arrowEdge
        ) {
            ScrollView {
                menuPage
                    .padding(8)
            }
            .foregroundStyle(Color.primary)
            .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).panel")
            .frame(width: Metrics.menuWidth, height: popoverHeight)
            .background(.regularMaterial)
            .presentationCompactAdaptation(.popover)
        }
        .onChange(of: showsRotation) { _, isVisible in
            if !isVisible, page == .rotation {
                page = .root
            }
        }
    }

    @ViewBuilder
    private var menuPage: some View {
        switch page {
        case .root:
            VStack(spacing: 0) {
                if let appliedStatus {
                    Text(appliedStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Metrics.horizontalPadding)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).applied")
                }
                categoryButton(
                    "Sensor",
                    value: selectedValue(in: sensorOptions, selectedID: selectedSensorID),
                    identifier: "sensor",
                    page: .sensor,
                    enabled: !sensorOptions.isEmpty
                )
                categoryButton(
                    cameraUIString("camera.menu.resolution"),
                    value: selectedValue(in: resolutionOptions, selectedID: selectedResolutionID),
                    identifier: "resolution",
                    page: .resolution,
                    enabled: !resolutionOptions.isEmpty
                )
                if showsFrameRate {
                    categoryButton(
                        cameraUIString("camera.menu.fps"),
                        value: selectedValue(in: frameRateOptions, selectedID: selectedFrameRateID),
                        identifier: "fps",
                        page: .frameRate,
                        enabled: !frameRateOptions.isEmpty
                    )
                }
                if let sourceFraming {
                    categoryButton("Source", value: sourceFraming.title, identifier: "source", page: .sourceFraming, enabled: true)
                }
                if let captureFraming {
                    categoryButton("Capture Orientation", value: captureFraming.title,
                        identifier: "captureFraming", page: .captureFraming, enabled: true)
                }
                if let interval {
                    categoryButton("Interval", value: interval == 0 ? "Auto (Off)" : "\(interval.formatted()) s · 30fps playback · no audio",
                        identifier: "interval", page: .interval, enabled: true)
                }
                if showsRotation {
                    categoryButton(
                        "Rotation",
                        value: selectedValue(in: rotationOptions, selectedID: selectedRotationID),
                        identifier: "rotation",
                        page: .rotation,
                        enabled: !rotationOptions.isEmpty
                    )
                }
            }
        case .sourceFraming:
            optionPage(title: "Source", identifier: "source",
                options: DualAspectSourceFraming.allCases.map { .init(id: $0.rawValue, title: $0.title) },
                selectedID: sourceFraming?.rawValue, action: { id in
                    if let value = DualAspectSourceFraming(rawValue: id) { onSourceFramingSelected?(value) }
                })
        case .sensor:
            optionPage(
                title: "Sensor",
                identifier: "sensor",
                options: sensorOptions,
                selectedID: selectedSensorID,
                action: onSensorSelected
            )
        case .resolution:
            optionPage(
                title: cameraUIString("camera.menu.resolution"),
                identifier: "resolution",
                options: resolutionOptions.filter { $0.group == .standard },
                selectedID: selectedResolutionID,
                showsLowResolutionPage: resolutionOptions.contains { $0.group == .low },
                action: onResolutionSelected
            )
        case .lowResolution:
            optionPage(
                title: "Low Resolution",
                identifier: "resolution.low",
                options: resolutionOptions.filter { $0.group == .low },
                selectedID: selectedResolutionID,
                action: onResolutionSelected
            )
        case .frameRate:
            optionPage(
                title: cameraUIString("camera.menu.fps"),
                identifier: "fps",
                options: frameRateOptions,
                selectedID: selectedFrameRateID,
                action: onFrameRateSelected
            )
        case .captureFraming:
            optionPage(title: "Capture Orientation", identifier: "captureFraming",
                options: VideoCaptureFraming.allCases.map { .init(id: $0.rawValue, title: $0.title) },
                selectedID: captureFraming?.rawValue,
                action: { if let value = VideoCaptureFraming(rawValue: $0) { onCaptureFramingSelected?(value) } })
        case .interval:
            optionPage(title: "Interval", identifier: "interval",
                options: [0.0, 1, 2, 5, 10, 30].map { .init(id: String($0), title: $0 == 0 ? "Auto (Off)" : "\($0.formatted()) s · 30fps playback · no audio") },
                selectedID: interval.map { String($0) },
                action: { if let value = Double($0) { onIntervalSelected?(value) } })
        case .rotation:
            optionPage(
                title: "Rotation",
                identifier: "rotation",
                options: rotationOptions,
                selectedID: selectedRotationID,
                action: onRotationSelected
            )
        }
    }

    private func categoryButton(
        _ title: String,
        value: String,
        identifier: String,
        page destination: SensorPreviewMenuPage,
        enabled: Bool
    ) -> some View {
        Button {
            page = destination
        } label: {
            HStack(spacing: 10) {
                Text(title)
                    .font(.body.weight(.medium))
                Spacer()
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, Metrics.horizontalPadding)
            .frame(maxWidth: .infinity, minHeight: Metrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).\(identifier)")
    }

    private func optionPage(
        title: String,
        identifier: String,
        options: [SensorPreviewMenuOption],
        selectedID: String?,
        showsLowResolutionPage: Bool = false,
        action: @escaping (String) -> Void
    ) -> some View {
        VStack(spacing: 0) {
            Button {
                page = identifier == "resolution.low" ? .resolution : .root
            } label: {
                HStack {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                    Text(title)
                        .font(.headline)
                    Spacer()
                }
                .padding(.horizontal, Metrics.horizontalPadding)
                .frame(maxWidth: .infinity, minHeight: Metrics.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(identifier == "resolution.low" ? "Back to Resolution" : "Back to Sensor settings")
            .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).back")

            Divider()

            if ["resolution", "resolution.low", "fps"].contains(identifier), let appliedStatus {
                Text(appliedStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Metrics.horizontalPadding)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).appliedFormat")
            }

            ForEach(options) { option in
                let isResolutionPage = identifier == "resolution" || identifier == "resolution.low"
                Button {
                    isPresented = false
                    action(option.id)
                } label: {
                    HStack {
                        Text(option.title)
                            // Resolution popup rows: 2pt smaller than the
                            // default body size (17 -> 15). Applied to every
                            // resolution popup in the app via this shared page.
                            .font(isResolutionPage ? .system(size: 15) : nil)
                        Spacer()
                        if option.id == selectedID {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                        }
                    }
                    .padding(.horizontal, Metrics.horizontalPadding)
                    .frame(maxWidth: .infinity, minHeight: Metrics.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(option.id == selectedID ? "Selected" : "Not selected")
                .accessibilityAddTraits(option.id == selectedID ? .isSelected : [])
                .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).\(identifier).\(option.id)")
            }

            if showsLowResolutionPage {
                Button {
                    page = .lowResolution
                } label: {
                    HStack {
                        Text("More…")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, Metrics.horizontalPadding)
                    .frame(maxWidth: .infinity, minHeight: Metrics.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More resolutions")
                .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).resolution.low")
            }
        }
    }

    private var popoverHeight: CGFloat {
        let rowCount = switch page {
        case .root: 2 + (showsFrameRate ? 1 : 0) + (showsRotation ? 1 : 0)
            + (interval == nil ? 0 : 1) + (sourceFraming == nil ? 0 : 1) + (captureFraming == nil ? 0 : 1)
        case .sensor: sensorOptions.count + 1
        case .resolution:
            resolutionOptions.filter { $0.group == .standard }.count
                + (resolutionOptions.contains { $0.group == .low } ? 2 : 1)
        case .lowResolution: resolutionOptions.filter { $0.group == .low }.count + 1
        case .frameRate: frameRateOptions.count + 1
        case .rotation: rotationOptions.count + 1
        case .sourceFraming: 3
        case .interval: 7
        case .captureFraming: 3
        }
        let statusRows: Int
        switch page {
        case .root, .resolution, .lowResolution, .frameRate:
            statusRows = appliedStatus == nil ? 0 : 1
        default: statusRows = 0
        }
        return min(Metrics.maximumHeight, CGFloat(rowCount + statusRows) * Metrics.rowHeight + 16)
    }

    private var summary: String {
        var values = [selectedTitle(in: sensorOptions, selectedID: selectedSensorID)]
        values.append(selectedTitle(in: resolutionOptions, selectedID: selectedResolutionID))
        if showsFrameRate {
            values.append(selectedTitle(in: frameRateOptions, selectedID: selectedFrameRateID))
        }
        if showsRotation {
            values.append(selectedTitle(in: rotationOptions, selectedID: selectedRotationID))
        }
        return values.joined(separator: ", ")
    }

    private func selectedTitle(in options: [SensorPreviewMenuOption], selectedID: String?) -> String {
        options.first(where: { $0.id == selectedID })?.title ?? "—"
    }

    private func selectedValue(in options: [SensorPreviewMenuOption], selectedID: String?) -> String {
        let title = selectedTitle(in: options, selectedID: selectedID)
        guard let separator = title.range(of: " · ") else { return title }
        return String(title[..<separator.lowerBound])
    }
}

struct SensorPreviewMenuOverlay: View {
    let aspectRatio: CGFloat?
    let menu: AnyView
    @Environment(\.sensorPreviewMenuMaximumY) private var maximumGlobalY

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let ratio = aspectRatio.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let frame = ratio.map { AVMakeRect(aspectRatio: CGSize(width: $0, height: 1), insideRect: bounds) } ?? bounds
            let localMaximumY = maximumGlobalY.map {
                $0 - proxy.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace)).minY
            }
            SensorPreviewFrameMenuOverlay(frame: frame, menu: menu, maximumY: localMaximumY)
        }
    }
}

struct SensorPreviewFrameMenuOverlay: View {
    let frame: CGRect
    let menu: AnyView
    let maximumY: CGFloat?
    var atTop: Bool = false

    var body: some View {
        GeometryReader { proxy in
            let center = SensorPreviewMenuLayout.center(in: frame, maximumY: maximumY, atTop: atTop)
            let globalBounds = proxy.frame(in: .global)
            let triggerY = globalBounds.minY + center.y
            let arrowEdge = triggerY < globalBounds.midY ? Edge.top : .bottom
            menu
                .environment(\.sensorPreviewMenuArrowEdge, arrowEdge)
                .frame(width: 44, height: 44)
                .position(center)
                .zIndex(20)
        }
    }
}

// Preview positions never enter capture or export configuration.
@MainActor
final class CameraPreviewCustomization: ObservableObject {
    @Published var editing = false
    @Published private(set) var enabled: Set<String>
    @Published private(set) var rectangles: [String: CGRect]
    @Published private(set) var order: [String: [String]]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = Set(defaults.stringArray(forKey: "camera.preview.custom.enabled") ?? [])
        rectangles = defaults.data(forKey: "camera.preview.custom.rectangles")
            .flatMap { try? JSONDecoder().decode([String: CGRect].self, from: $0) } ?? [:]
        order = defaults.dictionary(forKey: "camera.preview.custom.order") as? [String: [String]] ?? [:]
    }

    func reload() {
        enabled = Set(defaults.stringArray(forKey: "camera.preview.custom.enabled") ?? [])
        rectangles = defaults.data(forKey: "camera.preview.custom.rectangles")
            .flatMap { try? JSONDecoder().decode([String: CGRect].self, from: $0) } ?? [:]
        order = defaults.dictionary(forKey: "camera.preview.custom.order") as? [String: [String]] ?? [:]
        editing = false
    }

    func select(_ key: String, custom: Bool) {
        if custom { enabled.insert(key) } else { enabled.remove(key); editing = false }
        save()
    }

    func reset(_ key: String) {
        rectangles = rectangles.filter { !$0.key.hasPrefix(key + ".") }
        order[key] = nil
        save()
    }

    func frame(_ pane: String, key: String, fallback: CGRect, bounds: CGRect, aspect: CGFloat) -> CGRect {
        guard enabled.contains(key), bounds.width > 0, bounds.height > 0 else { return fallback }
        let normalized = rectangles[key + "." + pane]
        let proposed = normalized.map { CGRect(x: $0.minX * bounds.width, y: $0.minY * bounds.height,
                                               width: $0.width * bounds.width, height: $0.height * bounds.height) } ?? fallback
        let width = min(bounds.width, max(88, 44 * aspect, proposed.width))
        let size = AVMakeRect(aspectRatio: CGSize(width: max(0.01, aspect), height: 1),
                             insideRect: CGRect(x: 0, y: 0, width: width, height: bounds.height)).size
        return CGRect(x: min(max(proposed.midX - size.width / 2, bounds.minX), bounds.maxX - size.width),
                      y: min(max(proposed.midY - size.height / 2, bounds.minY), bounds.maxY - size.height),
                      width: size.width, height: size.height)
    }

    func update(_ pane: String, key: String, frame: CGRect, bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let scale = min(1, bounds.width / max(frame.width, 1), bounds.height / max(frame.height, 1))
        let width = frame.width * scale
        let height = frame.height * scale
        let bounded = CGRect(x: min(max(frame.midX - width / 2, bounds.minX), bounds.maxX - width),
                             y: min(max(frame.midY - height / 2, bounds.minY), bounds.maxY - height),
                             width: width, height: height)
        rectangles[key + "." + pane] = CGRect(x: bounded.minX / bounds.width, y: bounded.minY / bounds.height,
                                               width: bounded.width / bounds.width, height: bounded.height / bounds.height)
        var panes = order[key] ?? []
        panes.removeAll { $0 == pane }; panes.append(pane); order[key] = panes
    }

    func zIndex(_ pane: String, key: String) -> Double { Double(order[key]?.firstIndex(of: pane) ?? -1) }
    func finish() { editing = false; save() }
    private func save() {
        defaults.set(Array(enabled), forKey: "camera.preview.custom.enabled")
        defaults.set(try? JSONEncoder().encode(rectangles), forKey: "camera.preview.custom.rectangles")
        defaults.set(order, forKey: "camera.preview.custom.order")
    }
}

struct CameraPreviewPaneEditor: View {
    @ObservedObject var customization: CameraPreviewCustomization
    let key: String
    let pane: String
    let frame: CGRect
    let bounds: CGRect
    @State private var dragStart: CGRect?
    @State private var scaleStart: CGRect?

    var body: some View {
        Rectangle().fill(.clear)
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(.yellow, lineWidth: 2) }
            .overlay(alignment: .topLeading) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").padding(8)
                    .foregroundStyle(.yellow).background(.black.opacity(0.6), in: Capsule())
            }
            .contentShape(Rectangle())
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .gesture(DragGesture().onChanged { value in
                if dragStart == nil { dragStart = frame }
                guard let start = dragStart else { return }
                customization.update(pane, key: key,
                    frame: start.offsetBy(dx: value.translation.width, dy: value.translation.height), bounds: bounds)
            }.onEnded { _ in dragStart = nil })
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                if scaleStart == nil { scaleStart = frame }
                guard let start = scaleStart else { return }
                let factor = max(88 / max(start.width, 1), 44 / max(start.height, 1), min(max(value.magnification, 0.25), 4))
                let size = CGSize(width: start.width * factor, height: start.height * factor)
                customization.update(pane, key: key,
                    frame: CGRect(x: start.midX - size.width / 2, y: start.midY - size.height / 2,
                                  width: size.width, height: size.height), bounds: bounds)
            }.onEnded { _ in scaleStart = nil })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Move and resize preview")
            .accessibilityIdentifier("shotguide.preview.editor.\(pane)")
            .accessibilityAction(named: Text("Move Left")) { moveBy(x: -0.04, y: 0) }
            .accessibilityAction(named: Text("Move Right")) { moveBy(x: 0.04, y: 0) }
            .accessibilityAction(named: Text("Move Up")) { moveBy(x: 0, y: -0.04) }
            .accessibilityAction(named: Text("Move Down")) { moveBy(x: 0, y: 0.04) }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: resize(by: 1.1)
                case .decrement: resize(by: 0.9)
                @unknown default: break
                }
            }
    }

    private func moveBy(x: CGFloat, y: CGFloat) {
        customization.update(
            pane,
            key: key,
            frame: frame.offsetBy(dx: bounds.width * x, dy: bounds.height * y),
            bounds: bounds
        )
    }

    private func resize(by factor: CGFloat) {
        let size = CGSize(width: frame.width * factor, height: frame.height * factor)
        customization.update(
            pane,
            key: key,
            frame: CGRect(
                x: frame.midX - size.width / 2,
                y: frame.midY - size.height / 2,
                width: size.width,
                height: size.height
            ),
            bounds: bounds
        )
    }
}
