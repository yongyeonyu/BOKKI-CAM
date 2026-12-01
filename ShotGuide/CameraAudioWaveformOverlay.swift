import CameraUI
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

/// WGSNAP1031: the cards' union at zero group offset, so the set is clamped by its real extent.
private struct AudioWidgetGroupFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = value.union(nextValue())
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

struct AdjustableAudioWaveformOverlay: View {
    @State private var displayedScales: [String: Double] = [:]
    @State private var groupFrame: CGRect = .null
    let snapshots: [AudioWaveformSnapshot]
    let readiness: AudioWaveformInputReadiness
    let isGlobalEditing: Bool
    let minimumTop: CGFloat
    let safeTop: CGFloat
    let safeLeading: CGFloat
    let orientation: CameraInterfaceOrientation
    /// MICLAND1101: device rotation. The caller turns the whole overlay into an upright landscape canvas
    /// (`CameraLandscapeOverlayModifier`), so the cards keep their stack and the set reaches every edge;
    /// here it only maps a screen-space drag into that canvas.
    let rotationDegrees: Double
    /// MICGRP1031: the cards move only together, as one set.
    @AppStorage("camera.waveform.group.offsetX") private var groupOffsetX = 0.0
    @AppStorage("camera.waveform.group.offsetY") private var groupOffsetY = 0.0
    /// WGPOS1101 (user): landscape keeps its own last position; the keys above stay portrait's. Both
    /// landscape directions share it, because the overlay is an upright canvas in either one.
    @AppStorage("camera.waveform.group.landscape.offsetX") private var landscapeGroupOffsetX = 0.0
    @AppStorage("camera.waveform.group.landscape.offsetY") private var landscapeGroupOffsetY = 0.0
    @GestureState private var groupDrag: CGSize = .zero

    init(
        snapshots: [AudioWaveformSnapshot],
        readiness: AudioWaveformInputReadiness,
        isGlobalEditing: Bool,
        minimumTop: CGFloat,
        safeTop: CGFloat = 0,
        safeLeading: CGFloat = 0,
        orientation: CameraInterfaceOrientation = .portrait,
        rotationDegrees: Double = 0
    ) {
        self.snapshots = snapshots
        self.readiness = readiness
        self.isGlobalEditing = isGlobalEditing
        self.minimumTop = minimumTop
        self.safeTop = safeTop
        self.safeLeading = safeLeading
        self.orientation = orientation
        self.rotationDegrees = rotationDegrees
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
                    .allowsHitTesting(false)
            } else {
                ZStack {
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
                .frame(width: proxy.size.width, height: proxy.size.height)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8, coordinateSpace: .global)
                        .updating($groupDrag) { value, state, _ in state = canvasTranslation(value.translation) }
                        .onEnded { value in
                            let offset = groupOffset(translation: canvasTranslation(value.translation), in: proxy.size)
                            // DRAGDIAG1031: which clamp held the set at release, for the landscape lock report.
                            let rawY = storedGroupOffset.height + value.translation.height
                            CameraDiagnostics.shared.record("audio_group_drag_ended", fields: [
                                "orientation": orientation.isLandscape ? "landscape" : "portrait",
                                "translation_x": String(format: "%.1f", value.translation.width),
                                "translation_y": String(format: "%.1f", value.translation.height),
                                "raw_offset_y": String(format: "%.1f", rawY),
                                "result_offset_y": String(format: "%.1f", offset.height),
                                "clamped_y": String(abs(rawY - offset.height) > 0.5),
                                "group_frame": NSCoder.string(for: groupFrame),
                                "canvas": NSCoder.string(for: proxy.size),
                                "minimum_top": String(format: "%.1f", minimumTop),
                                "safe_top": String(format: "%.1f", safeTop)
                            ])
                            storedGroupOffset = offset
                        }
                )
                .offset(groupOffset(translation: groupDrag, in: proxy.size))
                .onPreferenceChange(AudioWidgetGroupFramePreferenceKey.self) { frame in
                    if groupFrame != frame { groupFrame = frame }
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.audio.waveform")
        .onPreferenceChange(AudioWidgetScalePreferenceKey.self) { values in
            if displayedScales != values { displayedScales = values }
        }
    }

