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
    let onSensorSelected: (String) -> Void
    let onResolutionSelected: (String) -> Void
    let onFrameRateSelected: (String) -> Void
    let onRotationSelected: (String) -> Void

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
            .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).panel")
            .frame(width: Metrics.menuWidth, height: popoverHeight)
            .background(.regularMaterial)
            .presentationCompactAdaptation(.popover)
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
                categoryButton(
                    "Rotation",
                    value: selectedValue(in: rotationOptions, selectedID: selectedRotationID),
                    identifier: "rotation",
                    page: .rotation,
                    enabled: !rotationOptions.isEmpty
                )
            }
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

            ForEach(options) { option in
                Button {
                    isPresented = false
                    action(option.id)
                } label: {
                    HStack {
                        Text(option.title)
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
        case .root: 3 + (showsFrameRate ? 1 : 0)
        case .sensor: sensorOptions.count + 1
        case .resolution:
            resolutionOptions.filter { $0.group == .standard }.count
                + (resolutionOptions.contains { $0.group == .low } ? 2 : 1)
        case .lowResolution: resolutionOptions.filter { $0.group == .low }.count + 1
        case .frameRate: frameRateOptions.count + 1
        case .rotation: rotationOptions.count + 1
        }
        let statusRows: Int
        switch page {
        case .root: statusRows = appliedStatus == nil ? 0 : 1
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
        values.append(selectedTitle(in: rotationOptions, selectedID: selectedRotationID))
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
