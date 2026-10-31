import Foundation

/// CALIB1101: BOKKI CAM ↔ BOKKI Checker link, protocol v1. The wire format is specified in
/// `docs/calibration/CALIB1101-checker-link.md`; these types mirror it field for field.
public enum CalibrationProtocol {
    public static let version = 1
    public static let serviceType = "bokki-calib"
    public static let defaultChartID = "cc24_after2014"
}

public enum CalibrationTarget: Equatable, Sendable, Codable {
    case chart(id: String)
    case flat(p3: [Double])

    private enum CodingKeys: String, CodingKey { case kind, id, p3 }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "chart": self = .chart(id: try c.decode(String.self, forKey: .id))
        case "flat": self = .flat(p3: try c.decode([Double].self, forKey: .p3))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown target \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .chart(let id):
            try c.encode("chart", forKey: .kind)
            try c.encode(id, forKey: .id)
        case .flat(let p3):
            try c.encode("flat", forKey: .kind)
            try c.encode(p3, forKey: .p3)
        }
    }
}

public struct CalibrationDisplayInfo: Equatable, Sendable, Codable {
    public var gamut: String
    public var brightnessLocked: Bool
    public var trueTone: Bool?
    public var nightShift: Bool?
    public var widthPx: Int
    public var heightPx: Int

    public init(gamut: String = "P3", brightnessLocked: Bool, trueTone: Bool? = nil, nightShift: Bool? = nil,
                widthPx: Int, heightPx: Int) {
        self.gamut = gamut
        self.brightnessLocked = brightnessLocked
        self.trueTone = trueTone
        self.nightShift = nightShift
        self.widthPx = widthPx
        self.heightPx = heightPx
    }
}

public struct CalibrationLayout: Equatable, Sendable, Codable {
    public var rows: Int
    public var columns: Int
    public var marginFraction: Double
    public var gapFraction: Double
    public var fiducials: Bool
    public var orientation: String

    public init(rows: Int, columns: Int, marginFraction: Double, gapFraction: Double, fiducials: Bool = true,
                orientation: String) {
        self.rows = rows
        self.columns = columns
        self.marginFraction = marginFraction
        self.gapFraction = gapFraction
        self.fiducials = fiducials
        self.orientation = orientation
    }
}

public struct CalibrationPatch: Equatable, Sendable, Codable {
    public var index: Int
    public var name: String
    public var row: Int
    public var column: Int
    public var p3: [Double]
    public var lab: [Double]?

    public init(index: Int, name: String, row: Int, column: Int, p3: [Double], lab: [Double]? = nil) {
        self.index = index
        self.name = name
        self.row = row
        self.column = column
        self.p3 = p3
        self.lab = lab
    }
}

/// One message on the link. Unknown keys are ignored when decoding.
public enum CalibrationMessage: Equatable, Sendable {
    case hello(device: String)
    case ready(device: String, display: CalibrationDisplayInfo, charts: [String])
    case show(seq: Int, target: CalibrationTarget)
    case shown(seq: Int, target: CalibrationTarget, layout: CalibrationLayout?, patches: [CalibrationPatch])
    case end
    case error(seq: Int?, message: String)

    private struct Envelope: Codable {
        var type: String
        var pv: Int?
        var app: String?
        var device: String?
        var display: CalibrationDisplayInfo?
        var charts: [String]?
        var seq: Int?
        var target: CalibrationTarget?
        var layout: CalibrationLayout?
        var patches: [CalibrationPatch]?
        var message: String?
    }

    public func encoded() throws -> Data {
        var e = Envelope(type: "")
        switch self {
        case .hello(let device):
            e.type = "hello"; e.pv = CalibrationProtocol.version; e.app = "BOKKI CAM"; e.device = device
        case .ready(let device, let display, let charts):
            e.type = "ready"; e.pv = CalibrationProtocol.version; e.app = "BOKKI Checker"; e.device = device
            e.display = display; e.charts = charts
        case .show(let seq, let target):
            e.type = "show"; e.seq = seq; e.target = target
        case .shown(let seq, let target, let layout, let patches):
            e.type = "shown"; e.seq = seq; e.target = target; e.layout = layout; e.patches = patches
        case .end:
            e.type = "end"
        case .error(let seq, let message):
            e.type = "error"; e.seq = seq; e.message = message
        }
        return try JSONEncoder().encode(e)
    }

    public static func decode(_ data: Data) throws -> CalibrationMessage {
        let e = try JSONDecoder().decode(Envelope.self, from: data)
        func need<T>(_ value: T?, _ field: String) throws -> T {
            guard let value else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "\(e.type) missing \(field)"))
            }
            return value
        }
        switch e.type {
        case "hello": return .hello(device: e.device ?? "")
        case "ready":
            return .ready(device: e.device ?? "", display: try need(e.display, "display"), charts: e.charts ?? [])
        case "show": return .show(seq: try need(e.seq, "seq"), target: try need(e.target, "target"))
        case "shown":
            return .shown(seq: try need(e.seq, "seq"), target: try need(e.target, "target"), layout: e.layout,
                          patches: e.patches ?? [])
        case "end": return .end
        case "error": return .error(seq: e.seq, message: e.message ?? "")
        default: throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "unknown type \(e.type)"))
        }
    }
}
