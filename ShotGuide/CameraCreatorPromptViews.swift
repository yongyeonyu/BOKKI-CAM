import CameraOverlayKit
import CameraUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct CreatorScriptTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFirstResponder: Bool
    @Binding var isEditing: Bool
    let font: UIFont
    let accessibilityLabel: String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textColor = .white
        view.tintColor = .white
        view.font = font
        view.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        view.accessibilityLabel = accessibilityLabel
        view.accessibilityIdentifier = "shotguide.creator.editor"
        view.inputAccessoryView = context.coordinator.makeInputAccessoryView(for: view)
        context.coordinator.textView = view
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        context.coordinator.parent = self
        if uiView.text != text {
            uiView.text = text
        }
        if uiView.font != font {
            uiView.font = font
        }
        if isFirstResponder && !uiView.isFirstResponder {
            DispatchQueue.main.async { [weak uiView] in
                guard let uiView, self.isFirstResponder else { return }
                uiView.becomeFirstResponder()
            }
        } else if !isFirstResponder && uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CreatorScriptTextView
        weak var textView: UITextView?

        init(_ parent: CreatorScriptTextView) {
            self.parent = parent
        }

        func makeInputAccessoryView(for textView: UITextView) -> UIView {
            let accessory = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 56))
            let dismiss = UIButton(type: .system)
            dismiss.setImage(UIImage(systemName: "keyboard.chevron.compact.down"), for: .normal)
            dismiss.tintColor = .white
            dismiss.backgroundColor = .secondaryLabel
            dismiss.layer.cornerRadius = 24
            dismiss.accessibilityLabel = "Hide Keyboard"
            dismiss.accessibilityIdentifier = "shotguide.creator.keyboardDismiss.accessory"
            dismiss.addTarget(self, action: #selector(dismissKeyboard), for: .touchUpInside)
            dismiss.translatesAutoresizingMaskIntoConstraints = false
            accessory.addSubview(dismiss)
            NSLayoutConstraint.activate([
                dismiss.widthAnchor.constraint(equalToConstant: 48),
                dismiss.heightAnchor.constraint(equalToConstant: 48),
                dismiss.trailingAnchor.constraint(equalTo: accessory.trailingAnchor, constant: -12),
                dismiss.centerYAnchor.constraint(equalTo: accessory.centerYAnchor)
            ])
            return accessory
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            parent.isEditing = true
            parent.isFirstResponder = true
        }

        @objc func dismissKeyboard() {
            parent.isEditing = false
            parent.isFirstResponder = false
            textView?.resignFirstResponder()
        }
    }
}

extension CreatorPromptPresentation {
    var localizedTitle: String {
        cameraUIString(self == .overlay
            ? "camera.creator.presentation.overlay" : "camera.creator.presentation.independent")
    }
}

