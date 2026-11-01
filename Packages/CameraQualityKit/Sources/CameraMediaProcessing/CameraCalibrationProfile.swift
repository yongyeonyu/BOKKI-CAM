import CameraLUTRender
import CoreImage
import Foundation
import simd

/// CALIB1101: a per-device colour-correction profile measured against the BOKKI Checker screen.
/// The matrix works on linear Display P3 and is applied before the look.
public struct CameraCalibrationProfile: Codable, Equatable, Sendable {
    public struct PatchResult: Codable, Equatable, Sendable {
        public var name: String
        public var target: [Double]
        public var measured: [Double]
        public var corrected: [Double]
        public var deltaEBefore: Double
        public var deltaEAfter: Double
    }

    public var deviceModel: String
    public var cameraID: String
    public var createdAt: Date
    public var chartID: String
    public var checkerDevice: String
    public var display: CalibrationDisplayInfo
    /// Row-major 3×3, linear Display P3.
    public var matrix: [Double]
    public var patches: [PatchResult]
    public var sensorFields: [String: String]

    public var averageDeltaEBefore: Double { patches.map(\.deltaEBefore).reduce(0, +) / Double(max(1, patches.count)) }
    public var averageDeltaEAfter: Double { patches.map(\.deltaEAfter).reduce(0, +) / Double(max(1, patches.count)) }
    public var maxDeltaEAfter: Double { patches.map(\.deltaEAfter).max() ?? 0 }

    /// Fits a profile from averaged patch measurements.
    public static func fit(
        measured: [SIMD3<Double>], patches: [CalibrationPatch], deviceModel: String, cameraID: String,
        chartID: String, checkerDevice: String, display: CalibrationDisplayInfo, sensorFields: [String: String],
        now: Date = Date()
    ) -> CameraCalibrationProfile? {
        let targets = patches.map { SIMD3($0.p3[0], $0.p3[1], $0.p3[2]) }
        guard let m = CameraCalibrationAnalysis.fitMatrix(measured: measured, target: targets) else { return nil }
        let results = zip(patches, zip(measured, targets)).map { patch, pair -> PatchResult in
            let (measured, target) = pair
            let corrected = CameraCalibrationAnalysis.gamma(m * CameraCalibrationAnalysis.linear(measured))
            let t = CameraCalibrationAnalysis.lab(p3: target)
            return PatchResult(
                name: patch.name, target: [target.x, target.y, target.z],
                measured: [measured.x, measured.y, measured.z], corrected: [corrected.x, corrected.y, corrected.z],
                deltaEBefore: CameraCalibrationAnalysis.deltaE2000(t, CameraCalibrationAnalysis.lab(p3: measured)),
                deltaEAfter: CameraCalibrationAnalysis.deltaE2000(t, CameraCalibrationAnalysis.lab(p3: corrected)))
        }
        return CameraCalibrationProfile(
            deviceModel: deviceModel, cameraID: cameraID, createdAt: now, chartID: chartID,
            checkerDevice: checkerDevice, display: display,
            matrix: [m[0][0], m[1][0], m[2][0], m[0][1], m[1][1], m[2][1], m[0][2], m[1][2], m[2][2]],
            patches: results, sensorFields: sensorFields)
    }

    /// sRGB-linear → P3-linear (Core Image's working space is linear sRGB primaries).
    static let srgbToP3 = simd_double3x3(rows: [
        SIMD3(0.8224621, 0.1775380, 0.0000000),
        SIMD3(0.0331941, 0.9668058, 0.0000000),
        SIMD3(0.0170827, 0.0723974, 0.9105199),
    ])

    /// The correction in Core Image's linear working space, as a filter on `image`.
    public func apply(to image: CIImage) -> CIImage {
        let m = simd_double3x3(rows: [SIMD3(matrix[0], matrix[1], matrix[2]),
                                      SIMD3(matrix[3], matrix[4], matrix[5]),
                                      SIMD3(matrix[6], matrix[7], matrix[8])])
        let w = Self.srgbToP3.inverse * m * Self.srgbToP3
        func row(_ r: Int) -> CIVector { CIVector(x: w[0][r], y: w[1][r], z: w[2][r], w: 0) }
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": row(0), "inputGVector": row(1), "inputBVector": row(2)
        ])
    }
}

/// CALIB1101: where profiles live and which one is in use. One profile per device model + camera.
public final class CameraCalibrationStore: @unchecked Sendable {
    public static let shared = CameraCalibrationStore()
    private let lock = NSLock()
    private var enabled = UserDefaults.standard.object(forKey: "camera.calibration.enabled") as? Bool ?? true
    private var active: CameraCalibrationProfile?

    /// The hardware model id, e.g. "iPhone19,7".
    public static let deviceModel: String = {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }()

    init() {
        // Every look starts from the corrected picture while a profile is active.
        CameraLUTInputCorrection.install { image in
            CameraCalibrationStore.shared.current?.apply(to: image) ?? image
        }
    }

    private var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ShotGuide/Calibration", isDirectory: true)
    }

    public var isEnabled: Bool {
        get { lock.withLock { enabled } }
        set {
            lock.withLock { enabled = newValue }
            UserDefaults.standard.set(newValue, forKey: "camera.calibration.enabled")
        }
    }

    /// The profile applied before the look, if calibration is on and one exists for this camera.
    public var current: CameraCalibrationProfile? { lock.withLock { enabled ? active : nil } }

    /// Loads the saved profile for this camera (call when the active camera changes).
    public func activate(deviceModel: String, cameraID: String) {
        let profile = (try? Data(contentsOf: url(deviceModel, cameraID)))
            .flatMap { try? JSONDecoder.iso.decode(CameraCalibrationProfile.self, from: $0) }
        lock.withLock { active = profile }
    }

    public func save(_ profile: CameraCalibrationProfile) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder.iso.encode(profile)
        try data.write(to: url(profile.deviceModel, profile.cameraID), options: .atomic)
        // The full report kept beside it for LUT tuning and regression checks.
        let stamp = ISO8601DateFormatter().string(from: profile.createdAt).replacingOccurrences(of: ":", with: "-")
        try data.write(to: directory.appendingPathComponent("report-\(stamp).json"), options: .atomic)
        lock.withLock { active = profile }
    }

    public func saved(deviceModel: String, cameraID: String) -> CameraCalibrationProfile? {
        (try? Data(contentsOf: url(deviceModel, cameraID)))
            .flatMap { try? JSONDecoder.iso.decode(CameraCalibrationProfile.self, from: $0) }
    }

    private func url(_ device: String, _ camera: String) -> URL {
        let safe = (device + "_" + camera).map { $0.isLetter || $0.isNumber ? $0 : "_" }
        return directory.appendingPathComponent("profile-\(String(safe)).json")
    }
}

private extension JSONEncoder {
    static var iso: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}

private extension JSONDecoder {
    static var iso: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
