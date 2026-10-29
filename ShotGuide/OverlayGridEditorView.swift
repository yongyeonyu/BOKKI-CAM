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
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import CameraUI
import CoreImage
import CoreLocation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// RFC0121006: keep grid/path editor state, gestures, history and save callbacks together.
// OVLDRAW1027: `shape` picks a whole shape without moving anything; `select` keeps its raw
// value (UI tests address it) and edits single points.
private enum OverlayGridEditorTool: String, CaseIterable, Identifiable {
    case shape
    case select
    case move
    case freehand
    case line
    case rectangle
    case ellipse
    case triangle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shape: "Select"
        case .select: "Point"
        case .move: "Move"
        case .freehand: "Draw"
        case .line: "Line"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .triangle: "Triangle"
        }
    }

    var symbolName: String {
        switch self {
        case .shape: "cursorarrow"
        case .select: "point.topleft.down.to.point.bottomright.curvepath"
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .freehand: "pencil.tip"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .triangle: "triangle"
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
    /// OVLTOOL1029: the camera's lens strip + status band (global coordinates). While the
    /// overlay is edited those controls are hidden and the editor's tool rows take their place.
    let controlsBand: CGRect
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
    @State private var canvasSize: CGSize = .zero
    /// OVLDRAW1027: a Draw stroke held still turns into this shape until the finger lifts.
    @State private var recognizedShape: OverlayVectorPath?
    @State private var holdAnchor: CGPoint?
    @State private var holdTask: Task<Void, Never>?

    init(
        slot: CameraOverlayGridSlot,
        initialDocument: OverlayVectorDocument?,
        overlayPhoto: CGImage? = nil,
        controlsBand: CGRect = .zero,
        onCancel: @escaping () -> Void,
        onSave: @escaping (OverlayVectorDocument) throws -> Void
    ) {
        self.slot = slot
        self.overlayPhoto = overlayPhoto
        self.controlsBand = controlsBand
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

                editorControls(portrait: portrait, bottomInset: toolbarBottomInset(in: proxy))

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
            .onAppear { canvasSize = proxy.size }
            .onChange(of: proxy.size) { _, size in canvasSize = size }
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

    /// OVLTOOL1029: the tool rows end where the status line under the lens strip ends.
    private func toolbarBottomInset(in proxy: GeometryProxy) -> CGFloat {
        guard !controlsBand.isEmpty else { return 184 }
        let editorBottom = proxy.frame(in: .global).maxY
        return max(8, editorBottom - (controlsBand.maxY + 30))
    }

    @ViewBuilder
    private func editorControls(portrait: Bool, bottomInset: CGFloat) -> some View {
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
                            enabled: pointInsertionSegment != nil,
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
                .padding(.bottom, bottomInset)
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
                        enabled: pointInsertionSegment != nil,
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
            resetHeldShape()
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
        // A smooth closed curve is closed by definition.
        return paths[selectedPathIndex].kind != .smoothClosed && paths[selectedPathIndex].points.count >= 3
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
        case .shape, .select, .move:
            return nil
        case .freehand:
            if let recognizedShape { return recognizedShape }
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
                kind: .smoothClosed,
                strokeColor: activeStrokeColor,
                dashPattern: activeDashPattern
            )
        case .triangle:
            guard livePoints.count == 2 else { return nil }
            return OverlayVectorPath(
                points: trianglePoints(from: livePoints[0], to: livePoints[1]),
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
                if tool == .shape {
                    // Pick the touched shape (or nothing) once per touch; never move points.
                    if gestureStart == nil {
                        gestureStart = point
                        selectedPointHandle = nil
                        selectedPathIndex = topmostPathIndex(at: value.location, in: size)
                    }
                    return
                }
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
                case .shape, .select, .move:
                    return
                case .freehand:
                    // OVLDRAW1027: once a held stroke became a shape, it stays that shape.
                    guard recognizedShape == nil else { return }
                    restartHoldTimer(at: value.location, in: size)
                    // Half as many points as before: 0.5 % of the canvas between samples.
                    if let last = livePoints.last,
                       normalizedDistance(last, current) < 0.005 { return }
                    livePoints.append(current)
                case .line, .rectangle, .ellipse, .triangle:
                    livePoints = [gestureStart, current]
                }
            }
            .onEnded { _ in
                if tool == .shape {
                    gestureStart = nil
                    return
                }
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
            resetHeldShape()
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
        // OVLDRAW1027: four anchors (top, right, bottom, left); `.smoothClosed` draws the curve.
        return [
            OverlayNormalizedPoint(x: centerX, y: minY),
            OverlayNormalizedPoint(x: maxX, y: centerY),
            OverlayNormalizedPoint(x: centerX, y: maxY),
            OverlayNormalizedPoint(x: minX, y: centerY)
        ]
    }

    private func trianglePoints(
        from start: OverlayNormalizedPoint,
        to end: OverlayNormalizedPoint
    ) -> [OverlayNormalizedPoint] {
        let minX = min(start.x, end.x)
        let maxX = max(start.x, end.x)
        let minY = min(start.y, end.y)
        let maxY = max(start.y, end.y)
        return [
            OverlayNormalizedPoint(x: (minX + maxX) / 2, y: minY),
            OverlayNormalizedPoint(x: maxX, y: maxY),
            OverlayNormalizedPoint(x: minX, y: maxY)
        ]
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
        OverlayHandleDrag.handleIndices(pointCount: path.points.count, kind: path.kind)
    }

    private func replacePathPoint(
        _ handle: OverlayPathPointHandle,
        with point: OverlayNormalizedPoint
    ) {
        guard paths.indices.contains(handle.pathIndex),
              paths[handle.pathIndex].points.indices.contains(handle.pointIndex) else { return }
        let original = paths[handle.pathIndex]
        // OVLDRG1029: a dense stroke bends smoothly between the neighbouring handles.
        let points = OverlayHandleDrag.points(original.points, movingHandleAt: handle.pointIndex, to: point,
                                              kind: original.kind, closed: original.closed)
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
        let handles = OverlayHandleDrag.handleIndices(pointCount: points.count, kind: path.kind)
        if path.kind == .freehand, points.count > 12, let position = handles.firstIndex(of: handle.pointIndex) {
            // OVLPTS1029: on a dense stroke a handle stands for its whole span; removing it
            // straightens the stroke between the neighbouring handles.
            let lower = position > 0 ? handles[position - 1] : -1
            let upper = position < handles.count - 1 ? handles[position + 1] : points.count
            points.removeSubrange((lower + 1)..<upper)
        } else {
            points.remove(at: handle.pointIndex)
        }
        if points.count < 2 {
            paths.remove(at: handle.pathIndex)
            selectedPathIndex = paths.isEmpty ? nil : min(handle.pathIndex, paths.count - 1)
        } else if points.count == 2 {
            // OVLPTS1029: two points are a straight line, whatever shape they came from.
            paths[handle.pathIndex] = OverlayVectorPath(points: points, closed: false, lineWidth: path.lineWidth,
                kind: .line, strokeColor: path.strokeColor, dashPattern: path.dashPattern)
        } else if path.kind == .smoothClosed, points.count < 3 {
            paths.remove(at: handle.pathIndex)
            selectedPathIndex = paths.isEmpty ? nil : min(handle.pathIndex, paths.count - 1)
        } else {
            paths[handle.pathIndex] = replacing(path, points: points)
        }
        selectedPointHandle = nil
    }

    /// OVLDRAW1027: smallest on-screen gap a new point may leave on either side of it.
    private static let minimumInsertedPointSpacing: CGFloat = 24

    /// Where "add point" would insert: after the selected point (between it and the next one),
    /// otherwise the longest segment. Closed shapes include the segment back to the start.
    /// nil when the new point would sit closer than 24 pt to either neighbour.
    private var pointInsertionSegment: Int? {
        guard let index = selectedPathIndex, paths.indices.contains(index) else { return nil }
        let path = paths[index]
        let count = path.points.count
        guard count >= 2, path.kind != .cubicBezier else { return nil }
        let segmentCount = path.closed || path.kind == .smoothClosed ? count : count - 1
        func screenLength(_ segment: Int) -> CGFloat {
            let a = displayPoint(path.points[segment], in: canvasSize)
            let b = displayPoint(path.points[(segment + 1) % count], in: canvasSize)
            return hypot(a.x - b.x, a.y - b.y)
        }
        let segment: Int
        if let handle = selectedPointHandle, handle.pathIndex == index,
           handle.pointIndex < segmentCount {
            segment = handle.pointIndex
        } else if let longest = (0..<segmentCount).max(by: { screenLength($0) < screenLength($1) }) {
            segment = longest
        } else {
            return nil
        }
        return screenLength(segment) / 2 >= Self.minimumInsertedPointSpacing ? segment : nil
    }

    private func insertPointInSelectedPath() {
        guard let index = selectedPathIndex, paths.indices.contains(index),
              let segment = pointInsertionSegment else { return }
        let path = paths[index]
        pushUndoState()
        var points = path.points
        let a = points[segment]
        let b = points[(segment + 1) % points.count]
        points.insert(OverlayNormalizedPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), at: segment + 1)
        paths[index] = replacing(path, points: points)
        selectedPointHandle = OverlayPathPointHandle(pathIndex: index, pointIndex: segment + 1)
    }

    private func topmostPathIndex(at location: CGPoint, in size: CGSize) -> Int? {
        OverlayVectorHitTester().topmostPathIndex(
            in: OverlayVectorDocument(paths: paths, version: 3),
            at: OverlayProjectedPoint(x: location.x, y: location.y),
            projectionRect: OverlayProjectionRect(x: 0, y: 0, width: size.width, height: size.height)
        )
    }

    // MARK: - OVLDRAW1027 hold-to-shape

    /// Restarts the 0.5 s hold timer whenever the finger moves more than a little.
    private func restartHoldTimer(at location: CGPoint, in size: CGSize) {
        if let holdAnchor, hypot(location.x - holdAnchor.x, location.y - holdAnchor.y) < 6 { return }
        holdAnchor = location
        holdTask?.cancel()
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, tool == .freehand, gestureStart != nil else { return }
            recognizeHeldStroke(in: size)
        }
    }

    private func recognizeHeldStroke(in size: CGSize) {
        let stroke = livePoints.map {
            OverlayProjectedPoint(x: $0.x * size.width, y: $0.y * size.height)
        }
        guard let shape = OverlayShapeRecognizer().recognize(stroke) else { return }
        func normalizedPoints(_ points: [OverlayProjectedPoint]) -> [OverlayNormalizedPoint] {
            points.map { normalized(CGPoint(x: $0.x, y: $0.y), in: size) }
        }
        let points: [OverlayNormalizedPoint]
        let kind: OverlayVectorPathKind
        let closed: Bool
        switch shape {
        case let .line(start, end):
            (points, kind, closed) = (normalizedPoints([start, end]), .line, false)
        case let .ellipse(anchors):
            (points, kind, closed) = (normalizedPoints(anchors), .smoothClosed, true)
        case let .rectangle(corners), let .triangle(corners):
            (points, kind, closed) = (normalizedPoints(corners), .freehand, true)
        }
        recognizedShape = OverlayVectorPath(
            points: points,
            closed: closed,
            lineWidth: activeLineWidth,
            kind: kind,
            strokeColor: activeStrokeColor,
            dashPattern: activeDashPattern
        )
    }

    private func resetHeldShape() {
        holdTask?.cancel()
        holdTask = nil
        holdAnchor = nil
        recognizedShape = nil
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
