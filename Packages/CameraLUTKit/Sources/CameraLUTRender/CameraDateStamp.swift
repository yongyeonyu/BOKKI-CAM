import CoreGraphics
import CoreImage
import Foundation

/// Which numbers `CameraDateStamp` writes and in what order.
public enum CameraDateStampFormat: String, Equatable, Sendable, Codable, CaseIterable {
    /// 261120
    case yyMMdd
    /// '26 11 20
    case apostropheYearFirst
    /// 11 20 '26
    case apostropheYearLast
}

public enum CameraDateStampCorner: String, Equatable, Sendable, Codable, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
}

/// Colour of the LED digits.
public enum CameraDateStampColour: String, Equatable, Sendable, Codable, CaseIterable {
    case orange, red, yellow
}

/// LIGHT2_1120 (request from BOKKI Filter, 6-2): the date printed in a corner like a film camera's data back. The
/// digits are seven-segment shapes drawn with Core Graphics (no font file, no licence), with a soft LED glow. The
/// engine never reads a date: the app passes one (`apply(to:canvas:date:)`). Photos only (`isPhotoOnly`).
///
/// Only pixels inside the text box (plus the glow, at most half a glyph) change, and that box lies inside the chosen
/// corner. The app can place the free-version watermark away from it with `bounds(canvas:date:)` or `marginFraction`.
public struct CameraDateStamp: Equatable, Sendable, Codable {
    public var format: CameraDateStampFormat
    public var corner: CameraDateStampCorner
    /// Digit height, a fraction of the short side.
    public var size: Double
    public var colour: CameraDateStampColour
    /// Glow round the digits, 0…1.
    public var glow: Double

    public static let ranges: [String: ClosedRange<Double>] = ["size": 0.015...0.06, "glow": 0...1]
    public static let `default` = CameraDateStamp(format: .apostropheYearFirst, corner: .bottomRight, size: 0.03,
                                                  colour: .orange, glow: 0.5)
    /// Distance from the picture's edges to the text box, a fraction of the short side. The glow stays inside it.
    public static let marginFraction = 0.04

    public init(format: CameraDateStampFormat = .apostropheYearFirst, corner: CameraDateStampCorner = .bottomRight,
                size: Double = 0.03, colour: CameraDateStampColour = .orange, glow: Double = 0.5) {
        self.format = format
        self.corner = corner
        self.size = size
        self.colour = colour
        self.glow = glow
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        format = (try? c.decodeIfPresent(CameraDateStampFormat.self, forKey: .format)).flatMap { $0 } ?? d.format
        corner = (try? c.decodeIfPresent(CameraDateStampCorner.self, forKey: .corner)).flatMap { $0 } ?? d.corner
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? d.size
        colour = (try? c.decodeIfPresent(CameraDateStampColour.self, forKey: .colour)).flatMap { $0 } ?? d.colour
        glow = try c.decodeIfPresent(Double.self, forKey: .glow) ?? d.glow
    }

    public var isPhotoOnly: Bool { true }

    public var normalized: CameraDateStamp {
        let d = Self.default
        return CameraDateStamp(format: format, corner: corner,
                               size: CameraLightHold.clamp(size, Self.ranges["size"]!, fallback: d.size), colour: colour,
                               glow: CameraLightHold.clamp(glow, Self.ranges["glow"]!, fallback: d.glow))
    }

    /// A stamp always draws once the app passes a date, so it is never empty; the app leaves it out when it is off.
    public var isEmpty: Bool { false }

    /// The text of `date`, e.g. "'26 11 20", in `timeZone` (the photo's own zone when the app knows it).
    public func text(for date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        func two(_ v: Int?) -> String { String(format: "%02d", ((v ?? 0) % 100 + 100) % 100) }
        let yy = two(parts.year), mm = two(parts.month), dd = two(parts.day)
        switch normalized.format {
        case .yyMMdd: return yy + mm + dd
        case .apostropheYearFirst: return "'" + yy + " " + mm + " " + dd
        case .apostropheYearLast: return mm + " " + dd + " '" + yy
        }
    }

