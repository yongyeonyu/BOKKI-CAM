import SwiftUI
import AVFoundation
import CameraUI

enum SensorPreviewMenuLayout {
    static let coordinateSpace = "shotguide.camera.surface"

    // FLTCRN1001: keep the 44pt control 4pt inside the preview corner.
    // Screen-level controls must not push it into the middle of the image.
    static func center(in frame: CGRect, availableFrame: CGRect? = nil, atTop: Bool = false) -> CGPoint {
        CameraPreviewMenuPlacement.center(in: frame, availableFrame: availableFrame, atTop: atTop)
    }
}

private struct SensorPreviewMenuArrowEdgeKey: EnvironmentKey {
    static let defaultValue: Edge = .bottom
}

extension EnvironmentValues {
    var sensorPreviewMenuArrowEdge: Edge {
        get { self[SensorPreviewMenuArrowEdgeKey.self] }
        set { self[SensorPreviewMenuArrowEdgeKey.self] = newValue }
    }
}

/// UIMIN1018A: interval editor; a time-lapse has no audio track by nature.
struct SensorIntervalEditor: View {
    let interval: Double
    let onCommit: (Double) -> Void
    @State private var draft: Double = 1
    @State private var enabled = false
    @State private var text = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Interval capture", isOn: Binding(
                get: { enabled },
                set: { on in
                    enabled = on
                    onCommit(on ? max(1, draft) : 0)
                }
            ))
            .accessibilityIdentifier("shotguide.sensorMenu.interval.toggle")
            if enabled {
                HStack {
                    Text("\(Int(draft.rounded())) s between frames")
                        .font(.subheadline.monospacedDigit())
                    Spacer()
                    TextField("s", text: $text)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                        .textFieldStyle(.roundedBorder)
                        .focused($fieldFocused)
                        .onSubmit(commitText)
                        // INTKEY1123 (user): the number pad has no return key. "Enter" applies the value and
                        // closes the keyboard.
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button("Enter", action: commitText)
                                    .font(.body.weight(.semibold))
                                    .accessibilityIdentifier("shotguide.sensorMenu.interval.enter")
                            }
                        }
                        .accessibilityIdentifier("shotguide.sensorMenu.interval.field")
                    Button("Set", action: commitText).font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("shotguide.sensorMenu.interval.set")
                }
                Slider(value: $draft, in: 1...60, step: 1) { editing in
                    if !editing { text = String(Int(draft.rounded())); onCommit(draft.rounded()) }
                }
                .accessibilityIdentifier("shotguide.sensorMenu.interval.slider")
                HStack {
                    Text("1 s"); Spacer(); Text("60 s")
                }
                .font(.caption).foregroundStyle(.secondary)
                Text("One photo is taken every interval. Press the shutter again to stop.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            enabled = interval > 0
            draft = interval > 0 ? min(max(interval.rounded(), 1), 60) : 1
            text = String(Int(draft))
        }
    }

    private func commitText() {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces)) else { text = String(Int(draft)); return }
        draft = min(max(value.rounded(), 1), 60)
        text = String(Int(draft))
        fieldFocused = false
        onCommit(draft)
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
    case aspect
    case frameRate
    case rotation
    case interval
    case captureFraming
    case sourceFraming
    case leveling
    case levelView
    case mirror
    case distortionCorrection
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
    // UIMIN1017A: stills can pick a saved aspect again. Empty for video, where
    // the aspect follows the native raster of the chosen format.
    var aspectOptions: [SensorPreviewMenuOption] = []
    var selectedAspectID: String? = nil
    var onAspectSelected: ((String) -> Void)? = nil
    // LEVELMENU1030: the leveling angle is its own page under Aspect Ratio, shown only while Horizon
    // is on and the saved size is fixed (it used to be rows at the end of the resolution page).
    var levelingOptions: [SensorPreviewMenuOption] = []
    var selectedLevelingID: String? = nil
    var onLevelingSelected: ((String) -> Void)? = nil
    // LEVVIEW1031: while Horizon is on, whether the viewfinder shows the whole tilted frame with the saved
    // crop drawn on it, or the crop magnified to fill the view. One shared choice for every mode.
    var levelViewOptions: [SensorPreviewMenuOption] = []
    var selectedLevelViewID: String? = nil
    var onLevelViewSelected: ((String) -> Void)? = nil
    // MIRROR1031: front camera only — whether the picture is mirrored (preview and saved file).
    var mirrorOptions: [SensorPreviewMenuOption] = []
    var selectedMirrorID: String? = nil
    var onMirrorSelected: ((String) -> Void)? = nil
    // UWGDC1120: the 0.5x ultra-wide's own geometric distortion correction (on by default). `nil` for every other
    // sensor, which has no such switch. It is one setting for the app, shown here only on the ultra-wide's menu.
    var distortionCorrection: Bool? = nil
    var onDistortionCorrectionChanged: ((Bool) -> Void)? = nil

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
        .cameraInViewMenu(isPresented: $isPresented, arrowEdge: arrowEdge) {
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
                if !aspectOptions.isEmpty {
                    categoryButton(
                        "Aspect Ratio",
                        value: selectedValue(in: aspectOptions, selectedID: selectedAspectID),
                        identifier: "aspect",
                        page: .aspect,
                        enabled: true
                    )
                }
                if !levelingOptions.isEmpty {
                    categoryButton(
                        "Leveling",
                        value: selectedValue(in: levelingOptions, selectedID: selectedLevelingID),
                        identifier: "leveling",
                        page: .leveling,
                        enabled: true
                    )
                }
                if !levelViewOptions.isEmpty {
                    categoryButton(
                        "Level View",
                        value: selectedValue(in: levelViewOptions, selectedID: selectedLevelViewID),
                        identifier: "levelView",
                        page: .levelView,
                        enabled: true
                    )
                }
                if !mirrorOptions.isEmpty {
                    categoryButton(
                        "Mirror",
                        value: selectedValue(in: mirrorOptions, selectedID: selectedMirrorID),
                        identifier: "mirror",
                        page: .mirror,
                        enabled: true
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
                    categoryButton("Interval", value: interval == 0 ? "Off" : "\(Int(interval.rounded())) s",
                        identifier: "interval", page: .interval, enabled: true)
                }
                if let distortionCorrection {
                    categoryButton(
                        "Distortion Correction",
                        value: distortionCorrection ? "On" : "Off",
                        identifier: "distortionCorrection",
                        page: .distortionCorrection,
                        enabled: true
                    )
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
            // MORE1026A: this page is no longer only sub-1080 rasters — photo and
            // portrait also fold 24MP and other intermediate crops into it, so a
            // "Low Resolution" title would be wrong. The identifier stays
            // `resolution.low` because the UI tests address the page by it.
            optionPage(
                title: "More",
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
        case .aspect:
            optionPage(
                title: "Aspect Ratio",
                identifier: "aspect",
                options: aspectOptions,
                selectedID: selectedAspectID,
                action: { onAspectSelected?($0) }
            )
        case .leveling:
            optionPage(
                title: "Leveling",
                identifier: "leveling",
                options: levelingOptions,
                selectedID: selectedLevelingID,
                action: { onLevelingSelected?($0) }
            )
        case .levelView:
            optionPage(
                title: "Level View",
                identifier: "levelView",
                options: levelViewOptions,
                selectedID: selectedLevelViewID,
                action: { onLevelViewSelected?($0) }
            )
        case .mirror:
            optionPage(
                title: "Mirror",
                identifier: "mirror",
                options: mirrorOptions,
                selectedID: selectedMirrorID,
                action: { onMirrorSelected?($0) }
            )
        case .distortionCorrection:
            optionPage(
                title: "Distortion Correction",
                identifier: "distortionCorrection",
                options: [.init(id: "on", title: "On"), .init(id: "off", title: "Off")],
                selectedID: distortionCorrection == false ? "off" : "on",
                action: { onDistortionCorrectionChanged?($0 == "on") }
            )
        case .captureFraming:
            optionPage(title: "Capture Orientation", identifier: "captureFraming",
                options: VideoCaptureFraming.allCases.map { .init(id: $0.rawValue, title: $0.title) },
                selectedID: captureFraming?.rawValue,
                action: { if let value = VideoCaptureFraming(rawValue: $0) { onCaptureFramingSelected?(value) } })
        case .interval:
            intervalPage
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

    /// UIMIN1018A: time-lapse interval as a 1–60 s slider plus a typed value; Off = 0.
    /// The value is applied when the drag ends or the field is submitted (each change
    /// reconfigures the capture session).
    private var intervalPage: some View {
        VStack(spacing: 0) {
            Button { page = .root } label: {
                HStack {
                    Image(systemName: "chevron.left").font(.body.weight(.semibold))
                    Text("Interval").font(.headline)
                    Spacer()
                }
                .padding(.horizontal, Metrics.horizontalPadding)
                .frame(maxWidth: .infinity, minHeight: Metrics.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Sensor settings")
            .accessibilityIdentifier("shotguide.sensorMenu.\(sensorID).back")
            Divider()
            SensorIntervalEditor(interval: interval ?? 0, onCommit: { onIntervalSelected?($0) })
                .padding(.horizontal, Metrics.horizontalPadding)
                .padding(.vertical, 10)
        }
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
            + (aspectOptions.isEmpty ? 0 : 1) + (levelingOptions.isEmpty ? 0 : 1) + (levelViewOptions.isEmpty ? 0 : 1)
            + (mirrorOptions.isEmpty ? 0 : 1) + (distortionCorrection == nil ? 0 : 1)
        case .leveling: levelingOptions.count + 1
        case .levelView: levelViewOptions.count + 1
        case .mirror: mirrorOptions.count + 1
        case .distortionCorrection: 3
        case .sensor: sensorOptions.count + 1
        case .aspect: aspectOptions.count + 1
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
        if !aspectOptions.isEmpty {
            values.append(selectedTitle(in: aspectOptions, selectedID: selectedAspectID))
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

struct SensorPreviewFrameMenuOverlay: View {
    let frame: CGRect
    let menu: AnyView
    var availableFrame: CGRect? = nil
    var atTop: Bool = false

    var body: some View {
        GeometryReader { proxy in
            let center = SensorPreviewMenuLayout.center(in: frame, availableFrame: availableFrame, atTop: atTop)
            let globalBounds = proxy.frame(in: .global)
            let triggerY = globalBounds.minY + center.y
            let arrowEdge = triggerY < globalBounds.midY ? Edge.top : .bottom
            menu
                .environment(\.sensorPreviewMenuArrowEdge, arrowEdge)
                .frame(width: 44, height: 44)
                .position(center)
                .zIndex(20)
        }
        // FLTCRN1001: the positioning canvas is transparent to input except
        // for the button, so sibling preview menus and focus taps still work.
        .contentShape(Path(CGRect(
            x: SensorPreviewMenuLayout.center(in: frame, availableFrame: availableFrame, atTop: atTop).x - 22,
            y: SensorPreviewMenuLayout.center(in: frame, availableFrame: availableFrame, atTop: atTop).y - 22,
            width: 44, height: 44
        )))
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

    /// MPSWAP1028: two panes trade places (frame and stacking), so a sensor swap in a custom
    /// layout moves the previews instead of only relabelling them.
    func swapPanes(_ first: String, _ second: String, key: String) {
        guard enabled.contains(key), first != second else { return }
        let firstKey = key + "." + first, secondKey = key + "." + second
        let firstRect = rectangles[firstKey]
        rectangles[firstKey] = rectangles[secondKey]
        rectangles[secondKey] = firstRect
        if var panes = order[key] {
            let i = panes.firstIndex(of: first), j = panes.firstIndex(of: second)
            if let i { panes[i] = second }
            if let j { panes[j] = first }
            order[key] = panes
        }
        save()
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
            .overlay { RoundedRectangle(cornerRadius: BokkiRadius.md).stroke(.yellow, lineWidth: 2) }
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
                // WGSNAP1031: weak magnet onto the layout grid.
                customization.update(pane, key: key,
                    frame: FloatingWidgetSnap.snapped(
                        start.offsetBy(dx: value.translation.width, dy: value.translation.height), in: bounds),
                    bounds: bounds)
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
