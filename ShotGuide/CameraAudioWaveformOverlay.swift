import CameraCore
import CameraUI
import MultiCameraModes
import SwiftUI
import UIKit

// RFC1231006: Waveform presentation is independent of camera renderer ownership.
enum AudioWaveformInputReadiness: Equatable {
    case preparing
    case routePrepared
    case live
}

// MICWZ1015A: Only layout changes publish these preferences, never audio data.
struct DockedAudioWidgetWidthPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct AudioWidgetScalePreferenceKey: PreferenceKey {
    static let defaultValue: [String: Double] = [:]
    static func reduce(value: inout [String: Double], nextValue: () -> [String: Double]) {
        value.merge(nextValue()) { _, latest in latest }
    }
}


struct CameraAudioWaveformOverlay: View {
    let snapshots: [AudioWaveformSnapshot]
    let readiness: AudioWaveformInputReadiness
    let orientation: CameraInterfaceOrientation

    init(
        snapshots: [AudioWaveformSnapshot],
        readiness: AudioWaveformInputReadiness,
        orientation: CameraInterfaceOrientation = .portrait
    ) {
        self.snapshots = snapshots
        self.readiness = readiness
        self.orientation = orientation
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Audio waveform")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white.opacity(0.82))
                .padding(.horizontal, 2)

            if snapshots.isEmpty {
                HStack(spacing: 7) {
                    if readiness == .routePrepared {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(readiness == .routePrepared ? "Microphone ready · waiting for signal" : "Preparing microphone")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(minHeight: 42)
                .background(
                    .black.opacity(0.68),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .accessibilityIdentifier(
                    readiness == .routePrepared
                        ? "shotguide.audio.waveform.sample-pending"
                        : "shotguide.audio.waveform.waiting"
                )
            } else {
                ForEach(snapshots.prefix(3)) { snapshot in
                    AudioWaveformCard(snapshot: snapshot, orientation: orientation)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.audio.waveform")
    }
}

struct MultiCamAudioWaveformOverlay: View {
    let snapshots: [AudioWaveformSnapshot]
    let configuration: MultiCamPreviewConfiguration
    let orientation: CameraInterfaceOrientation

    init(
        snapshots: [AudioWaveformSnapshot],
        configuration: MultiCamPreviewConfiguration,
        orientation: CameraInterfaceOrientation = .portrait
    ) {
        self.snapshots = snapshots
        self.configuration = configuration
        self.orientation = orientation
    }

    var body: some View {
        GeometryReader { proxy in
            let frames = paneFrames(in: CGRect(origin: .zero, size: proxy.size))
            let unused = Array(
                snapshots
                    .filter { $0.routeID.localizedCaseInsensitiveContains("unused") }
                    .prefix(3)
            )

            if let snapshot = snapshot(for: .front), let frame = frames[.front] {
                paneCard(snapshot, pane: .front, frame: frame, size: proxy.size, unusedCount: unused.count)
            }
            if let snapshot = snapshot(for: .back), let frame = frames[.back] {
                paneCard(snapshot, pane: .back, frame: frame, size: proxy.size, unusedCount: unused.count)
            }
            if !unused.isEmpty {
                let controlClearance: CGFloat = proxy.size.height >= proxy.size.width ? 270 : 150
                VStack(spacing: 4) {
                    ForEach(Array(unused.enumerated()), id: \.element.id) { index, snapshot in
                        ZStack {
                            AudioWaveformCard(
                                snapshot: snapshot,
                                compact: true,
                                orientation: orientation
                            )
                        }
                            .frame(height: 48)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("shotguide.audio.waveform.unused.\(index)")
                    }
                }
                    .frame(width: min(proxy.size.width - 36, 280))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.horizontal, 18)
                    .padding(.bottom, controlClearance)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("shotguide.audio.waveform.unused")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.audio.waveform")
    }

    private func snapshot(for pane: MultiCamPreviewPane) -> AudioWaveformSnapshot? {
        let token = pane == .front ? "front" : "back"
        return snapshots.first { $0.routeID.localizedCaseInsensitiveContains(token) }
            ?? snapshots.first(where: \.isShared)
    }

    private func paneCard(
        _ snapshot: AudioWaveformSnapshot,
        pane: MultiCamPreviewPane,
        frame: CGRect,
        size: CGSize,
        unusedCount: Int
    ) -> some View {
        let touchesControlEdge = frame.maxY >= size.height - 8
        let controlClearance: CGFloat = size.height >= size.width ? 270 : 150
        let bottomClearance: CGFloat = touchesControlEdge
            ? controlClearance + CGFloat(unusedCount) * 52
            : 6
        let cardFrame = MicrophoneWidgetSizing.paneFrame(in: frame, bottomClearance: bottomClearance)
        return ZStack {
            AudioWaveformCard(
                snapshot: snapshot,
                compact: true,
                orientation: orientation
            )
        }
            .frame(width: cardFrame.width, height: cardFrame.height)
            .clipped()
            .position(x: cardFrame.midX, y: cardFrame.midY)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shotguide.audio.waveform.\(pane.rawValue)")
    }

    private func paneFrames(in bounds: CGRect) -> [MultiCamPreviewPane: CGRect] {
        guard !bounds.isEmpty else { return [.front: .zero, .back: .zero] }
        switch configuration.mode {
        case .pictureInPicture:
            let pipFrame = configuration.pipRect.resolvedPiP(
                in: bounds,
                mask: configuration.pipMask ?? .roundedRectangle,
                referenceCanvasAspectRatio: configuration.pipReferenceCanvasAspectRatio
            )
            return [configuration.mainPane: bounds, configuration.mainPane.opposite: pipFrame]
        case .speaker:
            return splitFrames(in: bounds, mainFraction: 0.70)
        case .equalSplit:
            return splitFrames(in: bounds, mainFraction: 0.50)
        }
    }

    private func splitFrames(
        in bounds: CGRect,
        mainFraction: CGFloat
    ) -> [MultiCamPreviewPane: CGRect] {
        let spacing = min(configuration.paneSpacing, min(bounds.width, bounds.height) / 8)
        let main = configuration.mainPane
        if bounds.width >= bounds.height {
            let mainWidth = max(0, (bounds.width - spacing) * mainFraction)
            let mainFrame = CGRect(x: 0, y: 0, width: mainWidth, height: bounds.height)
            let secondaryFrame = CGRect(
                x: mainFrame.maxX + spacing,
                y: 0,
                width: max(0, bounds.width - mainFrame.maxX - spacing),
                height: bounds.height
            )
            return [main: mainFrame, main.opposite: secondaryFrame]
        }
        let mainHeight = max(0, (bounds.height - spacing) * mainFraction)
        let mainFrame = CGRect(x: 0, y: 0, width: bounds.width, height: mainHeight)
        let secondaryFrame = CGRect(
            x: 0,
            y: mainFrame.maxY + spacing,
            width: bounds.width,
            height: max(0, bounds.height - mainFrame.maxY - spacing)
        )
        return [main: mainFrame, main.opposite: secondaryFrame]
    }
}

struct DualAspectAudioWaveformOverlay: View {
    let snapshots: [AudioWaveformSnapshot]
    let orientation: CameraInterfaceOrientation

    init(
        snapshots: [AudioWaveformSnapshot],
        orientation: CameraInterfaceOrientation = .portrait
    ) {
        self.snapshots = snapshots
        self.orientation = orientation
    }

    var body: some View {
        GeometryReader { proxy in
            if let snapshot = snapshots.first(where: \.isShared) ?? snapshots.first {
                let frames = paneFrames(in: CGRect(origin: .zero, size: proxy.size))
                paneCard(snapshot, pane: .vertical, frame: frames.vertical, size: proxy.size)
                paneCard(snapshot, pane: .horizontal, frame: frames.horizontal, size: proxy.size)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.audio.waveform")
    }

    private func paneCard(
        _ snapshot: AudioWaveformSnapshot,
        pane: DualAspectPreviewPane,
        frame: CGRect,
        size: CGSize
    ) -> some View {
        let controlClearance: CGFloat = size.height >= size.width ? 270 : 150
        let bottomClearance: CGFloat = frame.maxY >= size.height - 8 ? controlClearance : 8
        let cardFrame = MicrophoneWidgetSizing.paneFrame(in: frame, bottomClearance: bottomClearance)
        return ZStack {
            AudioWaveformCard(
                snapshot: snapshot,
                compact: true,
                orientation: orientation
            )
        }
            .frame(width: cardFrame.width, height: cardFrame.height)
            .clipped()
            .position(x: cardFrame.midX, y: cardFrame.midY)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shotguide.audio.waveform.\(pane.rawValue)")
    }

    private func paneFrames(in bounds: CGRect) -> (vertical: CGRect, horizontal: CGRect) {
        let spacing: CGFloat = 2
        if bounds.width >= bounds.height {
            let width = (bounds.width - spacing) / 2
            return (
                CGRect(x: 0, y: 0, width: width, height: bounds.height),
                CGRect(x: width + spacing, y: 0, width: width, height: bounds.height)
            )
        }
        let height = (bounds.height - spacing) / 2
        return (
            CGRect(x: 0, y: 0, width: bounds.width, height: height),
            CGRect(x: 0, y: height + spacing, width: bounds.width, height: height)
        )
    }
}

struct AdjustableAudioWaveformOverlay: View {
    @State private var displayedScales: [String: Double] = [:]
    let snapshots: [AudioWaveformSnapshot]
    let readiness: AudioWaveformInputReadiness
    let isGlobalEditing: Bool
    let minimumTop: CGFloat
    let safeTop: CGFloat
    let safeLeading: CGFloat
    let orientation: CameraInterfaceOrientation

    init(
        snapshots: [AudioWaveformSnapshot],
        readiness: AudioWaveformInputReadiness,
        isGlobalEditing: Bool,
        minimumTop: CGFloat,
        safeTop: CGFloat = 0,
        safeLeading: CGFloat = 0,
        orientation: CameraInterfaceOrientation = .portrait
    ) {
        self.snapshots = snapshots
        self.readiness = readiness
        self.isGlobalEditing = isGlobalEditing
        self.minimumTop = minimumTop
        self.safeTop = safeTop
        self.safeLeading = safeLeading
        self.orientation = orientation
    }

    var body: some View {
        GeometryReader { proxy in
            if snapshots.isEmpty {
                CameraAudioWaveformOverlay(
                    snapshots: [],
                    readiness: readiness,
                    orientation: orientation
                )
                    .frame(width: min(max(240, proxy.size.width - CameraUIControlMetrics.audioWidgetVisualMargin * 2), 360))
                    .position(x: proxy.size.width / 2, y: proxy.size.height * 0.72)
            } else {
                ForEach(Array(visibleSnapshots.enumerated()), id: \.element.id) { index, snapshot in
                    AdjustableAudioWaveformCard(
                        snapshot: snapshot,
                        index: index,
                        slotCount: visibleSnapshots.count,
                        containerSize: proxy.size,
                        isGlobalEditing: isGlobalEditing,
                        minimumTop: minimumTop,
                        safeTop: safeTop,
                        safeLeading: safeLeading,
                        orientation: orientation,
                        dockedSlotScale: maximumDisplayedScale
                    )
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(isGlobalEditing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.audio.waveform")
        .onPreferenceChange(AudioWidgetScalePreferenceKey.self) { values in
            if displayedScales != values { displayedScales = values }
        }
    }

    private var maximumDisplayedScale: Double {
        visibleSnapshots.map { snapshot in
            displayedScales[snapshot.routeID] ?? HUDWidgetSizeSteps.displayScale(
                (UserDefaults.standard.object(forKey: MicrophoneWidgetSizing.scaleKey(for: snapshot.routeID))
                    as? NSNumber)?.doubleValue ?? 1, isMap: false)
        }.max() ?? 1
    }

    private var visibleSnapshots: [AudioWaveformSnapshot] {
        // AIRWGT2801/MICWGT2901: take-input cards (iPhone track, AirPods) are
        // appended after the capped camera routes.
        let takeInputs = snapshots.filter { $0.routeID.hasPrefix("airpods") }
        let routes = snapshots.filter { !$0.routeID.hasPrefix("airpods") }
        return Array(routes.prefix(3)).sorted { routeRank($0.routeID) < routeRank($1.routeID) } + takeInputs
    }

    private func routeRank(_ routeID: String) -> Int {
        if routeID.localizedCaseInsensitiveContains("front") { return 0 }
        if routeID.localizedCaseInsensitiveContains("back") { return 1 }
        if routeID.localizedCaseInsensitiveContains("unused") { return 2 }
        return 3
    }
}

private struct AdjustableAudioWaveformCard: View {
    let snapshot: AudioWaveformSnapshot
    let index: Int
    let slotCount: Int
    let containerSize: CGSize
    let isGlobalEditing: Bool
    let minimumTop: CGFloat
    let safeTop: CGFloat
    let safeLeading: CGFloat
    let orientation: CameraInterfaceOrientation
    let dockedSlotScale: Double

    @AppStorage private var storedNormalizedX: Double
    @AppStorage private var storedNormalizedY: Double
    @AppStorage private var storedScale: Double
    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    @State private var testNormalizedX: Double?
    @State private var testNormalizedY: Double?
    @State private var testScale: Double?
    private var isolatesWidgetPreferences: Bool {
        ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestNoPreferencePersistence")
    }
    #endif

    // ALLPD1015A: inverse gestures cannot restore absent keys or unrounded legacy
    // values. Explicit isolated tests edit memory; normal AppStorage behavior stays.
    private var normalizedX: Double {
        get {
            #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
            if isolatesWidgetPreferences { return testNormalizedX ?? storedNormalizedX }
            #endif
            return storedNormalizedX
        }
        nonmutating set {
            #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
            if isolatesWidgetPreferences { testNormalizedX = newValue; return }
            #endif
            storedNormalizedX = newValue
        }
    }
    private var normalizedY: Double {
        get {
            #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
            if isolatesWidgetPreferences { return testNormalizedY ?? storedNormalizedY }
            #endif
            return storedNormalizedY
        }
        nonmutating set {
            #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
            if isolatesWidgetPreferences { testNormalizedY = newValue; return }
            #endif
            storedNormalizedY = newValue
        }
    }
    private var scale: Double {
        get {
            #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
            if isolatesWidgetPreferences { return testScale ?? storedScale }
            #endif
            return storedScale
        }
        nonmutating set {
            #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
            if isolatesWidgetPreferences { testScale = newValue; return }
            #endif
            storedScale = newValue
        }
    }
    @State private var dragOrigin: CGPoint?
    @State private var scaleOrigin: Double?
    @State private var resizingHandle = false
    @State private var lastOrientation: CameraInterfaceOrientation?

    init(
        snapshot: AudioWaveformSnapshot,
        index: Int,
        slotCount: Int,
        containerSize: CGSize,
        isGlobalEditing: Bool,
        minimumTop: CGFloat,
        safeTop: CGFloat,
        safeLeading: CGFloat,
        orientation: CameraInterfaceOrientation,
        dockedSlotScale: Double
    ) {
        self.snapshot = snapshot
        self.index = index
        self.slotCount = slotCount
        self.containerSize = containerSize
        self.isGlobalEditing = isGlobalEditing
        self.minimumTop = minimumTop
        self.safeTop = safeTop
        self.safeLeading = safeLeading
        self.orientation = orientation
        self.dockedSlotScale = dockedSlotScale
        let key = Self.storageKey(for: snapshot.routeID)
        _storedNormalizedX = AppStorage(
            wrappedValue: Self.defaultX(index: index, slotCount: slotCount),
            "camera.waveform.route.\(key).vertical.v1.x"
        )
        _storedNormalizedY = AppStorage(
            wrappedValue: 0.60,
            "camera.waveform.route.\(key).vertical.v1.y"
        )
        _storedScale = AppStorage(
            wrappedValue: 1,
            MicrophoneWidgetSizing.scaleKey(for: snapshot.routeID)
        )
    }

    private var isEditing: Bool { isGlobalEditing }

    var body: some View {
        let baseSize = MicrophoneWidgetSizing.baseSize(in: containerSize, isLandscape: orientation.isLandscape,
            slotCount: slotCount, dockTop: safeTop + CameraUIControlMetrics.secondaryMenuTopPadding)
        let referenceSize = MicrophoneWidgetSizing.referenceSize(in: containerSize, isLandscape: orientation.isLandscape)
        let baseWidth = baseSize.width
        let baseHeight = baseSize.height
        // MICWZ1015A: The chosen scale survives leaving edit mode; old values
        // remain stored unchanged until the user explicitly resizes them.
        let displayedScale = HUDWidgetSizeSteps.displayScale(scale, isMap: false)
        let width = baseWidth * displayedScale
        let height = baseHeight * displayedScale
        let edgeMargin = CameraUIControlMetrics.audioWidgetVisualMargin
        let dockedX = safeLeading + edgeMargin + width / 2
        let dockedY = MicrophoneWidgetSizing.dockedTop(index: index,
            slotHeight: baseHeight * dockedSlotScale, safeTop: safeTop) + height / 2
        let center = MicrophoneWidgetSizing.center(
            isEditing ? CGPoint(x: normalizedX * containerSize.width, y: normalizedY * containerSize.height)
                : CGPoint(x: dockedX, y: dockedY),
            size: CGSize(width: width, height: height), in: containerSize,
            minimumTop: isEditing ? max(minimumTop, safeTop + CameraUIControlMetrics.secondaryMenuTopPadding
                + CameraUIControlMetrics.topBarHeight + 30) : 0)

        AudioWaveformCard(
            snapshot: snapshot,
            compact: true,
            orientation: orientation
        )
            // Fit the entire content uniformly, including labels and meter.
            // A crowded dock must not squeeze its fixed text/minimum meter height.
            .frame(width: referenceSize.width, height: referenceSize.height)
            .scaleEffect(baseWidth / referenceSize.width)
            .frame(width: baseWidth, height: baseHeight)
            .clipped()
            .overlay {
                if isEditing {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(.yellow, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                if isEditing { sizeBadge(scale: displayedScale).offset(y: -30 / displayedScale) }
            }
            .overlay(alignment: .topTrailing) {
                if isEditing {
                    Circle().fill(.yellow)
                        .frame(width: 24 / displayedScale, height: 24 / displayedScale)
                        .overlay(Circle().stroke(.black.opacity(0.65), lineWidth: 1))
                        .frame(width: 44 / displayedScale, height: 44 / displayedScale)
                        .contentShape(Circle())
                        .gesture(resizeHandleGesture(baseSize: baseSize))
                        .accessibilityLabel("Resize microphone widget")
                        .accessibilityIdentifier(routeAccessibilityIdentifier + ".resizeHandle.\(snapshot.routeID)")
                        .padding(4 / displayedScale)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .simultaneousGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        guard isEditing, !resizingHandle, containerSize.width > 0, containerSize.height > 0 else { return }
                        if dragOrigin == nil {
                            dragOrigin = CGPoint(x: normalizedX, y: normalizedY)
                        }
                        guard let origin = dragOrigin else { return }
                        normalizedX = min(max(origin.x + value.translation.width / containerSize.width, 0.05), 0.95)
                        normalizedY = min(max(origin.y + value.translation.height / containerSize.height, 0.05), 0.95)
                    }
                    .onEnded { _ in
                        guard isEditing, dragOrigin != nil else { return }
                        dragOrigin = nil
                        recordLayout()
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        guard isEditing, !resizingHandle else { return }
                        if scaleOrigin == nil { scaleOrigin = displayedScale }
                        guard let origin = scaleOrigin else { return }
                        scale = HUDWidgetSizeSteps.resizedScale(origin * Double(value), isMap: false)
                    }
                    .onEnded { _ in
                        guard isEditing, !resizingHandle, scaleOrigin != nil else { return }
                        scaleOrigin = nil
                        recordLayout()
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(routeAccessibilityIdentifier)
            .accessibilityValue("Size \(HUDWidgetSizeSteps.step(for: displayedScale, isMap: false)); Scale \(displayedScale.formatted(.number.precision(.fractionLength(2))))")
            .accessibilityHint("In edit mode, drag to move. Pinch or drag the yellow handle to resize.")
            .accessibilityAdjustableAction { direction in
                guard isEditing else { return }
                let step = HUDWidgetSizeSteps.step(for: scale, isMap: false)
                switch direction {
                case .increment: scale = HUDWidgetSizeSteps.scale(for: step + 1, isMap: false)
                case .decrement: scale = HUDWidgetSizeSteps.scale(for: step - 1, isMap: false)
                @unknown default: return
                }
                recordLayout()
            }
            .allowsHitTesting(isEditing)
            .scaleEffect(displayedScale)
            .preference(key: AudioWidgetScalePreferenceKey.self, value: [snapshot.routeID: displayedScale])
            .preference(key: DockedAudioWidgetWidthPreferenceKey.self, value: isEditing ? 0 : width)
            .onChange(of: isGlobalEditing) { _, _ in
                dragOrigin = nil; scaleOrigin = nil; resizingHandle = false
            }
            .onAppear { lastOrientation = orientation }
            .onChange(of: orientation) { oldOrientation, newOrientation in
                let sourceOrientation = lastOrientation ?? oldOrientation
                let point = Self.reproject(
                    CGPoint(x: normalizedX, y: normalizedY),
                    from: sourceOrientation,
                    to: newOrientation
                )
                normalizedX = point.x
                normalizedY = point.y
                lastOrientation = newOrientation
                recordLayout()
            }
            .position(center)
    }

    private func sizeBadge(scale: Double) -> some View {
        HStack(spacing: 4 / scale) {
            Text("Size")
            Text(verbatim: String(HUDWidgetSizeSteps.step(for: self.scale, isMap: false))).monospacedDigit()
        }
        .font(.system(size: 12 / scale, weight: .semibold))
        .foregroundStyle(.yellow)
        .padding(.horizontal, 6 / scale).padding(.vertical, 3 / scale)
        .background(.black.opacity(0.85), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Size")
        .accessibilityValue(String(HUDWidgetSizeSteps.step(for: self.scale, isMap: false)))
        .accessibilityIdentifier(routeAccessibilityIdentifier + ".sizeStep.\(snapshot.routeID)")
        .allowsHitTesting(false)
    }

    private func resizeHandleGesture(baseSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                guard isEditing else { return }
                resizingHandle = true
                // A handle drag must not also move the card.
                if let origin = dragOrigin { normalizedX = origin.x; normalizedY = origin.y; dragOrigin = nil }
                if scaleOrigin == nil { scaleOrigin = HUDWidgetSizeSteps.displayScale(scale, isMap: false) }
                guard let origin = scaleOrigin else { return }
                let outward = max(value.translation.width, -value.translation.height)
                scale = HUDWidgetSizeSteps.resizedScale(origin + Double(outward / max(baseSize.width, baseSize.height, 1)), isMap: false)
            }
            .onEnded { _ in
                guard resizingHandle else { return }
                resizingHandle = false; scaleOrigin = nil
                recordLayout()
            }
    }

    private func recordLayout() {
        CameraDiagnostics.shared.record("audio_waveform_layout_changed", fields: [
            "route_id": snapshot.routeID,
            "orientation": UIDevice.current.orientation.rawValue.description,
            "normalized_x": normalizedX.formatted(.number.precision(.fractionLength(3))),
            "normalized_y": normalizedY.formatted(.number.precision(.fractionLength(3))),
            "scale": scale.formatted(.number.precision(.fractionLength(2))),
            "display_scale": HUDWidgetSizeSteps.displayScale(scale, isMap: false).formatted(.number.precision(.fractionLength(2))),
            "size_step": String(HUDWidgetSizeSteps.step(for: scale, isMap: false)),
            "layout": orientation.isLandscape ? "horizontal_level_meter" : "vertical_level_meter"
        ])
    }

    private static func storageKey(for routeID: String) -> String {
        routeID.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: "-")
    }

    private static func reproject(
        _ point: CGPoint,
        from source: CameraInterfaceOrientation,
        to destination: CameraInterfaceOrientation
    ) -> CGPoint {
        let turns = (quarterTurns(destination) - quarterTurns(source) + 4) % 4
        switch turns {
        case 1: return CGPoint(x: 1 - point.y, y: point.x)
        case 2: return CGPoint(x: 1 - point.x, y: 1 - point.y)
        case 3: return CGPoint(x: point.y, y: 1 - point.x)
        default: return point
        }
    }

    private static func quarterTurns(_ orientation: CameraInterfaceOrientation) -> Int {
        switch orientation {
        case .portrait: 0
        case .landscapeRight: 1
        case .portraitUpsideDown: 2
        case .landscapeLeft: 3
        }
    }

    private var routeAccessibilityIdentifier: String {
        if snapshot.routeID.localizedCaseInsensitiveContains("front") {
            return "shotguide.audio.waveform.front"
        }
        if snapshot.routeID.localizedCaseInsensitiveContains("back") {
            return "shotguide.audio.waveform.back"
        }
        if snapshot.routeID.localizedCaseInsensitiveContains("unused") {
            return "shotguide.audio.waveform.unused"
        }
        if snapshot.routeID.localizedCaseInsensitiveContains("omni") {
            return "shotguide.audio.waveform.omni"
        }
        return "shotguide.audio.waveform.shared"
    }

    private static func defaultX(index: Int, slotCount: Int) -> Double {
        switch slotCount {
        case ...1:
            return 0.50
        case 2:
            return index == 0 ? 0.39 : 0.61
        default:
            return [0.30, 0.50, 0.70][min(index, 2)]
        }
    }
}

struct AudioWaveformCard: View {
    let snapshot: AudioWaveformSnapshot
    var compact = false
    var orientation: CameraInterfaceOrientation = .portrait

    var body: some View {
        Group {
            if orientation.isLandscape {
                HStack(spacing: 6) { content }
            } else {
                VStack(spacing: 4) { content }
            }
        }
        .foregroundStyle(.white)
        .dynamicTypeSize(.xSmall ... .large)
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 5 : 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(snapshot.label), current \(Int(snapshot.rmsDecibels.rounded())) dB, peak \(Int(snapshot.peakDecibels.rounded())) dB"
        )
        .accessibilityValue(
            "\(snapshot.availabilityLabel ?? (snapshot.isClipping ? "clipping" : "live")) samples=\(snapshot.samples.count) update \(snapshot.updateSequence)"
        )
        .accessibilityIdentifier("shotguide.audio.waveform.live")
    }

    /// AIRLR1018A: Bluetooth earbuds (AirPods, Beats) feeding the live microphone.
    private var isEarbudRoute: Bool {
        snapshot.routeID.hasPrefix("single.airpods") || snapshot.routeID == "airpods"
            || snapshot.label.localizedCaseInsensitiveContains("AirPods")
            || snapshot.label.localizedCaseInsensitiveContains("Beats")
    }

    private var isStereo: Bool { snapshot.channelDecibels.count == 2 }

    /// Left/right earbud badges. A bud lights up while its channel carries signal. A mono
    /// Bluetooth microphone cannot tell the buds apart, so both badges show the shared state.
    private var earbudBadges: some View {
        let levels = isStereo ? snapshot.channelDecibels : [snapshot.rmsDecibels, snapshot.rmsDecibels]
        return HStack(spacing: 2) {
            ForEach(Array(["L", "R"].enumerated()), id: \.offset) { index, side in
                let active = levels[index] > -65
                Text(side)
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .frame(width: 12, height: 11)
                    .background(active ? Color.orange : Color.white.opacity(0.14), in: Capsule())
                    .foregroundStyle(active ? Color.black : Color.white.opacity(0.6))
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var content: some View {
            if isEarbudRoute {
                // One compact row: earbud icon plus the left/right activity badges.
                HStack(spacing: 2) {
                    Image(systemName: "airpods.gen3")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.orange)
                    earbudBadges
                }
            }
            Text(snapshot.label)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .frame(minWidth: orientation.isLandscape ? 38 : 0, alignment: orientation.isLandscape ? .leading : .center)
                .minimumScaleFactor(0.65)

            if isStereo {
                // AIRLR1018A: left and right levels side by side.
                let sides: [(String, Float)] = [("L", snapshot.channelDecibels[0]), ("R", snapshot.channelDecibels[1])]
                if orientation.isLandscape {
                    VStack(spacing: 3) {
                        ForEach(sides, id: \.0) { side in
                            HorizontalAudioLevelMeter(
                                rmsDecibels: side.1, peakDecibels: side.1, peakHoldDecibels: side.1,
                                isClipping: snapshot.isClipping, color: waveformColor,
                                updateSequence: snapshot.updateSequence)
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 4, maxHeight: 4)
                        }
                    }
                } else {
                    HStack(spacing: 4) {
                        ForEach(sides, id: \.0) { side in
                            VerticalAudioLevelMeter(
                                samples: [], rmsDecibels: side.1, peakDecibels: side.1, peakHoldDecibels: side.1,
                                isClipping: snapshot.isClipping, color: waveformColor,
                                updateSequence: snapshot.updateSequence)
                            .frame(width: 5)
                            .frame(minHeight: 26, maxHeight: .infinity)
                            .accessibilityIdentifier("shotguide.audio.channel.\(side.0)")
                        }
                    }
                }
            } else if orientation.isLandscape {
                HorizontalAudioLevelMeter(
                    rmsDecibels: snapshot.rmsDecibels,
                    peakDecibels: snapshot.peakDecibels,
                    peakHoldDecibels: snapshot.peakHoldDecibels,
                    isClipping: snapshot.isClipping,
                    color: waveformColor,
                    updateSequence: snapshot.updateSequence
                )
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 5, maxHeight: 5)
            } else {
                VerticalAudioLevelMeter(
                    samples: snapshot.samples,
                    rmsDecibels: snapshot.rmsDecibels,
                    peakDecibels: snapshot.peakDecibels,
                    peakHoldDecibels: snapshot.peakHoldDecibels,
                    isClipping: snapshot.isClipping,
                    color: waveformColor,
                    updateSequence: snapshot.updateSequence
                )
                .frame(width: 5)
                .frame(minHeight: 42, maxHeight: .infinity)
            }

            Text(levelText)
                .foregroundStyle(snapshot.isClipping ? .red : .white.opacity(0.84))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .frame(minWidth: orientation.isLandscape ? 34 : 0, alignment: orientation.isLandscape ? .trailing : .center)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
    }

    private var waveformColor: Color {
        if snapshot.isClipping { return .red }
        if snapshot.routeID.localizedCaseInsensitiveContains("front") { return .green }
        if snapshot.routeID.localizedCaseInsensitiveContains("back") { return .cyan }
        if snapshot.routeID.localizedCaseInsensitiveContains("unused") { return .yellow }
        if snapshot.routeID == "airpods" || snapshot.routeID.hasPrefix("single.airpods") { return .orange }
        return .mint
    }

    private var levelText: String {
        if snapshot.updateSequence == 0, let availability = snapshot.availabilityLabel { return availability }
        if snapshot.isClipping { return "CLIP" }
        if snapshot.rmsDecibels <= -75 { return "Silence" }
        return "\(Int(snapshot.rmsDecibels.rounded())) dB"
    }

}

private struct HorizontalAudioLevelMeter: View {
    let rmsDecibels: Float
    let peakDecibels: Float
    let peakHoldDecibels: Float
    let isClipping: Bool
    let color: Color
    let updateSequence: UInt64

    var body: some View {
        GeometryReader { proxy in
            let rmsWidth = max(2, proxy.size.width * normalized(rmsDecibels))
            let peakX = proxy.size.width * normalized(peakDecibels)
            let holdX = proxy.size.width * normalized(peakHoldDecibels)

            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule()
                    .fill(isClipping ? Color.red : color)
                    .frame(width: rmsWidth)
                    .animation(.linear(duration: 0.06), value: updateSequence)
                marker(at: peakX, height: proxy.size.height, opacity: 0.92)
                marker(at: holdX, height: proxy.size.height, opacity: 0.56)
            }
        }
        .accessibilityHidden(true)
    }

    private func marker(at x: CGFloat, height: CGFloat, opacity: Double) -> some View {
        Path { path in
            path.move(to: CGPoint(x: x, y: -4))
            path.addLine(to: CGPoint(x: x, y: height + 4))
        }
        .stroke(.white.opacity(opacity), lineWidth: opacity > 0.8 ? 1.4 : 0.8)
    }

    private func normalized(_ decibels: Float) -> CGFloat {
        min(1, max(0, (CGFloat(decibels) + 60) / 60))
    }
}

private struct VerticalAudioLevelMeter: View {
    let samples: [Float]
    let rmsDecibels: Float
    let peakDecibels: Float
    let peakHoldDecibels: Float
    let isClipping: Bool
    let color: Color
    let updateSequence: UInt64

    var body: some View {
        GeometryReader { proxy in
            let rmsHeight = max(2, proxy.size.height * normalized(rmsDecibels))
            let peakY = proxy.size.height * (1 - normalized(peakDecibels))
            let holdY = proxy.size.height * (1 - normalized(peakHoldDecibels))

            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(.white.opacity(0.12))

                VStack(spacing: 0) {
                    Rectangle()
                        .fill(.red.opacity(0.22))
                        .frame(height: proxy.size.height * 0.10)
                    Spacer(minLength: 0)
                }
                .clipShape(Capsule())

                Capsule()
                    .fill(isClipping ? Color.red : color)
                    .frame(height: rmsHeight)
                    .animation(.linear(duration: 0.06), value: updateSequence)

                Path { path in
                    guard samples.count > 1 else { return }
                    let centerX = proxy.size.width / 2
                    let step = proxy.size.height / CGFloat(samples.count - 1)
                    for (index, sample) in samples.enumerated() {
                        let y = CGFloat(index) * step
                        let halfWidth = max(0.75, proxy.size.width * normalizedSample(sample) / 2)
                        path.move(to: CGPoint(x: centerX - halfWidth, y: y))
                        path.addLine(to: CGPoint(x: centerX + halfWidth, y: y))
                    }
                }
                .stroke(color, lineWidth: 1.2)
                .animation(.linear(duration: 0.06), value: updateSequence)

                Path { path in
                    path.move(to: CGPoint(x: -4, y: peakY))
                    path.addLine(to: CGPoint(x: proxy.size.width + 4, y: peakY))
                }
                .stroke(.white.opacity(0.92), lineWidth: 1.4)

                Path { path in
                    path.move(to: CGPoint(x: -4, y: holdY))
                    path.addLine(to: CGPoint(x: proxy.size.width + 4, y: holdY))
                }
                .stroke(.white.opacity(0.56), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
            }
        }
        .accessibilityHidden(true)
    }

    private func normalized(_ decibels: Float) -> CGFloat {
        min(1, max(0, (CGFloat(decibels) + 60) / 60))
    }

    private func normalizedSample(_ amplitude: Float) -> CGFloat {
        let decibels = 20 * log10(max(CGFloat(amplitude), 0.001))
        return min(1, max(0, (decibels + 60) / 60))
    }
}
