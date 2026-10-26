import AVFoundation
import SwiftUI

struct GuideCanvasEditorView: View {
    @Binding private var document: GuideDocument
    private let store: GuideStore
    private let camera: CameraCaptureController
    private let dismiss: () -> Void

    @State private var selectedID: UUID?
    @State private var showingPicker = false
    @State private var dragStartTransform: GuideTransform?
    @State private var showingAdd = false
    @State private var saveError: String?

    init(
        document: Binding<GuideDocument>,
        store: GuideStore,
        camera: CameraCaptureController,
        onDismiss: @escaping () -> Void
    ) {
        _document = document
        self.store = store
        self.camera = camera
        dismiss = onDismiss
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ZStack {
                    CameraPreview(
                        session: camera.previewSession,
                        connectionGeneration: camera.singlePreviewGeneration,
                        allowsSessionBinding: camera.hasActiveCaptureSession && !camera.isModeTransitioning,
                        onBindingRequest: camera.updateSinglePreviewBinding,
                        mirrored: camera.settings.position == .front && camera.settings.mirrorFrontCamera,
                        videoDeviceID: camera.capability.activeVideoDeviceID
                    )
                        .ignoresSafeArea()
                    Color.black.opacity(0.2).ignoresSafeArea()

                    ForEach(document.layers) { layer in
                        editableLayer(layer, in: proxy.size)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { selectedID = nil }
            }
            .safeAreaInset(edge: .bottom) { controls }
            .alert("Couldn’t Save Guide", isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "Please try again.")
            }
            .navigationTitle(document.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Guides") { showingPicker = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        if save() { dismiss() }
                    }
                    .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showingPicker, onDismiss: camera.resumePreview) {
                GuidePickerView(store: store, document: $document) {
                    showingPicker = false
                    selectedID = nil
                }
            }
            .sheet(isPresented: $showingAdd) {
                AddLayerMenu { kind in
                    add(kind)
                    showingAdd = false
                }
            }
        }
        .onAppear(perform: camera.resumePreview)
    }

    private func editableLayer(_ layer: GuideLayer, in size: CGSize) -> some View {
        let transform = layer.editorTransform
        return GuideLayerDrawing(layer: layer)
            .frame(
                width: max(12, transform.size.width * size.width),
                height: max(12, transform.size.height * size.height)
            )
            .position(
                x: transform.center.x * size.width,
                y: transform.center.y * size.height
            )
            .rotationEffect(.radians(transform.rotation))
            .contentShape(Rectangle().inset(by: -20))
            .overlay(alignment: .bottomTrailing) {
                if selectedID == layer.id {
                    resizeHandle(for: layer, size: size)
                }
            }
            .overlay {
                if selectedID == layer.id {
                    Rectangle()
                        .stroke(.white.opacity(0.85), style: .init(lineWidth: 1, dash: [4]))
                }
            }
            .onTapGesture { selectedID = layer.id }
            .gesture(moveGesture(for: layer, size: size))
    }

    private func resizeHandle(for layer: GuideLayer, size: CGSize) -> some View {
        Circle()
            .fill(.white)
            .frame(width: 18, height: 18)
            .overlay(Circle().stroke(.black.opacity(0.35)))
            .accessibilityLabel("Resize \(layer.editorKind.title)")
            .gesture(resizeGesture(for: layer, size: size))
    }

    private func moveGesture(for layer: GuideLayer, size: CGSize) -> some Gesture {
        return DragGesture(minimumDistance: 2).onChanged { value in
            guard selectedID == layer.id else { return }
            let initial = dragStartTransform ?? layer.editorTransform
            dragStartTransform = initial
            let halfWidth = initial.size.width / 2
            let halfHeight = initial.size.height / 2
            let center = NormalizedPoint(
                x: min(1 - halfWidth, max(halfWidth, initial.center.x + value.translation.width / size.width)),
                y: min(1 - halfHeight, max(halfHeight, initial.center.y + value.translation.height / size.height))
            )
            replace(layer, transform: .init(center: center, size: initial.size, rotation: initial.rotation))
        }
        .onEnded { _ in dragStartTransform = nil }
    }

    private func resizeGesture(for layer: GuideLayer, size: CGSize) -> some Gesture {
        return DragGesture(minimumDistance: 0).onChanged { value in
            let initial = dragStartTransform ?? layer.editorTransform
            dragStartTransform = initial
            let maximumWidth = 2 * min(initial.center.x, 1 - initial.center.x)
            let maximumHeight = 2 * min(initial.center.y, 1 - initial.center.y)
            let width = min(maximumWidth, max(0.03, initial.size.width + value.translation.width / size.width))
            let height = min(maximumHeight, max(0.03, initial.size.height + value.translation.height / size.height))
            replace(layer, transform: .init(center: initial.center, size: .init(width: width, height: height), rotation: initial.rotation))
        }
        .onEnded { _ in dragStartTransform = nil }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if let selectedID, let index = document.layers.firstIndex(where: { $0.id == selectedID }) {
                StyleControls(
                    style: Binding(
                        get: { document.layers[index].editorStyle },
                        set: { document.layers[index] = document.layers[index].replacing(style: $0) }
                    ),
                    rotation: Binding(
                        get: { .radians(document.layers[index].editorTransform.rotation) },
                        set: { angle in
                            let transform = document.layers[index].editorTransform
                            replace(document.layers[index], transform: .init(
                                center: transform.center,
                                size: transform.size,
                                rotation: angle.radians
                            ))
                        }
                    )
                )
            }

            HStack {
                Button { showingAdd = true } label: {
                    Label("Add", systemImage: "plus.circle.fill")
                }
                .accessibilityHint("Adds a guide layer")

                Spacer()

                Button { save() } label: {
                    Label("Save", systemImage: "square.and.arrow.down")
                }
            }
        }
        .padding()
        .background(.ultraThinMaterial)
    }

    private func add(_ kind: GuideEditorLayerKind) {
        let id = UUID()
        let transform = GuideTransform(
            center: .init(x: 0.5, y: 0.5),
            size: .init(width: 0.3, height: 0.2)
        )

        switch kind {
        case .point:
            document.layers.append(.point(id: id, value: .init(transform: .init(
                center: transform.center,
                size: .init(width: 0.08, height: 0.08)
            ))))
        case .crosshair:
            document.layers.append(.crosshair(id: id, value: .init(transform: transform)))
        case .line:
            document.layers.append(.line(id: id, value: .init(
                start: .init(x: 0.35, y: 0.5),
                end: .init(x: 0.65, y: 0.5)
            )))
        case .circle:
            document.layers.append(.circle(id: id, value: .init(transform: transform)))
        case .rectangle:
            document.layers.append(.rectangle(id: id, value: .init(transform: transform)))
        }
        selectedID = id
    }

    private func replace(_ layer: GuideLayer, transform: GuideTransform) {
        guard let index = document.layers.firstIndex(where: { $0.id == layer.id }) else { return }
        document.layers[index] = layer.replacing(transform: transform)
    }

    @discardableResult
    private func save() -> Bool {
        var updatedDocument = document
        updatedDocument.updatedAt = Date()
        do {
            try store.saveDocument(updatedDocument)
            document = updatedDocument
            return true
        } catch {
            saveError = error.localizedDescription
            CameraDiagnostics.shared.record(error: error, event: "guide_save_failed")
            return false
        }
    }
}
