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

extension EnvironmentValues {
    var sensorPreviewMenuMaximumY: CGFloat? {
        get { self[SensorPreviewMenuMaximumYKey.self] }
        set { self[SensorPreviewMenuMaximumYKey.self] = newValue }
    }

    var sensorPreviewMenuMinimumY: CGFloat? {
        get { self[SensorPreviewMenuMinimumYKey.self] }
        set { self[SensorPreviewMenuMinimumYKey.self] = newValue }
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

struct SensorPreviewMenuView: View {
    let sensorID: String
    let resolutionOptions: [SensorPreviewMenuOption]
    let selectedResolutionID: String?
    let frameRateOptions: [SensorPreviewMenuOption]
    let selectedFrameRateID: String?
    let rotationOptions: [SensorPreviewMenuOption]
    let selectedRotationID: String?
    let showsFrameRate: Bool
    let onResolutionSelected: (String) -> Void
    let onFrameRateSelected: (String) -> Void
    let onRotationSelected: (String) -> Void

    var body: some View {
        Menu {
            optionSubmenu(
                title: cameraUIString("camera.menu.resolution"),
                identifier: "resolution",
                options: resolutionOptions,
                selectedID: selectedResolutionID,
                action: onResolutionSelected
            )
            if showsFrameRate {
                optionSubmenu(
                    title: cameraUIString("camera.menu.fps"),
                    identifier: "fps",
                    options: frameRateOptions,
                    selectedID: selectedFrameRateID,
                    action: onFrameRateSelected
                )
            }
            optionSubmenu(
                title: "Rotation",
                identifier: "rotation",
                options: rotationOptions,
                selectedID: selectedRotationID,
                action: onRotationSelected
            )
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
    }

    private func optionSubmenu(
        title: String,
        identifier: String,
        options: [SensorPreviewMenuOption],
        selectedID: String?,
        action: @escaping (String) -> Void
    ) -> some View {
        let standard = options.filter { $0.group == .standard }
        let low = options.filter { $0.group == .low }
        return Menu {
            ForEach(standard) { option in
                optionButton(
                    option,
                    identifier: "\(identifier).\(option.id)",
                    selectedID: selectedID,
                    action: action
                )
            }
            if !low.isEmpty {
                Menu {
                    ForEach(low) { option in
                        optionButton(
                            option,
                            identifier: "\(identifier).low.\(option.id)",
                            selectedID: selectedID,
                            action: action
                        )
                    }
                } label: {
                    Text("…")
                }
                .accessibilityLabel("More resolutions")
                .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).\(identifier).low")
            }
        } label: {
            Text(title)
        }
        .disabled(options.isEmpty)
        .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).\(identifier)")
    }

    private func optionButton(
        _ option: SensorPreviewMenuOption,
        identifier: String,
        selectedID: String?,
        action: @escaping (String) -> Void
    ) -> some View {
        Button {
            action(option.id)
        } label: {
            Label(option.title, systemImage: option.id == selectedID ? "checkmark" : "")
        }
        .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).\(identifier)")
    }

    private var summary: String {
        var values = [selectedTitle(in: resolutionOptions, selectedID: selectedResolutionID)]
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
        let center = SensorPreviewMenuLayout.center(in: frame, maximumY: maximumY)
        menu
            .frame(width: 44, height: 44)
            .position(center)
    }
}
