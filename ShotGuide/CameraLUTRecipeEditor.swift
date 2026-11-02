import Foundation
import LUTKit
import SwiftUI

/// LUTRECIPE1102: what the device stored for the Custom look and imported looks. Bundled looks are not
/// stored here; `CameraLUTRecipe` refuses them.
enum CameraLUTRecipeStore {
    private static let key = "camera.lut.recipes.v1"
    private static let lock = NSLock()

    private static func stored() -> [String: CameraLUTRecipe] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let recipes = try? JSONDecoder().decode([String: CameraLUTRecipe].self, from: data) else { return [:] }
        return recipes
    }

    static func installSaved() {
        for (identifier, recipe) in lock.withLock({ stored() }) {
            CameraLUTRecipe.setUserRecipe(recipe, forIdentifier: identifier)
        }
    }

    /// Takes effect on the next rendered frame; nil returns the look to untouched.
    static func save(_ recipe: CameraLUTRecipe?, forIdentifier identifier: String) {
        guard CameraLUTRecipe.isUserEditable(identifier) else { return }
        CameraLUTRecipe.setUserRecipe(recipe, forIdentifier: identifier)
        lock.withLock {
            var recipes = stored()
            recipes[identifier] = recipe
            if let data = try? JSONEncoder().encode(recipes) { UserDefaults.standard.set(data, forKey: key) }
        }
    }
}

/// LUTRECIPE1102 (user: one look the user can tune, plus imported looks): overall sliders and one set of
/// sliders for each of the six colours, all feeding the look's recipe.
struct CameraLUTRecipeEditor: View {
    private struct Colour: Identifiable {
        let name: String, hue: Double, swatch: Color
        var id: String { name }
    }

    private static let colours = [
        Colour(name: "Red", hue: 29, swatch: .red), Colour(name: "Yellow", hue: 104, swatch: .yellow),
        Colour(name: "Green", hue: 142, swatch: .green), Colour(name: "Cyan", hue: 195, swatch: .cyan),
        Colour(name: "Blue", hue: 264, swatch: .blue), Colour(name: "Magenta", hue: 328, swatch: .pink)
    ]

    let item: CameraLUTItem
    let intensity: Double
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var recipe = CameraLUTRecipe()
    @State private var colour = "Red"
    @State private var revision = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    CameraLUTReferenceThumbnailView(item: item, intensity: intensity, revision: revision)
                        .frame(height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    slider("Saturation", \.baseChroma, 0...2, neutral: 1)
                    slider("Warmth", \.warmth, -0.04...0.04, neutral: 0)
                    slider("Tint", \.tint, -0.04...0.04, neutral: 0)
                    slider("Contrast", \.contrast, -0.4...0.4, neutral: 0)
                    slider("Shadows", \.shadows, -0.1...0.1, neutral: 0)
                    slider("Highlights", \.highlights, -0.1...0.1, neutral: 0)
                    slider("Skin Protection", \.skinProtection, 0...1, neutral: 0)
                    Divider()
                    HStack(spacing: 10) {
                        ForEach(Self.colours) { entry in
                            Button { colour = entry.name } label: {
                                Circle().fill(entry.swatch)
                                    .frame(width: 34, height: 34)
                                    .overlay { if colour == entry.name { Circle().stroke(.primary, lineWidth: 3) } }
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(entry.name)
                        }
                    }
                    bandSlider("\(colour) Hue", \.hueShift, -30...30, neutral: 0)
                    bandSlider("\(colour) Saturation", \.chroma, 0...2, neutral: recipe.baseChroma)
                    bandSlider("\(colour) Lightness", \.lightness, -0.15...0.15, neutral: 0)
                }
                .padding(18)
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") { update { $0 = CameraLUTRecipe() } }
                        .disabled(recipe.isIdentity)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { recipe = CameraLUTRecipe.recipe(forIdentifier: item.id) ?? CameraLUTRecipe() }
    }

    private func update(_ change: (inout CameraLUTRecipe) -> Void) {
        change(&recipe)
        CameraLUTRecipeStore.save(recipe.isIdentity ? nil : recipe, forIdentifier: item.id)
        revision += 1
        onChange()
    }

    private func row(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, neutral: Double) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(String(format: "%+.0f", (value.wrappedValue - neutral) / (range.upperBound - range.lowerBound) * 200))
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range).tint(.yellow)
        }
    }

    private func slider(_ title: String, _ path: WritableKeyPath<CameraLUTRecipe, Double>,
                        _ range: ClosedRange<Double>, neutral: Double) -> some View {
        row(title, Binding(get: { recipe[keyPath: path] }, set: { value in update { $0[keyPath: path] = value } }),
            range, neutral: neutral)
    }

    private func bandSlider(_ title: String, _ path: WritableKeyPath<CameraLUTRecipe.Band, Double>,
                            _ range: ClosedRange<Double>, neutral: Double) -> some View {
        let hue = Self.colours.first { $0.name == colour }?.hue ?? 0
        let plain = CameraLUTRecipe.Band(hue: hue, full: 12, fade: 34, chroma: recipe.baseChroma)
        return row(title, Binding(
            get: { (recipe.bands.first { $0.hue == hue } ?? plain)[keyPath: path] },
            set: { value in
                update { recipe in
                    var band = recipe.bands.first { $0.hue == hue } ?? plain
                    band[keyPath: path] = value
                    recipe.bands.removeAll { $0.hue == hue }
                    // A colour left at the overall settings costs nothing.
                    if band.hueShift != 0 || band.lightness != 0 || band.chroma != recipe.baseChroma {
                        recipe.bands.append(band)
                    }
                }
            }
        ), range, neutral: neutral)
    }
}