    private var storedGroupOffset: CGSize {
        get {
            HUDLandscapeLayout.isQuarterTurn(rotationDegrees)
                ? CGSize(width: landscapeGroupOffsetX, height: landscapeGroupOffsetY)
                : CGSize(width: groupOffsetX, height: groupOffsetY)
        }
        nonmutating set {
            if HUDLandscapeLayout.isQuarterTurn(rotationDegrees) {
                landscapeGroupOffsetX = newValue.width
                landscapeGroupOffsetY = newValue.height
            } else {
                groupOffsetX = newValue.width
                groupOffsetY = newValue.height
            }
        }
    }

    /// MICLAND1101: the overlay is drawn turned by `rotationDegrees`; a finger's screen movement is turned
    /// back so the set follows the finger.
    private func canvasTranslation(_ t: CGSize) -> CGSize {
        guard HUDLandscapeLayout.isQuarterTurn(rotationDegrees) else { return t }
        let r = -rotationDegrees * .pi / 180
        return CGSize(width: t.width * cos(r) - t.height * sin(r), height: t.width * sin(r) + t.height * cos(r))
    }

    /// WGSNAP1031: the set may go anywhere on screen; it is clamped by the cards' real extent while
    /// dragging (so it never jumps back on release) and snaps weakly to the layout grid.
    private func groupOffset(translation: CGSize, in size: CGSize) -> CGSize {
        // GRPROT1031: the stored offset can exceed this canvas (the set grew, or the canvas changed).
        // Start from the clamped value, or the drag first has to burn through the excess and the set
        // seems stuck short of the edge.
        let base = clampedGroupOffset(storedGroupOffset, in: size)
        // MERGE1031: snap only while a drag is moving the set; the stored offset was already snapped on
        // release, and snapping at rest pulled the docked set off its margin onto the screen edge.
        guard translation != .zero else { return base }
        let raw = CGSize(width: base.width + translation.width, height: base.height + translation.height)
        guard !groupFrame.isNull, !groupFrame.isEmpty, size.width > 0, size.height > 0 else { return raw }
        let canvas = CGRect(origin: .zero, size: size)
        let snapped = FloatingWidgetSnap.snappedTranslation(raw, frame: groupFrame, in: canvas)
        return clampedGroupOffset(snapped, in: size)
    }

    private func clampedGroupOffset(_ offset: CGSize, in size: CGSize) -> CGSize {
        guard !groupFrame.isNull, !groupFrame.isEmpty, size.width > 0, size.height > 0 else { return offset }
        let canvas = CGRect(origin: .zero, size: size)
        return CGSize(
            width: min(max(offset.width, canvas.minX - groupFrame.minX), max(canvas.minX - groupFrame.minX, canvas.maxX - groupFrame.maxX)),
            height: min(max(offset.height, canvas.minY - groupFrame.minY), max(canvas.minY - groupFrame.minY, canvas.maxY - groupFrame.maxY)))
    }

    private var maximumDisplayedScale: Double {
        visibleSnapshots.map { snapshot in
            displayedScales[snapshot.routeID] ?? HUDWidgetSizeSteps.displayScale(
                (UserDefaults.standard.object(forKey: MicrophoneWidgetSizing.scaleKey(for: snapshot.routeID))
                    as? NSNumber)?.doubleValue ?? 1, isMap: false)
        }.max() ?? 1
    }

    private var visibleSnapshots: [AudioWaveformSnapshot] { Self.visibleCards(snapshots) }

    static func visibleCards(_ snapshots: [AudioWaveformSnapshot]) -> [AudioWaveformSnapshot] {
        // AIRONE1029: earbuds get one card, and the camera route cards are hidden while they are
        // the live input. AIRIPH1107: a take that records the iPhone microphone as its own track
        // ("Recording the iPhone and AirPods inputs as separate tracks") also shows that iPhone card.
        // During that take the camera's own audio pauses, so the take recorder's AirPods card is the live one.
        if let earbud = snapshots.first(where: { $0.routeID == "airpods" })
            ?? snapshots.first(where: { $0.routeID.hasPrefix("single.airpods") }) {
            return [earbud] + snapshots.filter { $0.routeID == "airpods.iphone" }
        }
        // AIRWGT2801/MICWGT2901: take-input cards (iPhone track, AirPods) are
        // appended after the capped camera routes.
        let takeInputs = snapshots.filter { $0.routeID.hasPrefix("airpods") }
        let routes = snapshots.filter { !$0.routeID.hasPrefix("airpods") }
        return Array(routes.prefix(3)).sorted { routeRank($0.routeID) < routeRank($1.routeID) } + takeInputs
    }

