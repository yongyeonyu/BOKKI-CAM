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
    /// CALIB1102: `catalog` / `describe` requests; `ready.charts` lists every showable chart.
    public static let catalogFeature = "catalog"
    /// CALIB1102: target `patches` (the CAM's own colours) and `clipped` on patches.
    public static let customFeature = "custom"
    /// Most patches one `patches` target may carry.
    public static let maxCustomPatches = 1024
}

/// CALIB1102: one row of the Checker's chart catalog. `title` and `subtitle` are display text in the
/// Checker's language; `id` is the stable key.
public struct CalibrationChartInfo: Equatable, Sendable, Codable {
    public var id: String
    public var title: String
    /// reference, combo, gray, wb, skin, hue, video or custom.
    public var category: String
    public var subtitle: String?
    public var rows: Int
    public var columns: Int
    public var count: Int
    public var source: String?

    public init(id: String, title: String, category: String, subtitle: String? = nil, rows: Int, columns: Int,
                count: Int, source: String? = nil) {
        self.id = id
        self.title = title
        self.category = category
        self.subtitle = subtitle
        self.rows = rows
        self.columns = columns
        self.count = count
        self.source = source
    }
}

/// CALIB1102: a colour the CAM defines itself in a `patches` target — Display P3 code values
/// (0…1) or CIE L*a*b* D50 (L* 0…100, a* and b* within ±200). Exactly one of the two is set.
public struct CalibrationCustomPatch: Equatable, Sendable, Codable {
    public var name: String?
    public var p3: [Double]?
    public var lab: [Double]?

    public init(name: String? = nil, p3: [Double]) {
        self.name = name
        self.p3 = p3
    }

    public init(name: String? = nil, lab: [Double]) {
        self.name = name
        self.lab = lab
    }

    /// Why the Checker would refuse this patch, or nil when it is valid.
    var problem: String? {
        if let p3 {
            return p3.count == 3 && p3.allSatisfy({ $0.isFinite && (0...1).contains($0) })
                ? nil : "p3 needs three values in 0...1"
        }
        if let lab {
            return lab.count == 3 && lab.allSatisfy(\.isFinite) && (0...100).contains(lab[0])
                && lab[1...].allSatisfy({ abs($0) <= 200 }) ? nil : "lab needs L* 0...100 and a*, b* within 200"
        }
        return "needs p3 or lab"
    }
}

public enum CalibrationTarget: Equatable, Sendable, Codable {
    case chart(id: String)
    case flat(p3: [Double])
    /// CALIB1102 (feature `custom`): a rows × columns grid of the CAM's own colours, row-major.
    case patches(rows: Int, columns: Int, patches: [CalibrationCustomPatch])

    private enum CodingKeys: String, CodingKey { case kind, id, p3, rows, columns, patches }

    /// Why a `patches` target would be refused (count, size, colour ranges); nil for other targets.
    public var problem: String? {
        guard case .patches(let rows, let columns, let patches) = self else { return nil }
        guard rows >= 1, columns >= 1, rows * columns == patches.count else { return "patches needs rows * columns patches" }
        guard patches.count <= CalibrationProtocol.maxCustomPatches else {
            return "at most \(CalibrationProtocol.maxCustomPatches) patches"
        }
        for (i, patch) in patches.enumerated() {
            if let why = patch.problem { return "patch \(i): \(why)" }
        }
        return nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "chart": self = .chart(id: try c.decode(String.self, forKey: .id))
        case "flat": self = .flat(p3: try c.decode([Double].self, forKey: .p3))
        case "patches":
            self = .patches(rows: try c.decode(Int.self, forKey: .rows), columns: try c.decode(Int.self, forKey: .columns),
                            patches: try c.decode([CalibrationCustomPatch].self, forKey: .patches))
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
        case .patches(let rows, let columns, let patches):
            try c.encode("patches", forKey: .kind)
            try c.encode(rows, forKey: .rows)
            try c.encode(columns, forKey: .columns)
            try c.encode(patches, forKey: .patches)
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
    /// CALIB1102: the colour is outside Display P3, so `p3` is clipped and differs from the
    /// requested or published colour. Absent means false.
    public var clipped: Bool?

    /// False for a clipped patch: the screen did not show its colour, so it must not steer a fit.
    public var isReliable: Bool { clipped != true }

    public init(index: Int, name: String, row: Int, column: Int, p3: [Double], lab: [Double]? = nil,
                clipped: Bool? = nil) {
        self.index = index
        self.name = name
        self.row = row
        self.column = column
        self.p3 = p3
        self.lab = lab
        self.clipped = clipped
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
    /// CALIBVERIFY1102: the verify error per LUT (`id`, `name`, `average`, `patches` with `name` and
    /// `deltaE`). Optional: a Checker that does not know it ignores the key.
    public var verifyLUTs: [CalibrationLUTVerify]?

    public init(focus: String, look: String, averageBefore: Double, averageAfter: Double,
                skinAverageAfter: Double, verifyAverageAfter: Double, patches: [Patch],
                verifyLUTs: [CalibrationLUTVerify]? = nil) {
        self.verifyLUTs = verifyLUTs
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
    /// CALIB1102 (feature `catalog`): asks for the list of showable charts.
    case catalogRequest
    case catalog([CalibrationChartInfo])
    /// CALIB1102 (feature `catalog`): asks for a chart's colours without showing it.
    case describe(seq: Int?, id: String)
    case described(seq: Int?, id: String, info: CalibrationChartInfo?, patches: [CalibrationPatch])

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
        var id: String?
        var info: CalibrationChartInfo?
        var catalog: [CalibrationChartInfo]?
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
        case .catalogRequest:
            e.type = "catalog"
        case .catalog(let rows):
            e.type = "catalog"; e.catalog = rows
        case .describe(let seq, let id):
            e.type = "describe"; e.seq = seq; e.id = id
        case .described(let seq, let id, let info, let patches):
            e.type = "described"; e.seq = seq; e.id = id; e.info = info; e.patches = patches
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
        // `catalog` is the request from the CAM and the answer from the Checker; the answer has rows.
        case "catalog": return e.catalog.map { .catalog($0) } ?? .catalogRequest
        case "describe": return .describe(seq: e.seq, id: try need(e.id, "id"))
        case "described":
            return .described(seq: e.seq, id: try need(e.id, "id"), info: e.info, patches: e.patches ?? [])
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
