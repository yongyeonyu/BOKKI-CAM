import SwiftUI
import UIKit

struct StyleControls: View {
    @Binding var style: GuideStyle
    @Binding var rotation: Angle

    var body: some View {
        VStack(spacing: 8) {
            ColorPicker("Color", selection: Binding(
                get: { style.color.swiftUIColor },
                set: { style.color = GuideColor(color: $0) }
            ))
            HStack {
                Text("Opacity")
                Slider(value: $style.opacity, in: 0...1)
                Text("\(Int(style.opacity * 100))%")
                    .monospacedDigit()
                    .frame(width: 38, alignment: .trailing)
            }
            HStack {
                Text("Stroke")
                Slider(value: $style.lineWidth, in: 0.001...0.03)
            }
            HStack {
                Text("Rotation")
                Slider(
                    value: Binding(
                        get: { rotation.degrees },
                        set: { rotation = .degrees($0) }
                    ),
                    in: -180...180
                )
            }
        }
        .font(.caption)
    }
}

struct AddLayerMenu: View {
    let add: (GuideEditorLayerKind) -> Void

    var body: some View {
        NavigationStack {
            List(GuideEditorLayerKind.allCases) { kind in
                Button {
                    add(kind)
                } label: {
                    Label(kind.title, systemImage: "plus.app")
                }
            }
            .navigationTitle("Add Guide")
        }
    }
}

struct GuidePickerView: View {
    let store: GuideStore
    @Binding var document: GuideDocument
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            List {
                let documents = (try? store.load()) ?? []
                if documents.isEmpty {
                    ContentUnavailableView("No Saved Guides", systemImage: "square.stack.3d.up")
                } else {
                    ForEach(documents) { guide in
                        Button(guide.name) {
                            document = guide
                            onDismiss()
                        }
                    }
                }
            }
            .navigationTitle("Guides")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", action: onDismiss)
                }
            }
        }
    }
}

extension GuideColor {
    init(color: Color) {
        let uiColor = UIColor(color)
        var red = CGFloat.zero
        var green = CGFloat.zero
        var blue = CGFloat.zero
        var alpha: CGFloat = 1
        uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}