struct CreatorTeleprompterOverlay: View {
    @Binding var script: String
    let fontSize: Double
    let secondsPerCharacter: Double
    let followsVoice: Bool
    let opacity: Double
    let textColor: Color
    let backgroundColor: Color
    let recordingBackgroundColor: Color
    let isRecording: Bool
    var isRecordingPaused = false
    let isPreparingRecording: Bool
    let presentation: CreatorPromptPresentation
    let dimming: Double
    @Binding var isEditing: Bool
    @Binding var editorFocused: Bool
    let onOpenSettings: () -> Void
    let onOpenFile: () -> Void
    var body: some View {
        creatorContent()
        .onChange(of: isRecording) { _, recording in
            if recording {
                editorFocused = false
                isEditing = false
            }
        }
        .onChange(of: isPreparingRecording) { _, preparing in
            if preparing { editorFocused = false; isEditing = false }
        }
        .onChange(of: editorFocused) { _, focused in
            isEditing = focused
        }
        .onChange(of: isEditing) { _, editing in
            if editing {
                DispatchQueue.main.async {
                    editorFocused = true
                }
            } else {
                editorFocused = false
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.creator.prompt.surface")
    }

    private var showsReader: Bool {
        isRecording || isPreparingRecording
            || (!isEditing && !editorFocused && !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    /// PRMEDT1028: while the script is edited the surface is the app's own editor, independent
    /// of the prompter's layout colors: a dark field with white system text.
    private var editorActive: Bool { !showsReader && (isEditing || editorFocused) }

    private func creatorContent() -> some View {
        ZStack(alignment: .topTrailing) {
            if editorActive {
                CreatorPromptEditorStyle.background
                    .allowsHitTesting(false)
            } else if isRecording {
                recordingBackgroundColor.opacity(presentation.tintOpacity(opacity, editorFocused: false))
                    .allowsHitTesting(false)
            } else {
                backgroundColor.opacity(presentation.tintOpacity(opacity, editorFocused: editorFocused))
                    .allowsHitTesting(false)
                Color.clear
                    .accessibilityElement()
                    .accessibilityIdentifier("shotguide.creator.editor.surface")
                    .accessibilityLabel("Prompter Editor")
                    .allowsHitTesting(false)
            }
            // CRTPOS1006: apply selected dimming only to the preview behind the
            // reader, leaving text/controls bright and independent panels undimmed.
            if presentation.permitsDimming && !editorActive {
                Color.black.opacity(presentation.dimmingOpacity(dimming))
                    .allowsHitTesting(false)
            }
            if showsReader {
                CreatorTeleprompterReader(
                    script: script.isEmpty ? cameraUIString("camera.creator.prompt") : script,
                    fontSize: fontSize, secondsPerCharacter: secondsPerCharacter, followsVoice: followsVoice, textColor: textColor,
                    isRecording: isRecording,
                    isRecordingPaused: isRecordingPaused,
                    isPreparingRecording: isPreparingRecording,
                    onEdit: { isEditing = true; editorFocused = true },
                    onOpenFile: onOpenFile,
                    onSettings: onOpenSettings
                )
            } else {
                ZStack(alignment: .topLeading) {
                    if script.isEmpty {
                        Text(cameraUIString("camera.creator.prompt"))
                            .font(editorActive ? CreatorPromptEditorStyle.font
                                  : .system(size: fontSize, weight: .semibold, design: .rounded))
                            .foregroundStyle((editorActive ? Color.white : textColor).opacity(0.5))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 24)
                            .allowsHitTesting(false)
                    }
                    CreatorScriptTextView(
                        text: $script,
                        isFirstResponder: $editorFocused,
                        isEditing: $isEditing,
                        font: editorActive ? CreatorPromptEditorStyle.uiFont : .systemFont(ofSize: fontSize, weight: .semibold),
                        accessibilityLabel: cameraUIString("camera.creator.script")
                    )
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        isEditing = true
                        editorFocused = true
                    })
                }
                // PRMMNU1028: an empty script has no reader, so its settings and pencil menu sit here.
                if !editorActive {
                    HStack(spacing: 4) {
                        Button(action: onOpenSettings) {
                            Image(systemName: "gearshape")
                                .font(.system(size: 19, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(textColor)
                        .accessibilityLabel(Text("Display Settings"))
                        .accessibilityIdentifier("shotguide.creator.reader.settings")
                        CreatorPromptEditMenu(textColor: textColor, disabled: false,
                            onEdit: { isEditing = true; editorFocused = true }, onOpenFile: onOpenFile)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
            // KBDBTN1002: keyboard dismissal lives only in the UITextView accessory bar.
        }
        .clipShape(Rectangle())
    }
}

/// PRMEDT1028: the script editor uses the app's dark input style (Claude Code's chat field:
/// near-black surface, white 17 pt system text), not the prompter's colors and size.
enum CreatorPromptEditorStyle {
    static let background = Color(red: 0x26 / 255, green: 0x26 / 255, blue: 0x24 / 255)
    static let uiFont = UIFont.systemFont(ofSize: 17, weight: .regular)
    static let font = Font.system(size: 17, weight: .regular)
}

/// PRMMNU1028: the pencil opens a menu with Edit Prompt and Open Text File.
struct CreatorPromptEditMenu: View {
    let textColor: Color
    let disabled: Bool
    let onEdit: () -> Void
    let onOpenFile: () -> Void

    var body: some View {
        Menu {
            Button(action: onEdit) { Label("Edit Prompt", systemImage: "pencil") }
                .accessibilityIdentifier("shotguide.creator.reader.edit")
            Button(action: onOpenFile) { Label("Open Text File", systemImage: "doc.text") }
                .accessibilityIdentifier("shotguide.creator.reader.openFile")
        } label: {
            Image(systemName: "pencil")
                .font(.system(size: 19, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(disabled ? Color(white: 0.6) : textColor)
        .disabled(disabled)
        .accessibilityLabel(Text("Edit Prompt"))
        .accessibilityIdentifier("shotguide.creator.reader.editMenu")
    }
}

struct CreatorSinglePreviewAccessibility: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            // Expose the clipped container rather than the native layer's canvas.
            content.contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(cameraUIString("camera.preview.accessibility"))
                .accessibilityIdentifier("shotguide.camera.single.preview")
        } else { content }
    }
}

struct CreatorPromptLayoutModifier: ViewModifier {
    let isEditing: Bool
    let available: CameraOverlayKit.NormalizedRect
    let geometry: CreatorPromptLayoutGeometry
    let rotationDegrees: Double

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let canvasWidth = max(proxy.size.width, 1)
            let canvasHeight = max(proxy.size.height, 1)
            let prompt = isEditing ? available : geometry.prompt
            let promptFrame = CGRect(
                x: CGFloat(prompt.x) * canvasWidth,
                y: CGFloat(prompt.y) * canvasHeight,
                width: CGFloat(prompt.width) * canvasWidth,
                height: CGFloat(prompt.height) * canvasHeight
            )
            let rotatesQuarterTurn = abs(rotationDegrees).truncatingRemainder(dividingBy: 180) == 90
            let contentSize = rotatesQuarterTurn
                ? CGSize(width: promptFrame.height, height: promptFrame.width)
                : promptFrame.size
            ZStack {
                content
                    .frame(width: max(1, contentSize.width), height: max(1, contentSize.height))
                    .contentShape(Rectangle())
                    .rotationEffect(.degrees(rotationDegrees))
                    .position(x: promptFrame.midX, y: promptFrame.midY)
            }
            .frame(width: canvasWidth, height: canvasHeight)
            .contentShape(Path(promptFrame))
        }
    }
}

extension Color {
    init(storedHex: String, fallback: Color = .white) {
        let value = storedHex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard (value.count == 6 || value.count == 8),
              let rgb = UInt64(value, radix: 16) else {
            self = fallback
            return
        }
        let red = Double((rgb >> (value.count == 8 ? 24 : 16)) & 0xFF) / 255
        let green = Double((rgb >> (value.count == 8 ? 16 : 8)) & 0xFF) / 255
        let blue = Double((rgb >> (value.count == 8 ? 8 : 0)) & 0xFF) / 255
        self.init(red: red, green: green, blue: blue)
    }

    var storedHex: String {
        var red = CGFloat.zero
        var green = CGFloat.zero
        var blue = CGFloat.zero
        guard UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: nil) else {
            return "#FFFFFF"
        }
        return String(
            format: "#%02X%02X%02X",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
    }
}

/// PRMMNU1028: opening a script file is its own action (the reader's pencil menu). It used to
/// live in the settings sheet behind a request counter: the sheet was recreated with its handled
/// count at 0, so opening Settings after Open File replayed the file picker, and Open File always
/// showed the settings sheet first.
struct CreatorPromptFileImporter: ViewModifier {
    @Binding var isPresented: Bool
    @Binding var script: String
    @State private var promptImportError: String?
    @State private var pendingImportedScript: String?
    @State private var pendingImportedFilename = ""

    func body(content: Content) -> some View {
            content.fileImporter(
                isPresented: $isPresented,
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
