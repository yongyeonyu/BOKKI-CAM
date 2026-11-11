import Foundation
import simd

/// CALIBVERIFY1102 (user): the verify phase checks every chosen LUT. Each verify target is shown
/// once and shot once per LUT, back to back; the Checker keeps the target on screen until the next
/// `show`. The numbers here are per LUT: ΔE2000 between the LUT's output for the ideal colour and
/// its output for the corrected camera colour.
public struct CalibrationLUTVerify: Codable, Equatable, Sendable {
    public struct Patch: Codable, Equatable, Sendable {
        public var name: String
        public var deltaE: Double

        public init(name: String, deltaE: Double) {
            self.name = name
            self.deltaE = deltaE
        }
    }

    public var id: String
    public var name: String
    public var patches: [Patch]
    public var average: Double

    public init(id: String, name: String, patches: [Patch]) {
        self.id = id
        self.name = name
        self.patches = patches
        average = patches.map(\.deltaE).reduce(0, +) / Double(max(1, patches.count))
    }

    /// `expected` is the LUT's output for the target as defined, `actual` its output for the shot;
    /// both gamma-encoded Display P3, in the order of `names`.
    public init(id: String, name: String, names: [String], expected: [SIMD3<Double>], actual: [SIMD3<Double>]) {
        self.init(id: id, name: name, patches: zip(names, zip(expected, actual)).map { patchName, pair in
            Patch(name: patchName, deltaE: CameraCalibrationAnalysis.deltaE2000(
                CameraCalibrationAnalysis.lab(p3: pair.0), CameraCalibrationAnalysis.lab(p3: pair.1)))
        })
    }
}

public enum CalibrationVerifyPlan {
    public struct Shot: Equatable, Sendable {
        public var target: Int
        public var lut: Int
    }

    /// Target by target, and within a target every LUT in order: one `show` per target, then
    /// `luts` shots without another `show`.
    public static func shots(targets: Int, luts: Int) -> [Shot] {
        (0..<max(0, targets)).flatMap { t in (0..<max(0, luts)).map { Shot(target: t, lut: $0) } }
    }

    /// The label the Checker prints in its margin: the target and how many LUTs are shot on it.
    public static func showLabel(target: String, luts: Int) -> String {
        luts > 1 ? "Verify · \(target) · \(luts) LUTs" : "Verify · \(target)"
    }

    /// The label of one shot: LUT name and position (`lut` is zero-based).
    public static func shotLabel(target: String, lutName: String, lut: Int, of luts: Int) -> String {
        "Verify · \(target) · LUT \(lut + 1) of \(luts) · \(lutName)"
    }
}

/// CALIBVERIFY1102 (user): which LUTs the verify phase shoots. Everything is chosen until the user
/// turns some off; the choice is remembered, and a LUT added later starts chosen.
public struct CalibrationLUTSelection {
    public static let defaultsKey = "camera.calibration.verifyLUTsOff"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private var off: Set<String> { Set(defaults.stringArray(forKey: Self.defaultsKey) ?? []) }

    public func isSelected(_ id: String) -> Bool { !off.contains(id) }

    public func setSelected(_ id: String, _ selected: Bool) {
        var off = off
        if selected { off.remove(id) } else { off.insert(id) }
        defaults.set(off.sorted(), forKey: Self.defaultsKey)
    }

    /// `available` in its own order, without the LUTs turned off.
    public func selected(from available: [String]) -> [String] {
        let off = off
        return available.filter { !off.contains($0) }
    }
}
