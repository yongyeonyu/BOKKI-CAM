#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import Photos

public struct BokkiProjectsButton: View {
    private let store = BokkiCreatorStore.shared
    public init() {}
    public var body: some View {
        Button { store.presented = true } label: {
            HStack {
                Label("Projects", systemImage: "folder")
                Spacer()
                Text(summary).lineLimit(1).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption)
            }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shotguide.camera.projects")
    }

    private var summary: String {
        if store.message != nil { return "Check access" }
        let state = store.library
        if state.mode == .dates && state.period?.contains(Date()) != true { return "Outside dates" }
        return state.projects.first { $0.id == state.selected }?.name ?? state.mode.rawValue
    }
}

public struct BokkiProjectsHost: ViewModifier {
    @Bindable private var store = BokkiCreatorStore.shared
    private let enabled: Bool
    public init(enabled: Bool) { self.enabled = enabled }
    public func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { enabled && (store.presented || !store.library.pending.isEmpty) },
                                        set: { if !$0 { store.presented = false } })) {
                CreatorProjectsView()
                    .interactiveDismissDisabled(!store.library.pending.isEmpty)
            }
    }
}

private struct CreatorProjectsView: View {
    private let store = BokkiCreatorStore.shared
    @State private var name = ""
    @State private var editing: UUID?
    @State private var naming = false
    @State private var connecting = false
    @State private var scheduling: UUID?
    @State private var first = Date()
    @State private var last = Calendar.current.date(byAdding: .day, value: 2, to: Date()) ?? Date()
    @State private var detail: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let warning = store.message {
                    Text(warning).foregroundStyle(.orange)
                }
                if let capture = store.library.pending.first?.first {
                    Section {
                        Label(capture.kind == .video ? "Video saved" : "Photo saved",
                              systemImage: capture.kind == .video ? "video" : "photo")
                        Text(Date(timeIntervalSince1970: capture.capturedAt), style: .time)
                        ForEach(store.library.projects) { project in
                            Button(project.name) { answer(project.id) }
                        }
                        newButton
                        Button("Skip This Capture", role: .cancel) { answer(nil) }
                    } header: { Text("Add to project") }
                } else {
                    Section {
                        Button { store.edit { $0.configure(.off) } } label: {
                            choice("Off", active: store.library.mode == .off)
                        }
                        Button { store.edit { $0.configure(.ask) } } label: {
                            choice("Always Ask", active: store.library.mode == .ask)
                        }
                    } footer: { Text("Choose a project below to add captures automatically.") }
                    Section("Projects") {
                        newButton
                        ForEach(store.library.projects) { project in
                            Button { detail = project.id } label: {
                                HStack {
                                    Image(systemName: "folder.fill").foregroundStyle(.tint)
                                    VStack(alignment: .leading) {
                                        choice(project.name, active: store.library.selected == project.id)
                                        Text("\(project.assets.count) items").font(.caption).foregroundStyle(.secondary)
                                        if store.library.selected == project.id, let period = store.library.period {
                                            Text(rangeLabel(period)).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                    Section {
                        Button { connecting = true } label: {
                            Label("Change Folder", systemImage: "folder.badge.plus")
                        }
                        if store.connected {
                            Button("Use CAM Folder") { store.connect(nil) }
                        }
                        ForEach(["Editor", "Filter", "Encoder"], id: \.self) { app in
                            LabeledContent("BOKKI " + app, value: store.apps.contains(app) ? "Available" : "Not detected")
                        }
                    } header: { Text("BOKKI Creator") } footer: {
                        Text(store.connected ? "Connect the same BOKKI Creator folder in each app. Switching folders leaves previous copies in place." : "In Editor, Filter or Encoder, choose On My iPhone or On My iPad → BOKKI CAM → BOKKI Creator once. This folder contains project files only.")
                    }
                }
            }
            .disabled(!store.editingAllowed)
            .navigationTitle(store.library.pending.isEmpty ? "Projects" : "Save to Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if store.library.pending.isEmpty {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .navigationDestination(item: $detail) { id in
                if let project = store.library.projects.first(where: { $0.id == id }) { projectDetail(project) }
            }
            .fileImporter(isPresented: $connecting, allowedContentTypes: [.folder]) { result in
                if case let .success(url) = result { store.connect(url) }
            }
        }
        .alert(editing == nil ? "New Project" : "Rename Project", isPresented: $naming) {
            TextField("Project name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { saveName() }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onChange(of: store.library.pending.first?.first?.group) { _, group in
            if group != nil { detail = nil }
        }
    }

    private func choice(_ title: String, active: Bool) -> some View {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            if active { Image(systemName: "checkmark").foregroundStyle(.tint) }
        }
    }

    private func rangeLabel(_ period: CreatorPeriod) -> String {
        period.start.formatted(date: .abbreviated, time: .omitted) + " – " +
            period.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted)
    }

    private var newButton: some View {
        Button { editing = nil; name = ""; naming = true } label: {
            Label("New Project", systemImage: "plus")
        }
    }

    private func saveName() {
        if let editing {
            store.edit { $0.rename(editing, to: name) }
        } else {
            let answering = !store.library.pending.isEmpty
            var created: UUID?
            store.edit {
                created = $0.create(name)
                if answering { $0.answer(created) }
                else { $0.configure(.selected, project: created) }
            }
            if !answering { detail = created }
        }
    }

    private func answer(_ id: UUID?) { store.edit { $0.answer(id) } }

    private func projectDetail(_ project: CreatorManifest) -> some View {
        List {
            if let message = store.message, !store.canShare(project.id) { Text(message).foregroundStyle(.orange) }
            if store.openFailure == project.id && store.canShare(project.id) {
                Text("Couldn't open the app. Try again or use Share Project File. Your captures are still in Photos.")
                    .foregroundStyle(.orange)
            }
            Section("Add New Captures") {
                Button {
                    store.edit { $0.configure(.selected, project: project.id) }
                    scheduling = nil
                } label: {
                    choice("Until I Switch", active: store.library.mode == .selected && store.library.selected == project.id)
                }
                Button {
                    let current = store.library.selected == project.id ? store.library.period : nil
                    first = current?.start ?? Date()
                    last = current?.end.addingTimeInterval(-1) ?? Calendar.current.date(byAdding: .day, value: 2, to: first) ?? first
                    scheduling = project.id
                } label: {
                    choice("Date Range", active: store.library.mode == .dates && store.library.selected == project.id)
                }
                if scheduling == project.id {
                    DatePicker("First Day", selection: $first, displayedComponents: .date)
                        .onChange(of: first) { _, value in if last < value { last = value } }
                    DatePicker("Last Day", selection: $last, in: Calendar.current.startOfDay(for: first)..., displayedComponents: .date)
                    Button("Use These Dates") {
                        guard let range = CreatorPeriod(first: first, last: last) else { return }
                        store.edit { $0.configure(.dates, project: project.id, period: range) }
                        scheduling = nil
                    }
                } else if store.library.selected == project.id, let period = store.library.period {
                    Text(rangeLabel(period)).foregroundStyle(.secondary)
                }
            }
            Section {
                Button("Rename Project") { editing = project.id; name = project.name; naming = true }
                ForEach(["Editor", "Filter", "Encoder"], id: \.self) { app in
                    if store.apps.contains(app) {
                        Button("Open in BOKKI " + app) { store.open(app, project: project.id) }
                            .disabled(!store.canShare(project.id))
                    }
                }
                ShareLink(item: store.file(project), subject: Text(project.name)) {
                    Label("Share Project File", systemImage: "square.and.arrow.up")
                }.disabled(!store.canShare(project.id))
            } footer: {
                Text("The file contains local photo and video references. Editor needs access to these items in Photos on this device.")
            }
            Section {
                ForEach(project.assets) { item in
                    HStack {
                        CreatorThumbnail(item: item)
                        Text(Date(timeIntervalSince1970: item.capturedAt), format: .dateTime.month().day().hour().minute().second())
                        Spacer()
                        Text(item.role.rawValue.capitalized).font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Remove Capture", role: .destructive) {
                            store.edit { $0.removeCapture(item.group, from: project.id) }
                        }
                    }
                }
            } header: { Text("Captures") } footer: {
                Text("Removing a capture removes its versions from this project only. Photos keeps the originals.")
            }
        }
        .navigationTitle(project.name)
        .onAppear { store.showProject(project.id) }
        .onDisappear { store.showProject(nil) }
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CreatorThumbnail: View {
    let item: CreatorAsset
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.12)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: item.kind == .video ? "video" : "photo")
            }
        }
        .frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 8))
        .accessibilityLabel(item.kind == .video ? "Video" : "Photo")
        .task(id: item.id) {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else { return }
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .fastFormat
            request = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 144, height: 144),
                contentMode: .aspectFill, options: options) { result, _ in
                    Task { @MainActor in image = result }
                }
        }
        .onDisappear {
            if let request { PHImageManager.default().cancelImageRequest(request) }
        }
    }
}
#endif
