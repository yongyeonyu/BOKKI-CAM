import Foundation
import CameraCore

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
    public let values: [LUTRGB]

    public init(descriptor: LUTDescriptor, title: String?, domainMinimum: LUTRGB, domainMaximum: LUTRGB, values: [LUTRGB]) throws {
        let expected = descriptor.dimension == .oneD ? descriptor.size : descriptor.size * descriptor.size * descriptor.size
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
        }
    }
}

public struct CubeLUTParser: Sendable {
    public init() {}

    public func parse(_ text: String, identifier: String = "custom", name: String = "Custom", source: LUTSource = .userImported) throws -> CubeLUT {
        var title: String?
        var dimension: LUTDimension?
        var size: Int?
        var domainMinimum = try LUTRGB(red: 0, green: 0, blue: 0)
        var domainMaximum = try LUTRGB(red: 1, green: 1, blue: 1)
        var values: [LUTRGB] = []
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
                values.append(try LUTRGB(red: r, green: g, blue: b))
            }
        }

        guard sawContent else { throw CubeLUTError.empty }
        guard let dimension, let size else { throw CubeLUTError.invalidSize }
        let descriptor = LUTDescriptor(identifier: identifier, name: name, source: source, dimension: dimension, size: size)
        return try CubeLUT(descriptor: descriptor, title: title, domainMinimum: domainMinimum, domainMaximum: domainMaximum, values: values)
    }
}

public enum LUTCatalog {
    public static func identity3D(size: Int = 2, identifier: String = "identity", name: String = "Identity") -> CubeLUT {
        let validSize = max(2, size)
        var values: [LUTRGB] = []
        for blue in 0..<validSize {
            for green in 0..<validSize {
                for red in 0..<validSize {
                    let divisor = Double(validSize - 1)
                    values.append(try! LUTRGB(red: Double(red) / divisor, green: Double(green) / divisor, blue: Double(blue) / divisor))
                }
            }
        }
        let descriptor = LUTDescriptor(identifier: identifier, name: name, source: .builtIn, dimension: .threeD, size: validSize)
        return try! CubeLUT(descriptor: descriptor, title: name, domainMinimum: try! LUTRGB(red: 0, green: 0, blue: 0), domainMaximum: try! LUTRGB(red: 1, green: 1, blue: 1), values: values)
    }
}
