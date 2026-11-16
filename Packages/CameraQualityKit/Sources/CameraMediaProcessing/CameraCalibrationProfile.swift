import CameraLUTRender
import CoreImage
import Foundation
import simd

/// CALIB1101: a per-device colour-correction profile measured against the BOKKI Chart screen.
/// The matrix works on linear Display P3 and is applied before the look it was measured for.
/// CALIBLUT1101 (user): one profile per look — Apple default and Apple ProRAW are never corrected.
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
    /// The look this profile belongs to; nil only in profiles saved before CALIBLUT1101 (not used).
    public var lutID: String?
    public var createdAt: Date
    public var chartID: String
    public var checkerDevice: String
    public var display: CalibrationDisplayInfo
    /// Row-major 3×3, linear Display P3.
    public var matrix: [Double]
    public var patches: [PatchResult]
    public var sensorFields: [String: String]
    /// CALIBV2-1101: `balanced` or `skin`; nil for v1 profiles.
    public var focus: String?
    /// CALIBV2-1101: separate verification shots corrected with this profile.
    public var verify: [PatchResult]?
    /// CALIBVERIFY1102: the verify error per chosen LUT; nil for older profiles.
    public var verifyLUTs: [CalibrationLUTVerify]?

    public var averageDeltaEBefore: Double { patches.map(\.deltaEBefore).reduce(0, +) / Double(max(1, patches.count)) }
    public var averageDeltaEAfter: Double { patches.map(\.deltaEAfter).reduce(0, +) / Double(max(1, patches.count)) }
    public var maxDeltaEAfter: Double { patches.map(\.deltaEAfter).max() ?? 0 }

    /// Fits a profile from averaged patch measurements.
    public static func fit(
        measured: [SIMD3<Double>], patches: [CalibrationPatch], deviceModel: String, cameraID: String,
        chartID: String, checkerDevice: String, display: CalibrationDisplayInfo, sensorFields: [String: String],
        lutID: String? = nil, now: Date = Date()
    ) -> CameraCalibrationProfile? {
        // CALIB1102: a clipped patch was not shown as defined, so it is neither fitted nor scored.
        let kept = zip(patches, measured).filter { $0.0.isReliable }
        let patches = kept.map(\.0)
        let measured = kept.map(\.1)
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
            deviceModel: deviceModel, cameraID: cameraID, lutID: lutID, createdAt: now, chartID: chartID,
            checkerDevice: checkerDevice, display: display,
            matrix: [m[0][0], m[1][0], m[2][0], m[0][1], m[1][1], m[2][1], m[0][2], m[1][2], m[2][2]],
            patches: results, sensorFields: sensorFields)
    }

    /// CALIBV2-1101: one measured full-screen colour. `measured` is linear P3 scaled so the white
    /// screen has luminance 1 and the black screen 0.
    public struct Sample: Sendable {
        public var name: String
        public var p3: [Double]
        public var measured: SIMD3<Double>
        public var weight: Double
        public var skin: Bool
        /// CALIB1102: the screen could not show this colour; it is left out of the fit and scores.
        public var clipped: Bool

        public init(name: String, p3: [Double], measured: SIMD3<Double>, weight: Double, skin: Bool,
                    clipped: Bool = false) {
            self.clipped = clipped
            self.name = name
            self.p3 = p3
            self.measured = measured
            self.weight = weight
            self.skin = skin
        }
    }

    /// CALIBV2-1101: fits the weighted matrix from linear RAW flats and scores the verify shots.
    public static func fit(
        samples: [Sample], verify: [Sample], focus: CalibrationFocus, lutID: String, deviceModel: String,
        cameraID: String, checkerDevice: String, display: CalibrationDisplayInfo, sensorFields: [String: String],
        now: Date = Date()
    ) -> CameraCalibrationProfile? {
        let samples = samples.filter { !$0.clipped }
        let verify = verify.filter { !$0.clipped }
        let targets = samples.map { CameraCalibrationAnalysis.linear(SIMD3($0.p3[0], $0.p3[1], $0.p3[2])) }
        guard let m = CameraCalibrationAnalysis.fitLinearMatrix(
            measured: samples.map(\.measured), target: targets, weights: samples.map(\.weight)) else { return nil }
        func results(_ list: [Sample]) -> [PatchResult] {
            list.map { sample in
                let target = SIMD3(sample.p3[0], sample.p3[1], sample.p3[2])
                let measured = CameraCalibrationAnalysis.gamma(sample.measured)
                let corrected = CameraCalibrationAnalysis.gamma(m * sample.measured)
                let t = CameraCalibrationAnalysis.lab(p3: target)
                return PatchResult(
                    name: sample.name, target: [target.x, target.y, target.z],
                    measured: [measured.x, measured.y, measured.z], corrected: [corrected.x, corrected.y, corrected.z],
                    deltaEBefore: CameraCalibrationAnalysis.deltaE2000(t, CameraCalibrationAnalysis.lab(p3: measured)),
                    deltaEAfter: CameraCalibrationAnalysis.deltaE2000(t, CameraCalibrationAnalysis.lab(p3: corrected)))
            }
        }
        var profile = CameraCalibrationProfile(
            deviceModel: deviceModel, cameraID: cameraID, lutID: lutID, createdAt: now, chartID: CalibrationProtocol.defaultChartID,
            checkerDevice: checkerDevice, display: display,
            matrix: [m[0][0], m[1][0], m[2][0], m[0][1], m[1][1], m[2][1], m[0][2], m[1][2], m[2][2]],
            patches: results(samples), sensorFields: sensorFields)
        profile.focus = focus.rawValue
        profile.verify = results(verify)
        return profile
    }

    /// CALIBV2-1101: the summary sent to the Checker's result screen.
    public func result(look: String, skinNames: Set<String>) -> CalibrationResult {
        let skin = patches.filter { skinNames.contains($0.name) }
        let verify = verify ?? []
        return CalibrationResult(
            focus: focus ?? CalibrationFocus.balanced.rawValue, look: look,
            averageBefore: averageDeltaEBefore, averageAfter: averageDeltaEAfter,
            skinAverageAfter: skin.map(\.deltaEAfter).reduce(0, +) / Double(max(1, skin.count)),
            verifyAverageAfter: verify.map(\.deltaEAfter).reduce(0, +) / Double(max(1, verify.count)),
            patches: patches.map {
                .init(name: $0.name, p3: $0.target, before: $0.deltaEBefore, after: $0.deltaEAfter,
                      skin: skinNames.contains($0.name))
            }, verifyLUTs: verifyLUTs)
    }

    /// sRGB-linear → P3-linear (Core Image's working space is linear sRGB primaries).
    static let srgbToP3 = CameraColorReference.srgbToP3

    /// The correction in Core Image's linear working space, as a filter on `image`.
    /// COLORREF1118: the one implementation lives in `CameraColorReference`.
    public func apply(to image: CIImage) -> CIImage {
        CameraColorReference.apply(matrix: matrix, to: image)
    }
}

