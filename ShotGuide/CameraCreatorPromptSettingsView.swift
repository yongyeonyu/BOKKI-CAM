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
    let isRecording: Bool
    let onDone: () -> Void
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
                ToolbarItem(placement: .confirmationAction) {
                    Button(cameraUIString("camera.action.done")) { onDone() }
                }
            }
        }
    }

}