    private static func routeRank(_ routeID: String) -> Int {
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
        LaunchArguments.contains(ProcessInfo.processInfo.arguments, .uiTestNoPreferencePersistence)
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
            // MICGRP1031: cards keep their docked stack; only the whole set moves (overlay offset).
            CGPoint(x: dockedX, y: dockedY),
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
            .accessibilityHint("Drag to move the microphone widgets together. In edit mode, pinch or drag the yellow handle to resize.")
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
            .scaleEffect(displayedScale)
            .preference(key: AudioWidgetScalePreferenceKey.self, value: [snapshot.routeID: displayedScale])
            .preference(key: DockedAudioWidgetWidthPreferenceKey.self, value: isEditing ? 0 : width)
            .preference(key: AudioWidgetGroupFramePreferenceKey.self,
                        value: CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height))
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
        .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: BokkiRadius.sm, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: BokkiRadius.sm, style: .continuous)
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

    /// AIRONE1029: earbuds never show left/right; the app cannot tell which bud records.
    private var isStereo: Bool { snapshot.channelDecibels.count == 2 && !isEarbudRoute }

    /// EXTMIC1104: the channel count comes from the delivered audio buffers, so a mono
    /// external microphone keeps the plain "Ext" label.
    private var routeTitle: String {
        snapshot.label == "Ext" && isStereo ? "Ext 2CH" : snapshot.label
    }

    @ViewBuilder
    private var content: some View {
            if isEarbudRoute {
                Image(systemName: "airpods.gen3")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.orange)
            }
            Text(routeTitle)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .frame(minWidth: orientation.isLandscape ? 38 : 0, alignment: orientation.isLandscape ? .leading : .center)
                .minimumScaleFactor(0.65)

            if isStereo {
                // AIRLR1018A: left and right levels side by side.
                if orientation.isLandscape {
                    VStack(spacing: 3) {
                        ForEach(0..<2, id: \.self) { channel in
                            AudioLevelMeter(snapshot: snapshot, channel: channel, vertical: false)
                                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 4, maxHeight: 4)
                        }
                    }
                } else {
                    HStack(spacing: 4) {
                        ForEach(0..<2, id: \.self) { channel in
                            AudioLevelMeter(snapshot: snapshot, channel: channel, vertical: true)
                                .frame(width: 5)
                                .frame(minHeight: 26, maxHeight: .infinity)
                                .accessibilityIdentifier("shotguide.audio.channel.\(channel == 0 ? "L" : "R")")
                        }
                    }
                }
            } else if orientation.isLandscape {
                AudioLevelMeter(snapshot: snapshot, channel: nil, vertical: false)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 5, maxHeight: 5)
            } else {
                AudioLevelMeter(snapshot: snapshot, channel: nil, vertical: true)
                    .frame(width: 5)
                    .frame(minHeight: 42, maxHeight: .infinity)
            }

            AudioLevelReadout(snapshot: snapshot, alignment: orientation.isLandscape ? .right : .center)
                .frame(minWidth: orientation.isLandscape ? 34 : 0, maxWidth: orientation.isLandscape ? 40 : .infinity,
                       minHeight: 12, maxHeight: 12)
    }

}

/// LITE1103: levels change 10 times a second and go straight to the meter layers. The cards around them are
/// SwiftUI and redraw only when a route's state changes, and once a second for accessibility.
@MainActor
final class AudioLevelFeed {
    static let shared = AudioLevelFeed()
    private var latest: [String: AudioWaveformSnapshot] = [:]
    private let listeners = NSHashTable<AnyObject>.weakObjects()

    func publish(_ snapshot: AudioWaveformSnapshot) {
        latest[snapshot.routeID] = snapshot
        for case let listener as AudioLevelListening in listeners.allObjects where listener.routeID == snapshot.routeID {
            listener.apply(snapshot)
        }
    }

