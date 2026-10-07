import CameraOverlayKit
import CameraUI
import SwiftUI
import UIKit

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
    let opacity: Double
    let textColor: Color
    let backgroundColor: Color
    let recordingBackgroundColor: Color
    let isRecording: Bool
    let isPreparingRecording: Bool
    let presentation: CreatorPromptPresentation
    let dimming: Double
    @Binding var isEditing: Bool
    @Binding var editorFocused: Bool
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

    private func creatorContent() -> some View {
        ZStack(alignment: .topTrailing) {
            if isRecording {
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
            if presentation.permitsDimming {
                Color.black.opacity(presentation.dimmingOpacity(dimming))
                    .allowsHitTesting(false)
            }
            if isRecording || isPreparingRecording || (!isEditing && !editorFocused && !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                CreatorTeleprompterReader(
                    script: script.isEmpty ? cameraUIString("camera.creator.prompt") : script,
                    fontSize: fontSize, secondsPerCharacter: secondsPerCharacter, textColor: textColor,
                    isRecording: isRecording,
                    isPreparingRecording: isPreparingRecording,
                    onEdit: { isEditing = true; editorFocused = true }
                )
            } else {
                ZStack(alignment: .topLeading) {
                    if script.isEmpty {
                        Text(cameraUIString("camera.creator.prompt"))
                            .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                            .foregroundStyle(textColor.opacity(0.68))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 24)
                            .allowsHitTesting(false)
                    }
                    CreatorScriptTextView(
                        text: $script,
                        isFirstResponder: $editorFocused,
                        isEditing: $isEditing,
                        font: .systemFont(ofSize: fontSize, weight: .semibold),
                        accessibilityLabel: cameraUIString("camera.creator.script")
                    )
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        isEditing = true
                        editorFocused = true
                    })
                }
            }
            // KBDBTN1002: keyboard dismissal lives only in the UITextView accessory bar.
        }
        .clipShape(Rectangle())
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
