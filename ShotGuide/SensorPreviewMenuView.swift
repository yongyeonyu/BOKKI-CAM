import SwiftUI
import AVFoundation

enum SensorPreviewMenuLayout {
    static let coordinateSpace = "shotguide.camera.surface"

    static func center(in frame: CGRect, maximumY: CGFloat?) -> CGPoint {
        let x = min(max(frame.maxX - 26, frame.minX + 22), frame.maxX - 22)
        let y = min(max(frame.maxY - 26, frame.minY + 22), frame.maxY - 22)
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
            .frame(width: 280, height: popoverHeight)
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
                        .padding(8)
                        .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).applied")
                }
                categoryButton("Sensor", identifier: "sensor", page: .sensor, enabled: !sensorOptions.isEmpty)
                categoryButton(
                    cameraUIString("camera.menu.resolution"),
                    identifier: "resolution",
                    page: .resolution,
                    enabled: !resolutionOptions.isEmpty
                )
                if showsFrameRate {
                    categoryButton(
                        cameraUIString("camera.menu.fps"),
                        identifier: "fps",
                        page: .frameRate,
                        enabled: !frameRateOptions.isEmpty
                    )
                }
                categoryButton("Rotation", identifier: "rotation", page: .rotation, enabled: !rotationOptions.isEmpty)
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
        identifier: String,
        page destination: SensorPreviewMenuPage,
        enabled: Bool
    ) -> some View {
        Button {
            page = destination
        } label: {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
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
                    Text(title).fontWeight(.semibold)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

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
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
                    .frame(maxWidth: .infinity, minHeight: 44)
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
        return min(420, CGFloat(rowCount * 44 + 16))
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

    var body: some View {
        GeometryReader { proxy in
            let center = SensorPreviewMenuLayout.center(in: frame, maximumY: maximumY)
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
