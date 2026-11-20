import CoreGraphics
import CoreImage
import Foundation

/// LIGHT2_1120 (request from BOKKI Filter, 6-1): dust, scratches and hairs of old film. Specks, long vertical
/// scratches and curled hairs are drawn by formula (no overlay images) from `seed`, so the same values draw the same
/// picture on every device; sizes are fractions of the short side. White marks are laid on like screen, black ones
/// darken, so an HDR picture keeps its highlights. Built on a copy no more than 1080 across. Photos only.
///
/// For video the frames are meant to take different seeds. `faces` (normalized to the picture, origin bottom left,
/// 0…1: what `CameraFaceRegionDetector.detect` returns and `CameraLUTFaceGuard` takes) keeps most marks off faces.
public struct CameraFilmDamage: Equatable, Sendable, Codable {
    /// Amount of dust specks, 0…1.
    public var dust: Double
    /// Amount of long vertical scratches, 0…1.
    public var scratches: Double
    /// Amount of curled hairs and threads, 0…1.
    public var hairs: Double
    /// 0 = white marks (a print), 1 = black marks (a negative); between, that share of the marks is black.
    public var dark: Double
    /// Where the marks fall. Any integer.
    public var seed: Int

    public static let ranges: [String: ClosedRange<Double>] = ["dust": 0...1, "scratches": 0...1, "hairs": 0...1, "dark": 0...1]
    public static let `default` = CameraFilmDamage(dust: 0.4, scratches: 0.2, hairs: 0.1, dark: 0.5, seed: 1)
    /// A mark centred on a face is kept with this chance.
    static let faceKeep = 0.2

    public init(dust: Double = 0.4, scratches: Double = 0.2, hairs: Double = 0.1, dark: Double = 0.5, seed: Int = 1) {
        self.dust = dust
        self.scratches = scratches
        self.hairs = hairs
        self.dark = dark
        self.seed = seed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        dust = try c.decodeIfPresent(Double.self, forKey: .dust) ?? d.dust
        scratches = try c.decodeIfPresent(Double.self, forKey: .scratches) ?? d.scratches
        hairs = try c.decodeIfPresent(Double.self, forKey: .hairs) ?? d.hairs
        dark = try c.decodeIfPresent(Double.self, forKey: .dark) ?? d.dark
        seed = try c.decodeIfPresent(Int.self, forKey: .seed) ?? d.seed
    }

    public var isPhotoOnly: Bool { true }

    public var normalized: CameraFilmDamage {
        let d = Self.default
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        return CameraFilmDamage(dust: hold(dust, "dust", d.dust), scratches: hold(scratches, "scratches", d.scratches),
                                hairs: hold(hairs, "hairs", d.hairs), dark: hold(dark, "dark", d.dark), seed: seed)
    }

    public var isEmpty: Bool {
        let v = normalized
        return v.dust <= 0.001 && v.scratches <= 0.001 && v.hairs <= 0.001
    }

    enum Kind: Equatable { case dust, scratch, hair }

    /// One mark, positions in 0…1 with the origin at the bottom left (Core Image), sizes in short-side fractions
    /// except `x`/`y`. `black` marks darken, the others brighten.
    struct Mark: Equatable {
        var kind: Kind
        var x: Double, y: Double
        var size: Double        // dust radius, scratch length, hair length
        var width: Double       // line width (short-side fraction)
        var angle: Double       // radians; scratch lean from vertical, hair start direction
        var curl: Double        // hair bend, radians over its length
        var alpha: Double
        var black: Bool
        var shape: UInt64       // seeds the outline of a speck
    }

    /// The marks for these values on a picture with this aspect (width / height); same input, same marks.
    func marks(aspect: Double, faces: [CGRect] = []) -> [Mark] {
        let value = normalized
        var random = CameraLightRandom(seed: value.seed)
        // The area in units of the short side squared, so a wide picture gets more marks and a small one not fewer per area.
        let area = max(aspect, 1 / aspect)
        var result: [Mark] = []
        func place(_ kind: Kind, size: Double, width: Double, angle: Double, curl: Double, alpha: Double) {
            let x = random.unit(), y = random.unit()
            let black = random.unit() < value.dark
            let shape = random.next()
            let onFace = faces.contains { $0.insetBy(dx: -$0.width * 0.1, dy: -$0.height * 0.1).contains(CGPoint(x: x, y: y)) }
            if onFace && random.unit() >= Self.faceKeep { return }
            result.append(Mark(kind: kind, x: x, y: y, size: size, width: width, angle: angle, curl: curl, alpha: alpha,
                               black: black, shape: shape))
        }
        for _ in 0..<Int((value.dust * 80 * area).rounded()) {
            let big = pow(random.unit(), 4)
            place(.dust, size: 0.0007 + 0.0035 * big + random.range(0, 0.0007), width: 0, angle: 0, curl: 0,
                  alpha: random.range(0.5, 0.95))
        }
        for _ in 0..<Int((value.scratches * 14 * area).rounded()) {
            place(.scratch, size: random.range(0.15, 0.9), width: random.range(0.0008, 0.0018),
                  angle: random.range(-0.03, 0.03), curl: 0, alpha: random.range(0.25, 0.65))
        }
        for _ in 0..<Int((value.hairs * 8 * area).rounded()) {
            place(.hair, size: random.range(0.03, 0.12), width: random.range(0.0009, 0.0021),
                  angle: random.range(0, 2 * .pi), curl: random.range(-2.4, 2.4), alpha: random.range(0.55, 0.9))
        }
        return result
    }