    func add(_ listener: AudioLevelListening) { listeners.add(listener) }

    /// A card's own snapshot can be up to a second older than the last level; a "Ready" card has no level.
    func current(for snapshot: AudioWaveformSnapshot) -> AudioWaveformSnapshot {
        guard snapshot.availabilityLabel == nil, let fed = latest[snapshot.routeID],
              fed.updateSequence > snapshot.updateSequence else { return snapshot }
        return fed
    }
}

@MainActor
protocol AudioLevelListening: AnyObject {
    var routeID: String { get }
    func apply(_ snapshot: AudioWaveformSnapshot)
}

extension AudioWaveformSnapshot {
    /// LITE1103: what the SwiftUI part of a card shows; levels are not part of it.
    func cardsDiffer(_ other: AudioWaveformSnapshot) -> Bool {
        routeID != other.routeID || label != other.label || isShared != other.isShared
            || isClipping != other.isClipping || availabilityLabel != other.availabilityLabel
            || channelDecibels.count != other.channelDecibels.count
    }

    var levelText: String {
        if updateSequence == 0, let availabilityLabel { return availabilityLabel }
        if isClipping { return "CLIP" }
        if rmsDecibels <= -75 { return "Silence" }
        return "\(Int(rmsDecibels.rounded())) dB"
    }

    var meterColor: UIColor {
        if routeID.localizedCaseInsensitiveContains("front") { return UIColor(Color.green) }
        if routeID.localizedCaseInsensitiveContains("back") { return UIColor(Color.cyan) }
        if routeID.localizedCaseInsensitiveContains("unused") { return UIColor(Color.yellow) }
        if routeID == "airpods" || routeID.hasPrefix("single.airpods") { return UIColor(Color.orange) }
        return UIColor(Color.mint)
    }
}

private struct AudioLevelReadout: UIViewRepresentable {
    let snapshot: AudioWaveformSnapshot
    let alignment: NSTextAlignment

    func makeUIView(context: Context) -> AudioLevelReadoutView {
        let view = AudioLevelReadoutView(routeID: snapshot.routeID)
        AudioLevelFeed.shared.add(view)
        return view
    }

    func updateUIView(_ view: AudioLevelReadoutView, context: Context) {
        view.routeID = snapshot.routeID
        view.textAlignment = alignment
        view.apply(AudioLevelFeed.shared.current(for: snapshot))
    }
}

private final class AudioLevelReadoutView: UILabel, AudioLevelListening {
    var routeID: String

    init(routeID: String) {
        self.routeID = routeID
        super.init(frame: .zero)
        font = .monospacedSystemFont(ofSize: 10, weight: .medium)
        adjustsFontSizeToFitWidth = true
        minimumScaleFactor = 0.65
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(_ snapshot: AudioWaveformSnapshot) {
        let next = snapshot.levelText
        if text != next { text = next }
        textColor = snapshot.isClipping ? .systemRed : .white.withAlphaComponent(0.84)
    }
}

private struct AudioLevelMeter: UIViewRepresentable {
    let snapshot: AudioWaveformSnapshot
    let channel: Int?
    let vertical: Bool

    func makeUIView(context: Context) -> AudioLevelMeterView {
        let view = AudioLevelMeterView(routeID: snapshot.routeID)
        AudioLevelFeed.shared.add(view)
        return view
    }

    func updateUIView(_ view: AudioLevelMeterView, context: Context) {
        view.routeID = snapshot.routeID
        view.channel = channel
        view.vertical = vertical
        view.apply(AudioLevelFeed.shared.current(for: snapshot))
    }
}

/// Layers only: a level update changes frames and one path, with no view evaluation or implicit animation.
private final class AudioLevelMeterView: UIView, AudioLevelListening {
    var routeID: String
    var channel: Int?
    var vertical = true
    private let track = CALayer()
    private let redZone = CALayer()
    private let fill = CALayer()
    private let samples = CAShapeLayer()
    private let peak = CALayer()
    private let hold = CAShapeLayer()
    private var current: AudioWaveformSnapshot?