extension CameraColorReference {
    /// COLORREF1118: the reference for a capture corrected (or to be corrected) with `profile`.
    public init(profile: CameraCalibrationProfile, appliedToPixels: Bool) {
        self.init(
            matrix: profile.matrix, chartID: profile.chartID, focus: profile.focus,
            deviceModel: profile.deviceModel, cameraID: profile.cameraID,
            createdAt: profile.createdAt, appliedToPixels: appliedToPixels)
    }
}

/// CALIBV2-1101 (user): what a run optimises for — every colour alike, or skin first.
public enum CalibrationFocus: String, CaseIterable, Sendable, Codable {
    case balanced, skin

    /// Fit weight for a patch: skin ×6, neutrals ×2, the rest ×0.5 in the skin focus.
    public func weight(skin: Bool, neutral: Bool) -> Double {
        switch self {
        case .balanced: 1
        case .skin: skin ? 6 : (neutral ? 2 : 0.5)
        }
    }
}

/// CALIBV2-1101: the Monk Skin Tone scale (© Google, CC BY 4.0, skintone.google), ten tones from
/// lightest to darkest, as the Display P3 the Checker draws.
public enum CalibrationSkinTones {
    static let srgb: [UInt32] = [0xF6EDE4, 0xF3E7DB, 0xF7EAD0, 0xEADABA, 0xD7BD96,
                                 0xA07E56, 0x825C43, 0x604134, 0x3A312A, 0x292420]

