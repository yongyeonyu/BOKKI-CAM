import CameraLUTCore
import CoreImage
import Foundation

/// LUTSOKCHO1130: how a two-table look divides the picture.
public enum CameraLUTDivision {
    /// The engine divides the picture itself, by focus and darkness (`CameraLUTSplit.mask`).
    case automatic
    /// The caller's own division (a subject it found): white takes the look's table, black the background's.
    case mask(CIImage)
    /// The look's own table everywhere.
    case off
}

/// LUTSOKCHO1130 (user: a look whose background keeps its colour when a dark, backlit subject is lifted): a look with
/// two colour tables. One table moves a colour the same way wherever it is, so a table that lifts a dark person also
/// flattens a bright room behind them. Here the picture is divided once, the subject takes the look's own table and
/// everything else takes a second one, and the two are joined by a soft edge.
///
/// The division needs the whole picture, so it is part of the finish: the live grade's lattice bakes the look's own
/// table alone, and the looks are photos only (`CameraLUTPresets.isPhotoOnly`).
public enum CameraLUTSplit {
    /// The bundled looks with a second table, and the file that holds it. The file is not a look of its own.
    static let backFiles: [String: String] = ["shotguide-sokcho_backlight": "sokcho_backlight_back"]

    /// The bundled looks with a second table, whether or not the tables have been read yet.
    public static var bundledIdentifiers: Set<String> { Set(backFiles.keys) }

    /// The long edge the picture is divided at. The division is scaled up to the picture afterwards.
    public static let workSide: CGFloat = 960
    /// The reach of "surroundings", as a share of the working picture's short side.
    public static let surroundSigmaFraction = 0.04
    /// The soft edge between the two parts, as a share of the picture's short side.
    public static let feather = 0.0025

    private static let lock = NSLock()
    nonisolated(unsafe) private static var backs: [String: (cube: CubeLUT, version: Int)] = [:]
    nonisolated(unsafe) private static var nextVersion = 0
    /// The folder each bundled second table was read from: a folder without the file clears only a table it gave.
    nonisolated(unsafe) private static var sources: [String: URL] = [:]

    /// The second table of a look, or nil for an ordinary look.
    public static func back(forIdentifier identifier: String) -> CubeLUT? { entry(forIdentifier: identifier)?.cube }

    /// The second table and a number that changes whenever it is replaced: a renderer keeps the prepared table by it, so
    /// a frame does not fingerprint the whole table again.
    static func entry(forIdentifier identifier: String) -> (cube: CubeLUT, version: Int)? {
        let base = CameraLUTRecipe.baseIdentifier(identifier)
        return lock.withLock { backs[base] }
    }

    /// Whether the look has two tables.
    public static func isSplit(_ identifier: String) -> Bool { back(forIdentifier: identifier) != nil }

    /// Installs (or, with nil, removes) a look's second table. `CameraLUTPresets.load` installs the bundled ones.
    public static func setBack(_ cube: CubeLUT?, forIdentifier identifier: String) {
        guard cube == nil || cube?.descriptor.dimension == .threeD else { return }
        lock.withLock {
            nextVersion += 1
            backs[identifier] = cube.map { ($0, nextVersion) }
        }
    }

    /// Reads the bundled second tables from the folder the looks are in. A missing or unreadable file leaves its look
    /// an ordinary one, and is returned by name.
    @discardableResult
    static func loadBacks(from directory: URL) -> [String] {
        var missing: [String] = []
        for (identifier, file) in backFiles.sorted(by: { $0.key < $1.key }) {
            let text = directory.appendingPathComponent(file).appendingPathExtension("cube")
            let packed = text.deletingPathExtension().appendingPathExtension(CubeLUTBinary.fileExtension)
            var cube: CubeLUT?
            if let data = try? Data(contentsOf: packed, options: .mappedIfSafe) {
                cube = try? CubeLUTBinary.decode(data, identifier: identifier + "#back", name: file, source: .builtIn)
            } else if let string = try? String(contentsOf: text, encoding: .utf8) {
                cube = try? CubeLUTParser().parse(string, identifier: identifier + "#back", name: file, source: .builtIn)
            }
            let folder = directory.standardizedFileURL
            if let cube {
                setBack(cube, forIdentifier: identifier)
                lock.withLock { sources[identifier] = folder }
            } else {
                missing.append(file)
                // Another folder (a test's, a partial copy) does not take away the table the app read from its own.
                if lock.withLock({ sources[identifier] == folder }) {
                    setBack(nil, forIdentifier: identifier)
                    lock.withLock { sources[identifier] = nil }
                }
            }
        }
        return missing
    }

