import Foundation
import CameraContracts

public enum LUTDimension: String, Codable, Sendable {
    case oneD
    case threeD
}

public struct LUTRGB: Codable, Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) throws {
        guard red.isFinite, green.isFinite, blue.isFinite else { throw CubeLUTError.nonFiniteValue }
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// PERF1117: a cube's stored value. Float is what the renderer uses (`prepare` turns every value into `Float`),
/// and half the memory of `LUTRGB` for the ~36 thousand values a 33³ cube holds.
public struct LUTRGBFloat: Codable, Equatable, Sendable {
    public let red: Float
    public let green: Float
    public let blue: Float

    public init(red: Float, green: Float, blue: Float) throws {
        guard red.isFinite, green.isFinite, blue.isFinite else { throw CubeLUTError.nonFiniteValue }
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public enum LUTIntensity {
    public static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
}

public enum LUTSource: String, Codable, Sendable {
    case builtIn
    case userImported
}

public struct LUTDescriptor: Codable, Equatable, Sendable {
    public let identifier: String
    public let name: String
    public let source: LUTSource
    public let dimension: LUTDimension
    public let size: Int

    public init(identifier: String, name: String, source: LUTSource, dimension: LUTDimension, size: Int) {
        self.identifier = identifier
        self.name = name
        self.source = source
        self.dimension = dimension
        self.size = size
    }
}

public struct CubeLUT: Codable, Equatable, Sendable {
    public let descriptor: LUTDescriptor
    public let title: String?
    public let domainMinimum: LUTRGB
    public let domainMaximum: LUTRGB
    public let values: [LUTRGBFloat]

    public init(descriptor: LUTDescriptor, title: String?, domainMinimum: LUTRGB, domainMaximum: LUTRGB, values: [LUTRGBFloat]) throws {
        guard descriptor.size >= 2 else { throw CubeLUTError.invalidSize }
        let expected: Int
        switch descriptor.dimension {
        case .oneD:
            expected = descriptor.size
        case .threeD:
            let (square, squareOverflow) = descriptor.size.multipliedReportingOverflow(by: descriptor.size)
            let (cube, cubeOverflow) = square.multipliedReportingOverflow(by: descriptor.size)
            guard !squareOverflow, !cubeOverflow else { throw CubeLUTError.invalidSize }
            expected = cube
        }
        guard values.count == expected else { throw CubeLUTError.wrongValueCount(expected: expected, actual: values.count) }
        guard domainMinimum.red < domainMaximum.red, domainMinimum.green < domainMaximum.green, domainMinimum.blue < domainMaximum.blue else { throw CubeLUTError.invalidDomain }
        self.descriptor = descriptor
        self.title = title
        self.domainMinimum = domainMinimum
        self.domainMaximum = domainMaximum
        self.values = values
    }
}

public enum CubeLUTError: Error, Equatable, CustomStringConvertible {
    case empty
    case malformedDirective(String)
    case duplicateDirective(String)
    case unsupportedDirective(String)
    case invalidSize
    case conflictingDimensions
    case dataBeforeSize
    case invalidData
    case nonFiniteValue
    case wrongValueCount(expected: Int, actual: Int)
    case invalidDomain
    case invalidPixelData(expected: Int, actual: Int)
    /// A `DOMAIN_MIN`/`DOMAIN_MAX` other than 0…1: the renderers look a cube up on 0…1 input.
    case unsupportedDomain
    /// A 3D cube larger than Core Image's colour cube takes.
    case cubeTooLarge(size: Int, maximum: Int)

    public var description: String {
        switch self {
        case .empty: return "cube file is empty"
        case .malformedDirective(let value): return "malformed directive: \(value)"
        case .duplicateDirective(let value): return "duplicate directive: \(value)"
        case .unsupportedDirective(let value): return "unsupported directive: \(value)"
        case .invalidSize: return "invalid LUT size"
        case .conflictingDimensions: return "1D and 3D dimensions cannot both be declared"
        case .dataBeforeSize: return "data appears before LUT size"
        case .invalidData: return "invalid RGB data"
        case .nonFiniteValue: return "LUT contains a non-finite value"
        case .wrongValueCount(let expected, let actual): return "expected \(expected) RGB rows, got \(actual)"
        case .invalidDomain: return "domain minimum must be lower than maximum"
        case .invalidPixelData(let expected, let actual): return "expected \(expected) RGBA bytes, got \(actual)"
        case .unsupportedDomain: return "only cubes with DOMAIN_MIN 0 0 0 and DOMAIN_MAX 1 1 1 are supported"
        case .cubeTooLarge(let size, let maximum): return "LUT_3D_SIZE \(size) is larger than the supported \(maximum)"
        }
    }
}

public extension CubeLUT {
    /// Samples the cube with trilinear interpolation. Input and output values
    /// are normalized to the LUT domain and clamped at its boundaries.
    func sample(red: Double, green: Double, blue: Double) -> LUTRGB {
        let normalized = [red, green, blue].enumerated().map { index, value in
            let minimum = [domainMinimum.red, domainMinimum.green, domainMinimum.blue][index]
            let maximum = [domainMaximum.red, domainMaximum.green, domainMaximum.blue][index]
            let normalizedValue = (value - minimum) / (maximum - minimum)
            return normalizedValue.isFinite ? min(max(normalizedValue, 0), 1) : 0
        }
        guard descriptor.dimension == .threeD else {
            return sample1D(normalized)
        }
        let size = descriptor.size
        let coordinates = normalized.map { $0 * Double(size - 1) }
        let lower = coordinates.map { Int($0.rounded(.down)) }
        let upper = lower.map { min($0 + 1, size - 1) }
        let fraction = zip(coordinates, lower).map { $0 - Double($1) }
        var result = (red: 0.0, green: 0.0, blue: 0.0)
        for z in 0...1 {
            for y in 0...1 {
                for x in 0...1 {
                    let weight = (x == 0 ? 1 - fraction[0] : fraction[0])
                        * (y == 0 ? 1 - fraction[1] : fraction[1])
                        * (z == 0 ? 1 - fraction[2] : fraction[2])
                    let index = (z == 0 ? lower[2] : upper[2]) * size * size
                        + (y == 0 ? lower[1] : upper[1]) * size
                        + (x == 0 ? lower[0] : upper[0])
                    let value = values[index]
                    result.red += Double(value.red) * weight
                    result.green += Double(value.green) * weight
                    result.blue += Double(value.blue) * weight
                }
            }
        }
        return (try? LUTRGB(red: result.red, green: result.green, blue: result.blue))
            ?? LUTRGB.unchecked(red: result.red, green: result.green, blue: result.blue)
    }

    private func sample1D(_ normalized: [Double]) -> LUTRGB {
        let size = descriptor.size
        func channel(_ value: Double, _ component: KeyPath<LUTRGBFloat, Float>) -> Double {
            let position = value * Double(size - 1)
            let lower = Int(position.rounded(.down))
            let upper = min(lower + 1, size - 1)
            let fraction = position - Double(lower)
            return Double(values[lower][keyPath: component]) * (1 - fraction)
                + Double(values[upper][keyPath: component]) * fraction
        }
        return LUTRGB.unchecked(
            red: channel(normalized[0], \.red),
            green: channel(normalized[1], \.green),
            blue: channel(normalized[2], \.blue)
        )
    }
}

private extension LUTRGB {
    init(uncheckedRed red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    static func unchecked(red: Double, green: Double, blue: Double) -> LUTRGB {
        LUTRGB(uncheckedRed: red, green: green, blue: blue)
    }
}

/// Applies a parsed LUT to packed 8-bit RGBA bytes without allocating an
/// image-sized intermediate for each pixel. Alpha is copied unchanged.
public struct LUTProcessor: Sendable {
    public init() {}

    public func apply(
        to rgba: Data,
        lut: CubeLUT,
        intensity: Double = 1
    ) throws -> Data {
        guard rgba.count.isMultiple(of: 4) else {
            throw CubeLUTError.invalidPixelData(expected: rgba.count + (4 - rgba.count % 4), actual: rgba.count)
        }
        let amount = LUTIntensity.clamped(intensity)
        guard amount > 0, lut.descriptor.identifier != "identity" else { return rgba }
        var output = Data(count: rgba.count)
        rgba.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { destination in
                guard let inputBase = input.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let outputBase = destination.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for offset in stride(from: 0, to: rgba.count, by: 4) {
                    let inputRGB = lut.sample(
                        red: Double(inputBase[offset]) / 255,
                        green: Double(inputBase[offset + 1]) / 255,
                        blue: Double(inputBase[offset + 2]) / 255
                    )
                    outputBase[offset] = Self.byte(Double(inputBase[offset]) / 255 * (1 - amount) + inputRGB.red * amount)
                    outputBase[offset + 1] = Self.byte(Double(inputBase[offset + 1]) / 255 * (1 - amount) + inputRGB.green * amount)
                    outputBase[offset + 2] = Self.byte(Double(inputBase[offset + 2]) / 255 * (1 - amount) + inputRGB.blue * amount)
                    outputBase[offset + 3] = inputBase[offset + 3]
                }
            }
        }
        return output
    }

    public func apply(
        to rgba: Data,
        selection: LUTSelectionSnapshot,
        library: LUTLibrary
    ) throws -> Data {
        let resolved = library.resolve(selection)
        return try apply(
            to: rgba,
            lut: resolved.lut,
            intensity: resolved.selection.effectiveIntensity
        )
    }

    private static func byte(_ value: Double) -> UInt8 {
        UInt8(min(max((value * 255).rounded(), 0), 255))
    }
}

public typealias LUTSelectionSnapshot = CameraLUTSelection

public extension CameraLUTSelection {
    static func identity(generation: UInt64 = 0) -> Self {
        Self(identifier: nil, intensity: 0, generation: generation)
    }

    var normalizedIdentifier: String {
        guard let identifier = identifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !identifier.isEmpty,
              identifier != "identity" else {
            return "identity"
        }
        return identifier
    }

    var effectiveIntensity: Double {
        normalizedIdentifier == "identity" ? 0 : LUTIntensity.clamped(intensity)
    }

    var canonical: Self {
        let normalizedIdentifier = normalizedIdentifier
        let effectiveIntensity = effectiveIntensity
        guard normalizedIdentifier != "identity", effectiveIntensity > 0 else {
            return .identity(generation: generation)
        }
        return Self(
            identifier: normalizedIdentifier,
            intensity: effectiveIntensity,
            generation: generation
        )
    }
}

public struct LUTResolution: Equatable, Sendable {
    public let selection: LUTSelectionSnapshot
    public let lut: CubeLUT

    public init(selection: LUTSelectionSnapshot, lut: CubeLUT) {
        self.selection = selection
        self.lut = lut
    }
}

public extension MultiPhotoLUTConfiguration {
    /// Converts the persisted take-wide configuration into the one immutable
    /// selection consumed by every role. A disabled or missing selection is
    /// represented by the generated identity/no-effect snapshot.
    var lutSelectionSnapshot: LUTSelectionSnapshot {
        CameraLUTSelection(
            identifier: identifier,
            intensity: intensity
        ).canonical
    }
}

/// Explicitly supplied LUTs are the only LUT source used by the pipeline.
/// No system or Apple-provided LUT bundle is loaded implicitly.
public struct LUTLibrary: Sendable {
    private let values: [String: CubeLUT]

    public init(_ luts: [CubeLUT] = []) {
        let identity = LUTCatalog.identity3D()
        var values: [String: CubeLUT] = [identity.descriptor.identifier: identity]
        for lut in luts where lut.descriptor.identifier != identity.descriptor.identifier {
            values[lut.descriptor.identifier] = lut
        }
        self.values = values
    }

    public func lut(for identifier: String) -> CubeLUT? { values[identifier] }
    public var identifiers: [String] { values.keys.sorted() }

    public func resolve(_ selection: LUTSelectionSnapshot) -> LUTResolution {
        let canonical = selection.canonical
        guard let lut = values[canonical.normalizedIdentifier], !canonical.isIdentity else {
            return LUTResolution(
                selection: .identity(generation: selection.generation),
                lut: values["identity"]!
            )
        }
        return LUTResolution(selection: canonical, lut: lut)
    }
}

/// Admits one frame at a time and keeps only the newest frame received while
/// that frame is being processed. A completion with an old sequence cannot
/// release or replace the current in-flight lease.
public actor LUTLatestFrameGate<Frame: Sendable> {
    public struct Lease: Sendable {
        public let sequence: UInt64
        public let frame: Frame

        fileprivate init(sequence: UInt64, frame: Frame) {
            self.sequence = sequence
            self.frame = frame
        }
    }

    private var nextSequence: UInt64 = 0
    private var inFlight: Lease?
    private var pending: Lease?

    public init() {}

    /// Returns a lease only when the caller may start processing immediately.
    /// While another lease is active, the submitted frame replaces the single
    /// pending frame and is returned by `complete(_:)`.
    public func submit(_ frame: Frame) -> Lease? {
        nextSequence &+= 1
        let lease = Lease(sequence: nextSequence, frame: frame)
        guard inFlight == nil else {
            pending = lease
            return nil
        }
        inFlight = lease
        return lease
    }

    /// Completes the matching lease and returns the newest pending frame, if
    /// any. A stale or repeated completion is ignored.
    public func complete(_ lease: Lease) -> Lease? {
        guard inFlight?.sequence == lease.sequence else { return nil }
        if let pending {
            self.pending = nil
            inFlight = pending
            return pending
        }
        inFlight = nil
        return nil
    }

    public func cancel() {
        inFlight = nil
        pending = nil
    }

    public var isInFlight: Bool { inFlight != nil }
    public var hasPendingFrame: Bool { pending != nil }
}

public struct CubeLUTParser: Sendable {
    public init() {}

    /// The largest `LUT_3D_SIZE` read: Core Image's `CIColorCube`/`CIColorCubeWithColorSpace`
    /// declare `inputCubeDimension` with `CIAttributeMax` 128.
    public static let maximum3DSize = 128

    public func parse(_ text: String, identifier: String = "custom", name: String = "Custom", source: LUTSource = .userImported) throws -> CubeLUT {
        // LITE1103: an ordinary file needs no per-line strings. Anything unusual goes through the full parser below,
        // so it decides what is accepted and which error is thrown.
        if let cube = fastCube(text, identifier: identifier, name: name, source: source) { return cube }
        return try parseLineByLine(text, identifier: identifier, name: name, source: source)
    }

    func parseLineByLine(_ text: String, identifier: String = "custom", name: String = "Custom", source: LUTSource = .userImported) throws -> CubeLUT {
        var title: String?
        var dimension: LUTDimension?
        var size: Int?
        var domainMinimum = try LUTRGB(red: 0, green: 0, blue: 0)
        var domainMaximum = try LUTRGB(red: 1, green: 1, blue: 1)
        var values: [LUTRGBFloat] = []
        var seen: Set<String> = []
        var sawContent = false

        for originalLine in text.components(separatedBy: .newlines) {
            let line = originalLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)!.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            sawContent = true
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let directive = parts.first else { continue }
            switch directive {
            case "TITLE":
                guard parts.count >= 2, title == nil else { throw parts.count < 2 ? CubeLUTError.malformedDirective(line) : CubeLUTError.duplicateDirective(directive) }
                title = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                seen.insert(directive)
            case "LUT_1D_SIZE", "LUT_3D_SIZE":
                guard parts.count == 2, let parsedSize = Int(parts[1]), parsedSize >= 2 else { throw CubeLUTError.invalidSize }
                guard size == nil else {
                    if dimension?.rawValue != (directive == "LUT_1D_SIZE" ? LUTDimension.oneD.rawValue : LUTDimension.threeD.rawValue) { throw CubeLUTError.conflictingDimensions }
                    throw CubeLUTError.duplicateDirective(directive)
                }
                dimension = directive == "LUT_1D_SIZE" ? .oneD : .threeD
                if dimension == .threeD, parsedSize > Self.maximum3DSize {
                    throw CubeLUTError.cubeTooLarge(size: parsedSize, maximum: Self.maximum3DSize)
                }
                size = parsedSize
                seen.insert(directive)
            case "DOMAIN_MIN", "DOMAIN_MAX":
                guard parts.count == 4, let r = Double(parts[1]), let g = Double(parts[2]), let b = Double(parts[3]) else { throw CubeLUTError.malformedDirective(line) }
                let rgb = try LUTRGB(red: r, green: g, blue: b)
                guard !seen.contains(directive) else { throw CubeLUTError.duplicateDirective(directive) }
                if directive == "DOMAIN_MIN" { domainMinimum = rgb } else { domainMaximum = rgb }
                seen.insert(directive)
            case "#":
                continue
            default:
                if directive.hasPrefix("LUT_") || directive == "TITLE" { throw CubeLUTError.unsupportedDirective(directive) }
                guard size != nil, parts.count == 3, let r = Double(parts[0]), let g = Double(parts[1]), let b = Double(parts[2]) else { throw size == nil ? CubeLUTError.dataBeforeSize : CubeLUTError.invalidData }
                values.append(try LUTRGBFloat(red: Float(r), green: Float(g), blue: Float(b)))
            }
        }

        guard sawContent else { throw CubeLUTError.empty }
        guard let dimension, let size else { throw CubeLUTError.invalidSize }
        // The domain is parsed and stored, but no renderer rescales input to it: refuse rather than
        // render a cube with another domain wrongly.
        let unit = [domainMinimum.red, domainMinimum.green, domainMinimum.blue] == [0, 0, 0]
            && [domainMaximum.red, domainMaximum.green, domainMaximum.blue] == [1, 1, 1]
        guard unit else {
            guard domainMinimum.red < domainMaximum.red, domainMinimum.green < domainMaximum.green,
                  domainMinimum.blue < domainMaximum.blue else { throw CubeLUTError.invalidDomain }
            throw CubeLUTError.unsupportedDomain
        }
        let descriptor = LUTDescriptor(identifier: identifier, name: name, source: source, dimension: dimension, size: size)
        return try CubeLUT(descriptor: descriptor, title: title, domainMinimum: domainMinimum, domainMaximum: domainMaximum, values: values)
    }
}

extension CubeLUTParser {
    /// Plain-ASCII `.cube` files only: comment lines, `TITLE "…"`, one `LUT_3D_SIZE`, and three plain decimals per line.
    fileprivate func fastCube(_ text: String, identifier: String, name: String, source: LUTSource) -> CubeLUT? {
        var text = text
        return text.withUTF8 { bytes -> CubeLUT? in
            var title: String?
            var size: Int?
            var values: [LUTRGBFloat] = []
            var index = 0
            let count = bytes.count
            while index < count {
                var end = index
                while end < count, bytes[end] != 10, bytes[end] != 13 {
                    guard bytes[end] < 128, bytes[end] != 11, bytes[end] != 12 else { return nil }
                    end += 1
                }
                defer { index = end + 1 }
                var start = index
                while start < end, bytes[start] == 32 || bytes[start] == 9 { start += 1 }
                if start == end || bytes[start] == 35 { continue }
                let first = bytes[start]
                if first >= 48 && first <= 57 || first == 46 || first == 45 {
                    guard size != nil, let rgb = Self.rgb(bytes, from: start, to: end) else { return nil }
                    values.append(rgb)
                    continue
                }
                let line = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<end]), as: UTF8.self)
                if line.contains("#") { return nil }
                if line.hasPrefix("TITLE ") {
                    guard title == nil, values.isEmpty, size == nil else { return nil }
                    let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                    guard parts.count >= 2 else { return nil }
                    title = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                } else if line.hasPrefix("LUT_3D_SIZE ") {
                    let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                    guard size == nil, parts.count == 2, let parsed = Int(parts[1]), parsed >= 2, parsed <= CubeLUTParser.maximum3DSize else { return nil }
                    size = parsed
                    values.reserveCapacity(parsed * parsed * parsed)
                } else {
                    return nil
                }
            }
            guard let size, values.count == size * size * size,
                  let minimum = try? LUTRGB(red: 0, green: 0, blue: 0),
                  let maximum = try? LUTRGB(red: 1, green: 1, blue: 1) else { return nil }
            let descriptor = LUTDescriptor(identifier: identifier, name: name, source: source, dimension: .threeD, size: size)
            return try? CubeLUT(descriptor: descriptor, title: title, domainMinimum: minimum, domainMaximum: maximum, values: values)
        }
    }

    /// Three numbers and nothing else, or nil.
    private static func rgb(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) -> LUTRGBFloat? {
        var index = start
        guard let red = number(bytes, &index, end), let green = number(bytes, &index, end), let blue = number(bytes, &index, end) else { return nil }
        while index < end {
            guard bytes[index] == 32 || bytes[index] == 9 else { return nil }
            index += 1
        }
        return try? LUTRGBFloat(red: Float(red), green: Float(green), blue: Float(blue))
    }

    /// A plain decimal, correctly rounded: at most 15 digits over a power of ten that a Double holds exactly.
    /// Exponents and longer numbers return nil and the full parser reads the file.
    private static func number(_ bytes: UnsafeBufferPointer<UInt8>, _ index: inout Int, _ end: Int) -> Double? {
        while index < end, bytes[index] == 32 || bytes[index] == 9 { index += 1 }
        guard index < end else { return nil }
        let negative = bytes[index] == 45
        if negative { index += 1 }
        var mantissa: UInt64 = 0, digits = 0, decimals = 0, seenPoint = false
        while index < end, bytes[index] != 32, bytes[index] != 9 {
            let byte = bytes[index]
            if byte == 46 {
                guard !seenPoint else { return nil }
                seenPoint = true
            } else if byte >= 48, byte <= 57 {
                mantissa = mantissa * 10 + UInt64(byte - 48)
                digits += 1
                if seenPoint { decimals += 1 }
                guard digits <= 15 else { return nil }
            } else {
                return nil
            }
            index += 1
        }
        guard digits > 0, decimals < powersOfTen.count else { return nil }
        let value = Double(mantissa) / powersOfTen[decimals]
        return negative ? -value : value
    }

    private static let powersOfTen: [Double] = (0...15).map { pow(10, Double($0)) }
}

public enum LUTCatalog {
    public static func identity3D(size: Int = 2, identifier: String = "identity", name: String = "Identity") -> CubeLUT {
        let validSize = max(2, size)
        var values: [LUTRGBFloat] = []
        for blue in 0..<validSize {
            for green in 0..<validSize {
                for red in 0..<validSize {
                    let divisor = Double(validSize - 1)
                    values.append(try! LUTRGBFloat(red: Float(Double(red) / divisor), green: Float(Double(green) / divisor), blue: Float(Double(blue) / divisor)))
                }
            }
        }
        let descriptor = LUTDescriptor(identifier: identifier, name: name, source: .builtIn, dimension: .threeD, size: validSize)
        return try! CubeLUT(descriptor: descriptor, title: name, domainMinimum: try! LUTRGB(red: 0, green: 0, blue: 0), domainMaximum: try! LUTRGB(red: 1, green: 1, blue: 1), values: values)
    }
}
