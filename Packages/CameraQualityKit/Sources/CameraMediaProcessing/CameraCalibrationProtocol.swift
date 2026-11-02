import Foundation

/// CALIB1101: BOKKI CAM ↔ BOKKI Chart link, protocol v1. The wire format is specified in
/// `docs/calibration/CALIB1101-checker-link.md`; these types mirror it field for field.
public enum CalibrationProtocol {
    public static let version = 1
    public static let serviceType = "bokki-calib"
    public static let defaultChartID = "cc24_after2014"
    /// Optional feature: after each shot the CAM sends `captured` and waits for the Checker's `ack`.
    public static let handshakeFeature = "handshake"
    /// CALIBV2-1101: the Checker shows the run's `result` and answers it with `ack`.
    public static let resultsFeature = "results"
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

/// Where a `show` sits in the run, so the Checker can show the same progress as the CAM.
public struct CalibrationStep: Equatable, Sendable, Codable {
    /// CALIBV2-1101: the part of the run a step belongs to.
    public enum Phase: String, Sendable, Codable {
        case setup, exposure, measure, skin, verify
    }

    public var index: Int
    public var total: Int
    public var label: String
    /// Optional; a v1 Checker without it simply ignores the key.
    public var phase: Phase?
    /// Set when this `show` repeats a step whose shot was unusable (`captured` with `ok: false`).
    public var retake: Bool?

    public init(index: Int, total: Int, label: String, phase: Phase? = nil, retake: Bool? = nil) {
        self.index = index
        self.total = total
        self.label = label
        self.phase = phase
        self.retake = retake
    }
}

/// CALIBV2-1101: the run's outcome, sent to the Checker to show (`results` feature).
public struct CalibrationResult: Equatable, Sendable, Codable {
    public struct Patch: Equatable, Sendable, Codable {
        public var name: String
        public var p3: [Double]
        /// CIEDE2000 between the screen colour and the camera, before and after correction.
        public var before: Double
        public var after: Double
        public var skin: Bool

        public init(name: String, p3: [Double], before: Double, after: Double, skin: Bool) {
            self.name = name
            self.p3 = p3
            self.before = before
            self.after = after
            self.skin = skin
        }
    }

    /// `balanced` or `skin`.
    public var focus: String
    /// The look the profile belongs to.
    public var look: String
    public var averageBefore: Double
    public var averageAfter: Double
    public var skinAverageAfter: Double
    /// The separate verification shots, corrected with the new profile.
    public var verifyAverageAfter: Double
    public var patches: [Patch]

    public init(focus: String, look: String, averageBefore: Double, averageAfter: Double,
                skinAverageAfter: Double, verifyAverageAfter: Double, patches: [Patch]) {
        self.focus = focus
        self.look = look
        self.averageBefore = averageBefore
        self.averageAfter = averageAfter
        self.skinAverageAfter = skinAverageAfter
        self.verifyAverageAfter = verifyAverageAfter
        self.patches = patches
    }
}

/// One message on the link. Unknown keys are ignored when decoding.
public enum CalibrationMessage: Equatable, Sendable {
    case hello(device: String)
    /// `features` lists optional parts of the protocol the Checker speaks, e.g. `handshake`.
    case ready(device: String, display: CalibrationDisplayInfo, charts: [String], features: [String] = [])
    case show(seq: Int, target: CalibrationTarget, step: CalibrationStep? = nil)
    case shown(seq: Int, target: CalibrationTarget, layout: CalibrationLayout?, patches: [CalibrationPatch])
    /// CALIB1101 handshake (user): the CAM has shot `seq`; the Checker answers `ack` before the next `show`.
    case captured(seq: Int, ok: Bool, step: CalibrationStep? = nil)
    case ack(seq: Int)
    /// CALIBV2-1101: the run's outcome; the Checker shows it and answers `ack`.
    case result(seq: Int, result: CalibrationResult)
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
        var features: [String]?
        var step: CalibrationStep?
        var ok: Bool?
        var result: CalibrationResult?
    }

    public func encoded() throws -> Data {
        var e = Envelope(type: "")
        switch self {
        case .hello(let device):
            e.type = "hello"; e.pv = CalibrationProtocol.version; e.app = "BOKKI CAM"; e.device = device
        case .ready(let device, let display, let charts, let features):
            e.type = "ready"; e.pv = CalibrationProtocol.version; e.app = "BOKKI Chart"; e.device = device
            e.display = display; e.charts = charts; e.features = features.isEmpty ? nil : features
        case .show(let seq, let target, let step):
            e.type = "show"; e.seq = seq; e.target = target; e.step = step
        case .captured(let seq, let ok, let step):
            e.type = "captured"; e.seq = seq; e.ok = ok; e.step = step
        case .ack(let seq):
            e.type = "ack"; e.seq = seq
        case .shown(let seq, let target, let layout, let patches):
            e.type = "shown"; e.seq = seq; e.target = target; e.layout = layout; e.patches = patches
        case .result(let seq, let result):
            e.type = "result"; e.seq = seq; e.result = result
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
            return .ready(device: e.device ?? "", display: try need(e.display, "display"), charts: e.charts ?? [],
                          features: e.features ?? [])
        case "show": return .show(seq: try need(e.seq, "seq"), target: try need(e.target, "target"), step: e.step)
        case "captured": return .captured(seq: try need(e.seq, "seq"), ok: e.ok ?? true, step: e.step)
        case "ack": return .ack(seq: try need(e.seq, "seq"))
        case "shown":
            return .shown(seq: try need(e.seq, "seq"), target: try need(e.target, "target"), layout: e.layout,
                          patches: e.patches ?? [])
        case "result": return .result(seq: try need(e.seq, "seq"), result: try need(e.result, "result"))
        case "end": return .end
        case "error": return .error(seq: e.seq, message: e.message ?? "")
        default: throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "unknown type \(e.type)"))
        }
    }
}

/// CALIB1101 (user): the Checker shows a QR code; BOKKI CAM reads it in the preview and connects to
/// that Checker straight away. Payload: `bokkicalib://connect?pv=1&token=<token>`; the Checker
/// advertises the same `token` in its discovery info.
public enum CalibrationQRCode {
    public static let scheme = "bokkicalib"

    public static func payload(token: String) -> String {
        "\(scheme)://connect?pv=\(CalibrationProtocol.version)&token=\(token)"
    }

    /// The token, when `text` is a Checker QR code for this protocol version.
    public static func token(in text: String) -> String? {
        guard let components = URLComponents(string: text), components.scheme == scheme,
              components.host == "connect" else { return nil }
        let items = components.queryItems ?? []
        guard items.first(where: { $0.name == "pv" })?.value == String(CalibrationProtocol.version),
              let token = items.first(where: { $0.name == "token" })?.value, !token.isEmpty else { return nil }
        return token
    }
}
