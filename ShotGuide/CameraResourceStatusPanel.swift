import CameraCore
import SwiftUI

struct CameraResourceStatusPanel: View {
    @State private var queueItems: [CaptureProcessingQueueItem] = []
    @State private var retrying: Set<String> = []
    @State private var retryError: String?
    @State private var pendingDelete: [CaptureProcessingQueueItem] = []
    let health: CameraResourceHealth
    let history: [CameraResourceHistorySample]
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("Current Status") {
                    LabeledContent("Status", value: health.statusTitle)
                    LabeledContent("Thermal State", value: health.thermalState)
                    LabeledContent("Memory", value: health.memoryPressure)
                    LabeledContent("Quality Level", value: health.tier)
                    LabeledContent("Dropped Frames", value: String(health.droppedFrameCount))
                    LabeledContent("writer back-pressure", value: String(health.writerBackPressureCount))
                    LabeledContent("Originals Awaiting Save", value: String(queueItems.filter { !$0.originalsSaved && !$0.completed }.count))
                    LabeledContent("Processing", value: String(queueItems.filter(\.isProcessing).count))
                    LabeledContent("Failed / Waiting", value: String(queueItems.filter { !$0.isProcessing }.count))
                }

                Section {
                    if queueItems.isEmpty { Text("No pending captures") }
                    ForEach(queueItems) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(LocalizedStringKey(item.kind)).font(.headline)
                                Spacer()
                                Text(item.capturedAt, format: .dateTime.month().day().hour().minute().second())
                            }
                            Text(processingQueueString(item.stage == "Unsupported Version" ? "camera.processing.originalUnknown"
                                : item.originalsSaved ? "Original saved"
                                : item.storagePolicy == .processedOnly || !item.savesToPhotos
                                    ? "camera.processing.originalLocal" : "Original not yet saved"))
                            Text(localizedProcessingStage(item.stage)).font(.subheadline)
                            Text("#\((queueItems.firstIndex { $0.id == item.id } ?? 0) + 1)")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .accessibilityIdentifier("shotguide.processing.position." + item.id)
                            if item.isProcessing, let progressFraction = item.progressFraction {
                                HStack(spacing: 8) {
                                    ProgressView(value: min(1, max(0, progressFraction)))
                                        .tint(.yellow)
                                    let percent = Int((min(1, max(0, progressFraction)) * 100).rounded())
                                    Text("\(percent)%")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel(processingQueueString("camera.processing.progress"))
                                        .accessibilityValue("\(percent)%")
                                }
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier("shotguide.processing.progress." + item.id)
                            } else if item.isProcessing {
                                ProgressView()
                                    .tint(.yellow)
                                    .accessibilityLabel(processingQueueString("camera.processing.progress"))
                            }
                            if let detail = item.processingDetail {
                                Text(localizedProcessingDetail(detail))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .accessibilityIdentifier("shotguide.processing.detail." + item.id)
                            }
                            jobDetails(item)
                            if let reason = item.reason {
                                Text(reason).font(.caption).foregroundStyle(.secondary)
                                    .accessibilityIdentifier("shotguide.processing.reason." + item.id)
                            }
                            HStack(spacing: 8) {
                                Button {
                                    retry(item)
                                } label: {
                                    Label(processingQueueString(item.canRetry ? "camera.processing.retry" : "camera.processing.start"),
                                          systemImage: item.canRetry ? "arrow.clockwise" : "play.fill")
                                        .labelStyle(.titleOnly)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                                }
                                .buttonStyle(.bordered).tint(.yellow)
                                .disabled(!item.canStart || retrying.contains(item.id))
                                .accessibilityIdentifier((item.canRetry ? "shotguide.processing.retry." : "shotguide.processing.start.") + item.id)
                                Button(role: .destructive) { pendingDelete = [item] } label: {
                                    Label("Delete", systemImage: "trash")
                                        .labelStyle(.titleOnly)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                                }
                                .buttonStyle(.bordered).tint(.red)
                                .disabled(!item.canDelete || retrying.contains(item.id))
                                .accessibilityIdentifier("shotguide.processing.delete." + item.id)
                                Spacer(minLength: 0)
                                moveButton(item, direction: -1)
                                moveButton(item, direction: 1)
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("shotguide.processing.job." + item.id)
                        .moveDisabled(!item.canDelete || retrying.contains(item.id))
                    }
                    .onMove(perform: moveItems)
                    if !queueItems.isEmpty {
                        Button("Delete All", role: .destructive) { pendingDelete = queueItems }
                            .accessibilityIdentifier("shotguide.processing.deleteAll")
                            .disabled(!queueItems.contains(where: \.canDelete))
                    }
                    if let retryError {
                        Text(retryError).foregroundStyle(.red)
                            .accessibilityIdentifier("shotguide.processing.error")
                    }
                } header: {
                    Text("Processing Queue")
                        .accessibilityIdentifier("shotguide.processing.queue")
                } footer: {
                    Text("camera.processing.orderHint")
                }
                .confirmationDialog(
                    pendingDelete.count > 1 ? "Delete \(pendingDelete.count) items?" : "Delete this item?",
                    isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
                    titleVisibility: .visible
                ) {
                    Button("Delete", role: .destructive) { delete(pendingDelete) }
                    Button("Cancel", role: .cancel) { pendingDelete = [] }
                } message: {
                    Text(processingQueueString(pendingDelete.contains { !$0.originalsSaved }
                         ? "camera.processing.deleteUnsavedMessage"
                         : "camera.processing.deleteSavedMessage"))
                }

                Section("Last 5 Minutes") {
                    CameraResourceHistoryGraph(samples: history)
                        .frame(height: 110)
                        .accessibilityLabel("Device Status Over the Last 5 Minutes")
                        .accessibilityValue(
                            history.isEmpty ? "Waiting for Samples" : "\(history.count) status samples"
                        )
                }
            }
            .accessibilityIdentifier("shotguide.resource.status.list")
            .task {
                while !Task.isCancelled {
                    await refreshQueue()
                    do { try await Task.sleep(for: .seconds(1)) } catch { break }
                }
            }
            .navigationTitle("Device Status")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton().accessibilityIdentifier("shotguide.processing.reorder")
                        .disabled(!queueItems.contains(where: \.canDelete))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", action: onDismiss)
                        .accessibilityIdentifier("shotguide.resource.status.close")
                }
            }
        }
    }
    private func refreshQueue() async {
        queueItems = await CaptureProcessingQueue.shared.snapshot()
    }

    private func jobDetails(_ item: CaptureProcessingQueueItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if item.stage == "Unsupported Version" {
                Text(processingQueueString("camera.processing.metadataUnavailable"))
            } else {
            Text(String(format: processingQueueString("camera.processing.sources"), item.sourceCount)
                 + (item.outputFormat.map { " · " + $0 } ?? ""))
            ForEach(item.operations) { operation in
                Text(processingQueueString(operation.kind.localizationKey)
                     + (operation.value.map { " · " + $0 } ?? ""))
            }
            Text(processingQueueString(!item.savesToPhotos ? "camera.processing.saveLocal"
                                       : item.storagePolicy == .originalAndProcessed ? "camera.processing.saveBoth"
                                       : "camera.processing.saveProcessed"))
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shotguide.processing.description." + item.id)
    }

    private func moveButton(_ item: CaptureProcessingQueueItem, direction: Int) -> some View {
        Button {
            let pending = queueItems.filter { $0.canDelete && !retrying.contains($0.id) }.map(\.id)
            guard let index = pending.firstIndex(of: item.id), pending.indices.contains(index + direction),
                  let target = queueItems.firstIndex(where: { $0.id == pending[index + direction] }),
                  let source = queueItems.firstIndex(where: { $0.id == item.id }) else { return }
            var ids = queueItems.map(\.id)
            ids.swapAt(source, target)
            saveOrder(ids)
        } label: {
            Image(systemName: direction < 0 ? "arrow.up" : "arrow.down")
                .frame(width: 32, height: 36)
        }
        .buttonStyle(.borderless).tint(.yellow)
        .accessibilityLabel(processingQueueString(direction < 0 ? "camera.processing.moveUp" : "camera.processing.moveDown"))
        .accessibilityIdentifier((direction < 0 ? "shotguide.processing.up." : "shotguide.processing.down.") + item.id)
        .disabled(!canMove(item, direction: direction))
    }

    private func canMove(_ item: CaptureProcessingQueueItem, direction: Int) -> Bool {
        let pending = queueItems.filter { $0.canDelete && !retrying.contains($0.id) }.map(\.id)
        guard let index = pending.firstIndex(of: item.id) else { return false }
        return pending.indices.contains(index + direction)
    }

    private func moveItems(from offsets: IndexSet, to destination: Int) {
        var ids = queueItems.map(\.id)
        ids.move(fromOffsets: offsets, toOffset: destination)
        saveOrder(ids)
    }

    private func saveOrder(_ ids: [String]) {
        Task {
            do { try await CaptureProcessingQueue.shared.reorder(ids); retryError = nil }
            catch { retryError = error.localizedDescription }
            await refreshQueue()
        }
    }

    private func localizedProcessingStage(_ stage: String) -> String {
        let key: String
        switch stage {
        case "Queued": key = "camera.processing.stage.queued"
        case "Waiting": key = "camera.processing.stage.waiting"
        case "Waiting for Current Job": key = "camera.processing.stage.waitingForJob"
        case "Waiting for Background Processing": key = "camera.processing.stage.waitingForBackground"
        case "Failed": key = "camera.processing.stage.failed"
        case "Saving Original": key = "camera.processing.stage.savingOriginal"
        case "Preparing Map": key = "camera.processing.stage.preparingMap"
        case "Preparing": key = "camera.processing.stage.preparing"
        case "Saving Processed Video": key = "camera.processing.stage.savingProcessedVideo"
        case "Composing": key = "camera.processing.stage.composing"
        case "Noise Reduction": key = "camera.processing.stage.noiseReduction"
        case "Color Grading": key = "camera.processing.stage.colorGrading"
        case "Retiming": key = "camera.processing.stage.retiming"
        case "Processing Photo": key = "camera.processing.stage.processingPhoto"
        case "Unsupported Version": key = "camera.processing.stage.unsupportedVersion"
        default:
            if stage.hasPrefix("Retrying") {
                let suffix = stage.dropFirst("Retrying".count)
                return processingQueueString("camera.processing.stage.retrying") + String(suffix)
            }
            return stage
        }
        return processingQueueString(key)
    }

    private func localizedProcessingDetail(_ detail: String) -> String {
        switch detail {
        case "PIP composition": processingQueueString("camera.processing.detail.pip")
        case "PIP + HUD composition": processingQueueString("camera.processing.detail.pipHUD")
        default: detail
        }
    }

    private func processingQueueString(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }

    private func retry(_ item: CaptureProcessingQueueItem) {
        guard retrying.insert(item.id).inserted else { return }
        retryError = nil
        Task {
            defer { retrying.remove(item.id) }
            do {
                try await CaptureProcessingQueue.shared.start(item.id)
            } catch { retryError = error.localizedDescription }
            await refreshQueue()
        }
    }

    private func delete(_ items: [CaptureProcessingQueueItem]) {
        pendingDelete = []
        Task {
            var rejected = false
            for item in items {
                if !(await CaptureProcessingQueue.shared.delete(item.id)) { rejected = true }
            }
            retryError = rejected ? processingQueueString("camera.processing.deleteProtected") : nil
            await refreshQueue()
        }
    }

}

private struct CameraResourceHistoryGraph: View {
    let samples: [CameraResourceHistorySample]

    var body: some View {
        GeometryReader { proxy in
            let points = samples.enumerated().map { index, sample in
                CGPoint(
                    x: samples.count <= 1
                        ? proxy.size.width / 2
                        : proxy.size.width * CGFloat(index) / CGFloat(samples.count - 1),
                    y: proxy.size.height * (1 - CGFloat(levelValue(sample.health.level)) / 4)
                )
            }
            ZStack {
                VStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { index in
                        Rectangle()
                            .fill(.secondary.opacity(0.18))
                            .frame(height: 1)
                        if index < 4 { Spacer() }
                    }
                }
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for point in points.dropFirst() { path.addLine(to: point) }
                }
                .stroke(.yellow, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
        }
    }

    private func levelValue(_ level: CameraResourceHealthLevel) -> Int {
        switch level {
        case .stable: 0
        case .attention: 1
        case .highLoad: 2
        case .limiting: 3
        case .critical: 4
        }
    }
}
