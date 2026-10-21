import CameraOverlayKit
import CameraUI
import SwiftUI
import UniformTypeIdentifiers

struct CreatorTeleprompterSettingsView: View {
    @Binding var script: String
    @Binding var fontSize: Double
    @Binding var secondsPerCharacter: Double
    @Binding var opacity: Double
    @Binding var presentation: CreatorPromptPresentation
    @Binding var dimming: Double
    @Binding var textColor: String
    @Binding var backgroundColor: String
    @Binding var openFileRequest: Int
    let isRecording: Bool
    let onDone: () -> Void
    @State private var importingPrompt = false
    @State private var lastHandledOpenFileRequest = 0
    @State private var promptImportError: String?
    @State private var pendingImportedScript: String?
    @State private var pendingImportedFilename = ""
    @State private var scriptStatistics: TeleprompterScriptStatistics?
    @State private var statisticsDocument: StatisticsDocument?

    private struct StatisticsDocument: Sendable {
        let script: String
        let document: TeleprompterDocument
    }

    private struct StatisticsKey: Equatable {
        let script: String
        let secondsPerCharacter: Double
    }

    private var cadenceValue: String {
        String(format: cameraUIString("camera.creator.characterTime.value"),
               String(format: "%.3f", TeleprompterCadence(secondsPerCharacter: secondsPerCharacter).secondsPerCharacter))
    }

