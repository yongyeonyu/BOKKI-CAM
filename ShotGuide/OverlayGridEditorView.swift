import AVFoundation
import AVKit
import CameraCore
import enum CameraCore.HorizonLeveling
import enum CameraCore.CameraMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraSourceToDisplayTransform
import enum CameraCore.MultiCameraRole
import enum CameraCore.HorizonLockMode
import struct CameraCore.OverlayNormalizedPoint
import struct CameraCore.OverlayVectorColor
import struct CameraCore.OverlayVectorDocument
import struct CameraCore.OverlayVectorPath
import enum CameraCore.OverlayVectorPathKind
import CameraOverlayKit
import CameraModesKit
import MultiCameraModes
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import CameraUI
import CoreImage
import CoreLocation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// RFC0121006: keep grid/path editor state, gestures, history and save callbacks together.
private enum OverlayGridEditorTool: String, CaseIterable, Identifiable {
    case select
    case move
    case freehand
    case line
    case rectangle
    case ellipse

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: "Point"
        case .move: "Move"
        case .freehand: "Draw"
        case .line: "Line"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        }
    }

    var symbolName: String {
        switch self {
        case .select: "point.topleft.down.to.point.bottomright.curvepath"
        case .move: "hand.draw"
        case .freehand: "pencil.tip"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        }
    }
}

private struct OverlayPathPointHandle: Equatable {
    let pathIndex: Int
    let pointIndex: Int
}

private struct OverlayGridEditorState {
    let paths: [OverlayVectorPath]
    let selectedPathIndex: Int?
}

struct OverlayGridEditorView: View {
    let slot: CameraOverlayGridSlot
    let overlayPhoto: CGImage?
    let onCancel: () -> Void
    let onSave: (OverlayVectorDocument) throws -> Void

    @State private var tool = OverlayGridEditorTool.freehand
    @State private var paths: [OverlayVectorPath]
    @State private var undoHistory: [OverlayGridEditorState] = []
    @State private var redoHistory: [OverlayGridEditorState] = []
    @State private var gestureStart: OverlayNormalizedPoint?
    @State private var livePoints: [OverlayNormalizedPoint] = []
    @State private var movingPathPoint: OverlayPathPointHandle?
    @State private var selectedPointHandle: OverlayPathPointHandle?
    @State private var moveDragLast: OverlayNormalizedPoint?
    @State private var selectedPathIndex: Int?
    @State private var errorMessage: String?