    // MARK: Dividing the picture

    private static let detailKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiSplitDetail(__sample y, __sample fine) {
      float d = min(abs(y.r - fine.r) * 8.0, 1.0);
      return vec4(d, d, d, 1.0);
    }
    """)

    private static let maskKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiSplitMask(__sample spread, __sample dark) {
      float focus = smoothstep(0.06, 0.15, spread.r / (dark.r + 0.05));
      float shade = 1.0 - smoothstep(0.15, 0.40, dark.r);
      float m = max(focus, shade);
      return vec4(m, m, m, 1.0);
    }
    """)

    /// Where the look's own table goes (white) and where the background's (black), from the picture's brightness alone:
    /// a pixel belongs to the subject where its surroundings are in focus (fine detail, relative to how bright they
    /// are) or dark. `image` is the picture before the look; the answer covers `canvas`. nil when it cannot be drawn.
    public static func mask(for image: CIImage, canvas: CGRect) -> CIImage? {
        guard let detailKernel, let maskKernel, !canvas.isInfinite, !canvas.isNull, canvas.width >= 1, canvas.height >= 1 else { return nil }
        let k = min(1, workSide / max(canvas.width, canvas.height))
        let bounds = CGRect(x: 0, y: 0, width: max(1, (canvas.width * k).rounded(.down)), height: max(1, (canvas.height * k).rounded(.down)))
        // Brightness as the eye reads it (sRGB-encoded Rec. 709 luma), in every channel.
        let weights = CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        // Lanczos, not a plain affine shrink: a 12–48 MP picture's sensor noise would otherwise alias into the small
        // picture as fine detail, and a noisy background would read as in focus.
        let placed = image.cropped(to: canvas)
            .transformed(by: CGAffineTransform(translationX: -canvas.minX, y: -canvas.minY))
        let shrunk = k < 1
            ? placed.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: k, kCIInputAspectRatioKey: 1.0
            ])
            : placed
        let luma = shrunk
            .cropped(to: bounds)
            .applyingFilter("CIColorClamp")
            .applyingFilter("CILinearToSRGBToneCurve")
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": weights, "inputGVector": weights, "inputBVector": weights,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
            ])
            .cropped(to: bounds)
        let wide = surroundSigmaFraction * Double(min(bounds.width, bounds.height))
        func blurred(_ picture: CIImage, _ sigma: Double) -> CIImage {
            guard sigma > 0.3 else { return picture }
            return picture.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: bounds)
        }
        let dark = blurred(luma, wide)
        guard let detail = detailKernel.apply(extent: bounds, arguments: [luma, blurred(luma, 1.15)]),
              let small = maskKernel.apply(extent: bounds, arguments: [blurred(detail, wide), dark]) else { return nil }
        return small.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: canvas.width / bounds.width, y: canvas.height / bounds.height))
            .transformed(by: CGAffineTransform(translationX: canvas.minX, y: canvas.minY))
            .cropped(to: canvas)
    }

    /// A caller's division laid over `canvas`: scaled when it was made at another size.
    static func fitted(_ mask: CIImage, to canvas: CGRect) -> CIImage? {
        let extent = mask.extent
        guard !canvas.isInfinite, canvas.width >= 1, canvas.height >= 1 else { return nil }
        if extent.isInfinite || extent == canvas { return mask.cropped(to: canvas) }
        guard extent.width >= 1, extent.height >= 1 else { return nil }
        return mask.clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: canvas.width / extent.width, y: canvas.height / extent.height))
            .transformed(by: CGAffineTransform(translationX: canvas.minX, y: canvas.minY))
            .cropped(to: canvas)
    }

    // MARK: Joining the two tables

    /// `front` where the mask is white, `back` where it is black, over `canvas`, with a soft edge.
    public static func blend(front: CIImage, back: CIImage, mask: CIImage, canvas: CGRect) -> CIImage {
        guard !canvas.isInfinite, canvas.width > 0, canvas.height > 0 else { return front }
        var matte = mask.cropped(to: canvas)
        let sigma = feather * Double(min(canvas.width, canvas.height))
        if sigma > 0.5 { matte = matte.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: canvas) }
        return front.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: back, kCIInputMaskImageKey: matte
        ]).cropped(to: canvas)
    }
}
