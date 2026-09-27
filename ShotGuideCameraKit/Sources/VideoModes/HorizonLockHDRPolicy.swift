import CameraContracts

public struct HorizonLockHDRResolution: Equatable, Sendable {
    public let hdrEnabled: Bool
    public let didDisableHDR: Bool

    public init(hdrEnabled: Bool, didDisableHDR: Bool) {
        self.hdrEnabled = hdrEnabled
        self.didDisableHDR = didDisableHDR
    }
}

/// Resolves the color setting required by the 8-bit Horizon Lock renderer.
public enum HorizonLockHDRPolicy {
    public static func resolve(
        mode: CameraMode,
        horizonLockEnabled: Bool,
        hdrEnabled: Bool
    ) -> HorizonLockHDRResolution {
        let mustDisableHDR = (mode == .video || mode == .cinematic)
            && horizonLockEnabled && hdrEnabled
        return HorizonLockHDRResolution(
            hdrEnabled: mustDisableHDR ? false : hdrEnabled,
            didDisableHDR: mustDisableHDR
        )
    }
}