    init(
        slot: CameraOverlayGridSlot,
        initialDocument: OverlayVectorDocument?,
        overlayPhoto: CGImage? = nil,
        onCancel: @escaping () -> Void,
        onSave: @escaping (OverlayVectorDocument) throws -> Void
    ) {
        self.slot = slot
        self.overlayPhoto = overlayPhoto
        self.onCancel = onCancel
        self.onSave = onSave
        let initialPaths = initialDocument?.paths.filter(\.isRenderable) ?? []
        _paths = State(initialValue: initialPaths)
        _selectedPathIndex = State(
            initialValue: initialPaths.indices.last
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let portrait = proxy.size.height >= proxy.size.width
            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(drawingGesture(in: proxy.size))
                    .accessibilityElement()
                    .accessibilityLabel("Overlay Drawing Area")
                    .accessibilityValue("\(paths.count) paths")
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.canvas")

                CameraFramingOverlay(
                    gridLayers: [],
                    overlayDocument: displayDocument,
                    overlayPhoto: overlayPhoto,
                    levelEnabled: false,
                    pathStrokeStyles: selectedPathStrokeStyles
                )
                .accessibilityHidden(true)

                pathPointHandles(in: proxy.size)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                VStack {
                    editorTopBar
                        .padding(.top, proxy.safeAreaInsets.top + (portrait ? 104 : 10))
                        .padding(.horizontal, portrait ? 20 : 84)
                    Spacer(minLength: 0)
                }

                editorControls(portrait: portrait)

                Text("overlay paths")
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.editor.pathCount")
                    .accessibilityValue(String(paths.count))

                Text("selected overlay path")
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.editor.selectedPath")
                    .accessibilityValue(selectedPathIndex.map { String($0 + 1) } ?? "none")

                Text("overlay path style")
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.editor.style")
                    .accessibilityValue(selectedPathStyleReadback)

                Text("selected path first anchor")
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.editor.anchor0")
                    .accessibilityValue(selectedPathFirstAnchorReadback)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.overlayGrid.editor")
        .alert(
            "Could Not Save Overlay",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Unknown Error")
        }
    }

    private var editorTopBar: some View {
        HStack {
            Button("Cancel", action: onCancel)
                .accessibilityIdentifier("shotguide.camera.overlayGrid.cancel")
            Spacer()
            Text(slot.title)
                .font(.headline)
                .accessibilityIdentifier("shotguide.camera.overlayGrid.header")
            Spacer()
            Button("Save", action: save)
                .foregroundStyle(.yellow)
                .disabled(displayDocument.isEmpty)
                .accessibilityIdentifier("shotguide.camera.overlayGrid.save")
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .frame(height: 52)
        .background(.black.opacity(0.72), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
    }

    @ViewBuilder
    private func editorControls(portrait: Bool) -> some View {
        if portrait {
            VStack(spacing: 8) {
                Spacer()
                if let measurementText {
                    Text(measurementText)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.72), in: Capsule())
                }
                strokeControls
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(OverlayGridEditorTool.allCases) { candidate in
                            toolButton(candidate)
                        }
                        actionButton("arrow.uturn.backward", identifier: "undo", enabled: !undoHistory.isEmpty, action: undo)
                        actionButton("arrow.uturn.forward", identifier: "redo", enabled: !redoHistory.isEmpty, action: redo)
                        actionButton(
                            "trash",
                            identifier: "delete",
                            enabled: selectedPathIndex != nil,
                            action: deleteSelectedPath
                        )
                        actionButton(
                            "plus.circle",
                            identifier: "addPoint",
                            enabled: selectedPathIndex != nil,
                            action: insertPointInSelectedPath
                        )
                        actionButton(
                            "minus.circle",
                            identifier: "deletePoint",
                            enabled: selectedPointHandle != nil,
                            action: deleteSelectedPoint
                        )
                    }
                    .padding(.horizontal, 2)
                }
                .accessibilityIdentifier("shotguide.camera.overlayGrid.toolbar")
                .padding(7)
                .background(.black.opacity(0.72), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
                .padding(.horizontal, 14)
                .padding(.bottom, 184)
            }
        } else {
            HStack {
                Spacer()
                VStack(spacing: 8) {
                    if let measurementText {
                        Text(measurementText)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.yellow)
                    }
                    strokeControls
                    ForEach(OverlayGridEditorTool.allCases) { candidate in
                        toolButton(candidate)
                    }
                    Divider().overlay(.white.opacity(0.22))
                    actionButton("arrow.uturn.backward", identifier: "undo", enabled: !undoHistory.isEmpty, action: undo)
                    actionButton("arrow.uturn.forward", identifier: "redo", enabled: !redoHistory.isEmpty, action: redo)
                    actionButton(
                        "trash",
                        identifier: "delete",
                        enabled: selectedPathIndex != nil,
                        action: deleteSelectedPath
                    )
                    actionButton(
                        "plus.circle",
                        identifier: "addPoint",
                        enabled: selectedPathIndex != nil,
                        action: insertPointInSelectedPath
                    )
                    actionButton(
                        "minus.circle",
                        identifier: "deletePoint",
                        enabled: selectedPointHandle != nil,
                        action: deleteSelectedPoint
                    )
                }
                .padding(8)
                .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.14), lineWidth: 1))
                .padding(.trailing, 16)
            }
        }
    }

    private func toolButton(_ candidate: OverlayGridEditorTool) -> some View {
        Button {
            tool = candidate
            livePoints.removeAll(keepingCapacity: false)
            gestureStart = nil
        } label: {
            VStack(spacing: 3) {
                Image(systemName: candidate.symbolName)
                    .font(.system(size: 17, weight: .semibold))
                Text(candidate.title)
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(tool == candidate ? .yellow : .white)
            .frame(minWidth: 48, minHeight: 42)
            .background(tool == candidate ? .white.opacity(0.1) : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shotguide.camera.overlayGrid.tool.\(candidate.rawValue)")
        .accessibilityAddTraits(tool == candidate ? .isSelected : [])
    }

    private func actionButton(
        _ symbol: String,
        identifier: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 42)
                .background(.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityIdentifier("shotguide.camera.overlayGrid.\(identifier)")
    }

    private var strokeControls: some View {
        HStack(spacing: 5) {
            ColorPicker(
                "Line Color",
                selection: selectedPathColorBinding,
                supportsOpacity: true
            )
            .labelsHidden()
            .frame(width: 36, height: 40)
            .disabled(selectedPathIndex == nil)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.colorPicker")

            Button(action: cycleSelectedPathColor) {
                Circle()
                    .fill(swiftUIColor(activeStrokeColor))
                    .frame(width: 24, height: 24)
                    .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                    .frame(width: 36, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(selectedPathIndex == nil)
            .accessibilityLabel("Quick Line Colors")
            .accessibilityValue(activeStrokeColorName)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.colorPreset")

            Button(action: decreaseSelectedPathWidth) {
                Image(systemName: "minus")
                    .frame(width: 30, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(selectedPathIndex == nil || activeLineWidth <= 0.5)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.width.decrease")

            Text(String(format: "%.1f", activeLineWidth))
                .font(.caption.monospacedDigit().weight(.semibold))
                .frame(width: 38)
                .accessibilityLabel("Line Width")
                .accessibilityValue(String(format: "%.1f", activeLineWidth))

            Button(action: increaseSelectedPathWidth) {
                Image(systemName: "plus")
                    .frame(width: 30, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(selectedPathIndex == nil || activeLineWidth >= 12)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.width.increase")

            Button(action: cycleSelectedPathDash) {
                Image(systemName: activeDashPattern.isEmpty ? "line.diagonal" : "ellipsis")
                    .frame(width: 36, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(selectedPathIndex == nil)
            .accessibilityLabel("Line Style")
            .accessibilityValue(activeDashName)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.dash")

            Button(action: toggleSelectedPathClosed) {
                Image(systemName: selectedPathIsClosed ? "link.circle.fill" : "link.circle")
                    .frame(width: 36, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(!selectedPathCanClose)
            .accessibilityLabel("Close Path")
            .accessibilityValue(selectedPathIsClosed ? "Closed" : "Open")
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.closed")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .background(.black.opacity(0.72), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
        .opacity(selectedPathIndex == nil ? 0.35 : 1)
    }

    private var displayDocument: OverlayVectorDocument {
        var displayed = paths
        if let livePath { displayed.append(livePath) }
        return OverlayVectorDocument(paths: displayed, version: 3)
    }

    private var selectedPathStrokeStyles: CameraOverlayPathStrokeOverrides {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return [:] }
        return [
            selectedPathIndex: CameraOverlayStrokeStyle(
                color: .white,
                lineWidth: max(4, paths[selectedPathIndex].lineWidth + 2.5),
                dash: paths[selectedPathIndex].dashPattern
            )
        ]
    }

    private var activeStrokeColor: OverlayVectorColor {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return .pathYellow }
        return paths[selectedPathIndex].strokeColor
    }

    private var activeLineWidth: Double {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return 1.5 }
        return paths[selectedPathIndex].lineWidth
    }

    private var activeDashPattern: [Double] {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return [] }
        return paths[selectedPathIndex].dashPattern
    }

    private var quickStrokeColors: [(name: String, color: OverlayVectorColor)] {
        [
            ("Yellow", .pathYellow),
            ("White", .white),
            ("Red", .red),
            ("Green", .green),
            ("Cyan", .cyan),
            ("Blue", .blue)
        ]
    }

    private var activeStrokeColorName: String {
        quickStrokeColors.first(where: { $0.color == activeStrokeColor })?.name ?? "Custom Color"
    }

    private var activeDashName: String {
        switch activeDashPattern {
        case []: "Solid"
        case [8, 5]: "Dashed"
        case [2, 4]: "Dotted"
        default: "Custom Pattern"
        }
    }

    private var selectedPathIsClosed: Bool {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return false }
        return paths[selectedPathIndex].closed
    }

    private var selectedPathCanClose: Bool {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return false }
        return paths[selectedPathIndex].points.count >= 3
    }

    private var selectedPathStyleReadback: String {
        guard selectedPathIndex != nil else { return "none" }
        return "\(activeStrokeColorName)|\(String(format: "%.1f", activeLineWidth))|\(activeDashName)|\(selectedPathIsClosed ? "Closed" : "Open")"
    }

    private var selectedPathFirstAnchorReadback: String {
        guard let selectedPathIndex,
              paths.indices.contains(selectedPathIndex),
              let point = paths[selectedPathIndex].points.first else { return "none" }
        return String(format: "%.3f,%.3f", point.x, point.y)
    }

    private var selectedPathColorBinding: Binding<Color> {
        Binding(
            get: { swiftUIColor(activeStrokeColor) },
            set: { setSelectedPathColor($0) }
        )
    }

    private func swiftUIColor(_ color: OverlayVectorColor) -> Color {
        Color(
            red: color.red,
            green: color.green,
            blue: color.blue,
            opacity: color.alpha
        )
    }

    private func setSelectedPathColor(_ color: Color) {
        let resolved = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return }
        updateSelectedPath { path in
            replacing(
                path,
                strokeColor: OverlayVectorColor(
                    red: red,
                    green: green,
                    blue: blue,
                    alpha: alpha
                )
            )
        }
    }

    private func cycleSelectedPathColor() {
        let nextColor: OverlayVectorColor
        if let index = quickStrokeColors.firstIndex(where: { $0.color == activeStrokeColor }) {
            nextColor = quickStrokeColors[(index + 1) % quickStrokeColors.count].color
        } else {
            nextColor = quickStrokeColors[0].color
        }
        updateSelectedPath { replacing($0, strokeColor: nextColor) }
    }

    private func decreaseSelectedPathWidth() {
        updateSelectedPath {
            replacing($0, lineWidth: max(0.5, ($0.lineWidth * 2).rounded() / 2 - 0.5))
        }
    }

    private func increaseSelectedPathWidth() {
        updateSelectedPath {
            replacing($0, lineWidth: min(12, ($0.lineWidth * 2).rounded() / 2 + 0.5))
        }
    }

    private func cycleSelectedPathDash() {
        let nextPattern: [Double]
        switch activeDashPattern {
        case []: nextPattern = [8, 5]
        case [8, 5]: nextPattern = [2, 4]
        default: nextPattern = []
        }
        updateSelectedPath { replacing($0, dashPattern: nextPattern) }
    }

    private func toggleSelectedPathClosed() {
        guard selectedPathCanClose else { return }
        updateSelectedPath { replacing($0, closed: !$0.closed) }
    }

    private var livePath: OverlayVectorPath? {
        switch tool {
        case .select, .move:
            return nil
        case .freehand:
            guard livePoints.count >= 2 else { return nil }
            return OverlayVectorPath(
                points: livePoints,
                lineWidth: activeLineWidth,
                kind: .freehand,
                strokeColor: activeStrokeColor,
                dashPattern: activeDashPattern
            )
        case .line:
            guard livePoints.count == 2 else { return nil }
            return OverlayVectorPath(
                points: livePoints,
                lineWidth: activeLineWidth,
                kind: .line,
                strokeColor: activeStrokeColor,
                dashPattern: activeDashPattern
            )
        case .rectangle:
            guard livePoints.count == 2 else { return nil }
            return OverlayVectorPath(
                points: rectanglePoints(from: livePoints[0], to: livePoints[1]),
                closed: true,
                lineWidth: activeLineWidth,
                kind: .freehand,
                strokeColor: activeStrokeColor,
                dashPattern: activeDashPattern
            )
        case .ellipse:
            guard livePoints.count == 2 else { return nil }
            return OverlayVectorPath(
                points: ellipsePoints(from: livePoints[0], to: livePoints[1]),
                closed: true,
                lineWidth: activeLineWidth,
                kind: .freehand,
                strokeColor: activeStrokeColor,
                dashPattern: activeDashPattern
            )
        }
    }

    private func drawingGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let point = normalized(value.location, in: size)
                if tool == .select {
                    if gestureStart == nil {
                        gestureStart = point
                        // Prefer grabbing a point handle (of the selected path,
                        // else any path) so points are the primary target.
                        let searchIndices = selectedPathIndex.map { [$0] } ?? Array(paths.indices)
                        if let handle = nearestPathPointHandle(
                            to: value.location,
                            in: size,
                            pathIndices: searchIndices
                        ) ?? nearestPathPointHandle(
                            to: value.location,
                            in: size,
                            pathIndices: Array(paths.indices)
                        ) {
                            movingPathPoint = handle
                            selectedPointHandle = handle
                            selectedPathIndex = handle.pathIndex
                            pushUndoState()
                        } else {
                            selectedPointHandle = nil
                            selectedPathIndex = OverlayVectorHitTester().topmostPathIndex(
                                in: OverlayVectorDocument(paths: paths, version: 3),
                                at: OverlayProjectedPoint(
                                    x: value.location.x,
                                    y: value.location.y
                                ),
                                projectionRect: OverlayProjectionRect(
                                    x: 0,
                                    y: 0,
                                    width: size.width,
                                    height: size.height
                                )
                            )
                        }
                    }
                    if let movingPathPoint {
                        replacePathPoint(
                            movingPathPoint,
                            with: snapped(point, relativeTo: nil)
                        )
                    }
                    return
                }
                if tool == .move {
                    // Grab the whole shape and translate all its points.
                    if gestureStart == nil {
                        gestureStart = point
                        moveDragLast = point
                        let hit = OverlayVectorHitTester().topmostPathIndex(
                            in: OverlayVectorDocument(paths: paths, version: 3),
                            at: OverlayProjectedPoint(x: value.location.x, y: value.location.y),
                            projectionRect: OverlayProjectionRect(x: 0, y: 0, width: size.width, height: size.height)
                        )
                        if let hit { selectedPathIndex = hit; pushUndoState() }
                    }
                    if let last = moveDragLast, let index = selectedPathIndex, paths.indices.contains(index) {
                        let dx = point.x - last.x
                        let dy = point.y - last.y
                        translatePath(at: index, dx: dx, dy: dy)
                        moveDragLast = point
                    }
                    return
                }
                if gestureStart == nil, movingPathPoint == nil {
                    let snapped = snapped(point, relativeTo: nil)
                    gestureStart = snapped
                    livePoints = [snapped]
                }
                if let movingPathPoint {
                    replacePathPoint(
                        movingPathPoint,
                        with: snapped(point, relativeTo: nil)
                    )
                    return
                }
                guard let gestureStart else { return }
                let current = snapped(point, relativeTo: gestureStart)
                switch tool {
                case .select, .move:
                    return
                case .freehand:
                    if let last = livePoints.last,
                       normalizedDistance(last, current) < 0.0025 { return }
                    livePoints.append(current)
                case .line, .rectangle, .ellipse:
                    livePoints = [gestureStart, current]
                }
            }
            .onEnded { _ in
                if tool == .select {
                    movingPathPoint = nil
                    gestureStart = nil
                    livePoints.removeAll(keepingCapacity: false)
                    return
                }
                if tool == .move {
                    gestureStart = nil
                    moveDragLast = nil
                    return
                }
                if movingPathPoint != nil {
                    movingPathPoint = nil
                    gestureStart = nil
                    livePoints.removeAll(keepingCapacity: false)
                    return
                }
                commitLivePath()
            }
    }

    private func commitLivePath() {
        defer {
            gestureStart = nil
            livePoints.removeAll(keepingCapacity: false)
        }
        guard let livePath, livePath.isRenderable else { return }
        pushUndoState()
        paths.append(livePath)
        selectedPathIndex = paths.indices.last
    }

    private func pushUndoState() {
        undoHistory.append(
            OverlayGridEditorState(paths: paths, selectedPathIndex: selectedPathIndex)
        )
        if undoHistory.count > 50 { undoHistory.removeFirst() }
        redoHistory.removeAll(keepingCapacity: false)
    }

    private func undo() {
        guard let previous = undoHistory.popLast() else { return }
        redoHistory.append(
            OverlayGridEditorState(paths: paths, selectedPathIndex: selectedPathIndex)
        )
        paths = previous.paths
        selectedPathIndex = previous.selectedPathIndex
        selectedPointHandle = nil
    }

    private func redo() {
        guard let next = redoHistory.popLast() else { return }
        undoHistory.append(
            OverlayGridEditorState(paths: paths, selectedPathIndex: selectedPathIndex)
        )
        paths = next.paths
        selectedPathIndex = next.selectedPathIndex
        selectedPointHandle = nil
    }

    private func deleteSelectedPath() {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return }
        pushUndoState()
        paths.remove(at: selectedPathIndex)
        selectedPointHandle = nil
        self.selectedPathIndex = paths.isEmpty ? nil : min(selectedPathIndex, paths.count - 1)
    }

    private func updateSelectedPath(
        _ transform: (OverlayVectorPath) -> OverlayVectorPath
    ) {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return }
        let updated = transform(paths[selectedPathIndex])
        guard updated != paths[selectedPathIndex] else { return }
        pushUndoState()
        paths[selectedPathIndex] = updated
    }

    private func replacing(
        _ path: OverlayVectorPath,
        points: [OverlayNormalizedPoint]? = nil,
        closed: Bool? = nil,
        lineWidth: Double? = nil,
        strokeColor: OverlayVectorColor? = nil,
        dashPattern: [Double]? = nil
    ) -> OverlayVectorPath {
        OverlayVectorPath(
            points: points ?? path.points,
            closed: closed ?? path.closed,
            lineWidth: lineWidth ?? path.lineWidth,
            kind: path.kind,
            strokeColor: strokeColor ?? path.strokeColor,
            dashPattern: dashPattern ?? path.dashPattern
        )
    }

    private func save() {
        let document = OverlayVectorDocument(paths: paths, version: 3)
        guard !document.isEmpty else { return }
        do {
            try onSave(document)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func bezierPoints(
        from start: OverlayNormalizedPoint,
        to end: OverlayNormalizedPoint
    ) -> [OverlayNormalizedPoint] {
        let deltaX = end.x - start.x
        return [
            start,
            OverlayNormalizedPoint(x: start.x + deltaX / 3, y: start.y),
            OverlayNormalizedPoint(x: start.x + deltaX * 2 / 3, y: end.y),
            end
        ]
    }

    private func rectanglePoints(
        from start: OverlayNormalizedPoint,
        to end: OverlayNormalizedPoint
    ) -> [OverlayNormalizedPoint] {
        let minX = min(start.x, end.x)
        let maxX = max(start.x, end.x)
        let minY = min(start.y, end.y)
        let maxY = max(start.y, end.y)
        return [
            OverlayNormalizedPoint(x: minX, y: minY),
            OverlayNormalizedPoint(x: maxX, y: minY),
            OverlayNormalizedPoint(x: maxX, y: maxY),
            OverlayNormalizedPoint(x: minX, y: maxY)
        ]
    }

    private func ellipsePoints(
        from start: OverlayNormalizedPoint,
        to end: OverlayNormalizedPoint
    ) -> [OverlayNormalizedPoint] {
        let minX = min(start.x, end.x)
        let maxX = max(start.x, end.x)
        let minY = min(start.y, end.y)
        let maxY = max(start.y, end.y)
        let centerX = (minX + maxX) / 2
        let centerY = (minY + maxY) / 2
        let radiusX = (maxX - minX) / 2
        let radiusY = (maxY - minY) / 2
        return (0..<32).map { index in
            let angle = Double(index) * 2 * .pi / 32
            return OverlayNormalizedPoint(
                x: centerX + radiusX * cos(angle),
                y: centerY + radiusY * sin(angle)
            )
        }
    }

    @ViewBuilder
    private func pathPointHandles(in size: CGSize) -> some View {
        if let index = selectedPathIndex,
           paths.indices.contains(index),
           !paths[index].points.isEmpty {
            let sourcePath = paths[index]
            let points = sourcePath.points.map { displayPoint($0, in: size) }
            let handlePoints = editablePointIndices(for: sourcePath).map {
                (index: $0, point: points[$0])
            }
            if sourcePath.kind == .cubicBezier, points.count >= 4 {
                Path { path in
                    path.move(to: points[0])
                    path.addLine(to: points[1])
                    path.move(to: points[2])
                    path.addLine(to: points[3])
                }
                .stroke(.yellow.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            ForEach(handlePoints, id: \.index) { item in
                let pointIndex = item.index
                let point = item.point
                let isBezierControl = sourcePath.kind == .cubicBezier && (pointIndex == 1 || pointIndex == 2)
                let isSelected = selectedPointHandle?.pathIndex == index
                    && selectedPointHandle?.pointIndex == pointIndex
                if isSelected {
                    // Selected point: larger cyan dot with a bright ring.
                    Circle()
                        .fill(Color.cyan)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .shadow(color: .cyan.opacity(0.8), radius: 4)
                        .position(point)
                } else {
                    Circle()
                        .fill(isBezierControl ? .yellow : .white)
                        .frame(width: isBezierControl ? 10 : 7, height: isBezierControl ? 10 : 7)
                        .overlay(Circle().stroke(.black, lineWidth: 1))
                        .position(point)
                }
            }
        }
    }

    private func nearestPathPointHandle(
        to location: CGPoint,
        in size: CGSize,
        pathIndices: [Int]
    ) -> OverlayPathPointHandle? {
        var nearest: (handle: OverlayPathPointHandle, distance: CGFloat)?
        for pathIndex in pathIndices where paths.indices.contains(pathIndex) {
            for pointIndex in editablePointIndices(for: paths[pathIndex]) {
                let point = displayPoint(paths[pathIndex].points[pointIndex], in: size)
                let distance = hypot(point.x - location.x, point.y - location.y)
                if distance <= 28, distance < (nearest?.distance ?? .greatestFiniteMagnitude) {
                    nearest = (OverlayPathPointHandle(pathIndex: pathIndex, pointIndex: pointIndex), distance)
                }
            }
        }
        return nearest?.handle
    }

    private func editablePointIndices(for path: OverlayVectorPath) -> [Int] {
        guard path.kind == .freehand, path.points.count > 12 else {
            return Array(path.points.indices)
        }
        let lastIndex = path.points.count - 1
        let stride = max(1, Int(ceil(Double(lastIndex) / 11)))
        var indices = Array(Swift.stride(from: 0, through: lastIndex, by: stride))
        if indices.last != lastIndex { indices.append(lastIndex) }
        return indices
    }

    private func replacePathPoint(
        _ handle: OverlayPathPointHandle,
        with point: OverlayNormalizedPoint
    ) {
        guard paths.indices.contains(handle.pathIndex),
              paths[handle.pathIndex].points.indices.contains(handle.pointIndex) else { return }
        let original = paths[handle.pathIndex]
        var points = original.points
        points[handle.pointIndex] = point
        paths[handle.pathIndex] = replacing(original, points: points)
    }

    /// Translate every point of a path by a normalized delta (Move tool).
    private func translatePath(at index: Int, dx: Double, dy: Double) {
        guard paths.indices.contains(index) else { return }
        let original = paths[index]
        let moved = original.points.map { p in
            OverlayNormalizedPoint(
                x: min(max(p.x + dx, 0), 1),
                y: min(max(p.y + dy, 0), 1)
            )
        }
        paths[index] = replacing(original, points: moved)
    }

    /// Delete the currently-selected point handle (Point tool). Removes the
    /// whole path if it would drop below its minimum renderable point count.
    private func deleteSelectedPoint() {
        guard let handle = selectedPointHandle,
              paths.indices.contains(handle.pathIndex) else { return }
        let path = paths[handle.pathIndex]
        guard path.points.indices.contains(handle.pointIndex) else { return }
        pushUndoState()
        var points = path.points
        points.remove(at: handle.pointIndex)
        let minimumPoints = 2
        if points.count < minimumPoints {
            paths.remove(at: handle.pathIndex)
            selectedPathIndex = paths.isEmpty ? nil : min(handle.pathIndex, paths.count - 1)
        } else {
            paths[handle.pathIndex] = replacing(path, points: points)
        }
        selectedPointHandle = nil
    }

    /// Insert a point into the selected path at the midpoint of its longest
    /// segment (Point tool add action).
    private func insertPointInSelectedPath() {
        guard let index = selectedPathIndex, paths.indices.contains(index) else { return }
        let path = paths[index]
        guard path.points.count >= 2 else { return }
        var bestSegment = 0
        var bestLength = -1.0
        for i in 0..<(path.points.count - 1) {
            let d = Double(normalizedDistance(path.points[i], path.points[i + 1]))
            if d > bestLength { bestLength = d; bestSegment = i }
        }
        pushUndoState()
        var points = path.points
        let a = points[bestSegment]
        let b = points[bestSegment + 1]
        points.insert(OverlayNormalizedPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), at: bestSegment + 1)
        paths[index] = replacing(path, points: points)
    }

    private var measurementText: String? {
        let points: [OverlayNormalizedPoint]
        if let livePath {
            points = livePath.points
        } else if let index = selectedPathIndex,
                  paths.indices.contains(index) {
            points = paths[index].points
        } else {
            return nil
        }
        guard let start = points.first, let end = points.last else { return nil }
        let deltaX = end.x - start.x
        let deltaY = end.y - start.y
        let length = hypot(deltaX, deltaY) * 100
        let angle = atan2(deltaY, deltaX) * 180 / .pi
        return String(format: "Length %.0f%% · Angle %.0f°", length, angle)
    }

    private func normalized(_ point: CGPoint, in size: CGSize) -> OverlayNormalizedPoint {
        OverlayNormalizedPoint(
            x: point.x / max(size.width, 1),
            y: point.y / max(size.height, 1)
        )
    }

    private func displayPoint(_ point: OverlayNormalizedPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x * size.width, y: point.y * size.height)
    }

    private func snapped(
        _ point: OverlayNormalizedPoint,
        relativeTo start: OverlayNormalizedPoint?
    ) -> OverlayNormalizedPoint {
        let anchors = [0.0, 0.25, 1.0 / 3.0, 0.5, 2.0 / 3.0, 0.75, 1.0]
        var x = point.x
        var y = point.y
        if let anchor = anchors.min(by: { abs($0 - x) < abs($1 - x) }),
           abs(anchor - x) < 0.018 { x = anchor }
        if let anchor = anchors.min(by: { abs($0 - y) < abs($1 - y) }),
           abs(anchor - y) < 0.018 { y = anchor }
        if let start {
            if abs(x - start.x) < 0.018 { x = start.x }
            if abs(y - start.y) < 0.018 { y = start.y }
            let deltaX = x - start.x
            let deltaY = y - start.y
            if abs(abs(deltaX) - abs(deltaY)) < 0.018 {
                let magnitude = max(abs(deltaX), abs(deltaY))
                x = start.x + (deltaX < 0 ? -magnitude : magnitude)
                y = start.y + (deltaY < 0 ? -magnitude : magnitude)
            }
        }
        return OverlayNormalizedPoint(x: x, y: y)
    }

    private func normalizedDistance(
        _ lhs: OverlayNormalizedPoint,
        _ rhs: OverlayNormalizedPoint
    ) -> Double {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }
}