    init(routeID: String) {
        self.routeID = routeID
        super.init(frame: .zero)
        isAccessibilityElement = false
        track.backgroundColor = UIColor.white.withAlphaComponent(0.12).cgColor
        track.masksToBounds = true
        redZone.backgroundColor = UIColor.systemRed.withAlphaComponent(0.22).cgColor
        track.addSublayer(redZone)
        samples.fillColor = nil
        samples.lineWidth = 1.2
        peak.backgroundColor = UIColor.white.withAlphaComponent(0.92).cgColor
        hold.fillColor = nil
        hold.strokeColor = UIColor.white.withAlphaComponent(0.56).cgColor
        hold.lineWidth = 0.8
        for sublayer in [track, fill, samples, peak, hold] { layer.addSublayer(sublayer) }
        for sublayer in [track, redZone, fill, samples, peak, hold] { sublayer.actions = Self.noActions }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static let noActions: [String: CAAction] = ["bounds": NSNull(), "position": NSNull(), "path": NSNull(),
                                                        "backgroundColor": NSNull(), "strokeColor": NSNull(), "hidden": NSNull()]

    override func layoutSubviews() {
        super.layoutSubviews()
        if let current { apply(current) }
    }

    func apply(_ snapshot: AudioWaveformSnapshot) {
        current = snapshot
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        var rms = snapshot.rmsDecibels, peakLevel = snapshot.peakDecibels, holdLevel = snapshot.peakHoldDecibels
        if let channel, snapshot.channelDecibels.indices.contains(channel) {
            rms = snapshot.channelDecibels[channel]; peakLevel = rms; holdLevel = rms
        }
        let color = (snapshot.isClipping ? UIColor.systemRed : snapshot.meterColor).cgColor
        track.frame = bounds
        track.cornerRadius = min(size.width, size.height) / 2
        fill.backgroundColor = color
        redZone.isHidden = !vertical
        let holdPath = CGMutablePath()
        if vertical {
            redZone.frame = CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.10)
            let height = max(2, size.height * Self.normalized(rms))
            fill.frame = CGRect(x: 0, y: size.height - height, width: size.width, height: height)
            fill.cornerRadius = size.width / 2
            peak.frame = CGRect(x: -4, y: size.height * (1 - Self.normalized(peakLevel)) - 0.7, width: size.width + 8, height: 1.4)
            let y = size.height * (1 - Self.normalized(holdLevel))
            holdPath.move(to: CGPoint(x: -4, y: y))
            holdPath.addLine(to: CGPoint(x: size.width + 4, y: y))
            hold.lineDashPattern = [3, 2]
        } else {
            let width = max(2, size.width * Self.normalized(rms))
            fill.frame = CGRect(x: 0, y: 0, width: width, height: size.height)
            fill.cornerRadius = size.height / 2
            peak.frame = CGRect(x: size.width * Self.normalized(peakLevel) - 0.7, y: -4, width: 1.4, height: size.height + 8)
            let x = size.width * Self.normalized(holdLevel)
            holdPath.move(to: CGPoint(x: x, y: -4))
            holdPath.addLine(to: CGPoint(x: x, y: size.height + 4))
            hold.lineDashPattern = nil
        }
        hold.path = holdPath
        let points = vertical && channel == nil ? snapshot.samples : []
        samples.strokeColor = color
        samples.path = points.count > 1 ? Self.samplesPath(points, size: size) : nil
    }

    private static func samplesPath(_ points: [Float], size: CGSize) -> CGPath {
        let path = CGMutablePath()
        let step = size.height / CGFloat(points.count - 1)
        for (index, sample) in points.enumerated() {
            let y = CGFloat(index) * step
            let halfWidth = max(0.75, size.width * normalizedSample(sample) / 2)
            path.move(to: CGPoint(x: size.width / 2 - halfWidth, y: y))
            path.addLine(to: CGPoint(x: size.width / 2 + halfWidth, y: y))
        }
        return path
    }

    private static func normalized(_ decibels: Float) -> CGFloat {
        min(1, max(0, (CGFloat(decibels) + 60) / 60))
    }

    private static func normalizedSample(_ amplitude: Float) -> CGFloat {
        let decibels = 20 * log10(max(CGFloat(amplitude), 0.001))
        return min(1, max(0, (decibels + 60) / 60))
    }
}
