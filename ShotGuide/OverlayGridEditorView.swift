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
// OVLMENU1029: one Edit tool selects a path (tap), moves it (drag) and moves a point (drag a
// handle); the four shapes sit behind one Shape button. `edit` keeps the raw value "select"
// that UI tests address.
private enum OverlayGridEditorTool: String, CaseIterable, Identifiable {
    case edit = "select"
    case freehand
    case line
    case rectangle
    case ellipse
    case triangle

    var id: String { rawValue }

    static let shapes: [OverlayGridEditorTool] = [.line, .rectangle, .ellipse, .triangle]
    var isShape: Bool { Self.shapes.contains(self) }

    var title: String {
        switch self {
        case .edit: "Edit"
        case .freehand: "Draw"
        case .line: "Line"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .triangle: "Triangle"
        }
    }

    var symbolName: String {
        switch self {
        case .edit: "cursorarrow"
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
    /// OVLFIT1029: the preview's visible aspect ratio. The camera draws the saved overlay in
    /// the aspect-fit rectangle of this ratio, so the editor draws and measures in it too.
    let visibleAspectRatio: CGFloat?
    /// GRIDPLACE1112: where the camera preview is drawn, so the editor's lines sit on the camera's grid.
    let previewPlacement: CameraPreviewPlacement?
    /// GRIDPLACE1112: this canvas's origin in `previewPlacement`'s coordinate space.
    @State private var placementOrigin: CGPoint = .zero
    /// OVLSHOW1029: the "Show" checkbox in the top bar; off hides the overlay on the camera.
    @Binding var showsOverlay: Bool
    /// OVLTAPOUT1112 (user: a grid picked on the preview is let go by touching anywhere that is not the grid): the
    /// editor was opened by touching a line on the preview, so a touch on empty space closes it again while nothing
    /// has been changed. After a change it only deselects, so no work is lost to a stray touch.
    let closesOnEmptyTap: Bool
    let onCancel: () -> Void
    let onSave: (OverlayVectorDocument) throws -> Void

    @State private var tool = OverlayGridEditorTool.freehand
    /// OVLMENU1029: the shape the Shape button draws; long-press picks another.
    @State private var shapeTool = OverlayGridEditorTool.line
    @State private var moveDidPushUndo = false
    @State private var showsWidthSlider = false
    /// OVLMENU1029B: long-pressing the colour dot opens the full colour wheel.
    @State private var showsColorWheel = false
    @State private var paths: [OverlayVectorPath]
    @State private var undoHistory: [OverlayGridEditorState] = []
    @State private var redoHistory: [OverlayGridEditorState] = []
    @State private var gestureStart: OverlayNormalizedPoint?
    @State private var livePoints: [OverlayNormalizedPoint] = []
    @State private var emptyTouchStart: CGPoint?
    @State private var movingPathPoint: OverlayPathPointHandle?
    @State private var selectedPointHandle: OverlayPathPointHandle?
    /// OVLSEG1111 (user): a selected line between two points, by the index of its first point; dragging it moves both.
    @State private var selectedSegment: OverlayPathPointHandle?
    @State private var movingSegment: OverlayPathPointHandle?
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
        visibleAspectRatio: CGFloat? = nil,
        previewPlacement: CameraPreviewPlacement? = nil,
        showsOverlay: Binding<Bool> = .constant(true),
        closesOnEmptyTap: Bool = false,
        onCancel: @escaping () -> Void,
        onSave: @escaping (OverlayVectorDocument) throws -> Void
    ) {
        self.closesOnEmptyTap = closesOnEmptyTap
        // Opened from a touched line: start by selecting, so a touch elsewhere lets go instead of drawing a dot.
        _tool = State(initialValue: closesOnEmptyTap ? .edit : .freehand)
        self.slot = slot
        self.overlayPhoto = overlayPhoto
        self.controlsBand = controlsBand
        self.visibleAspectRatio = visibleAspectRatio
        self.previewPlacement = previewPlacement
        _showsOverlay = showsOverlay
        self.onCancel = onCancel
        self.onSave = onSave
        // OVLSTR1029: strokes saved before this rule are straightened the same way on edit.
        let initialPaths = (initialDocument?.paths.filter(\.isRenderable) ?? []).map { path in
            OverlayVectorPath(points: OverlayHandleDrag.straightened(path.points, kind: path.kind),
                              closed: path.closed, lineWidth: path.lineWidth, kind: path.kind,
                              strokeColor: path.strokeColor, dashPattern: path.dashPattern)
        }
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
                    visibleAspectRatio: visibleAspectRatio,
                    pathStrokeStyles: selectedPathStrokeStyles
                )
                .placed(on: previewPlacement)
                .accessibilityHidden(true)

                pathPointHandles(in: proxy.size)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                selectionActions(in: proxy.size)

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

                // OVLFIT1029: the rectangle normalized points map to, so UI tests can convert
                // screen taps into expected document coordinates.
                Text("overlay visible rect")
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.editor.visibleRect")
                    .accessibilityValue({
                        let rect = visibleRect(in: proxy.size)
                        return String(format: "%.1f,%.1f,%.1f,%.1f", rect.minX, rect.minY, rect.width, rect.height)
                    }())
            }
            .onAppear { canvasSize = proxy.size }
            .onChange(of: proxy.size) { _, size in canvasSize = size }
            .onGeometryChange(for: CGPoint.self) { geometry in
                previewPlacement.map { geometry.frame(in: .named($0.coordinateSpace)).origin } ?? .zero
            } action: { origin in
                placementOrigin = origin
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

    /// OVLSHOW1029: Show checkbox on the left, Cancel and Save on the right.
    private var editorTopBar: some View {
        // OVLBAR1030: one line at phone width — smaller type, no wrapping, auto-shrink.
        HStack(spacing: 10) {
            Button {
                showsOverlay.toggle()
            } label: {
                Label("Show", systemImage: showsOverlay ? "checkmark.square.fill" : "square")
                    .labelStyle(.titleAndIcon)
            }
            .foregroundStyle(showsOverlay ? .yellow : .white)
            .accessibilityValue(showsOverlay ? "on" : "off")
            .accessibilityIdentifier("shotguide.camera.overlayGrid.show")
            Spacer(minLength: 4)
            Text(slot.title)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("shotguide.camera.overlayGrid.header")
            Spacer(minLength: 4)
            Button("Cancel", action: onCancel)
                .accessibilityIdentifier("shotguide.camera.overlayGrid.cancel")
            Button("Save", action: save)
                .foregroundStyle(.yellow)
                .disabled(displayDocument.isEmpty)
                .accessibilityIdentifier("shotguide.camera.overlayGrid.save")
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(BokkiColors.backdropStrong.color, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
    }

    /// OVLMENU1029B: the two editor rows sit in the camera's bottom control band, whose capture
    /// controls are hidden while editing. From the lens strip's bottom: 16 pt stack spacing,
    /// then the 160 pt capture block; the rows end where the shutter row ends.
    /// OVLBOT1030: the rows sit at the very bottom of the screen (just above the home indicator).
    private func toolbarBottomInset(in proxy: GeometryProxy) -> CGFloat {
        // The editor ignores the safe area, so its proxy may report no inset; fall back to
        // the key window's inset to stay clear of the home indicator.
        let windowInset = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.safeAreaInsets.bottom ?? 0
        return max(6, max(proxy.safeAreaInsets.bottom, windowInset) + 2)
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
                        .background(BokkiColors.backdropStrong.color, in: Capsule())
                }
                if showsWidthSlider, selectedPathIndex != nil { widthSlider }
                // OVLMENU1029B: two rows in the bottom control band (the camera's capture
                // controls are hidden while editing): style above, tools below.
                VStack(spacing: 8) {
                    if selectedPathIndex != nil { strokeControls }
                    HStack(spacing: 6) {
                        toolItems
                    }
                    .padding(.horizontal, 2)
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.toolbar")
                }
                .padding(7)
                .background(BokkiColors.backdropStrong.color, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.14), lineWidth: 1))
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
                    if showsWidthSlider, selectedPathIndex != nil { widthSlider }
                    if selectedPathIndex != nil { strokeControls }
                    toolItems
                }
                .padding(8)
                .background(BokkiColors.backdropStrong.color, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.14), lineWidth: 1))
                .padding(.trailing, 16)
            }
        }
    }

    /// OVLMENU1029B: Edit · Draw · Shape · Undo · Redo. OVLSEG1111 (user): add point and delete moved next to what is
    /// selected (`selectionActions`).
    @ViewBuilder
    private var toolItems: some View {
        toolButton(.edit)
        toolButton(.freehand)
        shapeMenuButton
        Divider().overlay(.white.opacity(0.22)).frame(height: 32)
        actionButton("arrow.uturn.backward", identifier: "undo", label: "Undo", enabled: !undoHistory.isEmpty, action: undo)
        actionButton("arrow.uturn.forward", identifier: "redo", label: "Redo", enabled: !redoHistory.isEmpty, action: redo)
    }

    /// OVLSEG1111 (user): + and delete beside the selection. A point: + adds one beside it, delete removes it. A line:
    /// + adds one at its middle, delete removes the shape. A shape: + on its longest line, delete removes it. A long press
    /// on delete always removes the whole shape. Hidden while a finger drags.
    @ViewBuilder
    private func selectionActions(in size: CGSize) -> some View {
        if tool == .edit, movingPathPoint == nil, movingSegment == nil, moveDragLast == nil,
           let anchor = selectionActionAnchor(in: size) {
            let insertEnabled = pointInsertionSegment != nil
            HStack(spacing: 2) {
                Button(action: insertPointInSelectedPath) {
                    Image(systemName: "plus.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!insertEnabled)
                .opacity(insertEnabled ? 1 : 0.35)
                .accessibilityLabel("Add Point")
                .accessibilityIdentifier("shotguide.camera.overlayGrid.addPoint")
                Button(action: { if selectedPointHandle != nil { deleteSelectedPoint() } else { deleteSelectedPath() } }) {
                    Image(systemName: "trash").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    deleteSelectedPath()
                })
                .accessibilityLabel(selectedPointHandle != nil ? "Delete Point" : "Delete Shape")
                .accessibilityValue(selectedPointHandle != nil ? "point" : "path")
                .accessibilityIdentifier("shotguide.camera.overlayGrid.delete")
            }
            .font(BokkiTextStyle.headline.font)
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .background(BokkiColors.backdropStrong.color, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.25), lineWidth: 1))
            // Above and to the right of the selection, kept off the screen's edges and its bars.
            .position(x: min(max(anchor.x + 56, 60), size.width - 60),
                      y: min(max(anchor.y - 44, 150), size.height - 260))
        }
    }

    private func selectionActionAnchor(in size: CGSize) -> CGPoint? {
        guard let index = selectedPathIndex, paths.indices.contains(index), !paths[index].points.isEmpty else { return nil }
        let points = paths[index].points
        if let handle = selectedPointHandle, handle.pathIndex == index, points.indices.contains(handle.pointIndex) {
            return displayPoint(points[handle.pointIndex], in: size)
        }
        if let segment = validSelectedSegment {
            let a = displayPoint(points[segment.pointIndex], in: size)
            let b = displayPoint(points[(segment.pointIndex + 1) % points.count], in: size)
            return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
        let shown = points.map { displayPoint($0, in: size) }
        return CGPoint(x: shown.map(\.x).max() ?? 0, y: shown.map(\.y).min() ?? 0)
    }

    /// The selected line, while it still belongs to the selected shape.
    private var validSelectedSegment: OverlayPathPointHandle? {
        guard let segment = selectedSegment, segment.pathIndex == selectedPathIndex,
              paths.indices.contains(segment.pathIndex),
              Self.segmentCount(paths[segment.pathIndex]) > segment.pointIndex else { return nil }
        return segment
    }

    /// Lines a shape can have selected and moved: shapes whose every point is a handle.
    private static func segmentCount(_ path: OverlayVectorPath) -> Int {
        let count = path.points.count
        guard count >= 2, path.kind != .cubicBezier, path.kind != .smoothClosed,
              OverlayHandleDrag.handleIndices(pointCount: count, kind: path.kind).count == count else { return 0 }
        return path.closed ? count : count - 1
    }

    /// OVLSEG1111: the line of the selected shape under the finger, 22 pt or closer.
    private func nearestSegment(to location: CGPoint, in size: CGSize, pathIndex: Int) -> OverlayPathPointHandle? {
        guard paths.indices.contains(pathIndex) else { return nil }
        let path = paths[pathIndex]
        var best: (segment: Int, distance: CGFloat)?
        for segment in 0..<Self.segmentCount(path) {
            let a = displayPoint(path.points[segment], in: size)
            let b = displayPoint(path.points[(segment + 1) % path.points.count], in: size)
            let dx = b.x - a.x, dy = b.y - a.y
            let t = max(0, min(1, ((location.x - a.x) * dx + (location.y - a.y) * dy) / max(dx * dx + dy * dy, 1)))
            let distance = hypot(location.x - (a.x + t * dx), location.y - (a.y + t * dy))
            if distance <= 22, distance < (best?.distance ?? .greatestFiniteMagnitude) { best = (segment, distance) }
        }
        return best.map { OverlayPathPointHandle(pathIndex: pathIndex, pointIndex: $0.segment) }
    }

    /// OVLSEG1111: both ends of a line move together.
    private func translateSegment(_ segment: OverlayPathPointHandle, dx: Double, dy: Double) {
        guard paths.indices.contains(segment.pathIndex) else { return }
        let original = paths[segment.pathIndex]
        var points = original.points
        for index in [segment.pointIndex, (segment.pointIndex + 1) % points.count] where points.indices.contains(index) {
            points[index] = OverlayNormalizedPoint(x: min(max(points[index].x + dx, 0), 1), y: min(max(points[index].y + dy, 0), 1))
        }
        paths[segment.pathIndex] = replacing(original, points: points)
    }

    private func selectTool(_ candidate: OverlayGridEditorTool) {
        tool = candidate
        if candidate.isShape { shapeTool = candidate }
        livePoints.removeAll(keepingCapacity: false)
        gestureStart = nil
        resetHeldShape()
    }

    private func toolLabel(_ candidate: OverlayGridEditorTool, title: String, selected: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: candidate.symbolName)
                .font(BokkiTextStyle.headline.font)
            Text(title)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(selected ? .yellow : .white)
        .frame(minWidth: 48, minHeight: 42)
        .frame(maxWidth: .infinity)
        .background(selected ? .white.opacity(0.1) : .clear, in: Capsule())
    }

    private func toolButton(_ candidate: OverlayGridEditorTool) -> some View {
        Button {
            selectTool(candidate)
        } label: {
            toolLabel(candidate, title: candidate.title, selected: tool == candidate)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shotguide.camera.overlayGrid.tool.\(candidate.rawValue)")
        .accessibilityAddTraits(tool == candidate ? .isSelected : [])
    }

    /// Tap draws the current shape; long-press lists Line · Rectangle · Ellipse · Triangle.
    private var shapeMenuButton: some View {
        Menu {
            ForEach(OverlayGridEditorTool.shapes) { candidate in
                Button {
                    selectTool(candidate)
                } label: {
                    Label(candidate.title, systemImage: candidate.symbolName)
                }
                .accessibilityIdentifier("shotguide.camera.overlayGrid.tool.\(candidate.rawValue)")
            }
        } label: {
            toolLabel(shapeTool, title: shapeTool.title, selected: tool.isShape)
        } primaryAction: {
            selectTool(shapeTool)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shotguide.camera.overlayGrid.tool.shape")
        .accessibilityValue(shapeTool.title)
        .accessibilityAddTraits(tool.isShape ? .isSelected : [])
    }

    /// OVLMENU1029: tapping the width value opens this; drag sets 0.5 … 12 in half steps.
    private var widthSlider: some View {
        HStack(spacing: 8) {
            Image(systemName: "lineweight").font(.caption)
            Slider(
                value: Binding(get: { activeLineWidth }, set: { setSelectedPathWidth($0) }),
                in: 0.5...12,
                step: 0.5
            )
            .tint(.yellow)
            .accessibilityLabel("Line Width")
            Text(String(format: "%.1f", activeLineWidth))
                .font(.caption.monospacedDigit().weight(.semibold))
                .frame(width: 34)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: 40)
        .frame(maxWidth: 320)
        .background(BokkiColors.backdropStrong.color, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
        .accessibilityIdentifier("shotguide.camera.overlayGrid.style.width.slider")
    }

    private func actionButton(
        _ symbol: String,
        identifier: String,
        label: String,
        enabled: Bool,
        action: @escaping () -> Void,
        longPressAction: (() -> Void)? = nil
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(BokkiTextStyle.headline.font)
                .foregroundStyle(.white)
                .frame(minWidth: 44, minHeight: 42)
                .frame(maxWidth: .infinity)
                .background(BokkiColors.glass.color, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in
            guard enabled, let longPressAction else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            longPressAction()
        })
        // RELFIX1123: VoiceOver read the SF Symbol name.
        .accessibilityLabel(label)
        .accessibilityIdentifier("shotguide.camera.overlayGrid.\(identifier)")
    }

    /// OVLMENU1029B: colour dot (tap cycles six presets, long press opens the wheel), width
    /// value (tap opens the slider), line style, close path.
    private var strokeControls: some View {
        HStack(spacing: 5) {
            Button(action: cycleSelectedPathColor) {
                Circle()
                    .fill(swiftUIColor(activeStrokeColor))
                    .frame(width: 24, height: 24)
                    .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                    .frame(minWidth: 44, minHeight: 44)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in showsColorWheel = true })
            .popover(isPresented: $showsColorWheel, arrowEdge: .bottom) {
                ColorPicker("Line Color", selection: selectedPathColorBinding, supportsOpacity: true)
                    .labelsHidden()
                    .padding(16)
                    .presentationCompactAdaptation(.popover)
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.style.colorPicker")
            }
            .accessibilityLabel("Quick Line Colors")
            .accessibilityValue(activeStrokeColorName)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.colorPreset")

            Button {
                showsWidthSlider.toggle()
            } label: {
                Text(String(format: "%.1f", activeLineWidth))
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Line Width")
            .accessibilityValue(String(format: "%.1f", activeLineWidth))
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.width")

            Button(action: cycleSelectedPathDash) {
                Image(systemName: activeDashPattern.isEmpty ? "line.diagonal" : "ellipsis")
                    .frame(minWidth: 44, minHeight: 44)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Line Style")
            .accessibilityValue(activeDashName)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.dash")

            // OVLMENU1029C: the close-path toggle is back (user request).
            Button(action: toggleSelectedPathClosed) {
                Image(systemName: selectedPathIsClosed ? "link.circle.fill" : "link.circle")
                    .frame(minWidth: 44, minHeight: 44)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!selectedPathCanClose)
            .opacity(selectedPathCanClose ? 1 : 0.35)
            .accessibilityLabel("Close Path")
            .accessibilityValue(selectedPathIsClosed ? "Closed" : "Open")
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.closed")
        }
        .font(BokkiTextStyle.headline.font)
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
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
        case [14, 10], [8, 5]: "Dashed"
        case [3, 9], [2, 4]: "Dotted"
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

    private func setSelectedPathWidth(_ width: Double) {
        updateSelectedPath { replacing($0, lineWidth: min(12, max(0.5, (width * 2).rounded() / 2))) }
    }

    private func toggleSelectedPathClosed() {
        updateSelectedPath { replacing($0, closed: !$0.closed) }
    }

    private func cycleSelectedPathDash() {
        let nextPattern: [Double]
        switch activeDashPattern {
        // OVLDASH1030: sparser patterns (user: the dots were too dense).
        case []: nextPattern = [14, 10]
        case [14, 10]: nextPattern = [3, 9]
        default: nextPattern = []
        }
        updateSelectedPath { replacing($0, dashPattern: nextPattern) }
    }

    private var livePath: OverlayVectorPath? {
        switch tool {
        case .edit:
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
                if tool == .edit {
                    // OVLMENU1029: a handle under the finger moves that point; otherwise the
                    // touched path is selected and dragged as a whole; empty space deselects.
                    if gestureStart == nil {
                        gestureStart = point
                        moveDidPushUndo = false
                        let searchIndices = selectedPathIndex.map { [$0] } ?? Array(paths.indices)
                        if let handle = nearestPathPointHandle(to: value.location, in: size, pathIndices: searchIndices)
                            ?? nearestPathPointHandle(to: value.location, in: size, pathIndices: Array(paths.indices)) {
                            movingPathPoint = handle
                            selectedPointHandle = handle
                            selectedSegment = nil
                            selectedPathIndex = handle.pathIndex
                            pushUndoState()
                        } else if let index = selectedPathIndex,
                                  let segment = nearestSegment(to: value.location, in: size, pathIndex: index) {
                            // OVLSEG1111: a line of the shape already selected is picked and dragged on its own.
                            selectedPointHandle = nil
                            selectedSegment = segment
                            movingSegment = segment
                            moveDragLast = point
                        } else {
                            selectedPointHandle = nil
                            selectedSegment = nil
                            selectedPathIndex = topmostPathIndex(at: value.location, in: size)
                            moveDragLast = selectedPathIndex == nil ? nil : point
                            emptyTouchStart = selectedPathIndex == nil ? value.location : nil
                        }
                    }
                    if let start = emptyTouchStart, hypot(value.location.x - start.x, value.location.y - start.y) > 10 {
                        emptyTouchStart = nil   // a drag, not a touch
                    }
                    if let movingPathPoint {
                        replacePathPoint(movingPathPoint, with: snapped(point, relativeTo: dragAnchor(for: movingPathPoint)))
                        return
                    }
                    if let movingSegment, let last = moveDragLast {
                        if last != point {
                            if !moveDidPushUndo { pushUndoState(); moveDidPushUndo = true }
                            translateSegment(movingSegment, dx: point.x - last.x, dy: point.y - last.y)
                            moveDragLast = point
                        }
                        return
                    }
                    if let last = moveDragLast, let index = selectedPathIndex, paths.indices.contains(index),
                       last != point {
                        if !moveDidPushUndo { pushUndoState(); moveDidPushUndo = true }
                        translatePath(at: index, dx: point.x - last.x, dy: point.y - last.y)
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
                case .edit:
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
                if tool == .edit {
                    movingPathPoint = nil
                    movingSegment = nil
                    gestureStart = nil
                    moveDragLast = nil
                    livePoints.removeAll(keepingCapacity: false)
                    let touchedEmptySpace = emptyTouchStart != nil
                    emptyTouchStart = nil
                    if touchedEmptySpace, closesOnEmptyTap, undoHistory.isEmpty {
                        CameraDiagnostics.shared.record("overlay_grid_editor_closed", fields: [
                            "slot": String(slot.rawValue), "source": "empty_touch"
                        ])
                        onCancel()
                    }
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
        // OVLSTR1029: a drawn stroke is kept as its handle points joined by straight lines.
        paths.append(replacing(livePath, points: OverlayHandleDrag.straightened(livePath.points, kind: livePath.kind)))
        selectedPathIndex = paths.indices.last
        // OVLEDIT1029: lifting the finger after a stroke or shape lands in Edit, so the next
        // touch adjusts what was just drawn instead of starting another path.
        tool = .edit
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
        selectedSegment = nil
    }

    private func redo() {
        guard let next = redoHistory.popLast() else { return }
        undoHistory.append(
            OverlayGridEditorState(paths: paths, selectedPathIndex: selectedPathIndex)
        )
        paths = next.paths
        selectedPathIndex = next.selectedPathIndex
        selectedPointHandle = nil
        selectedSegment = nil
    }

    private func deleteSelectedPath() {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return }
        pushUndoState()
        paths.remove(at: selectedPathIndex)
        selectedPointHandle = nil
        selectedSegment = nil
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
        // OVLPROP1112: remember the frame's shape so other previews can keep the drawing's proportions.
        let frame = visibleRect(in: canvasSize)
        let document = OverlayVectorDocument(
            paths: paths, version: 3,
            aspectRatio: frame.width > 0 && frame.height > 0 ? Double(frame.width / frame.height) : nil
        )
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
            // OVLSEG1111: the selected line, drawn over the shape.
            if let segment = validSelectedSegment, segment.pathIndex == index {
                Path { path in
                    path.move(to: points[segment.pointIndex])
                    path.addLine(to: points[(segment.pointIndex + 1) % points.count])
                }
                .stroke(Color.cyan, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .shadow(color: .cyan.opacity(0.8), radius: 4)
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
                        .frame(width: isBezierControl ? 11 : 9, height: isBezierControl ? 11 : 9)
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
                if distance <= 32, distance < (nearest?.distance ?? .greatestFiniteMagnitude) {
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
        // OVLDEL1030: the next point along the path becomes selected, so repeated taps on the
        // trash keep removing points without re-selecting.
        var nextSelection: OverlayPathPointHandle?
        if points.count < 2 {
            paths.remove(at: handle.pathIndex)
            selectedPathIndex = paths.isEmpty ? nil : min(handle.pathIndex, paths.count - 1)
        } else if points.count == 2 {
            // OVLPTS1029: two points are a straight line, whatever shape they came from.
            paths[handle.pathIndex] = OverlayVectorPath(points: points, closed: false, lineWidth: path.lineWidth,
                kind: .line, strokeColor: path.strokeColor, dashPattern: path.dashPattern)
            nextSelection = OverlayPathPointHandle(pathIndex: handle.pathIndex, pointIndex: min(handle.pointIndex, 1))
        } else if path.kind == .smoothClosed, points.count < 3 {
            paths.remove(at: handle.pathIndex)
            selectedPathIndex = paths.isEmpty ? nil : min(handle.pathIndex, paths.count - 1)
        } else {
            paths[handle.pathIndex] = replacing(path, points: points)
            let handles = editablePointIndices(for: paths[handle.pathIndex])
            let next = handles.first { $0 >= handle.pointIndex } ?? handles.last
            nextSelection = next.map { OverlayPathPointHandle(pathIndex: handle.pathIndex, pointIndex: $0) }
        }
        selectedPointHandle = nextSelection
    }

    /// OVLDRAW1027: smallest on-screen gap a new point may leave on either side of it.
    private static let minimumInsertedPointSpacing: CGFloat = 24

    /// Where "add point" would insert: with a selected point, the longer of its two adjacent
    /// segments (OVLADD1029); otherwise the longest segment. Closed shapes include the segment
    /// back to the start. nil when the new point would sit closer than 24 pt to either neighbour.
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
        if selectedPointHandle == nil, let selected = validSelectedSegment {
            segment = selected.pointIndex   // OVLSEG1111: + on a selected line adds at its middle
        } else if let handle = selectedPointHandle, handle.pathIndex == index,
           path.points.indices.contains(handle.pointIndex) {
            // The segment after the point and the one before it (wrapping on closed shapes).
            let after: Int? = handle.pointIndex < segmentCount ? handle.pointIndex : nil
            let before: Int? = handle.pointIndex > 0 ? handle.pointIndex - 1
                : (segmentCount == count ? count - 1 : nil)
            guard let longer = [after, before].compactMap({ $0 })
                .max(by: { screenLength($0) < screenLength($1) }) else { return nil }
            segment = longer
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
        selectedSegment = nil
    }

    private func topmostPathIndex(at location: CGPoint, in size: CGSize) -> Int? {
        OverlayVectorHitTester().topmostPathIndex(
            in: OverlayVectorDocument(paths: paths, version: 3),
            at: OverlayProjectedPoint(x: location.x, y: location.y),
            projectionRect: projectionRect(in: size)
        )
    }

    // MARK: - OVLDRAW1027 hold-to-shape

    /// Restarts the 0.5 s hold timer whenever the finger moves more than a little.
    private func restartHoldTimer(at location: CGPoint, in size: CGSize) {
        // OVLCIR1029B: a resting finger drifts a little; 10 pt still counts as "held".
        if let holdAnchor, hypot(location.x - holdAnchor.x, location.y - holdAnchor.y) < 10 { return }
        holdAnchor = location
        holdTask?.cancel()
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, tool == .freehand, gestureStart != nil else { return }
            recognizeHeldStroke(in: size)
        }
    }

    private func recognizeHeldStroke(in size: CGSize) {
        let stroke = livePoints.map { point in
            let display = displayPoint(point, in: size)
            return OverlayProjectedPoint(x: display.x, y: display.y)
        }
        guard let shape = OverlayShapeRecognizer().recognize(stroke) else { return }
        // OVLCIR1029: a short tap of haptics says "the shape took".
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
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

    /// OVLMENU1029: the neighbouring point a dragged handle snaps against (0/45/90°, same x/y).
    private func dragAnchor(for handle: OverlayPathPointHandle) -> OverlayNormalizedPoint? {
        guard paths.indices.contains(handle.pathIndex) else { return nil }
        let points = paths[handle.pathIndex].points
        guard points.count >= 2, points.indices.contains(handle.pointIndex) else { return nil }
        return handle.pointIndex > 0 ? points[handle.pointIndex - 1] : points[1]
    }

    private var measurementText: String? {
        let points: [OverlayNormalizedPoint]
        if let livePath {
            points = livePath.points
        } else if let handle = movingPathPoint, let anchor = dragAnchor(for: handle) {
            // While a point is dragged: the segment from its neighbour to the point.
            points = [anchor, paths[handle.pathIndex].points[handle.pointIndex]]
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

    /// OVLFIT1029: the rectangle normalized points map to (the camera's aspect-fit rule).
    private func visibleRect(in size: CGSize) -> CGRect {
        if let previewPlacement, !previewPlacement.frame.isEmpty {
            return CameraFramingOverlay.visibleRect(
                aspectRatio: visibleAspectRatio,
                within: previewPlacement.frame.offsetBy(dx: -placementOrigin.x, dy: -placementOrigin.y))
        }
        return CameraFramingOverlay.visibleRect(aspectRatio: visibleAspectRatio, in: size)
    }

    private func projectionRect(in size: CGSize) -> OverlayProjectionRect {
        let rect = visibleRect(in: size)
        return OverlayProjectionRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }

    private func normalized(_ point: CGPoint, in size: CGSize) -> OverlayNormalizedPoint {
        let rect = visibleRect(in: size)
        return OverlayNormalizedPoint(
            x: (point.x - rect.minX) / max(rect.width, 1),
            y: (point.y - rect.minY) / max(rect.height, 1)
        )
    }

    private func displayPoint(_ point: OverlayNormalizedPoint, in size: CGSize) -> CGPoint {
        let rect = visibleRect(in: size)
        return CGPoint(x: rect.minX + point.x * rect.width, y: rect.minY + point.y * rect.height)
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
