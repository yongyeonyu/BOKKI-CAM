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
        let width = max(96, min(frame.width - 12, 260))
        let touchesControlEdge = frame.maxY >= size.height - 8
        let controlClearance: CGFloat = size.height >= size.width ? 270 : 150
        let bottomClearance: CGFloat = touchesControlEdge
            ? controlClearance + CGFloat(unusedCount) * 52
            : 6
        let halfHeight: CGFloat = 24
        let y = max(frame.minY + halfHeight + 8, frame.maxY - bottomClearance - halfHeight)
        return ZStack {
            AudioWaveformCard(
                snapshot: snapshot,
                compact: true,
                orientation: orientation
            )
        }
            .frame(width: width, height: halfHeight * 2)
            .position(x: frame.midX, y: y)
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
        let width = max(96, min(frame.width - 12, 260))
        let controlClearance: CGFloat = size.height >= size.width ? 270 : 150
        let bottomClearance: CGFloat = frame.maxY >= size.height - 8 ? controlClearance : 8
        let halfHeight: CGFloat = 24
        let y = max(frame.minY + halfHeight + 8, frame.maxY - bottomClearance - halfHeight)
        return ZStack {
            AudioWaveformCard(
                snapshot: snapshot,
                compact: true,
                orientation: orientation
            )
        }
            .frame(width: width, height: halfHeight * 2)
            .position(x: frame.midX, y: y)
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
                        orientation: orientation
                    )
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(isGlobalEditing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.audio.waveform")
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
    let containerSize: CGSize
    let isGlobalEditing: Bool
    let minimumTop: CGFloat
    let safeTop: CGFloat
    let safeLeading: CGFloat
    let orientation: CameraInterfaceOrientation

    @AppStorage private var normalizedX: Double
    @AppStorage private var normalizedY: Double
    @AppStorage private var scale: Double
    @State private var dragOrigin: CGPoint?
    @State private var scaleOrigin: Double?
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
        orientation: CameraInterfaceOrientation
    ) {
        self.snapshot = snapshot
        self.index = index
        self.containerSize = containerSize
        self.isGlobalEditing = isGlobalEditing
        self.minimumTop = minimumTop
        self.safeTop = safeTop
        self.safeLeading = safeLeading
        self.orientation = orientation
        let key = Self.storageKey(for: snapshot.routeID)
        _normalizedX = AppStorage(
            wrappedValue: Self.defaultX(index: index, slotCount: slotCount),
            "camera.waveform.route.\(key).vertical.v1.x"
        )
        _normalizedY = AppStorage(
            wrappedValue: 0.60,
            "camera.waveform.route.\(key).vertical.v1.y"
        )
        _scale = AppStorage(
            wrappedValue: 1,
            "camera.waveform.route.\(key).vertical.v1.scale"
        )
    }

    private var isEditing: Bool { isGlobalEditing }

    var body: some View {
        let baseWidth = orientation.isLandscape ? min(180, containerSize.width * 0.40)
            : CameraUIControlMetrics.dockedPortraitAudioWidgetWidth
        let baseHeight = orientation.isLandscape ? 32 : min(96, containerSize.height * 0.14)
        let displayedScale = isEditing ? scale : 1
        let width = baseWidth * displayedScale
        let height = baseHeight * displayedScale
        let edgeMargin = CameraUIControlMetrics.audioWidgetVisualMargin
        let dockedX = safeLeading + edgeMargin + baseWidth / 2
        let dockedY = safeTop
            + CameraUIControlMetrics.secondaryMenuTopPadding
            + baseHeight / 2
            + CGFloat(index) * (baseHeight + 4)
        let x = isEditing
            ? min(max(normalizedX * containerSize.width, width / 2 + edgeMargin), containerSize.width - width / 2 - edgeMargin)
            : dockedX
        let maximumY = containerSize.height - height / 2 - edgeMargin
        let minimumY = min(maximumY, max(height / 2 + edgeMargin, minimumTop + height / 2))
        let y = isEditing
            ? min(max(normalizedY * containerSize.height, minimumY), maximumY)
            : min(dockedY, maximumY)

        AudioWaveformCard(
            snapshot: snapshot,
            compact: true,
            orientation: orientation
        )
            .frame(width: baseWidth, height: baseHeight)
            .scaleEffect(displayedScale)
            .overlay {
                if isEditing {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(.yellow, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .simultaneousGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        guard isEditing, containerSize.width > 0, containerSize.height > 0 else { return }
                        if dragOrigin == nil {
                            dragOrigin = CGPoint(x: normalizedX, y: normalizedY)
                        }
                        guard let origin = dragOrigin else { return }
                        normalizedX = min(max(origin.x + value.translation.width / containerSize.width, 0.05), 0.95)
                        normalizedY = min(max(origin.y + value.translation.height / containerSize.height, 0.05), 0.95)
                    }
                    .onEnded { _ in
                        guard isEditing else { return }
                        dragOrigin = nil
                        recordLayout()
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        guard isEditing else { return }
                        if scaleOrigin == nil { scaleOrigin = scale }
                        guard let origin = scaleOrigin else { return }
                        scale = min(max(origin * Double(value), 0.65), 1.8)
                    }
                    .onEnded { _ in
                        guard isEditing else { return }
                        scaleOrigin = nil
                        recordLayout()
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(routeAccessibilityIdentifier)
            .accessibilityHint("In edit mode, drag to move and use two fingers to resize.")
            .allowsHitTesting(isEditing)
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
            .position(x: x, y: y)
    }

    private func recordLayout() {
        CameraDiagnostics.shared.record("audio_waveform_layout_changed", fields: [
            "route_id": snapshot.routeID,
            "orientation": UIDevice.current.orientation.rawValue.description,
            "normalized_x": normalizedX.formatted(.number.precision(.fractionLength(3))),
            "normalized_y": normalizedY.formatted(.number.precision(.fractionLength(3))),
            "scale": scale.formatted(.number.precision(.fractionLength(2))),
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

    @ViewBuilder
    private var content: some View {
            Text(snapshot.label)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .frame(minWidth: orientation.isLandscape ? 38 : 0, alignment: orientation.isLandscape ? .leading : .center)
                .minimumScaleFactor(0.65)

            if orientation.isLandscape {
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
        if snapshot.routeID == "airpods" { return .orange }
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