    // Glyph box, in units of the digit height.
    private static let glyphWidth = 0.56, thickness = 0.13, gap = 0.26, spaceWidth = 0.5, apostropheWidth = 0.22, slant = 0.12

    private func advance(of character: Character) -> Double {
        switch character {
        case " ": Self.spaceWidth
        case "'": Self.apostropheWidth + Self.gap
        default: Self.glyphWidth + Self.gap
        }
    }

    /// The text box on the canvas (Core Image coordinates, origin bottom left) for the text of `date`.
    public func bounds(canvas: CGRect, date: Date, timeZone: TimeZone = .current) -> CGRect {
        let value = normalized
        let short = Double(min(canvas.width, canvas.height))
        let height = value.size * short
        let characters = Array(value.text(for: date, timeZone: timeZone))
        let width = (characters.reduce(0) { $0 + value.advance(of: $1) } - Self.gap) * height + Self.slant * height
        let margin = Self.marginFraction * short
        let x = value.corner == .topLeft || value.corner == .bottomLeft ? canvas.minX + margin : canvas.maxX - margin - width
        let y = value.corner == .bottomLeft || value.corner == .bottomRight ? canvas.minY + margin : canvas.maxY - margin - height
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Segments lit for each digit: top, upper right, lower right, bottom, lower left, upper left, middle.
    private static let segments: [Character: [Bool]] = [
        "0": [true, true, true, true, true, true, false], "1": [false, true, true, false, false, false, false],
        "2": [true, true, false, true, true, false, true], "3": [true, true, true, true, false, false, true],
        "4": [false, true, true, false, false, true, true], "5": [true, false, true, true, false, true, true],
        "6": [true, false, true, true, true, true, true], "7": [true, true, true, false, false, false, false],
        "8": [true, true, true, true, true, true, true], "9": [true, true, true, true, false, true, true]
    ]

    /// One bar of a digit as a six-cornered shape from `a` to `b` (its ends cut at 45 degrees).
    private static func bar(from a: CGPoint, to b: CGPoint, thickness t: Double) -> CGPath {
        let path = CGMutablePath()
        let dx = b.x - a.x, dy = b.y - a.y
        let length = hypot(dx, dy)
        guard length > 0 else { return path }
        let ux = dx / length, uy = dy / length, nx = -uy * t / 2, ny = ux * t / 2
        let ax = a.x + ux * t / 2, ay = a.y + uy * t / 2, bx = b.x - ux * t / 2, by = b.y - uy * t / 2
        path.move(to: a)
        path.addLine(to: CGPoint(x: ax + nx, y: ay + ny))
        path.addLine(to: CGPoint(x: bx + nx, y: by + ny))
        path.addLine(to: b)
        path.addLine(to: CGPoint(x: bx - nx, y: by - ny))
        path.addLine(to: CGPoint(x: ax - nx, y: ay - ny))
        path.closeSubpath()
        return path
    }

    /// The whole text as one path, lower left corner of the first digit at the origin, `height` tall, slightly slanted.
    func path(for text: String, height: Double) -> CGPath {
        let path = CGMutablePath()
        let t = Self.thickness * height, w = Self.glyphWidth * height, inset = t * 0.12
        var x = 0.0
        for character in text {
            if character == "'" {
                path.addPath(Self.bar(from: CGPoint(x: x + Self.apostropheWidth * height * 0.7, y: height - inset),
                                      to: CGPoint(x: x + Self.apostropheWidth * height * 0.3, y: height * 0.74), thickness: t * 0.9))
            } else if let lit = Self.segments[character] {
                let left = x + t / 2, right = x + w - t / 2, mid = height / 2
                let low = t / 2, high = height - t / 2
                let bars: [(CGPoint, CGPoint)] = [
                    (CGPoint(x: left + inset, y: high), CGPoint(x: right - inset, y: high)),
                    (CGPoint(x: right, y: high - inset), CGPoint(x: right, y: mid + inset)),
                    (CGPoint(x: right, y: mid - inset), CGPoint(x: right, y: low + inset)),
                    (CGPoint(x: left + inset, y: low), CGPoint(x: right - inset, y: low)),
                    (CGPoint(x: left, y: mid - inset), CGPoint(x: left, y: low + inset)),
                    (CGPoint(x: left, y: high - inset), CGPoint(x: left, y: mid + inset)),
                    (CGPoint(x: left + inset, y: mid), CGPoint(x: right - inset, y: mid))
                ]
                for (index, on) in lit.enumerated() where on {
                    path.addPath(Self.bar(from: bars[index].0, to: bars[index].1, thickness: t))
                }
            }
            x += advance(of: character) * height
        }
        // Leaning like a data back's italic digits.
        var lean = CGAffineTransform(a: 1, b: 0, c: Self.slant, d: 1, tx: 0, ty: 0)
        return path.copy(using: &lean) ?? path
    }

    static func ledColor(_ colour: CameraDateStampColour) -> (r: Double, g: Double, b: Double) {
        switch colour {
        case .orange: (1.0, 0.45, 0.06)
        case .red: (1.0, 0.12, 0.08)
        case .yellow: (1.0, 0.80, 0.12)
        }
    }

    private static let layKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiStampLay(__sample s, __sample core, __sample halo, vec3 led, float glow) {
      float c = clamp(core.r, 0.0, 1.0);
      float h = clamp(max(halo.r, 0.0) * glow * 1.8, 0.0, 1.0);
      vec3 base = s.rgb + led * h * (1.0 - clamp(s.rgb, 0.0, 1.0));
      vec3 lit = mix(led, vec3(1.0), 0.3);
      return vec4(mix(base, lit, c), s.a);
    }
    """)

    /// The picture with `date` printed in the corner. `canvas` is the picture's frame; an unbounded one returns it as it is.
    public func apply(to image: CIImage, canvas: CGRect, date: Date, timeZone: TimeZone = .current) -> CIImage {
        guard let layKernel = Self.layKernel, !canvas.isInfinite, !canvas.isNull, canvas.width > 1, canvas.height > 1 else { return image }
        let value = normalized
        let short = Double(min(canvas.width, canvas.height))
        let height = value.size * short
        let box = value.bounds(canvas: canvas, date: date, timeZone: timeZone)
        // The halo reaches at most half a digit past the box, inside the margin; the layer covers box and halo.
        let pad = ceil(height * 0.5)
        let area = box.insetBy(dx: -pad, dy: -pad).integral.intersection(canvas)
        guard !area.isNull, area.width >= 1, area.height >= 1 else { return image }
        let text = value.text(for: date, timeZone: timeZone)
        let drawn = value.path(for: text, height: height)
        guard let mask = CameraLightBitmap.layer(width: Int(area.width), height: Int(area.height), origin: area.origin, draw: { context in
            context.translateBy(x: box.minX - area.minX, y: box.minY - area.minY)
            context.setFillColor(CameraLightBitmap.color(1, 1, 1, 1))
            context.addPath(drawn)
            context.fillPath()
        }) else { return image }
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
        let core = mask.composited(over: black).cropped(to: canvas)
        let halo = mask.clampedToExtent().applyingGaussianBlur(sigma: max(0.8, height * 0.22)).cropped(to: area)
            .composited(over: black).cropped(to: canvas)
        let color = Self.ledColor(value.colour)
        let stamped = layKernel.apply(extent: canvas, arguments: [image.cropped(to: canvas), core, halo,
                                                                   CIVector(x: color.r, y: color.g, z: color.b), value.glow])
        // Only the text area is replaced; every other pixel is the input itself.
        guard let stamped else { return image }
        return stamped.cropped(to: area).composited(over: image.cropped(to: canvas)).cropped(to: canvas)
    }
}