    public static var tones: [(name: String, p3: [Double])] {
        srgb.enumerated().map { index, hex in
            let s = SIMD3(Double((hex >> 16) & 0xFF), Double((hex >> 8) & 0xFF), Double(hex & 0xFF)) / 255
            let p3 = CameraCalibrationAnalysis.gamma(
                CameraCalibrationProfile.srgbToP3 * CameraCalibrationAnalysis.linear(s))
            return ("Skin tone \(index + 1)", [p3.x, p3.y, p3.z])
        }
    }

    /// The ColorChecker's own skin patches.
    public static let chartSkinNames: Set<String> = ["dark skin", "light skin"]
}

/// CALIB1101: where profiles live and which ones are in use. One profile per device model + camera
/// + look (CALIBLUT1101).
public final class CameraCalibrationStore: @unchecked Sendable {
    public static let shared = CameraCalibrationStore()
    private let lock = NSLock()
    private var enabled = UserDefaults.standard.object(forKey: "camera.calibration.enabled") as? Bool ?? true
    /// The active camera's profiles, by look.
    private var active: [String: CameraCalibrationProfile] = [:]

    /// The hardware model id, e.g. "iPhone19,7".
    public static let deviceModel: String = {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }()

    init() {
        Self.installInputCorrection()
    }

    /// Every look starts from the corrected picture while a profile is active. Also what a test that
    /// replaced the global hook calls to put the app's one back.
    public static func installInputCorrection() {
        CameraLUTInputCorrection.install({ image, lutID in
            CameraCalibrationStore.shared.current(for: lutID)?.apply(to: image) ?? image
        }, reference: { lutID in
            CameraCalibrationStore.shared.current(for: lutID).map {
                CameraColorReference(profile: $0, appliedToPixels: false)
            }
        })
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

    /// The profile applied before `lutID`, if calibration is on and that look was calibrated on this camera.
    public func current(for lutID: String) -> CameraCalibrationProfile? {
        lock.withLock { enabled ? active[lutID] : nil }
    }

    /// When each look was last calibrated on the active camera.
    public var calibrationDates: [String: Date] { lock.withLock { active.mapValues(\.createdAt) } }

    /// The active camera's profiles, by look.
    public var calibrations: [String: CameraCalibrationProfile] { lock.withLock { active } }

    /// Loads the saved profiles for this camera (call when the active camera changes).
    public func activate(deviceModel: String, cameraID: String) {
        let prefix = "profile-" + safe(deviceModel + "_" + cameraID) + "__"
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var profiles: [String: CameraCalibrationProfile] = [:]
        for file in files where file.lastPathComponent.hasPrefix(prefix) {
            guard let profile = (try? Data(contentsOf: file))
                    .flatMap({ try? JSONDecoder.iso.decode(CameraCalibrationProfile.self, from: $0) }),
                  let lutID = profile.lutID else { continue }
            profiles[lutID] = profile
        }
        lock.withLock { active = profiles }
    }

    public func save(_ profile: CameraCalibrationProfile) throws {
        guard let lutID = profile.lutID else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder.iso.encode(profile)
        try data.write(to: url(profile.deviceModel, profile.cameraID, lutID), options: .atomic)
        // The full report kept beside it for LUT tuning and regression checks.
        let stamp = ISO8601DateFormatter().string(from: profile.createdAt).replacingOccurrences(of: ":", with: "-")
        try data.write(to: directory.appendingPathComponent("report-\(stamp).json"), options: .atomic)
        lock.withLock { active[lutID] = profile }
    }

    /// CALIBRESET1101 (user): forgets `lutID`'s calibration on every lens of this device; the look
    /// goes back to its uncalibrated default. Reports stay for reference.
    public func remove(lutID: String) {
        let prefix = "profile-" + safe(Self.deviceModel + "_")
        let suffix = "__" + safe(lutID) + ".json"
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(prefix) && file.lastPathComponent.hasSuffix(suffix) {
            try? FileManager.default.removeItem(at: file)
        }
        lock.withLock { active[lutID] = nil }
    }

    private func url(_ device: String, _ camera: String, _ lutID: String) -> URL {
        directory.appendingPathComponent("profile-" + safe(device + "_" + camera) + "__" + safe(lutID) + ".json")
    }

    private func safe(_ text: String) -> String {
        String(text.map { $0.isLetter || $0.isNumber ? $0 : "_" })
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