    private func storedColorBinding(
        for storage: Binding<String>,
        fallback: Color = .white
    ) -> Binding<Color> {
        Binding(
            get: { Color(storedHex: storage.wrappedValue, fallback: fallback) },
            set: { storage.wrappedValue = $0.storedHex }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(cameraUIString("camera.creator.display")) {
                    Picker(cameraUIString("camera.creator.presentation"), selection: $presentation) {
                        ForEach(CreatorPromptPresentation.allCases) { value in
                            Text(value.localizedTitle).tag(value)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("shotguide.creator.prompt.presentation.picker")
                    Text(cameraUIString(presentation.permitsDimming
                        ? "camera.creator.dimming.overlayHelp" : "camera.creator.dimming.independentHelp"))
                        .font(.caption).foregroundStyle(.secondary)
                    VStack {
                        LabeledContent(cameraUIString("camera.creator.dimming"), value: "\(Int(CreatorPromptPresentation.overlay.dimmingOpacity(dimming) * 100))%")
                        Slider(value: $dimming, in: 0...1, step: 0.05)
                            .accessibilityLabel(cameraUIString("camera.creator.dimming"))
                            .accessibilityIdentifier("shotguide.creator.prompt.dimming")
                    }
                    .disabled(!presentation.permitsDimming)
                    .opacity(presentation.permitsDimming ? 1 : 0.45)
                    LabeledContent(cameraUIString("camera.creator.fontSize"), value: "\(Int(fontSize))")
                    Slider(value: $fontSize, in: 20...60, step: 1)
                    LabeledContent(cameraUIString("camera.creator.characterTime"), value: cadenceValue)
                    Slider(value: $secondsPerCharacter,
                           in: TeleprompterCadence.minimumSecondsPerCharacter...TeleprompterCadence.maximumSecondsPerCharacter,
                           step: 0.01)
                        .accessibilityLabel(cameraUIString("camera.creator.characterTime"))
                        .accessibilityValue(cadenceValue)
                        .accessibilityIdentifier("shotguide.creator.characterTime")
                    Text(cameraUIString("camera.creator.characterTime.help"))
                        .font(.caption).foregroundStyle(.secondary)
                    LabeledContent(cameraUIString("camera.creator.characterRate"),
                                   value: String(format: cameraUIString("camera.creator.characterRate.value"),
                                                 String(format: "%.1f", 1 / TeleprompterCadence(secondsPerCharacter: secondsPerCharacter).secondsPerCharacter)))
                        .accessibilityIdentifier("shotguide.creator.characterRate")
                    if let statistics = scriptStatistics {
                        LabeledContent(cameraUIString("camera.creator.characterCount"), value: String(statistics.characterCount))
                            .accessibilityIdentifier("shotguide.creator.characterCount")
                        LabeledContent(cameraUIString("camera.creator.readingDuration"),
                                       value: String(format: cameraUIString("camera.creator.readingDuration.value"),
                                                     String(format: "%.1f", statistics.duration)))
                            .accessibilityIdentifier("shotguide.creator.readingDuration")
                    }
                    LabeledContent(cameraUIString("camera.creator.backgroundOpacity"), value: "\(Int(opacity * 100))%")
                    Slider(value: $opacity, in: 0.35...1, step: 0.05)
                        .disabled(!presentation.permitsDimming)
                        .accessibilityLabel(cameraUIString("camera.creator.backgroundOpacity"))
                        .accessibilityIdentifier("shotguide.creator.backgroundOpacity")
                    ColorPicker("Text Color", selection: storedColorBinding(for: $textColor), supportsOpacity: false)
                        .accessibilityIdentifier("shotguide.creator.textColor")
                ColorPicker(
                    "Background Color",
                    selection: storedColorBinding(for: $backgroundColor, fallback: .blue),
                    supportsOpacity: false
                )
                        .accessibilityIdentifier("shotguide.creator.backgroundColor")
                }
            }
            .disabled(isRecording)
            .task(id: StatisticsKey(script: script, secondsPerCharacter: secondsPerCharacter)) {
                let value = script
                let cadence = secondsPerCharacter
                let cached = statisticsDocument?.script == value ? statisticsDocument : nil
                let result = await Task.detached(priority: .userInitiated) {
                    let document = cached ?? StatisticsDocument(script: value, document: TeleprompterDocument(script: value))
                    return (document, TeleprompterScriptStatistics(document: document.document, secondsPerCharacter: cadence))
                }.value
                guard !Task.isCancelled else { return }
                statisticsDocument = result.0
                scriptStatistics = result.1
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(cameraUIString("camera.action.import")) {
                        importingPrompt = true
                    }
                    .accessibilityIdentifier("shotguide.creator.prompt.import")
                    .disabled(isRecording)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(cameraUIString("camera.action.done")) { onDone() }
                }
            }
        }
        .fileImporter(
            isPresented: $importingPrompt,
            allowedContentTypes: [
                .text,
                .plainText,
                UTType(filenameExtension: "md") ?? .text
            ],
            allowsMultipleSelection: false
        ) { result in
            importPrompt(result)
        }
        .alert(
            cameraUIString("camera.creator.prompt"),
            isPresented: Binding(
                get: { promptImportError != nil },
                set: { if !$0 { promptImportError = nil } }
            )
        ) {
            Button(cameraUIString("camera.alert.ok"), role: .cancel) { promptImportError = nil }
        } message: {
            Text(promptImportError ?? "")
        }
        .confirmationDialog(
            "Replace Script",
            isPresented: Binding(
                get: { pendingImportedScript != nil },
                set: { if !$0 { pendingImportedScript = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Replace", role: .destructive) {
                if let pendingImportedScript {
                    script = pendingImportedScript
                }
                self.pendingImportedScript = nil
            }
            Button("Cancel", role: .cancel) {
                pendingImportedScript = nil
            }
        } message: {
            Text("Replace the current script with \(pendingImportedFilename)?")
        }
        .onAppear {
            openRequestedFileIfNeeded()
        }
        .onChange(of: openFileRequest) { _, _ in
            openRequestedFileIfNeeded()
        }
    }

    private func importPrompt(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else {
            if case .failure(let error) = result {
                promptImportError = error.localizedDescription
            }
            return
        }

        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing { url.stopAccessingSecurityScopedResource() }
        }

        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            if let fileSize = values.fileSize, fileSize > 1_048_576 {
                throw PromptImportError.tooLarge
            }
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            guard data.count <= 1_048_576 else { throw PromptImportError.tooLarge }
            let text = Self.decodeText(data)
            guard let text else { throw PromptImportError.invalidEncoding }
            let importedScript = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            guard !script.isEmpty, script != importedScript else {
                script = importedScript
                return
            }
            pendingImportedScript = importedScript
            pendingImportedFilename = url.lastPathComponent
        } catch let error as PromptImportError {
            promptImportError = error.localizedDescription
        } catch {
            promptImportError = error.localizedDescription
        }
    }

    private func openRequestedFileIfNeeded() {
        guard openFileRequest != lastHandledOpenFileRequest else { return }
        lastHandledOpenFileRequest = openFileRequest
        guard !isRecording else { return }
        importingPrompt = true
    }

    private static func decodeText(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian)
        }
        // BOM-less data that is not UTF-8 is rejected rather than guessed as UTF-16,
        // which would silently turn CP949/Windows-1252 bytes into garbled text.
        guard let utf8 = String(data: data, encoding: .utf8) else { return nil }
        return utf8.hasPrefix("\u{FEFF}") ? String(utf8.dropFirst()) : utf8
    }

    private enum PromptImportError: LocalizedError {
        case tooLarge
        case invalidEncoding

        var errorDescription: String? {
            switch self {
            case .tooLarge: return "Choose a script file no larger than 1 MiB."
            case .invalidEncoding: return "Choose a UTF-8 or UTF-16 text file."
            }
        }
    }
}