    // White marks are in the red channel of the layer, black ones in the green channel.
    private static let layKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiDamageLay(__sample s, __sample m) {
      float w = clamp(m.r, 0.0, 1.0);
      float b = clamp(m.g, 0.0, 1.0);
      vec3 lit = s.rgb + w * max(1.0 - s.rgb, 0.0);
      return vec4(lit * (1.0 - b), s.a);
    }
    """)

    private func draw(_ mark: Mark, in context: CGContext, frame: CGRect, short: Double) {
        let px = mark.x * Double(frame.width), py = mark.y * Double(frame.height)
        let color = mark.black ? CameraLightBitmap.color(0, 1, 0, mark.alpha) : CameraLightBitmap.color(1, 0, 0, mark.alpha)
        let minimumWidth = 1.2
        switch mark.kind {
        case .dust:
            var random = CameraLightRandom(seed: Int(truncatingIfNeeded: mark.shape))
            let radius = max(0.8, mark.size * short)
            let corners = 5 + Int(random.next() % 3)
            let path = CGMutablePath()
            for i in 0..<corners {
                let a = 2 * Double.pi * (Double(i) + random.range(-0.3, 0.3)) / Double(corners)
                let r = radius * random.range(0.6, 1.25)
                let p = CGPoint(x: px + cos(a) * r * 1.0, y: py + sin(a) * r * random.range(0.7, 1.2))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
            context.setFillColor(color)
            context.addPath(path)
            context.fillPath()
        case .scratch:
            let length = mark.size * Double(frame.height)
            context.setStrokeColor(color)
            context.setLineWidth(max(minimumWidth, mark.width * short))
            context.setLineCap(.round)
            context.move(to: CGPoint(x: px, y: py))
            context.addLine(to: CGPoint(x: px + sin(mark.angle) * length, y: py + cos(mark.angle) * length))
            context.strokePath()
        case .hair:
            let length = mark.size * short
            let end = CGPoint(x: px + cos(mark.angle) * length, y: py + sin(mark.angle) * length)
            let bend = mark.curl * length * 0.35
            let nx = -sin(mark.angle), ny = cos(mark.angle)
            context.setStrokeColor(color)
            context.setLineWidth(max(minimumWidth, mark.width * short))
            context.setLineCap(.round)
            context.move(to: CGPoint(x: px, y: py))
            context.addCurve(to: end,
                             control1: CGPoint(x: px + cos(mark.angle) * length * 0.3 + nx * bend, y: py + sin(mark.angle) * length * 0.3 + ny * bend),
                             control2: CGPoint(x: px + cos(mark.angle) * length * 0.7 - nx * bend, y: py + sin(mark.angle) * length * 0.7 - ny * bend))
            context.strokePath()
        }
    }

    /// The picture with dust, scratches and hairs. `faces` are optional (see the type). An unbounded canvas returns the picture.
    public func apply(to image: CIImage, canvas: CGRect, faces: [CGRect] = []) -> CIImage {
        guard !isEmpty, let layKernel = Self.layKernel, let work = CameraLightWorkspace(image, canvas: canvas) else { return image }
        let aspect = Double(work.frame.width / work.frame.height)
        let marks = marks(aspect: aspect, faces: faces.filter { $0.minX.isFinite && $0.minY.isFinite && $0.width.isFinite && $0.height.isFinite })
        guard !marks.isEmpty,
              let layer = CameraLightBitmap.layer(width: Int(work.frame.width), height: Int(work.frame.height), draw: { context in
                  for mark in marks { draw(mark, in: context, frame: work.frame, short: work.short) }
              }) else { return image }
        return layKernel.apply(extent: canvas, arguments: [image.cropped(to: canvas), work.toCanvas(layer)]) ?? image
    }
}
