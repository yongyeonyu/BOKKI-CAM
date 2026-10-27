// ACTFMT1027 (decided 2026-10-27: "change it only while Action is on"): Action used to keep
// the user's raster even when that raster cannot be stabilized at all. The default Video
// format, 4032×3024, reports no stabilization support on either test device, so Action at
// 30 fps recorded with no stabilization (`connectionUnsupported`, ACTMODE1024-V §9.2).
//
// While Action is on, format selection is narrowed to formats that support the strongest
// available rung of the Action ladder (5 → 3 → 1) *and* keep the selected aspect ratio and
// frame rate. Only the raster may change. When nothing qualifies, nothing is narrowed and the
// existing runtime ladder reports the degradation as before. The user's stored resolution is
// untouched, so turning Action off returns to it.

public enum ActionStabilizationFormatPolicy {
    public struct Candidate: Equatable, Sendable {
        public let deviceOrder: Int
        public let matchesAspect: Bool
        public let supportsFrameRate: Bool
        public let supportedRungs: Set<VideoConnectionStabilizationPreference>

        public init(
            deviceOrder: Int,
            matchesAspect: Bool,
            supportsFrameRate: Bool,
            supportedRungs: Set<VideoConnectionStabilizationPreference>
        ) {
            self.deviceOrder = deviceOrder
            self.matchesAspect = matchesAspect
            self.supportsFrameRate = supportsFrameRate
            self.supportedRungs = supportedRungs
        }
    }

    public struct Narrowing: Equatable, Sendable {
        public let deviceOrders: [Int]
        public let rung: VideoConnectionStabilizationPreference
    }

    /// The formats Action may choose from, or nil to leave selection as it is.
    public static func narrowing(_ candidates: [Candidate]) -> Narrowing? {
        for rung in VideoModeStabilizationPolicy.actionStabilizationLadder {
            let orders = candidates
                .filter { $0.matchesAspect && $0.supportsFrameRate && $0.supportedRungs.contains(rung) }
                .map(\.deviceOrder)
            if !orders.isEmpty { return Narrowing(deviceOrders: orders, rung: rung) }
        }
        return nil
    }
}
